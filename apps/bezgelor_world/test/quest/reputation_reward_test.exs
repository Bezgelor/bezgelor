defmodule BezgelorWorld.Quest.ReputationRewardTest do
  @moduledoc """
  The reputation a hand-in gives a player (`QuestLog.complete/5`). The recorded hand-ins are in
  docs/design/designed-values.md, "A quest gives the reputations of the player's own side" and
  "A quest's reputation also reaches the player's main faction".
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.QuestLog

  @dominion 166
  @exile 167

  defp hand_in(quest_id, faction) do
    log = QuestLog.new([%{id: quest_id, state: 2, flags: 0, objectives: [], reset: nil}])

    {:ok, _log, events} =
      QuestLog.complete(log, quest_id, 0, false, %{scripted: true, faction: faction})

    for {:reputation, faction_id, amount} <- events, do: {faction_id, amount}
  end

  defp given(quest_id, faction), do: quest_id |> hand_in(faction) |> Map.new()

  test "a quest that names a faction of each side gives no reputation of the other side" do
    # 5588 A Frosty Request, 7419 On Record
    refute Map.has_key?(given(5588, @dominion), 905)
    refute Map.has_key?(given(5588, @exile), 919)
    refute Map.has_key?(given(7419, @exile), 922)
    assert %{909 => 147, 755 => 100} = given(7419, @exile)
  end

  test "The Deathbringer's Sword gives 32000 with Wilderrun's Torine, last and without a share (#3312)" do
    assert [{920, local}, {914, share}, {1240, 32_000}] = hand_in(6424, @dominion)
    assert share == div(local * 8, 100)
    assert [{907, ^local}, {903, ^share}, {1240, 32_000}] = hand_in(6424, @exile)
  end

  describe "the main faction's share" do
    # Hand-ins read on recordings: the quest, the player's side, and what the main faction got.
    # A tenth, 8027, shows its 7 joined by the client with the 28 of 6268 (see designed-values.md).
    for {quest_id, side, main, amount, what} <- [
          {6575, 166, 914, 30, "376 local"},
          {6576, 166, 914, 15, "188 local"},
          {5588, 166, 914, 31, "399 local, not rounded up; Lopp's 100 counts for nothing"},
          {8027, 166, 914, 7, "90 local"},
          {6268, 166, 914, 28, "362 local, not rounded up"},
          {5727, 166, 914, 574, "532 local, and 532 of its own from the quest"},
          {7728, 167, 903, 28, "362 local, not rounded up"},
          {6385, 167, 903, 7, "90 local"},
          {8910, 167, 903, 57, "twice 362 local: the sum is cut, not each share"},
          {8914, 167, 903, 86, "twice 543 local"},
          {7419, 167, 903, 11, "147 local, not rounded up; Protostar's 100 counts for nothing"}
        ] do
      test "quest #{quest_id}: #{amount} (#{what})" do
        given = hand_in(unquote(quest_id), unquote(side))
        assert for({unquote(main), amount} <- given, do: amount) == [unquote(amount)]
      end
    end

    test "it comes after the first local reputation, before the second" do
      assert hand_in(8910, @exile) == [{907, 362}, {903, 57}, {936, 362}]
    end

    test "the other side's main faction gets nothing" do
      refute Map.has_key?(given(5588, @exile), 914)
      assert %{905 => 399, 903 => 31} = given(5588, @exile)
      # 1808 names The Algoroc Accord alone, an Exile faction
      assert hand_in(1808, @dominion) == [{260, 200}]
    end

    test "a quest for the main faction alone, or for unaligned ones, gives no share" do
      # 5312 Thayd Awaits; 8993 gives the Guardians of the Grove
      assert hand_in(5312, @exile) == [{903, 56}]
      assert [{1323, _}] = hand_in(8993, @exile)
    end
  end
end
