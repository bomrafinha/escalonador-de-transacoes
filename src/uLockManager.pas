{=============================================================================
  Unidade: uLockManager
  Projeto: Simulador de Escalonador de Transações por 2PL Strict (SGBD)
  Descrição: Gerenciador da Tabela de Bloqueios (Lock Table) segundo o
             protocolo Strict 2PL. Suporta S-locks, X-locks, Upgrades (S->X),
             concessões, fila de espera por item e liberação em Commit/Abort.
=============================================================================}
unit uLockManager;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, uTypes;

type
  { Entrada de um item de dado na Tabela de Bloqueios }
  TLockTableEntry = record
    Item: String;                     { Nome do item de dado (ex: 'x') }
    Holders: TLockHolderArray;        { Lista de transações que detêm lock atualmente }
    WaitQueue: TLockWaitRequestArray; { Fila FIFO de transações esperando por este item }
  end;
  TLockTableEntryArray = array of TLockTableEntry;

  { Resultado de uma requisição de bloqueio }
  TLockRequestResult = (
    lrrGranted,        { Lock concedido imediatamente }
    lrrAlreadyHeld,    { Transação já possuía o lock necessário (ou mais forte) }
    lrrUpgraded,       { Upgrade de S-lock para X-lock concedido imediatamente }
    lrrDeniedConflict  { Lock negado por incompatibilidade; deve aguardar (DELAY) }
  );

  { Informações de diagnóstico sobre um bloqueio }
  TLockInfo = record
    Item: String;
    Mode: TLockMode;
  end;
  TLockInfoArray = array of TLockInfo;

  { Classe que implementa o Gerenciador de Bloqueios Strict 2PL }
  TLockManager = class
  private
    FEntries: TLockTableEntryArray;

    function FindEntryIndex(const Item: String): Integer;
    function EnsureEntry(const Item: String): Integer;
    function HolderIndex(EntryIdx: Integer; TxId: Integer): Integer;
    function WaiterIndex(EntryIdx: Integer; TxId: Integer): Integer;
  public
    constructor Create;
    destructor Destroy; override;

    procedure Clear;

    { Requisição de Bloqueio }
    function RequestLock(TxId: Integer; const Item: String; RequestedMode: TLockMode;
      const Op: TOperation; out ConflictingTxIds: TIntegerDynArray;
      out ConflictingHeldModes: array of TLockMode): TLockRequestResult;

    { Liberação de Bloqueios (Strict 2PL: ocorre no Commit ou Abort) }
    procedure ReleaseAllLocks(TxId: Integer; out ReleasedItems: TStringDynArray);
    function ReleaseLockOnItem(TxId: Integer; const Item: String): Boolean;

    { Gestão da Fila de Espera }
    procedure EnqueueWait(TxId: Integer; const Item: String; RequestedMode: TLockMode;
      const Op: TOperation);
    procedure RemoveFromWaitQueues(TxId: Integer);
    function CanGrantWaiter(EntryIdx: Integer; WaiterIdx: Integer): Boolean;
    function TryGrantNextWaiter(const Item: String; out GrantedTxId: Integer;
      out GrantedMode: TLockMode; out GrantedOp: TOperation): Boolean;

    { Consultas }
    function HasLock(TxId: Integer; const Item: String; out Mode: TLockMode): Boolean;
    function GetLocksHeldByTx(TxId: Integer): TLockInfoArray;
    function GetLockCountForTx(TxId: Integer): Integer;
    function GetCurrentItemLockMode(const Item: String): TLockMode;
    function GetHoldersForItem(const Item: String): TLockHolderArray;
    function GetAllEntries: TLockTableEntryArray;
    function GetFormattedLockTable: String;
  end;

implementation

constructor TLockManager.Create;
begin
  inherited Create;
  SetLength(FEntries, 0);
end;

destructor TLockManager.Destroy;
begin
  Clear;
  inherited Destroy;
end;

procedure TLockManager.Clear;
begin
  SetLength(FEntries, 0);
end;

function TLockManager.FindEntryIndex(const Item: String): Integer;
var
  i: Integer;
  target: String;
begin
  target := LowerCase(Trim(Item));
  for i := 0 to High(FEntries) do
  begin
    if LowerCase(FEntries[i].Item) = target then
      Exit(i);
  end;
  Result := -1;
end;

function TLockManager.EnsureEntry(const Item: String): Integer;
var
  idx: Integer;
begin
  idx := FindEntryIndex(Item);
  if idx < 0 then
  begin
    idx := Length(FEntries);
    SetLength(FEntries, idx + 1);
    FEntries[idx].Item := Trim(Item);
    SetLength(FEntries[idx].Holders, 0);
    SetLength(FEntries[idx].WaitQueue, 0);
  end;
  Result := idx;
end;

function TLockManager.HolderIndex(EntryIdx: Integer; TxId: Integer): Integer;
var
  i: Integer;
begin
  for i := 0 to High(FEntries[EntryIdx].Holders) do
  begin
    if FEntries[EntryIdx].Holders[i].TxId = TxId then
      Exit(i);
  end;
  Result := -1;
end;

function TLockManager.WaiterIndex(EntryIdx: Integer; TxId: Integer): Integer;
var
  i: Integer;
begin
  for i := 0 to High(FEntries[EntryIdx].WaitQueue) do
  begin
    if FEntries[EntryIdx].WaitQueue[i].TxId = TxId then
      Exit(i);
  end;
  Result := -1;
end;

function TLockManager.GetCurrentItemLockMode(const Item: String): TLockMode;
var
  idx: Integer;
begin
  idx := FindEntryIndex(Item);
  if (idx < 0) or (Length(FEntries[idx].Holders) = 0) then
    Exit(lmNone);

  // Se algum detém lmExclusive, o item está em lmExclusive
  // Caso contrário, se há detentores, está em lmShared
  if FEntries[idx].Holders[0].Mode = lmExclusive then
    Result := lmExclusive
  else
    Result := lmShared;
end;

function TLockManager.GetHoldersForItem(const Item: String): TLockHolderArray;
var
  idx: Integer;
begin
  idx := FindEntryIndex(Item);
  if idx >= 0 then
    Result := FEntries[idx].Holders
  else
    SetLength(Result, 0);
end;

function TLockManager.RequestLock(TxId: Integer; const Item: String;
  RequestedMode: TLockMode; const Op: TOperation;
  out ConflictingTxIds: TIntegerDynArray;
  out ConflictingHeldModes: array of TLockMode): TLockRequestResult;
var
  idx, hIdx, i, conflictCount: Integer;
  existingMode: TLockMode;
  otherHoldersCount: Integer;
begin
  SetLength(ConflictingTxIds, 0);
  idx := EnsureEntry(Item);

  hIdx := HolderIndex(idx, TxId);

  // Caso 1: A transação já possui algum lock sobre o item
  if hIdx >= 0 then
  begin
    existingMode := FEntries[idx].Holders[hIdx].Mode;

    // Se já detém Exclusive, qualquer operação (leitura ou escrita) é permitida
    if existingMode = lmExclusive then
      Exit(lrrAlreadyHeld);

    // Se já detém Shared e solicita Shared, já possui
    if (existingMode = lmShared) and (RequestedMode = lmShared) then
      Exit(lrrAlreadyHeld);

    // Se já detém Shared e solicita Exclusive: UPGRADE de Lock
    if (existingMode = lmShared) and (RequestedMode = lmExclusive) then
    begin
      // Verifica se há outras transações também detendo Shared Lock
      otherHoldersCount := 0;
      conflictCount := 0;
      for i := 0 to High(FEntries[idx].Holders) do
      begin
        if FEntries[idx].Holders[i].TxId <> TxId then
        begin
          Inc(otherHoldersCount);
          SetLength(ConflictingTxIds, conflictCount + 1);
          ConflictingTxIds[conflictCount] := FEntries[idx].Holders[i].TxId;
          if conflictCount <= High(ConflictingHeldModes) then
            ConflictingHeldModes[conflictCount] := FEntries[idx].Holders[i].Mode;
          Inc(conflictCount);
        end;
      end;

      if otherHoldersCount = 0 then
      begin
        // TxId é o ÚNICO detentor do S-lock -> Upgrade imediato!
        FEntries[idx].Holders[hIdx].Mode := lmExclusive;
        Exit(lrrUpgraded);
      end
      else
      begin
        // Há outros detentores de S-lock -> Conflito de Upgrade!
        Exit(lrrDeniedConflict);
      end;
    end;
  end;

  // Caso 2: A transação NÃO possui lock sobre o item
  if Length(FEntries[idx].Holders) = 0 then
  begin
    // Item completamente livre -> Concede imediatamente
    SetLength(FEntries[idx].Holders, 1);
    FEntries[idx].Holders[0].TxId := TxId;
    FEntries[idx].Holders[0].Mode := RequestedMode;
    Exit(lrrGranted);
  end;

  // O item já possui detentores:
  // Se a solicitação for de SHARED (S-lock):
  if RequestedMode = lmShared then
  begin
    // Se o detentor atual tem EXCLUSIVE, há conflito
    if FEntries[idx].Holders[0].Mode = lmExclusive then
    begin
      SetLength(ConflictingTxIds, 1);
      ConflictingTxIds[0] := FEntries[idx].Holders[0].TxId;
      if 0 <= High(ConflictingHeldModes) then
        ConflictingHeldModes[0] := lmExclusive;
      Exit(lrrDeniedConflict);
    end;

    // Se só há detentores de SHARED:
    // Concede o Shared Lock para TxId
    hIdx := Length(FEntries[idx].Holders);
    SetLength(FEntries[idx].Holders, hIdx + 1);
    FEntries[idx].Holders[hIdx].TxId := TxId;
    FEntries[idx].Holders[hIdx].Mode := lmShared;
    Exit(lrrGranted);
  end;

  // Se a solicitação for de EXCLUSIVE (X-lock) e há qualquer detentor:
  // Conflito absoluto!
  conflictCount := Length(FEntries[idx].Holders);
  SetLength(ConflictingTxIds, conflictCount);
  for i := 0 to conflictCount - 1 do
  begin
    ConflictingTxIds[i] := FEntries[idx].Holders[i].TxId;
    if i <= High(ConflictingHeldModes) then
      ConflictingHeldModes[i] := FEntries[idx].Holders[i].Mode;
  end;
  Result := lrrDeniedConflict;
end;

procedure TLockManager.EnqueueWait(TxId: Integer; const Item: String;
  RequestedMode: TLockMode; const Op: TOperation);
var
  idx, wIdx: Integer;
begin
  idx := EnsureEntry(Item);
  wIdx := WaiterIndex(idx, TxId);
  if wIdx < 0 then
  begin
    wIdx := Length(FEntries[idx].WaitQueue);
    SetLength(FEntries[idx].WaitQueue, wIdx + 1);
    FEntries[idx].WaitQueue[wIdx].TxId := TxId;
    FEntries[idx].WaitQueue[wIdx].RequestedMode := RequestedMode;
    FEntries[idx].WaitQueue[wIdx].Op := Op;
    FEntries[idx].WaitQueue[wIdx].Timestamp := DateTimeToFileDate(Now);
  end
  else
  begin
    FEntries[idx].WaitQueue[wIdx].RequestedMode := RequestedMode;
    FEntries[idx].WaitQueue[wIdx].Op := Op;
  end;
end;

procedure TLockManager.RemoveFromWaitQueues(TxId: Integer);
var
  eIdx, wIdx, count: Integer;
  NewWait: TLockWaitRequestArray;
begin
  for eIdx := 0 to High(FEntries) do
  begin
    SetLength(NewWait, 0);
    count := 0;
    for wIdx := 0 to High(FEntries[eIdx].WaitQueue) do
    begin
      if FEntries[eIdx].WaitQueue[wIdx].TxId <> TxId then
      begin
        SetLength(NewWait, count + 1);
        NewWait[count] := FEntries[eIdx].WaitQueue[wIdx];
        Inc(count);
      end;
    end;
    FEntries[eIdx].WaitQueue := NewWait;
  end;
end;

procedure TLockManager.ReleaseAllLocks(TxId: Integer; out ReleasedItems: TStringDynArray);
var
  eIdx, hIdx, count, relCount: Integer;
  NewHolders: TLockHolderArray;
  foundInEntry: Boolean;
begin
  SetLength(ReleasedItems, 0);
  relCount := 0;

  for eIdx := 0 to High(FEntries) do
  begin
    foundInEntry := False;
    SetLength(NewHolders, 0);
    count := 0;
    for hIdx := 0 to High(FEntries[eIdx].Holders) do
    begin
      if FEntries[eIdx].Holders[hIdx].TxId = TxId then
        foundInEntry := True
      else
      begin
        SetLength(NewHolders, count + 1);
        NewHolders[count] := FEntries[eIdx].Holders[hIdx];
        Inc(count);
      end;
    end;

    if foundInEntry then
    begin
      FEntries[eIdx].Holders := NewHolders;
      SetLength(ReleasedItems, relCount + 1);
      ReleasedItems[relCount] := FEntries[eIdx].Item;
      Inc(relCount);
    end;
  end;

  // Também garante que a transação não fique em nenhuma fila de espera
  RemoveFromWaitQueues(TxId);
end;

function TLockManager.ReleaseLockOnItem(TxId: Integer; const Item: String): Boolean;
var
  eIdx, hIdx, count: Integer;
  NewHolders: TLockHolderArray;
  found: Boolean;
begin
  eIdx := FindEntryIndex(Item);
  if eIdx < 0 then Exit(False);

  found := False;
  SetLength(NewHolders, 0);
  count := 0;
  for hIdx := 0 to High(FEntries[eIdx].Holders) do
  begin
    if FEntries[eIdx].Holders[hIdx].TxId = TxId then
      found := True
    else
    begin
      SetLength(NewHolders, count + 1);
      NewHolders[count] := FEntries[eIdx].Holders[hIdx];
      Inc(count);
    end;
  end;

  FEntries[eIdx].Holders := NewHolders;
  Result := found;
end;

function TLockManager.CanGrantWaiter(EntryIdx: Integer; WaiterIdx: Integer): Boolean;
var
  reqMode: TLockMode;
  waiterTxId: Integer;
  hIdx: Integer;
begin
  if (EntryIdx < 0) or (EntryIdx > High(FEntries)) then Exit(False);
  if (WaiterIdx < 0) or (WaiterIdx > High(FEntries[EntryIdx].WaitQueue)) then Exit(False);

  reqMode := FEntries[EntryIdx].WaitQueue[WaiterIdx].RequestedMode;
  waiterTxId := FEntries[EntryIdx].WaitQueue[WaiterIdx].TxId;

  // Se nenhum detentor, pode conceder
  if Length(FEntries[EntryIdx].Holders) = 0 then
    Exit(True);

  // Se requisição for Shared:
  if reqMode = lmShared then
  begin
    // Pode se os detentores atuais forem todos Shared
    if FEntries[EntryIdx].Holders[0].Mode <> lmExclusive then
      Exit(True)
    else
      Exit(False);
  end;

  // Se requisição for Exclusive:
  if reqMode = lmExclusive then
  begin
    // Pode se for upgrade e waiterTxId for o ÚNICO detentor
    hIdx := HolderIndex(EntryIdx, waiterTxId);
    if (hIdx >= 0) and (Length(FEntries[EntryIdx].Holders) = 1) then
      Exit(True);

    // Se há detentores e não é o único detentor em upgrade, não pode
    Exit(False);
  end;

  Result := False;
end;

function TLockManager.TryGrantNextWaiter(const Item: String; out GrantedTxId: Integer;
  out GrantedMode: TLockMode; out GrantedOp: TOperation): Boolean;
var
  eIdx, wIdx, hIdx, k: Integer;
  targetTx: Integer;
  targetMode: TLockMode;
  targetOp: TOperation;
begin
  GrantedTxId := -1;
  eIdx := FindEntryIndex(Item);
  if (eIdx < 0) or (Length(FEntries[eIdx].WaitQueue) = 0) then
    Exit(False);

  // Avalia o primeiro da fila (FIFO)
  for wIdx := 0 to High(FEntries[eIdx].WaitQueue) do
  begin
    if CanGrantWaiter(eIdx, wIdx) then
    begin
      targetTx := FEntries[eIdx].WaitQueue[wIdx].TxId;
      targetMode := FEntries[eIdx].WaitQueue[wIdx].RequestedMode;
      targetOp := FEntries[eIdx].WaitQueue[wIdx].Op;

      // Concede o bloqueio:
      hIdx := HolderIndex(eIdx, targetTx);
      if hIdx >= 0 then
      begin
        // Upgrade
        FEntries[eIdx].Holders[hIdx].Mode := targetMode;
      end
      else
      begin
        // Novo holder
        hIdx := Length(FEntries[eIdx].Holders);
        SetLength(FEntries[eIdx].Holders, hIdx + 1);
        FEntries[eIdx].Holders[hIdx].TxId := targetTx;
        FEntries[eIdx].Holders[hIdx].Mode := targetMode;
      end;

      // Remove da fila de espera
      for k := wIdx to High(FEntries[eIdx].WaitQueue) - 1 do
        FEntries[eIdx].WaitQueue[k] := FEntries[eIdx].WaitQueue[k + 1];
      SetLength(FEntries[eIdx].WaitQueue, Length(FEntries[eIdx].WaitQueue) - 1);

      GrantedTxId := targetTx;
      GrantedMode := targetMode;
      GrantedOp := targetOp;
      Exit(True);
    end
    else
    begin
      // Se o topo da fila (primeiro requisitante) não pode ser atendido e é exclusivo,
      // não fura a fila para manter FIFO e evitar starvation
      if FEntries[eIdx].WaitQueue[wIdx].RequestedMode = lmExclusive then
        Exit(False);
    end;
  end;

  Result := False;
end;

function TLockManager.HasLock(TxId: Integer; const Item: String; out Mode: TLockMode): Boolean;
var
  idx, hIdx: Integer;
begin
  Mode := lmNone;
  idx := FindEntryIndex(Item);
  if idx >= 0 then
  begin
    hIdx := HolderIndex(idx, TxId);
    if hIdx >= 0 then
    begin
      Mode := FEntries[idx].Holders[hIdx].Mode;
      Exit(True);
    end;
  end;
  Result := False;
end;

function TLockManager.GetLocksHeldByTx(TxId: Integer): TLockInfoArray;
var
  eIdx, hIdx, count: Integer;
begin
  Result := nil;
  SetLength(Result, 0);
  count := 0;
  for eIdx := 0 to High(FEntries) do
  begin
    hIdx := HolderIndex(eIdx, TxId);
    if hIdx >= 0 then
    begin
      SetLength(Result, count + 1);
      Result[count].Item := FEntries[eIdx].Item;
      Result[count].Mode := FEntries[eIdx].Holders[hIdx].Mode;
      Inc(count);
    end;
  end;
end;

function TLockManager.GetLockCountForTx(TxId: Integer): Integer;
var
  eIdx, hIdx: Integer;
begin
  Result := 0;
  for eIdx := 0 to High(FEntries) do
  begin
    hIdx := HolderIndex(eIdx, TxId);
    if hIdx >= 0 then
      Inc(Result);
  end;
end;

function TLockManager.GetAllEntries: TLockTableEntryArray;
begin
  Result := FEntries;
end;

function TLockManager.GetFormattedLockTable: String;
var
  i, j: Integer;
  holdersStr, waitersStr: String;
begin
  if Length(FEntries) = 0 then
    Exit('(Tabela de Locks vazia)');

  Result := '';
  for i := 0 to High(FEntries) do
  begin
    holdersStr := '';
    for j := 0 to High(FEntries[i].Holders) do
    begin
      if holdersStr <> '' then holdersStr := holdersStr + ', ';
      holdersStr := holdersStr + Format('T%d(%s)',
        [FEntries[i].Holders[j].TxId,
         Copy(LockModeToStr(FEntries[i].Holders[j].Mode), 1, 1)]);
    end;
    if holdersStr = '' then holdersStr := 'LIVRE';

    waitersStr := '';
    for j := 0 to High(FEntries[i].WaitQueue) do
    begin
      if waitersStr <> '' then waitersStr := waitersStr + ', ';
      waitersStr := waitersStr + Format('T%d[%s]',
        [FEntries[i].WaitQueue[j].TxId,
         Copy(LockModeToStr(FEntries[i].WaitQueue[j].RequestedMode), 1, 1)]);
    end;
    if waitersStr = '' then waitersStr := '-';

    if Result <> '' then Result := Result + sLineBreak;
    Result := Result + Format('  Dado: %-4s | Detentores: %-20s | Fila: %s',
      [FEntries[i].Item, holdersStr, waitersStr]);
  end;
end;

end.
