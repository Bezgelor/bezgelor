defmodule BezgelorWorld.Modules.XpRatesTest do
  @moduledoc """
  The `xp_award` hook at its call site, `PlayerQuests.grant_xp/3`, with the XP rates module
  (apps/bezgelor_mod_xp_rates) enabled through the registry (apps/bezgelor_modules).
  """
  use BezgelorDb.DataCase

  alias Bezgelor.Modules
  alias BezgelorWorld.Zone.PlayerQuests

  @moduletag :capture_log

  # A filter that doubles every award, whatever its reason or settings: only core can keep a GM grant out of it.
  defmodule Doubler do
    def filter(:xp_award, award, _ctx), do: %{award | amount: award.amount * 2}
  end

  setup do
    # the rows a test writes are rolled back with the sandbox; the registry is told to forget them
    on_exit(fn -> Bezgelor.Hooks.put_table(%{}) end)
    :ok = Modules.reload()
  end

  defp info(extra \\ %{}),
    do: Map.merge(%{character: %{level: 1, total_xp: 0, rest_bonus_xp: 0}, xp_bonus: 0.0}, extra)

  defp total(info, amount, reason),
    do: elem(PlayerQuests.grant_xp(info, amount, reason), 0).character.total_xp

  test "with the module off, XP is what core computed" do
    assert total(info(), 100, 2) == 100
  end

  test "with the module on at x3, kills and quests earn three times, GM grants are untouched" do
    :ok = Modules.enable(:xp_rates)
    :ok = Modules.put_setting(:xp_rates, :realm_rate, 3.0)

    assert total(info(), 100, 2) == 300
    assert total(info(), 100, 3) == 300
    assert total(info(), 100, 1) == 100
  end

  test "the module's multiplier comes before the entitlement bonus" do
    :ok = Modules.enable(:xp_rates)
    :ok = Modules.put_setting(:xp_rates, :realm_rate, 2.0)

    assert total(info(%{xp_bonus: 0.05}), 100, 2) == 210
  end

  test "disabling the module restores the base rate without a restart" do
    :ok = Modules.enable(:xp_rates)
    :ok = Modules.put_setting(:xp_rates, :realm_rate, 5.0)
    assert total(info(), 100, 2) == 500

    :ok = Modules.disable(:xp_rates)
    assert total(info(), 100, 2) == 100
  end

  test "core never offers a GM grant to the hook, whatever the module does" do
    Bezgelor.Hooks.put_table(%{xp_award: [{Doubler, :doubler, 1}]})

    assert total(info(), 100, 2) == 200
    assert total(info(), 100, 1) == 100
  end
end
