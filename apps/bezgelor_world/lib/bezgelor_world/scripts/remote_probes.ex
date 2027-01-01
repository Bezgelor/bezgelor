defmodule BezgelorWorld.Scripts.RemoteProbes do
  @moduledoc """
  The Projectionbot Supplies and the Stealthbot Controller (`BezgelorWorld.Quest.RemoteProbes`): using one with its quest accepted puts the player in
  the probe, and `BezgelorWorld.Scripts.RemoteProbes.Quests` ends the connection when the quest is no longer held.
  """
  use BezgelorWorld.Script, creature: [29_491, 28_231, 23_022]

  alias BezgelorWorld.Quest.{QuestLog, RemoteProbes}
  alias BezgelorWorld.Script.Context

  @impl true
  def on_activate(%{guid: player}, %{creature_id: supply}, _kind, ctx) do
    %{quest: quest, vehicle: vehicle} = RemoteProbes.probe(supply)

    cond do
      Context.quest_state(ctx, player, quest) != QuestLog.state(:accepted) -> :ok
      Context.mounted(ctx, player) == vehicle -> :ok
      # (off a mount of their own first)
      true -> [{:dismount, player}, {:mount, player, vehicle, returns: true}]
    end
  end
end

defmodule BezgelorWorld.Scripts.RemoteProbes.Quests do
  @moduledoc """
  The end of a projectionbot's connection with its quest: abandoned, failed or handed in, the pilot is put back beside
  the supply. The quests' own scripts end it after their last step, which achieves the quest; the Stealthbot is left by
  its Self-Destruct.
  """
  use BezgelorWorld.Script, quest: [6346, 6440, 5393]

  alias BezgelorWorld.Quest.{QuestLog, RemoteProbes}
  alias BezgelorWorld.Script.Context

  @impl true
  def on_quest_state_change(%{guid: player}, quest, new, _old, ctx) do
    held? = new in [QuestLog.state(:accepted), QuestLog.state(:achieved)]

    if not held? and Context.mounted(ctx, player) == RemoteProbes.for_quest(quest),
      do: [{:dismount, player}],
      else: :ok
  end
end
