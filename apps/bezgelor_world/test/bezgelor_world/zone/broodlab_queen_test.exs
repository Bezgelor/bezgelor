defmodule BezgelorWorld.Zone.BroodlabQueenTest do
  @moduledoc """
  "Terminated!" (5696, Exo-Lab 79): the Terminite Queen (Creature2 33240) stands on a platform (33300, captured) behind
  the glass of the Broodlab, and the fail-safe burns her with eight flame jets (33241), four from above and four from the floor. No capture has her or the jets;
  `designed_scenery.json` places them as a recording of the quest shows. The jets show once the quest is achieved
  (visibility prerequisite 12091); the queen is there all the time, and the client itself changes her pose by the same
  prerequisite.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.MemoryStore

  @queen 33_240
  @jet 33_241
  @platform 33_300
  @terminated 5696
  @glass {-4826.0, -1199.0, -1826.0}
  @middle {-4765.2, -1197.4, -1845.8}

  defp placed(creature_id),
    do: Enum.filter(DesignedSpawns.for_world(22), &(&1.creature_id == creature_id))

  test "one queen and eight jets round her: four tilted down from above, four straight up from the floor" do
    assert [%{position: [qx, qy, qz], keep_height: true} = queen] = placed(@queen)
    refute Map.has_key?(queen, :mode)

    jets = placed(@jet)
    assert length(jets) == 8
    {above, below} = Enum.split_with(jets, fn %{position: [_, y, _]} -> y > qy end)
    assert {length(above), length(below)} == {4, 4}

    for %{position: [x, _, z], rotation: [yaw, pitch, _]} = jet <- jets do
      # In the Walk mode the client would hold a tilted unit upright.
      assert %{keep_height: true, mode: 3} = jet
      # The jet looks along (-sin yaw, -cos yaw): at the queen.
      {dx, dz} = {qx - x, qz - z}
      d = :math.sqrt(dx * dx + dz * dz)
      assert_in_delta -:math.sin(yaw), dx / d, 0.05
      assert_in_delta -:math.cos(yaw), dz / d, 0.05
      assert_in_delta pitch, if(jet in above, do: -1.0, else: 1.57), 0.1
    end
  end

  test "a tilted unit without a height of its own keeps the client's movement mode" do
    entry = %{
      "world_id" => 1,
      "creature_id" => 1,
      "position" => [0, 0, 0],
      "rotation" => [0, 0.5, 0]
    }

    assert %{1 => [plain]} = DesignedSpawns.parse(%{"spawns" => [entry]})
    refute Map.has_key?(plain, :mode)
  end

  test "a player at the glass sees the queen at once, and the jets when the quest is achieved" do
    id = 73_600 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 22, instance_id: 857_000 + System.unique_integer([:positive]))

    units = Instance.creatures_in_range(zone, @middle, 60.0, true)
    assert [queen] = Enum.filter(units, &(&1.entity.creature_id == @queen))
    jets = Enum.filter(units, &(&1.entity.creature_id == @jet))
    assert length(jets) == 8

    # (a captured Platform unit without a path; the queen stands on it, at the height the capture gives)
    assert [platform] = Enum.filter(units, &(&1.entity.creature_id == @platform))
    assert %{keep_height: true, entity_type: 11} = platform.spawn_def
    assert distance(platform.entity.position, queen.entity.position) < 0.1

    guid =
      enter(zone, connection(), id: id, position: @glass, character: [level: 9, faction_id: 166])

    hidden? = fn unit -> MapSet.member?(Instance.hidden_units(zone, guid), unit.entity.guid) end

    refute hidden?.(queen)
    assert Enum.all?(jets, hidden?)

    {:ok, _} = Instance.quest_command(zone, guid, {:add, @terminated})
    assert Enum.all?(jets, hidden?)

    {:ok, _} = Instance.quest_command(zone, guid, {:complete, @terminated})
    assert eventually(fn -> not Enum.any?(jets, hidden?) end, 3_000)
    refute hidden?.(queen)
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
