defmodule BezgelorWorld.Scripts.WarOfTheWilds.Spells do
  @moduledoc """
  The spells a player casts in War of the Wilds that the map script (`Scripts.WarOfTheWilds`) has to hear about: the promotions of the Skeech (Spell4 31725-31733
  "Promote to ..."), the choice between a shrine's two upgrades (31785-31790, the same names on the shrine bars), Request Assistance (31967: a 6 s cast, cooldown 45 s, sets
  a Portable Teleporter Pad down) and Assist Ally (31962: a 1.5 s cast that brings the caster to the pad). The control points and the huts, shrines are activated, not cast: the map script hears those as `on_activate`.
  """
  use BezgelorWorld.Script,
    spell: [31_725, 31_726, 31_727, 31_728, 31_729, 31_730, 31_731, 31_732, 31_733, 31_785, 31_786, 31_787, 31_788, 31_789, 31_790, 31_962, 31_967]

  @impl true
  def on_cast(caster_guid, spell4_id, target_guids, _ctx),
    do: [{:signal, :map, "spell", %{caster: caster_guid, spell: spell4_id, targets: target_guids}}]
end
