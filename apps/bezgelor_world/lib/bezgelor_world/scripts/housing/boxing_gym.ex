defmodule BezgelorWorld.Scripts.Housing.BoxingGym do
  @moduledoc """
  The Speed Bag (Creature2 65247) of the Boxing Gym (HousingPlugItem 521, a 1x2 plot plug; GitHub #1020), beside its
  challenge (`BezgelorWorld.Scripts.Housing.SuperBrawl`). A finished plug stands it and the Punching Bag, a training dummy
  (`BezgelorWorld.Housing.Plugs.prop_units/2`). Research: `docs/research/2026-12-25-housing-party-plugs.md`.

  **From the client tables** (reference): "Speed Bagging" (Spell4 74644) is a beat to keep for 10 s, and who keeps it
  is an "A-OK Kid" (75771, 2:30), with 5% more damage for each stack (text 624013).

  The first spell names the second in a row aimed at its caster, whose own rows are aimed at a target it does not have,
  so this script puts it on the player.
  """
  use BezgelorWorld.Script, map: 1229

  @speed_bag 65_247
  @warmed_up 75_771

  @doc "The Spell4 id of what a player who keeps the beat gets."
  def warmed_up, do: @warmed_up

  # (the bag's use counts once its beat is kept)
  @impl true
  def on_activate(%{guid: player}, %{creature_id: @speed_bag}, :activate, _ctx),
    do: [{:apply_aura, player, @warmed_up}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
