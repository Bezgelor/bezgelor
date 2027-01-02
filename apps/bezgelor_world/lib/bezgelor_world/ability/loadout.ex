defmodule BezgelorWorld.Ability.Loadout do
  @moduledoc """
  The rules for a character's action sets (specs), as pure functions over the
  state `BezgelorDb.ActionSets` loads (see its moduledoc for the shape):
  editing a Limited Action Set with its ability tiers and AMPs, switching the
  active set, choosing the stance, the item / macro shortcuts of the action
  bars, and AMP respecs with their price. Nothing here sends a packet or
  touches a process; `BezgelorWorld.Zone.SpecHooks` does that with the results.

  Every function takes a `ctx` describing the character at that moment:

      %{level: 15, class: 1, known: [spell4_base_id], alive?: true,
        in_combat?: false, now: ~U[...]}

  and returns `{:ok, new_state, changes}` or `{:error, reason}`, where
  `reason` is an atom `BezgelorWorld.Ability.Result` turns into the client's
  result code.

  ## What the client does itself

  The builder validates a request before sending it (`FUN_1407580e0`): the
  character is alive, not in combat and not under the "Update Action Set"
  gate, each slot open, each ability known, tiers and AMPs allowed. The server
  repeats those checks (a modified client, a stale view), with the same
  result codes.
  """

  alias BezgelorData.{Abilities, Amps, Store}
  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.AbilityPackets
  alias BezgelorWorld.Spell.Prerequisite

  @type ctx :: %{
          required(:level) => pos_integer(),
          required(:class) => non_neg_integer(),
          required(:known) => [non_neg_integer()],
          required(:alive?) => boolean(),
          required(:in_combat?) => boolean(),
          required(:now) => DateTime.t(),
          optional(:gadget_base) => (-> {:ok, non_neg_integer() | nil} | {:error, :storage_unavailable}),
          optional(:path_bases) => [non_neg_integer()],
          optional(:inactive_path_base?) => (non_neg_integer() -> boolean())
        }

  @las_slots Abilities.las_slots()
  @action_slots Abilities.action_slots()
  @gadget_slot 8
  @path_slot 9

  # GameCommandType (NexusForever) minus the unused values 7, 0x16, 0x18, 0x19.
  @game_commands Enum.to_list(0..0x23) -- [0x07, 0x16, 0x18, 0x19]

  @shortcut_none 0
  @shortcut_bag_item 1
  @shortcut_macro 2
  @shortcut_game_command 3

  # -- reading ------------------------------------------------------------------------

  @doc "A set of the state (an empty one when unsaved)."
  @spec set(ActionSets.state(), non_neg_integer()) :: ActionSets.set()
  def set(state, spec), do: Map.get(state.sets, spec) || ActionSets.empty_set()

  @doc "The active set."
  @spec active_set(ActionSets.state()) :: ActionSets.set()
  def active_set(state), do: set(state, state.active)

  @doc "The tier the active set holds an ability at (1 when it isn't tiered up or placed)."
  @spec tier(ActionSets.state(), non_neg_integer()) :: pos_integer()
  def tier(state, spell4_base_id), do: Map.get(active_set(state).tiers, spell4_base_id, 1)

  @doc "The abilities on the active set's slots."
  @spec action_set(ActionSets.state()) :: [non_neg_integer()]
  def action_set(state), do: Map.values(active_set(state).slots)

  @doc "The AMPs of the active set."
  @spec amps(ActionSets.state()) :: [non_neg_integer()]
  def amps(state), do: active_set(state).amps

  @doc "Ability tier points left in a set."
  @spec available_tier_points(ActionSets.state(), non_neg_integer(), pos_integer()) :: integer()
  def available_tier_points(state, spec, level),
    do: Abilities.available_tier_points(level, state.bonus_tier_points, set(state, spec).tiers)

  @doc "AMP power left in a set."
  @spec available_power(ActionSets.state(), non_neg_integer(), pos_integer()) :: integer()
  def available_power(state, spec, level),
    do: Abilities.amp_power(level, state.bonus_power) - Amps.power_used(set(state, spec).amps)

  @doc "The action sets open to the character (granted ones and the ones its level opens)."
  @spec unlocked_specs(ActionSets.state(), pos_integer()) :: [non_neg_integer()]
  def unlocked_specs(state, level),
    do: for(spec <- 0..(Abilities.max_specs() - 1), Abilities.spec_unlocked?(spec, level, state.unlocked_specs), do: spec)

  # -- editing a set (ClientRequestActionSetChanges) ---------------------------------------

  @typedoc "What a ClientRequestActionSetChanges asks for."
  @type request :: %{
          spec: non_neg_integer(),
          actions: [non_neg_integer()],
          tiers: [{non_neg_integer(), pos_integer()}],
          amps: [non_neg_integer()]
        }

  @doc """
  Apply a ClientRequestActionSetChanges (NexusForever
  `ClientRequestActionSetChangesHandler`, which checks none of this).

    * `actions` name the Spell4Base for slot 0, 1, ... (0 empties a slot); each
      must be known with this set's proposed AMPs, in an open slot, and on the set once.
    * `tiers` are the `{base, tier}` the player picked; the ability must be on
      the set, the tier exist and have its level (Spell4TierRequirements), and
      the points spent (the tier costs of every placed ability) fit the
      character's tier points. Abilities taken off the set lose their tier. The
      one tier allowed for an ability not on the new set is 1, the reset that
      comes with its removal: the client's builder resets a tiered ability to
      tier 1 as it takes it off the bar (a slot's remove button, a drag off the
      bar, Clear All), and sends that pending change with the save.
    * `amps` are the AMPs to add to the set's (see `BezgelorData.Amps.validate/2`).

  `changes` is `%{tiers: [{base, old, new}], amps_added: [id], placed: [base], removed: [base]}`.
  """
  @spec apply_request(ActionSets.state(), ctx(), request()) ::
          {:ok, ActionSets.state(), map()} | {:error, atom()}
  def apply_request(state, ctx, %{spec: spec} = request) do
    set = set(state, spec)

    with :ok <- editable(ctx),
         :ok <- usable_spec(state, ctx, spec),
         {:ok, amps} <- add_amps(set.amps, request.amps, state, ctx),
         known = known_for_amps(ctx, amps(state), amps),
         {:ok, slots} <- slots(request.actions, ctx, known),
         {:ok, tiers} <- tiers(set, slots, request.tiers, state, ctx) do
      new_set = %{set | slots: slots, tiers: tiers, amps: amps}

      changes = %{
        # (A tier the set still held for a path ability goes without a word: its tier has not changed.)
        tiers:
          Enum.reject(tier_changes(set.tiers, tiers), fn {base, _, _} -> path_base?(ctx, base) end),
        amps_added: amps -- set.amps,
        placed: Map.values(slots) -- Map.values(set.slots),
        removed: Map.values(set.slots) -- Map.values(slots)
      }

      {:ok, put_in(state.sets[spec], new_set), changes}
    end
  end

  defp editable(%{alive?: false}), do: {:error, :player_is_dead}
  defp editable(%{in_combat?: true}), do: {:error, :in_combat}
  defp editable(_ctx), do: :ok

  defp usable_spec(state, ctx, spec) do
    cond do
      spec not in 0..(Abilities.max_specs() - 1) -> {:error, :invalid_action_set_table}
      not Abilities.spec_unlocked?(spec, ctx.level, state.unlocked_specs) -> {:error, :slot_unlock_prereq_false}
      true -> :ok
    end
  end

  # Keep the live book's non-AMP grants (including Path abilities). Only the AMP
  # grants differ between the active set and the set being edited.
  defp known_for_amps(%{known: known}, amps, amps), do: known

  defp known_for_amps(%{known: known, class: class, level: level}, active, proposed) do
    character = %{class: class, level: level}
    ungated = known -- AbilityPackets.amp_granted(character, active)
    ungated ++ AbilityPackets.amp_granted(character, proposed)
  end

  defp slots(actions, ctx, known) do
    if length(actions) > @las_slots and Enum.any?(Enum.drop(actions, @las_slots), &(&1 != 0)) do
      {:error, :invalid_action_set_size}
    else
      actions
      |> Enum.take(@las_slots)
      |> Enum.with_index()
      |> Enum.reduce_while({:ok, %{}}, fn
        {0, _slot}, acc ->
          {:cont, acc}

        {base, slot}, {:ok, slots} ->
          with true <- Abilities.slot_unlocked?(slot, ctx.level),
               :ok <- slot_spell(slot, base, ctx, known),
               true <- base not in Map.values(slots) || {:error, :duplicate_spell} do
            {:cont, {:ok, Map.put(slots, slot, base)}}
          else
            :omit -> {:cont, {:ok, slots}}
            false -> {:halt, {:error, :slot_unlock_prereq_false}}
            {:error, _} = error -> {:halt, error}
          end
      end)
    end
  end

  # Gadget clicks use the equipped item's activation spell, not the learned book. The stock editor copies the
  # slot from the bar when it opens, so what it sends there is the gadget worn then: one taken off or changed
  # since is left out, whatever it was. Only an ability of the character's own has no place there.
  defp slot_spell(@gadget_slot, base, ctx, known) do
    lookup = Map.get(ctx, :gadget_base, fn -> {:ok, nil} end)

    with {:ok, equipped} <- lookup.() do
      cond do
        base == equipped ->
          :ok

        base in known or base in Map.get(ctx, :path_bases, []) ->
          {:error, :bad_spell_in_action_set}

        true ->
          :omit
      end
    end
  end

  defp slot_spell(@path_slot, base, ctx, known) do
    path_bases = Map.get(ctx, :path_bases, [])
    inactive_base? = Map.get(ctx, :inactive_path_base?, fn _base -> false end)

    cond do
      base in path_bases and base in known -> :ok
      # The stock builder repeats the old selection when the new Path has no abilities.
      path_bases == [] and base not in known and inactive_base?.(base) -> :omit
      true -> {:error, :bad_spell_in_action_set}
    end
  end

  defp slot_spell(_slot, base, ctx, known) do
    cond do
      base not in known -> {:error, :unknown_spell_id}
      base in Map.get(ctx, :path_bases, []) -> {:error, :bad_spell_in_action_set}
      true -> :ok
    end
  end

  # A path ability's tier comes from the path level, not from the set or its tier points: a set keeps none, and
  # the ones the client names, for the active path's or (after a path change) another's, are passed over.
  defp path_base?(ctx, base) do
    inactive_base? = Map.get(ctx, :inactive_path_base?, fn _base -> false end)
    base in Map.get(ctx, :path_bases, []) or inactive_base?.(base)
  end

  defp tiers(set, slots, requested, state, ctx) do
    placed = Map.values(slots)
    kept = Map.filter(set.tiers, fn {base, _} -> base in placed and not path_base?(ctx, base) end)

    result =
      Enum.reduce_while(requested, {:ok, kept}, fn {base, tier}, {:ok, tiers} ->
        cond do
          path_base?(ctx, base) ->
            {:cont, {:ok, tiers}}

          base not in placed and tier == 1 ->
            {:cont, {:ok, tiers}}

          base not in placed ->
            {:halt, {:error, :bad_spell_in_action_set}}

          tier < 1 or tier > Abilities.max_tier(base) ->
            {:halt, {:error, :bad_spell_in_action_set}}

          Abilities.tier_level(tier) > ctx.level ->
            {:halt, {:error, :spell_action_set_prereq_false}}

          tier == 1 ->
            {:cont, {:ok, Map.delete(tiers, base)}}

          true ->
            {:cont, {:ok, Map.put(tiers, base, tier)}}
        end
      end)

    with {:ok, tiers} <- result do
      if Abilities.spent_tier_points(tiers) > Abilities.tier_points(ctx.level) + state.bonus_tier_points,
        do: {:error, :spell_action_set_prereq_false},
        else: {:ok, tiers}
    end
  end

  defp tier_changes(old, new) do
    for base <- Enum.uniq(Map.keys(old) ++ Map.keys(new)),
        Map.get(old, base, 1) != Map.get(new, base, 1),
        do: {base, Map.get(old, base, 1), Map.get(new, base, 1)}
  end

  defp add_amps(existing, requested, state, ctx) do
    amps = Enum.uniq(existing ++ requested)

    case validate_amps(amps, state, ctx) do
      :ok -> {:ok, amps}
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_amps(amps, state, ctx) do
    case Amps.validate(amps, %{
           class: ctx.class,
           level: ctx.level,
           bonus_power: state.bonus_power,
           unlocked: state.unlocked_amps
         }) do
      :ok -> :ok
      {:error, reason, _id} -> {:error, reason}
    end
  end

  # -- AMPs: commit and respec -------------------------------------------------------------

  @doc """
  ClientCommitAmpSpec: the active set's AMPs become `ids`. AMPs that are no
  longer in the list are respecced out, for the price of their power at the
  level's respec factor (designed: the client prices Full / Section / Single
  respecs itself, this is the Full price for just the power removed).

  `changes` is `%{added: [id], removed: [id], price: copper}`.
  """
  @spec commit_amps(ActionSets.state(), ctx(), [non_neg_integer()]) ::
          {:ok, ActionSets.state(), map()} | {:error, atom()}
  def commit_amps(state, ctx, ids) do
    spec = state.active
    set = set(state, spec)
    ids = Enum.uniq(ids)

    with :ok <- editable(ctx),
         :ok <- validate_amps(ids, state, ctx) do
      removed = set.amps -- ids

      changes = %{
        added: ids -- set.amps,
        removed: removed,
        price: Abilities.respec_price(:power, ctx.level, Amps.power_used(removed))
      }

      {:ok, put_in(state.sets[spec], %{set | amps: ids}), changes}
    end
  end

  @doc """
  ClientRespecAmps: take AMPs out of a set. `type` is `:full`, `{:section,
  category}` or `{:single, amp_id}`. The price is the client's own
  (`BezgelorData.Abilities.respec_price/3`); the caller charges it.

  `changes` is `%{removed: [id], price: copper}`.
  """
  @spec respec_amps(ActionSets.state(), ctx(), non_neg_integer(), :full | {:section, pos_integer()} | {:single, non_neg_integer()}) ::
          {:ok, ActionSets.state(), map()} | {:error, atom()}
  def respec_amps(state, ctx, spec, type) do
    set = set(state, spec)

    with :ok <- editable(ctx),
         :ok <- usable_spec(state, ctx, spec),
         {:ok, removed, remaining} <-
           Amps.respec(set.amps, type, %{
             class: ctx.class,
             level: ctx.level,
             bonus_power: state.bonus_power,
             unlocked: state.unlocked_amps
           }) do
      power = Amps.power_used(removed)
      kind = if match?({:single, _}, type), do: :single, else: :power

      changes = %{removed: removed, price: Abilities.respec_price(kind, ctx.level, power)}
      {:ok, put_in(state.sets[spec], %{set | amps: remaining}), changes}
    end
  end

  # -- switching the active set -------------------------------------------------------------

  @doc """
  ClientSetSpec: make `index` the active set. Errors are `{:error, spec_error,
  reason}` where `spec_error` is the `SpecError` the client is told (NexusForever
  checks the index and NoChange only) and `reason` what refused it.

  Refused: an index of 4 or more (`:invalid_index`), the active one
  (`:no_change`), a locked one (`:index_locked`), a dead character
  (`:invalid_player`) and combat (`:in_combat`). There is no cooldown between
  switches: the client's SpecError has no value for one, and the builder's arrows
  switch the set on each click (#2184).
  """
  @spec switch_spec(ActionSets.state(), ctx(), integer()) ::
          {:ok, ActionSets.state(), map()} | {:error, atom(), atom()}
  def switch_spec(state, ctx, index) do
    cond do
      index not in 0..(Abilities.max_specs() - 1) ->
        {:error, :invalid_index, :invalid_index}

      index == state.active ->
        {:error, :no_change, :no_change}

      not Abilities.spec_unlocked?(index, ctx.level, state.unlocked_specs) ->
        {:error, :index_locked, :index_locked}

      not ctx.alive? ->
        {:error, :invalid_player, :dead}

      ctx.in_combat? ->
        {:error, :in_combat, :in_combat}

      true ->
        changes = %{from: state.active, to: index}
        {:ok, %{state | active: index, last_switch_at: ctx.now}, changes}
    end
  end

  # -- stance -------------------------------------------------------------------------------------

  @doc """
  The stances (innate abilities) a class has and the character can use:
  `[index]`. A class's stances are its Class table innate active spells
  (`spell4IdInnateAbilityActive00..02`); a stance past the first needs its
  `prerequisiteIdInnateAbility0N` met (a level).
  """
  @spec stances(non_neg_integer(), pos_integer()) :: [non_neg_integer()]
  defdelegate stances(class, level), to: Prerequisite

  @doc "The selected stance if still usable at this level, otherwise the first stance."
  @spec effective_stance(non_neg_integer(), non_neg_integer(), pos_integer()) :: non_neg_integer()
  def effective_stance(class, index, level) do
    if index in stances(class, level), do: index, else: 0
  end

  @doc "How many stances the class defines (the indexes the client may send)."
  @spec stance_count(non_neg_integer()) :: non_neg_integer()
  def stance_count(class) do
    case Store.get_class(class) do
      {:ok, row} ->
        Enum.count(0..2, fn i ->
          Map.get(row, :"spell4IdInnateAbilityActive0#{i}", 0) > 0 or
            Map.get(row, :"spell4IdInnateAbilityPassive0#{i}", 0) > 0
        end)

      :error ->
        0
    end
  end

  @doc """
  ClientSetStance: choose stance `index`. Refused for an index the class has no
  stance at (`:invalid_stance`), one the character's level doesn't open
  (`:stance_locked`), or the current one (`:no_change`, the client is told the
  current index again either way). `changes` is `%{from: i, to: j}`.
  """
  @spec set_stance(ActionSets.state(), ctx(), integer()) ::
          {:ok, ActionSets.state(), map()} | {:error, atom()}
  def set_stance(state, ctx, index) do
    cond do
      index < 0 or index >= stance_count(ctx.class) -> {:error, :invalid_stance}
      index == state.innate -> {:error, :no_change}
      index not in stances(ctx.class, ctx.level) -> {:error, :stance_locked}
      not ctx.alive? -> {:error, :player_is_dead}
      true -> {:ok, %{state | innate: index}, %{from: state.innate, to: index}}
    end
  end

  # -- action bar shortcuts (ClientNonSpellActionSetChanges) -------------------------------------

  @doc """
  Put an item, macro or game command on an action bar slot (12 to 47) of an
  unlocked set, or take it off (shortcut type 0 or an object id of 0).

  NexusForever checks that an item shortcut names a real item, lets macros
  and game commands through, refuses spellbook shortcuts (those travel in
  ClientRequestActionSetChanges) and throws on anything else. Here: items
  must exist (Item2), game commands must be a `GameCommandType` the client
  has, macros pass (the client keeps their text), and anything else is
  refused with a reason instead of throwing.
  """
  @spec set_shortcut(
          ActionSets.state(),
          ctx(),
          non_neg_integer(),
          integer(),
          integer(),
          non_neg_integer()
        ) ::
          {:ok, ActionSets.state(), map()} | {:error, atom()}
  def set_shortcut(state, ctx, spec, slot, type, object_id) do
    with :ok <- usable_spec(state, ctx, spec) do
      set = set(state, spec)

      cond do
        slot < @las_slots or slot >= @action_slots -> {:error, :invalid_slot}
        type == @shortcut_none or object_id == 0 -> remove_shortcut(state, spec, set, slot)
        true -> add_shortcut(state, spec, set, slot, type, object_id)
      end
    end
  end

  defp remove_shortcut(state, spec, set, slot) do
    {:ok, put_in(state.sets[spec], %{set | shortcuts: Map.delete(set.shortcuts, slot)}), %{removed: slot}}
  end

  defp add_shortcut(state, spec, set, slot, type, object_id) do
    valid? =
      case type do
        @shortcut_bag_item -> match?({:ok, _}, Store.get(:items, object_id))
        @shortcut_macro -> true
        @shortcut_game_command -> object_id in @game_commands
        _ -> false
      end

    if valid?,
      do:
        {:ok, put_in(state.sets[spec], %{set | shortcuts: Map.put(set.shortcuts, slot, {type, object_id})}),
         %{slot: slot, type: type, object_id: object_id}},
      else: {:error, :invalid_shortcut}
  end

  # -- grants (spell effects, the portal) ------------------------------------------------------------

  @doc "Unlock an action set (an UnlockActionBar effect). `{:ok, state}` or `:unchanged`."
  @spec unlock_spec(ActionSets.state(), non_neg_integer()) :: {:ok, ActionSets.state()} | :unchanged
  def unlock_spec(state, spec) do
    if spec in 0..(Abilities.max_specs() - 1) and spec not in state.unlocked_specs,
      do: {:ok, %{state | unlocked_specs: Enum.sort([spec | state.unlocked_specs])}},
      else: :unchanged
  end

  @doc "Unlock an inlaid AMP (an UnlockInlaidAugment effect)."
  @spec unlock_amp(ActionSets.state(), non_neg_integer()) :: {:ok, ActionSets.state()} | :unchanged
  def unlock_amp(state, amp_id) do
    if match?({:ok, _}, Amps.get(amp_id)) and amp_id not in state.unlocked_amps,
      do: {:ok, %{state | unlocked_amps: state.unlocked_amps ++ [amp_id]}},
      else: :unchanged
  end

  @doc "Add ability tier points on top of the level's (a GiveAbilityPointsToPlayer effect)."
  @spec grant_tier_points(ActionSets.state(), pos_integer()) :: ActionSets.state()
  def grant_tier_points(state, points) when points > 0,
    do: %{state | bonus_tier_points: state.bonus_tier_points + points}

  @doc "Add AMP power on top of the level's (a GiveAugmentPowerToPlayer effect)."
  @spec grant_amp_power(ActionSets.state(), pos_integer()) :: ActionSets.state()
  def grant_amp_power(state, power) when power > 0,
    do: %{state | bonus_power: state.bonus_power + power}

  @doc """
  Reset a character's ability progression the way the portal does: `:amps`
  empties every set's AMPs, `:tiers` every set's tiers, `:sets` empties the
  sets whole (the default returns for set 0).
  """
  @spec reset(ActionSets.state(), :amps | :tiers | :sets) :: ActionSets.state()
  def reset(state, :amps),
    do: update_sets(state, fn set -> %{set | amps: []} end)

  def reset(state, :tiers),
    do: update_sets(state, fn set -> %{set | tiers: %{}} end)

  def reset(state, :sets), do: %{state | sets: %{}}

  defp update_sets(state, fun),
    do: %{state | sets: Map.new(state.sets, fn {spec, set} -> {spec, fun.(set)} end)}
end
