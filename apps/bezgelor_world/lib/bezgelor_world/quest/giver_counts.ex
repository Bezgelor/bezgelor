defmodule BezgelorWorld.Quest.GiverCounts do
  @moduledoc """
  Quests whose giver is one of the units their step asks for and counts for it as the quest is accepted.

  "Little Barrels of Death" (5265): a Poison Barrel (21627) offers the quest, and the step is to inspect Poison Barrels
  (7657). A recording of the live game (https://www.youtube.com/watch?v=wnkfPYwQB28&t=1192, 2014-10-03) shows the quest
  come into the tracker with one barrel done of five (20 %), in the frame it appears, with no cast. The client's table
  asks for four; that the giver counts there too is assumed. The client's lines fit it:
  "Let's see if I can find more." and "Get me some more samples".

  It is a list because no rule is known. "Release the Hounds" (4948) is also given by a unit its step asks for, and its
  recording (https://www.youtube.com/watch?v=T9pAQAlpZ3Q&t=240) shows 0 % after the accept: the cage that gave the quest
  is opened like the others. The two steps differ in the tables (type 14, a checklist, here and type 12 there), but two
  recordings do not show whether that is the rule.
  """

  @quests [5265]

  @doc "Does the unit that gives `quest_id` count for its step as the quest is accepted?"
  @spec counts?(non_neg_integer()) :: boolean()
  def counts?(quest_id), do: quest_id in @quests
end
