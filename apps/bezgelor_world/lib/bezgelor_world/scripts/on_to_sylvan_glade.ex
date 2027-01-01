defmodule BezgelorWorld.Scripts.OnToSylvanGlade do
  @moduledoc """
  On to Sylvan Glade (Quest2 7006; Celestion, Hijunga Village; GitHub #3740): the Kurg Caravan Dealer (Creature2 35625)
  asks whether the player wants to travel by Kurg, and a yes is the ride. The yes counts "Talk to the Kurg
  Caravan Dealer" (12987, optional). The client offers nothing on the Kurg beside him.

  From the client tables: the question is Spell4 56766 "Q7006 Embark on the Kurg - CSI" (ClientSideInteraction 994,
  text 494148, a yes/no window of 30 s), which no unit casts; its one effect is QuestAdvanceObjective of step 12987.
  From a recording of the retail quest (https://www.youtube.com/watch?v=2usHgeVfuPU, 0:42 to 1:53): the dealer says
  text 426490 as the window opens, the step stays open until the yes, and the yes puts the player on a Kurg of their
  own at the start of the route (`priv/data/vehicle_routes.json`, 34531) while the dealer's Kurg stays where it is.

  A player who said no can ask again: the client offers the talk while the step is open, and only the yes counts it. A
  player who has it counted and is not in Sylvan Glade yet (a save from before the question, or a ride cut short) has it
  open again at their next login (`BezgelorWorld.Quest.QuestLog`; designed: docs/design/designed-values.md,
  "On to Sylvan Glade"). Each player rides their own Kurg.
  """
  use BezgelorWorld.Script, map: 51, objectives: [12_987]

  alias BezgelorWorld.Script.Context

  @quest 7006
  @dealer 35_625
  @question 56_766
  @line 426_490

  # QuestState Accepted and Achieved.
  @in_log [1, 2]

  @doc """
  The progress of an accepted quest `quest_id` as its log is loaded: the dealer's step open again while the glade is not
  reached, as the ride is owed. Any other quest's as it is.
  """
  @spec owed_ride(non_neg_integer(), [non_neg_integer()]) :: [non_neg_integer()]
  def owed_ride(@quest, [_talk, 0]), do: [0, 0]
  def owed_ride(_quest_id, progress), do: progress

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: @dealer, guid: dealer}, :interact, ctx) do
    if Context.quest_state(ctx, guid, @quest) in @in_log and
         not Context.interaction_open?(ctx, guid, @question),
       do: [{:say, dealer, {:text_id, @line}}, {:player_cast, guid, @question, dealer}],
       else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # The step itself is counted by the question's own effect.
  @impl true
  def on_interaction_answer(guid, @question, :succeeded, _ctx),
    do: [{:ride_from, guid, {:creature_id, @dealer}}]

  def on_interaction_answer(_guid, _spell4_id, _answer, _ctx), do: :ok
end
