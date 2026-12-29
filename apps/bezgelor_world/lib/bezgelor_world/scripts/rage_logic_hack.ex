defmodule BezgelorWorld.Scripts.RageLogicHack do
  @moduledoc """
  "Ragebot Driller Hack" (Spell4 43616, "W1627 Rage Driller Spell - Hack"): the ability beside Rage Logic's objective 1496 on the
  tracker, cast at a Ragebot Driller (2 s, 5 m). Each unit it reached is passed to the asteroid's script
  (`{:signal, :map, :hack, ...}`), which turns the Driller against the Ragebots and counts it (`Scripts.RageLogicAsteroid`).
  """
  use BezgelorWorld.Script, spell: 43_616

  @impl true
  def on_cast(player, _spell, targets, _ctx),
    do: for(unit <- targets, do: {:signal, :map, :hack, %{player: player, unit: unit}})
end
