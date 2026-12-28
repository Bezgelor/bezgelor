defmodule BezgelorWorld.Combat.RipsawWoundHealTest do
  @moduledoc """
  Ripsaw's Tier 8 Wound (Spell4 80247, put on by 70026): a foe that heals the Wounded foe takes
  175% of the Warrior's Assault Power as technology damage, once every 3 s for each Wounded foe
  (Proc row 212306: trigger 21, target 12, 3000 ms, casts 80248).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Procs
  alias BezgelorWorld.Zone.Instance

  @moduletag capture_log: true

  @pos {1000.0, 10.0, 1000.0}
  @ripsaw_t7 70_025
  @ripsaw_t8 70_026
  @wound 80_247
  @wound_proc 212_306
  @retaliation 80_248
  @window_ms 3_000
  # A Heal row on the cast's target (row 147874).
  @direct_heal 60_928
  # Mending Probes' heal: a Heal row every 2 s for 12 s, nothing at once.
  @heal_over_time 41_334
  @health 1_000_000

  setup do
    {zone, world_id} = start_zone()
    warrior = enter_player(zone, 1, class: 1, level: 50, position: @pos, health: 1_000_000)
    {:ok, zone: zone, world_id: world_id, warrior: warrior}
  end

  test "a foe's direct heal lands on the Wounded foe and hurts the healer", ctx do
    wounded = foe(ctx, 3.0)
    healer = foe(ctx, -12.0)
    ripsaw(ctx, @ripsaw_t8, wounded)

    hurt(ctx, wounded)
    before = health(ctx, wounded)
    creature_heal(ctx, healer, wounded)

    eventually(fn -> health(ctx, wounded) > before end, 5_000, "the foe's heal did not land")
    eventually(fn -> health(ctx, healer) < @health end, 5_000, "the healer took no damage")
  end

  test "the healer takes 175% of the Warrior's Assault Power as technology damage", ctx do
    # Damage (8), technology (2), Assault Power (12) times 1.75.
    assert [%{effectType: 8, damageType: 2, parameterType00: 12, parameterValue00: 1.75}] =
             Store.get_spell4_effects(@retaliation)

    wounded = foe(ctx, 3.0)
    healer = foe(ctx, -12.0)
    ripsaw(ctx, @ripsaw_t8, wounded)

    # Assault Rating 10,000 is 2,500 Assault Power (GameFormula 1266); no crit and no Multi-Hit
    # for the Warrior, no armor and no resistance for the healer.
    set_properties(ctx, %{35 => 10_000.0, 34 => 0.0, 102 => 0.0, 29 => 0.0, 154 => 0.0})

    :ok =
      Instance.update_creature(ctx.zone, healer, fn c ->
        bare = %{42 => 0.0, 27 => 0.0, 103 => 0.0, 145 => 0.0}
        update_in(c.entity.properties, &Map.merge(&1, bare))
      end)

    creature_heal(ctx, healer, wounded)
    eventually(fn -> health(ctx, healer) < @health end, 5_000, "the healer took no damage")

    # A hit lands at 95% to 102% of its value (DamageCalculator).
    value = 1.75 * 2_500
    assert_in_delta @health - health(ctx, healer), value * 0.985, value * 0.036
  end

  test "the healer is hurt once in 3 s, and again after them", ctx do
    wounded = foe(ctx, 3.0)
    healer = foe(ctx, -12.0)
    ripsaw(ctx, @ripsaw_t8, wounded)
    hurt(ctx, wounded)

    creature_heal(ctx, healer, wounded)
    eventually(fn -> health(ctx, healer) < @health end, 5_000, "the healer took no damage")
    once = health(ctx, healer)

    healed = health(ctx, wounded)
    creature_heal(ctx, healer, wounded)
    eventually(fn -> health(ctx, wounded) > healed end, 5_000, "the second heal did not land")
    Process.sleep(300)
    assert health(ctx, healer) == once

    # The window over: the next heal hurts again.
    age_window(ctx, wounded)
    creature_heal(ctx, healer, wounded)
    eventually(fn -> health(ctx, healer) < once end, 5_000, "no damage after the window")
  end

  test "each Wounded foe has its own 3 s", ctx do
    near = foe(ctx, 3.0)
    far = foe(ctx, 4.0)
    healer = foe(ctx, -12.0)
    ripsaw(ctx, @ripsaw_t8, near)
    eventually(fn -> wound(ctx, far) end, 5_000, "the second foe is not Wounded")
    hurt(ctx, near)
    hurt(ctx, far)

    creature_heal(ctx, healer, near)
    eventually(fn -> health(ctx, healer) < @health end, 5_000, "the healer took no damage")
    once = health(ctx, healer)

    creature_heal(ctx, healer, far)
    eventually(fn -> health(ctx, healer) < once end, 5_000, "the second foe's Wound did nothing")
  end

  test "a heal of a foe with no Tier 8 Wound hurts nobody", ctx do
    target = foe(ctx, 3.0)
    healer = foe(ctx, -12.0)
    cast_at(ctx, @ripsaw_t7, target)
    eventually(fn -> health(ctx, target) < @health end)
    refute wound(ctx, target)

    hurt(ctx, target)
    before = health(ctx, target)
    creature_heal(ctx, healer, target)
    eventually(fn -> health(ctx, target) > before end, 5_000, "the foe's heal did not land")
    Process.sleep(300)
    assert health(ctx, healer) == @health
  end

  test "a tick of a foe's heal over time hurts the healer", ctx do
    wounded = foe(ctx, 3.0)
    healer = foe(ctx, -12.0)
    ripsaw(ctx, @ripsaw_t8, wounded)
    hurt(ctx, wounded)

    # Its only heal is the periodic row, so nothing but a tick can set the Wound off.
    creature_heal(ctx, healer, wounded, @heal_over_time)
    eventually(fn -> aura(ctx, wounded, @heal_over_time) end, 5_000, "no heal over time on it")
    eventually(fn -> health(ctx, healer) < @health end, 6_000, "a tick did not hurt the healer")
  end

  test "a heal that restores nothing hurts the healer too", ctx do
    wounded = foe(ctx, 3.0)
    healer = foe(ctx, -12.0)
    ripsaw(ctx, @ripsaw_t8, wounded)

    :ok = Instance.update_creature(ctx.zone, wounded, &put_in(&1.entity.health, @health))
    creature_heal(ctx, healer, wounded)
    eventually(fn -> health(ctx, healer) < @health end, 5_000, "the overheal did not hurt it")
    assert health(ctx, wounded) == @health
  end

  test "a heal cast by one of the healer's own procs does not hurt it", ctx do
    wounded = foe(ctx, 3.0)
    healer = foe(ctx, -12.0)
    ripsaw(ctx, @ripsaw_t8, wounded)
    hurt(ctx, wounded)

    # The healer holds a proc that casts the heal (its own row listens to nothing here).
    held = wound(ctx, wounded)
    id = 900_001

    own = %{
      held
      | effect_unique_id: id,
        effect_id: 1,
        proc: %{held.proc | spell4_id: @direct_heal}
    }

    set_auras(ctx, healer, &Map.put(&1, id, own))
    before = health(ctx, wounded)
    creature_heal(ctx, healer, wounded)
    eventually(fn -> health(ctx, wounded) > before end, 5_000, "the proc's heal did not land")
    Process.sleep(300)
    assert health(ctx, healer) == @health, "a proc's own heal hurt the healer"

    # The same heal without the proc hurts it, so the refused one did not use up the 3 s either.
    set_auras(ctx, healer, &Map.delete(&1, id))
    creature_heal(ctx, healer, wounded)
    eventually(fn -> health(ctx, healer) < @health end, 5_000, "the healer took no damage")
  end

  test "the Wound's own row listens, and other rows on trigger 21 stay as they were" do
    row = Store.get_spell4_effects(@wound) |> Enum.find(&(&1.id == @wound_proc))

    assert %{dataBits00: 21, dataBits01: @retaliation, dataBits03: 12, dataBits04: @window_ms} =
             row

    proc = %{
      trigger: 21,
      spell4_id: @retaliation,
      chance: 1.0,
      target: 12,
      cooldown_ms: @window_ms,
      times: 1
    }

    aura = %{
      effect_unique_id: 1,
      effect_id: @wound_proc,
      spell4_id: @wound,
      caster_guid: 7,
      proc: proc
    }

    assert {auras, [], [{7, %{spell4_id: @retaliation, target_id: 9}}]} =
             Procs.fire(%{1 => aura}, :took_heal, 8, 9, 0)

    assert {_, [], []} = Procs.fire(auras, :took_heal, 8, 9, @window_ms - 1)
    assert {_, [], [_]} = Procs.fire(auras, :took_heal, 8, 9, @window_ms)
    assert {_, [], []} = Procs.fire(%{1 => aura}, :dealt_heal, 8, 9, 0)

    # Both listeners can be present for the same heal. A different Wound row is silent.
    armor = %{
      aura
      | effect_unique_id: 2,
        spell4_id: 57_332,
        effect_id: 136_804,
        proc: %{proc | spell4_id: 57_333}
    }

    wrong = %{aura | effect_unique_id: 3, effect_id: 137_053}
    {_, [], casts} = Procs.fire(%{1 => aura, 2 => armor, 3 => wrong}, :took_heal, 8, 9, 0)
    assert Enum.sort(for {_, request} <- casts, do: request.spell4_id) == [57_333, @retaliation]

    # Row 137053 (Spell4 49320) has the same trigger, target and window.
    other = %{aura | effect_id: 137_053, spell4_id: 49_320}
    assert {_, [], []} = Procs.fire(%{1 => other}, :took_heal, 8, 9, 0)
  end

  # A spawn wanders until spawn_creature/3 has turned that off, and a wander puts it at the end of
  # its path at once: a zone tick in between leaves it out of Ripsaw's reach, so it is put back.
  defp foe(ctx, distance) do
    position = ahead(@pos, 0.0, distance)
    guid = spawn_creature(ctx.world_id, position, level: 50, health: @health)
    :ok = Instance.update_creature(ctx.zone, guid, &put_in(&1.entity.position, position))
    guid
  end

  defp ripsaw(ctx, spell4_id, target) do
    cast_at(ctx, spell4_id, target)
    eventually(fn -> wound(ctx, target) end, 5_000, "Ripsaw left no Tier 8 Wound")
  end

  defp cast_at(ctx, spell4_id, target) do
    Instance.set_target(ctx.zone, ctx.warrior, target)

    Instance.cast_spell(ctx.zone, ctx.warrior, %{
      spell4_id: spell4_id,
      target_id: target,
      user_initiated: false
    })
  end

  defp creature_heal(ctx, healer, target, spell4_id \\ @direct_heal) do
    send(
      GenServer.whereis(via(ctx)),
      {:creature_delayed_cast, healer,
       %{spell4_id: spell4_id, target_id: target, user_initiated: false}}
    )
  end

  defp aura(ctx, guid, spell4_id) do
    (creature(ctx.zone, guid)[:auras] || %{})
    |> Map.values()
    |> Enum.find(&(&1[:spell4_id] == spell4_id))
  end

  defp set_auras(ctx, guid, fun) do
    :ok =
      Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auras, fun.(&1[:auras] || %{})))
  end

  defp set_properties(ctx, values) do
    :sys.replace_state(via(ctx), fn state ->
      update_in(state.player_info[ctx.warrior].properties, &Map.merge(&1, values))
    end)
  end

  defp hurt(ctx, guid),
    do: :ok = Instance.update_creature(ctx.zone, guid, &put_in(&1.entity.health, div(@health, 2)))

  defp health(ctx, guid), do: creature(ctx.zone, guid).entity.health

  defp wound(ctx, guid) do
    (creature(ctx.zone, guid)[:auras] || %{})
    |> Map.values()
    |> Enum.find(&(&1[:effect_id] == @wound_proc))
  end

  defp age_window(ctx, guid) do
    id = wound(ctx, guid).effect_unique_id

    :ok =
      Instance.update_creature(ctx.zone, guid, fn c ->
        update_in(c.auras[id].proc.window_at, &(&1 - @window_ms))
      end)
  end

  defp via(%{zone: {world_id, instance}}), do: Instance.via_tuple(world_id, instance)
end
