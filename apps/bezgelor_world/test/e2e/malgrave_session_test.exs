defmodule BezgelorWorld.E2E.MalgraveSessionTest do
  @moduledoc """
  A headless client runs the start of the Malgrave Trail over the wire, every packet it receives (apart from the creature flood) checked by the
  real client's parser:

    * enters with `!instance enter 1181` (the adventure: the instance's spawns, public events 53 and Exodus 56);
    * Exodus's chain is advanced by the GM (`!event advance`): Braithwait's story is heard;
    * the GM sets the caravan down at the Blisterbone Staging Grounds (`!script signal goto_blisterbone`): Braithwait and the kurg appear and
      event 82 begins; its chain (the caches, the drum) brings the Dreglord;
    * the group pulls him: his script wakes (phase 1), the spell pipeline sends ServerSpellStart; he dies: objective 181 succeeds, the loot
      (group boss tier) is on the floor, **no lockout** is saved;
    * the game events `instance.entered`, `encounter.phase` and `encounter.defeated` are emitted.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @northern_wilds {4150.8, -724.1, -5382.8}
  @malgrave 1181
  @dreglord_at {1814.94, -955.08, 3821.13}
  @dreglord 19_818
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_malgrave_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_malgrave_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_malgrave_listener)}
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
    email = "e2emg#{System.unique_integer([:positive])}@test.com"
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
        name: "Mal" <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 45,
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
  defp status(key, id, objective), do: with(%{objective_states: s} <- event(key, id), do: Enum.find_value(s, &if(&1.id == objective, do: &1.status)))

  defp encounter_state(key, guid, name) do
    id = Enum.find(Instance.scripts(key, :list), &(&1.owner == guid and &1.name =~ name)).id
    {:ok, state} = Instance.scripts(key, {:state, id})
    state
  end

  test "enter, Exodus, the caravan at the Blisterbone Staging Grounds, the Dreglord to the loot; no lockout", ctx do
    p = player()
    test = self()
    handler = "e2e-mg-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      handler,
      for(t <- ~w(phase defeated)a, do: [:bezgelor, :encounter, t]),
      fn event, _m, meta, _ -> send(test, {:encounter_event, List.last(event), meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    Bezgelor.Events.TestHelpers.subscribe([:instance_entered])

    client = enter(ctx.port, p)
    client = chat(client, "!instance enter #{@malgrave}")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == @malgrave
    client = loaded(client)
    guid = EntityId.player(p.character.id)
    assert_receive {:event, :instance_entered, %{world_id: @malgrave}}, 5_000

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @malgrave))
    key = instance.key
    pid = GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1)))
    :ok = Instance.update_entity(key, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})

    # Exodus runs: Braithwait's story first
    assert eventually(fn -> event(key, 56) end), "event 56 did not start: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    assert eventually(fn -> status(key, 56, 70) == :active end), "talk to Braithwait"
    client = chat(client, "!event advance 56 70 1")
    assert eventually(fn -> status(key, 56, 72) == :active end), "listen to his story"

    # The caravan is set down at the Blisterbone Staging Grounds: Braithwait, the kurg and the event
    client = chat(client, "!script signal goto_blisterbone")
    assert eventually(fn -> event(key, 82) end), "event 82 did not start: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    assert eventually(fn -> creatures(key, 33_173, {1932.05, -942.74, 3768.89}, 20.0) != [] end), "Caravan Master Braithwait"
    assert eventually(fn -> length(creatures(key, 19_195, {1932.05, -942.74, 3768.89}, 20.0)) == 3 end), "three kurg"
    assert eventually(fn -> status(key, 82, 33) == :active end), "gather at the staging grounds"
    assert creatures(key, @dreglord, @dreglord_at, 60.0) == []

    # The chain: the caches, the drum; the Dreglord answers the call
    client = chat(client, "!event advance 82 33 1")
    assert eventually(fn -> status(key, 82, 180) == :active end), "the weapons caches"
    client = chat(client, "!event advance 82 180 6")
    assert eventually(fn -> status(key, 82, 880) == :active end), "the drum"
    client = chat(client, "!event advance 82 880 1")

    boss = eventually(fn -> List.first(creatures(key, @dreglord, @dreglord_at, 20.0)) end)
    assert boss, "the Dreglord did not come: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    boss_guid = boss.entity.guid
    {gx, gy, gz} = boss.entity.position
    # (the client walks there itself: a connection's view of the creatures follows what its client reports, so a
    # move made on the zone alone leaves the boss out of view and none of his packets reach the client)
    client = GroupRun.move(client, {gx + 10.0, gy, gz})

    client = TestClient.send_packet(client, :client_entity_select, <<boss_guid::little-32>>)
    client = chat(client, "!script damage 5")
    assert eventually(fn -> encounter_state(key, boss_guid, "Dreglord").phase == 1 end), "no phase 1"
    {client, start} = TestClient.expect(client, :server_spell_start, 120_000)
    assert byte_size(start) > 20

    # Dead: objective 181, the loot, no lockout
    client = chat(client, "!script damage 100")
    assert eventually(fn -> status(key, 82, 181) == :succeeded end), "objective 181 (Kill the Blisterbone Dreglord)"
    assert_receive {:encounter_event, :defeated, %{creature_id: @dreglord, fight_ms: ms}}, 5_000
    assert is_integer(ms)
    assert eventually(fn -> Instance.loot_list(pid).drops != [] end, 50, 200), "no loot on the floor"
    assert BezgelorDb.Instances.lockouts(p.character.id, DateTime.utc_now()) == []

    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end
end
