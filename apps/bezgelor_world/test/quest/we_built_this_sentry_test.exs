defmodule BezgelorWorld.Quest.WeBuiltThisSentryTest do
  @moduledoc """
  "We Built This Sentry" (8574, Dominion, and 8984, Exile; Western Grimvault, #1424). Walking up to each of the
  Eldan sentry turret's four repair points did its step, "Protect Eldan Repair Constructs ... as they repair the ...
  Repair Point", with neither a construct nor an attacker there. A recording of the released game shows a holdout of the
  Defend kind at the Heat Compensators point of 8574: using the point brings three Eldan Repair Constructs, who mend it
  while the waves come, and who go when it is won. The other seven points, whose events are of the same kind, run as
  their records say, modelled on that one (`BezgelorData.QuestHoldouts`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Cinematic.SentryTurret
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.Creatures

  @quest 8574
  # {step, repair point, event, waves, the defenders' WorldLocation2 rows}
  @points [
    {15_272, 42_933, 485, 1, [34_627, 34_628, 34_629]},
    {15_273, 42_937, 487, 1, [34_660, 34_661, 34_662]},
    {15_307, 42_938, 488, 2, [34_689, 34_690, 34_691]},
    {15_308, 42_939, 489, 2, [34_692, 34_693, 34_694]},
    {16_176, 59_236, 561, 1, [41_001, 41_002, 41_003]},
    {16_177, 59_237, 562, 1, [41_004, 41_005, 41_006]},
    {16_178, 59_238, 563, 2, [41_007, 41_008, 41_009]},
    {16_179, 59_240, 564, 2, [41_010, 41_011, 41_012]}
  ]
  # The recording's: the Heat Compensators Repair Point of 8574, in Alpha Sector
  @heat_step 15_308
  @heat 42_939
  @heat_event 489
  @board 43_428
  @construct 42_936
  # "Q8574 Q8984 - Repairing Pod"
  @mend 52_758
  @canimid 51_527
  @buzzard 51_528
  @brancher 51_529
  # (Dominion)
  @faction 166

  @success 9
  @fail_defence 2
  @fail_leave 5
  @patience 30_000

  describe "the data" do
    test "each repair point of both quests is the holdout of its step, of the Defend kind, started by using the point" do
      for {step, point, event, waves, _} <- @points do
        assert %{
                 start: {:use, ^point},
                 event: ^event,
                 type: 1,
                 world: 1061,
                 initial_spawn_time: 7_000,
                 max_time_between_waves: 30_000,
                 max_event_time: 190_000,
                 clear_pause_ms: 9_000,
                 ring: 16_585
               } = h = QuestHoldouts.get(step)

        assert length(h.waves) == waves, "#{step}"
        # (the recording shows the player's buffs, and no Vigor among them)
        refute h.vigor?
        {:ok, info} = Info.get(h.quest_id)
        assert Enum.any?(info.objectives, &(&1.id == step and &1.type == 25 and &1.data == event))
        refute ObjectiveRules.event_stand_in?(Enum.find(info.objectives, &(&1.id == step)))
      end
    end

    test "three constructs stand at the client's three places 7.5 m round each point, and mend it" do
      for {step, _, _, _, rows} <- @points do
        h = QuestHoldouts.get(step)
        assert h.defend == [@construct, @construct, @construct]
        assert h.defend_cast == %{spell: @mend, after_ms: 0}

        # (in the order of the recording's rings; the attackers go for the first)
        assert h.defend_attacked.target == 0
        [west, south, north] = rows

        for {at, row} <- Enum.zip(h.defend_at, [south, west, north]) do
          {:ok, wl} = Store.get_world_location(row)

          assert distance(at, {wl.position0, wl.position1, wl.position2}) < 0.05,
                 "#{step}: #{row}"

          assert_in_delta flat(at, h.position), 7.5, 1.0
        end
      end
    end

    test "the attackers are the kinds seen at the point, and come from 16 to 28 m round it" do
      # (the recording's: two buzzards, then two canimids, both from the south-east)
      assert [%{spawns: [{@buzzard, 2}]}, %{spawns: [{@canimid, 2}]}] =
               QuestHoldouts.get(@heat_step).waves

      for {step, _, _, _, _} <- @points, h = QuestHoldouts.get(step), w <- h.waves do
        for {creature, _} <- w.spawns, do: assert(creature in [@canimid, @buzzard, @brancher])
        assert Enum.sum(for {_, n} <- w.spawns, do: n) == 2

        for from <- w.from do
          d = flat(from, h.position)
          assert d >= 15.0 and d <= 30.0, "#{step}: #{inspect(from)}"
        end
      end
    end
  end

  describe "the Heat Compensators Repair Point" do
    # (a zone for these tests only: the others read the data)
    setup do
      id = 97_000 + 10 * System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      scripts = for {module, args} <- Registry.lookup(:map, 1061), do: {:map, :all, module, args}

      zone =
        start_zone(
          world_id: 1061,
          instance_id: 886_000 + System.unique_integer([:positive]),
          scripts: scripts
        )

      {:ok, id: id, zone: zone}
    end

    test "walking up to it does not do the step, nor start it", %{id: id, zone: zone} do
      # (from 40 m away, outside the step's marker of 26 m, to the point)
      {x, y, z} = point()
      guid = at_point(zone, id, {x + 40.0, y, z})
      Instance.player_moved(zone, guid, {x + 3.0, y, z + 3.0}, nil)
      Process.sleep(2_500)
      trigger(zone, "QuestHoldouts", :on_timer, [:check, nil])
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}
      assert objectives(id) == [0, 0, 0, 0, 0]
      assert script(zone, "PathHoldout") == nil
      assert constructs(zone) == []
    end

    test "using it brings three constructs to their places, turned to the point, who mend it and are in the window",
         %{id: id, zone: zone} do
      guid = at_point(zone, id)
      unit = use_point(zone, guid)
      h = QuestHoldouts.get(@heat_step)
      # (they face the point they mend, 0.7 m from the step's marker)
      [%{entity: %{position: mended}}] = creatures_of(zone, @heat, point(), 3.0)

      units =
        eventually(fn -> match?([_, _, _], constructs(zone)) and constructs(zone) end, @patience)

      assert units, inspect(constructs(zone))

      for at <- h.defend_at do
        c = Enum.min_by(units, &distance(&1.entity.position, at))
        assert distance(c.entity.position, at) < 1.0, inspect({c.entity.position, at})
        {yaw, _, _} = c.entity.rotation
        assert_in_delta angle(yaw - facing(at, mended)), 0.0, 0.05
      end

      # (the status that lists them comes before the first wave, 7 s later: the one sent as it starts lists nobody)
      # (the run asks for it 1 ms after its start, and for no other: its clock would also count the use's handler, which
      # the run starts in)
      assert %{units: in_window, mode: 2, wave: 0xFFFFFFFF} = window()
      statuses = for {"PathHoldout", {:timer, :status, ms}} <- actions(zone), do: ms
      assert statuses == [1], inspect(statuses)
      assert Enum.sort(in_window) == Enum.sort(for c <- units, do: c.entity.guid)

      # (each of the three, at the point: the first as it starts, then as each cast ends)
      casts = for _ <- 1..3, do: spell_start(await_spell_start(@mend, 4_000))

      assert Enum.sort(for {caster, _} <- casts, do: caster) ==
               Enum.sort(for c <- units, do: c.entity.guid)

      assert Enum.all?(casts, fn {_, target} -> target == unit end)
      assert spell_start(await_spell_start(@mend, 4_000)) in casts
    end

    test "two buzzards, then two canimids 9 s after they are dead; the last death does the step and the constructs go",
         %{id: id, zone: zone} do
      guid = at_point(zone, id)
      hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
      use_point(zone, guid)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)

      # (the first wave comes by itself, 7 s later; the second when the test says so, however slow the machine)
      hold_timers(zone, run.id, 8_000)
      assert eventually(fn -> length(constructs(zone)) == 3 end, @patience)

      assert next_wave() == {@heat_event, 0}
      wave = living(zone, %{@buzzard => 2})

      # (south-east of the point, as a pack: side by side across their way, each as far from the place)
      places = Enum.map(wave, & &1.spawn_position)
      far = for at <- places, do: flat(at, QuestHoldouts.get(@heat_step).position)

      for d <- far, do: assert_in_delta(d, 24.8, 1.0)
      assert Enum.max(far) - Enum.min(far) < 0.5

      for {a, i} <- Enum.with_index(places),
          {b, j} <- Enum.with_index(places),
          i < j,
          do: assert(distance(a, b) >= 2.0, inspect(places))

      before = wave_timers(zone)
      kill(zone, wave, guid)

      assert Enum.all?(wave, &is_number(&1.spawn_def[:floor]))
      # (the dead lie on the station's floor, not on the terrain far below it)
      for %{entity: %{guid: dead}} <- wave do
        assert %{ai: %{state: :dead}, entity: %{position: {_, y, _}}} =
                 Instance.get_creature(zone, dead)

        assert_in_delta y, -952.9, 2.5
      end

      assert eventually(fn -> wave_timers(zone) != before end, @patience),
             "no pause after the first wave"

      assert List.last(wave_timers(zone)) == 9_000, inspect(wave_timers(zone))
      assert objectives(id) == [0, 0, 0, 0, 0]

      trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
      assert next_wave() == {@heat_event, 1}
      wave = living(zone, %{@canimid => 2})
      assert length(constructs(zone)) == 3
      kill(zone, wave, guid)

      assert ending() == {@heat_event, @success}
      assert eventually(fn -> objectives(id) == [0, 0, 0, 1, 0] end, @patience)
      assert eventually(fn -> constructs(zone) == [] end, @patience)
      # (the point stays, as on the recording)
      assert [_] = creatures_of(zone, @heat, point(), 3.0)
      assert script_errors(zone) == []
    end

    test "the constructs' death loses it, and using the point again starts it again", %{
      id: id,
      zone: zone
    } do
      guid = at_point(zone, id)
      hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
      use_point(zone, guid)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
      hold_timers(zone, run.id, 3_000)

      units =
        eventually(fn -> match?([_, _, _], constructs(zone)) and constructs(zone) end, @patience)

      assert units
      die(zone, units, guid)
      assert ending() == {@heat_event, @fail_defence}
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
      assert objectives(id) == [0, 0, 0, 0, 0]

      use_point(zone, guid)
      assert eventually(fn -> length(constructs(zone)) == 3 end, @patience)

      assert %{event: @heat_event} =
               status(await_packet(:server_path_soldier_holdout_status, @patience))
    end

    test "a player who goes away loses it, and the constructs go", %{id: id, zone: zone} do
      guid = at_point(zone, id)
      hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
      use_point(zone, guid)
      assert eventually(fn -> length(constructs(zone)) == 3 end, @patience)

      Instance.player_moved(zone, guid, {-700.3, -952.5, -3250.0}, nil)
      trigger(zone, "PathHoldout", :on_timer, [:area, nil])
      assert ending() == {@heat_event, @fail_leave}
      assert eventually(fn -> constructs(zone) == [] end, @patience)
      assert objectives(id) == [0, 0, 0, 0, 0]
    end

    test "the Turret Control Board brings the turret in: the cinematic plays, once", %{
      id: id,
      zone: zone
    } do
      guid = at_point(zone, id, {-718.6, -946.0, -3563.8}, [1, 1, 1, 1, 0])
      [board] = creatures_of(zone, @board, {-718.6, -946.0, -3566.8}, 2.0)
      refute_packet(:server_cinematic_notify, 300)
      Instance.activate_unit(zone, guid, board.entity.guid)
      ms = SentryTurret.duration_ms()

      assert <<7::little-16, 2::little-16, ^ms::little-32, _::binary>> =
               await_packet(:server_cinematic_notify, @patience)

      assert_action(zone, {:cinematic, ^guid, SentryTurret})
      assert eventually(fn -> objectives(id) == [1, 1, 1, 1, 1] end, @patience)
      await_packet(:server_cinematic_complete)

      {:ok, _} = Instance.quest_command(zone, guid, {:complete, @quest})
      refute_packet(:server_cinematic_notify, 500)
    end
  end

  # The step's marker, WorldLocation2 34508, 0.7 m from the point.
  defp point do
    {:ok, at} = Store.get_world_location(34_508)
    {at.position0, at.position1, at.position2}
  end

  defp at_point(zone, id, at \\ nil, objectives \\ [0, 0, 0, 0, 0]) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      checklist: %{},
      reset: nil
    })

    {x, y, z} = point()

    guid =
      enter(zone, connection(),
        id: id,
        position: at || {x + 3.0, y, z + 3.0},
        character: [level: 47, faction_id: @faction],
        health: 5_000_000
      )

    # (they bite for as long as the test takes: on a busy machine they kill)
    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp use_point(zone, guid) do
    [unit] = creatures_of(zone, @heat, point(), 3.0)
    Instance.activate_unit(zone, guid, unit.entity.guid)
    unit.entity.guid
  end

  # They lose their health to their attackers' hits only, which the run takes from it: made to take a blow, they die of it.
  defp die({world, instance} = zone, units, guid) do
    guarded? = &match?(%{script_flags: %{invulnerable: true}}, &1)

    assert eventually(
             fn -> Enum.count(constructs(zone), guarded?) == length(units) end,
             @patience
           )

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      creatures =
        for c <- units, reduce: state.zone_creatures do
          creatures ->
            Creatures.update(
              creatures,
              c.entity.guid,
              &put_in(&1, [:script_flags, :invulnerable], false)
            )
        end

      %{state | zone_creatures: creatures}
    end)

    for c <- units, do: damage(zone, c.entity.guid, guid, 100_000_000)
  end

  defp constructs(zone),
    do: for(c <- creatures_of(zone, @construct, point(), 20.0), c.entity.health > 0, do: c)

  # The wave's own rows, which nobody else at the point has.
  defp living(zone, wave) do
    ours = fn ->
      for kind <- [@canimid, @buzzard, @brancher],
          c <- creatures_of(zone, kind, point(), 60.0),
          c.entity.health > 0,
          do: c
    end

    kinds = fn -> Enum.frequencies_by(ours.(), & &1.entity.creature_id) end
    assert eventually(fn -> kinds.() == wave end, @patience), inspect(kinds.())
    ours.()
  end

  defp kill(zone, units, guid),
    do: for(c <- units, do: damage(zone, c.entity.guid, guid, 100_000_000))

  # The times of the run's :wave timers, in the order they were set (the zone keeps its last 100 actions: read soon).
  defp wave_timers(zone), do: for({_, {:timer, :wave, ms}} <- actions(zone), do: ms)

  defp objectives(id),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == @quest && &1.objectives))

  defp next_wave do
    r = PacketReader.new(await_packet(:server_path_soldier_hold_out_next_wave, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    {event, wave}
  end

  defp ending do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_end, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end

  # The first status that names some (the one sent as the run starts comes before they are there).
  defp window do
    case status(await_packet(:server_path_soldier_holdout_status, @patience)) do
      %{event: @heat_event, units: [_ | _]} = status -> status
      _ -> window()
    end
  end

  defp status(data) do
    r = PacketReader.new(data)
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, count, r} = PacketReader.read_bits(r, 32)

    {units, r} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {:ok, unit, r} = PacketReader.read_bits(r, 32)
        {:ok, _value, r} = PacketReader.read_bits(r, 32)
        {unit, r}
      end)

    {:ok, _beacon, r} = PacketReader.read_bits(r, 32)
    {:ok, _boss, r} = PacketReader.read_bits(r, 1)
    {:ok, mode, r} = PacketReader.read_bits(r, 32)
    {:ok, clock, r} = PacketReader.read_bits(r, 32)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    %{event: event, units: units, mode: mode, wave: wave, clock: clock}
  end

  # {caster, primary target} of a ServerSpellStart
  defp spell_start(data) do
    r = PacketReader.new(data)
    {:ok, _cast, r} = PacketReader.read_uint32(r)
    {:ok, _spell, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, r} = PacketReader.read_uint32(r)
    {:ok, _, r} = PacketReader.read_uint16(r)
    {:ok, target, _} = PacketReader.read_uint32(r)
    {caster, target}
  end

  defp facing({x, _, z}, {lx, _, lz}), do: :math.atan2(-(lx - x), -(lz - z))

  # (an angle within -pi..pi)
  defp angle(a), do: :math.atan2(:math.sin(a), :math.cos(a))

  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
  defp flat({x1, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
