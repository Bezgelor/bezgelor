defmodule BezgelorWorld.Scripts.Housing.GeyserGully do
  @moduledoc """
  The Geyser Gully (HousingPlugItem 537, a 1x1 plot plug; GitHub #1020): its three geysers throw a player who steps into
  one into the air. A finished plug stands an unseen unit in the vent of each
  (`BezgelorWorld.Housing.Plugs.prop_units/2`). Research: `docs/research/2026-12-25-housing-small-plugs.md`.

  **From the client tables** (reference): Spell4 82015 names the plug. It throws whoever casts it 35 to 40 m along their
  way and 40 m up, in 4 s, and takes the damage of their falls away for 5 s. The achievement "Water Dancer" (6214) counts
  it, ten times.

  **Designed** (docs/design/designed-values.md, "Geyser Gully"): that stepping into the water is what casts it, how far a
  geyser reaches, and that one that has not thrown a player who stays in it tries again after `again_ms/0`. The three
  geysers always blow in the client, so they always throw. Logs `[Script] GeyserGully`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context

  @jet 36_094
  @leap 82_015
  @look_ms 250
  # How often a residence without a geyser is looked at (ms).
  @idle_ms 5_000
  @again_ms 3_000
  # The reach of a geyser (m): from the middle of its vent on the level, and from a little under it to over its rim.
  @radius 1.5
  @below 1.0
  @above 2.5

  @doc "The Creature2 id of the unit in a vent."
  def jet, do: @jet

  @doc "Spell4 82015, the leap."
  def leap, do: @leap

  @doc "How long a player who stays in a geyser waits for the next leap (ms)."
  def again_ms, do: @again_ms

  @doc "Is a player at `position` in the geyser whose vent is at `vent`?"
  @spec in_jet?(tuple(), tuple()) :: boolean()
  def in_jet?({x, y, z}, {vx, vy, vz}) do
    dy = y - vy

    (x - vx) ** 2 + (z - vz) ** 2 <= @radius ** 2 and dy >= -@below and dy <= @above
  end

  # `thrown`: the players in a geyser => when it threw them last.
  @impl true
  def on_load(_ctx), do: {[{:timer, :look, @look_ms}], %{thrown: %{}}}

  @impl true
  def on_timer(:look, _data, ctx) do
    %{thrown: thrown} = Context.state(ctx)

    # (a unit of a plot alone: the creature is a common unseen one)
    case for(%{plot: plot} = jet <- Context.creatures(ctx, @jet), plot != nil, do: jet.position) do
      [] ->
        {[{:timer, :look, @idle_ms}], %{thrown: %{}}}

      vents ->
        now = Context.now(ctx)

        wet =
          for %{alive?: true} = p <- Context.players(ctx),
              Enum.any?(vents, &in_jet?(p.position, &1)),
              do: p.guid

        go = for guid <- wet, now - Map.get(thrown, guid, now - @again_ms) >= @again_ms, do: guid

        {for(guid <- go, do: {:apply_aura, guid, @leap}) ++ [{:timer, :look, @look_ms}],
         %{thrown: thrown |> Map.take(wet) |> Map.merge(Map.new(go, &{&1, now}))}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
