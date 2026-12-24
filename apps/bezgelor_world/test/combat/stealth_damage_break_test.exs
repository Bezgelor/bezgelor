defmodule BezgelorWorld.Combat.StealthDamageBreakTest do
  @moduledoc """
  GitHub #2911 (F48): damage takes a Stalker out of Stealth, unless the stealth row says it does not.

  Client data. "Stealth - Stalker - On" 38784 has two Stealth rows (effect type 83) that differ in
  dataBits02 and in their caster prerequisite: 83834 (0) without the Assassin AMP's spell 59389
  (prerequisite 16152), 95774 (1) with it (16153). Assassin (AMP 855, text 570537): "After ...s,
  taking damage will no longer break you out of Stealth"; its first 3 s are the proc 178239, which
  casts "Cancel Stealth for Assassin" 72838 on damage. Tactical Retreat's own stealth 38913 (row
  95779, dataBits02 1): "Prevents damage taken from breaking Stealth for ...s".

  What counts as damage (docs/design/designed-values.md, "Stealth"): a hit or a tick of damage over
  time that takes health. One that the shield or an absorb takes whole does not. The rule is the
  stealth row's, so it holds for every class: a quest's or a Settler station's stealth ends too.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, DamageCalculator, Unit}
  alias BezgelorWorld.Zone.{Instance, PlayerAuras, PlayerResources}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @innate 46_073
  @stealth_on 38_784
  @assassin 59_389
  @assassin_window 178_239
  @tactical_retreat_stealth 38_913
  # A creature's ordinary attack.
  @source %{spell4_id: 3_941, root_spell4_id: 0}
  @swing_damage 42_521
  # Additional Nature Over Time: damage every 3 s for 15 s.
  @bleed 25_206
  # Runes of Protection's absorb.
  @runes_absorb 78_708
  # "Stealth Field Generator", tagged Q5375 and Q5374; "Quickly and Quietly", tagged Q6959: stealth
  # and four times the speed (property 100) for 120 s; the Settler station "Cloaking Technology".
  @quest_stealth 29_517
  @quest_cloak 37_089
  @settler_stealth 27_362

  setup do
    packet_log(false)
    {zone, world} = start_zone()

    stalker =
      enter_player(zone, 10,
        class: 5,
        level: 15,
        position: @pos,
        health: 1_000_000,
        report: false
      )

    # It never swings by itself: each test lands its own hits.
    creature = spawn_creature(world, ahead(@pos, 0.0, 5.0), health: 100_000, level: 15)

    :ok =
      Instance.update_creature(zone, creature, fn c ->
        c |> Map.put(:script_flags, %{passive: true}) |> Map.put(:auto_attack, false)
      end)

    {:ok, zone: zone, stalker: stalker, creature: creature}
  end

  describe "without the Assassin AMP" do
    test "damage breaks Stealth inside the AMP's 3 s window", ctx do
      stealth(ctx, @innate)
      hit(ctx, 100)
      refute stealthed?(ctx), "a hit right after stealthing left the Stalker stealthed"
    end

    test "damage breaks Stealth after the AMP's 3 s window too", ctx do
      stealth(ctx, @innate)
      Process.sleep(3_300)
      assert stealthed?(ctx)
      hit(ctx, 100)
      refute stealthed?(ctx), "a hit 3.3 s after stealthing left the Stalker stealthed"
      # The whole buff goes, as a cancelled one does.
      refute aura?(ctx, &(&1.spell4_id == @stealth_on))
    end

    test "a hit that takes no health does not break Stealth", ctx do
      stealth(ctx, @innate)
      hit(ctx, 0)
      Process.sleep(300)
      assert stealthed?(ctx)
    end

    test "damage dealt to another player does not break Stealth", ctx do
      other =
        enter_player(ctx.zone, 11,
          class: 1,
          level: 15,
          position: @pos,
          health: 1_000_000,
          report: false
        )

      stealth(ctx, @innate)
      hit(%{ctx | stalker: other}, 100)
      Process.sleep(300)
      assert stealthed?(ctx)
    end

    # Our choice (docs/design/designed-values.md, "Stealth"): only a unit's hit counts.
    test "a fall that costs health does not break Stealth", ctx do
      stealth(ctx, @innate)
      before = player(ctx.zone, ctx.stalker).health
      Instance.fall_landed(ctx.zone, ctx.stalker, 39.0)
      assert player(ctx.zone, ctx.stalker).health < before
      assert stealthed?(ctx)
    end

    test "damage does not break Tactical Retreat's own stealth", ctx do
      stealth(ctx, @tactical_retreat_stealth)
      hit(ctx, 100)
      assert stealthed?(ctx), "a hit broke the stealth that prevents it"
    end

    test "a tick of damage over time breaks Stealth, though it was on before", ctx do
      bleed(ctx, 3_000)
      stealth(ctx, @innate)
      assert aura?(ctx, &(&1.spell4_id == @bleed)), "stealthing took the damage over time off"
      await_tick(ctx)
      refute stealthed?(ctx), "a tick that took health left the Stalker stealthed"
    end

    test "a hit the shield takes whole does not break Stealth", ctx do
      stealth(ctx, @innate)
      {health, shield} = swing(ctx, shield: 1_000, shield_share: 1.0)
      assert shield > 0, "the swing took no shield, so it shows nothing"
      assert health == 0
      assert stealthed?(ctx), "a hit that took no health broke Stealth"
    end

    test "a hit that takes shield and health breaks Stealth", ctx do
      stealth(ctx, @innate)
      {health, shield} = swing(ctx, shield: 1_000, shield_share: 0.5)
      assert shield > 0 and health > 0

      refute stealthed?(ctx),
             "a hit that took health beside the shield left the Stalker stealthed"
    end

    test "a hit an absorb takes whole does not break Stealth", ctx do
      absorb(ctx)
      stealth(ctx, @innate)
      before = absorb_left(ctx)
      {health, _shield} = swing(ctx)
      assert absorb_left(ctx) < before, "the swing took no absorb, so it shows nothing"
      assert health == 0
      assert stealthed?(ctx), "a hit that took no health broke Stealth"
    end

    test "a hit that destroys the absorb and takes health breaks Stealth", ctx do
      absorb(ctx)
      stealth(ctx, @innate)

      :sys.replace_state(via(ctx.zone), fn state ->
        update_in(state.player_info[ctx.stalker][:absorbs], fn pools ->
          Map.new(pools, fn {id, pool} -> {id, %{pool | amount: 1}} end)
        end)
      end)

      {health, _shield} = swing(ctx)
      assert health > 0

      refute stealthed?(ctx),
             "a hit that took health beside the absorb left the Stalker stealthed"
    end
  end

  describe "with the Assassin AMP" do
    setup ctx do
      :sys.replace_state(via(ctx.zone), fn state ->
        put_in(state.player_info[ctx.stalker].spells[:amps], [@assassin])
      end)

      :ok
    end

    test "damage breaks Stealth inside its 3 s window", ctx do
      stealth(ctx, @innate)
      assert aura?(ctx, &(&1.effect_id == @assassin_window))
      hit(ctx, 100)
      eventually(fn -> not stealthed?(ctx) end, 2_000, "the AMP's window did not cancel Stealth")
    end

    test "damage does not break Stealth after its 3 s window", ctx do
      stealth(ctx, @innate)

      eventually(
        fn -> not aura?(ctx, &(&1.effect_id == @assassin_window)) end,
        5_000,
        "the AMP's window never ended"
      )

      hit(ctx, 100)
      Process.sleep(300)
      assert stealthed?(ctx), "a hit after the window broke Stealth in spite of the AMP"
    end

    test "a tick of damage over time after its 3 s window does not break Stealth", ctx do
      # The first tick comes well after the window's end.
      bleed(ctx, 7_000)
      stealth(ctx, @innate)
      await_tick(ctx)
      refute aura?(ctx, &(&1.effect_id == @assassin_window)), "the tick came inside the window"
      assert stealthed?(ctx), "a tick after the window broke Stealth in spite of the AMP"
    end
  end

  describe "a stealth that is not the Stalker's" do
    setup ctx do
      warrior =
        enter_player(ctx.zone, 12,
          class: 1,
          level: 15,
          position: @pos,
          health: 1_000_000,
          report: false
        )

      {:ok, stalker: warrior}
    end

    test "a hit ends a quest's stealth", ctx do
      stealth(ctx, @quest_stealth)
      hit(ctx, 100)
      refute stealthed?(ctx), "a hit left a player stealthed by a quest's spell"
      refute aura?(ctx, &(&1.spell4_id == @quest_stealth))
    end

    test "a hit ends a quest's cloak, and its speed with it", ctx do
      stealth(ctx, @quest_cloak)
      speed? = &(&1.spell4_id == @quest_cloak and match?(%{property: 100}, &1[:modifier]))
      assert aura?(ctx, speed?)
      hit(ctx, 100)
      refute stealthed?(ctx)
      refute aura?(ctx, speed?), "the cloak's speed outlived its stealth"
    end

    test "a hit ends a Settler station's stealth, and the station's next cast gives it again",
         ctx do
      stealth(ctx, @settler_stealth)
      hit(ctx, 100)
      refute stealthed?(ctx), "a hit left a player stealthed by a Settler station"
      stealth(ctx, @settler_stealth)
    end
  end

  defp stealth(ctx, spell4_id)
       when spell4_id in [@quest_stealth, @quest_cloak, @settler_stealth] do
    # Put on by a quest or a station, not pressed.
    Instance.cast_spell(ctx.zone, ctx.stalker, %{
      spell4_id: spell4_id,
      target_id: ctx.stalker,
      user_initiated: false
    })

    eventually(fn -> stealthed?(ctx) end, 5_000, "#{spell4_id} never stealthed the player")
  end

  defp stealth(ctx, spell4_id) do
    cast(ctx.zone, ctx.stalker, {:spell4, spell4_id})
    eventually(fn -> stealthed?(ctx) end, 5_000, "#{spell4_id} never stealthed the Stalker")
  end

  # The creature's settled hit, through the zone's own dispatch: health, procs and auras.
  defp hit(%{zone: zone, stalker: victim, creature: creature}, amount) do
    before = player(zone, victim).health

    :sys.replace_state(via(zone), fn state ->
      {:noreply, state} =
        Instance.handle_info(
          {:creature_spell_impact, creature, victim, [{:damage, victim, amount, @source}], nil},
          state
        )

      state
    end)

    assert player(zone, victim).health == before - amount
  end

  # The creature's damage over time on the Stalker, its first tick `tick_ms` from now.
  defp bleed(%{zone: zone, stalker: victim, creature: creature}, tick_ms) do
    {:ok, spell4} = Store.get(:spells, @bleed)
    [effect] = Store.get_spell4_effects(@bleed)
    caster = Unit.from_creature(creature(zone, creature))

    aura =
      AuraEffects.aura(effect, System.unique_integer([:positive]), spell4, caster, %{
        periodic: %{effect: effect, spell4: spell4, caster: caster, tick_ms: tick_ms}
      })

    :sys.replace_state(via(zone), fn state ->
      now = System.monotonic_time(:millisecond)
      {info, _, _} = PlayerAuras.apply(state.player_info[victim], victim, aura, now)
      put_in(state.player_info[victim], info)
    end)
  end

  # The zone's own tick: until it lands the Stalker is stealthed.
  defp await_tick(ctx) do
    full = player(ctx.zone, ctx.stalker).max_health

    assert player(ctx.zone, ctx.stalker).health == full,
           "a tick came before the Stalker stealthed"

    assert stealthed?(ctx)

    eventually(
      fn -> player(ctx.zone, ctx.stalker).health < full end,
      12_000,
      "the damage over time never took health"
    )
  end

  # The absorb another player puts on the Stalker.
  defp absorb(ctx) do
    slinger =
      enter_player(ctx.zone, 13,
        class: 7,
        level: 15,
        position: @pos,
        health: 1_000_000,
        report: false
      )

    Instance.cast_spell(ctx.zone, slinger, %{
      spell4_id: @runes_absorb,
      target_id: ctx.stalker,
      user_initiated: false
    })

    eventually(fn -> absorb_left(ctx) > 0 end, 5_000, "no absorb on the Stalker")
  end

  defp absorb_left(ctx),
    do: PlayerResources.absorb_left(info(ctx), System.monotonic_time(:millisecond))

  # One Ice Yeti Swing through the zone's impact path, which splits it between the absorb, the shield
  # and the health. `:shield` gives the Stalker a full shield that takes `:shield_share` of a hit
  # (properties 41 and 175; a test character wears none). Returns the health and shield it took.
  defp swing(%{zone: zone, stalker: victim, creature: creature}, opts \\ []) do
    shield = Keyword.get(opts, :shield, 0)
    share = Keyword.get(opts, :shield_share, 0.0)
    caster = Unit.from_creature(creature(zone, creature))
    effect = Enum.find(Store.get_spell4_effects(@source.spell4_id), &(&1.id == @swing_damage))
    before = player(zone, victim).health

    roll_against = %{
      guid: victim,
      type: :player,
      level: 15,
      alive?: true,
      health: before,
      properties: %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0, 61 => 0.0}
    }

    # No deflect, crit or multi-hit.
    random = fn
      95, 103 -> 100
      _min, max -> max
    end

    {:hit, roll} =
      DamageCalculator.calculate(caster, roll_against, effect,
        random: random,
        defer_hit: true,
        defer_shield: true
      )

    impact = %{
      roll: roll,
      caster: caster,
      effect: effect,
      spell4: %{id: @source.spell4_id},
      source: @source,
      announce_cast_id: nil
    }

    :sys.replace_state(via(zone), fn state ->
      state =
        update_in(state.player_info[victim], fn info ->
          properties =
            Map.merge(Map.get(info, :properties) || %{}, %{41 => shield / 1, 175 => share})

          info |> Map.put(:properties, properties) |> Map.put(:shield, shield)
        end)

      {:noreply, state} =
        Instance.handle_info(
          {:creature_spell_impact, creature, victim, [{:resolve_hit, victim, impact}], nil},
          state
        )

      # The shield as the hit left it, before it regenerates.
      put_in(state.player_info[victim][:shield_after_swing], state.player_info[victim][:shield])
    end)

    left = zone_state(zone).player_info[victim][:shield_after_swing] || 0
    {before - player(zone, victim).health, shield - left}
  end

  defp stealthed?(ctx), do: PlayerAuras.stealthed?(info(ctx))

  defp aura?(ctx, match?),
    do: ctx |> info() |> Map.get(:auras, %{}) |> Map.values() |> Enum.any?(match?)

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.stalker]

  defp via({world, instance}), do: Instance.via_tuple(world, instance)
end
