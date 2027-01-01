defmodule BezgelorWorld.Combat.ShieldRebootTest do
  @moduledoc """
  HealShields rows with dataBits04 = 1 reboot the shield: its recharge starts at once instead of
  waiting for ShieldRebootTime after the last hit. Analyze Weakness Tier 4 (row 231544) does only
  that ("Killing a marked target heals you ... and reboots your shield."); Gadget - Reserves (row
  124320) also restores shield each tick ("... and reboot your Shield.").
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Zone.{Instance, PlayerAuras, PlayerResources}

  @pos {1000.0, 10.0, 1000.0}
  @stealth 46_073
  @analyze_base 23_183
  @shred_base 23_148
  # The mark of each rank, whose death proc casts the rank's reward.
  @marks %{1 => 60_738, 5 => 60_744}
  @reboot_row 231_544
  @reserves 52_583
  @reserves_row 124_320
  @capacity 1_000

  setup do
    {zone, world_id} = start_zone()
    player = enter_player(zone, 1, class: 5, level: 50, position: @pos)
    {:ok, zone: zone, world_id: world_id, player: player}
  end

  for {state, shield} <- [{"a depleted", 0}, {"an active", 400}] do
    test "Analyze Weakness Tier 4: a kill recharges #{state} shield at once", ctx do
      kill_marked(ctx, 5, unquote(shield))

      eventually(
        fn -> info(ctx).shield == @capacity end,
        4_000,
        "the shield did not reboot: #{inspect(Map.take(info(ctx), [:shield, :shield_hit_at]))}"
      )
    end

    test "Analyze Weakness Tier 0: a kill leaves #{state} shield waiting", ctx do
      kill_marked(ctx, 1, unquote(shield))
      Process.sleep(1_500)
      assert info(ctx).shield == unquote(shield)
    end
  end

  test "a hit after the reboot starts the wait again" do
    # ShieldRebootTime 2,500 ms, a quarter of the capacity per 500 ms.
    properties = %{41 => @capacity / 1, 176 => 0.25, 177 => 500.0, 178 => 2_500.0}
    hit = PlayerResources.damaged(%{properties: properties, shield: 0}, 10_000)
    assert {^hit, []} = PlayerResources.regen_shield(hit, 1, 10_500, 500)

    rebooted = PlayerResources.reboot_shield(hit)
    assert rebooted.shield == 0

    assert {%{shield: 250} = charging, [_]} =
             PlayerResources.regen_shield(rebooted, 1, 10_500, 500)

    {struck, [_]} = PlayerResources.consume_shield(charging, 1, 50, 10_600)
    assert {^struck, []} = PlayerResources.regen_shield(struck, 1, 13_000, 500)
    assert {%{shield: 450}, [_]} = PlayerResources.regen_shield(struck, 1, 13_100, 500)
  end

  test "a shield heal over time reboots the shield too", ctx do
    # So large that the spell's own ticks cannot fill it: only the recharge can.
    capacity = 1_000_000
    put_shield(ctx, 0, capacity)
    cast(ctx.zone, ctx.player, {:spell4, @reserves})

    eventually(
      fn -> info(ctx).shield == capacity end,
      4_000,
      "the shield did not reboot: #{inspect(Map.take(info(ctx), [:shield, :shield_hit_at]))}"
    )
  end

  test "only a row with the flag reboots, and the reboot itself restores nothing" do
    target = %{guid: 1, type: :player, level: 50, health: 100, max_health: 100}
    target = Map.merge(target, %{alive?: true, properties: %{}, shield: 0, max_shield: @capacity})
    {:ok, reboot} = Store.get(:spell4_effects, @reboot_row)
    {:ok, reserves} = Store.get(:spell4_effects, @reserves_row)

    actions = heal(reboot, target)
    assert {:reboot_shield, 1} in actions
    refute Enum.any?(actions, &match?({:heal_shield, _, _}, &1))

    actions = heal(reserves, target)
    assert {:reboot_shield, 1} in actions
    assert Enum.any?(actions, &match?({:heal_shield, 1, _}, &1))

    actions = heal(Map.put(reserves, :dataBits04, 0), target)
    refute {:reboot_shield, 1} in actions
    assert Enum.any?(actions, &match?({:heal_shield, 1, _}, &1))
  end

  defp heal(effect, target),
    do: SupportEffects.shield_heal_actions(effect, target, %{id: effect.spellId}, target, [])

  # Mark a creature with the rank's Analyze Weakness, then kill it while the shield waits.
  defp kill_marked(%{zone: zone, player: player} = ctx, tier, shield) do
    target = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 2.0), health: 10_000)
    cast(zone, player, {:spell4, @stealth})
    eventually(fn -> PlayerAuras.stealthed?(info(ctx)) end)

    Instance.cast_spell(zone, player, %{
      spell4_base_id: @analyze_base,
      tier: tier,
      target_id: target,
      client_cast_id: 2
    })

    mark = Map.fetch!(@marks, tier)

    eventually(fn ->
      auras = Map.values(Map.get(creature(zone, target), :auras, %{}))
      Enum.any?(auras, &match?(%{spell4_id: ^mark, type: 14}, &1))
    end)

    :ok = Instance.update_creature(zone, target, &put_in(&1.entity.health, 1))
    put_shield(ctx, shield)
    # Past the global cooldown of the mark.
    Process.sleep(1_000)
    assert info(ctx).shield == shield
    cast(zone, player, @shred_base, target, 3)

    eventually(
      fn -> creature(zone, target).entity.health == 0 end,
      5_000,
      "the target did not die"
    )
  end

  # The shield at `amount` of its capacity, hit so late that it does not recharge by itself here.
  defp put_shield(%{zone: {world_id, instance}, player: player}, amount, capacity \\ @capacity) do
    hit_at = System.monotonic_time(:millisecond) + 60_000

    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world_id, instance)), fn state ->
      update_in(state.player_info[player], fn info ->
        properties = Map.put(Map.get(info, :properties) || %{}, 41, capacity / 1)
        Map.merge(info, %{properties: properties, shield: amount, shield_hit_at: hit_at})
      end)
    end)
  end

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]
end
