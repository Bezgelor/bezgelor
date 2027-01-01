defmodule BezgelorWorld.Scripts.LoppWedding do
  @moduledoc """
  "A Shiny Wedding at Last" (5547, Whitevale): once the Relic of Dak-Buun lies on the altar (step 8327) the player sees the
  wedding (`BezgelorWorld.Cinematic.LoppWedding`), and when it is over, or they skip it, "Observe Dawa and Kamala exchange
  vows" (8328) is done. Before, that step was a click on Dak-Buun, and no wedding took place.

  Talking to Dak-Buun still does the step: for a player who left during the scene, or whose relic already lay on the altar.
  So the step is not the script's own (`objectives:` would keep every talk from counting).
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Cinematic.LoppWedding, as: Scene

  @quest 5547
  # The steps' places in the quest: 8212 the relic, 8327 the altar, 8328 the vows.
  @altar 1
  @vows 8328
  @accepted 1
  # A client that does not say the scene is over: the step is done this long after (designed).
  @grace_ms 5_000

  @doc "How long after the wedding begins the step is done at the latest (ms)."
  def hold_ms, do: Scene.duration_ms() + @grace_ms

  # The state: who watches now.
  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_objective_update(%{guid: guid}, @quest, @altar, progress, ctx) when progress > 0 do
    s = state(ctx)

    if MapSet.member?(s, guid),
      do: :ok,
      else:
        {[{:cinematic, guid, Scene}, {:timer, {:wed, guid}, hold_ms(), nil}], MapSet.put(s, guid)}
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_cinematic_end(guid, Scene, ctx), do: over(guid, ctx)
  def on_cinematic_end(_guid, _cinematic, _ctx), do: :ok

  @impl true
  def on_timer({:wed, guid}, _data, ctx), do: over(guid, ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  # Dropped meanwhile, or done by talking to Dak-Buun.
  @impl true
  def on_quest_state_change(%{guid: guid}, @quest, new, _old, ctx) when new != @accepted,
    do: stop(guid, ctx)

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx), do: stop(guid, ctx)
  def on_remove_from_map(_entity, _ctx), do: :ok

  # (a test command plays the cinematic too: that does no step)
  defp over(guid, ctx) do
    s = state(ctx)

    if MapSet.member?(s, guid),
      do:
        {[{:cancel_timer, {:wed, guid}}, {:advance_objective, guid, @vows, 1}],
         MapSet.delete(s, guid)},
      else: :ok
  end

  defp stop(guid, ctx) do
    s = state(ctx)

    if MapSet.member?(s, guid),
      do: {[{:cancel_timer, {:wed, guid}}], MapSet.delete(s, guid)},
      else: :ok
  end
end
