defmodule BezgelorWorld.Scripts.DiceyDeliveriesUniformOff do
  @moduledoc """
  The Delivery Worker's Uniform of Dicey Deliveries (Quest2 9758 Thayd, 9759 Illium) comes off by itself when the quest
  is handed in, dropped or failed: its bar stands in the action bar's place, so a player who kept it on would be without
  their own abilities. Designed (docs/design/designed-values.md, "Dicey Deliveries' bar"). The uniform's own button is
  `BezgelorWorld.Scripts.DiceyDeliveries`.
  """
  use BezgelorWorld.Script, quest: [9758, 9759]

  @uniforms [76_240, 76_588]
  # QuestState: Accepted, and Achieved (still to be handed in).
  @held [1, 2]

  @impl true
  def on_quest_state_change(%{guid: guid}, _quest_id, new, old, _ctx)
      when old in @held and new not in @held,
      do: for(uniform <- @uniforms, do: {:remove_aura, guid, uniform})

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok
end
