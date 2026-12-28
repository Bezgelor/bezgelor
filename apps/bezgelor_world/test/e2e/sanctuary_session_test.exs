defmodule BezgelorWorld.E2E.SanctuarySessionTest do
  @moduledoc """
  A headless client runs the first boss of the Sanctuary of the Swordmaiden over the
  wire, every packet it receives (apart from the creature flood) checked by the real
  client's parser:

    * enters with `!instance enter 1271` (the dungeon: the instance's spawns, public event
      166 with the Approach's zealots, the wings' bosses and Selene's Echo, Selene herself
      not yet);
    * targets Deadringer Shallaos and pulls him: his script wakes (phase 1), five Torine
      Chimes roam, Echo goes through the spell pipeline (ServerSpellStart);
    * at 75%, 50% and 25% he retreats to the shrine (immune, phases `r1`, `r2`, `r3`),
      the shrine phase ends by itself and the fight resumes (`p2`, `p3`, `p4`);
    * he dies: objective 479 succeeds, the wings (480, 483, 486) and the relics (481)
      open, his Torine Spirit-Relic of Blood lies where he fell, the loot (group boss
      tier) is on the floor for the client, and **no lockout** is saved (dungeons have
      none);
    * the game events `instance.entered`, `encounter.phase` and `encounter.defeated`
      are emitted.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @northern_wilds {4150.8, -724.1, -5382.8}
  @world 1271
  @approach {4294.5, -794.32, -3940.11}
  @shallaos_at {4259.54, -799.45, -3886.19}
  @shallaos 28_600
  @chime 40_382
  @relic_blood 28_652
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_sanctuary_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_sanctuary_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_sanctuary_listener)}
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
    email = "e2essm#{System.unique_integer([:positive])}@test.com"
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
        name: "Swo" <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 40,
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

  defp creatures(key, creature_id, at \\ @shallaos_at, range \\ 600.0),
    do: key |> Instance.creatures_in_range(at, range, true) |> Enum.filter(&(&1.entity.creature_id == creature_id))

  defp event(key), do: Instance.scripts(key, :public_events)[166]
  defp status(key, objective), do: with(%{objective_states: s} <- event(key), do: Enum.find_value(s, &if(&1.id == objective, do: &1.status)))

  defp encounter_state(key, guid) do
    id = Enum.find(Instance.scripts(key, :list), &(&1.owner == guid and &1.name =~ "Shallaos")).id
    {:ok, state} = Instance.scripts(key, {:state, id})
    state
  end

  test "enter, pull Shallaos, three shrine phases, the kill, the relic and the loot; no lockout", ctx do
    p = player()
    test = self()
    handler = "e2e-ssm-#{System.unique_integer([:positive])}"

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
    client = chat(client, "!instance enter #{@world}")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == @world
    client = loaded(client)
    guid = EntityId.player(p.character.id)
    assert_receive {:event, :instance_entered, %{world_id: @world}}, 5_000

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @world))
    key = instance.key
    pid = GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1)))
    :ok = Instance.update_entity(key, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})

    # The event runs with Shallaos as its first step; Selene is not there yet, the zealots are.
    assert eventually(fn -> event(key) end), "event 166 did not start: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    assert eventually(fn -> status(key, 479) == :active end), "objective 479"
    assert status(key, 480) == :inactive
    boss = eventually(fn -> List.first(creatures(key, @shallaos)) end)
    assert boss, "Shallaos is not there"
    assert creatures(key, 28_735) == []
    assert length(creatures(key, 28_580, @approach, 400.0)) >= 3, "the Approach's zealots"
    assert creatures(key, 29_562, {4165.0, -787.0, -3428.0}, 50.0) != [], "Selene's Echo stands in the hub"
    boss_guid = boss.entity.guid
    assert Instance.get_creature(key, boss_guid).spawn_def.faction1 == 1306

    # The group walks up to him (the instance starts about 120 m away).
    {gx, gy, gz} = boss.entity.position
    Instance.player_moved(key, guid, {gx + 8.0, gy, gz}, {0.0, 0.0, 0.0})

    # Pulled: his script wakes, the chimes roam, Echo goes through the spell pipeline.
    client = TestClient.send_packet(client, :client_entity_select, <<boss_guid::little-32>>)
    client = chat(client, "!script damage 3")
    assert eventually(fn -> encounter_state(key, boss_guid).phase == "1" end), "no phase 1"
    assert eventually(fn -> length(creatures(key, @chime)) == 5 end), "five chimes"
    {client, start} = TestClient.expect(client, :server_spell_start, 90_000)
    assert byte_size(start) > 20

    # 75%, 50%, 25%: the shrine phase (immune), ending by itself, then the fight resumes.
    {client, _} =
      Enum.reduce([{25, "r1", "p2"}, {25, "r2", "p3"}, {25, "r3", "p4"}], {client, 0}, fn {pct, shrine, fight}, {client, _} ->
        client = chat(client, "!script damage #{pct}")
        assert eventually(fn -> encounter_state(key, boss_guid).phase == shrine end), "no #{shrine}"
        assert Instance.get_creature(key, boss_guid).script_flags.invulnerable
        assert eventually(fn -> encounter_state(key, boss_guid).phase == fight end, 600, 100), "#{fight} after the shrine phase"
        {client, 0}
      end)

    assert_receive {:encounter_event, :phase, %{name: "Deadringer Shallaos", phase: "p4", from_phase: "r3", world_id: @world}}, 5_000

    # Dead: objective 479, the wings and the relics open, the relic of Blood lies there, the loot, no lockout.
    client = chat(client, "!script damage 100")
    assert eventually(fn -> status(key, 479) == :succeeded end), "objective 479 (Defeat Deadringer Shallaos)"
    assert_receive {:encounter_event, :defeated, %{name: "Deadringer Shallaos", creature_id: @shallaos, fight_ms: ms}}, 5_000
    assert is_integer(ms)
    assert eventually(fn -> status(key, 480) == :active and status(key, 483) == :active and status(key, 486) == :active end), "the wings open"
    assert eventually(fn -> creatures(key, @relic_blood) != [] end), "the Torine Spirit-Relic of Blood"
    assert eventually(fn -> creatures(key, @chime) |> Enum.all?(&(&1.entity.health <= 0)) end), "the chimes are gone"

    assert eventually(fn -> Instance.loot_list(pid).drops != [] end, 50, 200), "no loot on the floor"
    assert BezgelorDb.Instances.lockouts(p.character.id, DateTime.utc_now()) == []

    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end
end
