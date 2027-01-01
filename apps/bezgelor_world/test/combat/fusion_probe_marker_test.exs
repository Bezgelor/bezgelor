defmodule BezgelorWorld.Combat.FusionProbeMarkerTest do
  @moduledoc """
  The Medic's Fusion Probe at Tier 8 (GitHub #2911), in a real zone instance: Crisis Wave and Flash "have a
  `$(eff=231975.data03pct)` chance to critically heal while you have an active" Fusion Probe (text 769874).

  231975 and its twin 231980 are rows of "Fusion Probe - Active Probe Fluff" (Spell4 88570), the marker the
  ability's own rows ask for: its launch wants a Medic without it (prerequisite 44533), its detonation one with it
  (44532). No client row casts the marker, nor "Remove Fluff" (88590), which takes it off
  (`Spell.DesignedLinks`). Prerequisite 44547 holds the two rows to a Medic with the ability on the bar (221) at
  the rank of 88578, its last tier (233). A Spell4's tier index is one more than the displayed tier.

  The Medic's own critical hit chance is 0, so every critical heal here is the marker's.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorDb.ActionSets
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.{BossWire, DefensiveEffectsCase}
  alias BezgelorWorld.Spell.{DesignedLinks, ForcedAction, Prerequisite, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag :capture_log
  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  # Spell4Base ids.
  @fusion_probe 63_410
  @launch 63_021
  @detector 63_411
  @detonation 63_022
  @crisis_wave 25_579
  @flash 26_120
  @triage 16_336
  # Spell4 ids.
  @marker 88_570
  @remove_marker 88_590
  @tier_eight 9

  @rank_gate 44_547
  @crisis_wave_row 231_975
  @flash_row 231_980

  @heal 10
  @critical 1
  @hit 2

  describe "in a zone" do
    setup do
      packet_log()
      {zone, _world_id} = start_zone()
      {:ok, zone: zone}
    end

    test "Crisis Wave and Flash crit while a Tier 8 probe is active, Triage does not", ctx do
      ctx = medic(ctx, @tier_eight)

      for base <- [@crisis_wave, @flash, @triage],
          do: assert(heal(ctx, base) == [@hit], "#{base} with no probe")

      launch(ctx)
      assert heal(ctx, @crisis_wave) == [@critical]
      assert heal(ctx, @triage) == [@hit]
    end

    test "no cast uses the marker up", ctx do
      ctx = medic(ctx, @tier_eight)
      launch(ctx)
      # Two heals fit into the 4 s before the probe detonates and takes the marker with it.
      assert heal(ctx, @flash) == [@critical]
      assert heal(ctx, @flash) == [@critical]
    end

    test "nothing crits once the marker has run out", ctx do
      ctx = medic(ctx, @tier_eight)
      launch(ctx)
      assert heal(ctx, @flash) == [@critical]

      DefensiveEffectsCase.expire_spell_auras(ctx.zone, ctx.medic, @marker)
      assert heal(ctx, @flash) == [@hit]
    end

    test "a detonation takes the marker off, and nothing crits after it", ctx do
      ctx = medic(ctx, @tier_eight)
      launch(ctx)

      {:ok, %{id: detonation}} = Store.get_spell4_for_tier(@detonation, @tier_eight)
      server_cast(ctx, detonation)

      eventually(
        fn -> not marked?(ctx) end,
        2_000,
        "the detonation #{detonation} left the marker on"
      )

      assert heal(ctx, @flash) == [@hit]
    end

    test "a second press launches no other probe under the marker, and one once it has run out",
         ctx do
      ctx = medic(ctx, @tier_eight)
      launch(ctx)

      # The ability's own rows: the detector while the marker is on, the launch while it is not.
      under = press(ctx)
      assert rank(@detector, ctx.tier).id in under
      refute rank(@launch, ctx.tier).id in under

      DefensiveEffectsCase.expire_spell_auras(ctx.zone, ctx.medic, @marker)
      after_it = press(ctx)
      assert rank(@launch, ctx.tier).id in after_it
      refute rank(@detector, ctx.tier).id in after_it
    end

    test "a probe of a lower tier has the marker and no critical heal", ctx do
      ctx = medic(ctx, @tier_eight - 1)
      launch(ctx)

      assert heal(ctx, @crisis_wave) == [@hit]
      assert heal(ctx, @flash) == [@hit]
    end
  end

  test "the rows name the spell groups of Crisis Wave and Flash, every rank, and no other heal" do
    assert ForcedAction.rule(row(@crisis_wave_row)) == {:group_crit, 780}
    assert ForcedAction.rule(row(@flash_row)) == {:group_crit, 781}

    for tier <- 1..9 do
      assert ForcedAction.group_crit?([780], rank(@crisis_wave, tier).id)
      assert ForcedAction.group_crit?([781], rank(@flash, tier).id)
      refute ForcedAction.group_crit?([781], rank(@crisis_wave, tier).id)
      refute ForcedAction.group_crit?([780], rank(@flash, tier).id)
      refute ForcedAction.group_crit?([780, 781], rank(@triage, tier).id)
    end

    # Another row of the same shape, a chance below 100% and a deflect are not read.
    row = row(@flash_row)
    refute ForcedAction.rule(%{row | id: 228_321})
    refute ForcedAction.rule(%{row | dataBits03: 1_056_964_608})
    refute ForcedAction.rule(Map.put(row, :dataBits02, 1))
  end

  test "the rows want the ability on the bar and at its last tier" do
    assert row(@crisis_wave_row).prerequisiteIdCasterApply == @rank_gate
    assert row(@flash_row).prerequisiteIdCasterApply == @rank_gate

    unit = fn bar, tier -> %{action_set: bar, ability_tiers: %{@fusion_probe => tier}} end

    assert Prerequisite.met?(@rank_gate, unit.([@flash, @fusion_probe], @tier_eight))
    refute Prerequisite.met?(@rank_gate, unit.([@flash, @fusion_probe], @tier_eight - 1))
    refute Prerequisite.met?(@rank_gate, unit.([@flash], @tier_eight))
  end

  test "each rank's launch casts the marker, its detonation the removal, its button neither" do
    for tier <- 1..9 do
      assert DesignedLinks.on_finish(rank(@launch, tier)) == [@marker],
             "launch, tier index #{tier}"

      assert DesignedLinks.on_finish(rank(@detonation, tier)) == [@remove_marker],
             "detonation, tier index #{tier}"

      assert DesignedLinks.reachable(rank(@fusion_probe, tier)) == []
    end
  end

  # -- helpers ----------------------------------------------------------------------------------

  # A Medic with Fusion Probe on the bar at tier index `tier`, and no critical or Multi-Hit chance.
  defp medic(ctx, tier) do
    id = 5_000_000 + System.unique_integer([:positive])
    set = %{ActionSets.empty_set() | slots: %{1 => @flash, 2 => @crisis_wave, 3 => @triage}}
    :ok = Persistence.save(id, %{ActionSets.new_state() | sets: %{0 => set}})
    on_exit(fn -> Persistence.reset(id) end)

    guid = enter_player(ctx.zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)
    ctx = Map.merge(ctx, %{id: id, medic: guid})
    eventually(fn -> info(ctx)[:spec] end)

    # No player can learn the ability yet, so a loaded set drops it: it goes on the bar here.
    update_info(ctx, fn info ->
      sets =
        Map.update!(info.spec.sets, info.spec.active, fn set ->
          %{
            set
            | slots: Map.put(set.slots, 0, @fusion_probe),
              tiers: Map.put(set.tiers, @fusion_probe, tier)
          }
        end)

      info
      |> put_in([:spec], %{info.spec | sets: sets})
      |> update_in([:spells, :action_set], &[@fusion_probe | &1])
      |> update_in([:properties], &Map.merge(&1, %{34 => 0.0, 102 => 0.0, 154 => 0.0}))
    end)

    Map.put(ctx, :tier, tier)
  end

  # The Medic presses Fusion Probe. The marker is then kept on past its few seconds, for a slow machine.
  defp launch(ctx) do
    ready(ctx)
    cast(ctx.zone, ctx.medic, {:spell4, rank(@fusion_probe, ctx.tier).id}, ctx.medic)

    eventually(
      fn -> marked?(ctx) end,
      3_000,
      "the probe's launch put no marker #{@marker} on the Medic"
    )

    until = System.monotonic_time(:millisecond) + 60_000

    update_info(ctx, fn info ->
      update_in(info.auras, fn auras ->
        Map.new(auras, fn {id, aura} ->
          {id, if(aura.spell4_id == @marker, do: %{aura | expires_at: until}, else: aura)}
        end)
      end)
    end)
  end

  # One cast of the first rank of `base` on the hurt Medic: the results of its own heal rows. The
  # probe's ticks heal at the same time, so the rows are told by their Spell4Effects ids.
  defp heal(ctx, base) do
    spell4 = rank(base, 1)
    rows = for %{effectType: @heal, id: id} <- Store.get_spell4_effects(spell4.id), do: id
    assert rows != []

    :ok = Instance.update_entity(ctx.zone, ctx.medic, &%{&1 | health: 1_000})
    ready(ctx)
    flush_sent()
    server_cast(ctx, spell4.id)

    results =
      for {opcode, data} <- collect(1_800, ctx.id),
          {effect_id, result} <- results(opcode, data, ctx.medic),
          effect_id in rows,
          do: result

    assert results != [], "Spell4 #{spell4.id} healed nobody"
    results
  end

  # No ability on cooldown, and the Actuators and Focus for the next cast (Flash has a cooldown, and
  # Actuators do not come back in combat).
  defp ready(ctx) do
    update_info(ctx, &put_in(&1.caster.cooldowns, %{}))

    for {vital, amount} <- [{Vital.resource1(), 4}, {Vital.focus(), 1_000}],
        do: Instance.change_vital(ctx.zone, ctx.medic, vital, amount)
  end

  defp results(:server_spell_go, data, unit) do
    for %{unit_id: ^unit, effects: effects} <- SpellPacketDecode.go(data).targets,
        %{spell4_effect_id: id, damage: %{combat_result: result}} <- effects,
        do: {id, result}
  end

  defp results(:server_spell_effect_result_announce, data, unit) do
    case SpellPacketDecode.effect_result_announce(data) do
      %{target_id: ^unit, spell4_effect_id: id, results: results} ->
        Enum.map(results, &{id, &1.combat_result})

      _ ->
        []
    end
  end

  defp results(_opcode, _data, _unit), do: []

  defp server_cast(ctx, spell4_id) do
    Instance.cast_spell(ctx.zone, ctx.medic, %{
      spell4_id: spell4_id,
      target_id: ctx.medic,
      user_initiated: false
    })
  end

  defp marked?(ctx),
    do: Enum.any?(Map.values(info(ctx)[:auras] || %{}), &(&1.spell4_id == @marker))

  # The Medic presses Fusion Probe: the Spell4 ids they started.
  defp press(ctx) do
    ready(ctx)
    flush_sent()
    cast(ctx.zone, ctx.medic, {:spell4, rank(@fusion_probe, ctx.tier).id}, ctx.medic)
    1_800 |> collect(ctx.id) |> BossWire.cast_ids(ctx.medic)
  end

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.medic]

  defp update_info(%{zone: {world_id, instance}, medic: medic}, fun) do
    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[medic], fun)
    end)
  end

  defp row(id) do
    {:ok, row} = Store.get(:spell4_effects, id)
    row
  end

  defp rank(base, tier) do
    {:ok, spell4} = Store.get_spell4_for_tier(base, tier)
    spell4
  end
end
