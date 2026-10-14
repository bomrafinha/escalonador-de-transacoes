{=============================================================================
  Unidade: uUI
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Interface de usuário para terminal com suporte a cores ANSI,
             tabelas formatadas, visualização passo a passo da construção da HF,
             exibição da Tabela de Locks, Grafo de Espera (WFG) e resumo final.

  ---------------------------------------------------------------------------
  GUIA TEÓRICO E DIDÁTICO: INTERFACE RICA DE TERMINAL EM OBJECT PASCAL
  ---------------------------------------------------------------------------
  1. CONSTRUTORES DE CLASSE ('class constructor') E VARIÁVEIS ESTÁTICAS ('class var'):
     - Em Pascal, 'class var' declara uma variável compartilhada por todas as instâncias
       (estática).
     - 'class constructor' é executado automaticamente pelo runtime antes de qualquer
       uso da classe, ideal para inicializar variáveis de classe como 'FUseColors := True'.

  2. ESCAPES ANSI E EXPERIÊNCIA VISUAL:
     - Cores e estilos ('\033[1;32m' para verde brilhante, '\033[0m' para reset)
       são usados para destacar claramente os eventos do escalonador:
       * Verde: Locks concedidos e transações comitadas.
       * Amarelo: Conflitos e entradas em DELAY.
       * Vermelho: Deadlocks detectados e abortos de vítimas.
       * Ciano: Itens de dados e variáveis do banco.
=============================================================================}
unit uUI;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, uTypes, uScheduler, uLogger;

type
  { Cores ANSI para Terminal }
  TANSIColor = (
    acReset,
    acBold,
    acDim,
    acRed,
    acGreen,
    acYellow,
    acBlue,
    acMagenta,
    acCyan,
    acWhite,
    acBrightRed,
    acBrightGreen,
    acBrightYellow,
    acBrightCyan,
    acBrightWhite
  );

  { Classe de Interface com o Usuário }
  TConsoleUI = class
  private
    class var FUseColors: Boolean;
    class function ColorCode(Color: TANSIColor): String;
  public
    class constructor CreateClass;

    class property UseColors: Boolean read FUseColors write FUseColors;

    { Métodos de colorização e formatação }
    class function Colorize(const Text: String; Color: TANSIColor): String;
    class function Bold(const Text: String): String;
    class procedure PrintLine(Len: Integer = 78; Ch: Char = '=');
    class procedure ClearScreen;

    { Telas e Menus }
    class procedure PrintBanner;
    class procedure PrintMainMenu(StepByStepMode: Boolean; Criterion: TVictimCriterion;
      const DBBackendName: String = 'Memória (RAM)');
    class procedure PrintCriterionMenu(CurrentCriterion: TVictimCriterion);
    class procedure PrintScenariosMenu;

    { Renderização do Passo a Passo }
    class procedure RenderStep(const StepLog: TStepLogEntry; const Snap: TSchedulerSnapshot);
    class function PromptStepNavigation: Char;

    { Relatórios e Resumos }
    class procedure RenderFinalSummary(Scheduler: TStrict2PLScheduler);
    class function GenerateReportText(Scheduler: TStrict2PLScheduler): String;
    class procedure SaveReportToFile(const FilePath: String; Scheduler: TStrict2PLScheduler);
  end;

implementation

class constructor TConsoleUI.CreateClass;
begin
  FUseColors := True;
end;

class function TConsoleUI.ColorCode(Color: TANSIColor): String;
begin
  if not FUseColors then Exit('');

  case Color of
    acReset:        Result := #27'[0m';
    acBold:         Result := #27'[1m';
    acDim:          Result := #27'[2m';
    acRed:          Result := #27'[31m';
    acGreen:        Result := #27'[32m';
    acYellow:       Result := #27'[33m';
    acBlue:         Result := #27'[34m';
    acMagenta:      Result := #27'[35m';
    acCyan:         Result := #27'[36m';
    acWhite:        Result := #27'[37m';
    acBrightRed:    Result := #27'[91m';
    acBrightGreen:  Result := #27'[92m';
    acBrightYellow: Result := #27'[93m';
    acBrightCyan:   Result := #27'[96m';
    acBrightWhite:  Result := #27'[97m';
  end;
end;

class function TConsoleUI.Colorize(const Text: String; Color: TANSIColor): String;
begin
  if not FUseColors then
    Result := Text
  else
    Result := ColorCode(Color) + Text + ColorCode(acReset);
end;

class function TConsoleUI.Bold(const Text: String): String;
begin
  if not FUseColors then
    Result := Text
  else
    Result := ColorCode(acBold) + Text + ColorCode(acReset);
end;

class procedure TConsoleUI.PrintLine(Len: Integer; Ch: Char);
begin
  WriteLn(StringOfChar(Ch, Len));
end;

class procedure TConsoleUI.ClearScreen;
begin
  if FUseColors then
    Write(#27'[2J'#27'[H');
end;

class procedure TConsoleUI.PrintBanner;
begin
  WriteLn(Colorize('╔════════════════════════════════════════════════════════════════════════════╗', acBrightCyan));
  WriteLn(Colorize('║         SIMULADOR DE ESCALONADOR DE TRANSAÇÕES - 2PL STRICT (SGBD)         ║', acBrightWhite));
  WriteLn(Colorize('║         Arquitetura Orientada a Objetos (OO) compatível com Lazarus         ║', acCyan));
  WriteLn(Colorize('╚════════════════════════════════════════════════════════════════════════════╝', acBrightCyan));
end;

class procedure TConsoleUI.PrintMainMenu(StepByStepMode: Boolean; Criterion: TVictimCriterion;
  const DBBackendName: String);
var
  modeStr, dbStr: String;
begin
  PrintBanner;
  WriteLn;
  WriteLn(Bold('  CONFIGURAÇÕES ATUAIS:'));
  if StepByStepMode then
    modeStr := Colorize('PASSO A PASSO (Interativo)', acBrightYellow)
  else
    modeStr := Colorize('AUTOMÁTICO (Direto)', acBrightGreen);

  if Pos('PostgreSQL', DBBackendName) > 0 then
    dbStr := Colorize(DBBackendName, acBrightGreen)
  else
    dbStr := Colorize(DBBackendName, acBrightCyan);

  WriteLn('    • Banco de Dados: ', dbStr);
  WriteLn('    • Modo de Execução: ', modeStr);
  WriteLn('    • Critério de Vítima (Deadlock): ', Colorize(VictimCriterionToStr(Criterion), acBrightCyan));
  WriteLn;
  WriteLn(Bold('  MENU PRINCIPAL:'));
  WriteLn('    [1] Executar Cenário Pré-definido (Exemplos Prontos)');
  WriteLn('    [2] Digitar História Inicial (HI) manualmente');
  WriteLn('    [3] Carregar História Inicial (HI) de arquivo texto');
  WriteLn('    [4] Alternar Modo de Execução (Passo a Passo / Automático)');
  WriteLn('    [5] Alterar Critério de Escolha da Vítima de Deadlock');
  WriteLn('    [6] Alternar Banco de Dados (Memória RAM <-> PostgreSQL)');
  WriteLn('    [7] Executar Bateria de Testes Automatizados');
  WriteLn('    [0] Sair');
  WriteLn;
  PrintLine(78, '-');
  Write(Bold('  Escolha uma opção [0-7]: '));
end;

class procedure TConsoleUI.PrintCriterionMenu(CurrentCriterion: TVictimCriterion);
var
  c: TVictimCriterion;
  mark: String;
begin
  ClearScreen;
  PrintBanner;
  WriteLn;
  WriteLn(Bold('  SELEÇÃO DO CRITÉRIO DE ESCOLHA DA VÍTIMA DE DEADLOCK:'));
  WriteLn;

  for c := Low(TVictimCriterion) to High(TVictimCriterion) do
  begin
    if c = CurrentCriterion then
      mark := Colorize('[* ATIVO] ', acBrightGreen)
    else
      mark := '          ';

    WriteLn(Format('    [%d] %s%s', [Ord(c) + 1, mark, Bold(VictimCriterionToStr(c))]));
    WriteLn(Colorize('        ' + VictimCriterionDescription(c), acDim));
    WriteLn;
  end;

  PrintLine(78, '-');
  Write(Bold('  Selecione o critério [1-5] ou [0] para manter: '));
end;

class procedure TConsoleUI.PrintScenariosMenu;
begin
  ClearScreen;
  PrintBanner;
  WriteLn;
  WriteLn(Bold('  CENÁRIOS PRÉ-DEFINIDOS DE TESTE:'));
  WriteLn;
  WriteLn('    [1] Execução Serial Sem Conflitos (T1 e T2 independentes)');
  WriteLn('        HI: r1(x) w1(x) c1 r2(y) w2(y) c2');
  WriteLn;
  WriteLn('    [2] Conflito, Delay e Liberação em Commit (Strict 2PL)');
  WriteLn('        HI: w1(x) r2(x) c1 c2');
  WriteLn;
  WriteLn('    [3] Upgrade de Lock (S -> X com verificação de exclusividade)');
  WriteLn('        HI: r1(x) r2(y) w1(x) c1 c2');
  WriteLn;
  WriteLn('    [4] Deadlock Clássico 2x2 (Ciclo T1 -> T2 -> T1 com Rollback e Reinício)');
  WriteLn('        HI: r1(x) r2(y) w1(y) w2(x) c1 c2');
  WriteLn;
  WriteLn('    [5] Deadlock em Ciclo de 3 Transações (T1 -> T2 -> T3 -> T1)');
  WriteLn('        HI: r1(x) r2(y) r3(z) w1(y) w2(z) w3(x) c1 c2 c3');
  WriteLn;
  WriteLn('    [6] Múltiplas Leituras Concorrentes (S-Lock compartilhado sem delay)');
  WriteLn('        HI: r1(x) r2(x) r3(x) w1(y) c1 c2 c3');
  WriteLn;
  WriteLn('    [0] Voltar ao Menu Principal');
  WriteLn;
  PrintLine(78, '-');
  Write(Bold('  Escolha um cenário [0-6]: '));
end;

class procedure TConsoleUI.RenderStep(const StepLog: TStepLogEntry; const Snap: TSchedulerSnapshot);
var
  tagColor: TANSIColor;
  tagText: String;
begin
  PrintLine(78, '=');

  case StepLog.Kind of
    sakLockGrantedAndExecuted:
    begin
      tagColor := acBrightGreen;
      tagText := '[LOCK CONCEDIDO]';
    end;
    sakLockAlreadyHeld:
    begin
      tagColor := acGreen;
      tagText := '[LOCK JÁ DETIDO]';
    end;
    sakLockUpgradeGranted:
    begin
      tagColor := acBrightCyan;
      tagText := '[UPGRADE DE LOCK]';
    end;
    sakDelayConflict:
    begin
      tagColor := acBrightYellow;
      tagText := '[CONFLITO -> DELAY]';
    end;
    sakDelayQueueSubsequent:
    begin
      tagColor := acYellow;
      tagText := '[OPER. RETIDA EM DELAY]';
    end;
    sakCommitAndRelease:
    begin
      tagColor := acBrightGreen;
      tagText := '[COMMIT & UNLOCK]';
    end;
    sakWakeUpAndExecute:
    begin
      tagColor := acBrightCyan;
      tagText := '[DESBLOQUEADA & EXEC]';
    end;
    sakDeadlockDetected:
    begin
      tagColor := acBrightRed;
      tagText := '[DEADLOCK DETECTADO]';
    end;
    sakVictimAbortedAndRolled:
    begin
      tagColor := acMagenta;
      tagText := '[ABORT & ROLLBACK]';
    end;
    sakSimulationFinished:
    begin
      tagColor := acBrightWhite;
      tagText := '[CONCLUÍDO]';
    end;
  end;

  WriteLn(Format(' %s Passo %d: %s',
    [Colorize(tagText, tagColor), StepLog.StepNumber, Bold(StepLog.Message)]));

  if StepLog.Details <> '' then
    WriteLn(Colorize('   Detalhe: ' + StepLog.Details, acDim));

  PrintLine(78, '-');

  // História Inicial Restante
  WriteLn(Bold(' 📥 HISTÓRIA INICIAL RESTANTE (HI):'));
  if Trim(Snap.InitialHistoryRemaining) <> '' then
    WriteLn('   ', Colorize(Snap.InitialHistoryRemaining, acBrightYellow))
  else
    WriteLn('   ', Colorize('(Fila HI vazia - todas as operações foram retiradas)', acDim));

  WriteLn;

  // História Final Construída até agora
  WriteLn(Bold(' 📤 HISTÓRIA FINAL DA EXECUÇÃO (HF construída até o momento):'));
  if Trim(Snap.FinalHistory) <> '' then
    WriteLn('   ', Colorize(Snap.FinalHistory, acBrightCyan))
  else
    WriteLn('   ', Colorize('(HF vazia - nenhuma operação concluída ainda)', acDim));

  WriteLn;

  // Tabela de Locks
  WriteLn(Bold(' 🔒 TABELA DE BLOQUEIOS (LOCK TABLE - Strict 2PL):'));
  WriteLn(Snap.FormattedLockTable);

  WriteLn;

  // Estado das Transações
  WriteLn(Bold(' 👥 ESTADO DAS TRANSAÇÕES:'));
  WriteLn(Snap.TransactionsSummary);

  WriteLn;

  // Grafo de Espera
  WriteLn(Bold(' 🕸️  GRAFO DE ESPERA (Wait-For Graph - WFG):'));
  WriteLn(Snap.FormattedWFG);

  WriteLn;

  // Banco de Dados em Memória
  WriteLn(Bold(' 💾 VARIÁVEIS NO BANCO DE DADOS EM MEMÓRIA:'));
  WriteLn('   ', Colorize(Snap.FormattedDatabase, acBrightWhite));
  PrintLine(78, '=');
end;

class function TConsoleUI.PromptStepNavigation: Char;
var
  inputStr: String;
begin
  Write(Bold(' [ENTER] Próximo passo | [C] Continuar direto | [Q] Cancelar: '));
  ReadLn(inputStr);
  inputStr := UpperCase(Trim(inputStr));
  if inputStr = '' then
    Result := #13
  else
    Result := inputStr[1];
end;

class procedure TConsoleUI.RenderFinalSummary(Scheduler: TStrict2PLScheduler);
var
  snap: TSchedulerSnapshot;
begin
  snap := Scheduler.GetSnapshot;

  WriteLn;
  PrintLine(78, '=');
  WriteLn(Colorize('                      RELATÓRIO FINAL DA EXECUÇÃO', acBrightCyan));
  PrintLine(78, '=');
  WriteLn;
  WriteLn(Bold('  • História Inicial (HI) fornecida:'));
  WriteLn('    ', Colorize(Scheduler.GetOriginalHIString, acBrightYellow));
  WriteLn;
  WriteLn(Bold('  • História Final (HF) gerada pelo Escalonador Strict 2PL:'));
  WriteLn('    ', Colorize(Scheduler.GetHFString(True), acBrightCyan));
  WriteLn;
  WriteLn(Bold('  • Estatísticas da Simulação:'));
  WriteLn(Format('    - Total de Passos Executados:  %d', [snap.StepCount]));
  WriteLn(Format('    - Operações Concluídas na HF:  %d', [Scheduler.FinalHistory.Count]));
  WriteLn(Format('    - Deadlocks Detectados:        %d', [snap.DeadlocksResolved]));
  WriteLn(Format('    - Rollbacks de Vítimas:        %d', [snap.TotalRollbacks]));
  WriteLn(Format('    - Critério de Vítima Utilizado:%s', [VictimCriterionToStr(Scheduler.VictimCriterion)]));
  WriteLn;
  WriteLn(Bold('  • Estado Final das Variáveis no Banco de Dados:'));
  WriteLn('    ', Colorize(snap.FormattedDatabase, acBrightWhite));
  WriteLn;
  WriteLn(Bold('  • Transações Participantes:'));
  WriteLn(snap.TransactionsSummary);
  WriteLn;
  PrintLine(78, '=');
end;

class function TConsoleUI.GenerateReportText(Scheduler: TStrict2PLScheduler): String;
var
  sb: TStringList;
  snap: TSchedulerSnapshot;
  i: Integer;
begin
  sb := TStringList.Create;
  try
    snap := Scheduler.GetSnapshot;
    sb.Add('=============================================================================');
    sb.Add('     RELATÓRIO DE SIMULAÇÃO - ESCALONADOR DE TRANSAÇÕES STRICT 2PL');
    sb.Add('=============================================================================');
    sb.Add('Data/Hora: ' + DateTimeToStr(Now));
    sb.Add('Critério de Vítima para Deadlock: ' + VictimCriterionToStr(Scheduler.VictimCriterion));
    sb.Add('');
    sb.Add('HISTÓRIA INICIAL (HI):');
    sb.Add('  ' + Scheduler.GetOriginalHIString);
    sb.Add('');
    sb.Add('HISTÓRIA FINAL DE EXECUÇÃO (HF):');
    sb.Add('  ' + Scheduler.GetHFString(True));
    sb.Add('');
    sb.Add('ESTATÍSTICAS:');
    sb.Add(Format('  Total de Passos:        %d', [snap.StepCount]));
    sb.Add(Format('  Operações na HF:        %d', [Scheduler.FinalHistory.Count]));
    sb.Add(Format('  Deadlocks Tratados:     %d', [snap.DeadlocksResolved]));
    sb.Add(Format('  Rollbacks Executados:   %d', [snap.TotalRollbacks]));
    sb.Add('');
    sb.Add('ESTADO FINAL DO BANCO DE DADOS:');
    sb.Add('  ' + snap.FormattedDatabase);
    sb.Add('');
    sb.Add('TRANSAÇÕES:');
    sb.Add(snap.TransactionsSummary);
    sb.Add('');
    sb.Add('LOG DE PASSOS DETALHADOS:');
    for i := 0 to High(Scheduler.LogEntries) do
    begin
      sb.Add(Format('[Passo %3d] %s', [Scheduler.LogEntries[i].StepNumber, Scheduler.LogEntries[i].Message]));
      if Scheduler.LogEntries[i].Details <> '' then
        sb.Add(Format('            Detalhe: %s', [Scheduler.LogEntries[i].Details]));
    end;
    sb.Add('');
    sb.Add('=============================================================================');
    sb.Add('Fim do Relatório.');
    Result := sb.Text;
  finally
    sb.Free;
  end;
end;

class procedure TConsoleUI.SaveReportToFile(const FilePath: String; Scheduler: TStrict2PLScheduler);
var
  f: TextFile;
  reportText: String;
begin
  try
    reportText := GenerateReportText(Scheduler);
    AssignFile(f, FilePath);
    Rewrite(f);
    try
      Write(f, reportText);
    finally
      CloseFile(f);
    end;
    LogInfo('UI', Format('Relatório de simulação gravado com sucesso em "%s".', [FilePath]));
  except
    on E: Exception do
    begin
      LogError('UI', Format('Falha ao salvar relatório em "%s": %s', [FilePath, E.Message]));
      WriteLn(ErrOutput, Colorize(Format('Erro ao salvar relatório em "%s": %s', [FilePath, E.Message]), acRed));
    end;
  end;
end;

end.
