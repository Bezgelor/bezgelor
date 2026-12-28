defmodule BezgelorWorld.Quest.HazardPayTest do
  @moduledoc """
  "Hazard Pay" (7166, Malgrave, #2040). Walking up to the rock did its only step, "Protect the Assistant Jr. Field
  Marketing Agent from attacking canimid", with neither the assistant nor a canimid there. A recording shows him on the
  rock and, once he is talked to, five waves (`BezgelorData.QuestHoldouts`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.VisibilityGates

  @quest 7166
  @step 13_251
  @event 355
  @assistant 34_967
  @rock {953.82, -962.54, 3915.02}
  @beside {951.8, -962.4, 3915.0}

  @runt 57_035
  @yearling 57_036
  @burrower 57_038

  # {who comes, the WorldLocation2 they come from}
  @waves [
    {%{@yearling => 1, @runt => 1}, 27_404},
    {%{@runt => 3}, 27_403},
    {%{@yearling => 1, @runt => 2}, 27_405},
    {%{@runt => 5}, 27_407},
    {%{@burrower => 1, @runt => 2}, 27_406}
  ]

  @success 9
  @patience 30_000

  describe "the data" do
    test "the holdout is the step's event, started by talking to the assistant, who says the client's lines" do
      assert %{
               quest_id: @quest,
               event: @event,
               start: {:talk, @assistant},
               world: 1061,
               type: 0,
               initial_spawn_time: 2_000,
               max_time_between_waves: 32_000,
               max_event_time: 240_000,
               clear_pause_ms: 5_000,
               # (the recording shows the player's buffs, and no Vigor among them)
               vigor?: false,
               lines: [%{text_id: deployed}, %{text_id: rock}]
             } = QuestHoldouts.get(@step)

      assert {:ok, "I deployed the new Subterranean Marketing Delivery System" <> _} =
               BezgelorData.get_text(deployed)

      assert {:ok, "So far, they haven't responded favorably." <> _} = BezgelorData.get_text(rock)
    end

    test "he is hidden from who has done it: 13631 is the quest achieved or completed" do
      assert VisibilityGates.gate(@assistant) == {:not, 13_631}
      {:ok, row} = Store.get_prerequisite(13_631)
      assert {row.objectId0, row.value0, row.objectId1, row.value1} == {@quest, 2, @quest, 3}
      {:ok, call} = Store.get(:communicator_messages, 3519)
      assert {call.quest00, call.state00, call.worldZoneId} == {@quest, 2, 1890}
    end

    test "each wave comes from another of the client's five places round the rock" do
      for {{who, place}, w} <- Enum.zip(@waves, QuestHoldouts.get(@step).waves) do
        {:ok, at} = Store.get_world_location(place)
        assert Map.new(w.spawns) == who

        for {x, z} <- w.from,
            do: assert(abs(x - at.position0) < 0.1 and abs(z - at.position2) < 0.1)
      end
    end
  end

  describe "who comes from one point" do
    test "stands side by side there, across the way to the place; one alone stands on the point" do
      pack = for _ <- 1..3, do: {@runt, {0.0, 30.0}}

      assert Holdout.abreast(pack, {0.0, 5.0, 0.0}) ==
               for(x <- [-2.5, 0.0, 2.5], do: {@runt, {x, 30.0}})

      assert [{1, {_, 7.0, 10.0}}, {2, {_, 7.0, 10.0}}] =
               Holdout.abreast([{1, {0.0, 7.0, 10.0}}, {2, {0.0, 7.0, 10.0}}], {0.0, 0.0, 0.0})

      others = [{1, {3.0, 4.0}}, {2, nil}, {3, nil}, {4, {1.0, 2.0, 3.0}}]
      assert Holdout.abreast(others, {0.0, 0.0, 0.0}) == others
    end
  end

  describe "the holdout" do
    # (a zone for these tests only: the others read the data)
    setup do
      id = 96_000 + 10 * System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      scripts = for {module, args} <- Registry.lookup(:map, 1061), do: {:map, :all, module, args}

      zone =
        start_zone(
          world_id: 1061,
          instance_id: 885_000 + System.unique_integer([:positive]),
          scripts: scripts
        )

      {:ok, id: id, zone: zone}
    end

    test "talking to the assistant starts it, and the last wave's death does the step", %{
      id: id,
      zone: zone
    } do
      guid = on_rock(zone, id)
      # (nor the clock that looks for who stands there, every 2 s: he starts it)
      hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
      talk(zone, guid)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)

      # (the first wave comes by itself, 2 s later; the others when the test says so, however slow the machine)
      hold_timers(zone, run.id, 3_000)

      for {{wave, place}, i} <- Enum.with_index(@waves) do
        if i > 0, do: trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
        assert next_wave() == {@event, i}
        units = living(zone, wave)
        assert objectives(id) == [0]

        {:ok, at} = Store.get_world_location(place)
        places = for c <- units, {x, _, z} = c.spawn_position, do: {x, z}
        assert length(Enum.uniq(places)) == length(units), "two in one place: #{inspect(places)}"

        for {x, z} <- places,
            do: assert(:math.sqrt((x - at.position0) ** 2 + (z - at.position2) ** 2) < 5.1)

        # (he stays in the player's view to the end)
        [%{entity: %{guid: him}}] = creatures_of(zone, @assistant, @rock, 3.0)
        refute_received {:connection_message, {:hide_creature, ^him}}

        before = wave_timers(zone)
        for c <- units, do: damage(zone, c.entity.guid, guid, 10_000_000)

        # (the pause after this wave: the newest of the run's :wave timers, set by its last death; the last wave has none)
        if i < 4 do
          assert eventually(fn -> wave_timers(zone) != before end, @patience),
                 "no pause after wave #{i + 1}"

          assert List.last(wave_timers(zone)) == 5_000, inspect(wave_timers(zone))
        end
      end

      assert ending() == {@event, @success}
      assert eventually(fn -> objectives(id) == [1] end, @patience)

      # (he goes from the player's view as the step is done; he calls from the camp later, which the client does itself)
      assert [%{entity: %{guid: assistant}}] = creatures_of(zone, @assistant, @rock, 3.0)
      assert_receive {:connection_message, {:hide_creature, ^assistant}}, @patience
      assert script_errors(zone) == []
    end

    test "the canimid go for him: he is hurt, and whole again once the wave is dead", %{
      id: id,
      zone: zone
    } do
      guid = on_rock(zone, id)
      talk(zone, guid)
      assert next_wave() == {@event, 0}

      health = fn ->
        for(
          c <- creatures_of(zone, @assistant, @rock, 3.0),
          do: c.entity.health / c.entity.max_health
        )
      end

      assert eventually(fn -> hd(health.()) < 1 end, @patience)

      for c <- living(zone, elem(hd(@waves), 0)),
          do: damage(zone, c.entity.guid, guid, 10_000_000)

      assert eventually(fn -> health.() == [1.0] end, @patience), inspect(health.())
    end

    test "being on the rock does not do the step, nor start it", %{id: id, zone: zone} do
      on_rock(zone, id)
      {:ok, %{objectives: [step]}} = Info.get(@quest)
      refute ObjectiveRules.location_objective?(step)
      trigger(zone, "QuestHoldouts", :on_timer, [:check, nil])
      assert objectives(id) == [0]
      assert script(zone, "PathHoldout") == nil
    end
  end

  defp on_rock(zone, id) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0],
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [level: 42],
        health: 5_000_000
      )

    # (they bite for as long as the test takes: on a busy machine they kill)
    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp talk(zone, guid) do
    [assistant] = creatures_of(zone, @assistant, @rock, 3.0)
    Instance.entity_interact(zone, guid, assistant.entity.guid)
  end

  # The wave's own rows, which nobody else in the plains has.
  defp living(zone, wave) do
    ours = fn ->
      for kind <- [@runt, @yearling, @burrower],
          c <- creatures_of(zone, kind, @rock, 80.0),
          c.entity.health > 0,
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
