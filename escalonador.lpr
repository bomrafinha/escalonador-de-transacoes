{=============================================================================
  Programa Principal (Lazarus Project): escalonador.lpr
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Ponto de entrada compatível com Lazarus IDE e Free Pascal.
             Suporta execução interativa via console com cores ANSI e
             execução em lote via linha de comando para testes.
=============================================================================}
program escalonador;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes,
  uTypes, uLogger, uDatabase, uPostgresDatabase, uLockManager, uDeadlockDetector, uParser, uScheduler, uUI;

var
  GDatabase: TDatabase;
  GPostgresDB: TPostgresDatabase = nil;
  GUsePostgres: Boolean = False;
  GLockManager: TLockManager;
  GWFG: TWaitForGraph;
  GScheduler: TStrict2PLScheduler;

  GStepByStep: Boolean = True;
  GCriterion: TVictimCriterion = vcFewestOpsInHF;
  GAutoAdvance: Boolean = False;

procedure RunSimulation(const InputHistoryText: String; const SourceDescription: String; InteractivePrompt: Boolean = True);
var
  parseRes: TParseResult;
  navCh: Char;
  saveResp, outPath: String;
begin
  try
    LogInfo('App', Format('Iniciando simulação: %s', [SourceDescription]));
    parseRes := THistoryParser.ParseHistory(InputHistoryText);
    if not parseRes.Success then
    begin
      WriteLn;
      WriteLn(TConsoleUI.Colorize(Format('ERRO DE SINTAXE NA ENTRADA: %s', [parseRes.ErrorMessage]), acBrightRed));
      LogError('App', Format('Erro de sintaxe na entrada: %s', [parseRes.ErrorMessage]));
      if InteractivePrompt then
      begin
        WriteLn(TConsoleUI.Bold('Pressione [Enter] para continuar...'));
        ReadLn;
      end;
      Exit;
    end;

    try
      GScheduler.VictimCriterion := GCriterion;
      GScheduler.LoadHistory(parseRes.History);
    finally
      parseRes.History.Free;
    end;

    TConsoleUI.ClearScreen;
    TConsoleUI.PrintBanner;
    WriteLn;
    WriteLn(TConsoleUI.Bold(Format('  Iniciando Simulação: %s', [SourceDescription])));
    WriteLn('  HI Original: ', TConsoleUI.Colorize(GScheduler.GetOriginalHIString, acBrightYellow));
    WriteLn('  Critério de Vítima: ', TConsoleUI.Colorize(VictimCriterionToStr(GCriterion), acBrightCyan));
    WriteLn;
    TConsoleUI.PrintLine(78, '=');

    GAutoAdvance := not GStepByStep;

    while not GScheduler.IsFinished do
    begin
      if not GScheduler.StepForward then
        Break;

      TConsoleUI.RenderStep(GScheduler.LogEntries[High(GScheduler.LogEntries)], GScheduler.GetSnapshot);

      if not GAutoAdvance then
      begin
        navCh := TConsoleUI.PromptStepNavigation;
        if navCh = 'C' then
          GAutoAdvance := True
        else if navCh = 'Q' then
        begin
          WriteLn;
          WriteLn(TConsoleUI.Colorize('Simulação interrompida pelo usuário.', acYellow));
          LogWarn('App', 'Simulação interrompida pelo usuário.');
          Break;
        end;
      end;
    end;

    TConsoleUI.RenderFinalSummary(GScheduler);
    LogInfo('App', Format('Simulação concluída: %d passos executados, %d deadlocks tratados.',
      [Length(GScheduler.LogEntries), GScheduler.DeadlocksResolved]));
    // Grava automaticamente o relatório final consolidado no log de resultados
    LogResult(TConsoleUI.GenerateReportText(GScheduler));

    if InteractivePrompt then
    begin
      WriteLn;
      Write(TConsoleUI.Bold('Deseja salvar o relatório completo em arquivo? [s/N]: '));
      ReadLn(saveResp);
      saveResp := UpperCase(Trim(saveResp));
      if (saveResp = 'S') or (saveResp = 'SIM') or (saveResp = 'Y') then
      begin
        Write(TConsoleUI.Bold('Informe o nome do arquivo [relatorio_execucao.txt]: '));
        ReadLn(outPath);
        if Trim(outPath) = '' then
          outPath := 'relatorio_execucao.txt';
        TConsoleUI.SaveReportToFile(outPath, GScheduler);
        WriteLn(TConsoleUI.Colorize(Format('Relatório salvo com sucesso em "%s"!', [outPath]), acBrightGreen));
      end;

      WriteLn;
      WriteLn(TConsoleUI.Bold('Pressione [Enter] para retornar ao menu principal...'));
      ReadLn;
    end;
  except
    on E: Exception do
    begin
      LogError('App', Format('Erro durante execução da simulação: %s', [E.Message]));
      WriteLn;
      WriteLn(TConsoleUI.Colorize(Format('ERRO NA SIMULAÇÃO: %s', [E.Message]), acBrightRed));
      if InteractivePrompt then
      begin
        WriteLn(TConsoleUI.Bold('Pressione [Enter] para continuar...'));
        ReadLn;
      end;
    end;
  end;
end;

procedure ExecuteScenario(ScenarioNum: Integer; InteractivePrompt: Boolean = True);
var
  hiStr, desc: String;
begin
  case ScenarioNum of
    1:
    begin
      desc := 'Cenário 1: Execução Serial Sem Conflitos';
      hiStr := 'r1(x) w1(x) c1 r2(y) w2(y) c2';
    end;
    2:
    begin
      desc := 'Cenário 2: Conflito, Delay e Liberação no Commit (Strict 2PL)';
      hiStr := 'w1(x) r2(x) c1 c2';
    end;
    3:
    begin
      desc := 'Cenário 3: Upgrade de Lock (S -> X)';
      hiStr := 'r1(x) r2(y) w1(x) c1 c2';
    end;
    4:
    begin
      desc := 'Cenário 4: Deadlock Clássico 2x2 com Rollback e Reinício';
      hiStr := 'r1(x) r2(y) w1(y) w2(x) c1 c2';
    end;
    5:
    begin
      desc := 'Cenário 5: Deadlock em Ciclo de 3 Transações (T1 -> T2 -> T3 -> T1)';
      hiStr := 'r1(x) r2(y) r3(z) w1(y) w2(z) w3(x) c1 c2 c3';
    end;
    6:
    begin
      desc := 'Cenário 6: Múltiplas Leituras Concorrentes (S-Lock Compartilhado)';
      hiStr := 'r1(x) r2(x) r3(x) w1(y) c1 c2 c3';
    end;
  else
    Exit;
  end;

  RunSimulation(hiStr, desc, InteractivePrompt);
end;

procedure HandleManualInput;
var
  inputStr: String;
begin
  TConsoleUI.ClearScreen;
  TConsoleUI.PrintBanner;
  WriteLn;
  WriteLn(TConsoleUI.Bold('  DIGITAÇÃO MANUAL DA HISTÓRIA INICIAL (HI):'));
  WriteLn;
  WriteLn(TConsoleUI.Colorize('  Exemplos de sintaxe aceitos:', acDim));
  WriteLn(TConsoleUI.Colorize('    • r1(x) w1(x) r2(y) w2(y) c1 c2', acDim));
  WriteLn(TConsoleUI.Colorize('    • r1[x]; w1[x, 100]; c1', acDim));
  WriteLn(TConsoleUI.Colorize('    • r(1, x) w(1, x) c(1)', acDim));
  WriteLn;
  TConsoleUI.PrintLine(78, '-');
  Write(TConsoleUI.Bold('  Digite a sequência de operações (HI): '));
  ReadLn(inputStr);

  if Trim(inputStr) = '' then
  begin
    WriteLn(TConsoleUI.Colorize('Entrada vazia. Operação cancelada.', acYellow));
    WriteLn(TConsoleUI.Bold('Pressione [Enter] para continuar...'));
    ReadLn;
    Exit;
  end;

  RunSimulation(inputStr, 'História informada manualmente pelo usuário');
end;

procedure HandleFileInput;
var
  filePath: String;
  parseRes: TParseResult;
  hiStr: String;
begin
  TConsoleUI.ClearScreen;
  TConsoleUI.PrintBanner;
  WriteLn;
  WriteLn(TConsoleUI.Bold('  CARREGAR HISTÓRIA INICIAL (HI) DE ARQUIVO:'));
  WriteLn;
  Write(TConsoleUI.Bold('  Informe o caminho do arquivo (ex: exemplos/cenario4_deadlock_classico.txt): '));
  ReadLn(filePath);
  filePath := Trim(filePath);

  if filePath = '' then
    Exit;

  parseRes := THistoryParser.LoadFromFile(filePath);
  if not parseRes.Success then
  begin
    WriteLn;
    WriteLn(TConsoleUI.Colorize(Format('ERRO AO CARREGAR ARQUIVO: %s', [parseRes.ErrorMessage]), acBrightRed));
    WriteLn(TConsoleUI.Bold('Pressione [Enter] para continuar...'));
    ReadLn;
    Exit;
  end;

  try
    hiStr := parseRes.History.ToString;
  finally
    parseRes.History.Free;
  end;

  RunSimulation(hiStr, Format('Arquivo "%s"', [filePath]));
end;

procedure HandleCriterionSelection;
var
  optStr: String;
  val: Integer;
begin
  TConsoleUI.PrintCriterionMenu(GCriterion);
  ReadLn(optStr);
  if TryStrToInt(Trim(optStr), val) and (val >= 1) and (val <= 5) then
  begin
    GCriterion := TVictimCriterion(val - 1);
    GScheduler.VictimCriterion := GCriterion;
    WriteLn;
    WriteLn(TConsoleUI.Colorize(Format('Critério atualizado para: %s',
      [VictimCriterionToStr(GCriterion)]), acBrightGreen));
    WriteLn(TConsoleUI.Bold('Pressione [Enter] para continuar...'));
    ReadLn;
  end;
end;

procedure RunTestsAndPause;
var
  cmd: String;
begin
  TConsoleUI.ClearScreen;
  WriteLn(TConsoleUI.Bold('Executando bateria de testes automatizados...'));
  WriteLn;
  cmd := './bin/test_suite';
  if not FileExists('bin/test_suite') then
    cmd := 'make test';
  ExecuteProcess('/bin/sh', ['-c', cmd]);
  WriteLn;
  WriteLn(TConsoleUI.Bold('Pressione [Enter] para retornar ao menu principal...'));
  ReadLn;
end;

function GetCurrentDBBackendName: String;
begin
  if GUsePostgres and (GPostgresDB <> nil) and GPostgresDB.IsConnected then
    Result := 'PostgreSQL (escalonador_sgbd)'
  else
    Result := 'Memória (RAM)';
end;

procedure ToggleDatabaseBackend;
begin
  TConsoleUI.ClearScreen;
  TConsoleUI.PrintBanner;
  WriteLn;
  WriteLn(TConsoleUI.Bold('  GERENCIAMENTO DO BANCO DE DADOS:'));
  WriteLn;

  if not GUsePostgres then
  begin
    WriteLn('  Conectando ao PostgreSQL local (banco: escalonador_sgbd, usuário: rafinha)...');
    if GPostgresDB = nil then
      GPostgresDB := TPostgresDatabase.Create('escalonador_sgbd', 'rafinha', '');

    if GPostgresDB.IsConnected then
    begin
      GUsePostgres := True;
      GScheduler.Database := GPostgresDB;
      WriteLn;
      WriteLn(TConsoleUI.Colorize('  [OK] Conexão com PostgreSQL estabelecida com sucesso!', acBrightGreen));
      WriteLn(TConsoleUI.Colorize('       Tabelas ativas: simulador_dados, simulador_undo_log, simulador_historico_execucoes', acDim));
    end
    else
    begin
      WriteLn;
      WriteLn(TConsoleUI.Colorize('  [ERRO] Não foi possível conectar ao PostgreSQL. Mantendo banco em Memória.', acBrightRed));
    end;
  end
  else
  begin
    GUsePostgres := False;
    GScheduler.Database := GDatabase;
    WriteLn(TConsoleUI.Colorize('  [OK] Banco de dados alterado para Memória (RAM)!', acBrightCyan));
  end;

  WriteLn;
  WriteLn(TConsoleUI.Bold('Pressione [Enter] para retornar ao menu principal...'));
  ReadLn;
end;

procedure InteractiveLoop;
var
  optStr: String;
  opt: Integer;
  scenStr: String;
  scenNum: Integer;
begin
  repeat
    TConsoleUI.ClearScreen;
    TConsoleUI.PrintMainMenu(GStepByStep, GCriterion, GetCurrentDBBackendName);
    ReadLn(optStr);

    if not TryStrToInt(Trim(optStr), opt) then
      opt := -1;

    case opt of
      1:
      begin
        TConsoleUI.PrintScenariosMenu;
        ReadLn(scenStr);
        if TryStrToInt(Trim(scenStr), scenNum) and (scenNum >= 1) and (scenNum <= 6) then
          ExecuteScenario(scenNum);
      end;
      2: HandleManualInput;
      3: HandleFileInput;
      4:
      begin
        GStepByStep := not GStepByStep;
      end;
      5: HandleCriterionSelection;
      6: ToggleDatabaseBackend;
      7: RunTestsAndPause;
      0:
      begin
        WriteLn;
        WriteLn(TConsoleUI.Colorize('Encerrando o simulador. Até logo!', acBrightCyan));
        Break;
      end;
    else
      WriteLn(TConsoleUI.Colorize('Opção inválida. Pressione [Enter]...', acBrightRed));
      ReadLn;
    end;
  until False;
end;

procedure PrintUsageHelp;
begin
  WriteLn('Uso: escalonador [OPÇÕES]');
  WriteLn;
  WriteLn('Opções:');
  WriteLn('  -f, --file <caminho>       Carrega e executa uma História Inicial a partir de arquivo texto');
  WriteLn('  -s, --scenario <1..6>      Executa um dos cenários pré-definidos (1 a 6)');
  WriteLn('  -h, --history "<história>" Executa uma história informada diretamente na linha de comando');
  WriteLn('  -a, --auto                 Executa em modo automático contínuo (sem pausas)');
  WriteLn('  --step                     Executa em modo passo a passo interativo');
  WriteLn('  -c, --criterion <1..5>     Define o critério de escolha de vítima em caso de deadlock:');
  WriteLn('                               1: Menor número de operações na HF (padrão)');
  WriteLn('                               2: Transação mais jovem');
  WriteLn('                               3: Transação mais antiga');
  WriteLn('                               4: Solicitante mais recente');
  WriteLn('                               5: Menor quantidade de locks detidos');
  WriteLn('  -o, --output <caminho>     Salva o relatório completo da simulação no arquivo informado');
  WriteLn('  --postgres, --pg           Utiliza PostgreSQL como backend de banco de dados');
  WriteLn('  --no-color                 Desativa códigos de cores ANSI na saída');
  WriteLn('  -v, --verbose              Habilita logs detalhados em nível DEBUG');
  WriteLn('  --log-exec <caminho>       Define o arquivo de log de execução (padrão: execucao.log)');
  WriteLn('  --log-error <caminho>      Define o arquivo de log de erros (padrão: erro.log)');
  WriteLn('  --log-result <caminho>     Define o arquivo de log de resultados (padrão: resultado.log)');
  WriteLn('  --log-dir <diretório>      Define o diretório base para todos os arquivos de log');
  WriteLn('  --log-file <caminho>       Atalho para configurar o log de execução');
  WriteLn('  --log-console              Exibe mensagens de log também no console');
  WriteLn('  --test                     Executa a bateria de testes automatizados');
  WriteLn('  --help                     Exibe esta mensagem de ajuda');
  WriteLn;
  WriteLn('Exemplos:');
  WriteLn('  ./escalonador');
  WriteLn('  ./escalonador --scenario 4 --auto');
  WriteLn('  ./escalonador --scenario 4 --postgres --auto');
  WriteLn('  ./escalonador -f exemplos/cenario4_deadlock_classico.txt -a -o resultado.txt');
  WriteLn('  ./escalonador -h "r1(x) r2(y) w1(y) w2(x) c1 c2" --auto');
end;

procedure ParseCommandLineAndRun;
var
  i, pCount: Integer;
  param, nextParam: String;
  fileToLoad: String;
  historyToRun: String;
  scenarioToRun: Integer;
  outputReportPath: String;
  hasCliExecution: Boolean;
  val: Integer;
  parseRes: TParseResult;
begin
  pCount := ParamCount;
  if pCount = 0 then
  begin
    InteractiveLoop;
    Exit;
  end;

  fileToLoad := '';
  historyToRun := '';
  scenarioToRun := 0;
  outputReportPath := '';
  hasCliExecution := False;

  i := 1;
  while i <= pCount do
  begin
    param := ParamStr(i);

    if (param = '--help') or (param = '-?') then
    begin
      PrintUsageHelp;
      Exit;
    end
    else if param = '--no-color' then
      TConsoleUI.UseColors := False
    else if (param = '-v') or (param = '--verbose') then
      GLogger.MinLevel := llDebug
    else if param = '--log-console' then
      GLogger.LogToConsole := True
    else if param = '--log-exec' then
    begin
      Inc(i);
      if i <= pCount then
        GLogger.ExecutionLogPath := ParamStr(i);
    end
    else if param = '--log-error' then
    begin
      Inc(i);
      if i <= pCount then
        GLogger.ErrorLogPath := ParamStr(i);
    end
    else if param = '--log-result' then
    begin
      Inc(i);
      if i <= pCount then
        GLogger.ResultLogPath := ParamStr(i);
    end
    else if param = '--log-dir' then
    begin
      Inc(i);
      if i <= pCount then
        GLogger.SetLogDirectory(ParamStr(i));
    end
    else if param = '--log-file' then
    begin
      Inc(i);
      if i <= pCount then
        GLogger.ExecutionLogPath := ParamStr(i);
    end
    else if (param = '-a') or (param = '--auto') then
      GStepByStep := False
    else if param = '--step' then
      GStepByStep := True
    else if (param = '--postgres') or (param = '--pg') then
    begin
      if GPostgresDB = nil then
        GPostgresDB := TPostgresDatabase.Create('escalonador_sgbd', 'rafinha', '');
      if GPostgresDB.IsConnected then
      begin
        GUsePostgres := True;
        GScheduler.Database := GPostgresDB;
      end
      else
        WriteLn(TConsoleUI.Colorize('Aviso: Falha ao conectar ao PostgreSQL. Mantendo banco em Memória.', acYellow));
    end
    else if param = '--test' then
    begin
      RunTestsAndPause;
      Exit;
    end
    else if (param = '-f') or (param = '--file') then
    begin
      Inc(i);
      if i <= pCount then
      begin
        fileToLoad := ParamStr(i);
        hasCliExecution := True;
      end;
    end
    else if (param = '-h') or (param = '--history') then
    begin
      Inc(i);
      if i <= pCount then
      begin
        historyToRun := ParamStr(i);
        hasCliExecution := True;
      end;
    end
    else if (param = '-s') or (param = '--scenario') then
    begin
      Inc(i);
      if (i <= pCount) and TryStrToInt(ParamStr(i), val) then
      begin
        scenarioToRun := val;
        hasCliExecution := True;
      end;
    end
    else if (param = '-c') or (param = '--criterion') then
    begin
      Inc(i);
      if (i <= pCount) and TryStrToInt(ParamStr(i), val) and (val >= 1) and (val <= 5) then
        GCriterion := TVictimCriterion(val - 1);
    end
    else if (param = '-o') or (param = '--output') then
    begin
      Inc(i);
      if i <= pCount then
        outputReportPath := ParamStr(i);
    end;

    Inc(i);
  end;

  if hasCliExecution then
  begin
    if fileToLoad <> '' then
    begin
      nextParam := Format('Arquivo "%s"', [fileToLoad]);
      parseRes := THistoryParser.LoadFromFile(fileToLoad);
      if parseRes.Success then
      begin
        try
          RunSimulation(parseRes.History.ToString, nextParam, False);
        finally
          parseRes.History.Free;
        end;
      end
      else
        WriteLn(TConsoleUI.Colorize('Erro ao ler arquivo: ' + parseRes.ErrorMessage, acBrightRed));
    end
    else if scenarioToRun > 0 then
      ExecuteScenario(scenarioToRun, False)
    else if historyToRun <> '' then
      RunSimulation(historyToRun, 'História informada via linha de comando', False);

    if outputReportPath <> '' then
    begin
      TConsoleUI.SaveReportToFile(outputReportPath, GScheduler);
      WriteLn(Format('Relatório salvo com sucesso em "%s".', [outputReportPath]));
    end;
  end
  else
    InteractiveLoop;
end;

{ ========================================================================= }
{ PONTO DE ENTRADA DO PROGRAMA EXECUTÁVEL (PASCAL MAIN BLOCK)               }
{ ========================================================================= }
{ DIDÁTICA DO PASCAL:
  - 'program <nome>;': Indica o início do programa executável (.lpr).
  - O bloco executável principal começa com 'begin' e termina com 'end.' (com ponto final).
  - PADRÃO OURO DE GERENCIAMENTO DE MEMÓRIA ('try..finally'):
    Em linguagens sem Garbage Collector (como C++ e Pascal), todo objeto alocado na
    Heap com '.Create' deve ser desalocado com '.Free'. O bloco 'try..finally'
    garante que os objetos sejam SEMPRE destruídos, prevenindo vazamentos de memória
    (memory leaks) mesmo em caso de erro.
  - CAPTURA GLOBAL DE EXCEÇÕES ('try..except on E: Exception'):
    Garante robustez industrial: nenhum erro inesperado derruba o processo sem antes
    gravar o erro fatal no log de auditoria e exibir uma mensagem amigável. }
begin
  try
    // 1. Instanciação dos componentes de domínio na Heap
    GDatabase := TDatabase.Create;
    GLockManager := TLockManager.Create;
    GWFG := TWaitForGraph.Create;
    GScheduler := TStrict2PLScheduler.Create(GDatabase, GLockManager, GWFG);
    try
      // 2. Executa a interface (seja CLI por argumentos ou Menu Interativo)
      ParseCommandLineAndRun;
    finally
      // 3. Destruição segura e desalocação de todos os objetos na ordem inversa
      GScheduler.Free;
      GWFG.Free;
      GLockManager.Free;
      if GPostgresDB <> nil then
        GPostgresDB.Free;
      GDatabase.Free;
    end;
  except
    on E: Exception do
    begin
      // 4. Registro no subsistema de logs e encerramento com código de erro
      LogFatal('Main', Format('Exceção fatal não tratada na execução principal: %s: %s', [E.ClassName, E.Message]));
      WriteLn(TConsoleUI.Colorize(Format('ERRO FATAL: [%s] %s', [E.ClassName, E.Message]), acBrightRed));
      ExitCode := 1;
    end;
  end;
end.
