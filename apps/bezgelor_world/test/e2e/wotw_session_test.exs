defmodule BezgelorWorld.E2E.WotwSessionTest do
  @moduledoc """
  A headless client runs the start of War of the Wilds over the wire, every packet it receives (apart from the creature flood) checked by the real client's parser:

    * enters with `!instance enter 1393` (an Exile group: the adventure's event 158 and the intro "The Short Straw", 170, with Professor Darven in the cave);
    * the GM skips the intro (`!script signal skip_intro`): the war begins, 13 control points, the Moodies' guards, five Dominion champions, the HUD's LuaEvents arrive;
    * the group walks to the spider at Icefury Canyon (the first of the three shrine bosses on the route), pulls it (its script wakes, the spell pipeline sends
      ServerSpellStart), kills it: `encounter.defeated`, the loot on the floor, **no lockout** saved, and its Ancient Shrine stands.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @northern_wilds {4150.8, -724.1, -5382.8}
  @wotw 1393
  @boss_at {4561.97, -724.62, -5318.52}
  @boss 25_970
  @shrine 26_318
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_wotw_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_wotw_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_wotw_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    Application.put_env(:bezgelor_world, :wotw_team, ["warrior", "medic", "esper_cc", "slinger_dps", "stalker_ganker"])

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      Application.delete_env(:bezgelor_world, :wotw_team)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    :ok
  end

  defp player do
    email = "e2ewotw#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    suffix =
      System.unique_integer([:positive]) |> Integer.to_string() |> String.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()

    {x, y, z} = @northern_wilds

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Wow" <> suffix,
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

    select = PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()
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

  defp eventually(fun, tries \\ 100, ms \\ 100) do
    Enum.find_value(1..tries, fn _ ->
      case fun.() do
        result when result not in [nil, false] -> result
        _ -> Process.sleep(ms) && nil
      end
    end)
  end

  defp creatures(key, creature_id, at, range),
    do: key |> Instance.creatures_in_range(at, range, true) |> Enum.filter(&(&1.entity.creature_id == creature_id))

  defp event(key, id), do: Instance.scripts(key, :public_events)[id]

  defp encounter_state(key, guid, name) do
    id = Enum.find(Instance.scripts(key, :list), &(&1.owner == guid and &1.name =~ name)).id
    {:ok, state} = Instance.scripts(key, {:state, id})
    state
  end

  defp map_state(key) do
    id = Enum.find(Instance.scripts(key, :list), &(&1.name == "WarOfTheWilds")).id
    {:ok, state} = Instance.scripts(key, {:state, id})
    state
  end

  test "enter, the intro skipped, the war, the spider at Icefury Canyon to the loot and its shrine; no lockout", ctx do
    p = player()
    test = self()
    handler = "e2e-wotw-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      handler,
      for(t <- ~w(phase defeated)a, do: [:bezgelor, :encounter, t]),
      fn event, _m, meta, _ -> send(test, {:encounter_event, List.last(event), meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    Bezgelor.Events.TestHelpers.subscribe([:instance_entered])

    client = enter(ctx.port, p)
    client = chat(client, "!instance enter #{@wotw}")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == @wotw
    client = loaded(client)
    guid = EntityId.player(p.character.id)
    assert_receive {:event, :instance_entered, %{world_id: @wotw}}, 5_000

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @wotw))
    key = instance.key
    pid = GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1)))
    :ok = Instance.update_entity(key, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})

    # An Exile group: the adventure's event and the intro, Professor Darven in the cave
    assert eventually(fn -> event(key, 158) end), "event 158 did not start: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    assert eventually(fn -> event(key, 170) end), "the intro (170)"
    assert eventually(fn -> map_state(key).phase == :intro end)

    # The war: 13 control points, five champions, the HUD
    client = chat(client, "!script signal skip_intro")
    assert eventually(fn -> map_state(key).phase == :war and Enum.all?(map_state(key).champions, fn {_k, c} -> c.guid end) end, 100, 200), "the war did not begin"
    s = map_state(key)
    assert map_size(s.nodes) == 13 and s.nodes[1].owner == :skeech
    assert eventually(fn -> length(creatures(key, 25_429, {4400.0, -730.0, -5500.0}, 2000.0)) == 6 end), "six neutral Energy Nodes"
    assert eventually(fn -> creatures(key, 25_952, {3928.7, -695.3, -5313.6}, 30.0) != [] end), "the Giant Moodie Totem (instance data)"
    {client, packets} = TestClient.collect(client, 1500)
    assert Enum.any?(packets, fn {op, _} -> op == :server_quest_lua_event end), "the HUD's LuaEvents"
    assert script_errors(key) == []

    # The spider: the first shrine boss on the route
    boss = eventually(fn -> List.first(creatures(key, @boss, @boss_at, 25.0)) end)
    assert boss, "the Frozen Corrupter is not in the zone: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    boss_guid = boss.entity.guid
    {gx, gy, gz} = boss.entity.position
    Instance.player_moved(key, guid, {gx + 10.0, gy, gz}, {0.0, 0.0, 0.0})

    client = TestClient.send_packet(client, :client_entity_select, <<boss_guid::little-32>>)
    client = chat(client, "!script damage 5")
    assert eventually(fn -> encounter_state(key, boss_guid, "Corrupter").phase == 1 end), "no phase 1"
    {client, start} = TestClient.expect(client, :server_spell_start, 120_000)
    assert byte_size(start) > 20

    # Dead: the loot, no lockout, its shrine
    client = chat(client, "!script damage 100")
    assert_receive {:encounter_event, :defeated, %{creature_id: @boss, fight_ms: ms}}, 5_000
    assert is_integer(ms)
    assert eventually(fn -> Instance.loot_list(pid).drops != [] end, 50, 200), "no loot on the floor"
    assert BezgelorDb.Instances.lockouts(p.character.id, DateTime.utc_now()) == []
    assert eventually(fn -> creatures(key, @shrine, @boss_at, 40.0) != [] end), "the Ancient Shrine stands where the spider fell"
    assert map_state(key).st.shrines["corrupter"].state == :open

    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end

  defp script_errors(key), do: Instance.scripts(key, :errors)
end
