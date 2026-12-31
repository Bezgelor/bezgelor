defmodule BezgelorWorld.Combat.AmpCombatProcsTest do
  @moduledoc """
  AMPs that act "Upon entering combat" (Proc trigger 57, `Spell.Procs` `@combat_amps`), in a real zone
  instance: the AMP's augment spell is put on the player as `Zone.SpecHooks` puts it, a creature's
  swing (Ice Yeti Swing 3941, through the zone's impact path as `GlanceProcsTest` does) puts the
  player in combat, and the AMP's spell lands. Out of combat nothing happens.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.{DamageCalculator, Procs, Unit, Vital}
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @medic 4
  @spellslinger 7

  # Regenerator (Medic AMP 711): augment 58977, row 141587 casts the heal over time 60791, which lasts
  # while in combat (903) ("Restores 100% health every ?s while in combat").
  @regenerator 711
  @regenerator_hot 60_791
  # Locked and Loaded (Spellslinger AMP 278): augment 57143, row 138264 casts the proxy 79154 ("Upon
  # entering combat, and every ?s thereafter while in combat, grant an Empower").
  @locked_and_loaded 278
  @locked_proxy 79_154

  # Attrition (Medic AMP 765): augment 59032, row 141648 casts the counter 60755 unless it is already on
  # (31395). The counter's one row (147079: delayTime and tickTime 60 s, while in combat, 903) casts the
  # buff 60756, whose row 147080 restores 20 Focus every second for 10 s.
  @attrition 765
  @attrition_counter 60_755
  @attrition_buff 60_756
  @focus 15

  @yeti_swing 3_941
  @yeti_damage_effect 42_521

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp holder(ctx, id, amp, class) do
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
  defp in_combat?(ctx, player), do: MapSet.member?(zone_state(ctx.zone).players_in_combat, player)

  defp attacker(ctx) do
    {world_id, _instance} = ctx.zone
    guid = spawn_creature(world_id, ahead(@pos, 0.0, 2.0), level: 50)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  # One Ice Yeti Swing from `attacker` on `defender` through the zone's impact path: the player is on the
  # creature's threat list and in combat from the next creature tick.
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

  test "the combat AMPs listen for entering combat; Ardor does not" do
    for {amp, row} <- [
          {@regenerator, 141_587},
          {@locked_and_loaded, 138_264},
          {765, 141_648},
          {265, 209_903},
          {240, 148_118}
        ] do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      assert Procs.listens?(%{spell4_id: augment, effect_id: row, proc: %{trigger: 57}}), "AMP #{amp} does not listen"
    end

    refute Procs.listens?(%{spell4_id: 22_826, effect_id: 36_028, proc: %{trigger: 57}})
  end

  test "Regenerator: entering combat starts the heal over time", ctx do
    player = holder(ctx, 1001, @regenerator, @medic)
    refute has?(ctx, player, @regenerator_hot)

    land_hit(ctx, attacker(ctx), player)
    eventually(fn -> in_combat?(ctx, player) end, 3_000, "the player never entered combat")

    eventually(
      fn -> has?(ctx, player, @regenerator_hot) end,
      3_000,
      "no heal over time (#{@regenerator_hot}) on entering combat; the player's auras: #{inspect(ids(ctx, player))}"
    )
  end

  test "Locked and Loaded: entering combat starts the Empower proxy", ctx do
    player = holder(ctx, 1002, @locked_and_loaded, @spellslinger)
    land_hit(ctx, attacker(ctx), player)
    eventually(fn -> in_combat?(ctx, player) end, 3_000, "the player never entered combat")

    eventually(
      fn -> has?(ctx, player, @locked_proxy) end,
      3_000,
      "no Locked and Loaded proxy (#{@locked_proxy}); the player's auras: #{inspect(ids(ctx, player))}"
    )
  end

  test "out of combat nothing comes", ctx do
    player = holder(ctx, 1003, @regenerator, @medic)
    Process.sleep(600)
    refute in_combat?(ctx, player)
    refute has?(ctx, player, @regenerator_hot), "the heal over time came out of combat"
  end

  describe "Attrition: \"While remaining in combat for 60 s you restore 20 focus every 1 s for 10 s\"" do
    test "the counter starts with the fight, and its buff comes one minute on, then every minute",
         ctx do
      player = holder(ctx, 1005, @attrition, @medic)
      assert rows(ctx, player, @attrition_counter) == []

      counter = enter_combat(ctx, attacker(ctx), player)
      assert counter.next_tick_at - counter.applied_at == 60_000
      refute has?(ctx, player, @attrition_buff), "the buff came before the minute was up"

      set_focus(ctx, player, 0)
      due = make_due(ctx, player)

      eventually(
        fn -> has?(ctx, player, @attrition_buff) end,
        3_000,
        "no Attrition buff (#{@attrition_buff}) when the minute was up; the player's auras: #{inspect(ids(ctx, player))}"
      )

      assert [%{next_tick_at: next}] = rows(ctx, player, @attrition_counter)
      assert next - due == 60_000

      # 20 a second and nothing else (its regeneration is off), from 1 s to 11 s after the buff lands: 11 times (14 of 14
      # in the logs), 220 in all.
      eventually(
        fn -> not has?(ctx, player, @attrition_buff) end,
        14_000,
        "the buff did not end after 11 s"
      )

      assert_in_delta focus(ctx, player), 220, 0.01
    end

    test "more hits in the same fight keep the one counter and its due time", ctx do
      player = holder(ctx, 1006, @attrition, @medic)
      foe = attacker(ctx)
      %{effect_unique_id: id, next_tick_at: due} = enter_combat(ctx, foe, player)

      for _ <- 1..4 do
        land_hit(ctx, foe, player)
        Process.sleep(300)
      end

      assert [%{effect_unique_id: ^id, next_tick_at: ^due}] =
               rows(ctx, player, @attrition_counter)
    end

    test "leaving combat ends the counter, and the next fight starts one new minute", ctx do
      player = holder(ctx, 1007, @attrition, @medic)
      foe = attacker(ctx)
      first = enter_combat(ctx, foe, player)

      leave_combat(ctx, foe, player)

      eventually(
        fn -> not has?(ctx, player, @attrition_counter) end,
        3_000,
        "the counter ran on out of combat"
      )

      Process.sleep(600)
      refute has?(ctx, player, @attrition_counter), "a counter started out of combat"

      second = enter_combat(ctx, attacker(ctx), player)
      assert second.effect_unique_id != first.effect_unique_id
      assert second.next_tick_at - second.applied_at == 60_000
      assert second.next_tick_at > first.next_tick_at
      refute has?(ctx, player, @attrition_buff)
    end

    test "without the AMP no counter starts", ctx do
      player = holder(ctx, 1008, nil, @medic)
      land_hit(ctx, attacker(ctx), player)
      eventually(fn -> in_combat?(ctx, player) end, 3_000, "the player never entered combat")
      Process.sleep(600)
      refute has?(ctx, player, @attrition_counter)
    end

    # (its aura is on at once; before, the whole spell was held for the delay and then waited a tick as well)
    test "another AMP's delayed row waits for its delay, once", ctx do
      player = holder(ctx, 1009, @regenerator, @medic)
      land_hit(ctx, attacker(ctx), player)
      eventually(fn -> in_combat?(ctx, player) end, 3_000, "the player never entered combat")
      eventually(fn -> has?(ctx, player, @regenerator_hot) end, 2_000, "no heal over time on entering combat")

      assert [%{applied_at: landed, next_tick_at: first}] = rows(ctx, player, @regenerator_hot)
      assert first - landed == 3_000
    end
  end

  defp rows(ctx, player, spell4),
    do: auras(ctx, player) |> Map.values() |> Enum.filter(&(&1.spell4_id == spell4))

  # A hit from `foe` puts `player` in combat; returns the one Attrition counter that starts.
  defp enter_combat(ctx, foe, player) do
    land_hit(ctx, foe, player)
    eventually(fn -> in_combat?(ctx, player) end, 3_000, "the player never entered combat")

    eventually(
      fn -> has?(ctx, player, @attrition_counter) end,
      3_000,
      "no Attrition counter (#{@attrition_counter}) on entering combat; the player's auras: #{inspect(ids(ctx, player))}"
    )

    assert [counter] = rows(ctx, player, @attrition_counter)
    counter
  end

  # The one foe leaves the world (a foe that only forgot the player would attack again at once).
  defp leave_combat(ctx, foe, player) do
    :sys.replace_state(via(ctx.zone), fn state ->
      %{state | zone_creatures: Creatures.remove(state.zone_creatures, foe)}
    end)

    eventually(fn -> not in_combat?(ctx, player) end, 3_000, "the player never left combat")
  end

  # The minute is up: the counter's next tick is due now. Returns that time.
  defp make_due(ctx, player) do
    now = System.monotonic_time(:millisecond)

    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(state.player_info[player].auras, fn auras ->
        Map.new(auras, fn
          {id, %{spell4_id: @attrition_counter} = aura} -> {id, %{aura | next_tick_at: now}}
          other -> other
        end)
      end)
    end)

    now
  end

  # Sets the Focus, and stops its own regeneration (properties 107 and 108), so only the buff adds to it.
  defp set_focus(ctx, player, value) do
    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(state.player_info[player], fn info ->
        info
        |> put_in([:vitals, @focus], value / 1)
        |> Map.update!(:properties, &Map.merge(&1, %{107 => 0.0, 108 => 0.0}))
      end)
    end)
  end

  defp focus(ctx, player), do: Vital.value(zone_state(ctx.zone).player_info[player], @focus)

  test "without the AMP entering combat grants nothing", ctx do
    player = holder(ctx, 1004, nil, @medic)
    land_hit(ctx, attacker(ctx), player)
    eventually(fn -> in_combat?(ctx, player) end, 3_000, "the player never entered combat")
    Process.sleep(500)
    refute has?(ctx, player, @regenerator_hot)
  end
end
