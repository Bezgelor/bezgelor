defmodule BezgelorWorld.Scripts.FrostyRequest do
  @moduledoc """
  "A Frosty Request" (Quest2 5588, Whitevale; GitHub #954, #2916): the snowlopp that grows on Avanti's Snow Mound.
  docs/design/designed-values.md, "A Frosty Request (5588)", says what two recordings of the retail quest show and what
  is a guess.

    * **The mound** (Creature2 25165, captured) is a low heap of snow that nobody can click.
    * **The ball** (24571, "Spell Target - Personal Spawn") is what Build Snowlopp (Spell4 30858) is cast at: the only
      unit of the spell's cast group (TargetGroup 2596). A player who has gathered the snow gets one of their own on
      the mound, seen by them alone, until the snowlopp is built. Each cast makes it a quarter larger: the client
      multiplies its size by the spell's Scale row for every cast (`BezgelorWorld.Spell.Auras`).
    * **The snowlopp** (24628, 24576 and 24630, `designed_scenery.json`) is shown by the client's own condition, from
      the third cast on (`BezgelorWorld.Zone.VisibilityGates`). Its base is the ball after three casts: the same model
      at 1.95, 1.25 three times over. The ball goes under the third cast's burst of snow.

  A player who comes back with the snowlopp half built, into the world or into view of it, finds the ball as large as
  their casts have made it.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context

  @quest 5588
  @gather 0
  @build 1
  @ball 24_571

  # The step's marker (WorldLocation2 18058) and its facing, on the snow: the marker itself is 0.8 m over it. The
  # finished snowlopp's base stands there too (`designed_scenery.json`).
  @place {3443.636, -942.0, -461.841}
  @facing -2.8016
  # The Scale row of Spell4 30858 (Spell4Effects 56706).
  @growth 1.25
  # The recordings show the ball's outline 1.6 s after the third cast, and none once the burst is over (2.5 s).
  @built_ms 2_000

  @doc "Where the ball stands."
  def place, do: @place

  @doc "Which way the ball is turned (yaw)."
  def facing, do: @facing

  @impl true
  def on_objective_update(%{guid: player}, @quest, @build, casts, ctx) do
    if standing?(ctx, player),
      do: [{:keep_scale, {:spawned, {:ball, player}}, size(casts)} | ball(ctx, player)],
      else: ball(ctx, player)
  end

  def on_objective_update(%{guid: player}, @quest, _index, _progress, ctx), do: ball(ctx, player)
  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) do
    cond do
      new == QuestLog.state(:accepted) -> ball(ctx, player)
      new == QuestLog.state(:achieved) -> [{:timer, {:built, player}, @built_ms}]
      true -> clear(ctx, player)
    end
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx), do: ball(ctx, player)
  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx), do: clear(ctx, player)
  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_timer({:built, player}, _data, ctx), do: clear(ctx, player)
  def on_timer(_name, _data, _ctx), do: :ok

  # The ball the player is due: one while the snow is gathered and the snowlopp not built. The third cast is told with
  # the quest achieved already: its ball stays until the timer takes it.
  defp ball(ctx, player) do
    cond do
      Context.quest_state(ctx, player, @quest) != QuestLog.state(:accepted) -> []
      not gathered?(ctx, player) -> clear(ctx, player)
      standing?(ctx, player) -> [{:cancel_timer, {:built, player}}]
      true -> [{:cancel_timer, {:built, player}}, new_ball(ctx, player)]
    end
  end

  defp new_ball(ctx, player) do
    casts = Enum.at(Context.quest_objectives(ctx, player, @quest), @build, 0)

    {:spawn, @ball, @place,
     tag: {:ball, player},
     only_for: player,
     keep_height: true,
     yaw: @facing,
     level: 1,
     scale: size(casts)}
  end

  defp clear(ctx, player) do
    gone = [{:cancel_timer, {:built, player}}]
    if standing?(ctx, player), do: [{:despawn, {:spawned, {:ball, player}}} | gone], else: gone
  end

  defp gathered?(ctx, player),
    do: QuestLog.objective_complete?(Context.quest_log(ctx, player), @quest, @gather)

  defp standing?(ctx, player), do: Context.spawned(ctx, {:ball, player}) != []

  defp size(casts), do: :math.pow(@growth, casts)
end
