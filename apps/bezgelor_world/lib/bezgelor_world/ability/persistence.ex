defmodule BezgelorWorld.Ability.Persistence do
  @moduledoc """
  Where a character's action sets and ability progression are kept while the
  zone instance that owns the player changes them: the database
  (`BezgelorDb.ActionSets`), or, with `config :bezgelor_world, :ability_store,
  :memory` (the zone tests), an ETS table. The zone saves after every change,
  so the connection's world-entry packets (`BezgelorProtocol.AbilityPackets`,
  which read the database) always see the last state.
  """

  alias BezgelorData.Abilities
  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.AbilityPackets
  alias BezgelorWorld.Ability.Wallet
  alias BezgelorWorld.ItemUse

  require Logger

  @table __MODULE__

  @doc "Read a build with its defaults, keeping storage failures distinct from an unsaved build."
  @spec fetch(map()) :: {:ok, ActionSets.state()} | {:error, :storage_unavailable}
  def fetch(character) do
    with {:ok, state} <- fetch_saved(character) do
      {:ok, AbilityPackets.with_defaults(state, character)}
    end
  end

  @doc "The character's build for display only, falling back to defaults if storage is unavailable."
  @spec load(map()) :: ActionSets.state()
  def load(character) do
    case fetch(character) do
      {:ok, state} ->
        state

      {:error, :storage_unavailable} ->
        AbilityPackets.with_defaults(ActionSets.new_state(), character)
    end
  end

  @doc "Save a free change, or return its storage error."
  @spec save(integer(), ActionSets.state()) :: :ok | {:error, :storage_unavailable}
  def save(character_id, state) do
    with {:ok, nil} <- save(character_id, state, 0), do: :ok
  end

  @doc "Save progression and only the supplied sets, leaving omitted sets unchanged."
  @spec save_partial(integer(), ActionSets.state()) :: :ok | {:error, :storage_unavailable}
  def save_partial(character_id, state) do
    case store() do
      :db ->
        save(character_id, state)

      :memory ->
        saved = memory_state(%{id: character_id})
        save(character_id, %{state | sets: Map.merge(saved.sets, state.sets)})
    end
  end

  @doc "Remove saved action sets while retaining the character's progression."
  @spec reset_sets(integer()) :: :ok | {:error, :storage_unavailable}
  def reset_sets(character_id) do
    case store() do
      :db ->
        case ActionSets.reset_sets(character_id) do
          :ok -> :ok
          {:error, reason} -> storage_failure(character_id, "resetting", reason)
        end

      :memory ->
        saved = memory_state(%{id: character_id})
        save(character_id, %{saved | sets: %{}})
    end
  end

  @doc "Save a change and its optional charge, returning the committed balance for a paid database write."
  @spec save(integer(), ActionSets.state(), non_neg_integer()) ::
          {:ok, non_neg_integer() | nil} | {:error, :insufficient | :storage_unavailable}
  def save(character_id, state, price) do
    case store() do
      :memory ->
        ensure_table()
        sets = Map.new(state.sets, fn {index, set} -> {index, ActionSets.normalize_preferred_tiers(set)} end)

        with {:ok, []} <- Wallet.charge(character_id, price) do
          :ets.insert(@table, {character_id, %{state | sets: sets}})
          {:ok, nil}
        end

      :db when price == 0 ->
        result = with :ok <- ActionSets.save(character_id, state), do: {:ok, nil}
        save_result(character_id, result)

      :db ->
        save_result(character_id, ActionSets.save_with_charge(character_id, state, price))
    end
  end

  @doc "Save an effective edit at the live level, preserving saved choices compatible with it."
  @spec edit(map(), ActionSets.state(), ActionSets.state(), non_neg_integer()) ::
          {:ok, non_neg_integer() | nil} | {:error, :insufficient | :storage_unavailable}
  def edit(%{id: character_id} = character, before, edited, price \\ 0) do
    # Inventory lookup can wait for queued writes that need the character lock.
    gadget = gadget_for_edit(character, before, edited)
    patch = fn saved -> edit_patch(saved, before, edited, character, gadget) end

    case store() do
      :db ->
        save_result(character_id, ActionSets.edit(character_id, patch, price))

      :memory ->
        saved = memory_state(%{id: character_id})
        changes = patch.(saved)
        sets = Map.merge(saved.sets, changes.sets, fn _index, set, fields -> Map.merge(set, fields) end)
        save(character_id, %{Map.merge(saved, changes) | sets: sets}, price)
    end
  end

  @doc "Persist a progression item edit only with the item's consumption."
  def edit_with_item(character_id, before, edited, use) do
    persist = fn -> with {:ok, nil} <- edit(%{id: character_id}, before, edited), do: :ok end

    case store() do
      :db ->
        ItemUse.consume_with(use, persist)

      :memory ->
        # The test store cannot join SQL. Update it only after the inventory commits.
        with {:ok, receipt} <- ItemUse.consume_with(use, fn -> :ok end), :ok <- persist.(), do: {:ok, receipt}
    end
  end

  defp gadget_for_edit(character, before, edited) do
    if Enum.any?(edited.sets, fn {index, set} ->
         old = Map.get(before.sets, index, ActionSets.empty_set())
         map_size(set.tiers) > 0 and allocation_changed?(old, set)
       end),
       do: AbilityPackets.equipped_gadget_base(character)
  end

  defp edit_patch(saved, before, edited, character, gadget) do
    context = {character, ActionSets.power_bonus(edited), ActionSets.tier_point_bonus(edited), gadget}

    sets =
      for {index, new_set} <- edited.sets,
          old_set = Map.get(before.sets, index, ActionSets.empty_set()),
          old_set != new_set,
          fields = set_patch(saved.sets[index], old_set, new_set, context),
          fields != %{},
          into: %{},
          do: {index, fields}

    before
    |> changed_fields(Map.delete(edited, :sets))
    |> Map.put(:sets, sets)
  end

  # The first edit of an unsaved bar also keeps its starter slots.
  defp set_patch(nil, _before, edited, _context), do: edited

  defp set_patch(saved, before, edited, {character, bonus_power, bonus_tiers, gadget}) do
    slots = merge_slots(saved.slots, before.slots, edited.slots)
    placed = Map.values(slots)
    removed = Enum.reject(Map.values(saved.slots), &(&1 in placed))

    fields = %{
      slots: slots,
      tiers: saved.tiers |> merge_entries(before.tiers, edited.tiers) |> Map.drop(removed),
      amps: if(before.amps == edited.amps, do: saved.amps, else: edited.amps),
      shortcuts: merge_entries(saved.shortcuts, before.shortcuts, edited.shortcuts)
    }

    fields =
      protect_entry_tiers(fields, before, edited, character, bonus_power, bonus_tiers, gadget)

    previous = Map.get(saved, :preferred_tiers, %{})

    # Eligibility may change later without a set edit. Remember the accepted
    # ranks when the raw set also holds dormant ranks that could return.
    preferred =
      cond do
        before.tiers == edited.tiers -> Map.take(previous, Map.keys(fields.tiers))
        fields.tiers == edited.tiers -> %{}
        true -> edited.tiers
      end

    changed_fields(Map.put(saved, :preferred_tiers, previous), Map.put(fields, :preferred_tiers, preferred))
  end

  defp allocation_changed?(before, edited),
    do: before.amps != edited.amps or before.slots != edited.slots or before.tiers != edited.tiers

  defp protect_entry_tiers(set, before, edited, character, bonus_power, bonus_tiers, gadget) do
    level = character.level

    # A saved slot can become eligible on entry without appearing on the live bar yet.
    # Only read entry visibility when the level-capped ranks could exceed the budget.
    with true <- allocation_changed?(before, edited) and map_size(edited.tiers) > 0,
         capped = Map.new(set.tiers, fn {base, tier} -> {base, Abilities.tier_at_level(tier, level)} end),
         true <- Abilities.available_tier_points(level, bonus_tiers, capped) < 0,
         eligible = AbilityPackets.eligible_saved_tiers(set, character, bonus_power, gadget),
         true <- Abilities.available_tier_points(level, bonus_tiers, eligible) < 0 do
      %{set | tiers: keep_compatible_tiers(set.tiers, edited.tiers, Map.keys(eligible), level)}
    else
      false -> set
    end
  end

  defp keep_compatible_tiers(tiers, edited, visible, level) do
    compatible =
      Map.filter(tiers, fn {base, tier} ->
        base not in visible or Abilities.tier_at_level(tier, level) == Map.get(edited, base, 1)
      end)

    Map.merge(edited, compatible)
  end

  defp merge_slots(saved, before, edited) when before == edited, do: saved

  defp merge_slots(saved, before, edited) do
    # If a spell is placed in a new slot, its dormant placement must not duplicate it.
    edited_positions = Map.new(changed_fields(before, edited), fn {slot, base} -> {base, slot} end)

    saved
    |> merge_entries(before, edited)
    |> Map.reject(fn {slot, base} -> Map.get(edited_positions, base, slot) != slot end)
  end

  defp merge_entries(saved, before, edited) do
    removed = Map.keys(before) -- Map.keys(edited)
    Map.merge(Map.drop(saved, removed), changed_fields(before, edited))
  end

  defp changed_fields(before, edited),
    do: Map.reject(edited, fn {key, value} -> Map.get(before, key) == value end)

  @doc "Forget a character's in-memory state (tests)."
  def reset(character_id) do
    ensure_table()
    :ets.delete(@table, character_id)
    :ok
  end

  defp store, do: Application.get_env(:bezgelor_world, :ability_store, :db)

  @doc "Read stored sets for mutation without filling defaults or pruning the bars."
  @spec fetch_saved(map()) :: {:ok, ActionSets.state()} | {:error, :storage_unavailable}
  def fetch_saved(character) do
    {:ok,
     case store() do
       :db when is_integer(character.id) -> ActionSets.load(character.id)
       :db -> ActionSets.new_state()
       :memory -> memory_state(character)
     end}
  rescue
    error -> storage_failure(Map.get(character, :id), "loading", error)
  catch
    :exit, reason -> storage_failure(Map.get(character, :id), "loading", reason)
  end

  defp save_result(_id, {:ok, _} = result), do: result
  defp save_result(_id, {:error, :insufficient} = error), do: error
  defp save_result(id, {:error, reason}), do: storage_failure(id, "saving", reason)

  defp storage_failure(id, operation, reason) do
    Logger.warning(
      "[Ability] #{operation} the action sets of character #{id} failed: #{inspect(reason)}"
    )

    {:error, :storage_unavailable}
  end

  defp memory_state(%{id: id}) when is_integer(id) do
    ensure_table()

    case :ets.lookup(@table, id) do
      [{_, state}] -> state
      [] -> ActionSets.new_state()
    end
  end

  defp memory_state(_character), do: ActionSets.new_state()

  defp ensure_table do
    if :ets.whereis(@table) == :undefined do
      caller = self()

      spawn(fn ->
        try do
          :ets.new(@table, [:named_table, :public, :set])
        rescue
          ArgumentError -> :already_created
        end

        send(caller, {@table, :ready})
        Process.sleep(:infinity)
      end)

      receive do
        {@table, :ready} -> :ok
      after
        1_000 -> :ok
      end
    end

    :ok
  end
end
