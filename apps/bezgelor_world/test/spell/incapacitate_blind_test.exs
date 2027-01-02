defmodule BezgelorWorld.Spell.IncapacitateBlindTest do
  @moduledoc """
  Incapacitate at its displayed Tier 8 (tier index 9, Spell4 55085; GitHub #2911), text 508511: "If foes are
  casting, apply a Blind". The Esper's On Start passive (75261) holds the Proc row 194025: on interrupting a
  foe (trigger 206) it casts "Incapacitate - Blind" (57712) at that foe while the foe is under 55085
  (prerequisite 33697), at most once a second. The passive comes from entering the zone, and the interrupt from
  the ability's own Subdue.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, Caster, DamageCalculator}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @esper 3
  @on_start 75_261
  @blind_row 194_025
  @incapacitate 19_355
  @tier_8 55_085
  @blind 57_712
  @cc_blind 15
  @cc_subdue 24

  # "Dagun (Packleader) - Gnashing Teeth": a channel of 3.6 s.
  @gnashing_teeth 34_564
  # Mind Over Body (Esper, 1250 ms cast) and Gate's stun (Spellslinger).
  @mind_over_body 32_820
  @gate_stun 30_436

  # A plain damage row: 4 a level.
  @hit %{
    effectType: 8,
    damageType: 1,
    dataBits00: 1_065_353_216,
    parameterType00: 10,
    parameterValue00: 4.0
  }

  setup do
    # The class passives are off in the tests' config; this one is about the Esper's.
    before = Application.get_env(:bezgelor_world, :innate_passives)
    Application.put_env(:bezgelor_world, :innate_passives, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :innate_passives, before) end)

    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))
  defp now, do: System.monotonic_time(:millisecond)

  defp esper(ctx) do
    guid = enter_player(ctx.zone, 971, class: @esper, level: 50, position: @pos, health: 50_000)

    eventually(
      fn -> Enum.any?(player_auras(ctx, guid), &(&1.effect_id == @blind_row)) end,
      3_000,
      "the Esper's On Start passive never put row #{@blind_row} on"
    )

    guid
  end

  defp foe(ctx, opts \\ []) do
    guid =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), [level: 50, health: 50_000_000] ++ opts)

    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  # The creature's channel is under way in the zone.
  defp channel(ctx, foe, target) do
    :sys.replace_state(via(ctx.zone), fn state ->
      unit = Instance.spell_world(state).unit.(foe)
      request = %{spell4_id: @gnashing_teeth, target_id: target, user_initiated: false}
      {caster, _actions} = Caster.cast(Caster.new(), request, unit, now())
      put_in(state.creature_casters[foe], caster)
    end)

    assert channelling?(ctx, foe), "the foe's channel did not start"
  end

  defp channelling?(ctx, foe), do: Caster.under_way?(zone_state(ctx.zone).creature_casters[foe])

  defp player_auras(ctx, guid),
    do: Map.values(Map.get(zone_state(ctx.zone).player_info[guid], :auras) || %{})

  defp foe_auras(ctx, foe), do: Map.values(Map.get(creature(ctx.zone, foe), :auras) || %{})

  defp state_of(auras, spell4, cc),
    do: Enum.find(auras, &(&1.spell4_id == spell4 and &1[:cc_state] == cc))

  # Incapacitate at `tier` (the tables' index) hits the foe; returns the foe's auras once it has.
  defp incapacitate(ctx, esper, foe, tier \\ 9) do
    health = creature(ctx.zone, foe).entity.health
    cast_incapacitate(ctx, esper, foe, tier)

    eventually(
      fn -> creature(ctx.zone, foe).entity.health < health end,
      3_000,
      "Incapacitate did not hit the foe"
    )

    # The hit and the cast it sets off are both handled by now.
    Process.sleep(300)
    foe_auras(ctx, foe)
  end

  defp cast_incapacitate(ctx, esper, foe, tier) do
    Instance.cast_spell(ctx.zone, esper, %{
      spell4_base_id: @incapacitate,
      tier: tier,
      target_id: foe,
      client_cast_id: 1
    })
  end

  defp crowd_control(caster, spell4, cc) do
    %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 0,
      spell4_id: spell4,
      type: 4,
      cc_state: cc,
      caster_guid: caster,
      duration: 2_000,
      persistence: []
    }
  end

  defp land_from_creature(ctx, creature, target, aura) do
    landed = [{:apply_aura, target, aura}]
    send(via(ctx.zone), {:creature_spell_impact, creature, target, landed, nil})
  end

  # The aura the client's row of `spell4` puts on `target`.
  defp blind_aura(ctx, caster, target, spell4) do
    {:ok, spell} = Store.get(:spells, spell4)
    row = Enum.find(Store.get_spell4_effects(spell4), &(&1.dataBits00 == @cc_blind))
    target = %{unit: unit(ctx, target), effects: []}
    id = System.unique_integer([:positive])

    {_, [{:apply_aura, _, aura}], []} =
      AuraEffects.apply(row, id, target, 0, spell, unit(ctx, caster), {[target], [], []})

    aura
  end

  defp unit(ctx, guid), do: Instance.spell_world(zone_state(ctx.zone)).unit.(guid)

  # Is a hit of `attacker` on `victim`, as the zone has the two now, deflected at a roll of 15%? Above the
  # usual Deflect Chance of either (5%), below it with a Blind's 20%.
  defp deflected?(ctx, attacker, victim) do
    world = Instance.spell_world(zone_state(ctx.zone))

    random = fn
      1, 10_000 -> 1_500
      low, _high -> low
    end

    DamageCalculator.calculate(world.unit.(attacker), world.unit.(victim), @hit, random: random) ==
      :deflect
  end

  defp land(ctx, player, target, aura),
    do: send(via(ctx.zone), {:spell_impact, player, target, [{:apply_aura, target, aura}], nil})

  test "the client's rows: the passive's Blind on an interrupt, for a foe under Tier 8 Incapacitate" do
    assert {:ok, %{id: @tier_8}} = Store.get_spell4_for_tier(@incapacitate, 9)

    assert %{
             dataBits00: 206,
             dataBits01: @blind,
             dataBits03: 12,
             dataBits04: 1_000,
             dataBits05: 1,
             dataBits06: 33_697
           } =
             Enum.find(Store.get_spell4_effects(@on_start), &(&1.id == @blind_row))

    assert {:ok, %{prerequisiteTypeId0: 50, prerequisiteComparisonId0: 1, value0: @tier_8}} =
             Store.get_prerequisite(33_697)

    assert [%{effectType: 4, dataBits00: @cc_blind, durationTime: 1_750}] =
             Store.get_spell4_effects(@blind)
  end

  test "a foe that Tier 8 Incapacitate interrupts is Blinded by the Esper for 1.75 s", ctx do
    esper = esper(ctx)
    foe = foe(ctx)
    channel(ctx, foe, esper)

    cast_incapacitate(ctx, esper, foe, 9)

    # Watched for from the cast on: the damage lands half a second after the Subdue, when much of the Blind is over.
    blind =
      eventually(
        fn -> state_of(foe_auras(ctx, foe), @blind, @cc_blind) end,
        3_000,
        "no Blind (#{@blind}) on the interrupted foe"
      )

    assert %{duration: 1_750, caster_guid: ^esper} = blind
    refute channelling?(ctx, foe)
    assert state_of(foe_auras(ctx, foe), @tier_8, @cc_subdue), "no Subdue on the foe"
  end

  test "the Blinded foe's attacks are deflected 20% more often, until the Blind ends", ctx do
    esper = esper(ctx)
    foe = foe(ctx)
    refute deflected?(ctx, foe, esper)
    channel(ctx, foe, esper)
    cast_incapacitate(ctx, esper, foe, 9)

    # Read in one snapshot of the zone: the Blind lasts 1.75 s.
    eventually(
      fn -> deflected?(ctx, foe, esper) end,
      3_000,
      "the foe Tier 8 Incapacitate interrupted lost no Hit Chance"
    )

    eventually(
      fn -> state_of(foe_auras(ctx, foe), @blind, @cc_blind) == nil end,
      4_000,
      "the Blind did not end"
    )

    refute deflected?(ctx, foe, esper), "the foe is still Blinded after its Blind ended"
  end

  test "a Blinded player's attacks are deflected 20% more often, until the Blind ends", ctx do
    esper = esper(ctx)
    foe = foe(ctx)
    refute deflected?(ctx, esper, foe)
    land_from_creature(ctx, foe, esper, blind_aura(ctx, foe, esper, @blind))

    eventually(
      fn -> deflected?(ctx, esper, foe) end,
      1_500,
      "the Blinded player lost no Hit Chance"
    )

    eventually(
      fn -> state_of(player_auras(ctx, esper), @blind, @cc_blind) == nil end,
      4_000,
      "the Blind did not end"
    )

    refute deflected?(ctx, esper, foe), "the player is still Blinded after the Blind ended"
  end

  test "a foe's damage over time cast before its Blind is deflected while it is Blinded", ctx do
    esper = esper(ctx)
    foe = foe(ctx)
    caster = unit(ctx, foe)

    # Every tick is deflected under a Blind of 100% (36229, 15 s).
    land(ctx, esper, foe, blind_aura(ctx, esper, foe, 36_229))

    eventually(
      fn -> state_of(foe_auras(ctx, foe), 36_229, @cc_blind) end,
      1_500,
      "no Blind on the foe"
    )

    health = fn -> zone_state(ctx.zone).entities[esper].health end
    before = health.()

    land_from_creature(ctx, foe, esper, %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 0,
      spell4_id: @gnashing_teeth,
      type: 8,
      caster_guid: foe,
      duration: 20_000,
      persistence: [],
      periodic: %{tick_ms: 200, effect: @hit, spell4: %{id: @gnashing_teeth}, caster: caster}
    })

    eventually(
      fn -> Enum.any?(player_auras(ctx, esper), &(&1[:periodic][:tick_ms] == 200)) end,
      1_500,
      "the damage over time is not on the player"
    )

    Process.sleep(1_500)
    assert health.() >= before, "a tick of a caster with no Hit Chance landed"

    # The Blind taken off, the same aura hurts.
    :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :auras, %{}))
    eventually(fn -> health.() < before end, 3_000, "the ticks never landed without the Blind")
  end

  test "one cast that interrupts two foes Blinds one: the row fires once a second for the Esper",
       ctx do
    esper = esper(ctx)
    foes = [foe(ctx), foe(ctx)]
    for foe <- foes, do: channel(ctx, foe, esper)

    blinded? = &(state_of(foe_auras(ctx, &1), @blind, @cc_blind) != nil)
    cast_incapacitate(ctx, esper, hd(foes), 9)

    first =
      eventually(
        fn -> Enum.find(foes, blinded?) end,
        3_000,
        "neither of the two interrupted foes is Blinded"
      )

    # Both Subdues land with the same execution, so a second Blind would be there by now.
    Process.sleep(200)
    [other] = foes -- [first]

    for foe <- foes do
      refute channelling?(ctx, foe), "foe #{foe} was not interrupted"
      assert state_of(foe_auras(ctx, foe), @tier_8, @cc_subdue), "no Subdue on foe #{foe}"
    end

    refute blinded?.(other), "both of the two interrupted foes are Blinded, not one"

    # The window is over: the other foe, interrupted again, is Blinded.
    Process.sleep(1_000)
    channel(ctx, other, esper)
    land(ctx, esper, other, crowd_control(esper, @tier_8, @cc_subdue))

    eventually(
      fn -> state_of(foe_auras(ctx, other), @blind, @cc_blind) end,
      1_500,
      "no Blind (#{@blind}) on the other foe after the window"
    )
  end

  test "a foe that never cast is Subdued, not Blinded", ctx do
    esper = esper(ctx)
    foe = foe(ctx)
    refute Map.has_key?(zone_state(ctx.zone).creature_casters, foe)

    auras = incapacitate(ctx, esper, foe)

    assert state_of(auras, @tier_8, @cc_subdue), "no Subdue on the foe"
    refute state_of(auras, @blind, @cc_blind), "a Blind (#{@blind}) on a foe that never cast"
  end

  test "a foe with no cast under way is Subdued, not Blinded", ctx do
    esper = esper(ctx)
    foe = foe(ctx)
    # A creature that has cast before keeps its caster, with nothing going.
    :sys.replace_state(via(ctx.zone), &put_in(&1.creature_casters[foe], Caster.new()))
    refute channelling?(ctx, foe)

    auras = incapacitate(ctx, esper, foe)

    assert state_of(auras, @tier_8, @cc_subdue), "no Subdue on the foe"

    refute state_of(auras, @blind, @cc_blind),
           "a Blind (#{@blind}) on a foe with no cast under way"
  end

  test "a Subdue that Interrupt Armor blocks Blinds no one", ctx do
    esper = esper(ctx)
    foe = foe(ctx, interrupt_armor: 3)
    channel(ctx, foe, esper)

    auras = incapacitate(ctx, esper, foe)

    refute state_of(auras, @blind, @cc_blind), "a Blind (#{@blind}) through Interrupt Armor"
    refute state_of(auras, @tier_8, @cc_subdue), "the Subdue got through Interrupt Armor"
    assert channelling?(ctx, foe), "the foe's channel stopped despite its Interrupt Armor"
  end

  test "the tier below interrupts without a Blind", ctx do
    {:ok, %{id: below}} = Store.get_spell4_for_tier(@incapacitate, 8)
    esper = esper(ctx)
    foe = foe(ctx)
    channel(ctx, foe, esper)

    auras = incapacitate(ctx, esper, foe, 8)

    refute channelling?(ctx, foe)
    assert state_of(auras, below, @cc_subdue)
    refute state_of(auras, @blind, @cc_blind)
  end

  test "another spell's interrupt does not Blind", ctx do
    esper = esper(ctx)
    foe = foe(ctx)
    channel(ctx, foe, esper)
    land(ctx, esper, foe, crowd_control(esper, @gate_stun, 0))

    eventually(fn -> not channelling?(ctx, foe) end, 2_000, "the stun did not stop the channel")
    Process.sleep(300)
    refute state_of(foe_auras(ctx, foe), @blind, @cc_blind)
  end

  test "an enemy player in a PvP match whose cast it interrupts is Blinded too", ctx do
    esper = esper(ctx)

    other =
      enter_player(ctx.zone, 972,
        class: @esper,
        level: 50,
        position: ahead(@pos, 0.0, 3.0),
        faction: 167,
        health: 50_000
      )

    # Outside a match or a duel the two cannot attack each other, and the Blind finds no target.
    Instance.pvp(
      ctx.zone,
      {:setup,
       %{
         match_id: ctx.world_id,
         map_id: 27,
         world_id: ctx.world_id,
         teams: %{971 => 0, 972 => 1},
         names: %{971 => "Esper", 972 => "Other"},
         prep_ms: 1_000,
         match_ms: 60_000,
         wave_ms: 60_000
       }}
    )

    Instance.pvp(ctx.zone, {:state, :in_progress})

    :sys.replace_state(via(ctx.zone), fn state ->
      unit = Instance.spell_world(state).unit.(other)

      {caster, _actions} =
        Caster.cast(Caster.new(), %{spell4_id: @mind_over_body, target_id: other}, unit, now())

      put_in(state.player_info[other].caster, caster)
    end)

    assert Caster.under_way?(zone_state(ctx.zone).player_info[other].caster),
           "the other player's cast did not start"

    land(ctx, esper, other, crowd_control(esper, @tier_8, @cc_subdue))

    eventually(
      fn -> state_of(player_auras(ctx, other), @blind, @cc_blind) end,
      1_500,
      "no Blind (#{@blind}) on the interrupted player"
    )
  end
end
