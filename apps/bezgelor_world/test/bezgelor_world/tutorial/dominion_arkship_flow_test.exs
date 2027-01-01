defmodule BezgelorWorld.Tutorial.DominionArkshipFlowTest do
  @moduledoc """
  The Destiny (world 1634, GitHub #118), made from the client tables (`dominion-arkship.json`), played in a tutorial
  instance with the map script: the Cryo Awakening Protocol, the cryo hall, the tram, Mondo's Lab, the two
  observation halls, the saboteur and her escort to the bridge, and the departure to Levian Bay or Crimson Isle.
  Every packet is checked by the client's parser.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.TutorialMap
  alias BezgelorWorld.Tutorial
  alias BezgelorWorld.Tutorial.Arkship

  @world 1634
  @cap_start {4088.2, -7.5, -3.7}
  @noelia {4088.3, 5.6, -145.3}
  @kezrek {-930.2, -32.5, -1133.6}
  @orderly {-793.2, -37.5, -1009.8}
  @intellicore {-861.1, -31.5, -1198.6}
  @saboteur {-800.2, -36.1, -1259.1}
  @bridge_pad {-785.2, -36.1, -1215.0}
  @levian_bay 51_014
  @crimson_isle 33_803

  defp start(_) do
    id = 62_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 720_000 + System.unique_integer([:positive]),
        instance: %{kind: :tutorial, owner: {:solo, id}, difficulty: 0},
        scripts: [{:map, :all, TutorialMap, nil}]
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: @cap_start,
        health: 1_000_000,
        character: [level: 1, race: 5, faction_id: 166]
      )

    {:ok, id: id, zone: zone, guid: guid}
  end

  # -- helpers ------------------------------------------------------------------------------

  defp quest(id, q), do: id |> MemoryStore.dump() |> get_in([:quests, q]) || %{}

  defp await_state(id, q, expected) do
    eventually(fn -> quest(id, q)[:state] == expected end, 5_000) ||
      flunk("quest #{q}: #{inspect(quest(id, q))}, expected state #{expected}")
  end

  defp move(zone, guid, p) do
    Instance.player_moved(zone, guid, p, nil)
    _ = Instance.info(zone)
  end

  defp living(zone, creature_id, near, range \\ 60.0),
    do: zone |> creatures_of(creature_id, near, range) |> Enum.filter(&(&1.entity.health > 0))

  # The nearest living one.
  defp await_unit(zone, creature_id, near, range \\ 30.0) do
    nearest = fn ->
      zone
      |> living(creature_id, near, range)
      |> Enum.min_by(&distance(&1.entity.position, near), fn -> nil end)
    end

    eventually(nearest, 5_000) || flunk("no creature #{creature_id} near #{inspect(near)}")
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp kill(zone, guid, creature_id, near, n) do
    _ = await_unit(zone, creature_id, near, 200.0)

    for c <- zone |> living(creature_id, near, 200.0) |> Enum.take(n) do
      move(zone, guid, c.entity.position)
      damage(zone, c.entity.guid, guid, 10_000_000)
    end

    _ = Instance.info(zone)
  end

  # Use the unit and wait for its cast; moving on before would cancel it.
  defp use_unit(zone, guid, creature_id, near) do
    c = await_unit(zone, creature_id, near)
    move(zone, guid, c.entity.position)
    Instance.activate_unit(zone, guid, c.entity.guid)
    Process.sleep(3_400)
  end

  defp talk(zone, guid, creature_id, near) do
    c = await_unit(zone, creature_id, near)
    move(zone, guid, c.entity.position)
    Instance.entity_interact(zone, guid, c.entity.guid)
  end

  defp teleported(zone, guid) do
    receive do
      {:teleport_to, %{position: p}} ->
        move(zone, guid, p)
        p
    after
      3_000 -> flunk("no teleport")
    end
  end

  defp refute_teleport do
    receive do
      {:teleport_to, to} -> flunk("moved to #{inspect(to)}")
    after
      700 -> :ok
    end
  end

  defp take(zone, guid, id, quest, at) do
    move(zone, guid, at)
    Instance.quest_accept(zone, guid, quest)
    await_state(id, quest, 1)
  end

  defp turn_in(zone, guid, id, quest, at) do
    await_state(id, quest, 2)
    move(zone, guid, at)
    Instance.quest_complete(zone, guid, quest, 0, false)
    await_state(id, quest, 3)
  end

  # -- the whole chain ------------------------------------------------------------------------

  describe "the Destiny" do
    setup :start

    @tag timeout: 180_000
    test "is played from the Cryo Awakening Protocol to Nexus", %{id: id, zone: zone, guid: guid} do
      assert_action(zone, {:tutorial, ^guid, 122})

      # The Cryo Awakening Protocol: Noelia's holobots; then the character wakes up aboard.
      take(zone, guid, id, 10_108, @noelia)
      kill(zone, guid, 47_436, @noelia, 10)
      turn_in(zone, guid, id, 10_108, @noelia)
      assert {x, _, _} = teleported(zone, guid)
      assert_in_delta x, 769.3, 1.0

      # Rise and Shine: the hall, the scanner, the citizen, three phantoms. Pheydra waits at the tram then.
      take(zone, guid, id, 6992, {769.4, 81.1, 7.0})
      assert living(zone, 71_210, {764.5, 80.9, -109.6}) == []
      move(zone, guid, {664.6, 72.2, -63.3})
      use_unit(zone, guid, 50_312, {709.8, 71.7, -77.0})
      use_unit(zone, guid, 54_184, {706.5, 72.1, -61.4})
      kill(zone, guid, 71_087, {770.0, 72.2, -60.9}, 3)
      talk(zone, guid, 71_210, {764.5, 80.9, -109.6})
      turn_in(zone, guid, id, 6992, {769.4, 83.4, -154.1})

      # Moving Targets: the tram, Mondo, the rehabilitator, three citizens, the teleporter.
      move(zone, guid, {805.9, 89.1, -135.0})
      refute_teleport()
      move(zone, guid, {769.4, 83.4, -154.1})
      take(zone, guid, id, 6994, {769.4, 83.4, -154.1})
      move(zone, guid, {805.9, 89.1, -135.0})
      assert {_, _, z} = teleported(zone, guid)
      assert z < -1_000
      talk(zone, guid, 54_243, {691.6, 89.1, -928.6})
      use_unit(zone, guid, 52_246, {712.2, 87.9, -915.2})
      kill(zone, guid, 52_178, {603.1, 85.9, -938.8}, 3)
      move(zone, guid, {670.6, 85.7, -940.7})
      assert {x, _, _} = teleported(zone, guid)
      assert x < -900
      turn_in(zone, guid, id, 6994, @kezrek)

      # Misplaced Mordesh: the Orderly, and three waves of test subjects.
      take(zone, guid, id, 7013, @kezrek)
      move(zone, guid, {-859.2, -31.5, -1071.4})
      assert living(zone, 71_168, @orderly) == []
      talk(zone, guid, 71_165, @orderly)
      kill(zone, guid, 71_168, @orderly, 2)
      kill(zone, guid, 71_169, @orderly, 3)
      assert quest(id, 7013)[:state] == 1
      kill(zone, guid, 71_168, @orderly, 1)
      kill(zone, guid, 71_206, @orderly, 1)
      turn_in(zone, guid, id, 7013, @kezrek)

      # Burning Trees, Busting Skulls: two saplings.
      take(zone, guid, id, 7017, @kezrek)
      move(zone, guid, {-976.4, -31.5, -1073.4})
      use_unit(zone, guid, 50_883, {-1_042.5, -34.6, -1_047.1})
      use_unit(zone, guid, 50_883, {-1_029.1, -35.3, -1_037.7})
      turn_in(zone, guid, id, 7017, @kezrek)

      # Seizing the Saboteur: her fight, her arrest, and the walk with her to the bridge.
      take(zone, guid, id, 7018, @kezrek)
      assert living(zone, 71_195, @saboteur) == []
      move(zone, guid, @intellicore)
      kill(zone, guid, 71_195, @saboteur, 1)
      use_unit(zone, guid, 71_178, @saboteur)
      _ = await_unit(zone, 71_176, @saboteur)
      assert eventually(fn -> living(zone, 71_178, @saboteur) == [] end, 3_000)
      near_pad = {-793.0, -36.1, -1_237.0}
      move(zone, guid, near_pad)
      assert await_unit(zone, 71_176, near_pad, 6.0)
      move(zone, guid, @bridge_pad)
      bridge = teleported(zone, guid)
      assert {x, _, _} = bridge
      assert_in_delta x, -1_568.4, 1.0
      assert await_unit(zone, 71_176, bridge, 6.0)
      talk(zone, guid, 71_182, {-1_568.7, 240.9, -1_231.7})
      assert eventually(fn -> living(zone, 71_176, bridge, 200.0) == [] end, 3_000)
      move(zone, guid, {-1_568.5, 240.4, -1_110.5})
      turn_in(zone, guid, id, 7018, {-1_564.1, 242.7, -1_097.5})

      # Ready for the Big Time: the teleporter, Artemis Zin, Juro's briefing, a terminal's yes/no.
      take(zone, guid, id, 7057, {-1_564.1, 242.7, -1_097.5})
      move(zone, guid, {-1_546.4, 240.4, -1_095.6})
      assert {_, _, z} = teleported(zone, guid)
      assert_in_delta z, 768.0, 1.0
      talk(zone, guid, 51_117, {-747.4, 81.9, 768.2})
      talk(zone, guid, 62_234, {-743.4, 81.4, 682.2})

      terminal = await_unit(zone, @levian_bay, {-699.5, 81.3, 701.5}, 5.0)
      move(zone, guid, terminal.entity.position)
      collect_packets(200)
      Instance.activate_unit(zone, guid, terminal.entity.guid)

      {:ok, cast_id, _} =
        BezgelorProtocol.PacketReader.read_uint32(
          BezgelorProtocol.PacketReader.new(await_packet(:server_spell_start))
        )

      Instance.client_side_interaction(zone, guid, cast_id, 3)
      Instance.client_side_interaction(zone, guid, cast_id, 1)

      receive do
        {:teleport_to, %{world_id: 1387}} -> :ok
      after
        3_000 -> flunk("no departure")
      end

      await_state(id, 7057, 2)
    end
  end

  # -- its rules ------------------------------------------------------------------------------

  # A quest log of one quest, its steps done up to (not with) objective `objective`.
  defp log(quest, objective, state \\ 1) do
    {:ok, info} = BezgelorWorld.Quest.Info.get(quest)
    done = Enum.take_while(info.objectives, &(&1.id != objective))
    assert length(done) < length(info.objectives), "quest #{quest} has no objective #{objective}"

    progress =
      for {o, i} <- Enum.with_index(info.objectives),
          do: if(i < length(done), do: BezgelorWorld.Quest.Info.max_progress(o), else: 0)

    fn
      ^quest -> {state, progress}
      _ -> nil
    end
  end

  defp tick(at, quests, run \\ Arkship.new_run(), now \\ 0),
    do: Arkship.tick(Tutorial.spec(@world), at, fn _guid -> quests end, run, now)

  defp player(at, guid \\ 1), do: %{guid: guid, position: at}
  defp spawned(actions), do: for({:spawn, creature, _, _} <- actions, do: creature)
  defp moved(actions), do: for({:teleport, guid, _} <- actions, do: guid)

  test "the map script runs the world, one instance for each player" do
    assert {TutorialMap, nil} in Registry.lookup(:map, @world)
    assert BezgelorWorld.Instances.Rules.tutorial?(@world)
  end

  test "a pad works from its step on, once for each time it is stepped on, and also after it" do
    here = [player(@bridge_pad)]
    {actions, _} = tick(here, log(7018, 19_186))
    assert moved(actions) == []

    escort = log(7018, 19_185)
    {actions, run} = tick(here, escort)
    assert moved(actions) == [1]
    # Pheydra takes the prisoner: the pad alone is not the step.
    refute Enum.any?(actions, &match?({:advance_objective, _, 19_185, _}, &1))

    {actions, run} = tick(here, escort, run, 100)
    assert moved(actions) == []
    {_, run} = tick([player({-800.0, -36.1, -1_240.0})], escort, run, 200)
    {actions, _} = tick(here, log(7018, 19_187), run, 300)
    assert moved(actions) == [1]
  end

  test "a player who comes back to a new instance finds the step's unit, and a lost one returns" do
    {actions, run} = tick([player(@intellicore)], log(7018, 12_806))
    assert spawned(actions) == [71_195]

    spec = Tutorial.spec(@world)
    down = Arkship.died(spec, run, 71_195, 1_000)
    assert {[], down} = tick([player(@kezrek)], log(7018, 12_806), down, 10_900)
    {actions, _} = tick([player(@kezrek)], log(7018, 12_806), down, 11_000)
    assert spawned(actions) == [71_195]

    # The prisoner alone, on the escort; nobody once it is over.
    {actions, run} = tick([player(@kezrek)], log(7018, 19_185))
    assert spawned(actions) == [71_176]
    {actions, _} = tick([player(@kezrek)], log(7018, 19_187), run, 100)
    assert [{:despawn, {:alive, {:spawned, _}}}] = actions
  end

  test "the Orderly's attackers come in waves, and the last one's end does the step" do
    spec = Tutorial.spec(@world)
    here = [player(@orderly)]
    on = log(7013, 16_104)

    # Not before the Orderly has been asked.
    {actions, _} = tick(here, log(7013, 16_103))
    assert spawned(actions) == []

    {actions, run} = tick(here, on)
    assert spawned(actions) == [71_168, 71_168]
    run = Arkship.died(spec, run, 71_168, 0)
    assert {[], run} = tick(here, on, run, 100)
    run = Arkship.died(spec, run, 71_168, 100)
    {actions, run} = tick(here, on, run, 200)
    assert spawned(actions) == [71_169, 71_169, 71_169]

    run = Enum.reduce(1..3, run, fn _, r -> Arkship.died(spec, r, 71_169, 200) end)
    {actions, run} = tick(here, on, run, 300)
    assert spawned(actions) == [71_168, 71_206]
    refute Enum.any?(actions, &match?({:advance_objective, _, _, _}, &1))

    run = spec |> Arkship.died(run, 71_206, 300) |> then(&Arkship.died(spec, &1, 71_168, 300))
    {actions, run} = tick(here, on, run, 400)
    assert {:advance_objective, 1, 16_104, 1} in actions
    assert {[], _} = tick(here, on, run, 500)

    # The quest given up in the middle of it, the attackers leave.
    {_, run} = tick(here, on)
    assert {[{:despawn, {:alive, {:spawned, _}}}], _} = tick(here, fn _ -> nil end, run, 100)
  end

  # CompleteEvent 628 is another map's event today (world 3010), so the step's marker would do it.
  test "standing by the Orderly is not his defence" do
    {:ok, info} = BezgelorWorld.Quest.Info.get(7013)
    step = Enum.find(info.objectives, &(&1.id == 16_104))
    refute ObjectiveRules.event_stand_in?(step)
  end

  test "the prisoner keeps up, and is put beside a player who went far" do
    assert Arkship.follow("x", {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) == []
    assert [{:move_to, _, {x, _, _}, _}] = Arkship.follow("x", {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0})
    assert_in_delta x, 7.0, 0.01
    assert [{:put, _, {x, _, _}}] = Arkship.follow("x", {0.0, 0.0, 0.0}, {100.0, 0.0, 0.0})
    assert_in_delta x, 97.0, 0.01
  end

  test "each terminal leads where its objective says, after Juro's briefing" do
    %{departures: departures} = Tutorial.spec(@world)
    assert %{objective_id: 12_936} = Enum.find(departures, &(&1.creature_id == @levian_bay))
    assert %{objective_id: 17_992} = Enum.find(departures, &(&1.creature_id == @crimson_isle))

    unit = %{creature_id: @crimson_isle, position: {-699.2, 81.3, 687.7}}
    spec = Tutorial.spec(@world)
    at = Map.merge(player({-699.2, 81.3, 687.7}), %{name: "x", character_id: 1})
    assert spec |> Arkship.activated(at, unit, :csi, log(7057, 19_198)) |> moved() == []
    leaving = Arkship.activated(spec, at, unit, :csi, log(7057, 19_192))
    assert [{:teleport, 1, %{world_id: 870}}] = for({:teleport, _, _} = t <- leaving, do: t)
  end
end
