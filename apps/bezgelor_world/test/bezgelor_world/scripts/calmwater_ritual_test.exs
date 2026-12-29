defmodule BezgelorWorld.Scripts.CalmwaterRitualTest.Killer do
  use BezgelorWorld.Script
  def on_signal(:kill, guid, _ctx), do: [{:hurt, guid, 200_000_000, nil}]
end

defmodule BezgelorWorld.Scripts.CalmwaterRitualTest do
  @moduledoc """
  The Calmwater Ritual (5853, GitHub #2586): "Remain in the circle until the ritual is complete" (8994) was credited by its
  marker the moment the chanters had their scales. `BezgelorWorld.Scripts.CalmwaterRitual` holds the ritual: 100 s in the
  circle, with the client's timer bar, the chanters' lines and lightning to avoid.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Scripts.CalmwaterRitual
  alias __MODULE__.Killer

  @quest 5853
  @script "CalmwaterRitual"
  @chanter 34_846
  @beam 27_009
  @bolt 26_509
  @lightning 31_813

  # The quest rules' table of units that let a player through is built once, by the first zone that needs it, which on a
  # busy machine takes longer than a test waits for its zone.
  setup_all do
    ObjectiveRules.pass_through_units()
    :ok
  end

  test "standing on the marker no longer does the step" do
    {:ok, info} = Info.get(@quest)
    objective = Enum.at(info.objectives, 2)
    assert %{id: 8994, type: 5, data: 0} = objective
    refute ObjectiveRules.location_objective?(objective)
  end

  test "the lines come in three stages, each stage's in a drawn order" do
    lines = CalmwaterRitual.lines()

    assert Enum.map(lines, &elem(&1, 0)) == [
             1_000,
             9_000,
             12_000,
             26_000,
             39_000,
             46_500,
             51_000,
             68_000,
             82_000
           ]

    texts = Enum.map(lines, &elem(&1, 1))
    assert Enum.sort(Enum.take(texts, 3)) == [234_923, 234_978, 234_981]
    assert Enum.sort(Enum.take(texts, -2)) == [234_997, 234_999]
    assert length(Enum.uniq(texts)) == 9
  end

  test "three Lightning-Bringers play the gongs, their backs to the crystal" do
    %{position: {cx, _, cz}, radius: radius} = CalmwaterRitual.circle()

    players =
      for %{creature_id: 26_188} = s <- BezgelorWorld.DesignedSpawns.for_world(51), do: s

    assert length(players) == 3

    for %{position: [x, _, z], rotation: [yaw | _], stat_overrides: stats} <- players do
      {dx, dz} = {x - cx, z - cz}
      distance = :math.sqrt(dx * dx + dz * dz)
      assert distance < radius
      assert_in_delta (-:math.sin(yaw) * dx - :math.cos(yaw) * dz) / distance, 1.0, 0.001
      # The StandState whose look has the mallets.
      assert %{stat_id: 12, value: 6} in stats
    end
  end

  test "the strikes at the player come faster in the second half" do
    assert CalmwaterRitual.strike_every_ms(7_000) == 3_100
    assert CalmwaterRitual.strike_every_ms(55_000) == 1_400
  end

  test "lightning throws a player 3 to 5 m away from it" do
    {x, y, z} = CalmwaterRitual.knocked_to({10.0, 0.0, 10.0}, {12.0, 1.0, 10.0})
    assert y == 1.0
    assert_in_delta z, 10.0, 0.001
    assert x >= 15.0 and x <= 17.0

    {x, _, z} = CalmwaterRitual.knocked_to({10.0, 0.0, 10.0}, {10.0, 0.0, 10.0})
    assert_in_delta :math.sqrt((x - 10) ** 2 + (z - 10) ** 2), 4.0, 1.001
  end

  describe "in the circle" do
    setup do
      id = 70_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone = start_zone(scripts: [{:map, :all, CalmwaterRitual, nil}, {:map, :all, Killer, nil}])
      hold_timers(zone, script(zone, @script).id, 0)
      {:ok, id: id, zone: zone, at: CalmwaterRitual.circle().position}
    end

    test "the ritual begins, and only its end does the step", %{id: id, zone: zone, at: at} do
      guid = begin_ritual(zone, id, at)
      assert %{from: from} = run(zone, guid)
      assert objectives(id) == [5, 3, 0]

      assert_action(zone, {:timer, {:done, ^guid}, 100_000, ^from})
      await_packet(:server_hazard_list)
      await_packet(:server_hazard_action)
      assert length(creatures_of(zone, @beam, at)) == 3

      fire(zone, {:panel, guid}, from)
      await_packet(:server_story_panel_custom_show)

      fire(zone, {:done, guid}, from)
      assert eventually(fn -> objectives(id) == [5, 3, 1] end, 3_000)
      assert run(zone, guid) == nil
      assert_action(zone, {:apply_aura, ^guid, 31_847})
      assert script_errors(zone) == []
    end

    test "nothing begins before the chanters have their scales", %{id: id, zone: zone, at: at} do
      guid = begin_ritual(zone, id, at, [5, 2, 0])
      assert run(zone, guid) == nil
    end

    test "lightning strikes where the player stands, and hurts one who stays there", %{
      id: id,
      zone: zone,
      at: at
    } do
      guid = begin_ritual(zone, id, at)
      fire(zone, {:strike, guid}, run(zone, guid).from)

      assert [bolt] = creatures_of(zone, @bolt, at)
      assert bolt.entity.position == at
      await_spell_start(@lightning)

      assert_action(zone, {:push, ^guid, _, flight: %{ms: 1_000}}, 4_000)
      assert %{health: health, max_health: max} = player(zone, guid)
      assert health < max
      assert script_errors(zone) == []
    end

    test "a player who leaves is warned, and loses the ritual after 10 s", %{
      id: id,
      zone: zone,
      at: {x, y, z} = at
    } do
      guid = begin_ritual(zone, id, at)
      from = run(zone, guid).from
      collect_packets(100)

      Instance.player_moved(zone, guid, {x + 30.0, y, z}, nil)
      pulse(zone)
      await_packet(:server_story_panel_custom_show)
      for _ <- 2..10, do: pulse(zone)
      assert %{from: ^from} = run(zone, guid)

      pulse(zone)
      assert run(zone, guid) == nil

      # An old timer of the lost ritual does nothing.
      fire(zone, {:done, guid}, from)
      assert objectives(id) == [5, 3, 0]

      Instance.player_moved(zone, guid, at, nil)
      pulse(zone)
      assert %{from: second} = run(zone, guid)
      assert second > from

      # Nor does it end the next ritual.
      fire(zone, {:done, guid}, from)
      assert objectives(id) == [5, 3, 0]
      assert %{from: ^second} = run(zone, guid)
      assert script_errors(zone) == []
    end

    test "a player who dies loses the ritual", %{id: id, zone: zone, at: at} do
      guid = begin_ritual(zone, id, at)
      trigger(zone, "Killer", :on_signal, [:kill, guid])
      assert eventually(fn -> player(zone, guid).health == 0 end, 3_000)
      pulse(zone)
      assert run(zone, guid) == nil
      assert objectives(id) == [5, 3, 0]
    end

    test "the lightning does not follow a player out of the circle, and strikes again when they are back",
         %{id: id, zone: zone, at: {x, y, z} = at} do
      guid = begin_ritual(zone, id, at)
      from = run(zone, guid).from
      outside = {x + 30.0, y, z}
      Instance.player_moved(zone, guid, outside, nil)
      fire(zone, {:strike, guid}, from)
      assert creatures_of(zone, @bolt, outside) == []
      assert_action(zone, {:timer, {:strike, ^guid}, 3_100, ^from})

      Instance.player_moved(zone, guid, at, nil)
      fire(zone, {:strike, guid}, from)
      assert [_] = creatures_of(zone, @bolt, at)
    end

    test "a bolt leaves nothing in the script once it is gone", %{id: id, zone: zone, at: at} do
      guid = begin_ritual(zone, id, at)
      fire(zone, {:strike, guid}, run(zone, guid).from)
      assert [{:hazard_calmwater_lightning, n}] = bolt_tags(zone)
      fire(zone, {:bolt_gone, :hazard_calmwater_lightning, n}, nil)
      assert eventually(fn -> creatures_of(zone, @bolt, at) == [] end, 3_000)
      assert bolt_tags(zone) == []
    end

    test "a player who comes back in time keeps the ritual", %{
      id: id,
      zone: zone,
      at: {x, y, z} = at
    } do
      guid = begin_ritual(zone, id, at)
      from = run(zone, guid).from
      Instance.player_moved(zone, guid, {x + 30.0, y, z}, nil)
      for _ <- 1..5, do: pulse(zone)
      Instance.player_moved(zone, guid, at, nil)
      for _ <- 1..8, do: pulse(zone)
      assert %{from: ^from, out: 0} = run(zone, guid)
    end
  end

  describe "in Whitevale" do
    setup do
      id = 70_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: 51,
          instance_id: 800_000 + System.unique_integer([:positive]),
          scripts: [{:map, :all, CalmwaterRitual, nil}]
        )

      hold_timers(zone, script(zone, @script).id, 0)
      {:ok, id: id, zone: zone, at: CalmwaterRitual.circle().position}
    end

    test "accepting the quest is no gift", %{id: id, zone: zone, at: at} do
      for quest <- [5851, 5852] do
        {:ok, info} = Info.get(quest)
        done = Enum.map(info.objectives, & &1.count)
        MemoryStore.save_quest(id, %{id: quest, state: 3, flags: 0, objectives: done, reset: nil})
      end

      giver = {2661.0, -1069.1, 1211.9}

      guid =
        enter(zone, connection(), id: id, position: giver, character: [level: 28], health: 10_000)

      collect_packets(200)
      Instance.quest_accept(zone, guid, @quest)
      # (the zone has taken the quest once it answers)
      _ = script_state(zone, @script)

      assert eventually(
               fn ->
                 match?(%{state: 1, objectives: [0, 0, 0]}, MemoryStore.dump(id).quests[@quest])
               end,
               10_000
             )

      _ = script_state(zone, @script)

      assert creatures_of(zone, @beam, at) == []
      refute Enum.any?(actions(zone), &match?({@script, {:say, _, _}}, &1))
      assert script_state(zone, @script).gifts == %{}
    end

    test "each gift is answered by its chanter and grows the beam; the third begins the ritual",
         %{id: id, zone: zone, at: at} do
      guid = enter_with(zone, id, at, [5, 0, 0])
      chanters = chanters(zone)
      assert length(chanters) == 3

      for {chanter, n} <- Enum.with_index(chanters, 1) do
        assert run(zone, guid) == nil
        give(zone, guid, chanter)
        assert eventually(fn -> length(creatures_of(zone, @beam, at)) == n end, 3_000)
        unit = chanter.guid
        assert_action(zone, {:say, ^unit, {:text_id, 277_568}})
      end

      assert %{} = run(zone, guid)
      assert objectives(id) == [5, 3, 0]
    end

    test "giving the quest up, or leaving, takes the ritual and its beams away", %{
      id: id,
      zone: zone,
      at: at
    } do
      for {how, n} <- [{&Instance.quest_abandon(&1, &2, @quest), 0}, {&Instance.leave/2, 1}] do
        id = id + n
        MemoryStore.reset(id)
        guid = enter_with(zone, id, at, [5, 2, 0])
        give(zone, guid, hd(chanters(zone)))
        assert eventually(fn -> run(zone, guid) != nil end, 3_000)
        assert length(creatures_of(zone, @beam, at)) == 3
        assert is_map_key(script_state(zone, @script).gifts, guid)

        how.(zone, guid)
        assert eventually(fn -> run(zone, guid) == nil end, 3_000)
        assert eventually(fn -> creatures_of(zone, @beam, at) == [] end, 3_000)
        assert script_state(zone, @script).gifts == %{}
        MemoryStore.reset(id)
      end
    end

    test "lightning beside a chanter throws the player and not the chanter", %{id: id, zone: zone} do
      places = Enum.map(chanters(zone), & &1.position)
      {x, y, z} = hd(places)
      guid = begin_ritual(zone, id, {x + 0.5, y, z + 0.5})
      fire(zone, {:strike, guid}, run(zone, guid).from)
      assert_action(zone, {:push, ^guid, _, _}, 4_000)
      _ = Instance.info(zone)
      assert Enum.map(chanters(zone), & &1.position) == places
      assert script_errors(zone) == []
    end
  end

  defp begin_ritual(zone, id, at, objectives \\ [5, 3, 0]) do
    guid = enter_with(zone, id, at, objectives)
    pulse(zone)
    guid
  end

  defp enter_with(zone, id, at, objectives) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 0,
      objectives: objectives,
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 28],
        health: 10_000,
        luck: false
      )

    Instance.player_moved(zone, guid, at, nil)
    collect_packets(200)
    guid
  end

  defp chanters(zone) do
    zone
    |> creatures_of(@chanter, CalmwaterRitual.circle().position, 25.0)
    |> Enum.map(& &1.entity)
    |> Enum.sort_by(& &1.guid)
  end

  defp give(zone, guid, chanter) do
    Instance.player_moved(zone, guid, chanter.position, nil)
    Instance.entity_interact(zone, guid, chanter.guid)
  end

  defp bolt_tags(zone) do
    %{id: id} = script(zone, @script)
    scripts = BezgelorWorld.Zone.ScriptHooks.scripts(BezgelorWorld.CombatCase.zone_state(zone))
    key = BezgelorWorld.Zone.Scripts.key_from_id(scripts, id)

    for {{name, _} = tag, _} <- BezgelorWorld.Zone.Scripts.get(scripts, key).spawned,
        name == :hazard_calmwater_lightning,
        do: tag
  end

  defp pulse(zone), do: fire(zone, :pulse, nil)
  defp fire(zone, timer, data), do: trigger(zone, @script, :on_timer, [timer, data])
  defp run(zone, guid), do: script_state(zone, @script).runs[guid]
  defp objectives(id), do: MemoryStore.dump(id).quests[@quest].objectives

  defp player(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity
  end
end
