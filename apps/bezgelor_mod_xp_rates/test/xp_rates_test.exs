defmodule BezgelorMod.XpRatesTest do
  use ExUnit.Case, async: true

  alias Bezgelor.Hooks.XpAward
  alias BezgelorMod.XpRates

  defp run(award, overrides \\ %{}) do
    defaults = XpRates.settings() |> Bezgelor.Module.Settings.defaults()
    XpRates.filter(:xp_award, award, %{settings: Map.merge(defaults, overrides)})
  end

  test "it declares the xp_award filter and a valid schema" do
    assert Bezgelor.Module.module?(XpRates)
    assert [filter: [xp_award: _]] = XpRates.hooks()
    assert %{id: :xp_rates, hook_api: "~> 1.0"} = Bezgelor.Module.info(XpRates)
    assert Version.match?(Bezgelor.Hooks.api_version(), "~> 1.0")
  end

  test "rate 1.0 leaves the award as it is" do
    award = XpAward.new(100, 2)
    assert run(award) == award
  end

  test "kills, quests and other sources are multiplied and the factor is recorded" do
    for reason <- [2, 3, 4] do
      assert %XpAward{amount: 300, base: 100, modifiers: [xp_rates: 3.0]} =
               run(XpAward.new(100, reason), %{realm_rate: 3.0})
    end
  end

  test "amounts round to whole XP" do
    assert run(XpAward.new(7, 2), %{realm_rate: 1.5}).amount == 11
  end

  test "a GM grant is never multiplied" do
    award = XpAward.new(100, 1)
    assert run(award, %{realm_rate: 5.0}) == award
  end

  test "a source can be switched off" do
    assert run(XpAward.new(100, 2), %{realm_rate: 2.0, kills: false}).amount == 100
    assert run(XpAward.new(100, 3), %{realm_rate: 2.0, quests: false}).amount == 100
    assert run(XpAward.new(100, 4), %{realm_rate: 2.0, other: false}).amount == 100
    assert run(XpAward.new(100, 3), %{realm_rate: 2.0, kills: false}).amount == 200
  end
end
