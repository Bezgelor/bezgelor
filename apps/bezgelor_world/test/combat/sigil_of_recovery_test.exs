defmodule BezgelorWorld.Combat.SigilOfRecoveryTest do
  @moduledoc """
  Sigil of Recovery (Spell4Base 63058) in a real zone instance: "Mark the target with a healing
  sigil for 12s. Allies that attack that target will be healed ... every 1s for 3s" (text 767145).
  The mark's Proc row (230447 at the base rank) has trigger 26, casts the rank's heal at the
  attacker (target 12) and asks that the attacker is not under that heal yet (Prerequisite 44231).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Procs}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  # Out of the reach of a Quick Draw at @pos, whose telegraph hits every foe in front of the caster.
  @apart {1060.0, 10.0, 1000.0}
  @quick_draw 27_638

  # Rank => {the mark, its Proc row, its heal}: base, Tier 4 and Tier 8.
  @base {88_020, 230_447, 88_022}
  @tier_four {88_122, 230_678, 88_130}
  @tier_eight {88_126, 230_682, 88_134}

  setup do
    {zone, world_id} = start_zone()
    owner = fighter(zone, 7_101)
    ally = fighter(zone, 7_102)
    foe = foe(zone, world_id, 4.0)
    {:ok, zone: zone, world_id: world_id, owner: owner, ally: ally, foe: foe}
  end

  # The heal's row has no delay: it ticks at 0, 1, 2 and 3 s (`Spell.TickTimes`), the first time perhaps before the test
  # has looked.
  defp assert_ticks(rises), do: assert(length(rises) in 3..4, "health rose by #{inspect(rises)}")

  test "an ally that hits the marked foe is healed as it lands and three times more by the mark's owner", ctx do
    mark(ctx, @base)
    attack(ctx, ctx.ally, ctx.foe)

    # Health regenerated before the fight is not counted.
    heal = eventually(fn -> aura(ctx, ctx.ally, 88_022) end, 5_000, "the ally got no heal")
    before = player(ctx.zone, ctx.ally).health
    assert heal.caster_guid == ctx.owner
    assert heal.duration == 3_000

    rises = heals(ctx, ctx.ally, before, 3_600)
    assert_ticks(rises)
    refute aura(ctx, ctx.ally, 88_022)

    # Only the attacker is healed, not the owner who marked the foe, nor the foe itself.
    refute aura(ctx, ctx.owner, 88_022)
    refute foe_aura(ctx, ctx.foe, 88_022)
  end

  test "each ally that attacks gets its own heal, and a later hit heals again", ctx do
    second = fighter(ctx.zone, 7_103)
    mark(ctx, @base)

    attack(ctx, ctx.ally, ctx.foe)
    attack(ctx, second, ctx.foe)
    eventually(fn -> aura(ctx, ctx.ally, 88_022) end, 5_000, "the first ally got no heal")
    eventually(fn -> aura(ctx, second, 88_022) end, 5_000, "the second ally got no heal")

    eventually(fn -> is_nil(aura(ctx, ctx.ally, 88_022)) end)
    attack(ctx, ctx.ally, ctx.foe)
    eventually(fn -> aura(ctx, ctx.ally, 88_022) end, 5_000, "the mark healed only once")
  end

  test "Tier 4: the heal brings the 10% healing modifier 231262", ctx do
    mark(ctx, @tier_four)
    attack(ctx, ctx.ally, ctx.foe)

    eventually(fn -> effect_aura(ctx, ctx.ally, 230_686) end, 5_000, "the ally got no heal")
    modifier = eventually(fn -> effect_aura(ctx, ctx.ally, 231_262) end)
    assert modifier.caster_guid == ctx.owner
    assert modifier.duration == 3_000
  end

  test "Tier 8: the mark starts its 60 s cooldown and its heal is the larger one", ctx do
    now = System.monotonic_time(:millisecond)
    mark(ctx, @tier_eight)
    ready_at = zone_state(ctx.zone).player_info[ctx.owner].caster.cooldowns[88_126]
    assert_in_delta ready_at - now, 60_000, 3_000

    attack(ctx, ctx.ally, ctx.foe)
    eventually(fn -> aura(ctx, ctx.ally, 88_134) end, 5_000, "the ally got no heal")
    before = player(ctx.zone, ctx.ally).health
    rises = heals(ctx, ctx.ally, before, 3_600)
    # The base rank's ticks heal about 100; 9.75 and 0.3315 against 1.95 and 0.0367 heal far more.
    assert_ticks(rises)
    assert Enum.min(rises) > 300, "health rose by #{inspect(rises)}"
    assert zone_state(ctx.zone).player_info[ctx.owner].caster.cooldowns[88_126] == ready_at
  end

  test "a hit on an unmarked foe heals no one", ctx do
    apart = fighter(ctx.zone, 7_104, @apart)
    other = foe(ctx.zone, ctx.world_id, 4.0, @apart)
    mark(ctx, @base)

    attack(ctx, apart, other)
    Process.sleep(500)
    refute aura(ctx, apart, 88_022)
    assert proc(ctx).fired == 0
  end

  test "a hit after the mark has run out heals no one", ctx do
    mark(ctx, @base)
    expire_mark(ctx)
    eventually(fn -> is_nil(foe_effect(ctx, ctx.foe, 230_447)) end)

    attack(ctx, ctx.ally, ctx.foe)
    Process.sleep(500)
    refute aura(ctx, ctx.ally, 88_022)
  end

  test "the owner's own hit on the marked foe heals the owner", ctx do
    mark(ctx, @base)
    attack(ctx, ctx.owner, ctx.foe)
    eventually(fn -> aura(ctx, ctx.owner, 88_022) end, 5_000, "the owner got no heal")
    refute aura(ctx, ctx.ally, 88_022)
  end

  test "an enemy of the mark's owner that hits the marked foe is not healed", ctx do
    enemy = foe(ctx.zone, ctx.world_id, 6.0)
    mark(ctx, @base)

    hit(ctx, enemy, ctx.foe)
    eventually(fn -> proc(ctx).fired == 1 end)
    Process.sleep(500)
    refute foe_aura(ctx, enemy, 88_022)
  end

  test "an ally already under the heal does not set the mark off again" do
    {_spell, row, heal} = @base
    assert {:ok, effect} = Store.get(:spell4_effects, row)
    assert effect.dataBits00 == 26
    auras = marked_auras(88_020, effect)
    fire = &Procs.fire(auras, :hit_taken, 30, 20, 0, met?: &1)

    assert {_, _, [{10, %{spell4_id: ^heal, target_id: 20}}]} =
             fire.(fn 44_231, 20, 30 -> true end)

    assert {^auras, [], []} = fire.(fn 44_231, 20, 30 -> false end)
  end

  test "every rank of the Sigil and of its Spell Surge form casts its heal at the attacker" do
    marks = for base <- [63_058, 63_212], tier <- 1..9, do: Store.get_spell4_for_tier(base, tier)
    assert length(Enum.uniq(marks)) == 18

    for {:ok, %{id: spell, tier_index: tier}} <- marks do
      assert [effect] = Enum.filter(Store.get_spell4_effects(spell), &(&1.effectType == 14))
      heal = effect.dataBits01
      assert {:ok, %{tier_index: ^tier}} = Store.get(:spells, heal)
      auras = marked_auras(spell, effect)

      assert {_, _, [{10, %{spell4_id: ^heal, target_id: 20}}]} =
               Procs.fire(auras, :hit_taken, 30, 20, 0)
    end
  end

  test "trigger 26 stays off for spells whose reading is not checked" do
    # Skooty's bomb (86965): the same trigger, with a target code no source explains.
    assert {:ok, effect} = Store.get(:spell4_effects, 227_142)
    assert effect.dataBits00 == 26
    auras = marked_auras(86_965, effect)
    assert {^auras, [], []} = Procs.fire(auras, :hit_taken, 30, 20, 0)
  end

  # A Spellslinger at half of its health, so every heal shows.
  defp fighter(zone, id, position \\ @pos) do
    guid = enter_player(zone, id, class: 7, level: 50, position: position)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: div(&1.max_health, 2)})
    guid
  end

  defp foe(zone, world_id, distance, position \\ @pos) do
    guid = spawn_creature(world_id, ahead(position, 0.0, distance), health: 50_000_000, level: 50)
    :ok = Instance.update_creature(zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  defp mark(ctx, {spell, row, _heal}) do
    Instance.change_vital(ctx.zone, ctx.owner, 15, 1_000)
    cast(ctx.zone, ctx.owner, {:spell4, spell}, ctx.foe)
    mark = eventually(fn -> foe_effect(ctx, ctx.foe, row) end, 5_000, "the foe was not marked")
    assert mark.duration == 12_000
    assert mark.caster_guid == ctx.owner
  end

  # A real Quick Draw, seen to land on the foe.
  defp attack(ctx, attacker, foe) do
    before = creature(ctx.zone, foe).entity.health
    cast(ctx.zone, attacker, @quick_draw, foe, System.unique_integer([:positive]))
    eventually(fn -> creature(ctx.zone, foe).entity.health < before end, 5_000, "no hit landed")
  end

  # Damage from a creature, through the zone's own impact path.
  defp hit(ctx, attacker, victim) do
    source = %{spell4_id: 3_941, root_spell4_id: 0}
    impact = {:creature_spell_impact, attacker, victim, [{:damage, victim, 100, source}], nil}
    {world_id, instance} = ctx.zone
    send(GenServer.whereis(Instance.via_tuple(world_id, instance)), impact)
  end

  defp expire_mark(ctx) do
    now = System.monotonic_time(:millisecond)

    :ok =
      Instance.update_creature(ctx.zone, ctx.foe, fn creature ->
        auras = Map.new(creature.auras, fn {id, aura} -> {id, %{aura | expires_at: now}} end)
        Map.put(creature, :auras, auras)
      end)
  end

  # The rises of a player's health within `ms`.
  defp heals(ctx, guid, before, ms) do
    deadline = System.monotonic_time(:millisecond) + ms
    rises(ctx, guid, before, deadline, [])
  end

  defp rises(ctx, guid, before, deadline, acc) do
    now = player(ctx.zone, guid).health
    acc = if now > before, do: [now - before | acc], else: acc

    if System.monotonic_time(:millisecond) >= deadline do
      Enum.reverse(acc)
    else
      Process.sleep(20)
      rises(ctx, guid, now, deadline, acc)
    end
  end

  defp aura(ctx, guid, spell),
    do: Enum.find(player_auras(ctx, guid), &(&1.spell4_id == spell and is_map(&1[:periodic])))

  defp effect_aura(ctx, guid, effect),
    do: Enum.find(player_auras(ctx, guid), &(&1.effect_id == effect))

  defp player_auras(ctx, guid),
    do: Map.values(Map.get(zone_state(ctx.zone).player_info[guid], :auras) || %{})

  defp foe_aura(ctx, guid, spell),
    do: Enum.find(foe_auras(ctx, guid), &(&1.spell4_id == spell))

  defp foe_effect(ctx, guid, effect),
    do: Enum.find(foe_auras(ctx, guid), &(&1.effect_id == effect))

  defp foe_auras(ctx, guid), do: Map.values(Map.get(creature(ctx.zone, guid), :auras) || %{})

  defp proc(ctx), do: foe_effect(ctx, ctx.foe, 230_447).proc

  # Guid 10's proc aura of `effect`, as Spell.AuraEffects builds it.
  defp marked_auras(spell, effect) do
    aura = %{
      effect_unique_id: 1,
      effect_id: effect.id,
      spell4_id: spell,
      caster_guid: 10,
      duration: 12_000,
      proc: %{
        trigger: effect.dataBits00,
        spell4_id: effect.dataBits01,
        chance: 1.0,
        target: effect.dataBits03,
        cooldown_ms: effect.dataBits04,
        times: effect.dataBits05,
        target_condition: Map.get(effect, :dataBits06, 0)
      }
    }

    {auras, _events} = Auras.add(Auras.new(), aura, 0)
    auras
  end
end
