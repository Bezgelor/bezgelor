defmodule BezgelorWorld.Quest.DarkMoodieMagicTest do
  @moduledoc """
  "Dark Moodie Magic" (5501, Witchrock Catacombs, #1477). A recording shows a holdout: using the Altar Focus calls a
  Ghostly Witchdoctor, who raises an Ancient Skeleton in each of three waves and dies at the victory
  (`BezgelorData.QuestHoldouts`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Test.SpellPacketDecode

  @quest 5501
  @step 16_341
  @event 148
  @altar 23_785
  @witchdoctor 23_777
  @skeleton 23_775
  @final 23_790
  @beam 30_492
  @at_altar {-5502.876, -918.89, -1694.209}
  @beside {-5501.0, -918.89, -1693.0}
  @marker {-5515.403, -915.485, -1700.503}
  @outside {-5570.0, -918.9, -1700.5}
  @far_away {-5502.876, -918.89, -1500.0}

  # The WorldLocation2 rows: where the Witchdoctor stands, and where a skeleton can come from
  @ledge 17_531
  @points [17_532, 17_533, 17_534]
  @lines [{200_619, 900}, {200_680, 6_900}, {200_681, 12_900}]

  @success 9
  @fail_leave 5
  @patience 30_000

  describe "the data" do
    test "the holdout is the step's event, started at the altar, its first wave announced at once" do
      assert %{
               quest_id: @quest,
               event: @event,
               start: {:use, @altar},
               world: 22,
               type: 0,
               initial_spawn_time: 1,
               max_time_between_waves: 30_000,
               max_event_time: 240_000,
               clear_pause_ms: 3_000,
               waves: [%{delay_ms: 10_000}, %{delay_ms: 0}, %{delay_ms: 0}]
             } = h = QuestHoldouts.get(@step)

      assert for(w <- h.waves, do: w.spawns) == [
               [{@skeleton, 1}],
               [{@skeleton, 1}],
               [{@final, 1}]
             ]

      assert for(l <- h.lines, do: {l.text_id, l.at_ms}) == @lines
      assert Enum.all?(h.lines, &(&1.creature_id == @witchdoctor))
    end

    test "a skeleton comes from one of the client's three points; the Witchdoctor stands at its fourth" do
      h = QuestHoldouts.get(@step)

      for %{from: [{:any, points}]} <- h.waves do
        assert length(points) == 3
        for {point, row} <- Enum.zip(points, @points), do: assert(off(point, row) < 0.1)
      end

      assert [%{on: :start, at: at, dies: true, leave_ms: 3_000, casts: %{attackers: @beam}}] =
               h.leavers

      assert off(at, @ledge) < 0.1
    end
  end

  describe "the holdout" do
    setup do
      id = 98_000 + 10 * System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      scripts = for {module, args} <- Registry.lookup(:map, 22), do: {:map, :all, module, args}

      zone =
        start_zone(
          world_id: 22,
          instance_id: 887_000 + System.unique_integer([:positive]),
          scripts: scripts
        )

      {:ok, id: id, zone: zone}
    end

    test "walking up to the altar or the marker starts nothing and does no step", %{
      id: id,
      zone: zone
    } do
      guid = at_altar(zone, id)

      for to <- [@outside, @marker, @beside],
          do: Instance.player_moved(zone, guid, to, {0.0, 0.0, 0.0})

      trigger(zone, "QuestHoldouts", :on_timer, [:check, nil])

      assert objectives(id) == [0, 0]
      assert script(zone, "PathHoldout") == nil
      assert skeletons(zone) == []
      assert witchdoctors(zone) == []
    end

    @tag timeout: 180_000
    test "the altar calls the Witchdoctor, who raises a skeleton in each of three waves; the last one's death does the step",
         %{id: id, zone: zone} do
      guid = at_altar(zone, id)
      use_altar(zone, guid)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)

      # (the first wave is announced by itself; its skeleton and the other waves come when the test says so)
      hold_timers(zone, run.id, 1_000)

      assert [witchdoctor] = eventually(fn -> some(witchdoctors(zone)) end, @patience)
      assert %{passive: true, invulnerable: true} = witchdoctor.script_flags
      assert next_wave() == {@event, 0}
      assert skeletons(zone) == []
      attackers = eventually(fn -> attackers_timer(zone) end, @patience)
      assert {:timer, {:attackers, 0, 10_000}, 10_000, spawns} = attackers

      for {creature, wave} <- [{@skeleton, 0}, {@skeleton, 1}, {@final, 2}] do
        if wave == 0 do
          trigger(zone, "PathHoldout", :on_timer, [{:attackers, 0, 10_000}, spawns])
        else
          trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
          assert next_wave() == {@event, wave}
        end

        assert [skeleton] = eventually(fn -> some(skeletons(zone)) end, @patience)
        assert skeleton.entity.creature_id == creature
        assert Enum.any?(@points, &(off(skeleton.spawn_position, &1) < 0.2))

        # (his beam, as the player is told of it: at this one, and at none of the earlier ones again)
        beam = SpellPacketDecode.start(await_spell_start(@beam, @patience))
        assert beam.caster_id == witchdoctor.entity.guid
        assert beam.primary_target_id == skeleton.entity.guid
        beams = for {_, {:cast, _, @beam, unit}} <- actions(zone), do: unit
        assert beams == Enum.uniq(beams)

        # (the altar's own step was counted as it was used, and the skeletons' only counts at the end)
        assert %{state: 1, objectives: [1, 0]} = quest(id)
        before = wave_timers(zone)
        damage(zone, skeleton.entity.guid, guid, 10_000_000)

        if wave < 2 do
          assert eventually(fn -> wave_timers(zone) != before end, @patience)
          assert List.last(wave_timers(zone)) == 3_000, inspect(wave_timers(zone))
        end
      end

      assert ending() == {@event, @success}
      assert eventually(fn -> match?(%{state: 2, objectives: [1, 1]}, quest(id)) end, @patience)

      # (he dies, and the record says when his body goes; left alone, the zone removes a body after 30 s)
      await_death(witchdoctor.entity.guid)
      assert [%{leave_ms: leave_ms}] = QuestHoldouts.get(@step).leavers

      assert [^leave_ms] =
               for({_, {:timer, {:leaver, @step, _, _}, ms, _}} <- actions(zone), do: ms)

      assert eventually(fn -> witchdoctors(zone) == [] end, 10_000)
      assert script_errors(zone) == []
    end

    test "when it is lost the Witchdoctor goes at once, and the altar can be used again", %{
      id: id,
      zone: zone
    } do
      guid = at_altar(zone, id)
      use_altar(zone, guid)
      assert [first] = eventually(fn -> some(witchdoctors(zone)) end, @patience)

      Instance.update_entity(zone, guid, &%{&1 | position: @far_away})
      assert ending() == {@event, @fail_leave}
      assert eventually(fn -> witchdoctors(zone) == [] end, @patience)
      refute Enum.any?(actions(zone), &match?({_, {:kill, _}}, &1))

      # (the check would start it too, for one who has used the altar and stands near)
      hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
      Instance.update_entity(zone, guid, &%{&1 | position: @beside})
      use_altar(zone, guid)
      assert [second] = eventually(fn -> some(witchdoctors(zone)) end, @patience)
      assert second.entity.guid != first.entity.guid
      assert Enum.at(objectives(id), 1) == 0
      assert script_errors(zone) == []
    end
  end

  defp at_altar(zone, id) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0],
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [faction_id: 166, class: 4, level: 8],
        health: 5_000_000
      )

    # (they hit for as long as the test takes: on a busy machine they kill)
    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  # (as the client's message does: the zone runs the 2 s cast, and the use counts as it ends)
  defp use_altar(zone, guid) do
    [altar] = creatures_of(zone, @altar, @at_altar, 3.0)
    Instance.activate_unit(zone, guid, altar.entity.guid)
  end

  defp skeletons(zone) do
    for creature <- [@skeleton, @final],
        c <- creatures_of(zone, creature, @at_altar, 60.0),
        c.ai.state != :dead,
        do: c
  end

  defp witchdoctors(zone), do: creatures_of(zone, @witchdoctor, @marker, 5.0)

  defp some([]), do: nil
  defp some(list), do: list

  # How far a point lies from a WorldLocation2 row.
  defp off({x, y, z}, row) do
    {:ok, at} = Store.get_world_location(row)
    :math.sqrt((x - at.position0) ** 2 + (y - at.position1) ** 2 + (z - at.position2) ** 2)
  end

  defp attackers_timer(zone),
    do:
      Enum.find_value(actions(zone), fn {_, a} ->
        if match?({:timer, {:attackers, _, _}, _, _}, a), do: a
      end)

  # The times of the run's :wave timers, in the order they were set (the zone keeps its last 100 actions: read soon).
  defp wave_timers(zone), do: for({_, {:timer, :wave, ms}} <- actions(zone), do: ms)

  defp quest(id), do: Enum.find(MemoryStore.load(id), &(&1.id == @quest))
  defp objectives(id), do: quest(id).objectives

  defp await_death(guid) do
    r = PacketReader.new(await_packet(:server_entity_death_state, @patience))
    {:ok, unit, r} = PacketReader.read_uint32(r)
    {:ok, dead, _} = PacketReader.read_bits(r, 1)
    if {unit, dead} != {guid, 1}, do: await_death(guid)
  end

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
