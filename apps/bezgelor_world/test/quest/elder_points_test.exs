defmodule BezgelorWorld.Quest.ElderPointsStore do
  @moduledoc "The database quest store, with a write that fails: `Process.put(:failing_write, name)`."
  @behaviour BezgelorWorld.Quest.Store

  alias BezgelorWorld.Quest.DbStore

  def transactional?, do: true

  @impl true
  defdelegate load(id), to: DbStore
  @impl true
  defdelegate save_quest(id, quest), to: DbStore
  @impl true
  defdelegate delete_quest(id, quest_id), to: DbStore
  @impl true
  defdelegate complete_quest(id, quest), to: DbStore
  @impl true
  defdelegate save_experience(id, xp, level, rest), to: DbStore
  @impl true
  defdelegate add_account_currency(account_id, currency_id, amount, details), to: DbStore
  @impl true
  defdelegate queue_elder_points(id, amount, week_start, rules, told), to: DbStore

  @impl true
  def add_currency(id, type, amount) do
    if Process.get(:failing_write) == :currency,
      do: {:error, :injected},
      else: DbStore.add_currency(id, type, amount)
  end

  @impl true
  def add_elder_points(id, amount, week_start, rules) do
    if Process.get(:failing_write) == :elder_points,
      do: {:error, :injected},
      else: DbStore.add_elder_points(id, amount, week_start, rules)
  end
end

defmodule BezgelorWorld.Quest.ElderPointsTest do
  @moduledoc """
  A level 50 character gets Elder Points where others get experience, and Elder Gems for them (GitHub #1063):
  through `BezgelorWorld.Zone.PlayerQuests`, with the database behind it.
  """
  use BezgelorDb.DataCase

  import Ecto.Query

  alias BezgelorCore.WallClock
  alias BezgelorData.Store
  alias BezgelorDb.{Characters, Inventory, Quests, Repo}
  alias BezgelorDb.Schema.{AccountCurrencyTransaction, Character}
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.CharacterSelectHandler
  alias BezgelorWorld.Account.OmniBits
  alias BezgelorWorld.ElderPoints
  alias BezgelorWorld.Quest.{DbStore, ElderPointsStore, QuestLog}
  alias BezgelorWorld.Zone.{InstanceSupervisor, PlayerQuests}

  # Reporting for Duty, turned in at Deadeye Brightland: 152 experience and 83 copper.
  @quest 3480
  @brightland 11_063
  @xp 152
  @credits 83

  @cheat 1
  @kill 2
  @quest_reason 3

  setup do
    previous = Application.fetch_env!(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, ElderPointsStore)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :quest_store, previous)
      WallClock.reset!()
    end)

    {account, character} = account_with_character()
    {:ok, row} = Store.get_game_formula(645)
    {:ok, account: account, id: character.id, per_gem: row.dataint0, limit: row.dataint01}
  end

  defp info(id, facts \\ %{}) do
    character = Characters.get_character(id)

    base = %{
      id: id,
      level: 50,
      total_xp: 26_400_000,
      rest_bonus_xp: 5_000,
      race: character.race,
      class: character.class,
      faction_id: 167
    }

    %{character: Map.merge(base, facts), quests: QuestLog.new(DbStore.load(id)), guid: 1}
  end

  defp names(out), do: for({:player, name, _} <- out, do: name)

  defp payload(out, name),
    do: Enum.find_value(out, fn {:player, n, data} -> n == name && data end)

  defp gain(out) do
    <<gained::little-32, points::little-32, weekly::little-32, rest::little-32,
      signature::little-32>> =
      payload(out, :server_elder_points)

    %{gained: gained, points: points, weekly: weekly, rest: rest, signature: signature}
  end

  defp balance(id), do: Inventory.elder_points(id, ElderPoints.week_start())
  defp gems(id), do: Inventory.get_currency(id, :elder_gems)

  defp set_week(id, weekly) do
    Inventory.add_elder_points(id, 0, ElderPoints.week_start(), ElderPoints.rules())

    Repo.update_all(
      from(c in "character_currencies", where: c.character_id == ^id),
      set: [elder_points: 0, elder_points_week_count: weekly]
    )
  end

  defp achieved(id),
    do:
      DbStore.save_quest(id, %{id: @quest, state: 2, flags: 2, objectives: [3, 1000], reset: nil})

  defp turn_in(info),
    do: PlayerQuests.complete(info, @quest, 0, false, %{visible_creatures: [@brightland]})

  # Weekly Elder Gem Questing Bonus: gems as a reward of its own, and no experience.
  test "gems a quest gives as a reward are neither Elder Points nor held by the weekly limit",
       %{id: id, per_gem: per_gem, limit: limit} do
    weekly_bonus = 9816

    [reward] =
      for r <- Store.get_quest_rewards(weekly_bonus),
          r.quest2RewardTypeId == 3 and r.objectId == ElderPoints.elder_gems(),
          do: r.objectAmount

    hand_in = fn ->
      DbStore.save_quest(id, %{
        id: weekly_bonus,
        state: 2,
        flags: 2,
        objectives: [1000],
        reset: nil
      })

      {_info, out} = PlayerQuests.finish(info(id), weekly_bonus)
      Repo.delete_all(from(h in "quest_history", where: h.character_id == ^id))
      out
    end

    # Less than the reward left to earn this week, then nothing left.
    for weekly <- [limit - per_gem, limit] do
      earned = gems(id) || 0
      set_week(id, weekly)
      out = hand_in.()

      assert gems(id) == earned + reward
      assert balance(id) == %{points: 0, weekly: weekly}
      refute :server_elder_points in names(out)
      refute :server_elder_points_limit_reached in names(out)
    end
  end

  test "a quest handed in at level 50 pays its experience as Elder Points", %{id: id} do
    achieved(id)
    before = info(id)
    {info, out} = turn_in(before)

    assert gain(out) == %{gained: @xp, points: @xp, weekly: @xp, rest: 0, signature: 0}
    refute :server_experience_gained in names(out)
    assert balance(id) == %{points: @xp, weekly: @xp}
    assert Inventory.get_currency(id, :gold) == @credits
    # The level, the experience and the rested pool stay as they are.
    assert info.character == before.character
  end

  test "a hand-in that fails half way pays no points, before or after they are written", %{id: id} do
    achieved(id)

    for write <- [:elder_points, :currency] do
      Process.put(:failing_write, write)
      {_info, out} = turn_in(info(id))
      refute :server_elder_points in names(out)
      assert balance(id) == %{points: 0, weekly: 0}
      assert Inventory.get_currency(id, :gold) == 0
      refute Quests.has_completed?(id, @quest)
    end

    Process.delete(:failing_write)
    {_info, out} = turn_in(info(id))
    assert gain(out).gained == @xp
  end

  test "below level 50 it stays experience", %{id: id} do
    {_info, out} =
      PlayerQuests.grant_xp(info(id, %{level: 49, total_xp: 24_000_000}), 1_000, @quest_reason)

    assert :server_experience_gained in names(out)
    refute :server_elder_points in names(out)
    assert balance(id) == %{points: 0, weekly: 0}
  end

  test "the price of a gem pays one: the client is told the points, then the new gem total",
       ctx do
    {:ok, _} = Inventory.modify_currency(ctx.id, :elder_gems, 4)
    {info, _} = PlayerQuests.reward(info(ctx.id), [{:xp, ctx.per_gem - 10, 8}])
    assert gems(ctx.id) == 4

    {_info, out} = PlayerQuests.reward(info, [{:xp, 25, 8}])
    assert names(out) == [:server_elder_points, :server_combat_reward]
    assert gain(out) == %{gained: 25, points: 15, weekly: ctx.per_gem + 15, rest: 0, signature: 0}
    # CurrencyType 3 as 5 bits (2), then the total: 5 gems.
    <<head::little-64, _::binary>> = payload(out, :server_combat_reward)
    assert Bitwise.band(head, 31) == 2
    assert Bitwise.bsr(head, 5) == 5
    assert gems(ctx.id) == 5
  end

  test "the weekly limit cuts the gain and is announced once; then nothing until the next week",
       ctx do
    %{id: id, per_gem: per_gem, limit: limit} = ctx
    rules = %{per_gem: per_gem, weekly_limit: limit}
    {:ok, _} = Inventory.add_elder_points(id, limit - 100, ElderPoints.week_start(), rules)

    {info, out} = PlayerQuests.grant_xp(info(id), 1_000, @quest_reason)
    assert List.last(names(out)) == :server_elder_points_limit_reached
    assert %{gained: 100, weekly: ^limit} = gain(out)
    assert gems(id) == div(limit, per_gem)

    assert {info, []} = PlayerQuests.grant_xp(info, 1_000, @quest_reason)

    WallClock.put_offset!(7 * 86_400_000)
    {_info, out} = PlayerQuests.grant_xp(info, 1_000, @quest_reason)
    assert %{gained: 1_000, weekly: 1_000} = gain(out)
  end

  test "the experience bonuses count, as for other experience", %{id: id} do
    {_info, out} = PlayerQuests.grant_xp(Map.put(info(id), :xp_bonus, 0.05), 1_000, @quest_reason)
    assert gain(out).gained == 1_050
  end

  test "a GM's grant gives none", %{id: id} do
    assert {_info, []} = PlayerQuests.grant_xp(info(id), 1_000, @cheat)
    assert balance(id) == %{points: 0, weekly: 0}
  end

  test "the experience bonuses count for a kill's points too", %{id: id} do
    me = Map.put(info(id), :xp_bonus, 0.05)
    assert {^me, []} = PlayerQuests.kill_elder_points(me, 1_000)
    assert balance(id) == %{points: 1_050, weekly: 1_050}
  end

  # A level 50 player in a zone that scales them down: the kill's experience for the scaled level.
  test "the experience of a kill below the cap is points for a level 50 character, told once stored",
       ctx do
    me = Map.merge(info(ctx.id), %{connection: self(), xp_bonus: 0.05})
    set_week(ctx.id, ctx.limit - ctx.per_gem)

    # Nothing yet from the zone, which does not wait for the database.
    assert {^me, []} = PlayerQuests.grant_xp(me, ctx.per_gem, @kill)
    assert balance(ctx.id) == %{points: 0, weekly: ctx.limit}
    assert gems(ctx.id) == 1

    # In this order: the points, the gem total, the limit.
    sent = for _ <- 1..3, do: assert_receive({:"$gen_cast", {:send_packet, _, _}})

    assert [
             server_elder_points: data,
             server_combat_reward: _,
             server_elder_points_limit_reached: _
           ] =
             for({_, {_, name, data}} <- sent, do: {name, data})

    assert gain([{:player, :server_elder_points, data}]).gained == ctx.per_gem

    # At the limit: nothing gained, nothing told.
    PlayerQuests.grant_xp(me, 1_000, @kill)
    assert balance(ctx.id) == %{points: 0, weekly: ctx.limit}
    refute_receive {:"$gen_cast", _}, 50
  end

  describe "OmniBits at level 50" do
    setup ctx do
      me = info(ctx.id, %{account_id: ctx.account.id})
      {:ok, me: me, omnibits: fn -> OmniBits.earned_this_week(ctx.account.id) end}
    end

    test "drop from a kill, by its worth, in a zone that scales the player down too", ctx do
      assert {_me, []} = PlayerQuests.kill_elder_points(ctx.me, 0)
      assert ctx.omnibits.() == 0

      {me, out} = PlayerQuests.kill_elder_points(ctx.me, 1_000)
      assert me == ctx.me
      assert hd(names(out)) == :server_account_currency_grant
      assert ctx.omnibits.() == 1

      minute_later(ctx.account.id)
      {_me, out} = PlayerQuests.grant_xp(ctx.me, 1_000, @kill)
      assert :server_account_currency_grant in names(out)
      assert ctx.omnibits.() == 2
    end

    test "drop past the weekly limit of Elder Points, and stop at their own", ctx do
      set_week(ctx.id, ctx.limit)
      PlayerQuests.kill_elder_points(ctx.me, 1_000)
      assert balance(ctx.id).weekly == ctx.limit
      assert ctx.omnibits.() == 1

      {:ok, _} = BezgelorDb.AccountCurrencies.add(ctx.account.id, 6, 119, "experience")
      minute_later(ctx.account.id)
      assert {_me, []} = PlayerQuests.kill_elder_points(ctx.me, 1_000)
      assert ctx.omnibits.() == 120
    end

    test "do not come from a quest or a GM", ctx do
      for reason <- [@quest_reason, @cheat], do: PlayerQuests.grant_xp(ctx.me, 1_000, reason)
      assert ctx.omnibits.() == 0
    end
  end

  # The account's last drop of OmniBits was over a minute ago.
  defp minute_later(account_id) do
    past = DateTime.utc_now() |> DateTime.add(-61) |> DateTime.truncate(:second)
    drops = from(t in AccountCurrencyTransaction, where: t.account_id == ^account_id)
    Repo.update_all(drops, set: [inserted_at: past])
  end

  # A small real world without creature spawns.
  @world 625

  test "the login packet carries the progress and this week's points", ctx do
    PlayerQuests.grant_xp(info(ctx.id), 1_234, @quest_reason)
    assert login_points(ctx) == {1_234, 1_234}
  end

  test "a week later the login packet keeps the progress and starts the week at 0", ctx do
    PlayerQuests.grant_xp(info(ctx.id), 1_234, @quest_reason)
    WallClock.put_offset!(7 * 86_400_000)
    assert login_points(ctx) == {1_234, 0}
  end

  defp login_points(%{account: account, id: id}) do
    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)

    Repo.update_all(from(c in Character, where: c.id == ^id),
      set: [level: 50, world_id: @world, world_zone_id: 0]
    )

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:reply_multi_world_encrypted, packets, _state} =
      CharacterSelectHandler.handle(<<id::little-64>>, state)

    {_, data} = List.keyfind(packets, :server_player_create, 0)

    # No items; 16 currencies; experience, rested pool, proficiencies; then the two.
    <<0::little-32, _money::binary-size(128), _::binary-size(12), points::little-32,
      weekly::little-32, _::binary>> = data

    {points, weekly}
  end
end
