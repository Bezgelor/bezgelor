defmodule BezgelorWorld.Spell.FieldProbesHealedFoeTest do
  @moduledoc """
  Field Probes from Tier 4 up damages "foes that get healed while affected" (text 516049): its foes' field puts
  79299 (Tier 8: 79300) on the foes in it, whose Proc row (208607, 208608) has trigger 21, a heal taken, and casts
  60443 at the holder, at most once in 500 ms (GitHub #2911). The rows name spell group 248, the player classes'
  direct heals; a creature's own heal is not in it and sets off nothing.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Procs}
  alias BezgelorWorld.Zone.{Duels, Instance}

  @moduletag capture_log: true

  @pos {1000.0, 10.0, 1000.0}
  @health 1_000_000
  @t0 41_398
  @t4 60_441
  @t8 60_453
  @wound_t0 77_085
  @wound_t4 77_089
  @healed_t4 79_299
  @healed_t8 79_300
  @damage 60_443
  @direct_heals 248
  # Projected Spirit's heal (Esper), an instant direct heal of group 248 on the cast's target.
  @class_heal 37_052
  # A Heal row on the cast's target, in no spell group.
  @creature_heal 60_928

  describe "in a zone" do
    setup do
      {zone, world} = start_zone()
      medic = enter_player(zone, 1, class: 4, level: 50, position: @pos, health: @health)
      {:ok, zone: zone, world: world, medic: medic}
    end

    test "a foe in the Tier 4 field that takes a class heal is damaged", ctx do
      foe = foe(ctx, 3.0)
      healer = foe(ctx, -30.0)
      press(ctx, @t4, foe, @healed_t4)
      assert health(ctx, foe) == @health

      creature_heal(ctx, healer, foe, @class_heal)
      eventually(fn -> health(ctx, foe) < @health end, 3_000, "the healed foe took no damage")
      assert health(ctx, healer) == @health, "the healer was damaged"
    end

    test "a creature's own heal, outside the row's group, does no damage", ctx do
      refute @direct_heals in Store.get_spell4_groups(@creature_heal)
      foe = foe(ctx, 3.0)
      healer = foe(ctx, -30.0)
      press(ctx, @t4, foe, @healed_t4)
      hurt(ctx, foe)

      creature_heal(ctx, healer, foe, @creature_heal)
      eventually(fn -> health(ctx, foe) > div(@health, 2) end, 3_000, "the heal did not land")
      healed = health(ctx, foe)
      Process.sleep(400)
      assert health(ctx, foe) >= healed
    end

    test "at Tier 0, and on a foe out of the field, a class heal does no damage", ctx do
      foe = foe(ctx, 3.0)
      healer = foe(ctx, -30.0)
      press(ctx, @t0, foe, @wound_t0)
      refute aura(ctx, foe, @healed_t4)

      for target <- [foe, healer] do
        hurt(ctx, target)
        creature_heal(ctx, healer, target, @class_heal)

        eventually(
          fn -> health(ctx, target) > div(@health, 2) end,
          3_000,
          "the heal did not land"
        )

        healed = health(ctx, target)
        Process.sleep(400)
        assert health(ctx, target) >= healed
      end
    end

    test "an enemy player who heals in the field is damaged by the Medic", ctx do
      esper =
        enter_player(ctx.zone, 2,
          class: 3,
          level: 50,
          # The single damage roll on the heal can otherwise be deflected.
          luck: false,
          position: ahead(@pos, 0.0, 3.0),
          health: @health
        )

      duel(ctx, esper)
      press(ctx, @t4, esper, @healed_t4)
      eventually(fn -> aura(ctx, esper, @wound_t4) end)
      full = fn -> player(ctx.zone, esper).max_health end
      set_player_health(ctx.zone, esper, full.())
      flush_sent()

      Instance.cast_spell(ctx.zone, esper, %{
        spell4_id: @class_heal,
        target_id: esper,
        user_initiated: false
      })

      eventually(
        fn -> player(ctx.zone, esper).health < full.() end,
        3_000,
        "the healed player took no damage"
      )

      assert {ctx.medic, esper} in damage_casts(collect(200, 1))
    end
  end

  test "both rows listen, for a direct heal only, once in 500 ms, and cast at the healed foe" do
    assert @direct_heals in Store.get_spell4_groups(@class_heal)

    for {spell, row} <- [{@healed_t4, 208_607}, {@healed_t8, 208_608}] do
      auras = held(spell)
      assert [%{effect_id: ^row}] = Map.values(auras)
      assert Enum.all?(Map.values(auras), &Procs.listens?/1)

      heal = [source: %{spell4_id: @class_heal, root_spell4_id: @class_heal}]
      other = [source: %{spell4_id: @creature_heal, root_spell4_id: @creature_heal}]

      # The Medic (7) casts at the holder (8), not at the healer (9).
      assert {_, [], []} = Procs.fire(auras, :took_heal, 8, 9, 0, other)

      assert {fired, _, [{7, %{spell4_id: @damage, target_id: 8}}]} =
               Procs.fire(auras, :took_heal, 8, 9, 0, heal)

      assert {_, _, []} = Procs.fire(fired, :took_heal, 8, 9, 499, heal)
      assert {_, _, [_]} = Procs.fire(fired, :took_heal, 8, 9, 500, heal)

      for event <- [:dealt_heal, :took_damage],
          do: assert({_, [], []} = Procs.fire(auras, event, 8, 9, 0, heal))
    end
  end

  test "the damage to a foe that hits an ally in the field is as it was" do
    source = [source: %{spell4_id: direct_hit(), root_spell4_id: direct_hit()}]

    # Beacon (77072) on the ally (8): the foe (9) that hit it is the target.
    assert {_, _, [{7, %{spell4_id: @damage, target_id: 9}}]} =
             Procs.fire(held(77_072), :took_damage, 8, 9, 0, source)

    assert {_, [], []} = Procs.fire(held(77_072), :took_heal, 8, 9, 0, source)
  end

  test "the Tier 8 field puts its own proc on the foe" do
    {zone, world} = start_zone()
    medic = enter_player(zone, 1, class: 4, level: 50, position: @pos, health: @health)
    ctx = %{zone: zone, world: world, medic: medic}
    foe = foe(ctx, 3.0)
    cast(zone, medic, {:spell4, @t8}, foe)

    eventually(
      fn -> Enum.any?(auras(ctx, foe), &(&1.effect_id == 208_608 and Procs.listens?(&1))) end,
      3_000,
      "no listening Tier 8 proc on the foe"
    )
  end

  # The Proc auras of `spell`, cast by the Medic 7, as Spell.AuraEffects builds them.
  defp held(spell) do
    for {effect, index} <- Enum.with_index(Store.get_spell4_effects(spell), 1),
        effect.effectType == 14,
        reduce: Auras.new() do
      auras ->
        aura = %{
          effect_unique_id: index,
          effect_id: effect.id,
          spell4_id: spell,
          caster_guid: 7,
          duration: 4_000,
          proc: %{
            trigger: effect.dataBits00,
            spell4_id: effect.dataBits01,
            chance: 1.0,
            target: effect.dataBits03,
            cooldown_ms: effect.dataBits04,
            times: effect.dataBits05,
            filter: {effect.dataBits07, effect.dataBits08}
          }
        }

        {auras, _events} = Auras.add(auras, aura, 0)
        auras
    end
  end

  # A spell of group 333, the direct hits Beacon's row names.
  defp direct_hit do
    Store.list(:spells) |> Enum.find(&(333 in Store.get_spell4_groups(&1.id))) |> Map.fetch!(:id)
  end

  defp foe(ctx, distance) do
    guid = spawn_creature(ctx.world, ahead(@pos, 0.0, distance), level: 50, health: @health)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  defp press(ctx, spell4_id, target, expected) do
    cast(ctx.zone, ctx.medic, {:spell4, spell4_id}, target)

    eventually(
      fn -> aura(ctx, target, expected) end,
      3_000,
      "the field put no #{expected} on the foe"
    )
  end

  defp creature_heal(%{zone: {world, instance}}, healer, target, spell4_id) do
    request = %{spell4_id: spell4_id, target_id: target, user_initiated: false}

    send(
      GenServer.whereis(Instance.via_tuple(world, instance)),
      {:creature_delayed_cast, healer, request}
    )
  end

  defp duel(%{zone: {world, instance} = zone, medic: medic}, opponent) do
    Instance.set_target(zone, medic, opponent)
    Instance.duel(zone, medic, :initiate)
    assert_receive {:sent, 2, :server_duel_challenge, _}, 2_000
    Instance.duel(zone, opponent, :accept)
    assert_receive {:sent, 1, :server_duel_countdown, _}, 2_000
    duel = Duels.duel_of(zone_state(zone).duels, medic)

    send(
      GenServer.whereis(Instance.via_tuple(world, instance)),
      {:duel_timer, duel.id, :countdown}
    )

    assert_receive {:sent, 1, :server_duel_start, _}, 2_000
  end

  # Who cast the field's damage at whom.
  defp damage_casts(packets) do
    for {:server_spell_start, bin} <- packets,
        %{spell4_id: @damage} = start <- [BezgelorWorld.Test.SpellPacketDecode.start(bin)],
        do: {start.caster_id, start.primary_target_id}
  end

  defp aura(ctx, guid, spell4_id), do: Enum.find(auras(ctx, guid), &(&1.spell4_id == spell4_id))

  defp auras(ctx, guid) do
    unit = zone_state(ctx.zone).player_info[guid] || creature(ctx.zone, guid)
    Map.values(Map.get(unit, :auras) || %{})
  end

  defp hurt(ctx, guid),
    do: :ok = Instance.update_creature(ctx.zone, guid, &put_in(&1.entity.health, div(@health, 2)))

  defp health(ctx, guid), do: creature(ctx.zone, guid).entity.health
end
