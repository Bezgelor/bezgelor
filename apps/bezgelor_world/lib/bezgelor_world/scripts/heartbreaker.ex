defmodule BezgelorWorld.Scripts.Heartbreaker do
  @moduledoc """
  "Heartbreaker" (Quest2 7770, Wilderrun, both factions; GitHub #1400): the Heart of Air. The Primal Air Anomaly (59392)
  hangs 4.6 m over the end of a bone finger at Deepfall Spires, and a player takes its heart by jumping into it, as a
  recording of the live game shows ([Kirsti, Let's Play WildStar, Part 103, 2015](https://www.youtube.com/watch?v=8EfoXXA_Xxg&t=584),
  9:44 to 10:02; docs/design/designed-values.md, Quests):

    * the touch counts "Collect a Heart of Air" (18078), with no key, fight or bag;
    * the ball bursts. That is the client's own, by the quest log (prerequisite 29123: the heart is in);
    * the hidden step 18079 is done a moment later. The anomaly stands before those whose hidden step is open
      (prerequisite 29124, `BezgelorWorld.Zone.VisibilityGates`), so it goes from that player's view alone.

  The client offers nothing on the anomaly and refuses every spell aimed at it (Friendly To All, Creature2 `flags` bit 0),
  while the general rules counted its kill. Both steps are this script's (`objectives:`), so a kill counts nothing and it
  is no kill target (`BezgelorWorld.Faction.kill_target?/1`). The other two hearts are left by the bosses that carry them.
  """
  use BezgelorWorld.Script, map: 22, objectives: [18_078, 18_079]

  alias BezgelorWorld.Script.Context

  @quest 7770
  @accepted 1
  @heart 2
  @hidden_step 18_079

  # From the heart to the anomaly's going: the burst (designed).
  @burst_ms 1_000

  @impl true
  def on_objective_update(%{guid: player}, @quest, @heart, _progress, ctx), do: burst(ctx, player)
  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  # Who left between the two steps, or was saved between them, has the second soon after coming back.
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx), do: burst(ctx, player)
  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_timer({:burst, player}, _data, ctx) do
    if bursting?(ctx, player), do: [{:advance_objective, player, @hidden_step, 1}], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp burst(ctx, player) do
    if bursting?(ctx, player), do: [{:timer, {:burst, player}, @burst_ms}], else: :ok
  end

  defp bursting?(ctx, player), do: match?([_, _, 1, 0], hearts(ctx, player))

  @doc "The player's progress of the four steps while the quest is under way, or nil."
  @spec hearts(Context.t(), non_neg_integer()) :: [non_neg_integer()] | nil
  def hearts(ctx, player) do
    if Context.quest_state(ctx, player, @quest) == @accepted,
      do: Context.quest_objectives(ctx, player, @quest)
  end

  defmodule Anomaly do
    @moduledoc """
    The touch. Its reach is that of the units a player passes through (`BezgelorWorld.Zone.PassThrough`: the hit radius,
    1.5 m, and 2.0 m), as a sphere: a player who only stands on the finger under the anomaly has not touched it.
    """
    use BezgelorWorld.Script, creature: 59_392, range: 3.5, sweep: true

    alias BezgelorWorld.Scripts.Heartbreaker

    @step 18_078

    @impl true
    def on_enter_range(%{guid: player}, ctx) do
      if match?([_, _, 0, _], Heartbreaker.hearts(ctx, player)),
        do: [{:advance_objective, player, @step, 1}],
        else: :ok
    end
  end
end
