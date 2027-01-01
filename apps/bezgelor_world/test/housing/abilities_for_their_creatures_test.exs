defmodule BezgelorWorld.Housing.AbilitiesForTheirCreaturesTest do
  @moduledoc """
  The abilities of the Eldan Test Lab and of the Anti-Air Defense Tower take a share of their target's health, a row per
  kind of target (`Spell4Effects`, damage by the target's maximum health with an IsCreature target prerequisite). Each row
  counts for its own creature alone: the shares below are the client's, and nobody else loses anything.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.CombatCase

  @at {1000.0, 10.0, 1000.0}
  @health 100_000
  # The holoturrets' own faction: neutral, and anybody may attack it.
  @anybodys_foe 218

  # {ability, creature, the shares of its rows together}
  @shares [
    # Blink Strike, Dash Damage and Wave of Light: the Large (47156), the Standard (47278) and the Micro Eldan Holoturret
    # (47279). Those of the lab's introduction have a row in one ability each: 54258, 54259 and 54260.
    {45_831, 47_156, 0.12},
    {45_831, 47_278, 0.30},
    {45_831, 54_259, 0.30},
    {45_831, 47_279, 0.40},
    {45_872, 47_156, 0.21},
    {45_872, 54_258, 0.21},
    {45_872, 47_278, 0.35},
    {45_872, 47_279, 0.55},
    {45_857, 47_156, 0.085},
    {45_857, 47_278, 0.12},
    {45_857, 47_279, 0.55},
    {45_857, 54_260, 0.55},
    # The Sidewinder Missile: 40% of the Ivory Glider it is aimed at and 20% of those in its blast, 10% and 5% of a Cerulean.
    {47_725, 49_701, 0.60},
    {47_725, 49_702, 0.15}
  ]

  defp in_front(creature_id) do
    {world_id, 1} = zone = start_zone()
    guid = enter(zone, connection(), position: @at, character: [level: 50])
    # (no Multi-Hit, BaseMultiHitChance 154: its second hit would come on top of the share)
    :ok = Instance.update_entity(zone, guid, &Map.put(&1, :properties, %{154 => 0.0}))

    target =
      CombatCase.spawn_creature(world_id, CombatCase.ahead(@at, 0.0, 2.0),
        creature_id: creature_id,
        faction: @anybodys_foe,
        health: @health,
        level: 50
      )

    collect_packets(200)
    {zone, guid, target}
  end

  defp lost(zone, target), do: @health - CombatCase.creature(zone, target).entity.health

  for {spell, creature, share} <- @shares do
    test "#{spell} takes #{Float.round(share * 100, 1)}% of creature #{creature}" do
      {zone, guid, target} = in_front(unquote(creature))
      CombatCase.cast(zone, guid, {:spell4, unquote(spell)}, target)
      assert eventually(fn -> lost(zone, target) > 0 end, 5_000)
      # (every row of the cast lands)
      Process.sleep(500)
      # (a roll of 95 to 102 % of the amount: `Spell.DamageCalculator`)
      taken = lost(zone, target) / @health / unquote(share)
      assert taken > 0.949 and taken < 1.021, "#{taken} of the share"
    end
  end

  # (the Augmented Gronyx has a row of its own in the lab's three: no share of health)
  for spell <- [45_831, 45_872, 45_857] do
    test "#{spell} hurts the Augmented Gronyx" do
      {zone, guid, target} = in_front(38_851)
      CombatCase.cast(zone, guid, {:spell4, unquote(spell)}, target)
      assert eventually(fn -> lost(zone, target) > 0 end, 5_000)
      Process.sleep(500)
      # (less than the smallest share, 8.5 %: none of the holoturrets' rows)
      assert lost(zone, target) < 0.05 * @health
    end
  end

  for spell <- [45_831, 45_872, 45_857, 47_725] do
    test "#{spell} takes nothing from another creature" do
      {zone, guid, target} = in_front(11_441)
      CombatCase.cast(zone, guid, {:spell4, unquote(spell)}, target)
      Process.sleep(2_000)
      assert lost(zone, target) == 0
    end
  end
end
