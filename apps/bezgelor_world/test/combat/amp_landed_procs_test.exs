defmodule BezgelorWorld.Combat.AmpLandedProcsTest do
  @moduledoc """
  AMPs on Proc trigger 27 (the holder's spell landed, `Spell.Procs` `@landed_amps`, `@heal_landed_amps`),
  in a real zone instance:

    * Invigorating Shields (Medic): "Landing a direct Shield Heal grants a Defense to the target for 4s"
      (row 146845 casts 83298 at the unit healed). The shield heal is Calm's proxy (41830, a shield heal
      on the caster, group 496).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.Procs
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @medic 4

  # Invigorating Shields (Medic AMP 699): augment 58965, row 146845 casts 83298 at the unit healed.
  @invigorating_shields 699
  @defense_proc 83_298
  # Calm's proxy: a shield heal on the caster (group 496, the Medic's shield heals).
  @calm_shield_heal 41_830

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp holder(ctx, id, amp) do
    player = enter_player(ctx.zone, id, class: @medic, level: 50, position: @pos)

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

  defp shield_heal(ctx, medic),
    do: Instance.cast_spell(ctx.zone, medic, %{spell4_id: @calm_shield_heal, target_id: medic, user_initiated: false})

  test "the class AMPs listen on trigger 27: hits for the hit AMPs, heals for the heal AMPs" do
    hit_rows = [{43_095, 98_456}, {57_747, 138_268}, {57_777, 138_315}]
    heal_rows = [{41_593, 95_574}, {57_073, 136_039}, {58_946, 222_009}, {58_965, 146_845}, {60_677, 146_763}]

    for {spell4, row} <- hit_rows ++ heal_rows do
      assert Procs.listens?(%{spell4_id: spell4, effect_id: row, proc: %{trigger: 27}}), "row #{row}"
    end

    assert 496 in Store.get_spell4_groups(@calm_shield_heal)
  end

  test "Invigorating Shields: a direct shield heal brings the Defense proc on the unit healed", ctx do
    medic = holder(ctx, 961, @invigorating_shields)
    shield_heal(ctx, medic)

    eventually(
      fn -> has?(ctx, medic, @defense_proc) end,
      3_000,
      "no Invigorating Shields proc (#{@defense_proc}) after a shield heal; auras: #{inspect(ids(ctx, medic))}"
    )
  end

  test "without the AMP a shield heal brings no Defense proc", ctx do
    medic = holder(ctx, 962, nil)
    shield_heal(ctx, medic)
    Process.sleep(300)
    refute has?(ctx, medic, @defense_proc)
  end
end
