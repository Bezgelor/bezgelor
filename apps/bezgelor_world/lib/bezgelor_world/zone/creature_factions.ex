defmodule BezgelorWorld.Zone.CreatureFactions do
  @moduledoc """
  A creature under a timed FactionSet aura (Spell4Effects effectType 9, `faction_set` of
  `Spell.AuraEffects`) is of that Faction2 while the aura lasts: a turret short-circuited in Turret Short
  Circuit (29225) is an Exile's (171) for 15 s, a creature caught by the Capture Device (36212) is Friendly
  To All (219) for 30 s. Players have it from their auras (`Zone.PlayerAuras.faction/1`).

  Its viewers get ServerEntityFaction as it turns and as it turns back, and a player it is not hostile to any
  more leaves its threat list; with nobody left on it, it stops fighting where it stands
  (`CreatureCombat.stand_down/2`). The zone keeps the units turned in `state.aura_factions`, `%{guid =>
  %{own, set}}`, so a zone with none has nothing to do on its tick.

  A row with no duration is left to the quest that uses it, and a unit a kill step turned
  (`Zone.QuestFoes`) keeps that side.
  """

  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityFaction}
  alias BezgelorWorld.{CreatureViewers, Faction}
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  # Denial of Service (Soldier mission 2306, Wilderrun): its tool puts the mission's own targets on the Soldier's
  # side for 10 s, as long as its cooldown, and the mission counts the tool's hit and a kill (`Path.SwatTools`). Left out:
  # it has a row for each side (166 and 167), and which one holds is not read here.
  @left_out [41_663]

  @doc """
  An aura with a FactionSet landed on creature `guid`. `player_unit` gives a player guid's spell unit, or nil.
  `{:stood_down, state}` when the creature stopped fighting for it: its casts are to stop too.
  """
  @spec aura_applied(
          map(),
          non_neg_integer(),
          map(),
          (non_neg_integer() -> map() | nil),
          integer()
        ) ::
          map() | {:stood_down, map()}
  def aura_applied(state, guid, %{faction_set: faction}, player_unit, now)
      when is_integer(faction) do
    case state.zone_creatures.creatures[guid] do
      %{turned_from: _} ->
        state

      %{} = c ->
        if set_faction(c) == faction,
          do: turn(state, guid, c, faction, player_unit, now),
          else: state

      nil ->
        state
    end
  end

  def aura_applied(state, _guid, _aura, _player_unit, _now), do: state

  @doc """
  Units whose aura ended (its time, a removal, their death) take their own faction back, and one that stood
  down goes home. A side a quest or a script gave the unit in the meantime stays.
  """
  @spec tick(map(), integer()) :: map()
  def tick(%{aura_factions: turned} = state, now) when map_size(turned) > 0 do
    for {guid, entry} <- turned, reduce: state do
      state ->
        case state.zone_creatures.creatures[guid] do
          nil -> forget(state, guid)
          c -> check(state, guid, c, set_faction(c), entry, now)
        end
    end
  end

  def tick(state, _now), do: state

  @doc "The creature as it was before an aura turned it."
  @spec with_own_faction(map(), map()) :: map()
  def with_own_faction(state, c) do
    case state |> Map.get(:aura_factions, %{}) |> Map.get(c.entity.guid) do
      %{own: own} when not is_map_key(c, :turned_from) -> with_factions(c, own)
      _ -> c
    end
  end

  # Still under the aura that turned it.
  defp check(state, _guid, _c, faction, %{set: faction}, _now), do: state

  # The aura is over: a unit a quest turned since keeps that side and has its own to go back to.
  defp check(state, guid, %{turned_from: _}, nil, %{own: own}, _now) do
    cs = Creatures.update(state.zone_creatures, guid, &Map.put(&1, :turned_from, own))
    forget(%{state | zone_creatures: cs}, guid)
  end

  defp check(state, guid, c, nil, %{own: own, set: set}, now) do
    state = if shown_faction(c) == set, do: put_factions(state, guid, own), else: state
    cs = Creatures.update(state.zone_creatures, guid, &CreatureCombat.go_home(&1, now))
    forget(%{state | zone_creatures: cs}, guid)
  end

  # Another aura holds it now.
  defp check(state, _guid, %{turned_from: _}, _faction, _entry, _now), do: state

  defp check(state, guid, _c, faction, %{own: own}, _now) do
    state |> put_factions(guid, all(faction)) |> remember(guid, own, faction)
  end

  # The faction the creature's timed auras set (the newest's, as for a player), or nil. `expires_at` nil: a row
  # with no duration.
  defp set_faction(c) do
    c
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.filter(
      &(is_integer(&1[:faction_set]) and is_integer(&1[:expires_at]) and
          &1[:spell4_id] not in @left_out)
    )
    |> Enum.max_by(&Map.get(&1, :effect_unique_id, 0), fn -> %{} end)
    |> Map.get(:faction_set)
  end

  defp turn(state, guid, c, faction, player_unit, now) do
    spawn_def = Map.get(c, :spawn_def) || %{}

    own =
      case state |> Map.get(:aura_factions, %{}) |> Map.get(guid) do
        %{own: own} ->
          own

        nil ->
          %{
            faction1: spawn_def[:faction1],
            faction2: spawn_def[:faction2],
            entity: c.entity.faction
          }
      end

    state
    |> put_factions(guid, all(faction))
    |> remember(guid, own, faction)
    |> drop_friends(guid, player_unit, now)
  end

  defp all(faction), do: %{faction1: faction, faction2: faction, entity: faction}

  defp remember(state, guid, own, set),
    do:
      Map.put(
        state,
        :aura_factions,
        state |> Map.get(:aura_factions, %{}) |> Map.put(guid, %{own: own, set: set})
      )

  defp forget(state, guid), do: Map.update!(state, :aura_factions, &Map.delete(&1, guid))

  defp shown_faction(c), do: c |> ServerEntityCreate.creature_factions() |> elem(0)

  defp with_factions(c, %{faction1: faction1, faction2: faction2, entity: faction}) do
    spawn_def =
      Map.merge(Map.get(c, :spawn_def) || %{}, %{faction1: faction1, faction2: faction2})

    c |> Map.put(:spawn_def, spawn_def) |> Map.put(:entity, %{c.entity | faction: faction})
  end

  defp put_factions(state, guid, factions) do
    cs = Creatures.update(state.zone_creatures, guid, &with_factions(&1, factions))
    show(guid, shown_faction(cs.creatures[guid]))
    %{state | zone_creatures: cs}
  end

  defp show(guid, faction) do
    {:ok, writer} =
      ServerEntityFaction.write(
        %ServerEntityFaction{unit_id: guid, faction: faction},
        PacketWriter.new()
      )

    data = PacketWriter.to_binary(writer)

    for pid <- CreatureViewers.viewers(guid),
        do: Connection.send_packet(pid, ServerEntityFaction.opcode(), data)

    :ok
  end

  defp drop_friends(state, guid, player_unit, now) do
    case state.zone_creatures.creatures[guid] do
      %{ai: %{state: :combat, threat_table: threat}} = c ->
        unit = Unit.from_creature(c)
        foes = Map.filter(threat, fn {foe, _} -> foe?(player_unit.(foe), unit) end)

        if foes == %{},
          do: {:stood_down, update(state, guid, &CreatureCombat.stand_down(&1, now))},
          else: update(state, guid, &put_in(&1.ai.threat_table, foes))

      _ ->
        state
    end
  end

  defp update(state, guid, fun),
    do: %{state | zone_creatures: Creatures.update(state.zone_creatures, guid, fun)}

  # (a unit that is no player here, such as a pet, goes with its owner's fight: not a foe of its own)
  defp foe?(nil, _creature), do: false
  defp foe?(player, creature), do: Faction.units_hostile?(player, creature)
end
