defmodule BezgelorWorld.Zone.WaterspoutLaunchTest do
  @moduledoc """
  The Celestion waterspouts launch a player who crosses one (GitHub #951, Surf's Way Up 7028: the
  Big Waterspout 34306 under Godsbreath Terrace, the smaller Waterspout 33102). Each is a speed pad
  record (`speed_pads.json`, kind "waterspout") whose spell is an existing hoverboard jump pad spell:
  the rider casts it on itself, as a pad does, and its kind 11 self-target row is the jump (designed,
  docs/design/designed-values.md, "Waterspout launches").
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Zone.SpeedPads

  # The Big Waterspout's 100 m arc clears the floating islands (about -709 to -726 m) from its ground
  # (-798.7 m); the smaller spout's is the same 100 m arc, the smallest existing pad arc at or above the
  # 64 m of its own trampoline 36349.
  @big {34_306, 82_854, 100.0}
  @small {33_102, 82_854, 100.0}

  defp jump_row(spell4_id),
    do: Enum.find(Store.get_spell4_effects(spell4_id), &(&1.effectType == 3))

  defp float(bits) do
    <<value::float-32>> = <<bits::32>>
    value
  end

  test "the Big Waterspout is a record that any player crosses and credits its activation; the smaller one is not credited" do
    assert %{spell4_id: 82_854, kind: "waterspout", on_foot: true, activates: true} =
             SpeedPads.record(34_306)

    # TargetGroup 7664 of QuestObjective 13659 holds only 34306, so the smaller spout credits nothing.
    assert %{spell4_id: 82_854, kind: "waterspout", on_foot: true} = SpeedPads.record(33_102)
    refute Map.get(SpeedPads.record(33_102), :activates)
  end

  test "each waterspout has the 5 m telegraph radius, centred on its spawn point" do
    for {creature, _spell, _arc} <- [@big, @small] do
      assert SpeedPads.radius(creature) == 5.0
      assert SpeedPads.center_height(creature) == 0.0
    end
  end

  test "each waterspout's spell is a self-target kind 11 jump of the arc its record was chosen for" do
    for {_creature, spell, arc} <- [@big, @small] do
      assert %{dataBits00: 11, dataBits06: bits, targetFlags: 1} = jump_row(spell)
      assert float(bits) == arc
    end
  end

  test "the re-trigger cooldown is that of a pad that throws the player" do
    assert SpeedPads.cooldown(82_854) == 4_000
    assert SpeedPads.again_ms(82_854) == 2_500
  end

  test "a rider's own kind 11 row of a waterspout spell lifts the rider, as a pad's jump does" do
    rider = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :player}

    for {_creature, spell, _arc} <- [@big, @small] do
      effect = jump_row(spell)
      target = %{unit: rider, flags: 1, effects: []}
      acc = {[target], [], []}

      assert {[%{effects: [%{entry: ^effect}]}], [], []} =
               SupportEffects.apply(3, effect, 1, target, 0, %{id: spell}, rider, [], acc)
    end
  end

  # #951, Auger Enhancements (6978) and Godwood Ascension (6979): the smaller spouts stand on the floor of
  # The Pools of Vitara and on the terrace above it, and are the way up to the next level. Retail's own
  # trampoline of each spout (36349 for 33102, 38247 for 34306) gives the height it was made to lift.
  defp height(%{position: [_x, y, _z]}), do: y
  defp height(%{position: {_x, y, _z}}), do: y

  defp arc(spell4_id) do
    %{dataBits06: bits} = jump_row(spell4_id)
    float(bits)
  end

  test "each waterspout's launch is at least as high as the spout's own trampoline" do
    for {creature, trampoline} <- [{34_306, 38_247}, {33_102, 36_349}] do
      assert arc(SpeedPads.record(creature).spell4_id) >= arc(trampoline),
             "Waterspout #{creature} arcs lower than its trampoline #{trampoline}"
    end
  end

  test "a Pools of Vitara waterspout launches a rider above the Auger Enhancements drills' terrace" do
    launch = arc(SpeedPads.record(33_102).spell4_id)
    # The Primal Siphoning Drills of 6978's objective 12672 (TargetGroup 7997 = Creature2 52860).
    drills = Enum.map(Store.get_spawns_for_creature(52_860), &height/1)
    floor_spouts = Store.get_spawns_for_creature(33_102) |> Enum.filter(&(height(&1) < -900.0))

    assert drills != [] and floor_spouts != []

    for spout <- floor_spouts do
      assert height(spout) + launch > Enum.max(drills),
             "a launch from #{height(spout)} m tops out under the drills' terrace (#{Enum.max(drills)} m)"
    end
  end

  test "a second player inside the 5 m circle is not lifted by the rider's cast" do
    rider = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :player}
    bystander = %{guid: 8, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :player}
    effect = jump_row(82_854)
    target = %{unit: bystander, flags: 2, effects: []}
    acc = {[target], [], []}

    assert {[%{effects: []}], [], []} =
             SupportEffects.apply(3, effect, 1, target, 0, %{id: 82_854}, rider, [], acc)
  end
end
