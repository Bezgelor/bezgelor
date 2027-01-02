defmodule BezgelorWorld.Quest.ReportedMissingUnitsTest do
  @moduledoc """
  Player reports of a quest unit that was not there (GitHub #1141, #1150, #1152, #1154, #1155, #1158, #1166,
  #1214), each in the report's own world with its own spawns: the unit is in the view of a player on that step
  (`CreatureView`, with the units the zone hides from that quest state left out), and using it, killing it or
  handing in to it moves the quest.

  Not covered here: what the client draws and which packet its prompt sends.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.Path.MemoryStore, as: PathStore
  alias BezgelorWorld.Quest.MemoryStore

  @exile 167
  @dominion 166

  describe "Malgrave" do
    test "Yatish's Ultimatum (7404): Marshal Yatish is at the bridge crossing and takes the hand-in" do
      bridge = {2293.9, -803.8, 3059.3}
      # (the step before, planting the banner, is a holdout: yatishs_ultimatum_test.exs)
      p = on_quest(1061, 7404, [1, 0], {2250.0, -790.0, 3060.0}, @dominion, 45)

      step(p, bridge)
      assert state(p) == 2

      assert [yatish] = in_view(p, 35_877, bridge)
      assert distance(yatish.entity.position, bridge) < 5.0
      hand_in(p, false)
    end

    test "The Sound of Judgment (7412): the horn is used, Broodlord Morkhel is there and his death counts" do
      horn_at = {2047.0, -675.0, 3277.0}
      p = on_quest(1061, 7412, [0, 0], horn_at, @dominion, 45)

      assert [horn] = in_view(p, 36_624, horn_at)
      use_unit(p, horn)
      assert eventually(fn -> progress(p) == [1, 0] end, 10_000)

      # Where the report was filed: 25 m from him.
      reported = {2033.6, -675.8, 3262.5}
      step(p, reported)
      assert [morkhel] = in_view(p, 35_921, reported)
      assert distance(morkhel.entity.position, reported) < 30.0
      damage(p.zone, morkhel.entity.guid, p.guid, 100_000_000)
      assert eventually(fn -> state(p) == 2 end, 10_000)
      hand_in(p, true)
    end

    test "The Windscourge (7413): the elemental is on the peak, and the Whirlygig there takes the hand-in" do
      peak = {1867.0, -385.9, 3172.0}
      p = on_quest(1061, 7413, [0, 0], {1900.0, -385.9, 3172.0}, @dominion, 45)

      step(p, peak)
      assert progress(p) == [1, 0]
      assert [windscourge] = in_view(p, 36_609, peak)
      damage(p.zone, windscourge.entity.guid, p.guid, 100_000_000)
      assert eventually(fn -> state(p) == 2 end, 10_000)

      assert [whirlygig] = in_view(p, 43_059, peak)
      step(p, whirlygig.entity.position)
      hand_in(p, false)
    end

    # (his defence itself: `BezgelorWorld.Quest.QuestHoldoutsTest`)
    test "Rescuing the Chief Mineralogist (7426): he is there to be saved; coming to him does nothing, the lift does the last step" do
      reported = {1515.3, -965.0, 3056.9}
      p = on_quest(1061, 7426, [1, 1, 0, 0], {1489.0, -964.9, 3020.0}, @dominion, 45)
      assert [_] = in_view(p, 35_880, reported)

      step(p, reported)
      assert progress(p) == [1, 1, 0, 0]

      # A player who left before he was away: the step's marker, at the top of the lift.
      p = on_quest(1061, 7426, [1, 1, 1, 0], {1489.0, -964.9, 3020.0}, @dominion, 45)
      step(p, {1455.264, -851.639, 2992.769})
      assert state(p) == 2

      receiver = {1367.409, -966.076, 3085.824}
      step(p, receiver)
      assert [_] = in_view(p, 36_309, receiver)
      hand_in(p, false)
    end
  end

  # {quest, faction, [{part, where the player looks, objective}]}. For 8058 the barrel's is the reporter's own place, in the
  # second of its two marked areas, where none stood (#3885).
  for {quest, faction, parts} <- [
        {7668, @dominion,
         [
           {38_715, {2730.0, -886.5, 960.0}, 0},
           {38_720, {3150.0, -972.0, 828.0}, 1},
           {38_722, {3222.0, -953.1, 512.0}, 2}
         ]},
        {8058, @exile,
         [
           {40_241, {836.1, -959.2, 708.8}, 0},
           {40_242, {775.8, -937.0, 448.0}, 1},
           {40_243, {789.0, -932.5, 204.0}, 2}
         ]}
      ] do
    test "I Shall Call Her... (#{quest}): the handle, barrel and trigger show on their steps and count" do
      parts = unquote(Macro.escape(parts))

      p =
        on_quest(1061, unquote(quest), [0, 0, 0, 0, 0], elem(hd(parts), 1), unquote(faction), 46)

      for {part, near, index} <- parts do
        step(p, near)
        assert [_ | _] = units = in_view(p, part, near), "#{part} is not in view on its step"
        unit = Enum.min_by(units, &distance(&1.entity.position, near))
        step(p, unit.entity.position)
        use_unit(p, unit)

        assert eventually(fn -> Enum.at(progress(p), index) > 0 end, 10_000),
               "#{part} did not count: #{inspect(progress(p))}"
      end
    end
  end

  test "Help Out a Friend? (6412): the Pixpox Antibodies show on their step, then four alchemists are injected" do
    reported = {2289.0, -835.3, -1925.2}

    # Still on the healing step: not shown.
    before = on_quest(22, 6412, [1, 0, 0, 0], reported, @exile, 35)
    assert in_view(before, 28_550, reported) == []

    p = on_quest(22, 6412, [1, 4, 0, 0], reported, @exile, 35)
    assert [bottle] = in_view(p, 28_550, reported)
    assert distance(bottle.entity.position, reported) < 5.0
    use_unit(p, bottle)
    assert eventually(fn -> progress(p) == [1, 4, 1, 0] end, 10_000)

    sick = in_view(p, 28_538, reported) ++ in_view(p, 68_255, reported)
    assert length(sick) >= 4

    for {unit, n} <- sick |> Enum.take(4) |> Enum.with_index(1) do
      step(p, unit.entity.position)
      use_unit(p, unit)
      assert eventually(fn -> Enum.at(progress(p), 3) == n end, 10_000)
    end

    assert state(p) == 2
    step(p, {2299.34, -835.4, -1892.84})
    hand_in(p, false)
  end

  test "Tampered Signals (6797): the four Communication Controls are in view, and two of them do the quest" do
    reported = {1133.1, -904.6, -1475.5}
    p = on_quest(51, 6797, [0], reported, @exile, 8)

    assert [first, second | _] = controls = in_view(p, 31_465, reported)
    assert length(controls) == 4

    # Two Dominion Engineers (52867) stand at each control, and their blows break the 2 s use: they go first.
    for {unit, n} <- [{first, 1}, {second, 2}] do
      at = unit.entity.position
      step(p, at)

      for guard <- creatures_of(p.zone, 52_867, at, 40.0),
          do: damage(p.zone, guard.entity.guid, p.guid, 100_000_000)

      use_unit(p, unit)

      assert eventually(fn -> progress(p) == [n] end, 10_000),
             "control #{n} did not count: #{inspect(progress(p))}"
    end

    assert state(p) == 2
  end

  test "ASSASSINATION: Brother Vasker (path mission 894): the beacon starts it, and his death completes it" do
    id = unique_id()
    PathStore.reset(id)
    on_exit(fn -> PathStore.reset(id) end)
    beacon_at = {2322.15, -985.845, 104.602}
    zone = start_zone(world_id: 51, instance_id: unique_id())

    guid =
      enter(zone, connection(),
        id: id,
        position: beacon_at,
        character: [
          level: 26,
          faction_id: @dominion,
          class: 2,
          active_path: 0,
          world_zone_id: 1175
        ]
      )

    p = %{zone: zone, guid: guid, id: id}
    assert [beacon] = in_view(p, 23_468, beacon_at)
    Instance.activate_unit(zone, guid, beacon.entity.guid, :cast, 1)
    assert eventually(fn -> mission(id, 894) != nil end, 10_000)

    vasker_at = {2494.467, -1030.748, 180.138}
    step(p, vasker_at)
    assert [vasker] = in_view(p, 23_186, vasker_at)
    damage(zone, vasker.entity.guid, guid, 100_000_000)

    assert eventually(fn -> match?(%{completed: true}, mission(id, 894)) end, 10_000),
           inspect(mission(id, 894))
  end

  defp mission(id, mission), do: get_in(PathStore.dump(id) || %{}, [:missions, mission])

  # --- a player on a quest step, in the real world's spawns

  defp on_quest(world, quest, objectives, position, faction, level) do
    id = unique_id()
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    zone = start_zone(world_id: world, instance_id: unique_id())

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        health: 1_000_000,
        character: [level: level, faction_id: faction]
      )

    %{zone: zone, guid: guid, id: id, quest: quest}
  end

  defp unique_id, do: 1_215_000 + System.unique_integer([:positive])

  defp step(%{zone: zone, guid: guid}, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
  end

  defp use_unit(%{zone: zone, guid: guid}, unit),
    do:
      Instance.activate_unit(
        zone,
        guid,
        unit.entity.guid,
        :cast,
        System.unique_integer([:positive])
      )

  # The units of `creature_id` the connection would show this player from `at`.
  defp in_view(%{zone: {world, instance} = zone, guid: guid}, creature_id, at) do
    {_, session} =
      CreatureView.enter_world(%{instance_id: instance, entity_guid: guid}, world, at)

    zone
    |> creatures_of(creature_id, at, 400.0)
    |> Enum.filter(&MapSet.member?(session.visible_creatures, &1.entity.guid))
  end

  defp hand_in(%{zone: zone, guid: guid, quest: quest} = p, communicator) do
    Instance.quest_complete(zone, guid, quest, 0, communicator)
    assert eventually(fn -> state(p) == 3 end, 5_000), "#{quest} was not handed in"
  end

  defp record(%{id: id, quest: quest}), do: get_in(MemoryStore.dump(id), [:quests, quest]) || %{}
  defp progress(p), do: record(p)[:objectives]
  defp state(p), do: record(p)[:state]

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
