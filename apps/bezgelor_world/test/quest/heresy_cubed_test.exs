defmodule BezgelorWorld.Quest.HeresyCubedTest do
  @moduledoc """
  "Heresy Cubed" (8568 Dominion, 7372 Exile, Malgrave, #2049). Investigating the "idol", a Deactivated Probe, did the
  first step, and standing there the second, "Survive the attacking Probes", with no probe to fight. A recording shows a
  holdout: four waves of three from the machine beside it (`BezgelorData.QuestHoldouts`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @event 366
  # {quest, "Survive the attacking Probes"}
  @quests [{8568, 15_258}, {7372, 13_601}]
  @idol 36_163
  @idol_at {2987.63, -842.5, 3682.86}
  # beside it, as the recording's player kneels
  @beside {2985.6, -842.5, 3682.9}

  @probe 37_490
  @executioner 37_492
  @defender 37_493
  @execution 36_144
  @neutralization 36_140
  @termination 36_141

  # "Exo-Lab - Teleport In - Fluff Spell"
  @flash 29_569

  # WorldLocation2 28385, 28383 and 28384, in front of the machine
  @north {2993.7, -842.2, 3673.1}
  @middle {2995.0, -842.5, 3679.8}
  @south {2997.3, -842.5, 3684.8}

  @waves [
    [{@probe, @north}, {@probe, @middle}, {@probe, @south}],
    [{@executioner, @south}, {@probe, @middle}, {@probe, @north}],
    [{@defender, @north}, {@probe, @middle}, {@probe, @south}],
    [{@execution, @north}, {@neutralization, @middle}, {@termination, @south}]
  ]

  @success 9
  @patience 30_000

  setup do
    id = 98_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    scripts = for {module, args} <- Registry.lookup(:map, 1061), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 1061,
        instance_id: 890_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, id: id, zone: zone}
  end

  describe "the data" do
    test "the Exile's quest and the Dominion's have the same holdout, started at the idol" do
      for {quest, step} <- @quests do
        assert %{
                 quest_id: ^quest,
                 event: @event,
                 start: {:use, @idol},
                 world: 1061,
                 type: 0,
                 ring: 16_585,
                 initial_spawn_time: 3_000,
                 max_time_between_waves: 30_000,
                 max_event_time: 180_000,
                 clear_pause_ms: 15_000
               } = h = QuestHoldouts.get(step)

        assert for(w <- h.waves, do: Enum.sort(attackers(w))) ==
                 for(w <- @waves, do: Enum.sort(w))
      end
    end

    test "the attackers come from the client's three places at the machine" do
      for {id, {x, y, z}} <- [{28_385, @north}, {28_383, @middle}, {28_384, @south}] do
        {:ok, at} = Store.get_world_location(id)
        assert at.worldId == 1061

        for {a, b} <- [{at.position0, x}, {at.position1, y}, {at.position2, z}],
            do: assert_in_delta(a, b, 0.1)
      end
    end

    test "the quest marks the attackers of the client's target group, which are among them" do
      {:ok, info} = BezgelorWorld.Quest.Info.get(8568)
      step = Enum.find(info.objectives, &(&1.id == 15_258))
      assert step.type == 25 and step.data == @event

      {:ok, group} = Store.get_target_group(step.target_group)
      marked = for i <- 0..6, id = Map.get(group, :"data#{i}"), id not in [0, nil], do: id
      assert Enum.sort(marked) == Enum.sort([@probe, @neutralization, @termination, @execution])

      attackers = for w <- QuestHoldouts.get(15_258).waves, {c, _} <- w.spawns, uniq: true, do: c
      assert marked -- attackers == []
    end
  end

  describe "the holdout" do
    for {quest, _step} <- @quests do
      test "investigating the idol starts it, and the last wave's death does the step (#{quest})",
           %{id: id, zone: zone} do
        quest = unquote(quest)
        guid = beside_idol(zone, id, quest, [0, 0])

        # (nor the clock that looks for who stands there: the idol starts it)
        hold_timers(zone, script_id(zone, "QuestHoldouts"), 0)
        use_idol(zone, guid)

        # (the first wave comes by itself, 3 s later; the others when the test says so, however slow the machine)
        hold_timers(zone, script_id(zone, "PathHoldout"), 4_000)

        for {wave, i} <- Enum.with_index(@waves) do
          if i > 0, do: trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
          assert next_wave() == {@event, i}
          units = living(zone, wave)
          assert spawned(zone) |> Enum.take(-3) |> Enum.sort() == Enum.sort(wave)
          assert objectives(id, quest) == [1, 0]
          for c <- units, do: damage(zone, c.entity.guid, guid, 10_000_000)

          if i < 3,
            do:
              assert(
                eventually(fn -> pauses(zone) == List.duplicate(15_000, i + 1) end, @patience)
              )
        end

        assert ending() == {@event, @success}
        assert eventually(fn -> objectives(id, quest) == [1, 1] end, @patience)
        assert script_errors(zone) == []
      end
    end

    test "the probes fight who investigated", %{id: id, zone: zone} do
      guid = beside_idol(zone, id, 8568, [0, 0])
      use_idol(zone, guid)
      assert next_wave() == {@event, 0}
      units = living(zone, hd(@waves))

      for c <- units,
          do:
            assert(
              eventually(
                fn -> Instance.get_creature(zone, c.entity.guid).ai.state == :combat end,
                @patience
              )
            )
    end

    test "the Flamedancer probes come in a green flash, once each", %{id: id, zone: zone} do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.1)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
      guid = beside_idol(zone, id, 8568, [0, 0])
      hold_timers(zone, script_id(zone, "QuestHoldouts"), 0)
      use_idol(zone, guid)

      # (the run's limit, 18 s at this pace, is held: a slow machine does not end it; its 3 s between waves are not)
      hold_timers(zone, script_id(zone, "PathHoldout"), 4_000)

      # (nobody is killed: the clock brings the waves, and the ones before are still there. The flashes are counted as the
      # player gets them: the zone's record of script actions holds the last 100 of all its scripts, and on a slow
      # machine the others' push the first flashes out of it)
      waves = for i <- 0..3, do: packets_to_wave(i)
      living(zone, List.flatten(@waves))
      flashed = waves |> List.flatten() |> Enum.flat_map(&flash/1)
      flashed = flashed ++ more_flashes(9 - length(flashed), System.monotonic_time(:millisecond) + @patience)
      Process.sleep(200)
      flashed = flashed ++ Enum.flat_map(packets_so_far(zone, guid), &flash/1)

      assert length(flashed) == 9, inspect(flashed)
      assert length(Enum.uniq(flashed)) == 9
      kinds = for unit <- flashed, do: Instance.get_creature(zone, unit).entity.creature_id
      assert Enum.frequencies(kinds) == %{@probe => 7, @executioner => 1, @defender => 1}
    end

    test "who comes with the flash" do
      {:ok, spell} = Store.get(:spells, @flash)
      assert spell.description =~ "Teleport In - Fluff Spell"

      for {_quest, step} <- @quests,
          do:
            assert(
              QuestHoldouts.get(step).arrival == %{
                @probe => @flash,
                @executioner => @flash,
                @defender => @flash
              }
            )
    end

    test "coming to the idol does not do the second step", %{id: id, zone: zone} do
      {:ok, info} = BezgelorWorld.Quest.Info.get(8568)

      for o <- info.objectives,
          do: refute(BezgelorWorld.Quest.ObjectiveRules.location_objective?(o))

      # The report: the first step done, the player comes to the idol. (No run starts: its check is held.)
      hold_timers(zone, script_id(zone, "QuestHoldouts"), 0)
      {x, y, z} = @beside
      guid = beside_idol(zone, id, 8568, [1, 0], {x - 20.0, y, z})
      Instance.player_moved(zone, guid, @idol_at, {0.0, 0.0, 0.0})
      # (the move is a cast: a call after it comes after it)
      assert script_errors(zone) == []
      assert objectives(id, 8568) == [1, 0]
    end

    test "who lost it fights again by standing there", %{id: id, zone: zone} do
      beside_idol(zone, id, 8568, [1, 0])
      assert next_wave() == {@event, 0}
    end
  end

  defp attackers(%{spawns: spawns, from: from}),
    do: spawns |> Enum.flat_map(fn {c, n} -> List.duplicate(c, n) end) |> Enum.zip(from)

  defp beside_idol(zone, id, quest, progress, position \\ @beside) do
    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: progress,
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 45],
        health: 5_000_000
      )

    # (the probes shoot for as long as the test takes: on a busy machine they kill)
    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  # The id of a script that must be running (a run starts a moment after the idol is used).
  defp script_id(zone, name) do
    s = eventually(fn -> script(zone, name) end, @patience)
    assert s, "no script #{name} runs in world 1061"
    s.id
  end

  defp use_idol(zone, guid) do
    [idol] = creatures_of(zone, @idol, @idol_at, 5.0)
    assert :ok = Instance.activate_unit(zone, guid, idol.entity.guid)
  end

  defp living(zone, wave) do
    wanted = wave |> Enum.map(&elem(&1, 0)) |> Enum.sort()
    kinds = @waves |> List.flatten() |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    living = fn ->
      for k <- kinds, c <- creatures_of(zone, k, @idol_at, 60.0), c.entity.health > 0, do: c
    end

    assert eventually(
             fn -> Enum.sort(Enum.map(living.(), & &1.entity.creature_id)) == wanted end,
             @patience
           ),
           inspect(Enum.map(living.(), & &1.entity.creature_id))

    living.()
  end

  # The waits from a wave's death to the next (the others are the first wave's 3 s and the clock's 30).
  defp pauses(zone),
    do: for({_, {:timer, :wave, ms}} <- actions(zone), ms not in [3_000, 30_000], do: ms)

  # Who was spawned, and where, in order.
  defp spawned(zone), do: for({_, {:spawn, c, at, %{tag: :wave}}} <- actions(zone), do: {c, at})

  defp objectives(id, quest),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == quest && &1.objectives))

  defp next_wave, do: wave(await_packet(:server_path_soldier_hold_out_next_wave, @patience))

  defp wave(data) do
    r = PacketReader.new(data)
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    {event, wave}
  end

  # Every packet up to the call of the next wave, which must be wave `i`.
  defp packets_to_wave(i) do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"

        if op == :server_path_soldier_hold_out_next_wave do
          assert wave(data) == {@event, i}
          []
        else
          [{op, data} | packets_to_wave(i)]
        end
    after
      @patience -> flunk("wave #{i} was not called")
    end
  end

  # Up to `n` more flashes, until `deadline`.
  defp more_flashes(n, _deadline) when n <= 0, do: []

  defp more_flashes(n, deadline) do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        units = flash({op, data})
        units ++ more_flashes(n - length(units), deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> []
    end
  end

  # Who comes in the flash by this packet: `[unit]` or `[]`.
  defp flash({:server_spell_start, data}), do: for({@flash, unit} <- [spell_start(data)], do: unit)
  defp flash(_packet), do: []

  # ServerSpellStart: the cast's id, its spell with root and parent (18 bits each), and who casts it.
  defp spell_start(data) do
    {:ok, _cast, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {spell, caster}
  end

  defp ending do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_end, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end
end
