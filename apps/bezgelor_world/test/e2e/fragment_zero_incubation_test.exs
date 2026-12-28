defmodule BezgelorWorld.E2E.FragmentZeroIncubationTest do
  @moduledoc """
  Fragment Zero, the Incubation Complex (report: "the muster point objectives are missing" at the Incubation Complex's
  airlock, 9697.5 -767.4 -6097.2): after the ambush the client is told of the step that leads to the Incubation Complex
  and on arriving at the airlock of the wing every objective of the wing is active and sent to the
  client.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @northern_wilds {4150.8, -724.1, -5382.8}
  @fz 3180
  @event 680
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_fz_incubation_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_fz_incubation_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_fz_incubation_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    :ok
  end

  defp player do
    email = "e2efzinc#{System.unique_integer([:positive])}@test.com"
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
        name: "Ship" <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 20,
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
    client = loaded(client)
    %{client | inbox: Enum.reject(client.inbox, fn {op, _} -> op == :server_change_world end)}
  end

  defp loaded(client) do
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, _} = TestClient.collect(client, 300)
    client
  end

  defp chat(client, text) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(text)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_chat, payload)
  end

  defp eventually(fun, tries \\ 150, ms \\ 100) do
    Enum.find_value(1..tries, fn _ ->
      case fun.() do
        result when result not in [nil, false] -> result
        _ -> Process.sleep(ms) && nil
      end
    end)
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp objective(key, id) do
    case Instance.scripts(key, :public_events)[@event] do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp status(key, id, wanted),
    do:
      eventually(fn -> match?(%{status: ^wanted}, objective(key, id)) end) ||
        flunk("objective #{id}: #{inspect(objective(key, id))}")

  defp kill(key, guid, ids) do
    for id <- ids,
        c <- Instance.creatures_in_range(key, {9800.0, -780.0, -6100.0}, 3_000.0, true),
        c.entity.creature_id == id do
      Instance.damage_creature(key, c.entity.guid, guid, 100_000_000)
    end
  end

  defp updates(client),
    do: for({:server_public_event_objective_update, payload} <- client.inbox, do: payload)

  defp sent?(client, id) do
    Enum.any?(client.inbox, fn
      {:server_public_event_objective_update, payload} -> objective_id(payload) == id
      _ -> false
    end)
  end

  # ServerPublicEventObjectiveUpdate: the objective id is the first 15 bits.
  defp objective_id(<<a, b, _::binary>>), do: Bitwise.band(a + b * 256, 0x7FFF)

  test "Fragment Zero: arriving at the Incubation Complex airlock activates and sends the wing's objectives",
       ctx do
    p = player()

    client = enter(ctx.port, p)
    client = chat(client, "!instance enter #{@fz}")
    {client, _} = TestClient.expect(client, :server_change_world, 30_000)
    client = loaded(client)
    guid = EntityId.player(p.character.id)

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @fz))
    key = instance.key

    :ok =
      Instance.update_entity(key, guid, &%{&1 | health: 1_000_000_000, max_health: 1_000_000_000})

    assert eventually(fn -> Instance.scripts(key, :public_events)[@event] end)
    move = fn position -> Instance.player_moved(key, guid, position, {0.0, 0.0, 0.0}) end

    move.(wl(48_709))
    status(key, 4397, :succeeded)
    move.(wl(49_225))
    status(key, 4425, :active)
    assert eventually(fn -> length(kill(key, guid, [67_999, 68_000])) == 8 end)
    status(key, 4425, :succeeded)

    # The step that leads to the wing, and the Life-Overseer's projection (Creature2 69058) that marks its place.
    # The projection stands on the projector pedestal outside the Incubation Complex, where its place was measured in
    # the game (fragment-zero.json), not on the step's anchor 48711 (1774).
    status(key, 4426, :active)
    pedestal = {9747.32, -769.07, -6081.8}

    assert eventually(fn ->
             Enum.find(
               Instance.creatures_in_range(key, pedestal, 5.0, true),
               &(&1.entity.creature_id == 69_058)
             )
           end),
           "no Life-Overseer projection on the pedestal outside the Incubation Complex"

    # The reported spot, at the airlock.
    move.({9697.5, -767.4, -6097.2})
    move.(wl(48_711))
    status(key, 4426, :succeeded)

    # The wing's objectives: the search, and the three prototypes waiting on the search. The eggs (optional) open
    # once the search is done and the group is inside the wing (9d12ff049), so they are still closed at the airlock.
    status(key, 4421, :active)
    status(key, 4632, :inactive)

    {client, _} = TestClient.collect(client, 1_000)

    # The search becomes active with the step and is sent then.
    assert sent?(client, 4421),
           "objective 4421 was not sent to the client: #{inspect(Enum.map(updates(client), &objective_id/1))}"

    TestClient.close(client)
  end
end
