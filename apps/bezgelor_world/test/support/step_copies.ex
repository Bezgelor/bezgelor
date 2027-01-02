defmodule BezgelorWorld.StepCopies do
  @moduledoc """
  For the tests of an NPC that stands as several creatures, one for each step of a story (issue 1626): which of them a
  player sees at every state of the quests they have to do with.
  """
  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}
  alias BezgelorWorld.Zone.{Creatures, VisibilityGates}

  @doc """
  Every quest log over `quests`: each not taken, accepted, achieved or completed. `fixed` are quests every log has, as
  `{quest, state}`.
  """
  def logs(quests, fixed \\ []) do
    quests
    |> Enum.reduce([fixed], fn quest, logs ->
      for log <- logs, state <- [nil, 1, 2, 3], do: [{quest, state} | log]
    end)
    |> Enum.map(fn log -> for {quest, state} <- log, state != nil, do: {quest, state} end)
  end

  @doc "The creatures of `copies` a player with `log` (`logs/2`) sees in a zone where each of them stands."
  def seen(copies, log) do
    zone = %{
      creatures:
        copies
        |> Enum.with_index()
        |> Map.new(fn {id, i} -> {i, %{entity: %{creature_id: id}}} end)
    }

    hidden = VisibilityGates.hidden(zone, VisibilityGates.index(zone), quest_log(log))
    for {id, i} <- Enum.with_index(copies), not MapSet.member?(hidden, i), do: id
  end

  @doc "The quests of `quests` that `log` has not taken and that none of the creatures `seen` gives."
  def lost(quests, log, seen) do
    for quest <- quests,
        not List.keymember?(log, quest, 0),
        not Enum.any?(Relations.givers(quest), &(&1 in seen)),
        do: quest
  end

  @doc "The places of `creature` in `world`, designed units included."
  def places(world, creature) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world)
    for %{creature_id: ^creature, position: position} <- defs, do: position
  end

  @doc "A player's saved quest of `log`: an achieved or completed one has every objective done."
  def row({quest, state}) do
    {:ok, info} = Info.get(quest)

    objectives =
      Enum.map(info.objectives, &if(state in [2, 3], do: Info.max_progress(&1), else: 0))

    %{id: quest, state: state, flags: 0, objectives: objectives, reset: nil}
  end

  defp quest_log(log), do: QuestLog.new(Enum.map(log, &row/1))
end
