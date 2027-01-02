defmodule BezgelorWorld.Account.Unlocks do
  @moduledoc """
  Account generic unlocks (NexusForever `GenericUnlockManager`). Every
  GenericUnlockEntry.tbl row is a **dye** (type 1): its `unlockObject` is the
  DyeColorRamp the account may use, in every costume of every character. The
  client builds `GameLib.GetKnownDyes` from the unlocked entries whose ramp has
  flag bit 1 and a met prerequisite (decompiled `GetKnownDyes`, 0x1406f8f90).

  Dyes unlock three ways: a LearnDyeColor spell effect (dye items and quest
  rewards: `dataBits00` is the entry id), a dye item used from the bags
  (ClientItemGenericUnlock: the item's GenericUnlockSet), or the GM command
  `/c dye unlock`. Each sends ServerGenericUnlockAccount (the entry) and
  ServerGenericUnlockResult.

  An account starts with no dyes: the client's table has no default set.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorDb.GenericUnlocks, as: Db
  alias BezgelorProtocol.Packets.World.{
    ServerGenericUnlockAccount,
    ServerGenericUnlockAccountList,
    ServerGenericUnlockResult
  }

  alias BezgelorWorld.Zone.Stored

  require Logger

  # GenericUnlockType
  @dye 1
  # DyeColorRamp.flags bit 1: the ramp can be learnt
  @ramp_learnable 2

  @doc "The unlocked entry ids of an account."
  @spec list(integer()) :: [integer()]
  def list(account_id), do: Db.list(account_id)

  @doc "ServerGenericUnlockAccountList for the character list."
  @spec list_packet(integer()) :: ServerGenericUnlockAccountList.t()
  def list_packet(account_id), do: %ServerGenericUnlockAccountList{unlock_ids: list(account_id)}

  @doc """
  Unlock one entry. Packets: the entry and `:granted`; `:already_unlocked`; or
  `:invalid` for an id the table doesn't have.
  """
  @spec unlock(integer(), integer()) :: {:ok | :already | :invalid, [struct()]}
  def unlock(account_id, entry_id) do
    if known?(account_id, entry_id),
      do: answer(account_id, entry_id, Db.unlock(account_id, [entry_id])),
      else: {:invalid, [result(:invalid)]}
  end

  @doc "`unlock/2` for a zone (`Zone.Stored.write/4`): `told` gets the answer once it is saved."
  @spec unlock_behind(integer(), integer(), integer(), ({:ok | :already | :invalid, [struct()]} -> term())) :: term()
  def unlock_behind(character_id, account_id, entry_id, told) do
    if known?(account_id, entry_id),
      do:
        Stored.write(
          "unlock #{entry_id}",
          character_id,
          fn -> Db.unlock(account_id, [entry_id]) end,
          &told.(answer(account_id, entry_id, &1))
        ),
      else: told.({:invalid, [result(:invalid)]})
  end

  defp known?(account_id, entry_id) do
    known? = Store.get_generic_unlock_entry(entry_id) != :error
    unless known?, do: Logger.warning("[Unlock] entry #{entry_id} doesn't exist", account_id: account_id)
    known?
  end

  # `fresh`: the entries the account did not have.
  defp answer(_account_id, _entry_id, []), do: {:already, [result(:already_unlocked)]}

  defp answer(account_id, entry_id, [_]) do
    Logger.info("[Unlock] entry #{entry_id} unlocked", account_id: account_id)
    :telemetry.execute([:bezgelor, :account, :unlock], %{count: 1}, %{entry_id: entry_id})
    unlocked(account_id, [entry_id])
    {:ok, [%ServerGenericUnlockAccount{entry_id: entry_id}, result(:granted)]}
  end

  @doc """
  Unlock the entries of a GenericUnlockSet (an item's `genericUnlockSetId`).
  `:already` when the account had all of them; the entries it did not have are
  sent. In a transaction that may still roll back: `emit: false`, and `publish/2` once it is saved.
  """
  @spec unlock_set(integer(), integer(), keyword()) :: {:ok | :already | :invalid, [struct()]}
  def unlock_set(account_id, set_id, opts \\ []) do
    case Store.get_generic_unlock_set(set_id) do
      :error ->
        {:invalid, [result(:invalid)]}

      {:ok, set} ->
        entries = for n <- 0..5, id = Map.get(set, :"genericUnlockEntryId0#{n}", 0), id != 0, do: id

        case Db.unlock(account_id, entries) do
          [] ->
            {:already, [result(:already_unlocked)]}

          fresh ->
            if Keyword.get(opts, :emit, true), do: unlocked(account_id, fresh)
            {:ok, Enum.map(fresh, &%ServerGenericUnlockAccount{entry_id: &1}) ++ [result(:granted)]}
        end
    end
  end

  @doc "Tell the event stream of the entries in `packets`, what `unlock_set/3` returned with `emit: false`."
  @spec publish(integer(), [struct()]) :: :ok
  def publish(account_id, packets),
    do: unlocked(account_id, for(%ServerGenericUnlockAccount{entry_id: id} <- packets, do: id))

  @doc "Unlock every entry of a type (1: all dyes). Returns the packets for the new ones."
  @spec unlock_all(integer(), integer()) :: [struct()]
  def unlock_all(account_id, type \\ @dye) do
    ids =
      for e <- Store.list(:generic_unlock_entries), e.genericUnlockTypeEnum == type, do: e.id

    fresh = Db.unlock(account_id, ids)
    unlocked(account_id, fresh)
    Enum.map(fresh, &%ServerGenericUnlockAccount{entry_id: &1})
  end

  # dye.unlocked (a dye entry) or collection.unlocked on the event stream, per new entry.
  defp unlocked(account_id, entry_ids) do
    for id <- entry_ids do
      case Store.get_generic_unlock_entry(id) do
        {:ok, %{genericUnlockTypeEnum: @dye}} ->
          Bezgelor.Events.emit(:dye_unlocked, %{account_id: account_id, character_id: nil, dye_id: id})

        {:ok, entry} ->
          Bezgelor.Events.emit(:collection_unlocked, %{
            account_id: account_id,
            character_id: nil,
            kind: Map.get(entry, :genericUnlockTypeEnum),
            id: id
          })

        _ ->
          :ok
      end
    end

    :ok
  end

  @doc "Take an entry away (admin). The client learns of it at the next login."
  @spec remove(integer(), integer()) :: boolean()
  def remove(account_id, entry_id), do: Db.remove(account_id, entry_id) > 0

  @doc "The DyeColorRamp ids an account may dye with: its unlocked dye entries' ramps that can be learnt."
  @spec known_ramp_ids(integer()) :: MapSet.t()
  def known_ramp_ids(account_id) do
    for id <- list(account_id),
        {:ok, %{genericUnlockTypeEnum: @dye, unlockObject: ramp_id}} <- [Store.get_generic_unlock_entry(id)],
        {:ok, %{flags: flags}} <- [Store.get_dye_color_ramp(ramp_id)],
        (flags &&& @ramp_learnable) != 0,
        into: MapSet.new(),
        do: ramp_id
  end

  @doc "Every dye entry whose ramp can be learnt (DyeColorRamp flag bit 1)."
  @spec learnable_entry_ids() :: [integer()]
  def learnable_entry_ids do
    for e <- Store.list(:generic_unlock_entries),
        e.genericUnlockTypeEnum == @dye,
        {:ok, %{flags: flags}} <- [Store.get_dye_color_ramp(e.unlockObject)],
        (flags &&& @ramp_learnable) != 0,
        do: e.id
  end

  @doc """
  Every learnable dye entry whose ramp's `costMultiplier` is `cost` (0.35, 0.55, 0.75 or 1.0): what a dye
  collection of that quality can give (`Crafting.LootBags.dye_collection/1`).
  """
  @spec learnable_entry_ids(float()) :: [integer()]
  def learnable_entry_ids(cost) when is_number(cost) do
    for id <- learnable_entry_ids(),
        {:ok, %{unlockObject: ramp_id}} <- [Store.get_generic_unlock_entry(id)],
        {:ok, %{costMultiplier: c}} when is_number(c) <- [Store.get_dye_color_ramp(ramp_id)],
        abs(c - cost) < 1.0e-6,
        do: id
  end

  # Item2 bindFlags bit 0x08: bound when picked up. Item2Type 332: a dye.
  @bind_on_pickup 0x08
  @dye_type 332

  @doc """
  The dyes a dye crate can hold, `%{entry_id => item_id}`: the tradeable dye item of each learnable dye that the
  client has both as a bound item and as a tradeable one, unless the store sells one of the two (an AccountItem
  row). That leaves out the store's and the events' dyes. Derived; the dyes the archived pages of the Expedition
  Supplies record are all in it (designed-values.md, "Loot bags"). With a crate's Item2 quality, only the dyes
  that crate can hold: those of a lower quality.
  """
  @spec crate_dyes(pos_integer() | :all) :: %{integer() => pos_integer()}
  def crate_dyes(crate_quality \\ :all) do
    learnable = MapSet.new(learnable_entry_ids())
    sold = for a <- Store.list(:account_items), a.item2Id != 0, into: MapSet.new(), do: a.item2Id

    items =
      for %{id: item_id, genericUnlockSetId: set_id} <- Store.list(:item_generic_unlocks),
          {:ok, %{type_id: @dye_type, bind_flags: bind}} <- [Store.get(:items, item_id)],
          {:ok, %{genericUnlockEntryId00: entry}} <- [Store.get_generic_unlock_set(set_id)],
          MapSet.member?(learnable, entry),
          do: {entry, {item_id, bind}}

    for {entry, dyes} <- Enum.group_by(items, &elem(&1, 0), &elem(&1, 1)),
        Enum.any?(dyes, fn {_, bind} -> (bind &&& @bind_on_pickup) != 0 end),
        not Enum.any?(dyes, fn {id, _} -> MapSet.member?(sold, id) end),
        {item_id, 0} <- [Enum.find(dyes, &match?({_, 0}, &1))],
        crate_quality == :all or below_quality?(item_id, crate_quality),
        into: %{},
        do: {entry, item_id}
  end

  defp below_quality?(item_id, quality) do
    {:ok, item} = Store.get(:items, item_id)
    item.quality_id < quality
  end

  @doc """
  The weight of a dye entry in a dye box's roll: 1 / the ramp's `costMultiplier` (0.35 for the cheap ramps, up
  to 1.0 for the full-price ones). The client has no rarity column for a dye; the price multiplier is the
  nearest data (designed, see designed-values.md "Loot bags").
  """
  @spec dye_weight(integer()) :: float()
  def dye_weight(entry_id) do
    with {:ok, %{unlockObject: ramp_id}} <- Store.get_generic_unlock_entry(entry_id),
         {:ok, %{costMultiplier: cost}} when is_number(cost) and cost > 0 <- Store.get_dye_color_ramp(ramp_id) do
      1 / cost
    else
      _ -> 1.0
    end
  end

  @doc "The name of a dye entry's ramp (the client's text), or \"a dye\"."
  @spec dye_name(integer()) :: String.t()
  def dye_name(entry_id) do
    with {:ok, %{unlockObject: ramp_id}} <- Store.get_generic_unlock_entry(entry_id),
         {:ok, %{localizedTextIdName: text_id}} <- Store.get_dye_color_ramp(ramp_id),
         name when is_binary(name) <- BezgelorData.Names.text(text_id) do
      name
    else
      _ -> "a dye"
    end
  end

  @doc "May the account use this dye ramp? (Ramp 0 is 'no dye'.)"
  @spec dye_unlocked?(integer(), integer()) :: boolean()
  def dye_unlocked?(_account_id, 0), do: true
  def dye_unlocked?(account_id, ramp_id), do: MapSet.member?(known_ramp_ids(account_id), ramp_id)

  @doc "The dye (`GenericUnlockEntry` id) that unlocks a ramp, or nil."
  @spec entry_for_ramp(integer()) :: integer() | nil
  def entry_for_ramp(ramp_id) do
    Enum.find_value(Store.list(:generic_unlock_entries), fn e ->
      if e.genericUnlockTypeEnum == @dye and e.unlockObject == ramp_id, do: e.id
    end)
  end

  defp result(kind), do: %ServerGenericUnlockResult{result: kind}
end
