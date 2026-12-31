defmodule BezgelorWorld.PublicEventRevealZoneTest do
  @moduledoc """
  The zone side of an event that reveals its objectives by area (`reveal: "area"`), over the wire with a headless
  client in the Ruins of Kel Voreth (world 1336, event 161, WorldZone 1329):

    * entering, the client gets the event, but the gated objectives stay closed: no ServerPublicEventObjectiveUpdate
      names them while the client stands far from them;
    * the client reports the Hall of the Undying Flame wing (ClientZoneChange, WorldZone 1661, a strict sub-zone of
      1329, the WorldLocation2 zone of objective 447) and objective 447 opens: its update reaches the client;
    * the client walks (ClientEntityCommand) to objective 453's WorldLocation2 (25403, radius 38.8, so the 50 m reveal
      radius) without reporting a zone, and objective 453 opens by distance.

  The test turns the reveal on for event 161 by its definition (`reveal: :area`, the two objectives under `bonus`):
  the shipped event does not reveal by area, its map script opens its objectives.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 400_000

  @northern_wilds {4150.8, -724.1, -5382.8}
  @kv 1336
  @event 161
  # WorldZone 1661 holds WorldLocation2 25603, objective 447's.
  @wing_zone 1661
  @by_zone 447
  # WorldLocation2 25403 (WorldZone 1660), objective 453's.
  @by_distance 453
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :reveal_zone_listener
      )

    on_exit(fn -> TcpListener.stop(:reveal_zone_listener) end)
    {:ok, port: TcpListener.get_port(:reveal_zone_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    all = Definitions.all()
    d = Map.fetch!(all, @event)

    # (the shipped event opens both by its script, after Grond; here they are bonus objectives the reveal gates)
    gated = %{reveal: :area, at_start: [], bonus: Enum.uniq(d.bonus ++ [@by_zone, @by_distance])}
    :persistent_term.put({Definitions, :all}, Map.put(all, @event, Map.merge(d, gated)))

    on_exit(fn ->
      Definitions.reload()
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    :ok
  end

  defp player do
    email = "reveal#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    suffix =
      System.unique_integer([:positive])
      |> Integer.to_string()
      |> String.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

    {x, y, z} = @northern_wilds

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Rev" <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 25,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character}
  end

  defp enter(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle(@unchecked)
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    GroupRun.loaded(client)
  end

  defp status(key, objective) do
    with %{objective_states: s} <- Instance.scripts(key, :public_events)[@event],
         do: Enum.find_value(s, &if(&1.id == objective, do: &1.status))
  end

  # ServerPublicEventObjectiveUpdate: the objective id is the first 15 bits.
  defp objective_id(<<a, b, _::binary>>), do: Bitwise.band(a + b * 256, 0x7FFF)

  defp updated(client),
    do:
      for(
        {:server_public_event_objective_update, payload} <- client.inbox,
        do: objective_id(payload)
      )

  # Receive until an update names `objective` (or the time is up).
  defp await_update(client, objective, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    await_update_until(client, objective, deadline)
  end

  defp await_update_until(client, objective, deadline) do
    if objective in updated(client) do
      client
    else
      left = deadline - System.monotonic_time(:millisecond)

      if left <= 0,
        do:
          flunk(
            "no ServerPublicEventObjectiveUpdate for objective #{objective}; updates seen: #{inspect(updated(client))}"
          )

      {client, _} = TestClient.collect(client, min(left, 250))
      await_update_until(client, objective, deadline)
    end
  end

  defp wl(id) do
    {:ok, wl} = BezgelorData.get_world_location(id)
    {wl.position0 / 1, wl.position1 / 1, wl.position2 / 1}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  test "gated objectives open when the client reports their sub-zone or walks near them", ctx do
    p = player()
    client = enter(ctx.port, p)

    client = GroupRun.chat(client, "!instance enter #{@kv}")
    {client, @kv} = GroupRun.change_world(client)
    client = client |> GroupRun.loaded() |> TestClient.clear()
    # (after the world change, which gives the player's unit its other id)
    guid = EntityId.player(p.character.id)

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @kv))
    key = instance.key

    :ok =
      Instance.update_entity(key, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})

    {client, _} = TestClient.expect(client, :server_public_event_start, 15_000)

    # Far from both places: the entry is out of reach of objective 447's area (radius 160) and 453's (50).
    start = Instance.get_entity(key, guid) |> elem(1) |> Map.fetch!(:position)
    assert distance(start, wl(25_603)) > 200.0 and distance(start, wl(25_403)) > 60.0

    # A few ticks: nothing names the gated objectives yet.
    {client, _} = TestClient.collect(client, 2_500)
    refute @by_zone in updated(client), "objective #{@by_zone} opened before the wing was reached"

    refute @by_distance in updated(client),
           "objective #{@by_distance} opened before its place was reached"

    assert status(key, @by_zone) == :inactive
    assert status(key, @by_distance) == :inactive

    # The client enters the wing (as the real client reports it).
    client = TestClient.send_packet(client, :client_zone_change, Wire.zone_change(0, @wing_zone))
    client = await_update(client, @by_zone, 5_000)
    assert status(key, @by_zone) == :active
    refute @by_distance in updated(client), "objective #{@by_distance} opened with the wing"
    client = TestClient.clear(client)

    # The client walks to objective 453's place, reporting no zone: it opens by distance.
    {x, y, z} = wl(25_403)
    client = GroupRun.move(client, {x + 20.0, y, z})
    client = await_update(client, @by_distance, 5_000)
    assert status(key, @by_distance) == :active

    TestClient.close(client)
  end
end
