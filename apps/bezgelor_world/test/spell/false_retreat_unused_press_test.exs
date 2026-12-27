defmodule BezgelorWorld.Spell.FalseRetreatUnusedPressTest do
  @moduledoc """
  False Retreat from its displayed Tier 4 (tier index 5, Spell4 60283; GitHub #2911), text 515284:
  "Cooldown is reduced by 3s, if the 2nd press is not used the cooldown is reduced to
  $(spell=39246.lasdata04ms)s". The client's "False Retreat - T4 Cooldown" (Spell4 70718) sets the
  cooldown of the ability's spell group to 10 s, unless the second press's Damage Proxy has run.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, CooldownModifier, DesignedLinks}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @stalker 5
  @false_retreat 23_587
  @damage_proxy 23_595
  @tier_3 60_282
  @tier_4 60_283
  @tier_8 60_287
  @reduction 70_718
  @window 5_000

  # Two other tap abilities: Rampage and Relentless Strikes.
  @other_taps [58_524, 32_078]

  defp now, do: System.monotonic_time(:millisecond)

  defp press(ctx, tier, n),
    do:
      Instance.cast_spell(ctx.zone, ctx.player, %{
        spell4_base_id: @false_retreat,
        tier: tier,
        client_cast_id: n
      })

  defp caster(ctx), do: zone_state(ctx.zone).player_info[ctx.player].caster

  # The cooldown left once the window has closed and what that casts has run.
  defp cooldown_left(ctx, spell4) do
    eventually(
      fn -> caster(ctx).cooldowns[spell4] != nil and caster(ctx).thresholds == %{} end,
      @window + 3_000,
      "the window did not close"
    )

    Process.sleep(300)
    caster = caster(ctx)
    assert caster.thresholds == %{}
    caster.cooldowns[spell4] - now()
  end

  describe "the client's rows" do
    test "the reduction sets False Retreat's cooldown to 10 s, unless the second press hit" do
      assert [row] = Store.get_spell4_effects(@reduction)
      assert CooldownModifier.from_effect(row) == {:modify_cooldown, 2, 507, 3, 10_000.0}

      # Its prerequisite: not under a spell of group 508, the Damage Proxy's.
      assert row.prerequisiteIdCasterApply == 29_926

      assert {:ok, %{prerequisiteTypeId0: 130, prerequisiteComparisonId0: 2, objectId0: 508}} =
               Store.get(:prerequisites, 29_926)

      for tier <- 1..9 do
        {:ok, %{id: press}} = Store.get_spell4_for_tier(@false_retreat, tier)
        {:ok, %{id: hit}} = Store.get_spell4_for_tier(@damage_proxy, tier)
        assert 507 in Store.get_spell4_groups(press)
        assert 508 in Store.get_spell4_groups(hit)
      end
    end

    test "the ranks: 25 s below the displayed Tier 4, 22 s from it on" do
      for {spell4, ms} <- [{@tier_3, 25_000}, {@tier_4, 22_000}, {@tier_8, 22_000}],
          do:
            assert({:ok, %{cooldown: ^ms, threshold_time: @window}} = Store.get(:spells, spell4))
    end
  end

  describe "the link" do
    test "is there from tier index 5 on, and for no other ability" do
      linked =
        for tier <- 1..9,
            {:ok, spell4} = Store.get_spell4_for_tier(@false_retreat, tier),
            DesignedLinks.on_unused_tap(spell4) == [@reduction],
            do: tier

      assert linked == [5, 6, 7, 8, 9]

      for id <- @other_taps do
        {:ok, spell4} = Store.get(:spells, id)
        assert DesignedLinks.on_unused_tap(spell4) == []
      end
    end
  end

  describe "in a zone" do
    setup do
      packet_log()
      {zone, _world_id} = start_zone()
      player = enter_player(zone, 963, class: @stalker, level: 50, health: 50_000)
      {:ok, zone: zone, player: player}
    end

    for {name, tier, spell4, ms} <- [
          {"Tier 3 keeps its 25 s", 4, @tier_3, 25_000},
          {"Tier 4 cuts it to 10 s", 5, @tier_4, 10_000},
          {"Tier 8 keeps Tier 4's bonus", 9, @tier_8, 10_000}
        ] do
      test "the second press unused: #{name}", ctx do
        press(ctx, unquote(tier), 1)

        eventually(
          fn -> is_map_key(caster(ctx).thresholds, unquote(spell4)) end,
          2_000,
          "the first press opened no window"
        )

        assert_in_delta cooldown_left(ctx, unquote(spell4)), unquote(ms), 700
      end
    end

    test "the second press used at Tier 4: the 22 s stay, past the end of the window too", ctx do
      press(ctx, 5, 1)
      Process.sleep(600)
      press(ctx, 5, 2)

      left = cooldown_left(ctx, @tier_4)
      assert_in_delta left, 22_000, 700

      # The first press's timer still fires at the end of its 5 s: it finds no window.
      until = caster(ctx).cooldowns[@tier_4]
      Process.sleep(@window)
      assert caster(ctx).cooldowns[@tier_4] == until
    end
  end

  test "a timer that fires before the window's end casts nothing" do
    unit = %{
      guid: 1,
      type: :player,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      level: 50
    }

    {caster, _} = Caster.cast(Caster.new(), %{spell4_id: @tier_4}, unit, 0)

    assert is_map_key(caster.thresholds, @tier_4)
    assert {^caster, []} = Caster.threshold_expired(caster, @tier_4, unit, @window - 1)
  end
end
