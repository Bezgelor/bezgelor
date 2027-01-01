defmodule BezgelorWorld.Zone.GroupRenownTest do
  @moduledoc """
  Renown paid to a group for a kill, through a real zone instance and the database.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  import BezgelorWorld.ScriptCase,
    only: [connection: 1, enter: 3, eventually: 2, script_errors: 1]

  import ExUnit.CaptureIO

  alias BezgelorCore.{AI, GroupRenown}
  alias BezgelorData.Store
  alias BezgelorDb.{Authorization, BotNames, Bots, Inventory, Repo, WriteBehind}
  alias BezgelorDb.Authorization.Sync
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Account.Tier
  alias BezgelorWorld.Group.{Core, Manager}
  alias BezgelorWorld.KillExperience
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Rewards.RotationEssence
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}
  alias Ecto.Adapters.SQL.Sandbox

  # Famished Boreal Snowstalker: Creature2Difficulty 4 (Challenger, weight 60).
  @snowstalker 11_441
  @difficulty 4
  # Enslaved Probe, called during a fight in the Ruins of Kel Voreth.
  @called 37_791
  @at {100.0, 10.0, 100.0}
  @quest 9_935
  # Regenerative Pulse (Spellslinger, Spell4Base): a direct heal on the most injured player it reaches.
  @pulse 23_959
  # Stormtalon's Lair, whose normal run scales its players to level 20.
  @dungeon 382

  setup do
    capture_io(fn -> Sync.run() end)
    :ok
  end

  # `ScriptCase.start_zone/1` gives the test and the zone a database connection of their own beside the one
  # `DataCase` shares, and what is written on one is not seen on the other. A character's background writer
  # uses the shared one, so the test hands its own back: then all of them use the same.
  defp open_zone(opts \\ []) do
    zone = BezgelorWorld.ScriptCase.start_zone(opts)
    Sandbox.checkin(Repo)
    zone
  end

  defp character!(prefix, level, opts \\ []) do
    account = opts[:account] || create_account(prefix)

    attrs = %{level: level, class: 1, world_id: 426, world_zone_id: 647}
    attrs = if name = opts[:name], do: Map.put(attrs, :name, name), else: attrs
    character = create_character!(account.id, attrs)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    if Keyword.get(opts, :signature, false), do: make_signature(account), else: make_free(account)
    %{account: account, id: character.id, name: character.name, level: level}
  end

  defp make_free(account) do
    if role = Authorization.get_role_by_name("Player"), do: Authorization.remove_role(account, role)
    refute Authorization.has_permission?(account.id, "account.signature")
  end

  defp make_signature(account) do
    unless Authorization.has_permission?(account.id, "account.signature") do
      {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name("Player"))
    end

    assert Tier.of(account.id) == 1
  end

  defp tagged_connection(tag) do
    test = self()
    connection(spawn_link(fn -> relay(test, tag) end))
  end

  defp relay(test, tag) do
    receive do
      msg -> send(test, {tag, msg})
    end

    relay(test, tag)
  end

  defp join(zone, p, opts \\ []) do
    level = Keyword.get(opts, :level, p.level)
    conn = tagged_connection(p.id)

    guid =
      enter(zone, conn,
        id: p.id,
        position: @at,
        character:
          [level: level, account_id: p.account.id, name: p.name] ++
            Keyword.get(opts, :character, [])
      )

    Map.merge(p, %{guid: guid, conn: conn, level: level})
  end

  defp group!(zone, members) do
    [leader | rest] = members
    {world_id, instance_id} = zone

    for m <- members do
      Manager.player_online(m.id, %{
        name: m.name,
        faction: 167,
        race: 1,
        class: 1,
        sex: 0,
        level: m.level,
        path: 0,
        guid: m.guid,
        connection: m.conn,
        world_id: world_id,
        world_zone_id: 0,
        instance_id: instance_id,
        position: @at,
        health: 1_000,
        health_max: 1_000
      })
    end

    Manager.sync()

    for m <- rest do
      Manager.request(:invite, [leader.id, m.name, System.monotonic_time(:millisecond)])
      Manager.sync()
      Manager.request(:invite_response, [m.id, Manager.group_id(leader.id), true])
      Manager.sync()
    end

    on_exit(fn ->
      Manager.request(:leave, [leader.id, Manager.group_id(leader.id) || 0, true])
      Manager.sync()
      for m <- members, do: Manager.player_offline(m.id)
    end)

    assert Enum.sort(Manager.members(leader.id)) == Enum.sort(Enum.map(members, & &1.id))
    Manager.group_id(leader.id)
  end

  defp kill(zone, attackers, opts \\ []) do
    {world_id, _} = zone
    level = Keyword.get(opts, :level, 50)
    creature_id = Keyword.get(opts, :creature_id, @snowstalker)
    creature = spawn_creature(world_id, @at, creature_id: creature_id, health: 1_000, level: level)
    if change = opts[:creature], do: :ok = Instance.update_creature(zone, creature, change)
    finish(zone, creature, attackers)
  end

  # Each of `attackers` hits once, the last of them kills.
  defp finish(zone, creature, attackers) do
    {hitters, [killer]} = Enum.split(attackers, -1)
    for p <- hitters, do: {:ok, :damaged, _} = Instance.damage_creature(zone, creature, p.guid, 1)
    {:ok, :killed, _} = Instance.damage_creature(zone, creature, killer.guid, 10_000)
    creature
  end

  defp creature(zone, guid), do: zone_state(zone).zone_creatures.creatures[guid]

  defp zone_state({world_id, instance_id}),
    do: :sys.get_state(Instance.via_tuple(world_id, instance_id))

  defp renown(cid) do
    WriteBehind.flush(cid, :all)
    Inventory.get_currency(cid, :renown)
  end

  defp set_day_count!(cid, count) do
    day = RotationEssence.quest_day(DateTime.utc_now())
    currency = Inventory.get_or_create_currency(cid)
    {:ok, _} = currency |> Ecto.Changeset.change(renown_day: day, renown_day_count: count) |> Repo.update()
    day
  end

  defp await_rewards(tag, timeout \\ 2_000) do
    collect_rewards(tag, %{}, System.monotonic_time(:millisecond) + timeout)
  end

  defp collect_rewards(tag, acc, deadline) do
    if acc[:channel] != nil and acc[:combat] != nil do
      acc
    else
      left = max(deadline - System.monotonic_time(:millisecond), 0)

      receive do
        {^tag, {:sent, :server_channel_update_loot, data, _}} ->
          {:ok, currency, r} = PacketReader.read_bits(PacketReader.new(data), 4)
          {:ok, amount, _} = PacketReader.read_bits(r, 64)
          collect_rewards(tag, Map.put(acc, :channel, {currency, amount}), deadline)

        {^tag, {:sent, :server_combat_reward, data, _}} ->
          {:ok, stat, r} = PacketReader.read_bits(PacketReader.new(data), 5)
          {:ok, total, _} = PacketReader.read_bits(r, 64)
          collect_rewards(tag, Map.put(acc, :combat, {stat, total}), deadline)

        {^tag, _other} ->
          collect_rewards(tag, acc, deadline)
      after
        left -> acc
      end
    end
  end

  test "two of a group hit: both paid, and the packets with the new total arrive" do
    zone = open_zone()
    a = join(zone, character!("renownA", 50))
    b = join(zone, character!("renownB", 50))
    group!(zone, [a, b])

    kill(zone, [a, b])
    expected = GroupRenown.amount(@difficulty, 50, 2, false)
    assert expected == 12
    assert renown(a.id) == expected
    assert renown(b.id) == expected
    assert %{channel: {2, 12}, combat: {1, 12}} = await_rewards(a.id)
    assert %{channel: {2, 12}, combat: {1, 12}} = await_rewards(b.id)
    assert script_errors(zone) == []
  end

  test "alone: nothing" do
    zone = open_zone()
    a = join(zone, character!("renownAlone", 50))
    kill(zone, [a])
    assert renown(a.id) == 0
  end

  test "two strangers without a group: nothing" do
    zone = open_zone()
    a = join(zone, character!("renownStrA", 50))
    b = join(zone, character!("renownStrB", 50))
    kill(zone, [a, b])
    assert renown(a.id) == 0
    assert renown(b.id) == 0
  end

  test "one hits, the member beside only stands there: nothing for either" do
    zone = open_zone()
    a = join(zone, character!("renownOneA", 50))
    b = join(zone, character!("renownOneB", 50))
    group!(zone, [a, b])
    kill(zone, [a])
    assert renown(a.id) == 0
    assert renown(b.id) == 0
  end

  test "two hit, a third member stands beside: three paid at three's share" do
    zone = open_zone()
    a = join(zone, character!("renownThrA", 50))
    b = join(zone, character!("renownThrB", 50))
    c = join(zone, character!("renownThrC", 50))
    group!(zone, [a, b, c])
    kill(zone, [a, b])
    expected = GroupRenown.amount(@difficulty, 50, 3, false)
    assert expected == 18
    assert renown(a.id) == expected
    assert renown(b.id) == expected
    assert renown(c.id) == expected
  end

  test "one hits, the other only drew its attention: nothing for either" do
    zone = open_zone()
    a = join(zone, character!("renownAttA", 50))
    b = join(zone, character!("renownAttB", 50))
    group!(zone, [a, b])

    kill(zone, [a], creature: fn c -> %{c | ai: AI.enter_combat(c.ai, b.guid)} end)
    assert renown(a.id) == 0
    assert renown(b.id) == 0
  end

  test "one hits, one only heals the hitter, a third stands beside: three paid at three's share" do
    zone = open_zone()
    a = join(zone, character!("renownHealA", 50))
    b = join(zone, character!("renownHealB", 50), character: [class: 7])
    c = join(zone, character!("renownHealC", 50))
    group!(zone, [a, b, c])

    {world_id, _} = zone
    creature = spawn_creature(world_id, @at, creature_id: @snowstalker, health: 1_000, level: 50)

    # Loading the spec sets a player's maximum health, so the test's own comes after it.
    assert eventually(
             fn -> Enum.all?([a, b, c], &zone_state(zone).player_info[&1.guid][:spec]) end,
             5_000
           )

    # The hitter is the most injured of the three and survives the creature; the healer has Support Power.
    for {p, health} <- [{a, 500_000}, {b, 1_000_000}, {c, 1_000_000}] do
      :ok =
        Instance.update_entity(
          zone,
          p.guid,
          &(%{&1 | health: health, max_health: 1_000_000}
            |> Map.put(:properties, %{35 => 2_000.0, 36 => 2_000.0}))
        )
    end

    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, a.guid, 1)
    refute CreatureCombat.took_part?(creature(zone, creature), b.guid)

    # From behind the hitter, facing them.
    {x, y, z} = @at
    Instance.player_moved(zone, b.guid, {x, y, z + 4.0}, {0.0, 0.0, 0.0})
    {:ok, %{id: pulse}} = Store.get_spell4_for_tier(@pulse, 1)

    Instance.cast_spell(zone, b.guid, %{
      spell4_id: pulse,
      target_id: a.guid,
      user_initiated: false
    })

    assert eventually(
             fn -> CreatureCombat.took_part?(creature(zone, creature), b.guid) end,
             5_000
           )

    refute CreatureCombat.took_part?(creature(zone, creature), c.guid)
    refute is_map_key(creature(zone, creature)[:hit_at], b.guid)

    finish(zone, creature, [a])
    expected = GroupRenown.amount(@difficulty, 50, 3, false)
    for p <- [a, b, c], do: assert(renown(p.id) == expected)
  end

  test "two groups at one creature: each is paid by its own size, and one who left gets nothing" do
    zone = open_zone()
    [a, b] = pair = for n <- ["A", "B"], do: join(zone, character!("renownTwoG" <> n, 50))

    [c, d, e, f] =
      four = for n <- ["C", "D", "E", "F"], do: join(zone, character!("renownTwoG" <> n, 50))

    first = group!(zone, pair)
    second = group!(zone, four)
    assert first != second

    creature =
      spawn_creature(elem(zone, 0), @at, creature_id: @snowstalker, health: 1_000, level: 50)

    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, f.guid, 1)
    Manager.leave_group(f.id, second)
    Manager.sync()
    assert length(Manager.members(c.id)) == 3

    finish(zone, creature, [a, c, d, b])
    for p <- [a, b], do: assert(renown(p.id) == GroupRenown.amount(@difficulty, 50, 2, false))
    for p <- [c, d, e], do: assert(renown(p.id) == GroupRenown.amount(@difficulty, 50, 3, false))
    assert renown(f.id) == 0
  end

  test "a bot neither counts nor is paid" do
    zone = open_zone()
    name = "Bot" <> for(_ <- 1..8, into: "", do: <<Enum.random(?a..?z)>>)
    :ok = BotNames.reserve(name, 1)
    a = join(zone, character!("renownBotA", 50))
    {:ok, account} = Bots.create_account()
    bot = join(zone, character!("renownBotB", 50, name: name, account: account))
    :ok = BotNames.given(name, bot.id)
    group!(zone, [a, bot])
    kill(zone, [bot, a])
    assert renown(a.id) == 0
    assert renown(bot.id) == 0
  end

  test "a creature that gives no experience gives no renown" do
    zone = open_zone()
    a = join(zone, character!("renownNoXpA", 50))
    b = join(zone, character!("renownNoXpB", 50))
    group!(zone, [a, b])
    kill(zone, [a, b], creature: &Map.put(&1, :script_flags, %{no_experience: true}))
    assert renown(a.id) == 0
    assert renown(b.id) == 0
  end

  test "an enemy that others call during a fight gives experience as before and no renown" do
    zone = open_zone()
    a = join(zone, character!("renownCallA", 50))
    b = join(zone, character!("renownCallB", 50))
    group!(zone, [a, b])

    {:ok, %{difficulty_id: difficulty}} = Store.get(:creatures, @called)
    assert GroupRenown.amount(difficulty, 50, 2, false) > 0
    assert KillExperience.gives?(@called, 50, 50, elem(zone, 0))

    kill(zone, [a, b], creature_id: @called)
    assert renown(a.id) == 0
    assert renown(b.id) == 0

    # The same two are paid for a creature nobody called.
    kill(zone, [a, b])
    assert renown(a.id) == 12
    assert renown(b.id) == 12
  end

  test "a raid group in the open world: nothing" do
    zone = open_zone()
    a = join(zone, character!("renownRaidA", 50))
    b = join(zone, character!("renownRaidB", 50))
    group_id = group!(zone, [a, b])
    Manager.request(:set_flags, [a.id, group_id, Core.flag(:raid)])
    Manager.sync()
    assert Manager.raid?(group_id)
    kill(zone, [a, b])
    assert renown(a.id) == 0
    assert renown(b.id) == 0
  end

  test "a level 40 member is paid for a level 50 creature, a level 50 member is not for a level 40 creature" do
    zone = open_zone()
    low = join(zone, character!("renownLvlLow", 40))
    high = join(zone, character!("renownLvlHigh", 50))
    group!(zone, [low, high])
    kill(zone, [low, high], level: 50)
    expected = GroupRenown.amount(@difficulty, 50, 2, false)
    assert renown(low.id) == expected
    assert renown(high.id) == expected

    zone2 = open_zone()
    high2 = join(zone2, character!("renownLvlHigh2", 50))
    high3 = join(zone2, character!("renownLvlHigh3", 50))
    group!(zone2, [high2, high3])
    kill(zone2, [high2, high3], level: 40)
    assert renown(high2.id) == 0
    assert renown(high3.id) == 0
  end

  test "the level before the kill counts: a member who reaches 50 with it is still paid" do
    {:ok, %{minXpForLevel: cap}} = Store.get_xp_per_level(50)
    zone = open_zone()
    a = join(zone, character!("renownLvlUpA", 49), character: [total_xp: cap - 1])
    b = join(zone, character!("renownLvlUpB", 49))
    group!(zone, [a, b])

    # A level 46 creature gives a level 49 player experience, a level 50 player none.
    kill(zone, [a, b], level: 46)
    assert zone_state(zone).entities[a.guid].level == 50
    expected = GroupRenown.amount(@difficulty, 46, 2, false)
    assert expected > 0
    assert renown(a.id) == expected
    assert renown(b.id) == expected
  end

  test "a mentor is judged by the level they mentor at" do
    zone = open_zone()
    high = join(zone, character!("renownMentor", 50))
    low = join(zone, character!("renownMentee", 20))
    group!(zone, [high, low])

    # Without mentoring the kill is too low for the level 50 player, and one alone is not paid.
    kill(zone, [high, low], level: 20)
    assert renown(high.id) == 0
    assert renown(low.id) == 0

    Instance.set_mentor_level(zone, high.guid, 20)
    kill(zone, [high, low], level: 20)
    expected = GroupRenown.amount(@difficulty, 20, 2, false)
    assert expected == 4
    assert renown(high.id) == expected
    assert renown(low.id) == expected

    Instance.set_mentor_level(zone, high.guid, nil)
    kill(zone, [high, low], level: 20)
    assert renown(high.id) == expected
    assert renown(low.id) == expected
  end

  test "a player whom the run scales down is judged by their own level" do
    zone =
      open_zone(
        world_id: @dungeon,
        instance: %{kind: :dungeon, owner: nil, difficulty: 0, rally: true, defeated: []}
      )

    high = join(zone, character!("renownRally", 50))
    low = join(zone, character!("renownRallyLow", 20))
    group!(zone, [high, low])
    assert zone_state(zone).player_info[high.guid].effective_level == 20
    kill(zone, [high, low], level: 20)
    assert renown(high.id) == 0
    assert renown(low.id) == 0
  end

  test "after the daily limit the open world pays a quarter; a dungeon pays on" do
    zone = open_zone()
    a = join(zone, character!("renownDayA", 50))
    b = join(zone, character!("renownDayB", 50))
    group!(zone, [a, b])
    set_day_count!(a.id, 4_990)
    set_day_count!(b.id, 4_990)

    # 12 each: the kill that crosses the limit pays the 10 up to it, and nothing for a quarter of 2.
    kill(zone, [a, b])
    assert renown(a.id) == 10
    assert renown(b.id) == 10
    # The first kill past it: a quarter of 12.
    kill(zone, [a, b])
    assert renown(a.id) == 13
    assert renown(b.id) == 13

    dungeon =
      open_zone(
        world_id: @dungeon,
        instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []}
      )

    c = join(dungeon, character!("renownDunC", 50))
    d = join(dungeon, character!("renownDunD", 50))
    group!(dungeon, [c, d])
    set_day_count!(c.id, 5_000)
    set_day_count!(d.id, 5_000)
    kill(dungeon, [c, d])
    expected = GroupRenown.amount(@difficulty, 50, 2, false)
    assert renown(c.id) == expected
    assert renown(d.id) == expected
  end

  test "an account with the Signature permission gets a quarter more" do
    zone = open_zone()
    a = join(zone, character!("renownSig", 50, signature: true))
    b = join(zone, character!("renownBasic", 50))
    group!(zone, [a, b])
    kill(zone, [a, b])
    assert renown(a.id) == GroupRenown.amount(@difficulty, 50, 2, true)
    assert renown(a.id) == 15
    assert renown(b.id) == GroupRenown.amount(@difficulty, 50, 2, false)
    assert renown(b.id) == 12
  end

  test "the contract 9935 moves by what was paid" do
    zone = open_zone()
    a = character!("renownQuestA", 50)

    MemoryStore.save_quest(a.id, %{id: @quest, state: 1, flags: 0, objectives: [0], reset: nil})
    a = join(zone, a)
    b = join(zone, character!("renownQuestB", 50))
    group!(zone, [a, b])
    kill(zone, [a, b])
    paid = renown(a.id)
    assert paid == 12

    assert eventually(
             fn ->
               a.id
               |> MemoryStore.dump()
               |> get_in([:quests, @quest, :objectives])
               |> then(fn objectives -> objectives != nil and hd(objectives) == paid end)
             end,
             2_000
           )
  end

  test "the kill does not wait: the zone answers a call well before the slow write ends" do
    zone = open_zone()
    a = join(zone, character!("renownSlowA", 50))
    b = join(zone, character!("renownSlowB", 50))
    group!(zone, [a, b])

    slow_ms = 1_000
    test = self()
    handler = "group-renown-slow-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:bezgelor_db, :write_behind, :written],
      fn _event, _m, meta, _ ->
        if meta.what == "group renown", do: send(test, {:renown_written, meta.character_id, now()})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    function = "bez_test_slow_renown_#{System.unique_integer([:positive])}"
    trigger = "bez_test_slow_renown_#{System.unique_integer([:positive])}"

    Repo.query!("""
    CREATE OR REPLACE FUNCTION #{function}() RETURNS trigger AS $$
    BEGIN PERFORM pg_sleep(#{slow_ms / 1000}); RETURN NEW; END $$ LANGUAGE plpgsql
    """)

    Repo.query!("""
    CREATE TRIGGER #{trigger} BEFORE INSERT OR UPDATE ON character_currencies
    FOR EACH ROW WHEN (NEW.character_id = #{a.id}) EXECUTE FUNCTION #{function}()
    """)

    asked = now()
    kill(zone, [a, b])
    Instance.info(zone)
    answered = now()
    assert answered - asked < slow_ms

    assert renown(a.id) == 12
    assert await_written(a.id, 3_000) > answered
  end

  defp await_written(cid, timeout) do
    receive do
      {:renown_written, ^cid, at} ->
        at

      {:renown_written, _other, _at} ->
        await_written(cid, timeout)
    after
      timeout -> flunk("no write of character #{cid} within #{timeout} ms")
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
