defmodule BezgelorWorld.Scripts.SnowblowerSuitOff do
  @moduledoc """
  The power suits of Snowblower Stoppage (Quest2 10034 Illium, 10035 Thayd) come off by themselves when their work is
  done (GitHub #3059).

  **The sixth jumpstart** takes the suit off. A recording of the retail quest (an Exile in Thayd, 2015,
  https://www.youtube.com/watch?v=nmeGwN544fg&t=300, 5:01): the player's own bar is back 0.4 s after the sixth Static
  Charge, and the third button was not pressed.

  **A quest dropped or failed** before that takes it off too: that part is ours (docs/design/designed-values.md,
  "Snowblower Stoppage's suits").

  The suit's own button is `BezgelorWorld.Scripts.SnowblowerSuit`; a wearer who leaves the city is
  `BezgelorWorld.Scripts.SnowblowerSuitCity`'s.
  """
  use BezgelorWorld.Script, quest: [10_034, 10_035]

  @suits [80_397, 83_529]
  # "Jumpstart Snowblowers with Static Charges" (objectives 19132 and 21154), six of them.
  @jumpstart_index 1
  @jumpstarts 6
  # QuestState: Accepted, and Achieved (still to be handed in).
  @held [1, 2]

  @impl true
  def on_objective_update(%{guid: guid}, _quest_id, @jumpstart_index, progress, _ctx)
      when progress >= @jumpstarts,
      do: take_off(guid)

  def on_objective_update(_player, _quest_id, _index, _progress, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: guid}, _quest_id, new, old, _ctx)
      when old in @held and new not in @held,
      do: take_off(guid)

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  defp take_off(guid), do: for(suit <- @suits, do: {:remove_aura, guid, suit})
end
