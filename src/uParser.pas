{=============================================================================
  Unidade: uParser
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Parser flexível e tolerante a falhas para histórias de transação.
             Suporta formatos comuns: r1(x), r1[x], r(1,x), r1(x,val), c1, etc.
=============================================================================}
unit uParser;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, uTypes;

type
  { Resultado do parsing de uma História Inicial }
  TParseResult = record
    Success: Boolean;
    History: THistory;
    DistinctTxIds: TIntegerDynArray;
    DistinctVariables: TStringDynArray;
    ErrorMessage: String;
    ErrorPosition: Integer;
  end;

  { Classe utilitária do Parser }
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
    begin
      current := current + ch;
    end;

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
  Op.OriginalIndex := StepIndex;
  Op.ExecutionIndex := -1;
  Op.HasExplicitValue := False;
  Op.Value := 0;
  Op.Item := '';
  Op.TxId := 0;
  Err := '';

  s := Trim(Token);
  if s = '' then
  begin
    Err := 'Token vazio';
    Exit(False);
  end;

  // Localiza parênteses ou colchetes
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

    // Remove espaços internos nos parâmetros
    // Analisa o prefixo: pode ser 'r1', 'w1', 'c1', 'r', 'w', 'c', 'read1', etc.
    if (prefix = 'c') or (prefix = 'commit') then
    begin
      // Formato c(1) ou commit(1)
      if TryStrToInt(paramsStr, tx) then
      begin
        Op.OpType := otCommit;
        Op.TxId := tx;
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
        Op.OpType := otAbort;
        Op.TxId := tx;
        Exit(True);
      end
      else
      begin
        Err := Format('Identificador de transação inválido no abort: "%s"', [paramsStr]);
        Exit(False);
      end;
    end;

    // Formato r(1, x) ou w(1, x, 50)
    if (prefix = 'r') or (prefix = 'read') or (prefix = 'w') or (prefix = 'write') then
    begin
      // Parâmetros separados por vírgula
      commaPos := Pos(',', paramsStr);
      if commaPos > 0 then
      begin
        p1 := Trim(Copy(paramsStr, 1, commaPos - 1));
        p2 := Trim(Copy(paramsStr, commaPos + 1, Length(paramsStr) - commaPos));
        if TryStrToInt(p1, tx) then
        begin
          if (prefix = 'r') or (prefix = 'read') then
            Op.OpType := otRead
          else
            Op.OpType := otWrite;
          Op.TxId := tx;

          // Verifica se p2 tem mais uma vírgula (ex: w(1, x, 100))
          commaPos := Pos(',', p2);
          if commaPos > 0 then
          begin
            p3 := Trim(Copy(p2, commaPos + 1, Length(p2) - commaPos));
            p2 := Trim(Copy(p2, 1, commaPos - 1));
            if TryStrToInt(p3, vVal) then
            begin
              Op.HasExplicitValue := True;
              Op.Value := vVal;
            end;
          end;

          Op.Item := p2;
          Exit(True);
        end;
      end;
    end;

    // Formato r1(x) ou w2(y) ou r1(x, 10) ou w1(x, 50)
    // Extrai letra da operação e número da transação do prefixo
    if Length(prefix) >= 2 then
    begin
      ch := prefix[1];
      if (ch = 'r') or (ch = 'w') or (ch = 'c') or (ch = 'a') then
      begin
        numStr := Copy(prefix, 2, Length(prefix) - 1);
        if TryStrToInt(numStr, tx) then
        begin
          Op.TxId := tx;
          case ch of
            'r': Op.OpType := otRead;
            'w': Op.OpType := otWrite;
            'c': Op.OpType := otCommit;
            'a': Op.OpType := otAbort;
          end;

          // Se for r ou w, paramsStr contém a variável e opcionalmente valor
          if (Op.OpType in [otRead, otWrite]) then
          begin
            commaPos := Pos(',', paramsStr);
            if commaPos > 0 then
            begin
              itemStr := Trim(Copy(paramsStr, 1, commaPos - 1));
              p3 := Trim(Copy(paramsStr, commaPos + 1, Length(paramsStr) - commaPos));
              if TryStrToInt(p3, vVal) then
              begin
                Op.HasExplicitValue := True;
                Op.Value := vVal;
              end;
            end
            else
              itemStr := paramsStr;

            if itemStr = '' then
            begin
              Err := Format('Variável não informada na operação: "%s"', [s]);
              Exit(False);
            end;
            Op.Item := itemStr;
          end;

          Exit(True);
        end;
      end;
    end;
  end
  else
  begin
    // Sem parênteses: formato como c1, a1, c2 (commit ou abort abreviado)
    s := LowerCase(s);
    if Length(s) >= 2 then
    begin
      ch := s[1];
      if (ch = 'c') or (ch = 'a') then
      begin
        numStr := Copy(s, 2, Length(s) - 1);
        if TryStrToInt(numStr, tx) then
        begin
          if ch = 'c' then Op.OpType := otCommit else Op.OpType := otAbort;
          Op.TxId := tx;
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
  SetLength(Result.History, 0);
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

    SetLength(Result.History, tokens.Count);
    for i := 0 to tokens.Count - 1 do
    begin
      if not ParseSingleToken(tokens[i], i + 1, op, err) then
      begin
        Result.ErrorMessage := Format('Erro no elemento %d ("%s"): %s', [i + 1, tokens[i], err]);
        Result.ErrorPosition := i + 1;
        Exit;
      end;

      Result.History[i] := op;

      // Registra ID da transação se novo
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
    Result.ErrorMessage := Format('Arquivo não encontrado: "%s"', [FilePath]);
    Result.ErrorPosition := 0;
    Exit;
  end;

  lines := TStringList.Create;
  try
    lines.LoadFromFile(FilePath);
    allContent := '';
    for i := 0 to lines.Count - 1 do
    begin
      line := Trim(lines[i]);
      // Ignora linhas de comentário iniciadas com # ou //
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
