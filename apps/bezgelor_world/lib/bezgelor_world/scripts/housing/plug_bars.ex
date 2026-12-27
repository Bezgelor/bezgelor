defmodule BezgelorWorld.Scripts.Housing.PlugBars do
  @moduledoc """
  The action bars that using a plug's unit shows by itself: the unit's Activate spell is an ActionBarSet aura on the
  player, which has no duration. The Training Grounds' computer (Spell4 41371) and workbench (45094), the Tiki Lounge's
  bell (44781) and board (44851).

  Such a bar goes with its unit: once the plug is removed, replaced or run down, its buttons have nothing to act on, and
  the slot is the house's again (`BezgelorWorld.Zone.HouseBar`). The Wishing Well's bar, which its script puts up, goes
  the same way (`PlugUnits.watch_bar/3`). What the buttons do is each plug's script's.
  """
  use BezgelorWorld.Script, spell: [41_371, 45_094, 44_781, 44_851]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  # Each bar's Spell4 => the Creature2 that shows it.
  @units %{41_371 => 39_214, 45_094 => 46_239, 44_781 => 45_840, 44_851 => 45_957}
  # The player has just used the unit: it is the nearest of its kind, well within this (m).
  @reach 25.0

  @doc "Each bar (Spell4 id) and the unit (Creature2 id) whose use shows it."
  def units, do: @units

  @impl true
  def on_cast(player, bar, _targets, ctx) do
    with %{position: at} <- Context.player(ctx, player),
         %{guid: unit} <- PlugUnits.nearest(ctx, Map.fetch!(@units, bar), at, @reach) do
      [PlugUnits.watch_bar(player, bar, unit)]
    else
      nil -> :ok
    end
  end

  @impl true
  def on_timer({:bar, player, bar}, unit, ctx), do: PlugUnits.bar_watched(ctx, player, bar, unit)
  def on_timer(_name, _data, _ctx), do: :ok
end
