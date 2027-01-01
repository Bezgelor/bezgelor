defmodule BezgelorWorld.Scripts.TrialOfDevotion do
  @moduledoc """
  The Litany of Korol in Trial of Devotion (Quest2 6342, Dominion; Wilderrun, Fort Vigilance; GitHub #1285): once the
  player has meditated at a Statue of Korol, the priest beside it recites it.

  From the client tables: the two priests (TargetGroup 8878) and the litany, twice (LocalizedText 445938 to 445942 and
  445943 to 445947), which no table names, so that the server has to send it.

  From a recording of the retail quest (https://www.youtube.com/watch?v=zzzW24AIrSA&t=2460): Visello says its five lines, in
  the chat and over his head, the first as the meditation is done and the others 6 s apart.

  Which set of the two same texts is whose is by their order: the recording has Visello alone.
  """
  use BezgelorWorld.Script, quest: 6342

  alias BezgelorWorld.Script.Context

  @meditation 0
  @litany %{
    49_414 => [445_938, 445_939, 445_940, 445_941, 445_942],
    49_415 => [445_943, 445_944, 445_945, 445_946, 445_947]
  }
  @apart_ms 6_000
  # A statue's priest stands 4 m from it, the other one 14 m.
  @beside 10.0

  @doc "The lines of each priest (Creature2 id => LocalizedText ids)."
  def litany, do: @litany

  # State: the priests who are reciting. Who meditates meanwhile listens to the rest.
  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_objective_update(%{position: at}, _quest, @meditation, progress, ctx)
      when progress > 0 do
    priest =
      Enum.find(Map.keys(@litany), fn id ->
        Enum.any?(Context.living(ctx, id), &(Context.distance(&1.position, at) <= @beside))
      end)

    if priest == nil or priest in state(ctx),
      do: :ok,
      else: {recite(priest, @litany[priest]), MapSet.put(state(ctx), priest)}
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_timer({:litany, priest}, [], ctx), do: {[], MapSet.delete(state(ctx), priest)}
  def on_timer({:litany, priest}, lines, _ctx), do: recite(priest, lines)
  def on_timer(_name, _data, _ctx), do: :ok

  defp recite(priest, [line | rest]),
    do: [
      {:say, {:creature_id, priest}, {:text_id, line}},
      {:timer, {:litany, priest}, @apart_ms, rest}
    ]
end
