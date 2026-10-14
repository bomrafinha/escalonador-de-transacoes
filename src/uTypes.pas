{=============================================================================
  Unidade: uTypes
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Modelagem Orientada a Objetos (OO) das entidades fundamentais:
             Operações polimórficas (TOperation, TReadOperation, TWriteOperation,
             TCommitOperation, TAbortOperation), Coleção de Histórias (THistory),
             e Tipos/Enumerações de controle do escalonador.
             Totalmente compatível com Lazarus IDE e Free Pascal Compiler.
=============================================================================}
unit uTypes;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Contnrs;

type
  { Tipos de Operação em uma Transação }
  TOpType = (otRead, otWrite, otCommit, otAbort);

  { Modos de Bloqueio (Lock) no protocolo 2PL }
  TLockMode = (lmNone, lmShared, lmExclusive);

  { Estados de uma Transação no Escalonador }
  TTransactionState = (
    tsNotStarted,   { Ainda não iniciou nenhuma operação }
    tsActive,       { Em execução normal }
    tsDelayed,      { Bloqueada aguardando concessão de lock (em espera) }
    tsCommitted,    { Finalizada com sucesso (locks liberados) }
    tsAborted       { Abortada devido a deadlock (em processo de reinício) }
  );

  { Critério para seleção da vítima em caso de Deadlock }
  TVictimCriterion = (
    vcFewestOpsInHF,        { Vítima com menor número de operações já na HF (Menor perda) }
    vcYoungestTx,           { Transação mais jovem (ID mais alto ou início mais tardio) }
    vcOldestTx,             { Transação mais antiga (ID mais baixo ou início mais cedo) }
    vcMostRecentRequester,  { Transação que fez a requisição que fechou o ciclo }
    vcFewestLocksHeld       { Transação com menor quantidade de locks detidos }
  );

  { Tipos de Arrays Dinâmicos Auxiliares }
  TIntegerDynArray = array of Integer;
  TStringDynArray = array of String;

  { ========================================================================= }
  { HIERARQUIA ORIENTADA A OBJETOS: EXCEÇÕES DO SIMULADOR                     }
  { ========================================================================= }

  { Classe Base de Exceção do Simulador }
  ESimulatorException = class(Exception);

  { Exceção de Análise Sintática / Parser de Histórias }
  EParserException = class(ESimulatorException)
  private
    FToken: String;
    FPosition: Integer;
  public
    constructor CreateWithToken(const AMsg, AToken: String; APos: Integer);
    property Token: String read FToken;
    property Position: Integer read FPosition;
  end;

  { Exceções de Gerenciamento de Bloqueios (Lock Manager) }
  ELockException = class(ESimulatorException);

  { Exceção de Detecção e Resolução de Deadlock }
  EDeadlockException = class(ESimulatorException)
  private
    FCycleDescription: String;
    FVictimTxId: Integer;
  public
    constructor CreateWithCycle(const AMsg, ACycleDesc: String; AVictimId: Integer);
    property CycleDescription: String read FCycleDescription;
    property VictimTxId: Integer read FVictimTxId;
  end;

  { Exceções de Banco de Dados e Persistência }
  EDatabaseException = class(ESimulatorException);

  { Exceções de Estado e Execução de Transações }
  ETransactionException = class(ESimulatorException);

  { ========================================================================= }
  { HIERARQUIA ORIENTADA A OBJETOS: OPERAÇÕES (Polimorfismo e Herança)        }
  { ========================================================================= }

  { Classe Base Abstrata para Operações Transacionais }
  TOperation = class
  protected
    FTxId: Integer;
    FItem: String;
    FOriginalIndex: Integer;
    FExecutionIndex: Integer;
  public
    constructor Create(ATxId: Integer; const AItem: String = ''); virtual;

    { Métodos Virtuais Polimórficos }
    function GetOpType: TOpType; virtual; abstract;
    function ToString(IncludeValue: Boolean = False): String; reintroduce; overload; virtual; abstract;
    function ToDetailedString: String; virtual; abstract;
    function RequiredLockMode: TLockMode; virtual; abstract;
    function Clone: TOperation; virtual; abstract;

    { Propriedades }
    property TxId: Integer read FTxId write FTxId;
    property Item: String read FItem write FItem;
    property OriginalIndex: Integer read FOriginalIndex write FOriginalIndex;
    property ExecutionIndex: Integer read FExecutionIndex write FExecutionIndex;
  end;

  { Operação de Leitura: r_i(x) }
  TReadOperation = class(TOperation)
  public
    function GetOpType: TOpType; override;
    function ToString(IncludeValue: Boolean = False): String; override;
    function ToDetailedString: String; override;
    function RequiredLockMode: TLockMode; override;
    function Clone: TOperation; override;
  end;

  { Operação de Escrita: w_i(x) ou w_i(x, valor) }
  TWriteOperation = class(TOperation)
  private
    FValue: Integer;
    FHasExplicitValue: Boolean;
  public
    constructor Create(ATxId: Integer; const AItem: String; AValue: Integer; AHasExplicit: Boolean); reintroduce; overload;
    constructor Create(ATxId: Integer; const AItem: String); reintroduce; overload;

    function GetOpType: TOpType; override;
    function ToString(IncludeValue: Boolean = False): String; override;
    function ToDetailedString: String; override;
    function RequiredLockMode: TLockMode; override;
    function Clone: TOperation; override;

    property Value: Integer read FValue write FValue;
    property HasExplicitValue: Boolean read FHasExplicitValue write FHasExplicitValue;
  end;

  { Operação de Commit: c_i }
  TCommitOperation = class(TOperation)
  public
    constructor Create(ATxId: Integer); reintroduce;
    function GetOpType: TOpType; override;
    function ToString(IncludeValue: Boolean = False): String; override;
    function ToDetailedString: String; override;
    function RequiredLockMode: TLockMode; override;
    function Clone: TOperation; override;
  end;

  { Operação de Abort: a_i }
  TAbortOperation = class(TOperation)
  public
    constructor Create(ATxId: Integer); reintroduce;
    function GetOpType: TOpType; override;
    function ToString(IncludeValue: Boolean = False): String; override;
    function ToDetailedString: String; override;
    function RequiredLockMode: TLockMode; override;
    function Clone: TOperation; override;
  end;

  { ========================================================================= }
  { CLASSE ORIENTADA A OBJETOS: COLEÇÃO HISTÓRIA (THistory)                    }
  { ========================================================================= }
  THistory = class
  private
    FList: TObjectList;
    function GetOperation(Index: Integer): TOperation;
    function GetCount: Integer;
  public
    constructor Create(AOwnsObjects: Boolean = True);
    destructor Destroy; override;

    procedure Add(AOp: TOperation);
    procedure Insert(Index: Integer; AOp: TOperation);
    function PopFront: TOperation;
    function ExtractAt(Index: Integer): TOperation;
    procedure RemoveByTxId(ATxId: Integer);
    procedure Clear;
    function Clone: THistory;
    function ToString(IncludeValues: Boolean = False): String; reintroduce;

    property Count: Integer read GetCount;
    property Operations[Index: Integer]: TOperation read GetOperation; default;
    property List: TObjectList read FList;
  end;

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
    OpString: String;
    Message: String;
    Details: String;
  end;
  TStepLogArray = array of TStepLogEntry;

{ Funções auxiliares de formatação }
function OpTypeToStr(Op: TOpType): String;
function LockModeToStr(Mode: TLockMode): String;
function TxStateToStr(State: TTransactionState): String;
function StepActionKindToStr(Kind: TStepActionKind): String;
function VictimCriterionToStr(Crit: TVictimCriterion): String;
function VictimCriterionDescription(Crit: TVictimCriterion): String;

implementation

{$WARN 5024 OFF} // Desativa hints de parâmetros intencionalmente não utilizados em métodos polimórficos de TOperation

{ EParserException }

constructor EParserException.CreateWithToken(const AMsg, AToken: String; APos: Integer);
begin
  inherited Create(AMsg);
  FToken := AToken;
  FPosition := APos;
end;

{ EDeadlockException }

constructor EDeadlockException.CreateWithCycle(const AMsg, ACycleDesc: String; AVictimId: Integer);
begin
  inherited Create(AMsg);
  FCycleDescription := ACycleDesc;
  FVictimTxId := AVictimId;
end;

{ TOperation }

constructor TOperation.Create(ATxId: Integer; const AItem: String);
begin
  inherited Create;
  FTxId := ATxId;
  FItem := AItem;
  FOriginalIndex := -1;
  FExecutionIndex := -1;
end;

{ TReadOperation }

function TReadOperation.GetOpType: TOpType;
begin
  Result := otRead;
end;

function TReadOperation.ToString(IncludeValue: Boolean): String;
begin
  Result := Format('r%d(%s)', [FTxId, FItem]);
end;

function TReadOperation.ToDetailedString: String;
begin
  Result := Format('T%d: Leitura em "%s"', [FTxId, FItem]);
end;

function TReadOperation.RequiredLockMode: TLockMode;
begin
  Result := lmShared;
end;

function TReadOperation.Clone: TOperation;
var
  c: TReadOperation;
begin
  c := TReadOperation.Create(FTxId, FItem);
  c.OriginalIndex := FOriginalIndex;
  c.ExecutionIndex := FExecutionIndex;
  Result := c;
end;

{ TWriteOperation }

constructor TWriteOperation.Create(ATxId: Integer; const AItem: String; AValue: Integer; AHasExplicit: Boolean);
begin
  inherited Create(ATxId, AItem);
  FValue := AValue;
  FHasExplicitValue := AHasExplicit;
end;

constructor TWriteOperation.Create(ATxId: Integer; const AItem: String);
begin
  inherited Create(ATxId, AItem);
  FValue := 0;
  FHasExplicitValue := False;
end;

function TWriteOperation.GetOpType: TOpType;
begin
  Result := otWrite;
end;

function TWriteOperation.ToString(IncludeValue: Boolean): String;
begin
  if IncludeValue and FHasExplicitValue then
    Result := Format('w%d(%s,%d)', [FTxId, FItem, FValue])
  else
    Result := Format('w%d(%s)', [FTxId, FItem]);
end;

function TWriteOperation.ToDetailedString: String;
begin
  if FHasExplicitValue then
    Result := Format('T%d: Escrita em "%s" (novo valor = %d)', [FTxId, FItem, FValue])
  else
    Result := Format('T%d: Escrita em "%s"', [FTxId, FItem]);
end;

function TWriteOperation.RequiredLockMode: TLockMode;
begin
  Result := lmExclusive;
end;

function TWriteOperation.Clone: TOperation;
var
  c: TWriteOperation;
begin
  c := TWriteOperation.Create(FTxId, FItem, FValue, FHasExplicitValue);
  c.OriginalIndex := FOriginalIndex;
  c.ExecutionIndex := FExecutionIndex;
  Result := c;
end;

{ TCommitOperation }

constructor TCommitOperation.Create(ATxId: Integer);
begin
  inherited Create(ATxId, '');
end;

function TCommitOperation.GetOpType: TOpType;
begin
  Result := otCommit;
end;

function TCommitOperation.ToString(IncludeValue: Boolean): String;
begin
  Result := Format('c%d', [FTxId]);
end;

function TCommitOperation.ToDetailedString: String;
begin
  Result := Format('T%d: Commit', [FTxId]);
end;

function TCommitOperation.RequiredLockMode: TLockMode;
begin
  Result := lmNone;
end;

function TCommitOperation.Clone: TOperation;
var
  c: TCommitOperation;
begin
  c := TCommitOperation.Create(FTxId);
  c.OriginalIndex := FOriginalIndex;
  c.ExecutionIndex := FExecutionIndex;
  Result := c;
end;

{ TAbortOperation }

constructor TAbortOperation.Create(ATxId: Integer);
begin
  inherited Create(ATxId, '');
end;

function TAbortOperation.GetOpType: TOpType;
begin
  Result := otAbort;
end;

function TAbortOperation.ToString(IncludeValue: Boolean): String;
begin
  Result := Format('a%d', [FTxId]);
end;

function TAbortOperation.ToDetailedString: String;
begin
  Result := Format('T%d: Abort (Rollback)', [FTxId]);
end;

function TAbortOperation.RequiredLockMode: TLockMode;
begin
  Result := lmNone;
end;

function TAbortOperation.Clone: TOperation;
var
  c: TAbortOperation;
begin
  c := TAbortOperation.Create(FTxId);
  c.OriginalIndex := FOriginalIndex;
  c.ExecutionIndex := FExecutionIndex;
  Result := c;
end;

{ THistory }

constructor THistory.Create(AOwnsObjects: Boolean);
begin
  inherited Create;
  FList := TObjectList.Create(AOwnsObjects);
end;

destructor THistory.Destroy;
begin
  FList.Free;
  inherited Destroy;
end;

function THistory.GetOperation(Index: Integer): TOperation;
begin
  Result := TOperation(FList[Index]);
end;

function THistory.GetCount: Integer;
begin
  Result := FList.Count;
end;

procedure THistory.Add(AOp: TOperation);
begin
  FList.Add(AOp);
end;

procedure THistory.Insert(Index: Integer; AOp: TOperation);
begin
  FList.Insert(Index, AOp);
end;

function THistory.PopFront: TOperation;
begin
  if FList.Count = 0 then Exit(nil);
  Result := TOperation(FList.Extract(FList[0]));
end;

function THistory.ExtractAt(Index: Integer): TOperation;
begin
  if (Index < 0) or (Index >= FList.Count) then Exit(nil);
  Result := TOperation(FList.Extract(FList[Index]));
end;

procedure THistory.RemoveByTxId(ATxId: Integer);
var
  i: Integer;
begin
  for i := FList.Count - 1 downto 0 do
  begin
    if TOperation(FList[i]).TxId = ATxId then
      FList.Delete(i);
  end;
end;

procedure THistory.Clear;
begin
  FList.Clear;
end;

function THistory.Clone: THistory;
var
  i: Integer;
begin
  Result := THistory.Create(True);
  for i := 0 to FList.Count - 1 do
    Result.Add(TOperation(FList[i]).Clone);
end;

function THistory.ToString(IncludeValues: Boolean): String;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to FList.Count - 1 do
  begin
    if Result <> '' then Result := Result + ' ';
    Result := Result + TOperation(FList[i]).ToString(IncludeValues);
  end;
end;

{ Funções de Conversão Globais }

function OpTypeToStr(Op: TOpType): String;
begin
  case Op of
    otRead:   Result := 'r';
    otWrite:  Result := 'w';
    otCommit: Result := 'c';
    otAbort:  Result := 'a';
  end;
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

function StepActionKindToStr(Kind: TStepActionKind): String;
begin
  case Kind of
    sakLockGrantedAndExecuted: Result := 'LOCK_CONCEDIDO_EXECUTADO';
    sakLockAlreadyHeld:        Result := 'LOCK_JA_DETIDO';
    sakLockUpgradeGranted:     Result := 'UPGRADE_LOCK_CONCEDIDO';
    sakDelayConflict:          Result := 'CONFLITO_ENTRADA_DELAY';
    sakDelayQueueSubsequent:   Result := 'FILA_DELAY_SUBSEQUENTE';
    sakCommitAndRelease:       Result := 'COMMIT_E_LIBERACAO_LOCKS';
    sakWakeUpAndExecute:       Result := 'ACORDADO_DELAY_EXECUTADO';
    sakDeadlockDetected:       Result := 'DEADLOCK_DETECTADO';
    sakVictimAbortedAndRolled: Result := 'VITIMA_ABORTADA_ROLLBACK';
    sakSimulationFinished:     Result := 'SIMULACAO_CONCLUIDA';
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
      Result := 'Escolhe a transação do ciclo com menos operações gravadas na HF, ' +
                'minimizando o trabalho computacional perdido e o custo de rollback.';
    vcYoungestTx:
      Result := 'Escolhe a transação que iniciou mais recentemente (ou maior TxId), ' +
                'priorizando transações mais antigas (Wait-Die).';
    vcOldestTx:
      Result := 'Escolhe a transação mais antiga do ciclo para ser abortada.';
    vcMostRecentRequester:
      Result := 'Escolhe a transação cuja requisição de lock fechou o ciclo de espera.';
    vcFewestLocksHeld:
      Result := 'Escolhe a transação com a menor quantidade de bloqueios na tabela de locks.';
  end;
end;

end.
