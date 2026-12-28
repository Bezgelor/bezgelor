defmodule BezgelorWorld.Combat.ReadinessRearmTest do
  @moduledoc """
  Readiness (Spellslinger AMP 265, augment 57138): "While in combat and Spell Surge is inactive, restore an
  additional 3 Spell Power every 2s". Its buff 57139 comes on entering combat (row 209903, Proc trigger 57)
  and again when Spell Surge's buff 47439 ends in combat (row 136274, trigger 69, which names Spell4 47439
  under Prerequisite 903, in combat), in a real zone instance.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.{DamageCalculator, Procs, Unit, Vital}
  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @spellslinger 7
  @readiness 265
  @augment 57_138
  @buff 57_139
  @surge 47_273
  @surge_buff 47_439
  @spell_power 9

  @yeti_swing 3_941
  @yeti_damage_effect 42_521

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  describe "in a zone" do
    test "Spell Surge suspends Readiness in combat, and its end starts Readiness again", ctx do
      player = slinger(ctx, 2651, true)
      enter_combat(ctx, player)
      await_aura(ctx, player, @buff, "Readiness did not start on entering combat")

      surge(ctx, player)
      await_aura(ctx, player, @surge_buff, "Spell Surge did not start")
      await_no_aura(ctx, player, @buff, "Readiness stayed on under Spell Surge")
      # Under Spell Surge it stays off.
      Process.sleep(600)
      refute has?(ctx, player, @buff), "Readiness came back under Spell Surge"

      flush_sent()
      surge(ctx, player)
      await_no_aura(ctx, player, @surge_buff, "Spell Surge did not end")

      await_aura(
        ctx,
        player,
        @buff,
        "Readiness did not start again when Spell Surge ended in combat"
      )

      assert in_combat?(ctx, player)
      assert_one_restart(2651)
    end

    test "Spell Surge running out of Spell Power starts Readiness again", ctx do
      player = slinger(ctx, 2652, true)
      enter_combat(ctx, player)
      surge(ctx, player)
      await_aura(ctx, player, @surge_buff, "Spell Surge did not start")
      await_no_aura(ctx, player, @buff, "Readiness stayed on under Spell Surge")

      # Below 25 Spell Power the Surge buff's persistence (36425) fails.
      flush_sent()
      set_spell_power(ctx, [player], 0.0)
      await_no_aura(ctx, player, @surge_buff, "Spell Surge did not end without Spell Power")
      await_aura(ctx, player, @buff, "Readiness did not start again when Spell Surge ran out")
      assert_one_restart(2652)
    end

    test "a fight begun under Spell Surge gets Readiness when Spell Surge ends", ctx do
      player = slinger(ctx, 2653, true)
      surge(ctx, player)
      await_aura(ctx, player, @surge_buff, "Spell Surge did not start")

      enter_combat(ctx, player)
      Process.sleep(600)
      refute has?(ctx, player, @buff), "Readiness started under Spell Surge"

      surge(ctx, player)
      await_aura(ctx, player, @buff, "Readiness did not start when Spell Surge ended in combat")
    end

    test "the buff that came back restores 3 more Spell Power a tick than a player without the AMP",
         ctx do
      with_amp = slinger(ctx, 2654, true)
      # Far enough away for a fight of its own.
      without = slinger(ctx, 2655, false, {1200.0, 10.0, 1000.0})
      players = [with_amp, without]

      for player <- players do
        enter_combat(ctx, player)
        surge(ctx, player)
        await_aura(ctx, player, @surge_buff, "Spell Surge did not start")
      end

      await_no_aura(ctx, with_amp, @buff, "Readiness stayed on under Spell Surge")
      set_spell_power(ctx, players, 0.0)

      for player <- players,
          do: await_no_aura(ctx, player, @surge_buff, "Spell Surge did not end")

      await_aura(ctx, with_amp, @buff, "Readiness did not start again")
      refute has?(ctx, without, @buff), "Readiness started without the AMP"

      # Both start from the same Spell Power and regenerate on the same zone ticks: the rest is Readiness.
      set_spell_power(ctx, players, 30.0)

      lead =
        eventually(
          fn ->
            info = zone_state(ctx.zone).player_info

            lead =
              Vital.value(info[with_amp], @spell_power) - Vital.value(info[without], @spell_power)

            if lead > 0, do: lead
          end,
          5_000,
          "Readiness restored no Spell Power after Spell Surge"
        )

      assert_in_delta lead, 3.0, 0.01
    end

    test "out of combat the end of Spell Surge starts nothing", ctx do
      player = slinger(ctx, 2656, true)
      surge(ctx, player)
      await_aura(ctx, player, @surge_buff, "Spell Surge did not start")
      flush_sent()
      surge(ctx, player)
      await_no_aura(ctx, player, @surge_buff, "Spell Surge did not end")

      refute started?(collect(600, 2656), @buff), "Readiness was cast out of combat"
      refute has?(ctx, player, @buff)
      refute in_combat?(ctx, player)
    end
  end

  describe "the proc row" do
    test "row 136274 names Spell Surge's buff on trigger 69, in combat" do
      row = Enum.find(Store.get_spell4_effects(@augment), &(&1.id == 136_274))

      assert %{
               dataBits00: 69,
               dataBits01: @buff,
               dataBits07: 1,
               dataBits08: @surge_buff,
               dataBits09: 903
             } = row
    end

    test "it fires for Spell Surge's buff only, under its condition" do
      assert casts(%{spell4_id: @surge_buff, root_spell4_id: 0}) == [@buff]
      assert casts(%{spell4_id: 57_779, root_spell4_id: 0}) == []
      assert casts(nil) == []

      assert casts(%{spell4_id: @surge_buff, root_spell4_id: 0}, fn 903, 7, _other -> false end) ==
               []
    end

    test "the other listeners on trigger 69 stay off" do
      # That's All You Got?'s Defense, Grapple's snare, the Medic's rune set.
      for {spell4, row} <- [{41_141, 96_014}, {74_553, 191_813}, {87_399, 228_561}],
          do: refute(Procs.listens?(%{spell4_id: spell4, effect_id: row, proc: %{trigger: 69}}))

      assert Procs.listens?(%{spell4_id: @augment, effect_id: 136_274, proc: %{trigger: 69}})
    end

    test "a refreshed or still held spell has not ended" do
      held = %{1 => %{spell4_id: @surge_buff}}
      gone = {:removed, %{spell4_id: @surge_buff, effect_unique_id: 2}, :replaced}
      assert PlayerAuras.ended_spells([gone], held) == []
      assert PlayerAuras.ended_spells([gone, gone], %{}) == [@surge_buff]
      assert PlayerAuras.ended_spells([{:added, %{spell4_id: @surge_buff}}], held) == []
    end
  end

  # What row 136274 casts when the spell of `source` ended on its holder (guid 7).
  defp casts(source, met? \\ fn 903, 7, _other -> true end) do
    aura = %{
      spell4_id: @augment,
      effect_id: 136_274,
      effect_unique_id: 1,
      caster_guid: 7,
      proc: %{
        trigger: 69,
        spell4_id: @buff,
        chance: 1.0,
        target: 9,
        cooldown_ms: 1_000,
        times: 10,
        filter: {1, @surge_buff},
        holder_condition: 903
      }
    }

    {_auras, _events, casts} =
      Procs.fire(%{1 => aura}, :aura_ended, 7, nil, 0, source: source, met?: met?)

    for {7, %{spell4_id: id, target_id: 7}} <- casts, do: id
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))
  defp auras(ctx, player), do: Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}

  defp has?(ctx, player, spell4),
    do: Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))

  defp in_combat?(ctx, player), do: MapSet.member?(zone_state(ctx.zone).players_in_combat, player)

  defp await_aura(ctx, player, spell4, message),
    do: eventually(fn -> has?(ctx, player, spell4) end, 3_000, message)

  defp await_no_aura(ctx, player, spell4, message),
    do: eventually(fn -> not has?(ctx, player, spell4) end, 3_000, message)

  # A second application would replace the first in the aura list. Count the starts on the wire.
  defp assert_one_restart(id) do
    starts = for {:server_spell_start, packet} <- collect(600, id), do: BezgelorWorld.AmpWire.start_spell(packet)
    assert Enum.count(starts, &(&1 == @buff)) == 1
  end

  defp started?(sent, spell4),
    do:
      Enum.any?(sent, fn
        {:server_spell_start, packet} -> BezgelorWorld.AmpWire.start_spell(packet) == spell4
        _ -> false
      end)

  # A level 50 Spellslinger with full Spell Power, with Readiness' augment as `Zone.SpecHooks` puts it, or not.
  defp slinger(ctx, id, amp?, position \\ @pos) do
    player = enter_player(ctx.zone, id, class: @spellslinger, level: 50, position: position)
    set_spell_power(ctx, [player], 100.0)

    if amp? do
      {:ok, %{spell4IdAugment: @augment}} = Amps.get(@readiness)
      send(via(ctx.zone), {:spec_auras, player, [], [@augment]})
      await_aura(ctx, player, @augment, "Readiness' augment never landed")
    end

    player
  end

  defp set_spell_power(ctx, players, value) do
    :sys.replace_state(via(ctx.zone), fn state ->
      Enum.reduce(players, state, &put_in(&2.player_info[&1].vitals[@spell_power], value))
    end)
  end

  # Press Spell Surge (a toggle) once its 500 ms cooldown is over.
  defp surge(ctx, player) do
    Process.sleep(600)
    cast(ctx.zone, player, {:spell4, @surge}, 0, System.unique_integer([:positive]))
  end

  # One Ice Yeti Swing through the zone's impact path puts the player on the creature's threat list, and so
  # in combat from the next creature tick (as `AmpCombatProcsTest`).
  defp enter_combat(ctx, player) do
    {world_id, _instance} = ctx.zone

    attacker =
      spawn_creature(world_id, ahead(player(ctx.zone, player).position, 0.0, 2.0), level: 50)

    :ok = Instance.update_creature(ctx.zone, attacker, &Map.put(&1, :auto_attack, false))

    caster = Unit.from_creature(creature(ctx.zone, attacker))
    effect = Enum.find(Store.get_spell4_effects(@yeti_swing), &(&1.id == @yeti_damage_effect))

    victim = %{
      guid: player,
      type: :player,
      level: 50,
      alive?: true,
      health: player(ctx.zone, player).health,
      properties: %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0, 61 => 0.0, 195 => 0.3}
    }

    random = fn
      95, 103 -> 100
      _min, max -> max
    end

    {:hit, roll} =
      DamageCalculator.calculate(caster, victim, effect,
        random: random,
        defer_hit: true,
        defer_shield: true
      )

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
        Instance.handle_info(
          {:creature_spell_impact, attacker, player, [{:resolve_hit, player, hit}], nil},
          state
        )

      after_hit
    end)

    eventually(fn -> in_combat?(ctx, player) end, 3_000, "the player never entered combat")
  end
end
