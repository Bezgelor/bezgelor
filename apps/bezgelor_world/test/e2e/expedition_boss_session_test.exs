defmodule BezgelorWorld.E2E.ExpeditionBossSessionTest do
  @moduledoc """
  A headless client kills an expedition boss through his phases, every packet
  it receives (apart from the creature flood) checked by the real client's
  parser: "Ransacker" Rorgh of Outpost M-13.

  The client enters the expedition with `!instance enter 1319`, the event's
  first objectives are completed (Captain Milo talked to, the cargo hold
  reached, the twelve Novaburn marauders of objective 253 killed) so that
  Rorgh comes in at the hold's lower exit (the event's phase 7; the pirates
  have their Creature2 factions and fight), the client targets Rorgh and
  damages him with `!script damage`: his one phase (Double Strike, Onslaught,
  Hack and Slash and Overpower through the spell pipeline: ServerSpellStart
  with the spell's telegraphs, his lines as NPCYell), still his one phase at
  half health, and his death (kill objective 254 of the public event,
  `encounter.*` game events). The encounter's own events are collected as
  telemetry.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 600_000

  @northern_wilds {4150.8, -724.1, -5382.8}
  @m13 1319
  @rorgh 23_455
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_expedition_boss_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_expedition_boss_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_expedition_boss_listener)}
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
    email = "e2eboss#{System.unique_integer([:positive])}@test.com"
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
        name: "Boss" <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 20,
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

  defp rorgh(key) do
    Instance.creatures_in_range(key, {9782.0, -940.0, 5092.0}, 300.0, true)
    |> Enum.find(&(&1.entity.creature_id == @rorgh))
  end

  defp encounter_state(key, guid) do
    id = Enum.find(Instance.scripts(key, :list), &(&1.owner == guid and &1.name =~ "Rorgh")).id
    {:ok, state} = Instance.scripts(key, {:state, id})
    state
  end

  test "Rorgh: comes in after the twelfth marauder, pulled he casts, one phase to the end, death completes his objective", ctx do
    p = player()
    test = self()

    handler = "e2e-boss-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      handler,
      for(t <- ~w(phase defeated reset)a, do: [:bezgelor, :encounter, t]),
      fn event, _m, meta, _ -> send(test, {:encounter_event, List.last(event), meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    client = enter(ctx.port, p)

    # Into the expedition.
    client = chat(client, "!instance enter #{@m13}")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == @m13
    client = loaded(client)
    guid = EntityId.player(p.character.id)

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @m13))
    key = instance.key

    # A sturdy client, so the raiders and the captain don't end the test.
    :ok = Instance.update_entity(key, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})

    # Captain Milo talked to; the cargo hold reached (objective 253 opens); its twelve marauders killed: Rorgh
    # comes in at the lower exit (the event's phase 7).
    assert eventually(fn -> Instance.scripts(key, :public_events)[108] end)
    client = chat(client, "!event advance 108 1441")
    {:ok, hold} = BezgelorData.get_world_location(33_115)
    :ok = Instance.player_moved(key, guid, {hold.position0 / 1, hold.position1 / 1, hold.position2 / 1}, {0.0, 0.0, 0.0})

    assert eventually(fn ->
             Enum.any?(Instance.scripts(key, :public_events)[108].objective_states, &(&1.id == 253 and &1.status == :active))
           end),
           "objective 253 (the marauders) did not open"

    refute rorgh(key), "Rorgh is there before the twelfth marauder"
    client = chat(client, "!event advance 108 253 12")

    boss = eventually(fn -> rorgh(key) end, 100, 100)
    assert boss, "Rorgh did not appear: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    boss_guid = boss.entity.guid
    assert Instance.get_creature(key, boss_guid).spawn_def.faction1 == 383

    # The pirates are in their own faction now: hostile to the client, not neutral.
    assert eventually(fn -> Instance.get_creature(key, boss_guid).ai.state in [:idle, :combat, :aware] end)

    # Select him and pull him: his script wakes (phase 1).
    client = TestClient.send_packet(client, :client_entity_select, <<boss_guid::little-32>>)
    client = chat(client, "!script damage 5")
    assert eventually(fn -> encounter_state(key, boss_guid).phase == 1 end), "no phase 1"
    {client, _} = TestClient.expect(client, :server_chat, 30_000)

    # His abilities go through the spell pipeline: ServerSpellStart (the oracle checks the telegraphs).
    {client, start} = TestClient.expect(client, :server_spell_start, 60_000)
    assert byte_size(start) > 20

    # Half health: still his one phase (the retail captures' kit has no second).
    client = chat(client, "!script damage 50")
    Process.sleep(500)
    assert encounter_state(key, boss_guid).phase == 1
    refute_received {:encounter_event, :phase, %{name: "\"Ransacker\" Rorgh"}}

    # He dies: the kill objective of the public event is credited and the fight is over.
    client = chat(client, "!script damage 100")

    assert eventually(fn ->
             match?(%{objective_states: states} when is_list(states), Instance.scripts(key, :public_events)[108]) and
               Enum.any?(Instance.scripts(key, :public_events)[108].objective_states, &(&1.id == 254 and &1.status == :succeeded))
           end),
           "objective 254 (kill Rorgh) was not completed"

    assert_receive {:encounter_event, :defeated, %{name: "\"Ransacker\" Rorgh", creature_id: @rorgh, instance_id: _, fight_ms: ms}}, 5_000
    assert is_integer(ms)

    # Everything the client received was accepted by its parser (TestClient checks each packet).
    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end
end
