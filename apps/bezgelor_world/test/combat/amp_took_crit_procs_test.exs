defmodule BezgelorWorld.Combat.AmpTookCritProcsTest do
  @moduledoc """
  AMPs that act when their holder takes a critical hit (Proc trigger 146, `Spell.Procs` `@took_crit_amps`),
  in a real zone instance:

    * Survival Instincts (Engineer): "Taking critical damage grants you a 100% absorb for 5s" (row 98452
      casts 43092, an Absorption effect).

  The hits are a creature's swing (Ice Yeti Swing 3941, a direct hit: group 333) put through the zone's
  real impact path, as `GlanceProcsTest` and `AmpAbsorbProcsTest` do; the roll is made critical (combat
  result 1) or left a plain hit.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.{DamageCalculator, Procs, Unit}
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @engineer 2

  # Survival Instincts (Engineer AMP 562): augment 43091, row 98452 casts the absorb 43092.
  @survival_instincts 562
  @survival_absorb 43_092

  @yeti_swing 3_941
  @yeti_damage_effect 42_521

  @combat_result_critical 1

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp holder(ctx, id, amp) do
    player = enter_player(ctx.zone, id, class: @engineer, level: 50, position: @pos)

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

  defp attacker(ctx) do
    {world_id, _instance} = ctx.zone
    guid = spawn_creature(world_id, ahead(@pos, 0.0, 2.0), level: 50)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  # One Ice Yeti Swing from `attacker` on `defender` through the zone's impact path, critical or not.
  defp land_hit(ctx, attacker, defender, critical?) do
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

    roll = if critical?, do: %{roll | combat_result: @combat_result_critical}, else: roll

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

  test "the six class AMPs listen for a critical hit taken; the item special does not" do
    for {amp, row} <- [{383, 93_659}, {562, 98_452}, {561, 136_192}, {710, 141_586}, {714, 141_590}] do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      assert Procs.listens?(%{spell4_id: augment, effect_id: row, proc: %{trigger: 146}}), "AMP #{amp}"
    end

    # Shared AMP 306 (Spellslinger "Series B4").
    assert Procs.listens?(%{spell4_id: 56_906, effect_id: 135_712, proc: %{trigger: 146}})
    # Item Special "Restore Hope" stays off.
    refute Procs.listens?(%{spell4_id: 40_477, effect_id: 89_836, proc: %{trigger: 146}})
  end

  test "Survival Instincts: a critical hit taken brings the absorb, a plain hit does not", ctx do
    engineer = holder(ctx, 981, @survival_instincts)
    foe = attacker(ctx)

    land_hit(ctx, foe, engineer, false)
    Process.sleep(300)
    refute has?(ctx, engineer, @survival_absorb), "a plain hit brought the absorb"
    assert absorb_left(ctx, engineer) == 0

    land_hit(ctx, foe, engineer, true)

    eventually(
      fn -> absorb_left(ctx, engineer) > 0 end,
      3_000,
      "no Survival Instincts absorb (#{@survival_absorb}) after a critical hit; auras: #{inspect(ids(ctx, engineer))}"
    )
  end

  test "without the AMP a critical hit brings no absorb", ctx do
    engineer = holder(ctx, 982, nil)
    foe = attacker(ctx)

    land_hit(ctx, foe, engineer, true)
    Process.sleep(300)
    refute has?(ctx, engineer, @survival_absorb)
    assert absorb_left(ctx, engineer) == 0
  end
end
