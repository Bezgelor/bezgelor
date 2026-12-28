defmodule BezgelorWorld.Spell.RunningOnEmptyZoneTest do
  @moduledoc """
  The Medic AMP Running on Empty (654, Spell4 58919): "While at 0 Actuators, your Shield Surge, Crisis
  Wave, and Rejuvenator have no Actuator cost. Shield Surge and Crisis Wave have a 5s cooldown instead"
  (text 534603).

  Its Proc row 141523 (trigger 103: an Actuator cost was paid) casts 60674 while Resource1 is at most 0
  (Prerequisite 38658). The five ModifySpell rows of 60674 hold under the same prerequisite: 146738,
  220579 and 220600 waive the cost, 220580 and 220581 are the cooldowns.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorDb.ActionSets
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.{Caster, SpellModification, Vital}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @character_id 77_654
  @pos {1000.0, 10.0, 1000.0}
  @running_on_empty 654
  # Puts Rejuvenator among the Medic's abilities.
  @rejuvenator_amp 675
  @core_damage 625
  @core_empower 60_803
  @buff 60_674

  @shield_surge 16_757
  @crisis_wave 25_579
  @rejuvenator 24_867
  @recharge 42_596
  @spells %{@shield_surge => 30_354, @crisis_wave => 41_382, @rejuvenator => 40_653}

  @actuator 18
  @actuators 6
  @focus 15
  # CastResult CasterVitalCostResource1.
  @no_actuators 0x33

  describe "each ModifySpell row alone" do
    # {row, the Spell4 it selects, the Actuator cost and cooldown it leaves at 0 Actuators}
    for {row, spell4, cost, cooldown} <- [
          {146_738, 30_354, 0, 0},
          {220_579, 41_382, 0, 0},
          {220_600, 40_653, 0, 30_000},
          {220_580, 30_354, 2, 5_000},
          {220_581, 41_382, 2, 5_000}
        ] do
      test "row #{row} on Spell4 #{spell4}" do
        row = unquote(row)
        spell4 = unquote(spell4)
        {:ok, base} = Store.get(:spells, spell4)

        assert SpellModification.row?(row)
        assert actuator_cost(spell4, unit(0.0, [{row, 1}])) == unquote(cost)
        assert SpellModification.apply(base, unit(0.0, [{row, 1}])).cooldown == unquote(cooldown)

        # Above 0 Actuators the row does not hold, before its aura is swept too.
        for left <- [0.5, 2.0] do
          assert actuator_cost(spell4, unit(left, [{row, 1}])) ==
                   actuator_cost(spell4, unit(left, []))

          assert SpellModification.apply(base, unit(left, [{row, 1}])) == base
        end

        # The other two abilities, and Gamma Rays, keep their cost and cooldown.
        for other <- [30_354, 41_382, 40_653, 29_874], other != spell4 do
          {:ok, other_base} = Store.get(:spells, other)
          assert SpellModification.apply(other_base, unit(0.0, [{row, 1}])) == other_base
          assert Vital.costs(other, unit(0.0, [{row, 1}])) == Vital.costs(other, unit(0.0, []))
        end
      end
    end
  end

  # The client folds every ModifySpell row of the player into the spell (0x1403d4210): Barrier's Tier 4 bonus
  # (87437) makes the next Crisis Wave instant and free, and row 220581 still gives it its cooldown.
  test "Barrier's free Crisis Wave has the cooldown at 0 Actuators, and none above" do
    for {actuators, cooldown} <- [{0.0, 5_000}, {2.0, 0}] do
      unit =
        Map.merge(unit(actuators, [{220_579, 1}, {220_581, 1}]), %{
          guid: 7,
          type: :player,
          position: @pos,
          rotation: {0.0, 0.0, 0.0},
          vitals: %{@actuators => actuators, @focus => 1_000.0},
          aura_caster_stacks: %{{87_437, 7} => 1}
        })

      request = %{spell4_id: 41_382, spell4_base_id: @crisis_wave, client_cast_id: 1}
      {caster, _actions} = Caster.cast(Caster.new(), request, unit, 0)

      assert [%{spell4: %{barrier_bonus: true, cast_time: 0} = spell4} = cast] =
               Map.values(caster.pending)

      assert spell4.cooldown == cooldown
      assert actuators(cast) in [nil, 0]
    end
  end

  describe "in a zone" do
    setup do
      {zone, world} = start_zone()

      base = %{
        ActionSets.empty_set()
        | slots: %{0 => @shield_surge, 1 => @crisis_wave, 2 => @rejuvenator},
          amps: [@rejuvenator_amp]
      }

      :ok =
        Persistence.save(@character_id, %{ActionSets.new_state() | sets: %{0 => base, 1 => base}})

      on_exit(fn -> Persistence.reset(@character_id) end)

      guid =
        enter_player(zone, @character_id, class: 4, level: 50, position: @pos, health: 1_000_000)

      # In combat, so that Actuators do not regenerate.
      foe = spawn_creature(world, ahead(@pos, 0.0, 10.0), health: 50_000_000, level: 50)
      :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
      :ok = Instance.creature_enter_combat(zone, foe, guid)
      eventually(fn -> MapSet.member?(zone_state(zone).players_in_combat, guid) end)

      {:ok, zone: zone, guid: guid}
    end

    test "spending the last Actuator starts it, and the abilities are cast at 0", ctx do
      amps(ctx, [@running_on_empty])

      # The cast that pays the last two is an ordinary one: its cost, no cooldown.
      ready(ctx, 2)
      cast = press(ctx, @crisis_wave, 1)
      assert actuators(cast) == 2
      assert cast.spell4.cooldown == 0

      eventually(
        fn -> has?(ctx, @buff) end,
        5_000,
        "no #{@buff} after the last Actuator was paid"
      )

      assert info(ctx).vitals[@actuators] == 0

      for {base, n, cooldown} <- [
            {@shield_surge, 2, 5_000},
            {@crisis_wave, 3, 5_000},
            {@rejuvenator, 4, 30_000}
          ] do
        ready(ctx, 0)
        assert has?(ctx, @buff), "the buff ended at 0 Actuators"
        pressed_at = System.monotonic_time(:millisecond)
        cast = press(ctx, base, n)
        assert cast, "#{base} was refused at 0 Actuators"
        assert actuators(cast) == 0

        until =
          eventually(
            fn -> info(ctx).caster.cooldowns[@spells[base]] end,
            5_000,
            "#{base} started no cooldown"
          )

        started_at = until - cooldown
        assert started_at >= pressed_at
        assert started_at <= System.monotonic_time(:millisecond)
        assert info(ctx).vitals[@actuators] == 0
        assert info(ctx).vitals[@focus] < 1_000, "#{base} still costs Focus"

        refute press(ctx, base, n + 10), "#{base} was cast again on its cooldown"
      end
    end

    # Recharge takes its Actuators with an effect row (228362: vital 18, -4), not with a cost.
    test "a Recharge that takes the last Actuators starts it too", ctx do
      amps(ctx, [@running_on_empty])
      ready(ctx, 2)
      cast(ctx.zone, ctx.guid, {:spell4, @recharge}, ctx.guid)

      eventually(
        fn -> has?(ctx, @buff) end,
        8_000,
        "no #{@buff} after Recharge took the last Actuators"
      )

      assert info(ctx).vitals[@actuators] == 0

      ready(ctx, 0)
      free = press(ctx, @shield_surge, 2)
      assert free, "Shield Surge was refused at 0 Actuators"
      assert actuators(free) == 0
      assert free.spell4.cooldown == 5_000
    end

    test "an Actuator back ends it: cost again, no cooldown", ctx do
      amps(ctx, [@running_on_empty])
      ready(ctx, 2)
      assert press(ctx, @crisis_wave, 1)

      eventually(
        fn -> has?(ctx, @buff) end,
        5_000,
        "no #{@buff} after the last Actuator was paid"
      )

      ready(ctx, 2)
      eventually(fn -> not has?(ctx, @buff) end, 5_000, "the buff outlived 0 Actuators")
      cast = press(ctx, @shield_surge, 2)
      assert actuators(cast) == 2
      assert cast.spell4.cooldown == 0
    end

    test "a spend that leaves an Actuator does not start it", ctx do
      amps(ctx, [@running_on_empty])
      ready(ctx, 3)
      assert press(ctx, @crisis_wave, 1)
      eventually(fn -> info(ctx).vitals[@actuators] == 1 end)
      Process.sleep(300)
      refute has?(ctx, @buff)

      refute press(ctx, @shield_surge, 2)
      assert_refused(ctx, @shield_surge, 2)
    end

    test "without the AMP the abilities are refused at 0 Actuators", ctx do
      ready(ctx, 2)
      assert press(ctx, @crisis_wave, 1)
      eventually(fn -> info(ctx).vitals[@actuators] == 0 end)
      Process.sleep(300)
      refute has?(ctx, @buff)

      for {base, n} <- [{@shield_surge, 2}, {@crisis_wave, 3}, {@rejuvenator, 4}] do
        ready(ctx, 0)
        refute press(ctx, base, n)
        assert_refused(ctx, base, n)
      end
    end

    test "a waived cost consumes no Actuator: Core Damage hears the paid cast only", ctx do
      amps(ctx, [@running_on_empty, @core_damage])
      ready(ctx, 2)
      assert press(ctx, @crisis_wave, 1)

      eventually(
        fn -> has?(ctx, @buff) and has?(ctx, @core_empower) end,
        5_000,
        "the paid cast set off no procs"
      )

      drop_aura(ctx, @core_empower)
      ready(ctx, 0)
      assert press(ctx, @shield_surge, 2)
      eventually(fn -> info(ctx).caster.cooldowns[30_354] end, 5_000, "the free cast never ran")
      Process.sleep(300)
      refute has?(ctx, @core_empower)
    end
  end

  defp unit(actuators, spell_mods),
    do: %{
      class: 4,
      vitals: %{@actuators => actuators},
      properties: %{},
      auras: [],
      spell_mods: spell_mods
    }

  defp actuator_cost(spell4, unit),
    do: Enum.find_value(Vital.costs(spell4, unit), &(&1.vital == @actuator && &1.amount))

  defp actuators(%{costs: costs}),
    do: Enum.find_value(costs, &(&1.vital == @actuator && &1.amount))

  defp amps(ctx, ids) do
    augments =
      for id <- ids do
        {:ok, %{spell4IdAugment: augment}} = Amps.get(id)
        augment
      end

    send(GenServer.whereis(via(ctx.zone)), {:spec_auras, ctx.guid, [], augments})

    eventually(
      fn -> Enum.all?(augments, &has?(ctx, &1)) end,
      5_000,
      "the AMPs' auras never landed"
    )
  end

  # `n` Actuators and 1000 Focus (no regeneration), nothing cast and no cooldown running.
  defp ready(ctx, n) do
    :sys.replace_state(via(ctx.zone), fn state ->
      state
      |> update_in(
        [:player_info, ctx.guid, :vitals],
        &Map.merge(&1, %{@actuators => n / 1, @focus => 1_000.0})
      )
      |> update_in(
        [:player_info, ctx.guid, :properties],
        &Map.merge(&1, %{107 => 0.0, 108 => 0.0})
      )
      |> put_in([:player_info, ctx.guid, :caster], Caster.new())
    end)
  end

  # Presses the ability; its pending cast, or nil when it was refused.
  defp press(ctx, base, n) do
    request = %{spell4_base_id: base, client_cast_id: n, target_id: ctx.guid}

    state =
      :sys.replace_state(via(ctx.zone), fn state ->
        {:noreply, state} = Instance.handle_cast({:cast_spell, ctx.guid, request}, state)
        state
      end)

    state.player_info[ctx.guid].caster.pending
    |> Map.values()
    |> Enum.find(&(&1.client_cast_id == n))
  end

  defp assert_refused(_ctx, base, n) do
    alias BezgelorProtocol.PacketReader

    assert_receive {:sent, @character_id, :server_spell_cast_result, payload}, 1_000
    assert {:ok, ^n, reader} = PacketReader.read_uint32(PacketReader.new(payload))
    spell4 = @spells[base]
    assert {:ok, ^spell4, reader} = PacketReader.read_bits(reader, 18)
    assert {:ok, @no_actuators, _reader} = PacketReader.read_bits(reader, 9)
  end

  defp drop_aura(ctx, spell4) do
    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(
        state.player_info[ctx.guid].auras,
        &Map.reject(&1, fn {_id, aura} -> aura.spell4_id == spell4 end)
      )
    end)
  end

  defp has?(ctx, spell4),
    do: Enum.any?(Map.values(Map.get(info(ctx), :auras, %{})), &(&1.spell4_id == spell4))

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.guid]
  defp via({world, instance}), do: Instance.via_tuple(world, instance)
end
