defmodule BezgelorWorld.Zone.ScanTurnsTheUnitTest do
  @moduledoc """
  The buff of a scan (PathScientistCreatureInfo.spell4IdBuff00) that changes what its caster is belongs to the scanned
  unit. "BIOLOGY: Timber Raven" (PathMission 2226, Farside) casts "Domesticate Timber Raven" (Spell4 43453): a
  FactionSet to 219, friendly to all, until removed, and a DespawnUnit, both on the caster (Spell4Effects targetFlags 1).
  Cast by the scientist it made every creature friendly to the scientist, who could fight nothing any more (#4435).
  "ANALYSIS: Repurposed Bots" (1057, Crimson Isle): "Scan deactivated battlebots to turn them against the Exiles"
  (30955, a FactionSet for 45 s).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Paths, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.{MemoryStore, Scientist}

  @moduletag :path_missions

  @scientist 2
  @timber_raven 2226
  @domesticate 43_453
  @repurpose 30_955

  defp scientist_at(mission, creature, id, character) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, marker} = Store.get_world_location(Paths.mission(mission).worldLocation2Id00)
    {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(marker.worldId)
    centre = {marker.position0, marker.position1, marker.position2}

    place =
      defs
      |> Enum.filter(&(&1.creature_id == creature))
      |> Enum.map(&List.to_tuple(&1.position))
      |> Enum.min_by(&distance(&1, centre))

    zone =
      start_zone(
        world_id: marker.worldId,
        instance_id: 820_000 + System.unique_integer([:positive])
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: place,
        character:
          [active_path: @scientist, world_zone_id: marker.worldZoneId, level: 50] ++ character
      )

    _ = collect_packets(300)

    unit =
      eventually(fn -> zone |> creatures_of(creature, place, 40.0) |> nearest(place) end, 10_000)

    assert unit, "no creature #{creature} near #{inspect(place)}"
    {zone, guid, unit.entity.guid}
  end

  # (a second battlebot stands 34 m from the first: within the 40 m, beyond the scanbot's 30 m)
  defp nearest(creatures, place),
    do: Enum.min_by(creatures, &distance(&1.entity.position, place), fn -> nil end)

  defp scan(zone, guid, unit) do
    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    _ = await_packet(:server_path_scientist_scanbot_state, 30_000)
    Instance.set_target(zone, guid, unit)
    hold_scan(zone, guid)
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # The mission's count after a scan: the first update of it that has counted something.
  defp await_count(mission, timeout) do
    r = PacketReader.new(await_packet(:server_path_mission_update, timeout))
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, _completed, r} = PacketReader.read_bits(r, 1)
    {:ok, count, _} = PacketReader.read_bits(r, 32)
    if id == mission and count > 0, do: count, else: await_count(mission, timeout)
  end

  # (a player's auras come as a list, a creature's by the id of the effect)
  defp player_spells(zone, guid) do
    %{auras: auras} = Instance.spell_state(zone, guid)
    for %{spell4_id: id} <- auras, uniq: true, do: id
  end

  defp unit_spells(zone, unit) do
    case Instance.get_creature(zone, unit) do
      %{} = c -> for({_, %{spell4_id: id}} <- Map.get(c, :auras) || %{}, uniq: true, do: id)
      _ -> []
    end
  end

  test "a scanned Timber Raven counts and leaves, and the scientist's side stays their own" do
    {zone, guid, raven} = scientist_at(@timber_raven, 38_112, 9_104_435, [])
    scan(zone, guid, raven)
    assert await_count(@timber_raven, 60_000) > 0

    gone? = fn ->
      case Instance.get_creature(zone, raven) do
        %{ai: %{state: :dead}} -> true
        %{} -> false
        _ -> true
      end
    end

    assert eventually(gone?, 60_000), "the raven is still there"

    refute @domesticate in player_spells(zone, guid),
           "the scientist is domesticated"

    assert script_errors(zone) == []
  end

  test "a scientist who carries the raven's spell already is rid of it with the next arrival" do
    {zone, guid, _raven} = scientist_at(@timber_raven, 38_112, 9_104_437, [])
    here = GenServer.call(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), :get_state, 10_000)
    place = here.entities[guid].position

    Instance.cast_spell(zone, guid, %{
      spell4_id: @domesticate,
      target_id: guid,
      client_cast_id: 1
    })

    assert eventually(fn -> @domesticate in player_spells(zone, guid) end, 10_000),
           "the spell did not take"

    {:ok, _} = Instance.leave(zone, guid)

    again =
      enter(zone, connection(),
        id: 9_104_437,
        position: place,
        character: [active_path: @scientist, level: 50]
      )

    _ = collect_packets(300)
    refute @domesticate in player_spells(zone, again)
  end

  test "a scanned battlebot turns, not the scientist" do
    {zone, guid, bot} = scientist_at(1057, 38_162, 9_104_436, faction_id: 166, race: 12)
    scan(zone, guid, bot)

    assert eventually(fn -> @repurpose in unit_spells(zone, bot) end, 60_000),
           "the bot has not turned"

    refute @repurpose in player_spells(zone, guid),
           "the scientist has turned"

    assert script_errors(zone) == []
  end

  test "the spells the scanned unit casts are those that change their caster, every other one is the scientist's" do
    buffs =
      for %{spell4IdBuff00: spell} when spell > 0 <- Paths.rows(:scientist_creature_info),
          uniq: true,
          do: spell

    assert length(buffs) > 20

    own =
      for spell <- buffs,
          {:unit, ^spell, :unit} <- [Scientist.buff_cast(spell, :scientist, :unit)],
          do: spell

    assert Enum.sort(own) == [30_556, 30_955, 40_607, 41_451, 42_756, 43_453]

    for spell <- buffs -- own,
        do: assert({:scientist, _, _} = Scientist.buff_cast(spell, :scientist, :unit))

    # A heal aimed at a target stays the scientist's, on the scientist; the totem's shield is still replaced.
    assert Scientist.buff_cast(26_247, :scientist, :unit) == {:scientist, 26_247, :scientist}
    assert Scientist.buff_cast(34_686, :scientist, :unit) == {:scientist, 34_687, :scientist}
  end
end
