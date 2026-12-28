defmodule BezgelorWorld.E2E.AbilitySessionTest do
  @moduledoc """
  The Limited Action Set builder end to end through the real world listener
  with `BezgelorWorld.TestClient`: a level 15 Warrior spends ability tier
  points, takes AMPs, switches action set and stance, takes an AMP back out
  for credits, and logs in again to find all of it in the login packets.
  Every packet the server sends is checked by the real client's parser.
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.{Accounts, Characters, Inventory, Realms, Repo}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient

  @moduletag :database
  @moduletag timeout: 240_000

  @position {4150.8, -724.1, -5382.8}

  # Warrior: Relentless Strikes (9 tiers), Rampage, Kick; Critical Hit I, II, III (AMPs 23-25)
  @relentless 18309
  @rampage 37968

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_ability_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_ability_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_ability_listener)}
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    Application.put_env(:bezgelor_world, :ability_store, :db)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :ability_store, :memory)
    end)

    email = "abil#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Abil#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 15,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, _} = Inventory.modify_currency(character.id, :gold, 1_000_000)
    {:ok, account: account, email: email, session_key: session_key, character: character}
  end

  defp log_in(ctx) do
    ctx.port
    |> TestClient.connect()
    |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  defp enter_world(client, character) do
    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    client
  end

  # ClientRequestActionSetChanges, as the client's pack function writes it.
  defp changes_payload(actions, spec, tiers, amps) do
    writer = PacketWriter.write_bits(PacketWriter.new(), length(actions), 4)
    writer = Enum.reduce(actions, writer, &PacketWriter.write_uint32(&2, &1))
    writer = PacketWriter.write_bits(writer, spec, 3)
    writer = PacketWriter.write_bits(writer, length(tiers), 5)

    writer =
      Enum.reduce(tiers, writer, fn {base, tier}, w ->
        w |> PacketWriter.write_bits(base, 18) |> PacketWriter.write_bits(tier, 8)
      end)

    writer = PacketWriter.write_bits(writer, length(amps), 7)
    writer |> then(&Enum.reduce(amps, &1, fn amp, w -> PacketWriter.write_uint16(w, amp) end)) |> PacketWriter.to_binary()
  end

  defp bits(fields) do
    fields
    |> Enum.reduce(PacketWriter.new(), fn {v, w}, acc -> PacketWriter.write_bits(acc, v, w) end)
    |> PacketWriter.to_binary()
  end

  # -- decoding what the server sent --------------------------------------------------

  defp action_set(data) do
    r = PacketReader.new(data)
    {:ok, spec, r} = PacketReader.read_bits(r, 3)
    {:ok, unlocked, r} = PacketReader.read_bits(r, 2)
    {:ok, result, r} = PacketReader.read_bits(r, 6)
    {:ok, count, r} = PacketReader.read_bits(r, 6)

    {slots, _} =
      Enum.map_reduce(0..(count - 1), r, fn slot, r ->
        {:ok, type, r} = PacketReader.read_bits(r, 4)
        {:ok, _location, r} = PacketReader.read_bits(r, 9)
        {:ok, _index, r} = PacketReader.read_uint32(r)
        {:ok, object, r} = PacketReader.read_uint32(r)
        {{slot, type, object}, r}
      end)

    %{spec: spec, unlocked: unlocked, result: result, abilities: for({s, 4, id} <- slots, do: {s, id})}
  end

  defp amp_list(data) do
    r = PacketReader.new(data)
    {:ok, spec, r} = PacketReader.read_bits(r, 3)
    {:ok, count, r} = PacketReader.read_bits(r, 7)

    {amps, _} =
      Enum.map_reduce(List.duplicate(0, count), r, fn _, r ->
        {:ok, amp, r} = PacketReader.read_uint16(r)
        {amp, r}
      end)

    {spec, amps}
  end

  defp ability_book(data) do
    r = PacketReader.new(data)
    {:ok, count, r} = PacketReader.read_uint32(r)

    {entries, _} =
      Enum.map_reduce(List.duplicate(0, count), r, fn _, r ->
        {:ok, base, r} = PacketReader.read_bits(r, 18)
        {:ok, tier, r} = PacketReader.read_bits(r, 4)
        {:ok, spec, r} = PacketReader.read_bits(r, 3)
        {{base, spec, tier}, r}
      end)

    entries
  end

  defp ability_points(data) do
    r = PacketReader.new(data)
    {:ok, available, r} = PacketReader.read_uint32(r)
    {:ok, total, _} = PacketReader.read_uint32(r)
    {available, total}
  end

  defp spec_changed(data) do
    r = PacketReader.new(data)
    {:ok, index, r} = PacketReader.read_bits(r, 3)
    {:ok, error, _} = PacketReader.read_bits(r, 32)
    {index, error}
  end

  defp all(packets, opcode), do: for({^opcode, data} <- packets, do: data)

  test "tiers, AMPs, sets and stance over the wire, and back after a relog", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, login} = TestClient.collect(client, 1_500)

    # What the login said: no tier held, 6 of 6 ability points, 12 AMP power, the Warrior's stance 0.
    assert {6, 6} = login |> all(:server_ability_points) |> List.last() |> ability_points()
    assert %{result: 1, unlocked: 1} = login |> all(:server_action_set) |> hd() |> action_set()
    assert [<<0>>] = all(login, :server_stance_changed)
    client = TestClient.clear(client)

    # -- save the builder: Relentless Strikes at tier index 3 (2 points), Rampage, AMPs 23 and 24
    client =
      TestClient.send_packet(
        client,
        :client_request_action_set_changes,
        changes_payload([@relentless, @rampage], 0, [{@relentless, 3}], [23, 24])
      )

    {client, set} = TestClient.expect(client, :server_action_set)
    assert %{spec: 0, result: 1, abilities: [{0, @relentless}, {1, @rampage}]} = action_set(set)
    {client, points} = TestClient.expect(client, :server_ability_points)
    assert {4, 6} = ability_points(points)
    {client, amps} = TestClient.expect(client, :server_amp_list)
    assert {0, [23, 24]} = amp_list(amps)
    {client, update} = TestClient.expect(client, :server_spell_update)
    assert <<_::binary-4>> = update

    # -- a request the rules refuse: tier index 5 needs level 25
    client =
      TestClient.send_packet(
        client,
        :client_request_action_set_changes,
        changes_payload([@relentless, @rampage], 0, [{@relentless, 5}], [])
      )

    {client, refused} = TestClient.expect(client, :server_action_set)
    assert %{spec: 0, result: 0x0E, abilities: [{0, @relentless}, {1, @rampage}]} = action_set(refused)
    # (the refusal re-sends the set's AMPs and the ability points too)
    {client, _} = TestClient.expect(client, :server_amp_list)
    {client, kept} = TestClient.expect(client, :server_ability_points)
    assert {4, 6} = ability_points(kept)

    # -- the second set (open from level 10): switch, give it Rampage only, switch back
    client = TestClient.send_packet(client, :client_set_spec, bits([{1, 3}]))
    {client, changed} = TestClient.expect(client, :server_spec_changed)
    assert {1, 0} = spec_changed(changed)
    {client, points} = TestClient.expect(client, :server_ability_points)
    # set 1 holds no tier: all 6 points are free again
    assert {6, 6} = ability_points(points)

    client = TestClient.send_packet(client, :client_request_action_set_changes, changes_payload([@rampage], 1, [], []))
    {client, _} = TestClient.expect(client, :server_action_set)
    {client, _} = TestClient.expect(client, :server_ability_points)

    client = TestClient.send_packet(client, :client_set_spec, bits([{1, 3}]))
    {client, same} = TestClient.expect(client, :server_spec_changed)
    # NoChange (2): the client keeps the set it has
    assert {1, 2} = spec_changed(same)

    client = TestClient.send_packet(client, :client_set_spec, bits([{0, 3}]))
    {client, back} = TestClient.expect(client, :server_spec_changed)
    assert {0, 0} = spec_changed(back)
    {client, _} = TestClient.expect(client, :server_ability_points)

    # -- the stance
    client = TestClient.send_packet(client, :client_set_stance, bits([{1, 8}]))
    {client, stance} = TestClient.expect(client, :server_stance_changed)
    assert <<1>> = stance

    # -- take AMP 24 back out: ClientRespecAmps Single (spec 0, type 2, value 24) costs credits
    credits_before = Inventory.money(ctx.character.id)[1]
    client = TestClient.send_packet(client, :client_respec_amps, bits([{0, 3}, {2, 3}, {24, 32}]))
    {client, _money} = TestClient.expect(client, :server_combat_reward)
    {client, _result} = TestClient.expect(client, :server_amp_respec_result)
    {client, amps} = TestClient.expect(client, :server_amp_list)
    assert {0, [23]} = amp_list(amps)
    # level 15: factor 137, times 1.1, one power
    assert credits_before - Inventory.money(ctx.character.id)[1] == trunc(137 * 1.1 * 1)

    TestClient.close(client)
    Process.sleep(500)

    # -- log in again: everything is where it was left
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, again} = TestClient.collect(client, 1_500)

    sets = again |> all(:server_action_set) |> Enum.map(&action_set/1) |> Map.new(&{&1.spec, &1})
    assert sets[0].abilities == [{0, @relentless}, {1, @rampage}]
    assert sets[1].abilities == [{0, @rampage}]
    assert sets[1].unlocked == 1
    assert sets[3].unlocked == 0

    lists = again |> all(:server_amp_list) |> Enum.map(&amp_list/1) |> Map.new()
    assert lists[0] == [23]

    book = again |> all(:server_ability_book) |> hd() |> ability_book()
    assert {@relentless, 0, 3} in book
    assert {@relentless, 1, 1} in book

    # set 0 is the active one, with its 2 points spent
    assert {4, 6} = again |> all(:server_ability_points) |> List.last() |> ability_points()
    assert [<<1>>] = all(again, :server_stance_changed)

    TestClient.close(client)
  end
end
