defmodule BezgelorWorld.Scripts.TrialOfKnowledge do
  @moduledoc """
  Trial of Knowledge (Quest2 6344, Dominion; Wilderrun, Fort Vigilance; GitHub #1285): Vigilant Priest Sabina (Creature2
  28226) asks four questions, her three scribes each give an answer, and the player goes to the scribe with the right one.

  From the client tables: five questions, the three answers to each and her two replies (LocalizedText, which no table
  names, so that the server has to send them); the count of four (objective 9817); and "Repeat the Question" (Spell4 41918),
  whose RavelSignal went to retail's script.

  From a recording of the retail quest (https://www.youtube.com/watch?v=zzzW24AIrSA&t=1585): the hint about the ability
  3.5 s after the quest is taken and the first question 8.5 s after it; the question in a panel, which closes at the
  answer, and said by the priest; the scribes' answers 5, 9.5 and 14 s later, in an order of their own each time, as is who
  has the right one; an answer can be given before all have spoken; her reply, and the next question 10 s after the answer.

  Designed (docs/design/designed-values.md, "The questions of Trial of Knowledge"): a wrong answer counts nothing and
  another question follows; the lines go to the player who is asked alone; away from the priest nothing is asked.
  """
  use BezgelorWorld.Script, map: 22, objectives: [9817]

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.{ServerStoryPanelCustomShow, ServerStoryPanelHide}
  alias BezgelorWorld.Script.Context

  @quest 6344
  @accepted 1
  @achieved 2
  @answers 9817
  @count 4

  @priest 28_226
  @scribes [28_453, 40_156, 40_157]

  # ChatChannelType NPCSay.
  @npc_say 20

  # "To repeat the current question and answers, use the objective ability."
  @hint 444_987

  @hint_after_ms 3_500
  @first_after_ms 8_500
  @next_after_ms 10_000
  @reply_after_ms 1_500
  @answers_after_ms [5_000, 9_500, 14_000]
  @hint_panel_ms 5_000
  # It closes at the answer. The recording has one for 16 s; how long it stays without an answer is ours.
  @question_panel_ms 30_000

  # The sanctuary is about 15 m across.
  @earshot 30.0

  # `{question, right answer, wrong answers, reply to the right one, reply to a wrong one}`.
  @questions [
    {369_674, 369_714, [369_695, 369_708], 370_117, 370_131},
    {369_685, 369_715, [369_703, 369_709], 370_118, 370_147},
    {369_687, 369_716, [369_700, 369_710], 370_121, 370_137},
    {374_752, 369_717, [369_705, 369_711], 370_123, 370_145},
    {369_689, 369_718, [369_706, 374_749], 370_128, 370_146}
  ]

  @doc "The questions: `{question, right answer, wrong answers, reply to the right one, reply to a wrong one}`, LocalizedText ids."
  def questions, do: @questions

  # A trial: the question that stands (nil between two), its answers as `{scribe, text, right?}` in the order they are
  # said, the questions answered right, and the last one asked. The state is player guid => trial.
  @begun %{question: nil, answers: [], done: [], last: nil}

  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_quest_state_change(%{guid: guid}, @quest, @accepted, _old, ctx) do
    {[{:timer, {:hint, guid}, @hint_after_ms}, {:timer, {:ask, guid}, @first_after_ms}],
     Map.put(state(ctx), guid, @begun)}
  end

  # (The reply to the fourth right answer is still to come.)
  def on_quest_state_change(%{guid: guid}, @quest, @achieved, _old, ctx),
    do: {[], Map.delete(state(ctx), guid)}

  def on_quest_state_change(%{guid: guid}, @quest, _new, _old, ctx),
    do:
      {[{:cancel_timer, {:hint, guid}}, {:cancel_timer, {:ask, guid}} | hush(guid)],
       Map.delete(state(ctx), guid)}

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{guid: guid}, ctx), do: {[], Map.delete(state(ctx), guid)}

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: scribe}, _kind, ctx) when scribe in @scribes do
    case state(ctx)[guid] do
      # A player who came back to a trial begun before: it goes on.
      nil -> ask(ctx, guid)
      %{question: nil} -> :ok
      trial -> answered(ctx, guid, trial, scribe)
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # "Repeat the Question" (`BezgelorWorld.Scripts.TrialOfKnowledge.Repeat`).
  @impl true
  def on_signal(:repeat_the_question, guid, ctx) do
    case state(ctx)[guid] do
      nil -> ask(ctx, guid)
      %{question: nil} -> :ok
      trial -> put_question(ctx, guid, trial)
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({:hint, guid}, _data, ctx),
    do: if(asked?(ctx, guid), do: panel(guid, @hint, @hint_panel_ms), else: :ok)

  def on_timer({:ask, guid}, _data, ctx), do: ask(ctx, guid)
  def on_timer({:answer, guid, _n}, {scribe, text_id}, ctx), do: line(ctx, guid, scribe, text_id)
  def on_timer({:reply, guid}, text_id, ctx), do: line(ctx, guid, @priest, text_id)
  def on_timer(_name, _data, _ctx), do: :ok

  # One of the questions not yet answered right, and not the last one again: her reply to a wrong answer gives the right one.
  defp ask(ctx, guid) do
    if asked?(ctx, guid) do
      trial = state(ctx)[guid] || @begun
      n = Enum.random(Enum.to_list(0..(length(@questions) - 1)) -- [trial.last | trial.done])
      {_question, right, [wrong, other], _yes, _no} = Enum.at(@questions, n)

      answers =
        [{right, true}, {wrong, false}, {other, false}]
        |> Enum.shuffle()
        |> Enum.zip_with(Enum.shuffle(@scribes), fn {text_id, right?}, scribe ->
          {scribe, text_id, right?}
        end)

      trial = %{trial | question: n, answers: answers, last: n}
      {put_question(ctx, guid, trial), Map.put(state(ctx), guid, trial)}
    else
      {[], Map.delete(state(ctx), guid)}
    end
  end

  defp put_question(ctx, guid, trial) do
    {question, _right, _wrong, _yes, _no} = Enum.at(@questions, trial.question)

    answers =
      for {{scribe, text_id, _right?}, ms, n} <-
            Enum.zip([trial.answers, @answers_after_ms, [0, 1, 2]]),
          do: {:timer, {:answer, guid, n}, ms, {scribe, text_id}}

    line(ctx, guid, @priest, question) ++ panel(guid, question, @question_panel_ms) ++ answers
  end

  defp answered(ctx, guid, trial, scribe) do
    {_question, _right, _wrong, yes, no} = Enum.at(@questions, trial.question)
    {_scribe, _text_id, right?} = List.keyfind(trial.answers, scribe, 0)

    {reply, counted, done} =
      if right?,
        do: {yes, [{:advance_objective, guid, @answers, 1}], [trial.question | trial.done]},
        else: {no, [], trial.done}

    next =
      if right? and answered_before(ctx, guid) + 1 >= @count,
        do: [],
        else: [{:timer, {:ask, guid}, @next_after_ms}]

    {hush(guid) ++ counted ++ [{:timer, {:reply, guid}, @reply_after_ms, reply} | next],
     Map.put(state(ctx), guid, %{trial | question: nil, answers: [], done: done})}
  end

  defp answered_before(ctx, guid) do
    case Context.quest_objectives(ctx, guid, @quest) do
      [n | _] -> n
      _ -> 0
    end
  end

  # The player has the trial to do and is with the priest.
  defp asked?(ctx, guid) do
    with @accepted <- Context.quest_state(ctx, guid, @quest),
         %{position: at} <- Context.player(ctx, guid),
         [%{position: priest} | _] <- Context.living(ctx, @priest) do
      Context.distance(at, priest) <= @earshot
    else
      _ -> false
    end
  end

  # No more answers to the question, and its panel away.
  defp hush(guid),
    do: [
      {:packet, guid, %ServerStoryPanelHide{}}
      | for(n <- 0..2, do: {:cancel_timer, {:answer, guid, n}})
    ]

  # (Without the hide the client closes the new panel when the time of the one before is up.)
  defp panel(guid, text_id, ms),
    do: [
      {:packet, guid, %ServerStoryPanelHide{}},
      {:packet, guid, ServerStoryPanelCustomShow.new(:default, text_id, duration_ms: ms)}
    ]

  # Said to the player alone: two players are asked different questions at the same scribes.
  defp line(ctx, guid, creature_id, text_id) do
    with [%{guid: unit, name: name} | _] <- Context.living(ctx, creature_id),
         {:ok, text} <- BezgelorData.get_text(text_id) do
      [
        {:packet, guid,
         %ServerChat{channel_type: @npc_say, from_name: name || "", text: text, unit_id: unit}}
      ]
    else
      _ -> []
    end
  end
end

defmodule BezgelorWorld.Scripts.TrialOfKnowledge.Repeat do
  @moduledoc """
  "Repeat the Question" (Spell4 41918, 15 s cooldown): the quest ability of Trial of Knowledge
  (`BezgelorWorld.Quest.Abilities`). Its one row is a signal to retail's script; here it has the priest ask again.
  """
  use BezgelorWorld.Script, spell: 41_918

  @impl true
  def on_cast(player, _spell4_id, _targets, _ctx),
    do: [{:signal, :map, :repeat_the_question, player}]
end
