defmodule BezgelorWorld.Scripts.HycrestInsurrection.SecurityClearance do
  @moduledoc """
  The Securitybot's scan in "Clearance" (public event 429): Spell4 46792 "Security Clearance", "Scan farmers to add them to the
  database of approved travelers leaving Hycrest", the one button of its bar (`Zone.Mounts.vehicle_bar/1`). Its row for the
  farmers is a RavelSignal to retail's server script; this tells the adventure's director whom the scan found.
  """
  use BezgelorWorld.Script, spell: 46_792

  @impl true
  def on_cast(player, _spell4_id, targets, _ctx), do: [{:signal, :map, "scanned", %{guid: player, units: targets}}]
end
