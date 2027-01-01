defmodule BezgelorWorld.Scripts.GuardianPyralos.Extinguisher do
  @moduledoc """
  The six extinguishers (Creature2 59569, "Raid Key - Extinguisher") round Guardian Pyralos. Their activate spell, Open
  Valve (69853), is an Activate and a signal (21598) to retail's script: here it tells him, and the Heat Wave goes out
  (`BezgelorWorld.Scripts.GuardianPyralos`).
  """
  use BezgelorWorld.Script, creature: 59_569

  alias BezgelorWorld.Scripts.GuardianPyralos

  @impl true
  def on_activate(_player, _unit, :activate, _ctx),
    do: [{:signal, {:creature_id, GuardianPyralos.creature_id()}, :valve, nil}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
