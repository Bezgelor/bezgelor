defmodule BezgelorWorld.Zone.WoundedUnitsTest do
  @moduledoc """
  Units there to be healed (`Zone.WoundedUnits`). A Healing Hand (6575, production report
  1008): "Heal Injured Radiant Guards around Vigilant's Stand" failed with "Target requirements
  not met". The guards' medkit 34519 needs its target below 100% health (Spell4
  targetBeginInnateRequirement 1, value 100, eval 8), which the client checks before it sends the
  cast, and the guards stood at full health. Needs the client tables extracted with the target
  requirement (`extract_game_data.py --only Spell4Casting`).
  """
  # Viewer registry is shared.
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{Creatures, WoundedUnits}

  # The four Injured Radiant Guards of objective 10358.
  @guards [30_616, 30_617, 30_619, 30_621]

  setup do
    on_exit(fn -> CreatureViewers.remove_all(self()) end)
    :ok
  end

  defp now, do: System.monotonic_time(:millisecond)

  # As the designed spawns place them (DesignedSpawns: level only, no captured health).
  defp spawn_guard(creature_id, cs \\ Creatures.new(22)) do
    {{:ok, guid}, cs} =
      Creatures.spawn_dynamic(cs, %{
        creature_id: creature_id,
        position: [-3293.0, -791.5, -3823.2],
        respawn_time_ms: 60_000,
        stat_overrides: [%{stat_id: 10, value: 7.0}]
      })

    {guid, cs}
  end

  test "the medkit needs its guard below full health, and the extract says so" do
    assert %{
             targetBeginInnateRequirement: 1,
             targetBeginInnateRequirementValue: 100,
             targetBeginInnateRequirementEval: 8
           } = Store.get_spell4_casting(34_519)

    for guard <- @guards, do: assert(WoundedUnits.threshold(guard) == 100, "creature #{guard}")
  end

  test "an Injured Radiant Guard spawns wounded, as the captured soldiers of Helping Hand" do
    for guard <- @guards do
      {guid, cs} = spawn_guard(guard)
      %{entity: %{health: health, max_health: max}} = Creatures.get(cs, guid, now())
      assert max > 0
      assert health < max, "creature #{guard}: #{health} of #{max}"
      assert health == trunc(max * 281 / 1880)
    end
  end

  test "a heal raises the guard's health, and it is wounded again for the next player" do
    {guid, cs} = spawn_guard(30_616)
    %{entity: %{health: wounded, max_health: max}} = Creatures.get(cs, guid, now())

    {health, cs} = Creatures.heal(cs, guid, 150)
    assert health == wounded + 150
    {^max, cs} = Creatures.heal(cs, guid, max)

    # The first heal's message comes too early: the guard was healed again since.
    again = WoundedUnits.again_ms() + 1_000
    assert_receive {:wounded_again, ^guid, first}, again
    assert_receive {:wounded_again, ^guid, last}, again
    cs = Creatures.wounded_again(cs, guid, first)
    assert Creatures.get(cs, guid, now()).entity.health == max
    cs = Creatures.wounded_again(cs, guid, last)
    assert Creatures.get(cs, guid, now()).entity.health == wounded
  end

  test "a Wounded Exile Soldier has the health it was captured with, and can be healed" do
    {{:ok, guid}, cs} =
      Creatures.spawn_dynamic(Creatures.new(51), %{
        creature_id: 18_721,
        position: [4773.2, -879.7, -2211.9],
        stat_overrides: [%{stat_id: 0, value: 281.0}, %{stat_id: 10, value: 14.0}]
      })

    %{entity: %{health: 281, max_health: max}} = Creatures.get(cs, guid, now())
    # Its own health (Creature2OverrideProperties), not the 4116 its kind has at level 14.
    assert max == 1880
    assert {531, _cs} = Creatures.heal(cs, guid, 250)
  end

  test "the two treatments: a channel of heals and nothing else" do
    assert WoundedUnits.treatment?(34_519)
    assert WoundedUnits.treatment?(54_204)
    # A 2 s cast with an Activate row (Wounded Farmer, 4663), and the Medic's own heals.
    for spell <- [39_299, 2_767, 2_768], do: refute(WoundedUnits.treatment?(spell), "#{spell}")
  end

  test "it respawns wounded" do
    {guid, cs} = spawn_guard(30_616)
    %{entity: %{health: wounded}} = Creatures.get(cs, guid, now())

    {{:ok, :killed, _}, cs} = Creatures.damage(cs, guid, 0x2000_0001, 1_000_000, now())
    cs = Creatures.respawn(cs, guid)
    assert Creatures.get(cs, guid, now()).entity.health == wounded
  end

  test "a captured health is kept, and a unit with no such activation is at full health" do
    # A Radiant Legionnaire of Illium whose activate spell has the same requirement, captured at
    # the full health of its kind (stat 0).
    {{:ok, guid}, cs} =
      Creatures.spawn_dynamic(Creatures.new(22), %{
        creature_id: 40_611,
        position: [0.0, 0.0, 0.0],
        stat_overrides: [%{stat_id: 0, value: 1578.0}, %{stat_id: 10, value: 7.0}]
      })

    %{entity: %{health: health, max_health: max}} = Creatures.get(cs, guid, now())
    assert health == max

    # Guardian Villos (30343), A Healing Hand's neighbour at Lightreach: no activate spell.
    {guid, cs} = spawn_guard(30_343, cs)
    %{entity: %{health: health, max_health: max}} = Creatures.get(cs, guid, now())
    assert health == max
    assert WoundedUnits.threshold(30_343) == nil
  end
end
