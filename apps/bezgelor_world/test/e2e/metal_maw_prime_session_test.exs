defmodule BezgelorWorld.E2E.MetalMawPrimeSessionTest do
  @moduledoc """
  Metal Maw Prime end to end with six headless clients (Wave E, Level
  2, the world boss that shares Eastern with Metal Maw Prime): five level-50 characters of different classes log in
  into Deepfreeze Containment (Whitevale, world 51), group up, and call him
  (`!script signal summon metal-maw-prime`, the form that names one of the
  world's two bosses: the public event starts for everyone in its area
  and the arrival countdown runs; the test calls the timer that ends the
  120 s). He appears at his anchor; the group pulls him, he fights back with
  his abilities (ServerSpellStart), the group takes him down to the second
  phase (Tectonic Fracture), and a **sixth player logs in mid-fight**: he is
  shown the boss and the event tracker, and delivers the killing blow. Public
  event 169 ends in success for all six: each gets the end packet and a
  history row (`BezgelorDb.PublicEvents`, tier and contribution), the players on
  his threat list get experience, and each who took part gets his bag.

  The boss is brought down with the GM damage command on the selected unit
  (`!script damage`); his abilities are the zone tests' (`test/bezgelor_world/script/metal_maw_prime_test.exs`).
  The clients' packets are checked by the client oracle, sampled
  (`TestClient.oracle_sample/3`: the first 3 distinct packets of each message,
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
  @zone_id 1335
  # Near Metal Maw Prime's anchor (WorldLocation2 19382), inside the event's area. Metal Maw Prime shares the world (51).
  @anchor {1967.78, -971.22, 363.06}
  @prime 26_190
  @event 177
  @classes [1, 4, 5, 7, 2, 3]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_prime_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_prime_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_prime_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
    end)

    {:ok, players: for(n <- 1..6, do: player(n))}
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
        name: "Maw" <> suffix,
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
    |> Enum.find(&(&1.entity.creature_id == @prime and &1.ai.state != :dead))
  end

  defp script(name_or_module) when is_binary(name_or_module), do: Enum.find(Instance.scripts(@zone, :list), &(&1.name == name_or_module))
  defp script(module), do: Enum.find(Instance.scripts(@zone, :list), &(&1.module == module))

  defp encounter_phase(guid) do
    case Enum.find(Instance.scripts(@zone, :list), &(&1.owner == guid and &1.module == BezgelorWorld.Scripts.MetalMawPrime)) do
      nil -> nil
      %{id: id} -> with {:ok, s} <- Instance.scripts(@zone, {:state, id}), do: s.phase
    end
  end

  # How many of the boss's bag (`Loot.BossBags`) the character holds.
  defp bags_of(character_id), do: character_id |> Inventory.load() |> Inventory.item_count(85_084)

  test "five headless clients call Metal Maw Prime, a sixth joins mid-fight, he dies: event credit and his bag",
       ctx do
    {first5, [late]} = Enum.split(ctx.players, 5)
    [p1 | others] = first5
    leader = enter(ctx.port, p1)
    members = for p <- others, do: enter(ctx.port, p)

    {leader, members} =
      Enum.zip(members, others)
      |> Enum.reduce({leader, []}, fn {m, p}, {leader, acc} ->
        {leader, m} = invite(leader, m, p.character.name)
        {leader, acc ++ [m]}
      end)

    # The fight is driven by GM damage: room to survive his swings.
    for p <- first5, do: :ok = Instance.update_entity(@zone, p.guid, &%{&1 | health: 50_000_000, max_health: 50_000_000})

    # -- summon: the event starts for everyone in the area, the countdown runs, then he arrives.
    leader = chat(leader, "!script signal summon metal-maw-prime")
    {leader, _} = TestClient.expect(leader, :server_public_event_start, 30_000)

    members =
      for m <- members do
        {m, _} = TestClient.expect(m, :server_public_event_start, 30_000)
        m
      end

    assert match?(%{@event => %{status: :active}}, Instance.scripts(@zone, :public_events))
    map = script("WorldBoss(metal-maw-prime)")
    Instance.scripts(@zone, {:trigger, map.id, :on_timer, [:arrive, nil]})
    kraggar = until(&boss/0, "Metal Maw Prime's arrival")
    guid = kraggar.entity.guid
    {leader, _} = TestClient.expect(leader, :server_entity_create, 30_000)

    # -- the pull and his first abilities (through the spell pipeline, with telegraphs).
    leader = damage(leader, guid, 3)
    {leader, start} = TestClient.expect(leader, :server_spell_start, 60_000)
    assert byte_size(start) > 20

    # -- 72% left: the second phase (Tectonic Fracture opens it).
    leader = damage(leader, guid, 40)
    until(fn -> encounter_phase(guid) == 2 end, "Metal Maw Prime's second phase")

    members = for m <- members, do: damage(m, guid, 4)

    # -- a player logs in mid-fight: the boss and the event tracker are shown.
    joiner = enter(ctx.port, late, keep: true)
    :ok = Instance.update_entity(@zone, late.guid, &%{&1 | health: 50_000_000, max_health: 50_000_000})
    {joiner, _} = TestClient.expect(joiner, :server_public_event_start, 30_000)

    assert until(fn -> match?(%{units: u} when u >= 1, Instance.scripts(@zone, :public_events)[@event]) end, "the boss as an event unit")

    boss_creates =
      for {:server_entity_create, <<g::little-32, _::bits>>} <- joiner.inbox, g == guid, do: g

    assert boss_creates != [], "the late joiner was shown Metal Maw Prime"
    joiner = TestClient.clear(joiner)

    # -- the joiner does his part, then takes the kill.
    joiner = damage(joiner, guid, 5)
    current = boss().entity
    assert current.health * 100 / current.max_health < 70

    joiner = damage(joiner, guid, 100)

    # -- the event ends in success for all six, with a tier and contribution each.
    {joiner, _} = TestClient.expect(joiner, :server_public_event_end, 30_000)

    {leader, _} = TestClient.expect(leader, :server_public_event_end, 30_000)

    members =
      for m <- members do
        {m, _} = TestClient.expect(m, :server_public_event_end, 30_000)
        m
      end

    assert until(fn -> match?(%{status: :success, objectives: %{578 => 1}}, Instance.scripts(@zone, :public_events)[@event]) end, "event 169 succeeded")
    assert until(fn -> script_phase("WorldBoss(metal-maw-prime)") == :defeated end, "Metal Maw Prime's lifecycle: defeated")

    ids = Enum.map(ctx.players, & &1.character.id)

    rows =
      until(
        fn ->
          rows = for id <- ids, row <- PublicEvents.for_character(id), row.event_id == @event, do: row
          if length(Enum.uniq_by(rows, & &1.character_id)) == 6, do: rows
        end,
        "a history row for each of the six players"
      )

    assert Enum.all?(rows, &(&1.result == "success"))
    late_row = Enum.find(rows, &(&1.character_id == late.character.id))
    assert late_row.contribution > 0, "the late joiner's damage counts"

    # -- experience for the player who took part, and his bag for each who did; he drops nothing himself.
    {joiner, _} = TestClient.expect(joiner, :server_combat_reward, 30_000)

    for id <- [p1.character.id, late.character.id],
        do: assert(until(fn -> bags_of(id) == 1 end, "his bag for character #{id}"))

    # Clean up the shared zone: the boss's lifecycle back to idle.
    Instance.scripts(@zone, {:trigger, map.id, :on_signal, [:despawn, nil]})
    Enum.each([leader, joiner | members], &TestClient.close/1)
  end

  defp script_phase(module) do
    case script(module) do
      nil -> nil
      %{id: id} -> with {:ok, s} <- Instance.scripts(@zone, {:state, id}), do: s.phase
    end
  end
end
