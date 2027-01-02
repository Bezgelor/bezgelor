defmodule BezgelorWorld.Quest.RocketJumpTest do
  @moduledoc """
  "Cat Burglary" (7627, Algoroc, Rockridge Hollow; GitHub #4449): "Use the rocket pack to reach Stolen Food". The pack
  (Spell4 40518 "q7627 - rocket jump") had no button, so the food on the plateaus could not be reached. It is the
  ability of that step: it flies the player to the place they aim at, and each food they take does the step.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}

  @quest 7627
  @step 13_900
  @jump 40_518
  @food 37_406
  @rockridge_hollow 27
  @thayd 122

  # Food on a plateau, and the ground 10 m away and 10 m under it.
  @plateau {3524.3, -904.3, -3494.5}
  @below {3534.3, -914.5, -3494.5}

  test "the pack is on the step's line until five foods are taken" do
    log = &QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [&1], reset: nil}])

    assert Abilities.wanted(log.(0)) == MapSet.new([{@jump, @step}])
    assert Abilities.wanted(log.(4)) == MapSet.new([{@jump, @step}])
    assert Abilities.wanted(log.(5)) == MapSet.new()
  end

  test "it works in Rockridge Hollow only, where all the food is" do
    assert Abilities.fires_in?(@jump, @rockridge_hollow)
    for area <- [@thayd, 455, nil], do: refute(Abilities.fires_in?(@jump, area))
  end

  test "a jump flies the player onto the plateau and does no step; the food there does" do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 845_000 + System.unique_integer([:positive]),
        load_timeout: 240_000
      )

    {id, guid} = player(zone)
    assert [%{entity: %{guid: food}} | _] = creatures_of(zone, @food, @plateau, 3.0)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @jump,
      target_id: 0,
      client_cast_id: 1,
      ground_position: @plateau
    })

    assert eventually(fn -> distance(position(zone, guid), @plateau) < 3.0 end, 5_000),
           "the player is at #{inspect(position(zone, guid))}, not on the plateau"

    assert objectives(id) == [0]

    # (the flight takes 2 s)
    collect_packets_for(2_500)
    Instance.player_moved(zone, guid, @plateau, nil)
    Instance.activate_unit(zone, guid, food, :cast, 2)
    assert eventually(fn -> objectives(id) == [1] end, 8_000)
  end

  defp player(zone) do
    id = 79_500 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

    guid =
      enter(zone, connection(),
        id: id,
        position: @below,
        health: 100_000,
        character: [level: 11, world_zone_id: @rockridge_hollow]
      )

    {id, guid}
  end

  defp objectives(id), do: get_in(MemoryStore.dump(id), [:quests, @quest]).objectives

  defp position({world, instance}, guid),
    do:
      :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance))).entities[guid].position

  defp distance({x, y, z}, {a, b, c}), do: :math.sqrt((x - a) ** 2 + (y - b) ** 2 + (z - c) ** 2)
end
