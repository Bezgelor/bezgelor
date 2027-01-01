defmodule BezgelorWorld.Zone.CommandHooksTest do
  @moduledoc """
  The `!stuck` wait as the zone runs it: the hooks on a hand-built zone state (every way the
  wait ends and the move itself), then a real zone instance for the timer and the snapshot
  (docs/design/player-commands.md). The packets the move sends are the oracle's job in
  `e2e/player_commands_session_test.exs`.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  import Bezgelor.Events.TestHelpers

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Stuck.Cooldowns
  alias BezgelorWorld.Zone.{CommandHooks, Instance, InstanceSupervisor}

  @world 426
  @here {100.0, 10.0, 100.0}

  setup do
    previous = Application.get_env(:bezgelor_world, :stuck)
    Application.put_env(:bezgelor_world, :stuck, wait_ms: 60)
    on_exit(fn -> Application.put_env(:bezgelor_world, :stuck, previous || []) end)

    character_id = 700_000 + System.unique_integer([:positive])
    Cooldowns.clear(character_id)
    {:ok, character_id: character_id, guid: EntityId.player(character_id)}
  end

  # A zone state with one player whose connection is the test process.
  defp state(ctx, overrides \\ %{}) do
    Map.merge(
      %{
        zone_id: @world,
        instance_id: 1,
        entities: %{ctx.guid => %Entity{guid: ctx.guid, type: :player, position: @here, zone_id: 648, level: 5}},
        player_info: %{ctx.guid => %{character: %{id: ctx.character_id, faction_id: 167, class: 1, race: 1}, connection: self(), ghost: nil}},
        players_in_combat: MapSet.new()
      },
      overrides
    )
  end

  describe "the wait" do
    test "starting remembers where the player stands, sets a timer and emits stuck.started", ctx do
      subscribe([:stuck_started])
      {{:ok, %{wait_ms: 60}}, state} = CommandHooks.stuck_start(state(ctx), ctx.guid, %{bind: nil})
      assert CommandHooks.waiting?(state, ctx.guid)
      assert_receive {:event, :stuck_started, %{character_id: id, wait_s: 0}}
      assert id == ctx.character_id
      assert_receive {:stuck_fire, guid, _token}, 500
      assert guid == ctx.guid
    end

    test "a second start while waiting, a dead player, one in combat or in a cooldown are refused, with stuck.refused", ctx do
      subscribe([:stuck_refused])
      {{:ok, _}, waiting} = CommandHooks.stuck_start(state(ctx), ctx.guid, %{})
      assert {{:error, :already_waiting}, _} = CommandHooks.stuck_start(waiting, ctx.guid, %{})
      assert_receive {:event, :stuck_refused, %{reason: :already_waiting}}

      dead = put_in(state(ctx).player_info[ctx.guid].ghost, %{guid: 1})
      assert {{:error, :dead}, _} = CommandHooks.stuck_start(dead, ctx.guid, %{})

      fighting = state(ctx, %{players_in_combat: MapSet.new([ctx.guid])})
      assert {{:error, :combat}, _} = CommandHooks.stuck_start(fighting, ctx.guid, %{})

      Cooldowns.start(ctx.character_id, 60_000)
      assert {{:error, {:cooldown, ms}}, _} = CommandHooks.stuck_start(state(ctx), ctx.guid, %{})
      assert ms > 50_000
      assert_receive {:event, :stuck_refused, %{reason: :cooldown}}

      assert {{:error, :not_in_world}, _} = CommandHooks.stuck_start(state(ctx, %{player_info: %{}}), ctx.guid, %{})
    end

    test "in an instance a fight anywhere in it refuses; in the open world it does not", ctx do
      other_fighting = MapSet.new([EntityId.player(1)])
      assert {{:error, :encounter}, _} = CommandHooks.stuck_start(state(ctx, %{zone_id: 382, players_in_combat: other_fighting}), ctx.guid, %{})
      assert {{:ok, _}, _} = CommandHooks.stuck_start(state(ctx, %{players_in_combat: other_fighting}), ctx.guid, %{})
    end

    test "moving beyond the tolerance cancels it; a small drift does not", ctx do
      subscribe([:stuck_cancelled])
      {{:ok, _}, state} = CommandHooks.stuck_start(state(ctx), ctx.guid, %{})

      state = CommandHooks.moved(state, ctx.guid, {100.4, 10.0, 100.2})
      assert CommandHooks.waiting?(state, ctx.guid)

      state = CommandHooks.moved(state, ctx.guid, {110.0, 10.0, 100.0})
      refute CommandHooks.waiting?(state, ctx.guid)
      assert_receive {:event, :stuck_cancelled, %{reason: :moved}}
      assert_receive {:"$gen_cast", {:send_packet, :server_chat, _}}

      # a timer message already on its way finds no wait and does nothing
      assert CommandHooks.stuck_fire(state, ctx.guid, make_ref()) == state
      refute_received {:teleport_to, _}
    end

    test "damage, death, leaving the zone and a cancel each end it", ctx do
      subscribe([:stuck_cancelled])

      for {fun, reason} <- [
            {&CommandHooks.damaged(&1, ctx.guid), :damaged},
            {&CommandHooks.cancel(&1, ctx.guid, :died), :died},
            {&CommandHooks.left(&1, ctx.guid), :left},
            {&CommandHooks.cancel(&1, ctx.guid, :cancelled), :cancelled}
          ] do
        {{:ok, _}, state} = CommandHooks.stuck_start(state(ctx), ctx.guid, %{})
        state = fun.(state)
        refute CommandHooks.waiting?(state, ctx.guid)
        assert_receive {:event, :stuck_cancelled, %{reason: ^reason}}
        Cooldowns.clear(ctx.character_id)
      end
    end

    test "the timer moves the player: the teleport, the cooldown, player.unstuck with both ends", ctx do
      subscribe([:player_unstuck, :stuck_started])
      bind = %{world_id: @world, zone_id: 5, position: {7.0, 8.0, 9.0}, rotation: {0.0, 0.0, 0.0}}
      {{:ok, _}, started} = CommandHooks.stuck_start(state(ctx), ctx.guid, %{bind: bind})
      assert_receive {:stuck_fire, guid, token}, 500

      state = CommandHooks.stuck_fire(started, guid, token)
      refute CommandHooks.waiting?(state, guid)

      assert_receive {:teleport_to, location}
      assert location.source == :stuck
      assert location.world_id == @world

      assert_receive {:event, :player_unstuck, e}
      assert e.character_id == ctx.character_id
      assert {e.from_x, e.from_y, e.from_z} == @here
      assert e.destination in [:resurrection_point, :bind_point, :zone_entry]
      assert e.to_world_id == @world
      assert is_float(e.distance)

      assert Cooldowns.left_ms(ctx.character_id) > 250_000
      assert_receive {:"$gen_cast", {:send_packet, :server_chat, _}}
    end

    test "a party member pulling during the wait prevents a checkpoint transfer", ctx do
      subscribe([:stuck_cancelled])
      zone = state(ctx, %{zone_id: 3173})
      {{:ok, _}, started} = CommandHooks.stuck_start(zone, ctx.guid, %{})
      assert_receive {:stuck_fire, guid, token}, 500

      fighting = %{started | players_in_combat: MapSet.new([EntityId.player(1)])}
      CommandHooks.stuck_fire(fighting, guid, token)
      refute_received {:teleport_to, _}
      refute_received {:run, _, _, _}
      assert_receive {:event, :stuck_cancelled, %{reason: :combat}}
      assert Cooldowns.left_ms(ctx.character_id) == 0
    end

    test "in combat when the timer runs out: nothing moves, the cooldown is not used", ctx do
      subscribe([:stuck_cancelled])
      {{:ok, _}, started} = CommandHooks.stuck_start(state(ctx), ctx.guid, %{})
      assert_receive {:stuck_fire, guid, token}, 500

      fighting = %{started | players_in_combat: MapSet.new([guid])}
      CommandHooks.stuck_fire(fighting, guid, token)
      refute_received {:teleport_to, _}
      assert_receive {:event, :stuck_cancelled, %{reason: :combat}}
      assert Cooldowns.left_ms(ctx.character_id) == 0
    end

    test "at the start of an expedition the timer leads out of the instance; away from it, to the start (reports 600, 606)", ctx do
      subscribe([:player_unstuck])
      # They Came from Fragment Zero! (world 3180): its start, WorldLocation2 48725.
      start = {9856.21, -765.84, -5838.07}
      at_start = state(ctx, %{zone_id: 3180, instance_id: 7})
      at_start = put_in(at_start.entities[ctx.guid].position, {9860.0, -765.8, -5840.0})

      {{:ok, _}, started} = CommandHooks.stuck_start(at_start, ctx.guid, %{bind: nil})
      assert_receive {:stuck_fire, guid, token}, 500
      CommandHooks.stuck_fire(started, guid, token)

      # The connection is asked to leave the instance (it alone knows the return location).
      assert_receive {:run, _zone, _ref, fun} when is_function(fun, 1)
      refute_received {:teleport_to, _}
      assert_receive {:event, :player_unstuck, %{destination: :instance_exit, from_world_id: 3180}}
      assert Cooldowns.left_ms(ctx.character_id) > 250_000
      assert_receive {:"$gen_cast", {:send_packet, :server_chat, _}}

      # Far inside (report 606 was 130 m away): first to the start, with the way out named.
      Cooldowns.clear(ctx.character_id)
      far = put_in(at_start.entities[ctx.guid].position, {9913.2, -750.6, -5960.7})
      {{:ok, _}, started} = CommandHooks.stuck_start(far, ctx.guid, %{bind: nil})
      assert_receive {:stuck_fire, guid, token}, 500
      CommandHooks.stuck_fire(started, guid, token)
      assert_receive {:teleport_to, %{world_id: 3180, position: ^start}}
      assert_receive {:event, :player_unstuck, %{destination: :instance_start}}
    end

    test "a stale token does nothing", ctx do
      {{:ok, _}, started} = CommandHooks.stuck_start(state(ctx), ctx.guid, %{})
      assert CommandHooks.stuck_fire(started, ctx.guid, make_ref()) == started
      assert CommandHooks.waiting?(started, ctx.guid)
    end
  end

  describe "in a real zone instance" do
    setup ctx do
      world_id = 970_000 + System.unique_integer([:positive])
      {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
      on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

      player = %Entity{guid: ctx.guid, type: :player, name: "Stuck", level: 6, position: @here, rotation: {0.0, 0.0, 0.0}, health: 600, max_health: 600}
      character = %{id: ctx.character_id, name: "Stuck", class: 1, race: 1, level: 6, total_xp: 0, faction_id: 167, active_path: 0, world_id: world_id, world_zone_id: 0, title: 0}
      :ok = Instance.enter({world_id, 1}, player, character, self())
      {:ok, zone: {world_id, 1}}
    end

    test "!stuck through the zone: the timer fires and the connection is told to teleport", ctx do
      assert {:ok, %{wait_ms: 60}} = Instance.stuck_start(ctx.zone, ctx.guid, %{bind: nil})
      assert {:error, :already_waiting} = Instance.stuck_start(ctx.zone, ctx.guid, %{bind: nil})
      assert_receive {:teleport_to, %{source: :stuck, position: {_, _, _}}}, 2_000
      assert {:error, {:cooldown, _}} = Instance.stuck_start(ctx.zone, ctx.guid, %{bind: nil})
    end

    test "walking away through the zone cancels it", ctx do
      assert {:ok, _} = Instance.stuck_start(ctx.zone, ctx.guid, %{bind: nil})
      Instance.player_moved(ctx.zone, ctx.guid, {140.0, 10.0, 100.0}, nil)
      refute_receive {:teleport_to, _}, 400
      assert Instance.stuck_cancel(ctx.zone, ctx.guid) == :none
    end

    test "!stuck cancel through the zone", ctx do
      Application.put_env(:bezgelor_world, :stuck, wait_ms: 5_000)
      assert {:ok, _} = Instance.stuck_start(ctx.zone, ctx.guid, %{bind: nil})
      assert Instance.stuck_cancel(ctx.zone, ctx.guid) == :cancelled
      refute_receive {:teleport_to, _}, 200
    end

    test "the snapshot: position, level, log, unit, target, and nothing changes", ctx do
      assert {:ok, snap} = Instance.command_snapshot(ctx.zone, ctx.guid, nil)
      assert snap.position == @here
      assert snap.character.faction_id == 167
      assert snap.target == nil
      assert snap.dead? == false and snap.in_combat? == false
      assert %{quests: %BezgelorWorld.Quest.QuestLog{}, race: 1, class: 1} = snap.unit
      assert is_map(snap.cooldowns)

      assert {:error, :not_in_world} = Instance.command_snapshot(ctx.zone, 424_242, nil)
    end

    test "the snapshot counts the creatures asked for (/c why quest), alive and how near", ctx do
      {world_id, _} = ctx.zone
      {x, y, z} = @here
      {:ok, guid} = BezgelorWorld.CreatureManager.spawn_creature(1, {x + 30.0, y, z}, world_id)

      :ok =
        Instance.update_creature(ctx.zone, guid, fn c ->
          %{c | entity: %{c.entity | creature_id: 4_242_424}}
        end)

      assert {:ok, %{counts: counts}} = Instance.command_snapshot(ctx.zone, ctx.guid, nil, [4_242_424, 4_242_425])
      assert %{4_242_424 => %{alive: 1, dead: 0, nearest: nearest}} = counts
      assert_in_delta nearest, 30.0, 0.5
      refute Map.has_key?(counts, 4_242_425)

      assert {:ok, %{counts: %{}}} = Instance.command_snapshot(ctx.zone, ctx.guid, nil)
    end
  end
end
