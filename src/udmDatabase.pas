{=============================================================================
  Unidade: udmDatabase
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: DataModule Orientado a Objetos compatível com Lazarus IDE (TDataModule).
             Encapsula componentes de conexão (TPQConnection), controle transacional
             (TSQLTransaction) e execução de consultas (TSQLQuery) com o PostgreSQL.
             Isola a camada de persistência em disco seguindo o padrão de projeto
             canônico do Lazarus/Delphi.
=============================================================================}
unit udmDatabase;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, sqldb, pqconnection, uTypes;

type
  { DataModule para Gestão de Persistência no PostgreSQL }
  TdmDatabase = class(TDataModule)
  private
    FConn: TPQConnection;
    FTrans: TSQLTransaction;
    FQuery: TSQLQuery;
    FIsConnected: Boolean;
    FDatabaseName: String;
    FUserName: String;
    FHostName: String;

    procedure ExecuteSQL(const SQLText: String);
    procedure InitSchema;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    function Connect(const ADBName: String = 'escalonador_sgbd';
      const AUser: String = 'rafinha'; const AHost: String = ''): Boolean;
    procedure Disconnect;

    function EnsureVariable(const AName: String; AInitialValue: Integer = 0): Boolean;
    procedure ResetToInitial;
    procedure Clear;

    function ReadVariable(TxId: Integer; const AName: String): Integer;
    function WriteVariable(TxId: Integer; const AName: String; ANewValue: Integer): Integer;
    procedure CommitTx(TxId: Integer);
    procedure RollbackTx(TxId: Integer; out RolledBackVars: TStringDynArray);

    function HasVariable(const AName: String): Boolean;
    function GetVariablesFormatted: String;
    function GetUndoLogCountForTx(TxId: Integer): Integer;
    procedure LogStep(StepNum: Integer; const KindStr: String; TxId: Integer;
      const OpStr, Msg, Details: String);

    property IsConnected: Boolean read FIsConnected;
    property DatabaseName: String read FDatabaseName;
    property Connection: TPQConnection read FConn;
    property Transaction: TSQLTransaction read FTrans;
    property Query: TSQLQuery read FQuery;
  end;

var
  dmDatabase: TdmDatabase = nil;

implementation

{ TdmDatabase }

constructor TdmDatabase.Create(AOwner: TComponent);
begin
  // Usa inherited CreateNew(AOwner, 0) para instanciação sem dependência de streaming LFM em console
  inherited CreateNew(AOwner, 0);

  FIsConnected := False;
  FDatabaseName := 'escalonador_sgbd';
  FUserName := 'rafinha';
  FHostName := '';

  FConn := TPQConnection.Create(Self);
  FTrans := TSQLTransaction.Create(Self);
  FQuery := TSQLQuery.Create(Self);

  FConn.Transaction := FTrans;
  FQuery.DataBase := FConn;
  FQuery.Transaction := FTrans;
end;

destructor TdmDatabase.Destroy;
begin
  Disconnect;
  if FQuery <> nil then
  begin
    FQuery.Close;
    FQuery.DataBase := nil;
    FQuery.Transaction := nil;
    FQuery.Free;
    FQuery := nil;
  end;
  if FTrans <> nil then
  begin
    if FTrans.Active then
      FTrans.Commit;
    FTrans.DataBase := nil;
    FTrans.Free;
    FTrans := nil;
  end;
  if FConn <> nil then
  begin
    FConn.Connected := False;
    FConn.Transaction := nil;
    FConn.Free;
    FConn := nil;
  end;
  inherited Destroy;
end;

function TdmDatabase.Connect(const ADBName: String; const AUser: String; const AHost: String): Boolean;
begin
  if FIsConnected then Exit(True);

  if ADBName <> '' then FDatabaseName := ADBName;
  if AUser <> '' then FUserName := AUser;
  if AHost <> '' then FHostName := AHost;

  try
    FConn.DatabaseName := FDatabaseName;
    FConn.UserName := FUserName;
    FConn.HostName := FHostName;
    FConn.Connected := True;
    FIsConnected := True;

    InitSchema;
    Result := True;
  except
    on E: Exception do
    begin
      FIsConnected := False;
      Result := False;
    end;
  end;
end;

procedure TdmDatabase.Disconnect;
begin
  if FIsConnected then
  begin
    try
      if FTrans.Active then
        FTrans.Commit;
      FConn.Connected := False;
    except
      // Silencia no shutdown
    end;
    FIsConnected := False;
  end;
end;

procedure TdmDatabase.ExecuteSQL(const SQLText: String);
begin
  if not FIsConnected then Exit;
  try
    if not FTrans.Active then
      FTrans.StartTransaction;
    FQuery.Close;
    FQuery.SQL.Text := SQLText;
    FQuery.ExecSQL;
    FTrans.Commit;
  except
    on E: Exception do
    begin
      if FTrans.Active then
        FTrans.Rollback;
      raise;
    end;
  end;
end;

procedure TdmDatabase.InitSchema;
begin
  ExecuteSQL(
    'CREATE TABLE IF NOT EXISTS simulador_dados (' +
    '  variavel VARCHAR(64) PRIMARY KEY, ' +
    '  valor INT NOT NULL, ' +
    '  valor_inicial INT NOT NULL DEFAULT 0, ' +
    '  ultima_tx INT DEFAULT -1' +
    ');'
  );

  ExecuteSQL(
    'CREATE TABLE IF NOT EXISTS simulador_undo_log (' +
    '  id SERIAL PRIMARY KEY, ' +
    '  tx_id INT NOT NULL, ' +
    '  variavel VARCHAR(64) NOT NULL, ' +
    '  valor_antigo INT NOT NULL, ' +
    '  valor_novo INT NOT NULL, ' +
    '  criado_em TIMESTAMP DEFAULT CURRENT_TIMESTAMP' +
    ');'
  );

  ExecuteSQL(
    'CREATE TABLE IF NOT EXISTS simulador_historico_execucoes (' +
    '  id SERIAL PRIMARY KEY, ' +
    '  passo INT NOT NULL, ' +
    '  tipo VARCHAR(32) NOT NULL, ' +
    '  tx_id INT, ' +
    '  operacao VARCHAR(32), ' +
    '  mensagem TEXT, ' +
    '  detalhes TEXT, ' +
    '  criado_em TIMESTAMP DEFAULT CURRENT_TIMESTAMP' +
    ');'
  );
end;

function TdmDatabase.EnsureVariable(const AName: String; AInitialValue: Integer): Boolean;
var
  cleanVar: String;
begin
  Result := False;
  if not FIsConnected then Exit;
  cleanVar := Trim(AName);

  try
    ExecuteSQL(Format(
      'INSERT INTO simulador_dados (variavel, valor, valor_inicial, ultima_tx) ' +
      'VALUES (''%s'', %d, %d, -1) ' +
      'ON CONFLICT (variavel) DO NOTHING;',
      [cleanVar, AInitialValue, AInitialValue]));
    Result := True;
  except
    // Falha silenciosa se houver erro pontual
  end;
end;

procedure TdmDatabase.ResetToInitial;
begin
  if not FIsConnected then Exit;
  try
    ExecuteSQL('UPDATE simulador_dados SET valor = valor_inicial, ultima_tx = -1;');
    ExecuteSQL('TRUNCATE TABLE simulador_undo_log;');
  except
  end;
end;

procedure TdmDatabase.Clear;
begin
  if not FIsConnected then Exit;
  try
    ExecuteSQL('TRUNCATE TABLE simulador_dados;');
    ExecuteSQL('TRUNCATE TABLE simulador_undo_log;');
    ExecuteSQL('TRUNCATE TABLE simulador_historico_execucoes;');
  except
  end;
end;

function TdmDatabase.ReadVariable(TxId: Integer; const AName: String): Integer;
var
  cleanVar: String;
begin
  Result := 0;
  if not FIsConnected then Exit;
  cleanVar := Trim(AName);
  if TxId <> 0 then ; // Mantido para compatibilidade e auditoria de leituras por transação

  try
    if not FTrans.Active then
      FTrans.StartTransaction;
    FQuery.Close;
    FQuery.SQL.Text := Format('SELECT valor FROM simulador_dados WHERE variavel = ''%s'';', [cleanVar]);
    FQuery.Open;
    if not FQuery.EOF then
      Result := FQuery.Fields[0].AsInteger;
    FQuery.Close;
    FTrans.Commit;
  except
    if FTrans.Active then
      FTrans.Rollback;
  end;
end;

function TdmDatabase.WriteVariable(TxId: Integer; const AName: String; ANewValue: Integer): Integer;
var
  cleanVar: String;
  oldVal: Integer;
begin
  Result := ANewValue;
  if not FIsConnected then Exit;
  cleanVar := Trim(AName);
  oldVal := ReadVariable(TxId, cleanVar);

  try
    ExecuteSQL(Format(
      'INSERT INTO simulador_undo_log (tx_id, variavel, valor_antigo, valor_novo) ' +
      'VALUES (%d, ''%s'', %d, %d);',
      [TxId, cleanVar, oldVal, ANewValue]));

    ExecuteSQL(Format(
      'UPDATE simulador_dados SET valor = %d, ultima_tx = %d WHERE variavel = ''%s'';',
      [ANewValue, TxId, cleanVar]));
  except
  end;
end;

procedure TdmDatabase.CommitTx(TxId: Integer);
begin
  if not FIsConnected then Exit;
  try
    ExecuteSQL(Format('DELETE FROM simulador_undo_log WHERE tx_id = %d;', [TxId]));
  except
  end;
end;

procedure TdmDatabase.RollbackTx(TxId: Integer; out RolledBackVars: TStringDynArray);
type
  TUndoItem = record
    VarName: String;
    OldVal: Integer;
  end;
var
  undoItems: array of TUndoItem;
  count, i: Integer;
begin
  RolledBackVars := nil;
  SetLength(RolledBackVars, 0);
  undoItems := nil;
  if not FIsConnected then Exit;

  try
    if not FTrans.Active then
      FTrans.StartTransaction;
    FQuery.Close;
    FQuery.SQL.Text := Format(
      'SELECT variavel, valor_antigo FROM simulador_undo_log ' +
      'WHERE tx_id = %d ORDER BY id DESC;', [TxId]);
    FQuery.Open;

    count := 0;
    while not FQuery.EOF do
    begin
      SetLength(undoItems, count + 1);
      undoItems[count].VarName := FQuery.Fields[0].AsString;
      undoItems[count].OldVal := FQuery.Fields[1].AsInteger;
      Inc(count);
      FQuery.Next;
    end;
    FQuery.Close;
    FTrans.Commit;

    // Restaura cada valor na tabela do PostgreSQL
    for i := 0 to High(undoItems) do
    begin
      ExecuteSQL(Format(
        'UPDATE simulador_dados SET valor = %d, ultima_tx = -1 WHERE variavel = ''%s'';',
        [undoItems[i].OldVal, undoItems[i].VarName]));
    end;

    ExecuteSQL(Format('DELETE FROM simulador_undo_log WHERE tx_id = %d;', [TxId]));
  except
    if FTrans.Active then
      FTrans.Rollback;
  end;
end;

function TdmDatabase.HasVariable(const AName: String): Boolean;
var
  cleanVar: String;
begin
  Result := False;
  if not FIsConnected then Exit;
  cleanVar := Trim(AName);

  try
    if not FTrans.Active then
      FTrans.StartTransaction;
    FQuery.Close;
    FQuery.SQL.Text := Format('SELECT 1 FROM simulador_dados WHERE variavel = ''%s'';', [cleanVar]);
    FQuery.Open;
    Result := not FQuery.EOF;
    FQuery.Close;
    FTrans.Commit;
  except
    if FTrans.Active then
      FTrans.Rollback;
  end;
end;

function TdmDatabase.GetVariablesFormatted: String;
var
  vName: String;
  val: Integer;
begin
  Result := '';
  if not FIsConnected then Exit;

  try
    if not FTrans.Active then
      FTrans.StartTransaction;
    FQuery.Close;
    FQuery.SQL.Text := 'SELECT variavel, valor FROM simulador_dados ORDER BY variavel;';
    FQuery.Open;
    while not FQuery.EOF do
    begin
      vName := FQuery.Fields[0].AsString;
      val := FQuery.Fields[1].AsInteger;
      if Result <> '' then Result := Result + ', ';
      Result := Result + Format('%s=%d', [vName, val]);
      FQuery.Next;
    end;
    FQuery.Close;
    FTrans.Commit;

    if Result = '' then
      Result := '(Nenhuma variável cadastrada no PostgreSQL)'
    else
      Result := Result + ' [PostgreSQL: ' + FDatabaseName + ']';
  except
    if FTrans.Active then
      FTrans.Rollback;
  end;
end;

function TdmDatabase.GetUndoLogCountForTx(TxId: Integer): Integer;
begin
  Result := 0;
  if not FIsConnected then Exit;

  try
    if not FTrans.Active then
      FTrans.StartTransaction;
    FQuery.Close;
    FQuery.SQL.Text := Format('SELECT COUNT(*) FROM simulador_undo_log WHERE tx_id = %d;', [TxId]);
    FQuery.Open;
    Result := FQuery.Fields[0].AsInteger;
    FQuery.Close;
    FTrans.Commit;
  except
    if FTrans.Active then
      FTrans.Rollback;
  end;
end;

procedure TdmDatabase.LogStep(StepNum: Integer; const KindStr: String; TxId: Integer;
  const OpStr, Msg, Details: String);
var
  cleanMsg, cleanDet, cleanOp: String;
begin
  if not FIsConnected then Exit;
  try
    cleanOp := StringReplace(OpStr, '''', '''''', [rfReplaceAll]);
    cleanMsg := StringReplace(Msg, '''', '''''', [rfReplaceAll]);
    cleanDet := StringReplace(Details, '''', '''''', [rfReplaceAll]);
    ExecuteSQL(Format(
      'INSERT INTO simulador_historico_execucoes (passo, tipo, tx_id, operacao, mensagem, detalhes) ' +
      'VALUES (%d, ''%s'', %d, ''%s'', ''%s'', ''%s'');',
      [StepNum, KindStr, TxId, cleanOp, cleanMsg, cleanDet]));
  except
  end;
end;

end.
