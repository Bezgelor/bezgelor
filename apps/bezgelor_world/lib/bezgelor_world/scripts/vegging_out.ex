defmodule BezgelorWorld.Scripts.VeggingOut do
  @moduledoc """
  "Vegging Out" (Quest2 6665, Celestion): the shroom's Veggie Disguise (Spell4 34861) ends with the quest.

  The disguise's row has no duration, so the player stayed a sprout until they cancelled the buff. Retail's server took
  it off: the client has a spell for that moment, "Celestion - Tract 1 - Q6665 - Veggie Disguise Remove Visuals"
  (53224), with a visual and no effect row, so nothing in the client's own data ends the aura. Which moment that was is
  not in the data. Here it is the hand-in, or the quest no longer running for another reason (abandoned, failed). A
  player who cancelled the disguise before is shown nothing (docs/design/designed-values.md, "Vegging Out").
  """
  use BezgelorWorld.Script, quest: 6665

  alias BezgelorWorld.Script.Context

  @accepted 1
  @achieved 2
  @disguise 34_861
  @remove_visuals 53_224

  @impl true
  def on_quest_state_change(_player, _quest_id, new, _old, _ctx)
      when new in [@accepted, @achieved],
      do: :ok

  def on_quest_state_change(%{guid: guid}, _quest_id, _new, _old, ctx) do
    if Context.has_aura?(ctx, guid, @disguise),
      do: [{:remove_aura, guid, @disguise}, {:visual, guid, @remove_visuals}],
      else: :ok
  end
end
