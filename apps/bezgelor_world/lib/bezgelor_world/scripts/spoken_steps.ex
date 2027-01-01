defmodule BezgelorWorld.Scripts.SpokenSteps do
  @moduledoc """
  Lines of people a quest step has the player talk to, in quests where the talk went by in silence (GitHub #1285). The
  client tables hold each line, but no table names it, so that the server has to send it.

    * Gargantuan Tale (Quest2 6998, Celestion): the three villagers of Hijunga tell what happened to them.
    * Unlikely Heroes (4944, Thayd): the three recruits agree to come, Sergeant Renzig hands over the roll call, and at
      the roll call he asks each for a name and gets it.

  Who says which line is read from the lines themselves: one names Lukadat, each recruit's fits the trade their row names,
  and the sergeant calls a gunner, a soldier and a technician. Which of the villagers Immuyak and Arrluk has which of two
  lines is a guess (docs/design/designed-values.md, "Lines of silent talks").
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Script.Context

  @accepted 1

  # {quest, step index} => {who, line}: said as the step is done.
  @at_step %{
    {6998, 0} => {32_970, 423_798},
    {6998, 1} => {32_975, 423_801},
    {6998, 2} => {32_971, 423_788},
    {4944, 2} => {18_651, 167_368}
  }
  # Who said it is near the player: a step can also be done by a command or come back with the saved quest.
  @near 15.0

  # Unlikely Heroes: indices of its steps, and the recruits in the city and at the roll call.
  @heroes 4944
  @reported 2
  @debriefed 4
  @sergeant 18_651
  @recruits %{18_876 => 167_361, 18_878 => 167_360, 18_879 => 167_350}
  @roll_call %{
    19_197 => {167_373, 167_375},
    19_199 => {167_374, 167_376},
    19_201 => {167_372, 167_377}
  }

  # State: the `{player, recruit}` who have spoken, so that a second click is quiet.
  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_remove_from_map(%{guid: guid}, ctx),
    do: {[], MapSet.reject(state(ctx), &(elem(&1, 0) == guid))}

  @impl true
  def on_objective_update(%{position: at}, quest, index, progress, ctx)
      when is_map_key(@at_step, {quest, index}) and progress > 0 do
    {who, line} = @at_step[{quest, index}]

    if Enum.any?(Context.living(ctx, who), &(Context.distance(&1.position, at) <= @near)),
      do: [say(who, line)],
      else: :ok
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: recruit}, kind, ctx)
      when is_map_key(@recruits, recruit) and kind in [:interact, :activate] do
    if step(ctx, guid, @reported) == 0,
      do: once(ctx, guid, recruit, [say(recruit, @recruits[recruit])]),
      else: :ok
  end

  # (The sheet's use counts the recruit before this is heard; a click without it does not.)
  def on_activate(%{guid: guid}, %{creature_id: recruit} = unit, :activate, ctx)
      when is_map_key(@roll_call, recruit) do
    {question, name} = @roll_call[recruit]

    if step(ctx, guid, @debriefed) == 0 and Context.quest_unit_counted?(ctx, guid, unit.guid),
      do: once(ctx, guid, recruit, [say(@sergeant, question), say(recruit, name)]),
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp once(ctx, guid, recruit, actions) do
    if {guid, recruit} in state(ctx),
      do: :ok,
      else: {actions, MapSet.put(state(ctx), {guid, recruit})}
  end

  # How far step `index` of Unlikely Heroes is, or nil when the player is not on it.
  defp step(ctx, guid, index) do
    with @accepted <- Context.quest_state(ctx, guid, @heroes),
         objectives when is_list(objectives) <- Context.quest_objectives(ctx, guid, @heroes) do
      Enum.at(objectives, index)
    else
      _ -> nil
    end
  end

  defp say(who, line), do: {:say, {:creature_id, who}, {:text_id, line}}
end
