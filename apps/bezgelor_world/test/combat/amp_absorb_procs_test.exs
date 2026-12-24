defmodule BezgelorWorld.Combat.AmpAbsorbProcsTest do
  @moduledoc """
  AMPs that act on the Spellslinger's absorbs and on an absorb taking hits (Proc triggers 23, 130 and
  131, `Spell.Procs` `@buff_amps`, `@absorb_procs`, `@absorb_broken_amps`), in a real zone instance:

    * Flame Armor and Frost Armor: when the Spellslinger's absorb (Runes of Protection, 78708, group 592)
      lands on a player, the armor's proc aura goes on that player (trigger 23); a direct hit on the
      absorb then casts the armor's spell at the attacker (triggers 130 and 131);
    * Defense Protocol (Engineer): when the Engineer's absorb is destroyed, a Defense (trigger 131).

  The hits are a creature's swing (Ice Yeti Swing 3941, a direct hit: group 333) put through the zone's
  real impact path, as `GlanceProcsTest` does.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.{AuraEffects, DamageCalculator, Procs, Unit}
  alias BezgelorWorld.Zone.{Instance, PlayerAuras, PlayerResources}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @engineer 2
  @spellslinger 7

  # Runes of Protection's absorb (Spell4 78708, group 592; the cast 39092 proxies it).
  @runes_absorb 78_708
  # Flame Armor (AMP 313): augment 57135; its proc aura 78867 deals Flame Armor - Damage (57136) to the
  # attacker.
  @flame_armor 313
  @flame_proc 78_867
  # Frost Armor (AMP 315): augment 57085; its proc aura 79151 snares the attacker (57087).
  @frost_armor 315
  @frost_proc 79_151
  @frost_snare 57_087
  # Defense Protocol (Engineer AMP 516): augment 57431, row 137158 casts the Defense 57432 when the
  # holder's absorb is destroyed.
  @defense_protocol 516
  @defense 57_432

  @yeti_swing 3_941
  @yeti_damage_effect 42_521
  # Additional Nature Over Time: a primary-target damage tick without a direct hit.
  @npc_dot 25_206

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp holder(ctx, id, amp, class) do
    player = enter_player(ctx.zone, id, class: class, level: 50, position: @pos)

    if amp do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      send(via(ctx.zone), {:spec_auras, player, [], [augment]})

      eventually(
        fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == augment and is_map(&1[:proc]))) end,
        5_000,
        "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
      )
    end

    player
  end

  defp info(ctx, player), do: zone_state(ctx.zone).player_info[player]
  defp auras(ctx, player), do: Map.get(info(ctx, player), :auras) || %{}
  defp has?(ctx, player, spell4), do: Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))
  defp ids(ctx, player), do: auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()
  defp absorb_left(ctx, player), do: PlayerResources.absorb_left(info(ctx, player), System.monotonic_time(:millisecond))

  defp creature_has?(ctx, guid, spell4),
    do: Enum.any?(Map.values(Map.get(creature(ctx.zone, guid), :auras) || %{}), &(&1.spell4_id == spell4))

  # `caster` puts Runes of Protection's absorb on `target`.
  defp give_absorb(ctx, caster, target) do
    Instance.cast_spell(ctx.zone, caster, %{spell4_id: @runes_absorb, target_id: target, user_initiated: false})

    eventually(
      fn -> absorb_left(ctx, target) > 0 end,
      3_000,
      "no absorb on #{target}; its auras: #{inspect(ids(ctx, target))}"
    )
  end

  defp attacker(ctx) do
    {world_id, _instance} = ctx.zone
    guid = spawn_creature(world_id, ahead(@pos, 0.0, 2.0), level: 50)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  # One Ice Yeti Swing from `attacker` on `defender` through the zone's impact path.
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
      DamageCalculator.calculate(caster, victim, effect, random: random, defer_hit: true, defer_shield: true)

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
        Instance.handle_info({:creature_spell_impact, attacker, defender, [{:resolve_hit, defender, hit}], nil}, state)

      after_hit
    end)
  end

  test "the armors listen for a buff landing and for their absorb being hit; the item special does not" do
    for {amp, row} <- [{@flame_armor, 136_262}, {@frost_armor, 207_954}] do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      aura = %{spell4_id: augment, effect_id: row, proc: %{trigger: 23}}
      assert Procs.listens?(aura)
      assert Procs.watches?(%{1 => aura}, :buffed)
    end

    for {spell4, row} <- [{@flame_proc, 206_560}, {@flame_proc, 221_369}, {@frost_proc, 207_959}] do
      assert Procs.listens?(%{
               spell4_id: spell4,
               effect_id: row,
               proc: %{trigger: if(row == 221_369, do: 131, else: 130)}
             })
    end

    assert Procs.listens?(%{spell4_id: 57_431, effect_id: 137_158, proc: %{trigger: 131}})
    refute Procs.listens?(%{spell4_id: 8_986, effect_id: 16_280, proc: %{trigger: 23}})
    assert 592 in Store.get_spell4_groups(@runes_absorb)
    assert 333 in Store.get_spell4_groups(@yeti_swing)
  end

  test "Flame Armor: the absorb on an ally brings the proc aura, and a hit on it burns the attacker", ctx do
    slinger = holder(ctx, 991, @flame_armor, @spellslinger)
    ally = holder(ctx, 992, nil, @engineer)

    give_absorb(ctx, slinger, ally)

    eventually(
      fn -> has?(ctx, ally, @flame_proc) end,
      3_000,
      "no Flame Armor proc aura (#{@flame_proc}) on the ally under the absorb; its auras: #{inspect(ids(ctx, ally))}"
    )

    foe = attacker(ctx)
    before = creature(ctx.zone, foe).entity.health
    land_hit(ctx, foe, ally)

    eventually(
      fn -> creature(ctx.zone, foe).entity.health < before end,
      3_000,
      "the attacker took no Flame Armor damage (health #{before} -> #{creature(ctx.zone, foe).entity.health})"
    )
  end

  test "Frost Armor: a hit on the Spellslinger's own absorb snares the attacker", ctx do
    slinger = holder(ctx, 993, @frost_armor, @spellslinger)
    give_absorb(ctx, slinger, slinger)
    eventually(fn -> has?(ctx, slinger, @frost_proc) end, 3_000, "no Frost Armor proc aura (#{@frost_proc})")

    foe = attacker(ctx)
    land_hit(ctx, foe, slinger)

    eventually(
      fn -> creature_has?(ctx, foe, @frost_snare) end,
      3_000,
      "no Frost Armor snare (#{@frost_snare}) on the attacker"
    )
  end

  test "without the AMP the absorb brings no proc aura", ctx do
    slinger = holder(ctx, 994, nil, @spellslinger)
    give_absorb(ctx, slinger, slinger)
    Process.sleep(300)
    refute has?(ctx, slinger, @flame_proc)
    refute has?(ctx, slinger, @frost_proc)
  end

  test "Defense Protocol: the Defense comes when the absorb is destroyed, not before", ctx do
    slinger = holder(ctx, 995, nil, @spellslinger)
    engineer = holder(ctx, 996, @defense_protocol, @engineer)
    give_absorb(ctx, slinger, engineer)
    foe = attacker(ctx)

    # A swing takes 10 of a level 50 absorb of about 2,500: leave 25 of it, so the third swing breaks it.
    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(state.player_info[engineer][:absorbs], fn pools ->
        Map.new(pools, fn {id, pool} -> {id, %{pool | amount: 25}} end)
      end)
    end)

    assert absorb_left(ctx, engineer) == 25

    # Hits until the absorb is gone; the Defense must not come while it still holds.
    hits =
      Enum.reduce_while(1..10, [], fn n, log ->
        held_before = absorb_left(ctx, engineer)
        land_hit(ctx, foe, engineer)
        left = absorb_left(ctx, engineer)
        log = [{n, held_before, left, has?(ctx, engineer, @defense)} | log]

        if left > 0 do
          refute has?(ctx, engineer, @defense), "the Defense came while the absorb held (#{left} left)"
          {:cont, log}
        else
          {:halt, log}
        end
      end)

    IO.puts("Defense Protocol hits (n, absorb before, after, Defense): #{inspect(Enum.reverse(hits))}")
    assert absorb_left(ctx, engineer) == 0, "the absorb was never destroyed"

    eventually(
      fn -> has?(ctx, engineer, @defense) end,
      2_000,
      "no Defense (#{@defense}) after the absorb was destroyed; the engineer's auras: #{inspect(ids(ctx, engineer))}"
    )
  end

  test "Defense Protocol: a damage-over-time tick that destroys the absorb brings the Defense too", ctx do
    engineer = absorb_tick(ctx, 0.0)
    assert absorb_left(ctx, engineer) == 0, "the tick did not destroy the absorb"

    eventually(
      fn -> has?(ctx, engineer, @defense) end,
      2_000,
      "no Defense (#{@defense}) after a tick destroyed the absorb; the engineer's auras: #{inspect(ids(ctx, engineer))}"
    )
  end

  test "Defense Protocol: a deflected tick leaves the absorb intact and grants no Defense", ctx do
    engineer = absorb_tick(ctx, 1.0)
    assert absorb_left(ctx, engineer) == 1

    # Give a delayed proc the same window as the landed tick.
    deadline = System.monotonic_time(:millisecond) + 2_000

    eventually(
      fn ->
        refute has?(ctx, engineer, @defense)
        System.monotonic_time(:millisecond) >= deadline
      end,
      2_000
    )
  end

  # The Engineer in this fight normally deflects one tick in twenty. Exercise both outcomes through the zone.
  defp absorb_tick(ctx, deflect) do
    slinger = holder(ctx, 997, nil, @spellslinger)
    engineer = holder(ctx, 998, @defense_protocol, @engineer)
    give_absorb(ctx, slinger, engineer)
    foe = attacker(ctx)

    {:ok, spell4} = Store.get(:spells, @npc_dot)
    [effect] = Store.get_spell4_effects(@npc_dot)
    caster = Unit.from_creature(creature(ctx.zone, foe))

    aura =
      AuraEffects.aura(effect, System.unique_integer([:positive]), spell4, caster, %{
        periodic: %{effect: effect, spell4: spell4, caster: caster, tick_ms: effect.tickTime}
      })

    # One point of absorb left and a tick already due, put through the zone's own tick.
    at = System.monotonic_time(:millisecond)

    after_tick =
      :sys.replace_state(via(ctx.zone), fn state ->
        info =
          state.player_info[engineer]
          |> update_in([:absorbs], fn pools ->
            Map.new(pools, fn {id, pool} -> {id, %{pool | amount: 1}} end)
          end)
          |> update_in([:properties], &Map.merge(&1, %{33 => 0.0, 101 => deflect}))

        {info, _, _} = PlayerAuras.apply(info, engineer, aura, at - effect.tickTime)
        {:noreply, state} = Instance.handle_info({:creature_tick, 1}, put_in(state.player_info[engineer], info))
        state
      end)

    assert after_tick.player_info[engineer].auras[aura.effect_unique_id].next_tick_at == at + effect.tickTime
    engineer
  end
end
