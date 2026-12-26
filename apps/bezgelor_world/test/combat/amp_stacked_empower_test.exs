defmodule BezgelorWorld.Combat.AmpStackedEmpowerTest do
  @moduledoc """
  AMP Empowers whose damage bonus grows with their stacks, up to the client's stack cap:

    * Deadly Chain (Spellslinger, AMP 316): "Increases Physical Damage by 2.5% per stack" (text 493224,
      Spell4 56611, stack group 1191, cap 3) and the same for Magic Damage (text 524302, Spell4 56635,
      group 1192, cap 3).
    * Core Damage (Medic, AMP 625): "Increases Damage Dealt by 1.5% per stack" (text 526964, Spell4 60803,
      stack group 1307, cap 4).

  The AMP's proc aura comes from a real zone instance, and settled hits and paid Actuator costs go through
  the zone's impact path, as in `AmpDamageTypeProcsTest` and `AmpResourceKillProcsTest`.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @medic 4
  @spellslinger 7

  @deadly_chain 316
  @physical_empower 56_611
  @magic_empower 56_635
  @core_damage 625
  @core_empower 60_803

  @physical_damage 141
  @tech_damage 142
  @magic_damage 143

  # Shred, a direct hit (group 333); a Medic spell that pays the Actuator.
  @shred 38_767
  @medic_spell 58_832

  # The procs' window (dataBits04): Deadly Chain fires once in it, Core Damage three times.
  @window_ms 1_000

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
      fn ->
        Enum.any?(
          Map.values(info(ctx, player).auras),
          &(&1.spell4_id == augment and is_map(&1[:proc]))
        )
      end,
      5_000,
      "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
    )

    player
  end

  defp info(ctx, player), do: Map.put_new(zone_state(ctx.zone).player_info[player], :auras, %{})

  defp stacks(ctx, player, spell4),
    do: Map.get(Auras.stack_counts(info(ctx, player).auras), spell4, 0)

  defp damage_bonus(ctx, player, property) do
    ctx
    |> info(player)
    |> PlayerResources.effective_properties()
    |> Map.get_lazy(property, fn -> Store.unit_property_default(property) end)
  end

  # `caster`'s settled impact on `target`, as `Spell.Caster` reports it.
  defp impact(ctx, caster, target, landed) do
    :sys.replace_state(via(ctx.zone), fn state ->
      {:noreply, settled} =
        Instance.handle_info({:spell_impact, caster, target, landed, nil}, state)

      settled
    end)
  end

  defp hit(ctx, player, foe, damage_type) do
    source = %{
      spell4_id: @shred,
      root_spell4_id: @shred,
      damage_type: damage_type,
      periodic: false
    }

    impact(ctx, player, foe, [{:damage, foe, 10, source}])
  end

  defp foe(ctx) do
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 2.0), level: 50, health: 10_000_000)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  defp await_stacks(ctx, player, spell4, count) do
    eventually(
      fn -> stacks(ctx, player, spell4) == count end,
      3_000,
      "expected #{count} stacks of #{spell4}, got #{stacks(ctx, player, spell4)}"
    )
  end

  for {name, id, type, spell4, property, others} <- [
        {"physical", 1101, 1, @physical_empower, @physical_damage, [@tech_damage, @magic_damage]},
        {"magic", 1102, 3, @magic_empower, @magic_damage, [@physical_damage, @tech_damage]}
      ] do
    test "Deadly Chain: each #{name} hit adds 2.5% #{name} damage, up to three stacks", ctx do
      {spell4, property} = {unquote(spell4), unquote(property)}
      slinger = holder(ctx, unquote(id), @spellslinger, @deadly_chain)
      foe = foe(ctx)
      baseline = damage_bonus(ctx, slinger, property)
      other_baselines = Map.new(unquote(others), &{&1, damage_bonus(ctx, slinger, &1)})

      # The fourth hit refreshes the full stack.
      for expected <- [1, 2, 3, 3] do
        hit(ctx, slinger, foe, unquote(type))
        await_stacks(ctx, slinger, spell4, expected)

        assert_in_delta damage_bonus(ctx, slinger, property),
                        baseline + 0.025 * expected,
                        0.000_001

        Process.sleep(@window_ms + 50)
      end

      for {other, value} <- other_baselines do
        assert_in_delta damage_bonus(ctx, slinger, other), value, 0.000_001
      end
    end
  end

  test "Core Damage: each spent Actuator adds 1.5% damage, up to four stacks", ctx do
    medic = holder(ctx, 1103, @medic, @core_damage)
    baseline = damage_bonus(ctx, medic, @tech_damage)

    spend = fn expected ->
      impact(ctx, medic, medic, [{:actuators_spent, @medic_spell}])
      await_stacks(ctx, medic, @core_empower, expected)

      assert_in_delta damage_bonus(ctx, medic, @tech_damage),
                      baseline + 0.015 * expected,
                      0.000_001
    end

    Enum.each([1, 2, 3], spend)
    Process.sleep(@window_ms + 50)
    # The fifth refreshes the full stack.
    Enum.each([4, 4], spend)
  end
end
