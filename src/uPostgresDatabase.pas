{=============================================================================
  Unidade: uPostgresDatabase
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Implementação Orientada a Objetos de Banco de Dados Persistente
             utilizando o PostgreSQL real via sqldb e pqconnection (FPC/Lazarus).
             Herda de TDatabase (Polimorfismo OO), persistindo dados,
             tabela de variáveis, Undo Log e histórico de execuções.
=============================================================================}
unit uPostgresDatabase;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, sqldb, pqconnection, uTypes, uDatabase;

type
  { Implementação de Banco de Dados Persistente via PostgreSQL }
  TPostgresDatabase = class(TDatabase)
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

    { Persistência de Histórico de Passos no PostgreSQL }
    procedure LogExecutionStep(StepNum: Integer; const KindStr: String; TxId: Integer;
      const OpStr, Msg, Details: String); override;
    procedure LogStepToDB(StepNum: Integer; const KindStr: String; TxId: Integer;
      const OpStr, Msg, Details: String);

    property IsConnected: Boolean read FIsConnected;
    property DatabaseName: String read FDatabaseName;
  end;

implementation

constructor TPostgresDatabase.Create(const ADBName: String; const AUser: String; const AHost: String);
begin
  inherited Create;
  FDatabaseName := ADBName;
  FUserName := AUser;
  FHostName := AHost;
  FIsConnected := False;

  FConn := TPQConnection.Create(nil);
  FTrans := TSQLTransaction.Create(nil);
  FQuery := TSQLQuery.Create(nil);

  FConn.Transaction := FTrans;
  FQuery.DataBase := FConn;
  FQuery.Transaction := FTrans;

  Connect;
end;

destructor TPostgresDatabase.Destroy;
begin
  Disconnect;
  FQuery.Free;
  FTrans.Free;
  FConn.Free;
  inherited Destroy;
end;

function TPostgresDatabase.Connect: Boolean;
begin
  if FIsConnected then Exit(True);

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

procedure TPostgresDatabase.Disconnect;
begin
  if FIsConnected then
  begin
    try
      if FTrans.Active then
        FTrans.Commit;
      FConn.Connected := False;
    except
      // Ignora erros no encerramento
    end;
    FIsConnected := False;
  end;
end;

procedure TPostgresDatabase.ExecuteSQL(const SQLText: String);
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

procedure TPostgresDatabase.InitSchema;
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

function TPostgresDatabase.EnsureVariable(const AName: String; AInitialValue: Integer): TDatabaseVariable;
var
  cleanVar: String;
begin
  Result := inherited EnsureVariable(AName, AInitialValue);
  cleanVar := Trim(AName);

  if FIsConnected then
  begin
    try
      ExecuteSQL(Format(
        'INSERT INTO simulador_dados (variavel, valor, valor_inicial, ultima_tx) ' +
        'VALUES (''%s'', %d, %d, -1) ' +
        'ON CONFLICT (variavel) DO NOTHING;',
        [cleanVar, AInitialValue, AInitialValue]));
    except
      // Se falhar a persistência, continua com espelho em memória
    end;
  end;
end;

procedure TPostgresDatabase.ResetToInitial;
begin
  inherited ResetToInitial;
  if FIsConnected then
  begin
    try
      ExecuteSQL('UPDATE simulador_dados SET valor = valor_inicial, ultima_tx = -1;');
      ExecuteSQL('TRUNCATE TABLE simulador_undo_log;');
    except
      // Fallback
    end;
  end;
end;

procedure TPostgresDatabase.Clear;
begin
  inherited Clear;
  if FIsConnected then
  begin
    try
      ExecuteSQL('TRUNCATE TABLE simulador_dados;');
      ExecuteSQL('TRUNCATE TABLE simulador_undo_log;');
      ExecuteSQL('TRUNCATE TABLE simulador_historico_execucoes;');
    except
      // Fallback
    end;
  end;
end;

function TPostgresDatabase.Read(TxId: Integer; const AName: String): Integer;
var
  cleanVar: String;
begin
  cleanVar := Trim(AName);
  if not HasVariable(cleanVar) then
    EnsureVariable(cleanVar, 0);

  if FIsConnected then
  begin
    try
      if not FTrans.Active then
        FTrans.StartTransaction;
      FQuery.Close;
      FQuery.SQL.Text := Format('SELECT valor FROM simulador_dados WHERE variavel = ''%s'';', [cleanVar]);
      FQuery.Open;
      if not FQuery.EOF then
      begin
        Result := FQuery.Fields[0].AsInteger;
        FQuery.Close;
        FTrans.Commit;
        Exit;
      end;
      FQuery.Close;
      FTrans.Commit;
    except
      if FTrans.Active then
        FTrans.Rollback;
    end;
  end;

  Result := inherited Read(TxId, cleanVar);
end;

function TPostgresDatabase.Write(TxId: Integer; const AName: String; ANewValue: Integer): Integer;
var
  cleanVar: String;
  oldVal: Integer;
begin
  cleanVar := Trim(AName);
  oldVal := Read(TxId, cleanVar);

  if FIsConnected then
  begin
    try
      // 1. Registra no Undo Log do PostgreSQL
      ExecuteSQL(Format(
        'INSERT INTO simulador_undo_log (tx_id, variavel, valor_antigo, valor_novo) ' +
        'VALUES (%d, ''%s'', %d, %d);',
        [TxId, cleanVar, oldVal, ANewValue]));

      // 2. Atualiza a tabela de dados
      ExecuteSQL(Format(
        'UPDATE simulador_dados SET valor = %d, ultima_tx = %d WHERE variavel = ''%s'';',
        [ANewValue, TxId, cleanVar]));
    except
      // Fallback
    end;
  end;

  // Atualiza espelho em memória
  Result := inherited Write(TxId, cleanVar, ANewValue);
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
  if FIsConnected then
  begin
    try
      ExecuteSQL(Format('DELETE FROM simulador_undo_log WHERE tx_id = %d;', [TxId]));
    except
      // Fallback
    end;
  end;
end;

procedure TPostgresDatabase.Rollback(TxId: Integer; out RolledBackVars: TStringDynArray);
type
  TUndoItem = record
    VarName: String;
    OldVal: Integer;
  end;
var
  undoItems: array of TUndoItem;
  count, i: Integer;
begin
  if FIsConnected then
  begin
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

  // Também aplica rollback ao espelho em memória e preenche RolledBackVars
  inherited Rollback(TxId, RolledBackVars);
end;

function TPostgresDatabase.GetValue(const AName: String): Integer;
begin
  Result := Read(0, AName);
end;

function TPostgresDatabase.HasVariable(const AName: String): Boolean;
var
  cleanVar: String;
begin
  cleanVar := Trim(AName);
  if FIsConnected then
  begin
    try
      if not FTrans.Active then
        FTrans.StartTransaction;
      FQuery.Close;
      FQuery.SQL.Text := Format('SELECT 1 FROM simulador_dados WHERE variavel = ''%s'';', [cleanVar]);
      FQuery.Open;
      Result := not FQuery.EOF;
      FQuery.Close;
      FTrans.Commit;
      Exit;
    except
      if FTrans.Active then
        FTrans.Rollback;
    end;
  end;
  Result := inherited HasVariable(cleanVar);
end;

function TPostgresDatabase.GetVariablesFormatted: String;
var
  vName: String;
  val: Integer;
begin
  if FIsConnected then
  begin
    try
      if not FTrans.Active then
        FTrans.StartTransaction;
      FQuery.Close;
      FQuery.SQL.Text := 'SELECT variavel, valor FROM simulador_dados ORDER BY variavel;';
      FQuery.Open;
      Result := '';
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
      Exit;
    except
      if FTrans.Active then
        FTrans.Rollback;
    end;
  end;

  Result := inherited GetVariablesFormatted;
end;

function TPostgresDatabase.GetUndoLogCountForTx(TxId: Integer): Integer;
begin
  if FIsConnected then
  begin
    try
      if not FTrans.Active then
        FTrans.StartTransaction;
      FQuery.Close;
      FQuery.SQL.Text := Format('SELECT COUNT(*) FROM simulador_undo_log WHERE tx_id = %d;', [TxId]);
      FQuery.Open;
      Result := FQuery.Fields[0].AsInteger;
      FQuery.Close;
      FTrans.Commit;
      Exit;
    except
      if FTrans.Active then
        FTrans.Rollback;
    end;
  end;
  Result := inherited GetUndoLogCountForTx(TxId);
end;

procedure TPostgresDatabase.LogExecutionStep(StepNum: Integer; const KindStr: String; TxId: Integer;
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
    // Não interrompe simulação se falhar log no BD
  end;
end;

procedure TPostgresDatabase.LogStepToDB(StepNum: Integer; const KindStr: String; TxId: Integer;
  const OpStr, Msg, Details: String);
begin
  LogExecutionStep(StepNum, KindStr, TxId, OpStr, Msg, Details);
end;

end.
