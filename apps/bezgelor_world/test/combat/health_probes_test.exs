defmodule BezgelorWorld.Combat.HealthProbesTest do
  @moduledoc """
  The Medic AMP Health Probes (EldanAugmentation 710, Spell4 58976) in a real zone instance. Its tooltip
  (text 534071): "Taking a Critical Hit grants a 20% chance to create a Health Probe lasting 15s. [...] The
  first injured ally that walks into the Health Probe receives [...] health."

  Proc row 141586 casts 60890, whose one row (147738, a Proxy aimed at the caster) casts 60886, whose
  SummonTrap row (147724) is aimed at the primary target: the Medic, so the probe lies at their feet. The
  probe's own rules, cast by hand, are in `BezgelorWorld.Spell.AllyTrapTest`.

  The hits are a creature's swing put through the zone's real impact path, as in `AmpTookCritProcsTest`.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.AmpWire
  alias BezgelorWorld.Spell.{DamageCalculator, Unit}
  alias BezgelorWorld.Zone.{Instance, Traps}

  @moduletag :capture_log
  @moduletag timeout: 120_000

  @medic 4
  @health_probes 710
  @probe_spell 60_886
  @probe_heal 60_891

  @pos {1000.0, 10.0, 1000.0}
  # Out of the probe's reach (2 m), and in it.
  @away {1010.0, 10.0, 1000.0}
  @beside {1001.0, 10.0, 1000.0}

  @yeti_swing 3_941
  @yeti_damage_effect 42_521

  # More than regeneration restores while a test waits, less than the probe's heal.
  @injured 1_000
  @heal_floor 800

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  test "a critical hit taken puts one probe at the Medic; the first injured ally to walk in is healed, once",
       ctx do
    %{zone: zone} = ctx
    medic = medic(ctx, @health_probes)
    ally = enter_player(zone, 4602, class: 1, level: 50, position: @away)

    land_hit(ctx, medic, critical?: true, heal_up?: true)

    probe =
      eventually(
        fn -> List.first(probes(zone)) end,
        3_000,
        "the critical hit left no Health Probe"
      )

    assert %{owner: ^medic, position: @pos, spell4_id: @probe_heal, duration_ms: 15_000} = probe
    assert probe.source_spell4_id == @probe_spell

    # Neither the healthy Medic standing on it nor a healthy ally uses it up.
    move(zone, ally, @beside)
    Process.sleep(700)
    assert [%{guid: guid}] = probes(zone)
    assert guid == probe.guid

    set_player_health(zone, ally, @injured)
    eventually(fn -> probes(zone) == [] end, 2_000, "the injured ally did not use the probe")
    eventually(fn -> healed?(zone, ally) end, 2_000, "the probe did not heal the ally")

    # It is gone: a second injury on the same spot is not healed.
    set_player_health(zone, ally, @injured)
    Process.sleep(1_000)
    refute healed?(zone, ally)
  end

  test "a Medic still injured by the hit uses the probe at once", ctx do
    medic = medic(ctx, @health_probes)
    flush_sent()
    land_hit(ctx, medic, critical?: true, heal_up?: false)

    started =
      for {:server_spell_start, data} <- collect(1_500, 4601),
          spell = AmpWire.start_spell(data),
          spell in [@probe_spell, @probe_heal],
          do: spell

    assert started == [@probe_spell, @probe_heal]
    assert probes(ctx.zone) == []
  end

  test "no more than three probes are active at once", ctx do
    medic = medic(ctx, @health_probes)

    # The proc's own cooldown is 1 s (row 141586, dataBits04).
    for _ <- 1..5 do
      land_hit(ctx, medic, critical?: true, heal_up?: true)
      Process.sleep(1_100)
    end

    assert length(probes(ctx.zone)) == 3
  end

  test "a plain hit leaves no probe, though the chance is certain", ctx do
    medic = medic(ctx, @health_probes)
    land_hit(ctx, medic, critical?: false, heal_up?: true)
    Process.sleep(700)
    assert probes(ctx.zone) == []
  end

  test "without the AMP a critical hit leaves no probe", ctx do
    medic = medic(ctx, nil)
    land_hit(ctx, medic, critical?: true, heal_up?: true)
    Process.sleep(700)
    assert probes(ctx.zone) == []
  end

  defp medic(ctx, amp) do
    medic =
      enter_player(ctx.zone, 4601, class: @medic, level: 50, position: @pos, health: 1_000_000)

    if amp do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      send(via(ctx.zone), {:spec_auras, medic, [], [augment]})

      id =
        eventually(
          fn -> proc_aura(zone_state(ctx.zone), medic, augment) end,
          5_000,
          "the AMP is not on the Medic"
        )

      # The AMP's 20% made certain.
      :sys.replace_state(
        via(ctx.zone),
        &put_in(&1, [:player_info, medic, :auras, id, :proc, :chance], 1.0)
      )
    end

    medic
  end

  defp proc_aura(state, guid, spell4_id) do
    auras = Map.get(state.player_info[guid], :auras) || %{}

    Enum.find_value(auras, fn {id, aura} ->
      if aura.spell4_id == spell4_id and is_map(aura[:proc]), do: id
    end)
  end

  # One Ice Yeti Swing on the Medic. `heal_up?` puts the Medic back at full health at once, so that the
  # Medic, an injured ally too, does not use the probe up.
  defp land_hit(ctx, medic, opts) do
    foe = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0), level: 50)
    :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :auto_attack, false))
    caster = Unit.from_creature(creature(ctx.zone, foe))
    effect = Enum.find(Store.get_spell4_effects(@yeti_swing), &(&1.id == @yeti_damage_effect))

    victim = %{
      guid: medic,
      type: :player,
      level: 50,
      alive?: true,
      health: player(ctx.zone, medic).health,
      properties: %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0, 61 => 0.0, 195 => 0.3}
    }

    random = fn
      95, 103 -> 100
      _min, max -> max
    end

    {:hit, roll} =
      DamageCalculator.calculate(caster, victim, effect,
        random: random,
        defer_hit: true,
        defer_shield: true
      )

    roll = if opts[:critical?], do: %{roll | combat_result: 1}, else: roll

    hit = %{
      roll: roll,
      caster: caster,
      effect: effect,
      spell4: %{id: @yeti_swing},
      source: %{spell4_id: @yeti_swing, root_spell4_id: 0},
      announce_cast_id: nil
    }

    :sys.replace_state(via(ctx.zone), fn state ->
      {:noreply, state} =
        Instance.handle_info(
          {:creature_spell_impact, foe, medic, [{:resolve_hit, medic, hit}], nil},
          state
        )

      assert state.entities[medic].health < 1_000_000, "the hit did not land"
      if opts[:heal_up?], do: put_in(state.entities[medic].health, 1_000_000), else: state
    end)
  end

  defp probes(zone), do: zone |> zone_state() |> Traps.traps() |> Map.values()
  defp healed?(zone, guid), do: player(zone, guid).health > @injured + @heal_floor
  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))
end
