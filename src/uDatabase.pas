{=============================================================================
  Unidade: uDatabase
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Modelagem Orientada a Objetos (OO) do Banco de Dados em Memória:
             TDatabaseVariable (classe para variáveis), TUndoEntry (classe para
             entradas de Undo Log de Rollback) e TDatabase (gerenciador OO do BD).

  ---------------------------------------------------------------------------
  GUIA TEÓRICO E DIDÁTICO: O BANCO DE DADOS EM MEMÓRIA E O UNDO LOG
  ---------------------------------------------------------------------------
  1. REPRESENTAÇÃO DAS VARIÁVEIS / ITENS DE DADOS:
     - No contexto acadêmico de concorrência, o banco é composto por variáveis
       nomeadas ('x', 'y', 'saldo', etc.) armazenadas em memória RAM.
     - Cada variável armazena seu valor atual, valor inicial e qual transação
       fez o último acesso de leitura ou escrita.

  2. COMO FUNCIONA O UNDO LOG (Garantia de Atomicidade ACID):
     - Antes de aplicar uma nova escrita w_i(x, novo_valor), o sistema salva
       uma entrada no Undo Log: (TxId, NomeDoItem, ValorAntigo, NovoValor).
     - Commit: Se a transação comitar com sucesso, suas alterações tornam-se
       permanentes e suas entradas no Undo Log são descartadas.
     - Abort / Rollback: Se a transação for abortada (ex: vítima de deadlock),
       o escalonador percorre o Undo Log em ordem inversa (LIFO) e restaura
       o valor anterior de cada variável modificada ('v.CurrentValue := entry.OldValue').
=============================================================================}
unit uDatabase;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Contnrs, uTypes, uLogger;

type
  { Objeto que representa uma Variável/Item de Dado no Banco de Dados }
  TDatabaseVariable = class
  private
    FName: String;             { Nome identificador (ex: 'x', 'y') }
    FCurrentValue: Integer;    { Valor atual no banco }
    FInitialValue: Integer;    { Valor antes de qualquer transação modificar }
    FLastModifiedByTx: Integer;{ ID da transação que realizou a última escrita }
    FLastReadByTx: Integer;    { ID da transação que realizou a última leitura }
  public
    constructor Create(const AName: String; AInitialValue: Integer = 0);

    procedure Reset;
    function Read(TxId: Integer): Integer;
    procedure Write(TxId: Integer; ANewValue: Integer);

    property Name: String read FName;
    property CurrentValue: Integer read FCurrentValue write FCurrentValue;
    property InitialValue: Integer read FInitialValue write FInitialValue;
    property LastModifiedByTx: Integer read FLastModifiedByTx write FLastModifiedByTx;
    property LastReadByTx: Integer read FLastReadByTx write FLastReadByTx;
  end;

  { Objeto que representa um Registro de Undo para Rollback }
  TUndoEntry = class
  private
    FTxId: Integer;
    FItemName: String;
    FOldValue: Integer;
    FNewValue: Integer;
  public
    constructor Create(ATxId: Integer; const AItem: String; AOldVal, ANewVal: Integer);

    property TxId: Integer read FTxId;
    property ItemName: String read FItemName;
    property OldValue: Integer read FOldValue;
    property NewValue: Integer read FNewValue;
  end;

  { Gerenciador Orientado a Objetos do Banco de Dados em Memória }
  TDatabase = class
  private
    FVars: TObjectList;      { Lista de TDatabaseVariable }
    FUndoLog: TObjectList;   { Lista de TUndoEntry }

    function FindVariable(const AName: String): TDatabaseVariable;
  public
    constructor Create;
    destructor Destroy; override;

    { Gestão de Variáveis }
    function EnsureVariable(const AName: String; AInitialValue: Integer = 0): TDatabaseVariable; virtual;
    procedure ResetToInitial; virtual;
    procedure Clear; virtual;

    { Operações Transacionais }
    function Read(TxId: Integer; const AName: String): Integer; virtual;
    function Write(TxId: Integer; const AName: String; ANewValue: Integer): Integer; virtual;
    function WriteAuto(TxId: Integer; const AName: String): Integer; virtual;

    { Controle Transacional (Commit e Rollback) }
    procedure Commit(TxId: Integer); virtual;
    procedure Rollback(TxId: Integer; out RolledBackVars: TStringDynArray); virtual;

    { Consultas e Formatação }
    function GetValue(const AName: String): Integer; virtual;
    function HasVariable(const AName: String): Boolean; virtual;
    function GetVariablesFormatted: String; virtual;
    function GetUndoLogCountForTx(TxId: Integer): Integer; virtual;

    { Auditoria de Passos (Sobrescrito por bancos persistentes como PostgreSQL) }
    procedure LogExecutionStep(StepNum: Integer; const KindStr: String; TxId: Integer;
      const OpStr, Msg, Details: String); virtual;

    property Variables: TObjectList read FVars;
  end;

implementation

{ TDatabaseVariable }

constructor TDatabaseVariable.Create(const AName: String; AInitialValue: Integer);
begin
  inherited Create;
  FName := Trim(AName);
  FCurrentValue := AInitialValue;
  FInitialValue := AInitialValue;
  FLastModifiedByTx := -1;
  FLastReadByTx := -1;
end;

procedure TDatabaseVariable.Reset;
begin
  FCurrentValue := FInitialValue;
  FLastModifiedByTx := -1;
  FLastReadByTx := -1;
end;

function TDatabaseVariable.Read(TxId: Integer): Integer;
begin
  FLastReadByTx := TxId;
  Result := FCurrentValue;
end;

procedure TDatabaseVariable.Write(TxId: Integer; ANewValue: Integer);
begin
  FCurrentValue := ANewValue;
  FLastModifiedByTx := TxId;
end;

{ TUndoEntry }

constructor TUndoEntry.Create(ATxId: Integer; const AItem: String; AOldVal, ANewVal: Integer);
begin
  inherited Create;
  FTxId := ATxId;
  FItemName := Trim(AItem);
  FOldValue := AOldVal;
  FNewValue := ANewVal;
end;

{ TDatabase }

constructor TDatabase.Create;
begin
  inherited Create;
  FVars := TObjectList.Create(True);     // OwnsObjects = True
  FUndoLog := TObjectList.Create(True);  // OwnsObjects = True
end;

destructor TDatabase.Destroy;
begin
  FUndoLog.Free;
  FVars.Free;
  inherited Destroy;
end;

function TDatabase.FindVariable(const AName: String): TDatabaseVariable;
var
  i: Integer;
  target: String;
  v: TDatabaseVariable;
begin
  target := LowerCase(Trim(AName));
  for i := 0 to FVars.Count - 1 do
  begin
    v := TDatabaseVariable(FVars[i]);
    if LowerCase(v.Name) = target then
      Exit(v);
  end;
  Result := nil;
end;

function TDatabase.EnsureVariable(const AName: String; AInitialValue: Integer): TDatabaseVariable;
begin
  Result := FindVariable(AName);
  if Result = nil then
  begin
    Result := TDatabaseVariable.Create(AName, AInitialValue);
    FVars.Add(Result);
  end;
end;

procedure TDatabase.ResetToInitial;
var
  i: Integer;
begin
  for i := 0 to FVars.Count - 1 do
    TDatabaseVariable(FVars[i]).Reset;
  FUndoLog.Clear;
end;

procedure TDatabase.Clear;
begin
  FUndoLog.Clear;
  FVars.Clear;
end;

function TDatabase.Read(TxId: Integer; const AName: String): Integer;
var
  v: TDatabaseVariable;
begin
  v := EnsureVariable(AName, 0);
  Result := v.Read(TxId);
end;

function TDatabase.Write(TxId: Integer; const AName: String; ANewValue: Integer): Integer;
var
  v: TDatabaseVariable;
  oldVal: Integer;
begin
  if TxId <= 0 then
    raise EDatabaseException.Create(Format('ID de transação inválido (%d) para operação de escrita no banco.', [TxId]));
  if Trim(AName) = '' then
    raise EDatabaseException.Create('Nome de variável inválido (string vazia) para operação de escrita.');

  v := EnsureVariable(AName, 0);
  oldVal := v.CurrentValue;

  // Registra no Undo Log orientado a objetos
  FUndoLog.Add(TUndoEntry.Create(TxId, v.Name, oldVal, ANewValue));

  // Aplica a alteração
  v.Write(TxId, ANewValue);
  Result := ANewValue;

  LogDebug('Database', Format('T%d escreveu %d em "%s" (valor anterior: %d).', [TxId, ANewValue, v.Name, oldVal]));
end;

function TDatabase.WriteAuto(TxId: Integer; const AName: String): Integer;
var
  v: TDatabaseVariable;
  newVal: Integer;
begin
  v := EnsureVariable(AName, 0);
  newVal := v.CurrentValue + (TxId * 10);
  Result := Write(TxId, AName, newVal);
end;

procedure TDatabase.Commit(TxId: Integer);
var
  i, removedCount: Integer;
  entry: TUndoEntry;
begin
  removedCount := 0;
  // Ao comitar, as alterações são consolidadas e o Undo Log de TxId é descartado
  for i := FUndoLog.Count - 1 downto 0 do
  begin
    entry := TUndoEntry(FUndoLog[i]);
    if entry.TxId = TxId then
    begin
      FUndoLog.Delete(i);
      Inc(removedCount);
    end;
  end;
  LogInfo('Database', Format('Commit T%d no BD em memória: descartando %d entradas do Undo Log.', [TxId, removedCount]));
end;

procedure TDatabase.Rollback(TxId: Integer; out RolledBackVars: TStringDynArray);
var
  i: Integer;
  entry: TUndoEntry;
  v: TDatabaseVariable;
begin
  RolledBackVars := nil;
  SetLength(RolledBackVars, 0);

  LogWarn('Database', Format('Iniciando ROLLBACK de T%d no BD em memória...', [TxId]));

  // Percorre o Undo Log em ordem inversa (LIFO) para restaurar os valores anteriores
  for i := FUndoLog.Count - 1 downto 0 do
  begin
    entry := TUndoEntry(FUndoLog[i]);
    if entry.TxId = TxId then
    begin
      v := FindVariable(entry.ItemName);
      if v <> nil then
      begin
        v.CurrentValue := entry.OldValue;
        v.LastModifiedByTx := -1;

        SetLength(RolledBackVars, Length(RolledBackVars) + 1);
        RolledBackVars[High(RolledBackVars)] := Format('%s: %d -> %d',
          [v.Name, entry.NewValue, entry.OldValue]);
      end;
      FUndoLog.Delete(i);
    end;
  end;

  LogInfo('Database', Format('ROLLBACK de T%d finalizado: %d alterações desfeitas.', [TxId, Length(RolledBackVars)]));
end;

function TDatabase.GetValue(const AName: String): Integer;
var
  v: TDatabaseVariable;
begin
  v := FindVariable(AName);
  if v <> nil then
    Result := v.CurrentValue
  else
    Result := 0;
end;

function TDatabase.HasVariable(const AName: String): Boolean;
begin
  Result := (FindVariable(AName) <> nil);
end;

function TDatabase.GetVariablesFormatted: String;
var
  i: Integer;
  v: TDatabaseVariable;
begin
  Result := '';
  for i := 0 to FVars.Count - 1 do
  begin
    v := TDatabaseVariable(FVars[i]);
    if Result <> '' then Result := Result + ', ';
    Result := Result + Format('%s=%d', [v.Name, v.CurrentValue]);
  end;
  if Result = '' then
    Result := '(Nenhuma variável cadastrada)';
end;

function TDatabase.GetUndoLogCountForTx(TxId: Integer): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to FUndoLog.Count - 1 do
  begin
    if TUndoEntry(FUndoLog[i]).TxId = TxId then
      Inc(Result);
  end;
end;

{$PUSH}{$WARN 5024 OFF}
procedure TDatabase.LogExecutionStep(StepNum: Integer; const KindStr: String; TxId: Integer;
  const OpStr, Msg, Details: String);
begin
  // Implementação padrão vazia: banco em memória não grava histórico persistente.
  // Classes derivadas (ex: TPostgresDatabase) sobrescrevem este método para persistir
  // na tabela simulador_historico_execucoes.
end;
{$POP}

end.
