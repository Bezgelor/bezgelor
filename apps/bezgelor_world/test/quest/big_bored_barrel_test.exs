defmodule BezgelorWorld.BigBoredBarrelTest do
  @moduledoc """
  GitHub #2082: "a creature next to the Big Bored Barrel stands inside the terrain". The barrel of "I Shall Call
  Her..." (7668, objective 14229, Creature2 38720, no capture) stood on the centre of its marker (WorldLocation2 49372,
  radius 70 m), 4.9 m from a captured Cinderskin Slitherer (37963). Jabbithole's users saw the barrel at five places
  round the Radiant Beta Down, none within 28 m of the centre: one stands on each (`jabbithole_quest_places.json`).

  GitHub #3885: the Exiles' quest of the same name (8058) had its barrel (40242) on the centre of the first of two marked
  areas, and players looked for it in the second.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DesignedSpawns

  @barrel 38_720
  @exile_barrel 40_242
  @clear 5.0

  test "a barrel stands on each place it was seen at, and none inside a captured unit" do
    barrels = for s <- DesignedSpawns.for_world(1061), s.creature_id == @barrel, do: s
    assert length(barrels) == 5
    {:ok, spawns} = BezgelorData.Store.get_creature_spawns(1061)

    for %{position: [x, _y, z], label: label} <- barrels do
      assert label =~ "Jabbithole"

      # At the marker's centre a task node stood 3.4 m away and a Cinderskin Slitherer 4.9 m.
      for %{creature_id: id, position: p} <- spawns.creature_spawns do
        {px, _py, pz} = pos(p)

        assert :math.sqrt((px - x) ** 2 + (pz - z) ** 2) > @clear,
               "unit #{id} beside the barrel at #{x}, #{z}"
      end
    end
  end

  test "each marked area of the Exiles' step has a barrel" do
    barrels =
      for s <- DesignedSpawns.for_world(1061), s.creature_id == @exile_barrel, do: s.position

    # WorldLocation2 49368 and 49369
    for {x, z, radius} <- [{587.65, 455.91, 130.0}, {775.58, 438.41, 80.0}] do
      assert Enum.any?(barrels, fn [a, _, c] ->
               :math.sqrt((a - x) ** 2 + (c - z) ** 2) < radius
             end)
    end
  end

  defp pos({x, y, z}), do: {x * 1.0, y * 1.0, z * 1.0}
  defp pos([x, y, z]), do: {x * 1.0, y * 1.0, z * 1.0}
end
