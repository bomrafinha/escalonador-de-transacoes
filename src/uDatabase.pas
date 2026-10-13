{=============================================================================
  Unidade: uDatabase
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Simulação do banco de dados em memória. Mantém variáveis,
             suporta operações de Leitura e Escrita, e implementa Undo Log
             para rollback fiel em caso de abort por deadlock.
=============================================================================}
unit uDatabase;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, uTypes;

type
  { Representação de uma variável / item de dado no banco de dados }
  TDatabaseVariable = record
    Name: String;             { Identificador da variável (ex: 'x', 'y') }
    CurrentValue: Integer;    { Valor atual em memória }
    InitialValue: Integer;    { Valor original inicial }
    LastModifiedByTx: Integer;{ ID da última transação que escreveu (-1 se nenhuma) }
  end;
  TDatabaseVariableArray = array of TDatabaseVariable;

  { Classe que gerencia o Banco de Dados em Memória }
  TDatabase = class
  private
    FVars: TDatabaseVariableArray;
    FUndoLog: TUndoRecordArray;
    function FindVarIndex(const AName: String): Integer;
  public
    constructor Create;
    destructor Destroy; override;

    { Inicialização e configuração de variáveis }
    procedure EnsureVariable(const AName: String; AInitialValue: Integer = 0);
    procedure ResetToInitial;
    procedure Clear;

    { Operações transacionais }
    function Read(TxId: Integer; const AName: String): Integer;
    function Write(TxId: Integer; const AName: String; ANewValue: Integer): Integer;
    function WriteAuto(TxId: Integer; const AName: String): Integer;

    { Conclusão e Rollback }
    procedure Commit(TxId: Integer);
    procedure Rollback(TxId: Integer; out RolledBackVars: TStringDynArray);

    { Consultas e formatação }
    function GetValue(const AName: String): Integer;
    function HasVariable(const AName: String): Boolean;
    function GetAllVariables: TDatabaseVariableArray;
    function GetVariablesFormatted: String;
    function GetUndoLogCountForTx(TxId: Integer): Integer;
  end;

implementation

constructor TDatabase.Create;
begin
  inherited Create;
  SetLength(FVars, 0);
  SetLength(FUndoLog, 0);
end;

destructor TDatabase.Destroy;
begin
  SetLength(FVars, 0);
  SetLength(FUndoLog, 0);
  inherited Destroy;
end;

function TDatabase.FindVarIndex(const AName: String): Integer;
var
  i: Integer;
  Target: String;
begin
  Target := LowerCase(Trim(AName));
  for i := 0 to High(FVars) do
  begin
    if LowerCase(FVars[i].Name) = Target then
      Exit(i);
  end;
  Result := -1;
end;

procedure TDatabase.EnsureVariable(const AName: String; AInitialValue: Integer);
var
  idx: Integer;
begin
  idx := FindVarIndex(AName);
  if idx < 0 then
  begin
    idx := Length(FVars);
    SetLength(FVars, idx + 1);
    FVars[idx].Name := Trim(AName);
    FVars[idx].CurrentValue := AInitialValue;
    FVars[idx].InitialValue := AInitialValue;
    FVars[idx].LastModifiedByTx := -1;
  end;
end;

procedure TDatabase.ResetToInitial;
var
  i: Integer;
begin
  for i := 0 to High(FVars) do
  begin
    FVars[i].CurrentValue := FVars[i].InitialValue;
    FVars[i].LastModifiedByTx := -1;
  end;
  SetLength(FUndoLog, 0);
end;

procedure TDatabase.Clear;
begin
  SetLength(FVars, 0);
  SetLength(FUndoLog, 0);
end;

function TDatabase.Read(TxId: Integer; const AName: String): Integer;
var
  idx: Integer;
begin
  idx := FindVarIndex(AName);
  if idx < 0 then
  begin
    EnsureVariable(AName, 0);
    idx := FindVarIndex(AName);
  end;
  Result := FVars[idx].CurrentValue;
end;

function TDatabase.Write(TxId: Integer; const AName: String; ANewValue: Integer): Integer;
var
  idx, undoIdx: Integer;
  oldVal: Integer;
begin
  idx := FindVarIndex(AName);
  if idx < 0 then
  begin
    EnsureVariable(AName, 0);
    idx := FindVarIndex(AName);
  end;

  oldVal := FVars[idx].CurrentValue;

  { Registra no Undo Log }
  undoIdx := Length(FUndoLog);
  SetLength(FUndoLog, undoIdx + 1);
  FUndoLog[undoIdx].TxId := TxId;
  FUndoLog[undoIdx].Item := FVars[idx].Name;
  FUndoLog[undoIdx].OldValue := oldVal;
  FUndoLog[undoIdx].NewValue := ANewValue;

  { Atualiza o valor atual }
  FVars[idx].CurrentValue := ANewValue;
  FVars[idx].LastModifiedByTx := TxId;

  Result := ANewValue;
end;

function TDatabase.WriteAuto(TxId: Integer; const AName: String): Integer;
var
  idx, curVal, newVal: Integer;
begin
  idx := FindVarIndex(AName);
  if idx < 0 then
  begin
    EnsureVariable(AName, 0);
    idx := FindVarIndex(AName);
  end;

  curVal := FVars[idx].CurrentValue;
  { Gera um valor previsível e visível: soma 10 ou utiliza baseada na transação }
  newVal := curVal + (TxId * 10);
  Result := Write(TxId, AName, newVal);
end;

procedure TDatabase.Commit(TxId: Integer);
var
  i, count: Integer;
  NewLog: TUndoRecordArray;
begin
  { Remove os registros de undo da transação que comitou, pois as escritas tornam-se permanentes }
  SetLength(NewLog, 0);
  count := 0;
  for i := 0 to High(FUndoLog) do
  begin
    if FUndoLog[i].TxId <> TxId then
    begin
      SetLength(NewLog, count + 1);
      NewLog[count] := FUndoLog[i];
      Inc(count);
    end;
  end;
  FUndoLog := NewLog;
end;

procedure TDatabase.Rollback(TxId: Integer; out RolledBackVars: TStringDynArray);
var
  i, idx, count: Integer;
  NewLog: TUndoRecordArray;
  varName: String;
begin
  SetLength(RolledBackVars, 0);

  { Percorre o Undo Log em ordem inversa para restaurar os valores anteriores }
  for i := High(FUndoLog) downto 0 do
  begin
    if FUndoLog[i].TxId = TxId then
    begin
      varName := FUndoLog[i].Item;
      idx := FindVarIndex(varName);
      if idx >= 0 then
      begin
        FVars[idx].CurrentValue := FUndoLog[i].OldValue;
        FVars[idx].LastModifiedByTx := -1;

        { Adiciona à lista de variáveis revertidas se não estiver presente }
        SetLength(RolledBackVars, Length(RolledBackVars) + 1);
        RolledBackVars[High(RolledBackVars)] := Format('%s: %d -> %d',
          [varName, FUndoLog[i].NewValue, FUndoLog[i].OldValue]);
      end;
    end;
  end;

  { Remove os registros da transação abortada do Undo Log }
  SetLength(NewLog, 0);
  count := 0;
  for i := 0 to High(FUndoLog) do
  begin
    if FUndoLog[i].TxId <> TxId then
    begin
      SetLength(NewLog, count + 1);
      NewLog[count] := FUndoLog[i];
      Inc(count);
    end;
  end;
  FUndoLog := NewLog;
end;

function TDatabase.GetValue(const AName: String): Integer;
var
  idx: Integer;
begin
  idx := FindVarIndex(AName);
  if idx >= 0 then
    Result := FVars[idx].CurrentValue
  else
    Result := 0;
end;

function TDatabase.HasVariable(const AName: String): Boolean;
begin
  Result := (FindVarIndex(AName) >= 0);
end;

function TDatabase.GetAllVariables: TDatabaseVariableArray;
begin
  Result := FVars;
end;

function TDatabase.GetVariablesFormatted: String;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(FVars) do
  begin
    if Result <> '' then
      Result := Result + ', ';
    Result := Result + Format('%s=%d', [FVars[i].Name, FVars[i].CurrentValue]);
  end;
  if Result = '' then
    Result := '(Nenhuma variável cadastrada)';
end;

function TDatabase.GetUndoLogCountForTx(TxId: Integer): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(FUndoLog) do
  begin
    if FUndoLog[i].TxId = TxId then
      Inc(Result);
  end;
end;

end.
