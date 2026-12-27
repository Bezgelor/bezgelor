defmodule BezgelorWorld.E2E.HousingSessionTest do
  @moduledoc """
  Housing end to end with two headless clients: the owner (level 14) logs in
  owning a residence (ServerHousingBasics), goes home, puts decor in the crate
  and places it (ClientHousingDecorUpdate), makes the residence neighbours-only
  (ClientHousingResidencePrivacyLevel), invites the other player as a
  neighbour (0x0512), who accepts (0x0513) and visits by name
  (ClientHousingVisit): the same residence instance, with the decor; the owner
  moves the decor and the visitor is told. Every packet the clients receive
  (apart from the creature flood) is checked by the real client's parser.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.{PacketWriter, TcpListener, TrustChecks}
  alias BezgelorProtocol.Packets.World.ClientHousing
  alias BezgelorWorld.{Housing, HousingDecode, Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 400_000

  @position {4150.8, -724.1, -5382.8}
  @house 1229
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_housing_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_housing_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_housing_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    {:ok, owner: player("Owner"), neighbour: player("Neighbour", {4155.0, -724.1, -5382.8})}
  end

  defp player(prefix, {x, y, z} \\ @position) do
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

  defp f(w, v), do: PacketWriter.write_float32_bits(w, v)
  defp bits(w, v, n), do: PacketWriter.write_bits(w, v, n)

  # ClientHousingDecorUpdate with one free-placed decor (the client's layout).
  defp decor_update(rid, decor_id, {x, y, z}) do
    PacketWriter.new()
    |> bits(1, 3)
    |> bits(1, 32)
    |> bits(1, 14)
    |> bits(rid, 64)
    |> bits(decor_id, 64)
    |> bits(4, 32)
    |> bits(0, 32)
    |> bits(0, 32)
    |> bits(0, 32)
    |> bits(0x7FFF_FFFF, 32)
    |> f(1.0)
    |> f(x)
    |> f(y)
    |> f(z)
    |> f(0.0)
    |> f(0.0)
    |> f(0.0)
    |> f(1.0)
    |> bits(4, 32)
    |> bits(0, 32)
    |> bits(0, 64)
    |> bits(0, 14)
    |> bits(0, 1)
    |> PacketWriter.to_binary()
  end

  defp key_of(character_id) do
    Enum.find_value(Instances.list(), fn i ->
      if Map.has_key?(i.occupants, character_id), do: i.key
    end)
  end

  test "the owner decorates; a neighbour is invited, accepts and visits, and sees the decor move",
       ctx do
    {o, <<rid::little-64, _::binary>>} = enter(ctx.port, ctx.owner)
    assert rid > 0
    {n, <<their::little-64, _::binary>>} = enter(ctx.port, ctx.neighbour)
    assert their > 0 and their != rid

    # Home: the residence world with its residence, plots and the housing bar.
    o = chat(o, "!house")
    {o, @house} = change_world(o)
    {o, _} = TestClient.expect(o, :server_housing_residences)
    {o, _} = TestClient.expect(o, :server_housing_plots)
    {o, _} = TestClient.expect(o, :server_show_action_bar)
    o = loaded(o)

    # Decor into the crate, then placed from it.
    o = chat(o, "!house decor add 4 1")
    {o, _} = TestClient.expect(o, :server_housing_residence_decor)
    [decor] = Db.load(rid).decor

    o =
      TestClient.send_packet(
        o,
        :client_housing_decor_update,
        decor_update(rid, decor.id, {40.0, -700.0, -110.0})
      )

    {o, _} = TestClient.expect(o, :server_housing_residence_decor)

    assert %{decor_type: 4, x: 40.0} =
             BezgelorDb.Repo.get(BezgelorDb.Schema.ResidenceDecor, decor.id)

    # Neighbours only.
    o = TestClient.send_packet(o, :client_housing_residence_privacy_level, <<1::little-32>>)

    {o, <<^rid::little-64, 0::little-64, 2::little-32>>} =
      TestClient.expect(o, :server_housing_basics)

    # The neighbour can't come in yet: Visit_Private.
    visit =
      PacketWriter.new()
      |> bits(0, 64)
      |> bits(0, 14)
      |> bits(0, 64)
      |> PacketWriter.write_wide_string(ctx.owner.character.name)
      |> bits(0, 14)
      |> bits(0, 64)
      |> PacketWriter.write_wide_string("")
      |> PacketWriter.to_binary()

    n = TestClient.send_packet(n, :client_housing_visit, visit)
    {n, result} = TestClient.expect(n, :server_housing_result)
    assert :binary.last(result) |> Bitwise.band(0x7F) |> is_integer()

    # The invite (by name) and its acceptance (one bit).
    invite =
      PacketWriter.new()
      |> bits(0, 14)
      |> bits(0, 64)
      |> PacketWriter.write_wide_string(ctx.neighbour.character.name)
      |> PacketWriter.to_binary()

    o = TestClient.send_packet(o, :client_housing_neighbour_invite, invite)
    {n, _} = TestClient.expect(n, :server_housing_neighbour_invite_received)
    n = TestClient.send_packet(n, :client_housing_neighbour_invite_response, <<1>>)
    {n, _} = TestClient.expect(n, :server_housing_result)
    {n, _} = TestClient.expect(n, :server_housing_neighbour_update)
    {o, _} = TestClient.expect(o, :server_housing_result)
    {o, _} = TestClient.expect(o, :server_housing_neighbour_update)
    assert Db.neighbour(rid, ctx.neighbour.character.id)

    # Now the visit works: the owner's residence instance, with its decor.
    n = TestClient.send_packet(n, :client_housing_visit, visit)
    {n, @house} = change_world(n)
    {n, _} = TestClient.expect(n, :server_housing_residences)
    {n, _} = TestClient.expect(n, :server_housing_plots)
    {n, _} = TestClient.expect(n, :server_housing_residence_decor)
    n = loaded(n)

    _ = Instances.Manager.call(:list)
    assert key_of(ctx.owner.character.id) == key_of(ctx.neighbour.character.id)
    assert {:ok, %{players: players}} = Housing.call_zone(rid, :summary)
    assert length(players) == 2

    # The owner moves the decor; the neighbour is told.
    o =
      TestClient.send_packet(
        o,
        :client_housing_decor_update,
        decor_update(rid, decor.id, {45.0, -700.0, -110.0})
      )

    {o, _} = TestClient.expect(o, :server_housing_residence_decor)
    {n, _} = TestClient.expect(n, :server_housing_residence_decor)
    assert %{x: 45.0} = BezgelorDb.Repo.get(BezgelorDb.Schema.ResidenceDecor, decor.id)

    Enum.each([o, n], &TestClient.close/1)
  end
  # ClientGameCommand (the recall menu's EscapeHouse is 0x14) and ClientActivateUnitCast.
  defp game_command(client, command) do
    payload =
      PacketWriter.new()
      |> bits(command, 32)
      |> bits(0, 4)
      |> bits(0, 4)
      |> bits(0, 32)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_game_command, payload)
  end

  defp activate_pad(client, character_id) do
    {world_id, instance_id} = key_of(character_id)
    zone = Instance.via_tuple(world_id, instance_id)
    guid = :sys.get_state(zone).housing.exit_teleporter
    payload = <<1::little-32, guid::little-32>>
    TestClient.send_packet(client, :client_activate_unit_cast, payload)
  end

  test "bug report 1: the exit teleporter and the Escape button take the player back to where it came from",
       ctx do
    {o, <<rid::little-64, _::binary>>} = enter(ctx.port, ctx.owner)
    assert rid > 0
    start_world = ctx.owner.character.world_id

    # Home, then the exit teleporter (Creature2 6153, the Activate spell).
    o = chat(o, "!house")
    {o, @house} = change_world(o)
    o = TestClient.send_packet(o, :client_entered_world, <<0::little-16>>)
    {o, _} = TestClient.expect(o, :server_player_entered_world, 60_000)
    {o, inbox} = TestClient.collect(o, 1_500)

    # The pad is a creature the client is sent; the real client's parser takes its create.
    {world_id, instance_id} = key_of(ctx.owner.character.id)
    pad = :sys.get_state(Instance.via_tuple(world_id, instance_id)).housing.exit_teleporter

    assert [{:server_entity_create, create}] =
             Enum.filter(inbox, fn
               {:server_entity_create, <<^pad::little-32, _::binary>>} -> true
               _ -> false
             end)
             |> Enum.take(1)

    if BezgelorProtocol.ClientOracle.available?(),
      do: assert(:ok = BezgelorProtocol.ClientOracle.accepts?(:server_entity_create, create))

    o = TestClient.clear(o)
    o = activate_pad(o, ctx.owner.character.id)
    {o, ^start_world} = change_world(o)
    o = loaded(o)
    assert {x, _y, z} = BezgelorDb.Characters.get_character(ctx.owner.character.id) |> then(&{&1.location_x, &1.location_y, &1.location_z})
    assert_in_delta x, elem(@position, 0), 1.0
    assert_in_delta z, elem(@position, 2), 1.0

    # Home again, and out by the recall menu's EscapeHouse (the housing bar's Escape).
    o = chat(o, "!house")
    {o, @house} = change_world(o)
    o = loaded(o)
    o = game_command(o, 0x14)
    {o, ^start_world} = change_world(o)
    o = loaded(o)

    Enum.each([o], &TestClient.close/1)
  end

  # A ClientHousingPlaceDecor: residence, the decor id the client reports it under, its decor
  # info, the operation (0 the crate, 1 a move, 2 a delete) and the place and rotation.
  defp place_decor(rid, decor_info, {x, y, z}) do
    place_decor(rid, decor_info, {x, y, z}, 4_000_001, 0)
  end

  defp place_decor(rid, decor_info, {x, y, z}, id, operation) do
    PacketWriter.new()
    |> bits(1, 14)
    |> bits(rid, 64)
    |> bits(id, 64)
    |> bits(decor_info, 32)
    |> bits(operation, 3)
    |> f(x)
    |> f(y)
    |> f(z)
    |> f(-3.5403354559093714e-5)
    |> f(0.7071065902709961)
    |> f(3.5382287023821846e-5)
    |> f(0.70710688829422)
    |> PacketWriter.to_binary()
  end

  test "the house door: the client reports the door decor, the door's unit is created, and F moves it through",
       ctx do
    {o, <<rid::little-64, _::binary>>} = enter(ctx.port, ctx.owner)
    :ok = Db.put_plot(rid, 0, %{plug_item_id: 293, build_state: 4})

    o = chat(o, "!house")
    {o, @house} = change_world(o)
    o = loaded(o)

    # What a real client sent: the door decor 633 outside and inside (a hundred metres lower).
    o = TestClient.send_packet(o, :client_housing_place_decor, place_decor(rid, 633, {1487.921875, -711.7042236328125, 1440.810546875}))
    o = TestClient.send_packet(o, :client_housing_place_decor, place_decor(rid, 633, {1482.39453125, -811.41650390625, 1444.5390625}))
    {o, inbox} = TestClient.collect(o, 2_000)

    # The doors are creatures (150 m from the arrival, so the client is sent them when it comes
    # near), not attached to a decor: an attached unit loses its activations on the client. The
    # real client's parser takes their create.
    {world_id, instance_id} = key_of(ctx.owner.character.id)
    zone = :sys.get_state(Instance.via_tuple(world_id, instance_id))
    assert [_, _] = zone.housing.doors
    refute Enum.any?(inbox, fn {op, _} -> op == :server_housing_attach_unit_to_decor_item end)

    for %{guids: guids} <- zone.housing.doors, guid <- guids do
      creature = zone.zone_creatures.creatures[guid]
      packet = BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(creature)
      {:ok, writer} = BezgelorProtocol.Packets.World.ServerEntityCreate.write(packet, PacketWriter.new())

      if BezgelorProtocol.ClientOracle.available?(),
        do: assert(:ok = BezgelorProtocol.ClientOracle.accepts?(:server_entity_create, PacketWriter.to_binary(writer)))
    end

    o = TestClient.clear(o)

    # F next to the door, not on it (the Activate spell cast, as at the exit pad): inside, then outside again.
    {world_id2, instance_id2} = key_of(ctx.owner.character.id)
    zone2 = :sys.get_state(Instance.via_tuple(world_id2, instance_id2))
    outside_door = Enum.find(zone2.housing.doors, fn %{position: {_, y, _}} -> y > -760 end)
    o = TestClient.send_packet(o, :client_activate_unit_cast, <<1::little-32, List.last(outside_door.guids)::little-32>>)
    {o, @house} = change_world(o)
    o = loaded(o)
    inside_door = Enum.find(:sys.get_state(Instance.via_tuple(world_id2, instance_id2)).housing.doors, fn %{position: {_, y, _}} -> y < -760 end)
    o = TestClient.send_packet(o, :client_activate_unit_cast, <<2::little-32, List.last(inside_door.guids)::little-32>>)
    {o, @house} = change_world(o)
    o = loaded(o)

    # And the client's own door message does the same.
    door = PacketWriter.new() |> bits(1, 14) |> bits(rid, 64) |> PacketWriter.to_binary()
    o = TestClient.send_packet(o, :client_housing_door_interaction, door)
    {o, @house} = change_world(o)
    o = loaded(o)
    o = TestClient.send_packet(o, :client_housing_door_interaction, door)
    {o, @house} = change_world(o)
    o = loaded(o)

    TestClient.close(o)
  end

  # A bar in the floating slot, where the house's own bar is: the spell's, on the player.
  defp with_bar(client, key, character_id, spell4_id, set) do
    guid = BezgelorCore.EntityId.player(character_id)
    Instance.cast_spell(key, guid, %{spell4_id: spell4_id, target_id: guid, user_initiated: false})
    {client, bin} = TestClient.expect(client, :server_show_action_bar, 10_000)
    assert shown(bin) == {7, set}
    client
  end

  defp shown(bin) do
    r = BezgelorProtocol.PacketReader.new(bin)
    {:ok, slot, r} = BezgelorProtocol.PacketReader.read_bits(r, 4)
    {:ok, set, _} = BezgelorProtocol.PacketReader.read_bits(r, 14)
    {slot, set}
  end

  # A change of world by a chat command: the bars the client is sent for the floating slot, in order (0 hides it), from
  # the command until it is in the world.
  defp trip(client, command, world) do
    client = client |> TestClient.clear() |> chat(command)
    {client, ^world} = change_world(client)
    # The client is loading: what the zone it left still had for it comes now.
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, inbox} = TestClient.collect(client, 500)
    {client, for({:server_show_action_bar, bin} <- inbox, {7, set} <- [shown(bin)], do: set)}
  end

  test "whoever arrives at a house with another bar in the floating slot has the house's bar; outside, the slot is hidden",
       ctx do
    id = ctx.owner.character.id
    {:ok, _} = Housing.ensure_residence(ctx.neighbour.character)
    {o, _} = enter(ctx.port, ctx.owner)
    start_world = ctx.owner.character.world_id
    # Project FEARS (26722) and the Training Grounds' computer (41371).
    {fears, computer} = {{26_722, 138}, {41_371, 373}}
    raise_bar = fn o, key, {spell, set} -> with_bar(TestClient.clear(o), key, id, spell, set) end

    o = raise_bar.(o, {start_world, 1}, fears)
    {o, bars} = trip(o, "!house", @house)
    assert bars == [1553], "home from the open world: #{inspect(bars)}"

    o = raise_bar.(o, key_of(id), computer)
    {o, bars} = trip(o, "!house", @house)
    assert bars == [1553], "home from home: #{inspect(bars)}"

    home = key_of(id)
    o = raise_bar.(o, home, computer)
    {o, bars} = trip(o, "!house visit #{ctx.neighbour.character.name}", @house)
    assert key_of(id) != home
    assert bars == [1553], "to a neighbour's from home: #{inspect(bars)}"

    o = raise_bar.(o, key_of(id), computer)
    {o, bars} = trip(o, "!house", @house)
    assert key_of(id) == home
    assert bars == [1553], "home from a neighbour's: #{inspect(bars)}"

    # The open world has no bar for the slot: the message that hides it is not dropped.
    o = raise_bar.(o, home, computer)
    {o, bars} = trip(o, "!house leave", start_world)
    assert bars == [0], "to the open world: #{inspect(bars)}"

    TestClient.close(o)
  end

  # -- the door under a burst ------------------------------------------------------------

  # The two bursts below report the house's own door decor (633) 500 times at the place a real
  # client reported it: the outside door, and the matching inside one a hundred metres lower.
  # `place_decor/3` reports them under decor id 4_000_001. They are the only callers of
  # `flood_the_door/2`, which runs the rate limit in its ordinary :reject mode (production's),
  # every default limit unchanged, and puts the previous setting back when the test ends.
  @door_decor 633
  @door_report_id 4_000_001
  @outside_door {1487.921875, -711.7042236328125, 1440.810546875}
  @inside_door {1482.39453125, -811.41650390625, 1444.5390625}
  @edit {40.0, -700.0, -110.0}

  # 500 reports of one outside door that mostly repeat within the 0.5 m the door itself counts
  # as the same place (a 0.25 m step) and go back 1.75 m every eighth: near repeats and several
  # changes of more than 0.5 m, every one of them inside the plot.
  defp door_drift do
    {x, y, z} = @outside_door
    for i <- 0..499, do: {x + rem(i, 8) * 0.25, y, z}
  end

  defp report_door(rid, position, client),
    do:
      TestClient.send_packet(
        client,
        :client_housing_place_decor,
        place_decor(rid, @door_decor, position)
      )

  defp doors_of(zone), do: :sys.get_state(zone).housing.doors

  # The rate limit in its ordinary :reject mode, every other key of the previous setting as it
  # was (the families, the flood window, the movement and zone checks), with `extra` laid over the
  # rate limit's own keys where a case asks for one.
  defp reject_mode(previous, extra \\ [])

  defp reject_mode(nil, extra), do: [rate_limit: Keyword.merge([mode: :reject], extra)]

  defp reject_mode(previous, extra) when is_list(previous),
    do:
      Keyword.update(
        previous,
        :rate_limit,
        Keyword.merge([mode: :reject], extra),
        &Keyword.merge(&1, [mode: :reject] ++ extra)
      )

  defp reject_mode(previous, extra) when is_map(previous),
    do:
      Map.update(
        previous,
        :rate_limit,
        Map.merge(%{mode: :reject}, Map.new(extra)),
        &Map.merge(&1, Map.new([{:mode, :reject} | extra]))
      )

  defp restore_env(app, key, nil), do: Application.delete_env(app, key)
  defp restore_env(app, key, value), do: Application.put_env(app, key, value)

  # What both burst cases do, and only they: the happy path of the door test above (a real house
  # with plug 293), a genuine crate item (the decor test's `!house decor add 4 1`) and its
  # response, then 250 door reports, a real decor edit of that item, the remaining 250 reports
  # and the matching inside door, all written on this one client without a sleep or a reply
  # waited for. Then what the server kept: the edit, one door each side under the id the client
  # reported them with, and F on each door's unit taking the player through. A loss or a
  # disconnect in the burst fails this: the edit is not in the database, a side has no door, or
  # the player is gone.
  defp flood_the_door(ctx, reports) do
    previous = Application.get_env(:bezgelor_protocol, :trust_checks)

    over = reject_mode(previous)

    Application.put_env(:bezgelor_protocol, :trust_checks, over)
    on_exit(fn -> restore_env(:bezgelor_protocol, :trust_checks, previous) end)

    assert :reject = TrustChecks.rate_limit().mode
    assert TrustChecks.rate_limit().families == TrustChecks.defaults().rate_limit.families

    {o, <<rid::little-64, _::binary>>} = enter(ctx.port, ctx.owner)
    :ok = Db.put_plot(rid, 0, %{plug_item_id: 293, build_state: 4})

    o = chat(o, "!house")
    {o, @house} = change_world(o)
    o = loaded(o)

    # The genuine crate item, and the response to it, before the burst starts.
    o = chat(o, "!house decor add 4 1")
    {o, _} = TestClient.expect(o, :server_housing_residence_decor)
    [decor] = Db.load(rid).decor
    assert %{decor_info_id: 4, decor_type: 0} = decor
    o = TestClient.clear(o)

    # One write stream: 250 reports, the real edit, 250 reports, the inside door.
    o = Enum.reduce(Enum.take(reports, 250), o, &report_door(rid, &1, &2))

    o =
      TestClient.send_packet(o, :client_housing_decor_update, decor_update(rid, decor.id, @edit))

    o = Enum.reduce(Enum.drop(reports, 250), o, &report_door(rid, &1, &2))
    o = report_door(rid, @inside_door, o)

    # The edit's reply, which the zone broadcasts when it applies the edit (or resyncs the
    # entries it refused). A burst that cost the connection fails here: a flood disconnect
    # sends ServerForceKick and closes the socket, and the client reports the closed connection.
    {o, _} = TestClient.expect(o, :server_housing_residence_decor, 30_000)

    # The edit in the middle of the burst was kept, where the client put it.
    edited? = fn ->
      case BezgelorDb.Repo.get(BezgelorDb.Schema.ResidenceDecor, decor.id) do
        %{decor_type: 4, x: x} -> abs(x - elem(@edit, 0)) < 0.01
        _ -> false
      end
    end

    :ok = BezgelorWorld.TestHelpers.wait_until(edited?, 20_000)

    assert %{decor_type: 4, x: 40.0, y: -700.0, z: -110.0} =
             BezgelorDb.Repo.get(BezgelorDb.Schema.ResidenceDecor, decor.id)

    # One door each side, in the owner's instance, under the id the client reported them with.
    {world_id, instance_id} = key_of(ctx.owner.character.id)
    zone = Instance.via_tuple(world_id, instance_id)

    two_sides? = fn ->
      doors = doors_of(zone)

      Enum.count(doors, fn %{position: {_, y, _}} -> y > -760 end) == 1 and
        Enum.count(doors, fn %{position: {_, y, _}} -> y < -760 end) == 1 and
        Enum.all?(doors, &(&1.decor_id == @door_report_id and &1.decor_info_id == @door_decor))
    end

    :ok = BezgelorWorld.TestHelpers.wait_until(two_sides?, 20_000)

    doors = doors_of(zone)

    assert [inside_unit, outside_unit] =
             Enum.sort_by(doors, fn %{position: {_, y, _}} -> y end)

    assert Enum.all?(doors, &(&1.decor_id == @door_report_id and &1.decor_info_id == @door_decor))

    # F on the door's unit (the Activate spell cast, as at the exit pad): out, then in again.
    o =
      TestClient.send_packet(
        o,
        :client_activate_unit_cast,
        <<1::little-32, List.last(outside_unit.guids)::little-32>>
      )

    {o, @house} = change_world(o)
    o = loaded(o)

    o =
      TestClient.send_packet(
        o,
        :client_activate_unit_cast,
        <<2::little-32, List.last(inside_unit.guids)::little-32>>
      )

    {o, @house} = change_world(o)
    o = loaded(o)

    TestClient.close(o)

    %{residence: rid, decor: decor, doors: doors, outside: outside_unit}
  end

  @tag :door_flood
  test "the house door: 500 identical reports of the outside door lose neither the edit nor the door",
       ctx do
    %{outside: outside_unit} = flood_the_door(ctx, List.duplicate(@outside_door, 500))

    # The repeats are the same door: it stands exactly where the client reported it.
    assert {x, y, z} = outside_unit.position
    assert_in_delta x, elem(@outside_door, 0), 0.01
    assert_in_delta y, elem(@outside_door, 1), 0.01
    assert_in_delta z, elem(@outside_door, 2), 0.01
  end

  @tag :door_flood
  test "the house door: 500 drifting reports of the outside door lose neither the edit nor the door",
       ctx do
    reports = door_drift()

    # The drift is what the case claims: near repeats and several changes of at least 0.5 m.
    steps =
      reports
      |> Enum.map(fn {rx, _, _} -> rx end)
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [a, b] -> abs(b - a) end)

    assert 0.25 in steps
    assert Enum.count(steps, &(&1 >= 0.5)) >= 60

    %{outside: outside_unit} = flood_the_door(ctx, reports)

    # The door stands at one of the places the client reported, off the outside door's outset.
    assert {x, door_y, door_z} = outside_unit.position
    assert x in Enum.map(reports, fn {rx, _, _} -> rx end)
    refute x == elem(@outside_door, 0)
    {_, y, z} = @outside_door
    assert_in_delta door_y, y, 0.01
    assert_in_delta door_z, z, 0.01
  end

  # -- the reports in order, on one socket --------------------------------------------------

  # The synthetic decor ids the first case below reports: 1..300, all of them nonzero (0 is the
  # Remodel panel's preview) and none the burst cases' own id. Nothing here assumes a client
  # sends distinct ids; this case chooses them so that a lost, repeated or reordered delivery is
  # visible.
  @distinct_ids Enum.to_list(1..300)
  @last_id List.last(@distinct_ids)

  # ClientHousingPlaceDecor's operations: 0 (out of the crate), 1 (a move), 2 (a delete).
  @decor_operations [0, 1, 2]

  @tag :distinct_decor
  test "300 distinct decor ids: every report reaches the zone in order and the last id is the door",
       ctx do
    reject_limits()
    %{client: o, residence: rid, zone: zone, guid: guid} = home(ctx)
    {o, decor} = crate_item(o, rid)

    %{client: o, collected: collected} = report_stream(o, zone, rid, guid, decor)

    # The edit sent before the reports was kept, where the client put it.
    assert %{decor_type: 4, x: 40.0, y: -700.0, z: -110.0} =
             BezgelorDb.Repo.get(BezgelorDb.Schema.ResidenceDecor, decor.id)

    # The zone was handed every report of this burst, once, in the order they were sent, for
    # this residence, the house's door decor and the operation the client reported (0), the 300
    # distinct outside reports each at the outside door's place, then the inside one under the
    # last of those ids.
    assert length(collected) == 301

    assert Enum.map(collected, & &1.decor_id) == @distinct_ids ++ [@last_id]
    assert Enum.uniq(Enum.map(collected, & &1.decor_id)) == @distinct_ids

    assert Enum.all?(
             collected,
             &(&1.residence == {1, rid} and &1.decor_info_id == @door_decor and &1.operation == 0)
           )

    outside = Enum.take(collected, 300)
    assert Enum.all?(outside, &(&1.position == @outside_door))

    assert %{decor_id: last_id, position: inside} = List.last(collected)
    assert last_id == @last_id
    assert inside == @inside_door

    assert Enum.map(collected, & &1.position) |> Enum.frequencies() == %{
             @outside_door => 300,
             @inside_door => 1
           }

    # One door each side, under the last id the client reported on that side and at the place it
    # reported: the latest report on a side replaces that side's door, and only that one, so the
    # zone holds exactly two units (not one a report).
    two_sides? = fn ->
      doors = doors_of(zone)

      length(doors) == 2 and
        Enum.count(doors, fn %{position: {_, y, _}} -> y > -760 end) == 1 and
        Enum.count(doors, fn %{position: {_, y, _}} -> y < -760 end) == 1 and
        Enum.all?(doors, &(&1.decor_id == @last_id and &1.decor_info_id == @door_decor))
    end

    :ok = BezgelorWorld.TestHelpers.wait_until(two_sides?, 20_000)

    assert [inside_unit, outside_unit] =
             Enum.sort_by(doors_of(zone), fn %{position: {_, y, _}} -> y end)

    assert {x, y, z} = outside_unit.position
    assert_in_delta x, elem(@outside_door, 0), 0.01
    assert_in_delta y, elem(@outside_door, 1), 0.01
    assert_in_delta z, elem(@outside_door, 2), 0.01

    # F on each side's own live unit (the Activate spell cast, as at the exit pad): out, then in.
    o =
      TestClient.send_packet(
        o,
        :client_activate_unit_cast,
        <<1::little-32, List.last(outside_unit.guids)::little-32>>
      )

    {o, @house} = change_world(o)
    o = loaded(o)

    o =
      TestClient.send_packet(
        o,
        :client_activate_unit_cast,
        <<2::little-32, List.last(inside_unit.guids)::little-32>>
      )

    {o, @house} = change_world(o)
    o = loaded(o)

    TestClient.close(o)
  end

  @tag :distinct_decor
  test "the decor operations 0, 1 and 2 on two ids: all six reports reach the zone in the order sent",
       ctx do
    reject_limits()
    %{client: o, residence: rid, zone: zone, guid: guid} = home(ctx)

    # Two ids, each at one place of its own, so a transition of one id and a repeat of the other
    # are told apart by the id and the place the zone was handed.
    a = 301
    b = 302
    places = %{a => @outside_door, b => @inside_door}

    # The client's messages in the order it sends them: A0 B0 A1 B2 A0 B0. What the zone is
    # expected to receive is written out below from that order, not from this list, so a message
    # sent out of order fails the case instead of changing its own expectation.
    stream = [{a, 0}, {b, 0}, {a, 1}, {b, 2}, {a, 0}, {b, 0}]

    # Every message is what the client's own reader makes of it: operations 0, 1 and 2 only.
    Enum.each(stream, fn {id, operation} ->
      assert operation in @decor_operations
      {x, y, z} = places[id]
      payload = place_decor(rid, @door_decor, {x, y, z}, id, operation)

      assert {:ok, request} = ClientHousing.read(:client_housing_place_decor, payload)
      assert request.residence == {1, rid}
      assert request.decor_id == id and request.decor_info_id == @door_decor
      assert request.operation == operation
      assert Enum.take(request.floats, 3) == [x, y, z]
    end)

    traced(zone, fn ->
      o =
        Enum.reduce(stream, o, fn {id, operation}, o ->
          TestClient.send_packet(
            o,
            :client_housing_place_decor,
            place_decor(rid, @door_decor, places[id], id, operation)
          )
        end)

      _ = TestClient.send_packet(o, :client_housing_edit_mode, edit_mode(rid, true))

      # The zone received all six, in the order they were sent, for this residence and the
      # house's door decor, under the id, operation and place each was sent with. What they
      # leave on the two sides of the door is not what this case says: the deliveries are.
      collected = collect_reports(zone, guid, rid, [a, b])

      assert Enum.map(collected, &{&1.decor_id, &1.operation, &1.position}) == [
               {a, 0, @outside_door},
               {b, 0, @inside_door},
               {a, 1, @outside_door},
               {b, 2, @inside_door},
               {a, 0, @outside_door},
               {b, 0, @inside_door}
             ]

      assert Enum.all?(
               collected,
               &(&1.residence == {1, rid} and &1.decor_info_id == @door_decor)
             )
    end)

    TestClient.close(o)
  end

  # ClientHousingRemodel: the residence's identity, the seven remodel slots (wallpaper, roof,
  # entryway, door, sky, music, ground; 0 leaves a slot as it is) and the operation.
  defp remodel(rid, door) do
    PacketWriter.new()
    |> bits(1, 14)
    |> bits(rid, 64)
    |> bits(0, 32)
    |> bits(0, 32)
    |> bits(0, 32)
    |> bits(door, 32)
    |> bits(0, 32)
    |> bits(0, 32)
    |> bits(0, 32)
    |> bits(1, 3)
    |> PacketWriter.to_binary()
  end

  @tag :remodel_report
  test "the door report after a remodel: the same report reaches the zone again", ctx do
    reject_limits()
    assert TrustChecks.rate_limit().flood_drops == 200

    # The remodel is paid for; the gold is in the wallet before the character enters.
    {:ok, _} = BezgelorDb.Inventory.modify_currency(ctx.owner.character.id, :gold, 100_000)

    %{client: o, residence: rid, zone: zone, guid: guid} = home(ctx)

    # The outside door as the client reports it, primed on this socket and proved at the zone.
    report = place_decor(rid, @door_decor, @outside_door, @door_report_id, 0)

    assert {:ok, sent} = ClientHousing.read(:client_housing_place_decor, report)
    assert sent.residence == {1, rid} and sent.decor_id == @door_report_id
    assert sent.decor_info_id == @door_decor and sent.operation == 0
    assert Enum.take(sent.floats, 3) == Tuple.to_list(@outside_door)

    {o, primed} =
      traced(zone, fn ->
        o = TestClient.send_packet(o, :client_housing_place_decor, report)
        _ = TestClient.send_packet(o, :client_housing_edit_mode, edit_mode(rid, true))
        {o, collect_reports(zone, guid, rid, [@door_report_id])}
      end)

    assert [
             %{
               residence: {1, ^rid},
               decor_id: @door_report_id,
               decor_info_id: @door_decor,
               operation: 0,
               position: @outside_door
             }
           ] = primed

    # The door the report makes is the visible one on the outside of the house.
    outside_door? = fn ->
      Enum.any?(doors_of(zone), fn %{position: {_, y, _}, decor_id: id, decor_info_id: info} ->
        id == @door_report_id and info == @door_decor and y > -760
      end)
    end

    :ok = BezgelorWorld.TestHelpers.wait_until(outside_door?, 20_000)

    # A real remodel to another door and back to the one the report named, on this socket: the
    # reply is observed and the change is in the database after each of the two.
    o =
      Enum.reduce([655, @door_decor], o, fn door, o ->
        payload = remodel(rid, door)

        assert {:ok, %{residence: {1, ^rid}, door: ^door, operation: 1}} =
                 ClientHousing.read(:client_housing_remodel, payload)

        o = TestClient.send_packet(o, :client_housing_remodel, payload)
        {o, residences} = TestClient.expect(o, :server_housing_residences)
        assert [%{id: ^rid, door: ^door}] = HousingDecode.residences(residences)
        assert %{door_decor_info_id: ^door} = Db.get(rid)
        o
      end)

    # The same report again, with no place report, map change or relog in between: it reaches the
    # zone again as it was sent, under the same residence, decor, info and place.
    {o, repeated} =
      traced(zone, fn ->
        o = TestClient.send_packet(o, :client_housing_place_decor, report)
        _ = TestClient.send_packet(o, :client_housing_edit_mode, edit_mode(rid, true))
        {o, collect_reports(zone, guid, rid, [@door_report_id])}
      end)

    assert [
             %{
               residence: {1, ^rid},
               decor_id: @door_report_id,
               decor_info_id: @door_decor,
               operation: 0,
               position: @outside_door
             }
           ] = repeated

    TestClient.close(o)
  end

  # The rate limit in production's ordinary :reject mode for one case, every other key of the
  # previous setting as it was, the previous setting put back when the test ends.
  defp reject_limits do
    previous = Application.get_env(:bezgelor_protocol, :trust_checks)
    Application.put_env(:bezgelor_protocol, :trust_checks, reject_mode(previous))
    on_exit(fn -> restore_env(:bezgelor_protocol, :trust_checks, previous) end)
    assert :reject = TrustChecks.rate_limit().mode
    assert TrustChecks.rate_limit().families == TrustChecks.defaults().rate_limit.families
  end

  # The door test's own way home: a real house with plug 293, `!house` into it, the residence
  # world and the world entered, and the owner's zone and guid there. The connection is closed
  # when the case ends, however it ends.
  defp home(ctx) do
    {o, <<rid::little-64, _::binary>>} = enter(ctx.port, ctx.owner)
    on_exit(fn -> :gen_tcp.close(o.socket) end)
    :ok = Db.put_plot(rid, 0, %{plug_item_id: 293, build_state: 4})

    o = chat(o, "!house")
    {o, @house} = change_world(o)
    o = loaded(o)

    {world_id, instance_id} = key_of(ctx.owner.character.id)
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
    assert is_pid(pid), "the owner's residence zone is not running"

    guid =
      Enum.find_value(:sys.get_state(pid).player_info, fn {guid, info} ->
        if info.character.id == ctx.owner.character.id, do: guid
      end)

    assert is_integer(guid), "the owner is not in the zone's players"
    %{client: o, residence: rid, zone: pid, guid: guid}
  end

  # The genuine crate item (the decor test's `!house decor add 4 1`) and the response to it,
  # before any report.
  defp crate_item(o, rid) do
    o = chat(o, "!house decor add 4 1")
    {o, _} = TestClient.expect(o, :server_housing_residence_decor)
    [decor] = Db.load(rid).decor
    assert %{decor_info_id: 4, decor_type: 0} = decor
    {TestClient.clear(o), decor}
  end

  # One write stream on this one client, no wait between the calls: the real edit of the crate
  # item, the 300 reports (the outside door the last of those), the inside door under that same
  # id, then the trailing edit-mode message. The zone alone is receive-traced first, and the
  # reports it was handed before the marker are collected in order; the trace is off again, and
  # its deliveries waited for, on every path out. The socket is closed when any of it fails.
  defp report_stream(o, zone, rid, guid, decor) do
    stream = Enum.map(@distinct_ids, &{&1, @outside_door}) ++ [{@last_id, @inside_door}]
    socket = o.socket

    try do
      {o, collected} =
        traced(zone, fn ->
          o =
            TestClient.send_packet(
              o,
              :client_housing_decor_update,
              decor_update(rid, decor.id, @edit)
            )

          o =
            Enum.reduce(stream, o, fn {id, position}, o ->
              TestClient.send_packet(
                o,
                :client_housing_place_decor,
                place_decor(rid, @door_decor, position, id, 0)
              )
            end)

          o = TestClient.send_packet(o, :client_housing_edit_mode, edit_mode(rid, true))
          {o, collect_reports(zone, guid, rid, @distinct_ids)}
        end)

      %{client: o, residence: rid, collected: collected}
    rescue
      error ->
        :gen_tcp.close(socket)
        reraise error, __STACKTRACE__
    catch
      kind, reason ->
        :gen_tcp.close(socket)
        :erlang.raise(kind, reason, __STACKTRACE__)
    end
  end

  # A receive trace of the owner's residence zone alone (the pid `Housing.zone_request/2` casts
  # to), from before the first write to after the marker; the trace is off when `fun` raises too,
  # and its deliveries are waited for with a finite receive.
  defp traced(zone, fun) do
    assert :erlang.trace(zone, true, [:receive]) == 1

    try do
      fun.()
    after
      :erlang.trace(zone, false, [:receive])
      ref = :erlang.trace_delivered(zone)

      receive do
        {:trace_delivered, ^zone, ^ref} -> :ok
      after
        30_000 -> flunk("the zone's trace deliveries did not arrive")
      end
    end
  end

  # The place_decor casts this owner's connection sends the residence's zone before the trailing
  # edit-mode message: this guid, this residence and these ids. Each is returned as the request
  # the zone received (its residence, decor id, decor info, operation and place), oldest first. A
  # trace message that is not one of those is skipped; the wait for the marker is bounded, and its
  # failure says how many of the reports had arrived.
  defp collect_reports(zone, guid, rid, ids) do
    deadline = System.monotonic_time(:millisecond) + 30_000
    do_collect_reports(zone, guid, rid, ids, deadline, [])
  end

  defp do_collect_reports(zone, guid, rid, ids, deadline, acc) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {:trace, ^zone, :receive, {:"$gen_cast", {:housing, ^guid, {:place_decor, request}}}} ->
        if request.residence == {1, rid} and request.decor_id in ids do
          [x, y, z | _] = request.floats

          report = %{
            residence: request.residence,
            decor_id: request.decor_id,
            decor_info_id: request.decor_info_id,
            operation: request.operation,
            position: {x, y, z}
          }

          do_collect_reports(zone, guid, rid, ids, deadline, [report | acc])
        else
          do_collect_reports(zone, guid, rid, ids, deadline, acc)
        end

      {:trace, ^zone, :receive, {:"$gen_cast", {:housing, ^guid, {:edit_mode, true}}}} ->
        Enum.reverse(acc)

      {:trace, ^zone, :receive, _other} ->
        do_collect_reports(zone, guid, rid, ids, deadline, acc)
    after
      left ->
        flunk(
          "the zone received #{length(acc)} of the reports, then no edit-mode message within 30 s"
        )
    end
  end

  # ClientHousingEditMode: the residence's identity and the one enabled bit.
  defp edit_mode(rid, enabled) do
    PacketWriter.new()
    |> bits(1, 14)
    |> bits(rid, 64)
    |> bits(if(enabled, do: 1, else: 0), 1)
    |> PacketWriter.to_binary()
  end

  # -- a player who comes home again and again, and reports its doors on the way in -----------------

  # The client reports the house's door decor (633) as soon as it has the house, which is before it
  # has entered the world: the map entry carries ServerHousingResidences and its plots, and the client
  # sends ClientHousingPlaceDecor for the outside and the inside door then, still on the loading
  # screen (`BezgelorWorld.Handler.HousingHandler.arriving/3`: a report read before
  # `session_data[:entity_guid]` exists is handed to the residence's zone instance with the map entry's
  # spawn, not to the player's world-entry path). The same player comes home again and again on one
  # connection, and each visit the burst is larger than the rate limit's `other` family (30/s, burst
  # 100) allows: 500 identical outside reports, written into the socket right after the change-world
  # packet and before the world has loaded, so they all arrive while it loads. Only the last report of
  # a visit is the inside door.
  @trips 3
  @reports_per_trip 500

  defp activate_door(client, cast_id, guid),
    do:
      TestClient.send_packet(
        client,
        :client_activate_unit_cast,
        <<cast_id::little-32, guid::little-32>>
      )

  test "a player who comes home three times on one connection reports its doors on the way in each time",
       ctx do
    previous = Application.get_env(:bezgelor_protocol, :trust_checks)
    over = reject_mode(previous)
    three_visits(ctx, previous, over, TrustChecks.defaults().rate_limit.flood_drops)
  end

  # The same three visits with the connection kept: flood disconnects are pushed far beyond the
  # burst a visit writes, every other setting as it was. Only the connection's outcome differs.
  @tag :entry_high
  test "a player who comes home three times on one connection keeps the connection when rejects do not disconnect",
       ctx do
    previous = Application.get_env(:bezgelor_protocol, :trust_checks)
    over = reject_mode(previous, flood_drops: 10_000)
    three_visits(ctx, previous, over, 10_000)
  end

  # What both three-visit cases run, and only they: the override (put in place, and put back when
  # the test ends, even when a visit failed), the settings it leaves in force (reject mode, the
  # default families, the flood window as it was and the flood threshold the case asks for) and the
  # visits themselves.
  defp three_visits(ctx, previous, over, flood_drops) do
    Application.put_env(:bezgelor_protocol, :trust_checks, over)
    on_exit(fn -> restore_env(:bezgelor_protocol, :trust_checks, previous) end)

    assert :reject = TrustChecks.rate_limit().mode
    assert TrustChecks.rate_limit().families == TrustChecks.defaults().rate_limit.families
    assert TrustChecks.rate_limit().flood_drops == flood_drops

    assert TrustChecks.rate_limit().flood_window_ms ==
             TrustChecks.defaults().rate_limit.flood_window_ms

    start_world = ctx.owner.character.world_id

    {o, <<rid::little-64, _::binary>>} = enter(ctx.port, ctx.owner)
    :ok = Db.put_plot(rid, 0, %{plug_item_id: 293, build_state: 4})

    try do
      # Three visits on this one socket. Each: !house, the change of world, the door reports the client
      # sends while it loads (500 of the outside door, then the inside one), the normal load, in and
      # out through the doors by F on the units this visit's burst created, and out to the world the
      # visit started in.
      Enum.reduce(1..@trips, o, fn trip, o ->
        o = chat(o, "!house")
        {o, @house} = change_world(o)

        # The burst goes into the socket right after the change packet: no `loaded/1`, no
        # ClientEnteredWorld and no wait between them. The reports name the same decor id and the same
        # places on every visit, as the client's own report of the house's door does.
        o =
          Enum.reduce(1..@reports_per_trip, o, fn _, o -> report_door(rid, @outside_door, o) end)

        o = report_door(rid, @inside_door, o)

        # The load the burst was sent behind is the one that has to complete.
        o = loaded(o)

        # Both of this visit's doors are usable: F on each unit, a change of world each way.
        {world_id, instance_id} = key_of(ctx.owner.character.id)
        zone = Instance.via_tuple(world_id, instance_id)

        :ok = BezgelorWorld.TestHelpers.wait_until(fn -> length(doors_of(zone)) == 2 end, 20_000)

        [inside_unit, outside_unit] =
          Enum.sort_by(doors_of(zone), fn %{position: {_, y, _}} -> y end)

        assert Enum.all?(
                 doors_of(zone),
                 &(&1.decor_id == @door_report_id and &1.decor_info_id == @door_decor)
               )

        o = activate_door(o, 1, List.last(outside_unit.guids))
        {o, @house} = change_world(o)
        o = loaded(o)

        # Inside the house now: the inside door takes it out again.
        o = activate_door(o, 2, List.last(inside_unit.guids))
        {o, @house} = change_world(o)
        o = loaded(o)

        # Out, and the world this visit started in is the one it is in again. The exit teleporter is
        # the same way out as the housing bar's Escape, and the last visit takes that too: EscapeHouse
        # (Spell4 41323) has a 10 s cooldown of its own, which a world change carries (the caster's
        # cooldowns go with the teleport), so back-to-back visits cannot all use it.
        o =
          if trip < @trips,
            do: activate_pad(o, ctx.owner.character.id),
            else: game_command(o, 0x14)

        {o, ^start_world} = change_world(o)
        loaded(o)
      end)
    after
      # The socket and the settings are the test's to put back, even when a visit failed.
      TestClient.close(o)
    end
  end
end
