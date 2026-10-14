{=============================================================================
  Unidade: uParser
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Parser Orientado a Objetos para Histórias de Transação.
             Converte strings brutas em objetos polimórficos especializados
             (TReadOperation, TWriteOperation, TCommitOperation) populando
             a coleção THistory.

  ---------------------------------------------------------------------------
  GUIA TEÓRICO E DIDÁTICO: O PARSER DE HISTÓRIAS EM OBJECT PASCAL
  ---------------------------------------------------------------------------
  1. MÉTODOS ESTÁTICOS ('class function'):
     - Em Pascal, 'class function' define um método de classe (estático).
     - Não exige criar instâncias com 'Create': você pode chamar diretamente
       'THistoryParser.ParseHistory(...)'.

  2. CONJUNTOS NATIVOS ('set of Char'):
     - Pascal possui suporte de primeira classe a conjuntos: 'Ch in [' ', #9, ';']'.
     - É extremamente performático e legível para testar caracteres separadores
       (espaço, tabulação #9, quebra de linha #10/#13, ponto-e-vírgula).

  3. SINTAXES SUPORTADAS:
     - Notação canônica compacta: 'r1(x) w1(x) c1 r2(y) w2(y) c2'
     - Notação com colchetes e ponto-e-vírgula: 'r1[x]; w1[x, 50]; c1;'
     - Notação funcional: 'r(1, x) w(1, x, 100) c(1)'
=============================================================================}
unit uParser;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, uTypes, uLogger;

type
  { Resultado da análise léxica e sintática de uma História Inicial }
  TParseResult = record
    Success: Boolean;
    History: THistory;
    DistinctTxIds: TIntegerDynArray;
    DistinctVariables: TStringDynArray;
    ErrorMessage: String;
    ErrorPosition: Integer;
  end;

  { Classe utilitária do Parser OO }
  THistoryParser = class
  private
    class function IsSeparator(Ch: Char): Boolean;
    class function Tokenize(const RawInput: String): TStringList;
    class function ParseSingleToken(const Token: String; StepIndex: Integer;
      out Op: TOperation; out Err: String): Boolean;
  public
    class function ParseHistory(const InputText: String): TParseResult;
    class function LoadFromFile(const FilePath: String): TParseResult;
  end;

implementation

class function THistoryParser.IsSeparator(Ch: Char): Boolean;
begin
  Result := (Ch in [' ', #9, #10, #13, ';', ',']);
end;

class function THistoryParser.Tokenize(const RawInput: String): TStringList;
var
  i, len: Integer;
  current: String;
  inParen, inBracket: Boolean;
  ch: Char;
begin
  Result := TStringList.Create;
  current := '';
  inParen := False;
  inBracket := False;
  len := Length(RawInput);

  i := 1;
  while i <= len do
  begin
    ch := RawInput[i];

    if ch = '(' then inParen := True
    else if ch = ')' then inParen := False
    else if ch = '[' then inBracket := True
    else if ch = ']' then inBracket := False;

    if (not inParen) and (not inBracket) and IsSeparator(ch) then
    begin
      if Trim(current) <> '' then
      begin
        Result.Add(Trim(current));
        current := '';
      end;
    end
    else
      current := current + ch;

    Inc(i);
  end;

  if Trim(current) <> '' then
    Result.Add(Trim(current));
end;

class function THistoryParser.ParseSingleToken(const Token: String; StepIndex: Integer;
  out Op: TOperation; out Err: String): Boolean;
var
  s, prefix, paramsStr, p1, p2, p3: String;
  openPos, closePos, commaPos: Integer;
  numStr: String;
  tx: Integer;
  vVal: Integer;
  itemStr: String;
  ch: Char;
begin
  Op := nil;
  Err := '';

  s := Trim(Token);
  if s = '' then
  begin
    Err := 'Token vazio';
    Exit(False);
  end;

  openPos := Pos('(', s);
  closePos := Pos(')', s);
  if openPos = 0 then
  begin
    openPos := Pos('[', s);
    closePos := Pos(']', s);
  end;

  if openPos > 0 then
  begin
    prefix := LowerCase(Trim(Copy(s, 1, openPos - 1)));
    if closePos > openPos then
      paramsStr := Trim(Copy(s, openPos + 1, closePos - openPos - 1))
    else
      paramsStr := Trim(Copy(s, openPos + 1, Length(s) - openPos));

    if (prefix = 'c') or (prefix = 'commit') then
    begin
      if TryStrToInt(paramsStr, tx) then
      begin
        Op := TCommitOperation.Create(tx);
        Op.OriginalIndex := StepIndex;
        Exit(True);
      end
      else
      begin
        Err := Format('Identificador de transação inválido no commit: "%s"', [paramsStr]);
        Exit(False);
      end;
    end;

    if (prefix = 'a') or (prefix = 'abort') then
    begin
      if TryStrToInt(paramsStr, tx) then
      begin
        Op := TAbortOperation.Create(tx);
        Op.OriginalIndex := StepIndex;
        Exit(True);
      end
      else
      begin
        Err := Format('Identificador de transação inválido no abort: "%s"', [paramsStr]);
        Exit(False);
      end;
    end;

    // Formato funcional r(1, x) ou w(1, x, 50)
    if (prefix = 'r') or (prefix = 'read') or (prefix = 'w') or (prefix = 'write') then
    begin
      commaPos := Pos(',', paramsStr);
      if commaPos > 0 then
      begin
        p1 := Trim(Copy(paramsStr, 1, commaPos - 1));
        p2 := Trim(Copy(paramsStr, commaPos + 1, Length(paramsStr) - commaPos));
        if TryStrToInt(p1, tx) then
        begin
          commaPos := Pos(',', p2);
          if commaPos > 0 then
          begin
            p3 := Trim(Copy(p2, commaPos + 1, Length(p2) - commaPos));
            p2 := Trim(Copy(p2, 1, commaPos - 1));
            if TryStrToInt(p3, vVal) then
              Op := TWriteOperation.Create(tx, p2, vVal, True)
            else
              Op := TWriteOperation.Create(tx, p2);
          end
          else
          begin
            if (prefix = 'r') or (prefix = 'read') then
              Op := TReadOperation.Create(tx, p2)
            else
              Op := TWriteOperation.Create(tx, p2);
          end;

          Op.OriginalIndex := StepIndex;
          Exit(True);
        end;
      end;
    end;

    // Formato r1(x) ou w2(y) ou w1(x, 50)
    if Length(prefix) >= 2 then
    begin
      ch := prefix[1];
      if (ch = 'r') or (ch = 'w') or (ch = 'c') or (ch = 'a') then
      begin
        numStr := Copy(prefix, 2, Length(prefix) - 1);
        if TryStrToInt(numStr, tx) then
        begin
          if ch = 'c' then
          begin
            Op := TCommitOperation.Create(tx);
            Op.OriginalIndex := StepIndex;
            Exit(True);
          end
          else if ch = 'a' then
          begin
            Op := TAbortOperation.Create(tx);
            Op.OriginalIndex := StepIndex;
            Exit(True);
          end;

          commaPos := Pos(',', paramsStr);
          if commaPos > 0 then
          begin
            itemStr := Trim(Copy(paramsStr, 1, commaPos - 1));
            p3 := Trim(Copy(paramsStr, commaPos + 1, Length(paramsStr) - commaPos));
            if TryStrToInt(p3, vVal) then
              Op := TWriteOperation.Create(tx, itemStr, vVal, True)
            else
              Op := TWriteOperation.Create(tx, itemStr);
          end
          else
          begin
            itemStr := paramsStr;
            if ch = 'r' then
              Op := TReadOperation.Create(tx, itemStr)
            else
              Op := TWriteOperation.Create(tx, itemStr);
          end;

          Op.OriginalIndex := StepIndex;
          Exit(True);
        end;
      end;
    end;
  end
  else
  begin
    // Sem parênteses: c1, a1, c2
    s := LowerCase(s);
    if Length(s) >= 2 then
    begin
      ch := s[1];
      if (ch = 'c') or (ch = 'a') then
      begin
        numStr := Copy(s, 2, Length(s) - 1);
        if TryStrToInt(numStr, tx) then
        begin
          if ch = 'c' then
            Op := TCommitOperation.Create(tx)
          else
            Op := TAbortOperation.Create(tx);
          Op.OriginalIndex := StepIndex;
          Exit(True);
        end;
      end;
    end;
  end;

  Err := Format('Formato de operação desconhecido ou inválido: "%s"', [Token]);
  Result := False;
end;

class function THistoryParser.ParseHistory(const InputText: String): TParseResult;
var
  tokens: TStringList;
  i, j: Integer;
  op: TOperation;
  err: String;
  txExists, varExists: Boolean;
  cleanVar: String;
begin
  Result.Success := False;
  Result.History := THistory.Create(True); // OwnsObjects = True
  SetLength(Result.DistinctTxIds, 0);
  SetLength(Result.DistinctVariables, 0);
  Result.ErrorMessage := '';
  Result.ErrorPosition := -1;

  if Trim(InputText) = '' then
  begin
    Result.ErrorMessage := 'História inicial está vazia.';
    Exit;
  end;

  tokens := Tokenize(InputText);
  try
    if tokens.Count = 0 then
    begin
      Result.ErrorMessage := 'Nenhuma operação encontrada na entrada.';
      Exit;
    end;

    for i := 0 to tokens.Count - 1 do
    begin
      if not ParseSingleToken(tokens[i], i + 1, op, err) then
      begin
        Result.ErrorMessage := Format('Erro no elemento %d ("%s"): %s', [i + 1, tokens[i], err]);
        Result.ErrorPosition := i + 1;
        Result.History.Clear;
        LogWarn('Parser', Result.ErrorMessage);
        Exit;
      end;

      Result.History.Add(op);

      // Registra ID da transação se nova
      txExists := False;
      for j := 0 to High(Result.DistinctTxIds) do
      begin
        if Result.DistinctTxIds[j] = op.TxId then
        begin
          txExists := True;
          Break;
        end;
      end;
      if not txExists then
      begin
        SetLength(Result.DistinctTxIds, Length(Result.DistinctTxIds) + 1);
        Result.DistinctTxIds[High(Result.DistinctTxIds)] := op.TxId;
      end;

      // Registra variável se houver e for nova
      if op.Item <> '' then
      begin
        cleanVar := LowerCase(Trim(op.Item));
        varExists := False;
        for j := 0 to High(Result.DistinctVariables) do
        begin
          if LowerCase(Result.DistinctVariables[j]) = cleanVar then
          begin
            varExists := True;
            Break;
          end;
        end;
        if not varExists then
        begin
          SetLength(Result.DistinctVariables, Length(Result.DistinctVariables) + 1);
          Result.DistinctVariables[High(Result.DistinctVariables)] := Trim(op.Item);
        end;
      end;
    end;

    Result.Success := True;
    LogInfo('Parser', Format('História processada com sucesso: %d operações, %d transações, %d variáveis.',
      [Result.History.Count, Length(Result.DistinctTxIds), Length(Result.DistinctVariables)]));
  finally
    tokens.Free;
  end;
end;

class function THistoryParser.LoadFromFile(const FilePath: String): TParseResult;
var
  lines: TStringList;
  allContent: String;
  i: Integer;
  line: String;
begin
  if not FileExists(FilePath) then
  begin
    Result.Success := False;
    Result.History := THistory.Create(True);
    Result.ErrorMessage := Format('Arquivo não encontrado: "%s"', [FilePath]);
    Result.ErrorPosition := 0;
    LogError('Parser', Result.ErrorMessage);
    Exit;
  end;

  lines := TStringList.Create;
  try
    try
      lines.LoadFromFile(FilePath);
      LogInfo('Parser', Format('Carregando história do arquivo "%s" (%d linhas)...', [FilePath, lines.Count]));
    except
      on E: Exception do
      begin
        LogError('Parser', Format('Erro ao carregar arquivo "%s": %s', [FilePath, E.Message]));
        Result.Success := False;
        Result.History := THistory.Create(True);
        Result.ErrorMessage := Format('Falha de leitura no arquivo "%s": %s', [FilePath, E.Message]);
        Result.ErrorPosition := 0;
        Exit;
      end;
    end;

    allContent := '';
    for i := 0 to lines.Count - 1 do
    begin
      line := Trim(lines[i]);
      if (line <> '') and (not (line[1] in ['#', '/'])) then
      begin
        if allContent <> '' then allContent := allContent + ' ';
        allContent := allContent + line;
      end;
    end;
    Result := ParseHistory(allContent);
  finally
    lines.Free;
  end;
end;

end.
