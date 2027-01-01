defmodule BezgelorWorld.Guild.EarningsTest do
  @moduledoc """
  What members earn for their guild by playing, through a real zone instance, group and database:
  a kill in a guild group becomes influence (GitHub #2929, #1454), and with guild taxes on 5% of
  looted money goes to the guild bank.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Guilds, WriteBehind}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Guild.{Manager, Permissions, Rules, Types}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database

  # Famished Boreal Snowstalker (a Challenger yeti).
  @snowstalker 11_441
  @position {4125.596, -686.9635, -5246.481}

  @reason_cheat 1
  @reason_quest 3

  # (`@tag world: id`: in an instance of that world)
  setup context do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    # experience and rewards saved to the database, as on a server
    store = Application.fetch_env!(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)
    Manager.reload()

    unique = 970_000 + System.unique_integer([:positive])
    {world_id, _} = zone = if context[:world], do: {context[:world], unique}, else: {unique, 1}
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, elem(zone, 1), %{id: world_id, name: "EarningsTest"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, elem(zone, 1))
      Application.put_env(:bezgelor_world, :quest_store, store)
      Manager.reload()
    end)

    {:ok, zone: zone, world_id: world_id, pid: pid}
  end

  # -- helpers ------------------------------------------------------------------

  # A player in the zone and online for guilds and groups; its packets come here as {:sent, name, ...}.
  defp join(ctx, name, facts \\ %{}) do
    facts = Map.merge(%{level: 10, total_xp: 0}, facts)
    c = player(name, level: facts.level).character
    test = self()

    conn =
      spawn_link(fn ->
        Stream.repeatedly(fn ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, name, opcode, data})
          end
        end)
        |> Stream.run()
      end)

    guid = EntityId.player(c.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: c.name,
      level: facts.level,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: c.id,
      name: c.name,
      class: c.class,
      race: 1,
      sex: 0,
      faction_id: 167,
      active_path: 0,
      world_id: ctx.world_id,
      world_zone_id: 0,
      title: 0
    }

    character = Map.merge(character, facts)

    :ok = Instance.enter(ctx.zone, entity, character, conn)
    Manager.login(c, conn)
    Manager.sync()
    %{cid: c.id, guid: guid, conn: conn, name: c.name}
  end

  # A guild of `members`, the first its leader.
  defp guild([leader | _] = members, opts \\ []) do
    {:ok, row} =
      Guilds.create(%{
        type: Keyword.get(opts, :type, 1),
        name: "Guild #{System.unique_integer([:positive])}",
        flags: Keyword.get(opts, :flags, 0),
        leader_id: leader.cid,
        data: Keyword.get(opts, :data, %{}),
        ranks: Permissions.default_ranks(1, "Leader", "Council", "Member")
      })

    {:ok, _} = Guilds.apply_ops(for m <- tl(members), do: {:member, row.id, m.cid, %{rank: 9}})
    Manager.reload()
    row.id
  end

  defp group([leader | _] = members) do
    {:ok, id} = Groups.form_group(Enum.map(members, & &1.cid), leader.cid)
    Groups.sync()

    on_exit(fn ->
      for m <- members, do: Groups.leave_group(m.cid, id)
      for m <- members, do: Groups.player_offline(m.cid)
      Groups.sync()
    end)

    id
  end

  # `by` kills a creature of `level`; the experience each player has gained since entering, by cid.
  defp kill(ctx, by, times \\ 1, level \\ 10) do
    for _ <- 1..times do
      {:ok, creature} = CreatureManager.spawn_creature(1, @position, ctx.world_id)

      :ok =
        Instance.update_creature(ctx.zone, creature, fn c ->
          entity = %{c.entity | creature_id: @snowstalker, health: 30, max_health: 30, level: level, faction: 1208}

          c
          |> Map.put(:entity, Map.put(entity, :properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0}))
          |> Map.put(:spawn_def, %{faction1: 1208, faction2: 1208, entity_type: 0})
        end)

      {:ok, :killed, _} = CreatureManager.damage_creature(ctx.world_id, creature, by.guid, 100)
    end

    gained(ctx)
  end

  # `by` kills a `creature_id` of `level` that came with `spawn_def`; what the guild gets for it on a
  # new day, with nothing left over from before.
  defp influence_for(ctx, gid, by, creature_id, level, spawn_def) do
    before = influence(gid)
    {:ok, _} = Guilds.apply_ops([{:data, gid, %{bonus_day: ~D[2020-01-01]}}])
    Manager.reload()
    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, put_creature(ctx, creature_id, level, spawn_def), by.guid, 100)
    gained(ctx)
    influence(gid) - before
  end

  defp put_creature(ctx, creature_id, level, spawn_def) do
    {:ok, guid} = Instance.spawn_creature(ctx.zone, 1, @position)

    :ok =
      Instance.update_creature(ctx.zone, guid, fn c ->
        entity = %{c.entity | creature_id: creature_id, health: 30, max_health: 30, level: level, faction: 1322}

        c
        |> Map.put(:entity, Map.put(entity, :properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0}))
        |> Map.put(:spawn_def, Map.merge(%{faction1: 1322, faction2: 1322, entity_type: 0}, spawn_def))
      end)

    guid
  end

  defp gained(ctx) do
    for {_, %{character: c}} <- :sys.get_state(ctx.pid).player_info, into: %{}, do: {c.id, c.total_xp}
  end

  # What the zone knows of each player's progress, by cid.
  defp characters(ctx) do
    for {_, %{character: c}} <- :sys.get_state(ctx.pid).player_info,
        into: %{},
        do: {c.id, Map.take(c, [:level, :total_xp, :rest_bonus_xp])}
  end

  # What the database holds of the same.
  defp saved(players),
    do: for(p <- players, do: Map.take(BezgelorDb.Characters.get_character(p.cid), [:level, :total_xp, :rest_bonus_xp]))

  # The stats (Stat enum) sent as whole numbers so far: unit id 32 bits, stat 5 bits.
  @stat_level 10
  defp stats_sent do
    receive do
      {:sent, _, :server_entity_stat_update_integer, data} ->
        {:ok, _, r} = PacketReader.read_bits(PacketReader.new(data), 32)
        {:ok, stat, _} = PacketReader.read_bits(r, 5)
        [stat | stats_sent()]
    after
      0 -> []
    end
  end

  # The guild's influence once what was counted is paid: the database and the manager agree.
  defp influence(gid) do
    Manager.pay_earned()
    saved = Guilds.get(gid).data.influence
    assert Manager.state().guilds[gid].influence == saved
    saved
  end

  # This week's Elder Points, once what was queued is written.
  defp elder_points(p), do: DbInventory.elder_points(p.cid, BezgelorWorld.ElderPoints.week_start()).weekly

  defp credits(p) do
    :ok = WriteBehind.flush(p.cid)
    DbInventory.get_currency(p.cid, :gold)
  end

  # The guild's bank once what was counted is paid: the database and the manager agree.
  defp bank(gid) do
    Manager.pay_earned()
    saved = Guilds.get(gid).data.money
    assert Manager.state().guilds[gid].money == saved
    saved
  end

  # `p` walks over a cash pinata of `copper` (what a kill drops, `/c loot pinata`).
  defp loot(ctx, p, copper) do
    before = MapSet.new(Instance.loot_list(ctx.pid).drops, & &1.id)
    BezgelorWorld.Loot.Commands.run(["pinata", "#{copper}"], ctx.zone, p.guid, nil)
    [drop] = Enum.reject(Instance.loot_list(ctx.pid).drops, &(&1.id in before))
    Instance.loot(ctx.zone, p.guid, {:loot_item, drop.id})
    assert Instance.loot_list(ctx.pid).drops |> Enum.all?(&(&1.id != drop.id))
  end

  # The SQL writes to guild tables while `fun` runs, by any process.
  defp guild_writes(fun) do
    test = self()
    id = "guild-writes-#{System.unique_integer()}"

    :telemetry.attach(
      id,
      [:bezgelor_db, :repo, :query],
      fn _, _, %{query: sql}, _ -> if sql =~ ~r/\A(UPDATE|INSERT INTO|DELETE FROM) "guild/, do: send(test, {:write, sql}) end,
      nil
    )

    fun.()
    :telemetry.detach(id)
    writes([])
  end

  defp writes(seen) do
    receive do
      {:write, sql} -> writes([sql | seen])
    after
      0 -> seen
    end
  end

  # -- influence ----------------------------------------------------------------

  describe "influence" do
    test "a kill grouped with a guildie earns 1 for every 10 experience, both members' counted", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n)
      gid = guild([a, b])
      group([a, b])

      xp = kill(ctx, a)
      assert xp[a.cid] > 0 and xp[b.cid] == xp[a.cid]
      assert influence(gid) == div(xp[a.cid] + xp[b.cid], 10)
    end

    test "every guildie in the group near the kill adds as much again", ctx do
      [a, b, c] = for n <- ~w(Ann Bob Cat), do: join(ctx, n)
      gid = guild([a, b, c])
      group([a, b, c])

      xp = kill(ctx, a, 5)
      assert influence(gid) == div(3 * xp[a.cid], 10)
    end

    test "alone, a guild member earns none", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n)
      gid = guild([a, b])

      assert kill(ctx, a, 3)[a.cid] > 0
      assert influence(gid) == 0
    end

    test "grouped with players of other guilds or none, a member earns none", ctx do
      [a, b, c, d] = for n <- ~w(Ann Bob Cat Dan), do: join(ctx, n)
      mine = guild([a, d])
      other = guild([b])
      group([a, b, c])

      assert kill(ctx, a, 3)[a.cid] > 0
      assert influence(mine) == 0
      assert influence(other) == 0
    end

    test "an outsider in a guild group neither stops the guildies nor adds to them", ctx do
      [a, b, c] = for n <- ~w(Ann Bob Cat), do: join(ctx, n)
      gid = guild([a, b])
      other = guild([c])
      group([a, b, c])

      xp = kill(ctx, a, 5)
      assert xp[c.cid] == xp[a.cid]
      assert influence(gid) == div(2 * xp[a.cid], 10)
      assert influence(other) == 0
    end

    test "a guildie who is offline does not make a guild group", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n)
      gid = guild([a, b])
      group([a, b])
      Manager.logout(b.cid)

      kill(ctx, a, 3)
      assert influence(gid) == 0
    end

    test "sharing a circle is not sharing a guild", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n)
      circle = guild([a, b], type: 2)
      group([a, b])

      kill(ctx, a, 3)
      assert influence(circle) == 0
    end

    test "quest experience counts; a GM's grant and a battleground's do not", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n)
      gid = guild([a, b])
      group([a, b])

      Instance.grant_xp(ctx.zone, a.guid, 500, @reason_cheat)
      assert gained(ctx)[a.cid] == 500
      assert influence(gid) == 0

      Instance.grant_xp(ctx.zone, a.guid, 500, @reason_quest)
      assert gained(ctx)[a.cid] == 1000
      assert influence(gid) == 50

      :sys.replace_state(ctx.pid, &put_in(&1.player_info[a.guid][:pvp_team], 0))
      Instance.grant_xp(ctx.zone, a.guid, 500, @reason_quest)
      assert gained(ctx)[a.cid] == 1500
      assert influence(gid) == 50
    end

    test "small gains add up instead of being rounded away", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n)
      gid = guild([a, b])
      group([a, b])

      for _ <- 1..5, do: Instance.grant_xp(ctx.zone, a.guid, 5, @reason_quest)
      gained(ctx)
      assert influence(gid) == 2

      # the 5 experience left over from that payment, and 5 more
      Instance.grant_xp(ctx.zone, a.guid, 5, @reason_quest)
      gained(ctx)
      assert influence(gid) == 3
    end

    # Level 50, with experience and a rested pool left from before the cap.
    @capped %{level: 50, total_xp: 26_400_000, rest_bonus_xp: 5_000}
    # What a level 50 Challenger is worth: 1% of the span of level 49 (KillExperience.for_guild/3).
    @capped_kill 24_981

    test "two level 50s grouped earn from kills, and gain no experience themselves", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n, @capped)
      gid = guild([a, b])
      group([a, b])
      {before, saved} = {characters(ctx), saved([a, b])}

      kill(ctx, a, 2, 50)
      assert influence(gid) == div(2 * 2 * @capped_kill, 10)

      # their experience, level and rested pool stay, in the zone and in the database, and no
      # experience, level or OmniBits packet is sent
      assert characters(ctx) == before
      assert saved([a, b]) == saved
      refute_received {:sent, _, :server_experience_gained, _}
      refute @stat_level in stats_sent()
      refute_received {:sent, _, :server_channel_update_loot, _}
    end

    # (the points of a Challenger are the experience it is worth, `@capped_kill`)
    test "a level 50's kills give Elder Points: to each of a group, or alone", ctx do
      [a, b, c] = for n <- ~w(Ann Bob Cid), do: join(ctx, n, @capped)
      group([a, b])

      kill(ctx, a, 2, 50)
      for p <- [a, b], do: assert(elder_points(p) == 2 * @capped_kill)
      assert elder_points(c) == 0

      assert_receive {:sent, "Ann", :server_elder_points,
                      <<@capped_kill::little-32, @capped_kill::little-32, @capped_kill::little-32, 0::64>>}

      kill(ctx, c, 1, 50)
      assert elder_points(c) == @capped_kill
      assert elder_points(a) == 2 * @capped_kill
    end

    test "a level 50's kill drops OmniBits for each credited player, one drop a minute, and a grey one none", ctx do
      [a, b] =
        for n <- ~w(Ann Bob) do
          {:ok, account} = BezgelorDb.Accounts.create_account("omni#{System.unique_integer([:positive])}@test.com", "password123")
          Map.put(join(ctx, n, Map.put(@capped, :account_id, account.id)), :account_id, account.id)
        end

      group([a, b])
      omnibits = fn -> for p <- [a, b], do: BezgelorWorld.Account.OmniBits.earned_this_week(p.account_id) end

      kill(ctx, a, 1, 46)
      assert omnibits.() == [0, 0]

      kill(ctx, a, 2, 50)
      assert omnibits.() == [1, 1]
      for name <- ~w(Ann Bob), do: assert_receive({:sent, ^name, :server_account_currency_grant, _})
    end

    test "a level 50 gets no Elder Points from a grey creature, and a level 49 none at all", ctx do
      [a, b] = [join(ctx, "Ann", @capped), join(ctx, "Bob", %{level: 49, total_xp: 24_000_000})]
      kill(ctx, a, 1, 46)
      kill(ctx, b, 1, 50)
      for p <- [a, b], do: assert(elder_points(p) == 0)
      assert_receive {:sent, "Bob", :server_experience_gained, _}
      refute_received {:sent, _, :server_elder_points, _}
    end

    test "a level 50's quest counts with its own experience, and gives the player Elder Points", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n, @capped)
      gid = guild([a, b])
      group([a, b])
      before = characters(ctx)

      Instance.grant_xp(ctx.zone, a.guid, 75_000, @reason_quest)
      gained(ctx)
      # not half as much again from the rested pool, which is not spent at the cap
      assert influence(gid) == 7_500
      assert characters(ctx) == before
      refute_received {:sent, _, :server_experience_gained, _}
      assert_received {:sent, "Ann", :server_elder_points, <<75_000::little-32, _::binary>>}

      # a GM's grant counts for nobody
      Instance.grant_xp(ctx.zone, a.guid, 75_000, @reason_cheat)
      gained(ctx)
      assert influence(gid) == 7_500
      refute_received {:sent, _, :server_elder_points, _}
    end

    test "a level 50 alone earns none, from kills or quests", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n, @capped)
      gid = guild([a, b])

      kill(ctx, a, 3, 50)
      Instance.grant_xp(ctx.zone, a.guid, 75_000, @reason_quest)
      gained(ctx)
      assert influence(gid) == 0
    end

    test "a level 50 earns none from grey creatures, or in a battleground", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n, @capped)
      gid = guild([a, b])
      group([a, b])

      kill(ctx, a, 1, 46)
      assert influence(gid) == 0

      for p <- [a, b], do: :sys.replace_state(ctx.pid, &put_in(&1.player_info[p.guid][:pvp_team], 0))
      kill(ctx, a, 1, 50)
      assert influence(gid) == 0
    end

    # Protogames Academy: Wrathbone is a boss of it, Gromka's Fire Totem is not.
    @wrathbone 67_944
    @fire_totem 67_609

    # (`Zone.Loot.add_experience/2` decides which adds pay, for the player and so for the guild)
    for {level, who} <- [{10, "level 10s"}, {50, "level 50s, whose kills only the guild counts"}] do
      @tag world: 3173
      test "a boss's add that gives no experience gives the guild none: #{who}", ctx do
        level = unquote(level)
        [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n, %{level: level})
        gid = guild([a, b])
        group([a, b])
        boss = put_creature(ctx, @wrathbone, level, %{})
        earned = &influence_for(ctx, gid, a, @fire_totem, level, &1)

        nobodys = earned.(%{})
        assert nobodys > 0
        assert earned.(%{add_of: boss}) == 0
        assert earned.(%{summon: boss}) == 0

        # of adds with a number, the first so many of a run pay
        assert for(_ <- 1..3, do: earned.(%{add_of: boss, experience: 1})) == [nobodys, 0, 0]

        # one whose spawn says it gives none
        assert earned.(%{experience: false}) == 0
        # and a loose one still pays
        assert earned.(%{}) == nobodys
      end
    end

    # Crimelords of Whitevale: Overbot, whose own XpMultiplier is 10, his rank's 25. The guild counts his own
    # (KillExperience.for_guild/3), though a player below the cap is paid by his rank there (for_kill/4).
    @tag world: 1323
    test "two level 50s' kill in an adventure counts by the creature's own XpMultiplier", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n, @capped)
      gid = guild([a, b])
      group([a, b])

      # 1% of the span of level 49 (2,498,080), ten times, for each of the two; 10 experience are 1 influence.
      influence = influence_for(ctx, gid, a, 23_809, 50, %{})
      assert influence in 49_961..49_962

      # Their own Elder Points are by his rank, 25 for 10, as experience is below the cap.
      for p <- [a, b], do: assert_in_delta(elder_points(p), influence * 10 / 2 * 25 / 10, 20)
    end

    test "two level 50s stop at the day's 200,000 like anyone", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n, @capped)
      today = Rules.influence_day(DateTime.utc_now())
      # one kill short of the day's allowance, and a little
      gid = guild([a, b], data: %{influence: 195_100, bonus_influence: 4_900, bonus_day: today})
      group([a, b])

      kill(ctx, a, 1, 50)
      assert influence(gid) == 200_000
      kill(ctx, a, 3, 50)
      assert influence(gid) == 200_000
      assert %{bonus_influence: 0, bonus_day: ^today} = Guilds.get(gid).data
    end

    test "a guild earns 200,000 a day, and again the next day", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n)
      today = Rules.influence_day(DateTime.utc_now())
      gid = guild([a, b], data: %{influence: 199_995, bonus_influence: 5, bonus_day: today})
      group([a, b])

      Instance.grant_xp(ctx.zone, a.guid, 1_000, @reason_quest)
      gained(ctx)
      assert influence(gid) == 200_000
      assert %{bonus_influence: 0, bonus_day: ^today} = Guilds.get(gid).data

      Instance.grant_xp(ctx.zone, a.guid, 1_000, @reason_quest)
      gained(ctx)
      assert influence(gid) == 200_000

      # the allowance used up is yesterday's: a restart a day later
      {:ok, _} = Guilds.apply_ops([{:data, gid, %{bonus_day: Date.add(today, -1)}}])
      Manager.reload()
      Instance.grant_xp(ctx.zone, a.guid, 1_000, @reason_quest)
      gained(ctx)
      assert influence(gid) == 200_100
      assert %{bonus_influence: 199_900, bonus_day: ^today} = Guilds.get(gid).data
    end

    test "a guild holds 2,500,000 at most, and what does not fit is not taken off the day", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n)
      gid = guild([a, b], data: %{influence: Types.influence_cap() - 30})
      group([a, b])

      Instance.grant_xp(ctx.zone, a.guid, 1_000, @reason_quest)
      gained(ctx)
      assert influence(gid) == 2_500_000
      assert Guilds.get(gid).data.bonus_influence == Types.daily_bonus() - 30
    end

    test "kills write nothing for the guild; one payment covers them all", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n)
      gid = guild([a, b])
      group([a, b])

      assert guild_writes(fn ->
               kill(ctx, a, 20)
               Manager.sync()
             end) == []

      assert Guilds.get(gid).data.influence == 0

      sql = guild_writes(fn -> Manager.pay_earned() end)
      assert Guilds.get(gid).data.influence > 0
      assert Enum.count(sql, &(&1 =~ ~s("guild_data"))) == 2
      # and nothing more to pay
      assert guild_writes(fn -> Manager.pay_earned() end) == []
    end

    test "the ten-second tick pays, and so does a clean stop", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n)
      gid = guild([a, b])
      group([a, b])

      Instance.grant_xp(ctx.zone, a.guid, 100, @reason_quest)
      gained(ctx)
      send(Manager, :tick)
      Manager.sync()
      assert Guilds.get(gid).data.influence == 10

      Instance.grant_xp(ctx.zone, a.guid, 100, @reason_quest)
      gained(ctx)
      Manager.sync()
      :ok = Supervisor.terminate_child(BezgelorWorld.Supervisor, Manager)
      saved = Guilds.get(gid).data.influence
      {:ok, _} = Supervisor.restart_child(BezgelorWorld.Supervisor, Manager)
      assert saved == 20
    end

    test "when the database refuses, what was earned waits for the next payment", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n)
      gid = guild([a, b])
      group([a, b])
      Instance.grant_xp(ctx.zone, a.guid, 100, @reason_quest)
      gained(ctx)

      BezgelorDb.Repo.query!("ALTER TABLE guild_data ADD CONSTRAINT test_refuse CHECK (influence < 5) NOT VALID")
      ExUnit.CaptureLog.capture_log(fn -> Manager.pay_earned() end)
      assert Manager.state().guilds[gid].influence == 0
      BezgelorDb.Repo.query!("ALTER TABLE guild_data DROP CONSTRAINT test_refuse")

      assert influence(gid) == 10
    end
  end

  # -- taxes --------------------------------------------------------------------

  describe "guild tax" do
    @taxes Types.flag(:taxes)

    test "with the switch on, 5% of looted money goes to the guild bank and the player gets the rest", ctx do
      a = join(ctx, "Ann")
      gid = guild([a], flags: @taxes)
      purse = credits(a)

      loot(ctx, a, 1_000)
      assert credits(a) == purse + 950
      assert bank(gid) == 50

      # one loot line, which shows what was received (ServerChannelUpdateLoot: currency 4 bits, amount 64)
      assert_receive {:sent, "Ann", :server_channel_update_loot, data}
      {:ok, 1, r} = PacketReader.read_bits(PacketReader.new(data), 4)
      assert {:ok, 950, _} = PacketReader.read_bits(r, 64)
      refute_received {:sent, "Ann", :server_channel_update_loot, _}
    end

    test "with the switch off, nothing is taken; the leader turns it on and off", ctx do
      a = join(ctx, "Ann")
      gid = guild([a])
      purse = credits(a)

      loot(ctx, a, 1_000)
      assert {credits(a), bank(gid)} == {purse + 1_000, 0}

      # the client's Guild:SetFlags({bTax = true}), then false
      switch = fn flags ->
        Manager.operation(a.cid, %{operation: :tax_update, guild: {1, gid}, rank: 0, data: flags, text: "", operation_number: 29})
        Manager.sync()
      end

      switch.(@taxes)
      loot(ctx, a, 1_000)
      assert {credits(a), bank(gid)} == {purse + 1_950, 50}

      switch.(0)
      loot(ctx, a, 1_000)
      assert {credits(a), bank(gid)} == {purse + 2_950, 50}
    end

    test "only looted money is taxed: not quest or event pay, sales, auctions or mail", ctx do
      a = join(ctx, "Ann")
      gid = guild([a], flags: @taxes)
      purse = credits(a)

      # how a quest and a public event pay (Zone.PlayerQuests.reward/2)
      Instance.grant_reward(ctx.zone, a.cid, [{:currency, 1, 1_000}])
      gained(ctx)
      assert credits(a) == purse + 1_000

      # how a vendor pays for an item, and how the auction house's mail pays out
      {:ok, _} = DbInventory.modify_currency(a.cid, :gold, 1_000)
      {:ok, _} = BezgelorDb.Mail.adjust_credits(a.cid, 1_000)
      assert credits(a) == purse + 3_000
      assert bank(gid) == 0
    end

    test "money a group shares is taxed for each member by its own guild", ctx do
      [a, b, c] = for n <- ~w(Ann Bob Cat), do: join(ctx, n)
      taxed = guild([a], flags: @taxes)
      free = guild([b])
      group([a, b, c])
      before = for p <- [a, b, c], do: credits(p)

      kill(ctx, a)
      [cash] = Enum.filter(Instance.loot_list(ctx.pid).drops, &(&1.drop.kind == :cash))
      share = div(cash.drop.count, 3)
      assert share >= 20, "a share under 20 copper pays no tax: #{cash.drop.count}"
      Instance.loot(ctx.zone, c.guid, {:loot_item, cash.id})
      gained(ctx)

      tax = div(share, 20)
      gains = for {p, was} <- Enum.zip([a, b, c], before), do: credits(p) - was
      assert gains == [share - tax, share, cash.drop.count - 2 * share]
      assert {bank(taxed), bank(free)} == {tax, 0}
    end

    test "rounded down, so under 20 copper pays none; a circle's switch takes nothing", ctx do
      [a, b] = for n <- ~w(Ann Bob), do: join(ctx, n)
      gid = guild([a], flags: @taxes)
      circle = guild([b], type: 2, flags: @taxes)
      {purse_a, purse_b} = {credits(a), credits(b)}

      loot(ctx, a, 19)
      loot(ctx, a, 39)
      loot(ctx, b, 1_000)
      assert {credits(a), credits(b)} == {purse_a + 57, purse_b + 1_000}
      assert {bank(gid), bank(circle)} == {1, 0}
    end

    test "loot writes nothing for the guild; one payment covers it, and adds to what the bank holds", ctx do
      a = join(ctx, "Ann")
      gid = guild([a], flags: @taxes, data: %{money: 7})

      assert guild_writes(fn ->
               for _ <- 1..20, do: loot(ctx, a, 1_000)
               Manager.sync()
             end) == []

      # a member's deposit in between is kept: the bank is changed by the amount, not set
      {:ok, 107} = Guilds.adjust_money(gid, 100)
      assert [_one] = guild_writes(fn -> Manager.pay_earned() end)
      assert bank(gid) == 1_107
    end

    test "what the database refuses stays owed to the bank", ctx do
      a = join(ctx, "Ann")
      gid = guild([a], flags: @taxes)
      loot(ctx, a, 1_000)

      BezgelorDb.Repo.query!("ALTER TABLE guild_data ADD CONSTRAINT test_refuse CHECK (money < 5) NOT VALID")
      ExUnit.CaptureLog.capture_log(fn -> Manager.pay_earned() end)
      BezgelorDb.Repo.query!("ALTER TABLE guild_data DROP CONSTRAINT test_refuse")
      assert bank(gid) == 50
    end

    # A crash hands `terminate/2` the state from before the failed message, with taxes that message may have paid.
    test "a crash pays nothing, so that no tax is paid twice; a clean stop pays", ctx do
      a = join(ctx, "Ann")
      gid = guild([a], flags: @taxes)

      for {reason, money} <- [{:crashed, 0}, {:shutdown, 50}] do
        # (one that starts anew reads the guilds with the first login)
        Manager.reload()
        loot(ctx, a, 1_000)
        Manager.sync()
        assert %{taxes: %{^gid => 50}} = :sys.get_state(Manager)

        manager = Process.whereis(Manager)
        ref = Process.monitor(manager)

        ExUnit.CaptureLog.capture_log(fn ->
          :sys.terminate(manager, reason)
          assert_receive {:DOWN, ^ref, :process, _, ^reason}, 5_000
        end)

        restarted = fn ->
          pid = Process.whereis(Manager)
          is_pid(pid) and pid != manager
        end

        assert BezgelorWorld.TestHelpers.wait_until(restarted)
        Manager.sync()
        assert Guilds.get(gid).data.money == money, "after #{inspect(reason)}"
      end
    end

    test "a guild whose taxes are on their way to the bank is not empty: its leader can't disband it", ctx do
      a = join(ctx, "Ann")
      gid = guild([a], flags: @taxes)
      loot(ctx, a, 1_000)

      Manager.operation(a.cid, %{operation: :disband, guild: {1, gid}, rank: 0, data: 0, text: "", operation_number: 0})
      Manager.sync()
      assert Manager.guild(gid) != nil
      assert Guilds.get(gid).data.money == 50
    end
  end
end
