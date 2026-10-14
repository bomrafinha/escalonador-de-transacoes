{=============================================================================
  Unidade: uLogger
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Subsistema de Logging de alta confiabilidade ("nível NASA") com
             suporte a múltiplos níveis (Debug, Info, Warn, Error, Fatal),
             registro em arquivo (persistente com timestamps e milissegundos),
             saída em console (opcional), rastreamento de componentes e captura
             estruturada de exceções.
  Compatibilidade: Free Pascal Compiler (fpc) e Lazarus IDE.

  ---------------------------------------------------------------------------
  GUIA TEÓRICO E DIDÁTICO: SUBSISTEMA DE LOGS E CICLO DE VIDA NO PASCAL
  ---------------------------------------------------------------------------
  1. BLOCOS 'initialization' E 'finalization':
     - Em Object Pascal, qualquer 'unit' pode ter duas seções especiais no final:
       a) 'initialization': Executada automaticamente pelo runtime do Pascal
          logo quando o programa inicia (antes mesmo do 'begin' do programa principal).
       b) 'finalization': Executada automaticamente quando o processo está encerrando.
     - Usamos isso para inicializar a instância global 'GLogger' e desalocá-la com
       'GLogger.Free' no encerramento, garantindo ZERO vazamento de memória (0 leaks)!

  2. PERSISTÊNCIA ROBUSTA (IMMEDIATE FLUSH):
     - Em sistemas aeroespaciais ou de missão crítica, logs não podem ficar retidos
       em buffers de memória que se perdem se o processo falhar.
     - Cada entrada é gravada no disco via 'AssignFile'/'Append'/'CloseFile',
       garantindo que o arquivo de log contenha o histórico exato até o último microssegundo.
=============================================================================}
unit uLogger;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

type
  { Níveis de Severidade de Log }
  TLogLevel = (llDebug, llInfo, llWarn, llError, llFatal);

  { Classe Gerenciadora de Logs }
  TLogger = class
  private
    FLogFile: String;
    FFileActive: Boolean;
    FConsoleActive: Boolean;
    FMinLevel: TLogLevel;

    procedure WriteToFile(const Line: String);
    function FormatLogEntry(Level: TLogLevel; const Component, Msg: String): String;
  public
    constructor Create(const ALogFilePath: String = ''; AConsoleActive: Boolean = False;
      AMinLevel: TLogLevel = llInfo);
    destructor Destroy; override;

    procedure SetLogFile(const APath: String);
    procedure ClearLogFile;

    procedure Log(Level: TLogLevel; const Component, Msg: String);
    procedure LogException(const Component: String; E: Exception; const ContextMsg: String = '');

    procedure Debug(const Component, Msg: String);
    procedure Info(const Component, Msg: String);
    procedure Warn(const Component, Msg: String);
    procedure Error(const Component, Msg: String);
    procedure Fatal(const Component, Msg: String);

    property LogFilePath: String read FLogFile write SetLogFile;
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
    GLogger := TLogger.Create('simulador.log', False, llInfo);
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

{ TLogger }

constructor TLogger.Create(const ALogFilePath: String; AConsoleActive: Boolean; AMinLevel: TLogLevel);
begin
  inherited Create;
  FLogFile := Trim(ALogFilePath);
  FFileActive := (FLogFile <> '');
  FConsoleActive := AConsoleActive;
  FMinLevel := AMinLevel;
end;

destructor TLogger.Destroy;
begin
  inherited Destroy;
end;

procedure TLogger.SetLogFile(const APath: String);
begin
  FLogFile := Trim(APath);
  FFileActive := (FLogFile <> '');
end;

procedure TLogger.ClearLogFile;
var
  f: TextFile;
begin
  if not FFileActive or (FLogFile = '') then Exit;
  try
    AssignFile(f, FLogFile);
    Rewrite(f);
    CloseFile(f);
  except
    on E: Exception do
      // Falha de I/O não deve derrubar o simulador
      WriteLn(ErrOutput, Format('[LOGGER ERROR] Falha ao limpar log "%s": %s', [FLogFile, E.Message]));
  end;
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

procedure TLogger.WriteToFile(const Line: String);
var
  f: TextFile;
begin
  if not FFileActive or (FLogFile = '') then Exit;
  try
    AssignFile(f, FLogFile);
    if FileExists(FLogFile) then
      Append(f)
    else
      Rewrite(f);
    WriteLn(f, Line);
    CloseFile(f);
  except
    on E: Exception do
      // Degradação graciosa
      WriteLn(ErrOutput, Format('[LOGGER I/O ERROR] Não foi possível gravar em "%s": %s', [FLogFile, E.Message]));
  end;
end;

procedure TLogger.Log(Level: TLogLevel; const Component, Msg: String);
var
  formattedLine: String;
begin
  if Ord(Level) < Ord(FMinLevel) then Exit;

  formattedLine := FormatLogEntry(Level, Component, Msg);

  // Escrita em arquivo
  WriteToFile(formattedLine);

  // Escrita no console (se habilitada)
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
  GLogger := TLogger.Create('simulador.log', False, llInfo);

finalization
  if GLogger <> nil then
  begin
    GLogger.Free;
    GLogger := nil;
  end;

end.
