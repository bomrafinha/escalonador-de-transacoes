{=============================================================================
  Programa de Testes: test_suite
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Bateria automatizada de testes unitários e de integração para
             validação de todas as propriedades e requisitos do trabalho,
             utilizando arquitetura Orientada a Objetos (OO).

  ---------------------------------------------------------------------------
  GUIA TEÓRICO E DIDÁTICO: O PAPEL DOS TESTES AUTOMATIZADOS NO PROJETO
  ---------------------------------------------------------------------------
  1. METODOLOGIA DE TESTES:
     - Cada procedimento testa um aspecto isolado do motor de concorrência:
       * Teste 1: Valida o analisador léxico/sintático (Parser) com múltiplos formatos.
       * Teste 2: Valida escalonamento serial sem dependências conflitantes.
       * Teste 3: Valida compatibilidade de múltiplos S-locks (leituras simultâneas).
       * Teste 4: Valida entrada em DELAY por conflito e liberação atômica no Commit.
       * Teste 5: Valida elevação de bloqueio (Lock Upgrade S -> X).
       * Teste 6: Valida detecção e recuperação de Deadlock clássico (ciclo de 2 nós).
       * Teste 7: Valida Deadlock em ciclo complexo de 3 nós (T1 -> T2 -> T3 -> T1).
       * Teste 8: Valida o desfazimento no banco via Undo Log (Atomicidade ACID).
       * Teste 9: Valida a integração com PostgreSQL real (tabelas e SQL físico).
       * Teste 10: Valida a hierarquia de exceções personalizadas e o subsistema de logs.

  2. GARANTIA DE ZERO REGRESSÕES:
     - Sempre que alteramos o código, 'make test' executa todos os 55 testes
       em fração de segundo, garantindo que nada foi quebrado.
=============================================================================}
program test_suite;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes,
  uTypes, uLogger, uDatabase, uPostgresDatabase, uLockManager, uDeadlockDetector, uParser, uScheduler;

var
  TotalTests: Integer = 0;
  PassedTests: Integer = 0;
  FailedTests: Integer = 0;

procedure AssertTrue(Condition: Boolean; const TestName: String; const Details: String = '');
begin
  Inc(TotalTests);
  if Condition then
  begin
    Inc(PassedTests);
    WriteLn('  [PASS] ', TestName);
  end
  else
  begin
    Inc(FailedTests);
    WriteLn('  [FAIL] ', TestName);
    if Details <> '' then
      WriteLn('         Detalhes: ', Details);
  end;
end;

function ReadFileContent(const FilePath: String): String;
var
  tf: TextFile;
  line: String;
begin
  Result := '';
  if not FileExists(FilePath) then Exit;
  AssignFile(tf, FilePath);
  {$I-}
  Reset(tf);
  {$I+}
  if IOResult = 0 then
  begin
    while not Eof(tf) do
    begin
      ReadLn(tf, line);
      Result := Result + line + sLineBreak;
    end;
    CloseFile(tf);
  end;
end;

procedure TestParser;
var
  res: TParseResult;
begin
  WriteLn('--- Teste 1: Parser de Histórias (Orientado a Objetos) ---');

  // Formato compacto
  res := THistoryParser.ParseHistory('r1(x) w1(x) c1');
  try
    AssertTrue(res.Success, 'Parser formato compacto r1(x) w1(x) c1');
    AssertTrue(res.History.Count = 3, 'Quantidade de operações = 3');
    AssertTrue(res.History[0] is TReadOperation, 'Primeira op é TReadOperation');
    AssertTrue(res.History[0].Item = 'x', 'Item de leitura é x');
    AssertTrue(res.History[1] is TWriteOperation, 'Segunda op é TWriteOperation');
    AssertTrue(res.History[2] is TCommitOperation, 'Terceira op é TCommitOperation');
  finally
    res.History.Free;
  end;

  // Formato com colchetes e vírgula
  res := THistoryParser.ParseHistory('r1[x]; w1[x, 50]; c1');
  try
    AssertTrue(res.Success, 'Parser formato colchetes com ponto-e-vírgula');
    AssertTrue((res.History[1] is TWriteOperation) and
      TWriteOperation(res.History[1]).HasExplicitValue and
      (TWriteOperation(res.History[1]).Value = 50),
      'Valor explícito 50 capturado na escrita');
  finally
    res.History.Free;
  end;

  // Formato funcional r(1, x)
  res := THistoryParser.ParseHistory('r(1, x) w(1, x) c(1)');
  try
    AssertTrue(res.Success, 'Parser formato funcional r(1, x)');
    AssertTrue((res.History[0].TxId = 1) and (res.History[0].Item = 'x'),
      'Parâmetros transação e item identificados');
  finally
    res.History.Free;
  end;
end;

procedure TestSerialExecution;
var
  db: TDatabase;
  lm: TLockManager;
  wfg: TWaitForGraph;
  sched: TStrict2PLScheduler;
  res: TParseResult;
begin
  WriteLn(sLineBreak + '--- Teste 2: Execução Serial Sem Conflitos ---');
  db := TDatabase.Create;
  lm := TLockManager.Create;
  wfg := TWaitForGraph.Create;
  sched := TStrict2PLScheduler.Create(db, lm, wfg);
  try
    res := THistoryParser.ParseHistory('r1(x) w1(x) c1 r2(y) w2(y) c2');
    sched.LoadHistory(res.History);
    res.History.Free;

    sched.RunToEnd;

    AssertTrue(sched.IsFinished, 'Simulação finalizou com sucesso');
    AssertTrue(sched.DeadlocksResolved = 0, 'Zero deadlocks detectados');
    AssertTrue(sched.FinalHistory.Count = 6, 'HF contém todas as 6 operações');
    AssertTrue(sched.GetHFString = 'r1(x) w1(x) c1 r2(y) w2(y) c2', 'Ordem da HF preservada');
  finally
    sched.Free;
    wfg.Free;
    lm.Free;
    db.Free;
  end;
end;

procedure TestSharedLocks;
var
  db: TDatabase;
  lm: TLockManager;
  wfg: TWaitForGraph;
  sched: TStrict2PLScheduler;
  res: TParseResult;
begin
  WriteLn(sLineBreak + '--- Teste 3: Múltiplas Leituras Compartilhadas (S-Lock) ---');
  db := TDatabase.Create;
  lm := TLockManager.Create;
  wfg := TWaitForGraph.Create;
  sched := TStrict2PLScheduler.Create(db, lm, wfg);
  try
    res := THistoryParser.ParseHistory('r1(x) r2(x) r3(x) c1 c2 c3');
    sched.LoadHistory(res.History);
    res.History.Free;

    sched.RunToEnd;

    AssertTrue(sched.IsFinished, 'Simulação de leituras simultâneas finalizou');
    AssertTrue(sched.DeadlocksResolved = 0, 'Zero deadlocks');
    AssertTrue(sched.GetHFString = 'r1(x) r2(x) r3(x) c1 c2 c3', 'Todas as leituras executadas sem atraso');
  finally
    sched.Free;
    wfg.Free;
    lm.Free;
    db.Free;
  end;
end;

procedure TestDelayAndStrictCommitRelease;
var
  db: TDatabase;
  lm: TLockManager;
  wfg: TWaitForGraph;
  sched: TStrict2PLScheduler;
  res: TParseResult;
begin
  WriteLn(sLineBreak + '--- Teste 4: Conflito, Delay e Liberação no Commit (Strict 2PL) ---');
  db := TDatabase.Create;
  lm := TLockManager.Create;
  wfg := TWaitForGraph.Create;
  sched := TStrict2PLScheduler.Create(db, lm, wfg);
  try
    res := THistoryParser.ParseHistory('w1(x) r2(x) c1 c2');
    sched.LoadHistory(res.History);
    res.History.Free;

    sched.RunToEnd;

    AssertTrue(sched.IsFinished, 'Simulação finalizou');
    AssertTrue(sched.DeadlocksResolved = 0, 'Zero deadlocks');
    AssertTrue(sched.GetHFString = 'w1(x) c1 r2(x) c2',
      'Ordem da HF reflete delay e desobstrução no commit: w1(x) c1 r2(x) c2',
      Format('Obtido: %s', [sched.GetHFString]));
  finally
    sched.Free;
    wfg.Free;
    lm.Free;
    db.Free;
  end;
end;

procedure TestLockUpgrade;
var
  db: TDatabase;
  lm: TLockManager;
  wfg: TWaitForGraph;
  sched: TStrict2PLScheduler;
  res: TParseResult;
begin
  WriteLn(sLineBreak + '--- Teste 5: Upgrade de Lock (S -> X) ---');
  db := TDatabase.Create;
  lm := TLockManager.Create;
  wfg := TWaitForGraph.Create;
  sched := TStrict2PLScheduler.Create(db, lm, wfg);
  try
    res := THistoryParser.ParseHistory('r1(x) w1(x) c1');
    sched.LoadHistory(res.History);
    res.History.Free;

    sched.RunToEnd;

    AssertTrue(sched.IsFinished, 'Simulação finalizou');
    AssertTrue(sched.GetHFString = 'r1(x) w1(x) c1', 'Upgrade concedido e HF correta');
  finally
    sched.Free;
    wfg.Free;
    lm.Free;
    db.Free;
  end;
end;

procedure TestClassicDeadlock2Tx;
var
  db: TDatabase;
  lm: TLockManager;
  wfg: TWaitForGraph;
  sched: TStrict2PLScheduler;
  res: TParseResult;
begin
  WriteLn(sLineBreak + '--- Teste 6: Deadlock Clássico (Ciclo de 2 Transações) ---');
  db := TDatabase.Create;
  lm := TLockManager.Create;
  wfg := TWaitForGraph.Create;
  sched := TStrict2PLScheduler.Create(db, lm, wfg);
  try
    res := THistoryParser.ParseHistory('r1(x) r2(y) w1(y) w2(x) c1 c2');
    sched.LoadHistory(res.History);
    res.History.Free;

    sched.RunToEnd;

    AssertTrue(sched.IsFinished, 'Simulação com deadlock finalizou completamente');
    AssertTrue(sched.DeadlocksResolved >= 1, 'Deadlock detectado e tratado com sucesso');
    AssertTrue(sched.TotalRollbacks >= 1, 'Rollback da vítima executado');
    AssertTrue(Pos('c1', sched.GetHFString) > 0, 'c1 presente na HF final');
    AssertTrue(Pos('c2', sched.GetHFString) > 0, 'c2 presente na HF final');
    WriteLn('       HF construída: ', sched.GetHFString);
  finally
    sched.Free;
    wfg.Free;
    lm.Free;
    db.Free;
  end;
end;

procedure TestDeadlockCycle3Tx;
var
  db: TDatabase;
  lm: TLockManager;
  wfg: TWaitForGraph;
  sched: TStrict2PLScheduler;
  res: TParseResult;
begin
  WriteLn(sLineBreak + '--- Teste 7: Deadlock com Ciclo de 3 Transações (T1 -> T2 -> T3 -> T1) ---');
  db := TDatabase.Create;
  lm := TLockManager.Create;
  wfg := TWaitForGraph.Create;
  sched := TStrict2PLScheduler.Create(db, lm, wfg);
  try
    res := THistoryParser.ParseHistory('r1(x) r2(y) r3(z) w1(y) w2(z) w3(x) c1 c2 c3');
    sched.LoadHistory(res.History);
    res.History.Free;

    sched.RunToEnd;

    AssertTrue(sched.IsFinished, 'Simulação de deadlock de 3 transações finalizou');
    AssertTrue(sched.DeadlocksResolved >= 1, 'Ciclo de 3 nós detectado e tratado');
    AssertTrue(Pos('c1', sched.GetHFString) > 0, 'T1 comitou');
    AssertTrue(Pos('c2', sched.GetHFString) > 0, 'T2 comitou');
    AssertTrue(Pos('c3', sched.GetHFString) > 0, 'T3 comitou');
    WriteLn('       HF construída: ', sched.GetHFString);
  finally
    sched.Free;
    wfg.Free;
    lm.Free;
    db.Free;
  end;
end;

procedure TestDatabaseRollback;
var
  db: TDatabase;
  rolledBack: TStringDynArray;
begin
  WriteLn(sLineBreak + '--- Teste 8: Rollback e Undo Log no Banco de Dados ---');
  db := TDatabase.Create;
  try
    db.EnsureVariable('saldo', 100);
    AssertTrue(db.GetValue('saldo') = 100, 'Valor inicial configurado para 100');

    // T1 altera saldo para 250
    db.Write(1, 'saldo', 250);
    AssertTrue(db.GetValue('saldo') = 250, 'Valor após escrita de T1 é 250');

    // T1 aborta: deve reverter para 100
    db.Rollback(1, rolledBack);
    AssertTrue(db.GetValue('saldo') = 100, 'Valor após rollback retornou para 100');
    AssertTrue(Length(rolledBack) = 1, 'Undo log registrou 1 reversão');
    SetLength(rolledBack, 0);

    // T2 escreve e comita: valor deve persistir
    db.Write(2, 'saldo', 500);
    db.Commit(2);
    AssertTrue(db.GetValue('saldo') = 500, 'Valor após commit de T2 é 500');
  finally
    db.Free;
  end;
end;

procedure TestPostgresIntegration;
var
  pgDB: TPostgresDatabase;
  rolledBack: TStringDynArray;
  lm: TLockManager;
  wfg: TWaitForGraph;
  sch: TStrict2PLScheduler;
  parseRes: TParseResult;
begin
  WriteLn(sLineBreak + '--- Teste 9: Integração com PostgreSQL Real (sqldb / pqconnection) ---');
  pgDB := TPostgresDatabase.Create('escalonador_sgbd', 'rafinha', '');
  try
    AssertTrue(pgDB.IsConnected, 'PostgreSQL: Conexão ativa com o banco escalonador_sgbd');
    if not pgDB.IsConnected then Exit;

    pgDB.Clear;
    pgDB.EnsureVariable('saldo', 100);
    AssertTrue(pgDB.Read(1, 'saldo') = 100, 'PostgreSQL: Leitura de valor inicial (100)');

    // T1 altera saldo para 250
    pgDB.Write(1, 'saldo', 250);
    AssertTrue(pgDB.Read(1, 'saldo') = 250, 'PostgreSQL: Escrita atualizou tabela simulador_dados para 250');
    AssertTrue(pgDB.GetUndoLogCountForTx(1) = 1, 'PostgreSQL: simulador_undo_log registrou 1 alteração');

    // T1 aborta: deve reverter para 100
    pgDB.Rollback(1, rolledBack);
    AssertTrue(pgDB.Read(0, 'saldo') = 100, 'PostgreSQL: Rollback restaurou valor anterior (100)');
    AssertTrue(pgDB.GetUndoLogCountForTx(1) = 0, 'PostgreSQL: simulador_undo_log de T1 limpo após Rollback');
    SetLength(rolledBack, 0);

    // T2 escreve e comita: valor deve persistir
    pgDB.Write(2, 'saldo', 500);
    pgDB.Commit(2);
    AssertTrue(pgDB.Read(0, 'saldo') = 500, 'PostgreSQL: Commit consolidou valor 500 na tabela');

    // Executa simulação completa de Deadlock (Strict 2PL) sobre o banco PostgreSQL
    parseRes := THistoryParser.ParseHistory('r1(x) r2(y) w1(y) w2(x) c1 c2');
    lm := TLockManager.Create;
    wfg := TWaitForGraph.Create;
    sch := TStrict2PLScheduler.Create(pgDB, lm, wfg);
    try
      sch.LoadHistory(parseRes.History);
      sch.RunToEnd;
      AssertTrue(sch.IsFinished, 'PostgreSQL: Simulação Strict 2PL completada com sucesso');
      AssertTrue(sch.DeadlocksResolved = 1, 'PostgreSQL: Deadlock detectado e resolvido com persistência');
      AssertTrue(pgDB.HasVariable('x') and pgDB.HasVariable('y'), 'PostgreSQL: Variáveis x e y persistidas na tabela');
    finally
      sch.Free;
      wfg.Free;
      lm.Free;
      parseRes.History.Free;
    end;
  finally
    pgDB.Free;
  end;
end;

procedure TestExceptionsAndLogging;
var
  caughtLockEx: Boolean;
  caughtDbEx: Boolean;
  caughtWfgEx: Boolean;
  lm: TLockManager;
  db: TDatabase;
  wfg: TWaitForGraph;
  conflictTxIds: TIntegerDynArray;
  conflictModes: array[0..7] of TLockMode;
  execContent, errContent, resContent: String;
begin
  WriteLn(sLineBreak + '--- Teste 10: Hierarquia de Exceções e Subsistema de Logs ---');

  // 1. ELockException em transação ou item inválido
  caughtLockEx := False;
  lm := TLockManager.Create;
  try
    try
      lm.RequestLock(0, 'x', lmShared, nil, conflictTxIds, conflictModes);
    except
      on E: ELockException do
        caughtLockEx := True;
    end;
    AssertTrue(caughtLockEx, 'ELockException disparada para TxId inválido (<= 0)');

    caughtLockEx := False;
    try
      lm.RequestLock(1, '', lmExclusive, nil, conflictTxIds, conflictModes);
    except
      on E: ELockException do
        caughtLockEx := True;
    end;
    AssertTrue(caughtLockEx, 'ELockException disparada para nome de variável vazio');
  finally
    lm.Free;
  end;

  // 2. EDatabaseException em parâmetros inválidos
  caughtDbEx := False;
  db := TDatabase.Create;
  try
    try
      db.Write(0, 'x', 10);
    except
      on E: EDatabaseException do
        caughtDbEx := True;
    end;
    AssertTrue(caughtDbEx, 'EDatabaseException disparada para TxId inválido na escrita');

    caughtDbEx := False;
    try
      db.Write(1, '', 10);
    except
      on E: EDatabaseException do
        caughtDbEx := True;
    end;
    AssertTrue(caughtDbEx, 'EDatabaseException disparada para item vazio na escrita');
  finally
    db.Free;
  end;

  // 3. EDeadlockException no grafo de espera
  caughtWfgEx := False;
  wfg := TWaitForGraph.Create;
  try
    try
      wfg.AddEdge(0, 1, 'x', lmExclusive, lmShared);
    except
      on E: EDeadlockException do
        caughtWfgEx := True;
    end;
    AssertTrue(caughtWfgEx, 'EDeadlockException disparada para aresta com TxId inválido');
  finally
    wfg.Free;
  end;

  // 4. Subsistema de Logs Separados (uLogger: Execução, Erro e Resultado)
  GLogger.ExecutionLogPath := 'bin/test_exec.log';
  GLogger.ErrorLogPath := 'bin/test_err.log';
  GLogger.ResultLogPath := 'bin/test_res.log';
  GLogger.ClearAllLogs;

  LogInfo('TestModule', 'Mensagem de execucao normal no fluxo');
  LogError('TestModule', 'Mensagem de erro critico de teste');
  LogResult('=== RELATORIO CONSOLIDADO DE TESTE ===' + sLineBreak + 'HF: r1(x) w1(x) c1');

  AssertTrue(FileExists('bin/test_exec.log'), 'Log Execução: Arquivo bin/test_exec.log gerado');
  AssertTrue(FileExists('bin/test_err.log'), 'Log Erro: Arquivo bin/test_err.log gerado');
  AssertTrue(FileExists('bin/test_res.log'), 'Log Resultados: Arquivo bin/test_res.log gerado');

  execContent := ReadFileContent('bin/test_exec.log');
  errContent := ReadFileContent('bin/test_err.log');
  resContent := ReadFileContent('bin/test_res.log');

  AssertTrue(Pos('Mensagem de execucao normal no fluxo', execContent) > 0,
    'Log Execução: Contém fluxo cronológico de execução (INFO)');
  AssertTrue(Pos('Mensagem de erro critico de teste', execContent) > 0,
    'Log Execução: Contém espelhamento cronológico do erro ocorrido');

  AssertTrue(Pos('Mensagem de erro critico de teste', errContent) > 0,
    'Log Erro: Contém a mensagem de erro registrada');
  AssertTrue(Pos('Mensagem de execucao normal no fluxo', errContent) = 0,
    'Log Erro: Isolamento estrito - NÃO contém mensagens normais de execução');

  AssertTrue(Pos('=== RELATORIO CONSOLIDADO DE TESTE ===', resContent) > 0,
    'Log Resultados: Contém cabeçalho do relatório final da simulação');
  AssertTrue(Pos('HF: r1(x) w1(x) c1', resContent) > 0,
    'Log Resultados: Contém a História Final serializada');

  // Restaura caminhos de log padrão
  GLogger.ExecutionLogPath := 'execucao.log';
  GLogger.ErrorLogPath := 'erro.log';
  GLogger.ResultLogPath := 'resultado.log';
end;

begin
  WriteLn('=============================================================================');
  WriteLn('  BATERIA DE TESTES AUTOMATIZADOS - ESCALONADOR 2PL STRICT (SGBD)');
  WriteLn('  Arquitetura Orientada a Objetos (OO) - Compatível com Lazarus');
  WriteLn('=============================================================================');

  TestParser;
  TestSerialExecution;
  TestSharedLocks;
  TestDelayAndStrictCommitRelease;
  TestLockUpgrade;
  TestClassicDeadlock2Tx;
  TestDeadlockCycle3Tx;
  TestDatabaseRollback;
  TestPostgresIntegration;
  TestExceptionsAndLogging;

  WriteLn(sLineBreak + '=============================================================================');
  WriteLn(Format('  RESULTADO: %d/%d testes passaram (%d falhas)',
    [PassedTests, TotalTests, FailedTests]));
  WriteLn('=============================================================================');

  if FailedTests > 0 then
    ExitCode := 1
  else
    ExitCode := 0;
end.
