defmodule BezgelorWorld.Path.SettlerOutpostTest do
  @moduledoc """
  A Settler improvement that needs another standing first
  (`PathSettlerImprovementGroup.pathSettlerImprovementGroupIdOutpostRequired`): Vendbot 9000 (406)
  after the Invasion Point (393), as a retail recording of the path shows.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Paths
  alias BezgelorWorld.Path.Settler

  @now 1_000_000

  test "Vendbot 9000 names the Invasion Point as the improvement it needs" do
    assert %{pathSettlerImprovementGroupIdOutpostRequired: 393} =
             Paths.row(:improvement_group, 406)
  end

  test "it may be built only while the Invasion Point stands" do
    vendbot = Paths.row(:improvement_group, 406)

    refute Settler.outpost_ready?(vendbot, %{}, @now)
    refute Settler.outpost_ready?(vendbot, %{393 => %{expires_at: @now - 1}}, @now)
    refute Settler.outpost_ready?(vendbot, %{394 => %{expires_at: @now + 60_000}}, @now)
    assert Settler.outpost_ready?(vendbot, %{393 => %{expires_at: @now + 60_000}}, @now)
  end

  test "a group that needs nothing may always be built" do
    invasion_point = Paths.row(:improvement_group, 393)
    assert Settler.outpost_ready?(invasion_point, %{}, @now)
  end
end
