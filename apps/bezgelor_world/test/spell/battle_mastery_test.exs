defmodule BezgelorWorld.Spell.BattleMasteryTest do
  @moduledoc """
  GitHub #2550: the Stalker AMP Battle Mastery (800, Spell4 60842), "Dropping below 30% Suit Power grants
  an Empower for 5s. Empower: Damage is increased by 12%". Its row 147518 is a Proc on trigger 105 (the
  holder paid a cast's innate cost) casting the Empower (60843, three UnitPropertyModifier rows on the
  damage multipliers), held by 31382 (Suit Power, Prerequisite type 71, below 30). The server fired no
  trigger 105, so the Empower never came.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @neutralize 59_530

  setup do
    {zone, world_id} = start_zone()

    player =
      enter_player(zone, 1, position: @pos, health: 100_000, class: 5, level: 50, report: false)

    foe = spawn_creature(world_id, ahead(@pos, 0.0, 3.0), health: 1_000_000, level: 50)
    {:ok, zone: zone, player: player, foe: foe}
  end

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]
  defp suit_power(ctx), do: get_in(info(ctx), [:vitals, 8]) || 0

  defp has?(ctx, spell4_id),
    do:
      info(ctx) |> Map.get(:auras, %{}) |> Map.values() |> Enum.any?(&(&1.spell4_id == spell4_id))

  defp drain_to(ctx, value) do
    Instance.change_vital(ctx.zone, ctx.player, 8, value - suit_power(ctx))
    eventually(fn -> abs(suit_power(ctx) - value) < 5 end, 2_000, "Suit Power did not change")
  end

  defp neutralize(ctx, n) do
    before = suit_power(ctx)
    cast(ctx.zone, ctx.player, {:spell4, @neutralize}, ctx.foe, n)
    eventually(fn -> suit_power(ctx) < before end, 3_000, "Neutralize spent no Suit Power")
  end

  test "spending Suit Power below 30% grants the Empower, above it does not", ctx do
    Instance.cast_spell(ctx.zone, ctx.player, %{
      spell4_id: 60_842,
      target_id: ctx.player,
      user_initiated: false
    })

    eventually(fn -> has?(ctx, 60_842) end, 2_000, "the AMP's passive is not on")

    # 60 - 15 leaves 45: no Empower.
    drain_to(ctx, 60)
    neutralize(ctx, 1)
    Process.sleep(300)
    refute has?(ctx, 60_843)

    # 40 - 15 leaves 25: the Empower.
    Process.sleep(1_300)
    drain_to(ctx, 40)
    neutralize(ctx, 2)
    eventually(fn -> has?(ctx, 60_843) end, 2_000, "no Empower below 30% Suit Power")
  end
end
