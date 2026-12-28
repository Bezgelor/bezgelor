defmodule BezgelorWorld.E2E.UltimateProtogamesSessionTest do
  @moduledoc """
  A headless client runs the first boss of the Ultimate Protogames over the wire, every packet it receives
  (apart from the creature flood) checked by the real client's parser:

    * enters with `!instance enter 2980` (the dungeon: the lobby with the Start Button, public event 594);
    * the Start Button starts the run; the test fixes the draw (`:protogames_event_rooms`) and jumps to the second
      room, Bev-O-Rage's, with the script's own timers (the six rooms are covered by the zone tests);
    * walks to Bev-O-Rage and pulls him: phase 1 (Sparks), Carbonated Destruction as a ServerSpellStart with interrupt
      armor 0, an interrupt that gets through (the script hook; the real interrupt spells are covered by the class
      ability tests), the phases at 75, 50 and 25% (`encounter.phase`; Reboot at 50%);
    * he dies: objective 2680 succeeds, the loot (group boss tier) is on the floor for the client, the room is scored
      (medal points of the event), and **no lockout** is saved (dungeons have none).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @northern_wilds {4150.8, -724.1, -5382.8}
  @world 2980
  @bev_at {-12_737.13, -797.09, 1_326.35}
  @bev 61_463
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_ultimate_protogames_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_ultimate_protogames_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_ultimate_protogames_listener)}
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
    email = "e2eup#{System.unique_integer([:positive])}@test.com"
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
        name: "Ult" <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 10,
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

  defp event(key), do: Instance.scripts(key, :public_events)[594]
  defp status(key, objective), do: with(%{objective_states: s} <- event(key), do: Enum.find_value(s, &if(&1.id == objective, do: &1.status)))

  defp map_script(key), do: Enum.find(Instance.scripts(key, :list), &(&1.name == "UltimateProtogames"))
  defp boss_script(key, guid), do: Enum.find(Instance.scripts(key, :list), &(&1.owner == guid and &1.name != "UltimateProtogames"))

  defp boss_state(key, guid) do
    {:ok, state} = Instance.scripts(key, {:state, boss_script(key, guid).id})
    state
  end

  defp trigger(key, guid, hook, args), do: Instance.scripts(key, {:trigger, boss_script(key, guid).id, hook, args})
  defp map_timer(key, name), do: Instance.scripts(key, {:trigger, map_script(key).id, :on_timer, [name, nil]})

  test "enter, press the Start Button, Bev-O-Rage through his four phases to the loot; the lobby has the button and an exit; no lockout", ctx do
    Application.put_env(:bezgelor_world, :protogames_event_rooms, ["petting_zoo", "squirgnasium", "hms_phineas"])
    on_exit(fn -> Application.delete_env(:bezgelor_world, :protogames_event_rooms) end)

    p = player()
    test = self()
    handler = "e2e-up-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      handler,
      for(t <- ~w(phase defeated mechanic)a, do: [:bezgelor, :encounter, t]),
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

    # The lobby: the event runs, the Start Button and the exit stand, no boss yet.
    assert eventually(fn -> event(key) end), "event 594 did not start: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    assert eventually(fn -> status(key, 3250) == :active end), "the Start Button objective"
    assert eventually(fn -> map_script(key) end)
    assert creatures(key, 65_900, {-12_540.0, -775.7, -2_762.0}, 30.0) != [], "the Start Button"
    assert creatures(key, 67_513, {-12_540.0, -775.7, -2_762.0}, 30.0) != [], "the exit portal"
    assert creatures(key, @bev, @bev_at, 50.0) == [], "Bev-O-Rage comes with his room"

    # The button starts the run; the fourth room is Bev-O-Rage's.
    Instance.scripts(key, {:trigger, map_script(key).id, :on_activate, [%{name: "Ult", guid: guid}, %{creature_id: 65_900, guid: 1}, :activate]})
    assert eventually(fn -> status(key, 3250) == :succeeded end), "objective 3250"
    map_timer(key, {:next, 3})
    # the room begins when a player steps out of the starter ring
    [sx, sy, sz] = BezgelorWorld.Scripts.UltimateProtogames.routes()["rooms"]["bev_o_rage"]["start"]
    Instance.player_moved(key, guid, {sx + 15.0, sy, sz}, {0.0, 0.0, 0.0})
    map_timer(key, {:arrive, 3})

    boss = eventually(fn -> List.first(creatures(key, @bev, @bev_at, 20.0)) end)
    assert boss, "Bev-O-Rage did not spawn: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    assert Instance.get_creature(key, boss.entity.guid).entity.level == 50
    boss_guid = boss.entity.guid
    {gx, gy, gz} = boss.entity.position
    Instance.player_moved(key, guid, {gx + 10.0, gy, gz}, {0.0, 0.0, 0.0})

    client = TestClient.send_packet(client, :client_entity_select, <<boss_guid::little-32>>)
    client = chat(client, "!script damage 5")
    assert eventually(fn -> boss_state(key, boss_guid).phase == 1 end), "no phase 1"
    {client, _} = TestClient.collect(client, 300)

    # Phase 2 (below 75%): Carbonated Destruction as a spell start with armor 0; an interrupt that gets through stops it.
    client = chat(client, "!script damage 21")
    assert eventually(fn -> boss_state(key, boss_guid).phase == 2 end), "no phase 2"
    assert_receive {:encounter_event, :phase, %{phase: 2, world_id: @world}}, 5_000
    [{_module, spec}] = BezgelorWorld.Script.Registry.lookup(:creature, @bev) |> Enum.take(1)
    index = Enum.find_value(spec.abilities, &if(&1.name == "Carbonated Destruction" and &1.phases == [2, 3], do: &1.index))
    trigger(key, boss_guid, :on_timer, [{:ability, index}, nil])
    {client, start} = TestClient.expect(client, :server_spell_start, 60_000)
    assert byte_size(start) > 20
    assert eventually(fn -> boss_state(key, boss_guid).armored != nil end, 100, 200), "no armored cast"
    trigger(key, boss_guid, :on_interrupted, [[79_320]])
    assert eventually(fn -> boss_state(key, boss_guid).armored == nil end)
    assert_receive {:encounter_event, :mechanic, %{mechanic: "Carbonated Destruction", outcome: "interrupted"}}, 5_000

    # Phases 3 (Reboot) and 4.
    for {pct, phase} <- [{25, 3}, {25, 4}] do
      client = chat(client, "!script damage #{pct}")
      assert eventually(fn -> boss_state(key, boss_guid).phase == phase end), "no phase #{phase}"
      assert_receive {:encounter_event, :phase, %{phase: ^phase, world_id: @world}}, 5_000
      _ = client
    end

    {client, _} = TestClient.collect(client, 500)

    # Dead: objective 2680, the room is scored, the loot, no lockout.
    client = chat(client, "!script damage 100")
    assert eventually(fn -> status(key, 2680) == :succeeded end), "objective 2680 (Refreshment's Last Stand)"
    assert_receive {:encounter_event, :defeated, %{creature_id: @bev, fight_ms: ms}}, 5_000
    assert is_integer(ms)
    points = fn -> Enum.sum(for %{id: id, status: :succeeded} <- event(key).objective_states, do: BezgelorWorld.PublicEvent.Definitions.get(594).points[id] || 0) end
    assert eventually(fn -> points.() >= 1500 end), "the room is scored"
    assert eventually(fn -> Instance.loot_list(pid).drops != [] end, 50, 200), "no loot on the floor"
    assert BezgelorDb.Instances.lockouts(p.character.id, DateTime.utc_now()) == []

    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end
end
