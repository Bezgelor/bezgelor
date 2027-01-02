defmodule BezgelorWorld.GroupRun do
  @moduledoc """
  The pieces the five-character instance runs share (Ruins of Kel Voreth, War of
  the Wilds, Evil from the Ether): five characters of mixed classes (Warrior,
  Medic, Esper, Stalker, Spellslinger), their logins over the wire, the group,
  the way in by command or by the group finder (party queue, role check, ready
  check, MatchJoined, ChangeWorld, MatchEntered), and the checks at the end
  (event end, experience, medals, MatchFinished, no lockout), and, under a
  fixed loot seed, the rewards: the event's credits and gear, and a boss's
  drops rolled for and taken over the wire (`loot_seed!/1`,
  `assert_event_reward/6`, `take_boss_loot/6`).

  Every function takes and returns `TestClient`s; the tests keep to the
  pattern of `stormtalons_lair_session_test.exs` and `infestation_session_test.exs`.
  """
  import ExUnit.Assertions

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.LootItem
  alias BezgelorWorld.{Instances, SupplySatchel, TestClient}
  alias BezgelorWorld.Loot.{Config, Place, Profile, Roller, Rules, Seed}
  alias BezgelorWorld.PublicEvent.Rewards
  alias BezgelorWorld.Zone.Instance

  @northern_wilds {4150.8, -724.1, -5382.8}
  # Warrior (tank), Medic (healer), Esper, Stalker, Spellslinger (damage).
  @classes [1, 4, 3, 5, 7]

  def classes, do: @classes

  @doc """
  A character on an account, in the open world (Northern Wilds); `faction_id` 167 is Exile, 166 Dominion.
  `at: {world_id, world_zone_id, {x, y, z}}` starts it somewhere else (that exact position).
  """
  def player(prefix, n, class, level, faction_id \\ 167, opts \\ []) do
    {x, y, z} = @northern_wilds
    {world_id, zone_id, {x, y, z}} = Keyword.get(opts, :at, {426, 647, {x + n * 2.0, y, z}})
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    suffix =
      System.unique_integer([:positive])
      |> Integer.to_string()
      |> String.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: prefix <> suffix,
        sex: 0,
        # (race 1 is Human for the Exile and Cassian for the Dominion)
        race: 1,
        class: class,
        level: level,
        faction_id: faction_id,
        world_id: world_id,
        world_zone_id: zone_id,
        location_x: x,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character}
  end

  @doc "The five of a run."
  def players(prefix, level, faction_id \\ 167),
    do:
      for(
        {class, n} <- Enum.with_index(@classes, 1),
        do: player(prefix, n, class, level, faction_id)
      )

  @doc """
  Log `p` in and enter the world: the client, its inbox cleared. With `keep: true` the inbox keeps what came on the way in
  (the finder's MatchJoined and MatchEntered for a character that logs back into its run).
  """
  def enter(port, p, opts \\ []) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.oracle_sample(3, 25)
      |> TestClient.skip_oracle([:server_item_add])
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    if Keyword.get(opts, :keep, false), do: loaded_keeping(client), else: loaded(client)
  end

  def loaded(client), do: client |> loaded_keeping() |> TestClient.clear()

  # (the finder's messages that came on the way are looked for later: the inbox is kept)
  def loaded_keeping(client) do
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, _} = TestClient.collect(client, 300)
    client
  end

  def chat(client, text) do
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

  def change_world(client) do
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 60_000)
    {client, Bitwise.band(low + high * 256, 0x7FFF)}
  end

  def invite(leader, member, member_name) do
    invite =
      PacketWriter.new()
      |> PacketWriter.write_wide_string(member_name)
      |> PacketWriter.write_wide_string("")
      |> PacketWriter.to_binary()

    leader = TestClient.send_packet(leader, :client_group_invite, invite)

    {member, <<group::little-64, _::bits>>} =
      TestClient.expect(member, :server_group_invite_received)

    response =
      PacketWriter.new()
      |> PacketWriter.write_uint64(group)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.to_binary()

    member = TestClient.send_packet(member, :client_group_invite_response, response)
    {member, _} = TestClient.expect(member, :server_group_join)
    {leader, _} = TestClient.expect(leader, :server_group_member_add)
    BezgelorWorld.Group.Manager.sync()
    {leader, member}
  end

  @doc "Log the five in and group them up: `{leader, members}`."
  def logged_in_group(port, [p1 | others]) do
    leader = enter(port, p1)
    members = for p <- others, do: enter(port, p)

    {leader, members} =
      Enum.zip(members, others)
      |> Enum.reduce({leader, []}, fn {m, p}, {leader, acc} ->
        {leader, m} = invite(leader, m, p.character.name)
        {leader, acc ++ [m]}
      end)

    {leader, members}
  end

  def select(client, guid),
    do: TestClient.send_packet(client, :client_entity_select, <<guid::little-32>>)

  def move(client, {x, y, z}) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1000)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_vector3({x, y, z})
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_entity_command, payload)
    Process.sleep(100)
    client
  end

  @doc "Select a unit and take a share of its health with the GM damage command."
  def damage(client, guid, pct), do: client |> select(guid) |> chat("!script damage #{pct}")

  def until(fun, what, tries \\ 100) do
    Enum.find_value(1..tries, fn _ -> fun.() || (Process.sleep(100) && nil) end) ||
      flunk("timed out waiting for #{what}")
  end

  # -- the ways in ------------------------------------------------------------------------------------------------------------------

  @doc "Everyone enters the group's instance of `world` by `!instance enter`: `[client]`."
  def enter_by_command(clients, world) do
    for c <- clients do
      c = chat(c, "!instance enter #{world}")
      {c, ^world} = change_world(c)
      {c, _} = TestClient.expect(c, :server_instance_settings)
      loaded(c)
    end
  end

  @doc """
  The five queue as a party for `map_id` of match type `type` (1 dungeon, 2 adventure, 8 expedition), pass the role check
  and the ready check, and come in: `[client]` with MatchEntered received (and kept in the inbox: MatchFinished is
  looked for later). `roles` is each member's chosen role.
  """
  def enter_by_finder([leader | members], players, type, map_id, world) do
    roles = for p <- players, do: role_of(p.character.class)
    assert Enum.sort(roles) == [1, 2, 4, 4, 4]

    leader =
      TestClient.send_packet(
        leader,
        :client_matching_queue_party,
        queue_payload(type, map_id, 0, 7)
      )

    {leader, <<roles_required>>} = TestClient.expect(leader, :server_matching_role_check_started)
    assert Bitwise.band(roles_required, 1) == 1

    members =
      for m <- members, do: elem(TestClient.expect(m, :server_matching_role_check_started), 0)

    all =
      for {c, r} <- Enum.zip([leader | members], roles),
          do:
            TestClient.send_packet(
              c,
              :client_matching_role_check_response,
              role_response(type, r)
            )

    all = for c <- all, do: elem(TestClient.expect(c, :server_matching_queue_join, 15_000), 0)
    all = for c <- all, do: elem(TestClient.expect(c, :server_matching_match_ready, 15_000), 0)

    all =
      for c <- all, do: TestClient.send_packet(c, :client_matching_match_ready_response, bit(1))

    {first, <<joined::little-16>>} =
      TestClient.expect(hd(all), :server_matching_match_joined, 15_000)

    assert Bitwise.band(joined, 0x3FFF) == map_id
    all = [first | tl(all)]

    all =
      for c <- all do
        {c, ^world} = change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        loaded_keeping(c)
      end

    for c <- all do
      {c, _} = TestClient.expect(c, :server_matching_match_entered, 15_000)
      c
    end
  end

  @doc "A single character's queue for `map_id`: the finder's result code (Matching.Result)."
  def queue_result(client, type, map_id) do
    client =
      TestClient.send_packet(client, :client_matching_queue, queue_payload(type, map_id, 0, 4))

    {client, <<result::little-16>>} =
      TestClient.expect(client, :server_matching_queue_result_announce, 15_000)

    {client, Bitwise.band(result, 0x3F)}
  end

  # Tank: the Warrior; healer: the Medic; damage: the rest.
  def role_of(1), do: 1
  def role_of(4), do: 2
  def role_of(_), do: 4

  def queue_payload(type, map_id, flags, roles) do
    PacketWriter.new()
    |> PacketWriter.write_bits(type, 5)
    |> PacketWriter.write_bits(1, 32)
    |> PacketWriter.write_bits(map_id, 32)
    |> PacketWriter.write_bits(0, 14)
    |> PacketWriter.write_bits(flags, 32)
    |> PacketWriter.write_bits(roles, 32)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.to_binary()
  end

  def role_response(type, roles) do
    PacketWriter.new()
    |> PacketWriter.write_bits(type, 5)
    |> PacketWriter.write_bits(roles, 32)
    |> PacketWriter.write_bits(1, 1)
    |> PacketWriter.to_binary()
  end

  def bit(value),
    do: PacketWriter.new() |> PacketWriter.write_bits(value, 1) |> PacketWriter.to_binary()

  # -- the instance and the end -----------------------------------------------------------------------------------------------------

  @doc "The group's instance of `world`: its zone key, health raised so the group survives the swings of fights driven by GM damage."
  def instance_zone(world, players, event_id) do
    _ = Instances.Manager.call(:list)
    ids = Enum.map(players, & &1.character.id)

    keys =
      for id <- ids,
          do: Enum.find_value(Instances.list(), &(Map.has_key?(&1.occupants, id) && &1.key))

    assert [{^world, instance_id}] = Enum.uniq(keys)
    zone = {world, instance_id}

    for id <- ids,
        do:
          :ok =
            Instance.update_entity(
              zone,
              BezgelorCore.EntityId.player(id),
              &%{&1 | health: 50_000_000, max_health: 50_000_000}
            )

    assert until(
             fn ->
               match?(%{^event_id => %{status: :active}}, Instance.scripts(zone, :public_events))
             end,
             "event #{event_id}"
           )

    zone
  end

  def public_event(zone, id), do: Instance.scripts(zone, :public_events)[id]

  def objective_status(zone, event_id, objective) do
    case public_event(zone, event_id) do
      %{objective_states: states} -> Enum.find_value(states, &(&1.id == objective && &1.status))
      _ -> nil
    end
  end

  def alive(zone, ids) do
    ids = List.wrap(ids)

    zone
    |> Instance.creatures_in_range({0.0, 0.0, 0.0}, 100_000.0, false)
    |> Enum.filter(&(&1.entity.creature_id in ids and &1.ai.state != :dead))
  end

  def wait_alive(zone, ids, n \\ 1) do
    Enum.find_value(1..100, fn _ ->
      list = alive(zone, ids)
      if length(list) >= n, do: list, else: Process.sleep(100) && nil
    end) || flunk("no live #{inspect(ids)}")
  end

  @doc """
  The event has ended in success: every member is told (ServerPublicEventEnd) and paid (ServerExperienceGained),
  a medal is on record for each of the five, no lockout is saved. With `finder: true` each is told MatchFinished.
  """
  def assert_paid(zone, event_id, clients, players, opts \\ []) do
    assert until(
             fn -> match?(%{status: :success}, public_event(zone, event_id)) end,
             "event #{event_id} succeeded",
             300
           )

    clients =
      for c <- clients do
        {c, _} = TestClient.expect(c, :server_public_event_end, 30_000)
        {c, _} = TestClient.expect(c, :server_experience_gained, 30_000)
        c
      end

    %{medals: medals} = public_event(zone, event_id)
    assert map_size(medals) == 5, "a medal for each of the five: #{inspect(medals)}"
    assert Enum.all?(Map.values(medals), &(&1 >= 1))

    for p <- players,
        do: assert(BezgelorDb.Instances.lockouts(p.character.id) == [], "no lockout is saved")

    if Keyword.get(opts, :finder, false) do
      for c <- clients, do: elem(TestClient.expect(c, :server_matching_match_finished, 15_000), 0)
    else
      clients
    end
  end

  # -- loot and rewards -------------------------------------------------------------------------------------------------------------

  @doc """
  A fixed loot seed for this test (`BezgelorWorld.Loot.Seed`, test builds only), removed when the test ends: what a kill
  drops, every need or greed value and the gear of a public event's reward are the same in every run.
  """
  def loot_seed!(seed) do
    Seed.put!(seed)
    ExUnit.Callbacks.on_exit(fn -> Seed.clear() end)
    seed
  end

  @doc """
  The quest store of a live server (`BezgelorWorld.Quest.DbStore`) for this test, before anyone logs in: a reward's credits
  are written to the database, where the loot's credits are (the suite's default keeps quest state in memory). Restored when
  the test ends.
  """
  def db_store! do
    saved = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)

    ExUnit.Callbacks.on_exit(fn ->
      case saved do
        {:ok, store} -> Application.put_env(:bezgelor_world, :quest_store, store)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)
  end

  @doc """
  What the seed makes `creature_id` at `level` drop for the five (`players`; their classes in unit-id order, as the zone
  orders a party): `Roller.roll/2` with the kill's random source.
  """
  def seeded_drops(creature_id, level, players) do
    config = Config.get()
    classes = players |> Enum.sort_by(& &1.character.id) |> Enum.map(&Roller.looter(&1.character))
    profile = Profile.for_creature(creature_id, level, config)
    profile = %{profile | place: Place.of_creature(profile)}
    Roller.roll(profile, config: config, classes: classes, rand: Seed.rand({:kill, creature_id}))
  end

  @doc "The level a unit of the zone has now (a creature, or a player before a reward)."
  def level_of(zone, guid) do
    case Instance.get_entity(zone, guid) do
      {:ok, entity} ->
        entity.level

      :error ->
        zone
        |> Instance.creatures_in_range({0.0, 0.0, 0.0}, 100_000.0, false)
        |> Enum.find_value(&(&1.entity.guid == guid && &1.entity.level)) ||
          flunk("no unit #{guid} in #{inspect(zone)}")
    end
  end

  @doc "Each of the five's level in the zone now and its credits on record: `{%{cid => level}, %{cid => credits}}`."
  def levels_and_gold(zone, players) do
    levels =
      Map.new(players, &{&1.character.id, level_of(zone, EntityId.player(&1.character.id))})

    gold =
      Map.new(
        players,
        &{&1.character.id, BezgelorDb.Inventory.get_currency(&1.character.id, :gold)}
      )

    {levels, gold}
  end

  @doc "A ServerLootNotify: `{owner_unit_id, [%{id, type, item_id, amount, can_loot, requires_roll}]}`."
  def loot_notify(data) do
    r = PacketReader.new(data)
    {:ok, owner, r} = PacketReader.read_bits(r, 32)
    {:ok, _parent_and_explosion, r} = PacketReader.read_bits(r, 32 + 1)
    {:ok, count, r} = PacketReader.read_bits(r, 32)

    {items, _} =
      Enum.map_reduce(1..count//1, r, fn _, r ->
        {:ok, id, r} = PacketReader.read_bits(r, 32)
        {:ok, type, r} = PacketReader.read_bits(r, 32)
        {:ok, item_id, r} = PacketReader.read_bits(r, 32)
        {:ok, amount, r} = PacketReader.read_bits(r, 32)
        {:ok, can_loot, r} = PacketReader.read_bits(r, 1)
        {:ok, requires_roll, r} = PacketReader.read_bits(r, 1)
        {:ok, _, r} = PacketReader.read_bits(r, 2 + 32 + 64 + 32 + 32)
        {:ok, masters, r} = PacketReader.read_bits(r, 32)
        r = if masters > 0, do: elem(PacketReader.read_bits(r, 78 * masters), 2), else: r

        {%{
           id: id,
           type: type,
           item_id: item_id,
           amount: amount,
           can_loot: can_loot == 1,
           requires_roll: requires_roll == 1
         }, r}
      end)

    {owner, items}
  end

  # The first ServerLootNotify whose owner is `owner` (the notifies of other kills on the way are dropped).
  defp expect_loot_of(client, owner) do
    {client, data} = TestClient.expect(client, :server_loot_notify, 30_000)

    case loot_notify(data) do
      {^owner, items} -> {client, items}
      _ -> expect_loot_of(client, owner)
    end
  end

  # The first packet of `opcode` whose decoded form passes `pick` (others of that opcode on the way are dropped).
  defp expect_where(client, opcode, decode, pick, seen \\ []) do
    {client, data} =
      try do
        TestClient.expect(client, opcode, 30_000)
      rescue
        e in ExUnit.AssertionError ->
          flunk(
            "no #{opcode} as wanted; those seen: #{inspect(Enum.reverse(seen))} (#{e.message |> String.slice(0, 200)})"
          )
      end

    value = decode.(data)

    if pick.(value),
      do: {client, value},
      else: expect_where(client, opcode, decode, pick, [value | seen])
  end

  # The payloads of `opcode` in the client's inbox, oldest first.
  defp drain(client, opcode), do: for({^opcode, data} <- client.inbox, do: data)

  defp combat_reward(data) do
    r = PacketReader.new(data)
    {:ok, stat, r} = PacketReader.read_bits(r, 5)
    {:ok, value, _} = PacketReader.read_bits(r, 64)
    {stat, value}
  end

  defp channel_update_loot(data) do
    r = PacketReader.new(data)
    {:ok, currency, r} = PacketReader.read_bits(r, 4)
    {:ok, amount, _} = PacketReader.read_bits(r, 64)
    {currency, amount}
  end

  # LootUnitId 32, the winner's RealmId 14, Id 64, Value 32.
  defp loot_winner(data) do
    r = PacketReader.new(data)
    {:ok, loot_id, r} = PacketReader.read_bits(r, 32)
    {:ok, _realm, r} = PacketReader.read_bits(r, 14)
    {:ok, character_id, r} = PacketReader.read_bits(r, 64)
    {:ok, value, _} = PacketReader.read_bits(r, 32)
    {loot_id, character_id, value}
  end

  defp loot_grant(data) do
    <<owner::little-32, looter::little-32, _::binary>> = data
    {owner, looter}
  end

  @credits_stat 0

  @doc """
  The boss `boss_guid` (creature `creature_id`) has died at `level` with every member near it, under a fixed seed
  (`loot_seed!/1`). Every member is told of its drops (ServerLootNotify, owner the corpse), and they are exactly what the seed
  makes the boss drop for the five (`seeded_drops/3`). The group's default rules (read from the group's own settings, not
  assumed): an item BELOW the loot threshold quality is one member's, whose turn it is (round robin: that member alone is told
  it can loot it, no roll; the leader's Vacuum key leaves another's, and its member's takes it); an item AT OR ABOVE the
  threshold is rolled for (need before greed): each member greeds it over the wire (ClientLootRollAction); every member
  hears the five choices
  (ServerLootRoll) and the winner (ServerLootWinner), which is the member the seed's roll values name, and the item is granted
  to that member (ServerLootGrant to all; in its bags unless it is a material, which goes to the supply satchel). The credits
  are free for all: the leader takes them with the Vacuum key (ClientLootVacuum) and every member is told its share
  (ServerChannelUpdateLoot); its last total (ServerCombatReward, and on record) is `credits_before` plus every share it was
  told of (the key also takes the cash of the run's earlier kills).

  Returns `{clients, %{credits: total_credits, items: [{item_id, winner_character_id}]}}` (the winner of an item
  given in turn is the member whose turn it was).
  """
  def take_boss_loot(clients, players, boss_guid, creature_id, level, credits_before \\ %{}) do
    expected = seeded_drops(creature_id, level, players)
    assert expected != [], "the seed gives creature #{creature_id} at level #{level} no drops"

    {clients, seen} = clients |> Enum.map(&expect_loot_of(&1, boss_guid)) |> Enum.unzip()
    [items | _] = seen
    ids = Enum.map(items, & &1.id) |> Enum.sort()

    for other <- seen,
        do:
          assert(
            Enum.map(other, & &1.id) |> Enum.sort() == ids,
            "every member sees the same drops"
          )

    cash = LootItem.type_id(:cash)

    # (a member is told the amount 0 of an item that is another's in turn: the true one is the largest)
    amount = fn i ->
      seen
      |> List.flatten()
      |> Enum.filter(&(&1.id == i.id))
      |> Enum.map(& &1.amount)
      |> Enum.max()
    end

    wire = items |> Enum.map(&{&1.type == cash, &1.item_id, amount.(&1)}) |> Enum.sort()
    seeded = expected |> Enum.map(&{&1.kind == :cash, &1.item_id, &1.count}) |> Enum.sort()

    assert wire == seeded,
           "the boss's drops are the seed's: #{inspect(wire)} against #{inspect(seeded)}"

    {cash_items, goods} = Enum.split_with(items, &(&1.type == cash))
    assert [%{amount: credits}] = cash_items

    # The group's own settings: the designed default is round robin below the threshold quality and need before greed
    # at or above it (docs/design/designed-values.md); the threshold is read, not assumed.
    leader_cid = hd(players).character.id
    group_id = BezgelorWorld.Group.Manager.group_id(leader_cid)

    assert %{loot_rule: 1, loot_rule_threshold: 2, loot_threshold: threshold} =
             BezgelorWorld.Group.Manager.loot_settings(group_id)

    quality = Map.new(expected, &{&1.item_id, &1.quality})
    {rolled, in_turn} = Enum.split_with(goods, &(Map.fetch!(quality, &1.item_id) >= threshold))

    for list <- seen do
      for i <- list do
        cond do
          i.type == cash ->
            assert(i.can_loot and not i.requires_roll, "credits are free for all")

          Map.fetch!(quality, i.item_id) >= threshold ->
            assert(
              i.requires_roll and not i.can_loot,
              "item #{i.item_id} (quality #{quality[i.item_id]}, at or above #{threshold}) is rolled for"
            )

          true ->
            refute i.requires_roll,
                   "item #{i.item_id} (quality #{quality[i.item_id]}, below #{threshold}) is not rolled for"
        end
      end
    end

    # Exactly one member is told that it can loot an item given in turn.
    turn_of =
      Map.new(in_turn, fn i ->
        owners =
          for {list, p} <- Enum.zip(seen, players),
              Enum.any?(list, &(&1.id == i.id and &1.can_loot)),
              do: p.character.id

        for list <- seen, %{id: id, can_loot: false} = other <- list, id == i.id do
          assert other.amount == 0, "the others are told no amount of item #{i.item_id}"
        end

        assert [owner] = owners,
               "item #{i.item_id} (below quality #{threshold}) is one member's turn: #{inspect(owners)}"

        {i.id, owner}
      end)

    # Every member greeds every item.
    clients =
      for c <- clients do
        Enum.reduce(rolled, c, fn i, c ->
          payload =
            PacketWriter.new()
            |> PacketWriter.write_uint32(boss_guid)
            |> PacketWriter.write_uint32(i.id)
            |> PacketWriter.write_bits(1, 2)
            |> PacketWriter.to_binary()

          TestClient.send_packet(c, :client_loot_roll_action, payload)
        end)
      end

    cids = players |> Enum.map(& &1.character.id) |> Enum.sort()
    expected_winner = Map.new(rolled, &{&1.id, seeded_winner(creature_id, &1.item_id, cids)})

    clients =
      for c <- clients do
        c =
          Enum.reduce(1..(5 * length(rolled))//1, c, fn _, c ->
            elem(TestClient.expect(c, :server_loot_roll, 30_000), 0)
          end)

        Enum.reduce(rolled, c, fn i, c ->
          {c, {_, winner, value}} =
            expect_where(c, :server_loot_winner, &loot_winner/1, &(elem(&1, 0) == i.id))

          assert winner == expected_winner[i.id], "the seed's winner of item #{i.item_id}"
          assert value in 1..100, "a greed roll"

          {c, {_, looter}} =
            expect_where(c, :server_loot_grant, &loot_grant/1, fn {owner, looter} ->
              owner == boss_guid and looter == EntityId.player(winner)
            end)

          assert looter == EntityId.player(winner)
          c
        end)
      end

    for i <- rolled, SupplySatchel.material_id(i.item_id) == nil do
      winner = expected_winner[i.id]

      until(
        fn ->
          Enum.any?(BezgelorDb.Inventory.get_items(winner, :bag), &(&1.item_id == i.item_id))
        end,
        "item #{i.item_id} in the winner's bags"
      )
    end

    # The credits: the leader vacuums; each member is paid its share (the leader also the remainder). The Vacuum key takes
    # every lootable cash pinata of the party at any distance, so the credits of the run's other kills come with it: each
    # member's last total is what it had plus every share it was told of (ServerChannelUpdateLoot).
    share = div(credits, 5)
    remainder = credits - share * 5
    clients = [TestClient.send_packet(hd(clients), :client_loot_vacuum, <<>>) | tl(clients)]

    clients =
      for {c, p} <- Enum.zip(clients, players) do
        paid = if p.character.id == leader_cid, do: share + remainder, else: share

        assert drain(c, :server_channel_update_loot) == [],
               "no credits were taken before the vacuum"

        shares_of = fn c ->
          for d <- drain(c, :server_channel_update_loot), do: channel_update_loot(d)
        end

        c =
          Enum.reduce_while(1..100, c, fn _, c ->
            {c, _} = TestClient.collect(c, 100)
            if {1, paid} in shares_of.(c), do: {:halt, c}, else: {:cont, c}
          end)

        assert {1, paid} in shares_of.(c), "the boss's share #{paid}: #{inspect(shares_of.(c))}"
        {c, _} = TestClient.collect(c, 1_000)
        shares = for {1, amount} <- shares_of.(c), do: amount

        totals =
          for d <- drain(c, :server_combat_reward), {@credits_stat, v} = combat_reward(d), do: v

        total = Map.get(credits_before, p.character.id, 0) + Enum.sum(shares)

        assert List.last(totals) == total,
               "the credits total told is #{total}: #{inspect(totals)}"

        assert BezgelorDb.Inventory.get_currency(p.character.id, :gold) == total

        %{
          c
          | inbox:
              Enum.reject(c.inbox, fn {op, _} ->
                op in [:server_channel_update_loot, :server_combat_reward]
              end)
        }
      end

    # An item given in turn is taken by the Vacuum key of the member whose turn it was (the leader's was sent above, with
    # the credits): it is in that member's bags (a material goes to the satchel), and nobody rolled for it.
    clients =
      for {c, p} <- Enum.zip(clients, players) do
        if p.character.id != leader_cid and p.character.id in Map.values(turn_of),
          do: TestClient.send_packet(c, :client_loot_vacuum, <<>>),
          else: c
      end

    for i <- in_turn, SupplySatchel.material_id(i.item_id) == nil do
      owner = turn_of[i.id]

      until(
        fn ->
          Enum.any?(BezgelorDb.Inventory.get_items(owner, :bag), &(&1.item_id == i.item_id))
        end,
        "item #{i.item_id} in the bags of the member whose turn it was"
      )
    end

    items_won =
      Enum.map(rolled, &{&1.item_id, expected_winner[&1.id]}) ++
        Enum.map(in_turn, &{&1.item_id, turn_of[&1.id]})

    {clients, %{credits: credits, items: items_won}}
  end

  # The member (character id) the seed's greed values make the winner of a drop: the zone's own decision
  # (`Rules.choose/5` per member in unit-id order, `Rules.decide/2`) with the same random sources.
  defp seeded_winner(creature_id, item_id, cids) do
    guids = Enum.map(cids, &EntityId.player/1)
    entry = %{state: :rolling, rollers: MapSet.new(guids), rolls: %{}}

    entry =
      guids
      |> Enum.with_index()
      |> Enum.reduce(entry, fn {g, i}, e ->
        {:ok, e, :greed} =
          Rules.choose(e, g, :greed, true, Seed.rand({:roll, creature_id, item_id, i}))

        e
      end)

    {winner, _} = Rules.decide(entry, Seed.rand({:decide, creature_id, item_id}))
    Enum.at(cids, Enum.find_index(guids, &(&1 == winner)))
  end

  @doc """
  The public event `event_id` has paid each of the five its reward for its medal (`medals`, character id => tier, as the
  event holds them; `BezgelorWorld.PublicEvent.Rewards`):
  the credits (ServerCombatReward with the new total: `gold_before`, each member's credits before, plus the event's) and, under
  the fixed seed, exactly the gear the seed gives each member's class (in its bags). `levels` is each member's level when the
  event ended. Returns `{clients, %{character_id => credits now}}`.
  """
  def assert_event_reward(clients, players, event_id, medals, levels, gold_before \\ %{}) do
    {clients, credits} =
      clients
      |> Enum.zip(players)
      |> Enum.map(fn {c, p} ->
        level = Map.fetch!(levels, p.character.id)
        tier = Map.fetch!(medals, p.character.id)
        class = p.character.class

        assert [{:xp, _, _}, {:currency, 1, credits}] = Rewards.for_event(tier, level)
        total = Map.get(gold_before, p.character.id, 0) + credits

        {c, {@credits_stat, ^total}} =
          expect_where(
            c,
            :server_combat_reward,
            &combat_reward/1,
            &(&1 == {@credits_stat, total})
          )

        gear =
          Rewards.loot(:event, tier, level, Roller.looter(p.character), Seed.rand({:event_reward, event_id, class}))

        for {:item, item_id, 1} <- gear do
          until(
            fn ->
              Enum.any?(
                BezgelorDb.Inventory.get_items(p.character.id, :bag),
                &(&1.item_id == item_id)
              )
            end,
            "the event's gear #{item_id} in #{p.character.name}'s bags"
          )
        end

        {c, {p.character.id, total}}
      end)
      |> Enum.unzip()

    {clients, Map.new(credits)}
  end

  def leave_by_finder([leader | members]) do
    leader = TestClient.send_packet(leader, :client_matching_match_leave, <<>>)
    {leader, _} = TestClient.expect(leader, :server_matching_match_left, 15_000)
    {leader, 426} = change_world(leader)
    [loaded(leader) | members]
  end

  def leave_by_command(clients) do
    for m <- clients do
      m = chat(m, "!instance leave")
      {m, 426} = change_world(m)
      loaded(m)
    end
  end
end
