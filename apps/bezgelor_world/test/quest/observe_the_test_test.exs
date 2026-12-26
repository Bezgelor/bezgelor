defmodule BezgelorWorld.Quest.ObserveTheTestTest do
  @moduledoc """
  "Symptoms May Include" (7754) and "Reckless Research" (8077), Wilderrun (GitHub #3344: the forcefield was empty), as
  recordings of both on the retail servers show them (`BezgelorWorld.Scripts.ObserveTheTest`;
  docs/design/designed-values.md, "Observe the Test").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.ObserveTheTest

  @cure 58_797
  @moduletag timeout: 300_000

  @dominion %{
    quest: 7754,
    before: 7752,
    area: 2068,
    player: {2601.5, -776.2, -4284.3},
    field: {2607.71, -776.08, -4284.32},
    anton: 59_068,
    spawn: 59_079,
    talker: {39_374, 372_510},
    answer: {59_076, 561_863},
    scream: 561_563,
    after: [{59_076, 561_864}, {39_374, 561_562}],
    reconstructor: 39_272,
    deconstructor: 39_273
  }
  @exile %{
    quest: 8077,
    before: 8076,
    area: 2069,
    player: {2381.0, -790.1, -3995.0},
    field: {2385.42, -788.95, -3994.86},
    anton: 58_789,
    spawn: 58_810,
    talker: {58_942, 559_733},
    answer: {58_940, 560_438},
    scream: 560_396,
    after: [{58_940, 560_710}, {58_942, 560_716}],
    reconstructor: 40_260,
    deconstructor: 40_261
  }

  setup ctx do
    id = 78_400 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      if ctx[:no_zone],
        do: nil,
        else:
          start_zone(
            world_id: 22,
            instance_id: 872_000 + System.unique_integer([:positive]),
            scripts: [{:map, :all, ObserveTheTest, nil}],
            load_timeout: 240_000
          )

    {:ok, id: id, zone: zone}
  end

  for {name, side} <- [{"Symptoms May Include", @dominion}, {"Reckless Research", @exile}] do
    @tag side: side
    test "#{name}: Anton, the test, the Strain Spawns", %{side: s, zone: zone, id: id} = ctx do
      guid = at(ctx, [0, 0, 0, 0])
      {talker, first} = s.talker
      {answerer, second} = s.answer

      # He stands there from the start, and by the step's marker nothing is observed yet.
      assert sees(zone, guid, s.anton, s) == 1
      assert sees(zone, guid, s.spawn, s) == 0

      Instance.entity_interact(zone, guid, unit(zone, talker, s.field, 12.0))

      assert eventually(fn -> objectives(id, s) == [1, 0, 0, 0] end, 5_000),
             inspect(objectives(id, s))

      assert_action(zone, {:say, {:creature_id, ^talker}, {:text_id, ^first}})
      assert_action(zone, {:say, {:creature_id, ^answerer}, {:text_id, ^second}}, 7_000)

      # The burst's own timer is fired by hand, so that a slow zone cannot do it in between.
      hold_timers(zone, script(zone, "ObserveTheTest").id)
      use_unit(zone, guid, s.reconstructor, s)

      assert eventually(fn -> objectives(id, s) == [1, 1, 0, 0] end, 6_000),
             inspect(objectives(id, s))

      scream = s.scream
      assert_action(zone, {:say, _, {:text_id, ^scream}})
      quest = s.quest
      assert_action(zone, {:timer, {:observed, ^guid, ^quest}, 3_000})
      assert [_] = creatures_of(zone, @cure, s.field, 1.0)
      assert sees(zone, guid, s.anton, s) == 1
      assert sees(zone, guid, s.spawn, s) == 0

      trigger(zone, "ObserveTheTest", :on_timer, [{:observed, guid, s.quest}, nil])

      assert eventually(fn -> objectives(id, s) == [1, 1, 1, 0] end, 3_000),
             inspect(objectives(id, s))

      assert eventually(fn -> sees(zone, guid, s.spawn, s) == 4 end, 2_000)
      assert sees(zone, guid, s.anton, s) == 0
      trigger(zone, "ObserveTheTest", :on_timer, [{:over, guid, s.quest}, nil])
      assert eventually(fn -> creatures_of(zone, @cure, s.field, 5.0) == [] end, 2_000)

      for {{who, text}, ms} <- Enum.zip(s.after, [4_600, 10_600]),
          do: assert_action(zone, {:timer, {:line, ^guid, ^text}, ^ms, {^who, ^text}})

      release_timers(zone, script(zone, "ObserveTheTest").id)
      use_unit(zone, guid, s.deconstructor, s)
      assert eventually(fn -> state(id, s) == 2 end, 6_000), inspect(objectives(id, s))
      assert sees(zone, guid, s.spawn, s) == 4
      assert script_errors(zone) == []
    end
  end

  @tag side: @exile
  test "who comes back in the middle of the test observes it",
       %{side: s, zone: zone, id: id} = ctx do
    guid = at(ctx, [1, 1, 0, 0])
    quest = s.quest
    assert_action(zone, {:timer, {:observed, ^guid, ^quest}, 3_000})

    assert eventually(fn -> objectives(id, s) == [1, 1, 1, 0] end, 6_000),
           inspect(objectives(id, s))

    assert [_] = for({_, {:spawn, @cure, _, _}} = a <- actions(zone), do: a)
  end

  # They are back after the burst's moment and before the Strain Cure would have gone.
  @tag side: @exile
  test "who was away at the burst sees the test again", %{side: s, zone: zone, id: id} = ctx do
    hold_timers(zone, script(zone, "ObserveTheTest").id)
    guid = at(ctx, [1, 1, 0, 0])
    assert eventually(fn -> creatures_of(zone, @cure, s.field, 1.0) != [] end, 3_000)

    MemoryStore.save_quest(id, %{
      id: s.quest,
      state: 1,
      flags: 2,
      objectives: [1, 1, 0, 0],
      reset: nil
    })

    Instance.remove_entity(zone, guid)
    trigger(zone, "ObserveTheTest", :on_timer, [{:observed, guid, s.quest}, nil])
    assert eventually(fn -> creatures_of(zone, @cure, s.field, 1.0) == [] end, 2_000)

    back = at(ctx, [1, 1, 0, 0])
    assert eventually(fn -> creatures_of(zone, @cure, s.field, 1.0) != [] end, 3_000)
    trigger(zone, "ObserveTheTest", :on_timer, [{:observed, back, s.quest}, nil])

    assert eventually(fn -> objectives(id, s) == [1, 1, 1, 0] end, 3_000),
           inspect(objectives(id, s))
  end

  @tag side: @dominion
  test "a quest dropped in the middle of the test leaves nothing behind",
       %{side: s, zone: zone} = ctx do
    guid = at(ctx, [1, 1, 0, 0])
    assert eventually(fn -> creatures_of(zone, @cure, s.field, 1.0) != [] end, 3_000)
    Instance.quest_abandon(zone, guid, s.quest)
    assert eventually(fn -> creatures_of(zone, @cure, s.field, 5.0) == [] end, 2_000)
    quest = s.quest
    assert_action(zone, {:cancel_timer, {:observed, ^guid, ^quest}})

    for text <- [561_863, 561_864, 561_562],
        do: assert_action(zone, {:cancel_timer, {:line, ^guid, ^text}})

    assert script_errors(zone) == []
  end

  @tag side: @dominion
  test "who starts the test at once is not told to hurry; nobody can fight who is in the field",
       %{side: s, zone: zone} = ctx do
    guid = at(ctx, [1, 0, 0, 0])
    anton = unit(zone, s.anton, s.field, 2.0)
    damage(zone, anton, guid, 50)
    [creature] = creatures_of(zone, s.anton, s.field, 2.0)
    assert creature.entity.health == creature.entity.max_health

    held = %{passive: true, stationary: true, invulnerable: true, untargetable: true}
    assert [_, _, _, _] = spawns = creatures_of(zone, s.spawn, s.field, 3.0)
    for unit <- [creature | spawns], do: assert(unit.script_flags == held)

    # The Anton of "Side Effects" in the wilds is another matter.
    assert [wild] = creatures_of(zone, 58_789, {2085.3, -762.4, -4318.4}, 5.0)
    refute Map.get(wild, :script_flags, %{})[:untargetable]

    use_unit(zone, guid, s.reconstructor, s)
    {_, text} = s.answer
    assert_action(zone, {:cancel_timer, {:line, ^guid, ^text}}, 6_000)
  end

  # As in the recording, to the hand-in and after it.
  @tag side: @dominion
  test "the two panels stay in view once used",
       %{side: s, zone: {world, instance} = zone, id: id} = ctx do
    guid = at(ctx, [1, 0, 0, 0])
    use_unit(zone, guid, s.reconstructor, s)

    assert eventually(fn -> objectives(id, s) == [1, 1, 1, 0] end, 10_000),
           inspect(objectives(id, s))

    use_unit(zone, guid, s.deconstructor, s)
    assert eventually(fn -> state(id, s) == 2 end, 6_000), inspect(objectives(id, s))

    hidden =
      :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid]
      |> Map.get(:hidden_units, MapSet.new())

    for panel <- [s.reconstructor, s.deconstructor],
        do: refute(MapSet.member?(hidden, unit(zone, panel, s.field, 12.0)))
  end

  @tag :no_zone
  test "the live server binds the script" do
    alias BezgelorWorld.Script.Registry
    assert {ObserveTheTest, nil} in Registry.lookup(:map, 22)
    for id <- [18_060, 18_008], do: assert(Registry.owned_objective?(id))
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp at(%{side: s} = ctx, objectives) do
    MemoryStore.save_quest(ctx.id, %{id: s.before, state: 3, flags: 0, objectives: [], reset: nil})

    MemoryStore.save_quest(ctx.id, %{
      id: s.quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    guid = enter(ctx.zone, connection(), id: ctx.id, position: s.player, character: [level: 39])
    Instance.zone_entered(ctx.zone, guid, s.area)
    guid
  end

  defp use_unit(zone, guid, creature_id, s),
    do:
      Instance.activate_unit(
        zone,
        guid,
        unit(zone, creature_id, s.field, 12.0),
        :cast,
        System.unique_integer([:positive])
      )

  defp unit(zone, creature_id, near, range) do
    [creature | _] = creatures_of(zone, creature_id, near, range)
    creature.entity.guid
  end

  # How many of the creature in the forcefield the player's client is sent.
  defp sees({world, instance} = zone, guid, creature_id, s) do
    info = :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid]

    zone
    |> creatures_of(creature_id, s.field, 3.0)
    |> Enum.count(&(not MapSet.member?(info.gated_units, &1.entity.guid)))
  end

  defp objectives(id, s), do: get_in(MemoryStore.dump(id), [:quests, s.quest, :objectives])
  defp state(id, s), do: get_in(MemoryStore.dump(id), [:quests, s.quest, :state])
end
