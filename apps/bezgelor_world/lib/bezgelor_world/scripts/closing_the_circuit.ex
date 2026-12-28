defmodule BezgelorWorld.Scripts.ClosingTheCircuit do
  @moduledoc """
  "Power Struggle" (Quest2 4826) and "Closing the Circuit" (4825), Algoroc, outside Exo-Lab 14 (GitHub #3602, #1606): what
  Belle Walker's scanbots Rusty and Bolt say to who comes up to them (this module), and what the Caretaker of the neural
  compiler says (`Caretaker`). The use of the units of its four steps (the switch, the circuit, the panel, the Caretaker) is the client's data.

  From a recording of the retail quests (TheRealLink, 2018, https://www.youtube.com/watch?v=yRHgZK6BuXQ&t=1236):

    * the bots have two talks of three lines, Rusty, Bolt and Rusty again, 6.0 s apart, one as the player first came to
      them and the other as they came back with the core. Both went on while the player spoke with one of the bots;
    * who walks off and comes back starts the talk over, though the first still runs: 5.2 s after it the recording has
      each line of the second talk a second time.

  Ours (docs/design/designed-values.md, Quests): that the hand-in of Power Struggle parts the two talks (each is seen on
  one side of it only), the distance, and the rest of 5 s for who steps in and out.
  """
  use BezgelorWorld.Script, creature: 23_448, range: 10.0

  alias BezgelorWorld.Script.Context

  @power_struggle 4826
  @achieved 2
  @completed 3
  # (Nobody speaks while dead.)
  @rusty {:alive, :self}
  @bolt {:creature_id, 23_449}
  @between_ms 6_000
  @rest_ms 5_000

  # {who, LocalizedText}
  @come [{@rusty, 198_705}, {@bolt, 198_706}, {@rusty, 198_707}]
  @back [{@rusty, 198_701}, {@bolt, 198_702}, {@rusty, 198_703}]

  # The state is the number of talks begun, or `{:resting, number}`: each talk has timers of its own, so two can overlap.
  @impl true
  def on_enter_range(%{guid: player}, ctx) do
    with %{alive?: true} <- Context.owner(ctx),
         n when is_integer(n) <- Context.state(ctx) || 0,
         lines when is_list(lines) <- talk(Context.quest_state(ctx, player, @power_struggle)) do
      {[{:timer, :rested, @rest_ms} | say(n, lines)], {:resting, n + 1}}
    else
      _ -> :ok
    end
  end

  @impl true
  def on_timer(:rested, _data, ctx) do
    case Context.state(ctx) do
      {:resting, n} -> {[], n}
      _ -> :ok
    end
  end

  def on_timer({:line, n}, lines, _ctx), do: say(n, lines)
  def on_timer(_name, _data, _ctx), do: :ok

  defp talk(@achieved), do: @come
  defp talk(@completed), do: @back
  defp talk(_state), do: nil

  defp say(n, [{who, text} | rest]) do
    next = if rest == [], do: [], else: [{:timer, {:line, n}, @between_ms, rest}]
    [{:say, who, {:text_id, text}} | next]
  end

  defmodule Caretaker do
    @moduledoc """
    The Caretaker over the neural compiler (23593): its first line 3.5 s after the Eldan Control Panel has done its step, its
    second as the core is taken from it (the same recording, 22:33.2, 22:36.7 and 22:39.9).
    """
    use BezgelorWorld.Script, quest: 4825

    @caretaker {:creature_id, 23_593}
    @panel 2
    @core 3
    @compiled_ms 3_500
    @compiled 199_213
    @offline 199_214

    @impl true
    def on_objective_update(%{guid: player}, _quest, @panel, 1, _ctx),
      do: [{:timer, {:compiled, player}, @compiled_ms}]

    # (Who takes the core at once hears the second line only, never the first after it.)
    def on_objective_update(%{guid: player}, _quest, @core, 1, _ctx),
      do: [{:cancel_timer, {:compiled, player}}, {:say, @caretaker, {:text_id, @offline}}]

    def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

    @impl true
    def on_timer({:compiled, _player}, _data, _ctx),
      do: [{:say, @caretaker, {:text_id, @compiled}}]

    def on_timer(_name, _data, _ctx), do: :ok
  end
end
