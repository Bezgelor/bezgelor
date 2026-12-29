defmodule BezgelorWorld.StormTheGatesHutsTest do
  @moduledoc """
  "Storm the Gates" (4670), objective 6540 "Use the rockets to destroy murgh huts in Mudraker Roost".
  The hut, Creature2 17332 "Q4670 - Murgh Hut", had no spawn in the captures, NexusForever or the
  client tables, so no hut stood in the Roost (client test 2026-12-11: "I don't see any huts"). Four
  are placed on the quest's four script units (Creature2 17333, WorldLocation2 12818), a guess
  (`designed_scenery.json`). Ten more script units stand on the huts of the client's own map inside the
  objective's area (GitHub #1735; `Quest.StormTheGatesMapHutsTest` shoots them).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DesignedSpawns

  @galeras 51
  @hut 17_332
  @script_unit 17_333

  test "four Murgh huts stand in the Mudraker Roost, each on a script unit of the quest" do
    spawns = DesignedSpawns.for_world(@galeras)
    huts = Enum.filter(spawns, &(&1.creature_id == @hut))
    units = for s <- script_units(spawns), not on_map_hut?(s), do: s.position

    assert length(huts) == 4
    assert Enum.all?(huts, &(&1[:quest_id] == 4670 and &1[:designed] == true))
    assert Enum.sort(Enum.map(huts, & &1.position)) == Enum.sort(units)
  end

  # The map draws these huts. A second one must not be drawn in or on it: no quest hut (17332) goes with such a
  # script unit, and the unit itself is drawn with Art/NPC/InvisibleMan (Creature2DisplayInfo 21780).
  test "a script unit on a hut of the map has the hut's hit radius, and nothing to draw" do
    spawns = DesignedSpawns.for_world(@galeras)
    huts = for s <- spawns, s.creature_id == @hut, do: s.position
    units = Enum.filter(script_units(spawns), &on_map_hut?/1)

    assert length(units) == 10

    for u <- units do
      assert u.hit_radius == 8.0
      assert u.display_info == 21_780
      assert Enum.all?(huts, &(distance(&1, u.position) > 50.0))
    end
  end

  defp script_units(spawns),
    do: Enum.filter(spawns, &(&1.creature_id == @script_unit and &1[:quest_id] == 4670))

  defp on_map_hut?(s), do: s.label =~ "on map prop"

  defp distance(p, q),
    do: p |> Enum.zip(q) |> Enum.map(fn {a, b} -> (a - b) ** 2 end) |> Enum.sum() |> :math.sqrt()

  # 6540 is ActivateTargetGroupChecklist (type 14): each hut's script unit needs a bit of its own, or the first
  # hut burned sets the bit of all four, and their visibility (prerequisite 26657 -> 26652: the unit's bit of
  # objective 2 not set) closes for the other three (the 1.2.4 test: 1/4, the rest burned but did not count).
  test "the script units of 6540 in Galeras have different checklist indices" do
    {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(@galeras)

    units =
      for d <- defs, d.creature_id == @script_unit, do: {d.position, d[:quest_checklist_idx]}

    assert length(units) == 14
    indices = Enum.map(units, &elem(&1, 1))
    assert Enum.all?(indices, &(&1 in 0..31)) and length(Enum.uniq(indices)) == 14, inspect(units)
  end
end
