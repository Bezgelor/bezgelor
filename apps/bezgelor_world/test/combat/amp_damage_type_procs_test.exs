defmodule BezgelorWorld.Combat.AmpDamageTypeProcsTest do
  @moduledoc """
  AMPs that act on the damage type of a hit (Proc triggers 229-234, `Spell.Procs` `@damage_type_amps`):
  229, 230 and 231 when the holder's direct hit dealt physical, technology or magic damage, 232, 233 and 234
  when the holder took damage of that type.

    * Keep up the Pace (Engineer): "Landing a Hit with a physical attack grants an Empower for 2s" (row
      136353 on 229 casts 57179).
    * Exploit Weakness (Engineer): "Dealing direct physical or technology damage grants an Empower based on
      damage type" (98744 on 229 casts 43212, 220783 on 230 casts 83528).
    * Deadly Chain (Spellslinger): "Landing a physical or magical attack grants 1 stack of Empower based on
      damage type" (180820 on 229 casts 56611, 180868 on 231 casts 56635).
    * Amorphous Barrier (Medic): "Taking damage grants a Defense against that damage type for 5s" (147691
      on 232 casts the Phys Buff 60726, 218779 on 233 the Tech Buff 60882, 218780 on 234 the Magic Buff
      60881).
    * Anti-Magic Armor (Warrior): "Taking magic damage grants a 30% chance to apply Snare to your attacker"
      (141814 on 234 casts 61005 at the attacker).

  The AMPs' proc auras come from a real zone instance (the augment put on the player as the spec does). The
  events are fired on those auras as the zone fires them, and one creature's swing (Ice Yeti Swing 3941,
  physical damage) goes through the zone's real impact path, as `AmpTookCritProcsTest` does: the damage
  type travels from `Spell.Caster` on the hit's source to the zone's procs.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.{DamageCalculator, Procs, Unit}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @warrior 1
  @engineer 2
  @medic 4
  @spellslinger 7

  @keep_up_the_pace 399
  @exploit_weakness 404
  @deadly_chain 316
  @amorphous_barrier 696
  @anti_magic_armor 169

  @physical_barrier 60_726
  @tech_barrier 60_882
  @magic_barrier 60_881

  # Shred, a direct hit (group 333); the Ice Yeti's swing, a creature's direct hit (group 333).
  @shred 38_767
  @yeti_swing 3_941
  @yeti_damage_effect 42_521

  @foe 0x4000_0001

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp holder(ctx, id, class, amp) do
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

  defp auras(ctx, player), do: Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}
  defp has?(ctx, player, spell4), do: Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))
  defp ids(ctx, player), do: auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()

  defp fire(ctx, player, event, other, spell4) do
    {_auras, _events, casts} =
      Procs.fire(auras(ctx, player), event, player, other, System.monotonic_time(:millisecond),
        source: %{spell4_id: spell4, root_spell4_id: 0},
        random: fn -> 0.0 end
      )

    for {_caster, request} <- casts, do: request.spell4_id
  end

  defp attacker(ctx) do
    {world_id, _instance} = ctx.zone
    guid = spawn_creature(world_id, ahead(@pos, 0.0, 2.0), level: 50)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  # One Ice Yeti Swing (physical damage) from `attacker` on `defender` through the zone's impact path.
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

  test "the five class AMPs listen on triggers 229-234, and Shock Pulse's CDR Proc on 229 and 230" do
    for {spell4, row, trigger} <- [
          {57_178, 136_353, 229},
          {43_211, 98_744, 229},
          {43_211, 220_783, 230},
          {56_609, 180_820, 229},
          {56_609, 180_868, 231},
          {58_962, 147_691, 232},
          {58_962, 218_779, 233},
          {58_962, 218_780, 234},
          {59_148, 141_814, 234}
        ] do
      assert Procs.listens?(%{spell4_id: spell4, effect_id: row, proc: %{trigger: trigger}}), "row #{row}"
    end

    # Shock Pulse's "CDR Proc" (69487) has a row on each of 229 and 230 (`Spell.ShockPulseT4Test`), none on 231.
    assert Procs.listens?(%{spell4_id: 69_487, effect_id: 228_626, proc: %{trigger: 229}})
    assert Procs.listens?(%{spell4_id: 69_487, effect_id: 174_297, proc: %{trigger: 230}})
    refute Procs.listens?(%{spell4_id: 69_487, effect_id: 174_297, proc: %{trigger: 231}})

    assert 333 in Store.get_spell4_groups(@shred)
    assert 333 in Store.get_spell4_groups(@yeti_swing)
    assert Enum.find(Store.get_spell4_effects(@yeti_swing), &(&1.id == @yeti_damage_effect)).damageType == 1
  end

  test "Keep up the Pace: a physical hit casts the Empower, a technology or magic hit does not", ctx do
    engineer = holder(ctx, 1001, @engineer, @keep_up_the_pace)

    assert [57_179] == fire(ctx, engineer, :dealt_physical, @foe, @shred)
    assert [] == fire(ctx, engineer, :dealt_tech, @foe, @shred)
    assert [] == fire(ctx, engineer, :dealt_magic, @foe, @shred)
  end

  test "Exploit Weakness: the Empower follows the damage type, physical or technology", ctx do
    engineer = holder(ctx, 1002, @engineer, @exploit_weakness)

    assert [43_212] == fire(ctx, engineer, :dealt_physical, @foe, @shred)
    assert [83_528] == fire(ctx, engineer, :dealt_tech, @foe, @shred)
    assert [] == fire(ctx, engineer, :dealt_magic, @foe, @shred)
  end

  test "Deadly Chain: physical and magic hits each cast their Empower", ctx do
    slinger = holder(ctx, 1003, @spellslinger, @deadly_chain)

    assert [56_611] == fire(ctx, slinger, :dealt_physical, @foe, @shred)
    assert [56_635] == fire(ctx, slinger, :dealt_magic, @foe, @shred)
    assert [] == fire(ctx, slinger, :dealt_tech, @foe, @shred)
  end

  test "Anti-Magic Armor: magic damage taken snares the attacker, physical damage does not", ctx do
    warrior = holder(ctx, 1004, @warrior, @anti_magic_armor)

    {_auras, _events, casts} =
      Procs.fire(auras(ctx, warrior), :took_magic, warrior, @foe, System.monotonic_time(:millisecond),
        source: %{spell4_id: @yeti_swing, root_spell4_id: 0},
        random: fn -> 0.0 end
      )

    assert [{_caster, %{spell4_id: 61_005, target_id: @foe}}] = casts
    assert [] == fire(ctx, warrior, :took_physical, @foe, @yeti_swing)
  end

  test "Amorphous Barrier: a creature's physical swing brings the Physical Barrier, not the others", ctx do
    medic = holder(ctx, 1005, @medic, @amorphous_barrier)
    foe = attacker(ctx)

    land_hit(ctx, foe, medic)

    eventually(
      fn -> has?(ctx, medic, @physical_barrier) end,
      3_000,
      "no Physical Barrier (#{@physical_barrier}) after a physical hit; auras: #{inspect(ids(ctx, medic))}"
    )

    refute has?(ctx, medic, @tech_barrier)
    refute has?(ctx, medic, @magic_barrier)
  end

  test "without the AMP a physical swing brings no Barrier", ctx do
    medic = holder(ctx, 1006, @medic, nil)
    foe = attacker(ctx)

    land_hit(ctx, foe, medic)
    Process.sleep(300)
    refute has?(ctx, medic, @physical_barrier)
  end
end
