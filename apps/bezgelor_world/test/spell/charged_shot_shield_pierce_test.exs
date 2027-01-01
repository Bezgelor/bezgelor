defmodule BezgelorWorld.Spell.ChargedShotShieldPierceTest do
  @moduledoc """
  Tier 4 Charged Shot pierces the target's shield at every stage. Text 506145: "C1: Pierces
  $(spell=34718.lasData03pct) shield. C2: Pierces $(spell=34718.lasData04pct) shield. C3: Pierces
  $(spell=34718.lasData09pct) shield."

  Client data: Spell4Thresholds gives the three stages of each rank, normal (base 20684) and surged
  (20685). From tier index 5 (Tier 4) on, the damage rows of those stages hold 1.0 (C1), 0.75 (C2)
  and 0.5 (C3) in dataBits05; below it they hold none.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DamageCalculator}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @shield 1_000_000
  @damage 8
  @tier3 4
  @tier4 5

  # The shield's part of a hit where it takes half: what the pierce of C1, C2 and C3 leaves of it.
  @pierced [0.0, 0.125, 0.25]
  @whole [0.5, 0.5, 0.5]

  @attacker %{
    guid: 1,
    type: :player,
    level: 50,
    health: 1_000,
    max_health: 1_000,
    properties: %{35 => 40_000.0}
  }
  @victim %{
    guid: 2,
    type: :player,
    level: 50,
    health: @shield,
    max_health: @shield,
    shield: @shield,
    max_shield: @shield,
    properties: %{175 => 0.5}
  }

  describe "the stages' damage rows" do
    for {name, base} <- [{"normal", 20_684}, {"surged", 20_685}] do
      test "#{name}: every rank from Tier 4 on pierces, none below it" do
        for tier <- 1..9 do
          shares = for row <- stage_rows(unquote(base), tier), do: shield_share(hit(row))
          expected = if tier >= @tier4, do: @pierced, else: @whole

          assert_shares(shares, expected, "tier index #{tier}")
        end
      end
    end

    test "the pierce leaves the hit as large" do
      for row <- stage_rows(20_684, @tier4) ++ stage_rows(20_685, @tier4) do
        {pierced, plain} = {hit(row), hit(%{row | dataBits05: 0})}
        assert total(plain) > 1_000
        assert total(pierced) == total(plain)
        assert pierced.shield_absorb_amount < plain.shield_absorb_amount
      end
    end

    test "the Tier 8 burn, whose text names no pierce, leaves the shield its whole share" do
      # Row 200707 (Spell4 77175) holds 0.5; text 506146 gives its damage alone.
      row = row(200_707)
      assert row.dataBits05 == 0x3F00_0000
      assert hit(row) == hit(%{row | dataBits05: 0})
      assert_in_delta shield_share(hit(row)), 0.5, 0.001
    end
  end

  describe "a shot at a shielded player" do
    test "held to C1, C2 and C3, Tier 4 pierces where Tier 3 does not" do
      assert_pierced(shots(@tier4, &press/4), shots(@tier3, &press/4))
    end

    test "the surged stages do so too" do
      assert_pierced(shots(@tier4, &surged_stage/4), shots(@tier3, &surged_stage/4))
    end
  end

  # -- the rows --------------------------------------------------------------------------------

  # The Spell4s of C1, C2 and C3 (Spell4Thresholds) of a rank of Charged Shot.
  defp stages(base, tier) do
    {:ok, %{id: root}} = Store.get_spell4_for_tier(base, tier)
    stages = root |> Store.get_spell4_thresholds() |> Enum.sort_by(& &1.orderIndex)
    assert length(stages) == 3
    Enum.map(stages, & &1.spell4IdToCast)
  end

  defp stage_rows(base, tier) do
    for spell4 <- stages(base, tier) do
      assert [row] = Enum.filter(Store.get_spell4_effects(spell4), &(&1.effectType == @damage))
      row
    end
  end

  defp row(id) do
    {:ok, row} = Store.get(:spell4_effects, id)
    row
  end

  # Variance 100%, and every chance roll fails.
  defp hit(row) do
    random = fn
      95, 103 -> 100
      1, 10_000 -> 9_999
    end

    assert {:hit, d} = DamageCalculator.calculate(@attacker, @victim, row, random: random)
    d
  end

  defp total(d), do: d.adjusted_damage + d.shield_absorb_amount
  defp shield_share(d), do: d.shield_absorb_amount / total(d)

  defp assert_shares(shares, expected, what) do
    for {stage, share, want} <- Enum.zip([1..3, shares, expected]) do
      assert_in_delta share,
                      want,
                      0.005,
                      "#{what}, C#{stage}: the shield took #{share}, not #{want}"
    end
  end

  # -- the shots -------------------------------------------------------------------------------

  # How long the key is held for C1, C2 (from 1 s) and C3 (from 2.4 s).
  @holds [200, 1_500, 2_800]

  # A match scales the health's part alone, by one factor for every hit here, so a rank's hits are
  # compared with those of the rank below: where half goes to the shield, a pierce of 0.75 leaves it
  # 1 for each 7 of health, and one of 0.5 leaves it 1 for each 3.
  defp assert_pierced(pierced, whole) do
    for {stage, got, plain, part} <- Enum.zip([1..3, pierced, whole, [0.0, 1 / 7, 1 / 3]]) do
      assert plain > 0

      assert_in_delta got / plain,
                      part,
                      0.005,
                      "C#{stage}: shield per health #{got}, unpierced #{plain}"
    end
  end

  defp press(zone, caster, target, {tier, stage}) do
    {:ok, %{id: root}} = Store.get_spell4_for_tier(20_684, tier)
    cast(zone, caster, {:spell4, root}, target, stage)
    Process.sleep(Enum.at(@holds, stage - 1))
    Instance.release_spell(zone, caster, 20_684)
  end

  defp surged_stage(zone, caster, target, {tier, stage}) do
    spell4 = Enum.at(stages(20_685, tier), stage - 1)

    Instance.cast_spell(zone, caster, %{
      spell4_id: spell4,
      target_id: target,
      user_initiated: false
    })
  end

  # What the shield took for each point health lost, for the hit of each stage, shot by `shoot` in a
  # match at a player whose shield takes half.
  defp shots(tier, shoot) do
    {zone, _world_id} = start_zone()
    caster = enter_player(zone, 1, class: 7, level: 50, position: @pos)

    target =
      enter_player(zone, 2,
        level: 50,
        position: ahead(@pos, 0.0, 6.0),
        faction: 167,
        health: @shield
      )

    match(zone)

    # No deflect, glance, crit or Multi-Hit (which passes the shield), and no hit that kills.
    put_properties(zone, caster, %{35 => 1_000.0, 29 => 0.0, 34 => 0.0, 102 => 0.0, 154 => 0.0})

    put_properties(zone, target, %{
      33 => 0.0,
      41 => @shield,
      58 => 0.0,
      101 => 0.0,
      164 => 0.0,
      175 => 0.5
    })

    for stage <- 1..3 do
      :ok = Instance.update_entity(zone, target, &%{&1 | health: &1.max_health})
      update_info(zone, target, &Map.put(&1, :shield, @shield))
      # The last shot's cooldown.
      update_info(zone, caster, &Map.put(&1, :caster, Caster.new()))
      flush_sent()
      shoot.(zone, caster, target, {tier, stage})

      hits =
        for {:server_spell_go, bin} <- collect(1_000, 1),
            %{unit_id: ^target, effects: effects} <- SpellPacketDecode.go(bin).targets,
            %{damage: %{} = damage} <- effects,
            do: damage

      assert length(hits) == 1, "tier index #{tier}, C#{stage}: #{inspect(hits)}"
      [hit] = hits
      hit.shield / hit.adjusted
    end
  end

  defp match(zone) do
    Instance.pvp(zone, {
      :setup,
      %{
        match_id: 62,
        map_id: 27,
        world_id: 797,
        teams: %{1 => 0, 2 => 1},
        names: %{1 => "Spellslinger", 2 => "Enemy"},
        prep_ms: 1_000,
        match_ms: 60_000,
        wave_ms: 30_000
      }
    })

    Instance.pvp(zone, {:state, :in_progress})
  end

  defp put_properties(zone, guid, properties),
    do: update_info(zone, guid, &%{&1 | properties: Map.merge(&1.properties, properties)})

  defp update_info({world_id, instance}, guid, fun) do
    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[guid], fun)
    end)
  end
end
