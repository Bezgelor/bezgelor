defmodule BezgelorWorld.Combat.AmpKillProcsTest do
  @moduledoc """
  AMPs that act on "Killing a foe ..." (Proc trigger 1, `Spell.Procs` `@kill_amps`), in a real zone
  instance: the AMP's augment spell is put on the player as `Zone.SpecHooks` puts it, the player
  kills a creature with its default attack, and the AMP's spell lands.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}

  # Killing Spree (Warrior AMP 148): "Killing a foe restores 100% health" (row 141788 casts 60979 on
  # the holder). The "100%" is the heal row's multiplier (dataBits00 1.0); its amount is the formula's,
  # 0.5 x Assault Power + 32.86 per level (parameter types 12 and 10), not the whole health bar.
  @killing_spree 148
  @spree_row 141_788

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp warrior(ctx, id, amp) do
    player = enter_player(ctx.zone, id, class: 1, level: 50, position: @pos)

    if amp do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      {world_id, instance} = ctx.zone
      send(GenServer.whereis(Instance.via_tuple(world_id, instance)), {:spec_auras, player, [], [augment]})

      eventually(
        fn ->
          auras = Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}
          Enum.any?(Map.values(auras), &(&1.spell4_id == augment and is_map(&1[:proc])))
        end,
        5_000,
        "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
      )
    end

    player
  end

  # Half the player's own max health (its level's, not a test value above it).
  defp half_health(ctx, player) do
    half = div(player(ctx.zone, player).max_health, 2)
    set_player_health(ctx.zone, player, half)
    half
  end

  # Kill a 1-health creature in front of the player with its default attack.
  defp kill(ctx, player) do
    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 2.0), health: 1)
    Instance.set_target(ctx.zone, player, creature)
    Instance.default_attack(ctx.zone, player)
    eventually(fn -> creature(ctx.zone, creature).ai.state == :dead end, 5_000, "the creature never died")
    # Let the proc's heal land.
    Process.sleep(500)
  end

  test "Killing Spree: a kill heals the holder", ctx do
    player = warrior(ctx, 1, @killing_spree)
    half = half_health(ctx, player)

    kill(ctx, player)

    # The proc fired (its window counts the firing): the kill reached the AMP.
    proc = Enum.find(Map.values(zone_state(ctx.zone).player_info[player].auras), &(&1[:effect_id] == @spree_row))
    assert proc && Map.get(proc.proc, :fired, 0) >= 1, "the kill did not set off Killing Spree's proc: #{inspect(proc)}"

    eventually(
      fn -> player(ctx.zone, player).health >= half + 32 * 50 end,
      2_000,
      "the kill did not heal the player (#{player(ctx.zone, player).health} of #{half})"
    )
  end

  test "without the AMP a kill heals nothing", ctx do
    player = warrior(ctx, 2, nil)
    half = half_health(ctx, player)

    kill(ctx, player)

    # Health regeneration may tick meanwhile (a few hundred); Killing Spree's heal is far more.
    assert player(ctx.zone, player).health < half + 32 * 50
  end
end
