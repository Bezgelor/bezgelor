defmodule BezgelorWorld.E2E.SiegeSessionTest do
  @moduledoc """
  A headless client runs the start of the Siege of Tempest Refuge over the wire, every packet it receives (apart from the creature flood) checked by the
  real client's parser:

    * enters with `!instance enter 1233` (the adventure: the Dominion attack an Exile group; the adventure's event 173, Position Your Troops 204);
    * the GM begins the first division (`!script signal division_57`: the Dominion Cybernetics Corps) and advances its four waves (`!event advance`);
    * the Dominion Warbot comes down the middle lane; the group pulls it: its script wakes (phase 1), the spell pipeline sends ServerSpellStart; it dies:
      objective 155 succeeds, the loot (group boss tier) is on the floor, **no lockout** is saved, and the group regroups (event 78);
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
  @siege 1233
  @boss_at {5020.95, -906.37, -2342.4}
  @boss 22_244
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_siege_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_siege_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_siege_listener)}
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
    email = "e2esg#{System.unique_integer([:positive])}@test.com"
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
        name: "Sie" <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 30,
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

  test "enter, the first division, the Warbot to the loot; no lockout; the regroup begins", ctx do
    p = player()
    test = self()
    handler = "e2e-sg-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      handler,
      for(t <- ~w(phase defeated)a, do: [:bezgelor, :encounter, t]),
      fn event, _m, meta, _ -> send(test, {:encounter_event, List.last(event), meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    Bezgelor.Events.TestHelpers.subscribe([:instance_entered])

    client = enter(ctx.port, p)
    client = chat(client, "!instance enter #{@siege}")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == @siege
    client = loaded(client)
    guid = EntityId.player(p.character.id)
    assert_receive {:event, :instance_entered, %{world_id: @siege}}, 5_000

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @siege))
    key = instance.key
    pid = GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1)))
    :ok = Instance.update_entity(key, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})

    # The Dominion attack: the adventure's event, the five Grunts, Position Your Troops
    assert eventually(fn -> event(key, 173) end), "event 173 did not start: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    assert eventually(fn -> event(key, 204) end), "Position Your Troops"
    assert eventually(fn -> length(creatures(key, 30_725, {5085.0, -905.0, -2375.0}, 30.0)) == 5 end), "five Tempest Refuge Grunts"
    assert status(key, 173, 5233) == :active

    # The first division: four waves, then the Warbot through the middle
    client = chat(client, "!script signal division_57")
    assert eventually(fn -> event(key, 57) end), "division 57"
    assert eventually(fn -> length(creatures(key, 22_205, @boss_at, 200.0)) == 6 end), "six Rocket Troopers"
    client = chat(client, "!event advance 57 75 6")
    assert eventually(fn -> status(key, 57, 76) == :active end), "the barrage"
    client = chat(client, "!event advance 57 76 1")
    assert eventually(fn -> status(key, 57, 77) == :active end), "wave three"
    client = chat(client, "!event advance 57 77 6")
    assert eventually(fn -> status(key, 57, 78) == :active end), "the mines"
    client = chat(client, "!event advance 57 78 1")
    assert eventually(fn -> status(key, 57, 155) == :active end), "the Warbot's step"

    boss = eventually(fn -> List.first(creatures(key, @boss, @boss_at, 25.0)) end)
    assert boss, "the Warbot did not come: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    boss_guid = boss.entity.guid
    {gx, gy, gz} = boss.entity.position
    Instance.player_moved(key, guid, {gx + 10.0, gy, gz}, {0.0, 0.0, 0.0})

    client = TestClient.send_packet(client, :client_entity_select, <<boss_guid::little-32>>)
    client = chat(client, "!script damage 5")
    assert eventually(fn -> encounter_state(key, boss_guid, "Warbot").phase == 1 end), "no phase 1"
    {client, start} = TestClient.expect(client, :server_spell_start, 120_000)
    assert byte_size(start) > 20

    # Dead: objective 155, the loot, no lockout, the regroup
    client = chat(client, "!script damage 100")
    assert eventually(fn -> status(key, 57, 155) == :succeeded or event(key, 57) == nil end), "objective 155 (Destroy the Dominion Warbot)"
    assert_receive {:encounter_event, :defeated, %{creature_id: @boss, fight_ms: ms}}, 5_000
    assert is_integer(ms)
    assert eventually(fn -> Instance.loot_list(pid).drops != [] end, 50, 200), "no loot on the floor"
    assert BezgelorDb.Instances.lockouts(p.character.id, DateTime.utc_now()) == []
    assert eventually(fn -> event(key, 78) end), "the regroup (78) begins"

    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end
end
