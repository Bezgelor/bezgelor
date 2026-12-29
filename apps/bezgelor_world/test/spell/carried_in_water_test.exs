defmodule BezgelorWorld.Spell.CarriedInWaterTest do
  @moduledoc """
  A player's use of a unit in water is not cancelled by movement while the player is carried by
  the water (`Zone.Carried`; docs/design/designed-values.md, "A unit use in water is not
  cancelled by movement while the player is carried").

  The Control Panel into the Wreck of the Novus (Creature2 35175) stands under water; its
  activate spell 38995 has a 2 s bar and propertyFlags 0x200 (Stationary). The tests move the
  player 0.7 m every 200 ms over the whole 2 s bar (unless said), through a real zone, with
  Swim mode and the client's StateFlags as the rule reads them.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase
  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Handler.EntityCommandHandler
  alias BezgelorData.Store
  alias BezgelorCore.EntityId
  alias BezgelorWorld.Zone.{Carried, Instance, InstanceSupervisor}

  @pos {1000.0, 10.0, 1000.0}
  @panel 35_175
  @meditate 32_818
  # NexusForever StateFlags.Move.
  @move 0x02
  # No flag: StateFlags.OnGround (0x100 is ground, 0x02 is Move).
  @still 0x100
  @step 0.7
  @tick 200

  @moduletag timeout: 120_000

  setup do
    {zone, world_id} = start_zone(982_000)
    previous = Application.get_env(:bezgelor_protocol, :trust_checks)

    Application.put_env(:bezgelor_protocol, :trust_checks, movement: [mode: :off])

    on_exit(fn ->
      case previous do
        nil -> Application.delete_env(:bezgelor_protocol, :trust_checks)
        value -> Application.put_env(:bezgelor_protocol, :trust_checks, value)
      end
    end)

    {:ok, zone: zone, world_id: world_id}
  end

  # The panel of Creature2 35175 at `position` in the test zone.
  defp panel(world_id, position) do
    spawn_creature(world_id, position, creature_id: @panel)
  end

  # The pending cast's id and its spell4 id, or nil when no unit use is pending.
  defp pending_unit_use(zone, guid) do
    case zone_state(zone).player_info[guid].caster.pending do
      pending when is_map(pending) ->
        Enum.find_value(pending, fn {id, cast} ->
          if is_integer(cast[:activate_unit]) and cast[:activate_unit] > 0, do: {id, cast}, else: nil
        end)

      _ ->
        nil
    end
  end

  defp cast_id(data), do: data |> BezgelorProtocol.PacketReader.new() |> BezgelorProtocol.PacketReader.read_uint32() |> elem(1)

  defp count(packets, opcode, id),
    do: Enum.count(packets, fn {op, data} -> op == opcode and cast_id(data) == id end)

  # Start using `unit` and wait until its cast is pending; returns the cast id.
  defp press(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)
    assert wait_until(fn -> pending_unit_use(zone, guid) != nil end, 2_000)
    {id, _cast} = pending_unit_use(zone, guid)
    id
  end

  defp move_step(zone, guid, {x, y, z}, n, step \\ @step), do: move(zone, guid, {x + n * step, y, z})

  defp run_steps(zone, guid, pos, from, to, step \\ @step) do
    for n <- from..to do
      Process.sleep(@tick)
      move_step(zone, guid, pos, n, step)
    end
  end

  # Let the bar finish and collect the cast's packets.
  defp finish(packets_ms), do: collect(packets_ms, :any)

  test "a) carried in water (Swim, flags without Move): the use goes through", ctx do
    guid = enter_player(ctx.zone, 101, position: @pos, health: 100_000)
    unit = panel(ctx.world_id, @pos)
    Instance.player_mode(ctx.zone, guid, 1)
    Instance.player_state(ctx.zone, guid, @still)
    flush_sent()

    id = press(ctx.zone, guid, unit)
    # (5.6 m in all: within the panel's 6 m)
    run_steps(ctx.zone, guid, @pos, 1, 8)
    packets = finish(1_000)

    assert count(packets, :server_spell_interrupted1, id) == 0
    assert count(packets, :server_spell_go, id) == 1
    refute pending_unit_use(ctx.zone, guid)
  end

  test "b) swimming on (Swim, flags with Move): cancelled", ctx do
    guid = enter_player(ctx.zone, 102, position: @pos, health: 100_000)
    unit = panel(ctx.world_id, @pos)
    Instance.player_mode(ctx.zone, guid, 1)
    Instance.player_state(ctx.zone, guid, @move)
    flush_sent()

    id = press(ctx.zone, guid, unit)
    run_steps(ctx.zone, guid, @pos, 1, 10)
    packets = finish(300)

    assert count(packets, :server_spell_interrupted1, id) == 1
    refute pending_unit_use(ctx.zone, guid)
  end

  test "c) carried then swimming from 0.6 s on is cancelled; under 1 m from there goes through", ctx do
    # Cancelled: carried until 0.6 s (3 steps), then swimming across, 1.4 m a step. The first step after the grace of 1 s
    # is past 1 m, 4.7 m from the panel at most: 0.8 s before the bar of 2 s ends.
    guid = enter_player(ctx.zone, 103, position: @pos, health: 100_000)
    unit = panel(ctx.world_id, @pos)
    Instance.player_mode(ctx.zone, guid, 1)
    Instance.player_state(ctx.zone, guid, @still)
    flush_sent()

    id = press(ctx.zone, guid, unit)
    run_steps(ctx.zone, guid, @pos, 1, 3)
    Instance.player_state(ctx.zone, guid, @move)
    {x, y, z} = @pos

    for n <- 1..6 do
      Process.sleep(@tick)
      move(ctx.zone, guid, {x + 3 * @step, y, z + n * 2 * @step})
    end

    packets = finish(300)

    assert count(packets, :server_spell_interrupted1, id) == 1
    refute pending_unit_use(ctx.zone, guid)

    # Goes through: carried until 1 s (5 steps), then Move, one step of 0.7 m and stop.
    guid2 = enter_player(ctx.zone, 104, position: @pos, health: 100_000)
    unit2 = panel(ctx.world_id, @pos)
    Instance.player_mode(ctx.zone, guid2, 1)
    Instance.player_state(ctx.zone, guid2, @still)
    flush_sent()

    id2 = press(ctx.zone, guid2, unit2)
    run_steps(ctx.zone, guid2, @pos, 1, 5)
    Instance.player_state(ctx.zone, guid2, @move)
    run_steps(ctx.zone, guid2, @pos, 6, 6)
    packets2 = finish(1_000)

    assert count(packets2, :server_spell_interrupted1, id2) == 0
    assert count(packets2, :server_spell_go, id2) >= 1
  end

  test "d) carried out of the use range (past 6 m from the unit): cancelled", ctx do
    # Stands 1.5 m from the panel and drifts away, 1.4 m a step: past 6 m at 0.8 s, before the
    # grace of 1 s ends.
    start = {elem(@pos, 0) + 1.5, elem(@pos, 1), elem(@pos, 2)}
    guid = enter_player(ctx.zone, 105, position: start, health: 100_000)
    unit = panel(ctx.world_id, @pos)
    Instance.player_mode(ctx.zone, guid, 1)
    Instance.player_state(ctx.zone, guid, @still)
    flush_sent()

    id = press(ctx.zone, guid, unit)
    run_steps(ctx.zone, guid, start, 1, 10, 2 * @step)
    packets = finish(300)

    assert count(packets, :server_spell_interrupted1, id) == 1
    refute pending_unit_use(ctx.zone, guid)
  end

  test "e) on land (Walk) with the same flags is cancelled, and Swim where the map says dry", ctx do
    guid = enter_player(ctx.zone, 106, position: @pos, health: 100_000)
    unit = panel(ctx.world_id, @pos)
    Instance.player_state(ctx.zone, guid, @still)
    flush_sent()

    id = press(ctx.zone, guid, unit)
    run_steps(ctx.zone, guid, @pos, 1, 10)
    packets = finish(300)

    assert count(packets, :server_spell_interrupted1, id) == 1
    refute pending_unit_use(ctx.zone, guid)

    # Swim mode, but the map's water says the point is dry: handed in through the zone data.
    world_id = 982_500 + System.unique_integer([:positive])
    zone_data = %{id: world_id, name: "Carried dry", water_depth: fn _world, _pos -> {:ok, 0.0} end}
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, zone_data)
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    dry = {world_id, 1}

    guid2 = enter_player(dry, 107, position: @pos, health: 100_000)
    unit2 = panel(world_id, @pos)
    Instance.player_mode(dry, guid2, 1)
    Instance.player_state(dry, guid2, @still)
    flush_sent()

    id2 = press(dry, guid2, unit2)
    run_steps(dry, guid2, @pos, 1, 10)
    packets2 = finish(300)

    assert count(packets2, :server_spell_interrupted1, id2) == 1
    refute pending_unit_use(dry, guid2)
  end

  test "f) no StateFlags known: cancelled, as today", ctx do
    guid = enter_player(ctx.zone, 108, position: @pos, health: 100_000)
    unit = panel(ctx.world_id, @pos)
    Instance.player_mode(ctx.zone, guid, 1)
    flush_sent()

    id = press(ctx.zone, guid, unit)
    run_steps(ctx.zone, guid, @pos, 1, 10)
    packets = finish(300)

    assert count(packets, :server_spell_interrupted1, id) == 1
    refute pending_unit_use(ctx.zone, guid)
  end

  test "g) Meditate in water with flags without Move: cancelled, as today", ctx do
    guid = enter_player(ctx.zone, 109, class: 3, position: @pos, health: 100_000)
    Instance.player_mode(ctx.zone, guid, 1)
    Instance.player_state(ctx.zone, guid, @still)
    flush_sent()

    cast(ctx.zone, guid, {:spell4, @meditate}, guid, 1)

    id =
      Enum.find_value(zone_state(ctx.zone).player_info[guid].caster.pending, fn {id, cast} ->
        if cast.spell4.id == @meditate, do: id
      end)

    run_steps(ctx.zone, guid, @pos, 1, 10)
    packets = finish(300)

    assert count(packets, :server_spell_interrupted1, id) == 1
  end

  test "h) the flags of the same packet count: Move and a new position after a carried one cancels", ctx do
    guid = enter_player(ctx.zone, 110, position: @pos, health: 100_000)
    unit = panel(ctx.world_id, @pos)
    Instance.player_mode(ctx.zone, guid, 1)
    Instance.player_state(ctx.zone, guid, @still)
    flush_sent()

    id = press(ctx.zone, guid, unit)
    run_steps(ctx.zone, guid, @pos, 1, 6)
    {x, y, z} = current = {elem(@pos, 0) + 6 * @step, elem(@pos, 1), elem(@pos, 2)}

    # A ClientEntityCommand with SetState Move and a SetPosition 1.5 m away, decoded by the handler.
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(5)
      |> PacketWriter.write_uint32(2)
      |> PacketWriter.write_bits(24, 5)
      |> PacketWriter.write_uint32(@move)
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_float32(x + 1.5)
      |> PacketWriter.write_float32(y)
      |> PacketWriter.write_float32(z)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    state = %{
      session_data: %{
        world_id: elem(ctx.zone, 0),
        instance_id: elem(ctx.zone, 1),
        entity_guid: guid,
        entity: %{position: current, rotation: {0.0, 0.0, 0.0}},
        in_world: true
      }
    }

    assert {:ok, _state} = EntityCommandHandler.handle(payload, state)
    _ = zone_state(ctx.zone)
    packets = finish(300)

    assert count(packets, :server_spell_interrupted1, id) == 1
    refute pending_unit_use(ctx.zone, guid)
  end

  test "i) what the water did in the first second does not count against a swimmer who stops",
       ctx do
    guid = enter_player(ctx.zone, 112, position: @pos, health: 100_000)
    unit = panel(ctx.world_id, @pos)
    Instance.player_mode(ctx.zone, guid, 1)
    Instance.player_state(ctx.zone, guid, @still)
    flush_sent()

    # Carried at 0.2 s, then swimming at once and still; one step of 0.7 m after the first second.
    id = press(ctx.zone, guid, unit)
    run_steps(ctx.zone, guid, @pos, 1, 1)
    Instance.player_state(ctx.zone, guid, @move)
    for n <- 2..4, do: move_step(ctx.zone, guid, @pos, n)
    Process.sleep(1_000)
    move_step(ctx.zone, guid, @pos, 5)
    packets = finish(1_200)

    assert count(packets, :server_spell_interrupted1, id) == 0
    assert count(packets, :server_spell_go, id) == 1
  end

  test "j) a swimmer the water carried on is measured from where it left them", ctx do
    guid = enter_player(ctx.zone, 113, position: @pos, health: 100_000)
    unit = panel(ctx.world_id, @pos)
    Instance.player_mode(ctx.zone, guid, 1)
    Instance.player_state(ctx.zone, guid, @move)
    flush_sent()
    {x, y, z} = @pos

    # After the first second: 0.5 m swimming, 2 m carried, 0.7 m swimming.
    id = press(ctx.zone, guid, unit)
    Process.sleep(1_100)
    move(ctx.zone, guid, {x + 0.5, y, z})
    Instance.player_state(ctx.zone, guid, @still)
    move(ctx.zone, guid, {x + 2.5, y, z})
    Instance.player_state(ctx.zone, guid, @move)
    move(ctx.zone, guid, {x + 3.2, y, z})
    packets = finish(1_300)

    assert count(packets, :server_spell_interrupted1, id) == 0
    assert count(packets, :server_spell_go, id) == 1
  end

  test "the water, the unit and its reach decide together", ctx do
    guid = enter_player(ctx.zone, 114, position: @pos, health: 100_000)
    {x, y, z} = @pos
    panel = panel(ctx.world_id, {x + 3.0, y, z})
    other = spawn_creature(ctx.world_id, {x + 3.0, y, z}, creature_id: 27_378)
    far = panel(ctx.world_id, {x + 6.5, y, z})
    Instance.player_mode(ctx.zone, guid, 1)
    Instance.player_state(ctx.zone, guid, @still)
    state = zone_state(ctx.zone)

    unknown = fn _world, _position -> :unknown end
    under = fn _world, _position -> {:ok, 3.0} end
    dry = fn _world, _position -> {:ok, 0.0} end

    # Water the map does not have counts for a unit known to stand in some, and for no other.
    assert Carried.carried?(state, guid, panel, unknown)
    refute Carried.carried?(state, guid, other, unknown)
    assert Carried.carried?(state, guid, other, under)
    refute Carried.carried?(state, guid, panel, dry)

    refute Carried.carried?(state, guid, far, under)
    # A unit that is gone.
    refute Carried.carried?(state, guid, 999_999_999, under)
  end

  test "a decoded ClientEntityCommand with SetState and SetPosition tells the zone the state first, once per change" do
    world_id = 982_900 + System.unique_integer([:positive])
    guid = EntityId.player(111)
    test = self()

    pid =
      spawn_link(fn ->
        Registry.register(BezgelorWorld.ZoneRegistry, {world_id, 1}, nil)

        loop = fn loop ->
          receive do
            {:"$gen_cast", {:player_state, g, flags}} ->
              send(test, {:cast, :player_state, g, flags})
              loop.(loop)

            {:"$gen_cast", {:player_moved, g, pos, rot}} ->
              send(test, {:cast, :player_moved, g, pos, rot})
              loop.(loop)

            {:"$gen_cast", {:player_mode, g, mode}} ->
              send(test, {:cast, :player_mode, g, mode})
              loop.(loop)

            _ ->
              loop.(loop)
          end
        end

        loop.(loop)
      end)

    on_exit(fn -> if Process.alive?(pid), do: Process.exit(pid, :normal) end)

    assert wait_until(fn -> Registry.lookup(BezgelorWorld.ZoneRegistry, {world_id, 1}) != [] end, 1_000)

    state = fn pos ->
      %{
        session_data: %{
          world_id: world_id,
          instance_id: 1,
          entity_guid: guid,
          entity: %{position: pos, rotation: {0.0, 0.0, 0.0}},
          in_world: true
        }
      }
    end

    make = fn flags, {px, py, pz} ->
      PacketWriter.new()
      |> PacketWriter.write_uint32(5)
      |> PacketWriter.write_uint32(2)
      |> PacketWriter.write_bits(24, 5)
      |> PacketWriter.write_uint32(flags)
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_float32(px)
      |> PacketWriter.write_float32(py)
      |> PacketWriter.write_float32(pz)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()
    end

    # A position alone: the client sends no SetState while its value stays.
    place = fn {px, py, pz} ->
      PacketWriter.new()
      |> PacketWriter.write_uint32(5)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_float32(px)
      |> PacketWriter.write_float32(py)
      |> PacketWriter.write_float32(pz)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()
    end

    first = {10.0, 20.0, 30.0}
    second = {11.0, 20.0, 30.0}
    third = {12.0, 20.0, 30.0}

    {:ok, state1} = EntityCommandHandler.handle(make.(@move, first), state.({9.0, 20.0, 30.0}))
    assert_receive {:cast, :player_state, ^guid, @move}, 1_000
    assert_receive {:cast, :player_moved, ^guid, ^first, _}, 1_000
    refute_receive {:cast, :player_state, _, _}, 50

    # Same flags again: no second state message.
    {:ok, state2} = EntityCommandHandler.handle(make.(@move, second), state1)
    assert_receive {:cast, :player_moved, ^guid, ^second, _}, 1_000
    refute_receive {:cast, :player_state, _, _}, 50

    # A changed value is sent again.
    {:ok, state3} = EntityCommandHandler.handle(make.(@still, third), state2)
    assert_receive {:cast, :player_state, ^guid, @still}, 1_000
    assert_receive {:cast, :player_moved, ^guid, ^third, _}, 1_000

    # A mount's state is not the player's: nothing is told, during the ride or after it.
    riding = put_in(state3.session_data[:mount_guid], 77)
    {:ok, ridden} = EntityCommandHandler.handle(make.(@move, first), riding)
    assert_receive {:cast, :player_moved, ^guid, ^first, _}, 1_000
    dismounted = put_in(ridden.session_data[:mount_guid], nil)
    {:ok, state4} = EntityCommandHandler.handle(place.(second), dismounted)
    assert_receive {:cast, :player_moved, ^guid, ^second, _}, 1_000
    refute_receive {:cast, :player_state, _, _}, 50

    # A state that comes while the server drops the movement (after a teleport) is told with the next packet it uses.
    until = System.monotonic_time(:millisecond) + 60_000

    {:ok, held} =
      EntityCommandHandler.handle(
        make.(@move, first),
        put_in(state4.session_data[:relocating], until)
      )

    refute_receive {:cast, :player_state, _, _}, 50
    refute_received {:cast, :player_moved, _, _, _}
    free = %{held | session_data: Map.delete(held.session_data, :relocating)}
    {:ok, state5} = EntityCommandHandler.handle(place.(third), free)
    assert_receive {:cast, :player_state, ^guid, @move}, 1_000
    assert_receive {:cast, :player_moved, ^guid, ^third, _}, 1_000

    # A new zone (`:zone_move_state` is cleared) is told what the client said last.
    entered = %{state5 | session_data: Map.delete(state5.session_data, :zone_move_state)}
    {:ok, state6} = EntityCommandHandler.handle(place.(second), entered)
    assert_receive {:cast, :player_state, ^guid, @move}, 1_000
    assert_receive {:cast, :player_moved, ^guid, ^second, _}, 1_000

    # The packet that walks out of the water (SetMode Walk) says so before it moves.
    {x, y, z} = third

    out =
      PacketWriter.new()
      |> PacketWriter.write_uint32(5)
      |> PacketWriter.write_uint32(2)
      |> PacketWriter.write_bits(27, 5)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_float32(x)
      |> PacketWriter.write_float32(y)
      |> PacketWriter.write_float32(z)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    {:ok, _} = EntityCommandHandler.handle(out, state6)

    told =
      for _ <- 1..2 do
        receive do
          message when elem(message, 0) == :cast -> elem(message, 1)
        after
          1_000 -> nil
        end
      end

    assert told == [:player_mode, :player_moved]
  end

  test "the Control Panel 35175 is placed in the world's spawn data", ctx do
    assert {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(1061)
    assert Enum.any?(spawns, &(&1.creature_id == @panel))
  end
end
