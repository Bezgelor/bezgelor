defmodule BezgelorWorld.CreatureViewTest do
  # Not async: uses the shared viewer registry and fixed world ids.
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.{CreatureManager, CreatureViewers}

  @world 910_001

  setup do
    # The world's zone instance owns its creatures.
    alias BezgelorWorld.Zone.InstanceSupervisor

    for world <- [@world, @world + 1] do
      {:ok, _} = InstanceSupervisor.start_instance(world, 1, %{id: world, name: "Test"})
    end

    on_exit(fn ->
      CreatureViewers.remove_all(self())
      for world <- [@world, @world + 1], do: InstanceSupervisor.stop_instance(world, 1)
    end)

    :ok
  end

  defp state_at(position, session_data \\ %{}) do
    %{
      session_data:
        Map.merge(
          %{
            world_id: @world,
            entity: %BezgelorCore.Entity{guid: 1, type: :player, position: position}
          },
          session_data
        )
    }
  end

  defp receive_sent do
    receive do
      {:"$gen_cast", {:send_packet, opcode, _data}} -> [opcode | receive_sent()]
    after
      50 -> []
    end
  end

  test "creates creatures that come into view and destroys ones that leave it" do
    {:ok, near} = CreatureManager.spawn_creature(1, {10_000.0, 0.0, 10_000.0}, @world)
    {:ok, far} = CreatureManager.spawn_creature(1, {10_500.0, 0.0, 10_000.0}, @world)

    # Enter the world next to `near`.
    {packets, session} = CreatureView.enter_world(%{}, @world, {10_000.0, 0.0, 10_000.0})
    assert [{:server_entity_create, _}] = packets
    assert MapSet.equal?(session.visible_creatures, MapSet.new([near]))
    assert self() in CreatureViewers.viewers(near)
    refute self() in CreatureViewers.viewers(far)

    # Walk to `far`: `far` is created, `near` (500 units away) is destroyed.
    state = %{session_data: Map.merge(state_at({10_500.0, 0.0, 10_000.0}).session_data, session)}
    state = CreatureView.maybe_sync(state)

    assert Enum.sort(receive_sent()) == [:server_entity_create, :server_entity_destroy]
    assert MapSet.equal?(state.session_data.visible_creatures, MapSet.new([far]))
    assert self() in CreatureViewers.viewers(far)
    refute self() in CreatureViewers.viewers(near)
  end

  test "a unit the zone comes to keep from the player while they enter is not sent" do
    at = {10_000.0, 0.0, 10_000.0}
    {:ok, guid} = CreatureManager.spawn_creature(1, at, @world)
    in_view = CreatureManager.get_creatures_in_range(@world, at, 200.0)

    # A zone that names the unit only at the second asking.
    zone =
      spawn_link(fn ->
        for answer <- [MapSet.new(), in_view, MapSet.new([guid])] do
          receive do
            {:"$gen_call", from, _request} -> GenServer.reply(from, answer)
          end
        end
      end)

    {packets, session} = CreatureView.enter_world(%{entity_guid: 1}, zone, at)
    assert packets == []
    assert MapSet.size(session.visible_creatures) == 0
    assert session.hidden_creatures == MapSet.new([guid])
  end

  test "a creature at peace comes into view with no combat state and no target" do
    {:ok, _} = CreatureManager.spawn_creature(1, {11_000.0, 0.0, 11_000.0}, @world)
    {packets, _session} = CreatureView.enter_world(%{}, @world, {11_000.0, 0.0, 11_000.0})

    refute List.keymember?(packets, :server_unit_entered_combat, 0)
    refute List.keymember?(packets, :server_entity_target_unit, 0)
  end

  test "ignores creatures in other worlds" do
    {:ok, _other} = CreatureManager.spawn_creature(1, {12_000.0, 0.0, 12_000.0}, @world + 1)
    {packets, session} = CreatureView.enter_world(%{}, @world, {12_000.0, 0.0, 12_000.0})

    assert packets == []
    assert MapSet.size(session.visible_creatures) == 0
  end

  test "a creature following a table spline is sent the spline from where it is now" do
    nodes = for x <- [-10.0, 0.0, 30.0, 60.0, 70.0], do: %{position: {x, 0.0, 0.0}, delay: 0.0}
    {:ok, spline} = BezgelorCore.Spline.new(2903, nodes, 0, 2, 3.0)

    ai = BezgelorCore.AI.new({0.0, 0.0, 0.0}, patrol_spline: spline, patrol_spline_elapsed: 5_000)
    {:start_spline_patrol, ai, position} = BezgelorCore.AI.tick(ai, %{})

    creature = %{
      entity: %BezgelorCore.Entity{guid: 77, type: :creature, position: position, creature_id: 1},
      template: %{display_info: 0, max_health: 100, level: 1},
      ai: ai,
      spawn_def: %{}
    }

    assert [{:server_entity_create, _}, {:server_entity_command, command}] =
             CreatureView.packets_for(creature)

    {_elapsed, t} = BezgelorCore.AI.spline_progress(ai, System.monotonic_time(:millisecond))
    expected = BezgelorProtocol.CreatureMovement.spline_commands(spline, t)

    # Same commands the AI broadcast launches with (time and t may differ by a few ms)
    assert byte_size(command) == byte_size(BezgelorProtocol.CreatureMovement.encode(77, expected))
    assert_in_delta t, 5_000 / spline.cycle_ms, 0.01
  end

  # A waypoint patrol is one path through every waypoint up to the next pause (AI
  # `start_next_patrol_segment`); a captured patrol's run can be a whole lap. Issue 1857: The
  # Lurking Terror (14136, Algoroc) walks a 700 m lap of spline 5278 that ends where it began,
  # and a player who came into view mid-lap was sent a straight line from where it was to the
  # lap's end. The client drew it walking back to its start and standing there, beside the
  # player, while the server had it up to 170 m away along the lap: every hit at it missed.
  describe "a creature mid-way along a waypoint patrol" do
    # An L: 30 m east, then 30 m north.
    @corner {30.0, 0.0, 0.0}
    @lap_end {30.0, 0.0, 30.0}
    @speed 3.0

    defp patroller(elapsed_ms) do
      path = [{0.0, 0.0, 0.0}, @corner, @lap_end]
      duration = BezgelorCore.Movement.path_duration(path, @speed)
      now = System.monotonic_time(:millisecond)

      ai = %{
        BezgelorCore.AI.new({0.0, 0.0, 0.0},
          patrol_waypoints: [%{position: {0.0, 0.0, 0.0}}, %{position: @lap_end}],
          patrol_speed: @speed
        )
        | state: :patrol,
          movement_path: path,
          movement_start_time: now - elapsed_ms,
          movement_duration: duration
      }

      %{
        entity: %BezgelorCore.Entity{
          guid: 78,
          type: :creature,
          position: @lap_end,
          creature_id: 1
        },
        template: %{display_info: 0, max_health: 100, level: 1},
        ai: ai,
        spawn_def: %{}
      }
    end

    defp path_command(points),
      do:
        BezgelorProtocol.CreatureMovement.encode(
          78,
          BezgelorProtocol.CreatureMovement.path_commands(points, @speed)
        )

    test "the rest of the path is what is ahead of it, round the corner" do
      # 5 s at 3 m/s: 15 m along the first leg.
      assert [{15.0, 0.0, 0.0}, @corner, @lap_end] =
               BezgelorCore.Movement.remaining_path([{0.0, 0.0, 0.0}, @corner, @lap_end], 0.25)
    end

    test "a viewer who comes later is sent the rest of the route, not a short cut to its end" do
      assert [{:server_entity_create, _}, {:server_entity_command, command}] =
               CreatureView.packets_for(patroller(5_000))

      # Three points (where it is, the corner, the end); a straight line to the end has 2 m steps.
      assert byte_size(command) == byte_size(path_command([{15.0, 0.0, 0.0}, @corner, @lap_end]))
    end

    test "late in the path it is still sent the rest of it, not left standing" do
      # 18 s of 20: 6 m short of the end, on the second leg.
      assert [{:server_entity_create, _}, {:server_entity_command, command}] =
               CreatureView.packets_for(patroller(18_000))

      assert byte_size(command) == byte_size(path_command([{30.0, 0.0, 24.0}, @lap_end]))
    end
  end

  # A script's `{:move_path, ...}` (the Strain on its way round the Grove of Hope, issue 4186) is sent once, to who has
  # the unit then. Who came into view later had it standing still, until its next move began somewhere else.
  describe "a creature a script sent on its way" do
    alias BezgelorWorld.Zone.CreatureCombat

    @started_ago 5_000

    defp sent(changes \\ %{}, ago \\ @started_ago) do
      patroller(0)
      |> Map.put(:ai, BezgelorCore.AI.new({0.0, 0.0, 0.0}, wander_enabled: false))
      |> put_in([:entity, Access.key(:position)], {0.0, 0.0, 0.0})
      |> CreatureCombat.script_path(
        [@corner, @lap_end],
        @speed,
        System.monotonic_time(:millisecond) - ago
      )
      |> then(&%{&1 | move: Map.merge(&1.move, changes)})
    end

    # The packets of a unit and what `expected` makes at the time `now`, all within one millisecond (a packet of
    # commands carries its time).
    defp at_once(unit, expected) do
      now = System.monotonic_time(:millisecond)
      made = {CreatureView.packets_for(unit), expected.(now)}
      if System.monotonic_time(:millisecond) == now, do: made, else: at_once(unit, expected)
    end

    # The command for what is left of its way at `now`.
    defp rest_of_the_way(unit, now, mode) do
      [{x, _, _}, @corner, @lap_end] =
        ahead =
        BezgelorCore.Movement.remaining_path(
          [{0.0, 0.0, 0.0}, @corner, @lap_end],
          (now - unit.move.started_at) / 20_000
        )

      assert x >= 15.0

      BezgelorProtocol.CreatureMovement.encode(
        78,
        BezgelorProtocol.CreatureMovement.path_commands(ahead, @speed, mode)
      )
    end

    test "a viewer who comes later is sent the rest of the way, at its pace" do
      unit = sent()
      mode = BezgelorProtocol.Packets.World.ServerEntityCreate.movement_mode(unit)

      assert {[{:server_entity_create, _}, {:server_entity_command, command}], expected} =
               at_once(unit, &rest_of_the_way(unit, &1, mode))

      assert command == expected
    end

    test "in the mode the others were sent, also where its own state would say another by now" do
      unit = sent(%{mode: :raised})

      assert {[_create, {:server_entity_command, command}], {as_sent, by_its_state}} =
               at_once(unit, &{rest_of_the_way(unit, &1, :raised), rest_of_the_way(unit, &1, 0)})

      assert command == as_sent
      refute command == by_its_state
    end

    test "a leg of a chase or of a script's move keeps its mode for who comes later" do
      unit = patroller(0) |> put_in([:entity, Access.key(:position)], {0.0, 0.0, 0.0})
      now = System.monotonic_time(:millisecond)

      moving =
        %{unit | ai: BezgelorCore.AI.new({0.0, 0.0, 0.0}, wander_enabled: false)}
        |> CreatureCombat.script_move(@corner, @speed, now)

      assert List.keymember?(CreatureView.packets_for(moving), :server_entity_command, 0)
    end

    test "one that has arrived, one that died on its way and a scene's motion are sent no way" do
      dead = put_in(sent(), [:ai, Access.key(:state)], :dead)

      for unit <- [sent(%{}, 21_000), dead, sent(%{posed: true})] do
        refute List.keymember?(CreatureView.packets_for(unit), :server_entity_command, 0)
      end
    end
  end

  test "a creature killed in view stays in view as a corpse" do
    {:ok, guid} = CreatureManager.spawn_creature(1, {15_000.0, 0.0, 15_000.0}, @world)
    {_packets, session} = CreatureView.enter_world(%{}, @world, {15_000.0, 0.0, 15_000.0})
    {:ok, :killed, _} = CreatureManager.damage_creature(@world, guid, 12_345, 100_000)
    # Its viewers (this "connection") are told it fought and died. Entering combat comes with the combat stance
    # (StandState, Sheathed). It leaves combat before it dies and with no stance: an out-of-combat StandState sent
    # after ServerEntityDeathState took the corpse out of its death pose (Wrathbone sat up in it, #1809).
    assert [
             :server_unit_entered_combat,
             :server_entity_stand_state,
             :server_entity_stat_update_integer,
             :server_entity_health_update,
             :server_unit_entered_combat,
             :server_entity_death_state
           ] = receive_sent()

    # A later re-sync (in-client, a second after the kill) used to destroy it.
    state =
      %{
        session_data:
          Map.merge(state_at({15_000.0, 0.0, 15_000.0}).session_data, %{session | last_view_sync: nil})
      }
      |> CreatureView.maybe_sync()

    assert receive_sent() == []
    assert MapSet.member?(state.session_data.visible_creatures, guid)
  end

  test "small moves within the throttle don't re-sync" do
    {_packets, session} = CreatureView.enter_world(%{}, @world, {14_000.0, 0.0, 14_000.0})
    state = %{session_data: Map.merge(state_at({14_001.0, 0.0, 14_000.0}).session_data, session)}

    assert CreatureView.maybe_sync(state) == state
  end
end
