defmodule BezgelorWorld.Spell.SettlerAttributeBarTest do
  @moduledoc """
  The Settler "Basic Attribute Enhancement Station" (Creature2 25697, GitHub #2580): using it casts
  31308 "Attribute Action Bar", whose ActionBarSet row (57961) shows ActionBarShortcutSet 229 (the
  Damage, Heal and Defense boosters 31310, 31314, 31315) in the floating bar slot (7). Its Proc rows
  cast 31317 "Settler Template - Remove Action Bar" when the holder moves (row 57987, trigger 11)
  and when it casts one of the boosters (row 132902, trigger 10, spell group 476).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @bar_spell 31_308

  setup do
    {zone, _world_id} = start_zone()
    player = enter_player(zone, 1, position: @pos, health: 100_000, class: 1, level: 10, report: false)
    {:ok, zone: zone, player: player}
  end

  defp auras(ctx), do: zone_state(ctx.zone).player_info[ctx.player] |> Map.get(:auras, %{}) |> Map.values()
  defp bar?(ctx), do: Enum.any?(auras(ctx), &match?(%{action_bar: %{shortcut_set: 7, set_id: 229}}, &1))

  defp show_bar(ctx) do
    cast(ctx.zone, ctx.player, {:spell4, @bar_spell}, ctx.player, 90)
    eventually(fn -> bar?(ctx) end, 5_000, "no Attribute bar after 31308")
  end

  test "walking away takes the bar away", ctx do
    show_bar(ctx)
    {x, y, z} = @pos

    for n <- 1..3 do
      move(ctx.zone, ctx.player, {x + n * 1.5, y, z})
      Process.sleep(250)
    end

    eventually(fn -> not bar?(ctx) end, 3_000, "the Attribute bar stayed while walking")
  end

  test "the tier 2 bar (31417) goes away on walking too", ctx do
    cast(ctx.zone, ctx.player, {:spell4, 31_417}, ctx.player, 92)
    tier2? = fn -> Enum.any?(auras(ctx), &match?(%{action_bar: %{set_id: 232}}, &1)) end
    eventually(tier2?, 5_000, "no tier 2 Attribute bar after 31417")
    {x, y, z} = @pos

    for n <- 1..3 do
      move(ctx.zone, ctx.player, {x + n * 1.5, y, z})
      Process.sleep(250)
    end

    eventually(fn -> not tier2?.() end, 3_000, "the tier 2 bar stayed while walking")
  end

  test "a press of a booster on the bar casts it", ctx do
    show_bar(ctx)

    assert :cast =
             Instance.bar_button(ctx.zone, ctx.player, %{
               set: 7,
               index: 0,
               target: ctx.player,
               position: nil,
               client_cast_id: 91
             })

    # The Damage Booster (31310) lands, or at least its cast takes the bar away (row 132902).
    eventually(
      fn -> Enum.any?(auras(ctx), &(&1.spell4_id == 31_310)) or not bar?(ctx) end,
      3_000,
      "the press did nothing"
    )
  end
end
