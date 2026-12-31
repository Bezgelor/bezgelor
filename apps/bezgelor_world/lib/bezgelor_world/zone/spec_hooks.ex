defmodule BezgelorWorld.Zone.SpecHooks do
  @moduledoc """
  A player's action sets, ability tiers, AMPs and stance inside the zone
  instance that owns the player. The pure rules are
  `BezgelorWorld.Ability.Loadout`; this module is the glue: it builds the rule
  context from the zone's state, applies a result (the player's state, the
  packets, the auras, the save), and logs (`[Ability]`) and emits telemetry
  (`[:bezgelor, :ability, ...]`).

  The zone calls one function per event: `load/1` and `entered/2` when a player
  enters, `request/3` for the client's messages, `leveled_up/3`, `grant/3` for
  spell effects, `admin/3` for the portal, and `with_tier/2` when it casts.
  The player's state is `info.spec` (a `BezgelorDb.ActionSets` state); the
  zone's spell checks read `info.spells.action_set` and `info.spells.amps`,
  which `put_spec/4` keeps in step.

  ## Auras

  What a character's sets give it while it plays is a set of spells that must
  be on it: the augment spell of each AMP of the active set
  (`EldanAugmentation.spell4IdAugment`) and the passive of the chosen stance
  (`Class.spell4IdInnateAbilityPassive0N`), and for supported classes the class's
  "On Start" passive (`class_start_passive?/1`). A change is reconciled by removing
  the spells that left the set and casting the ones that joined it (as the
  player, not user initiated) through a `{:spec_auras, ...}` message to the
  zone, which runs them with its own aura and caster code. The same message takes off
  the passives a press put on that the new loadout does not give (`DesignedLinks.tier_passives/2`),
  and the lasting buffs the AMPs that left had cast (`amp_buffs_ended/3`). A spell that stays in the set
  but was held off by one that left (a lower rank of the same series, `Spell.Auras.stack_winners/2`) is cast too.
  """

  alias BezgelorCore.Entity
  alias BezgelorData.{Abilities, Amps, PrimalMatrix, Store}
  alias BezgelorData.Paths, as: PathData
  alias BezgelorProtocol.{AbilityPackets, Connection}

  alias BezgelorProtocol.Packets.World.{
    ClientCommitAmpSpec,
    ClientNonSpellActionSetChanges,
    ClientPrimalMatrixSave,
    ClientRequestActionSetChanges,
    ClientRespecAmps,
    ServerAmpPowerUpdate,
    ServerAmpRespecResult,
    ServerGenericError,
    ServerSpecChanged,
    ServerStanceChanged,
    ServerUnlockedAmps
  }

  alias BezgelorWorld.Ability.{Loadout, Matrix, Persistence, Result, Wallet}
  alias BezgelorWorld.ItemUse
  alias BezgelorWorld.Spell.{AmpBuffs, Auras, DesignedLinks}
  alias BezgelorWorld.Zone.{Pets, PlayerPaths, PlayerResources}

  require Logger

  @respec_types %{0 => :full, 1 => :section, 2 => :single}
  # Caster-cast prerequisites for the repeatable item spells in build 16042:
  # Spell4 67476 uses Prerequisite 28557, and Spell4 67478 uses Prerequisite 28559.
  @max_item_bonus_amp_power 10
  @max_item_bonus_tier_points 7

  # -- entering ---------------------------------------------------------------------------------

  @doc """
  A player's state on entering the zone and the spell-check data derived from
  it: `{spec, %{action_set: [spell4_base_id], amps: [spell4_id], amp_ids: [amp_id],
  unlocked_amp_ids: [amp_id]}}`.
  After a storage read fails, the display build is marked read-only.
  """
  @spec enter(map()) :: {BezgelorDb.ActionSets.state(), map()}
  def enter(character) do
    case Persistence.fetch(character) do
      {:ok, spec} ->
        {spec, spec_spells(spec)}

      {:error, :storage_unavailable} ->
        spec = AbilityPackets.with_defaults(BezgelorDb.ActionSets.new_state(), character)
        {spec, Map.put(spec_spells(spec), :spec_available?, false)}
    end
  end

  defp spec_spells(spec) do
    amps = Loadout.amps(spec)
    %{
      action_set: Loadout.action_set(spec),
      amps: amp_spells(amps),
      amp_ids: amps,
      unlocked_amp_ids: spec.unlocked_amps
    }
  end

  @doc """
  The spell4 ids that should be lasting on a player of this state: the class's
  supported "On Start" passive (`class_start_passive?/1`), the active set's AMP
  augment spells and the chosen stance's passive.
  """
  @spec aura_spells(map(), BezgelorDb.ActionSets.state(), pos_integer()) :: [non_neg_integer()]
  def aura_spells(character, spec, level) do
    # An AMP that grants an ability (the AMP-gated SpellLevel rows) names that ability's own
    # Spell4 as its augment spell in 5 of the 18 cases: the ability is cast by the player, it
    # is not a lasting spell the AMP puts on them, even below its ability-book level gate.
    actives = amp_ability_spells(Map.get(character, :class))
    amps = Enum.reject(amp_spells(Loadout.amps(spec)), &(&1 in actives))
    Enum.uniq(class_start(Map.get(character, :class)) ++ amps ++ stance_passives(character, spec, level))
  end

  # A class's "On Start" spell (Spell4 "<Class> - On Start", Spell4Base spellClass 40), a lasting
  # passive the character carries from its entry into the world: it holds the class's procs. The
  # Warrior's 46707 gives Breaching Strikes' Fluff 54378 on a critical hit (trigger 145), which
  # the ability's cast prerequisite (22726) asks for, and Shield Burst's Tier 8 marker 54379 on
  # casting Bolstering Strike or Emergency Reserves (trigger 10, row 128641). The Engineer's 58450
  # and the Medic's 52081 supply their Multi-Hit rows (trigger 251; the Medic's lights Atomize), each
  # conditioned on the ability being on the action set. The Medic's Multi-Heal row (253) likewise readies slotted
  # Dual Shock. Incoming Glance readies slotted Atomic Spear and Feedback
  # through the Warrior and Engineer passives (trigger 249). Medic row 212574 refunds an
  # Actuator for Tier 8 Gamma Rays hits. Its group 622 contains only that rank and its lines.
  # Other Engineer and Medic proc rows stay disabled (Spell.Procs).
  # The Spellslinger's 69704 is cast for its crit row (175756): it gives Flame
  # Burst's Crit Fluff 69706 on a group-333 critical while Flame Burst is on the action set, which the
  # ability's cast prerequisite (29143) asks for (reports 1354, 1469, 1588, 1635); its rows on
  # trigger 214 do not fire (`Spell.Procs`). Stalker's row 179699 resets slotted Decimate on a
  # deflect, once every three seconds. The Esper's 75261 is cast for its row 205153 (trigger 87):
  # "Pyrokinetic Flame is now instant" (78231) at 3 Psi Points while the ability is on the action
  # set, and its row 194025 (trigger 206): Tier 8 Incapacitate's Blind (57712) on a foe whose cast it
  # interrupts (GitHub #2911). Its rows on trigger 11 do not fire (`Spell.Procs`).
  # Designed values: "Class On Start passives".
  @class_start %{1 => 46_707, 2 => 58_450, 3 => 75_261, 4 => 52_081, 5 => 70_634, 7 => 69_704}

  defp class_start(class) do
    case Map.get(@class_start, class) do
      nil -> []
      spell -> [spell]
    end
  end

  @doc """
  Is `spell4_id` a class "On Start" passive this server casts? (Like every proc, its procs
  are never used up: `Spell.Procs`.)
  """
  @spec class_start_passive?(non_neg_integer()) :: boolean()
  def class_start_passive?(spell4_id), do: spell4_id in Map.values(@class_start)

  defp amp_ability_spells(class) when is_integer(class) do
    for entry <- Store.get_class_spell_levels(class),
        entry.prerequisiteId != 0,
        {:ok, %{prerequisiteTypeId0: 227}} <- [Store.get_prerequisite(entry.prerequisiteId)],
        do: entry.spell4Id
  end

  defp amp_ability_spells(_class), do: []

  @doc """
  What ends on the player `guid` with the spells `removed` that just came off it: the lasting buffs its
  AMPs among them had cast (`Spell.AmpBuffs.ended/3`), but for those the player's loadout as it is now,
  or another of its own auras, casts as well. Stances and abilities among `removed` end nothing more.
  """
  @spec amp_buffs_ended(map(), non_neg_integer(), [non_neg_integer()]) :: %{buffs: [pos_integer()], casts: [pos_integer()]}
  def amp_buffs_ended(state, guid, removed) do
    with [_ | _] <- removed,
         %{spec: %{} = spec, character: character} = info <- state.player_info[guid],
         class when is_integer(class) <- Map.get(character, :class),
         augments = Enum.map(Amps.catalog(class), & &1.spell4IdAugment) -- amp_ability_spells(class),
         [_ | _] = gone <- Enum.filter(removed, &(&1 in augments)) do
      own = for {_id, aura} <- Map.get(info, :auras) || %{}, aura.caster_guid == guid, uniq: true, do: aura.spell4_id
      loadout = aura_spells(character, spec, info_level(state, guid))
      AmpBuffs.ended(gone, loadout, own)
    else
      _ -> %{buffs: [], casts: []}
    end
  end

  @doc "The augment spells of a list of AMPs (spell4 ids; AMPs with none are skipped)."
  @spec amp_spells([non_neg_integer()]) :: [non_neg_integer()]
  def amp_spells(amps) do
    for id <- amps, {:ok, amp} <- [Amps.get(id)], amp.spell4IdAugment > 0, do: amp.spell4IdAugment
  end

  defp stance_passives(character, spec, level) do
    class = Map.get(character, :class)
    index = Loadout.effective_stance(class, spec.innate, level)

    with {:ok, row} <- Store.get_class(class),
         passive when is_integer(passive) and passive > 0 <- Map.get(row, :"spell4IdInnateAbilityPassive0#{index}", 0) do
      [passive]
    else
      _ -> []
    end
  end

  @doc "A player just entered: its lasting spells go on."
  @spec entered(map(), non_neg_integer(), {reference(), map()}) :: map()
  def entered(state, guid, entry) do
    with %{spec: spec, character: character} <- state.player_info[guid],
         %Entity{} = entity <- state.entities[guid] do
      spells = aura_spells(character, spec, entity.level || 1)
      if spells != [], do: send(self(), {:spec_auras, guid, [], spells, entry})
      state
    else
      _ -> state
    end
  end

  # -- casting ----------------------------------------------------------------------------------

  @doc "The request with the tier its caster holds the ability at (the active set's)."
  @spec with_tier(map(), map()) :: map()
  def with_tier(%{spell4_base_id: base} = request, %{spec: spec}) do
    if Map.get(request, :tier, 1) == 1, do: Map.put(request, :tier, Loadout.tier(spec, base)), else: request
  end

  def with_tier(request, _info), do: request

  # -- the client's messages ----------------------------------------------------------------------

  @doc """
  A Limited Action Set message from `guid`'s client:

    * `{:changes, %ClientRequestActionSetChanges{}}`
    * `{:set_spec, index}`
    * `{:set_stance, index}`
    * `{:respec, %ClientRespecAmps{}}`
    * `{:commit_amps, %ClientCommitAmpSpec{}}`
    * `{:shortcut, %ClientNonSpellActionSetChanges{}}`
    * `{:save_matrix, %ClientPrimalMatrixSave{}}`
  """
  @spec request(map(), non_neg_integer(), term()) :: map()
  def request(state, guid, request) do
    with %{spec: spec} = info <- state.player_info[guid],
         %Entity{} = entity <- state.entities[guid] do
      ctx = ctx(state, guid, info, entity)

      BezgelorWorld.LogPlayer.during([character_id: info.character.id], fn ->
        handle(state, guid, info, spec, ctx, request)
      end)
    else
      _ -> state
    end
  end

  defp ctx(state, guid, info, entity) do
    %{
      level: entity.level || 1,
      class: Map.get(info.character, :class),
      known: AbilityPackets.present(info.spells.abilities),
      matrix: PrimalMatrix.allocations(info.character),
      alive?: info.ghost == nil and (entity.health || 0) > 0,
      in_combat?: MapSet.member?(state.players_in_combat, guid),
      now: DateTime.utc_now()
    }
  end

  defp active_path_bases(%{path: %{active: path}} = info), do: path_bases(info, path)
  defp active_path_bases(_info), do: []

  defp inactive_path_base?(%{path: %{active: active, entries: entries}} = info, base) do
    Enum.any?(entries, fn
      {path, %{unlocked: true}} when path != active -> base in path_bases(info, path)
      _ -> false
    end)
  end

  defp inactive_path_base?(_info, _base), do: false

  defp path_bases(info, path) do
    path
    |> PathData.ability_spells(PlayerPaths.level(info, path))
    |> Enum.map(&AbilityPackets.spell4_base/1)
    |> Enum.reject(&is_nil/1)
  end

  # ClientRequestActionSetChanges
  defp handle(state, guid, info, spec, ctx, {:changes, %ClientRequestActionSetChanges{} = packet}) do
    ctx =
      Map.merge(ctx, %{
        gadget_base: fn -> AbilityPackets.equipped_gadget_base(info.character) end,
        path_bases: active_path_bases(info),
        inactive_path_base?: fn base -> inactive_path_base?(info, base) end
      })

    request = %{
      spec: packet.action_set_index,
      actions: packet.actions,
      tiers: packet.action_tiers,
      amps: packet.amps
    }

    case save_change(state, guid, info, Loadout.apply_request(spec, ctx, request)) do
      {:ok, new, changes} ->
        index = request.spec
        state = put_spec(state, guid, info, new)

        packets =
          [AbilityPackets.action_set_packet(new, index, ctx.level)] ++
            Enum.flat_map(changes.tiers, fn {base, _old, tier} ->
              AbilityPackets.tier_updates(base, tier, index)
            end) ++
            [AbilityPackets.ability_points_packet(new, ctx.level)] ++
            if(changes.amps_added == [], do: [], else: [AbilityPackets.amp_list_packet(new, index)])

        send_all(info, packets)
        send_charges(state, guid)

        Logger.info(
          "[Ability] #{name(info)} saved action set #{index}: #{map_size(Loadout.set(new, index).slots)} abilities, " <>
            "#{length(changes.tiers)} tier change(s), #{length(changes.amps_added)} AMP(s) added",
          character_id: info.character.id
        )

        telemetry(:changes, %{tiers: length(changes.tiers), amps: length(changes.amps_added)}, state)
        reconcile(state, guid, info, spec, new, ctx)

      {:error, reason} ->
        refuse(state, info, :changes, reason)

        send_all(info, [
          AbilityPackets.action_set_packet(spec, request.spec, ctx.level, Result.limited_action_set(reason)),
          AbilityPackets.amp_list_packet(spec, request.spec),
          AbilityPackets.ability_points_packet(spec, ctx.level)
        ])

        state
    end
  end

  # ClientSetSpec
  defp handle(state, guid, info, spec, ctx, {:set_spec, index}) do
    case save_change(state, guid, info, Loadout.switch_spec(spec, ctx, index)) do
      {:ok, new, %{from: from, to: to}} ->
        state = put_spec(state, guid, info, new)

        send_all(info, [
          %ServerSpecChanged{action_set_index: to, spec_error: Result.spec_error(:ok)},
          AbilityPackets.ability_points_packet(new, ctx.level)
        ])

        send_charges(state, guid)

        Logger.info("[Ability] #{name(info)} switched action set #{from} -> #{to}", character_id: info.character.id)
        stream(:ability_spec_switch, info, state, %{spec: to, from: from})
        reconcile(state, guid, info, spec, new, ctx)

      {:error, :storage_unavailable} ->
        refuse(state, info, :set_spec, :storage_unavailable)

        send_all(info, [
          %ServerSpecChanged{
            action_set_index: spec.active,
            spec_error: Result.spec_error(:invalid_player)
          }
        ])

        state

      {:error, error, reason} ->
        refuse(state, info, :set_spec, reason)
        send_all(info, [%ServerSpecChanged{action_set_index: spec.active, spec_error: Result.spec_error(error)}])
        state
    end
  end

  # ClientSetStance
  defp handle(state, guid, info, spec, ctx, {:set_stance, index}) do
    case save_change(state, guid, info, Loadout.set_stance(spec, ctx, index)) do
      {:ok, new, %{from: from, to: to}} ->
        state = put_spec(state, guid, info, new)
        send_all(info, [%ServerStanceChanged{innate_index: to}])
        Logger.info("[Ability] #{name(info)} changed stance #{from} -> #{to}", character_id: info.character.id)
        telemetry(:stance, %{}, state)
        reconcile(state, guid, info, spec, new, ctx)

      {:error, reason} ->
        # NexusForever answers whatever was asked; the client only moves when told a valid index.
        if reason != :no_change, do: refuse(state, info, :set_stance, reason)
        send_all(info, [%ServerStanceChanged{innate_index: spec.innate}])
        state
    end
  end

  # ClientRespecAmps
  defp handle(state, guid, info, spec, ctx, {:respec, %ClientRespecAmps{} = packet}) do
    type =
      case {Map.get(@respec_types, packet.respec_type), packet.value} do
        {:full, _} -> :full
        {:section, category} -> {:section, category}
        {:single, id} -> {:single, id}
        {nil, _} -> :invalid
      end

    with true <- type != :invalid or {:error, :invalid_respec_type},
         {:ok, new, changes} <- Loadout.respec_amps(spec, ctx, packet.spec_index, type),
         {:ok, new, wallet_packets} <- save_spec(state, guid, info, new, changes.price) do
      state = put_spec(state, guid, info, new, packet.spec_index)
      send_money(info, wallet_packets)

      send_all(info, [
        %ServerAmpRespecResult{results: [{packet.spec_index, Result.limited_action_set(:ok)}]},
        AbilityPackets.amp_list_packet(new, packet.spec_index)
      ])

      Logger.info(
        "[Ability] #{name(info)} respecced #{inspect(type)} in action set #{packet.spec_index}: " <>
          "#{length(changes.removed)} AMP(s) out for #{changes.price} credits",
        character_id: info.character.id
      )

      telemetry(:respec, %{removed: length(changes.removed), price: changes.price}, state)

      stream(:ability_committed, info, state, %{
        kind: :respec,
        spec: packet.spec_index,
        removed: length(changes.removed),
        price: changes.price
      })
      reconcile(state, guid, info, spec, new, ctx)
    else
      {:error, :insufficient} ->
        refuse(state, info, :respec, :insufficient_credits)
        send_all(info, [%ServerGenericError{error: ServerGenericError.vendor_not_enough_cash()}, AbilityPackets.amp_list_packet(spec, packet.spec_index)])
        state

      {:error, reason} ->
        refuse(state, info, :respec, reason)
        send_all(info, [AbilityPackets.amp_list_packet(spec, packet.spec_index)])
        state
    end
  end

  # QuestObjectiveType BeginMatrix: "Open the Primal Matrix and allocate essence to the starter node!"
  @begin_matrix 48

  # ClientPrimalMatrixSave. The answer is the whole board either way: on it the client's window drops its
  # pending purchases.
  defp handle(state, guid, info, spec, ctx, {:save_matrix, %ClientPrimalMatrixSave{additions: additions}}) do
    character = character_at(state, guid, info)

    case Matrix.buy(character, ctx, additions) do
      {:ok, allocations, cost, currency_packets} ->
        character = Map.put(character, :primal_matrix, allocations)
        new = AbilityPackets.with_matrix(spec, character)
        info = %{info | character: Map.put(info.character, :primal_matrix, allocations), spec: new}

        # The board first: the client reads the new abilities' locks from it.
        send_all(info, currency_packets ++ [AbilityPackets.matrix_packet(character), AbilityPackets.ability_points_packet(new, character.level)])
        if is_pid(info.connection), do: send(info.connection, {:primal_matrix_changed, allocations})

        state = put_in(state.player_info[guid], sync_amp_abilities(guid, info, character, []))

        # Health and ratings, as on an equipment change.
        GenServer.cast(self(), {:refresh_equipment, guid})
        GenServer.cast(self(), {:quest_objective, guid, @begin_matrix, 0, 1})

        Logger.info("[Ability] #{name(info)} bought Primal Matrix nodes #{inspect(additions)} for #{inspect(cost)}",
          character_id: info.character.id
        )

        telemetry(:matrix, %{nodes: length(additions)}, state)
        state

      {:error, reason} ->
        refuse(state, info, :save_matrix, reason)
        send_all(info, [AbilityPackets.matrix_packet(character)])
        state
    end
  end

  # ClientCommitAmpSpec
  defp handle(state, guid, info, spec, ctx, {:commit_amps, %ClientCommitAmpSpec{amps: amps}}) do
    with {:ok, new, changes} <- Loadout.commit_amps(spec, ctx, amps),
         {:ok, new, wallet_packets} <- save_spec(state, guid, info, new, changes.price) do
      state = put_spec(state, guid, info, new, new.active)
      send_money(info, wallet_packets)
      send_all(info, [AbilityPackets.amp_list_packet(new, new.active)])
      # An ability the AMPs just granted may be one with charges.
      send_charges(state, guid)

      Logger.info(
        "[Ability] #{name(info)} committed AMPs: +#{length(changes.added)} -#{length(changes.removed)} for #{changes.price} credits",
        character_id: info.character.id
      )

      telemetry(:commit, %{added: length(changes.added), removed: length(changes.removed), price: changes.price}, state)

      stream(:ability_committed, info, state, %{
        kind: :amps,
        spec: new.active,
        added: length(changes.added),
        removed: length(changes.removed),
        price: changes.price
      })
      reconcile(state, guid, info, spec, new, ctx)
    else
      {:error, :insufficient} ->
        refuse(state, info, :commit_amps, :insufficient_credits)
        send_all(info, [%ServerGenericError{error: ServerGenericError.vendor_not_enough_cash()}, AbilityPackets.amp_list_packet(spec, spec.active)])
        state

      {:error, reason} ->
        refuse(state, info, :commit_amps, reason)
        send_all(info, [AbilityPackets.amp_list_packet(spec, spec.active)])
        state
    end
  end

  # ClientNonSpellActionSetChanges
  defp handle(
         state,
         guid,
         info,
         spec,
         ctx,
         {:shortcut, %ClientNonSpellActionSetChanges{} = packet}
       ) do
    result =
      Loadout.set_shortcut(
        spec,
        ctx,
        packet.spec_index,
        packet.action_bar_index,
        packet.shortcut_type,
        packet.object_id
      )

    case save_change(state, guid, info, result) do
      {:ok, new, _changes} ->
        Logger.debug(
          "[Ability] #{name(info)} action bar slot #{packet.action_bar_index} of set #{packet.spec_index}: " <>
            "type #{packet.shortcut_type} object #{packet.object_id}",
          character_id: info.character.id
        )

        put_spec(state, guid, info, new)

      {:error, reason} ->
        refuse(state, info, :shortcut, reason)
        send_all(info, [AbilityPackets.action_set_packet(spec, min(packet.spec_index, 3), info_level(state, guid))])
        state
    end
  end

  defp handle(state, _guid, _info, _spec, _ctx, other) do
    Logger.warning("[Ability] unknown request #{inspect(other)}")
    state
  end

  # -- levels, grants, the portal ---------------------------------------------------------------------

  @doc """
  A player reached a new level: its tier points (the total grows from level
  10), AMP power (the client recomputes it on ServerAmpPowerUpdate) and the
  action set that opens at this level are told to the client.
  """
  @spec leveled_up(map(), non_neg_integer(), pos_integer()) :: map()
  def leveled_up(state, guid, old_level) do
    with %{spec: spec} = info <- state.player_info[guid],
         %Entity{level: level} <- state.entities[guid],
         true <- is_integer(level) and level > old_level do
      opened =
        for index <- 1..(Abilities.max_specs() - 1),
            Abilities.spec_unlocked?(index, level, spec.unlocked_specs),
            not Abilities.spec_unlocked?(index, old_level, spec.unlocked_specs),
            do: AbilityPackets.action_set_packet(spec, index, level)

      send_all(
        info,
        [AbilityPackets.ability_points_packet(spec, level), %ServerAmpPowerUpdate{bonus_power: spec.bonus_power}] ++ opened
      )

      # A level can open a stance or change nothing; the stance passive follows the level.
      reconcile(state, guid, info, spec, spec, %{level: old_level}, level)
    else
      _ -> state
    end
  end

  @doc """
  A spell effect gave the player something: `{:unlock_spec, index}` (an
  UnlockActionBar effect), `{:unlock_amp, id}` (UnlockInlaidAugment),
  `{:tier_points, n}` (GiveAbilityPointsToPlayer) or `{:amp_power, n}`
  (GiveAugmentPowerToPlayer).
  """
  @spec grant(map(), non_neg_integer(), term()) :: map()
  def grant(state, guid, grant) do
    with %{spec: spec} = info <- state.player_info[guid],
         %Entity{} = entity <- state.entities[guid] do
      level = entity.level || 1
      do_grant(state, guid, info, spec, level, grant)
    else
      _ -> state
    end
  catch
    # Spell effects have no reply. Keep the original state if storage rejected
    # the grant, before any of the existing success messages are sent.
    :throw, {__MODULE__, :grant_not_saved, ^guid} -> state
  end

  @doc "Check the repeatable point items' cast prerequisite before starting a cooldown."
  @spec item_point_cap_met?(map() | nil, non_neg_integer() | nil) :: boolean()
  def item_point_cap_met?(spec, 67_476),
    do: match?({:ok, _}, item_grant(spec, nil, {:amp_power, 1}))

  def item_point_cap_met?(spec, 67_478),
    do: match?({:ok, _}, item_grant(spec, nil, {:tier_points, 1}))

  def item_point_cap_met?(_spec, _spell4_id), do: true

  @doc "Apply a progression item only if both the item use and the build change are saved."
  @spec grant_from_item(map(), non_neg_integer(), map(), term()) ::
          {:ok, map()} | {:error, term()}
  def grant_from_item(state, guid, %{character_id: character_id} = use, grant) do
    with %{character: %{id: ^character_id}, spec: spec} = info <- state.player_info[guid],
         %Entity{} = entity <- state.entities[guid],
         true <- Map.get(info.spells, :spec_available?, true),
         level = entity.level || 1,
         {:ok, new} <- item_grant(spec, level, grant),
         {:ok, receipt} <- Persistence.edit_with_item(character_id, spec, new, use) do
      state = put_spec(state, guid, info, new)
      ItemUse.publish(use, info.connection, receipt)
      {:ok, publish_grant(state, info, new, level, grant)}
    else
      {:error, _} = error -> error
      false -> {:error, :storage_unavailable}
      _ -> {:error, :grant_unavailable}
    end
  end

  defp item_grant(spec, level, {:unlock_spec, index}) do
    with false <- Abilities.spec_unlocked?(index, level, spec.unlocked_specs),
         {:ok, _} = result <- Loadout.unlock_spec(spec, index) do
      result
    else
      _ -> {:error, :grant_unavailable}
    end
  end

  defp item_grant(spec, _level, {:unlock_amp, id}) do
    case Loadout.unlock_amp(spec, id) do
      :unchanged -> {:error, :grant_unavailable}
      result -> result
    end
  end

  defp item_grant(%{bonus_tier_points: current} = spec, _level, {:tier_points, points})
       when is_integer(points) and points > 0 and current + points <= @max_item_bonus_tier_points,
       do: {:ok, Loadout.grant_tier_points(spec, points)}

  defp item_grant(%{bonus_power: current} = spec, _level, {:amp_power, power})
       when is_integer(power) and power > 0 and current + power <= @max_item_bonus_amp_power,
       do: {:ok, Loadout.grant_amp_power(spec, power)}

  defp item_grant(_spec, _level, _grant), do: {:error, :grant_unavailable}

  defp do_grant(state, guid, info, spec, level, {:unlock_spec, index} = grant) do
    case Loadout.unlock_spec(spec, index) do
      {:ok, new} ->
        state = put_grant(state, guid, info, new)
        publish_grant(state, info, new, level, grant)

      :unchanged ->
        state
    end
  end

  defp do_grant(state, guid, info, spec, level, {:unlock_amp, id} = grant) do
    case Loadout.unlock_amp(spec, id) do
      {:ok, new} ->
        state = put_grant(state, guid, info, new)
        publish_grant(state, info, new, level, grant)

      :unchanged ->
        state
    end
  end

  defp do_grant(state, guid, info, spec, level, {:tier_points, points} = grant) when points > 0 do
    new = Loadout.grant_tier_points(spec, points)
    state = put_grant(state, guid, info, new)
    publish_grant(state, info, new, level, grant)
  end

  defp do_grant(state, guid, info, spec, level, {:amp_power, power} = grant) when power > 0 do
    new = Loadout.grant_amp_power(spec, power)
    state = put_grant(state, guid, info, new)
    publish_grant(state, info, new, level, grant)
  end

  defp do_grant(state, _guid, _info, _spec, _level, other) do
    Logger.warning("[Ability] unknown grant #{inspect(other)}")
    state
  end

  defp publish_grant(state, info, new, level, {:unlock_spec, index}) do
    send_all(info, [AbilityPackets.action_set_packet(new, index, level)])
    Logger.info("[Ability] #{name(info)} unlocked action set #{index}", character_id: info.character.id)
    telemetry(:unlock_spec, %{}, state)
    state
  end

  defp publish_grant(state, info, new, _level, {:unlock_amp, id}) do
    send_all(info, [%ServerUnlockedAmps{amps: Enum.take(new.unlocked_amps, 54)}])
    Logger.info("[Ability] #{name(info)} unlocked AMP #{id}", character_id: info.character.id)
    telemetry(:unlock_amp, %{}, state)
    state
  end

  defp publish_grant(state, info, new, level, {:tier_points, points}) do
    send_all(info, [AbilityPackets.ability_points_packet(new, level)])
    Logger.info("[Ability] #{name(info)} gained #{points} ability tier point(s)", character_id: info.character.id)
    telemetry(:tier_points, %{points: points}, state)
    state
  end

  # The client adds the bonus to its total AMP power itself (ServerAmpPowerUpdate).
  defp publish_grant(state, info, new, _level, {:amp_power, power}) do
    send_all(info, [%ServerAmpPowerUpdate{bonus_power: new.bonus_power}])
    Logger.info("[Ability] #{name(info)} gained #{power} AMP power", character_id: info.character.id)
    telemetry(:amp_power, %{power: power}, state)
    state
  end

  @doc """
  An administrator's change (the portal), applied to the online player and
  re-sent whole: `{:reset, :amps | :tiers | :sets}`, `{:unlock_spec, index}`,
  `{:lock_spec, index}`, `{:bonus, power, tier_points}`, `{:bonus_power, n}`,
  `{:bonus_tier_points, n}`, `{:unlock_amp, id}`.
  """
  @spec admin(map(), non_neg_integer(), term(), pos_integer() | nil) ::
          {:ok | {:error, atom()}, map()}
  def admin(state, guid, action, stored_level \\ nil) do
    with %{spec: spec} = info <- state.player_info[guid],
         %Entity{} = entity <- state.entities[guid],
         :ok <- admin_storage_available(info),
         character = character_at(state, guid, info),
         entry_level = stored_level || character.level,
         {:ok, saved} <-
           persist_admin_change(character, action, entry_level, [{spec, character.level}]) do
      level = entity.level || 1
      new = character |> live_admin_build(spec, saved, action) |> AbilityPackets.with_matrix(character)
      state = put_spec(state, guid, info, new)
      info = state.player_info[guid]
      send_all(info, refresh_packets(character, info.spells.abilities, new, level))
      send_charges(state, guid)
      Logger.info("[Ability] admin change #{inspect(action)} on #{name(info)}", character_id: info.character.id)
      telemetry(:admin, %{}, state)
      {:ok, reconcile(state, guid, info, spec, new, %{level: level}, level)}
    else
      {:error, _} = error -> {error, state}
      _ -> {{:error, :not_found}, state}
    end
  end

  @doc "Apply an administrator's change to an offline character's saved build."
  @spec admin_offline(map(), term()) :: :ok | {:error, atom()}
  def admin_offline(character, action) do
    with {:ok, _saved} <- persist_admin_change(character, action, character.level, []), do: :ok
  end

  # As for player edits, a session that loaded fallback defaults is read-only.
  defp admin_storage_available(%{spells: %{spec_available?: false}}),
    do: {:error, :storage_unavailable}

  defp admin_storage_available(_info), do: :ok

  defp live_admin_build(character, _live, saved, {:reset, :sets}),
    do: AbilityPackets.with_defaults(saved, character)

  # A Path switch adds to the session's book without removing the old Path's spells.
  # Apply the edit to those live bars rather than pruning them as if the player relogged.
  defp live_admin_build(character, live, saved, action) do
    build = drop_lost(character, live, admin_change(live, action))
    %{saved | sets: build.sets, active: build.active, innate: build.innate}
  end

  defp persist_admin_change(character, {:reset, :sets}, _entry_level, _live_builds) do
    with {:ok, saved} <- Persistence.fetch_saved(character),
         :ok <- Persistence.reset_sets(character.id) do
      {:ok, Loadout.reset(saved, :sets)}
    end
  end

  defp persist_admin_change(character, action, entry_level, live_builds) do
    with {:ok, saved} <- Persistence.fetch_saved(character),
         proposed = admin_change(saved, action),
         :ok <-
           check_admin_budget(saved, proposed, %{character | level: entry_level}, live_builds) do
      new = drop_lost(character, saved, proposed)
      changed_sets = Map.reject(new.sets, fn {index, set} -> saved.sets[index] == set end)

      with :ok <- Persistence.save_partial(character.id, %{new | sets: changed_sets}),
           do: {:ok, new}
    end
  end

  defp check_admin_budget(old, new, character, live_builds) do
    power_reduced? = new.bonus_power < old.bonus_power
    tiers_reduced? = new.bonus_tier_points < old.bonus_tier_points

    if power_reduced? or tiers_reduced? do
      # Project with the existing bonuses so an allocation that relies on them
      # is still visible when testing the proposed budget.
      entry_build = AbilityPackets.with_defaults(old, character)

      if Enum.any?([{entry_build, character.level} | live_builds], fn {build, level} ->
           build = %{
             build
             | bonus_power: new.bonus_power,
               bonus_tier_points: new.bonus_tier_points
           }

           Enum.any?(Map.keys(build.sets), fn index ->
             (power_reduced? and Loadout.available_power(build, index, level) < 0) or
               (tiers_reduced? and Loadout.available_tier_points(build, index, level) < 0)
           end)
         end) do
        {:error, :ability_budget_exceeded}
      else
        :ok
      end
    else
      :ok
    end
  end

  defp admin_change(spec, {:reset, what}), do: Loadout.reset(spec, what)

  defp admin_change(spec, {:unlock_spec, index}) do
    case Loadout.unlock_spec(spec, index) do
      {:ok, new} -> new
      :unchanged -> spec
    end
  end

  defp admin_change(spec, {:lock_spec, index}) when index in 1..3,
    do: %{
      spec
      | unlocked_specs: List.delete(spec.unlocked_specs, index),
        active: if(spec.active == index, do: 0, else: spec.active)
    }

  defp admin_change(spec, {:bonus, power, points})
       when is_integer(power) and power >= 0 and is_integer(points) and points >= 0,
       do: %{spec | bonus_power: power, bonus_tier_points: points}

  defp admin_change(spec, {:bonus_power, n}) when is_integer(n) and n >= 0,
    do: %{spec | bonus_power: n}

  defp admin_change(spec, {:bonus_tier_points, n}) when is_integer(n) and n >= 0,
    do: %{spec | bonus_tier_points: n}

  defp admin_change(spec, {:unlock_amp, id}) do
    case Loadout.unlock_amp(spec, id) do
      {:ok, new} -> new
      :unchanged -> spec
    end
  end

  defp admin_change(spec, _other), do: spec

  # Everything the client shows of a state, re-sent (an administrator's change).
  defp refresh_packets(character, slots, spec, level) do
    known = AbilityPackets.present(slots)

    for(index <- 0..(Abilities.max_specs() - 1), do: AbilityPackets.action_set_packet(spec, index, level)) ++
      for(index <- 0..(Abilities.max_specs() - 1), do: AbilityPackets.amp_list_packet(spec, index)) ++
      [
        AbilityPackets.ability_book(known, spec, AbilityPackets.locked_abilities(character, known)),
        AbilityPackets.ability_points_packet(spec, level),
        %ServerAmpPowerUpdate{bonus_power: spec.bonus_power},
        %ServerUnlockedAmps{amps: Enum.take(spec.unlocked_amps, 54)},
        %ServerSpecChanged{action_set_index: spec.active, spec_error: Result.spec_error(:ok)},
        %ServerStanceChanged{innate_index: spec.innate}
      ]
  end

  # -- plumbing ---------------------------------------------------------------------------------------

  defp put_grant(state, guid, info, new) do
    case save_spec(state, guid, info, new) do
      {:ok, new, []} -> put_spec(state, guid, info, new)
      {:error, _} -> throw({__MODULE__, :grant_not_saved, guid})
    end
  end

  defp save_change(state, guid, info, {:ok, new, changes}) do
    with {:ok, new, []} <- save_spec(state, guid, info, new), do: {:ok, new, changes}
  end

  defp save_change(_state, _guid, _info, unchanged_or_error), do: unchanged_or_error

  # Persist before publishing. In particular, defaults shown after an unsuccessful read
  # must never be written over an existing build if storage recovers mid-session.
  defp save_spec(state, guid, info, new, price \\ 0)

  defp save_spec(_state, _guid, %{spells: %{spec_available?: false}}, _new, _price),
    do: {:error, :storage_unavailable}

  defp save_spec(state, guid, info, new, price) do
    character = character_at(state, guid, info)
    new = drop_lost(character, info.spec, new)

    with {:ok, balance} <- Persistence.edit(character, info.spec, new, price) do
      {:ok, new, Wallet.committed_charge(character.id, price, balance)}
    end
  end

  # The saved state becomes the player's: the zone's spell checks follow it.
  # When the active AMPs change (a commit, a respec, a switch of the active set), the abilities
  # they gate are taken away or added in play (sync_amp_abilities/4). A set's own AMPs decide
  # what stays on that set's bar: an ability leaves a set when that set's AMPs stop granting it
  # (drop_lost/3), as the login does (with_defaults), before the state is saved; a switch of the
  # active set changes no set's AMPs, so every set keeps its abilities and their tiers.
  defp put_spec(state, guid, info, new, amp_edit_index \\ nil) do
    old = info.spec
    action_set = Loadout.action_set(new)
    old_amps = Loadout.amps(old)
    new_amps = Loadout.amps(new)
    amps_changed? = old_amps != new_amps
    character = character_at(state, guid, info)

    gone =
      if amps_changed?,
        do: gated_gone(character, info.spells.abilities, old_amps, new_amps),
        else: []

    info =
      info
      |> Map.put(:spec, new)
      |> Map.update!(:spells, fn spells ->
        spells
        |> Map.put(:action_set, action_set)
        |> Map.put(:amps, amp_spells(new_amps))
        |> Map.put(:amp_ids, new_amps)
        |> Map.put(:unlocked_amp_ids, new.unlocked_amps)
      end)

    info = if amps_changed?, do: sync_amp_abilities(guid, info, character, gone), else: info

    if is_integer(amp_edit_index) do
      refresh_amp_edit(info, old, amp_edit_index, character.level, gone == [])
    end

    # An ability at another rank is another Spell4: a bot its old rank summoned goes too (`Pets.dismiss_bots/3`).
    reranked = for base <- action_set, Loadout.tier(old, base) != Loadout.tier(new, base), do: base
    removed_bases = (Loadout.action_set(old) -- action_set) ++ reranked ++ gone

    state = put_in(state.player_info[guid], info)
    Pets.dismiss_bots(state, guid, removed_bases)
  end

  defp refresh_amp_edit(%{spec: new} = info, old, index, level, refresh_bar?) do
    # A global book removal already resends all bars. An inactive edit can prune a bar without one.
    if refresh_bar? and Loadout.set(old, index).slots != Loadout.set(new, index).slots do
      send_all(info, [AbilityPackets.action_set_packet(new, index, level)])
    end

    # This packet has no set index. An inactive set's balance is sent when it becomes active.
    if index == new.active do
      points = AbilityPackets.ability_points_packet(new, level)
      if points != AbilityPackets.ability_points_packet(old, level), do: send_all(info, [points])
    end
  end

  defp character_at(state, guid, info) do
    level =
      case state.entities[guid] do
        %Entity{level: level} when is_integer(level) -> level
        _ -> Map.get(info.character, :level) || 1
      end

    Map.put(info.character, :level, level)
  end

  # The abilities the old active AMPs granted that the new ones do not, among those the zone's
  # list holds.
  defp gated_gone(character, known, old_amps, new_amps) do
    gone =
      AbilityPackets.abilities(character, old_amps) --
        AbilityPackets.abilities(character, new_amps)

    Enum.filter(gone, &(&1 in known))
  end

  # The gated abilities a set's AMPs granted before and grant no more: out of that set's slots
  # and tiers. Other sets keep theirs (the ability is still theirs when they are active again).
  defp drop_lost(character, old, new) do
    sets =
      Map.new(new.sets, fn {index, set} ->
        old_amps = Loadout.set(old, index).amps

        lost =
          if old_amps == set.amps,
            do: [],
            else: AbilityPackets.amp_granted(character, old_amps) -- AbilityPackets.amp_granted(character, set.amps)

        {index,
         %{
           set
           | slots: Map.reject(set.slots, fn {_slot, base} -> base in lost end),
             tiers: Map.drop(set.tiers, lost)
         }}
      end)

    %{new | sets: sets}
  end

  # Removed abilities keep their slot reserved for a later regrant of the same spell.
  # The connection applies the slot list and its ordered packets only on this map entry.
  defp sync_amp_abilities(guid, info, character, gone) do
    known = info.spells.abilities
    spec = info.spec
    level = character.level

    positions = for {base, index} <- Enum.with_index(known), base in gone, do: {index, base}
    kept = AbilityPackets.drop_abilities(known, gone)
    wanted = AbilityPackets.abilities(character, info.spells.amp_ids)
    {slots, added, packets} = AbilityPackets.grant_abilities(character, kept, wanted)

    if gone != [] or added != [] do
      book = AbilityPackets.book_packet(character, AbilityPackets.present(slots), spec)

      bars =
        if gone == [] do
          []
        else
          for index <- 0..(Abilities.max_specs() - 1),
              do: AbilityPackets.action_set_packet(spec, index, level)
        end

      packets =
        AbilityPackets.removal_packets(character, positions) ++ packets ++ Enum.map([book | bars], &AbilityPackets.encode/1)

      Connection.update_ability_slots(info.connection, info[:map_entry_ref], slots, packets)

      if gone != [], do: send(self(), {:spec_auras, guid, gated_spell4s(character, gone), []})

      Logger.info(
        "[Ability] #{name(info)} abilities changed: #{length(added)} ability(ies) added #{inspect(added)}, " <>
          "#{length(gone)} removed #{inspect(gone)}",
        character_id: info.character.id
      )
    end

    put_in(info.spells.abilities, slots)
  end

  # The Spell4 ids of the gated SpellLevel rows of these abilities (their own lasting spells, if any, go).
  defp gated_spell4s(character, bases) do
    class = Map.get(character, :class)

    if is_integer(class),
      do:
        for(
          entry <- Store.get_class_spell_levels(class),
          entry.prerequisiteId != 0,
          AbilityPackets.spell4_base(entry.spell4Id) in bases,
          do: entry.spell4Id
        ),
      else: []
  end

  # Lasting spells follow the active set and the stance.
  defp reconcile(state, guid, info, old, new, ctx), do: reconcile(state, guid, info, old, new, ctx, nil)

  defp reconcile(state, guid, info, old, new, ctx, new_level) do
    level = new_level || Map.get(ctx, :level, 1)
    old_level = Map.get(ctx, :level, level)
    before = aura_spells(info.character, old, old_level)
    after_ = aura_spells(info.character, new, level)
    remove = (before -- after_) ++ (press_passives(old) -- press_passives(new))
    # A series' ranks (the AMPs 901 to 903) can share a stack group that holds one at a time: only the top one's
    # spell is on, and as it leaves the next one's goes on. A group whose winner stays the same casts nothing.
    next = Auras.stack_winners(after_, remove) -- Auras.stack_winners(before, remove)
    cast = Enum.uniq((after_ -- before) ++ next)
    if remove != [] or cast != [], do: send(self(), {:spec_auras, guid, remove, cast})
    state
  end

  # The passives the active set's abilities put on with a press (`DesignedLinks.on_start/1`). A change
  # only takes them off: True Shot's lasts 8 s, so a lower tier's shot would still set it off.
  defp press_passives(spec) do
    for base <- Loadout.action_set(spec),
        holder <- DesignedLinks.tier_passives(base, Loadout.tier(spec, base)),
        do: holder
  end

  defp send_money(info, structs), do: send_packets(info.connection, Enum.map(structs, &AbilityPackets.encode/1))

  defp send_all(info, packets), do: send_map_packets(info, Enum.map(packets, &AbilityPackets.encode/1))

  defp send_map_packets(_info, []), do: :ok

  defp send_map_packets(%{map_entry_ref: ref, connection: connection}, packets) when is_reference(ref),
    do: Connection.update_ability_slots(connection, ref, nil, packets)

  defp send_map_packets(info, packets), do: send_packets(info.connection, packets)

  defp send_packets(connection, packets),
    do: Enum.each(packets, fn {opcode, data} -> Connection.send_packet(connection, opcode, data) end)

  # The charges of the abilities that have them at the tier now held (PlayerResources.charge_packets/1):
  # after a tier change or a switch of action set the client shows none until it is told.
  defp send_charges(state, guid) do
    with %{connection: _} = info <- state.player_info[guid] do
      packets = for {:to_player, opcode, data} <- PlayerResources.charge_packets(info), do: {opcode, data}
      send_map_packets(info, packets)
    end

    :ok
  end

  defp refuse(state, info, what, reason) do
    Logger.warning("[Ability] #{name(info)}: #{what} refused: #{inspect(reason)}", character_id: info.character.id)
    :telemetry.execute([:bezgelor, :ability, :refused], %{count: 1}, %{what: what, reason: reason, zone_id: state.zone_id})
  end

  # A stream event (Bezgelor.Events) for the character; it fires the telemetry too.
  defp stream(name, info, state, attrs) do
    Bezgelor.Events.emit(name, Map.merge(attrs, %{character_id: info.character.id, world_id: state.zone_id}))
  end

  defp telemetry(what, measurements, state) do
    :telemetry.execute([:bezgelor, :ability, what], Map.put(measurements, :count, 1), %{zone_id: state.zone_id})
  end

  defp info_level(state, guid), do: (state.entities[guid] && state.entities[guid].level) || 1

  defp name(info), do: Map.get(info.character, :name, "?")
end
