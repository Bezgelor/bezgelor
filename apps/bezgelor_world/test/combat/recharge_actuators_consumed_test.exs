defmodule BezgelorWorld.Combat.RechargeActuatorsConsumedTest do
  @moduledoc """
  The Medic's Recharge "Consumes up to 4 Actuators to restore ... Focus per Actuator" (text 383170) with a
  VitalModifier row (228362: vital 18, -4), not with a cost. Core Damage's "Consuming an Actuator grants an
  Empower for 5s ... Stacks 4 times" (text 532974, proc row 147248 on trigger 103, stack group 1307) answers it
  as it answers a paid cost.

  Real casts in a real zone instance; the AMP's augment is put on the player as the spec does.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.Vital
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @medic 4
  @core_damage 625
  @empower 60_803
  # Recharge's nine tiers.
  @recharge [42_596 | Enum.to_list(59_882..59_889)]
  # Crisis Wave pays 2 Actuators as a cost.
  @crisis_wave 41_382
  # Discharge, the builder, costs none.
  @discharge 38_201
  @actuators 6
  @focus 15
  # UnitProperty2 ResourceMax_1.
  @actuators_max 10

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))
  defp info(zone, guid), do: zone_state(zone).player_info[guid]

  defp medic(zone, id, amp? \\ true) do
    guid = enter_player(zone, id, class: @medic, level: 50, health: 1_000_000, report: false)

    if amp? do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(@core_damage)
      send(via(zone), {:spec_auras, guid, [], [augment]})

      eventually(fn ->
        Enum.any?(auras(zone, guid), &(&1.spell4_id == augment and is_map(&1[:proc])))
      end)
    end

    change(zone, guid, &put_in(&1.vitals[@focus], 0.0))
    guid
  end

  defp change(zone, guid, fun),
    do: :sys.replace_state(via(zone), fn state -> update_in(state.player_info[guid], fun) end)

  # No Actuators, and none that come back.
  defp empty_actuators(zone, guid) do
    change(zone, guid, fn info ->
      %{
        info
        | vitals: Map.put(info.vitals, @actuators, 0.0),
          properties: Map.put(info.properties, @actuators_max, 0.0)
      }
    end)
  end

  defp auras(zone, guid), do: Map.values(Map.get(info(zone, guid), :auras) || %{})

  defp stacks(zone, guid) do
    for(aura <- auras(zone, guid), aura.spell4_id == @empower, do: Map.get(aura, :stacks) || 1)
    |> Enum.sum()
  end

  defp cast_done(zone, guid) do
    eventually(
      fn -> map_size(info(zone, guid).caster.pending) > 0 end,
      1_000,
      "the cast never started"
    )

    eventually(
      fn -> map_size(info(zone, guid).caster.pending) == 0 end,
      5_000,
      "the cast never ended"
    )
  end

  test "every tier of Recharge consumes Actuators by an effect row, not by a cost" do
    for spell4 <- @recharge do
      refute Enum.any?(Vital.costs(spell4), &(&1.vital == 18)),
             "Spell4 #{spell4} has an Actuator cost"

      assert Enum.any?(
               Store.get_spell4_effects(spell4),
               &(&1.effectType == 1 and &1[:dataBits00] == 18 and
                   Vital.signed(&1[:dataBits01] || 0) == -4)
             ),
             "Spell4 #{spell4} has no row that takes 4 Actuators"
    end
  end

  for {spell4, id} <- [{42_596, 3_301}, {59_885, 3_302}] do
    test "Recharge #{spell4} brings one stack of Core Damage's Empower", %{zone: zone} do
      guid = medic(zone, unquote(id))
      cast(zone, guid, {:spell4, unquote(spell4)}, guid)
      cast_done(zone, guid)

      assert stacks(zone, guid) == 1,
             "Recharge #{unquote(spell4)} consumed Actuators and brought #{stacks(zone, guid)} stacks of #{@empower}"
    end
  end

  test "a paid Actuator cost still brings exactly one stack", %{zone: zone} do
    guid = medic(zone, 3_303)
    change(zone, guid, &put_in(&1.vitals[@focus], 1_000.0))
    cast(zone, guid, {:spell4, @crisis_wave}, guid)
    cast_done(zone, guid)
    assert stacks(zone, guid) == 1
  end

  test "without the AMP, Recharge brings no Empower", %{zone: zone} do
    guid = medic(zone, 3_304, false)
    cast(zone, guid, {:spell4, 42_596}, guid)
    cast_done(zone, guid)
    assert stacks(zone, guid) == 0
  end

  test "a Recharge that finds no Actuator left consumes none and brings no Empower", %{zone: zone} do
    guid = medic(zone, 3_305)
    cast(zone, guid, {:spell4, 42_596}, guid)
    eventually(fn -> map_size(info(zone, guid).caster.pending) > 0 end)
    empty_actuators(zone, guid)
    eventually(fn -> map_size(info(zone, guid).caster.pending) == 0 end)
    assert stacks(zone, guid) == 0
  end

  test "a cast without an Actuator cost brings no Empower", %{zone: zone, world_id: world_id} do
    guid = medic(zone, 3_306)
    target = spawn_creature(world_id, ahead({1000.0, 10.0, 1000.0}, 0.0, 6.0), health: 1_000_000)
    cast(zone, guid, @discharge, target)

    eventually(
      fn -> creature(zone, target).entity.health < 1_000_000 end,
      5_000,
      "Discharge never hit"
    )

    assert stacks(zone, guid) == 0
  end

  test "the Empower stops at four stacks and ends 5 s after the last Recharge", %{zone: zone} do
    guid = medic(zone, 3_307)

    # Five Recharges, their 2 s cast run at once: the real execution, the cooldowns and Actuators put back between.
    counts =
      for n <- 1..5 do
        recharge_now(zone, guid, n)
        # The proc row answers at most three times a second.
        Process.sleep(400)
        stacks(zone, guid)
      end

    assert counts == [1, 2, 3, 4, 4]

    Process.sleep(3_500)
    assert stacks(zone, guid) == 4, "the Empower ended before its 5 s"
    eventually(fn -> stacks(zone, guid) == 0 end, 2_500, "the Empower did not end after 5 s")
  end

  defp recharge_now(zone, guid, n) do
    :sys.replace_state(via(zone), fn state ->
      state =
        update_in(state.player_info[guid], fn info ->
          %{
            info
            | vitals: Map.merge(info.vitals, %{@actuators => 4.0, @focus => 0.0}),
              caster: %{
                info.caster
                | cooldowns: %{},
                  shared_cooldowns: %{},
                  global_cooldowns: %{}
              }
          }
        end)

      request = %{spell4_id: 42_596, target_id: guid, client_cast_id: n}
      {:noreply, state} = Instance.handle_cast({:cast_spell, guid, request}, state)

      {cast_id, _cast} =
        Enum.find(state.player_info[guid].caster.pending, fn {_id, cast} ->
          cast.client_cast_id == n
        end)

      {:noreply, state} = Instance.handle_info({:spell_execute, guid, cast_id}, state)
      state
    end)
  end
end
