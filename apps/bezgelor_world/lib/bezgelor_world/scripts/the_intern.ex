defmodule BezgelorWorld.Scripts.TheIntern do
  @moduledoc """
  "The Intern" (Quest2 5832, Whitevale, Prosperity Junction; GitHub #1791): the quiz of "Who Wants to Be an
  Intern". Its step, "Answer the Game Show Host's questions" (QuestObjective 8872, 3), counted a press of the
  Game Show Host 26210, and two more hosts had been stood beside the captured one so that three could be
  pressed. The questions and answers are in the client tables; what ran them was retail's server script.

  From the client:

    * three question spells, 31717, 32252 and 32253 ("Q5832 - The Intern - Question 1 / 2 / 3"), whose only
      effect shows an action bar: ActionBarShortcutSet 245, 252 and 253, three answers each;
    * nine answer spells ("Question 1 - Answer 1 - Action Bar Button" and so on), whose only effect is a
      RavelSignal, with the answer as their tooltip;
    * the host's lines: the opening 224128, "Here's your next question." 224250, "Here's your final question."
      224251 and the questions 224093 to 224095 (LocalizedText), and one reply for every answer, nine
      server-played CommunicatorMessages rows with his portrait. Their ids run by answer: 2581 to 2583 are the
      first answers' of the three questions, 2662 to 2664 the second's, 2665 to 2667 the third's, and the
      wording agrees ("A 2B classification..." for "Classification 2B: Rush"). Every reply accepts its answer:
      there is no wrong one;
    * Prerequisites 8957, 8960 and 8961: the count of 8872 is 0, 1, 2, one for each question.

  So a talk with the host asks the question after those answered and shows its bar; an answer plays its reply,
  takes the bar away and counts one, and the next talk asks the next question. A talk while the bar is up asks
  the same question once more. The bar goes when the player walks away from the host (`Host`) or gives the
  quest up. Designed (docs/design/designed-values.md, "The Intern: the quiz").
  """
  use BezgelorWorld.Script, map: 51, objectives: [8872]

  alias BezgelorWorld.Script.Context

  @quest 5832
  @accepted 1
  # The quest's objectives by index: 0 the hidden count of talks (8857), 1 the answers (8872).
  @answers_index 1
  @answers 8872
  @host 26_210

  # {the question's spell, the line before it, the question}, in order.
  @questions [
    {31_717, 224_128, 224_093},
    {32_252, 224_250, 224_094},
    {32_253, 224_251, 224_095}
  ]

  # Answer spell => {index of its question, the host's reply (CommunicatorMessages)}.
  @replies %{
    31_718 => {0, 2581},
    31_719 => {0, 2662},
    31_720 => {0, 2665},
    32_246 => {1, 2582},
    32_247 => {1, 2663},
    32_248 => {1, 2666},
    32_249 => {2, 2583},
    32_250 => {2, 2664},
    32_251 => {2, 2667}
  }

  # Designed: the time from the line before a question to the question.
  @question_ms 3_000

  def host, do: @host
  def question_ms, do: @question_ms
  def questions, do: @questions
  def replies, do: @replies

  @doc """
  Is Creature2 `creature_id` the Game Show Host? He is talked to once for each question, so he stays in the
  player's view after a use that counted (`Zone.Instance`'s used units).
  """
  def host?(creature_id), do: creature_id == @host

  @doc "The actions that take every question's bar from the player."
  def clear(player), do: for({spell, _, _} <- @questions, do: {:remove_aura, player, spell})

  # -- the question ----------------------------------------------------------------------------------

  @impl true
  def on_activate(%{guid: player}, %{guid: host, creature_id: @host}, _kind, ctx) do
    with index when is_integer(index) <- open_question(ctx, player) do
      {spell, lead, question} = Enum.at(@questions, index)

      if Context.has_aura?(ctx, player, spell),
        do: [{:say, host, {:text_id, question}}],
        else:
          clear(player) ++
            [
              {:apply_aura, player, spell},
              {:say, host, {:text_id, lead}},
              {:timer, {:question, player}, @question_ms, {index, host}}
            ]
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # The question is asked while it is the one being answered: an answer given before it is not asked it.
  @impl true
  def on_timer({:question, player}, {index, host}, ctx) do
    {spell, _, question} = Enum.at(@questions, index)

    if Context.has_aura?(ctx, player, spell),
      do: [{:say, host, {:text_id, question}}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- the answer ------------------------------------------------------------------------------------

  @impl true
  def on_signal(:intern_answer, %{player: player, spell: spell}, ctx) do
    {index, reply} = Map.fetch!(@replies, spell)
    {question, _, _} = Enum.at(@questions, index)

    if open_question(ctx, player) == index and Context.has_aura?(ctx, player, question),
      do: [
        {:remove_aura, player, question},
        {:cancel_timer, {:question, player}},
        {:talking_head, player, {:message, reply}},
        {:advance_objective, player, @answers, 1}
      ],
      else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # The quest given up, or done: no bar is left.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, _ctx) when new != @accepted,
    do: [{:cancel_timer, {:question, player}} | clear(player)]

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # The index of the question the player is to answer (the count of those answered), or nil.
  defp open_question(ctx, player) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         progress when is_list(progress) <- Context.quest_objectives(ctx, player, @quest),
         answered when is_integer(answered) and answered < length(@questions) <-
           Enum.at(progress, @answers_index) do
      answered
    else
      _ -> nil
    end
  end

  defmodule Host do
    @moduledoc "The Game Show Host (26210): a player who walks away from him loses the question's bar (`BezgelorWorld.Scripts.TheIntern`)."
    use BezgelorWorld.Script, creature: 26_210, range: 20.0

    @impl true
    def on_exit_range(%{guid: player}, _ctx), do: BezgelorWorld.Scripts.TheIntern.clear(player)
  end

  defmodule Answers do
    @moduledoc "The nine answers of the quiz, told to the quest's map script (`BezgelorWorld.Scripts.TheIntern`)."
    use BezgelorWorld.Script,
      spell: [31_718, 31_719, 31_720, 32_246, 32_247, 32_248, 32_249, 32_250, 32_251]

    @impl true
    def on_cast(player, spell4_id, _targets, _ctx),
      do: [{:signal, :map, :intern_answer, %{player: player, spell: spell4_id}}]
  end
end
