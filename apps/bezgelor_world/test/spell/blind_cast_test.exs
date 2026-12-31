defmodule BezgelorWorld.Spell.BlindCastTest do
  @moduledoc """
  A Blind stops only a cast whose Spell4CCConditions row names the Blind (`InterruptArmor.stops?/2`): in the retail
  combat logs its only interrupts were of Skash's Moldwood Essence Siphon (63491, row 14), and blinded creatures and
  players cast on under every other row. A Stun is the control: it stops them all.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, Caster, InterruptArmor, PlayerProperties}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @blind 15
  @stun 0
  @vulnerability 9
  # Dagun's Gnashing Teeth (row 1, a channel of 3.6 s) and Skash's Moldwood Essence Siphon (row 14, 10 s).
  @gnashing_teeth 34_564
  @siphon 63_491
  # Mind Over Body (Esper, row 1, 1250 ms).
  @mind_over_body 32_820
  # Kondovich's whirlwind and his Moment of Opportunity.
  @whirlwind 87_230
  @kondovich_moo 88_376
  # Engineer - Obstruct Vision, the Blind of the logs.
  @obstruct_vision 51_613

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))
  defp now, do: System.monotonic_time(:millisecond)

  defp foe(ctx) do
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), level: 50, health: 50_000_000)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  defp channel(ctx, foe, spell4, target) do
    :sys.replace_state(via(ctx.zone), fn state ->
      unit = Instance.spell_world(state).unit.(foe)
      request = %{spell4_id: spell4, target_id: target, user_initiated: false}
      {caster, _actions} = Caster.cast(Caster.new(), request, unit, now())
      put_in(state.creature_casters[foe], caster)
    end)

    assert foe_casts?(ctx, foe), "the foe's channel did not start"
  end

  defp foe_casts?(ctx, foe), do: Caster.under_way?(zone_state(ctx.zone).creature_casters[foe])
  defp casts?(ctx, player), do: Caster.under_way?(zone_state(ctx.zone).player_info[player].caster)

  defp land(ctx, by, target, cc, duration \\ 2_000) do
    aura = %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 0,
      spell4_id: @obstruct_vision,
      type: 4,
      cc_state: cc,
      caster_guid: by,
      duration: duration,
      persistence: []
    }

    # (a creature's impact on a player has its own message)
    impact = if player?(ctx, by), do: :spell_impact, else: :creature_spell_impact
    send(via(ctx.zone), {impact, by, target, [{:apply_aura, target, aura}], nil})
    assert cc in states(ctx, target), "state #{cc} did not land"
  end

  defp player?(ctx, guid), do: is_map_key(zone_state(ctx.zone).player_info, guid)

  defp states(ctx, guid) do
    unit =
      if player?(ctx, guid),
        do: zone_state(ctx.zone).player_info[guid],
        else: creature(ctx.zone, guid)

    for {_, %{cc_state: cc}} <- Map.get(unit, :auras) || %{}, do: cc
  end

  # The state of an instant row, as `Spell.AuraEffects` gives it to the zone.
  defp land_instant(ctx, by, target, cc) do
    send(via(ctx.zone), {:spell_impact, by, target, instant(cc, unit(target, :creature)), nil})
    zone_state(ctx.zone)
  end

  defp unit(guid, type) do
    %{
      guid: guid,
      type: type,
      entity_type: if(type == :player, do: 20, else: 0),
      faction: if(type == :player, do: 166, else: 171),
      level: 50,
      alive?: true,
      health: 100
    }
  end

  defp instant(cc, unit) do
    row = %{effectType: 4, dataBits00: cc, dataBits03: 1, durationTime: 0, targetFlags: 2}
    target = %{unit: unit, flags: 2, effects: []}
    spell4 = %{id: @obstruct_vision}

    {_, actions, _} =
      AuraEffects.apply(row, 7, target, 0, spell4, unit(1, :player), {[target], [], []})

    actions
  end

  test "the client's rows: only row 14 names the Blind" do
    {:ok, siphon} = Store.get(:spells, @siphon)
    {:ok, teeth} = Store.get(:spells, @gnashing_teeth)
    assert {siphon.caster_cc_conditions_id, teeth.caster_cc_conditions_id} == {14, 1}
    assert InterruptArmor.stops?(@blind, siphon)
    refute InterruptArmor.stops?(@blind, teeth)
    refute InterruptArmor.stops?(@blind, %{teeth | caster_cc_conditions_id: 0})
    # (no row names the Interrupt here, and it stops the cast all the same)
    assert InterruptArmor.stops?(22, teeth) and InterruptArmor.stops?(nil, teeth)
    # (nor does any name the Pushback, which stops none)
    refute InterruptArmor.stops?(17, teeth) or InterruptArmor.stops?(17, siphon)
  end

  for {how, land} <- [{"lasting", :land}, {"instant", :land_instant}] do
    test "with a #{how} row, a Blind leaves a creature its cast, and a Stun stops it", ctx do
      player = enter_player(ctx.zone, 981, class: 3, level: 50, position: @pos, health: 50_000)
      foe = foe(ctx)
      channel(ctx, foe, @gnashing_teeth, player)

      hit(unquote(land), ctx, player, foe, @blind)
      assert foe_casts?(ctx, foe), "the Blind stopped the foe's cast"

      hit(unquote(land), ctx, player, foe, @stun)
      refute foe_casts?(ctx, foe)
    end

    test "with a #{how} row, a Blind stops Skash's siphon, whose row names it", ctx do
      player = enter_player(ctx.zone, 982, class: 3, level: 50, position: @pos, health: 50_000)
      foe = foe(ctx)
      channel(ctx, foe, @siphon, player)

      hit(unquote(land), ctx, player, foe, @blind)
      refute foe_casts?(ctx, foe), "the siphon went on under the Blind"
    end
  end

  defp hit(:land, ctx, by, target, cc), do: land(ctx, by, target, cc)
  defp hit(:land_instant, ctx, by, target, cc), do: land_instant(ctx, by, target, cc)

  # Kondovich's Security Sweep runs as an aura (87230), with no cast under way between its ticks; his own Moment of
  # Opportunity (88376) takes it off, and any interrupt earns it (`Zone.CombatHooks.aura_interrupted/3`).
  test "a Blind leaves a creature the ability it runs as an aura, and a Stun ends it", ctx do
    player = enter_player(ctx.zone, 984, class: 3, level: 50, position: @pos, health: 50_000)
    foe = foe(ctx)

    :ok =
      Instance.update_creature(ctx.zone, foe, fn c ->
        flags = Map.put(Map.get(c, :script_flags) || %{}, :moo_spell, @kondovich_moo)
        Map.put(c, :script_flags, flags)
      end)

    :sys.replace_state(via(ctx.zone), &put_in(&1.creature_casters[foe], Caster.new()))

    whirlwind = %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 0,
      spell4_id: @whirlwind,
      type: 26,
      caster_guid: foe,
      duration: 60_000,
      persistence: []
    }

    send(
      via(ctx.zone),
      {:creature_spell_impact, foe, foe, [{:apply_aura, foe, whirlwind}], nil}
    )

    assert whirls?(ctx, foe), "the whirlwind did not start"

    # (a Moment of Opportunity executes a moment after the interrupt)
    land(ctx, player, foe, @blind)
    Process.sleep(500)
    assert whirls?(ctx, foe), "the Blind ended the whirlwind"
    refute @vulnerability in states(ctx, foe), "the Blind earned a Moment of Opportunity"

    land(ctx, player, foe, @stun)
    eventually(fn -> not whirls?(ctx, foe) end, 2_000, "the Stun did not end the whirlwind")
    eventually(fn -> @vulnerability in states(ctx, foe) end, 2_000, "no Moment of Opportunity")
  end

  defp whirls?(ctx, foe),
    do: Enum.any?(Map.values(creature(ctx.zone, foe).auras), &(&1.spell4_id == @whirlwind))

  test "a Blind leaves a player its cast, and a Stun stops it", ctx do
    player = enter_player(ctx.zone, 983, class: 3, level: 50, position: @pos, health: 50_000)
    foe = foe(ctx)

    Instance.cast_spell(ctx.zone, player, %{
      spell4_id: @mind_over_body,
      target_id: foe,
      client_cast_id: 1
    })

    eventually(fn -> casts?(ctx, player) end, 1_000, "the player's cast did not start")
    land(ctx, foe, player, @blind)
    assert casts?(ctx, player), "the Blind stopped the player's cast"
    land(ctx, foe, player, @stun)
    refute casts?(ctx, player)
  end

  test "a Blind leaves a player its charge (Charged Shot), and a Stun ends it" do
    unit = Map.merge(unit(1, :player), charging_unit())
    request = %{spell4_base_id: 20_684, client_cast_id: 5, confirm_cast: true, charge_key: :hold}
    {c, _} = Caster.cast(Caster.new(), request, unit, 0)
    assert map_size(c.thresholds) == 1

    assert {^c, []} = Caster.interrupt_controlled(c, 0x101, unit, 1_200, true, @blind)
    {stopped, _} = Caster.interrupt_controlled(c, 0x101, unit, 1_200, true, @stun)
    assert stopped.thresholds == %{}
  end

  defp charging_unit do
    %{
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

  test "a Blind still takes interrupt armor and is blocked by it" do
    armored = Map.put(unit(2, :creature), :interrupt_armor, 2)
    assert [{:interrupt_armor_hit, 2, 1, @obstruct_vision, @blind, 1}] = instant(@blind, armored)
  end
end
