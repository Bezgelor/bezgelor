defmodule BezgelorWorld.Scripts.Housing.RetrisTower do
  @moduledoc """
  The Retris Tower (HousingPlugItem 562, a 1x1 plot plug; GitHub #1020): some 190 m of floating cubes, metres apart, to be
  climbed by jumping. A finished plug stands a common unseen unit in its middle
  (`BezgelorWorld.Housing.Plugs.prop_units/2`); this script gives the players on the plot the jump for it.
  Research: `docs/research/2026-12-25-housing-small-plugs.md`.

  **From the client tables** (reference): Spell4 87455 "Housing 1x1 - Datablock Plug", in the client's words "Retris
  Gravity Adjustment", lasts until it is taken off: 4 times the jump height, a quarter of gravity and no damage from a fall.

  **Designed** (docs/design/designed-values.md, "Retris Tower"): it comes with the first step on the plot, as the tower has
  nothing to use, and is kept as the Low-Grav Pad's is (`BezgelorWorld.Scripts.Housing.LowGravPad.keeps?/2`): over the
  plot at any height, and until the player is down again if they leave it in the air. In a room more than 25 m under the
  plot there is none. Logs `[Script] RetrisTower`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.LowGravPad

  @tower 17_700
  @gravity 87_455
  @look_ms 250
  # How often a residence without a tower is looked at (ms).
  @idle_ms 5_000
  # Half a 1x1 plot (m).
  @half_plot 16.0
  # How far under the tower's ground a player still is on its plot (m): not in a room below it.
  @below 25.0

  @doc "The Creature2 id of the unit in the tower's middle."
  def tower, do: @tower

  @doc "Spell4 87455, the tower's gravity."
  def gravity, do: @gravity

  @doc "Is a player at `position` on the plot of the tower whose middle is at `middle`?"
  @spec on_plot?(tuple(), tuple()) :: boolean()
  def on_plot?({x, y, z}, {mx, my, mz}),
    do: abs(x - mx) <= @half_plot and abs(z - mz) <= @half_plot and y - my >= -@below

  # As with the Low-Grav Pad, but for who is far below the tower's ground.
  defp keeps?({_, y, _} = at, {_, my, _} = middle),
    do: y - my >= -@below and LowGravPad.keeps?(at, middle)

  # `light`: player => their tower.
  @impl true
  def on_load(_ctx), do: {[{:timer, :look, @look_ms}], %{light: %{}}}

  @impl true
  def on_timer(:look, _data, ctx) do
    %{light: light} = Context.state(ctx)

    # (a unit of a plot alone: the creature is a common unseen one)
    towers =
      for %{plot: plot} = t <- Context.creatures(ctx, @tower),
          plot != nil,
          into: %{},
          do: {t.guid, t.position}

    if towers == %{} and light == %{} do
      {[{:timer, :look, @idle_ms}], %{light: %{}}}
    else
      players =
        for %{alive?: true} = p <- Context.players(ctx), into: %{}, do: {p.guid, p.position}

      {stay, gone} =
        Map.split_with(light, fn {player, tower} ->
          is_map_key(players, player) and is_map_key(towers, tower) and
            keeps?(players[player], towers[tower])
        end)

      come =
        for {player, at} <- players,
            not is_map_key(stay, player),
            {tower, middle} <- towers,
            on_plot?(at, middle),
            into: %{},
            do: {player, tower}

      # (from one tower straight to another: it is kept)
      actions =
        for(
          {player, _} <- gone,
          not is_map_key(come, player),
          do: {:remove_aura, player, @gravity}
        ) ++
          for(
            {player, _} <- come,
            not is_map_key(gone, player),
            do: {:apply_aura, player, @gravity}
          )

      {actions ++ [{:timer, :look, @look_ms}], %{light: Map.merge(stay, come)}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, same_instance?: true}, _ctx), do: :ok

  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    %{light: light} = Context.state(ctx)

    if is_map_key(light, player),
      do: {[{:remove_aura, player, @gravity}], %{light: Map.delete(light, player)}},
      else: :ok
  end

  def on_remove_from_map(_entity, _ctx), do: :ok
end
