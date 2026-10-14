{=============================================================================
  Unidade: uDeadlockDetector
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Modelagem Orientada a Objetos (OO) do Grafo de Espera (Wait-For Graph - WFG):
             TWFGEdge (classe para arestas direcionadas) e TWaitForGraph (gerenciador
             do grafo, algoritmo DFS de detecção de ciclo e seleção de vítima).

  ---------------------------------------------------------------------------
  GUIA TEÓRICO E DIDÁTICO: GRAFO DE ESPERA (WFG) E DETECÇÃO DE DEADLOCK
  ---------------------------------------------------------------------------
  1. O QUE É UM DEADLOCK (IMPASSE)?
     - No controle de concorrência por bloqueios (2PL), um Deadlock ocorre quando
       duas ou mais transações entram em espera mútua circular por recursos.
       Exemplo clássico 2x2:
         - T1 detém S(x) e solicita X(y), ficando em espera por T2.
         - T2 detém S(y) e solicita X(x), ficando em espera por T1.
       Nenhuma das duas conseguirá avançar autonomamente, paralisando o sistema!

  2. MODELAGEM DO GRAFO DE ESPERA (Wait-For Graph - WFG):
     - Vértices: Transações ativas no escalonador.
     - Arestas Direcionadas (FromTx -> ToTx): Indicam que FromTx está BLOQUEADA
       aguardando que ToTx libere um determinado recurso de dado.

  3. ALGORITMO DE DETECÇÃO (Busca em Profundidade - DFS com Coloração):
     - Teoria dos Grafos: Um grafo direcionado possui um ciclo se e somente se
       uma Busca em Profundidade (DFS) encontra uma aresta de retorno (back-edge)
       para um vértice ancestral ainda na pilha de recursão.
     - Cores clássicas de Cormen/CLRS:
       - 0 (Branco): Nó ainda não visitado.
       - 1 (Cinza): Nó sendo visitado (está na pilha ativa de recursão da DFS).
       - 2 (Preto): Nó completamente explorado e fechado.
     - Se durante a DFS a partir de 'u' encontramos um vizinho 'v' que é CINZA,
       encontramos uma aresta direcionada voltando para um ancestral: CICLO DETECTADO!

  4. TRATAMENTO E SELEÇÃO DE VÍTIMA:
     - Detectado o ciclo, o escalonador deve escolher uma transação Vítima para abortar.
     - A vítima sofre Rollback de suas alterações no banco via Undo Log, tem suas
       operações removidas da HF e é reinserida ao final da HI.
     - Seus bloqueios são liberados, quebrando o ciclo e permitindo às demais prosseguir.
=============================================================================}
unit uDeadlockDetector;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Contnrs, uTypes, uLogger;

type
  { Objeto que representa uma Aresta Direcionada no Grafo de Espera: FromTx -> ToTx
    Indica que a transação FromTx está bloqueada aguardando ToTx liberar 'Item'. }
  TWFGEdge = class
  private
    FFromTx: Integer;         { Transação que está esperando (solicitante) }
    FToTx: Integer;           { Transação detentora do lock (pela qual se espera) }
    FItem: String;            { Item de dado em disputa (ex: 'x', 'y') }
    FRequestedMode: TLockMode;{ Modo solicitado (lmShared ou lmExclusive) }
    FHeldMode: TLockMode;     { Modo retido por ToTx no instante do conflito }
    FCreatedOrder: Integer;   { Ordem sequencial de criação para desempate FIFO }
  public
    constructor Create(AFromTx, AToTx: Integer; const AItem: String;
      AReqMode, AHeldMode: TLockMode; AOrder: Integer);

    function Matches(AFromTx, AToTx: Integer; const AItem: String): Boolean;
    function ToString: String; override;

    property FromTx: Integer read FFromTx;
    property ToTx: Integer read FToTx;
    property Item: String read FItem;
    property RequestedMode: TLockMode read FRequestedMode write FRequestedMode;
    property HeldMode: TLockMode read FHeldMode write FHeldMode;
    property CreatedOrder: Integer read FCreatedOrder;
  end;

  { Função de callback OO para obtenção de métricas de uma transação na seleção de vítima }
  TGetTxMetricsFunc = function(TxId: Integer; out OpsInHF: Integer; out LocksHeld: Integer;
    out StartOrder: Integer): Boolean of object;

  { Grafo de Espera (Wait-For Graph - WFG) Orientado a Objetos }
  TWaitForGraph = class
  private
    FEdges: TObjectList;     { Lista de TWFGEdge (OwnsObjects = True) }
    FEdgeCounter: Integer;
    FLastRequesterTxId: Integer;

    function FindEdge(FromTx, ToTx: Integer; const Item: String): TWFGEdge;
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
    function EdgeCount: Integer;

    { Detecção de Ciclos (DFS com Coloração) }
    function DetectCycle(out CycleNodes: TIntegerDynArray; out CycleDescription: String): Boolean;

    { Seleção da Vítima de Deadlock }
    function SelectVictim(const CycleNodes: TIntegerDynArray; Criterion: TVictimCriterion;
      GetMetrics: TGetTxMetricsFunc; out Explanation: String): Integer;

    { Visualização e Diagnóstico }
    function GetFormattedGraph: String;

    property LastRequesterTxId: Integer read FLastRequesterTxId write FLastRequesterTxId;
    property Edges: TObjectList read FEdges;
  end;

implementation

{ TWFGEdge }

constructor TWFGEdge.Create(AFromTx, AToTx: Integer; const AItem: String;
  AReqMode, AHeldMode: TLockMode; AOrder: Integer);
begin
  inherited Create;
  FFromTx := AFromTx;
  FToTx := AToTx;
  FItem := Trim(AItem);
  FRequestedMode := AReqMode;
  FHeldMode := AHeldMode;
  FCreatedOrder := AOrder;
end;

function TWFGEdge.Matches(AFromTx, AToTx: Integer; const AItem: String): Boolean;
begin
  Result := (FFromTx = AFromTx) and (FToTx = AToTx) and
    (LowerCase(Trim(FItem)) = LowerCase(Trim(AItem)));
end;

function TWFGEdge.ToString: String;
begin
  Result := Format('T%d -> T%d [item="%s", req=%s, held=%s]',
    [FFromTx, FToTx, FItem, LockModeToStr(FRequestedMode), LockModeToStr(FHeldMode)]);
end;

{ TWaitForGraph }

constructor TWaitForGraph.Create;
begin
  inherited Create;
  FEdges := TObjectList.Create(True); // OwnsObjects = True
  FEdgeCounter := 0;
  FLastRequesterTxId := -1;
end;

destructor TWaitForGraph.Destroy;
begin
  FEdges.Free;
  inherited Destroy;
end;

procedure TWaitForGraph.Clear;
begin
  FEdges.Clear;
  FEdgeCounter := 0;
  FLastRequesterTxId := -1;
end;

function TWaitForGraph.FindEdge(FromTx, ToTx: Integer; const Item: String): TWFGEdge;
var
  i: Integer;
  e: TWFGEdge;
begin
  for i := 0 to FEdges.Count - 1 do
  begin
    e := TWFGEdge(FEdges[i]);
    if e.Matches(FromTx, ToTx, Item) then
      Exit(e);
  end;
  Result := nil;
end;

procedure TWaitForGraph.AddEdge(FromTx, ToTx: Integer; const Item: String;
  ReqMode: TLockMode; HeldMode: TLockMode);
var
  e: TWFGEdge;
begin
  if (FromTx <= 0) or (ToTx <= 0) then
    raise EDeadlockException.CreateFmt('IDs de transação inválidos para aresta no WFG: T%d -> T%d', [FromTx, ToTx]);

  if FromTx = ToTx then Exit; // Evita auto-dependência

  e := FindEdge(FromTx, ToTx, Item);
  if e = nil then
  begin
    Inc(FEdgeCounter);
    e := TWFGEdge.Create(FromTx, ToTx, Item, ReqMode, HeldMode, FEdgeCounter);
    FEdges.Add(e);
    FLastRequesterTxId := FromTx;
    LogDebug('WFG', Format('Aresta WFG criada: T%d -> T%d aguardando lock %s em "%s" (detido como %s).',
      [FromTx, ToTx, LockModeToStr(ReqMode), Item, LockModeToStr(HeldMode)]));
  end
  else
  begin
    e.RequestedMode := ReqMode;
    e.HeldMode := HeldMode;
  end;
end;

procedure TWaitForGraph.RemoveEdgesFrom(FromTx: Integer);
var
  i: Integer;
begin
  for i := FEdges.Count - 1 downto 0 do
  begin
    if TWFGEdge(FEdges[i]).FromTx = FromTx then
      FEdges.Delete(i);
  end;
end;

procedure TWaitForGraph.RemoveEdgesTo(ToTx: Integer);
var
  i: Integer;
begin
  for i := FEdges.Count - 1 downto 0 do
  begin
    if TWFGEdge(FEdges[i]).ToTx = ToTx then
      FEdges.Delete(i);
  end;
end;

procedure TWaitForGraph.RemoveAllEdgesForTx(TxId: Integer);
var
  i: Integer;
  e: TWFGEdge;
begin
  for i := FEdges.Count - 1 downto 0 do
  begin
    e := TWFGEdge(FEdges[i]);
    if (e.FromTx = TxId) or (e.ToTx = TxId) then
      FEdges.Delete(i);
  end;
end;

function TWaitForGraph.HasEdge(FromTx, ToTx: Integer): Boolean;
var
  i: Integer;
  e: TWFGEdge;
begin
  for i := 0 to FEdges.Count - 1 do
  begin
    e := TWFGEdge(FEdges[i]);
    if (e.FromTx = FromTx) and (e.ToTx = ToTx) then
      Exit(True);
  end;
  Result := False;
end;

function TWaitForGraph.EdgeCount: Integer;
begin
  Result := FEdges.Count;
end;

function TWaitForGraph.GetUniqueNodes: TIntegerDynArray;
var
  i: Integer;
  e: TWFGEdge;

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
  for i := 0 to FEdges.Count - 1 do
  begin
    e := TWFGEdge(FEdges[i]);
    AddNode(e.FromTx);
    AddNode(e.ToTx);
  end;
end;

function TWaitForGraph.DetectCycle(out CycleNodes: TIntegerDynArray; out CycleDescription: String): Boolean;
var
  nodes: TIntegerDynArray;
  visitedState: array of Integer; // 0 = White, 1 = Gray (pilha ativa), 2 = Black (explorado)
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
    e: TWFGEdge;
  begin
    visitedState[uIdx] := 1; // Gray
    SetLength(pathStack, Length(pathStack) + 1);
    pathStack[High(pathStack)] := nodes[uIdx];

    uNode := nodes[uIdx];
    for eIdx := 0 to FEdges.Count - 1 do
    begin
      e := TWFGEdge(FEdges[eIdx]);
      if e.FromTx = uNode then
      begin
        vNode := e.ToTx;
        vIdx := NodeIndex(vNode);
        if vIdx >= 0 then
        begin
          if visitedState[vIdx] = 1 then
          begin
            // Back-edge -> Ciclo detectado!
            cycleStartNode := vNode;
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
  CycleNodes := nil;
  SetLength(CycleNodes, 0);
  CycleDescription := '';
  foundCycle := False;
  cycleStartNode := -1;
  nodes := nil;
  visitedState := nil;
  pathStack := nil;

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

  // Extrai somente os nós que formam o ciclo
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

  sb := '';
  for k := 0 to High(CycleNodes) do
  begin
    if sb <> '' then sb := sb + ' -> ';
    sb := sb + Format('T%d', [CycleNodes[k]]);
  end;
  sb := sb + Format(' -> T%d', [CycleNodes[0]]);
  CycleDescription := sb;

  LogWarn('WFG', Format('DEADLOCK DETECTADO! Ciclo de dependência: %s (Nós: %d)', [CycleDescription, Length(CycleNodes)]));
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

  bestTx := CycleNodes[0];

  case Criterion of
    vcMostRecentRequester:
    begin
      if FLastRequesterTxId >= 0 then
      begin
        for i := 0 to High(CycleNodes) do
        begin
          if CycleNodes[i] = FLastRequesterTxId then
          begin
            bestTx := FLastRequesterTxId;
            Explanation := Format('T%d foi escolhida como vítima pois foi o solicitante mais recente ' +
              'que fechou o ciclo de deadlock.', [bestTx]);
            Exit(bestTx);
          end;
        end;
      end;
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

        if (ops < bestOps) or ((ops = bestOps) and (startOrder > bestStartOrder)) then
        begin
          bestOps := ops;
          bestStartOrder := startOrder;
          bestTx := tx;
        end;
      end;
      Explanation := Format('T%d selecionada como vítima por ter o menor número de operações ' +
        'na HF (%d concluídas), minimizando trabalho perdido e custo de rollback.',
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
      Explanation := Format('T%d selecionada como vítima por ser a transação mais jovem do ciclo ' +
        '(início ordem %d / ID %d), priorizando transações mais antigas.', [bestTx, bestStartOrder, bestTx]);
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
      Explanation := Format('T%d selecionada como vítima por ser a mais antiga do ciclo.', [bestTx]);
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
      Explanation := Format('T%d selecionada como vítima por reter o menor número de locks (%d detidos).',
        [bestTx, bestLocks]);
      Exit(bestTx);
    end;
  end;

  LogInfo('WFG', Format('Vítima escolhida para aborto: T%d | Critério: %s | Motivo: %s',
    [bestTx, VictimCriterionToStr(Criterion), Explanation]));

  Result := bestTx;
end;

function TWaitForGraph.GetFormattedGraph: String;
var
  i: Integer;
  e: TWFGEdge;
begin
  if FEdges.Count = 0 then
    Exit('(Grafo de Espera vazio: nenhuma dependência)');

  Result := '';
  for i := 0 to FEdges.Count - 1 do
  begin
    e := TWFGEdge(FEdges[i]);
    if Result <> '' then Result := Result + sLineBreak;
    Result := Result + Format('  T%d -> T%d  [esperando por "%s", solicitou %s, detido como %s]',
      [e.FromTx, e.ToTx, e.Item, LockModeToStr(e.RequestedMode), LockModeToStr(e.HeldMode)]);
  end;
end;

end.
