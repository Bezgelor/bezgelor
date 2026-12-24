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
  alias BezgelorWorld.Spell.{DamageCalculator, Procs, Unit}
  alias BezgelorWorld.Zone.Instance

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

  test "without the AMP entering combat grants nothing", ctx do
    player = holder(ctx, 1004, nil, @medic)
    land_hit(ctx, attacker(ctx), player)
    eventually(fn -> in_combat?(ctx, player) end, 3_000, "the player never entered combat")
    Process.sleep(500)
    refute has?(ctx, player, @regenerator_hot)
  end
end
