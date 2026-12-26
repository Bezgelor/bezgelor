defmodule BezgelorWorld.Scripts.GardenGate do
  @moduledoc """
  The Garden Gate of Thayd's Arborian Gardens. Player report 3967: it does not open.

  The gate is in the captured data as a door (entity type 4, Creature2 47494 "Garden Gate - Thayd - Aborian
  Gardens - DWS") on the map prop 2966615, and its Creature2 row makes it a door a player opens: CreationTypeEnum
  4 (Door) with the activate spell 4534 "Generic Spell - Opening Door - Activate" (a 2 s cast within 10 m, a
  single Activate effect). The zone left it unspawned, so the client kept the map's shut prop and there was
  nothing to use. `Zone.Creatures` now spawns it shut (`@scripted_doors`) and this script opens it when its own
  activation succeeds (`{:door, :self, :open}`, StandState State1), as `BezgelorWorld.Scripts.GrimveilCageDoors`
  does.

  Designed (docs/design/designed-values.md, "Garden Gate"): how long it stays open is our choice (`open_ms/0`,
  10 minutes, renewed by every use, as the Grimveil cage doors), then it shuts; it opens again from either side
  the same way. Logs `[GardenGate]`.
  """
  use BezgelorWorld.Script, creature: [47_494]

  require Logger

  alias BezgelorWorld.Script.Context

  @open_ms 600_000

  @doc "How long the gate stays open after it is used (ms)."
  def open_ms, do: @open_ms

  @impl true
  def on_load(_ctx), do: {[], %{uses: 0}}

  @impl true
  def on_activate(player, _unit, :activate, ctx) do
    s = Context.state(ctx)
    uses = s.uses + 1

    Logger.info("[GardenGate] #{Map.get(player, :name)} opens the Garden Gate (use #{uses})")

    {[{:door, :self, :open}, {:timer, :close, @open_ms, uses}], %{s | uses: uses}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Only the latest use closes the gate: an earlier timer finds a newer use and does nothing.
  @impl true
  def on_timer(:close, uses, ctx) do
    if Context.state(ctx).uses == uses, do: [{:door, :self, :close}], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
