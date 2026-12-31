defmodule BezgelorWorld.Zone.QuestFoes do
  @moduledoc """
  A zone's quest foes (`BezgelorWorld.Quest.Foes`): when a player's quest log comes to need a creature
  killed that the player cannot fight, the zone's live units of that creature turn to the hostile
  faction (`Quest.Foes.turned_faction/0`).

    * The unit's faction (its spawn definition, which ServerEntityCreate and the spell units read,
      and its entity) becomes 218 and its viewers get ServerEntityFaction (as a script's
      `set_faction`). It keeps what it had in `:turned_from`.
    * A unit within #{30} units of the player starts its fight with that player (the confrontation
      turns into the fight); one farther away aggroes like any hostile unit.
    * It stays turned until it dies, or until the script that turned it turns it back (`turn_back/2`).
      At its respawn it takes its own faction back (ServerEntityFaction again), unless a player in the
      zone still needs it turned.

  When: the player's quest log changes (`quests_changed/4`, from the zone's `update_quests`), the
  player enters the zone (`sync/2`), a script turns its own foes (`turn_on/3`), and a turned unit
  respawns (`respawned/2`). An activation changes the log like any other credit, so the units an earlier scan of the same creature held back
  turn as soon as the scan is done (`Quest.Foes.awaits_activation?/5`, "Outing the Mole" 7658).
  Every live unit of the creature in the zone turns, not only those near the player: the designed
  spawns these quests rely on are single units (Pyrius Octavian 51440). Designed
  (docs/design/designed-values.md, Quests).
  """

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityFaction}
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Progress.ReputationCache
  alias BezgelorWorld.Quest.Foes
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.Creatures

  @engage_range 30.0

  @doc "The player's quest log changed: turn what it now needs."
  @spec quests_changed(map(), non_neg_integer(), term(), term()) :: map()
  def quests_changed(state, _guid, same, same), do: state
  def quests_changed(state, guid, _old_log, _new_log), do: sync(state, guid)

  @doc "Turn the zone's live units that player `guid`'s quests need turned."
  @spec sync(map(), non_neg_integer()) :: map()
  def sync(state, guid) do
    with %{} = info <- Map.get(state.player_info, guid),
         wanted = Foes.wanted(Map.get(info, :quests)),
         true <- MapSet.size(wanted) > 0 do
      player = player_unit(state, guid, info)

      candidates =
        for c <- Creatures.list(state.zone_creatures),
            MapSet.member?(wanted, c.entity.creature_id) and turnable?(c),
            do: {c.entity.guid, faction_view(c)}

      # Most kill targets can be fought already: decide once per creature, faction and vendor flag.
      decisions =
        for {_, view} <- candidates, uniq: true, into: %{}, do: {view, Foes.turn?(player, view)}

      Enum.reduce(candidates, state, fn {unit, view}, state ->
        if decisions[view], do: turn(state, unit, guid, player), else: state
      end)
    else
      _ -> state
    end
  end

  @doc """
  A script turns the units `guids` on player `player_guid` (`{:turn_foes, who, player}` of `Script.Actions`), as the
  kill step does by itself for other quests. One that is turned already, or dead, is left as it is.
  """
  @spec turn_on(map(), [non_neg_integer()], non_neg_integer()) :: map()
  def turn_on(state, guids, player_guid) do
    case Map.get(state.player_info, player_guid) do
      %{} = info ->
        player = player_unit(state, player_guid, info)

        for guid <- guids,
            c = state.zone_creatures.creatures[guid],
            turnable?(c),
            reduce: state,
            do: (state -> turn(state, guid, player_guid, player))

      _ ->
        state
    end
  end

  @doc "The units `guids` a script turned take their own faction back (`{:turn_back, who}` of `Script.Actions`)."
  @spec turn_back(map(), [non_neg_integer()]) :: map()
  def turn_back(state, guids) do
    for guid <- guids, match?(%{turned_from: _}, state.zone_creatures.creatures[guid]), reduce: state do
      state -> restore(state, guid)
    end
  end

  @doc """
  Creature `guid` respawned: a turned unit takes its own faction back unless a player in the zone
  still needs it turned (then it stays hostile).
  """
  @spec respawned(map(), non_neg_integer()) :: map()
  def respawned(state, guid) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{turned_from: _} = c ->
        if still_wanted?(state, c), do: state, else: restore(state, guid)

      _ ->
        state
    end
  end

  # (a unit a script turned is wanted by no log: `Foes.wanted/1`)
  defp still_wanted?(state, c) do
    not Registry.scripted_turn?(c.entity.creature_id) and
      wanted_by_somebody?(state, c)
  end

  defp wanted_by_somebody?(state, c) do
    Enum.any?(state.player_info, fn {player_guid, info} ->
      MapSet.member?(Foes.wanted(Map.get(info, :quests)), c.entity.creature_id) and
        Foes.turn?(player_unit(state, player_guid, info), faction_view(restored(c)))
    end)
  end

  defp turn(state, guid, player_guid, player) do
    state = change_side(state, guid, Foes.turned_faction())

    if near?(state.zone_creatures.creatures[guid], player.position) do
      now = System.monotonic_time(:millisecond)
      cs = Creatures.enter_combat(state.zone_creatures, guid, player_guid, now)
      %{state | zone_creatures: cs}
    else
      state
    end
  end

  @doc """
  Unit `guid` takes faction `faction`, for everybody who sees it, and keeps what it had for its respawn (`respawned/2`). It
  starts no fight by this alone (`BezgelorWorld.Zone.EventFoes`, a public event's foes, turn so).
  """
  @spec change_side(map(), non_neg_integer(), non_neg_integer()) :: map()
  def change_side(state, guid, faction) do
    cs =
      Creatures.update(state.zone_creatures, guid, fn c ->
        spawn_def = Map.get(c, :spawn_def) || %{}

        c
        |> Map.put(:turned_from, %{
          faction1: spawn_def[:faction1],
          faction2: spawn_def[:faction2],
          entity: c.entity.faction
        })
        |> Map.put(:spawn_def, Map.merge(spawn_def, %{faction1: faction, faction2: faction}))
        |> Map.put(:entity, %{c.entity | faction: faction})
      end)

    to_viewers(guid, %ServerEntityFaction{unit_id: guid, faction: faction})
    %{state | zone_creatures: cs}
  end

  defp restore(state, guid) do
    cs = Creatures.update(state.zone_creatures, guid, &restored/1)

    {faction, _} =
      BezgelorProtocol.Packets.World.ServerEntityCreate.creature_factions(cs.creatures[guid])

    to_viewers(guid, %ServerEntityFaction{unit_id: guid, faction: faction})
    %{state | zone_creatures: cs}
  end

  # The unit as it was before it turned.
  defp restored(%{turned_from: from} = c) do
    spawn_def = Map.get(c, :spawn_def) || %{}

    c
    |> Map.delete(:turned_from)
    |> Map.put(
      :spawn_def,
      Map.merge(spawn_def, %{faction1: from.faction1, faction2: from.faction2})
    )
    |> Map.put(:entity, %{c.entity | faction: from.entity})
  end

  defp restored(c), do: c

  @doc "What `Faction.units_hostile?/2` and `Faction.service_npc?/1` read of a creature (as `Spell.Unit` has it)."
  @spec faction_view(map()) :: map()
  def faction_view(c) do
    {faction, _} = ServerEntityCreate.creature_factions(c)

    %{
      faction: faction,
      creature_id: c.entity.creature_id,
      vendor?: (Map.get(c, :spawn_def) || %{})[:vendor] == true
    }
  end

  @doc "Can the creature be turned: it lives and has not turned yet."
  @spec turnable?(map()) :: boolean()
  def turnable?(c), do: alive?(c) and not Map.has_key?(c, :turned_from)

  defp alive?(%{ai: %{state: :dead}}), do: false
  defp alive?(c), do: not Map.get(c, :despawned, false)

  defp near?(%{entity: %{position: {x, y, z}}}, {px, py, pz}),
    do: :math.sqrt((x - px) ** 2 + (y - py) ** 2 + (z - pz) ** 2) <= @engage_range

  defp near?(_c, _position), do: false

  # What `Faction.units_hostile?/2` reads of the player: faction, reputation, and the position for
  # the engage range.
  defp player_unit(state, guid, info) do
    character = Map.get(info, :character) || %{}
    entity = Map.get(state.entities, guid)

    %{
      guid: guid,
      type: :player,
      faction: Map.get(character, :faction_id) || 166,
      reputation: ReputationCache.get(Map.get(character, :id)),
      position: entity && entity.position
    }
  end

  defp to_viewers(guid, %module{} = packet) do
    case CreatureViewers.viewers(guid) do
      [] ->
        :ok

      viewers ->
        {:ok, writer} = module.write(packet, PacketWriter.new())
        data = PacketWriter.to_binary(writer)
        Enum.each(viewers, &BezgelorProtocol.Connection.send_packet(&1, module.opcode(), data))
    end
  end
end
