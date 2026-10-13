{=============================================================================
  Unidade: uTypes
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Definições de tipos, registros, enumerações e rotinas utilitárias
             para operações, transações, locks, banco de dados e grafos.
=============================================================================}
unit uTypes;

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

interface

uses
  SysUtils, Classes;

type
  { Tipos de Operação em uma Transação }
  TOpType = (otRead, otWrite, otCommit, otAbort);

  { Modos de Bloqueio (Lock) no protocolo 2PL }
  TLockMode = (lmNone, lmShared, lmExclusive);

  { Estados de uma Transação no Escalonador }
  TTransactionState = (
    tsNotStarted,   { Ainda não iniciou nenhuma operação }
    tsActive,       { Em execução normal, possui ou aguarda operações }
    tsDelayed,      { Bloqueada aguardando concessão de lock (em espera) }
    tsCommitted,    { Finalizada com sucesso (locks liberados) }
    tsAborted       { Abortada devido a deadlock (em processo de reinício) }
  );

  { Critério para seleção da vítima em caso de Deadlock }
  TVictimCriterion = (
    vcFewestOpsInHF,        { Vítima com menor número de operações já na HF (Menor trabalho perdido) }
    vcYoungestTx,           { Transação mais jovem (ID mais alto ou início mais tardio) }
    vcOldestTx,             { Transação mais antiga (ID mais baixo ou início mais cedo) }
    vcMostRecentRequester,  { Transação que acabou de fazer a requisição que fechou o ciclo }
    vcFewestLocksHeld       { Transação com menor quantidade de locks detidos }
  );

  { Tipos de Arrays Dinâmicos Comuns }
  TIntegerDynArray = array of Integer;
  TStringDynArray = array of String;

  { Representação de uma Operação individual (r, w, c, a) }
  TOperation = record
    OpType: TOpType;          { Tipo: Leitura, Escrita, Commit, Abort }
    TxId: Integer;            { Identificador numérico da transação (ex: 1 para T1) }
    Item: String;             { Item de dado / variável (ex: 'x', 'y') - vazio se Commit/Abort }
    Value: Integer;           { Valor a ser escrito (no caso de w) }
    HasExplicitValue: Boolean;{ Indica se o valor foi informado explicitamente }
    OriginalIndex: Integer;   { Posição ordinal original na História Inicial (HI) }
    ExecutionIndex: Integer;  { Ordem em que foi efetivamente executada e posta na HF }
    function ToString(IncludeValue: Boolean = False): String;
    function ToDetailedString: String;
  end;

  { Array dinâmico de Operações que compõe uma História (HI ou HF) }
  THistory = array of TOperation;

  { Detentor de um Lock na Tabela de Locks }
  TLockHolder = record
    TxId: Integer;
    Mode: TLockMode;
  end;
  TLockHolderArray = array of TLockHolder;

  { Requisição em espera na fila de um item de dado }
  TLockWaitRequest = record
    TxId: Integer;
    RequestedMode: TLockMode;
    Op: TOperation;
    Timestamp: Int64;
  end;
  TLockWaitRequestArray = array of TLockWaitRequest;

  { Registro de alteração de dado para Rollback (Undo Log) }
  TUndoRecord = record
    TxId: Integer;
    Item: String;
    OldValue: Integer;
    NewValue: Integer;
  end;
  TUndoRecordArray = array of TUndoRecord;

  { Informações de diagnóstico sobre um passo do escalonador }
  TStepActionKind = (
    sakLockGrantedAndExecuted, { Lock concedido e operação colocada na HF }
    sakLockAlreadyHeld,        { Lock já detido pela transação, operação executada }
    sakLockUpgradeGranted,     { Upgrade de S para X concedido com sucesso }
    sakDelayConflict,          { Conflito de lock: transação colocada em DELAY }
    sakDelayQueueSubsequent,   { Operação subsequente retida pois transação já estava em DELAY }
    sakCommitAndRelease,       { Commit executado, locks liberados, colocada na HF }
    sakWakeUpAndExecute,       { Transação retirada do DELAY e operação colocada na HF }
    sakDeadlockDetected,       { Ciclo de deadlock detectado no grafo de espera }
    sakVictimAbortedAndRolled, { Transação vítima abortada, HF revertida, reinserida na HI }
    sakSimulationFinished      { Simulação concluída com sucesso }
  );

  TStepLogEntry = record
    StepNumber: Integer;
    Kind: TStepActionKind;
    PrimaryTxId: Integer;
    Op: TOperation;
    Message: String;
    Details: String;
  end;
  TStepLogArray = array of TStepLogEntry;

{ Funções auxiliares de conversão para String }
function OpTypeToStr(Op: TOpType): String;
function StrToOpType(const S: String): TOpType;
function LockModeToStr(Mode: TLockMode): String;
function TxStateToStr(State: TTransactionState): String;
function VictimCriterionToStr(Crit: TVictimCriterion): String;
function VictimCriterionDescription(Crit: TVictimCriterion): String;
function HistoryToString(const H: THistory; IncludeValues: Boolean = False): String;

implementation

function OpTypeToStr(Op: TOpType): String;
begin
  case Op of
    otRead:   Result := 'r';
    otWrite:  Result := 'w';
    otCommit: Result := 'c';
    otAbort:  Result := 'a';
  end;
end;

function StrToOpType(const S: String): TOpType;
var
  Low: String;
begin
  Low := LowerCase(Trim(S));
  if (Low = 'r') or (Low = 'read') then Result := otRead
  else if (Low = 'w') or (Low = 'write') then Result := otWrite
  else if (Low = 'c') or (Low = 'commit') then Result := otCommit
  else if (Low = 'a') or (Low = 'abort') then Result := otAbort
  else
    raise Exception.CreateFmt('Tipo de operação desconhecido: "%s"', [S]);
end;

function LockModeToStr(Mode: TLockMode): String;
begin
  case Mode of
    lmNone:      Result := 'None';
    lmShared:    Result := 'S (Compartilhado)';
    lmExclusive: Result := 'X (Exclusivo)';
  end;
end;

function TxStateToStr(State: TTransactionState): String;
begin
  case State of
    tsNotStarted: Result := 'NÃO INICIADA';
    tsActive:     Result := 'ATIVA';
    tsDelayed:    Result := 'DELAY (AGUARDANDO)';
    tsCommitted:  Result := 'COMMITTED';
    tsAborted:    Result := 'ABORTADA (REINICIANDO)';
  end;
end;

function VictimCriterionToStr(Crit: TVictimCriterion): String;
begin
  case Crit of
    vcFewestOpsInHF:       Result := 'Menor número de operações na HF';
    vcYoungestTx:          Result := 'Transação mais jovem (ID mais alto)';
    vcOldestTx:            Result := 'Transação mais antiga (ID mais baixo)';
    vcMostRecentRequester: Result := 'Transação solicitante mais recente';
    vcFewestLocksHeld:     Result := 'Transação com menos locks detidos';
  end;
end;

function VictimCriterionDescription(Crit: TVictimCriterion): String;
begin
  case Crit of
    vcFewestOpsInHF:
      Result := 'Escolhe a transação do ciclo com menos operações já gravadas na HF, ' +
                'minimizando o trabalho computacional perdido e o custo de rollback.';
    vcYoungestTx:
      Result := 'Escolhe a transação que iniciou mais recentemente (ou maior TxId), ' +
                'seguindo o princípio de priorizar transações mais antigas (Wait-Die / Wound-Wait).';
    vcOldestTx:
      Result := 'Escolhe a transação mais antiga do ciclo para ser abortada.';
    vcMostRecentRequester:
      Result := 'Escolhe a transação cuja requisição de lock provocou o fechamento do ciclo de espera.';
    vcFewestLocksHeld:
      Result := 'Escolhe a transação que possui a menor quantidade de bloqueios retidos na tabela de locks.';
  end;
end;

function TOperation.ToString(IncludeValue: Boolean): String;
begin
  case OpType of
    otRead:
      Result := Format('r%d(%s)', [TxId, Item]);
    otWrite:
      if IncludeValue and HasExplicitValue then
        Result := Format('w%d(%s,%d)', [TxId, Item, Value])
      else
        Result := Format('w%d(%s)', [TxId, Item]);
    otCommit:
      Result := Format('c%d', [TxId]);
    otAbort:
      Result := Format('a%d', [TxId]);
  end;
end;

function TOperation.ToDetailedString: String;
begin
  case OpType of
    otRead:
      Result := Format('T%d: Leitura em "%s"', [TxId, Item]);
    otWrite:
      if HasExplicitValue then
        Result := Format('T%d: Escrita em "%s" (novo valor = %d)', [TxId, Item, Value])
      else
        Result := Format('T%d: Escrita em "%s"', [TxId, Item]);
    otCommit:
      Result := Format('T%d: Commit', [TxId]);
    otAbort:
      Result := Format('T%d: Abort (Rollback)', [TxId]);
  end;
end;

function HistoryToString(const H: THistory; IncludeValues: Boolean): String;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(H) do
  begin
    if Result <> '' then
      Result := Result + ' ';
    Result := Result + H[i].ToString(IncludeValues);
  end;
end;

end.
