defmodule BezgelorWorld.Combat.HealThreatTest do
  @moduledoc """
  Threat from healing and absorbs (issue #111, combat audit #37): the amount,
  the even split among the creatures that list the healed unit, the healer
  joining their lists, no kill credit, and a real absorb in a real zone.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, HealThreat, Instance}

  @moduletag timeout: 120_000

  @healer 0x2000_0001
  @tank 0x2000_0002
  @pos {1000.0, 10.0, 1000.0}
  # Phantasmal Armor (Esper): an absorb on the caster.
  @phantasmal_armor 32823

  defp caster(props \\ %{}), do: %{type: :player, guid: @healer, properties: props}

  defp creature(guid, state, table, creature_id \\ 100) do
    %{
      entity: %{guid: guid, creature_id: creature_id},
      ai: %{state: state, threat_table: table, combat_participants: MapSet.new()}
    }
  end

  defp zone(creatures), do: %Creatures{creatures: Map.new(creatures, &{&1.entity.guid, &1})}

  describe "amount/4 and action/5" do
    test "a heal's threat is the effective health, scaled by the effect and the ThreatMultiplier property" do
      assert HealThreat.amount(caster(), %{}, 1000, :heal) == 1000
      assert HealThreat.amount(caster(), %{threatMultiplier: 0.5}, 1000, :heal) == 500
      # The tank stance's +275% (property 132 = 2.75).
      assert HealThreat.amount(caster(%{132 => 2.75}), %{}, 1000, :heal) == 2750
      assert HealThreat.amount(caster(%{132 => 2.75}), %{threatMultiplier: 0.5}, 1000, :heal) == 1375
    end

    test "an absorb makes 50% less threat than a heal of the same size" do
      effect = %{threatMultiplier: 1.0}
      assert HealThreat.amount(caster(), effect, 1000, :absorb) == 500
      assert HealThreat.amount(caster(), effect, 1000, :absorb) * 2 == HealThreat.amount(caster(), effect, 1000, :heal)
      assert HealThreat.amount(caster(%{132 => 2.0}), effect, 1000, :absorb) == 1000
    end

    test "nil multipliers count as 1" do
      assert HealThreat.amount(caster(%{132 => nil}), %{threatMultiplier: nil}, 400, :heal) == 400
    end

    test "only a player's non-empty heal makes an action" do
      target = %{guid: @tank}
      assert [{:heal_threat, @healer, @tank, 300}] = HealThreat.action(caster(), target, %{}, 300, :heal)
      assert [] = HealThreat.action(caster(), target, %{}, 0, :heal)
      assert [] = HealThreat.action(%{type: :creature, guid: 7}, target, %{}, 300, :heal)
    end
  end

  describe "distribute/4" do
    test "splits evenly among the creatures that list the healed unit" do
      cs =
        zone([
          creature(1, :combat, %{@tank => 500}, 11),
          creature(2, :combat, %{@tank => 100, 99 => 1}, 12),
          creature(3, :combat, %{@tank => 10}, 13),
          # Not listing the tank: no share.
          creature(4, :combat, %{99 => 50}, 14),
          # Idle, evading and dead creatures have no threat list to add to.
          creature(5, :idle, %{}, 15),
          creature(6, :evade, %{@tank => 5}, 16)
        ])

      {cs, added, total} = HealThreat.distribute(cs, @healer, @tank, 900)

      assert total == 900
      for guid <- [1, 2, 3], do: assert(cs.creatures[guid].ai.threat_table[@healer] == 300)
      assert Enum.sort(added) == [{1, 11}, {2, 12}, {3, 13}]
      refute Map.has_key?(cs.creatures[4].ai.threat_table, @healer)
      refute Map.has_key?(cs.creatures[6].ai.threat_table, @healer)
      # The tank's own threat is untouched.
      assert cs.creatures[1].ai.threat_table[@tank] == 500
    end

    test "primary and bonus heal threat round separately with or without the fighter index" do
      cs = zone([creature(1, :combat, %{@tank => 1}), creature(2, :combat, %{@tank => 2})])

      for active <- [nil, %{1 => true, 2 => true}] do
        {first, added, 4} = HealThreat.distribute(%{cs | active: active}, @healer, @tank, 5)
        assert length(added) == 2
        {second, [], 2} = HealThreat.distribute(first, @healer, @tank, 3)

        for guid <- [1, 2], do: assert(second.creatures[guid].ai.threat_table[@healer] == 3)
      end
    end

    test "adds to a healer already on the list, and reports only new listings" do
      cs = zone([creature(1, :combat, %{@tank => 500, @healer => 40})])
      {cs, added, total} = HealThreat.distribute(cs, @healer, @tank, 100)
      assert cs.creatures[1].ai.threat_table[@healer] == 140
      assert added == []
      assert total == 100
    end

    test "a small heal still registers (at least 1 each)" do
      cs = zone(for n <- 1..5, do: creature(n, :combat, %{@tank => 1}))
      {cs, _, total} = HealThreat.distribute(cs, @healer, @tank, 3)
      assert total == 5
      assert Enum.all?(cs.creatures, fn {_, c} -> c.ai.threat_table[@healer] == 1 end)
    end

    test "healing does not make the healer a combat participant (no kill credit)" do
      cs = zone([creature(1, :combat, %{@tank => 500})])
      {cs, _, _} = HealThreat.distribute(cs, @healer, @tank, 100)
      refute MapSet.member?(cs.creatures[1].ai.combat_participants, @healer)
    end

    test "nobody lists the target, or no threat: nothing changes" do
      cs = zone([creature(1, :combat, %{99 => 5})])
      assert {^cs, [], 0} = HealThreat.distribute(cs, @healer, @tank, 100)
      assert {^cs, [], 0} = HealThreat.distribute(cs, @healer, 99, 0)
    end

    test "the healer can heal themself: shared among creatures that list them" do
      cs = zone([creature(1, :combat, %{@healer => 10}), creature(2, :combat, %{@healer => 10})])
      {cs, added, total} = HealThreat.distribute(cs, @healer, @healer, 200)
      assert total == 200
      assert added == []
      assert cs.creatures[1].ai.threat_table[@healer] == 110
    end
  end

  describe "apply/4 with a ThreatTransfer aura on the healer" do
    test "the aura's caster takes its share and joins the list" do
      engineer = 0x2000_0003
      aura = %{threat_transfer: 0.25, caster_guid: engineer}

      state = %{
        player_info: %{@healer => %{auras: %{1 => aura}}, engineer => %{auras: %{}}},
        zone_creatures: zone([creature(1, :combat, %{@tank => 500})])
      }

      state = HealThreat.apply(state, @healer, @tank, 1000)
      table = state.zone_creatures.creatures[1].ai.threat_table

      assert table[@healer] == 750
      assert table[engineer] == 250
    end

    test "the healer took part in each fight of the healed unit, not one who got a share of the threat" do
      engineer = 0x2000_0003
      aura = %{threat_transfer: 0.25, caster_guid: engineer}

      state = %{
        player_info: %{@healer => %{auras: %{1 => aura}}, engineer => %{auras: %{}}},
        zone_creatures:
          zone([creature(1, :combat, %{@tank => 500}), creature(2, :combat, %{99 => 500})])
      }

      %{zone_creatures: %{creatures: creatures}} = HealThreat.apply(state, @healer, @tank, 1000)

      assert CreatureCombat.took_part?(creatures[1], @healer)
      refute CreatureCombat.took_part?(creatures[1], engineer)
      refute CreatureCombat.took_part?(creatures[1], @tank)
      refute CreatureCombat.took_part?(creatures[2], @healer)
      # It gives no credit for the kill.
      assert creatures[1].ai.combat_participants == MapSet.new()
    end

    test "healing oneself is threat, but no part in the fight" do
      state = %{
        player_info: %{@healer => %{auras: %{}}},
        zone_creatures: zone([creature(1, :combat, %{@healer => 10, @tank => 10})])
      }

      state = HealThreat.apply(state, @healer, @healer, 100)
      assert state.zone_creatures.creatures[1].ai.threat_table[@healer] == 110
      refute CreatureCombat.took_part?(state.zone_creatures.creatures[1], @healer)

      state = HealThreat.apply(state, @healer, @tank, 100)
      assert CreatureCombat.took_part?(state.zone_creatures.creatures[1], @healer)
    end
  end

  describe "helped/2 and took_part?/2" do
    test "one who hit the creature or helped its enemy took part, nobody else" do
      c = %{} |> CreatureCombat.hit(@tank, 1_000) |> CreatureCombat.helped(@healer)
      assert CreatureCombat.took_part?(c, @tank)
      assert CreatureCombat.took_part?(c, @healer)
      refute CreatureCombat.took_part?(c, 99)
      refute CreatureCombat.took_part?(%{}, @tank)
      refute CreatureCombat.took_part?(nil, @tank)
    end

    test "helping twice counts once, and nobody's help leaves the creature as it was" do
      c = CreatureCombat.helped(%{}, @healer)
      assert CreatureCombat.helped(c, @healer) == c
      assert CreatureCombat.helped(%{}, nil) == %{}
    end
  end

  describe "in a zone" do
    setup do
      packet_log()
      {zone, world_id} = start_zone()
      {:ok, zone: zone, world_id: world_id}
    end

    test "an Esper's absorb adds half-rate threat to every creature in combat with them, split between them", ctx do
      yaw = 0.0
      player = enter_player(ctx.zone, 31, class: 3, level: 15, position: @pos, yaw: yaw, health: 1_000_000)
      c1 = spawn_creature(ctx.world_id, ahead(@pos, yaw, 15.0), health: 1_000_000, level: 15)
      c2 = spawn_creature(ctx.world_id, ahead(@pos, yaw + 0.2, 15.0), health: 1_000_000, level: 15)
      Instance.creature_enter_combat(ctx.zone, c1, player)
      Instance.creature_enter_combat(ctx.zone, c2, player)
      eventually(fn -> Map.has_key?(creature(ctx.zone, c1).ai.threat_table, player) end, 2_000)
      eventually(fn -> Map.has_key?(creature(ctx.zone, c2).ai.threat_table, player) end, 2_000)

      before1 = creature(ctx.zone, c1).ai.threat_table[player]
      before2 = creature(ctx.zone, c2).ai.threat_table[player]

      cast(ctx.zone, player, {:spell4, @phantasmal_armor})

      eventually(
        fn -> match?(%{absorb: n} when n > 0, Instance.spell_state(ctx.zone, player)) end,
        3_000,
        "no absorb"
      )

      %{absorb: absorb} = Instance.spell_state(ctx.zone, player)

      gain1 = creature(ctx.zone, c1).ai.threat_table[player] - before1
      gain2 = creature(ctx.zone, c2).ai.threat_table[player] - before2

      # The absorb's threat is at most half its size (the effect's own multiplier can lower it
      # further), split between the two creatures; it is more than nothing.
      assert gain1 > 0 and gain2 > 0
      assert abs(gain1 - gain2) <= 1
      assert gain1 + gain2 <= div(absorb, 2) + 2
      assert_consistent(ctx.zone)
    end
  end
end
