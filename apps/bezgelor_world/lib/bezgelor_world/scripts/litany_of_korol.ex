defmodule BezgelorWorld.Scripts.LitanyOfKorol do
  @moduledoc """
  The Litany of Korol in "Trial of Devotion" (Quest2 6342, Dominion, Fort Vigilance in Wilderrun). A player meditates at one of
  the two Statues of Korol the Devout (Creature2 28382), and the Vigilant Priest beside it recites five lines, 6 s apart, the
  first at once (https://www.youtube.com/watch?v=M-RlGqCQxyg&t=1305). "Listen to the priests recite the Litany of Korol"
  (15974) is done by the statue's own spell (Spell4 42090), whose row comes 25 s after the use (`BezgelorWorld.Zone.LateSteps`).
  docs/design/designed-values.md, "The Litany of Korol".
  """
  use BezgelorWorld.Script, creature: 28_382

  alias BezgelorWorld.Script.Context

  @quest 6342
  @accepted 1
  # LocalizedText, in the order of the recording: Visello's and Servilia's have the same words.
  @litany %{49_414 => 445_938..445_942, 49_415 => 445_943..445_947}
  @apart_ms 6_000
  # (each stands 4 m from a statue of their own, and 11 m or more from the other)
  @beside 8.0

  @doc """
  The saved quest as its log is loaded. An accepted one between the two steps has the first one open again, and the statue's
  use forgotten: nothing waits for a player who was away, and the client offers a statue only while that step is open.
  """
  @spec mend(map()) :: map()
  def mend(%{id: @quest, state: @accepted, objectives: [_meditated, 0]} = quest),
    do: quest |> Map.put(:objectives, [0, 0]) |> Map.delete(:used_units)

  def mend(quest), do: quest

  # The litany is for the step that is open: not for a player who has heard it, nor one without the quest. The next one to
  # meditate there has it from its start, and what was left of the one before is not said.
  @impl true
  def on_activate(%{guid: player}, statue, :activate, ctx) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         [_meditated, 0] <- Context.quest_objectives(ctx, player, @quest),
         {priest, lines} <- priest(ctx, statue.position) do
      for {line, i} <- Enum.with_index(lines),
          do: {:timer, {:line, i}, i * @apart_ms, {priest, line}}
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _statue, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:line, _i}, {priest, line}, _ctx), do: [{:say, priest, {:text_id, line}}]
  def on_timer(_name, _data, _ctx), do: :ok

  defp priest(ctx, statue) do
    Enum.find_value(@litany, fn {creature_id, lines} ->
      Enum.find_value(Context.living(ctx, creature_id), fn priest ->
        if Context.distance(priest.position, statue) <= @beside, do: {priest.guid, lines}
      end)
    end)
  end
end
