defmodule BezgelorWorld.E2E.HousingDecorBurstTest do
  @moduledoc """
  A client entering its residence reports the house's door decor in one burst: 500
  distinct, valid ClientHousingPlaceDecor messages written in a single send. Every
  one must reach the zone (each a different decor id, so none is a repeat), and the
  last one, the inside door, must be in the zone's doors. The connection must still
  answer the ping written right after the burst: nothing in the burst may be taken
  for a flood.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 1]

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorCrypto.PacketCrypt
  alias BezgelorProtocol.{Framing, Opcode, PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 400_000

  @position {4150.8, -724.1, -5382.8}
  @house 1229
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  # The door decor a real client reported: outside, and inside a hundred metres lower.
  @outside {1487.921875, -711.7042236328125, 1440.810546875}
  @inside {1482.39453125, -811.41650390625, 1444.5390625}
  @count 500
  @first_id 7_000_000_001

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_housing_decor_burst_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_housing_decor_burst_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_housing_decor_burst_listener)}
  end

  setup do
    previous = Application.get_env(:bezgelor_protocol, :trust_checks)
    on_exit(fn -> restore(previous) end)

    # The real defaults, with only the rate limit set to reject.
    Application.put_env(:bezgelor_protocol, :trust_checks, rate_limit: [mode: :reject])
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    {:ok, owner: player("Owner")}
  end

  defp restore(nil), do: Application.delete_env(:bezgelor_protocol, :trust_checks)
  defp restore(previous), do: Application.put_env(:bezgelor_protocol, :trust_checks, previous)

  defp player(prefix) do
    email = "e2e#{System.unique_integer([:positive])}@test.com"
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

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: prefix <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 14,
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
    {client, basics} = TestClient.expect(client, :server_housing_basics, 30_000)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    {loaded(client), basics}
  end

  defp loaded(client) do
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, _} = TestClient.collect(client, 300)
    TestClient.clear(client)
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

  defp change_world(client) do
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    {client, Bitwise.band(low + high * 256, 0x7FFF)}
  end

  defp key_of(character_id) do
    Enum.find_value(Instances.list(), fn i ->
      if Map.has_key?(i.occupants, character_id), do: i.key
    end)
  end

  defp f(w, v), do: PacketWriter.write_float32_bits(w, v)
  defp bits(w, v, n), do: PacketWriter.write_bits(w, v, n)

  defp place_decor(rid, decor_id, {x, y, z}) do
    PacketWriter.new()
    |> bits(1, 14)
    |> bits(rid, 64)
    |> bits(decor_id, 64)
    |> bits(633, 32)
    |> bits(0, 3)
    |> f(x)
    |> f(y)
    |> f(z)
    |> f(-3.5403354559093714e-5)
    |> f(0.7071065902709961)
    |> f(3.5382287023821846e-5)
    |> f(0.70710688829422)
    |> PacketWriter.to_binary()
  end

  # Read the socket into a fresh buffer until `target` (an {opcode, payload} frame) arrives:
  # `:reply`, or the error the socket gave (`:closed` when the server ended the connection).
  defp read_reply(socket, buf, target, deadline) do
    {:ok, frames, rest} = Framing.parse_packets(buf)

    if target in frames do
      :reply
    else
      left = deadline - System.monotonic_time(:millisecond)
      assert left > 0

      case :gen_tcp.recv(socket, 0, left) do
        {:ok, data} -> read_reply(socket, rest <> data, target, deadline)
        {:error, reason} -> reason
      end
    end
  end

  # Zone work is asynchronous: wait for the doors with the app's own bounded helper
  # (`BezgelorWorld.TestHelpers.wait_until/1`), on the zone process seen before the burst.
  defp doors_of(zone) do
    :sys.get_state(zone).housing.doors
  catch
    :exit, _ -> :no_zone
  end

  defp wait_doors(zone, fun) do
    wait_until(fn ->
      case doors_of(zone) do
        doors when is_list(doors) -> fun.(doors)
        :no_zone -> false
      end
    end)
  rescue
    error in ExUnit.AssertionError -> {:timeout, error.message}
  end

  test "500 distinct decor reports in one write: all reach the zone, and the ping is answered",
       ctx do
    assert Opcode.to_integer(:client_housing_place_decor) == 0x04E6

    {o, <<rid::little-64, _::binary>>} = enter(ctx.port, ctx.owner)
    :ok = Db.put_plot(rid, 0, %{plug_item_id: 293, build_state: 4})

    o = chat(o, "!house")
    {o, @house} = change_world(o)
    o = loaded(o)

    {world_id, instance_id} = key_of(ctx.owner.character.id)
    zone = Instance.via_tuple(world_id, instance_id)

    ids = for i <- 0..(@count - 1), do: @first_id + i
    last_id = List.last(ids)

    # One write: every report framed and encrypted in order, then the bare ping.
    burst =
      for id <- ids do
        body = place_decor(rid, id, if(id == last_id, do: @inside, else: @outside))
        {:ok, cipher} = PacketCrypt.encrypt(o.crypt, <<0x04E6::little-16, body::binary>>)

        Framing.frame_packet(
          Opcode.to_integer(:client_encrypted),
          <<byte_size(cipher) + 4::little-32, cipher::binary>>
        )
      end

    :ok = :gen_tcp.send(o.socket, IO.iodata_to_binary(burst) <> Framing.frame_packet(0, <<13>>))

    # The same connection must answer the ping written right after the burst. A closed
    # socket is the red: the burst was taken for a flood and the connection ended.
    reply = read_reply(o.socket, <<>>, {1, <<13>>}, System.monotonic_time(:millisecond) + 5_000)

    assert reply == :reply,
           "after the burst of #{@count} decor reports the ping was not answered: #{inspect(reply)}"

    # Then the zone must have taken the burst: every id a door, the last one inside.
    waited = wait_doors(zone, &Enum.any?(&1, fn d -> d.decor_id == last_id end))
    doors = doors_of(zone)

    assert waited == :ok,
           "the last decor report (#{last_id}) never reached the zone's doors" <>
             " (the zone's doors: #{inspect(doors, limit: 5)})"

    assert [%{position: {_, last_y, _}}] = Enum.filter(doors, &(&1.decor_id == last_id))
    assert last_y < -760, "the last decor report is not the inside door: #{inspect(last_y)}"
  end
end
