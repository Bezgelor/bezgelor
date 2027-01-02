defmodule BezgelorWorld.E2E.BaySessionTest do
  @moduledoc """
  A headless client runs the start of the Bay of Betrayal over the wire, every packet it receives (apart from the creature flood) checked by the real
  client's parser:

    * enters with `!instance enter 3176` (the adventure: the intro 672 and the adventure's event 673, three attackers of Herald Anku'mar);
    * the GM finishes the intro and the Trial of Will (`!script signal skip`): Team Alpha waits down the valley (its window, objective 4629);
    * the group engages the team: the first boss of the adventure that can be killed, a Group Prime acolyte, pulls (its script wakes, the spell pipeline sends
      ServerSpellStart), dies, leaves loot, and the team's kill objective counts; **no lockout** is saved;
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
  @bay 3176
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_bay_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_bay_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_bay_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    # (Team 1 is Alpha: Zekoza, Shan Barkheart, Kovrin Ulovic, Mogar, Hevruk)
    Application.put_env(:bezgelor_world, :bay_teams, [1, 2])

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      Application.delete_env(:bezgelor_world, :bay_teams)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    :ok
  end

  defp player do
    email = "e2ebay#{System.unique_integer([:positive])}@test.com"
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
        name: "Bay" <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 50,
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

  defp map_state(key) do
    id = Enum.find(Instance.scripts(key, :list), &(&1.name == "BayOfBetrayal")).id
    {:ok, state} = Instance.scripts(key, {:state, id})
    state
  end

  defp encounter_state(key, guid, name) do
    id = Enum.find(Instance.scripts(key, :list), &(&1.owner == guid and &1.name =~ name)).id
    {:ok, state} = Instance.scripts(key, {:state, id})
    state
  end

  test "enter, the intro and the Trial of Will skipped, Team Alpha engaged and its first member killed to the loot; no lockout", ctx do
    p = player()
    test = self()
    handler = "e2e-bay-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      handler,
      for(t <- ~w(phase defeated)a, do: [:bezgelor, :encounter, t]),
      fn event, _m, meta, _ -> send(test, {:encounter_event, List.last(event), meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    Bezgelor.Events.TestHelpers.subscribe([:instance_entered])

    client = enter(ctx.port, p)
    client = chat(client, "!instance enter #{@bay}")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == @bay
    client = loaded(client)
    guid = EntityId.player(p.character.id)
    assert_receive {:event, :instance_entered, %{world_id: @bay}}, 5_000

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @bay))
    key = instance.key
    pid = GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1)))
    :ok = Instance.update_entity(key, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})

    # The adventure's event, the intro and the three attackers of Herald Anku'mar
    assert eventually(fn -> event(key, 673) end), "event 673 did not start: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    assert eventually(fn -> event(key, 672) end), "the intro"
    assert eventually(fn -> length(creatures(key, 69_994, {-3270.67, -968.3, -5949.88}, 40.0)) == 3 end), "three attackers"
    assert status(key, 673, 5245) == :active
    # Herald Anku'mar stands at the arrival (a static spawn) with the way out beside it
    assert eventually(fn -> creatures(key, 68_376, {-3257.45, -968.27, -5945.92}, 10.0) != [] end), "Herald Anku'mar"
    assert eventually(fn -> creatures(key, 36_869, {-3299.86, -968.17, -5931.95}, 10.0) != [] end), "the exit portal"

    # The intro and the Trial of Will are skipped by the GM: Team Alpha waits down the valley
    client = chat(client, "!script signal skip")
    assert eventually(fn -> event(key, 674) end, 100, 100), "the Trial of Will"
    client = chat(client, "!script signal skip")
    assert eventually(fn -> event(key, 675) end, 100, 100), "the Trial of Cunning"
    post = {-3506.8, -997.29, -5915.43}
    team = [67_577, 67_580, 67_586, 67_584, 67_592]

    assert eventually(fn ->
             length(Enum.flat_map(team, &creatures(key, &1, post, 30.0))) == 5
           end),
           "Team Alpha: #{inspect(Instance.scripts(key, :errors), limit: 3)}"

    assert status(key, 673, 4629) == :active

    # The group engages Zekoza (Group Prime, the tank): its script wakes and casts
    [zekoza] = creatures(key, 67_577, post, 30.0)
    zg = zekoza.entity.guid
    {zx, zy, zz} = zekoza.entity.position
    # (the client walks there itself: a connection's view of the creatures follows what its client reports, so a
    # move made on the zone alone leaves the boss out of view and none of his packets reach the client)
    client = GroupRun.move(client, {zx + 8.0, zy, zz})
    client = TestClient.send_packet(client, :client_entity_select, <<zg::little-32>>)
    client = chat(client, "!script damage 5")
    assert eventually(fn -> encounter_state(key, zg, "Zekoza").phase == 1 end), "no phase 1"
    assert eventually(fn -> map_state(key).team_state.alpha == :engaged end), "the window was met"
    {client, start} = TestClient.expect(client, :server_spell_start, 120_000)
    assert byte_size(start) > 20

    # Dead: the loot, no lockout, the team's kill objective counts
    client = chat(client, "!script damage 100")
    assert_receive {:encounter_event, :defeated, %{creature_id: 67_577, fight_ms: ms}}, 5_000
    assert is_integer(ms)
    assert eventually(fn -> Instance.loot_list(pid).drops != [] end, 50, 200), "no loot on the floor"
    assert BezgelorDb.Instances.lockouts(p.character.id, DateTime.utc_now()) == []

    # The other four fall: Team Alpha is dead, the objective is done
    client =
      Enum.reduce(tl(team), client, fn cid, client ->
        [c] = creatures(key, cid, post, 30.0)
        client = TestClient.send_packet(client, :client_entity_select, <<c.entity.guid::little-32>>)
        chat(client, "!script damage 100")
      end)

    assert eventually(fn -> map_state(key).killed == 1 end, 100, 100), "the team is dead"
    assert eventually(fn -> status(key, 673, 4360) == :succeeded or Instance.scripts(key, :public_events)[673][:objective_states] |> Enum.any?(&(&1.id == 4360 and &1.status == :succeeded)) end), "Kill Your Competition"

    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end
end
