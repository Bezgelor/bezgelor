defmodule BezgelorWorld.Scripts.BlackHoods do
  @moduledoc """
  "The Black Hoods" (Quest2 5070, Whitevale; GitHub #2466): the two agents of the Black Hoods sit among the patrons of the
  Last Man Standing, and the player finds them with the code phrase.

  From the client tables:

    * **The search.** "Find the Black Hood agents disguised as Bar Patrons" (QuestObjective 7452, 0/2) names TargetGroup
      7600: four ordinary patrons and the two agents. The general rules counted any of the six.
    * **The wrong guesses.** The hidden, optional 7207 (TalkToTargetGroup, 0/500) names TargetGroup 2205, the four
      ordinary patrons alone, and the 15 patrons in the bar carry the checklist numbers 1 to 15 (captured spawns). So it
      marks who was asked: the client draws the marker of a talk over the others while the step is open, and 15 never
      fill its 500. The general rules count it.
    * **The agents.** Each has a hidden talk step of his own: 8848 Lazilo (20532), 7465 Zero (20531). Zero's is not
      optional, so a player who did 7452 without him stood before a quest with no step left in the tracker.
    * **The lines**, LocalizedText: the phrase three times (184972, and 198348 and 198350 beside the agents' answers), and
      five answers of the patrons.

  From a recording of retail (<https://www.youtube.com/watch?v=pMD7xT6GlF4&t=1502>; docs/design/designed-values.md, Quests):
  the player says the phrase to whomever they ask; an ordinary patron answers 2 s later, with a line drawn anew each time,
  and the tracker stays at 0%; an agent answers after 4.4 s, and the tracker counts him about 9.3 s after the phrase.

  A talk is the player's own: a second press on the same unit does nothing until it is over, and others can ask the same
  unit meanwhile. It ends when the player leaves the zone or drops the quest. An ordinary patron is asked once: he stays in
  view, and the zone refuses the next press on him (`PlayerQuests.kept_when_used?/1`).
  """
  use BezgelorWorld.Script, map: 51, objectives: [7452, 8848, 7465]

  alias BezgelorWorld.Script.Context

  @quest 5070
  @accepted 1
  @found 7452
  # The places of the steps in the quest's progress: 7452, 7207, 7460, 8846, 8848, 7465.
  @found_index 0
  @meeting_index 2
  @lazilo_index 4
  @zero_index 5
  @wanted 2

  @patrons [20_527, 20_554, 20_555, 21_517]
  @phrase 184_972
  @brush_offs [176_306, 176_307, 176_308, 184_656, 184_657]

  # `step`: his hidden talk step, at `index` of the quest's progress.
  @agents %{
    20_532 => %{step: 8848, index: @lazilo_index, phrase: 198_350, answer: 198_351},
    20_531 => %{step: 7465, index: @zero_index, phrase: 198_348, answer: 198_349}
  }

  @brush_off_ms 2_000
  @answer_ms 4_400
  @found_ms 9_300

  @doc """
  The progress of an accepted quest as a saved log is loaded: while Zero is still to be found, 7452 counts no more than the
  agents found, and "Meet Agent Lazilo" (7460) is open. In a save from before this script 7452 could be full of ordinary
  patrons, and with both meetings done the tracker had no step to show. The agents are in the bar only until 7460 is done
  (Creature2 `prerequisiteIdVisibility` 8901), so it is done again after them. With Zero found the quest can be finished as
  it is, and stays.
  """
  @spec mend(non_neg_integer(), [non_neg_integer()]) :: [non_neg_integer()]
  def mend(@quest, [found | _] = progress) do
    if Enum.at(progress, @zero_index) == 0 do
      progress
      |> List.replace_at(@found_index, min(found, Enum.at(progress, @lazilo_index)))
      |> List.replace_at(@meeting_index, 0)
    else
      progress
    end
  end

  def mend(_quest_id, progress), do: progress

  # The state: the units each player is talking to, `%{player => [unit]}`.
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_activate(%{guid: player}, %{guid: unit, creature_id: creature_id}, _kind, ctx)
      when creature_id in @patrons or is_map_key(@agents, creature_id) do
    if searching?(ctx, player, @agents[creature_id]) and unit not in talks(ctx, player) do
      {talk(player, unit, @agents[creature_id]),
       Map.put(state(ctx), player, [unit | talks(ctx, player)])}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:answer, player, unit}, text_id, ctx) when text_id in @brush_offs,
    do: {[say(unit, text_id)], over(ctx, player, unit)}

  def on_timer({:answer, _player, unit}, text_id, _ctx), do: [say(unit, text_id)]

  def on_timer({:found, player, unit}, step, ctx) do
    {[{:advance_objective, player, step, 1}, {:advance_objective, player, @found, 1}],
     over(ctx, player, unit)}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Dropped: what was asked for it does not count for a quest taken anew.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) when new != @accepted,
    do: break_off(ctx, player)

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx), do: break_off(ctx, player)
  def on_remove_from_map(_entity, _ctx), do: :ok

  defp talk(player, unit, nil),
    do: [
      say(player, @phrase),
      {:timer, {:answer, player, unit}, @brush_off_ms, Enum.random(@brush_offs)}
    ]

  defp talk(player, unit, agent) do
    [
      say(player, agent.phrase),
      {:timer, {:answer, player, unit}, @answer_ms, agent.answer},
      {:timer, {:found, player, unit}, @found_ms, agent.step}
    ]
  end

  defp say(who, text_id), do: {:say, who, {:text_id, text_id}}

  # Does the player still look for the agents, and for this one (nil: an ordinary patron)?
  defp searching?(ctx, player, agent) do
    progress = Context.quest_objectives(ctx, player, @quest) || []

    Context.quest_state(ctx, player, @quest) == @accepted and
      if(agent,
        do: Enum.at(progress, agent.index) == 0,
        else: Enum.at(progress, @found_index) < @wanted
      )
  end

  defp talks(ctx, player), do: Map.get(state(ctx), player, [])

  # The talk with `unit` is over: the state without it.
  defp over(ctx, player, unit) do
    case talks(ctx, player) -- [unit] do
      [] -> Map.delete(state(ctx), player)
      units -> Map.put(state(ctx), player, units)
    end
  end

  defp break_off(ctx, player) do
    case talks(ctx, player) do
      [] ->
        :ok

      units ->
        {for(unit <- units, step <- [:answer, :found], do: {:cancel_timer, {step, player, unit}}),
         Map.delete(state(ctx), player)}
    end
  end
end
