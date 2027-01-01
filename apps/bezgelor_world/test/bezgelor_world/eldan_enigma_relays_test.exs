defmodule BezgelorWorld.EldanEnigmaRelaysTest do
  @moduledoc """
  "ARCHAEOLOGY: Eldan Enigma" (Scientist ScanChecklist 1365, Levian Bay) needs as many Eldan
  Signal Relays to scan as its checklist counts (#1018).

  The mission's PathScientistCreatureInfo (303) has a checklistCount of 6, and a ScanChecklist
  counts one bit per scanned unit: a unit counts once, so the world needs six relays standing. Its
  map area is WorldLocation2 19383 (Security Hub Sigma, radius 220). The capture never saw that
  area (no creature of it stands there) and holds only the two relays (Creature2 26756) on its
  edge, so every player stopped at two of six (33%).

  The relays stand where the Jabbithole archive saw them, most of them on a relay of the client's map. Four once stood
  round the middle of the area, one of them inside the machine there, out of a scanbot's reach (#3807).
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

  test "no relay stands in or round the machine in the middle of the hub" do
    {:ok, wl} = Store.get_world_location(PathData.mission(@eldan_enigma).worldLocation2Id00)

    for p <- relays_in_area() do
      assert dist(to_tuple(p), {wl.position0, wl.position1, wl.position2}) > 50.0,
             "a relay at #{inspect(p)}"
    end
  end

  # The relays of the client's map (prp_playerpaths_scientist_commstation_000) where players saw one, by prop id.
  test "the relays of the client's map are units" do
    props = [
      4_011_500_607_252,
      4_032_975_443_732,
      18_159_122_880_277,
      18_189_187_651_349,
      18_193_482_618_645,
      3_783_867_314_128,
      4_054_450_253_776,
      4_067_335_155_664
    ]

    bound =
      for s <- DesignedSpawns.for_world(1387),
          s.creature_id == @relay,
          prop = s[:active_prop_id],
          do: prop

    assert Enum.sort(bound) == Enum.sort(props)
  end

  test "no two relays stand within a metre of each other" do
    relays = Enum.map(relays_in_area(), &to_tuple/1)

    for {a, i} <- Enum.with_index(relays), {b, j} <- Enum.with_index(relays), i < j do
      assert dist(a, b) > 1.0
    end
  end
end
