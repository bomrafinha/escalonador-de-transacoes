{=============================================================================
  Unidade: uDeadlockDetector
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Gerenciador do Grafo de Espera (Wait-For Graph - WFG).
             Implementa detecção de ciclos via Busca em Profundidade (DFS)
             e seleção de vítima de acordo com múltiplos critérios.
=============================================================================}
unit uDeadlockDetector;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, uTypes;

type
  { Aresta direcionada no Grafo de Espera: FromTx -> ToTx }
  TWFGEdge = record
    FromTx: Integer;         { Transação que está esperando (solicitante) }
    ToTx: Integer;           { Transação detentora do lock (pela qual se espera) }
    Item: String;            { Item de dado em disputa }
    RequestedMode: TLockMode;{ Modo solicitado (S ou X) }
    HeldMode: TLockMode;     { Modo detido por ToTx }
    CreatedOrder: Integer;   { Ordem sequencial de criação da aresta }
  end;
  TWFGEdgeArray = array of TWFGEdge;

  { Função de callback para obter informações da transação para desempate/seleção de vítima }
  TGetTxMetricsFunc = function(TxId: Integer; out OpsInHF: Integer; out LocksHeld: Integer;
    out StartOrder: Integer): Boolean of object;

  { Classe que implementa o Grafo de Espera e Detecção de Deadlock }
  TWaitForGraph = class
  private
    FEdges: TWFGEdgeArray;
    FEdgeCounter: Integer;
    FLastRequesterTxId: Integer;

    function FindEdgeIndex(FromTx, ToTx: Integer; const Item: String): Integer;
    function GetUniqueNodes: TIntegerDynArray;
  public
    constructor Create;
    destructor Destroy; override;

    procedure Clear;

    { Gestão de Arestas }
    procedure AddEdge(FromTx, ToTx: Integer; const Item: String;
      ReqMode: TLockMode; HeldMode: TLockMode);
    procedure RemoveEdgesFrom(FromTx: Integer);
    procedure RemoveEdgesTo(ToTx: Integer);
    procedure RemoveAllEdgesForTx(TxId: Integer);
    function HasEdge(FromTx, ToTx: Integer): Boolean;
    function HasIncomingEdges(TxId: Integer): Boolean;
    function HasOutgoingEdges(TxId: Integer): Boolean;

    { Detecção de Ciclos (DFS) }
    function DetectCycle(out CycleNodes: TIntegerDynArray; out CycleDescription: String): Boolean;

    { Seleção da Vítima }
    function SelectVictim(const CycleNodes: TIntegerDynArray; Criterion: TVictimCriterion;
      GetMetrics: TGetTxMetricsFunc; out Explanation: String): Integer;

    { Visualização e diagnóstico }
    function GetFormattedGraph: String;
    function GetEdgesForTx(TxId: Integer): TWFGEdgeArray;
    function EdgeCount: Integer;
    property LastRequesterTxId: Integer read FLastRequesterTxId write FLastRequesterTxId;
  end;

implementation

constructor TWaitForGraph.Create;
begin
  inherited Create;
  SetLength(FEdges, 0);
  FEdgeCounter := 0;
  FLastRequesterTxId := -1;
end;

destructor TWaitForGraph.Destroy;
begin
  SetLength(FEdges, 0);
  inherited Destroy;
end;

procedure TWaitForGraph.Clear;
begin
  SetLength(FEdges, 0);
  FEdgeCounter := 0;
  FLastRequesterTxId := -1;
end;

function TWaitForGraph.FindEdgeIndex(FromTx, ToTx: Integer; const Item: String): Integer;
var
  i: Integer;
  targetItem: String;
begin
  targetItem := LowerCase(Trim(Item));
  for i := 0 to High(FEdges) do
  begin
    if (FEdges[i].FromTx = FromTx) and (FEdges[i].ToTx = ToTx) and
       (LowerCase(Trim(FEdges[i].Item)) = targetItem) then
      Exit(i);
  end;
  Result := -1;
end;

procedure TWaitForGraph.AddEdge(FromTx, ToTx: Integer; const Item: String;
  ReqMode: TLockMode; HeldMode: TLockMode);
var
  idx: Integer;
begin
  if FromTx = ToTx then Exit; // Não adiciona auto-dependência no grafo

  idx := FindEdgeIndex(FromTx, ToTx, Item);
  if idx < 0 then
  begin
    idx := Length(FEdges);
    SetLength(FEdges, idx + 1);
    FEdges[idx].FromTx := FromTx;
    FEdges[idx].ToTx := ToTx;
    FEdges[idx].Item := Trim(Item);
    FEdges[idx].RequestedMode := ReqMode;
    FEdges[idx].HeldMode := HeldMode;
    Inc(FEdgeCounter);
    FEdges[idx].CreatedOrder := FEdgeCounter;
    FLastRequesterTxId := FromTx;
  end
  else
  begin
    // Atualiza modos se necessário
    FEdges[idx].RequestedMode := ReqMode;
    FEdges[idx].HeldMode := HeldMode;
  end;
end;

procedure TWaitForGraph.RemoveEdgesFrom(FromTx: Integer);
var
  i, count: Integer;
  NewEdges: TWFGEdgeArray;
begin
  SetLength(NewEdges, 0);
  count := 0;
  for i := 0 to High(FEdges) do
  begin
    if FEdges[i].FromTx <> FromTx then
    begin
      SetLength(NewEdges, count + 1);
      NewEdges[count] := FEdges[i];
      Inc(count);
    end;
  end;
  FEdges := NewEdges;
end;

procedure TWaitForGraph.RemoveEdgesTo(ToTx: Integer);
var
  i, count: Integer;
  NewEdges: TWFGEdgeArray;
begin
  SetLength(NewEdges, 0);
  count := 0;
  for i := 0 to High(FEdges) do
  begin
    if FEdges[i].ToTx <> ToTx then
    begin
      SetLength(NewEdges, count + 1);
      NewEdges[count] := FEdges[i];
      Inc(count);
    end;
  end;
  FEdges := NewEdges;
end;

procedure TWaitForGraph.RemoveAllEdgesForTx(TxId: Integer);
var
  i, count: Integer;
  NewEdges: TWFGEdgeArray;
begin
  SetLength(NewEdges, 0);
  count := 0;
  for i := 0 to High(FEdges) do
  begin
    if (FEdges[i].FromTx <> TxId) and (FEdges[i].ToTx <> TxId) then
    begin
      SetLength(NewEdges, count + 1);
      NewEdges[count] := FEdges[i];
      Inc(count);
    end;
  end;
  FEdges := NewEdges;
end;

function TWaitForGraph.HasEdge(FromTx, ToTx: Integer): Boolean;
var
  i: Integer;
begin
  for i := 0 to High(FEdges) do
  begin
    if (FEdges[i].FromTx = FromTx) and (FEdges[i].ToTx = ToTx) then
      Exit(True);
  end;
  Result := False;
end;

function TWaitForGraph.HasIncomingEdges(TxId: Integer): Boolean;
var
  i: Integer;
begin
  for i := 0 to High(FEdges) do
  begin
    if FEdges[i].ToTx = TxId then
      Exit(True);
  end;
  Result := False;
end;

function TWaitForGraph.HasOutgoingEdges(TxId: Integer): Boolean;
var
  i: Integer;
begin
  for i := 0 to High(FEdges) do
  begin
    if FEdges[i].FromTx = TxId then
      Exit(True);
  end;
  Result := False;
end;

function TWaitForGraph.GetUniqueNodes: TIntegerDynArray;
var
  i: Integer;

  procedure AddNode(N: Integer);
  var
    k: Integer;
  begin
    for k := 0 to High(Result) do
      if Result[k] = N then Exit;
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := N;
  end;

begin
  SetLength(Result, 0);
  for i := 0 to High(FEdges) do
  begin
    AddNode(FEdges[i].FromTx);
    AddNode(FEdges[i].ToTx);
  end;
end;

function TWaitForGraph.DetectCycle(out CycleNodes: TIntegerDynArray; out CycleDescription: String): Boolean;
var
  nodes: TIntegerDynArray;
  visitedState: array of Integer; // 0 = White (não visitado), 1 = Gray (na pilha ativa), 2 = Black (finalizado)
  pathStack: TIntegerDynArray;
  foundCycle: Boolean;
  cycleStartNode: Integer;

  function NodeIndex(N: Integer): Integer;
  var
    k: Integer;
  begin
    for k := 0 to High(nodes) do
      if nodes[k] = N then Exit(k);
    Result := -1;
  end;

  function DFS(uIdx: Integer): Boolean;
  var
    uNode, vNode, vIdx, eIdx: Integer;
  begin
    visitedState[uIdx] := 1; // Gray

    SetLength(pathStack, Length(pathStack) + 1);
    pathStack[High(pathStack)] := nodes[uIdx];

    uNode := nodes[uIdx];
    for eIdx := 0 to High(FEdges) do
    begin
      if FEdges[eIdx].FromTx = uNode then
      begin
        vNode := FEdges[eIdx].ToTx;
        vIdx := NodeIndex(vNode);
        if vIdx >= 0 then
        begin
          if visitedState[vIdx] = 1 then
          begin
            // Encontrou aresta de retorno (back-edge) -> Ciclo detectado!
            cycleStartNode := vNode;
            // Reconstrói o caminho do ciclo
            Exit(True);
          end
          else if visitedState[vIdx] = 0 then
          begin
            if DFS(vIdx) then
              Exit(True);
          end;
        end;
      end;
    end;

    visitedState[uIdx] := 2; // Black
    SetLength(pathStack, Length(pathStack) - 1);
    Result := False;
  end;

var
  i, startInStack, k: Integer;
  sb: String;
begin
  SetLength(CycleNodes, 0);
  CycleDescription := '';
  foundCycle := False;
  cycleStartNode := -1;

  nodes := GetUniqueNodes;
  if Length(nodes) < 2 then Exit(False);

  SetLength(visitedState, Length(nodes));
  for i := 0 to High(visitedState) do
    visitedState[i] := 0;

  SetLength(pathStack, 0);

  for i := 0 to High(nodes) do
  begin
    if visitedState[i] = 0 then
    begin
      if DFS(i) then
      begin
        foundCycle := True;
        Break;
      end;
    end;
  end;

  if not foundCycle then Exit(False);

  // Extrai os nós que pertencem estritamente ao ciclo da pilha pathStack
  startInStack := -1;
  for k := 0 to High(pathStack) do
  begin
    if pathStack[k] = cycleStartNode then
    begin
      startInStack := k;
      Break;
    end;
  end;

  if startInStack >= 0 then
  begin
    SetLength(CycleNodes, Length(pathStack) - startInStack);
    for k := startInStack to High(pathStack) do
      CycleNodes[k - startInStack] := pathStack[k];
  end
  else
    CycleNodes := pathStack;

  // Monta a descrição textual do ciclo
  sb := '';
  for k := 0 to High(CycleNodes) do
  begin
    if sb <> '' then sb := sb + ' -> ';
    sb := sb + Format('T%d', [CycleNodes[k]]);
  end;
  sb := sb + Format(' -> T%d', [CycleNodes[0]]);
  CycleDescription := sb;

  Result := True;
end;

function TWaitForGraph.SelectVictim(const CycleNodes: TIntegerDynArray;
  Criterion: TVictimCriterion; GetMetrics: TGetTxMetricsFunc; out Explanation: String): Integer;
var
  i, tx, bestTx: Integer;
  ops, locks, startOrder: Integer;
  bestOps, bestLocks, bestStartOrder: Integer;
begin
  if Length(CycleNodes) = 0 then
  begin
    Explanation := 'Nenhum nó no ciclo informado.';
    Exit(-1);
  end;

  if Length(CycleNodes) = 1 then
  begin
    Explanation := Format('Apenas T%d presente no ciclo.', [CycleNodes[0]]);
    Exit(CycleNodes[0]);
  end;

  bestTx := CycleNodes[0];

  case Criterion of
    vcMostRecentRequester:
    begin
      // Escolhe o solicitante mais recente se ele estiver no ciclo
      if FLastRequesterTxId >= 0 then
      begin
        for i := 0 to High(CycleNodes) do
        begin
          if CycleNodes[i] = FLastRequesterTxId then
          begin
            bestTx := FLastRequesterTxId;
            Explanation := Format('T%d foi escolhida como vítima pois foi a transação solicitante mais recente ' +
              'que fechou o ciclo de deadlock.', [bestTx]);
            Exit(bestTx);
          end;
        end;
      end;
      // Se não encontrado, cai no critério de menor número de operações na HF
      bestTx := CycleNodes[High(CycleNodes)];
      Explanation := Format('T%d escolhida por ser a última transação identificada no ciclo.', [bestTx]);
      Exit(bestTx);
    end;

    vcFewestOpsInHF:
    begin
      bestOps := High(Integer);
      bestStartOrder := -1;
      for i := 0 to High(CycleNodes) do
      begin
        tx := CycleNodes[i];
        ops := 0; locks := 0; startOrder := 0;
        if Assigned(GetMetrics) then
          GetMetrics(tx, ops, locks, startOrder);

        // Menor número de operações na HF; desempate: transação mais jovem (maior startOrder)
        if (ops < bestOps) or ((ops = bestOps) and (startOrder > bestStartOrder)) then
        begin
          bestOps := ops;
          bestStartOrder := startOrder;
          bestTx := tx;
        end;
      end;
      Explanation := Format('T%d foi selecionada como vítima por ter executado o menor número de operações ' +
        'na HF (%d operações concluídas), minimizando o custo de rollback e trabalho perdido.',
        [bestTx, bestOps]);
      Exit(bestTx);
    end;

    vcYoungestTx:
    begin
      bestStartOrder := -1;
      for i := 0 to High(CycleNodes) do
      begin
        tx := CycleNodes[i];
        ops := 0; locks := 0; startOrder := 0;
        if Assigned(GetMetrics) then
          GetMetrics(tx, ops, locks, startOrder);

        if (startOrder > bestStartOrder) or ((startOrder = bestStartOrder) and (tx > bestTx)) then
        begin
          bestStartOrder := startOrder;
          bestTx := tx;
        end;
      end;
      Explanation := Format('T%d foi selecionada como vítima por ser a transação mais jovem do ciclo ' +
        '(início ordem %d / ID %d), priorizando transações antigas.', [bestTx, bestStartOrder, bestTx]);
      Exit(bestTx);
    end;

    vcOldestTx:
    begin
      bestStartOrder := High(Integer);
      for i := 0 to High(CycleNodes) do
      begin
        tx := CycleNodes[i];
        ops := 0; locks := 0; startOrder := 0;
        if Assigned(GetMetrics) then
          GetMetrics(tx, ops, locks, startOrder);

        if (startOrder < bestStartOrder) or ((startOrder = bestStartOrder) and (tx < bestTx)) then
        begin
          bestStartOrder := startOrder;
          bestTx := tx;
        end;
      end;
      Explanation := Format('T%d foi selecionada como vítima por ser a transação mais antiga do ciclo.', [bestTx]);
      Exit(bestTx);
    end;

    vcFewestLocksHeld:
    begin
      bestLocks := High(Integer);
      for i := 0 to High(CycleNodes) do
      begin
        tx := CycleNodes[i];
        ops := 0; locks := 0; startOrder := 0;
        if Assigned(GetMetrics) then
          GetMetrics(tx, ops, locks, startOrder);

        if (locks < bestLocks) or ((locks = bestLocks) and (tx > bestTx)) then
        begin
          bestLocks := locks;
          bestTx := tx;
        end;
      end;
      Explanation := Format('T%d foi selecionada como vítima por reter o menor número de locks (%d locks detidos).',
        [bestTx, bestLocks]);
      Exit(bestTx);
    end;
  end;

  Result := bestTx;
end;

function TWaitForGraph.GetFormattedGraph: String;
var
  i: Integer;
begin
  if Length(FEdges) = 0 then
    Exit('(Grafo de Espera vazio: nenhuma dependência)');

  Result := '';
  for i := 0 to High(FEdges) do
  begin
    if Result <> '' then
      Result := Result + sLineBreak;
    Result := Result + Format('  T%d -> T%d  [esperando por "%s", solicitou %s, detido como %s]',
      [FEdges[i].FromTx, FEdges[i].ToTx, FEdges[i].Item,
       LockModeToStr(FEdges[i].RequestedMode), LockModeToStr(FEdges[i].HeldMode)]);
  end;
end;

function TWaitForGraph.GetEdgesForTx(TxId: Integer): TWFGEdgeArray;
var
  i, count: Integer;
begin
  Result := nil;
  SetLength(Result, 0);
  count := 0;
  for i := 0 to High(FEdges) do
  begin
    if (FEdges[i].FromTx = TxId) or (FEdges[i].ToTx = TxId) then
    begin
      SetLength(Result, count + 1);
      Result[count] := FEdges[i];
      Inc(count);
    end;
  end;
end;

function TWaitForGraph.EdgeCount: Integer;
begin
  Result := Length(FEdges);
end;

end.
