defmodule BezgelorWorld.Tradeskills.RulesTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Tradeskills.Rules

  @mining 13
  @survivalist 15
  @weaponsmith 1
  @cooking 2

  defp t(id, xp \\ 0, active \\ true), do: %{Rules.new(id) | xp: xp, active: active}
  defp ctx(opts \\ []), do: Map.merge(%{cooldown_remaining_s: 0, relearn_count: 0, credits: 0}, Map.new(opts))

  describe "learning" do
    test "the first two primary tradeskills are free" do
      assert {:ok, %{cost: 0, cooldown_s: 0, dropped: nil, relearn: false} = r} = Rules.learn([], @mining, 0, ctx())
      assert {:ok, %{tradeskills: list}} = Rules.learn(r.tradeskills, @weaponsmith, 0, ctx())
      assert Enum.map(Rules.active_primary(list), & &1.tradeskill_id) == [@weaponsmith, @mining]
    end

    test "a third needs a swap" do
      list = [t(@mining), t(@weaponsmith)]
      assert {:error, :max_tradeskills} = Rules.learn(list, @survivalist, 0, ctx())
      assert {:ok, %{dropped: %{tradeskill_id: @mining, active: false}}} = Rules.learn(list, @survivalist, @mining, ctx())
    end

    test "hobbies and auto-learned tradeskills don't count and can't be trained" do
      list = [t(@mining), t(@weaponsmith), t(@cooking), t(20), t(22)]
      assert length(Rules.active_primary(list)) == 2
      assert {:error, :not_trainable} = Rules.learn([], @cooking, 0, ctx())
      assert {:error, :not_trainable} = Rules.learn([], 22, 0, ctx())
    end

    test "refusals" do
      assert {:error, :unknown_tradeskill} = Rules.learn([], 999, 0, ctx())
      assert {:error, :already_known} = Rules.learn([t(@mining)], @mining, 0, ctx())
      assert {:error, :invalid_drop} = Rules.learn([t(@mining), t(@weaponsmith)], @survivalist, @survivalist, ctx())
      assert {:error, :invalid_drop} = Rules.learn([t(@mining), t(@weaponsmith)], @survivalist, @cooking, ctx())

      assert {:error, :relearn_cooldown} =
               Rules.learn([t(@mining), t(@weaponsmith)], @survivalist, @mining, ctx(cooldown_remaining_s: 10))
    end

    test "a swap keeps the dropped tradeskill's XP, and relearning brings it back at its tier's cost" do
      list = [t(@mining, 5000), t(@weaponsmith), t(@survivalist, 0, false)]
      {:ok, r} = Rules.learn(list, @survivalist, @mining, ctx())
      assert %{xp: 5000, active: false} = Enum.find(r.tradeskills, &(&1.tradeskill_id == @mining))

      # Mining at 5000 XP is tier 3: relearnCost 50 000 copper
      assert Rules.relearn_cost(@mining, 5000) == 50_000
      assert {:error, :insufficient_funds} = Rules.learn(r.tradeskills, @mining, @survivalist, ctx(relearn_count: 1, credits: 49_999))

      assert {:ok, %{cost: 50_000, relearn: true, learned: %{xp: 5000}, cooldown_s: 86_400}} =
               Rules.learn(r.tradeskills, @mining, @survivalist, ctx(relearn_count: 1, credits: 60_000))
    end

    test "the first swap starts no cooldown" do
      assert {:ok, %{cooldown_s: 0}} = Rules.learn([t(@mining), t(@weaponsmith)], @survivalist, @mining, ctx(relearn_count: 0))
      assert {:ok, %{cooldown_s: 86_400}} = Rules.learn([t(@mining), t(@weaponsmith)], @survivalist, @mining, ctx(relearn_count: 1))
    end

    test "granted tradeskills: cooking, farming, runecrafting, not fishing" do
      assert Enum.map(Rules.missing_granted([], 50), & &1.tradeskill_id) == [2, 20, 22]
      assert Rules.missing_granted([t(2), t(20), t(22)], 50) == []
    end
  end

  describe "tiers and XP" do
    test "tier from XP (TradeskillTier.requiredXp)" do
      assert Rules.tier(@mining, 0) == 1
      assert Rules.tier(@mining, 1200) == 2
      assert Rules.tier(@mining, 56_700) == 5
      assert Rules.tiers([t(@mining, 4500), t(@weaponsmith, 0, false)]) == %{@mining => 3}
    end

    test "XP is capped at the top tier and reports tier changes" do
      assert {%{xp: 1250}, 50, 2, 2} = Rules.add_xp(t(@mining, 1200), 50)
      assert {%{xp: 1200}, 10, 1, 2} = Rules.add_xp(t(@mining, 1190), 10)
      assert {%{xp: 56_700}, 700, 4, 5} = Rules.add_xp(t(@mining, 56_000), 10_000)
      assert {_, 0, 5, 5} = Rules.add_xp(t(@mining, 56_700), 100)
    end

    test "craft and harvest XP come from the tier rows" do
      assert Rules.craft_xp(%{tradeSkillId: @weaponsmith, tier: 1}, :pass) == 10
      assert Rules.craft_xp(%{tradeSkillId: @weaponsmith, tier: 2}, :fail) == 4
      assert Rules.craft_xp(%{tradeSkillId: @weaponsmith, tier: 0}, :pass) == 10
      assert Rules.harvest_xp(@mining, 1) == 60
      assert Rules.harvest_xp(@mining, 2) == 180
      assert Rules.harvest_xp(nil, nil) == 0
    end
  end

  describe "talents" do
    # Weaponsmith talent tiers: 1074 (3 points: bonuses 359, 360, 361), 1075 (6 points: 306, 308, 303),
    # 1154 (15 points, the fifth: 306, 308, 303 again)
    test "a pick needs the tier's points, one per tier" do
      w = %{t(@weaponsmith) | talent_points: 3}
      assert {:ok, %{talents: [360 | _]} = w} = Rules.pick_talent(w, 0, 360)
      assert {:error, :tier_already_picked} = Rules.pick_talent(w, 0, 359)
      assert {:error, :not_enough_points} = Rules.pick_talent(w, 1, 306)
      assert {:error, :unknown_talent} = Rules.pick_talent(w, 0, 1)
      assert {:ok, %{talents: [360, 306 | _]}} = Rules.pick_talent(%{w | talent_points: 6}, 1, 306)
      assert {:error, :not_active} = Rules.pick_talent(%{t(@weaponsmith, 0, false) | talent_points: 9}, 0, 360)
    end

    test "a talent is picked in the tier named, which must offer it" do
      w = %{t(@weaponsmith) | talent_points: 14}
      assert {:error, :unknown_talent} = Rules.pick_talent(w, 0, 306)
      assert {:error, :unknown_talent} = Rules.pick_talent(w, 10, 306)
      assert {:error, :unknown_talent} = Rules.pick_talent(w, 0xFFFFFFFF, 306)
      # the fifth tier's own points count, not those of the first tier that offers 306
      assert {:error, :not_enough_points} = Rules.pick_talent(w, 4, 306)
      assert {:ok, %{talents: [0, 0, 0, 0, 306, 0, 0, 0, 0, 0]} = w} = Rules.pick_talent(%{w | talent_points: 15}, 4, 306)
      assert {:ok, %{talents: [0, 306, 0, 0, 306, 0, 0, 0, 0, 0]} = w} = Rules.pick_talent(w, 1, 306)
      assert {:error, :tier_already_picked} = Rules.pick_talent(w, 4, 308)
    end

    test "every talent of every tier of every tradeskill can be picked" do
      tradeskills = BezgelorData.Store.list(:tradeskill_talent_tiers) |> Enum.map(& &1.tradeSkillId) |> Enum.uniq() |> List.delete(0)
      assert Enum.sort(tradeskills) == [1, 2, 12, 14, 16, 17, 21]

      for ts <- tradeskills, choice <- 0..4 do
        tiers = BezgelorData.Tradeskills.talent_tiers(ts)
        picks = Enum.map(tiers, fn tier -> tier |> BezgelorData.Tradeskills.tier_bonuses() |> then(&Enum.at(&1, choice, List.last(&1))) end)

        entry =
          for {bonus, tier} <- Enum.with_index(picks), reduce: %{t(ts) | talent_points: 100} do
            entry ->
              result = Rules.pick_talent(entry, tier, bonus)
              assert {{:ok, picked}, _ts, _tier, _bonus} = {result, ts, tier, bonus}
              picked
          end

        assert entry.talents == picks
      end
    end

    test "a reset costs the highest picked tier's respecCost" do
      {:ok, w} = Rules.pick_talent(%{t(@weaponsmith) | talent_points: 6}, 0, 360)
      {:ok, w} = Rules.pick_talent(w, 1, 306)
      assert {:error, :insufficient_funds} = Rules.reset_talents(w, 199)
      assert {:ok, %{talents: []}, 200} = Rules.reset_talents(w, 200)
      assert {:error, :nothing_to_reset} = Rules.reset_talents(t(@weaponsmith), 1000)
    end
  end
end
