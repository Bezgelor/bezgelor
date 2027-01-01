defmodule BezgelorWorld.EldanEnigmaRelaysTest do
  @moduledoc """
  "ARCHAEOLOGY: Eldan Enigma" (Scientist ScanChecklist 1365, Levian Bay) needs as many Eldan
  Signal Relays to scan as its checklist counts (#1018).

  The mission's PathScientistCreatureInfo (303) has a checklistCount of 6, and a ScanChecklist
  counts one bit per scanned unit: a unit counts once, so the world needs six relays standing. Its
  map area is WorldLocation2 19383 (Security Hub Sigma, radius 220). The capture never saw that
  area (no creature of it stands there) and holds only the two relays (Creature2 26756) on its
  edge, so every player stopped at two of six (33%).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Paths, as: PathData
  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Path.Missions

  @eldan_enigma 1365
  @relay 26_756

  defp relays_in_area do
    mission = PathData.mission(@eldan_enigma)
    {:ok, wl} = Store.get_world_location(mission.worldLocation2Id00)
    centre = {wl.position0, wl.position1, wl.position2}
    world = wl.worldId

    {:ok, %{creature_spawns: captured}} = Store.get_creature_spawns(world)

    positions =
      for(s <- captured, s.creature_id == @relay, do: s.position) ++
        for s <- DesignedSpawns.for_world(world), s.creature_id == @relay, do: s.position

    for p <- positions, dist(to_tuple(p), centre) <= wl.radius, do: p
  end

  defp to_tuple({_, _, _} = p), do: p
  defp to_tuple([x, y, z]), do: {x, y, z}

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  test "Eldan Enigma counts the relays and needs six" do
    mission = PathData.mission(@eldan_enigma)
    assert Missions.needed_for(mission) == 6
    assert @relay in BezgelorWorld.Path.Scientist.targets(mission)
  end

  test "Security Hub Sigma stands as many Eldan Signal Relays as Eldan Enigma counts" do
    needed = Missions.needed_for(PathData.mission(@eldan_enigma))
    relays = relays_in_area()

    assert length(relays) >= needed,
           "#{length(relays)} relays stand in the mission's area, #{needed} needed"
  end

  # #3557: players scanned the four by the centre and found no other (66%). The client's map has four signal stations in
  # the hub, two in the west, where the capture has a relay on each, and two in the east, which were bare.
  test "each of the hub's four signal stations has its relay, bound to the station's prop" do
    {:ok, %{creature_spawns: captured}} = Store.get_creature_spawns(1387)
    relays = for s <- captured ++ DesignedSpawns.for_world(1387), s.creature_id == @relay, do: s

    for {prop, place} <- [
          {3_405_910_218_516, {-1967.026, -1060.464, -5956.163}},
          {4_024_385_509_140, {-1887.716, -1060.464, -5880.276}},
          {4_011_500_607_252, {-1645.097, -1060.464, -5880.327}},
          {4_032_975_443_732, {-1566.163, -1060.464, -5956.192}}
        ] do
      assert [relay] = Enum.filter(relays, &(Map.get(&1, :active_prop_id) == prop)), "station #{prop}"
      assert dist(to_tuple(relay.position), place) < 0.1
    end
  end

  test "no two relays stand within a metre of each other" do
    relays = Enum.map(relays_in_area(), &to_tuple/1)

    for {a, i} <- Enum.with_index(relays), {b, j} <- Enum.with_index(relays), i < j do
      assert dist(a, b) > 1.0
    end
  end
end
