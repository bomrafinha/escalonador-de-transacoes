{=============================================================================
  Unidade: uLockManager
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Modelagem Orientada a Objetos (OO) do Gerenciador de Bloqueios:
             TLockHolder (detentor), TLockWaitRequest (solicitação em fila),
             TResourceLock (bloqueio do recurso) e TLockManager (gerenciador).
=============================================================================}
unit uLockManager;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Contnrs, uTypes, uLogger;

type
  { Resultado de uma requisição de bloqueio }
  TLockRequestResult = (
    lrrGranted,        { Lock concedido imediatamente }
    lrrAlreadyHeld,    { Transação já possuía o lock necessário }
    lrrUpgraded,       { Upgrade de S-lock para X-lock concedido }
    lrrDeniedConflict  { Lock negado por incompatibilidade; deve aguardar (DELAY) }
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

  // CASO 1: A transação já possui lock sobre este recurso
  if existingHolder <> nil then
  begin
    if existingHolder.Mode = lmExclusive then
      Exit(lrrAlreadyHeld);

    if (existingHolder.Mode = lmShared) and (RequestedMode = lmShared) then
      Exit(lrrAlreadyHeld);

    // UPGRADE: Transação possui S e quer X
    if (existingHolder.Mode = lmShared) and (RequestedMode = lmExclusive) then
    begin
      otherHoldersCount := 0;
      conflictCount := 0;
      for i := 0 to FHolders.Count - 1 do
      begin
        h := TLockHolder(FHolders[i]);
        if h.TxId <> TxId then
        begin
          Inc(otherHoldersCount);
          SetLength(ConflictingTxIds, conflictCount + 1);
          ConflictingTxIds[conflictCount] := h.TxId;
          if conflictCount <= High(ConflictingHeldModes) then
            ConflictingHeldModes[conflictCount] := h.Mode;
          Inc(conflictCount);
        end;
      end;

      if otherHoldersCount = 0 then
      begin
        // É o único detentor: upgrade imediato!
        existingHolder.Mode := lmExclusive;
        Exit(lrrUpgraded);
      end
      else
        Exit(lrrDeniedConflict);
    end;
  end;

  // CASO 2: Recurso completamente livre
  if FHolders.Count = 0 then
  begin
    FHolders.Add(TLockHolder.Create(TxId, RequestedMode));
    Exit(lrrGranted);
  end;

  // CASO 3: Solicitação de Leitura Compartilhada (S)
  if RequestedMode = lmShared then
  begin
    // Se o detentor atual tem Exclusive, conflito
    h := TLockHolder(FHolders[0]);
    if h.Mode = lmExclusive then
    begin
      SetLength(ConflictingTxIds, 1);
      ConflictingTxIds[0] := h.TxId;
      if 0 <= High(ConflictingHeldModes) then
        ConflictingHeldModes[0] := lmExclusive;
      Exit(lrrDeniedConflict);
    end;

    // Apenas Shared Locks presentes: concede compartilhado
    FHolders.Add(TLockHolder.Create(TxId, lmShared));
    Exit(lrrGranted);
  end;

  // CASO 4: Solicitação de Escrita Exclusiva (X) com recurso ocupado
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
