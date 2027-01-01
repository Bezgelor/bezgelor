defmodule BezgelorWorld.Scripts.TrialOfJustice do
  @moduledoc """
  Trial of Justice (Quest2 6343, Dominion; Wilderrun, Fort Vigilance; GitHub #1525): three cases, each an interrogation
  and a yes/no question on a Judgment Panel. The accused and Vigilant Priest Gallus (Creature2 28225) say their lines,
  and a no is a judgment as well as a yes.

  From the client tables: the three cases' steps (objectives 14640 and 9778, 9793 and 15946, 15947 and 15948); the
  questions (Spell4 46945 to 46947, ClientSideInteraction 867 to 869); and the lines, which no table of the client
  names, so that the server has to send them: the three announcements (LocalizedText 442864, 442866, 442867), what each
  accused says when questioned, and for each answer one line of Gallus and one of the accused. Each line names its case
  or answers its question ("Not the stocks!", "Her sentence is commuted to life in prison").

  Designed (docs/design/designed-values.md, "Trial of Justice's lines"): that the announcements come on the Datachron
  channel, the order of two lines of one speaker, and the pauses between lines.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Script.Context

  @quest 6343
  @accepted 1

  @gallus 28_225
  # ChatChannelType Datachron.
  @datachron 23

  # Between two lines, so that each can be read.
  @pause_ms 4_000

  # The client fails a yes/no window once the player is more than 5 m from where it opened, and sends the same answer as
  # for a no. A panel is used from 5 m at most, so a player farther from it than that has left the window behind.
  @left_behind 5.0

  # `talk` and `verdict` are the indices of the case's two steps in the quest. A yes is the harsh judgment.
  @cases [
    %{
      accused: 48_639,
      announced: 442_864,
      talk: 0,
      lines: [442_876],
      verdict: 1,
      objective: 9778,
      question: 46_945,
      panel: {1334.115, -720.7779, -1856.255},
      yes: {443_422, 443_402},
      no: {443_421, 443_404}
    },
    %{
      accused: 48_657,
      announced: 442_866,
      talk: 2,
      lines: [443_068, 443_072],
      verdict: 3,
      objective: 15_946,
      question: 46_946,
      panel: {1332.222, -720.7471, -1854.383},
      yes: {443_420, 443_418},
      no: {443_419, 443_417}
    },
    %{
      accused: 48_659,
      announced: 442_867,
      talk: 4,
      lines: [443_078, 443_077],
      verdict: 5,
      objective: 15_948,
      question: 46_947,
      panel: {1330.342, -720.7568, -1852.449},
      yes: {443_399, 443_416},
      no: {443_401, 443_415}
    }
  ]

  @doc "The three cases in order, with their steps, questions and lines."
  def cases, do: @cases

  # State: the players whose no is being counted.
  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_quest_state_change(%{guid: guid}, @quest, @accepted, _old, _ctx), do: announce(guid, 0)
  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  @impl true
  def on_objective_update(%{guid: guid}, @quest, index, progress, ctx)
      when is_integer(progress) and progress > 0 do
    case Enum.find_index(@cases, &(index in [&1.talk, &1.verdict])) do
      nil -> :ok
      n -> step_done(guid, n, Enum.at(@cases, n), index, ctx)
    end
  end

  def on_objective_update(_player, _quest_id, _index, _progress, _ctx), do: :ok

  # The client sends success for a yes, which uses the panel and counts by itself, and failure for a no.
  @impl true
  def on_interaction_answer(guid, spell4_id, :failed, ctx) do
    with %{} = the_case <- Enum.find(@cases, &(&1.question == spell4_id)),
         true <- open?(ctx, guid, the_case),
         %{position: position} <- Context.player(ctx, guid),
         true <- Context.distance(position, the_case.panel) <= @left_behind do
      {[{:advance_objective, guid, the_case.objective, 1}], MapSet.put(refusals(ctx), guid)}
    else
      _ -> :ok
    end
  end

  def on_interaction_answer(_guid, _spell4_id, _answer, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{guid: guid}, ctx), do: {[], MapSet.delete(refusals(ctx), guid)}

  @impl true
  def on_timer({:line, _guid, _n}, {speaker, text_id}, _ctx), do: [say(speaker, text_id)]
  def on_timer({:announce, guid}, n, _ctx), do: announce(guid, n)
  def on_timer(_name, _data, _ctx), do: :ok

  defp step_done(guid, n, %{talk: index} = the_case, index, _ctx) do
    [first | rest] = the_case.lines

    [say(the_case.accused, first)] ++
      for(line <- rest, do: {:timer, {:line, guid, n}, @pause_ms, {the_case.accused, line}})
  end

  defp step_done(guid, n, the_case, _verdict, ctx) do
    {gallus, accused} = if guid in refusals(ctx), do: the_case.no, else: the_case.yes

    {[
       say(@gallus, gallus),
       {:timer, {:line, guid, n}, @pause_ms, {the_case.accused, accused}},
       {:timer, {:announce, guid}, 2 * @pause_ms, n + 1}
     ], MapSet.delete(refusals(ctx), guid)}
  end

  # The case's interrogation is done and its judgment is not.
  defp open?(ctx, guid, %{verdict: verdict}) do
    with @accepted <- Context.quest_state(ctx, guid, @quest),
         objectives when is_list(objectives) <- Context.quest_objectives(ctx, guid, @quest) do
      Enum.at(objectives, verdict) == 0 and Enum.all?(Enum.take(objectives, verdict), &(&1 > 0))
    else
      _ -> false
    end
  end

  defp announce(guid, n) do
    with %{announced: text_id} <- Enum.at(@cases, n),
         {:ok, text} <- BezgelorData.get_text(text_id) do
      [{:packet, guid, %ServerChat{channel_type: @datachron, text: text, unit_id: 0}}]
    else
      _ -> []
    end
  end

  defp say(speaker, text_id), do: {:say, {:creature_id, speaker}, {:text_id, text_id}}

  defp refusals(ctx), do: state(ctx) || MapSet.new()
end
