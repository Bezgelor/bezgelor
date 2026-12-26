defmodule BezgelorWorld.Scripts.Housing.Festival do
  @moduledoc """
  Festival Tier 1 (HousingPlugItem 152, a 1x1 plot plug; GitHub #1020), food and drink at home (text 379983).
  A finished plug has a Food Table (Creature2 39909, "Festival Active Prop") over the picnic table its cell
  lays (`BezgelorWorld.Housing.Plugs.prop_units/2`). Research: `docs/research/2026-12-25-housing-party-plugs.md`.

  **From the client tables** (reference): the table's use, "Activating", 2 s, which gives nothing by itself; and "Eat"
  (Spell4 82373, "Basic Healing Only"), the spell of the plain food that vendors sell: 6 s of eating, with some health
  and focus each second.

  **Designed** (docs/design/designed-values.md, "Festival Tier 1"): that whoever uses the table eats so. It gives no
  item and no lasting bonus.
  """
  use BezgelorWorld.Script, map: 1229

  @table 39_909
  @eat 82_373

  @doc "The Spell4 id of the meal."
  def meal, do: @eat

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @table}, kind, _ctx)
      when kind in [:activate, :plain],
      do: [{:player_cast, player, @eat, player}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
