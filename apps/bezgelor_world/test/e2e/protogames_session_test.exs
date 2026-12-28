defmodule BezgelorWorld.E2E.ProtogamesSessionTest do
  @moduledoc """
  A headless client runs the first boss of Protogames Academy over the wire, every packet it receives
  (apart from the creature flood) checked by the real client's parser:

    * enters with `!instance enter 3173` (the dungeon: the instance's spawns, public event 667) and arrives in the
      saucer with the Start Button; the button pressed (the map script's `start` signal), the initiation is done,
      Phineas welcomes the player, who is carried to the first room; stepping into the gather volume (objective
      4490) brings Invulnotron; the other bosses come one at a time;
    * walks to Invulnotron and pulls him: his script wakes (phase 1) and the Shield and Destroy cycle starts
      (ServerSpellStart with the interrupt armor, the shield);
    * an interrupt that gets through (the script hook; the real interrupt spells are covered by the class
      ability tests) ends it; each quarter of his health starts the next cast, the tether and the disarm
      going out as auras on the player (phases 2 and 3, `encounter.phase`);
    * he dies: objective 4342 succeeds, the loot (group boss tier) is on the floor for the client, and
      **no lockout** is saved (dungeons have none);
    * the Launcher appears in the middle of the room and throws the player who steps into it over to
      Gromka's side (control taken, the flight, control given back), into her ready circle (objective 4493),
      and she appears with her objective.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @northern_wilds {4150.8, -724.1, -5382.8}
  @academy 3173
  @invulnotron_at {-24_330.6, -974.09, -28_917.8}
  @invulnotron 67_475
  @gromka_at {-24_424.6, -974.09, -28_788.1}
  @gromka 67_594
  @launcher_at {-24_360.83, -973.99, -28_943.64}
  @gromka_gather {-24_512.6, -974.72, -28_866.48}
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_protogames_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_protogames_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_protogames_listener)}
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
    email = "e2epa#{System.unique_integer([:positive])}@test.com"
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
        name: "Pro" <> suffix,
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

  defp event(key), do: Instance.scripts(key, :public_events)[667]
  defp status(key, objective), do: with(%{objective_states: s} <- event(key), do: Enum.find_value(s, &if(&1.id == objective, do: &1.status)))

  defp encounter(key, guid, name), do: Enum.find(Instance.scripts(key, :list), &(&1.owner == guid and &1.name =~ name))

  defp encounter_state(key, guid, name) do
    {:ok, state} = Instance.scripts(key, {:state, encounter(key, guid, name).id})
    state
  end

  defp trigger(key, guid, hook, args), do: Instance.scripts(key, {:trigger, encounter(key, guid, "Invulnotron").id, hook, args})

  test "enter, Invulnotron through his four phases to the loot; only he stands at the start; no lockout", ctx do
    p = player()
    test = self()
    handler = "e2e-pa-#{System.unique_integer([:positive])}"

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
    client = chat(client, "!instance enter #{@academy}")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == @academy
    client = loaded(client)
    guid = EntityId.player(p.character.id)
    assert_receive {:event, :instance_entered, %{world_id: @academy}}, 5_000

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @academy))
    key = instance.key
    pid = GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1)))
    :ok = Instance.update_entity(key, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})

    # The event runs and waits for the Start Button, which stands in front of the arriving player; nobody is in the first room.
    assert eventually(fn -> event(key) end), "event 667 did not start: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    assert status(key, 4341) == :active
    assert [_] = creatures(key, 68_339, {-29_439.25, -776.48, -29_390.1}, 1.0)
    assert {:ok, %{position: {-29_439.25, -775.67, -29_386.15}}} = Instance.get_entity(key, guid)
    assert creatures(key, @invulnotron, @invulnotron_at, 20.0) == [], "Invulnotron comes with the Start Button"

    # The button pressed: the initiation is done and Phineas appears with his welcome; then the player is in the first room, beside
    # the gather volume, and Invulnotron has not appeared.
    Instance.scripts(key, {:signal_maps, "start", %{}})
    assert eventually(fn -> status(key, 4341) == :succeeded end), "the initiation"
    refute status(key, 4490) == :active
    assert creatures(key, 68_339, {-29_439.25, -776.48, -29_390.1}, 1.0) == []
    assert eventually(fn -> creatures(key, 68_342, {-29_439.26, -776.49, -29_392.18}, 1.0) != [] end), "no Phineas"
    assert eventually(fn -> match?({:ok, %{position: {-24_411.86, -974.06, -28_988.45}}}, Instance.get_entity(key, guid)) end, 300), "not carried to the first room"
    assert creatures(key, 68_342, {-29_439.26, -776.49, -29_392.18}, 1.0) == []
    assert eventually(fn -> status(key, 4490) == :active end), "the gather objective opens in the first room"
    assert eventually(fn -> creatures(key, 70_003, {-24_400.12, -974.67, -28_977.07}, 3.0) != [] end), "no ring at the gather volume"
    assert creatures(key, @invulnotron, @invulnotron_at, 20.0) == []

    # Beside the ring, 12 m from its middle (inside the 15 m of the objective's location), is not in it.
    Instance.player_moved(key, guid, {-24_400.12 + 12.0, -974.67, -28_977.07}, {0.0, 0.0, 0.0})
    Process.sleep(2_500)
    assert status(key, 4490) == :active, "counted from outside the ring"

    # Into the gather volume: Invulnotron's objective opens and he appears; Gromka has not.
    Instance.player_moved(key, guid, {-24_400.12, -974.67, -28_977.07}, {0.0, 0.0, 0.0})
    assert eventually(fn -> status(key, 4490) == :succeeded and status(key, 4342) == :active end), "the sequence did not open"
    assert creatures(key, @gromka, @gromka_at, 50.0) == [], "Gromka comes after Invulnotron"

    # Phineas does his intro at the first ready circle (the scene `phineas1`, about 26 s), and Invulnotron appears
    # when it is over.
    assert eventually(fn -> creatures(key, 68_342, {-24_400.12, -974.67, -28_977.07}, 60.0) != [] end), "no Phineas at the first ready circle"
    boss = eventually(fn -> List.first(creatures(key, @invulnotron, @invulnotron_at, 20.0)) end, 450, 100)
    assert boss, "Invulnotron did not spawn"
    assert Instance.get_creature(key, boss.entity.guid).entity.level == 10
    boss_guid = boss.entity.guid
    {gx, gy, gz} = boss.entity.position
    Instance.player_moved(key, guid, {gx + 10.0, gy, gz}, {0.0, 0.0, 0.0})

    client = TestClient.send_packet(client, :client_entity_select, <<boss_guid::little-32>>)
    client = chat(client, "!script damage 5")
    assert eventually(fn -> encounter_state(key, boss_guid, "Invulnotron").phase == 1 end), "no phase 1"

    # The cycle: the shield and Shield and Destroy go out as a spell start; an interrupt that gets through ends it.
    {client, start} = TestClient.expect(client, :server_spell_start, 120_000)
    assert byte_size(start) > 20
    assert eventually(fn -> encounter_state(key, boss_guid, "Invulnotron").cycle != nil end, 100, 200), "no Shield and Destroy"
    trigger(key, boss_guid, :on_interrupted, [[76_164]])
    assert eventually(fn -> encounter_state(key, boss_guid, "Invulnotron").cycle == nil end)
    assert_receive {:encounter_event, :mechanic, %{name: "Invulnotron", mechanic: "shield", outcome: "interrupted"}}, 5_000

    # (the later casts, with the tether and the disarm, are the script test's: `protogames_academy_test.exs`)
    {client, _} = TestClient.collect(client, 500)

    # Dead: objective 4342, the next objective opens, the loot, no lockout.
    client = chat(client, "!script damage 100")
    assert eventually(fn -> status(key, 4342) == :succeeded end), "objective 4342 (Defeat Invulnotron)"
    assert_receive {:encounter_event, :defeated, %{name: "Invulnotron", creature_id: @invulnotron, fight_ms: ms}}, 5_000
    assert is_integer(ms)
    refute status(key, 4496) == :active, "Gromka's objective waits for her ready circle"
    assert eventually(fn -> Instance.loot_list(pid).drops != [] end, 50, 200), "no loot on the floor"
    assert BezgelorDb.Instances.lockouts(p.character.id, DateTime.utc_now()) == []

    # On to Gromka: the Launcher stands in the middle of the room, and the player, who steps into its circle,
    # is thrown over to her side, 170 m away: the server takes the unit's control, flies it and gives the control
    # back (a bare entity command for a unit the client controls is dropped by it).
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)
    assert eventually(fn -> creatures(key, 67_539, @launcher_at, 1.0) != [] end), "no Launcher in the middle of the room"
    {ix, iy, iz} = @launcher_at
    Instance.player_moved(key, guid, {ix + 25.0, iy, iz}, {0.0, 0.0, 0.0})
    Process.sleep(700)
    Instance.player_moved(key, guid, @launcher_at, {0.0, 0.0, 0.0})
    {client, _} = TestClient.expect(client, :server_movement_control_remove, 40_000)
    {client, _} = TestClient.expect(client, :server_movement_control, 5_000)
    assert Enum.any?(client.inbox, &match?({:server_entity_command, <<^guid::little-32, _::binary>>}, &1)), "no position for the player's own unit"
    assert {:ok, %{position: @gromka_gather}} = Instance.get_entity(key, guid)
    # The landing is beside her ready circle: she waits until the player has stepped into it.
    assert eventually(fn -> status(key, 4493) == :active end, 150, 100), "her ready circle did not open"
    Process.sleep(2_500)
    assert creatures(key, @gromka, @gromka_at, 20.0) == [], "Gromka did not wait for the ready circle"
    Instance.player_moved(key, guid, {-24_504.89, -974.75, -28_857.48}, {0.0, 0.0, 0.0})
    assert eventually(fn -> status(key, 4493) == :succeeded and status(key, 4496) == :active end, 150, 100), "her ready circle did not close"
    assert eventually(fn -> List.first(creatures(key, @gromka, @gromka_at, 20.0)) end, 150, 100), "Gromka did not appear"
    assert creatures(key, 67_539, @launcher_at, 5.0) == [], "the Launcher goes when everybody is over"
    assert Instance.scripts(key, :errors) == []

    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end
end
