defmodule BezgelorWorld.Quest.RecognitionOfFaithTest do
  @moduledoc """
  "Recognition of Faith" (6606, Ellevar, #1562). Walking up to the Provisions did its step "Protect the Provisions", with
  no attacker there. A recording shows three waves once the Provisions are collected (`BezgelorData.QuestHoldouts`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry

  @quest 6606
  @step 10_425
  @event 289
  @provisions 30_662
  # "Soldier Holdout Ring"
  @ring 16_585

  @creepling 31_023
  @widow 31_024
  @weaver 31_025
  @limbripper 45_878

  # {who comes, the WorldLocation2 they come from}
  @waves [
    {%{@weaver => 4}, 23_474},
    {%{@widow => 1, @weaver => 1, @creepling => 1}, 23_473},
    {%{@limbripper => 1}, 23_471}
  ]

  # "The delicious scent of the provisions attracts hungry wildlife. ...", and Toric's Datachron call
  @scent 281_168
  @call 5_105

  @success 9
  @patience 30_000

  describe "the data" do
    test "the holdout is the step's event, started by collecting the Provisions" do
      assert %{
               quest_id: @quest,
               event: @event,
               start: {:use, @provisions},
               starter_goes?: true,
               world: 22,
               type: 0,
               initial_spawn_time: 2_500,
               max_time_between_waves: 25_000,
               max_event_time: 150_000,
               clear_pause_ms: 5_000,
               ring: @ring,
               levels: {6, 7},
               lines: [%{on: :start, panel: @scent}, %{on: :won, message: @call}]
             } = QuestHoldouts.get(@step)

      assert {:ok, "The delicious scent of the provisions" <> _} = BezgelorData.get_text(@scent)
    end

    test "each wave comes from another of the client's places round the Provisions" do
      for {{who, place}, w} <- Enum.zip(@waves, QuestHoldouts.get(@step).waves) do
        {:ok, at} = Store.get_world_location(place)

        assert Enum.reduce(w.spawns, %{}, fn {c, n}, m -> Map.update(m, c, n, &(&1 + n)) end) ==
                 who

        assert length(Enum.uniq(w.from)) == length(w.from), "two in one place"

        for from <- w.from do
          assert is_tuple(from), "an attacker without a point"
          {x, z} = {elem(from, 0), elem(from, tuple_size(from) - 1)}
          assert :math.sqrt((x - at.position0) ** 2 + (z - at.position2) ** 2) < 12.5
        end
      end
    end
  end

  describe "the holdout" do
    setup do
      id = 97_000 + 10 * System.unique_integer([:positive])
      for i <- 0..2, do: MemoryStore.reset(id + i)
      on_exit(fn -> for i <- 0..2, do: MemoryStore.reset(id + i) end)
      scripts = for {module, args} <- Registry.lookup(:map, 22), do: {:map, :all, module, args}

      zone =
        start_zone(
          world_id: 22,
          instance_id: 886_000 + System.unique_integer([:positive]),
          scripts: scripts
        )

      {:ok, id: id, zone: zone}
    end

    test "collecting the Provisions starts it, and the last wave's death does the step", %{
      id: id,
      zone: zone
    } do
      guid = at_provisions(zone, id)

      sacks = start(zone, guid)

      {:ok, text, _} =
        PacketReader.read_bits(
          PacketReader.new(await_packet(:server_story_panel_custom_show, @patience)),
          32
        )

      assert text == @scent

      for {{wave, _place}, i} <- Enum.with_index(@waves) do
        if i > 0, do: trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
        assert next_wave() == {@event, i}
        units = living(zone, wave)
        assert Enum.at(objectives(id), 1) == 0
        # (the Provisions stay all through the fight)
        refute sacks in Instance.hidden_units(zone, guid)
        for c <- units, do: damage(zone, c.entity.guid, guid, 10_000_000)
      end

      assert ending() == {@event, @success}
      assert eventually(fn -> match?([1, 1 | _], objectives(id)) end, @patience)

      # (they are gone from the view of who won, as in the recording)
      assert eventually(
               fn -> sacks in Instance.hidden_units(zone, guid) end,
               @patience
             )

      assert eventually(
               fn ->
                 Enum.any?(
                   actions(zone),
                   &match?({_, {:talking_head, [^guid], {:message, @call}}}, &1)
                 )
               end,
               @patience
             )

      assert script_errors(zone) == []
    end

    @tag :terrain
    test "every attacker comes in on the ground, at level 6 or 7", %{id: id, zone: zone} do
      guid = at_provisions(zone, id)
      start(zone, guid)

      for {{wave, _place}, i} <- Enum.with_index(@waves) do
        if i > 0, do: trigger(zone, "PathHoldout", :on_timer, [:wave, nil])

        for c <- living(zone, wave) do
          {x, y, z} = c.spawn_position
          assert_in_delta y, BezgelorData.Terrain.height_at(22, x, z), 1.0
          assert c.entity.level in 6..7
          damage(zone, c.entity.guid, guid, 10_000_000)
        end
      end
    end

    test "the Provisions go for each who collected them, stay for who did not, and Toric calls all",
         %{
           id: id,
           zone: zone
         } do
      [first, second, without] = guids = for i <- 0..2, do: at_provisions(zone, id + i)
      sacks = start(zone, first)
      # (one collects them at a time: the spell keeps them busy for the others, 33 s)
      {world, instance} = zone
      [%{incarnation: life}] = creatures_of(zone, @provisions, place(), 5.0)
      send(GenServer.whereis(Instance.via_tuple(world, instance)), {:clear_busy, sacks, life})
      Instance.activate_unit(zone, second, sacks)
      assert eventually(fn -> match?([1 | _], objectives(id + 1)) end, @patience)

      for {{wave, _place}, i} <- Enum.with_index(@waves) do
        if i > 0, do: trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
        for c <- living(zone, wave), do: damage(zone, c.entity.guid, first, 10_000_000)
      end

      assert eventually(fn -> match?([0, 1 | _], objectives(id + 2)) end, @patience)

      for guid <- [first, second],
          do: assert(eventually(fn -> sacks in Instance.hidden_units(zone, guid) end, @patience))

      called = fn ->
        Enum.find_value(actions(zone), fn
          {_, {:talking_head, to, {:message, @call}}} -> Enum.sort(to)
          _ -> nil
        end)
      end

      assert eventually(called, @patience) == Enum.sort(guids)
      refute sacks in Instance.hidden_units(zone, without)
      assert script_errors(zone) == []
    end

    test "standing at the Provisions does not do the step, nor start it", %{id: id, zone: zone} do
      at_provisions(zone, id)
      {:ok, %{objectives: objectives}} = Info.get(@quest)
      step = Enum.find(objectives, &(&1.id == @step))
      refute ObjectiveRules.location_objective?(step)
      trigger(zone, "QuestHoldouts", :on_timer, [:check, nil])
      assert Enum.all?(objectives(id), &(&1 == 0))
      assert script(zone, "PathHoldout") == nil
    end
  end

  # The Provisions collected, and the run begun: its first wave comes by itself, 2.5 s later, the others when the test
  # says so (`living/2` holds all timers of the run from then on). The clock that looks for who stands there (every 2 s)
  # is not started again: collecting them starts it. Toric's call is due at once.
  defp start(zone, guid) do
    hold_timers(zone, script(zone, "QuestHoldouts").id, 1_000)
    [sacks] = creatures_of(zone, @provisions, place(), 5.0)
    Instance.activate_unit(zone, guid, sacks.entity.guid)
    run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
    assert run, "no holdout runs"
    hold_timers(zone, run.id, 3_000)
    sacks.entity.guid
  end

  defp place, do: QuestHoldouts.get(@step).position

  defp at_provisions(zone, id) do
    {:ok, %{objectives: objectives}} = Info.get(@quest)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: Enum.map(objectives, fn _ -> 0 end),
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: place(),
        character: [level: 6, faction_id: 166],
        health: 5_000_000
      )

    # (they bite for as long as the test takes: on a busy machine they kill)
    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  # The wave's attackers: the same creatures live round there, and come back when they die.
  defp living(zone, wave) do
    ours = fn ->
      for kind <- [@creepling, @widow, @weaver, @limbripper],
          c <- creatures_of(zone, kind, place(), 80.0),
          c.entity.health > 0,
          c.spawn_def[:respawn_time_ms] in [0, nil],
          do: c
    end

    kinds = fn -> Enum.frequencies_by(ours.(), & &1.entity.creature_id) end
    assert eventually(fn -> kinds.() == wave end, @patience), inspect(kinds.())
    # (a wave that dies late would bring the next one by itself)
    hold_timers(zone, script(zone, "PathHoldout").id, 0)
    ours.()
  end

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
