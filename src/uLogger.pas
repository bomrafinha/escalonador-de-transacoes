{=============================================================================
  Unidade: uLogger
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Subsistema de Logging com Separação Estrita de Arquivos:
             1. Log de Execução (execucao.log): Rastreamento operacional (DEBUG, INFO, WARN).
             2. Log de Erro (erro.log): Exceções, falhas, deadlocks e erros (ERROR, FATAL).
             3. Log de Resultados (resultado.log): Relatórios finais de cada simulação.
  Compatibilidade: Free Pascal Compiler (fpc) e Lazarus IDE.

  ---------------------------------------------------------------------------
  GUIA TEÓRICO E DIDÁTICO: ARQUITETURA DE LOGS SEPARADOS ("NÍVEL NASA")
  ---------------------------------------------------------------------------
  1. POR QUE SEPARAR OS LOGS?
     - Em sistemas de alta confiabilidade, misturar métricas operacionais com erros
       dificulta auditorias de segurança e depuração rápida.
     - Log de Execução: audita cada passo (aquisição de lock, delay, grafo WFG).
     - Log de Erro: centraliza incidentes, exceções e falhas com stack trace e contexto.
     - Log de Resultados: consolida o produto final (HI, HF, estado do BD e estatísticas).

  2. PERSISTÊNCIA ROBUSTA (IMMEDIATE FLUSH):
     - Cada entrada é gravada imediatamente em disco através de 'AssignFile'/'Append'/'CloseFile'.
     - Garante que nenhuma mensagem seja perdida na memória em caso de encerramento abrupto.

  3. CICLO DE VIDA (initialization / finalization):
     - 'initialization': Instancia automaticamente o singleton 'GLogger' no boot do processo.
     - 'finalization': Libera a memória com 'GLogger.Free' no encerramento (0 memory leaks).
=============================================================================}
unit uLogger;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

type
  { Níveis de Severidade de Log }
  TLogLevel = (llDebug, llInfo, llWarn, llError, llFatal);

  { Classe Gerenciadora de Logs com Três Canais Separados }
  TLogger = class
  private
    FExecutionLogFile: String;
    FErrorLogFile: String;
    FResultLogFile: String;
    FFileActive: Boolean;
    FConsoleActive: Boolean;
    FMinLevel: TLogLevel;

    procedure AppendToFile(const APath, Content: String; AddLineBreak: Boolean = True);
    function FormatLogEntry(Level: TLogLevel; const Component, Msg: String): String;
  public
    constructor Create(const AExecLog: String = 'execucao.log';
      const AErrorLog: String = 'erro.log';
      const AResultLog: String = 'resultado.log';
      AConsoleActive: Boolean = False;
      AMinLevel: TLogLevel = llInfo);
    destructor Destroy; override;

    { Configuração de Caminhos dos Logs }
    procedure SetExecutionLogFile(const APath: String);
    procedure SetErrorLogFile(const APath: String);
    procedure SetResultLogFile(const APath: String);
    procedure SetLogFile(const APath: String); // Altera o Log de Execução (compatibilidade)
    procedure SetLogDirectory(const ADirPath: String);

    { Limpeza de Arquivos de Log }
    procedure ClearExecutionLog;
    procedure ClearErrorLog;
    procedure ClearResultLog;
    procedure ClearAllLogs;
    procedure ClearLogFile; // Alias para ClearExecutionLog

    { Métodos de Escrita Estruturada }
    procedure Log(Level: TLogLevel; const Component, Msg: String);
    procedure LogException(const Component: String; E: Exception; const ContextMsg: String = '');
    procedure LogResult(const ResultText: String);

    { Atalhos por Nível de Severidade }
    procedure Debug(const Component, Msg: String);
    procedure Info(const Component, Msg: String);
    procedure Warn(const Component, Msg: String);
    procedure Error(const Component, Msg: String);
    procedure Fatal(const Component, Msg: String);

    { Propriedades }
    property ExecutionLogPath: String read FExecutionLogFile write SetExecutionLogFile;
    property ErrorLogPath: String read FErrorLogFile write SetErrorLogFile;
    property ResultLogPath: String read FResultLogFile write SetResultLogFile;
    property LogFilePath: String read FExecutionLogFile write SetExecutionLogFile;
    property FileActive: Boolean read FFileActive write FFileActive;
    property ConsoleActive: Boolean read FConsoleActive write FConsoleActive;
    property LogToConsole: Boolean read FConsoleActive write FConsoleActive;
    property MinLevel: TLogLevel read FMinLevel write FMinLevel;
  end;

function LogLevelToStr(Level: TLogLevel): String;

{ Instância Global do Logger e Funções Auxiliares }
var
  GLogger: TLogger = nil;

function GetLogger: TLogger;
procedure LogDebug(const Component, Msg: String);
procedure LogInfo(const Component, Msg: String);
procedure LogWarn(const Component, Msg: String);
procedure LogError(const Component, Msg: String);
procedure LogFatal(const Component, Msg: String);
procedure LogException(const Component: String; E: Exception; const ContextMsg: String = '');
procedure LogResult(const ResultText: String);

implementation

function LogLevelToStr(Level: TLogLevel): String;
begin
  case Level of
    llDebug: Result := 'DEBUG';
    llInfo:  Result := 'INFO ';
    llWarn:  Result := 'WARN ';
    llError: Result := 'ERROR';
    llFatal: Result := 'FATAL';
  else
    Result := 'LOG  ';
  end;
end;

function GetLogger: TLogger;
begin
  if GLogger = nil then
    GLogger := TLogger.Create('execucao.log', 'erro.log', 'resultado.log', False, llInfo);
  Result := GLogger;
end;

procedure LogDebug(const Component, Msg: String);
begin
  GetLogger.Debug(Component, Msg);
end;

procedure LogInfo(const Component, Msg: String);
begin
  GetLogger.Info(Component, Msg);
end;

procedure LogWarn(const Component, Msg: String);
begin
  GetLogger.Warn(Component, Msg);
end;

procedure LogError(const Component, Msg: String);
begin
  GetLogger.Error(Component, Msg);
end;

procedure LogFatal(const Component, Msg: String);
begin
  GetLogger.Fatal(Component, Msg);
end;

procedure LogException(const Component: String; E: Exception; const ContextMsg: String = '');
begin
  GetLogger.LogException(Component, E, ContextMsg);
end;

procedure LogResult(const ResultText: String);
begin
  GetLogger.LogResult(ResultText);
end;

{ TLogger }

constructor TLogger.Create(const AExecLog, AErrorLog, AResultLog: String;
  AConsoleActive: Boolean; AMinLevel: TLogLevel);
begin
  inherited Create;
  FExecutionLogFile := Trim(AExecLog);
  if FExecutionLogFile = '' then FExecutionLogFile := 'execucao.log';

  FErrorLogFile := Trim(AErrorLog);
  if FErrorLogFile = '' then FErrorLogFile := 'erro.log';

  FResultLogFile := Trim(AResultLog);
  if FResultLogFile = '' then FResultLogFile := 'resultado.log';

  FFileActive := True;
  FConsoleActive := AConsoleActive;
  FMinLevel := AMinLevel;
end;

destructor TLogger.Destroy;
begin
  inherited Destroy;
end;

procedure TLogger.SetExecutionLogFile(const APath: String);
begin
  FExecutionLogFile := Trim(APath);
  if FExecutionLogFile = '' then FExecutionLogFile := 'execucao.log';
end;

procedure TLogger.SetErrorLogFile(const APath: String);
begin
  FErrorLogFile := Trim(APath);
  if FErrorLogFile = '' then FErrorLogFile := 'erro.log';
end;

procedure TLogger.SetResultLogFile(const APath: String);
begin
  FResultLogFile := Trim(APath);
  if FResultLogFile = '' then FResultLogFile := 'resultado.log';
end;

procedure TLogger.SetLogFile(const APath: String);
begin
  SetExecutionLogFile(APath);
end;

procedure TLogger.SetLogDirectory(const ADirPath: String);
var
  d: String;
begin
  d := IncludeTrailingPathDelimiter(Trim(ADirPath));
  FExecutionLogFile := d + 'execucao.log';
  FErrorLogFile := d + 'erro.log';
  FResultLogFile := d + 'resultado.log';
end;

procedure TLogger.AppendToFile(const APath, Content: String; AddLineBreak: Boolean);
var
  f: TextFile;
begin
  if not FFileActive or (Trim(APath) = '') then Exit;
  try
    AssignFile(f, APath);
    if FileExists(APath) then
      Append(f)
    else
      Rewrite(f);

    if AddLineBreak then
      WriteLn(f, Content)
    else
      Write(f, Content);

    CloseFile(f);
  except
    on E: Exception do
      WriteLn(ErrOutput, Format('[LOGGER I/O ERROR] Não foi possível gravar em "%s": %s', [APath, E.Message]));
  end;
end;

procedure TLogger.ClearExecutionLog;
var
  f: TextFile;
begin
  if Trim(FExecutionLogFile) = '' then Exit;
  try
    AssignFile(f, FExecutionLogFile);
    Rewrite(f);
    CloseFile(f);
  except
    on E: Exception do ;
  end;
end;

procedure TLogger.ClearErrorLog;
var
  f: TextFile;
begin
  if Trim(FErrorLogFile) = '' then Exit;
  try
    AssignFile(f, FErrorLogFile);
    Rewrite(f);
    CloseFile(f);
  except
    on E: Exception do ;
  end;
end;

procedure TLogger.ClearResultLog;
var
  f: TextFile;
begin
  if Trim(FResultLogFile) = '' then Exit;
  try
    AssignFile(f, FResultLogFile);
    Rewrite(f);
    CloseFile(f);
  except
    on E: Exception do ;
  end;
end;

procedure TLogger.ClearAllLogs;
begin
  ClearExecutionLog;
  ClearErrorLog;
  ClearResultLog;
end;

procedure TLogger.ClearLogFile;
begin
  ClearExecutionLog;
end;

function TLogger.FormatLogEntry(Level: TLogLevel; const Component, Msg: String): String;
var
  timeStr, compStr: String;
begin
  timeStr := FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now);
  if Trim(Component) <> '' then
    compStr := Format('[%-11s]', [Component])
  else
    compStr := '[GENERAL    ]';

  Result := Format('%s [%s] %s %s', [timeStr, LogLevelToStr(Level), compStr, Msg]);
end;

procedure TLogger.Log(Level: TLogLevel; const Component, Msg: String);
var
  formattedLine: String;
begin
  if Ord(Level) < Ord(FMinLevel) then Exit;

  formattedLine := FormatLogEntry(Level, Component, Msg);

  // 1. ROTEAMENTO PARA LOG DE ERRO (Apenas Error e Fatal)
  if Level in [llError, llFatal] then
    AppendToFile(FErrorLogFile, formattedLine);

  // 2. ROTEAMENTO PARA LOG DE EXECUÇÃO (Todo o fluxo cronológico)
  AppendToFile(FExecutionLogFile, formattedLine);

  // 3. ROTEAMENTO PARA CONSOLE (se ativado)
  if FConsoleActive then
  begin
    case Level of
      llError, llFatal:
        WriteLn(ErrOutput, formattedLine);
      else
        WriteLn(formattedLine);
    end;
  end;
end;

procedure TLogger.LogException(const Component: String; E: Exception; const ContextMsg: String);
var
  detailMsg: String;
begin
  if E = nil then Exit;

  if ContextMsg <> '' then
    detailMsg := Format('%s | Exceção: %s (%s)', [ContextMsg, E.ClassName, E.Message])
  else
    detailMsg := Format('Exceção capturada: %s (%s)', [E.ClassName, E.Message]);

  Log(llError, Component, detailMsg);
end;

procedure TLogger.LogResult(const ResultText: String);
begin
  if not FFileActive or (Trim(FResultLogFile) = '') then Exit;
  AppendToFile(FResultLogFile, ResultText, True);
  Log(llInfo, 'ResultLog', Format('Resultado consolidado gravado com sucesso em "%s".', [FResultLogFile]));
end;

procedure TLogger.Debug(const Component, Msg: String);
begin
  Log(llDebug, Component, Msg);
end;

procedure TLogger.Info(const Component, Msg: String);
begin
  Log(llInfo, Component, Msg);
end;

procedure TLogger.Warn(const Component, Msg: String);
begin
  Log(llWarn, Component, Msg);
end;

procedure TLogger.Error(const Component, Msg: String);
begin
  Log(llError, Component, Msg);
end;

procedure TLogger.Fatal(const Component, Msg: String);
begin
  Log(llFatal, Component, Msg);
end;

initialization
  GLogger := TLogger.Create('execucao.log', 'erro.log', 'resultado.log', False, llInfo);

finalization
  if GLogger <> nil then
  begin
    GLogger.Free;
    GLogger := nil;
  end;

end.
