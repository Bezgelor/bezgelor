defmodule BezgelorWorld.E2E.MissileHitTimingSessionTest do
  @moduledoc """
  Mind Burst's damage reaches the client when the bird lands, not at the cast (owner report 53:
  "the damage is done at cast rather than after the bird-like animation").

  A headless Esper over the real protocol casts Mind Burst (Spell4 32809) at a yeti 10 m away.
  The client draws the bird (Spell4ClientMissile 3966) and holds the hit's number until it lands
  (0x140543460: clientDelay 99 + birthDuration 500 + distance / 175 m/s; 0x1405d77a0), so the
  server holds the hit as long (`BezgelorWorld.Spell.Missile`). Timed where the client reads them
  off the socket: the ServerSpellGo listing the yeti, with the hit's number, comes at the cast (the
  client holds the number and makes its combat log line when the bird lands, and the server sends no
  ServerCombatLog entry for the hit); the yeti's ServerEntityHealthUpdate comes the flight time
  after it.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{AbilityPackets, PacketWriter, ServerMessages, TcpListener}
  alias BezgelorWorld.{CreatureManager, TestClient}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 300_000

  # Northern Wilds (world 426), near the yetis.
  @position {4150.8, -724.1, -5382.8}
  @yetis [11945, 11948, 51126]
  @zone {426, 1}
  # Mind Burst (Spell4Base 19019).
  @mind_burst 19019
  # How far the hit may come from the flight time, either side (ms): the zone's timer and the socket.
  @slack_ms 100

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_missile_timing_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_missile_timing_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_missile_timing_listener)}
  end

  setup do
    email = "bird#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Bird#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 3,
        level: 6,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, account: account, email: email, session_key: session_key, character: character}
  end

  test "Mind Burst's number is in the Go and its health arrives when the bird lands, its flight time after the Go", ctx do
    client = enter_world(ctx)
    guid = EntityId.player(ctx.character.id)
    bag_index = Enum.find_index(AbilityPackets.abilities(ctx.character), &(&1 == @mind_burst))
    assert bag_index, "Mind Burst not in the Esper's ability list"

    yeti = yeti_in_front(guid, 10.0)
    # One Psi Point: Mind Burst spends it on its first damage row.
    Instance.change_vital(@zone, guid, 6, 1)
    {:ok, me} = Instance.get_entity(@zone, guid)
    %{entity: target} = Instance.get_creature(@zone, yeti)
    distance = distance(me.position, target.position)

    client = TestClient.send_packet(client, :client_entity_select, <<yeti::little-32>>)
    client = %{TestClient.timestamps(client) | oracle?: false}
    client = cast(client, 1, bag_index, yeti)
    {client, packets} = TestClient.collect(client, 3_000)
    {_client, arrivals} = TestClient.take_arrivals(client)
    TestClient.close(client)

    assert length(packets) == length(arrivals)

    timeline =
      Enum.zip_with(packets, arrivals, fn {name, data}, {name, at} -> {name, data, at} end)

    # The cast's own ServerSpellGo: the first after the ServerSpellConfirmCast, which only the
    # caster gets (the yeti, not yet in combat, swings only once it is hit).
    {go_data, go} =
      timeline
      |> Enum.drop_while(&(not match?({:server_spell_confirm_cast, _, _}, &1)))
      |> Enum.find_value(fn
        {:server_spell_go, data, at} -> {data, at}
        _ -> nil
      end)

    assert go,
           "no ServerSpellGo of Mind Burst: #{inspect(Enum.frequencies(Enum.map(arrivals, &elem(&1, 0))))}"

    # Its number rides in the Go, once, for the yeti; the client logs it from there when the bird lands.
    amounts =
      for t <- SpellPacketDecode.go(go_data).targets,
          t.unit_id == yeti,
          %{damage: d} <- t.effects,
          do: d.adjusted + d.absorbed + d.shield

    assert [amount] = amounts, "the Go does not list one hit on the yeti: #{inspect(amounts)}"
    assert amount > 0

    after_go = Enum.filter(timeline, fn {_, _, at} -> at >= go end)

    # The yeti can swing back during collection. Its deflected swing has a log
    # entry of its own. A second event for the Esper's hit is still a failure.
    for {:server_combat_log, data, _} <- after_go do
      assert %{caster_id: caster, target_id: target} = ServerMessages.decode(:server_combat_log, data)

      refute {caster, target} == {guid, yeti},
             "a ServerCombatLog entry for a hit the Go lists, a second event"
    end

    {_, _, health} =
      Enum.find(after_go, fn
        {:server_entity_health_update, <<unit::little-32, _::bits>>, _} -> unit == yeti
        _ -> false
      end)

    flight = 99 + 500 + trunc(distance / 175 * 1000)

    assert abs(health - go - flight) <= @slack_ms,
           "the yeti's health came #{health - go} ms after the Go; the bird lands at #{flight} ms"
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x2 - x1) ** 2 + (y2 - y1) ** 2 + (z2 - z1) ** 2)

  # ClientCastSpell: client cast id, bag index, target, button pressed.
  defp cast(client, n, bag_index, target) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(n)
      |> PacketWriter.write_uint16(bag_index)
      |> PacketWriter.write_uint32(target)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_cast_spell, payload)
  end

  defp enter_world(ctx) do
    client =
      ctx.port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_command])
      |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new()
      |> PacketWriter.write_uint64(ctx.character.id)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 120_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 180_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  # A live yeti moved `distance` in front of the player, standing still, with health to spare.
  defp yeti_in_front(player, distance) do
    {:ok, entity} = Instance.get_entity(@zone, player)
    {x, y, z} = entity.position

    yaw =
      case entity.rotation do
        {yaw, _, _} when is_number(yaw) -> yaw
        _ -> 0.0
      end

    front = {x - :math.sin(yaw) * distance, y, z - :math.cos(yaw) * distance}

    yeti =
      CreatureManager.get_creatures_in_range(426, @position, 200.0)
      |> Enum.find(&(&1.entity.creature_id in @yetis and &1.entity.health > 0))

    assert yeti, "no live yeti near the test position"

    :ok =
      Instance.update_creature(@zone, yeti.entity.guid, fn c ->
        %{
          c
          | entity: %{c.entity | position: front, health: 1_000_000, max_health: 1_000_000},
            ai: BezgelorCore.AI.new(front, wander_enabled: false)
        }
      end)

    yeti.entity.guid
  end
end
