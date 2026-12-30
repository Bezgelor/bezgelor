defmodule BezgelorWorld.Pvp.RulesTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Pvp.{Combat, Rewards, Rules}
  alias BezgelorWorld.Spell.Caster

  describe "teams" do
    test "Dominion is Red, Exile is Blue; the temporary factions are Matching Team 1 and 2" do
      assert Rules.faction_team_for_player(166) == 0
      assert Rules.faction_team_for_player(167) == 1
      assert Rules.team_faction(0) == 391
      assert Rules.team_faction(1) == 392
      assert Rules.faction_team(391) == 0
      assert Rules.faction_team(392) == 1
      assert Rules.faction_team(166) == nil
      assert Rules.other(0) == 1
      assert Rules.event_team(0) == 6
      assert Rules.event_team(1) == 7
    end

    test "the temporary team factions are hostile to each other in the client's faction table" do
      assert BezgelorWorld.Faction.disposition(391, 392) == :hostile
      assert BezgelorWorld.Faction.disposition(392, 391) == :hostile
      assert BezgelorWorld.Faction.can_attack?(391, 392)
    end

    test "state and winner codes follow NexusForever's enums" do
      assert Enum.map([:initialized, :preparation, :in_progress, :finished], &Rules.state_code/1) == [0, 1, 2, 3]
      assert Rules.winner_code(0) == 0 and Rules.winner_code(1) == 1 and Rules.winner_code(:draw) == 2
      assert Enum.map([:completed, :forfeit, :time_expired, :cancelled], &Rules.reason_code/1) == [0, 1, 2, 3]
    end
  end

  describe "values from the client's tables" do
    test "Walatiki's game types: 90 s to prepare, 30 minutes, a wave every 30 s; the Halls: 60 s, 10 minutes, 20 s" do
      for id <- [27, 28, 29] do
        map = BezgelorWorld.Matching.Data.map(id)
        assert map.match_type == 0 and map.team_size == 10 and map.world_id == 797
        assert Rules.prep_ms(map) == 90_000
        assert Rules.match_ms(map) == 1_800_000
        assert Rules.wave_ms(map) == 30_000
      end

      halls = BezgelorWorld.Matching.Data.map(99)
      assert halls.world_id == 3449 and halls.team_size == 10
      assert Rules.prep_ms(halls) == 60_000
      assert Rules.match_ms(halls) == 600_000
      assert Rules.wave_ms(halls) == 20_000
    end

    test "Walatiki Temple and the warplot battle are available to the queue; the rated version and arenas are not" do
      data = BezgelorWorld.Matching.Data
      assert data.available?(data.map(27))
      assert data.available?(data.map(28))
      refute data.available?(data.map(38))
      refute data.available?(data.map(2))
      assert data.available?(data.map(1))
    end

    test "Halls of the Bloodsworn is available to the queue (maps 99 and 104); the rated map 105 is not" do
      data = BezgelorWorld.Matching.Data
      assert data.available?(data.map(99))
      assert data.available?(data.map(104))
      refute data.available?(data.map(105))
    end

    test "the Halls' instance data is valid, with a start at each end of the hall and the control points between" do
      doc = BezgelorData.Instances.for_world(3449)
      assert BezgelorData.Instances.validate(doc) == []
      assert BezgelorData.Instances.kind(doc) == :pvp
      assert BezgelorData.Instances.max_players(doc) == 20
      a = BezgelorData.Instances.team_start(doc, 0)
      b = BezgelorData.Instances.team_start(doc, 1)
      assert elem(a.position, 2) > 1_250 and elem(b.position, 2) < 650
      assert doc["public_event_ids"] == [877, 876]

      points = doc["pvp"]["control_points"]
      assert Enum.map(points, & &1["id"]) == ["center", "east", "west"]
      assert Enum.map(points, & &1["objective_id"]) == [5162, 5163, 5164]
      assert Enum.all?(points, fn p -> [_, _, z] = p["position"]; z < 1_305 and z > 600 end)
      assert Enum.map(doc["pvp"]["ejector_panels"], & &1["point"]) == ["center", "east", "west"]
    end

    test "the instance data is valid, with a start for each team" do
      doc = BezgelorData.Instances.for_world(797)
      assert BezgelorData.Instances.validate(doc) == []
      assert BezgelorData.Instances.kind(doc) == :pvp
      red = BezgelorData.Instances.team_start(doc, 0)
      blue = BezgelorData.Instances.team_start(doc, 1)
      # The two rows of the sub-zone 4471 with a facing, at the south and north ends.
      assert red.world_location_id == 7188 and elem(red.position, 2) < 10
      assert blue.world_location_id == 7189 and elem(blue.position, 2) > 250
      assert BezgelorData.Instances.start(doc, nil) == red
      assert BezgelorWorld.Instances.Rules.kind(797) == :pvp
    end
  end

  describe "rewards" do
    test "a win pays more than a draw, a draw more than a loss; kills, assists and masks add" do
      assert %{prestige: 100, xp_difficulty: 4} = Rules.rewards(%{result: :win})
      assert %{prestige: 60, xp_difficulty: 3} = Rules.rewards(%{result: :draw})
      assert %{prestige: 40, xp_difficulty: 3} = Rules.rewards(%{result: :loss})
      assert %{prestige: 68} = Rules.rewards(%{result: :loss, kills: 3, assists: 2, objectives: 2})
    end

    test "someone present for less than half the match gets half" do
      assert %{prestige: 50} = Rules.rewards(%{result: :win, participation: 0.4})
    end

    test "the reward actions: Prestige (currency 5), experience and credits" do
      actions = Rewards.actions(%{prestige: 130, xp_difficulty: 4}, 10)
      assert {:currency, 5, 130} in actions
      assert Enum.any?(actions, &match?({:xp, xp, 17} when xp > 0, &1))
      assert Enum.any?(actions, &match?({:currency, 1, c} when c > 0, &1))
      assert Rewards.actions(%{prestige: 0, xp_difficulty: 3}, 10) |> Enum.all?(&(elem(&1, 0) != :currency or elem(&1, 1) == 1))
    end
  end

  describe "PvP Power and Defense" do
    test "no rating is no change; offense adds, defense takes away, both capped" do
      assert Rules.power_factor(0, 0, 50) == 1.0
      assert_in_delta Rules.power_factor(1000, 0, 50), 1.1, 1.0e-9
      assert_in_delta Rules.power_factor(0, 1000, 50), 1 / 1.1, 1.0e-9
      assert_in_delta Rules.power_factor(1_000_000, 0, 50), 1.5, 1.0e-9
      assert_in_delta Rules.power_factor(1000, 0, 25), 1.2, 1.0e-9
      assert_in_delta Rules.heal_factor(1000, 50), 1.1, 1.0e-9
    end

    test "percentage offsets apply after the rating cap and can lower defense below zero" do
      assert_in_delta Rules.power_factor(1_000_000, 0, 50, {0.01, 0.0}), 1.51, 1.0e-9
      assert_in_delta Rules.power_factor(0, 0, 50, {0.0, -0.065}), 1 / 0.935, 1.0e-9
    end

    test "invalid offsets cannot create a negative heal or a nonpositive damage divisor" do
      assert Rules.heal_factor(0, 50, -1.1) == 0.0
      assert Rules.power_factor(1000, 0, 50, {0.0, -1.0}) == 1.1
    end
  end

  describe "who may hurt whom" do
    defp unit(team, active?, props \\ %{}) do
      %{type: :player, pvp_team: team, pvp_active: active?, properties: props, level: 50}
    end

    test "opposite teams of a running match only" do
      assert Combat.hostile?(unit(0, true), unit(1, true))
      refute Combat.hostile?(unit(0, true), unit(0, true))
      refute Combat.hostile?(unit(0, false), unit(1, false))
      refute Combat.hostile?(unit(nil, false), unit(1, true))
      refute Combat.hostile?(%{type: :player}, %{type: :player})
    end

    test "heals and shields are refused across teams, also in the preparation" do
      assert Combat.opposed?(unit(0, false), unit(1, false))
      refute Combat.opposed?(unit(0, true), unit(0, true))
      refute Combat.opposed?(%{}, %{})
    end

    test "damage between members is scaled by the attacker's power and the victim's defense" do
      attacker = unit(0, true, %{48 => 1000})
      victim = unit(1, true, %{49 => 1000})
      assert_in_delta Combat.damage_factor(attacker, victim), 1.1 / 1.1, 1.0e-9
      assert_in_delta Combat.damage_factor(attacker, unit(1, true)), 1.1, 1.0e-9
      assert Combat.damage_factor(attacker, unit(0, true)) == 1.0
      assert Combat.damage_factor(attacker, %{type: :creature}) == 1.0
    end

    test "healing on a teammate gets PvP Power" do
      assert_in_delta Combat.heal_factor(unit(0, true, %{48 => 1000}), unit(0, true)), 1.1, 1.0e-9
      assert Combat.heal_factor(unit(0, true, %{48 => 1000}), unit(1, true)) == 1.0
      assert Combat.heal_factor(%{}, %{}) == 1.0
    end

    test "fixed battleground damage reads separate signed Offense and Defense offsets" do
      attacker = fighter(1, 0, %{48 => 1_000})
      victim = fighter(2, 1, %{49 => 1_000})
      offense = put_in(attacker.properties[166], 0.01)
      defense = put_in(victim.properties[167], 0.01)
      sunder = put_in(victim.properties[167], -0.065)
      cleansed = update_in(sunder.properties, &Map.delete(&1, 167))

      assert tick_amount(:damage, attacker, victim) == 1_000
      assert tick_amount(:damage, offense, victim) == round(1_000 * 1.11 / 1.10)
      assert tick_amount(:damage, attacker, defense) == round(1_000 * 1.10 / 1.11)
      assert tick_amount(:damage, attacker, sunder) == round(1_000 * 1.10 / 1.035)
      assert tick_amount(:damage, attacker, cleansed) == 1_000

      assert tick_amount(:damage, %{offense | pvp_team: nil}, %{sunder | pvp_team: nil}) == 1_000
    end

    test "fixed battleground healing reads the caster's Offense offset only" do
      caster = fighter(1, 0, %{48 => 1_000})
      target = fighter(2, 0, %{167 => 0.01})
      buffed = %{caster | properties: %{48 => 1_000, 166 => 0.01, 167 => 0.01}}
      expired = update_in(buffed.properties, &Map.delete(&1, 166))

      assert tick_amount(:heal, caster, target) == 1_100
      assert tick_amount(:heal, buffed, target) == 1_110
      assert tick_amount(:heal, expired, target) == 1_100
      assert tick_amount(:heal, %{buffed | pvp_team: nil}, %{target | pvp_team: nil}) == 1_000
    end
  end

  defp fighter(guid, team, properties) do
    unit(team, true, properties)
    |> Map.merge(%{guid: guid, entity_type: 20, alive?: true, health: 2_000, max_health: 4_000})
  end

  defp tick_amount(kind, caster, target) do
    effect_type = if kind == :heal, do: 10, else: 8

    effect = %{
      effectType: effect_type,
      damageType: 1,
      dataBits00: 1_065_353_216,
      dataBits01: 1_000
    }

    aura = %{
      effect_unique_id: 1,
      periodic: %{kind: kind, caster: caster, spell4: %{id: 1}, effect: effect}
    }

    random = fn
      95, 103 -> 100
      1, 10_000 -> 9_999
    end

    aura
    |> Caster.periodic_tick(target, random: random)
    |> Enum.find_value(fn
      {:damage, _, amount, _} when kind == :damage -> amount
      {:heal, _, amount} when kind == :heal -> amount
      _ -> nil
    end)
  end
end
