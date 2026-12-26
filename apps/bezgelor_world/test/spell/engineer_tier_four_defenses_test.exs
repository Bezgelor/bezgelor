defmodule BezgelorWorld.Spell.EngineerTierFourDefensesTest do
  @moduledoc """
  The Tier 4 defenses of two Engineer abilities (issue 2911, S55), which only the tier texts name.

    * Disruptive Module, text 491707: "Increases your Shield Mitigation by $(eff=179117.data03pct) for
      $(eff=179117.durationMS)s", the one row of "Disruptive Module - T4 Buff" (Spell4 70508: property 175,
      +0.25, 6 s, only in combat).
    * Obstruct Vision, text 491787: "Grant ... Interrupt Armor to yourself and $(spell=70543.aoeTc) allies
      within $(spell=70543.aoeMax)m for $(eff=199194.durationMS)s": "Obstruct Vision - T4" (Spell4 70543,
      constraints 496: 4 units, 10 m) proxies "Interrupt Armor - 3 Seconds" (76767).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  import BezgelorWorld.DefensiveEffectsCase,
    only: [passive_attacker: 1, set_test_shield: 2, fixed_hit: 4]

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.EffectCoverage
  alias BezgelorWorld.Zone.Instance

  @pos {1_000.0, 10.0, 1_000.0}

  # Spell4 by tier index: 1 is the untiered ability, 5 the displayed Tier 4, 9 Tier 8.
  @module %{1 => 41_815, 4 => 56_114, 5 => 56_115, 9 => 56_119}
  @module_buff 70_508
  @obstruct %{1 => 51_605, 4 => 55_131, 5 => 55_132, 9 => 55_136}
  @obstruct_area 70_543
  @armor 76_767

  describe "Disruptive Module" do
    test "at Tier 4 and Tier 8 a hit raises the Engineer's own Shield Mitigation by 25% for 6 s" do
      for tier <- [5, 9] do
        {zone, engineer, foe} = fight()
        ally = enter_player(zone, 55_202, class: 4, level: 50, position: ahead(@pos, 0.0, -3.0))
        cast(zone, engineer, {:spell4, @module[tier]}, foe)

        assert [aura] = eventually(fn -> some(auras(zone, engineer, @module_buff)) end)
        assert aura.duration == 6_000
        assert %{property: 175} = aura.modifier
        assert auras(zone, ally, @module_buff) == []
      end
    end

    test "the shield takes 75% of a hit in place of 50% while it lasts" do
      {zone, engineer, foe} = fight()
      attacker = passive_attacker(zone)
      set_test_shield(zone, engineer)
      assert {100, 100} = fixed_hit(zone, attacker, engineer, 2)

      cast(zone, engineer, {:spell4, @module[5]}, foe)
      eventually(fn -> some(auras(zone, engineer, @module_buff)) end)
      set_test_shield(zone, engineer)
      assert {50, 150} = fixed_hit(zone, attacker, engineer, 2)
    end

    test "below Tier 4 it does not" do
      for tier <- [1, 4] do
        {zone, engineer, foe} = fight()
        cast(zone, engineer, {:spell4, @module[tier]}, foe)

        # The module's own periodic row is on the Engineer, so the cast has executed.
        eventually(fn -> some(auras(zone, engineer, @module[tier])) end)
        settle(zone, engineer)
        assert auras(zone, engineer, @module_buff) == []
      end
    end

    test "out of combat it does not: the buff's row asks for combat" do
      {zone, _} = start_zone()
      engineer = engineer(zone)
      cast(zone, engineer, {:spell4, @module[5]})

      eventually(fn -> some(auras(zone, engineer, @module[5])) end)
      settle(zone, engineer)
      assert auras(zone, engineer, @module_buff) == []
    end
  end

  describe "Obstruct Vision" do
    test "at Tier 4 and Tier 8 the Engineer and an ally within 10 m each gain 1 Interrupt Armor for 3 s" do
      for tier <- [5, 9] do
        {zone, engineer, foe} = fight()
        # Behind the Engineer: the area is round them, not the ability's own shape.
        near = enter_player(zone, 55_202, class: 4, level: 50, position: ahead(@pos, 0.0, -9.0))
        far = enter_player(zone, 55_203, class: 4, level: 50, position: ahead(@pos, 0.0, -14.0))
        cast(zone, engineer, {:spell4, @obstruct[tier]}, foe)

        for guid <- [engineer, near] do
          assert [aura] = eventually(fn -> some(auras(zone, guid, @armor)) end)
          assert aura.duration == 3_000
          assert Instance.spell_state(zone, guid).interrupt_armor == 1
        end

        assert auras(zone, far, @armor) == []
        assert creature_auras(zone, foe, @armor) == []
      end
    end

    test "with no ally near, the Engineer gains it once" do
      {zone, engineer, foe} = fight()
      cast(zone, engineer, {:spell4, @obstruct[5]}, foe)

      assert [_] = eventually(fn -> some(auras(zone, engineer, @armor)) end)
      assert Instance.spell_state(zone, engineer).interrupt_armor == 1
    end

    test "it hits no one and still gives it" do
      {zone, _} = start_zone()
      engineer = engineer(zone)
      cast(zone, engineer, {:spell4, @obstruct[5]})

      assert [_] = eventually(fn -> some(auras(zone, engineer, @armor)) end)
    end

    test "of five allies in range the four closest gain it" do
      {zone, engineer, foe} = fight()

      allies =
        for n <- 1..5,
            do:
              enter_player(zone, 55_210 + n,
                class: 4,
                level: 50,
                position: ahead(@pos, 0.0, -1.5 * n)
              )

      cast(zone, engineer, {:spell4, @obstruct[5]}, foe)
      eventually(fn -> some(auras(zone, hd(allies), @armor)) end)
      settle(zone, engineer)

      assert Enum.map(allies, &length(auras(zone, &1, @armor))) == [1, 1, 1, 1, 0]
      assert length(auras(zone, engineer, @armor)) == 1
    end

    test "below Tier 4 it does not" do
      for tier <- [1, 4] do
        {zone, engineer, foe} = fight()
        near = enter_player(zone, 55_202, class: 4, level: 50, position: ahead(@pos, 0.0, -3.0))
        health = creature(zone, foe).entity.health
        cast(zone, engineer, {:spell4, @obstruct[tier]}, foe)

        eventually(fn -> creature(zone, foe).entity.health < health end)
        settle(zone, engineer)
        assert auras(zone, engineer, @armor) == []
        assert auras(zone, near, @armor) == []
      end
    end
  end

  test "no client row casts either spell, and the closure names them from Tier 4 up" do
    refute Enum.any?(Store.list(:spell4_effects), fn row ->
             Map.get(row, :effectType) == 0x1A and
               (Map.get(row, :dataBits00) in [@module_buff, @obstruct_area] or
                  Map.get(row, :dataBits01) in [@module_buff, @obstruct_area])
           end)

    for {ability, child} <- [{@module, @module_buff}, {@obstruct, @obstruct_area}],
        {tier, id} <- ability do
      assert child in EffectCoverage.closure([id]) == tier >= 5, "#{id} (tier index #{tier})"
    end
  end

  defp fight do
    {zone, world} = start_zone()
    engineer = engineer(zone)
    {zone, engineer, spawn_creature(world, ahead(@pos, 0.0, 5.0), level: 50, health: 10_000_000)}
  end

  defp engineer(zone),
    do: enter_player(zone, 55_201, class: 2, level: 50, position: @pos, health: 1_000_000)

  # Until the player's cast and every cast it set off have executed.
  defp settle(zone, guid),
    do: eventually(fn -> zone_state(zone).player_info[guid].caster.pending == %{} end)

  defp some([]), do: nil
  defp some(list), do: list

  defp auras(zone, guid, spell4_id),
    do: of_spell(Map.get(zone_state(zone).player_info[guid], :auras, %{}), spell4_id)

  defp creature_auras(zone, guid, spell4_id),
    do: of_spell(Map.get(creature(zone, guid), :auras, %{}), spell4_id)

  defp of_spell(auras, spell4_id),
    do: for({_, %{spell4_id: ^spell4_id} = aura} <- auras, do: aura)
end
