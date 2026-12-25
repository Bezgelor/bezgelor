defmodule BezgelorWorld.E2E.SkullcanoSessionTest do
  @moduledoc """
  A headless client runs the first half of Skullcano over the wire, every packet it
  receives (apart from the creature flood) checked by the real client's parser:

    * enters with `!instance enter 1263` (the dungeon: the instance's spawns, the branch doors,
      public event 148);
    * walks to Stew-Shaman Tugga (optional), targets him and pulls him: his script wakes
      (phase 1), Molten Rain and the totems go through the spell pipeline (ServerSpellStart with the
      telegraphs); below 75% the Feeding Frenzy (his cry); he dies: objective 321 succeeds, the
      loot (group boss tier) is on the floor for the client, and **no lockout** is saved (dungeons
      have none);
    * kills Thunderfoot (objective 322): a path opens (the Molten Chasm or the Molten Cavern, at
      random), its door opens, its creatures arrive with the event's phase, and the path's objective
      and challenge become active;
    * the game events `instance.entered`, `encounter.phase` and `encounter.defeated` are emitted.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @northern_wilds {4150.8, -724.1, -5382.8}
  @skullcano 1263
  @tugga_at {508.51, -978.86, -367.9}
  @thunderfoot_at {153.87, -922.26, -519.82}
  @tugga 24_493
  @thunderfoot 24_475
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_skullcano_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_skullcano_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_skullcano_listener)}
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
    email = "e2esk#{System.unique_integer([:positive])}@test.com"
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
        name: "Sku" <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 35,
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

  defp creatures(key, creature_id, at, range \\ 60.0),
    do: key |> Instance.creatures_in_range(at, range, true) |> Enum.filter(&(&1.entity.creature_id == creature_id))

  defp event(key), do: Instance.scripts(key, :public_events)[148]
  defp status(key, objective), do: with(%{objective_states: s} <- event(key), do: Enum.find_value(s, &if(&1.id == objective, do: &1.status)))

  defp encounter_state(key, guid, name) do
    id = Enum.find(Instance.scripts(key, :list), &(&1.owner == guid and &1.name =~ name)).id
    {:ok, state} = Instance.scripts(key, {:state, id})
    state
  end

  test "enter, Tugga through his phases to the loot, Thunderfoot, and the path opens; no lockout", ctx do
    p = player()
    test = self()
    handler = "e2e-sk-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      handler,
      for(t <- ~w(phase defeated)a, do: [:bezgelor, :encounter, t]),
      fn event, _m, meta, _ -> send(test, {:encounter_event, List.last(event), meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    Bezgelor.Events.TestHelpers.subscribe([:instance_entered])

    client = enter(ctx.port, p)

    # Into the dungeon.
    client = chat(client, "!instance enter #{@skullcano}")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == @skullcano
    client = loaded(client)
    guid = EntityId.player(p.character.id)
    assert_receive {:event, :instance_entered, %{world_id: @skullcano}}, 5_000

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @skullcano))
    key = instance.key
    pid = GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1)))
    :ok = Instance.update_entity(key, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})

    # The event runs; the branch doors stand; neither path's creatures are there.
    assert eventually(fn -> event(key) end), "event 148 did not start: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    assert eventually(fn -> status(key, 321) == :active end), "Tugga's objective"
    assert creatures(key, 24_695, {106.22, -921.66, -550.41}, 5.0) != [], "the Chasm Branch Door"
    assert creatures(key, 24_488, {133.21, -897.33, -797.83}, 200.0) == [], "Laveka is a path creature"

    # Tugga: the group walks to him, he is pulled.
    boss = eventually(fn -> List.first(creatures(key, @tugga, @tugga_at, 20.0)) end)
    assert boss, "Tugga did not spawn"
    assert Instance.get_creature(key, boss.entity.guid).spawn_def.faction1 == 868
    boss_guid = boss.entity.guid
    {gx, gy, gz} = boss.entity.position
    Instance.player_moved(key, guid, {gx + 10.0, gy, gz}, {0.0, 0.0, 0.0})

    client = TestClient.send_packet(client, :client_entity_select, <<boss_guid::little-32>>)
    client = chat(client, "!script damage 5")
    assert eventually(fn -> encounter_state(key, boss_guid, "Tugga").phase == 1 end), "no phase 1"
    {client, start} = TestClient.expect(client, :server_spell_start, 120_000)
    assert byte_size(start) > 20

    # Below 75%: the Feeding Frenzy (his cry).
    client = chat(client, "!script damage 30")
    assert eventually(fn -> encounter_state(key, boss_guid, "Tugga").phase == 2 end), "no frenzy phase"
    assert_receive {:encounter_event, :phase, %{name: "Stew-Shaman Tugga (optional)", phase: 2, from_phase: 1, world_id: @skullcano}}, 5_000
    {client, _} = TestClient.expect(client, :server_chat, 30_000)

    # Dead: objective 321, the loot, no lockout.
    client = chat(client, "!script damage 100")
    assert eventually(fn -> status(key, 321) == :succeeded end), "objective 321 (Defeat Stew-Shaman Tugga)"
    assert_receive {:encounter_event, :defeated, %{name: "Stew-Shaman Tugga (optional)", creature_id: @tugga, fight_ms: ms}}, 5_000
    assert is_integer(ms)
    assert eventually(fn -> Instance.loot_list(pid).drops != [] end, 50, 200), "no loot on the floor"
    assert BezgelorDb.Instances.lockouts(p.character.id, DateTime.utc_now()) == []

    # Thunderfoot: pulled and killed; a path opens.
    thunder = eventually(fn -> List.first(creatures(key, @thunderfoot, @thunderfoot_at, 20.0)) end)
    assert thunder, "Thunderfoot did not spawn"
    thunder_guid = thunder.entity.guid
    {tx, ty, tz} = thunder.entity.position
    Instance.player_moved(key, guid, {tx + 10.0, ty, tz}, {0.0, 0.0, 0.0})
    client = TestClient.send_packet(client, :client_entity_select, <<thunder_guid::little-32>>)
    client = chat(client, "!script damage 100")
    assert eventually(fn -> status(key, 322) == :succeeded end), "objective 322"
    assert_receive {:encounter_event, :defeated, %{name: "Thunderfoot", fight_ms: _}}, 5_000

    assert eventually(fn -> status(key, 339) == :succeeded or status(key, 340) == :succeeded end), "a path opens"

    if status(key, 339) == :succeeded do
      assert eventually(fn -> creatures(key, 24_488, {133.21, -897.33, -797.83}, 50.0) != [] end), "Laveka arrives with the chasm"
      assert status(key, 337) == :active and status(key, 839) == :active
    else
      assert eventually(fn -> creatures(key, 33_452, {-42.0, -904.22, -460.54}, 50.0) != [] end), "Kaskalak arrives with the cavern"
      assert status(key, 338) == :active and status(key, 838) == :active
    end

    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end
end
