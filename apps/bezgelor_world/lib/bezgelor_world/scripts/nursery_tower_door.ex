defmodule BezgelorWorld.Scripts.NurseryTowerDoor do
  @moduledoc """
  The Eldan Door of the Nursery Tower in Blighthaven (Grimvault, world 1061), in front of the teleporter of
  "Scorched Wings" (9229; issue 1200: the doors to the teleporter room do not open).

  The door (Creature2 54035, "Eldan Door - Grimvault Tract 3.3 - BB9") is in the captured data as an object
  spawn of entity type 4 on the map's prop 3524396, and its Creature2 row makes it a door a player opens:
  CreationTypeEnum 4 (Door), activate spell 35174 (Activate, and busy for 10 s) within 5 m, a 2 s cast and the
  prompt "Opening" (text 511276). The zone loader leaves doors out unless a script opens them, so the client
  kept the map's shut prop and offered nothing. `Zone.Creatures` now spawns it shut (`@scripted_doors`) and
  this script opens it when its own activation succeeds, as the Grimveil cage doors
  (`BezgelorWorld.Scripts.GrimveilCageDoors`). It is one unit for everyone, and it opens from either side.

  Designed (docs/design/designed-values.md, "The Nursery Tower"): how long it stays open (`open_ms/0`, 10
  minutes, renewed by every use). Logs `[NurseryTowerDoor]`.
  """
  use BezgelorWorld.Script, creature: [54_035]

  require Logger

  alias BezgelorWorld.Script.Context

  @open_ms 600_000

  @doc "How long the door stays open after it is used (ms)."
  def open_ms, do: @open_ms

  @impl true
  def on_load(_ctx), do: {[], %{uses: 0}}

  @impl true
  def on_activate(player, _unit, :activate, ctx) do
    s = Context.state(ctx)
    uses = s.uses + 1

    Logger.info("[NurseryTowerDoor] #{Map.get(player, :name)} opens the door (use #{uses})")

    {[{:door, :self, :open}, {:timer, :close, @open_ms, uses}], %{s | uses: uses}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Only the latest use closes the door.
  @impl true
  def on_timer(:close, uses, ctx) do
    if Context.state(ctx).uses == uses, do: [{:door, :self, :close}], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
