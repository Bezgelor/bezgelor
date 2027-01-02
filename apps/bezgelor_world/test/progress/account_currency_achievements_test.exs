defmodule BezgelorWorld.Progress.AccountCurrencyAchievementsTest do
  @moduledoc """
  "You have collected 40 OmniBits" (6801) and the other achievements of type 137 name an account currency
  (AccountCurrencyType: 6 OmniBits, 15 to 18 the essences). They counted the character's currency of the same number, for 6
  Shade's Eve silver, and no OmniBit (GitHub #3930).
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorData.{AchievementIndex, Store}
  alias BezgelorDb.AccountCurrencies
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Account.Currencies
  alias BezgelorWorld.{Progress, WorldManager}
  alias BezgelorWorld.Progress.{Achievements, Engine}

  @omnibits 6
  @crimson_essence 15
  @omnibit_by_bit 6930
  # Omni-Potent: 40 and 200 OmniBits
  @forty 6801
  @two_hundred 6802
  @now ~U[2026-12-30 12:00:00Z]

  setup do
    {account, character} = account_with_character()
    :ok = WorldManager.register_session(account.id, character.id, character.name, self())

    on_exit(fn ->
      Progress.stop(character.id)
      WorldManager.unregister_session(account.id)
    end)

    {:ok, account: account.id, character: character}
  end

  defp enter(character) do
    {:ok, _} = Progress.start_tracker(self(), character)
    rows(character)
  end

  # (a call behind the events the tracker has sent itself)
  defp rows(character) do
    Progress.state(character.id)
    {:ok, %{achievements: achievements}} = Progress.state(character.id)
    achievements
  end

  defp count(achievements, id), do: get_in(achievements.rows, [id, :data0]) || 0

  test "every achievement of the type names an account currency, and each is asked for" do
    ids =
      for a <- Store.list(:achievements), a.achievementTypeId == 137, uniq: true, do: a.objectId

    assert Enum.sort(ids) == [6, 7, 15, 16, 17, 18]
    assert Enum.sort(AchievementIndex.object_ids(:account_currency)) == Enum.sort(ids)
    assert Enum.all?(ids, &Currencies.valid?/1)
  end

  test "OmniBits count as they are collected", %{account: account, character: character} do
    refute Achievements.completed?(enter(character), @omnibit_by_bit)

    {:ok, _, _} = Currencies.grant(account, @omnibits, 1, "creature_kill")
    assert Achievements.completed?(rows(character), @omnibit_by_bit)
    assert count(rows(character), @forty) == 1

    # What is spent stays collected.
    {:ok, _, _} = Currencies.spend(account, @omnibits, 1, "store_purchase")
    {:ok, _, _} = Currencies.grant(account, @omnibits, 39, "salvage")
    assert Achievements.completed?(rows(character), @forty)
    assert count(rows(character), @two_hundred) == 40
  end

  test "a login counts what the account collected before", %{
    account: account,
    character: character
  } do
    {:ok, _} = AccountCurrencies.add(account, @omnibits, 45, "creature_kill")
    {:ok, _} = AccountCurrencies.add(account, @crimson_essence, 12_000, "reward rotation")
    {:ok, _} = AccountCurrencies.subtract(account, @omnibits, 45, "store_purchase")

    achievements = enter(character)
    assert Achievements.completed?(achievements, @forty)
    assert count(achievements, @two_hundred) == 45
    # "You have collected 10,000 Crimson Essence", the first of three
    assert Achievements.completed?(achievements, 7126)
    refute Achievements.completed?(achievements, 7133)
  end

  test "what a login completes is in the list the client gets, with no window for each", %{
    account: account,
    character: character
  } do
    {:ok, _} = AccountCurrencies.add(account, @omnibits, 1_200, "creature_kill")
    for id <- 15..18, do: {:ok, _} = AccountCurrencies.add(account, id, 12_000, "reward rotation")

    achievements = enter(character)
    done = [@omnibit_by_bit, @forty, @two_hundred, 6803, 7126, 7127, 7128, 7129]
    assert Enum.all?(done, &Achievements.completed?(achievements, &1))

    sent = sent()
    assert [listed] = for({:server_achievement_list, payload} <- sent, do: completed(payload, 0))
    assert done -- listed == []
    assert Enum.all?(updated(sent), &(&1 not in done))

    # A gain after that is told as it comes.
    {:ok, _, _} = Currencies.grant(account, @omnibits, 800, "creature_kill")
    assert Achievements.completed?(rows(character), 6804)
    assert 6804 in updated(sent())
  end

  defp updated(sent),
    do: for({:server_achievement_update, payload} <- sent, id <- completed(payload, 1), do: id)

  # The completed achievements of a packet, after `skip` bits: a count, then for each its id, two counters and the date.
  defp completed(payload, skip) do
    # (the count is 32 bits, the bits before it the low ones)
    {:ok, head, reader} = PacketReader.read_bits(PacketReader.new(payload), 32 + skip)
    count = Bitwise.bsr(head, skip)

    {ids, _} =
      Enum.flat_map_reduce(List.duplicate(nil, count), reader, fn nil, reader ->
        {:ok, id, reader} = PacketReader.read_bits(reader, 15)
        {:ok, _data0, reader} = PacketReader.read_bits(reader, 32)
        {:ok, _data1, reader} = PacketReader.read_bits(reader, 32)
        {:ok, date, reader} = PacketReader.read_bits(reader, 64)
        {if(date == 0, do: [], else: [id]), reader}
      end)

    ids
  end

  # What the tracker sent the connection, which is this test.
  defp sent do
    receive do
      {:"$gen_cast", {:send_packet, opcode, payload}} -> [{opcode, payload} | sent()]
    after
      0 -> []
    end
  end

  test "what a game master or a tester gives is not collected", %{
    account: account,
    character: character
  } do
    for reason <- ~w(gm tester admin_portal),
        do: {:ok, _, _} = Currencies.grant(account, @omnibits, 100, reason)

    assert AccountCurrencies.collected(account, [@omnibits]) == %{}
    refute Achievements.completed?(enter(character), @forty)
  end

  test "Shade's Eve silver no longer counts, and what it once gave stays" do
    character = %{
      id: 1,
      name: "Silver",
      level: 50,
      race: 1,
      class: 3,
      faction_id: 167,
      active_path: 0,
      world_id: 51,
      world_zone_id: 0
    }

    done = %{achievement_id: @forty, data0: 40, data1: 0, date_completed: @now}

    engine =
      Engine.new(1, "Silver", character, %{
        achievements: [done],
        titles: [],
        active_title: 0,
        reputations: %{}
      })

    {after_silver, effects} = Engine.handle(engine, {:currency, 6, 500}, @now)
    assert effects == []
    assert after_silver.achievements == engine.achievements

    {after_bits, _} = Engine.handle(engine, {:account_currency, @omnibits, 3}, @now)
    assert Achievements.completed?(after_bits.achievements, @forty)
    assert count(after_bits.achievements, @two_hundred) == 3

    # An unfinished one drops the silver it had counted.
    half = %{achievement_id: @two_hundred, data0: 150, data1: 0, date_completed: nil}

    for bits <- [0, 3] do
      engine =
        Engine.new(1, "Silver", character, %{
          achievements: [done, half],
          titles: [],
          active_title: 0,
          reputations: %{}
        })

      {after_bits, _} = Engine.handle(engine, {:account_currency, @omnibits, bits}, @now)
      assert count(after_bits.achievements, @two_hundred) == bits
      assert Achievements.completed?(after_bits.achievements, @forty)
    end
  end
end
