defmodule BezgelorWorld.Spell.LeapFlightReportTest do
  @moduledoc """
  Leap (Spell4Base 18359) against what the player's client says of its place while it flies (GitHub #1067, #3587).

  The client makes the jump itself (docs/research/2026-10-13-leap-landing.md) and answers it with one packet: the place
  it set out from (SetPosition) and the whole flight as SetPositionKeys. It reports no place again until its first
  movement packet after the landing. The jump takes 500 ms and the landing hit (43046) comes 700 ms after the press, so
  with a round trip of some 100 ms or more the hit falls before that report. Taken by its SetPosition, the answer put
  the player back at the take-off, and the landing hit fell there: no damage to the foes in the circle.

  The connection here is a process with a real `Connection` state: the zone's messages go through
  `Connection.handle_info/2`, the client's packets through `EntityCommandHandler.handle/2`.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Handler.EntityCommandHandler
  alias BezgelorProtocol.Packets.World.ClientEntityCommand

  @leap 18_359
  @start {1000.0, 10.0, 1000.0}
  @health 5_000
  # A movement packet leaves the client every 130 ms or so.
  @packet_ms 130

  # A connection that passes the client's packets (`{:client, payload}`) and the zone's messages to the real code.
  defp session(id, {world_id, instance}) do
    test = self()

    entity = %BezgelorCore.Entity{
      guid: BezgelorCore.EntityId.player(id),
      type: :player,
      name: "Fighter#{id}",
      level: 4,
      position: @start,
      rotation: {0.0, 0.0, 0.0}
    }

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{
        entity: entity,
        entity_guid: entity.guid,
        world_id: world_id,
        instance_id: instance
      }
    }

    spawn_link(fn -> session_loop(test, state) end)
  end

  defp session_loop(test, state) do
    receive do
      {:client, payload} ->
        {:ok, state} = EntityCommandHandler.handle(payload, state)
        session_loop(test, state)

      {:server_moved, _} = message ->
        {:noreply, state} = Connection.handle_info(message, state)
        send(test, {:jumped, System.monotonic_time(:millisecond)})
        session_loop(test, state)

      {:"$gen_cast", {:send_packet, opcode, data}} ->
        send(test, {:sent, :leaper, opcode, data})
        session_loop(test, state)

      _ ->
        session_loop(test, state)
    end
  end

  defp packet(commands) do
    writer =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1_000)
      |> PacketWriter.write_uint32(length(commands))

    commands |> Enum.reduce(writer, &command/2) |> PacketWriter.to_binary()
  end

  defp command({:time, ms}, w),
    do: w |> PacketWriter.write_bits(0, 5) |> PacketWriter.write_uint32(ms)

  defp command({:position, at}, w),
    do:
      w
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_vector3(at)
      |> PacketWriter.write_bits(1, 1)

  # SetPositionKeys: the count, the times, the places, then type, time offset and blend.
  defp command({:keys, places}, w) do
    w = w |> PacketWriter.write_bits(3, 5) |> PacketWriter.write_bits(length(places), 10)

    w =
      places
      |> Enum.with_index()
      |> Enum.reduce(w, fn {_, i}, w -> PacketWriter.write_uint32(w, 1_000 + 50 * i) end)

    w = Enum.reduce(places, w, &PacketWriter.write_vector3(&2, &1))

    w
    |> PacketWriter.write_bits(0, 2)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_bits(1, 1)
  end

  # The arc from the take-off to `to`, 4 m high, a key every 50 ms.
  defp flight({tx, ty, tz}) do
    {x, y, z} = @start

    for i <- 0..10 do
      f = i / 10
      {x + (tx - x) * f, y + (ty - y) * f + 16.0 * f * (1 - f), z + (tz - z) * f}
    end
  end

  # Leaps, with the client `round_trip` ms away landing at `lands`. Answers when the landing hit has gone off and the
  # client's own report of the landing is in.
  defp leap(zone, player, conn, lands, round_trip) do
    cast(zone, player, @leap, 0)
    assert_receive {:jumped, at}, 2_000

    later = fn ms, commands ->
      Process.send_after(
        conn,
        {:client, packet(commands)},
        max(at + ms - System.monotonic_time(:millisecond), 0)
      )
    end

    later.(round_trip + 20, [
      {:time, 1_000},
      {:position, @start},
      {:time, 1_000},
      {:keys, flight(lands)}
    ])

    later.(round_trip + 500 + @packet_ms, [{:time, 1_600}, {:position, lands}])
    collect(round_trip + 1_200)
  end

  defp leaper(zone, opts \\ []) do
    conn = session(77, zone)

    player =
      enter_player(
        zone,
        77,
        [level: 4, health: 5_000, position: @start, connection: conn] ++ opts
      )

    {player, conn}
  end

  defp foe(world_id, at), do: spawn_creature(world_id, at, health: @health, level: 4)
  defp hurt?(zone, foe), do: creature(zone, foe).entity.health < @health

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  for round_trip <- [20, 150, 300] do
    test "a round trip of #{round_trip} ms: the landing hits the foes at the landing, not those at the take-off",
         %{zone: zone, world_id: w} do
      beside = foe(w, {1003.0, 10.0, 980.0})
      past = foe(w, {1000.0, 10.0, 976.0})
      left_behind = foe(w, {1000.0, 10.0, 1003.0})
      {player, conn} = leaper(zone)
      collect(300)

      leap(zone, player, conn, {1000.0, 10.0, 980.0}, unquote(round_trip))

      assert hurt?(zone, beside), "the landing hit missed the foe beside the landing"
      assert hurt?(zone, past), "the landing hit missed the foe past the landing"
      refute hurt?(zone, left_behind), "the landing hit fell at the take-off"
      assert_in_delta zone_state(zone).player_info[player].vitals[6], 250.0, 0.01
    end
  end

  # The zone puts the player 20 m ahead at the height of the take-off. Only the client knows of a wall or a slope.
  for {what, lands} <- [
        {"a wall stops the jump 7 m ahead", {1000.0, 10.0, 993.0}},
        {"the ground rises 9 m", {1000.0, 19.0, 980.0}},
        {"the ground falls 9 m", {1000.0, 1.0, 980.0}}
      ] do
    test "#{what}: the landing hit falls where the client's flight ends", %{
      zone: zone,
      world_id: w
    } do
      {x, y, z} = lands = unquote(Macro.escape(lands))
      there = foe(w, {x, y, z - 5.0})
      {player, conn} = leaper(zone)
      collect(300)

      leap(zone, player, conn, lands, 150)

      assert hurt?(zone, there), "the landing hit missed the foe 5 m from where the client landed"
    end
  end

  test "a foe that walks into the circle while the player is in the air is hit", %{
    zone: zone,
    world_id: w
  } do
    walker = foe(w, {1000.0, 10.0, 968.0})
    {player, conn} = leaper(zone)
    collect(300)
    test = self()

    spawn_link(fn ->
      Process.sleep(400)

      BezgelorWorld.Zone.Instance.update_creature(zone, walker, fn c ->
        %{c | entity: %{c.entity | position: {1000.0, 10.0, 977.0}}}
      end)

      send(test, :walked)
    end)

    leap(zone, player, conn, {1000.0, 10.0, 980.0}, 150)
    assert_received :walked
    assert hurt?(zone, walker)
  end

  # Without a ForcedMove of the server's the keys are no answer of the client's to one: the player is where its
  # SetPosition says.
  test "keys that answer no move of the server's do not move the player", %{zone: zone} do
    {player, conn} = leaper(zone)

    send(
      conn,
      {:client,
       packet([{:position, {1001.0, 10.0, 1000.0}}, {:keys, flight({1000.0, 10.0, 980.0})}])}
    )

    assert eventually(fn -> player(zone, player).position == {1001.0, 10.0, 1000.0} end)
    collect(200)
    assert player(zone, player).position == {1001.0, 10.0, 1000.0}
  end

  test "the end of a flight is the last key, unless a SetPosition comes after it" do
    {:ok, flying} =
      ClientEntityCommand.read(
        packet([{:position, @start}, {:keys, flight({1.0, 2.0, 3.0})}, {:time, 5}])
      )

    assert flying.complete
    assert ClientEntityCommand.position(flying) == @start
    assert ClientEntityCommand.flight_end(flying) == {1.0, 2.0, 3.0}

    {:ok, landed} =
      ClientEntityCommand.read(packet([{:keys, flight({1.0, 2.0, 3.0})}, {:position, @start}]))

    assert ClientEntityCommand.flight_end(landed) == nil
    {:ok, empty} = ClientEntityCommand.read(packet([{:keys, []}, {:position, @start}]))
    assert empty.complete
    assert ClientEntityCommand.position(empty) == @start
    {:ok, walking} = ClientEntityCommand.read(packet([{:position, @start}]))
    assert ClientEntityCommand.flight_end(walking) == nil
  end
end
