defmodule BezgelorWorld.Quest.GottaBounceTest do
  @moduledoc """
  Gotta Bounce (6385 Exile, 8027 Dominion; GitHub #3227): "Jump on the Airshroom to reach the ledge above you". The
  captured Airshrooms of Wilderrun (Creature2 28417 and 28047, Platform units) stand in the zone, throw whoever lands
  on the middle of the cap up with their own spell (32685), and the launch does the step; a press of the mushroom,
  which also gives the quest, does not. As in two retail recordings (docs/design/designed-values.md, "Airshrooms and
  Jumpshrooms").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Zone.SpeedPads

  @moduletag timeout: 300_000

  @giver 28_417
  @airshroom 28_047
  @launch 32_685
  @exile {6385, 9811, [level: 35, faction_id: 167], {2365.911, -762.5942, -2384.176}}
  @dominion {8027, 14_506, [level: 35, faction_id: 166], {1239.0, -760.3341, -2443.95}}
  # The top of the cap over the unit's place (the mesh's bounds).
  @cap 2.9
  @wait 20_000

  describe "the data" do
    test "the step names the Airshroom's launch spell, and only the two steps of the quest are such steps" do
      steps =
        for row <- Store.list(:quest_objectives),
            objective = %{
              id: row[:ID] || row.id,
              type: row.type,
              data: row.data,
              target_group: row.targetGroupIdRewardPane
            },
            ObjectiveRules.launch_step?(objective, row.data),
            do: objective.id

      assert Enum.sort(steps) == [9811, 14_506]
    end

    test "a use of the mushroom does not match the step, whatever the use" do
      objective = %{id: 9811, type: 5, data: @launch, target_group: 8872, flags: 0, count: 1}
      groups = BezgelorWorld.Quest.Relations.target_groups(@giver)
      assert 8872 in groups

      for kind <- [:activate, :interact, :kill],
          do: refute(ObjectiveRules.matches?(objective, {kind, @giver}, groups))
    end

    test "every mushroom launches with the spell of its own tag" do
      for {creature, spell} <- [
            {@giver, @launch},
            {@airshroom, @launch},
            {37_703, 40_649},
            {37_681, 40_649},
            {51_462, 52_236},
            {70_184, 79_488}
          ] do
        assert %{spell4_id: ^spell, on_foot: true} = SpeedPads.record(creature)
        assert SpeedPads.again_ms(spell) == 2_500
      end
    end
  end

  test "/c tp and /c why know the mushroom and what the step counts" do
    alias BezgelorWorld.TeleportShortcuts

    for {quest, _objective, character, at} <- [@exile, @dominion] do
      me = %{world_id: 22, position: at, faction_id: character[:faction_id]}

      assert {:ok, %{world_id: 22, position: place}} =
               TeleportShortcuts.place_of(quest, :giver, me)

      assert abs(elem(place, 0) - elem(at, 0)) < 5.0

      {:ok, %{objectives: [step]}} = BezgelorWorld.Quest.Info.get(quest)
      assert TeleportShortcuts.objective_creatures(step) == [@giver]

      session = %{world_id: 22, entity: %{position: at}}
      assert {:go, %{position: named}, _, _} = TeleportShortcuts.run(["npc", "Airshroom"], session)
      assert abs(elem(named, 0) - elem(at, 0)) < 5.0

      open = BezgelorWorld.WhyFixtures.log([{quest, QuestLog.state(:accepted), 0}])
      why = BezgelorWorld.Why.Objective.explain(quest, 0, BezgelorWorld.WhyFixtures.snap(%{level: 35, log: open}))
      assert inspect(why) =~ "throws you up: Airshroom"
    end
  end

  test "the captured Airshrooms stand in Wilderrun, and nothing else beside the quest's" do
    zone = start_zone(world_id: 22, instance_id: instance())
    {_, _, _, exile_at} = @exile
    {_, _, _, dominion_at} = @dominion

    assert eventually(fn -> creatures_of(zone, @giver, exile_at, 5.0) != [] end, @wait)
    assert [_] = creatures_of(zone, @giver, exile_at, 20.0)
    assert [%{entity: %{position: {_, y, _}}}] = creatures_of(zone, @giver, dominion_at, 20.0)
    assert_in_delta y, -760.33, 0.01
    assert length(creatures_of(zone, @giver, dominion_at, 5_000.0)) == 5
    assert length(creatures_of(zone, @airshroom, dominion_at, 5_000.0)) == 33
    # Creature2 32685, a foe of Celestion that has the number of the launch spell.
    assert creatures_of(zone, 32_685, dominion_at, 5_000.0) == []
  end

  for {name, quest} <- [exile: @exile, dominion: @dominion] do
    test "#{name}: a press does nothing, the rim does not launch, the middle of the cap does and does the step" do
      {quest, _objective, character, {x, y, z} = at} = unquote(Macro.escape(quest))
      id = 76_000 + System.unique_integer([:positive])
      on_exit(fn -> MemoryStore.reset(id) end)
      save_step(id, quest)
      {zone, guid, shroom} = arrive(id, character, {x - 8.0, y + 0.4, z}, at)

      Instance.entity_interact(zone, guid, shroom)
      Instance.activate_unit(zone, guid, shroom, :plain, 1)
      assert launches(700) == []
      assert step_count(id, quest) == 0

      # On the rim, 2.6 m from the middle and lower than the top.
      Instance.player_moved(zone, guid, {x - 2.6, y + 1.9, z}, nil)
      assert launches(700) == []
      assert step_count(id, quest) == 0

      Instance.player_moved(zone, guid, {x - 0.7, y + @cap, z}, nil)
      assert {guid, @launch} in launches(@wait)
      assert eventually(fn -> step_count(id, quest) == 1 end, 3_000)
      assert eventually(fn -> quest_state(id, quest) == QuestLog.state(:achieved) end, 3_000)
    end
  end

  test "a player on the cap sends places relative to the mushroom, and the zone reads them as its own" do
    zone = start_zone(world_id: 22, instance_id: instance())
    {_, _, _, {x, y, z} = at} = @dominion
    assert eventually(fn -> creatures_of(zone, @giver, at, 5.0) != [] end, @wait)
    [%{entity: %{guid: shroom}}] = creatures_of(zone, @giver, at, 5.0)

    assert {:ok, {px, py, pz}} = Instance.platform_to_world(zone, shroom, {0.0, @cap, 0.0})
    assert_in_delta px, x, 0.01
    assert_in_delta py, y + @cap, 0.01
    assert_in_delta pz, z, 0.01

    # Beside the middle of a turned one (yaw 0.9555), the offset is turned with it.
    turned = {2188.04, -782.8679, -3041.607}
    [%{entity: %{guid: shroom}}] = creatures_of(zone, @airshroom, turned, 1.0)
    assert {:ok, {px, py, pz}} = Instance.platform_to_world(zone, shroom, {1.0, @cap, 0.0})
    assert_in_delta px, 2188.617, 0.01
    assert_in_delta py, -779.968, 0.01
    assert_in_delta pz, -3042.424, 0.01

    # A unit that is no platform has no such places.
    [%{entity: %{guid: foe}} | _] = creatures_of(zone, 27_506, at, 60.0)
    assert Instance.platform_to_world(zone, foe, {0.0, 0.0, 0.0}) == :error
  end

  test "on a leaning Airshroom the trigger is where the server places a player on the middle of the cap" do
    zone = start_zone(world_id: 22, instance_id: instance())
    # The one that leans the most: pitch -0.360, roll 0.154.
    leaning = {2280.738, -685.7266, -4506.21}
    assert eventually(fn -> creatures_of(zone, @airshroom, leaning, 1.0) != [] end, @wait)
    [%{entity: %{guid: shroom}}] = creatures_of(zone, @airshroom, leaning, 1.0)

    pads = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1))).speed_pads
    %{position: {x, y, z}} = Enum.find(pads, &(&1.guid == shroom))
    assert {:ok, {px, py, pz}} = Instance.platform_to_world(zone, shroom, {0.0, @cap, 0.0})
    assert_in_delta px, x, 0.01
    assert_in_delta py, y, 0.01
    assert_in_delta pz, z, 0.01
  end

  test "the player who falls back on the cap is thrown again" do
    id = 76_000 + System.unique_integer([:positive])
    {_, _, character, {x, y, z} = at} = @dominion
    {zone, guid, _shroom} = arrive(id, character, {x - 8.0, y + 0.4, z}, at)

    Instance.player_moved(zone, guid, {x - 0.7, y + @cap, z}, nil)
    assert {guid, @launch} in launches(@wait)
    # The steps of the same landing, read more than two seconds late: no second launch in mid-air.
    launched_ago(zone, guid, 2_200)
    Instance.player_moved(zone, guid, {x - 0.6, y + @cap + 0.1, z}, nil)
    Instance.player_moved(zone, guid, {x - 0.6, y + 30.0, z}, nil)
    assert launches(300) == []
    # Nor for one who left the cap and was back on it meanwhile.
    launched_ago(zone, guid, 1_100)
    Instance.player_moved(zone, guid, {x - 0.6, y + @cap, z}, nil)
    assert launches(300) == []

    # Back from above, still inside the 7 s of low gravity.
    Instance.player_moved(zone, guid, {x - 0.6, y + 30.0, z}, nil)
    launched_ago(zone, guid, 2_600)
    Instance.player_moved(zone, guid, {x - 0.5, y + @cap, z}, nil)
    assert {guid, @launch} in launches(@wait)
  end

  # The ways up that Wilderrun's other quests take over the Airshrooms: from cap to cap to the step's place.
  # Finishing the Job (6407, 6408): "Use Airshrooms to reach the Ship Wreckage" (9845, 9846: WorldLocation2 44714).
  # Hidden Heights (6555): "Find a way up to Hunter's Hideaway" (10176: 23131), as in a retail recording.
  for {quest, caps, goal} <- [
        {6407, [{2596.506, -768.2855, -2686.738}, {2628.605, -726.2165, -2712.228}], 44_714},
        {6555,
         [
           {2310.069, -753.4726, -2480.361},
           {2283.871, -736.0223, -2481.976},
           {2272.42, -698.5023, -2474.24}
         ], 23_131}
      ] do
    test "quest #{quest}: each cap throws high and long enough to reach the next one and the step's place" do
      zone = start_zone(world_id: 22, instance_id: instance())
      caps = unquote(Macro.escape(caps))
      assert eventually(fn -> creatures_of(zone, @airshroom, hd(caps), 5.0) != [] end, @wait)
      for cap <- caps, do: assert([_] = creatures_of(zone, @airshroom, cap, 1.0))
      {:ok, goal} = Store.get(:world_locations, unquote(goal))

      for [{x1, y1, z1}, {x2, y2, z2}] <-
            Enum.chunk_every(
              caps ++ [{goal.position0, goal.position1, goal.position2}],
              2,
              1,
              :discard
            ) do
        rise = y2 - y1

        # The client's jump of the row's arc at its gravity of 32, then the spell's own gravity, at its share of a run of 7.
        spell = SpeedPads.record(@airshroom).spell4_id
        fall = 32.0 * modifier(spell, 130)
        apex = arc(spell) * 32.0 / fall
        assert apex > rise
        aloft = :math.sqrt(2 * apex / fall) + :math.sqrt(2 * (apex - rise) / fall)
        assert aloft * 7.0 * modifier(spell, 100) > :math.sqrt((x2 - x1) ** 2 + (z2 - z1) ** 2)
      end
    end
  end

  # -- helpers ----------------------------------------------------------------------

  # The arc of the spell's kind 11 row, metres (dataBits06, a float).
  defp arc(spell) do
    bits =
      Enum.find_value(
        Store.get_spell4_effects(spell),
        &(&1.effectType == 3 and &1.dataBits00 == 11 and &1.dataBits06)
      )

    <<arc::float-32>> = <<bits::32>>
    arc
  end

  defp modifier(spell, property) do
    Enum.find_value(Store.get_spell4_effects(spell), fn effect ->
      case BezgelorWorld.Spell.PropertyModifiers.from_effect(effect) do
        %{property: ^property, percentage: percentage} -> percentage
        _ -> nil
      end
    end)
  end

  defp instance, do: 870_000 + System.unique_integer([:positive])

  defp arrive(id, character, position, at) do
    zone = start_zone(world_id: 22, instance_id: instance())

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: character,
        health: 1_000_000
      )

    assert eventually(fn -> creatures_of(zone, @giver, at, 5.0) != [] end, @wait)
    [%{entity: %{guid: shroom}}] = creatures_of(zone, @giver, at, 5.0)
    trace_rows(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))
    collect_packets(300)
    {zone, guid, shroom}
  end

  # The player's last launch was `ms` ago: set in the zone's record instead of slept through, so a slow machine tells
  # the same.
  defp launched_ago(zone, guid, ms) do
    :sys.replace_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), fn state ->
      until = System.monotonic_time(:millisecond) + SpeedPads.cooldown(@launch) - ms
      update_in(state.player_info[guid][:speed_pads], &Map.new(&1, fn {pad, _} -> {pad, until} end))
    end)
  end

  defp save_step(id, quest) do
    MemoryStore.save_quest(id, %{
      id: quest,
      state: QuestLog.state(:accepted),
      flags: 0,
      objectives: [0],
      checklist: %{},
      reset: nil
    })
  end

  defp saved(id, quest), do: id |> MemoryStore.dump() |> Map.get(:quests, %{}) |> Map.get(quest)
  defp step_count(id, quest), do: with(%{objectives: [count | _]} <- saved(id, quest), do: count)
  defp quest_state(id, quest), do: with(%{state: state} <- saved(id, quest), do: state)

  defp trace_rows(pid) do
    {:module, _} = Code.ensure_loaded(SupportEffects)
    forced_move = [3 | List.duplicate(:_, 8)]
    :erlang.trace_pattern({SupportEffects, :apply, 9}, [{forced_move, [], [{:return_trace}]}], [])
    :erlang.trace(pid, true, [:call])
    on_exit(fn -> :erlang.trace_pattern({SupportEffects, :apply, 9}, false, []) end)
  end

  # The kind 11 rows listed next, as `{unit, spell}`: of the first cast that has one, or none within `ms`.
  defp launches(ms) do
    receive do
      {:trace, _, :return_from, {SupportEffects, :apply, 9}, {targets, _, _}} ->
        case rows(targets) do
          [] -> launches(ms)
          rows -> rows
        end

      {:trace, _, :call, _} ->
        launches(ms)
    after
      ms -> []
    end
  end

  defp rows(targets) do
    for %{unit: %{guid: unit}, effects: effects} <- targets,
        %{entry: %{effectType: 3, dataBits00: 11, spellId: spell}} <- effects,
        do: {unit, spell}
  end
end
