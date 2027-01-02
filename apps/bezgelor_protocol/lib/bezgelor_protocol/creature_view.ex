defmodule BezgelorProtocol.CreatureView do
  @moduledoc """
  Keeps a player connection's view of nearby creatures in sync.

  The client only knows units it was sent a ServerEntityCreate for. As the player
  moves, creatures that come within #{200} units are created and those beyond
  #{220} (hysteresis avoids flicker at the edge) are destroyed. Each connection
  records its creatures in `session_data[:visible_creatures]` and in
  `BezgelorWorld.CreatureViewers`, which is how creature movement reaches exactly
  the players who can see that creature.

  A player in the Void sees none of the creatures that are not there too (`BezgelorWorld.Planes`, the zone's
  answer to a sync; walls, doors and other things stay): `planes_changed/2` takes them out of view at once, and brings them back, the nearest first and
  60 at a time, when the player is out again, however that came about.

  Runs inside the connection process.
  """

  @compile {:no_warn_undefined, [BezgelorWorld.CreatureManager, BezgelorWorld.CreatureViewers]}

  alias BezgelorProtocol.{Connection, CreatureMovement}
  alias BezgelorProtocol.Packets.World.{
    ServerEntityBoneUpdate,
    ServerEntityCreate,
    ServerEntityDestroy,
    ServerEntityStandState,
    ServerEntityStatUpdateInteger,
    ServerEntityTargetUnit,
    ServerEntityVisualUpdate,
    ServerSpellFinish,
    ServerSpellGo,
    ServerSpellStart,
    ServerUnitEnteredCombat
  }
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.{CreatureManager, CreatureViewers}

  require Logger

  @view_range 200.0
  @forget_range 220.0
  # Re-check visibility after moving this far or this long, whichever comes first.
  @sync_distance 8.0
  @sync_interval_ms 1_000
  # What a plane change brings into view comes in portions, the nearest first (designed, docs/design/designed-values.md,
  # "The Void and creatures").
  @portion 60
  @portion_ms 100
  @world_plane 1

  @doc "A unit within this distance of a player is created for it."
  @spec view_range() :: float()
  def view_range, do: @view_range

  @doc "A unit the player knows is destroyed for it beyond this distance."
  @spec forget_range() :: float()
  def forget_range, do: @forget_range

  @doc "How many units at most enter the view at once after a change of planes, and the wait between two portions."
  @spec portion() :: {pos_integer(), pos_integer()}
  def portion, do: {@portion, @portion_ms}

  @doc """
  Initial view on world entry: returns the packets to send and the updated
  session_data (visible set registered).
  """
  @spec enter_world(map(), non_neg_integer() | pid(), {float(), float(), float()}) :: {list(), map()}
  def enter_world(session_data, world_or_pid, position) do
    clear(session_data)
    # A connection already admitted by one zone must not wait on its successor.
    zone = if is_pid(world_or_pid), do: world_or_pid, else: zone(session_data, world_or_pid)

    # (The units the zone keeps from this player: their quest state does not show them.)
    hidden = hidden_units(zone, session_data[:entity_guid])
    in_range = creatures_in_range(zone, position, @view_range)
    # (And those it has come to keep from them between the two answers.)
    hidden = MapSet.union(hidden, hidden_units(zone, session_data[:entity_guid]))

    creatures =
      in_range
      |> Enum.reject(&MapSet.member?(hidden, &1.entity.guid))
      |> Enum.filter(&shown_to?(&1, session_data[:entity_guid]))
      # (what is aboard a platform after it: `BezgelorWorld.Zone.Platforms.seen_from/2`)
      |> Enum.sort_by(&Map.has_key?(&1, :aboard))

    packets = Enum.flat_map(creatures, &packets_for/1)
    guids = MapSet.new(creatures, & &1.entity.guid)
    Enum.each(guids, &CreatureViewers.add(&1, self()))

    Logger.info("Zone entry: #{MapSet.size(guids)} creatures in view")

    session_data =
      session_data
      |> Map.put(:visible_creatures, guids)
      |> Map.put(:hidden_creatures, hidden)
      |> Map.put(:last_view_sync, {position, now()})
      # (Auras do not go along to another zone: the player starts in the world's plane, with everything in view.)
      |> Map.drop([:planes_seen, :returning, :void_kept])

    {packets, session_data}
  end

  @doc """
  Re-check visibility after the player moved (throttled). Sends creates/destroys
  to this connection and returns the updated state.
  """
  @spec maybe_sync(map()) :: map()
  def maybe_sync(%{session_data: session_data} = state) do
    with world_id when not is_nil(world_id) <- session_data[:world_id],
         %{position: position} when not is_nil(position) <- session_data[:entity],
         true <- due?(session_data[:last_view_sync], position) do
      %{state | session_data: sync(session_data, world_id, position)}
    else
      _ -> state
    end
  end

  @doc """
  The client was told that the player now sees the planes `sees` (a bit mask, `ServerPlaneVisibility`): the view is
  synced at once. The zone knows the player's planes itself and answers with what they see.
  """
  @spec planes_changed(map(), non_neg_integer()) :: map()
  def planes_changed(%{session_data: session_data} = state, sees) do
    if planes_seen(session_data) == sees do
      state
    else
      sync_portion(%{
        state
        | session_data: Map.merge(session_data, %{planes_seen: sees, returning: true})
      })
    end
  end

  @doc "The next portion of what a change of planes brought into view, if there is one."
  @spec next_portion(map()) :: map()
  def next_portion(%{session_data: %{returning: true}} = state), do: sync_portion(state)
  def next_portion(state), do: state

  @doc "The zone hid `guid` from the player for good: it does not come back with the plane either."
  @spec used_up(map(), non_neg_integer()) :: map()
  def used_up(session_data, guid),
    do: Map.replace_lazy(session_data, :void_kept, &MapSet.delete(&1, guid))

  @doc """
  The player used `guid` up, and it stays before them until they leave it behind: the view does not bring it back then.
  One the Void has taken from them meanwhile comes back with the plane, as one used before it does.
  """
  @spec used_later(map(), non_neg_integer()) :: map()
  def used_later(session_data, guid) do
    session_data =
      update_in(session_data[:hidden_creatures], &MapSet.put(&1 || MapSet.new(), guid))

    away? = guid not in (session_data[:visible_creatures] || MapSet.new())

    if away? and (planes_seen(session_data) != @world_plane or session_data[:returning] == true),
      do: Map.update(session_data, :void_kept, MapSet.new([guid]), &MapSet.put(&1, guid)),
      else: session_data
  end

  defp sync_portion(%{session_data: session_data} = state) do
    with world_id when not is_nil(world_id) <- session_data[:world_id],
         %{position: position} when not is_nil(position) <- session_data[:entity] do
      session_data = sync(session_data, world_id, position)

      if session_data[:returning],
        do: Process.send_after(self(), :creature_view_portion, @portion_ms)

      %{state | session_data: session_data}
    else
      _ -> state
    end
  end

  defp planes_seen(session_data), do: session_data[:planes_seen] || @world_plane

  @doc "Drop this connection's view (disconnect, zone change)."
  @spec clear(map()) :: :ok
  def clear(_session_data) do
    CreatureViewers.remove_all(self())
  end

  @doc """
  Is the creature shown to the player `player_guid`? A unit spawned for one player alone (its
  spawn definition's `only_for`, such as their Discovery Stash) is shown to them and to no one
  else; every other creature is shown to all.
  """
  @spec shown_to?(map(), non_neg_integer() | nil) :: boolean()
  def shown_to?(%{spawn_def: %{only_for: owner}}, player_guid) when not is_nil(owner),
    do: owner == player_guid

  def shown_to?(_creature_state, _player_guid), do: true

  @doc "ServerEntityCreate, plus the current movement if the creature is mid-path (a patrol's, a script's, a chase's) and the casts it holds on."
  @spec packets_for(map()) :: [{atom(), binary()}]
  def packets_for(creature_state) do
    create = ServerEntityCreate.from_creature(creature_state)

    # Tagged by a player (BezgelorWorld.Zone.Loot): late viewers see the tag too.
    create =
      case Map.get(creature_state, :tag) do
        {unit, group} -> %{create | unit_tag_owner: unit, group_tag_owner: group}
        _ -> create
      end

    # A mining or relic node hit down to a smaller stone (BezgelorWorld.Zone.Creatures, BezgelorData.BurrowedNodes):
    # late viewers see that stone, not the spawn's. One with fewer health steps starts with a smaller one
    # (BezgelorData.BurrowedNodes.start_stage/2).
    create =
      case look(creature_state) || node_display(creature_state) do
        display when is_integer(display) -> %{create | display_info: display}
        _ -> create
      end

    create = %{create | visible_items: with_worn(create.visible_items, creature_state)}

    # One that dug itself out and ran (BezgelorWorld.Zone.Creatures.maybe_scurry/3) stands as a crab.
    scurried? = Map.get(creature_state, :scurried) == true
    create = if scurried?, do: %{create | stats: List.keydelete(create.stats, 12, 0)}, else: create

    {:ok, writer} = ServerEntityCreate.write(create, PacketWriter.new())
    create_packet = {:server_entity_create, PacketWriter.to_binary(writer)}
    ai = creature_state.ai

    # Not for a corpse: bit 0x100 of the second word is the client's corpse state.
    # An ore wurm still under the ground (BezgelorWorld.Zone.OreWurms) shows no nameplate.
    creature_id = Map.get(creature_state.entity, :creature_id)

    flags =
      cond do
        ai.state == :dead -> []
        Map.has_key?(creature_state, :burrowed_display) -> hidden_nameplate_packet(create.guid, creature_id)
        true -> unit_flags_packet(create.guid, creature_id)
      end

    movement =
      cond do
        aboard = aboard_movement(creature_state) -> [aboard]
        riding = riding_movement(creature_state) -> [riding]
        platform = platform_movement(creature_state) -> [platform]
        spline = spline_movement(creature_state) -> [spline]
        ai.state in [:patrol, :wandering] and length(ai.movement_path || []) > 1 ->
          build_movement_packet(creature_state)
        # (a unit a script holds where it put it, `:still`: a viewer who comes later is told so too, or the client
        # would stand the unit on the ground under it)
        Map.get(creature_state, :still) == true -> [held(creature_state.entity)]
        true -> move_packets(creature_state)
      end

    effects = lasting_effects_packets(creature_state)

    # A unit a script has marked in use (`{:keep_in_use, who, true}`).
    in_use =
      if Map.get(creature_state, :unit_in_use) == true do
        {:ok, writer} =
          BezgelorProtocol.Packets.World.ServerUnitInUse.write(
            %BezgelorProtocol.Packets.World.ServerUnitInUse{unit_id: create.guid, in_use: true},
            PacketWriter.new()
          )

        [{:server_unit_in_use, PacketWriter.to_binary(writer)}]
      else
        []
      end

    # A pose a script holds the unit in (`{:stand_state, who, state, emote, :held}`).
    held_stand =
      case Map.get(creature_state, :held_stand) do
        {stand_state, emote_id} when ai.state != :dead -> [pose_packet(create.guid, stand_state, emote_id)]
        _ -> []
      end

    # One in a staged fight has its weapons out (BezgelorWorld.Zone.Sparring, told once a bout): the create carries the
    # spawn's own stats, and many of them are put away.
    weapons_out = if Map.get(creature_state, :spar_stance) == true and ai.state == :idle, do: weapons_out(create.guid), else: []

    # A resting creature (BezgelorWorld.Zone.CreatureRest): its pose. The create carries only the
    # StandState; the emote that picks the looping animation comes with this packet.
    rest_pose =
      case Map.get(creature_state, :pose) do
        {state, emote} when ai.state != :dead -> [pose_packet(create.guid, state, emote)]
        _ -> []
      end

    # A mining or relic node (BezgelorData.BurrowedNodes): the create carries its StandState; this
    # emote picks the dug-in loop, so only its stone shows above the ground.
    node_pose =
      if ai.state == :dead or scurried?,
        do: [],
        else: node_pose_packet(create)

    # The casts it holds on (`BezgelorWorld.Spell.Caster.held_view/1`): a beam's circle, for who comes later.
    held_casts =
      for {opcode, %module{} = packet} <- Map.get(creature_state, :held_casts, []), ai.state != :dead do
        {:ok, writer} = module.write(packet, PacketWriter.new())
        {opcode, PacketWriter.to_binary(writer)}
      end

    # What the zone adds for a viewer who is out of the Void again: the fight it is in meanwhile
    # (`BezgelorWorld.Zone.CreatureCombat.catch_up/2`; `sync/3` sends the effects and the casts).
    catch_up = Map.get(creature_state, :catch_up, [])
    # (which has the fight, and all its threat, in it)
    fight = if catch_up == [], do: fight_packets(creature_state), else: catch_up

    [
      create_packet
      | mimic_packets(creature_state) ++
          flags ++
            effects ++
            rest_pose ++
            node_pose ++
            movement ++
            weapons_out ++ held_stand ++ held_casts ++ in_use ++ standing_aura_packets(creature_state) ++ fight
    ]
  end

  # The fight it is in, for who comes later: that it is in combat, and the unit it was last said to target. The create
  # carries neither. The client plays its battle music for a unit that is in combat (unit +0x2ac) and targets the player
  # (+0x108), and picks how intense by the levels of the two (WildStar64.exe 0x1404731da), so without the first a boss
  # met in mid-fight had none, whomever it turned to. The threat only has to be there (0 erases the target's entry in
  # the unit's threat map): its value is not kept current (`BezgelorWorld.Zone.CreatureCombat`, `sync_hostility/1`).
  defp fight_packets(%{ai: %{state: :combat}, entity: %{guid: guid}} = creature_state) do
    target =
      case Map.get(creature_state, :announced_target) do
        nil -> []
        target_guid -> [%ServerEntityTargetUnit{unit_id: guid, new_target_id: target_guid, threat_level: 1}]
      end

    for %module{} = packet <- [%ServerUnitEnteredCombat{unit_id: guid, in_combat: true} | target] do
      {:ok, writer} = module.write(packet, PacketWriter.new())
      {module.opcode(), PacketWriter.to_binary(writer)}
    end
  end

  defp fight_packets(_creature_state), do: []

  @doc """
  The aura a unit carries for as long as it stands (`BezgelorData.StandingAuras`), `[]` when it has none or is dead: a
  ServerSpellStart and a ServerSpellGo with no ServerSpellFinish after them, so the client keeps the telegraph and the
  visual on the unit. A ServerSpellFinish comes first: a start with the id of a cast the client still
  holds re-uses the old spell object (`BezgelorWorld.Spell.Caster`, `next_cast_id`).
  """
  @spec standing_aura_packets(map()) :: [{atom(), binary()}]
  def standing_aura_packets(%{ai: %{state: :dead}}), do: []

  def standing_aura_packets(%{entity: entity}) do
    case BezgelorData.StandingAuras.get(Map.get(entity, :creature_id)) do
      nil -> []
      spell4_id -> open_cast_packets(entity, spell4_id)
    end
  end

  # SpellEffectType Fluff: a row that only holds the spell's visuals on its target.
  @effect_fluff 0x11
  # TargetInfo flags: the caster's own entry, as `BezgelorWorld.Spell.Caster` sends it for a spell that strikes others.
  @caster 0x1

  defp open_cast_packets(%{guid: guid, position: position} = entity, spell4_id) do
    cast_id = BezgelorData.StandingAuras.cast_id(guid)
    yaw = elem(entity.rotation || {0.0, 0.0, 0.0}, 0)
    initial = [%{unit_id: guid, position: position, yaw: yaw}]

    telegraphs =
      for row <- BezgelorData.Store.get_spell4_telegraphs(spell4_id),
          do: %{telegraph_id: row.id, attached_unit_id: guid, position: position, yaw: yaw}

    held =
      for row <- BezgelorData.Store.get_spell4_effects(spell4_id),
          Map.get(row, :effectType) == @effect_fluff,
          do: %{spell4_effect_id: row.id, effect_unique_id: :erlang.phash2({guid, row.id}, 0x7FFFFFFF) + 1}

    [
      server_spell_finish: %ServerSpellFinish{server_unique_id: cast_id},
      server_spell_start: %ServerSpellStart{
        server_unique_id: cast_id,
        spell4_id: spell4_id,
        caster_id: guid,
        primary_target_id: guid,
        field_position: position,
        yaw: yaw,
        initial_positions: initial,
        telegraph_positions: telegraphs,
        user_initiated_spell_cast: false
      },
      server_spell_go: %ServerSpellGo{
        server_unique_id: cast_id,
        primary_destination: position,
        target_infos: [%{unit_id: guid, target_flags: @caster, effects: held}],
        initial_positions: initial,
        telegraph_positions: telegraphs
      }
    ]
    |> Enum.map(fn {opcode, %module{} = packet} ->
      {:ok, writer} = module.write(packet, PacketWriter.new())
      {opcode, PacketWriter.to_binary(writer)}
    end)
  end

  # A unit's lasting effects as it is now. Not for a corpse: death clears a unit's effects for those who watched. Nor in a
  # fight for a unit whose effects are its look before one (`CreatureVisualEffects.until_combat?/1`), nor under another
  # look (`look/1`): the client drops them with the unit's own model.
  @doc "A unit's lasting effects as it is now (ServerSpellVisualListAdd), `[]` when it shows none."
  @spec lasting_effects_packets(map()) :: [{atom(), binary()}]
  def lasting_effects_packets(%{ai: ai, entity: entity} = creature_state) do
    creature_id = Map.get(entity, :creature_id)

    if ai.state == :dead or look(creature_state) != nil or
         (ai.state == :combat and BezgelorData.CreatureVisualEffects.until_combat?(creature_id)),
       do: [],
       else: effects_packet(entity.guid, lasting_effects(creature_state))
  end

  @doc """
  The VisualEffect ids that last on a unit: those a script gave it (`:lasting_effects`, the skulls on a pike of the
  Bloodfire Blood Ritual), else those its creature is created with (`BezgelorData.CreatureVisualEffects`).
  """
  @spec lasting_effects(map()) :: [non_neg_integer()]
  def lasting_effects(%{lasting_effects: ids}) when is_list(ids), do: ids
  def lasting_effects(%{entity: entity}), do: BezgelorData.CreatureVisualEffects.get(Map.get(entity, :creature_id))

  @doc """
  The display a unit shows in place of its own while an aura with a `look` lasts on it (a timed Disguise row on a unit a
  player used, `BezgelorWorld.Spell.AuraEffects`): the newest one's; nil without one, and for a pet in its owner's look.
  """
  @spec look(map()) :: pos_integer() | nil
  def look(%{mimic: %{}}), do: nil

  def look(creature_state) do
    case for({_id, %{look: _} = aura} <- Map.get(creature_state, :auras) || %{}, do: aura) do
      [] -> nil
      auras -> Enum.max_by(auras, &(Map.get(&1, :applied_at) || 0)).look
    end
  end

  # The outfits a unit wears by an aura (DisguiseOutfit, Spell4 effect 112) over its own visuals, slot by slot, the newest on
  # top: the squirg on a soldier's head (45290, "The Squirg and I"). The client does not draw them from the spell; it does
  # from the unit's visuals (seen in the client, 2026-12-26). A player's are `BezgelorWorld.Zone.OutfitAuras`'. A unit a script
  # brings in wearing one (`wears` in its spawn definition) is created with it: sent right after the create, the client
  # lost it when the unit's model was not loaded yet. The dead wear none.
  defp with_worn(visuals, creature_state) do
    Enum.reduce(worn(creature_state), visuals, fn {slot, display, colour}, visuals ->
      List.keystore(visuals, slot, 0, {slot, display, colour, 0})
    end)
  end

  # ItemSlot WeaponPrimary, as for a player's (`BezgelorWorld.Zone.OutfitAuras`).
  @weapon_slot 20

  @doc """
  The item visuals of the outfits a unit wears over its own (a DisguiseOutfit's), `[]` for the dead and for one under
  another look (`look/1`): that is another body, as a player's disguise shows none of their gear.
  """
  @spec worn(map()) :: [{non_neg_integer(), non_neg_integer(), non_neg_integer()}]
  def worn(%{ai: %{state: :dead}}), do: []

  def worn(creature_state) do
    worn = for {_id, %{outfit_info: _} = aura} <- Map.get(creature_state, :auras) || %{}, do: aura
    brought = Map.get(Map.get(creature_state, :spawn_def) || %{}, :wears)

    # The weapon such a row puts in the hand (dataBits01, an ItemDisplay): the training spells of the Siege of Tempest Refuge
    # (34372 to 34395) give a trooper outfit and weapon.
    held = for %{weapon_display: display} when display > 0 <- worn, do: {@weapon_slot, display, 0}

    # (nearly every unit wears none, and each is asked as it comes into somebody's view)
    if (worn == [] and brought == nil) or look(creature_state) != nil do
      []
    else
      [brought | worn |> Enum.sort_by(&(Map.get(&1, :applied_at) || 0)) |> Enum.map(& &1.outfit_info)]
      |> Enum.flat_map(&BezgelorData.Store.outfit_visuals/1)
      |> Kernel.++(held)
    end
  end

  @doc """
  What a unit's viewers are sent when its `look/1` or an outfit it wears came or went: what it shows now (ServerEntityVisualUpdate).
  The client drops the unit's lasting effects with the model: back in its own look it needs them again
  (`lasting_effects_packets/1`, `Zone.Creatures`).
  """
  @spec look_packets(map()) :: [{atom(), binary()}]
  def look_packets(%{mimic: %{}}), do: []

  def look_packets(creature_state) do
    create = ServerEntityCreate.from_creature(creature_state)

    visual = %ServerEntityVisualUpdate{
      unit_id: create.guid,
      creature_id: Map.get(creature_state.entity, :creature_id) || 0,
      display_info: look(creature_state) || node_display(creature_state) || create.display_info,
      outfit_info: create.outfit_info,
      item_visuals: with_worn(create.visible_items, creature_state)
    }

    {:ok, writer} = ServerEntityVisualUpdate.write(visual, PacketWriter.new())
    [{:server_entity_visual_update, PacketWriter.to_binary(writer)}]
  end

  # A pet that wears its owner's look (BezgelorWorld.Zone.Pets, `:mimic`): the owner's race, sex and
  # visuals (ServerEntityVisualUpdate, display info 0 as a player's) and face bones
  # (ServerEntityBoneUpdate), right after its create, so a later viewer sees the copy too.
  defp mimic_packets(%{mimic: %{} = mimic, entity: entity}) do
    visual = %ServerEntityVisualUpdate{
      unit_id: entity.guid,
      race: mimic.race,
      sex: mimic.sex,
      creature_id: Map.get(entity, :creature_id) || 0,
      item_visuals: mimic.item_visuals
    }

    {:ok, writer} = ServerEntityVisualUpdate.write(visual, PacketWriter.new())
    visual_packet = {:server_entity_visual_update, PacketWriter.to_binary(writer)}

    case mimic.bones do
      [_ | _] = bones ->
        bone = %ServerEntityBoneUpdate{unit_id: entity.guid, bones: bones}
        {:ok, writer} = ServerEntityBoneUpdate.write(bone, PacketWriter.new())
        [visual_packet, {:server_entity_bone_update, PacketWriter.to_binary(writer)}]

      _ ->
        [visual_packet]
    end
  end

  defp mimic_packets(_creature_state), do: []

  defp pose_packet(guid, state, emote) do
    packet = %ServerEntityStandState{unit_id: guid, stand_state: state, emote_id: emote}
    {:ok, writer} = ServerEntityStandState.write(packet, PacketWriter.new())
    {:server_entity_stand_state, PacketWriter.to_binary(writer)}
  end

  # As `BezgelorWorld.Zone.CreatureCombat.combat_stance/2` tells those who are there when it begins.
  defp weapons_out(guid) do
    sheathed = %ServerEntityStatUpdateInteger{unit_id: guid, stat: ServerEntityStatUpdateInteger.stat_sheathed(), value: 0}
    {:ok, writer} = ServerEntityStatUpdateInteger.write(sheathed, PacketWriter.new())

    [
      pose_packet(guid, ServerEntityStandState.stand(), 0),
      {ServerEntityStatUpdateInteger.opcode(), PacketWriter.to_binary(writer)}
    ]
  end

  defp node_pose_packet(%ServerEntityCreate{entity_type: 5, guid: guid, creature_id: creature_id}) do
    case BezgelorData.BurrowedNodes.pose(creature_id) do
      {state, emote} ->
        packet = %ServerEntityStandState{unit_id: guid, stand_state: state, emote_id: emote}
        {:ok, writer} = ServerEntityStandState.write(packet, PacketWriter.new())
        [{:server_entity_stand_state, PacketWriter.to_binary(writer)}]

      nil ->
        []
    end
  end

  defp node_pose_packet(_create), do: []

  @doc """
  The stone a dug-in node shows a late viewer in place of its spawn's display: the stage it was hit
  down to, or the smaller one it started with for fewer health steps
  (`BezgelorData.BurrowedNodes.start_stage/2`); nil for its own.
  """
  @spec node_display(map()) :: non_neg_integer() | nil
  def node_display(creature_state), do: Map.get(creature_state, :node_display) || start_display(creature_state)

  defp start_display(%{spawn_def: %{entity_type: 5}, entity: %{creature_id: id, max_health: max}}),
    do: BezgelorData.BurrowedNodes.stage_display(id, max, max)

  defp start_display(_creature_state), do: nil

  # The creature's unit flags, when it has them (BezgelorData.UnitFlags).
  defp unit_flags_packet(guid, creature_id) do
    case BezgelorData.UnitFlags.get(creature_id) do
      {flags, ui_flags} ->
        packet = %BezgelorProtocol.Packets.World.ServerUnitFlags{unit_id: guid, flags: flags, ui_flags: ui_flags}
        {:ok, writer} = BezgelorProtocol.Packets.World.ServerUnitFlags.write(packet, PacketWriter.new())
        [{:server_unit_flags, PacketWriter.to_binary(writer)}]

      nil ->
        []
    end
  end

  defp hidden_nameplate_packet(guid, creature_id) do
    case BezgelorData.UnitFlags.shown(creature_id, nameplate: false) do
      {flags, ui_flags} ->
        packet = %BezgelorProtocol.Packets.World.ServerUnitFlags{unit_id: guid, flags: flags, ui_flags: ui_flags}
        {:ok, writer} = BezgelorProtocol.Packets.World.ServerUnitFlags.write(packet, PacketWriter.new())
        [{:server_unit_flags, PacketWriter.to_binary(writer)}]

      nil ->
        []
    end
  end

  # A unit aboard a platform a script sent off (BezgelorWorld.Zone.Platforms): it stands on that unit, at a place relative
  # to it. The platform comes into view with it, and first (BezgelorWorld.Zone.Creatures.view_diff/7).
  defp aboard_movement(%{aboard: %{platform: platform, at: at, yaw: yaw}, entity: entity}) do
    commands = [%{type: :set_platform, unit_id: platform} | CreatureMovement.held_commands(at, {yaw, 0.0, 0.0})]
    {:server_entity_command, CreatureMovement.encode(entity.guid, commands)}
  end

  defp aboard_movement(_creature_state), do: nil

  # A platform that was stopped on its way stands where it is.
  defp platform_movement(%{platform: %{halted: elapsed}, entity: entity}) when is_integer(elapsed), do: held(entity)

  # A moving platform on a path of a housing plug (Zone.Platforms, "A path of a home's plug"): its next places.
  defp platform_movement(%{platform: %{spline: spline, started: started, keys: %{for_ms: for_ms, step_ms: step_ms}}, entity: entity}) do
    commands = CreatureMovement.key_commands(spline, now() - started, for_ms, step_ms)
    {:server_entity_command, CreatureMovement.encode(entity.guid, commands)}
  end

  # A moving platform (BezgelorWorld.Zone.Platforms): its path from where it is now. (A parked one has none.)
  defp platform_movement(%{platform: %{spline: %BezgelorCore.Spline{} = spline, started: started}, entity: entity}) do
    commands = CreatureMovement.platform_commands(spline, now() - started)
    {:server_entity_command, CreatureMovement.encode(entity.guid, commands)}
  end

  defp platform_movement(_creature_state), do: nil

  # A unit that rides a platform (a script's spawn with `ride`, BezgelorWorld.Zone.Platforms): it stands on the
  # platform (SetPlatform) at its place relative to it, as a player's client does, so the client carries it along.
  defp riding_movement(%{spawn_def: %{riding: %{platform: platform, relative: relative, yaw: yaw}}, entity: entity}) do
    {:server_entity_command,
     CreatureMovement.encode(entity.guid, [
       %{type: :set_state, state: 0},
       %{type: :set_move_defaults, blend: false},
       %{type: :set_platform, unit_id: platform},
       %{type: :set_position, position: relative, blend: false},
       %{type: :set_rotation, rotation: {yaw, 0.0, 0.0}, blend: false}
     ])}
  end

  defp riding_movement(_creature_state), do: nil

  defp held(entity) do
    commands = CreatureMovement.held_commands(entity.position, entity.rotation || {0.0, 0.0, 0.0})
    {:server_entity_command, CreatureMovement.encode(entity.guid, commands)}
  end

  # A creature following a client table spline: send the spline from where it is
  # now; the client carries on from that time parameter.
  defp spline_movement(%{ai: ai, entity: entity} = creature_state) do
    case BezgelorCore.AI.spline_progress(ai, now()) do
      {_elapsed, t} ->
        mode = ServerEntityCreate.route_mode(creature_state)
        commands = CreatureMovement.spline_commands(ai.patrol_spline, t, mode)
        {:server_entity_command, CreatureMovement.encode(entity.guid, commands)}

      nil ->
        nil
    end
  end

  defp sync(session_data, world_id, position) do
    known = session_data[:visible_creatures] || MapSet.new()
    # (A unit the zone hid from this player, a quest object they used up, stays out.)
    hidden = session_data[:hidden_creatures] || MapSet.new()

    # (But one that stood before the player although used, `:hide_creature_later`, until the Void took it comes back.)
    kept = session_data[:void_kept] || MapSet.new()

    # In portions after a change of planes. (Also while the client is still in the Void for this connection: the zone
    # may have let the player out already, with its message on the way.)
    in_world? = planes_seen(session_data) == @world_plane
    limit = if session_data[:returning] || not in_world?, do: @portion

    # The zone returns only newcomers visible to this player.
    {entering, leaving} =
      view_diff(
        zone(session_data, world_id),
        position,
        known,
        MapSet.difference(hidden, kept),
        session_data[:entity_guid],
        limit
      )

    full? = length(entering) == limit
    kept? = MapSet.size(kept) > 0
    waiting = if entering != [] or leaving != [] or kept?, do: waiting_messages(), else: []
    effects = for {_guid, %{effects_list: packets}} <- entering, packet <- packets, do: packet
    entering = without_introduced(entering, waiting)

    Enum.each(entering, fn {guid, creature} ->
      CreatureViewers.add(guid, self())

      Enum.each(packets_for(creature), fn {opcode, data} ->
        Connection.send_packet(self(), opcode, data)
      end)
    end)

    # After all the creates: one message with the units' lasting effects, for each cast once with every unit that holds
    # it, then what counts on them (`BezgelorWorld.Zone.CreatureCombat.catch_up_after/3`).
    later = for {_guid, %{catch_up_after: packets}} <- entering, packet <- packets, do: packet

    Enum.each(effects ++ later, fn {opcode, data} ->
      Connection.send_packet(self(), opcode, data)
    end)

    Enum.each(leaving, fn guid ->
      CreatureViewers.remove(guid, self())

      {:ok, writer} =
        ServerEntityDestroy.write(%ServerEntityDestroy{guid: guid}, PacketWriter.new())

      Connection.send_packet(self(), :server_entity_destroy, PacketWriter.to_binary(writer))
    end)

    if entering != [] or leaving != [] do
      Logger.debug("View sync: +#{length(entering)} -#{length(leaving)} creatures")
    end

    visible =
      known
      |> MapSet.difference(MapSet.new(leaving))
      |> MapSet.union(MapSet.new(entering, fn {guid, _} -> guid end))

    session_data
    |> Map.put(:visible_creatures, visible)
    |> Map.put(:last_view_sync, {position, now()})
    |> after_portion(full?, taken(leaving, hidden, in_world?, waiting))
  end

  # The messages that wait here, copied once for each answer that needs a look at them.
  defp waiting_messages do
    {:messages, waiting} = Process.info(self(), :messages)
    waiting
  end

  # The used units among those that left, and whether the player is in the Void: `{used units, in the Void?}`. The zone
  # may have let the player in before it answered, with its message still waiting here: this answer has taken the units
  # already, and the one after that message finds none left to take. A unit's `:hide_creature_later` may wait too.
  defp taken(leaving, hidden, in_world?, waiting) do
    used = for {:hide_creature_later, guid} <- waiting, into: hidden, do: guid

    {MapSet.intersection(MapSet.new(leaving), used),
     not in_world? or Enum.any?(waiting, &void_message?/1)}
  end

  defp void_message?(
         {:"$gen_cast",
          {:send_packet, :server_plane_visibility_spell_slinger_void,
           <<_seen_in, sees, _::binary>>}}
       ),
       do: sees != @world_plane

  defp void_message?(_message), do: false

  # The zone has introduced a unit to this connection already (`{:remember_creature, guid}` and its create) when the
  # word of it still waits here, sent before the zone's answer: it comes with that, and not a second time.
  defp without_introduced([], _waiting), do: []

  defp without_introduced(entering, waiting) do
    introduced = for {:remember_creature, guid} <- waiting, into: MapSet.new(), do: guid
    Enum.reject(entering, fn {guid, _creature} -> guid in introduced end)
  end

  # A full portion: there may be more. `taken` are the used units that left.
  defp after_portion(session_data, full?, {taken, void?}) do
    session_data =
      if session_data[:returning] && not full?,
        do: Map.delete(session_data, :returning),
        else: session_data

    cond do
      void? -> Map.update(session_data, :void_kept, taken, &MapSet.union(&1, taken))
      session_data[:returning] -> session_data
      true -> Map.delete(session_data, :void_kept)
    end
  end

  defp due?(nil, _position), do: true

  defp due?({last_position, last_time}, position) do
    distance(last_position, position) >= @sync_distance or now() - last_time >= @sync_interval_ms
  end

  # The zone instance the connection's player is in (instanced worlds have
  # several; BezgelorWorld.Instances).
  defp zone(session_data, world_id), do: {world_id, session_data[:instance_id] || 1}

  defp hidden_units(_zone, nil), do: MapSet.new()

  defp hidden_units(zone, guid) do
    CreatureManager.hidden_units(zone, guid)
  catch
    :exit, _ -> MapSet.new()
  end

  # With the zone gone there is nothing in view: every known creature leaves it.
  defp view_diff(zone, position, known, hidden, viewer, limit) do
    CreatureManager.view_diff(
      zone,
      position,
      @view_range,
      @forget_range,
      known,
      hidden,
      viewer,
      limit
    )
  catch
    :exit, reason ->
      Logger.warning("CreatureManager unavailable for view sync: #{inspect(reason)}")
      {[], Enum.to_list(known)}
  end

  defp creatures_in_range(zone, position, range) do
    # Corpses stay in view (their ServerEntityCreate carries 0 health) until
    # they respawn.
    CreatureManager.get_creatures_in_range(zone, position, range, include_dead: true)
  catch
    :exit, reason ->
      Logger.warning("CreatureManager unavailable for view sync: #{inspect(reason)}")
      []
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}) do
    :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
  end

  defp now, do: System.monotonic_time(:millisecond)

  # Build a movement packet for a creature that's already moving: the rest of its path from
  # where it is now (it is created there, `Zone.Creatures.view_diff/7`), through every point
  # still ahead. A waypoint patrol's path runs through every waypoint up to the next pause, a
  # whole lap for some captured patrols; a straight line to its end (or, past 80% of it,
  # nothing) left the client drawing the creature far from where the server had it (issue 1857).
  defp build_movement_packet(creature_state) do
    alias BezgelorCore.Movement

    ai = creature_state.ai
    guid = creature_state.entity.guid
    path = ai.movement_path
    speed = if ai.state == :patrol, do: ai.patrol_speed, else: ai.wander_speed

    # Calculate how much time has elapsed since movement started
    now = System.monotonic_time(:millisecond)
    elapsed = if ai.movement_start_time, do: now - ai.movement_start_time, else: 0
    duration = ai.movement_duration || 0

    # Done: the AI tick is about to start its next segment, which its viewers are sent.
    if duration > 0 and elapsed >= duration do
      []
    else
      adjusted_path =
        if elapsed > 0 and duration > 0,
          do: Movement.remaining_path(path, elapsed / duration),
          else: path

      # Only send if we have a valid path
      if length(adjusted_path) >= 2 do
        # Same commands as CreatureManager.broadcast_creature_movement, and the mode the others were told as it set out: that
        # of the way's first point, not of where it is by now.
        mode =
          if ai.state == :wandering,
            do: ServerEntityCreate.idle_mode(creature_state, hd(path)),
            else: ServerEntityCreate.route_mode(creature_state)

        data =
          CreatureMovement.encode(
            guid,
            CreatureMovement.path_commands(adjusted_path, speed, mode)
          )

        [{:server_entity_command, data}]
      else
        []
      end
    end
  end

  # The rest of a way its script, a chase or an evade sent it on (`:move`, `Zone.CreatureCombat`), from where it is now
  # at its pace and in the mode it was sent in. The way was sent once, to those who had the creature then: without this it stood still for who came
  # into view later, and jumped as its next move began. Not a scene's motion (`posed`: its rotation goes with it).
  defp move_packets(%{ai: %{state: :dead}}), do: []

  defp move_packets(%{
         entity: %{guid: guid},
         move: %{started_at: started, arrives_at: arrives, mode: mode} = move
       })
       when not is_map_key(move, :posed) do
    now = System.monotonic_time(:millisecond)
    path = Map.get(move, :points) || [move.from, move.to]
    length = BezgelorCore.Movement.path_length(path)

    with true <- now < arrives and arrives > started and length > 0,
         [_, _ | _] = ahead <-
           BezgelorCore.Movement.remaining_path(path, (now - started) / (arrives - started)) do
      speed = length * 1000 / (arrives - started)
      commands = CreatureMovement.path_commands(ahead, speed, mode)
      [{:server_entity_command, CreatureMovement.encode(guid, commands)}]
    else
      _ -> []
    end
  end

  defp move_packets(_creature_state), do: []

  @doc """
  A creature's lasting visual effects (BezgelorData.CreatureVisualEffects) as a ServerSpellVisualListAdd, `[]` when it has none:
  sent right after its create.
  """
  @spec visual_effects_packet(non_neg_integer(), non_neg_integer() | nil) :: [{atom(), binary()}]
  def visual_effects_packet(guid, creature_id),
    do: effects_packet(guid, BezgelorData.CreatureVisualEffects.get(creature_id))

  @doc "The VisualEffects `ids` that last on the unit from now on (ServerSpellVisualListAdd), `[]` for none."
  @spec effects_packet(non_neg_integer(), [non_neg_integer()]) :: [{atom(), binary()}]
  def effects_packet(_guid, []), do: []

  def effects_packet(guid, ids) do
    effects =
      for id <- ids,
          do: %{effect_id: visual_effect_handle(guid, id), unit_id: guid, visual_effect_id: id}

    packet = %BezgelorProtocol.Packets.World.ServerSpellVisualListAdd{effects: effects}
    {:ok, writer} = BezgelorProtocol.Packets.World.ServerSpellVisualListAdd.write(packet, PacketWriter.new())
    [{:server_spell_visual_list_add, PacketWriter.to_binary(writer)}]
  end

  @doc "The same effects taken off again (ServerSpellVisualEffectRemoveList), `[]` when it has none."
  @spec visual_effects_remove_packet(non_neg_integer(), non_neg_integer() | nil) :: [{atom(), binary()}]
  def visual_effects_remove_packet(guid, creature_id),
    do: effects_remove_packet(guid, BezgelorData.CreatureVisualEffects.get(creature_id))

  @doc "The VisualEffects `ids` of `effects_packet/2` taken off the unit, `[]` for none."
  @spec effects_remove_packet(non_neg_integer(), [non_neg_integer()]) :: [{atom(), binary()}]
  def effects_remove_packet(_guid, []), do: []

  def effects_remove_packet(guid, ids) do
    packet = %BezgelorProtocol.Packets.World.ServerSpellVisualEffectRemoveList{effect_ids: for(id <- ids, do: visual_effect_handle(guid, id))}
    {:ok, writer} = BezgelorProtocol.Packets.World.ServerSpellVisualEffectRemoveList.write(packet, PacketWriter.new())
    [{:server_spell_visual_effect_remove_list, PacketWriter.to_binary(writer)}]
  end

  # The handle is the same for the same unit and effect, so it can be named again later.
  defp visual_effect_handle(guid, visual_effect_id), do: :erlang.phash2({guid, visual_effect_id}, 0x7FFFFFFF)
end
