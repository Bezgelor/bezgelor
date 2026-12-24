defmodule BezgelorWorld.Scripts.MedicVacuna do
  @moduledoc """
  Radiant Medic Vacuna (Creature2 31660, "Q6648 Talk To") in "A Vigilant Defense" (6648, Ellevar): talked to, she says
  LocalizedText 324682, and 324688 6 s later, as on a recording of the released game
  (https://www.youtube.com/watch?v=jI__2rhHVUw&t=16718, 4:38:40 and 4:38:46). No table names the lines; that she says
  them again to who talks to her before the flare is lit is our choice.
  """
  use BezgelorWorld.Script, creature: [31_660]

  alias BezgelorWorld.Script.Context

  @quest 6648
  @accepted 1
  @ferocious 324_682
  @still_out_there 324_688
  @second_after_ms 6_000

  @impl true
  def on_activate(%{guid: player}, %{guid: vacuna}, :interact, ctx) do
    if Context.quest_state(ctx, player, @quest) == @accepted and not lit?(ctx, player),
      do: [
        {:say, vacuna, {:text_id, @ferocious}},
        {:timer, :still_out_there, @second_after_ms, vacuna}
      ],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:still_out_there, vacuna, _ctx), do: [{:say, vacuna, {:text_id, @still_out_there}}]
  def on_timer(_name, _data, _ctx), do: :ok

  # Has the player lit the Rescue Flare (the quest's second step)?
  defp lit?(ctx, player),
    do: match?([_, lit | _] when lit > 0, Context.quest_objectives(ctx, player, @quest))
end
