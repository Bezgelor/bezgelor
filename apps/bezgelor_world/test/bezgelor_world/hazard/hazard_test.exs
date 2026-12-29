defmodule BezgelorWorld.HazardTest do
  @moduledoc """
  The meter of an environmental hazard (`BezgelorWorld.Hazard`) and where the Everstar Grove's
  Radioactive Pools are (`BezgelorWorld.Hazard.Areas`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Hazard.Areas

  # The heart of a pool, south-east of the Dawngrazer Rampage vista, and a place beside the pools.
  @pool {-666.2, -974.7, -3169.9}
  @dry {-686.9, -974.7, -3161.9}
  @far {-200.0, -900.0, -2000.0}

  test "the pools are in the Everstar Grove's map alone" do
    assert Areas.at(990, @pool) == [190]
    assert Areas.at(990, @dry) == []
    assert Areas.at(990, @far) == []
    assert Areas.at(426, @pool) == []
    assert Areas.worlds() == [990]
  end

  test "the Radioactive Pool fills by 2 a second and poisons at 10, 50 and 90" do
    entry = Hazard.entry(190)
    assert %{meterChangeRate: 2.0, meterMaxValue: 100, hazardTypeEnum: 1} = entry

    {m, actions} = Hazard.step(entry, nil, true)
    assert [:enable, :update] = actions
    assert m.value == 2.0 and m.tier == 0

    # Five seconds in: 10, the first threshold.
    {m, actions} = Enum.reduce(2..5, {m, []}, fn _, {m, _} -> Hazard.step(entry, m, true) end)
    assert m.value == 10.0 and m.tier == 1
    assert [{:start_spell, 50_276}, :update, {:damage, 0.02}] = actions

    # At 50 the second poison replaces the first.
    {m, actions} = Enum.reduce(6..25, {m, []}, fn _, {m, _} -> Hazard.step(entry, m, true) end)
    assert m.tier == 2
    assert [{:end_spell, 50_276}, {:start_spell, 50_298}, :update, {:damage, 0.05}] = actions
  end

  test "out of the pool the meter empties at the same rate, then the hazard goes" do
    entry = Hazard.entry(190)
    m = %{hazard_id: 190, value: 12.0, tier: 1}

    {m, actions} = Hazard.step(entry, m, false)
    assert m.value == 10.0 and m.tier == 1
    assert [:update, {:damage, 0.02}] = actions

    {m, actions} = Hazard.step(entry, m, false)
    assert m.tier == 0
    assert [{:end_spell, 50_276}, :update] = actions

    {m, _} = Enum.reduce(1..3, {m, []}, fn _, {m, _} -> Hazard.step(entry, m, false) end)
    assert {nil, [:remove]} = Hazard.step(entry, m, false)
    assert {nil, []} = Hazard.step(entry, nil, false)
  end

  # Row 50, "Poison": a maximum of 20, thresholds 1 and 60. At 60 % (12 of 20) the second spell takes the first one's place.
  test "a threshold is a percentage of the meter's maximum" do
    entry = Hazard.entry(50)
    m = %{hazard_id: 50, value: 11.0, tier: 1}

    assert {%{value: 12.0, tier: 2}, [{:end_spell, 29_021}, {:start_spell, 29_022}, :update | _]} =
             Hazard.step(entry, m, true)
  end
end
