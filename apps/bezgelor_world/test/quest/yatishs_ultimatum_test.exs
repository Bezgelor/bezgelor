defmodule BezgelorWorld.Quest.YatishsUltimatumTest do
  @moduledoc """
  "Yatish's Ultimatum" (7404, Malgrave, #2539). Walking up to the mound did the step "Plant and defend the Lopp
  Banner", with no banner planted and no Falkrin come. A recording shows a holdout: planting the banner starts five
  waves of the Scourwind, and a Lopp banner stands on the mound while it runs (`BezgelorData.QuestHoldouts`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry

  @quest 7404
  @step 13_592
  @event 365
  @mound 36_126
  @banner 8418
  @dead 58_758
  @bridge {2293.9, -803.8, 3059.3}
  @at_mound {2205.55, -780.84, 3069.78}
  @beside {2207.0, -780.8, 3068.5}
  @outside {2250.0, -790.0, 3060.0}
  @far_away {2205.55, -780.84, 2900.0}
  # (70 m off: farther than the run looks for who comes near, nearer than who is out)
  @off {2205.55, -780.84, 2999.78}

  @mudrunner 36_112
  @skullthumper 36_113
  @raider 36_114
  @perchmaster 36_115
  @scourwind [@mudrunner, @skullthumper, @raider, @perchmaster]

  # The WorldLocation2 rows the attackers come from
  @southeast 28_332
  @south 28_333
  @west 28_334
  @southwest 28_335

  # {who comes, the places they come from, one each}
  @waves [
    {%{@skullthumper => 1}, [@southwest]},
    {%{@mudrunner => 3}, [@southeast, @south, @southwest]},
    {%{@mudrunner => 4}, [@southeast, @south, @west, @southwest]},
    {%{@raider => 2}, [@southwest, @west]},
    {%{@perchmaster => 1}, [{:any, [@west, @southeast]}]}
  ]

  @success 9
  @fail_leave 5
  @fail_death 6
  @patience 30_000

  describe "the data" do
    test "the holdout is the step's event, started by planting the banner in the mound" do
      assert %{
               quest_id: @quest,
               event: @event,
               start: {:use, @mound},
               world: 1061,
               type: 0,
               initial_spawn_time: 5_000,
               max_time_between_waves: 30_000,
               max_event_time: 240_000,
               clear_pause_ms: 10_000
             } = QuestHoldouts.get(@step)
    end

    test "each attacker comes from a place of the client's round the mound; the Perchmaster's is one of two" do
      for {{who, places}, wave} <- Enum.zip(@waves, QuestHoldouts.get(@step).waves) do
        assert Map.new(Enum.group_by(wave.spawns, &elem(&1, 0), &elem(&1, 1)), fn {c, n} ->
                 {c, Enum.sum(n)}
               end) == who

        assert length(wave.from) == length(places)

        for {from, place} <- Enum.zip(wave.from, places) do
          case {from, place} do
            {{:any, points}, {:any, rows}} ->
              for {p, row} <- Enum.zip(points, rows), do: assert(off(p, row) < 0.2)

            {point, row} ->
              assert off(point, row) < 0.2
          end
        end
      end
    end
  end

  describe "the holdout" do
    setup :zone

    test "walking up to the mound does not do the step, nor start it", %{id: id, zone: zone} do
      guid = at_mound(zone, id)

      # (the quest log looks at its markers when a player moves: into this one from outside its 14 m)
      for to <- [@outside, @at_mound], do: Instance.player_moved(zone, guid, to, {0.0, 0.0, 0.0})
      {:ok, %{objectives: [step | _]}} = Info.get(@quest)
      refute ObjectiveRules.location_objective?(step)
      trigger(zone, "QuestHoldouts", :on_timer, [:check, nil])
      assert objectives(id) == [0, 0]
      assert script(zone, "PathHoldout") == nil
      assert banners(zone) == []
    end

    # (five waves, and the client's parser on every packet: more than a minute on a busy machine)
    @tag timeout: 180_000
    test "planting the banner starts it; the banner stands until the last wave's death does the step",
         %{
           id: id,
           zone: zone
         } do
      guid = at_mound(zone, id)
      plant(zone, guid)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)

      # (the first wave comes by itself, 5 s later; the others when the test says so, however slow the machine)
      hold_timers(zone, run.id, 6_000)

      assert [banner] = eventually(fn -> some(banners(zone)) end, @patience)
      assert %{passive: true, invulnerable: true} = banner.script_flags
      # (turned as the mound is)
      [mound] = creatures_of(zone, @mound, @at_mound, 3.0)
      assert_in_delta elem(banner.spawn_def.rotation, 0), hd(mound.spawn_def.rotation), 0.01

      for {{wave, places}, i} <- Enum.with_index(@waves) do
        if i > 0, do: trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
        units = living(zone, wave)
        assert objectives(id) == [0, 0]
        assert [_] = banners(zone)

        for c <- units do
          rows = Enum.flat_map(places, fn p -> if is_tuple(p), do: elem(p, 1), else: [p] end)
          assert Enum.any?(rows, &(off(c.spawn_position, &1) < 0.2)), inspect(c.spawn_position)
        end

        assert units |> Enum.map(& &1.spawn_position) |> Enum.uniq() |> length() == length(units)

        before = wave_timers(zone)
        for c <- units, do: damage(zone, c.entity.guid, guid, 10_000_000)

        # (read after the kill: the packet can lag, and the pause is cut short 20 s after the wave came)
        assert next_wave() == {@event, i}

        if i < 4 do
          assert eventually(fn -> wave_timers(zone) != before end, @patience),
                 "no pause after wave #{i + 1}"

          assert List.last(wave_timers(zone)) == 10_000, inspect(wave_timers(zone))
        end
      end

      assert ending() == {@event, @success}
      assert eventually(fn -> hd(objectives(id)) == 1 end, @patience)
      assert eventually(fn -> banners(zone) == [] end, @patience)
      assert [_] = creatures_of(zone, @mound, @at_mound, 3.0)
      assert script_errors(zone) == []
    end

    test "five dead Falkrin lie round Marshal Yatish once the banner step is done, on their backs",
         %{id: id, zone: zone} do
      dead = creatures_of(zone, @dead, @bridge, 25.0)
      assert length(dead) == 5

      # (the client lays them so in the hover mode, and with the sword on their side in the walk mode)
      for c <- dead, do: assert(ServerEntityCreate.from_creature(c).mode == 2)

      for {objectives, who, seen?} <- [{[0, 0], id, false}, {[1, 0], id + 1, true}] do
        MemoryStore.save_quest(who, %{
          id: @quest,
          state: 1,
          flags: 2,
          objectives: objectives,
          checklist: %{},
          reset: nil
        })

        on_exit(fn -> MemoryStore.reset(who) end)
        guid = enter(zone, connection(), id: who, position: @bridge, character: [level: 45])

        assert eventually(
                 fn ->
                   hidden = Instance.hidden_units(zone, guid)
                   Enum.all?(dead, &(&1.entity.guid in hidden != seen?))
                 end,
                 @patience
               )
      end
    end

    test "the banner goes at once when it is lost, and it can be planted again", %{
      id: id,
      zone: zone
    } do
      guid = at_mound(zone, id)
      plant(zone, guid)
      assert [first] = eventually(fn -> some(banners(zone)) end, @patience)

      # (planted again while it runs, nothing starts anew: the script is told of the use, which a cast would tell it later)
      trigger(zone, "QuestHoldouts", :on_activate, [
        %{guid: guid},
        %{creature_id: @mound},
        :activate
      ])

      assert [same] = banners(zone)
      assert same.entity.guid == first.entity.guid
      Instance.update_entity(zone, guid, &%{&1 | position: @far_away})
      assert ending() == {@event, @fail_leave}
      assert eventually(fn -> banners(zone) == [] end, @patience)
      assert spawned_banners(zone) == 1

      Instance.update_entity(zone, guid, &%{&1 | position: @beside})
      plant(zone, guid)
      assert [second] = eventually(fn -> some(banners(zone)) end, @patience)
      assert second.entity.guid != first.entity.guid
      assert objectives(id) == [0, 0]
      assert script_errors(zone) == []
    end
  end

  # The recording's second holdout (13:02 to 14:54): a player whose quest is done stands 15 m from another's fight for
  # 6 s with no window, and has it in the frame of her first hit (13:13.7), until the last attacker dies.
  describe "a player who is not on the step" do
    setup :zone

    setup %{id: id, zone: zone} do
      MemoryStore.reset(id + 1)
      on_exit(fn -> MemoryStore.reset(id + 1) end)
      owner = at_mound(zone, id, listener(:owner))
      plant(zone, owner)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
      # (the 1 ms the run waits to listen to an attacker is kept)
      hold_timers(zone, run.id, 100)
      helper = at_mound(zone, id + 1, listener(:helper), 3)
      wave(zone)
      {:ok, owner: owner, helper: helper, other: id + 1}
    end

    @tag timeout: 180_000
    test "has the window from the first hit on, once, and the quest's credit never", %{
      id: id,
      zone: zone,
      owner: owner,
      helper: helper,
      other: other
    } do
      [first] = living(zone, elem(hd(@waves), 0))
      trigger(zone, "PathHoldout", :on_timer, [:area, nil])
      assert packets(:helper) == []

      listened(zone)
      damage(zone, first.entity.guid, helper, 1)
      damage(zone, first.entity.guid, helper, 1)
      # (the clock of the run, not one of its own: the wave that came is counted)
      assert eventually(fn -> packets(:helper) != [] end, @patience)
      assert [{:status, @event, 3, 0}] = packets(:helper)
      assert %{helpers: helpers, participants: ours} = script_state(zone, "PathHoldout")
      assert {MapSet.to_list(helpers), MapSet.to_list(ours)} == {[helper], [owner]}

      damage(zone, first.entity.guid, owner, 10_000_000)

      for {{who, _places}, i} <- Enum.with_index(@waves), i > 0 do
        wave(zone)
        units = living(zone, who)
        assert eventually(fn -> {:wave, @event, i} in packets(:helper) end, @patience)
        for c <- units, do: damage(zone, c.entity.guid, helper, 10_000_000)
      end

      assert eventually(fn -> {:end, @event, @success} in packets(:owner) end, @patience)

      assert eventually(
               fn -> List.last(packets(:helper)) == {:end, @event, @success} end,
               @patience
             )

      # (nothing twice: a hit of who has the window opens no other)
      assert packets(:helper) == [{:status, @event, 3, 0} | won_from(1)]
      assert [{:status, @event, _, _} | rest] = packets(:owner)
      assert rest == won_from(0)

      assert eventually(fn -> hd(objectives(id)) == 1 end, @patience)
      assert [%{state: 3, objectives: []}] = MemoryStore.load(other)
      assert script_errors(zone) == []
    end

    test "is told that it is over when the owner drops the quest, and does not keep it going", %{
      zone: zone,
      owner: owner,
      helper: helper
    } do
      hit(zone, helper)
      Instance.quest_abandon(zone, owner, @quest)
      trigger(zone, "PathHoldout", :on_timer, [:area, nil])
      assert eventually(fn -> {:end, @event, @fail_leave} in packets(:helper) end, @patience)
      assert script(zone, "PathHoldout") == nil
      assert script_errors(zone) == []
    end

    test "does not save it when its last player dies", %{zone: zone, owner: owner, helper: helper} do
      hit(zone, helper)
      BezgelorWorld.GodMode.set(owner, false)
      assert {:ok, :killed} = Instance.death_admin(zone, owner, :kill)
      assert eventually(fn -> {:end, @event, @fail_death} in packets(:helper) end, @patience)
      assert script(zone, "PathHoldout") == nil
    end

    test "is out when far away, and in again with the next hit on the same attacker", %{
      zone: zone,
      helper: helper
    } do
      hit(zone, helper)
      Instance.update_entity(zone, helper, &%{&1 | position: @far_away})
      trigger(zone, "PathHoldout", :on_timer, [:area, nil])

      assert eventually(
               fn -> List.last(packets(:helper)) == {:end, @event, @fail_leave} end,
               @patience
             )

      # (the run goes on without them, and a hit from there opens nothing: 170 m off is too far)
      [first] = living(zone, elem(hd(@waves), 0))
      damage(zone, first.entity.guid, helper, 1)
      assert MapSet.size(script_state(zone, "PathHoldout").helpers) == 0

      Instance.update_entity(zone, helper, &%{&1 | position: @beside})
      hit(zone, helper)
    end

    test "who leaves the zone is told that it is over, and the run goes on", %{
      zone: zone,
      helper: helper
    } do
      hit(zone, helper)
      Instance.leave(zone, helper)

      assert eventually(
               fn -> List.last(packets(:helper)) == {:end, @event, @fail_leave} end,
               @patience
             )

      assert MapSet.size(script_state(zone, "PathHoldout").helpers) == 0
    end

    @tag timeout: 180_000
    test "comes in from 70 m with a hit when the step is theirs, and the victory does it", %{
      zone: zone,
      owner: owner,
      helper: helper,
      other: other
    } do
      Instance.update_entity(zone, helper, &%{&1 | position: @off})
      hit(zone, helper)
      take(zone, helper)
      trigger(zone, "PathHoldout", :on_timer, [:area, nil])
      # (too far off to be taken in for standing there)
      assert helper in script_state(zone, "PathHoldout").helpers

      # (on the step from the start of theirs)
      third = other + 1
      MemoryStore.reset(third)
      on_exit(fn -> MemoryStore.reset(third) end)
      late = at_mound(zone, third, listener(:late))
      Instance.update_entity(zone, late, &%{&1 | position: @off})
      [first] = living(zone, elem(hd(@waves), 0))
      damage(zone, first.entity.guid, late, 1)
      trigger(zone, "PathHoldout", :on_timer, [:area, nil])
      assert late in script_state(zone, "PathHoldout").participants
      assert eventually(fn -> packets(:late) == [{:status, @event, 3, 0}] end, @patience)
      damage(zone, first.entity.guid, owner, 10_000_000)

      for {{who, _places}, i} <- Enum.with_index(@waves), i > 0 do
        wave(zone)
        units = living(zone, who)
        listened(zone)
        for c <- units, do: damage(zone, c.entity.guid, helper, 10_000_000)
      end

      for name <- [:helper, :late],
          do:
            assert(
              eventually(
                fn -> List.last(packets(name)) == {:end, @event, @success} end,
                @patience
              )
            )

      # (each has the window once: the helper's hit that brings them onto the step opens no second one)
      for name <- [:helper, :late],
          do: assert(packets(name) == [{:status, @event, 3, 0} | won_from(1)], "#{name}")

      for id <- [other, third],
          do: assert(eventually(fn -> hd(objectives(id)) == 1 end, @patience), "#{id}")

      assert script_errors(zone) == []
    end

    test "takes part once the step is theirs, with the window they have", %{
      zone: zone,
      helper: helper
    } do
      hit(zone, helper)
      before = packets(:helper)
      take(zone, helper)

      assert eventually(
               fn ->
                 trigger(zone, "PathHoldout", :on_timer, [:area, nil])
                 s = script_state(zone, "PathHoldout")
                 helper in s.participants and helper not in s.helpers
               end,
               @patience
             )

      # (the next wave comes after whatever coming in sent them: nothing did)
      wave(zone)
      sent = before ++ [{:status, @event, 3, 1}, {:wave, @event, 1}]
      assert eventually(fn -> List.last(packets(:helper)) == List.last(sent) end, @patience)
      assert packets(:helper) == sent
    end

    # What a player who has the window is sent from a wave on, to the victory.
    defp won_from(wave),
      do:
        Enum.flat_map(wave..4, &[{:status, @event, 3, &1}, {:wave, @event, &1}]) ++
          [{:end, @event, @success}]

    # (the clock is held: each wave is sent by hand)
    defp wave(zone), do: trigger(zone, "PathHoldout", :on_timer, [:wave, nil])

    defp take(zone, helper) do
      {:ok, _} = Instance.quest_command(zone, helper, {:reset, @quest})
      {:ok, _} = Instance.quest_command(zone, helper, {:add, @quest})
    end

    defp hit(zone, helper) do
      [first] = living(zone, elem(hd(@waves), 0))
      listened(zone)
      damage(zone, first.entity.guid, helper, 1)

      assert eventually(
               fn -> List.last(packets(:helper)) == {:status, @event, 3, 0} end,
               @patience
             )
    end

    # (the run listens to an attacker 1 ms after it came)
    defp listened(zone),
      do: assert(eventually(fn -> script(zone, "PathHoldoutAttacker") end, @patience))

    # A player's connection that keeps the holdout packets it is sent.
    defp listener(name) do
      {:ok, pid} = Agent.start_link(fn -> [] end)
      relay = spawn_link(fn -> relay(pid) end)
      Process.put({:listener, name}, pid)
      relay
    end

    defp relay(pid) do
      receive do
        {:"$gen_cast", {:send_packet, opcode, data}} ->
          if packet = holdout_packet(opcode, data), do: Agent.update(pid, &(&1 ++ [packet]))

        _other ->
          :ok
      end

      relay(pid)
    end

    defp packets(name), do: Agent.get(Process.get({:listener, name}), & &1)

    defp holdout_packet(:server_path_soldier_holdout_status, data) do
      r = PacketReader.new(data)
      {:ok, event, r} = PacketReader.read_bits(r, 14)
      {:ok, 0, r} = PacketReader.read_bits(r, 32)
      {:ok, _unit, r} = PacketReader.read_bits(r, 32)
      {:ok, _boss, r} = PacketReader.read_bits(r, 1)
      {:ok, mode, r} = PacketReader.read_bits(r, 32)
      {:ok, _clock, r} = PacketReader.read_bits(r, 32)
      {:ok, wave, _} = PacketReader.read_bits(r, 32)
      {:status, event, mode, wave}
    end

    defp holdout_packet(:server_path_soldier_hold_out_next_wave, data), do: numbers(:wave, data)
    defp holdout_packet(:server_path_soldier_holdout_end, data), do: numbers(:end, data)
    defp holdout_packet(_opcode, _data), do: nil

    defp numbers(what, data) do
      r = PacketReader.new(data)
      {:ok, event, r} = PacketReader.read_bits(r, 14)
      {:ok, number, _} = PacketReader.read_bits(r, 32)
      {what, event, number}
    end
  end

  defp zone(_context) do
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

  defp at_mound(zone, id, conn \\ nil, state \\ 1) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: if(state == 1, do: [0, 0], else: []),
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, conn || connection(),
        id: id,
        position: @beside,
        character: [level: 45],
        health: 5_000_000
      )

    # (they hit for as long as the test takes: on a busy machine they kill)
    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp plant(zone, guid) do
    [mound] = creatures_of(zone, @mound, @at_mound, 3.0)
    Instance.activate_unit(zone, guid, mound.entity.guid)
  end

  defp banners(zone), do: creatures_of(zone, @banner, @at_mound, 3.0)

  defp spawned_banners(zone),
    do: Enum.count(actions(zone), &match?({_, {:spawn, @banner, _, _}}, &1))

  defp some([]), do: nil
  defp some(list), do: list

  defp living(zone, wave) do
    ours = fn ->
      for kind <- @scourwind,
          c <- creatures_of(zone, kind, @at_mound, 80.0),
          c.entity.health > 0,
          do: c
    end

    kinds = fn -> Enum.frequencies_by(ours.(), & &1.entity.creature_id) end
    assert eventually(fn -> kinds.() == wave end, @patience), inspect(kinds.())
    ours.()
  end

  # How far a point lies from a WorldLocation2 row, on the ground.
  defp off(point, row) do
    {:ok, at} = Store.get_world_location(row)
    {x, z} = {elem(point, 0), elem(point, tuple_size(point) - 1)}
    :math.sqrt((x - at.position0) ** 2 + (z - at.position2) ** 2)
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
