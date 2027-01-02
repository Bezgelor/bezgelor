defmodule BezgelorWorld.Spell.BoltCasterShieldPierceTest do
  @moduledoc """
  Tier 8 Bolt Caster (Spell4 55552) pierces half of the target's shields between 30 and 70
  Volatility. Tooltip 489703: "While between 30 and 70 Volatility, each hit deals
  $(eff=179055.input0pct) physical damage and pierces $(eff=179055.data05pct) shields."

  Client data: damage row 179055 (caster prerequisite 38897, in the band) has dataBits05 0.5; row
  179006 (38900, not 38897) has none, nor has any row of the lower tiers (55548 is Tier 4).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DamageCalculator}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @tier4 55_548
  @tier8 55_552
  @volatility 6
  @in_band 179_055
  @out_of_band 179_006
  @shield 1_000_000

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

  describe "a cast at a shielded player" do
    test "in the band the shield takes half its share, outside it the whole" do
      inside = shells(@tier8, 60)
      above = shells(@tier8, 100)
      below = shells(@tier8, 28)

      # The shield takes 25 of 100 and health 75 in the band, 50 and 50 outside it.
      assert_in_delta ratio(inside), ratio(above) / 3, 0.005
      assert_in_delta ratio(below), ratio(above), 0.005
    end

    # The cast costs 25, paid with the first shell, and every shell takes the range from what that leaves: 25 from 50,
    # below the range, and 65 from 90, inside it. A first shell that asked before the cost would differ from the others.
    test "all three shells take the range from the Volatility the cost has left" do
      plain = @tier8 |> shells(100) |> Enum.map(&ratio([&1])) |> Enum.max()

      for shell <- shells(@tier8, 50), do: assert_in_delta(ratio([shell]), plain, 0.01)
      for shell <- shells(@tier8, 90), do: assert_in_delta(ratio([shell]), plain / 3, 0.01)
    end

    test "Tier 4 in the band leaves the shield its whole share" do
      assert_in_delta ratio(shells(@tier4, 60)), ratio(shells(@tier8, 100)), 0.005
    end
  end

  describe "the damage row" do
    test "the pierce halves the shield's share and leaves the hit as large" do
      row = row(@in_band)
      assert row.dataBits05 == 0x3F00_0000

      {pierced, plain} = {hit(row), hit(%{row | dataBits05: 0})}
      total = plain.adjusted_damage + plain.shield_absorb_amount

      assert total > 1_000
      assert plain.shield_absorb_amount == trunc(total * 0.5)
      assert pierced.shield_absorb_amount == trunc(total * 0.25)
      assert pierced.adjusted_damage + pierced.shield_absorb_amount == total
    end

    test "the pierce is of the victim's own share, and armor changes nothing in it" do
      for share <- [0.2, 0.5, 1.0], armor <- [0.0, 6_000.0] do
        victim = %{@victim | properties: %{175 => share, 42 => armor}}
        d = hit(row(@in_band), victim)
        total = d.adjusted_damage + d.shield_absorb_amount

        assert d.shield_absorb_amount == trunc(total * share * 0.5)
      end
    end

    test "a delayed hit keeps the pierce until it lands" do
      for {id, share} <- [{@in_band, 0.25}, {@out_of_band, 0.5}] do
        row = row(id)
        assert {:hit, roll} = calculate(row, @victim, defer_hit: true, defer_shield: true)
        assert roll.shield_absorb_amount == 0

        actions =
          Caster.resolve_hit(@victim, %{
            roll: roll,
            caster: @attacker,
            effect: row,
            spell4: %{id: @tier8},
            source: %{spell4_id: @tier8, root_spell4_id: 0},
            announce_cast_id: nil
          })

        assert for({:consume_shield, 2, amount} <- actions, do: amount) ==
                 [trunc(roll.adjusted_damage * share)]
      end
    end

    test "a shield too small for its share is still used up" do
      d = hit(row(@in_band), %{@victim | shield: 100})
      assert d.shield_absorb_amount == 100
    end

    test "a disabled shield takes nothing" do
      d = hit(row(@in_band), Map.put(@victim, :shield_overloaded?, true))
      assert d.shield_absorb_amount == 0
    end

    test "a row whose dataBits05 no tooltip explains leaves the shield its whole share" do
      # Spell4 54328 holds 0.5, and 26443 holds 1.0 as most rows do.
      for id <- [128_523, 83_983] do
        row = row(id)
        assert row.dataBits05 > 0
        assert hit(row) == hit(%{row | dataBits05: 0})
        assert hit(row).shield_absorb_amount > 0
      end
    end
  end

  defp row(id) do
    {:ok, row} = Store.get(:spell4_effects, id)
    row
  end

  defp hit(row, victim \\ @victim) do
    assert {:hit, d} = calculate(row, victim, [])
    d
  end

  # Variance 100%, and every chance roll fails.
  defp calculate(row, victim, opts) do
    random = fn
      95, 103 -> 100
      1, 10_000 -> 9_999
    end

    DamageCalculator.calculate(@attacker, victim, row, [random: random] ++ opts)
  end

  # What the shield took for each point health lost. (A match scales the health's part alone, by the
  # same factor for every hit here.)
  defp ratio(hits) do
    {shield, health} =
      Enum.reduce(hits, {0, 0}, fn h, {s, a} -> {s + h.shield, a + h.adjusted} end)

    assert shield > 0 and health > 0
    shield / health
  end

  # The three shells of one Bolt Caster, pressed at `volatility` (it costs 25) in a match against a
  # player whose shield takes half of a hit.
  defp shells(spell4, volatility) do
    {zone, _world_id} = start_zone()
    caster = enter_player(zone, 1, class: 2, level: 50, position: @pos)

    target =
      enter_player(zone, 2,
        level: 50,
        position: ahead(@pos, 0.0, 6.0),
        faction: 167,
        health: @shield
      )

    match(zone)

    # No deflect, glance, crit or Multi-Hit (which passes the shield).
    put_properties(zone, caster, %{35 => 40_000.0, 29 => 0.0, 34 => 0.0, 102 => 0.0, 154 => 0.0})

    put_properties(zone, target, %{
      33 => 0.0,
      41 => @shield,
      58 => 0.0,
      101 => 0.0,
      164 => 0.0,
      175 => 0.5
    })

    update_info(zone, target, &Map.put(&1, :shield, @shield))
    Instance.change_vital(zone, caster, @volatility, volatility)
    flush_sent()
    cast(zone, caster, {:spell4, spell4}, target)

    hits =
      for {:server_spell_go, bin} <- collect(3_500, 1),
          %{unit_id: ^target, effects: effects} <- SpellPacketDecode.go(bin).targets,
          %{damage: %{} = damage} <- effects,
          do: damage

    assert length(hits) == 3, "#{spell4} at #{volatility} Volatility: #{inspect(hits)}"
    hits
  end

  defp match(zone) do
    Instance.pvp(zone, {
      :setup,
      %{
        match_id: 61,
        map_id: 27,
        world_id: 797,
        teams: %{1 => 0, 2 => 1},
        names: %{1 => "Engineer", 2 => "Enemy"},
        prep_ms: 1_000,
        match_ms: 60_000,
        wave_ms: 30_000
      }
    })

    Instance.pvp(zone, {:state, :in_progress})
  end

  defp put_properties(zone, guid, properties),
    do: update_info(zone, guid, &%{&1 | properties: Map.merge(&1.properties, properties)})

  defp update_info(zone, guid, fun) do
    {world_id, instance} = zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[guid], fun)
    end)
  end
end
