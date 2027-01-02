defmodule BezgelorWorld.Scripts.VeggieLauncher do
  @moduledoc """
  Veggie Launcher (Quest2 6601, Ellevar, Glitterfur Caravan; GitHub #1429): "Shoot the Veggie Launcher at targets to
  lure the Prized Kurg Bull back to his pen" (QuestObjective 10499, then 10525-10528: ActivateEntity with no `data`
  and no TargetGroup, each with its own marker, the last in the pen).

  The client has all of the scene and none of it was used: Spell4 34617 "Veggie Cannon" (aimed at the ground, 30 m,
  granted by no table), Creature2 30983 "Lopp Prized Kurg Bull - Q6601 Personal Phase" and 30989 "Veggie Cannon Marker -
  Personal Phase - Q6601" (no spawn). Here the player on the quest has a bull and a target of their own: the bull
  starts where the captured one of those not on the quest stands (31051), the target stands on the marker of the step
  they are on. A shot (`BezgelorWorld.Scripts.VeggieLauncher.Cannon`) does the step, the bull runs to where the veggie
  fell, and the target goes on to the next marker. The bull stays in the pen until the quest is handed in.

  **Designed** (docs/design/designed-values.md, "Veggie Launcher's bull"): that the bull runs in straight lines, and
  that it hits nobody (retail's charges at who comes near it: Spell4 34870, 39210).
  """
  use BezgelorWorld.Script, map: [22]

  alias BezgelorWorld.Script.Context

  @quest 6601
  # QuestState: accepted, and achieved.
  @on_quest [1, 2]
  @bull 30_983
  @target 30_989

  # Where the captured bull (31051) stands, and the steps' markers (WorldLocation2 23958-23961 and 23963, world 22).
  @start {-2427.98, -772.67, -3924.35}
  @markers [
    {-2472.0, -773.0, -3895.3},
    {-2514.6, -783.7, -3873.6},
    {-2552.1, -784.4, -3843.8},
    {-2591.2, -785.5, -3818.9},
    {-2623.0, -792.7, -3782.1}
  ]

  @doc "The steps' markers, by objective index."
  def markers, do: @markers

  @doc "The index of the step the player is on by the quest's progress, or nil when all are done."
  @spec step([non_neg_integer()] | nil) :: 0..4 | nil
  def step(nil), do: nil
  def step(objectives), do: Enum.find(0..4, &(Enum.at(objectives, &1, 0) == 0))

  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    if Context.quest_state(ctx, player, @quest) in @on_quest, do: scene(player, ctx), else: :ok
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, _ctx), do: clear(player)
  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, old, ctx) do
    cond do
      new not in @on_quest -> clear(player)
      old not in @on_quest -> scene(player, ctx)
      true -> :ok
    end
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # A veggie fell on the step's target: the bull goes for it.
  @impl true
  def on_objective_update(%{guid: player}, @quest, index, progress, ctx) when progress > 0 do
    objectives = Context.quest_objectives(ctx, player, @quest)

    [{:move_to, {:spawned, bull(player)}, Enum.at(@markers, index)}] ++
      remove(target(player)) ++ put_target(player, step(objectives))
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  # The player's bull where the last veggie fell, and the target of their step.
  defp scene(player, ctx) do
    step = step(Context.quest_objectives(ctx, player, @quest))

    at =
      case step do
        nil -> List.last(@markers)
        0 -> @start
        n -> Enum.at(@markers, n - 1)
      end

    clear(player) ++ put(player, @bull, at, bull(player)) ++ put_target(player, step)
  end

  defp clear(player), do: remove(bull(player)) ++ remove(target(player))

  defp put_target(_player, nil), do: []
  defp put_target(player, n), do: put(player, @target, Enum.at(@markers, n), target(player))

  defp put(player, creature, at, tag) do
    [
      {:spawn, creature, at, tag: tag, only_for: player},
      {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true}}
    ]
  end

  defp remove(tag), do: [{:despawn, {:alive, {:spawned, tag}}}]

  defp bull(player), do: {:kurg_bull, player}
  defp target(player), do: {:veggie_target, player}
end

defmodule BezgelorWorld.Scripts.VeggieLauncher.Cannon do
  @moduledoc """
  Spell4 34617 "Veggie Cannon", the quest ability of Veggie Launcher's five steps (`BezgelorWorld.Quest.Abilities`,
  `@designed_casts`). A shot does the step the player is on when they stand within its reach of that step's marker.
  The server is not told where the veggie fell, so a shot from there at another spot counts as well.
  """
  use BezgelorWorld.Script, spell: 34_617

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.VeggieLauncher

  @quest 6601
  @accepted 1
  @steps [10_499, 10_525, 10_526, 10_527, 10_528]
  # The spell's range (30 m) and the circle it hits (1.7 m).
  @reach 31.7

  @impl true
  def on_cast(player, _spell4_id, _targets, ctx) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         n when is_integer(n) <-
           VeggieLauncher.step(Context.quest_objectives(ctx, player, @quest)),
         %{position: at} <- Context.player(ctx, player),
         true <- Context.distance(at, Enum.at(VeggieLauncher.markers(), n)) <= @reach do
      [{:advance_objective, player, Enum.at(@steps, n), 1}]
    else
      _ -> :ok
    end
  end
end
