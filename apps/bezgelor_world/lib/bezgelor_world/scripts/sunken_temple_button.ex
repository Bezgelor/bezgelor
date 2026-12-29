defmodule BezgelorWorld.Scripts.SunkenTempleButton do
  @moduledoc """
  The one button of the Maintenance Probe in "The Sunken Temple" (6794, `Scripts.SunkenTemple`): Spell4 38190 "Destroy
  Probe", on the bar the probe's spell gives (ActionBarShortcutSet 334). The player is
  themselves again, and back at the console when they were in the circuit room.
  """
  use BezgelorWorld.Script, spell: [38_190]

  alias BezgelorWorld.Scripts.SunkenTemple

  @impl true
  def on_cast(player, _spell4_id, _hit, ctx), do: SunkenTemple.destroyed(ctx, player, :button)
end
