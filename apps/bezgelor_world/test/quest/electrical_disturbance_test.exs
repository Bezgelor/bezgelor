defmodule BezgelorWorld.Quest.ElectricalDisturbanceTest do
  @moduledoc """
  "Electrical Disturbance" (Exile daily 7488, Crimson Badlands; GitHub #3592, report 3960): the two Surge Beacons come down
  as they are placed, and the World Destroyer Control Panel brings the quest's wave defence (`BezgelorData.QuestHoldouts`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.QuestHoldouts
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.SurgeBeacons
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @world 2997
  @quest 7488
  @defence 13_690
  @beacon 36_379
  @first 36_371
  @second 36_373
  @panel 36_382
  @stand 36_580
  @tick 36_142
  @exorcist 36_143
  @scalper 36_146
  @butcher 36_147
  @deadshot 36_148
  @tank 36_222
  @scarhide [@tick, @exorcist, @scalper, @butcher, @deadshot, @tank]
  @panel_at {-22_803.057, -935.293, -28_491.02}
  @stairs {-22_773.0, -941.2, -28_483.0}

  setup do
    id = 98_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 890_000 + System.unique_integer([:positive]),
        scripts:
          for({module, args} <- Registry.lookup(:map, @world), do: {:map, :all, module, args})
      )

    {:ok, id: id, zone: zone}
  end

  defp on_quest(id, objectives, state \\ 1),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: state,
        flags: 2,
        objectives: objectives,
        checklist: %{},
        reset: nil
      })

  defp enter_at(zone, id, at) do
    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 50, faction_id: 167, race: 1],
        health: 5_000_000
      )

    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
  defp distance({x, _, z}, {a, _, b}), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2)

  defp objectives(id),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == @quest && &1.objectives))

  defp beacons(zone, at), do: creatures_of(zone, @beacon, at, 5.0)

  # (the defence's own, not the station's Scarhide)
  defp attackers(zone) do
    for creature <- @scarhide,
        c <- creatures_of(zone, creature, @stairs, 80.0),
        c.entity.health > 0 and c.spawn_def[:respawn_time_ms] in [0, nil],
        do: c
  end

  defp kinds(zone), do: zone |> attackers() |> Enum.map(& &1.entity.creature_id) |> Enum.sort()

  defp use_unit(zone, guid, creature, at) do
    [unit] = creatures_of(zone, creature, at, 5.0)
    Instance.activate_unit(zone, guid, unit.entity.guid)
  end

  test "the overlooks, the panel on its stand, and nobody before it", %{zone: zone} do
    places = SurgeBeacons.places()
    assert [_] = creatures_of(zone, @first, places[0], 0.1)
    assert [_] = creatures_of(zone, @second, places[1], 0.1)
    for at <- Map.values(places), do: assert(beacons(zone, at) == [])

    assert [stand] = creatures_of(zone, @stand, @panel_at, 0.1)
    assert [panel] = creatures_of(zone, @panel, @panel_at, 2.0)
    {_, floor, _} = stand.entity.position
    {_, top, _} = panel.entity.position
    # (the stand's model is 1.81 m high)
    assert_in_delta top - floor, 1.8, 0.05

    # (nobody, and nothing players had set up: the archive saw campfires, a lantern and a supply drop. The Stolen
    # Munitions of 7463, 36211, have a crate at the foot of the stairs in the recording that shows the place empty of
    # everything else, https://www.youtube.com/watch?v=vJ6zW65HGVA&t=272)
    stay = [31_934, 36_211, @panel, @stand, @first, @second]
    around = [{{-22_782.0, -938.0, -28_485.0}, 24.0}, {places[0], 8.0}, {places[1], 8.0}]

    for {at, radius} <- around, c <- Instance.creatures_in_range(zone, at, radius, true) do
      assert c.entity.creature_id in stay,
             "#{c.entity.creature_id} at #{inspect(c.entity.position)}"
    end
  end

  test "each beacon comes down as it is placed, for its player alone, and goes with the quest", %{
    id: id,
    zone: zone
  } do
    places = SurgeBeacons.places()
    on_quest(id, [0, 0, 0, 0])
    guid = enter_at(zone, id, places[0])

    use_unit(zone, guid, @first, places[0])
    assert eventually(fn -> beacons(zone, places[0]) != [] end, 5_000)
    assert objectives(id) == [1, 0, 0, 0]
    [one] = beacons(zone, places[0])
    assert one.spawn_def.only_for == guid
    assert one.spawn_def.birth
    assert beacons(zone, places[1]) == []

    Instance.player_moved(zone, guid, places[1], {0.0, 0.0, 0.0})
    use_unit(zone, guid, @second, places[1])
    assert eventually(fn -> beacons(zone, places[1]) != [] end, 5_000)
    assert objectives(id) == [1, 1, 0, 0]
    assert length(beacons(zone, places[0])) == 1

    Instance.quest_abandon(zone, guid, @quest)

    assert eventually(
             fn -> beacons(zone, places[0]) == [] and beacons(zone, places[1]) == [] end,
             5_000
           )
  end

  test "who comes back to the zone finds the beacons they placed", %{id: id, zone: zone} do
    places = SurgeBeacons.places()
    on_quest(id, [1, 0, 0, 0])
    guid = enter_at(zone, id, places[0])
    assert eventually(fn -> beacons(zone, places[0]) != [] end, 5_000)
    [one] = beacons(zone, places[0])
    refute one.spawn_def[:birth]
    assert beacons(zone, places[1]) == []

    before = pid(zone)
    Instance.leave(zone, guid)
    assert eventually(fn -> beacons(zone, places[0]) == [] end, 5_000)

    enter_at(zone, id, places[0])
    assert eventually(fn -> beacons(zone, places[0]) != [] end, 5_000)
    assert [again] = beacons(zone, places[0])
    refute again.spawn_def[:birth]
    assert pid(zone) == before
  end

  test "the beacons go with the hand-in", %{id: id, zone: zone} do
    places = SurgeBeacons.places()
    on_quest(id, [1, 1, 1, 1], 2)
    guid = enter_at(zone, id, places[0])
    standing = fn -> for at <- Map.values(places), do: length(beacons(zone, at)) end
    assert eventually(fn -> standing.() == [1, 1] end, 5_000)
    Instance.quest_complete(zone, guid, @quest, 0, true)
    assert eventually(fn -> standing.() == [0, 0] end, 5_000)
  end

  test "a quest finished by the command leaves no beacon", %{id: id, zone: zone} do
    places = SurgeBeacons.places()
    on_quest(id, [0, 0, 0, 0])
    guid = enter_at(zone, id, places[0])
    assert {:ok, _} = Instance.quest_command(zone, guid, {:finish, @quest})
    collect_packets(1_000)
    for at <- Map.values(places), do: assert(beacons(zone, at) == [])
  end

  test "two players have a beacon each, and one's goes without the other's", %{id: id, zone: zone} do
    at = SurgeBeacons.places()[0]
    other = id + 1
    on_exit(fn -> MemoryStore.reset(other) end)
    guids = for who <- [id, other], do: on_quest(who, [1, 0, 0, 0]) && enter_at(zone, who, at)
    owners = fn -> zone |> beacons(at) |> Enum.map(& &1.spawn_def.only_for) |> Enum.sort() end
    assert eventually(fn -> owners.() == Enum.sort(guids) end, 5_000)
    [one, two] = guids
    Instance.quest_abandon(zone, one, @quest)
    assert eventually(fn -> owners.() == [two] end, 5_000)
  end

  for {what, gone} <- [{"drops the quest", :drops}, {"is dead", :dies}] do
    test "who used the panel #{what} before it begins: the next player's place starts it", %{
      id: id,
      zone: zone
    } do
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      at = {-22_801.0, -935.2, -28_491.0}

      [one, two] =
        for who <- [id, other] do
          on_quest(who, [1, 1, 0, 0])
          enter_at(zone, who, at)
        end

      # (no clock decides: the script's timers are fired by hand)
      hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
      waiting = fn -> script_state(zone, "QuestHoldouts").waiting end
      runs = fn -> Enum.filter(script_list(zone), &(&1.name == "PathHoldout")) end
      check = fn -> trigger(zone, "QuestHoldouts", :on_timer, [:check, nil]) end

      use_unit(zone, one, @panel, @panel_at)
      assert eventually(fn -> objectives(id) == [1, 1, 1, 0] end, 5_000)
      assert @defence in waiting.()
      use_unit(zone, two, @panel, @panel_at)
      assert eventually(fn -> objectives(other) == [1, 1, 1, 0] end, 5_000)

      # (the second use does not put the first one's start off)
      begun =
        for %{action: {:timer, {:begin, @defence}, 2_750, who}} <- Instance.scripts(zone, :log),
            do: who

      assert begun == [one]
      check.()
      assert runs.() == []

      if unquote(gone) == :drops do
        Instance.quest_abandon(zone, one, @quest)
      else
        :ok = BezgelorWorld.GodMode.set(one, false)
        assert {:ok, :killed} = Instance.death_admin(zone, one, :kill)
      end

      trigger(zone, "QuestHoldouts", :on_timer, [{:begin, @defence}, one])
      assert runs.() == []
      assert MapSet.size(waiting.()) == 0
      check.()
      assert [_] = runs.()
    end
  end

  test "the defence's times and waves are those of the recording and the client" do
    h = QuestHoldouts.get(@defence)
    assert %{event: 373, type: 0, world: @world, start: {:use, @panel}, start_after_ms: 2_750} = h

    assert %{initial_spawn_time: 3_000, max_time_between_waves: 45_000, max_event_time: 300_000} =
             h

    assert %{clear_pause_ms: 10_000, vigor?: true, ring: nil} = h

    assert for(w <- h.waves, do: Enum.map(w.spawns, &elem(&1, 0))) == [
             [@scalper, @butcher],
             [@scalper, @tank, @tick],
             [@deadshot, @butcher],
             [@exorcist, @butcher]
           ]

    # (each from any of the client's eight points below the stairs)
    for w <- h.waves, {:any, points} <- w.from do
      assert length(points) == 8

      for {x, _, z} <- points,
          do: assert(distance({x, 0.0, z}, {-22_772.0, 0.0, -28_483.0}) < 10.0)
    end

    assert Holdout.wave_delay_ms(h, 0) == 0
    # (a holdout that begins with the use has no wait)
    assert QuestHoldouts.get(12_996).start_after_ms == 0
  end

  test "the panel brings the four waves, and the last kill does the step", %{id: id, zone: zone} do
    on_quest(id, [1, 1, 0, 0])
    guid = enter_at(zone, id, {-22_801.0, -935.2, -28_491.0})
    assert attackers(zone) == []

    used = System.monotonic_time(:millisecond)
    use_unit(zone, guid, @panel, @panel_at)
    assert eventually(fn -> objectives(id) == [1, 1, 1, 0] end, 5_000)

    assert eventually(fn -> kinds(zone) == [@scalper, @butcher] end, 15_000), inspect(kinds(zone))
    # 2 s of the use, 2.75 s to the start and the event's 3 s to the wave
    assert System.monotonic_time(:millisecond) - used >= 7_700

    for next <- [[@tick, @scalper, @tank], [@butcher, @deadshot], [@exorcist, @butcher], :won] do
      # (read before the kills: the time measured can only be longer than the pause)
      dead = System.monotonic_time(:millisecond)
      for c <- attackers(zone), do: damage(zone, c.entity.guid, guid, 10_000_000)

      if next == :won do
        assert eventually(fn -> objectives(id) == [1, 1, 1, 1] end, 5_000)
      else
        assert eventually(fn -> kinds(zone) == next end, 20_000), inspect({next, kinds(zone)})
        assert System.monotonic_time(:millisecond) - dead >= 9_500
      end
    end
  end
end
