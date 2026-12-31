defmodule BezgelorWorld.Spell.DisorientCastTest do
  @moduledoc """
  A Disorient (CC state 11) stops no cast (`InterruptArmor.stops_cast?/1`): in the retail combat logs none of 42
  that landed alone on players (31) and their pets (11) interrupted, and an Engineer's 3 s channel went on through
  one. (12 more on players are only labelled a Disorient by the log: Crate Destruction's 72343 to 72346, a Blind,
  Subdue, Knockdown and Stun in the client's tables.) That it earns no Moment of Opportunity is derived from this.
  It still takes interrupt armor and is blocked by it. A Stun is the control: it stops them all.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, InterruptArmor, PlayerProperties}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @disorient 11
  @stun 0
  @vulnerability 9
  # "Tank Warrior - M1 - Disorient": one row, 10 s on its target, 1 interrupt armor.
  @disorient_spell 43_844
  # Dagun's Gnashing Teeth, a channel of 3.6 s.
  @gnashing_teeth 34_564
  # Mind Over Body (Esper, 1250 ms) and Charged Shot (Spellslinger), a charge.
  @mind_over_body 32_820
  @charged_shot_base 20_684
  # Kondovich's whirlwind, an ability that runs as an aura, and his Moment of Opportunity.
  @whirlwind 87_230
  @kondovich_moo 88_376

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))
  defp now, do: System.monotonic_time(:millisecond)

  defp esper(ctx, id),
    do: enter_player(ctx.zone, id, class: 3, level: 50, position: @pos, health: 50_000)

  defp foe(ctx, opts \\ []) do
    guid =
      spawn_creature(
        ctx.world_id,
        ahead(@pos, 0.0, 3.0),
        [level: 50, health: 50_000_000] ++ opts
      )

    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  defp channel(ctx, foe, target) do
    :sys.replace_state(via(ctx.zone), fn state ->
      unit = Instance.spell_world(state).unit.(foe)
      request = %{spell4_id: @gnashing_teeth, target_id: target, user_initiated: false}
      {caster, _actions} = Caster.cast(Caster.new(), request, unit, now())
      put_in(state.creature_casters[foe], caster)
    end)

    assert foe_casts?(ctx, foe), "the foe's channel did not start"
  end

  defp foe_casts?(ctx, foe), do: Caster.under_way?(zone_state(ctx.zone).creature_casters[foe])
  defp casts?(ctx, player), do: Caster.under_way?(zone_state(ctx.zone).player_info[player].caster)
  defp player?(ctx, guid), do: is_map_key(zone_state(ctx.zone).player_info, guid)

  defp states(ctx, guid) do
    unit =
      if player?(ctx, guid),
        do: zone_state(ctx.zone).player_info[guid],
        else: creature(ctx.zone, guid)

    for {_, %{cc_state: cc}} <- Map.get(unit, :auras) || %{}, do: cc
  end

  defp aura(by, spell4_id, fields) do
    Map.merge(
      %{
        effect_unique_id: System.unique_integer([:positive]),
        effect_id: 0,
        spell4_id: spell4_id,
        type: 4,
        caster_guid: by,
        duration: 2_000,
        persistence: []
      },
      fields
    )
  end

  # A state lands on `target` with the zone's own message for its impact.
  defp land(ctx, by, target, cc) do
    impact = if player?(ctx, by), do: :spell_impact, else: :creature_spell_impact
    action = {:apply_aura, target, aura(by, @disorient_spell, %{cc_state: cc})}
    send(via(ctx.zone), {impact, by, target, [action], nil})
    assert cc in states(ctx, target), "state #{cc} did not land"
  end

  test "it stops no cast, whatever the cast's crowd control row names; armor still blocks it" do
    assert [%{dataBits00: 11, dataBits03: 1, targetFlags: 2, durationTime: 10_000}] =
             Enum.filter(Store.get_spell4_effects(@disorient_spell), &(&1.effectType == 4))

    {:ok, teeth} = Store.get(:spells, @gnashing_teeth)

    rows = for %{id: id} <- Store.list(:spell4_cc_conditions), do: id
    assert 1 in rows and 14 in rows

    for row <- [0 | rows] do
      refute InterruptArmor.stops?(@disorient, %{teeth | caster_cc_conditions_id: row}),
             "row #{row}"
    end

    assert InterruptArmor.interrupt?(@disorient)
  end

  test "a player's Disorient spell leaves a creature its cast and disorients it; a Stun stops it",
       ctx do
    player = esper(ctx, 971)
    foe = foe(ctx)
    channel(ctx, foe, player)

    cast(ctx.zone, player, {:spell4, @disorient_spell}, foe)
    eventually(fn -> @disorient in states(ctx, foe) end, 2_000, "no Disorient on the foe")
    assert foe_casts?(ctx, foe), "the Disorient stopped the foe's cast"
    refute @vulnerability in states(ctx, foe)

    land(ctx, player, foe, @stun)
    refute foe_casts?(ctx, foe)
  end

  test "on a casting creature with interrupt armor it takes a point and is blocked", ctx do
    player = esper(ctx, 972)
    foe = foe(ctx, interrupt_armor: 2)
    channel(ctx, foe, player)

    cast(ctx.zone, player, {:spell4, @disorient_spell}, foe)
    armor = fn -> Map.get(creature(ctx.zone, foe), :interrupt_armor) end
    eventually(fn -> armor.() == 1 end, 2_000, "the Disorient took no interrupt armor")
    refute @disorient in states(ctx, foe), "it landed through the armor"
    assert foe_casts?(ctx, foe)
  end

  test "it leaves a player its cast and disorients it, and a Stun stops the cast", ctx do
    player = esper(ctx, 973)
    foe = foe(ctx)

    Instance.cast_spell(ctx.zone, player, %{
      spell4_id: @mind_over_body,
      target_id: foe,
      client_cast_id: 1
    })

    eventually(fn -> casts?(ctx, player) end, 1_000, "the player's cast did not start")
    land(ctx, foe, player, @disorient)
    assert casts?(ctx, player), "the Disorient stopped the player's cast"
    land(ctx, foe, player, @stun)
    refute casts?(ctx, player)
  end

  test "it leaves a player its charge (Charged Shot), and a Stun ends it" do
    unit = charging_unit()

    request = %{
      spell4_base_id: @charged_shot_base,
      client_cast_id: 5,
      confirm_cast: true,
      charge_key: :hold
    }

    {c, _} = Caster.cast(Caster.new(), request, unit, 0)
    assert map_size(c.thresholds) == 1

    assert {^c, []} = Caster.interrupt_controlled(c, 0x101, unit, 1_200, true, @disorient)
    {stopped, _} = Caster.interrupt_controlled(c, 0x101, unit, 1_200, true, @stun)
    assert stopped.thresholds == %{}
  end

  # An interrupt earns Kondovich's Moment of Opportunity from the whirlwind he runs as an aura, with no cast under way
  # (`Zone.CombatHooks.aura_interrupted/3`).
  test "it leaves a creature the ability it runs as an aura, and a Stun ends that", ctx do
    player = esper(ctx, 974)
    foe = foe(ctx)

    :ok =
      Instance.update_creature(ctx.zone, foe, fn c ->
        flags = Map.put(Map.get(c, :script_flags) || %{}, :moo_spell, @kondovich_moo)
        Map.put(c, :script_flags, flags)
      end)

    :sys.replace_state(via(ctx.zone), &put_in(&1.creature_casters[foe], Caster.new()))
    whirlwind = aura(foe, @whirlwind, %{type: 26, duration: 60_000})
    send(via(ctx.zone), {:creature_spell_impact, foe, foe, [{:apply_aura, foe, whirlwind}], nil})

    whirls? = fn ->
      Enum.any?(Map.values(creature(ctx.zone, foe).auras), &(&1.spell4_id == @whirlwind))
    end

    assert whirls?.(), "the whirlwind did not start"

    # (a Moment of Opportunity executes a moment after the interrupt)
    land(ctx, player, foe, @disorient)
    Process.sleep(500)
    assert whirls?.(), "the Disorient ended the whirlwind"
    refute @vulnerability in states(ctx, foe), "the Disorient earned a Moment of Opportunity"

    land(ctx, player, foe, @stun)
    eventually(fn -> @vulnerability in states(ctx, foe) end, 2_000, "no Moment of Opportunity")
  end

  defp charging_unit do
    %{
      guid: 1,
      type: :player,
      entity_type: 20,
      faction: 166,
      alive?: true,
      position: {100.0, 0.0, 100.0},
      rotation: {1.5, 0.0, 0.0},
      hit_radius: 1.0,
      health: 600,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(7, 10),
      class: 7,
      level: 10,
      vitals: %{9 => 100.0, 15 => 100.0},
      abilities: [],
      action_set: [],
      auras: []
    }
  end
end
