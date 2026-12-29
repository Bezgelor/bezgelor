defmodule BezgelorWorld.Scripts.RageLogicExit do
  @moduledoc """
  "W1627 - Zone Home - Shiphand: Rage Logic" (Spell4 35940): the activate spell of the mission's ways out, the two Escape Pods in
  Axiom's control room (Creature2 44977) among them. Its one effect is Fluff, which does nothing, so the way out is this script's:
  the player who used the unit sees the departure (`Scripts.RageLogicAxiom`) and leaves the instance. The pods come when the event is
  over (`Scripts.Shiphand.exit_ship/1`).
  """
  use BezgelorWorld.Script, spell: 35_940

  @impl true
  def on_cast(player, _spell, _targets, _ctx), do: [{:signal, :map, :depart, player}]
end
