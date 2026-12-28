defmodule BezgelorWorld.E2E.KelVorethSessionTest do
  @moduledoc """
  A headless client runs the first half of the Ruins of Kel Voreth over the
  wire, every packet it receives (apart from the creature flood) checked by the
  real client's parser:

    * enters with `!instance enter 1336` (the dungeon: the instance's spawns,
      the doors, public event 161 with its briefing done);
    * the Blood Pit ring falls (objective 445 of the event), and
      Grond the Corpsemaker arrives (the event's phase 1);
    * the client targets Grond and pulls him: his script wakes (phase 1), the
      Bone Cages stand in the pit (from the start), Thrash/Buck/Scratch Itch go through
      the spell pipeline (ServerSpellStart with the telegraphs);
    * at 40% the frenzy phase (his cry, Mutilate); then he dies: objective 444
      succeeds, the Act 2 gate opens, the loot (group boss tier) is on the
      floor for the client, the cages stay, and **no lockout** is saved
      (dungeons have none);
    * the game events `instance.entered`, `encounter.phase` and
      `encounter.defeated` are emitted.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 600_000

  @northern_wilds {4150.8, -724.1, -5382.8}
  @kv 1336
  @arena {195.41, -899.36, 225.65}
  @grond 32_534
  @gladiator 51_068
  @necromancer 50_991
  @cage 54_294
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_kel_voreth_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_kel_voreth_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_kel_voreth_listener)}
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
    email = "e2ekv#{System.unique_integer([:positive])}@test.com"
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
        name: "Kel" <> suffix,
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

  defp creatures(key, creature_id),
    do: key |> Instance.creatures_in_range(@arena, 400.0, true) |> Enum.filter(&(&1.entity.creature_id == creature_id))

  defp event(key), do: Instance.scripts(key, :public_events)[161]
  defp status(key, objective), do: with(%{objective_states: s} <- event(key), do: Enum.find_value(s, &if(&1.id == objective, do: &1.status)))

  defp encounter_state(key, guid) do
    id = Enum.find(Instance.scripts(key, :list), &(&1.owner == guid and &1.name =~ "Grond")).id
    {:ok, state} = Instance.scripts(key, {:state, id})
    state
  end

  test "enter, fight through the Blood Pit, Grond through his phases to the loot; no lockout", ctx do
    p = player()
    test = self()
    handler = "e2e-kv-#{System.unique_integer([:positive])}"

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
    client = chat(client, "!instance enter #{@kv}")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == @kv
    client = loaded(client)
    guid = EntityId.player(p.character.id)
    assert_receive {:event, :instance_entered, %{world_id: @kv}}, 5_000

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @kv))
    key = instance.key
    pid = GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1)))
    :ok = Instance.update_entity(key, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})

    # The event runs with its briefing open (Active: the receiver's activation needs it); Grond is not there yet.
    assert eventually(fn -> event(key) end), "event 161 did not start: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    assert eventually(fn -> status(key, 1695) == :active end), "briefing open"
    # Grond waits behind his gate (a community tester's /loc), passive and invulnerable; the gate is shut.
    [waiting] = creatures(key, @grond)
    {wx, _, wz} = waiting.entity.position
    assert abs(wx - 271.56) < 2.0 and abs(wz - 144.38) < 2.0, "Grond behind his gate: #{inspect(waiting.entity.position)}"
    assert %{passive: true, invulnerable: true} = Instance.get_creature(key, waiting.entity.guid).script_flags
    [gate] = creatures(key, 32_778)
    refute Instance.get_creature(key, gate.entity.guid)[:door_open]
    # The Blood Pit's ring: 6 gladiators and 4 necromancers (a community tester's retail screenshot).
    assert length(creatures(key, @gladiator)) == 6 and length(creatures(key, @necromancer)) == 4
    # The gladiators and their slaves fight a show fight (Zone.Sparring, the spawns' "spar"): each paired.
    partner = fn c -> Instance.get_creature(key, c.entity.guid)[:spar_partner] end
    glads = MapSet.new(creatures(key, @gladiator), & &1.entity.guid)
    assert Enum.all?(creatures(key, @gladiator), &is_integer(partner.(&1)))
    slaves = Enum.flat_map(37_119..37_127//2, &creatures(key, &1))
    assert length(slaves) == 18 and Enum.all?(slaves, &(partner.(&1) in glads))
    for c <- creatures(key, @gladiator) ++ creatures(key, @necromancer), do: Instance.damage_creature(key, c.entity.guid, guid, 1_000_000_000)
    assert eventually(fn -> status(key, 445) == :succeeded end, 100, 100), "objective 445 (#{inspect(event(key).objective_states |> Enum.filter(&(&1.id in [445, 444])))})"

    # The gate opens and Grond walks into the middle of the arena, a boss there.
    boss_guid = waiting.entity.guid
    assert eventually(fn -> Instance.get_creature(key, gate.entity.guid)[:door_open] == true end), "Grond's gate opens"
    assert eventually(fn -> get_in(Instance.get_creature(key, boss_guid), [:script_flags, :passive]) == false end, 300, 100),
           "Grond did not arrive: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    boss = Instance.get_creature(key, boss_guid)
    {bx, _, bz} = boss.entity.position
    assert abs(bx - 195.41) < 2.0 and abs(bz - 225.65) < 2.0, "Grond in the middle: #{inspect(boss.entity.position)}"
    assert Instance.get_creature(key, boss_guid).spawn_def.faction1 == 691

    # The group walks into the pit to him (the instance starts 180 m away).
    {gx, gy, gz} = boss.entity.position
    Instance.player_moved(key, guid, {gx + 8.0, gy, gz}, {0.0, 0.0, 0.0})

    # Pulled: his script wakes (the cages have stood in the pit since the start), his casts go through the spell
    # pipeline.
    client = TestClient.send_packet(client, :client_entity_select, <<boss_guid::little-32>>)
    client = chat(client, "!script damage 5")
    assert eventually(fn -> encounter_state(key, boss_guid).phase == 1 end), "no phase 1"
    cages = length(BezgelorWorld.Scripts.RuinsOfKelVoreth.cage_points())
    assert eventually(fn -> length(creatures(key, @cage)) == cages end), "the Bone Cages"
    {client, start} = TestClient.expect(client, :server_spell_start, 90_000)
    assert byte_size(start) > 20

    # Below 40%: the frenzy.
    client = chat(client, "!script damage 60")
    assert eventually(fn -> encounter_state(key, boss_guid).phase == 2 end), "no frenzy phase"
    assert_receive {:encounter_event, :phase, %{name: "Grond the Corpsemaker", phase: 2, from_phase: 1, world_id: @kv}}, 5_000
    {client, _} = TestClient.expect(client, :server_chat, 30_000)

    # Dead: objective 444, the gate, the loot, the cages still there, no lockout.
    client = chat(client, "!script damage 100")
    assert eventually(fn -> status(key, 444) == :succeeded end), "objective 444 (Defeat Grond)"
    assert_receive {:encounter_event, :defeated, %{name: "Grond the Corpsemaker", creature_id: @grond, fight_ms: ms}}, 5_000
    assert is_integer(ms)
    assert length(creatures(key, @cage)) == cages, "the cages stay in the pit"
    assert eventually(fn -> status(key, 446) == :active end), "Drokk's objective follows"

    assert eventually(fn -> Instance.loot_list(pid).drops != [] end, 50, 200), "no loot on the floor"
    assert BezgelorDb.Instances.lockouts(p.character.id, DateTime.utc_now()) == []

    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end
end
