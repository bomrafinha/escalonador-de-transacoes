{=============================================================================
  Unidade: uScheduler
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Modelagem Orientada a Objetos (OO) do Escalonador Strict 2PL:
             TTransaction (objeto transação com ciclo de vida e histórico próprio)
             e TStrict2PLScheduler (motor central orquestrador orientado a objetos).

  ---------------------------------------------------------------------------
  GUIA TEÓRICO E DIDÁTICO: O MOTOR DO ESCALONADOR STRICT 2PL
  ---------------------------------------------------------------------------
  1. CICLO DE VIDA DE UMA OPERAÇÃO:
     - O escalonador consome operações da fila da História Inicial (HIQueue) uma a uma.
     - Antes de executar r(x) ou w(x), o escalonador solicita o lock correspondente:
       - r_i(x): solicita S(x) (Compartilhado).
       - w_i(x): solicita X(x) (Exclusivo) ou Upgrade se já possuir S(x).
     - Se o lock for CONCEDIDO: a operação executa no banco de dados e entra na
       História Final (HF).
     - Se houver CONFLITO: a transação T_i entra em DELAY (suspensa). A operação
       é enfileirada no recurso e arestas direcionadas T_i -> T_j são inseridas
       no Grafo de Espera (WFG).

  2. PRESERVAÇÃO DA ORDEM INTERNA DA TRANSAÇÃO (DeferredOps):
     - Um princípio sagrado de SGBD: uma transação não pode executar sua instrução #2
       antes de sua instrução #1 ter sido concluída!
     - Portanto, quando T_i está em DELAY e chegam novas operações de T_i na HI,
       essas novas operações NÃO são descartadas nem ultrapassam a bloqueada:
       elas são retidas na fila interna 'FDeferredOps'.
     - Quando T_i finalmente é acordada, 'ProcessDeferredQueueForTx' descarrega
       essas operações retidas em ordem estrita.

  3. TRATAMENTO DE DEADLOCK (WFG DFS + ROLLBACK + REINÍCIO):
     - A cada aresta inserida no WFG, o detector executa uma DFS.
     - Se encontrar ciclo:
       1) Escolhe a Vítima pelo critério configurado (ex: menor número de ops na HF).
       2) Executa ROLLBACK das escritas da vítima no banco via Undo Log.
       3) EXPURGA da HF todas as operações que pertenciam à vítima.
       4) LIBERA todos os bloqueios da vítima e remove suas arestas do WFG.
       5) REINSERE a sequência original completa da vítima ao final da HI.
       6) DESPERTA transações que aguardavam os locks que a vítima liberou.

  4. TÉRMINO DA TRANSAÇÃO (COMMIT):
     - Ao processar c_i: a operação entra na HF, as escritas são consolidadas no banco,
       o Undo Log de T_i é descartado e TODOS os locks de T_i são liberados.
     - Todas as transações em espera pelos dados liberados são despertadas na ordem FIFO.
=============================================================================}
unit uScheduler;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Contnrs, uTypes, uDatabase, uLockManager, uDeadlockDetector, uLogger;

type
  { Objeto que representa uma Transação com suas propriedades e ciclo de vida }
  TTransaction = class
  private
    FId: Integer;
    FState: TTransactionState;
    FStartOrder: Integer;
    FRestartCount: Integer;
    FOriginalOps: THistory;   { Coleção original integral de operações da transação }
    FExecutedOps: THistory;   { Operações da transação concluídas e presentes na HF }
    FDeferredOps: THistory;   { Operações que chegaram enquanto em DELAY }
    FBlockedOp: TOperation;   { Operação que causou a entrada em DELAY }
    FWaitingForItem: String;
    FWaitingForMode: TLockMode;
  public
    constructor Create(AId: Integer);
    destructor Destroy; override;

    procedure AddOriginalOp(AOp: TOperation);
    procedure EnterDelay(ABlockedOp: TOperation; const AItem: String; AMode: TLockMode);
    procedure WakeUp;
    procedure Commit;
    procedure Abort;
    procedure ResetForRestart;
    procedure RecordExecution(AOp: TOperation);
    procedure ClearExecutedOps;

    property Id: Integer read FId;
    property State: TTransactionState read FState write FState;
    property StartOrder: Integer read FStartOrder write FStartOrder;
    property RestartCount: Integer read FRestartCount;
    property OriginalOps: THistory read FOriginalOps;
    property ExecutedOps: THistory read FExecutedOps;
    property DeferredOps: THistory read FDeferredOps;
    property BlockedOp: TOperation read FBlockedOp write FBlockedOp;
    property WaitingForItem: String read FWaitingForItem write FWaitingForItem;
    property WaitingForMode: TLockMode read FWaitingForMode write FWaitingForMode;
  end;

  { Snapshot de Estado para Inspeção e Interface com Usuário }
  TSchedulerSnapshot = record
    StepCount: Integer;
    CurrentActionMessage: String;
    CurrentActionDetails: String;
    LastActionKind: TStepActionKind;
    InitialHistoryRemaining: String;
    FinalHistory: String;
    FormattedLockTable: String;
    FormattedWFG: String;
    FormattedDatabase: String;
    TransactionsSummary: String;
    IsFinished: Boolean;
    DeadlocksResolved: Integer;
    TotalRollbacks: Integer;
  end;

  { Evento de notificação a cada passo }
  TOnStepEvent = procedure(const StepLog: TStepLogEntry; const Snapshot: TSchedulerSnapshot) of object;

  { Classe Principal do Escalonador Strict 2PL Orientado a Objetos }
  TStrict2PLScheduler = class
  private
    FDatabase: TDatabase;
    FLockManager: TLockManager;
    FWFG: TWaitForGraph;

    FInitialHistory: THistory;   { História original fornecida }
    FHIQueue: THistory;          { Fila de operações ainda não retiradas }
    FFinalHistory: THistory;     { História Final (HF) em construção }
    FTransactions: TObjectList;  { Lista de TTransaction (OwnsObjects = True) }

    FVictimCriterion: TVictimCriterion;
    FStepCounter: Integer;
    FTxStartSequence: Integer;
    FDeadlocksResolved: Integer;
    FTotalRollbacks: Integer;
    FLogEntries: TStepLogArray;

    FOnStep: TOnStepEvent;

    function FindTransaction(AId: Integer): TTransaction;
    function EnsureTransaction(AId: Integer): TTransaction;
    function GetTxMetrics(TxId: Integer; out OpsInHF: Integer;
      out LocksHeld: Integer; out StartOrder: Integer): Boolean;

    procedure AddToHF(Op: TOperation);
    procedure RemoveTxFromHF(TxId: Integer);
    procedure RequeueAbortedTxInHI(TxId: Integer);

    procedure LogStep(Kind: TStepActionKind; PrimaryTx: Integer; const OpStr, Msg, Details: String);

    function CheckAndResolveDeadlock: Boolean;
    function WakeUpDelayedTransactions(const ReleasedItems: TStringDynArray): Boolean;
    function ProcessDeferredQueueForTx(Tx: TTransaction): Boolean;
  public
    constructor Create(ADatabase: TDatabase; ALockManager: TLockManager; AWFG: TWaitForGraph);
    destructor Destroy; override;

    { Inicialização e Controle }
    procedure LoadHistory(AHistory: THistory);
    procedure Reset;
    function StepForward: Boolean;
    procedure RunToEnd;

    { Consultas }
    function IsFinished: Boolean;
    function GetSnapshot: TSchedulerSnapshot;
    function GetHFString(IncludeValues: Boolean = False): String;
    function GetOriginalHIString(IncludeValues: Boolean = False): String;
    function GetRemainingHIString(IncludeValues: Boolean = False): String;
    function GetTransactionsSummary: String;

    { Propriedades }
    property Database: TDatabase read FDatabase write FDatabase;
    property VictimCriterion: TVictimCriterion read FVictimCriterion write FVictimCriterion;
    property StepCounter: Integer read FStepCounter;
    property DeadlocksResolved: Integer read FDeadlocksResolved;
    property TotalRollbacks: Integer read FTotalRollbacks;
    property FinalHistory: THistory read FFinalHistory;
    property Transactions: TObjectList read FTransactions;
    property LogEntries: TStepLogArray read FLogEntries;
    property OnStep: TOnStepEvent read FOnStep write FOnStep;
  end;

implementation

{ TTransaction }

constructor TTransaction.Create(AId: Integer);
begin
  inherited Create;
  FId := AId;
  FState := tsNotStarted;
  FStartOrder := 0;
  FRestartCount := 0;
  FOriginalOps := THistory.Create(True);  // Possui clones para reinício
  FExecutedOps := THistory.Create(False); // Referências fracas (pertencem à HF)
  FDeferredOps := THistory.Create(True);  // Possui operações retidas em delay
  FBlockedOp := nil;
  FWaitingForItem := '';
  FWaitingForMode := lmNone;
end;

destructor TTransaction.Destroy;
begin
  if FBlockedOp <> nil then
  begin
    FBlockedOp.Free;
    FBlockedOp := nil;
  end;
  FDeferredOps.Free;
  FExecutedOps.Free;
  FOriginalOps.Free;
  inherited Destroy;
end;

procedure TTransaction.AddOriginalOp(AOp: TOperation);
begin
  FOriginalOps.Add(AOp.Clone);
end;

procedure TTransaction.EnterDelay(ABlockedOp: TOperation; const AItem: String; AMode: TLockMode);
begin
  FState := tsDelayed;
  if (FBlockedOp <> nil) and (FBlockedOp <> ABlockedOp) then
    FBlockedOp.Free;
  FBlockedOp := ABlockedOp;
  FWaitingForItem := AItem;
  FWaitingForMode := AMode;
end;

procedure TTransaction.WakeUp;
begin
  FState := tsActive;
  FBlockedOp := nil; // A posse foi transferida para FFinalHistory
  FWaitingForItem := '';
  FWaitingForMode := lmNone;
end;

procedure TTransaction.Commit;
begin
  FState := tsCommitted;
  if FBlockedOp <> nil then
  begin
    FBlockedOp.Free;
    FBlockedOp := nil;
  end;
  FWaitingForItem := '';
  FWaitingForMode := lmNone;
end;

procedure TTransaction.Abort;
begin
  FState := tsAborted;
  if FBlockedOp <> nil then
  begin
    FBlockedOp.Free;
    FBlockedOp := nil;
  end;
  FWaitingForItem := '';
  FWaitingForMode := lmNone;
end;

procedure TTransaction.ResetForRestart;
begin
  FState := tsNotStarted;
  if FBlockedOp <> nil then
  begin
    FBlockedOp.Free;
    FBlockedOp := nil;
  end;
  FWaitingForItem := '';
  FWaitingForMode := lmNone;
  FExecutedOps.Clear;
  FDeferredOps.Clear;
  Inc(FRestartCount);
end;

procedure TTransaction.RecordExecution(AOp: TOperation);
begin
  FExecutedOps.Add(AOp);
end;

procedure TTransaction.ClearExecutedOps;
begin
  FExecutedOps.Clear;
end;

{ TStrict2PLScheduler }

constructor TStrict2PLScheduler.Create(ADatabase: TDatabase; ALockManager: TLockManager; AWFG: TWaitForGraph);
begin
  inherited Create;
  FDatabase := ADatabase;
  FLockManager := ALockManager;
  FWFG := AWFG;
  FVictimCriterion := vcFewestOpsInHF;
  FStepCounter := 0;
  FTxStartSequence := 0;
  FDeadlocksResolved := 0;
  FTotalRollbacks := 0;
  FInitialHistory := THistory.Create(True);
  FHIQueue := THistory.Create(True); // Fila de despacho possui seus objetos
  FFinalHistory := THistory.Create(True);
  FTransactions := TObjectList.Create(True);
  SetLength(FLogEntries, 0);
end;

destructor TStrict2PLScheduler.Destroy;
begin
  SetLength(FLogEntries, 0);
  FTransactions.Free;
  FFinalHistory.Free;
  FHIQueue.Free;
  FInitialHistory.Free;
  inherited Destroy;
end;

function TStrict2PLScheduler.FindTransaction(AId: Integer): TTransaction;
var
  i: Integer;
  tx: TTransaction;
begin
  for i := 0 to FTransactions.Count - 1 do
  begin
    tx := TTransaction(FTransactions[i]);
    if tx.Id = AId then
      Exit(tx);
  end;
  Result := nil;
end;

function TStrict2PLScheduler.EnsureTransaction(AId: Integer): TTransaction;
begin
  Result := FindTransaction(AId);
  if Result = nil then
  begin
    Result := TTransaction.Create(AId);
    FTransactions.Add(Result);
  end;
end;

function TStrict2PLScheduler.GetTxMetrics(TxId: Integer; out OpsInHF: Integer;
  out LocksHeld: Integer; out StartOrder: Integer): Boolean;
var
  tx: TTransaction;
begin
  tx := FindTransaction(TxId);
  if tx <> nil then
  begin
    OpsInHF := tx.ExecutedOps.Count;
    LocksHeld := FLockManager.GetLockCountForTx(TxId);
    StartOrder := tx.StartOrder;
    Result := True;
  end
  else
  begin
    OpsInHF := 0;
    LocksHeld := 0;
    StartOrder := 0;
    Result := False;
  end;
end;

procedure TStrict2PLScheduler.AddToHF(Op: TOperation);
var
  tx: TTransaction;
begin
  Op.ExecutionIndex := FFinalHistory.Count + 1;
  FFinalHistory.Add(Op);

  tx := FindTransaction(Op.TxId);
  if tx <> nil then
    tx.RecordExecution(Op);
end;

procedure TStrict2PLScheduler.RemoveTxFromHF(TxId: Integer);
var
  i: Integer;
  op: TOperation;
  tx: TTransaction;
begin
  for i := FFinalHistory.Count - 1 downto 0 do
  begin
    op := FFinalHistory[i];
    if op.TxId = TxId then
      FFinalHistory.List.Delete(i);
  end;

  // Reindexa ExecutionIndex da HF
  for i := 0 to FFinalHistory.Count - 1 do
    FFinalHistory[i].ExecutionIndex := i + 1;

  tx := FindTransaction(TxId);
  if tx <> nil then
    tx.ClearExecutedOps;
end;

procedure TStrict2PLScheduler.RequeueAbortedTxInHI(TxId: Integer);
var
  i: Integer;
  tx: TTransaction;
begin
  tx := FindTransaction(TxId);
  if tx = nil then Exit;

  // 1. Remove qualquer operação não executada de TxId da fila HI
  for i := FHIQueue.Count - 1 downto 0 do
  begin
    if FHIQueue[i].TxId = TxId then
      FHIQueue.List.Delete(i);
  end;

  // 2. Insere a sequência completa original de TxId no final da HI
  for i := 0 to tx.OriginalOps.Count - 1 do
  begin
    FInitialHistory.Add(tx.OriginalOps[i].Clone);
    FHIQueue.Add(tx.OriginalOps[i].Clone);
  end;

  // 3. Prepara a transação para ser reiniciada
  tx.ResetForRestart;
  LogInfo('Scheduler', Format('Vítima T%d reinserida com sucesso ao final da HI. Reinício #%d.',
    [TxId, tx.RestartCount]));
end;

procedure TStrict2PLScheduler.LogStep(Kind: TStepActionKind; PrimaryTx: Integer;
  const OpStr, Msg, Details: String);
var
  logIdx: Integer;
  entry: TStepLogEntry;
begin
  Inc(FStepCounter);
  entry.StepNumber := FStepCounter;
  entry.Kind := Kind;
  entry.PrimaryTxId := PrimaryTx;
  entry.OpString := OpStr;
  entry.Message := Msg;
  entry.Details := Details;

  logIdx := Length(FLogEntries);
  SetLength(FLogEntries, logIdx + 1);
  FLogEntries[logIdx] := entry;

  if Assigned(FDatabase) then
    FDatabase.LogExecutionStep(FStepCounter, StepActionKindToStr(Kind), PrimaryTx, OpStr, Msg, Details);

  if Assigned(FOnStep) then
    FOnStep(entry, GetSnapshot);
end;

procedure TStrict2PLScheduler.LoadHistory(AHistory: THistory);
var
  i: Integer;
  tx: TTransaction;
begin
  if AHistory = nil then
    raise ESimulatorException.Create('Objeto de história nulo fornecido para o escalonador.');

  LogInfo('Scheduler', Format('Carregando história com %d operações para escalonamento Strict 2PL...', [AHistory.Count]));
  Reset;
  for i := 0 to AHistory.Count - 1 do
  begin
    FInitialHistory.Add(AHistory[i].Clone);
    FHIQueue.Add(AHistory[i].Clone);

    tx := EnsureTransaction(AHistory[i].TxId);
    tx.AddOriginalOp(AHistory[i]);

    if AHistory[i].Item <> '' then
      FDatabase.EnsureVariable(AHistory[i].Item, 0);
  end;
  LogInfo('Scheduler', Format('História carregada com sucesso: %d operações na fila HI, %d transações.',
    [FHIQueue.Count, FTransactions.Count]));
end;

procedure TStrict2PLScheduler.Reset;
begin
  FStepCounter := 0;
  FTxStartSequence := 0;
  FDeadlocksResolved := 0;
  FTotalRollbacks := 0;
  FHIQueue.Clear;
  FFinalHistory.Clear;
  FInitialHistory.Clear;
  FTransactions.Clear;
  SetLength(FLogEntries, 0);
  FDatabase.ResetToInitial;
  FLockManager.Clear;
  FWFG.Clear;
end;

function TStrict2PLScheduler.CheckAndResolveDeadlock: Boolean;
var
  cycleNodes: TIntegerDynArray;
  cycleDesc, explanation: String;
  victimTx: Integer;
  rolledBackVars: TStringDynArray;
  releasedItems: TStringDynArray;
  i: Integer;
  varsSummary: String;
  tx: TTransaction;
begin
  Result := False;

  if not FWFG.DetectCycle(cycleNodes, cycleDesc) then
    Exit(False);

  Inc(FDeadlocksResolved);
  Inc(FTotalRollbacks);

  LogStep(sakDeadlockDetected, 0, '',
    Format('DEADLOCK DETECTADO: Ciclo de espera [%s]', [cycleDesc]),
    'O Grafo de Espera (WFG) identificou uma dependência circular.');

  // Seleciona a vítima conforme o critério
  victimTx := FWFG.SelectVictim(cycleNodes, FVictimCriterion, @GetTxMetrics, explanation);
  LogWarn('Scheduler', Format('DEADLOCK: Ciclo [%s]. Vítima selecionada: T%d (%s).', [cycleDesc, victimTx, explanation]));

  tx := FindTransaction(victimTx);
  if tx <> nil then
    tx.Abort;

  // 1. Rollback no Banco de Dados
  FDatabase.Rollback(victimTx, rolledBackVars);
  varsSummary := '';
  for i := 0 to High(rolledBackVars) do
  begin
    if varsSummary <> '' then varsSummary := varsSummary + ', ';
    varsSummary := varsSummary + rolledBackVars[i];
  end;
  if varsSummary = '' then varsSummary := 'Nenhuma escrita precisou ser desfeita';

  // 2. Retira operações da vítima da HF
  RemoveTxFromHF(victimTx);

  // 3. Libera locks da vítima
  FLockManager.ReleaseAllLocks(victimTx, releasedItems);

  // 4. Remove vítima do WFG
  FWFG.RemoveAllEdgesForTx(victimTx);

  // 5. Reinclui vítima no final da HI
  RequeueAbortedTxInHI(victimTx);

  LogStep(sakVictimAbortedAndRolled, victimTx, Format('a%d', [victimTx]),
    Format('Vítima T%d abortada e revertida. Operações retiradas da HF e reinseridas no final da HI.', [victimTx]),
    Format('Critério aplicado: %s%sExplicação: %s%sRollback no BD: %s',
      [VictimCriterionToStr(FVictimCriterion), sLineBreak, explanation, sLineBreak, varsSummary]));

  // 6. Desperta transações que aguardavam os locks liberados pela vítima
  WakeUpDelayedTransactions(releasedItems);

  Result := True;
end;

function TStrict2PLScheduler.WakeUpDelayedTransactions(const ReleasedItems: TStringDynArray): Boolean;
var
  i: Integer;
  item: String;
  grantedTxId: Integer;
  grantedMode: TLockMode;
  grantedOp: TOperation;
  tx: TTransaction;
  wVal: Integer;
  anyWoken: Boolean;
begin
  anyWoken := False;

  for i := 0 to High(ReleasedItems) do
  begin
    item := ReleasedItems[i];

    while FLockManager.TryGrantNextWaiter(item, grantedTxId, grantedMode, grantedOp) do
    begin
      tx := FindTransaction(grantedTxId);
      if (tx <> nil) and (grantedOp <> nil) then
      begin
        // Executa a operação que estava retida
        if grantedOp is TReadOperation then
          FDatabase.Read(grantedTxId, grantedOp.Item)
        else if grantedOp is TWriteOperation then
        begin
          if TWriteOperation(grantedOp).HasExplicitValue then
            wVal := FDatabase.Write(grantedTxId, grantedOp.Item, TWriteOperation(grantedOp).Value)
          else
            wVal := FDatabase.WriteAuto(grantedTxId, grantedOp.Item);
          TWriteOperation(grantedOp).Value := wVal;
          TWriteOperation(grantedOp).HasExplicitValue := True;
        end;

        // Adiciona à HF
        AddToHF(grantedOp);

        // Desbloqueia a transação
        tx.WakeUp;
        FWFG.RemoveEdgesFrom(grantedTxId);

        LogStep(sakWakeUpAndExecute, grantedTxId, grantedOp.ToString(True),
          Format('T%d DESBLOQUEADA: Lock %s em "%s" concedido! Operação %s executada e posta na HF.',
            [grantedTxId, LockModeToStr(grantedMode), item, grantedOp.ToString(True)]),
          Format('A liberação do lock em "%s" permitiu desobstruir T%d da fila.', [item, grantedTxId]));

        anyWoken := True;

        // Processa operações subsequentes retidas na fila interna da transação
        ProcessDeferredQueueForTx(tx);
      end;
    end;
  end;

  Result := anyWoken;
end;

function TStrict2PLScheduler.ProcessDeferredQueueForTx(Tx: TTransaction): Boolean;
var
  op: TOperation;
  reqRes: TLockRequestResult;
  conflictTxIds: TIntegerDynArray;
  conflictModes: array of TLockMode;
  k, wVal: Integer;
  releasedItems: TStringDynArray;
begin
  conflictModes := nil;
  conflictTxIds := nil;
  Result := True;
  if (Tx = nil) or (Tx.State <> tsActive) then Exit(False);

  while (Tx.DeferredOps.Count > 0) and (Tx.State = tsActive) do
  begin
    op := Tx.DeferredOps.PopFront;
    if op = nil then Break;

    if op is TReadOperation then
    begin
      SetLength(conflictModes, 10);
      reqRes := FLockManager.RequestLock(Tx.Id, op.Item, lmShared, op, conflictTxIds, conflictModes);
      if reqRes in [lrrGranted, lrrAlreadyHeld] then
      begin
        FDatabase.Read(Tx.Id, op.Item);
        AddToHF(op);
        LogStep(sakLockGrantedAndExecuted, Tx.Id, op.ToString,
          Format('T%d executou operação retida %s -> Adicionada à HF.', [Tx.Id, op.ToString]),
          'Transação desobstruída prosseguiu com sua próxima instrução.');
      end
      else
      begin
        Tx.EnterDelay(op, op.Item, lmShared);
        FLockManager.EnqueueWait(Tx.Id, op.Item, lmShared, op);
        for k := 0 to High(conflictTxIds) do
          FWFG.AddEdge(Tx.Id, conflictTxIds[k], op.Item, lmShared, conflictModes[k]);
        LogStep(sakDelayConflict, Tx.Id, op.ToString,
          Format('T%d bloqueou novamente em %s -> DELAY.', [Tx.Id, op.ToString]),
          'Operação subsequente encontrou novo conflito de lock.');
        CheckAndResolveDeadlock;
        Break;
      end;
    end
    else if op is TWriteOperation then
    begin
      SetLength(conflictModes, 10);
      reqRes := FLockManager.RequestLock(Tx.Id, op.Item, lmExclusive, op, conflictTxIds, conflictModes);
      if reqRes in [lrrGranted, lrrAlreadyHeld, lrrUpgraded] then
      begin
        if TWriteOperation(op).HasExplicitValue then
          wVal := FDatabase.Write(Tx.Id, op.Item, TWriteOperation(op).Value)
        else
          wVal := FDatabase.WriteAuto(Tx.Id, op.Item);
        TWriteOperation(op).Value := wVal;
        TWriteOperation(op).HasExplicitValue := True;
        AddToHF(op);
        LogStep(sakLockGrantedAndExecuted, Tx.Id, op.ToString(True),
          Format('T%d executou operação retida %s -> Adicionada à HF.', [Tx.Id, op.ToString(True)]),
          'Escrita subsequente concluída.');
      end
      else
      begin
        Tx.EnterDelay(op, op.Item, lmExclusive);
        FLockManager.EnqueueWait(Tx.Id, op.Item, lmExclusive, op);
        for k := 0 to High(conflictTxIds) do
          FWFG.AddEdge(Tx.Id, conflictTxIds[k], op.Item, lmExclusive, conflictModes[k]);
        LogStep(sakDelayConflict, Tx.Id, op.ToString,
          Format('T%d bloqueou novamente em %s -> DELAY.', [Tx.Id, op.ToString]),
          'Escrita subsequente encontrou conflito de lock.');
        CheckAndResolveDeadlock;
        Break;
      end;
    end
    else if op is TCommitOperation then
    begin
      AddToHF(op);
      Tx.Commit;
      FDatabase.Commit(Tx.Id);
      FLockManager.ReleaseAllLocks(Tx.Id, releasedItems);
      FWFG.RemoveAllEdgesForTx(Tx.Id);
      LogStep(sakCommitAndRelease, Tx.Id, op.ToString,
        Format('COMMIT T%d: c%d executada. Locks liberados.', [Tx.Id, Tx.Id]),
        Format('Transação T%d comitou. Locks liberados em %d itens.', [Tx.Id, Length(releasedItems)]));
      WakeUpDelayedTransactions(releasedItems);
      Break;
    end;
  end;
end;

function TStrict2PLScheduler.StepForward: Boolean;
var
  op: TOperation;
  tx: TTransaction;
  reqRes: TLockRequestResult;
  conflictTxIds: TIntegerDynArray;
  conflictModes: array of TLockMode;
  k, wVal: Integer;
  releasedItems: TStringDynArray;
  conflictsStr: String;
begin
  conflictModes := nil;
  conflictTxIds := nil;
  releasedItems := nil;
  if IsFinished then
  begin
    LogStep(sakSimulationFinished, 0, '',
      'SIMULAÇÃO CONCLUÍDA: Todas as transações comitadas e HF finalizada.',
      Format('Total na HF: %d | Deadlocks tratados: %d', [FFinalHistory.Count, FDeadlocksResolved]));
    Exit(False);
  end;

  if FHIQueue.Count = 0 then
  begin
    if CheckAndResolveDeadlock then
      Exit(True);
    Exit(False);
  end;

  op := FHIQueue.PopFront;
  if op = nil then Exit(False);

  tx := EnsureTransaction(op.TxId);

  // Registra momento de início se primeira operação
  if tx.State = tsNotStarted then
  begin
    Inc(FTxStartSequence);
    tx.StartOrder := FTxStartSequence;
    tx.State := tsActive;
  end;

  // CASO A: Transação já está em DELAY -> retém operação em sua fila interna
  if tx.State = tsDelayed then
  begin
    tx.DeferredOps.Add(op);
    LogStep(sakDelayQueueSubsequent, op.TxId, op.ToString,
      Format('Operação %s RETIDA na fila de T%d pois a transação está em DELAY.', [op.ToString, op.TxId]),
      Format('T%d está aguardando lock em "%s". A instrução %s aguarda.', [op.TxId, tx.WaitingForItem, op.ToString]));
    Exit(True);
  end;

  // CASO B: Operação de Leitura (r)
  if op is TReadOperation then
  begin
    SetLength(conflictModes, 10);
    reqRes := FLockManager.RequestLock(op.TxId, op.Item, lmShared, op, conflictTxIds, conflictModes);

    if reqRes in [lrrGranted, lrrAlreadyHeld] then
    begin
      FDatabase.Read(op.TxId, op.Item);
      AddToHF(op);
      if reqRes = lrrGranted then
        LogStep(sakLockGrantedAndExecuted, op.TxId, op.ToString,
          Format('Lock Compartilhado S(%s) CONCEDIDO para T%d. %s executada e posta na HF.',
            [op.Item, op.TxId, op.ToString]),
          Format('Protocolo 2PL Strict: Leitura autorizada no dado "%s".', [op.Item]))
      else
        LogStep(sakLockAlreadyHeld, op.TxId, op.ToString,
          Format('T%d já possuía lock em "%s". %s executada e posta na HF.', [op.TxId, op.Item, op.ToString]),
          'Lock já detido.');
      Exit(True);
    end
    else
    begin
      tx.EnterDelay(op, op.Item, lmShared);
      FLockManager.EnqueueWait(op.TxId, op.Item, lmShared, op);

      conflictsStr := '';
      for k := 0 to High(conflictTxIds) do
      begin
        FWFG.AddEdge(op.TxId, conflictTxIds[k], op.Item, lmShared, conflictModes[k]);
        if conflictsStr <> '' then conflictsStr := conflictsStr + ', ';
        conflictsStr := conflictsStr + Format('T%d(%s)', [conflictTxIds[k], LockModeToStr(conflictModes[k])]);
      end;

      LogStep(sakDelayConflict, op.TxId, op.ToString,
        Format('CONFLITO: T%d solicitou S(%s), mas retido por [%s] -> T%d entra em DELAY.',
          [op.TxId, op.Item, conflictsStr, op.TxId]),
        Format('Arestas adicionadas ao WFG. Operação %s aguardando.', [op.ToString]));

      CheckAndResolveDeadlock;
      Exit(True);
    end;
  end;

  // CASO C: Operação de Escrita (w)
  if op is TWriteOperation then
  begin
    SetLength(conflictModes, 10);
    reqRes := FLockManager.RequestLock(op.TxId, op.Item, lmExclusive, op, conflictTxIds, conflictModes);

    if reqRes in [lrrGranted, lrrAlreadyHeld, lrrUpgraded] then
    begin
      if TWriteOperation(op).HasExplicitValue then
        wVal := FDatabase.Write(op.TxId, op.Item, TWriteOperation(op).Value)
      else
        wVal := FDatabase.WriteAuto(op.TxId, op.Item);
      TWriteOperation(op).Value := wVal;
      TWriteOperation(op).HasExplicitValue := True;

      AddToHF(op);

      if reqRes = lrrUpgraded then
        LogStep(sakLockUpgradeGranted, op.TxId, op.ToString(True),
          Format('UPGRADE DE LOCK: T%d elevou S(%s) para X(%s). %s executada e posta na HF.',
            [op.TxId, op.Item, op.Item, op.ToString(True)]),
          'Único detentor de S; upgrade exclusivo autorizado.')
      else if reqRes = lrrGranted then
        LogStep(sakLockGrantedAndExecuted, op.TxId, op.ToString(True),
          Format('Lock Exclusivo X(%s) CONCEDIDO para T%d. %s executada e posta na HF.',
            [op.Item, op.TxId, op.ToString(True)]),
          Format('Dado "%s" atualizado para %d no banco em memória.', [op.Item, wVal]))
      else
        LogStep(sakLockAlreadyHeld, op.TxId, op.ToString(True),
          Format('T%d já detinha lock exclusivo em "%s". %s executada.', [op.TxId, op.Item, op.ToString(True)]),
          'Dado atualizado.');
      Exit(True);
    end
    else
    begin
      tx.EnterDelay(op, op.Item, lmExclusive);
      FLockManager.EnqueueWait(op.TxId, op.Item, lmExclusive, op);

      conflictsStr := '';
      for k := 0 to High(conflictTxIds) do
      begin
        FWFG.AddEdge(op.TxId, conflictTxIds[k], op.Item, lmExclusive, conflictModes[k]);
        if conflictsStr <> '' then conflictsStr := conflictsStr + ', ';
        conflictsStr := conflictsStr + Format('T%d(%s)', [conflictTxIds[k], LockModeToStr(conflictModes[k])]);
      end;

      LogStep(sakDelayConflict, op.TxId, op.ToString,
        Format('CONFLITO: T%d solicitou X(%s), incompatível com [%s] -> T%d entra em DELAY.',
          [op.TxId, op.Item, conflictsStr, op.TxId]),
        Format('Arestas de espera no WFG. Operação %s retida.', [op.ToString]));

      CheckAndResolveDeadlock;
      Exit(True);
    end;
  end;

  // CASO D: Operação de Commit (c)
  if op is TCommitOperation then
  begin
    AddToHF(op);
    tx.Commit;
    FDatabase.Commit(op.TxId);
    FLockManager.ReleaseAllLocks(op.TxId, releasedItems);
    FWFG.RemoveAllEdgesForTx(op.TxId);

    LogStep(sakCommitAndRelease, op.TxId, op.ToString,
      Format('COMMIT T%d: c%d adicionado à HF. Todos os locks de T%d LIBERADOS (%d itens).',
        [op.TxId, op.TxId, op.TxId, Length(releasedItems)]),
      'Strict 2PL: Bloqueios mantidos até o commit liberados. Despertando transações...');

    WakeUpDelayedTransactions(releasedItems);
    Exit(True);
  end;

  Result := True;
end;

procedure TStrict2PLScheduler.RunToEnd;
var
  steps: Integer;
begin
  steps := 0;
  while (not IsFinished) and (steps < 50000) do
  begin
    Inc(steps);
    if not StepForward then
      Break;
  end;
end;

function TStrict2PLScheduler.IsFinished: Boolean;
var
  i: Integer;
  tx: TTransaction;
begin
  if FHIQueue.Count > 0 then Exit(False);

  for i := 0 to FTransactions.Count - 1 do
  begin
    tx := TTransaction(FTransactions[i]);
    if (tx.DeferredOps.Count > 0) or (tx.State = tsDelayed) then
      Exit(False);
  end;

  Result := True;
end;

function TStrict2PLScheduler.GetTransactionsSummary: String;
var
  i: Integer;
  tx: TTransaction;
begin
  Result := '';
  for i := 0 to FTransactions.Count - 1 do
  begin
    tx := TTransaction(FTransactions[i]);
    if Result <> '' then Result := Result + sLineBreak;
    Result := Result + Format('  • T%-2d : %s | Ops na HF: %d | Reinícios: %d',
      [tx.Id, TxStateToStr(tx.State), tx.ExecutedOps.Count, tx.RestartCount]);
  end;
end;

function TStrict2PLScheduler.GetSnapshot: TSchedulerSnapshot;
var
  lastIdx: Integer;
begin
  Result.StepCount := FStepCounter;
  lastIdx := High(FLogEntries);
  if lastIdx >= 0 then
  begin
    Result.CurrentActionMessage := FLogEntries[lastIdx].Message;
    Result.CurrentActionDetails := FLogEntries[lastIdx].Details;
    Result.LastActionKind := FLogEntries[lastIdx].Kind;
  end
  else
  begin
    Result.CurrentActionMessage := 'Simulador pronto.';
    Result.CurrentActionDetails := '';
    Result.LastActionKind := sakSimulationFinished;
  end;

  Result.InitialHistoryRemaining := FHIQueue.ToString;
  Result.FinalHistory := FFinalHistory.ToString(True);
  Result.FormattedLockTable := FLockManager.GetFormattedLockTable;
  Result.FormattedWFG := FWFG.GetFormattedGraph;
  Result.FormattedDatabase := FDatabase.GetVariablesFormatted;
  Result.TransactionsSummary := GetTransactionsSummary;
  Result.IsFinished := IsFinished;
  Result.DeadlocksResolved := FDeadlocksResolved;
  Result.TotalRollbacks := FTotalRollbacks;
end;

function TStrict2PLScheduler.GetHFString(IncludeValues: Boolean): String;
begin
  Result := FFinalHistory.ToString(IncludeValues);
end;

function TStrict2PLScheduler.GetOriginalHIString(IncludeValues: Boolean): String;
begin
  Result := FInitialHistory.ToString(IncludeValues);
end;

function TStrict2PLScheduler.GetRemainingHIString(IncludeValues: Boolean): String;
begin
  Result := FHIQueue.ToString(IncludeValues);
end;

end.
