defmodule BezgelorWorld.Combat.JoltThreatenTest do
  @moduledoc """
  Issue 2911: the Warrior's Jolt (Spell4Base 35468) gives its Threaten from displayed Tier 4 (tier index 5) up.
  Text 516913: "Grants you a Threaten for `$(eff=118354.durationMS)`s", the one row (ThreatMultiplier x1.2, 3 s,
  aimed at the primary target) of "Warrior - Jolt - Threaten T4" (Spell4 49855). No row of a Jolt casts it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DesignedLinks, PlayerProperties}
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @jolt 35_468
  # Spell4 of tier index 4 (displayed Tier 3) and 5 (displayed Tier 4).
  @jolt_t3 57_647
  @jolt_t4 57_648
  @threaten 49_855

  describe "the link" do
    test "every rank from displayed Tier 4 up gives the Warrior one Threaten, the ranks below none" do
      for tier <- 1..9 do
        {:ok, jolt} = Store.get_spell4_for_tier(@jolt, tier)
        threatens = threatens_from(jolt.id)

        if tier >= 5 do
          assert length(threatens) == 1,
                 "tier index #{tier} gave #{length(threatens)} Threatens (49855), not one"

          [threaten] = threatens
          assert %{type: 11, duration: 3_000, modifier: %{property: 132}} = threaten
          assert_in_delta threaten.modifier.percentage, 1.2, 0.0001
          assert @threaten in DesignedLinks.reachable(jolt)
        else
          assert threatens == [], "tier index #{tier}"
          refute @threaten in DesignedLinks.reachable(jolt)
        end
      end
    end

    test "another Warrior ability at Tier 8 does not give it" do
      {:ok, surge} = Store.get_spell4_for_tier(18_578, 9)
      assert threatens_from(surge.id) == []
      refute @threaten in DesignedLinks.reachable(surge)
    end
  end

  describe "in a zone" do
    setup do
      {zone, world_id} = start_zone()

      warrior =
        enter_player(zone, 1,
          class: 1,
          level: 50,
          health: 100_000_000,
          position: @pos,
          report: false
        )

      foe = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), level: 50, health: 1_000_000_000)
      # The fight is on before the first measured hit, which the opening threat (100) would skew.
      {:ok, :damaged, _} = Instance.damage_creature(zone, foe, warrior, 1_000)
      eventually(fn -> creature(zone, foe).ai.state == :combat end)
      {:ok, zone: zone, warrior: warrior, foe: foe}
    end

    test "the Threaten is the Warrior's, and the foe's threat from the next hit is 20% higher",
         ctx do
      base = threat_per_damage(ctx, @jolt_t3, 1)
      refute threatened?(ctx), "a Tier 3 Jolt gave the Threaten"

      # Jolt's own hit is not raised: the Threaten comes with the cast, after its damage row.
      assert_in_delta threat_per_damage(ctx, @jolt_t4, 2) / base, 1.0, 0.01
      refute @threaten in spells(creature(ctx.zone, ctx.foe)), "the Threaten went to the foe"

      ratio = threat_per_damage(ctx, @jolt_t3, 3) / base

      assert_in_delta ratio,
                      1.2,
                      0.01,
                      "threat of the hit after a Tier 4 Jolt: x#{ratio}, not x1.2"
    end

    test "the Threaten ends, and threat is as before", ctx do
      base = threat_per_damage(ctx, @jolt_t3, 1)
      threat_per_damage(ctx, @jolt_t4, 2)
      assert threatened?(ctx), "no Threaten on the Warrior after a Tier 4 Jolt"

      eventually(fn -> not threatened?(ctx) end, 5_000, "the Threaten did not end")
      assert_in_delta threat_per_damage(ctx, @jolt_t3, 3) / base, 1.0, 0.01
    end
  end

  # -- a Jolt through the caster alone, with no foe in reach ---------------------------------

  defp threatens_from(spell4_id) do
    unit = warrior()
    request = %{spell4_id: spell4_id, user_initiated: true, target_id: 0}
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)

    for {:apply_aura, guid, %{spell4_id: @threaten} = aura} <- run(caster, actions, unit, []) do
      assert guid == unit.guid
      aura
    end
  end

  defp warrior do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(1, 50),
      alive?: true,
      class: 1,
      vitals: %{6 => 1_000.0},
      abilities: [],
      action_set: [],
      auras: %{}
    }
  end

  defp run(_caster, [], _unit, acc), do: acc

  defp run(caster, [{:schedule, delay, id} | rest], unit, acc) do
    world = %{
      units_near: fn _position, _radius -> [unit] end,
      unit: fn guid -> if guid == unit.guid, do: unit end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    {caster, more} = Caster.execute(caster, id, unit, delay, world)
    run(caster, rest ++ more, unit, acc)
  end

  defp run(caster, [action | rest], unit, acc), do: run(caster, rest, unit, [action | acc])

  # -- in a zone -----------------------------------------------------------------------------

  # Casts a Jolt (off cooldown: the ranks share one) at the foe: the threat its hit made for each
  # point of damage. A Tier 3 Jolt has the same threatMultiplier as a Tier 4 one and no Threaten.
  defp threat_per_damage(ctx, spell4_id, n) do
    reset_cooldowns(ctx)
    before = creature(ctx.zone, ctx.foe)
    cast(ctx.zone, ctx.warrior, {:spell4, spell4_id}, ctx.foe, n)

    hit =
      eventually(
        fn ->
          c = creature(ctx.zone, ctx.foe)
          if c.entity.health < before.entity.health, do: c
        end,
        3_000,
        "#{spell4_id} did not hit the foe"
      )

    (threat(hit, ctx) - threat(before, ctx)) / (before.entity.health - hit.entity.health)
  end

  defp threat(c, ctx), do: Map.get(c.ai.threat_table, ctx.warrior, 0)

  defp threatened?(ctx), do: @threaten in spells(zone_state(ctx.zone).player_info[ctx.warrior])

  defp spells(unit), do: for({_, aura} <- Map.get(unit, :auras) || %{}, do: aura.spell4_id)

  defp reset_cooldowns(ctx) do
    {world, instance} = ctx.zone

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[ctx.warrior].caster, &%{&1 | cooldowns: %{}})
    end)
  end
end
