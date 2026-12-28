defmodule BezgelorWorld.Scripts.OnRecord do
  @moduledoc """
  On Record (Quest2 7419, both factions; Malgrave, Area 77; GitHub #3419): the Protostar Formbot (Creature2 35876) puts
  the four yes/no questions of its safety quiz to the player, one at each talk. Every answer counts, a yes and a no
  alike: the quiz cannot be passed (LocalizedText 326851 says so).

  From the client tables: the questions, each a spell whose cast opens the client's yes/no window (Spell4 39700 to
  39703, "Q7419 - On Record- Question 1" to "4", ClientSideInteraction 477 to 480); the Formbot's remark on each answer
  and the call that ends the quiz (CommunicatorMessages 3562 to 3571); the talks (objective 13590, TalkTo, a count of
  1000) and the four answers (objective 13589).

  From a recording of the retail quest (https://www.youtube.com/watch?v=o8PcWYjWyXc&t=4870): one Formbot; the window at
  the talk, with no greeting, as a cast of the player's own (the global cooldown runs on the action bar); at each answer
  the remark in a bubble at the Formbot, 25 % and a cheer of the player; the call with its portrait as the last answer is
  given. The recording answers yes each time.

  Designed (docs/design/designed-values.md, "On Record's quiz"): at a no the player makes the gesture for it, which is the
  animation the client's row of the window names; a talk from farther than 6 m opens no window; and a window the player
  walked away from does not count.
  """
  use BezgelorWorld.Script, map: 1061, objectives: [13_589]

  alias BezgelorWorld.Script.Context

  @quest 7419
  @accepted 1
  @answers 13_589

  @formbot 35_876
  # The reach of the client's talk key (`BezgelorWorld.Handler.NpcHandler`). A targeted Formbot can be talked to from any
  # distance.
  @reach 6.0

  # The client fails a yes/no window once the player is more than 5 m from where it opened, and sends the same answer as
  # for a no (docs/research/2026-10-11-npe.md, section 11). The server's position can be a little behind.
  @left_behind 4.5

  # VisualEffect rows of one animation each: Default_Emote_Cheer, Default_Emote_No (ClientSideInteraction 477 to 480,
  # visualEffectIdCaster02).
  @cheer 7692
  @refuse 21_591

  # `{Spell4 id, the remark on a yes, on a no}`, in order.
  @questions [
    {39_700, 326_881, 326_888},
    {39_701, 326_898, 326_903},
    {39_702, 326_908, 326_949},
    {39_703, 326_956, 326_995}
  ]

  # The call that ends the quiz and sends the player back to the giver (LocalizedText 326851).
  @complete 3562

  @doc "The questions in order: `{Spell4 id, the remark's LocalizedText for a yes, for a no}`."
  def questions, do: @questions

  # State: player guid => where its window opened.
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_activate(
        %{guid: guid, position: position},
        %{creature_id: @formbot} = formbot,
        _kind,
        ctx
      ) do
    with true <- Context.distance(position, formbot.position) <= @reach,
         {spell4_id, _yes, _no} <- question(ctx, guid),
         false <- Context.interaction_open?(ctx, guid, spell4_id) do
      # The cast's start opens the window.
      {[{:player_cast, guid, spell4_id, formbot.guid, pressed: true}],
       Map.put(opened(ctx), guid, position)}
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{guid: guid}, ctx), do: {[], Map.delete(opened(ctx), guid)}

  # The client sends success for a yes and failure for a no, for the window closed with its X, after its minute and once
  # the player has left it behind; only the last can be told from a no.
  @impl true
  def on_interaction_answer(guid, spell4_id, answer, ctx) do
    with {^spell4_id, yes, no} <- question(ctx, guid) do
      left = Map.delete(opened(ctx), guid)

      if answer == :cancelled or (answer == :failed and left_behind?(ctx, guid)) do
        {[], left}
      else
        {remark, gesture} = if answer == :succeeded, do: {yes, @cheer}, else: {no, @refuse}

        {[
           {:say, {:creature_id, @formbot}, {:text_id, remark}},
           {:visual_effect, guid, gesture},
           {:advance_objective, guid, @answers, 1}
         ] ++ call(guid, spell4_id), left}
      end
    else
      _ -> :ok
    end
  end

  defp call(guid, spell4_id) do
    case List.last(@questions) do
      {^spell4_id, _yes, _no} -> [{:talking_head, guid, @complete}]
      _ -> []
    end
  end

  defp opened(ctx), do: state(ctx) || %{}

  defp left_behind?(ctx, guid) do
    with {_, _, _} = from <- opened(ctx)[guid],
         %{position: position} <- Context.player(ctx, guid) do
      Context.distance(from, position) > @left_behind
    else
      _ -> false
    end
  end

  # The question the player is at (as many are answered as the step has counted), or nil.
  defp question(ctx, guid) do
    with @accepted <- Context.quest_state(ctx, guid, @quest),
         [_talks, answered] <- Context.quest_objectives(ctx, guid, @quest) do
      Enum.at(@questions, answered)
    else
      _ -> nil
    end
  end
end
