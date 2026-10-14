{=============================================================================
  Unidade: uLockManager
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Modelagem Orientada a Objetos (OO) da Tabela de Bloqueios (Lock Table):
             TLockHolder (detentor), TLockWaitRequest (solicitação em fila FIFO),
             TResourceLock (bloqueio do recurso de dado) e TLockManager (gerenciador).

  ---------------------------------------------------------------------------
  GUIA TEÓRICO E DIDÁTICO: TABELA DE BLOQUEIOS NO PROTOCOLO STRICT 2PL
  ---------------------------------------------------------------------------
  1. TABELA DE BLOQUEIOS (Lock Table):
     - Em um SGBD real, a Tabela de Bloqueios mapeia cada recurso ('x', 'y', etc.)
       para duas estruturas fundamentais:
       a) Lista de Detentores (Holders): quem atualmente possui lock sobre o item.
       b) Fila de Espera (Wait Queue): quem solicitou lock e está em DELAY.

  2. MATRIZ DE COMPATIBILIDADE DE BLOQUEIOS:
     - Shared (S) x Shared (S)        -> COMPATÍVEL (várias leituras concorrentes)
     - Shared (S) x Exclusive (X)     -> INCOMPATÍVEL (conflito -> entra em DELAY)
     - Exclusive (X) x Exclusive (X)  -> INCOMPATÍVEL (conflito -> entra em DELAY)

  3. ELEVAÇÃO DE BLOQUEIO (LOCK UPGRADE):
     - Ocorre quando a transação já detém S(x) para ler e agora solicita w(x),
       exigindo X(x).
     - Se ela for a ÚNICA detentora de S(x), o upgrade para X(x) é imediato.
     - Se outras transações também retiverem S(x), ela não pode promover e entra
       em DELAY aguardando as outras comitarem/liberarem seus S(x).

  4. LIBERAÇÃO ESTRITA (STRICT 2PL):
     - No 2PL tradicional, os locks podem ser liberados na fase de contração.
     - No 2PL Estrito (Strict 2PL), NENHUM lock é liberado antes do COMMIT ou ABORT.
       Isso previne leituras sujas e garante que abortos não precisem cascatear!
=============================================================================}
unit uLockManager;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Contnrs, uTypes, uLogger;

type
  { Resultado retornado após avaliar uma solicitação de bloqueio }
  TLockRequestResult = (
    lrrGranted,        { Concedido imediatamente: recurso livre ou compatível }
    lrrAlreadyHeld,    { Transação já possuía o lock solicitado ou superior }
    lrrUpgraded,       { Upgrade de S-lock para X-lock concedido com sucesso }
    lrrDeniedConflict  { Negado por conflito: transação deve ser colocada em DELAY }
  );

  { Objeto que representa um Detentor de Lock sobre um Recurso }
  TLockHolder = class
  private
    FTxId: Integer;
    FMode: TLockMode;
  public
    constructor Create(ATxId: Integer; AMode: TLockMode);

    property TxId: Integer read FTxId;
    property Mode: TLockMode read FMode write FMode;
  end;

  { Objeto que representa uma Requisição em Fila de Espera }
  TLockWaitRequest = class
  private
    FTxId: Integer;
    FRequestedMode: TLockMode;
    FOp: TOperation;
    FTimestamp: Int64;
  public
    constructor Create(ATxId: Integer; AReqMode: TLockMode; AOp: TOperation);

    property TxId: Integer read FTxId;
    property RequestedMode: TLockMode read FRequestedMode write FRequestedMode;
    property Op: TOperation read FOp write FOp;
    property Timestamp: Int64 read FTimestamp;
  end;

  { Objeto que gerencia o Bloqueio de um Recurso de Dado Específico }
  TResourceLock = class
  private
    FItemName: String;
    FHolders: TObjectList;   { Lista de TLockHolder (OwnsObjects = True) }
    FWaitQueue: TObjectList; { Fila de TLockWaitRequest (OwnsObjects = True) }

    function FindHolder(TxId: Integer): TLockHolder;
    function FindWaiter(TxId: Integer): TLockWaitRequest;
  public
    constructor Create(const AItemName: String);
    destructor Destroy; override;

    function RequestLock(TxId: Integer; RequestedMode: TLockMode;
      Op: TOperation; out ConflictingTxIds: TIntegerDynArray;
      out ConflictingHeldModes: array of TLockMode): TLockRequestResult;

    function ReleaseLock(TxId: Integer): Boolean;
    procedure EnqueueWait(TxId: Integer; RequestedMode: TLockMode; Op: TOperation);
    procedure RemoveFromWaitQueue(TxId: Integer);

    function CanGrantWaiter(WaiterIdx: Integer): Boolean;
    function TryGrantNextWaiter(out GrantedTxId: Integer;
      out GrantedMode: TLockMode; out GrantedOp: TOperation): Boolean;

    function HasLock(TxId: Integer; out Mode: TLockMode): Boolean;
    function IsLocked: Boolean;
    function CurrentMode: TLockMode;

    function GetFormattedHolders: String;
    function GetFormattedWaiters: String;

    property ItemName: String read FItemName;
    property Holders: TObjectList read FHolders;
    property WaitQueue: TObjectList read FWaitQueue;
  end;

  { Gerenciador Geral da Tabela de Bloqueios (Lock Table - Strict 2PL) }
  TLockManager = class
  private
    FResources: TObjectList; { Lista de TResourceLock (OwnsObjects = True) }

    function FindResource(const AItem: String): TResourceLock;
    function EnsureResource(const AItem: String): TResourceLock;
  public
    constructor Create;
    destructor Destroy; override;

    procedure Clear;

    { Requisição de Bloqueio }
    function RequestLock(TxId: Integer; const Item: String; RequestedMode: TLockMode;
      Op: TOperation; out ConflictingTxIds: TIntegerDynArray;
      out ConflictingHeldModes: array of TLockMode): TLockRequestResult;

    { Liberação Estrita de Bloqueios (Commit ou Abort) }
    procedure ReleaseAllLocks(TxId: Integer; out ReleasedItems: TStringDynArray);
    function ReleaseLockOnItem(TxId: Integer; const Item: String): Boolean;

    { Gestão da Fila de Espera }
    procedure EnqueueWait(TxId: Integer; const Item: String; RequestedMode: TLockMode;
      Op: TOperation);
    procedure RemoveFromWaitQueues(TxId: Integer);
    function TryGrantNextWaiter(const Item: String; out GrantedTxId: Integer;
      out GrantedMode: TLockMode; out GrantedOp: TOperation): Boolean;

    { Consultas }
    function HasLock(TxId: Integer; const Item: String; out Mode: TLockMode): Boolean;
    function GetLockCountForTx(TxId: Integer): Integer;
    function GetFormattedLockTable: String;

    property Resources: TObjectList read FResources;
  end;

implementation

{ TLockHolder }

constructor TLockHolder.Create(ATxId: Integer; AMode: TLockMode);
begin
  inherited Create;
  FTxId := ATxId;
  FMode := AMode;
end;

{ TLockWaitRequest }

constructor TLockWaitRequest.Create(ATxId: Integer; AReqMode: TLockMode; AOp: TOperation);
begin
  inherited Create;
  FTxId := ATxId;
  FRequestedMode := AReqMode;
  FOp := AOp;
  FTimestamp := DateTimeToFileDate(Now);
end;

{ TResourceLock }

constructor TResourceLock.Create(const AItemName: String);
begin
  inherited Create;
  FItemName := Trim(AItemName);
  FHolders := TObjectList.Create(True);
  FWaitQueue := TObjectList.Create(True);
end;

destructor TResourceLock.Destroy;
begin
  FWaitQueue.Free;
  FHolders.Free;
  inherited Destroy;
end;

function TResourceLock.FindHolder(TxId: Integer): TLockHolder;
var
  i: Integer;
  h: TLockHolder;
begin
  for i := 0 to FHolders.Count - 1 do
  begin
    h := TLockHolder(FHolders[i]);
    if h.TxId = TxId then
      Exit(h);
  end;
  Result := nil;
end;

function TResourceLock.FindWaiter(TxId: Integer): TLockWaitRequest;
var
  i: Integer;
  w: TLockWaitRequest;
begin
  for i := 0 to FWaitQueue.Count - 1 do
  begin
    w := TLockWaitRequest(FWaitQueue[i]);
    if w.TxId = TxId then
      Exit(w);
  end;
  Result := nil;
end;

function TResourceLock.RequestLock(TxId: Integer; RequestedMode: TLockMode;
  Op: TOperation; out ConflictingTxIds: TIntegerDynArray;
  out ConflictingHeldModes: array of TLockMode): TLockRequestResult;
var
  h, existingHolder: TLockHolder;
  i, conflictCount, otherHoldersCount: Integer;
begin
  ConflictingTxIds := nil;
  SetLength(ConflictingTxIds, 0);
  if Op <> nil then ; // Parâmetro mantido para compatibilidade e auditoria futura

  existingHolder := FindHolder(TxId);

  // CASO 1: A transação já possui algum lock sobre este recurso.
  // Pode ser que já tenha o que precisa, ou pode solicitar uma elevação (UPGRADE S -> X).
  if existingHolder <> nil then
  begin
    // Se já detém Exclusivo (X), já possui o privilégio máximo (pode ler e escrever).
    if existingHolder.Mode = lmExclusive then
      Exit(lrrAlreadyHeld);

    // Se já detém Compartilhado (S) e pediu outro Compartilhado (S), não precisa fazer nada.
    if (existingHolder.Mode = lmShared) and (RequestedMode = lmShared) then
      Exit(lrrAlreadyHeld);

    // UPGRADE: Transação possui S e quer elevar para X (ex: leu e agora vai escrever w(x))
    if (existingHolder.Mode = lmShared) and (RequestedMode = lmExclusive) then
    begin
      otherHoldersCount := 0;
      conflictCount := 0;
      // Verifica se existem outras transações além de TxId que também retêm S-lock
      for i := 0 to FHolders.Count - 1 do
      begin
        h := TLockHolder(FHolders[i]);
        if h.TxId <> TxId then
        begin
          Inc(otherHoldersCount);
          // Popula lista de conflitantes para alimentar as arestas do Grafo de Espera (WFG)
          SetLength(ConflictingTxIds, conflictCount + 1);
          ConflictingTxIds[conflictCount] := h.TxId;
          if conflictCount <= High(ConflictingHeldModes) then
            ConflictingHeldModes[conflictCount] := h.Mode;
          Inc(conflictCount);
        end;
      end;

      // Regra de Upgrade Strict 2PL: Se ela for a ÚNICA detentora, promove imediatamente para X!
      if otherHoldersCount = 0 then
      begin
        existingHolder.Mode := lmExclusive;
        Exit(lrrUpgraded);
      end
      else
        // Há outras transações lendo simultaneamente; não pode promover para escrita exclusiva!
        Exit(lrrDeniedConflict);
    end;
  end;

  // CASO 2: Recurso completamente livre (sem nenhum detentor anterior)
  // Concede o bloqueio imediatamente (seja S ou X).
  if FHolders.Count = 0 then
  begin
    FHolders.Add(TLockHolder.Create(TxId, RequestedMode));
    Exit(lrrGranted);
  end;

  // CASO 3: Solicitação de Leitura Compartilhada (S) sobre recurso já ocupado
  if RequestedMode = lmShared then
  begin
    // Se o recurso estiver detido em modo EXCLUSIVO (X) por outra transação, há CONFLITO!
    h := TLockHolder(FHolders[0]);
    if h.Mode = lmExclusive then
    begin
      SetLength(ConflictingTxIds, 1);
      ConflictingTxIds[0] := h.TxId;
      if 0 <= High(ConflictingHeldModes) then
        ConflictingHeldModes[0] := lmExclusive;
      Exit(lrrDeniedConflict);
    end;

    // Regra Strict 2PL: Leituras são compatíveis entre si (S x S).
    // Concede novo lock compartilhado simultâneo para esta transação!
    FHolders.Add(TLockHolder.Create(TxId, lmShared));
    Exit(lrrGranted);
  end;

  // CASO 4: Solicitação de Escrita Exclusiva (X) sobre recurso já ocupado.
  // Regra Strict 2PL: O modo Exclusivo é incompatível com QUALQUER outro detentor (S ou X).
  // Todas as transações atualmente detentoras entram na lista de conflito (arestas no WFG).
  conflictCount := FHolders.Count;
  SetLength(ConflictingTxIds, conflictCount);
  for i := 0 to conflictCount - 1 do
  begin
    h := TLockHolder(FHolders[i]);
    ConflictingTxIds[i] := h.TxId;
    if i <= High(ConflictingHeldModes) then
      ConflictingHeldModes[i] := h.Mode;
  end;
  Result := lrrDeniedConflict;
end;

function TResourceLock.ReleaseLock(TxId: Integer): Boolean;
var
  i: Integer;
begin
  for i := FHolders.Count - 1 downto 0 do
  begin
    if TLockHolder(FHolders[i]).TxId = TxId then
    begin
      FHolders.Delete(i);
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure TResourceLock.EnqueueWait(TxId: Integer; RequestedMode: TLockMode; Op: TOperation);
var
  w: TLockWaitRequest;
begin
  w := FindWaiter(TxId);
  if w = nil then
    FWaitQueue.Add(TLockWaitRequest.Create(TxId, RequestedMode, Op))
  else
  begin
    w.RequestedMode := RequestedMode;
    w.Op := Op;
  end;
end;

procedure TResourceLock.RemoveFromWaitQueue(TxId: Integer);
var
  i: Integer;
begin
  for i := FWaitQueue.Count - 1 downto 0 do
  begin
    if TLockWaitRequest(FWaitQueue[i]).TxId = TxId then
      FWaitQueue.Delete(i);
  end;
end;

function TResourceLock.CanGrantWaiter(WaiterIdx: Integer): Boolean;
var
  w: TLockWaitRequest;
  h: TLockHolder;
begin
  if (WaiterIdx < 0) or (WaiterIdx >= FWaitQueue.Count) then Exit(False);
  w := TLockWaitRequest(FWaitQueue[WaiterIdx]);

  if FHolders.Count = 0 then Exit(True);

  if w.RequestedMode = lmShared then
  begin
    h := TLockHolder(FHolders[0]);
    Exit(h.Mode <> lmExclusive);
  end;

  if w.RequestedMode = lmExclusive then
  begin
    // Pode se for upgrade e for o único detentor
    h := FindHolder(w.TxId);
    Exit((h <> nil) and (FHolders.Count = 1));
  end;

  Result := False;
end;

function TResourceLock.TryGrantNextWaiter(out GrantedTxId: Integer;
  out GrantedMode: TLockMode; out GrantedOp: TOperation): Boolean;
var
  wIdx: Integer;
  w: TLockWaitRequest;
  h: TLockHolder;
begin
  GrantedTxId := -1;
  GrantedMode := lmNone;
  GrantedOp := nil;

  if FWaitQueue.Count = 0 then Exit(False);

  for wIdx := 0 to FWaitQueue.Count - 1 do
  begin
    if CanGrantWaiter(wIdx) then
    begin
      w := TLockWaitRequest(FWaitQueue[wIdx]);
      GrantedTxId := w.TxId;
      GrantedMode := w.RequestedMode;
      GrantedOp := w.Op;

      // Concede o bloqueio
      h := FindHolder(w.TxId);
      if h <> nil then
        h.Mode := w.RequestedMode
      else
        FHolders.Add(TLockHolder.Create(w.TxId, w.RequestedMode));

      // Remove da fila de espera
      FWaitQueue.Delete(wIdx);
      Exit(True);
    end
    else
    begin
      // Preserva ordem FIFO se o topo da fila requisitar exclusivo
      if TLockWaitRequest(FWaitQueue[wIdx]).RequestedMode = lmExclusive then
        Exit(False);
    end;
  end;

  Result := False;
end;

function TResourceLock.HasLock(TxId: Integer; out Mode: TLockMode): Boolean;
var
  h: TLockHolder;
begin
  h := FindHolder(TxId);
  if h <> nil then
  begin
    Mode := h.Mode;
    Exit(True);
  end;
  Mode := lmNone;
  Result := False;
end;

function TResourceLock.IsLocked: Boolean;
begin
  Result := (FHolders.Count > 0);
end;

function TResourceLock.CurrentMode: TLockMode;
begin
  if FHolders.Count = 0 then Exit(lmNone);
  if TLockHolder(FHolders[0]).Mode = lmExclusive then
    Result := lmExclusive
  else
    Result := lmShared;
end;

function TResourceLock.GetFormattedHolders: String;
var
  i: Integer;
  h: TLockHolder;
begin
  if FHolders.Count = 0 then Exit('LIVRE');
  Result := '';
  for i := 0 to FHolders.Count - 1 do
  begin
    h := TLockHolder(FHolders[i]);
    if Result <> '' then Result := Result + ', ';
    Result := Result + Format('T%d(%s)', [h.TxId, Copy(LockModeToStr(h.Mode), 1, 1)]);
  end;
end;

function TResourceLock.GetFormattedWaiters: String;
var
  i: Integer;
  w: TLockWaitRequest;
begin
  if FWaitQueue.Count = 0 then Exit('-');
  Result := '';
  for i := 0 to FWaitQueue.Count - 1 do
  begin
    w := TLockWaitRequest(FWaitQueue[i]);
    if Result <> '' then Result := Result + ', ';
    Result := Result + Format('T%d[%s]', [w.TxId, Copy(LockModeToStr(w.RequestedMode), 1, 1)]);
  end;
end;

{ TLockManager }

constructor TLockManager.Create;
begin
  inherited Create;
  FResources := TObjectList.Create(True); // OwnsObjects = True
end;

destructor TLockManager.Destroy;
begin
  FResources.Free;
  inherited Destroy;
end;

procedure TLockManager.Clear;
begin
  FResources.Clear;
end;

function TLockManager.FindResource(const AItem: String): TResourceLock;
var
  i: Integer;
  res: TResourceLock;
  target: String;
begin
  target := LowerCase(Trim(AItem));
  for i := 0 to FResources.Count - 1 do
  begin
    res := TResourceLock(FResources[i]);
    if LowerCase(res.ItemName) = target then
      Exit(res);
  end;
  Result := nil;
end;

function TLockManager.EnsureResource(const AItem: String): TResourceLock;
begin
  Result := FindResource(AItem);
  if Result = nil then
  begin
    Result := TResourceLock.Create(AItem);
    FResources.Add(Result);
  end;
end;

function TLockManager.RequestLock(TxId: Integer; const Item: String; RequestedMode: TLockMode;
  Op: TOperation; out ConflictingTxIds: TIntegerDynArray;
  out ConflictingHeldModes: array of TLockMode): TLockRequestResult;
var
  res: TResourceLock;
begin
  if TxId <= 0 then
    raise ELockException.CreateFmt('ID de transação inválido (%d) para requisição de bloqueio.', [TxId]);
  if Trim(Item) = '' then
    raise ELockException.Create('Nome de recurso/variável inválido (string vazia) para requisição de bloqueio.');

  res := EnsureResource(Item);
  Result := res.RequestLock(TxId, RequestedMode, Op, ConflictingTxIds, ConflictingHeldModes);

  case Result of
    lrrGranted:
      LogDebug('LockManager', Format('Lock %s CONCEDIDO para T%d em "%s".', [LockModeToStr(RequestedMode), TxId, Item]));
    lrrAlreadyHeld:
      LogDebug('LockManager', Format('Lock %s já detido por T%d em "%s".', [LockModeToStr(RequestedMode), TxId, Item]));
    lrrUpgraded:
      LogInfo('LockManager', Format('UPGRADE de Lock S->X concedido para T%d em "%s".', [TxId, Item]));
    lrrDeniedConflict:
      LogWarn('LockManager', Format('CONFLITO: Lock %s negado para T%d em "%s". Entra em espera.',
        [LockModeToStr(RequestedMode), TxId, Item]));
  end;
end;

{ ReleaseAllLocks: Ponto central do protocolo Strict 2PL.
  DIDÁTICA DO PASCAL E SGBD:
  - 'out ReleasedItems': Em Pascal, o modificador 'out' indica que a variável é apenas
    de saída, sendo inicializada e preenchida pela rotina para quem a chamou.
  - Sob o protocolo Strict 2PL, nenhum lock pode ser liberado antes do término da transação.
    Ao comitar ou abortar, esta rotina varre todos os recursos do banco e libera simultaneamente
    todos os bloqueios detidos por TxId.
  - O array 'ReleasedItems' retorna os itens desimpedidos (ex: 'x', 'y') para que o
    escalonador possa acordar imediatamente as transações que estavam em fila de espera (FIFO). }
procedure TLockManager.ReleaseAllLocks(TxId: Integer; out ReleasedItems: TStringDynArray);
var
  i, count: Integer;
  res: TResourceLock;
begin
  ReleasedItems := nil;
  SetLength(ReleasedItems, 0);
  count := 0;

  for i := 0 to FResources.Count - 1 do
  begin
    res := TResourceLock(FResources[i]);
    if res.ReleaseLock(TxId) then
    begin
      SetLength(ReleasedItems, count + 1);
      ReleasedItems[count] := res.ItemName;
      Inc(count);
    end;
    res.RemoveFromWaitQueue(TxId);
  end;

  LogInfo('LockManager', Format('Todos os locks de T%d liberados (%d recursos desimpedidos).', [TxId, count]));
end;

function TLockManager.ReleaseLockOnItem(TxId: Integer; const Item: String): Boolean;
var
  res: TResourceLock;
begin
  res := FindResource(Item);
  if res <> nil then
    Result := res.ReleaseLock(TxId)
  else
    Result := False;
end;

procedure TLockManager.EnqueueWait(TxId: Integer; const Item: String; RequestedMode: TLockMode;
  Op: TOperation);
var
  res: TResourceLock;
begin
  res := EnsureResource(Item);
  res.EnqueueWait(TxId, RequestedMode, Op);
end;

procedure TLockManager.RemoveFromWaitQueues(TxId: Integer);
var
  i: Integer;
begin
  for i := 0 to FResources.Count - 1 do
    TResourceLock(FResources[i]).RemoveFromWaitQueue(TxId);
end;

function TLockManager.TryGrantNextWaiter(const Item: String; out GrantedTxId: Integer;
  out GrantedMode: TLockMode; out GrantedOp: TOperation): Boolean;
var
  res: TResourceLock;
begin
  res := FindResource(Item);
  if res <> nil then
    Result := res.TryGrantNextWaiter(GrantedTxId, GrantedMode, GrantedOp)
  else
    Result := False;
end;

function TLockManager.HasLock(TxId: Integer; const Item: String; out Mode: TLockMode): Boolean;
var
  res: TResourceLock;
begin
  res := FindResource(Item);
  if res <> nil then
    Result := res.HasLock(TxId, Mode)
  else
  begin
    Mode := lmNone;
    Result := False;
  end;
end;

function TLockManager.GetLockCountForTx(TxId: Integer): Integer;
var
  i: Integer;
  dummy: TLockMode;
begin
  Result := 0;
  for i := 0 to FResources.Count - 1 do
  begin
    if TResourceLock(FResources[i]).HasLock(TxId, dummy) then
      Inc(Result);
  end;
end;

function TLockManager.GetFormattedLockTable: String;
var
  i: Integer;
  res: TResourceLock;
begin
  if FResources.Count = 0 then
    Exit('(Tabela de Locks vazia)');

  Result := '';
  for i := 0 to FResources.Count - 1 do
  begin
    res := TResourceLock(FResources[i]);
    if Result <> '' then Result := Result + sLineBreak;
    Result := Result + Format('  Dado: %-4s | Detentores: %-20s | Fila: %s',
      [res.ItemName, res.GetFormattedHolders, res.GetFormattedWaiters]);
  end;
end;

end.
