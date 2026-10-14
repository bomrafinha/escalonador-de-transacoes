{=============================================================================
  Unidade: uPostgresDatabase
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Implementação Orientada a Objetos de Banco de Dados Persistente
             utilizando o PostgreSQL real integrado ao DataModule do Lazarus
             (TdmDatabase em udmDatabase.pas).
             Herda de TDatabase (Polimorfismo OO), mantendo compatibilidade
             direta com o escalonador e com o designer visual do Lazarus.

  ---------------------------------------------------------------------------
  GUIA TEÓRICO E DIDÁTICO: PADRÃO ADAPTER E POLIMORFISMO DE BANCO DE DADOS
  ---------------------------------------------------------------------------
  1. PADRÃO DE PROJETO ADAPTER / POLIMORFISMO:
     - 'TPostgresDatabase = class(TDatabase)': Herda da classe base de banco de dados.
     - O escalonador interage única e exclusivamente com a abstração 'TDatabase'.
     - Quando passamos uma instância de 'TPostgresDatabase', o escalonador nem sabe
       que está falando com o PostgreSQL: ele simplesmente chama 'Database.Write'
       ou 'Database.Commit', e o polimorfismo em tempo de execução despacha a chamada
       para o DataModule físico ('FDM.WriteVariable')!

  2. SEPARAÇÃO DE RESPONSABILIDADES:
     - O escalonador cuida da lógica do protocolo Strict 2PL e do Grafo de Espera (WFG).
     - O DataModule (TdmDatabase) cuida do SQL, tabelas e integridade relacional.
     - Esta classe (TPostgresDatabase) faz a ponte limpa entre os dois mundos.
=============================================================================}
unit uPostgresDatabase;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, uTypes, uDatabase, udmDatabase;

type
  { Implementação de Banco de Dados Persistente via PostgreSQL / DataModule }
  TPostgresDatabase = class(TDatabase)
  private
    FDM: TdmDatabase;
    function GetIsConnected: Boolean;
    function GetDatabaseName: String;
  public
    constructor Create(const ADBName: String = 'escalonador_sgbd';
      const AUser: String = 'rafinha'; const AHost: String = ''); reintroduce;
    destructor Destroy; override;

    function Connect: Boolean;
    procedure Disconnect;

    { Métodos Sobrescritos Polimórficos de TDatabase }
    function EnsureVariable(const AName: String; AInitialValue: Integer = 0): TDatabaseVariable; override;
    procedure ResetToInitial; override;
    procedure Clear; override;

    function Read(TxId: Integer; const AName: String): Integer; override;
    function Write(TxId: Integer; const AName: String; ANewValue: Integer): Integer; override;
    function WriteAuto(TxId: Integer; const AName: String): Integer; override;

    procedure Commit(TxId: Integer); override;
    procedure Rollback(TxId: Integer; out RolledBackVars: TStringDynArray); override;

    function GetValue(const AName: String): Integer; override;
    function HasVariable(const AName: String): Boolean; override;
    function GetVariablesFormatted: String; override;
    function GetUndoLogCountForTx(TxId: Integer): Integer; override;

    { Auditoria de Passos no PostgreSQL via DataModule }
    procedure LogExecutionStep(StepNum: Integer; const KindStr: String; TxId: Integer;
      const OpStr, Msg, Details: String); override;
    procedure LogStepToDB(StepNum: Integer; const KindStr: String; TxId: Integer;
      const OpStr, Msg, Details: String);

    property IsConnected: Boolean read GetIsConnected;
    property DatabaseName: String read GetDatabaseName;
    property DataModule: TdmDatabase read FDM;
  end;

implementation

constructor TPostgresDatabase.Create(const ADBName: String; const AUser: String; const AHost: String);
begin
  inherited Create;
  FDM := TdmDatabase.Create(nil);
  FDM.Connect(ADBName, AUser, AHost);
end;

destructor TPostgresDatabase.Destroy;
begin
  FDM.Free;
  inherited Destroy;
end;

function TPostgresDatabase.GetIsConnected: Boolean;
begin
  Result := (FDM <> nil) and FDM.IsConnected;
end;

function TPostgresDatabase.GetDatabaseName: String;
begin
  if FDM <> nil then
    Result := FDM.DatabaseName
  else
    Result := '';
end;

function TPostgresDatabase.Connect: Boolean;
begin
  if FDM <> nil then
    Result := FDM.Connect
  else
    Result := False;
end;

procedure TPostgresDatabase.Disconnect;
begin
  if FDM <> nil then
    FDM.Disconnect;
end;

function TPostgresDatabase.EnsureVariable(const AName: String; AInitialValue: Integer): TDatabaseVariable;
begin
  Result := inherited EnsureVariable(AName, AInitialValue);
  if IsConnected then
    FDM.EnsureVariable(AName, AInitialValue);
end;

procedure TPostgresDatabase.ResetToInitial;
begin
  inherited ResetToInitial;
  if IsConnected then
    FDM.ResetToInitial;
end;

procedure TPostgresDatabase.Clear;
begin
  inherited Clear;
  if IsConnected then
    FDM.Clear;
end;

function TPostgresDatabase.Read(TxId: Integer; const AName: String): Integer;
begin
  if not HasVariable(AName) then
    EnsureVariable(AName, 0);

  if IsConnected then
    Result := FDM.ReadVariable(TxId, AName)
  else
    Result := inherited Read(TxId, AName);
end;

function TPostgresDatabase.Write(TxId: Integer; const AName: String; ANewValue: Integer): Integer;
begin
  if IsConnected then
    FDM.WriteVariable(TxId, AName, ANewValue);

  Result := inherited Write(TxId, AName, ANewValue);
end;

function TPostgresDatabase.WriteAuto(TxId: Integer; const AName: String): Integer;
var
  curVal, newVal: Integer;
begin
  curVal := Read(TxId, AName);
  newVal := curVal + (TxId * 10);
  Result := Write(TxId, AName, newVal);
end;

procedure TPostgresDatabase.Commit(TxId: Integer);
begin
  inherited Commit(TxId);
  if IsConnected then
    FDM.CommitTx(TxId);
end;

procedure TPostgresDatabase.Rollback(TxId: Integer; out RolledBackVars: TStringDynArray);
begin
  if IsConnected then
    FDM.RollbackTx(TxId, RolledBackVars);

  inherited Rollback(TxId, RolledBackVars);
end;

function TPostgresDatabase.GetValue(const AName: String): Integer;
begin
  Result := Read(0, AName);
end;

function TPostgresDatabase.HasVariable(const AName: String): Boolean;
begin
  if IsConnected then
    Result := FDM.HasVariable(AName)
  else
    Result := inherited HasVariable(AName);
end;

function TPostgresDatabase.GetVariablesFormatted: String;
begin
  if IsConnected then
    Result := FDM.GetVariablesFormatted
  else
    Result := inherited GetVariablesFormatted;
end;

function TPostgresDatabase.GetUndoLogCountForTx(TxId: Integer): Integer;
begin
  if IsConnected then
    Result := FDM.GetUndoLogCountForTx(TxId)
  else
    Result := inherited GetUndoLogCountForTx(TxId);
end;

procedure TPostgresDatabase.LogExecutionStep(StepNum: Integer; const KindStr: String; TxId: Integer;
  const OpStr, Msg, Details: String);
begin
  if IsConnected then
    FDM.LogStep(StepNum, KindStr, TxId, OpStr, Msg, Details);
end;

procedure TPostgresDatabase.LogStepToDB(StepNum: Integer; const KindStr: String; TxId: Integer;
  const OpStr, Msg, Details: String);
begin
  LogExecutionStep(StepNum, KindStr, TxId, OpStr, Msg, Details);
end;

end.
