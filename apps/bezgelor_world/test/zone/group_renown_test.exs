defmodule BezgelorWorld.Zone.GroupRenownTest do
  @moduledoc """
  Renown paid to a group for a kill, through a real zone instance and the database.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  import BezgelorWorld.ScriptCase,
    only: [connection: 0, connection: 1, enter: 3, eventually: 2, script_errors: 1, start_zone: 0, start_zone: 1]

  import ExUnit.CaptureIO

  alias BezgelorCore.{AI, GroupRenown}
  alias BezgelorDb.{Authorization, Inventory, Repo, WriteBehind}
  alias BezgelorDb.Authorization.Sync
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Account.Tier
  alias BezgelorWorld.Group.{Core, Manager}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Rewards.RotationEssence
  alias BezgelorWorld.Zone.Instance

  # Famished Boreal Snowstalker: Creature2Difficulty 4 (Challenger, weight 60).
  @snowstalker 11_441
  @difficulty 4
  @at {100.0, 10.0, 100.0}
  @quest 9_935

  setup do
    capture_io(fn -> Sync.run() end)

    on_exit(fn ->
      for id <- Process.get(:renown_characters, []), do: MemoryStore.reset(id)
    end)

    :ok
  end

  defp character!(prefix, level, opts \\ []) do
    account = create_account(prefix)

    character =
      create_character!(account.id, %{level: level, class: 1, world_id: 426, world_zone_id: 647})

    if Keyword.get(opts, :signature, false), do: make_signature(account), else: make_free(account)
    Process.put(:renown_characters, [character.id | Process.get(:renown_characters, [])])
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
        character: [level: level, account_id: p.account.id, name: p.name]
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

    case attackers do
      [only] ->
        {:ok, :killed, _} = Instance.damage_creature(zone, creature, only.guid, 10_000)

      [first, second] ->
        {:ok, :damaged, _} = Instance.damage_creature(zone, creature, first.guid, 1)
        {:ok, :killed, _} = Instance.damage_creature(zone, creature, second.guid, 10_000)
    end

    creature
  end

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
    zone = start_zone()
    a = join(zone, character!("renownA", 50))
    b = join(zone, character!("renownB", 50))
    :ok = group!(zone, [a, b])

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
    zone = start_zone()
    a = join(zone, character!("renownAlone", 50))
    kill(zone, [a])
    assert renown(a.id) == 0
  end

  test "two strangers without a group: nothing" do
    zone = start_zone()
    a = join(zone, character!("renownStrA", 50))
    b = join(zone, character!("renownStrB", 50))
    kill(zone, [a, b])
    assert renown(a.id) == 0
    assert renown(b.id) == 0
  end

  test "one hits, the member beside only stands there: nothing for either" do
    zone = start_zone()
    a = join(zone, character!("renownOneA", 50))
    b = join(zone, character!("renownOneB", 50))
    :ok = group!(zone, [a, b])
    kill(zone, [a])
    assert renown(a.id) == 0
    assert renown(b.id) == 0
  end

  test "two hit, a third member stands beside: three paid at three's share" do
    zone = start_zone()
    a = join(zone, character!("renownThrA", 50))
    b = join(zone, character!("renownThrB", 50))
    c = join(zone, character!("renownThrC", 50))
    :ok = group!(zone, [a, b, c])
    kill(zone, [a, b])
    expected = GroupRenown.amount(@difficulty, 50, 3, false)
    assert expected == 18
    assert renown(a.id) == expected
    assert renown(b.id) == expected
    assert renown(c.id) == expected
  end

  test "a member who only heals the hitter counts as taking part" do
    zone = start_zone()
    a = join(zone, character!("renownHealA", 50))
    b = join(zone, character!("renownHealB", 50))
    :ok = group!(zone, [a, b])

    {world_id, _} = zone
    creature = spawn_creature(world_id, @at, creature_id: @snowstalker, health: 1_000, level: 50)
    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, a.guid, 1)

    # A heal puts its healer on the creature's threat list (Zone.HealThreat.add_share); the same list
    # entry is made here.
    :ok =
      Instance.update_creature(zone, creature, fn c ->
        %{c | ai: AI.add_threat(c.ai, b.guid, 100)}
      end)

    {:ok, :killed, _} = Instance.damage_creature(zone, creature, a.guid, 10_000)
    expected = GroupRenown.amount(@difficulty, 50, 2, false)
    assert renown(a.id) == expected
    assert renown(b.id) == expected
  end

  test "a raid group in the open world: nothing" do
    zone = start_zone()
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
    zone = start_zone()
    low = join(zone, character!("renownLvlLow", 40))
    high = join(zone, character!("renownLvlHigh", 50))
    :ok = group!(zone, [low, high])
    kill(zone, [low, high], level: 50)
    expected = GroupRenown.amount(@difficulty, 50, 2, false)
    assert renown(low.id) == expected
    assert renown(high.id) == expected

    zone2 = start_zone()
    high2 = join(zone2, character!("renownLvlHigh2", 50))
    high3 = join(zone2, character!("renownLvlHigh3", 50))
    :ok = group!(zone2, [high2, high3])
    kill(zone2, [high2, high3], level: 40)
    assert renown(high2.id) == 0
    assert renown(high3.id) == 0
  end

  test "the open world stops at the daily limit; a dungeon pays on" do
    zone = start_zone()
    a = join(zone, character!("renownDayA", 50))
    b = join(zone, character!("renownDayB", 50))
    :ok = group!(zone, [a, b])
    set_day_count!(a.id, 4_990)
    set_day_count!(b.id, 4_990)
    kill(zone, [a, b])
    assert renown(a.id) == 10
    assert renown(b.id) == 10
    kill(zone, [a, b])
    assert renown(a.id) == 10
    assert renown(b.id) == 10

    dungeon =
      start_zone(world_id: 382, instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []})

    c = join(dungeon, character!("renownDunC", 50))
    d = join(dungeon, character!("renownDunD", 50))
    :ok = group!(dungeon, [c, d])
    set_day_count!(c.id, 5_000)
    set_day_count!(d.id, 5_000)
    kill(dungeon, [c, d])
    expected = GroupRenown.amount(@difficulty, 50, 2, false)
    assert renown(c.id) == expected
    assert renown(d.id) == expected
  end

  test "an account with the Signature permission gets a quarter more" do
    zone = start_zone()
    a = join(zone, character!("renownSig", 50, signature: true))
    b = join(zone, character!("renownBasic", 50))
    :ok = group!(zone, [a, b])
    kill(zone, [a, b])
    assert renown(a.id) == GroupRenown.amount(@difficulty, 50, 2, true)
    assert renown(a.id) == 15
    assert renown(b.id) == GroupRenown.amount(@difficulty, 50, 2, false)
    assert renown(b.id) == 12
  end

  test "the contract 9935 moves by what was paid" do
    zone = start_zone()
    a = character!("renownQuestA", 50)

    MemoryStore.save_quest(a.id, %{id: @quest, state: 1, flags: 0, objectives: [0], reset: nil})
    a = join(zone, a)
    b = join(zone, character!("renownQuestB", 50))
    :ok = group!(zone, [a, b])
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
    zone = start_zone()
    a = join(zone, character!("renownSlowA", 50))
    b = join(zone, character!("renownSlowB", 50))
    :ok = group!(zone, [a, b])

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
    assert await_written(a.id, 3_000) >= asked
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
