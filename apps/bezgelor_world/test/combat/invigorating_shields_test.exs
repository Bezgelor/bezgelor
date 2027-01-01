defmodule BezgelorWorld.Combat.InvigoratingShieldsTest do
  @moduledoc """
  The second half of the Medic's Invigorating Shields (AMP 699). A direct shield heal gives the unit healed
  the Defense 83298 for 4 s (`AmpLandedProcsTest`); its tooltip (text 732584): "Defense: When your Shields are
  depleted, restore ... health".

  The Defense is itself a Proc aura: row 220006, trigger 115 (a hit took the holder's last shield), casts 83297
  at the holder (target 10). 83297 heals (row 220004) and takes the Defense off (row 220005).

  The shield hits are fed into the zone's impact path as settled results, as `AmpTookHealProcsTest` does.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.{DamageCalculator, Procs}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @medic 4
  @warrior 1

  @invigorating_shields 699
  @defense 83_298
  @restore 83_297
  # Calm's proxy: a direct shield heal on the caster (group 496, the Medic's shield heals).
  @calm_shield_heal 41_830

  # Well below the 10,000 a level 50 test character has.
  @low_health 1_000

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp enter(ctx, id, class),
    do: enter_player(ctx.zone, id, class: class, level: 50, position: @pos)

  defp give_amp(ctx, player) do
    {:ok, %{spell4IdAugment: augment}} = Amps.get(@invigorating_shields)
    send(via(ctx.zone), {:spec_auras, player, [], [augment]})

    eventually(
      fn -> has?(ctx, player, augment) end,
      5_000,
      "the AMP's augment #{augment} never landed"
    )
  end

  defp give_defense(ctx, medic, target) do
    Instance.cast_spell(ctx.zone, medic, %{
      spell4_id: @defense,
      target_id: target,
      user_initiated: false
    })

    eventually(fn -> has?(ctx, target, @defense) end, 3_000, "the Defense never landed")
  end

  defp info(ctx, player), do: zone_state(ctx.zone).player_info[player]
  defp auras(ctx, player), do: Map.values(Map.get(info(ctx, player), :auras) || %{})
  defp has?(ctx, player, spell4), do: Enum.any?(auras(ctx, player), &(&1.spell4_id == spell4))
  defp health(ctx, player), do: player(ctx.zone, player).health

  # A shield of 1,000 (property 41, ShieldCapacityMax: a test character wears no shield) holding `left`.
  defp set_shield(ctx, player, left) do
    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(state.player_info[player], fn info ->
        info
        |> Map.put(:properties, Map.put(Map.get(info, :properties) || %{}, 41, 1000.0))
        |> Map.put(:shield, left)
      end)
    end)
  end

  defp foe(ctx) do
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 2.0), level: 50)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  # `victim` at low health with `left` shield takes a hit of 100 on it: the health it got back within 400 ms.
  defp restored_by_hit(ctx, attacker, victim, left) do
    set_player_health(ctx.zone, victim, @low_health)
    set_shield(ctx, victim, left)

    :sys.replace_state(via(ctx.zone), fn state ->
      {:noreply, settled} =
        Instance.handle_info(
          {:creature_spell_impact, attacker, victim, [{:consume_shield, victim, 100}], nil},
          state
        )

      settled
    end)

    Process.sleep(400)
    assert info(ctx, victim).shield == max(left - 100, 0)
    health(ctx, victim) - @low_health
  end

  # What row 220004 restores from this Medic by the client's formula, before variance and crit.
  defp heal_of(ctx, medic) do
    row = Enum.find(Store.get_spell4_effects(@restore), &(&1.id == 220_004))

    unit = %{
      guid: medic,
      type: :player,
      class: @medic,
      level: 50,
      properties: info(ctx, medic).properties
    }

    base = DamageCalculator.base_damage(unit, unit, row)
    assert base > 500
    base
  end

  # 95% to 102% of it, up to double on a crit.
  defp assert_restored(ctx, medic, amount) do
    base = heal_of(ctx, medic)

    assert amount >= trunc(base * 0.95) and amount <= base * 2.1,
           "the emptied shield restored #{amount} health, the row gives about #{base}"
  end

  # Nothing but, at most, a tick of the character's own regeneration.
  defp assert_no_heal(ctx, medic, amount),
    do:
      assert(
        amount < heal_of(ctx, medic) / 2,
        "#{amount} health came back without the Defense's heal being due"
      )

  test "the Defense's own row listens for the shield running out; other rows on the trigger still do not" do
    assert Procs.listens?(%{spell4_id: @defense, effect_id: 220_006, proc: %{trigger: 115}})

    # The Stalker's Explosive Shields milestone, the shield special Haste Capacitor.
    refute Procs.listens?(%{spell4_id: 37_548, effect_id: 79_980, proc: %{trigger: 115}})
    refute Procs.listens?(%{spell4_id: 82_327, effect_id: 216_634, proc: %{trigger: 115}})
  end

  test "a direct shield heal, then a hit that empties the shield: health comes back, once", ctx do
    medic = enter(ctx, 2_401, @medic)
    creature = foe(ctx)
    give_amp(ctx, medic)

    # The AMP alone, before any shield heal, restores nothing.
    assert_no_heal(ctx, medic, restored_by_hit(ctx, creature, medic, 50))

    set_shield(ctx, medic, 500)

    Instance.cast_spell(ctx.zone, medic, %{
      spell4_id: @calm_shield_heal,
      target_id: medic,
      user_initiated: false
    })

    eventually(
      fn -> has?(ctx, medic, @defense) end,
      3_000,
      "no Defense after a direct shield heal"
    )

    # A hit that leaves some shield restores nothing and leaves the Defense on.
    assert_no_heal(ctx, medic, restored_by_hit(ctx, creature, medic, 500))
    assert has?(ctx, medic, @defense)

    assert_restored(ctx, medic, restored_by_hit(ctx, creature, medic, 50))
    refute has?(ctx, medic, @defense), "the Defense stayed on after it restored health"

    # It is used up: the shield running out again restores nothing.
    assert_no_heal(ctx, medic, restored_by_hit(ctx, creature, medic, 50))
  end

  test "on an ally the Defense heals the ally, not the Medic", ctx do
    medic = enter(ctx, 2_402, @medic)
    ally = enter(ctx, 2_403, @warrior)
    creature = foe(ctx)
    give_defense(ctx, medic, ally)

    set_player_health(ctx.zone, medic, @low_health)
    assert_restored(ctx, medic, restored_by_hit(ctx, creature, ally, 50))
    assert_no_heal(ctx, medic, health(ctx, medic) - @low_health)
  end

  test "once its 4 s are over, an emptied shield restores nothing", ctx do
    medic = enter(ctx, 2_404, @medic)
    creature = foe(ctx)
    give_defense(ctx, medic, medic)
    eventually(fn -> not has?(ctx, medic, @defense) end, 6_000, "the Defense outlived its 4 s")

    assert_no_heal(ctx, medic, restored_by_hit(ctx, creature, medic, 50))
  end
end
