defmodule BezgelorWorld.Scripts.RageLogicRam do
  @moduledoc """
  The pulse of the Rage Logic speeders' Ramming Shield (Spell4 35859): each unit it reached is passed to the asteroid's script
  (`{:signal, :map, :rammed, ...}`), which counts the Ragebots among them on veteran (objective 4688, `Scripts.RageLogicAsteroid`).
  """
  use BezgelorWorld.Script, spell: 35_859

  @impl true
  def on_cast(_player, _spell, [], _ctx), do: :ok
  def on_cast(_player, _spell, targets, _ctx), do: [{:signal, :map, :rammed, targets}]
end
