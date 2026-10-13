{=============================================================================
  Unidade: uScheduler
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Motor central do Escalonador Strict 2PL. Orquestra a História
             Inicial (HI), a Tabela de Bloqueios (Lock Table), o Grafo de Espera
             (WFG), o Banco de Dados em Memória e a História Final (HF).
             Suporta execução passo a passo, rollback, abort e reinício.
=============================================================================}
unit uScheduler;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, uTypes, uDatabase, uLockManager, uDeadlockDetector;

type
  { Informações de controle de cada Transação gerenciada pelo simulador }
  TTransactionControl = record
    TxId: Integer;
    State: TTransactionState;
    StartOrder: Integer;          { Momento em que a transação iniciou }
    RestartCount: Integer;        { Quantidade de vezes que foi abortada e reiniciada }
    OriginalOps: THistory;        { Sequência completa de operações originais da transação }
    ExecutedOps: THistory;        { Operações da transação que estão atualmente na HF }
    DeferredOps: THistory;        { Operações da transação que chegaram enquanto ela estava em DELAY }
    BlockedOp: TOperation;        { Operação que causou o bloqueio (quando em DELAY) }
    HasBlockedOp: Boolean;
    WaitingForItem: String;       { Item pelo qual está bloqueada }
    WaitingForMode: TLockMode;    { Modo de lock que está aguardando }
  end;
  TTransactionControlArray = array of TTransactionControl;

  { Snapshot completo do estado do simulador para visualização no UI }
  TSchedulerSnapshot = record
    StepCount: Integer;
    CurrentActionMessage: String;
    CurrentActionDetails: String;
    LastActionKind: TStepActionKind;
    InitialHistoryRemaining: THistory;
    FinalHistory: THistory;
    FormattedLockTable: String;
    FormattedWFG: String;
    FormattedDatabase: String;
    Transactions: TTransactionControlArray;
    IsFinished: Boolean;
    DeadlocksResolved: Integer;
    TotalRollbacks: Integer;
  end;

  { Evento para notificação de passo do escalonador }
  TOnStepEvent = procedure(const StepLog: TStepLogEntry; const Snapshot: TSchedulerSnapshot) of object;

  { Classe Principal do Escalonador Strict 2PL }
  TStrict2PLScheduler = class
  private
    FDatabase: TDatabase;
    FLockManager: TLockManager;
    FWFG: TWaitForGraph;

    FInitialHistory: THistory;        { História Inicial completa original }
    FHIQueue: THistory;               { Fila restante de operações a processar }
    FFinalHistory: THistory;          { História Final (HF) construída }
    FTxControls: TTransactionControlArray;

    FVictimCriterion: TVictimCriterion;
    FStepCounter: Integer;
    FTxStartSequence: Integer;
    FDeadlocksResolved: Integer;
    FTotalRollbacks: Integer;
    FLogEntries: TStepLogArray;

    FOnStep: TOnStepEvent;

    function FindTxControlIndex(TxId: Integer): Integer;
    function EnsureTxControl(TxId: Integer): Integer;
    function GetTxMetrics(TxId: Integer; out OpsInHF: Integer;
      out LocksHeld: Integer; out StartOrder: Integer): Boolean;

    procedure AddToHF(const Op: TOperation);
    procedure RemoveTxFromHF(TxId: Integer);
    procedure RequeueAbortedTxInHI(TxId: Integer);

    procedure LogStep(Kind: TStepActionKind; PrimaryTx: Integer; const Op: TOperation;
      const Msg, Details: String);

    function CheckAndResolveDeadlock: Boolean;
    function WakeUpDelayedTransactions(const ReleasedItems: TStringDynArray): Boolean;
    function ProcessDeferredQueueForTx(TxId: Integer): Boolean;
  public
    constructor Create(Database: TDatabase; LockManager: TLockManager;
      WFG: TWaitForGraph);
    destructor Destroy; override;

    { Inicialização do Escalonador com a História Inicial }
    procedure LoadHistory(const AHistory: THistory);
    procedure Reset;

    { Controle de Execução }
    function StepForward: Boolean;
    procedure RunToEnd;

    { Consultas e Snapshots }
    function IsFinished: Boolean;
    function GetSnapshot: TSchedulerSnapshot;
    function GetHFString(IncludeValues: Boolean = False): String;
    function GetOriginalHIString(IncludeValues: Boolean = False): String;
    function GetRemainingHIString(IncludeValues: Boolean = False): String;

    { Propriedades }
    property VictimCriterion: TVictimCriterion read FVictimCriterion write FVictimCriterion;
    property StepCounter: Integer read FStepCounter;
    property DeadlocksResolved: Integer read FDeadlocksResolved;
    property TotalRollbacks: Integer read FTotalRollbacks;
    property OnStep: TOnStepEvent read FOnStep write FOnStep;
    property LogEntries: TStepLogArray read FLogEntries;
  end;

implementation

constructor TStrict2PLScheduler.Create(Database: TDatabase; LockManager: TLockManager;
  WFG: TWaitForGraph);
begin
  inherited Create;
  FDatabase := Database;
  FLockManager := LockManager;
  FWFG := WFG;
  FVictimCriterion := vcFewestOpsInHF; // Critério padrão recomendado: menor perda de trabalho
  FStepCounter := 0;
  FTxStartSequence := 0;
  FDeadlocksResolved := 0;
  FTotalRollbacks := 0;
  SetLength(FInitialHistory, 0);
  SetLength(FHIQueue, 0);
  SetLength(FFinalHistory, 0);
  SetLength(FTxControls, 0);
  SetLength(FLogEntries, 0);
end;

destructor TStrict2PLScheduler.Destroy;
begin
  SetLength(FInitialHistory, 0);
  SetLength(FHIQueue, 0);
  SetLength(FFinalHistory, 0);
  SetLength(FTxControls, 0);
  SetLength(FLogEntries, 0);
  inherited Destroy;
end;

function TStrict2PLScheduler.FindTxControlIndex(TxId: Integer): Integer;
var
  i: Integer;
begin
  for i := 0 to High(FTxControls) do
  begin
    if FTxControls[i].TxId = TxId then
      Exit(i);
  end;
  Result := -1;
end;

function TStrict2PLScheduler.EnsureTxControl(TxId: Integer): Integer;
var
  idx: Integer;
begin
  idx := FindTxControlIndex(TxId);
  if idx < 0 then
  begin
    idx := Length(FTxControls);
    SetLength(FTxControls, idx + 1);
    FTxControls[idx].TxId := TxId;
    FTxControls[idx].State := tsNotStarted;
    FTxControls[idx].StartOrder := 0;
    FTxControls[idx].RestartCount := 0;
    SetLength(FTxControls[idx].OriginalOps, 0);
    SetLength(FTxControls[idx].ExecutedOps, 0);
    SetLength(FTxControls[idx].DeferredOps, 0);
    FTxControls[idx].HasBlockedOp := False;
    FTxControls[idx].WaitingForItem := '';
    FTxControls[idx].WaitingForMode := lmNone;
  end;
  Result := idx;
end;

function TStrict2PLScheduler.GetTxMetrics(TxId: Integer; out OpsInHF: Integer;
  out LocksHeld: Integer; out StartOrder: Integer): Boolean;
var
  idx: Integer;
begin
  idx := FindTxControlIndex(TxId);
  if idx >= 0 then
  begin
    OpsInHF := Length(FTxControls[idx].ExecutedOps);
    LocksHeld := FLockManager.GetLockCountForTx(TxId);
    StartOrder := FTxControls[idx].StartOrder;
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

procedure TStrict2PLScheduler.AddToHF(const Op: TOperation);
var
  opCopy: TOperation;
  idx: Integer;
begin
  opCopy := Op;
  opCopy.ExecutionIndex := Length(FFinalHistory) + 1;

  SetLength(FFinalHistory, Length(FFinalHistory) + 1);
  FFinalHistory[High(FFinalHistory)] := opCopy;

  idx := FindTxControlIndex(Op.TxId);
  if idx >= 0 then
  begin
    SetLength(FTxControls[idx].ExecutedOps, Length(FTxControls[idx].ExecutedOps) + 1);
    FTxControls[idx].ExecutedOps[High(FTxControls[idx].ExecutedOps)] := opCopy;
  end;
end;

procedure TStrict2PLScheduler.RemoveTxFromHF(TxId: Integer);
var
  newHF: THistory;
  i, count: Integer;
  idx: Integer;
begin
  SetLength(newHF, 0);
  count := 0;
  for i := 0 to High(FFinalHistory) do
  begin
    if FFinalHistory[i].TxId <> TxId then
    begin
      SetLength(newHF, count + 1);
      newHF[count] := FFinalHistory[i];
      newHF[count].ExecutionIndex := count + 1;
      Inc(count);
    end;
  end;
  FFinalHistory := newHF;

  idx := FindTxControlIndex(TxId);
  if idx >= 0 then
    SetLength(FTxControls[idx].ExecutedOps, 0);
end;

procedure TStrict2PLScheduler.RequeueAbortedTxInHI(TxId: Integer);
var
  newQueue: THistory;
  i, count: Integer;
  idx: Integer;
begin
  idx := FindTxControlIndex(TxId);
  if idx < 0 then Exit;

  // 1. Remove qualquer operação não executada de TxId que já estivesse na fila HI
  SetLength(newQueue, 0);
  count := 0;
  for i := 0 to High(FHIQueue) do
  begin
    if FHIQueue[i].TxId <> TxId then
    begin
      SetLength(newQueue, count + 1);
      newQueue[count] := FHIQueue[i];
      Inc(count);
    end;
  end;

  // 2. Insere a sequência completa original da transação abortada no FINAL da HI
  for i := 0 to High(FTxControls[idx].OriginalOps) do
  begin
    SetLength(newQueue, count + 1);
    newQueue[count] := FTxControls[idx].OriginalOps[i];
    Inc(count);
  end;

  FHIQueue := newQueue;

  // 3. Limpa filas de operações retidas e estados
  SetLength(FTxControls[idx].DeferredOps, 0);
  FTxControls[idx].HasBlockedOp := False;
  FTxControls[idx].WaitingForItem := '';
  FTxControls[idx].WaitingForMode := lmNone;
  FTxControls[idx].State := tsNotStarted;
  Inc(FTxControls[idx].RestartCount);
end;

procedure TStrict2PLScheduler.LogStep(Kind: TStepActionKind; PrimaryTx: Integer;
  const Op: TOperation; const Msg, Details: String);
var
  logIdx: Integer;
  entry: TStepLogEntry;
begin
  Inc(FStepCounter);
  entry.StepNumber := FStepCounter;
  entry.Kind := Kind;
  entry.PrimaryTxId := PrimaryTx;
  entry.Op := Op;
  entry.Message := Msg;
  entry.Details := Details;

  logIdx := Length(FLogEntries);
  SetLength(FLogEntries, logIdx + 1);
  FLogEntries[logIdx] := entry;

  if Assigned(FOnStep) then
    FOnStep(entry, GetSnapshot);
end;

procedure TStrict2PLScheduler.LoadHistory(const AHistory: THistory);
var
  i, txIdx: Integer;
begin
  Reset;
  FInitialHistory := Copy(AHistory);
  FHIQueue := Copy(AHistory);

  // Registra as operações originais de cada transação para suportar abort fiel
  for i := 0 to High(AHistory) do
  begin
    txIdx := EnsureTxControl(AHistory[i].TxId);
    SetLength(FTxControls[txIdx].OriginalOps, Length(FTxControls[txIdx].OriginalOps) + 1);
    FTxControls[txIdx].OriginalOps[High(FTxControls[txIdx].OriginalOps)] := AHistory[i];

    // Garante que variáveis utilizadas existam no banco
    if AHistory[i].Item <> '' then
      FDatabase.EnsureVariable(AHistory[i].Item, 0);
  end;
end;

procedure TStrict2PLScheduler.Reset;
begin
  FStepCounter := 0;
  FTxStartSequence := 0;
  FDeadlocksResolved := 0;
  FTotalRollbacks := 0;
  SetLength(FHIQueue, 0);
  SetLength(FFinalHistory, 0);
  SetLength(FTxControls, 0);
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
  dummyOp: TOperation;
  txIdx: Integer;
begin
  Result := False;

  // Verifica se o Grafo de Espera contém ciclo de deadlock
  if not FWFG.DetectCycle(cycleNodes, cycleDesc) then
    Exit(False);

  Inc(FDeadlocksResolved);
  Inc(FTotalRollbacks);

  // 1. Registra no log a detecção do deadlock
  dummyOp.OpType := otAbort;
  dummyOp.TxId := 0;
  dummyOp.Item := '';
  dummyOp.Value := 0;
  dummyOp.HasExplicitValue := False;

  LogStep(sakDeadlockDetected, 0, dummyOp,
    Format('DEADLOCK DETECTADO: Ciclo de espera [%s]', [cycleDesc]),
    'O Grafo de Espera (WFG) identificou uma dependência circular intransponível.');

  // 2. Seleciona a vítima segundo o critério configurado
  victimTx := FWFG.SelectVictim(cycleNodes, FVictimCriterion, @GetTxMetrics, explanation);

  txIdx := FindTxControlIndex(victimTx);
  if txIdx >= 0 then
    FTxControls[txIdx].State := tsAborted;

  // 3. Rollback no Banco de Dados em Memória
  FDatabase.Rollback(victimTx, rolledBackVars);
  varsSummary := '';
  for i := 0 to High(rolledBackVars) do
  begin
    if varsSummary <> '' then varsSummary := varsSummary + ', ';
    varsSummary := varsSummary + rolledBackVars[i];
  end;
  if varsSummary = '' then varsSummary := 'Nenhuma escrita precisou ser desfeita';

  // 4. Retira da HF todas as operações da transação vítima
  RemoveTxFromHF(victimTx);

  // 5. Libera todos os locks detidos pela vítima
  FLockManager.ReleaseAllLocks(victimTx, releasedItems);

  // 6. Remove a vítima do Grafo de Espera
  FWFG.RemoveAllEdgesForTx(victimTx);

  // 7. Reinclui a transação vítima no final da HI
  RequeueAbortedTxInHI(victimTx);

  // 8. Registra o abort e o rollback no log
  dummyOp.TxId := victimTx;
  LogStep(sakVictimAbortedAndRolled, victimTx, dummyOp,
    Format('Vítima T%d abortada e revertida. Operações retiradas da HF e reinseridas no final da HI.', [victimTx]),
    Format('Critério aplicado: %s%sExplicação: %s%sRollback no BD: %s',
      [VictimCriterionToStr(FVictimCriterion), sLineBreak, explanation, sLineBreak, varsSummary]));

  // 9. Com os locks da vítima liberados, verifica se alguma transação em espera pode acordar
  WakeUpDelayedTransactions(releasedItems);

  Result := True;
end;

function TStrict2PLScheduler.WakeUpDelayedTransactions(const ReleasedItems: TStringDynArray): Boolean;
var
  i: Integer;
  item: String;
  grantedTx: Integer;
  grantedMode: TLockMode;
  grantedOp: TOperation;
  txIdx: Integer;
  wVal: Integer;
  anyWoken: Boolean;
begin
  anyWoken := False;

  for i := 0 to High(ReleasedItems) do
  begin
    item := ReleasedItems[i];

    // Tenta conceder o lock para os requisitantes na fila FIFO do item
    while FLockManager.TryGrantNextWaiter(item, grantedTx, grantedMode, grantedOp) do
    begin
      txIdx := FindTxControlIndex(grantedTx);
      if txIdx >= 0 then
      begin
        // Executa a operação que estava retida
        if grantedOp.OpType = otRead then
        begin
          FDatabase.Read(grantedTx, grantedOp.Item);
        end
        else if grantedOp.OpType = otWrite then
        begin
          if grantedOp.HasExplicitValue then
            wVal := FDatabase.Write(grantedTx, grantedOp.Item, grantedOp.Value)
          else
            wVal := FDatabase.WriteAuto(grantedTx, grantedOp.Item);
          grantedOp.Value := wVal;
          grantedOp.HasExplicitValue := True;
        end;

        // Adiciona à HF
        AddToHF(grantedOp);

        // Remove transação do estado DELAY
        FTxControls[txIdx].State := tsActive;
        FTxControls[txIdx].HasBlockedOp := False;
        FTxControls[txIdx].WaitingForItem := '';
        FTxControls[txIdx].WaitingForMode := lmNone;

        // Remove arestas de espera no WFG
        FWFG.RemoveEdgesFrom(grantedTx);

        LogStep(sakWakeUpAndExecute, grantedTx, grantedOp,
          Format('T%d DESBLOQUEADA: Lock %s em "%s" concedido! Operação %s executada e posta na HF.',
            [grantedTx, LockModeToStr(grantedMode), item, grantedOp.ToString(True)]),
          Format('A liberação do lock em "%s" permitiu desobstruir T%d da fila de espera.', [item, grantedTx]));

        anyWoken := True;

        // Se a transação tinha operações subsequentes retidas na fila, tenta executá-las
        ProcessDeferredQueueForTx(grantedTx);
      end;
    end;
  end;

  Result := anyWoken;
end;

function TStrict2PLScheduler.ProcessDeferredQueueForTx(TxId: Integer): Boolean;
var
  txIdx, count: Integer;
  op: TOperation;
  reqRes: TLockRequestResult;
  conflictTxIds: TIntegerDynArray;
  conflictModes: array of TLockMode;
  k: Integer;
  wVal: Integer;
  releasedItems: TStringDynArray;
begin
  Result := True;
  txIdx := FindTxControlIndex(TxId);
  if (txIdx < 0) or (FTxControls[txIdx].State <> tsActive) then Exit(False);

  // Executa enquanto houver operações subsequentes retidas e a transação permanecer ativa
  while (Length(FTxControls[txIdx].DeferredOps) > 0) and (FTxControls[txIdx].State = tsActive) do
  begin
    // Retira a primeira da fila interna da transação
    op := FTxControls[txIdx].DeferredOps[0];
    count := Length(FTxControls[txIdx].DeferredOps);
    for k := 0 to count - 2 do
      FTxControls[txIdx].DeferredOps[k] := FTxControls[txIdx].DeferredOps[k + 1];
    SetLength(FTxControls[txIdx].DeferredOps, count - 1);

    // Avalia a operação
    if op.OpType = otRead then
    begin
      SetLength(conflictModes, 10);
      reqRes := FLockManager.RequestLock(TxId, op.Item, lmShared, op, conflictTxIds, conflictModes);
      if reqRes in [lrrGranted, lrrAlreadyHeld] then
      begin
        FDatabase.Read(TxId, op.Item);
        AddToHF(op);
        LogStep(sakLockGrantedAndExecuted, TxId, op,
          Format('T%d executou operação retida %s -> Adicionada à HF.', [TxId, op.ToString]),
          'Transação desobstruída prosseguiu com sua próxima instrução.');
      end
      else
      begin
        // Conflito novamente: volta para DELAY
        FTxControls[txIdx].State := tsDelayed;
        FTxControls[txIdx].HasBlockedOp := True;
        FTxControls[txIdx].BlockedOp := op;
        FTxControls[txIdx].WaitingForItem := op.Item;
        FTxControls[txIdx].WaitingForMode := lmShared;
        FLockManager.EnqueueWait(TxId, op.Item, lmShared, op);
        for k := 0 to High(conflictTxIds) do
          FWFG.AddEdge(TxId, conflictTxIds[k], op.Item, lmShared, conflictModes[k]);
        LogStep(sakDelayConflict, TxId, op,
          Format('T%d bloqueou novamente em %s -> DELAY.', [TxId, op.ToString]),
          'Operação subsequente encontrou novo conflito de lock.');
        CheckAndResolveDeadlock;
        Break;
      end;
    end
    else if op.OpType = otWrite then
    begin
      SetLength(conflictModes, 10);
      reqRes := FLockManager.RequestLock(TxId, op.Item, lmExclusive, op, conflictTxIds, conflictModes);
      if reqRes in [lrrGranted, lrrAlreadyHeld, lrrUpgraded] then
      begin
        if op.HasExplicitValue then
          wVal := FDatabase.Write(TxId, op.Item, op.Value)
        else
          wVal := FDatabase.WriteAuto(TxId, op.Item);
        op.Value := wVal;
        op.HasExplicitValue := True;
        AddToHF(op);
        LogStep(sakLockGrantedAndExecuted, TxId, op,
          Format('T%d executou operação retida %s -> Adicionada à HF.', [TxId, op.ToString(True)]),
          'Escrita subsequente concluída.');
      end
      else
      begin
        FTxControls[txIdx].State := tsDelayed;
        FTxControls[txIdx].HasBlockedOp := True;
        FTxControls[txIdx].BlockedOp := op;
        FTxControls[txIdx].WaitingForItem := op.Item;
        FTxControls[txIdx].WaitingForMode := lmExclusive;
        FLockManager.EnqueueWait(TxId, op.Item, lmExclusive, op);
        for k := 0 to High(conflictTxIds) do
          FWFG.AddEdge(TxId, conflictTxIds[k], op.Item, lmExclusive, conflictModes[k]);
        LogStep(sakDelayConflict, TxId, op,
          Format('T%d bloqueou novamente em %s -> DELAY.', [TxId, op.ToString]),
          'Escrita subsequente encontrou conflito de lock.');
        CheckAndResolveDeadlock;
        Break;
      end;
    end
    else if op.OpType = otCommit then
    begin
      // Commit
      AddToHF(op);
      FTxControls[txIdx].State := tsCommitted;
      FDatabase.Commit(TxId);
      FLockManager.ReleaseAllLocks(TxId, releasedItems);
      FWFG.RemoveAllEdgesForTx(TxId);
      LogStep(sakCommitAndRelease, TxId, op,
        Format('COMMIT T%d: Operação retida c%d executada. Locks liberados.', [TxId, TxId]),
        Format('Transação T%d comitou. Locks liberados nos itens: %d.', [TxId, Length(releasedItems)]));
      WakeUpDelayedTransactions(releasedItems);
      Break;
    end;
  end;
end;

function TStrict2PLScheduler.StepForward: Boolean;
var
  op: TOperation;
  txIdx, i, k: Integer;
  reqRes: TLockRequestResult;
  conflictTxIds: TIntegerDynArray;
  conflictModes: array of TLockMode;
  wVal: Integer;
  releasedItems: TStringDynArray;
  conflictsStr: String;
begin
  FillChar(op, SizeOf(op), 0);
  if IsFinished then
  begin
    LogStep(sakSimulationFinished, 0, op,
      'SIMULAÇÃO CONCLUÍDA: Todas as transações foram comitadas e a HF está completa.',
      Format('Total de operações na HF: %d | Deadlocks tratados: %d',
        [Length(FFinalHistory), FDeadlocksResolved]));
    Exit(False);
  end;

  // Se não há operações na fila HI mas há transações em DELAY, verifica se há deadlock residual
  if Length(FHIQueue) = 0 then
  begin
    if CheckAndResolveDeadlock then
      Exit(True);

    // Se não há deadlocks e HI está vazia, terminou
    Exit(False);
  end;

  // Retira a próxima operação da fila da HI
  op := FHIQueue[0];
  for i := 0 to High(FHIQueue) - 1 do
    FHIQueue[i] := FHIQueue[i + 1];
  SetLength(FHIQueue, Length(FHIQueue) - 1);

  txIdx := EnsureTxControl(op.TxId);

  // Registra momento de início da transação se for sua primeira operação
  if FTxControls[txIdx].State = tsNotStarted then
  begin
    Inc(FTxStartSequence);
    FTxControls[txIdx].StartOrder := FTxStartSequence;
    FTxControls[txIdx].State := tsActive;
  end;

  // CASO A: A transação já está em DELAY aguardando liberação de lock anterior
  if FTxControls[txIdx].State = tsDelayed then
  begin
    // Operações de uma mesma transação devem ser estritamente sequenciais!
    // A nova operação fica retida na fila interna da transação até ela ser desbloqueada.
    SetLength(FTxControls[txIdx].DeferredOps, Length(FTxControls[txIdx].DeferredOps) + 1);
    FTxControls[txIdx].DeferredOps[High(FTxControls[txIdx].DeferredOps)] := op;

    LogStep(sakDelayQueueSubsequent, op.TxId, op,
      Format('Operação %s RETIDA na fila de T%d pois a transação está em DELAY.',
        [op.ToString, op.TxId]),
      Format('T%d está bloqueada aguardando lock em "%s". A operação %s aguarda sua vez.',
        [op.TxId, FTxControls[txIdx].WaitingForItem, op.ToString]));
    Exit(True);
  end;

  // CASO B: Transação Ativa executando Leitura (r)
  if op.OpType = otRead then
  begin
    SetLength(conflictModes, 10);
    reqRes := FLockManager.RequestLock(op.TxId, op.Item, lmShared, op, conflictTxIds, conflictModes);

    if reqRes in [lrrGranted, lrrAlreadyHeld] then
    begin
      FDatabase.Read(op.TxId, op.Item);
      AddToHF(op);

      if reqRes = lrrGranted then
        LogStep(sakLockGrantedAndExecuted, op.TxId, op,
          Format('Lock Compartilhado S(%s) CONCEDIDO para T%d. %s executada e posta na HF.',
            [op.Item, op.TxId, op.ToString]),
          Format('Protocolo 2PL Strict: Leitura autorizada no dado "%s".', [op.Item]))
      else
        LogStep(sakLockAlreadyHeld, op.TxId, op,
          Format('T%d já possuía lock em "%s". %s executada e posta na HF.',
            [op.TxId, op.Item, op.ToString]),
          'Nenhuma alteração de bloqueio necessária.');
      Exit(True);
    end
    else
    begin
      // Conflito: transação entra em DELAY
      FTxControls[txIdx].State := tsDelayed;
      FTxControls[txIdx].HasBlockedOp := True;
      FTxControls[txIdx].BlockedOp := op;
      FTxControls[txIdx].WaitingForItem := op.Item;
      FTxControls[txIdx].WaitingForMode := lmShared;

      FLockManager.EnqueueWait(op.TxId, op.Item, lmShared, op);

      conflictsStr := '';
      for k := 0 to High(conflictTxIds) do
      begin
        FWFG.AddEdge(op.TxId, conflictTxIds[k], op.Item, lmShared, conflictModes[k]);
        if conflictsStr <> '' then conflictsStr := conflictsStr + ', ';
        conflictsStr := conflictsStr + Format('T%d(%s)', [conflictTxIds[k], LockModeToStr(conflictModes[k])]);
      end;

      LogStep(sakDelayConflict, op.TxId, op,
        Format('CONFLITO: T%d solicitou S(%s), mas "%s" está retido por [%s] -> T%d entra em DELAY.',
          [op.TxId, op.Item, op.Item, conflictsStr, op.TxId]),
        Format('Arestas adicionadas ao Grafo de Espera. Operação %s aguardando liberação.', [op.ToString]));

      CheckAndResolveDeadlock;
      Exit(True);
    end;
  end;

  // CASO C: Transação Ativa executando Escrita (w)
  if op.OpType = otWrite then
  begin
    SetLength(conflictModes, 10);
    reqRes := FLockManager.RequestLock(op.TxId, op.Item, lmExclusive, op, conflictTxIds, conflictModes);

    if reqRes in [lrrGranted, lrrAlreadyHeld, lrrUpgraded] then
    begin
      if op.HasExplicitValue then
        wVal := FDatabase.Write(op.TxId, op.Item, op.Value)
      else
        wVal := FDatabase.WriteAuto(op.TxId, op.Item);
      op.Value := wVal;
      op.HasExplicitValue := True;

      AddToHF(op);

      if reqRes = lrrUpgraded then
        LogStep(sakLockUpgradeGranted, op.TxId, op,
          Format('UPGRADE DE LOCK: T%d elevou S(%s) para X(%s). %s executada e posta na HF.',
            [op.TxId, op.Item, op.Item, op.ToString(True)]),
          Format('T%d era o único detentor de S(%s); upgrade exclusivo autorizado.', [op.TxId, op.Item]))
      else if reqRes = lrrGranted then
        LogStep(sakLockGrantedAndExecuted, op.TxId, op,
          Format('Lock Exclusivo X(%s) CONCEDIDO para T%d. %s executada e posta na HF.',
            [op.Item, op.TxId, op.ToString(True)]),
          Format('Dado "%s" atualizado para %d no banco de dados em memória.', [op.Item, wVal]))
      else
        LogStep(sakLockAlreadyHeld, op.TxId, op,
          Format('T%d já possuía lock exclusivo em "%s". %s executada e posta na HF.',
            [op.TxId, op.Item, op.ToString(True)]),
          Format('Dado "%s" atualizado para %d.', [op.Item, wVal]));
      Exit(True);
    end
    else
    begin
      // Conflito de escrita: coloca em DELAY
      FTxControls[txIdx].State := tsDelayed;
      FTxControls[txIdx].HasBlockedOp := True;
      FTxControls[txIdx].BlockedOp := op;
      FTxControls[txIdx].WaitingForItem := op.Item;
      FTxControls[txIdx].WaitingForMode := lmExclusive;

      FLockManager.EnqueueWait(op.TxId, op.Item, lmExclusive, op);

      conflictsStr := '';
      for k := 0 to High(conflictTxIds) do
      begin
        FWFG.AddEdge(op.TxId, conflictTxIds[k], op.Item, lmExclusive, conflictModes[k]);
        if conflictsStr <> '' then conflictsStr := conflictsStr + ', ';
        conflictsStr := conflictsStr + Format('T%d(%s)', [conflictTxIds[k], LockModeToStr(conflictModes[k])]);
      end;

      LogStep(sakDelayConflict, op.TxId, op,
        Format('CONFLITO: T%d solicitou X(%s), mas há bloqueios incompatíveis com [%s] -> T%d entra em DELAY.',
          [op.TxId, op.Item, conflictsStr, op.TxId]),
        Format('Arestas de espera adicionadas ao WFG. Operação %s retida.', [op.ToString]));

      CheckAndResolveDeadlock;
      Exit(True);
    end;
  end;

  // CASO D: Transação executando Commit (c)
  if op.OpType = otCommit then
  begin
    // 1. Coloca o commit na HF
    AddToHF(op);

    // 2. Marca a transação como Comitted
    FTxControls[txIdx].State := tsCommitted;

    // 3. Efetiva dados no banco
    FDatabase.Commit(op.TxId);

    // 4. Strict 2PL: Libera TODOS os locks da transação
    FLockManager.ReleaseAllLocks(op.TxId, releasedItems);

    // 5. Remove transação do WFG
    FWFG.RemoveAllEdgesForTx(op.TxId);

    LogStep(sakCommitAndRelease, op.TxId, op,
      Format('COMMIT T%d: c%d adicionado à HF. Todos os locks de T%d foram LIBERADOS (%d itens).',
        [op.TxId, op.TxId, op.TxId, Length(releasedItems)]),
      Format('Protocolo 2PL Strict: Locks mantidos até o commit foram liberados. Avaliando transações em DELAY...', []));

    // 6. Verifica transações em DELAY que aguardavam estes itens
    WakeUpDelayedTransactions(releasedItems);
    Exit(True);
  end;

  Result := True;
end;

procedure TStrict2PLScheduler.RunToEnd;
var
  maxSteps, steps: Integer;
begin
  maxSteps := 50000;
  steps := 0;
  while (not IsFinished) and (steps < maxSteps) do
  begin
    Inc(steps);
    if not StepForward then
      Break;
  end;
end;

function TStrict2PLScheduler.IsFinished: Boolean;
var
  i: Integer;
begin
  // Se ainda há operações na fila da HI, não finalizou
  if Length(FHIQueue) > 0 then
    Exit(False);

  // Se há alguma transação com operações retidas em sua fila interna, não finalizou
  for i := 0 to High(FTxControls) do
  begin
    if Length(FTxControls[i].DeferredOps) > 0 then
      Exit(False);
    if FTxControls[i].State = tsDelayed then
      Exit(False);
  end;

  Result := True;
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
    Result.CurrentActionMessage := 'Simulador pronto para execução.';
    Result.CurrentActionDetails := '';
    Result.LastActionKind := sakSimulationFinished;
  end;

  Result.InitialHistoryRemaining := FHIQueue;
  Result.FinalHistory := FFinalHistory;
  Result.FormattedLockTable := FLockManager.GetFormattedLockTable;
  Result.FormattedWFG := FWFG.GetFormattedGraph;
  Result.FormattedDatabase := FDatabase.GetVariablesFormatted;
  Result.Transactions := FTxControls;
  Result.IsFinished := IsFinished;
  Result.DeadlocksResolved := FDeadlocksResolved;
  Result.TotalRollbacks := FTotalRollbacks;
end;

function TStrict2PLScheduler.GetHFString(IncludeValues: Boolean): String;
begin
  Result := HistoryToString(FFinalHistory, IncludeValues);
end;

function TStrict2PLScheduler.GetOriginalHIString(IncludeValues: Boolean): String;
begin
  Result := HistoryToString(FInitialHistory, IncludeValues);
end;

function TStrict2PLScheduler.GetRemainingHIString(IncludeValues: Boolean): String;
begin
  Result := HistoryToString(FHIQueue, IncludeValues);
end;

end.
