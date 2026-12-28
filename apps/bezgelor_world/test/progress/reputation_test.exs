defmodule BezgelorWorld.Progress.ReputationTest do
  @moduledoc """
  Reputation rules: the client's level ladder (read from the client binary),
  the stored bounds, what a quest is worth, and what a kill is worth.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Progress.Reputation
  alias BezgelorWorld.Quest.Info

  describe "levels (client function 0x1407a2a00)" do
    test "the boundaries" do
      assert Enum.map([-32_000, -31_999, -16_000, -8_000, -4_000, -2_000], &Reputation.level/1) ==
               [0, 1, 1, 2, 3, 4]

      assert Enum.map([-1_999, 0, 1_999, 2_000], &Reputation.level/1) == [5, 5, 5, 6]
      assert Enum.map([4_000, 8_000, 16_000, 31_999, 32_000, 100_000], &Reputation.level/1) == [7, 8, 9, 9, 10, 10]
    end

    test "names are the client's texts 12345-12355" do
      for {level, name} <- Reputation.levels() do
        {:ok, text} = BezgelorData.get_text(12345 + level)
        assert text == name
      end

      assert Reputation.level_name(10) == "Beloved"
      assert Reputation.level_name(0) == "Reviled"
    end

    test "standing: the bar's bounds" do
      assert %{level: 6, name: "Liked", min: 2000.0, max: 4000.0} = Reputation.standing(2500)
      assert %{level: 5, name: "Neutral", min: -2000.0, max: 2000.0} = Reputation.standing(0)

      assert %{level: 10, name: "Beloved", min: 32000.0, max: 32000.0} =
               Reputation.standing(40_000)

      assert %{level: 0, name: "Reviled"} = Reputation.standing(-40_000)
      assert %{level: 4, name: "Wary", min: -4000.0, max: -2000.0} = Reputation.standing(-2500)
    end

    test "stored amounts are bounded" do
      assert Reputation.clamp(1.0e9) == 42_000.0
      assert Reputation.clamp(-1.0e9) == -42_000.0
    end
  end

  describe "apply_delta" do
    test "a cap cuts a gain and stops further ones, losses are not capped" do
      assert {%{1 => 90.0}, %{delta: 90.0}} = Reputation.apply_delta(%{}, 1, 100, cap: 90)
      assert {%{1 => 90.0}, nil} = Reputation.apply_delta(%{1 => 90.0}, 1, 5, cap: 90)
      assert {%{1 => 85.0}, %{delta: -5.0}} = Reputation.apply_delta(%{1 => 90.0}, 1, -5, cap: 90)
    end

    test "every gain stops at 32,000, Beloved" do
      assert Reputation.gain_cap() == 32_000.0

      assert {%{1 => 32_000.0}, %{delta: 100.0}} =
               Reputation.apply_delta(%{1 => 31_900.0}, 1, 250)

      assert {%{1 => 32_000.0}, nil} = Reputation.apply_delta(%{1 => 32_000.0}, 1, 250)
      # a higher cap does not lift it
      assert {%{1 => 32_000.0}, _} = Reputation.apply_delta(%{1 => 31_900.0}, 1, 250, cap: 50_000)
    end

    test "an amount above 32,000 is kept: a gain leaves it, a loss counts from it" do
      above = %{1 => 35_529.0}
      assert {^above, nil} = Reputation.apply_delta(above, 1, 250)
      assert {^above, nil} = Reputation.apply_delta(above, 1, 5, cap: 4_000)

      assert {%{1 => 35_429.0} = lowered, %{delta: -100.0}} =
               Reputation.apply_delta(above, 1, -100)

      # still above: no gain
      assert {^lowered, nil} = Reputation.apply_delta(lowered, 1, 100)
      # below again: gains count, up to 32,000
      assert {%{1 => 31_529.0} = below, _} = Reputation.apply_delta(above, 1, -4_000)
      assert {%{1 => 32_000.0}, %{delta: 471.0}} = Reputation.apply_delta(below, 1, 4_000)
    end

    test "an explicit setting reaches the stored bound" do
      assert {%{1 => 40_000.0}, _} = Reputation.apply_delta(%{}, 1, 40_000, uncapped: true)
      assert {%{1 => 42_000.0}, _} = Reputation.apply_delta(%{}, 1, 90_000, uncapped: true)
    end

    test "a loss stops at the lower bound" do
      assert {%{1 => -42_000.0}, _} = Reputation.apply_delta(%{}, 1, -90_000)
    end

    test "reports the levels before and after" do
      assert {_, %{old_level: 5, new_level: 6}} = Reputation.apply_delta(%{260 => 1_900.0}, 260, 200)
    end
  end

  describe "factions" do
    test "tracked: Faction2 flag bit 0 clear and a name" do
      assert Reputation.tracked?(260)
      # 1135: flag bit 0 set; 0 and 99999 do not exist
      refute Reputation.tracked?(1135)
      refute Reputation.tracked?(99_999)
    end

    test "window factions sit under a tab and are not headers" do
      assert Reputation.reputation_faction?(260)
      # Settlements (974) is a header; Player (165) is a combat root
      refute Reputation.reputation_faction?(974)
      refute Reputation.reputation_faction?(165)
    end

    test "names come from the client text table" do
      assert Reputation.name(260) == "The Algoroc Accord"
      assert Reputation.name(99_999) == "Faction 99999"
    end
  end

  describe "where an amount starts" do
    test "a hostile combat faction starts at its row's level, from either side of the row" do
      # 1240 Wilderrun - Torine Sisterhood Aggressive: its own row, Reviled towards the players' parent 165
      assert Reputation.starting_amount(1240, 166) == -32_000.0
      assert Reputation.starting_amount(1240, 167) == -32_000.0
    end

    test "a reputation of the window starts at 0, the other side's too" do
      for faction <- [260, 903, 907, 914, 920, 927, 1150], side <- [166, 167, nil],
          do: assert(Reputation.starting_amount(faction, side) == 0.0)
    end

    test "32000 from there is Neutral" do
      {amounts, change} = Reputation.apply_delta(%{}, 1240, 32_000, from: Reputation.starting_amount(1240, 166))
      assert %{1240 => amount} = amounts
      assert amount == 0.0
      assert %{delta: 32_000.0, new_level: 5} = change
    end

    test "an amount held is what counts, not the start" do
      assert {%{1240 => 10.0}, _} = Reputation.apply_delta(%{1240 => 5.0}, 1240, 5, from: -32_000.0)
    end
  end

  describe "kills" do
    test "the enemies of a settlement earn its reputation for a player it does not fight" do
      # Deadstar Marauders (797) -> The Algoroc Accord (260)
      assert 260 in Reputation.kill_factions(797, 167)
      # The Dominion (166) is at war with Algoroc: no reputation for them
      refute 260 in Reputation.kill_factions(797, 166)
      assert {5.0, 4000.0} = Reputation.kill_settings()
    end

    test "only the reputations of the place are paid" do
      # Dominion NPC (170): an enemy of OPERATION: Galeras (261) and The Whitevale Frontier (905)
      assert Reputation.kill_gains(170, 167, [261]) == [{261, 5.0, 4000.0}]
      assert Reputation.kill_gains(170, 167, [905, 919]) == [{905, 5.0, 4000.0}]
      # Algoroc's reputation has nothing against them
      assert Reputation.kill_gains(170, 167, [260]) == []
      assert Reputation.kill_gains(170, 167, []) == []
    end

    test "creatures nobody opposes earn nothing" do
      assert Reputation.kill_factions(0, 167) == []
      # "Friendly To All" (219), the faction of 22,099 creatures
      assert Reputation.kill_factions(219, 167) == []
    end

    test "the amount and cap come from config" do
      Application.put_env(:bezgelor_world, :kill_reputation, amount: 9, cap: 1000)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :kill_reputation) end)
      assert {9.0, 1000.0} = Reputation.kill_settings()
    end
  end

  describe "quest rewards" do
    defp rewards(quest_id) do
      {:ok, info} = Info.get(quest_id)
      Info.reward_reputations(info)
    end

    test "a quest column with no override is difficulty x the level's base" do
      # 4949 Tree Hugger: difficulty 2 (x0.5), conLevel 6 (base 376) -> 188
      assert rewards(4949) == [{260, 188}]
    end

    test "a quest column with an override gives the override" do
      # 6611 Hunter and Shiny Gatherer: 125 with faction 915 (its second column,
      # faction 927, has no override: difficulty 3 x level 6's 376)
      assert rewards(6611) == [{915, 125}, {927, 376}]
    end

    test "Quest2Reward type 2 rows are added, and win over a column for the same faction" do
      # 1808 has only a row (The Algoroc Accord, 200)
      assert rewards(1808) == [{260, 200}]
      # 3890 has a row (Protostar 755, 50) and a column (916: difficulty 2 x level 16's 226)
      assert Enum.sort(rewards(3890)) == [{755, 50}, {916, 113}]
      # no faction appears twice
      for quest_id <- [1808, 3890, 4949, 6611, 8829, 3177] do
        factions = Enum.map(rewards(quest_id), &elem(&1, 0))
        assert factions == Enum.uniq(factions)
      end
    end

    test "quests without any give none" do
      assert rewards(3480) == []
    end
  end

  describe "whose reputation a quest gives (own_side/2)" do
    @dominion 166
    @exile 167

    test "a quest that names a faction of each side gives the player's own" do
      # 5588 A Frosty Request: The Whitevale Frontier 905 (Exile), The Whitevale Offensive 919
      # (Dominion) and Lopp 927 (Unaligned). Recorded for a Dominion player: 919 and 927, not 905
      assert Enum.sort(rewards(5588)) == [{905, 399}, {919, 399}, {927, 100}]
      assert Enum.sort(Reputation.own_side(rewards(5588), @dominion)) == [{919, 399}, {927, 100}]
      assert Enum.sort(Reputation.own_side(rewards(5588), @exile)) == [{905, 399}, {927, 100}]
    end

    test "a quest of one side's factions gives them all" do
      # 8914 Experiment Extermination: the Wilderrun Expedition 907 and the Alchemist Guild 936
      assert Reputation.own_side(rewards(8914), @exile) == rewards(8914)
    end

    test "a quest that names only the other side's keeps it" do
      # 1808 (both sides may take it) has only The Algoroc Accord 260
      assert Reputation.own_side(rewards(1808), @dominion) == [{260, 200}]
    end

    test "a player without a side gets what the quest names" do
      assert Reputation.own_side(rewards(5588), nil) == rewards(5588)
    end
  end
end
