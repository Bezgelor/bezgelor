defmodule BezgelorWorld.Combat.AmpFocusProcsTest do
  @moduledoc """
  AMPs on the holder's Focus (Proc triggers 150 and 152), on building Kinetic Energy (95) and on gaining an aura
  (29), `Spell.Procs`:

    * Fury (Spellslinger): "While at or above ? Focus gain 5% Intensity. While below ? Focus gain 0.1% Focus
      Recovery" (trigger 150: row 208443 casts 57779 at Focus >= 50%, row 228895 casts 87506 below 50%; each
      buff lasts while its caster persistence holds).
    * Desperation (Spellslinger): "When your Focus drops below ?, generate 150 Focus every ?s for 8s. Can only
      occur every 120s" (trigger 152: row 148806 casts 61166 below 15% Focus, which puts on the cooldown 61168).
    * Kinetic Amplifier (Warrior): "Building Kinetic Energy grants you an Empower and a Defense for 5s"
      (trigger 95: row 141706 casts 60877).
    * Void Stone (Spellslinger): "Entering the Void or casting Gather Focus conjures a Void Stone" (trigger 29:
      row 138494 casts 57817 when an aura of group 739 lands on the holder).

  The AMPs' proc auras come from a real zone instance (the augment put on the player as the spec does). Focus
  changes as a spell's VitalModifier changes it (`{:change_vital, ...}`), Kinetic Energy as a spell gives it
  (`{:modify_vital, ...}` in the zone's impact path).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Spell.{Procs, Vital}
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @warrior 1
  @spellslinger 7

  @fury 312
  @fury_intensity 57_779
  @fury_recovery 87_506
  @desperation 459
  @desperation_cooldown 61_168
  @kinetic_amplifier 19
  @kinetic_buff 60_877
  @void_stone 281
  @void_stone_augment 57_803

  @focus 15
  @kinetic_energy 6
  @void_slip 58_428
  @shred 38_767

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp holder(ctx, id, class, amp) do
    player = enter_player(ctx.zone, id, class: class, level: 50, position: @pos)
    {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
    send(via(ctx.zone), {:spec_auras, player, [], [augment]})

    eventually(
      fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == augment and is_map(&1[:proc]))) end,
      5_000,
      "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
    )

    player
  end

  defp info(ctx, player), do: zone_state(ctx.zone).player_info[player]
  defp auras(ctx, player), do: Map.get(info(ctx, player), :auras) || %{}
  defp has?(ctx, player, spell4), do: Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))
  defp ids(ctx, player), do: auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()

  # The player's Focus and its maximum (the Focus pool property).
  defp focus(ctx, player) do
    info = info(ctx, player)
    {:ok, @focus, _stat, max_property} = Vital.resource(@focus)
    {Vital.value(info, @focus), Map.get(PlayerResources.effective_properties(info), max_property) || 0.0}
  end

  # Bring the player's Focus to `share` of its maximum, as a spell's VitalModifier changes it.
  defp set_focus(ctx, player, share) do
    {current, max} = focus(ctx, player)
    assert max > 0, "the level 50 test character has no Focus pool"
    GenServer.cast(via(ctx.zone), {:change_vital, player, @focus, max * share - current})

    eventually(
      fn ->
        {now, _} = focus(ctx, player)
        abs(now - max * share) < max * 0.04
      end,
      3_000,
      "Focus never reached #{share * 100}%"
    )
  end

  # `caster`'s settled impact on `target`, as `Spell.Caster` reports it.
  defp impact(ctx, caster, target, landed) do
    :sys.replace_state(via(ctx.zone), fn state ->
      {:noreply, settled} = Instance.handle_info({:spell_impact, caster, target, landed, nil}, state)
      settled
    end)
  end

  defp void_stone_fired?(ctx, player) do
    Enum.any?(Map.values(auras(ctx, player)), fn aura ->
      aura.spell4_id == @void_stone_augment and is_map(aura[:proc]) and aura.proc[:window_at] != nil
    end)
  end

  defp buff(caster, spell4) do
    %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 0,
      spell4_id: spell4,
      type: 0,
      caster_guid: caster,
      duration: 3_000,
      persistence: []
    }
  end

  test "the four AMPs listen on triggers 150, 152, 95 and 29; the other rows on them do not" do
    for {spell4, row, trigger} <- [
          {57_772, 208_443, 150},
          {57_772, 228_895, 150},
          {56_703, 148_806, 152},
          {59_051, 141_706, 95},
          {57_803, 138_494, 29}
        ] do
      assert Procs.listens?(%{spell4_id: spell4, effect_id: row, proc: %{trigger: trigger}}), "row #{row}"
    end

    # The Life Force rune special (150), a crafted item special (152), the Esper rune set (29).
    refute Procs.listens?(%{spell4_id: 81_976, effect_id: 215_677, proc: %{trigger: 150}})
    refute Procs.listens?(%{spell4_id: 71_528, effect_id: 183_533, proc: %{trigger: 152}})
    refute Procs.listens?(%{spell4_id: 87_346, effect_id: 228_970, proc: %{trigger: 29}})
  end

  test "Fury: the Intensity buff at or above half Focus, the Focus Recovery buff below it", ctx do
    slinger = holder(ctx, 1031, @spellslinger, @fury)

    set_focus(ctx, slinger, 0.8)

    eventually(
      fn -> has?(ctx, slinger, @fury_intensity) end,
      3_000,
      "no Fury Intensity (#{@fury_intensity}) at 80% Focus; auras: #{inspect(ids(ctx, slinger))}"
    )

    refute has?(ctx, slinger, @fury_recovery)

    # Past the rows' 500 ms window.
    Process.sleep(600)
    set_focus(ctx, slinger, 0.2)

    eventually(
      fn -> has?(ctx, slinger, @fury_recovery) and not has?(ctx, slinger, @fury_intensity) end,
      3_000,
      "at 20% Focus Fury should hold only Focus Recovery (#{@fury_recovery}); auras: #{inspect(ids(ctx, slinger))}"
    )
  end

  test "Fury: with Focus unchanged, the regeneration tick still puts on the buff for the current Focus", ctx do
    slinger = holder(ctx, 1035, @spellslinger, @fury)

    # No Focus change at all: a player who has just chosen the AMP (full Focus, no Focus spells cast).
    eventually(
      fn -> has?(ctx, slinger, @fury_intensity) or has?(ctx, slinger, @fury_recovery) end,
      3_000,
      "Fury put on no buff without a Focus change; auras: #{inspect(ids(ctx, slinger))}"
    )

    refute has?(ctx, slinger, @fury_intensity) and has?(ctx, slinger, @fury_recovery)
  end

  test "Desperation: Focus dropping below 15% starts the Focus regeneration and its cooldown", ctx do
    slinger = holder(ctx, 1032, @spellslinger, @desperation)

    set_focus(ctx, slinger, 0.5)
    Process.sleep(300)
    refute has?(ctx, slinger, @desperation_cooldown), "Desperation fired at 50% Focus"

    set_focus(ctx, slinger, 0.05)

    eventually(
      fn -> has?(ctx, slinger, @desperation_cooldown) end,
      3_000,
      "no Desperation cooldown (#{@desperation_cooldown}) below 15% Focus; auras: #{inspect(ids(ctx, slinger))}"
    )
  end

  test "Kinetic Amplifier: building Kinetic Energy brings the Empower and Defense", ctx do
    warrior = holder(ctx, 1033, @warrior, @kinetic_amplifier)

    impact(ctx, warrior, warrior, [{:modify_vital, warrior, @kinetic_energy, 100}])

    eventually(
      fn -> has?(ctx, warrior, @kinetic_buff) end,
      3_000,
      "no Kinetic Amplifier buff (#{@kinetic_buff}) after building Kinetic Energy; auras: #{inspect(ids(ctx, warrior))}"
    )
  end

  test "Void Stone: the Void Slip buff landing on the holder fires it, another aura does not", ctx do
    slinger = holder(ctx, 1034, @spellslinger, @void_stone)

    impact(ctx, slinger, slinger, [{:apply_aura, slinger, buff(slinger, @shred)}])
    Process.sleep(200)
    refute void_stone_fired?(ctx, slinger), "Void Stone fired on an aura outside group 739"

    impact(ctx, slinger, slinger, [{:apply_aura, slinger, buff(slinger, @void_slip)}])

    eventually(
      fn -> void_stone_fired?(ctx, slinger) end,
      3_000,
      "Void Stone never fired when the Void Slip buff (#{@void_slip}) landed"
    )
  end

  test "Void Stone's proc casts the Void Stone spell for a group 739 aura only" do
    aura = %{
      effect_unique_id: 1,
      spell4_id: @void_stone_augment,
      effect_id: 138_494,
      caster_guid: 7,
      proc: %{trigger: 29, spell4_id: 57_817, chance: 1.0, target: 9, cooldown_ms: 1000, times: 1, filter: {2, 739}}
    }

    {_auras, _events, casts} =
      Procs.fire(%{1 => aura}, :aura_gained, 7, 7, 0, random: fn -> 0.0 end, source: %{spell4_id: 39_330})

    assert [{7, %{spell4_id: 57_817}}] = casts

    {_auras, _events, casts} =
      Procs.fire(%{1 => aura}, :aura_gained, 7, 7, 0, random: fn -> 0.0 end, source: %{spell4_id: @shred})

    assert casts == []
  end
end
