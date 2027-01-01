defmodule BezgelorWorld.Zone.EmissaryLairTest do
  @moduledoc """
  The Emissary (5263, Whitevale; GitHub #2880, #2181) through a running zone: a Special Agent Boyd's "Go to Avra's
  Lair?" (Spell4 40565, a client Yes/No) answered yes, the debriefing with Avra Darkos (21678) and the ways back, the
  pads (44594-44596) at the far end and Boyd inside the lair (21971) at the entrance.

  The three agents stand for each other (`ObjectiveRules.alternatives/1`): the quest opens after any one of three
  episodes, each with its own agent.

  A fourth Boyd (21969) has the same prompt for Escape from Junction Snowshadow (5112), which is handed in to Avra
  in the lair.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Scripts.AvrasLair
  alias BezgelorWorld.Stuck.{Chat, Cooldowns}
  alias BezgelorWorld.Zone.Instance

  @quest 5263
  # Creature2 and where a player stands: at Thermock Hold as in reports 2696 and 2772, then beside the two others.
  @thermock {21_688, {4642.0, -917.5, -834.8}}
  @locus_dawn {27_100, {5841.0, -929.9, -1147.4}}
  @snowfade {27_101, {5327.2, -953.1, -138.2}}
  # Escape from Junction Snowshadow (5112): its Boyd (21969), 3 m from the first one, at Thermock Hold
  @junction 5112
  @junction_boyd {21_969, {4642.0, -917.5, -834.8}}
  @avra {4404.067, -1066.733, -1183.603}
  # "Teleport to Thermock Hold"
  @pad {44_594, {4373.0, -1060.4, -1183.9}}
  # Boyd inside the lair, from the arrival marker (WorldLocation2 15903) a step towards him
  @boyd_inside {21_971, {4561.0, -1069.05, -1185.8}}

  setup do
    id = 73_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp save(id, objectives, quest \\ @quest),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp objectives(id, quest \\ @quest),
    do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])

  defp state(id, quest \\ @quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :state])

  defp arrive(id, at) do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 830_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, AvrasLair, nil}, {:creature, [21_678], AvrasLair.Avra, nil}]
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 24, faction_id: 167],
        health: 10_000
      )

    {zone, guid}
  end

  defp say_yes(id, {creature_id, at}) do
    {zone, guid} = arrive(id, at)
    assert [unit | _] = creatures_of(zone, creature_id, at, 10.0)
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      5_000 -> flunk("no spell start from #{creature_id}")
    end
  end

  # Avra is the player's own, and begins to speak as they come up to her (`BezgelorWorld.Scripts.AvrasLair`; the speech
  # itself: test/quest/avras_lair_test.exs). `{:met, guid}` is what comes with her last line.
  defp hear_avra_out(id) do
    {x, y, z} = @avra
    {zone, guid} = arrive(id, {x + 40.0, y, z})
    Instance.zone_entered(zone, guid, 1117)
    assert eventually(fn -> creatures_of(zone, 21_678, @avra, 5.0) != [] end, 4_000)
    for d <- 40..3//-1, do: Instance.player_moved(zone, guid, {x + d, y, z}, nil)
    {zone, guid}
  end

  defp last_line({zone, guid}) do
    trigger(zone, "AvrasLair", :on_timer, [{:met, guid}, nil])
    _ = Instance.info(zone)
    :ok
  end

  defp assert_moved_to(world_location) do
    {:ok, wl} = BezgelorData.Store.get_world_location(world_location)
    assert_receive {:teleport_to, %{world_id: 51, position: {x, y, z}}}, 12_000
    assert_in_delta x, wl.position0, 0.01
    assert_in_delta y, wl.position1, 0.01
    assert_in_delta z, wl.position2, 0.01
  end

  test "the three agents of The Emissary stand for each other, and no other step does" do
    assert ObjectiveRules.alternatives(7_652) == [7_653, 7_654]
    assert ObjectiveRules.alternatives(7_653) == [7_652, 7_654]
    assert ObjectiveRules.alternatives(7_654) == [7_652, 7_653]
    assert ObjectiveRules.alternatives(7_655) == []
  end

  for {name, agent} <- [
        {"Thermock Hold", @thermock},
        {"Locus Dawn", @locus_dawn},
        {"Snowfade Grounds", @snowfade}
      ] do
    test "the agent at #{name} alone: yes takes the player to the lair and opens the debriefing",
         %{id: id} do
      save(id, [0, 0, 0, 0, 0, 0])
      say_yes(id, unquote(Macro.escape(agent)))
      assert_moved_to(15_903)

      assert eventually(fn -> objectives(id) == [1, 1, 1, 0, 0, 0] end, 4_000),
             inspect(objectives(id))
    end
  end

  test "Escape from Junction Snowshadow: yes to its Boyd takes the player to the lair, ready to hand in to Avra",
       %{id: id} do
    save(id, [1, 1, 1, 0, 0], @junction)
    say_yes(id, @junction_boyd)
    assert_moved_to(15_903)

    # "Speak to Special Agent Boyd" (7767) was the last step.
    assert eventually(fn -> state(id, @junction) == 2 end, 4_000),
           inspect(objectives(id, @junction))
  end

  test "report 2772: all three agents done, yes at Thermock Hold still takes the player there", %{
    id: id
  } do
    save(id, [1, 1, 1, 0, 0, 0])
    say_yes(id, @thermock)
    assert_moved_to(15_903)
  end

  test "reports 3378, 3433: a quest saved with one agent done goes on with Avra", %{id: id} do
    save(id, [1, 0, 0, 0, 0, 0])
    {zone, guid} = hear_avra_out(id)
    assert_action(zone, {:say, {:spawned, {:avra, ^guid}}, _}, 15_000)
    last_line({zone, guid})

    assert eventually(fn -> Enum.take(objectives(id), 4) == [1, 1, 1, 1] end, 4_000),
           inspect(objectives(id))
  end

  test "a quest saved with one agent done shows all three done once it is loaded" do
    quest = %{id: @quest, state: 1, flags: 2, objectives: [0, 1, 0, 0, 0, 0], reset: nil}
    assert QuestLog.new([quest]).quests[@quest].objectives == [1, 1, 1, 0, 0, 0]

    none = %{quest | objectives: [0, 0, 0, 0, 0, 0]}
    assert QuestLog.new([none]).quests[@quest].objectives == [0, 0, 0, 0, 0, 0]
  end

  test "Avra does not count before any agent", %{id: id} do
    save(id, [0, 0, 0, 0, 0, 0])
    id |> hear_avra_out() |> last_line()
    Process.sleep(500)
    assert objectives(id) == [0, 0, 0, 0, 0, 0]
  end

  test "after Avra the Thermock Hold pad takes the player back and achieves the quest", %{id: id} do
    save(id, [1, 1, 1, 1, 0, 0])
    say_yes(id, @pad)
    assert_moved_to(15_882)
    assert eventually(fn -> state(id) == 2 end, 4_000), inspect(objectives(id))
  end

  test "report 3396: Boyd inside the lair takes a player out before the debriefing, and leaves the quest as it was",
       %{id: id} do
    save(id, [1, 0, 0, 0, 0, 0])
    say_yes(id, @boyd_inside)
    assert_moved_to(15_882)
    assert Enum.drop(objectives(id), 3) == [0, 0, 0]
    assert state(id) == 1
  end

  test "after Avra, leaving with Boyd inside the lair achieves the quest too", %{id: id} do
    save(id, [1, 1, 1, 1, 0, 0])
    say_yes(id, @boyd_inside)
    assert_moved_to(15_882)
    assert eventually(fn -> state(id) == 2 end, 4_000), inspect(objectives(id))
  end

  test "/c stuck inside the lair takes the player to a Holo-Crypt above ground", %{id: id} do
    previous = Application.get_env(:bezgelor_world, :stuck)
    Application.put_env(:bezgelor_world, :stuck, wait_ms: 1_000)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_world, :stuck, previous),
        else: Application.delete_env(:bezgelor_world, :stuck)

      Cooldowns.clear(id)
    end)

    Cooldowns.clear(id)
    save(id, [1, 0, 0, 0, 0, 0])
    {x, y, z} = @avra
    {{world_id, instance_id}, guid} = arrive(id, {x - 18.0, y + 6.0, z})

    session = %{
      in_world: true,
      entity_guid: guid,
      world_id: world_id,
      instance_id: instance_id,
      character_id: id
    }

    assert ["Hold still for 1 seconds" <> _, _] = Chat.run("", session, bind: nil)
    assert_receive {:teleport_to, %{world_id: 51, position: {to_x, to_y, to_z}} = to}, 6_000

    # The lair lies more than 100 units under Whitevale's ground (Thermock Hold: -917).
    assert to_y > y + 50.0, inspect(to)
    refute BezgelorData.ZoneMap.zone_at(51, {to_x, to_y, to_z}) == {:ok, 1117}, inspect(to)
    assert Enum.drop(objectives(id), 3) == [0, 0, 0]
    assert state(id) == 1
  end
end
