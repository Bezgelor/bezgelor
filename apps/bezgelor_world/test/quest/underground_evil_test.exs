defmodule BezgelorWorld.Quest.UndergroundEvilTest do
  @moduledoc """
  "The Underground Evil" (7145, Malgrave, #1406). Standing at the Thumper did the quest's step, "Vanquish the underground
  evil", without using it and with nothing to fight. A recording shows a holdout: four waves of Rockshells, the last with
  Vile Mineral (`BezgelorData.QuestHoldouts`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry

  @quest 7145
  @step 13_187
  @event 348
  @thumper 34_831
  @thumper_at {3126.2, -878.8, 4204.0}
  @beside {3124.0, -878.5, 4207.5}

  @skitter 34_721
  @blitzer 34_720
  @mineral 34_802

  @waves [
    %{@skitter => 3},
    %{@blitzer => 1, @skitter => 1},
    %{@blitzer => 1, @skitter => 2},
    %{@mineral => 1, @blitzer => 1, @skitter => 2}
  ]

  @success 9
  @patience 30_000

  setup do
    id = 99_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    scripts = for {module, args} <- Registry.lookup(:map, 1061), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 1061,
        instance_id: 895_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, id: id, zone: zone}
  end

  describe "the data" do
    test "the holdout is the step's event, started at the Thumper" do
      assert %{
               quest_id: @quest,
               event: @event,
               start: {:use, @thumper},
               world: 1061,
               type: 0,
               initial_spawn_time: 5_000,
               max_time_between_waves: 45_000,
               max_event_time: 180_000,
               clear_pause_ms: 5_000
             } = h = QuestHoldouts.get(@step)

      assert for(
               w <- h.waves,
               do:
                 Map.new(Enum.group_by(w.spawns, &elem(&1, 0), &elem(&1, 1)), fn {c, n} ->
                   {c, Enum.sum(n)}
                 end)
             ) ==
               @waves
    end

    test "the first wave comes side by side from the client's place in the west, the others at the Thumper" do
      %{waves: [first | rest], position: {x, _, z}} = QuestHoldouts.get(@step)
      {:ok, west} = Store.get_world_location(27_154)
      assert west.worldId == 1061

      for {px, _, pz} <- first.from do
        assert_in_delta px, west.position0, 0.1
        assert abs(pz - west.position2) <= 2.6
        assert :math.sqrt((px - x) ** 2 + (pz - z) ** 2) > 30.0
      end

      assert first.from |> Enum.uniq() |> length() == 3
      for w <- rest, do: assert(Enum.all?(w.from, &is_nil/1))
    end
  end

  describe "the holdout" do
    test "using the Thumper starts it, and the last wave's death does the step", %{
      id: id,
      zone: zone
    } do
      guid = at_thumper(zone, id, [0, 0])
      # (nor the clock that looks for who stands there: the Thumper starts it)
      hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
      use_thumper(zone, guid)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)

      # (the first wave comes by itself, 5 s later; the others when the test says so, however slow the machine)
      hold_timers(zone, run.id, 5_500)
      assert hd(wave_timers(zone)) == 5_000

      for {wave, i} <- Enum.with_index(@waves) do
        if i > 0, do: trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
        # (the client's rows number this event's waves from 1)
        assert next_wave() == {@event, i + 1}
        units = living(zone, wave)
        assert List.last(objectives(id)) == 0
        hold_timers(zone, run.id, 4_000)
        before = wave_timers(zone)
        for c <- units, do: damage(zone, c.entity.guid, guid, 10_000_000)

        # (the pause after this wave: the newest of the run's :wave timers, set by its last death)
        if i < 3 do
          assert eventually(fn -> wave_timers(zone) != before end, @patience),
                 "no pause after wave #{i + 1}"

          assert List.last(wave_timers(zone)) == 5_000, inspect(wave_timers(zone))
        end
      end

      assert ending() == {@event, @success}
      assert eventually(fn -> objectives(id) == [1, 1] end, @patience)
      assert script_errors(zone) == []
    end

    test "walking up to the Thumper without using it does neither step", %{id: id, zone: zone} do
      {:ok, info} = Info.get(@quest)
      for o <- info.objectives, do: refute(ObjectiveRules.location_objective?(o))

      {x, y, z} = @beside
      guid = at_thumper(zone, id, [0, 0], {x + 25.0, y, z})
      Instance.player_moved(zone, guid, @thumper_at, {0.0, 0.0, 0.0})
      # (longer than the 2 s of the check that looks for who stands there)
      Process.sleep(2_500)
      assert objectives(id) == [0, 0]
      assert script(zone, "PathHoldout") == nil
    end

    test "who has used the Thumper starts it by standing there", %{id: id, zone: zone} do
      at_thumper(zone, id, [1, 0])
      assert next_wave() == {@event, 1}
    end
  end

  defp at_thumper(zone, id, progress, position \\ @beside) do
    MemoryStore.save_quest(id, %{
      id: @quest,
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
        character: [level: 43],
        health: 5_000_000
      )

    # (they hit for as long as the test takes: on a busy machine they kill)
    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp use_thumper(zone, guid) do
    [thumper] = creatures_of(zone, @thumper, @thumper_at, 5.0)
    assert :ok = Instance.activate_unit(zone, guid, thumper.entity.guid)
  end

  # The wave's own, not the Rockshells that live there (they come back when they are killed: theirs do not).
  defp living(zone, wave) do
    ours = fn ->
      for kind <- [@skitter, @blitzer, @mineral],
          c <- creatures_of(zone, kind, @thumper_at, 80.0),
          c.entity.health > 0,
          c.spawn_def[:respawn_time_ms] in [0, nil],
          do: c
    end

    kinds = fn -> Enum.frequencies_by(ours.(), & &1.entity.creature_id) end
    assert eventually(fn -> kinds.() == wave end, @patience), inspect(kinds.())
    ours.()
  end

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
end
