defmodule BezgelorWorld.Scripts.FallenCrewmen do
  @moduledoc """
  The Fallen Crewmen of "Nobody Left Behind" (Quest2 5254, Whitevale; Creature2 21511; GitHub #2183): they lie on the
  ground, and one who is revived stands up, for all who see him. He leaves the view of the player who revived him 2 s later
  (`BezgelorWorld.Zone.PlayerQuests.done_look?/1`) and lies down again for the next.

  Designed (docs/design/designed-values.md): the quest calls them fallen and has the player revive them, but their row names
  no pose and no recording of the quest is known.
  """
  use BezgelorWorld.Script, creature: [21_511]

  # Emotes 46, State_Dead, held as his StandState (7); and up again.
  @lies {7, 46}
  @stands {0, 0}
  @lies_again_ms 5_000

  @doc "How long a revived crewman stands (ms)."
  def lies_again_ms, do: @lies_again_ms

  @impl true
  def on_load(ctx), do: {[pose(owner(ctx).guid, @lies)], %{uses: 0}}

  @impl true
  def on_activate(_player, %{guid: crewman}, :activate, ctx) do
    uses = state(ctx).uses + 1
    {[pose(crewman, @stands), {:timer, :lies_again, @lies_again_ms, uses}], %{uses: uses}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # (the timer of the last use: somebody else may have revived him since)
  @impl true
  def on_timer(:lies_again, uses, ctx) do
    if state(ctx).uses == uses, do: [pose(owner(ctx).guid, @lies)], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp pose(crewman, {stand_state, emote}), do: {:stand_state, crewman, stand_state, emote, :held}
end
