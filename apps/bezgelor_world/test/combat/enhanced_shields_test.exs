defmodule BezgelorWorld.Combat.EnhancedShieldsTest do
  @moduledoc """
  The Spellslinger AMP Enhanced Shields (263, augment 57044; issue 2911): "When an absorb that you applied
  is removed, grant a Defense to that ally" (text 532584; Spell4 57656, effect 137921). The absorb of
  Runes of Protection (78708) ends in a real zone instance in each way it can: a hit spends it, its time
  runs out, or it is taken off. The unit that held it gets the Defense, from the Spellslinger.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.{DamageCalculator, DesignedLinks, Prerequisite, Unit}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @engineer 2
  @spellslinger 7

  @amp 263
  @augment 57_044
  # Flame Armor, another AMP that acts on the Spellslinger's absorbs.
  @other_augment 57_135
  @runes_absorb 78_708
  # The Spell Surged cast's absorb, another Spell4Base of the same stack group (1838, cap 1).
  @surged_absorb 78_721
  # "Spellslinger - OnAbsorbEnd - Proxy", which no client row casts.
  @proxy 57_655
  @defense 57_656
  @shield_mitigation 175

  # A direct hit (`AmpAbsorbProcsTest`).
  @yeti_swing 3_941
  @yeti_damage_effect 42_521

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp slinger(ctx, id, amp?) do
    player = enter_player(ctx.zone, id, class: @spellslinger, level: 50, position: @pos)

    # Without Enhanced Shields it holds another passive, as every Spellslinger does.
    passive = if amp?, do: @augment, else: @other_augment
    send(via(ctx.zone), {:spec_auras, player, [], [passive]})

    eventually(
      fn -> has?(ctx, player, passive) end,
      5_000,
      "the AMP's spell #{passive} never landed"
    )

    player
  end

  defp ally(ctx, id), do: enter_player(ctx.zone, id, class: @engineer, level: 50, position: @pos)

  defp info(ctx, player), do: zone_state(ctx.zone).player_info[player]
  defp auras(ctx, player), do: Map.values(Map.get(info(ctx, player), :auras) || %{})
  defp of(ctx, player, spell4), do: Enum.filter(auras(ctx, player), &(&1.spell4_id == spell4))
  defp has?(ctx, player, spell4), do: of(ctx, player, spell4) != []

  defp absorb_left(ctx, player),
    do: PlayerResources.absorb_left(info(ctx, player), System.monotonic_time(:millisecond))

  defp give_absorb(ctx, caster, target, spell4 \\ @runes_absorb) do
    before = Enum.map(of(ctx, target, spell4), & &1.effect_unique_id)

    Instance.cast_spell(ctx.zone, caster, %{
      spell4_id: spell4,
      target_id: target,
      user_initiated: false
    })

    eventually(
      fn ->
        Enum.any?(of(ctx, target, spell4), &(&1.effect_unique_id not in before)) and
          absorb_left(ctx, target) > 0
      end,
      3_000,
      "no absorb on #{target}"
    )
  end

  defp set_absorb(ctx, player, amount) do
    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(state.player_info[player][:absorbs], fn pools ->
        Map.new(pools, fn {id, pool} -> {id, %{pool | amount: amount}} end)
      end)
    end)
  end

  # The absorb's time is up; the zone's own sweep takes it off.
  defp run_out(ctx, player) do
    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(state.player_info[player].auras, fn auras ->
        Map.new(auras, fn
          {id, %{spell4_id: @runes_absorb} = aura} ->
            {id, %{aura | expires_at: System.monotonic_time(:millisecond)}}

          other ->
            other
        end)
      end)
    end)
  end

  defp take_off(ctx, player) do
    :sys.replace_state(
      via(ctx.zone),
      &Instance.script_effects(&1, {:remove_aura, player, @runes_absorb})
    )
  end

  defp attacker(ctx) do
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 2.0), level: 50)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  # One Ice Yeti Swing through the zone's impact path.
  defp land_hit(ctx, attacker, defender) do
    caster = Unit.from_creature(creature(ctx.zone, attacker))
    effect = Enum.find(Store.get_spell4_effects(@yeti_swing), &(&1.id == @yeti_damage_effect))

    victim = %{
      guid: defender,
      type: :player,
      level: 50,
      alive?: true,
      health: player(ctx.zone, defender).health,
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

    hit = %{
      roll: roll,
      caster: caster,
      effect: effect,
      spell4: %{id: @yeti_swing},
      source: %{spell4_id: @yeti_swing, root_spell4_id: 0},
      announce_cast_id: nil
    }

    :sys.replace_state(via(ctx.zone), fn state ->
      {:noreply, after_hit} =
        Instance.handle_info(
          {:creature_spell_impact, attacker, defender, [{:resolve_hit, defender, hit}], nil},
          state
        )

      after_hit
    end)
  end

  defp assert_defense(ctx, holder, from, ending) do
    eventually(
      fn -> has?(ctx, holder, @defense) end,
      2_000,
      "no Defense (#{@defense}) after the absorb #{ending}"
    )

    assert [%{caster_guid: ^from, duration: 5_000}] = of(ctx, holder, @defense)
    assert PlayerResources.effective_properties(info(ctx, holder))[@shield_mitigation] == 1.0
  end

  # Longer than the zone's 250 ms sweep and a cast's trip through its mailbox.
  defp refute_defense(ctx, players, why) do
    Process.sleep(700)

    for player <- players,
        do: refute(has?(ctx, player, @defense), "a Defense (#{@defense}) #{why}")
  end

  # Casts of the Defense shown to player `id` within `ms`.
  defp defense_casts(ms, id) do
    Enum.count(collect(ms, id), fn
      {:server_spell_start, data} -> SpellPacketDecode.start(data).spell4_id == @defense
      _ -> false
    end)
  end

  test "the client's own link: the OnAbsorbEnd proxy casts the Defense while its caster has the AMP" do
    assert {:ok, %{spell4IdAugment: @augment}} = Amps.get(@amp)
    row = Enum.find(Store.get_spell4_effects(@proxy), &(&1.dataBits00 == @defense))
    assert row.effectType == 26 and row.targetFlags == 2
    assert Prerequisite.met?(row.prerequisiteIdCasterApply, %{auras: [@augment]})
    refute Prerequisite.met?(row.prerequisiteIdCasterApply, %{auras: []})

    assert DesignedLinks.on_absorb_end([1, @augment]) == [@defense]
    assert DesignedLinks.on_absorb_end([1, @defense]) == []
  end

  test "spent by hits: the ally gets the Defense when the absorb is gone, not while it holds",
       ctx do
    slinger = slinger(ctx, 1_101, true)
    ally = ally(ctx, 1_102)
    give_absorb(ctx, slinger, ally)
    foe = attacker(ctx)

    land_hit(ctx, foe, ally)
    assert absorb_left(ctx, ally) > 0
    refute_defense(ctx, [ally, slinger], "came while the absorb held")

    set_absorb(ctx, ally, 1)
    land_hit(ctx, foe, ally)
    assert absorb_left(ctx, ally) == 0
    assert_defense(ctx, ally, slinger, "was spent")
    refute has?(ctx, slinger, @defense), "the Defense went to the caster, not the ally"
  end

  test "run out: the ally gets the Defense", ctx do
    slinger = slinger(ctx, 1_111, true)
    ally = ally(ctx, 1_112)
    give_absorb(ctx, slinger, ally)
    run_out(ctx, ally)
    assert_defense(ctx, ally, slinger, "ran out")
    refute has?(ctx, slinger, @defense)
  end

  test "taken off: the ally gets the Defense", ctx do
    slinger = slinger(ctx, 1_121, true)
    ally = ally(ctx, 1_122)
    give_absorb(ctx, slinger, ally)
    take_off(ctx, ally)
    refute has?(ctx, ally, @runes_absorb)
    assert_defense(ctx, ally, slinger, "was taken off")
    refute has?(ctx, slinger, @defense)
  end

  test "the Spellslinger's own absorb gives it the Defense too", ctx do
    slinger = slinger(ctx, 1_131, true)
    give_absorb(ctx, slinger, slinger)
    set_absorb(ctx, slinger, 1)
    land_hit(ctx, attacker(ctx), slinger)
    assert_defense(ctx, slinger, slinger, "was spent")
  end

  test "a recast renews the absorb: no Defense until the new one ends", ctx do
    slinger = slinger(ctx, 1_141, true)
    ally = ally(ctx, 1_142)
    give_absorb(ctx, slinger, ally)
    give_absorb(ctx, slinger, ally)
    assert length(of(ctx, ally, @runes_absorb)) == 1
    refute_defense(ctx, [ally, slinger], "came with a recast")

    # The Spell Surged absorb takes the normal one's place, and the normal one takes it back.
    give_absorb(ctx, slinger, ally, @surged_absorb)
    refute has?(ctx, ally, @runes_absorb)
    give_absorb(ctx, slinger, ally)
    refute has?(ctx, ally, @surged_absorb)
    refute_defense(ctx, [ally, slinger], "came with a Spell Surged recast")

    take_off(ctx, ally)
    assert_defense(ctx, ally, slinger, "was taken off")
  end

  test "without the AMP no ending gives a Defense", ctx do
    slinger = slinger(ctx, 1_151, false)
    ally = ally(ctx, 1_152)

    for finish <- [&run_out/2, &take_off/2] do
      give_absorb(ctx, slinger, ally)
      finish.(ctx, ally)
      eventually(fn -> not has?(ctx, ally, @runes_absorb) end)
    end

    give_absorb(ctx, slinger, ally)
    set_absorb(ctx, ally, 1)
    land_hit(ctx, attacker(ctx), ally)
    assert absorb_left(ctx, ally) == 0
    refute_defense(ctx, [ally, slinger], "came without the AMP")
  end

  test "another Spellslinger's absorb on the AMP's holder gives nothing", ctx do
    holder = slinger(ctx, 1_161, true)
    other = slinger(ctx, 1_162, false)
    give_absorb(ctx, other, holder)
    take_off(ctx, holder)
    refute has?(ctx, holder, @runes_absorb)
    refute_defense(ctx, [holder, other], "came for an absorb the holder did not apply")
  end

  test "death takes the absorb off: no Defense is cast at the dead ally", ctx do
    slinger = slinger(ctx, 1_171, true)
    ally = ally(ctx, 1_172)
    give_absorb(ctx, slinger, ally)
    flush_sent()

    health = player(ctx.zone, ally).health

    :sys.replace_state(
      via(ctx.zone),
      &Instance.script_effects(&1, {:damage, ally, health, nil, :unpreventable})
    )

    assert player(ctx.zone, ally).health == 0
    refute has?(ctx, ally, @runes_absorb)

    assert defense_casts(700, 1_171) == 0, "the Defense was cast at a dead ally"
    refute has?(ctx, ally, @defense)

    # The same count sees the cast at a living ally.
    living = ally(ctx, 1_173)
    give_absorb(ctx, slinger, living)
    take_off(ctx, living)
    assert defense_casts(700, 1_171) == 1
  end

  test "the hit that spends the absorb and kills leaves no Defense on the dead ally", ctx do
    slinger = slinger(ctx, 1_181, true)
    ally = ally(ctx, 1_182)
    give_absorb(ctx, slinger, ally)
    set_absorb(ctx, ally, 1)
    set_player_health(ctx.zone, ally, 1)
    land_hit(ctx, attacker(ctx), ally)
    assert player(ctx.zone, ally).health == 0
    refute_defense(ctx, [ally, slinger], "came for a dead ally")
  end
end
