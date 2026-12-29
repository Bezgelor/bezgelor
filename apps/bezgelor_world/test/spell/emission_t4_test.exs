defmodule BezgelorWorld.Spell.EmissionT4Test do
  @moduledoc """
  GitHub #2588: the Medic's Emission at its fourth tier "still costs Focus below 2 Actuators". The tier's
  text (tooltip 514929, Spell4 60115's LAS tier text) is "No Focus cost while below 2 Actuators". Emission's
  ranks 60115-60119 (UI tier 4 and up) are the only player spells in group 499, the group the Medic's
  "Emission - T4 Cost Modifier" (70574) changes while Actuators < 2.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Vital

  # Emission: UI tier 3 (tierIndex 4) and UI tier 4 (tierIndex 5).
  @tier_3 60_114
  @tier_4 60_115

  defp medic(actuators),
    do: %{guid: 1, class: 4, level: 50, vitals: %{15 => 100.0, 6 => actuators}, properties: %{}, auras: []}

  defp focus_cost(spell4_id, unit),
    do: for(%{vital: 15, amount: a} <- Vital.costs(spell4_id, unit), do: a)

  test "at its fourth tier Emission costs no Focus below 2 Actuators" do
    assert focus_cost(@tier_4, medic(0)) == []
    assert focus_cost(@tier_4, medic(1)) == []
  end

  test "from 2 Actuators it costs Focus again" do
    assert [_] = focus_cost(@tier_4, medic(2))
    assert [_] = focus_cost(@tier_4, medic(3))
  end

  test "below its fourth tier it always costs Focus" do
    assert [_] = focus_cost(@tier_3, medic(0))
  end
end
