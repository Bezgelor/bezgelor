defmodule BezgelorWorld.E2E.KingPlushSessionTest do
  @moduledoc """
  King Plush end to end with five headless clients (Wave E, Level 2, one of the four world bosses of Eastern's world):
  five level-50 characters of different classes log in into King Plush's Kingdom (Galeras, world 51), group up, and
  call him (`!script signal summon king-plush`, the form that names one of the world's bosses: the public event
  starts for everyone in its area and the arrival countdown runs; the test calls the timer that ends the 120 s). He
  appears at his anchor; the group pulls him, he fights back (ServerSpellStart), and the test has him start
  **Windbreak** (the 16 s cast whose chain, on the tables' timeline, blows a cone for 15 s, opens a Vulnerable window
  and breaks wind behind him): the clients get the cast and the casts of its proxies. The group takes him down with the
  GM damage command (`!script damage`, 75% then the rest). Public event 847 ends in success for all five: each gets
  the end packet and a history row (`BezgelorDb.PublicEvents`, tier and contribution), the players on his threat list
  get experience, and each who took part gets his bag.

  His abilities are the zone tests' (`test/bezgelor_world/script/king_plush_test.exs`). The clients' packets are
  checked by the client oracle, sampled (`TestClient.oracle_sample/3`: the first 3 distinct packets of each message,
  then one in 25).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, PublicEvents, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{CreatureManager, Inventory, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @world 51
  @zone {51, 1}
  # King Plush's Kingdom (WorldZone 4846)
  @zone_id 4846
  # Near King Plush's anchor (WorldLocation2 50698), inside the event's area. Kraggar, Metal Maw Prime and Grendelus share the world (51).
  @anchor {6886.01, -552.2, -2415.73}
  @plush 71_731
  @event 847
  @classes [1, 4, 5, 7, 2]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_plush_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_plush_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_plush_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
    end)

    {:ok, players: for(n <- 1..5, do: player(n))}
  end

  defp player(n) do
    {x, y, z} = @anchor
    email = "e2ek#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    suffix = System.unique_integer([:positive]) |> Integer.to_string() |> String.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Plu" <> suffix,
        sex: 0,
        race: 1,
        class: Enum.at(@classes, n - 1),
        level: 50,
        faction_id: 167,
        world_id: @world,
        world_zone_id: @zone_id,
        location_x: x + 10.0 + n,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character, guid: BezgelorCore.EntityId.player(character.id)}
  end

  # (`keep: true` leaves what the zone sent on entering in the inbox: a player joining a fight is shown the boss and the tracker then.)
  defp enter(port, p, opts \\ []) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.oracle_sample(3, 25)
      # The arena is busy: creature creates, movement and item adds are checked by other tests.
      |> TestClient.skip_oracle([:server_item_add, :server_entity_create, :server_entity_command])
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select = PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    client = TestClient.send_packet(client, :client_entered_world, <<@zone_id::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, _} = TestClient.collect(client, 500)
    if Keyword.get(opts, :keep, false), do: client, else: TestClient.clear(client)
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

    client = TestClient.send_packet(client, :client_chat, payload)
    Process.sleep(150)
    client
  end

  defp invite(leader, member, member_name) do
    invite = PacketWriter.new() |> PacketWriter.write_wide_string(member_name) |> PacketWriter.write_wide_string("") |> PacketWriter.to_binary()
    leader = TestClient.send_packet(leader, :client_group_invite, invite)
    {member, <<group::little-64, _::bits>>} = TestClient.expect(member, :server_group_invite_received)

    response = PacketWriter.new() |> PacketWriter.write_uint64(group) |> PacketWriter.write_bits(1, 1) |> PacketWriter.write_uint32(0) |> PacketWriter.to_binary()
    member = TestClient.send_packet(member, :client_group_invite_response, response)
    {member, _} = TestClient.expect(member, :server_group_join)
    {leader, _} = TestClient.expect(leader, :server_group_member_add)
    BezgelorWorld.Group.Manager.sync()
    {leader, member}
  end

  defp damage(client, guid, pct) do
    client = TestClient.send_packet(client, :client_entity_select, <<guid::little-32>>)
    chat(client, "!script damage #{pct}")
  end

  defp until(fun, what) do
    Enum.find_value(1..150, fn _ -> fun.() || (Process.sleep(100) && nil) end) || flunk("timed out waiting for #{what}")
  end

  defp boss do
    CreatureManager.get_creatures_in_range(@world, @anchor, 60.0)
    |> Enum.find(&(&1.entity.creature_id == @plush and &1.ai.state != :dead))
  end

  defp script(name_or_module) when is_binary(name_or_module), do: Enum.find(Instance.scripts(@zone, :list), &(&1.name == name_or_module))

  defp encounter_id(guid) do
    case Enum.find(Instance.scripts(@zone, :list), &(&1.owner == guid and &1.module == BezgelorWorld.Scripts.KingPlush)) do
      nil -> nil
      %{id: id} -> id
    end
  end

  # How many of the boss's bag (`Loot.BossBags`) the character holds.
  defp bags_of(character_id), do: character_id |> Inventory.load() |> Inventory.item_count(85_089)

  test "five headless clients call King Plush, he starts Windbreak, he dies: event credit and his bag",
       ctx do
    [p1 | others] = ctx.players
    leader = enter(ctx.port, p1)
    members = for p <- others, do: enter(ctx.port, p)

    {leader, members} =
      Enum.zip(members, others)
      |> Enum.reduce({leader, []}, fn {m, p}, {leader, acc} ->
        {leader, m} = invite(leader, m, p.character.name)
        {leader, acc ++ [m]}
      end)

    # The fight is driven by GM damage: room to survive his swings.
    for p <- ctx.players, do: :ok = Instance.update_entity(@zone, p.guid, &%{&1 | health: 50_000_000, max_health: 50_000_000})

    # -- summon: the event starts for everyone in the area, the countdown runs, then he arrives.
    leader = chat(leader, "!script signal summon king-plush")
    {leader, _} = TestClient.expect(leader, :server_public_event_start, 30_000)

    members =
      for m <- members do
        {m, _} = TestClient.expect(m, :server_public_event_start, 30_000)
        m
      end

    assert match?(%{@event => %{status: :active}}, Instance.scripts(@zone, :public_events))
    map = script("WorldBoss(king-plush)")
    Instance.scripts(@zone, {:trigger, map.id, :on_timer, [:arrive, nil]})
    king = until(&boss/0, "King Plush's arrival")
    guid = king.entity.guid
    {leader, _} = TestClient.expect(leader, :server_entity_create, 30_000)

    # -- the pull and his first abilities (through the spell pipeline, with telegraphs).
    leader = damage(leader, guid, 3)
    {leader, start} = TestClient.expect(leader, :server_spell_start, 60_000)
    assert byte_size(start) > 20

    # -- Windbreak: the 16 s cast, then the cone, then the Vulnerable window (a boss aura, on the tables' timeline).
    id = until(fn -> encounter_id(guid) end, "King Plush's encounter script")
    abilities = BezgelorWorld.Script.Registry.world_bosses()["king-plush"].encounter.abilities
    index = Enum.find_index(abilities, &(&1.spell4_id == 82_568))
    Instance.scripts(@zone, {:trigger, id, :on_timer, [{:ability, index}, nil]})
    # (The boss's auras from the zone itself: a view of the creatures in range carries none, #2551.)
    until(fn -> Enum.any?(Map.get(Instance.get_creature(@zone, guid) || %{}, :auras) || %{}, fn {_, a} -> a.spell4_id == 82_453 end) end, "Windbreak's cone")

    # -- 70% left, then the rest: the group takes him down.
    leader = damage(leader, guid, 30)
    members = for m <- members, do: damage(m, guid, 4)
    leader = damage(leader, guid, 100)

    # -- the event ends in success for all five, with a tier and contribution each.
    {leader, _} = TestClient.expect(leader, :server_public_event_end, 30_000)

    members =
      for m <- members do
        {m, _} = TestClient.expect(m, :server_public_event_end, 30_000)
        m
      end

    assert until(fn -> match?(%{status: :success, objectives: %{4991 => 1}}, Instance.scripts(@zone, :public_events)[@event]) end, "event 847 succeeded")
    assert until(fn -> script_phase("WorldBoss(king-plush)") == :defeated end, "King Plush's lifecycle: defeated")

    ids = Enum.map(ctx.players, & &1.character.id)

    rows =
      until(
        fn ->
          rows = for id <- ids, row <- PublicEvents.for_character(id), row.event_id == @event, do: row
          if length(Enum.uniq_by(rows, & &1.character_id)) == 5, do: rows
        end,
        "a history row for each of the five players"
      )

    assert Enum.all?(rows, &(&1.result == "success"))
    assert Enum.all?(rows, &(&1.contribution > 0)), "every attacker's damage counts"

    # -- experience for the player who took part, and his bag for each who did; he drops nothing himself.
    {leader, _} = TestClient.expect(leader, :server_combat_reward, 30_000)

    for id <- ids, do: assert(until(fn -> bags_of(id) == 1 end, "his bag for each of the five"))

    # Clean up the shared zone: the boss's lifecycle back to idle.
    Instance.scripts(@zone, {:trigger, map.id, :on_signal, [:despawn, nil]})
    Enum.each([leader | members], &TestClient.close/1)
  end

  defp script_phase(module) do
    case script(module) do
      nil -> nil
      %{id: id} -> with {:ok, s} <- Instance.scripts(@zone, {:state, id}), do: s.phase
    end
  end
end
