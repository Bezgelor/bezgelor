defmodule BezgelorWorld.Quest.DayResetTest do
  @moduledoc """
  The new quest day for the players who are online (`Quest.DayReset`, ServerQuestPeriodicReset 0x0362) and the
  maximum of a rotating group (`Quest.PeriodicLimit`).
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerQuestPeriodicReset
  alias BezgelorWorld.Quest.{DayReset, PeriodicLimit, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  # The Weekly Elder Gem bonuses, PeriodicQuestGroup 37 (one a week): group PvE, PvP, questing, world boss.
  @gems [9814, 9815, 9816, 10_136]
  @now ~U[2026-12-27 12:00:00Z]

  defp encode(packet) do
    {:ok, writer} = ServerQuestPeriodicReset.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  test "the packet: the seed in 64 bits, the periods in 4" do
    assert ServerQuestPeriodicReset.opcode() == :server_quest_periodic_reset
    assert encode(%ServerQuestPeriodicReset{daily_random_seed: 0x1122334455, reset_flags: 3}) == <<0x1122334455::little-64, 3>>
  end

  test "the periods that begin with a day: daily always, weekly on Wednesday, monthly on the 1st, yearly on 1 January" do
    # A day starts at 10:00 UTC: Wednesday 30 December at 09:59 is still Tuesday's.
    assert DayReset.flags(~U[2026-12-29 10:00:00Z]) == 1
    assert DayReset.flags(~U[2026-12-30 09:59:59Z]) == 1
    assert DayReset.flags(~U[2026-12-30 10:00:00Z]) == 1 + 2
    # Friday 1 January 2027, Monday 1 February 2027.
    assert DayReset.flags(~U[2027-01-01 10:00:00Z]) == 1 + 4 + 8
    assert DayReset.flags(~U[2027-02-01 10:00:00Z]) == 1 + 4
  end

  test "the flags name the periods whose reset has just passed" do
    for day <- 0..400, now = DateTime.add(~U[2026-12-01 10:00:00Z], day, :day), {bit, period} <- [{1, 1}, {2, 2}, {4, 3}, {8, 4}] do
      before = DateTime.add(now, -1, :second)
      assert Bitwise.band(DayReset.flags(now), bit) != 0 == (QuestLog.next_reset(period, before) == now), "#{now} period #{period}"
    end
  end

  test "a log of an earlier day gets the new number once; one that has it, or has none, gets nothing" do
    info = %{quests: %{QuestLog.new() | seed: 11}}
    assert {%{quests: %{seed: 22}} = info, [{:player, :server_quest_periodic_reset, payload}]} = PlayerQuests.quest_day(info, 22, 3)
    assert payload == encode(%ServerQuestPeriodicReset{daily_random_seed: 22, reset_flags: 3})
    assert {^info, []} = PlayerQuests.quest_day(info, 22, 3)

    none = %{quests: QuestLog.new()}
    assert {^none, []} = PlayerQuests.quest_day(none, 22, 1)
  end

  describe "a rotating group's maximum" do
    test "the table's limits are those of the client's groups that hold the quests" do
      groups = for id <- @gems, {:ok, row} = BezgelorData.Store.get(:quests, id), uniq: true, do: row.periodicQuestGroupId
      assert groups == [37] and PeriodicLimit.limits()[37] == 1
    end

    test "one Weekly Elder Gem bonus a week: in progress or finished this week, the others are refused" do
      [taken | others] = @gems

      for quest <- [%{state: 1}, %{state: 2}, %{state: 3, reset: DateTime.add(@now, 1, :day)}], other <- others do
        assert PeriodicLimit.reached?(other, %{taken => quest}, @now), inspect({quest, other})
      end

      # The quest itself is for the other checks; last week's, an abandoned one and another group's don't count.
      refute PeriodicLimit.reached?(taken, %{taken => %{state: 1}}, @now)
      refute PeriodicLimit.reached?(hd(others), %{taken => %{state: 3, reset: @now}}, @now)
      refute PeriodicLimit.reached?(hd(others), %{taken => %{state: 6}}, @now)
      refute PeriodicLimit.reached?(hd(others), %{9154 => %{state: 1}}, @now)
      refute PeriodicLimit.reached?(3480, Map.new(@gems, &{&1, %{state: 1}}), @now)
    end

    test "the accept says so" do
      log = QuestLog.new([%{id: 9814, state: 3, reset: DateTime.add(@now, 1, :day)}])

      ctx = %{
        visible_creatures: MapSet.new(),
        level: 50,
        race: 1,
        class: 1,
        faction: 167,
        meets_prerequisite: fn _ -> true end,
        item: nil,
        now: @now
      }

      assert {:error, :periodic_limit} = QuestLog.accept(log, 9815, ctx)
      refute match?({:error, :periodic_limit}, QuestLog.accept(log, 9815, %{ctx | now: DateTime.add(@now, 2, :day)}))
    end
  end
end
