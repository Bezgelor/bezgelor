defmodule BezgelorWorld.Scripts.EssentialReactorLasersTest do
  @moduledoc """
  "Lasers!" (achievement 3562), GitHub #4076: nothing counted the creatures the lasers of the Essential Reactor Room
  (Celestion, Exo-Site N22) killed. In the room as it is in world 51, with the scripts a live server binds.
  That a beam's circle hurts the room's machines is tested in `BezgelorWorld.Zone.HazardsTest`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Progress.{Achievements, Engine}
  alias BezgelorWorld.Script.Registry

  @lasers 3_562
  @beam 33_874
  @sentinel 33_969
  @room {2546.5, -1208.6, -1589.8}
  # The lab 300 m further down where the same beams run.
  @lab {2552.3, -1511.4, -1370.5}
  @buzzbing 34_099

  setup do
    scripts = for {module, args} <- Registry.lookup(:map, 51), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 51,
        instance_id: 810_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, zone: zone}
  end

  defp join(zone, id, at),
    do: enter(zone, connection(), id: id, position: at, character: [level: 13], health: 5_000_000)

  defp unit(zone, creature_id, at) do
    [%{entity: %{guid: guid}} | _] = creatures_of(zone, creature_id, at, 60.0)
    guid
  end

  # The player fights it, and `killer` strikes the last blow.
  defp kill(zone, foe, player, killer) do
    damage(zone, foe, player, 1)
    damage(zone, foe, killer, 10_000_000)
  end

  defp steps(zone), do: for({_script, {:award_step, guid, @lasers}} <- actions(zone), do: guid)

  test "a machine a beam kills is a step for the player who fought it", %{zone: zone} do
    player = join(zone, 71_001, @room)
    kill(zone, unit(zone, @sentinel, @room), player, unit(zone, @beam, @room))

    assert eventually(fn -> steps(zone) == [player] end, 3_000), "counted: #{inspect(steps(zone))}"
    assert script_errors(zone) == []
  end

  test "the player's own kill is none, nor one of the beams in the lab below", %{zone: zone} do
    player = join(zone, 71_001, @room)
    kill(zone, unit(zone, @sentinel, @room), player, player)

    below = join(zone, 71_002, @lab)
    kill(zone, unit(zone, @buzzbing, @lab), below, unit(zone, @beam, @lab))

    refute eventually(fn -> steps(zone) != [] end, 1_000)
    assert script_errors(zone) == []
  end

  test "five steps complete the achievement" do
    character = %{level: 13, race: 4, class: 4, faction_id: 167, active_path: 0, world_id: 51}
    saved = %{achievements: [], titles: [], active_title: 0, reputations: %{}}
    step = fn _, state -> state |> Engine.handle({:scripted_step, @lasers}, ~U[2026-12-28 00:00:00Z]) |> elem(0) end

    four = Enum.reduce(1..4, Engine.new(1, "Tester", character, saved), step)
    refute Achievements.completed?(four.achievements, @lasers)
    assert Achievements.completed?(step.(5, four).achievements, @lasers)
  end
end
