defmodule BezgelorWorld.Scripts.BayOfBetrayal.Pulse do
  @moduledoc """
  Technopathy's two channels, Draining Energies (Spell4 76096) and Communing (76099): the button of the adventure's
  tracker casts Technopathy (76094), whose Proxy rows start the first on a unit of TargetGroup 12167 (pylons, batteries,
  Battery Packs) and the second on one of 12168 (Eldan tech, augmented creatures, the teleporter's panel). Each pulse of
  either is passed to the adventure's script with the unit it reached (`{:signal, :map, :technopathy, ...}`), which keeps
  the Logic Charge (`Scripts.BayOfBetrayal`).
  """
  use BezgelorWorld.Script, spell: [76_096, 76_099]

  @impl true
  def on_cast(player, spell, targets, _ctx),
    do:
      for(
        unit <- targets,
        do: {:signal, :map, :technopathy, %{player: player, spell: spell, unit: unit}}
      )
end
