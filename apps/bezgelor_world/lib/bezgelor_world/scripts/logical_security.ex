defmodule BezgelorWorld.Scripts.LogicalSecurity do
  @moduledoc """
  Logical Security (Quest2 9282 Dominion, 9839 Exile; The Defile, the Skittering Parlor; GitHub #2744): after "Talk to
  the Caretaker" (17752, 18819) the Caretaker (Creature2 57123) puts five yes/no questions to the player, "Answer all
  of the security questions correctly" (17753, 18821), between two hidden steps, "Ready for questions" (18311, 18820)
  and "Pass the test" (18312, 18822). Nothing asked them, so the quest stopped there.

  From the client tables: the questions, each a spell whose cast opens the client's yes/no window (Spell4 72849 to
  72853, "Q9282 - OBj 2 Question 1" to "5", ClientSideInteraction 1130 to 1134); the Caretaker's lines; the five
  minutes (`maxTimeAllowedMS` 300000 of 17753, "Five minutes before system lock out"); and the price of failure
  ("answer all questions correctly ... or face annihilation!", Spell4 73044 "Q9282 - Eldan Security Prison - Kill
  Player", one hit of 1.5 times the player's health).

  Designed (docs/design/designed-values.md, "Logical Security's questions"): which answer is right, and that the
  questions begin within 10 m of the Caretaker, stop without a penalty when the player goes farther than 30 m, and
  begin again from the first when the player comes back.
  """
  use BezgelorWorld.Script,
    map: 1061,
    objectives: [18_311, 17_753, 18_312, 18_820, 18_821, 18_822]

  alias BezgelorWorld.Script.Context

  # Quest => its hidden "ready", the questions and the hidden "pass" (the objectives after the talk).
  @quests %{9282 => {18_311, 17_753, 18_312}, 9839 => {18_820, 18_821, 18_822}}
  @accepted 1

  @caretaker 57_123
  # The Caretaker who takes the quest in, 3 m beside him. The "pass" step takes 57123 out of the player's view
  # (visibility prerequisite 36600) and brings this one into it (36558), so what follows that step is this one's to say.
  @receiver 63_232
  # WorldLocation2 46699, the marker of every step, between the Caretakers.
  @site {4861.476, -972.026, -4015.235}
  @ask_radius 10.0
  @leave_radius 30.0
  @tick_ms 1_000
  @limit_ms 300_000

  # "There are five primal elements." (there are six) no; "Is the Archon's name Omechron?" (a Primeval's) no; the
  # snoglug that crawls halfway round a circle and then halfway back (it is a quarter of the way round) no; "Eldan
  # Society is divided and represented through the six orders." yes; "Are you a god?" yes.
  @questions [{72_849, :no}, {72_850, :no}, {72_851, :no}, {72_852, :yes}, {72_853, :yes}]

  # "Welcome to the Progenitor Archives of Nazrek.", "Identification Required! ...", "Answer all questions
  # correctly within time restraints or face annihilation!"; "Access to the Telepathy Stone granted."
  @opening [591_566, 590_987, 591_219]
  @granted 591_803

  @doc "The questions in order: `{Spell4 id, :yes | :no}`, the right answer."
  def questions, do: @questions

  # State: player guid => `%{left: questions, quest: id, until: ms}`, or `:out` (failed, or out of the window's range
  # before it opened: asked again only after leaving). Closing the window with its X is a no: the client sends the
  # same answer for both (ui_addons CSI.lua, the close button of a yes/no window).
  @impl true
  def on_load(_ctx), do: {[{:timer, :tick, @tick_ms}], %{}}

  @impl true
  def on_timer(:tick, _data, ctx) do
    near = guids(ctx, @leave_radius)
    asked = Map.take(state(ctx) || %{}, near)

    late = for {guid, %{until: until}} <- asked, now(ctx) >= until, do: guid
    asked = Enum.reduce(late, asked, &Map.put(&2, &1, :out))

    new =
      for guid <- guids(ctx, @ask_radius),
          not Map.has_key?(asked, guid),
          quest = waiting_quest(ctx, guid),
          do: {guid, quest}

    quizzes =
      Map.new(new, fn {guid, quest} ->
        {guid, %{left: @questions, quest: quest, until: now(ctx) + @limit_ms}}
      end)

    # A stun or another interruption closes the window without an answer: the same question is asked again.
    again =
      for {guid, %{left: [{spell4_id, _right} | _] = left}} <- asked,
          not Context.interaction_open?(ctx, guid, spell4_id),
          do: ask(guid, left)

    {[{:timer, :tick, @tick_ms}] ++
       again ++
       Enum.flat_map(late, &annihilate(ctx, &1)) ++ Enum.flat_map(new, &open/1),
     Map.merge(asked, quizzes)}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_interaction_answer(guid, spell4_id, answer, ctx) do
    quizzes = state(ctx) || %{}

    case quizzes[guid] do
      %{left: [{^spell4_id, right} | rest]} = quiz ->
        cond do
          answer == :cancelled ->
            {[], Map.put(quizzes, guid, :out)}

          now(ctx) >= quiz.until or said(answer) != right ->
            {annihilate(ctx, guid), Map.put(quizzes, guid, :out)}

          rest == [] ->
            {pass(guid, quiz.quest), Map.delete(quizzes, guid)}

          true ->
            {[ask(guid, rest)], Map.put(quizzes, guid, %{quiz | left: rest})}
        end

      _ ->
        :ok
    end
  end

  # The client sends success for a yes and failure for a no.
  defp said(:succeeded), do: :yes
  defp said(_), do: :no

  defp open({guid, quest}) do
    {ready, _questions, _pass} = @quests[quest]

    [{:advance_objective, guid, ready, 1}] ++
      Enum.map(@opening, &{:say, {:creature_id, @caretaker}, {:line, &1}}) ++
      [ask(guid, @questions)]
  end

  # The player casts the question on itself; the cast's start opens the window.
  defp ask(guid, [{spell4_id, _right} | _]), do: {:apply_aura, guid, spell4_id}

  defp pass(guid, quest) do
    {_ready, questions, pass} = @quests[quest]

    [
      {:advance_objective, guid, questions, 1},
      {:advance_objective, guid, pass, 1},
      {:say, {:creature_id, @receiver}, {:line, @granted}}
    ]
  end

  defp annihilate(ctx, guid) do
    case Context.player(ctx, guid) do
      %{max_health: health} when is_integer(health) -> [{:hurt, guid, trunc(health * 1.5), nil}]
      _ -> []
    end
  end

  defp guids(ctx, radius),
    do: for(%{guid: guid} <- Context.players_in_range(ctx, @site, radius), do: guid)

  # The quest whose talk is done and whose questions are not, or nil.
  defp waiting_quest(ctx, guid) do
    Enum.find(Map.keys(@quests), fn quest ->
      Context.quest_state(ctx, guid, quest) == @accepted and
        match?([1, _ready, 0, _pass], Context.quest_objectives(ctx, guid, quest))
    end)
  end
end
