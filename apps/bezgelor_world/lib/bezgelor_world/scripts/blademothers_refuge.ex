defmodule BezgelorWorld.Scripts.BlademothersRefuge do
  @moduledoc """
  "Blademother's Refuge" (Quest2 6371, Wilderrun, both factions; GitHub #3053), what goes on before and after its
  trial. The trial itself is a quest holdout (`BezgelorWorld.Scripts.QuestHoldouts`).

  Deathbringer Sybil (58572) answers who speaks with her (objective 14703): "Those who would seek the Blademother's
  blessing: prove you are worthy in the eyes of Vitara!" (text 551325), over her head and in the chat, as a retail
  recording has it (https://www.youtube.com/watch?v=KmENzJVhUa0&t=2764, 46:04). No table of the client names the text.

  Handing it in to Tresayne Toria plays her introduction (`BezgelorWorld.Cinematic.TresayneIntro`, GC083) to that
  player, as in the recording (49:09): the whole screen goes black, and the scene comes out of the black. The quest is completed and its reward given before, so whoever closes the scene
  or leaves the game while it plays loses nothing, and it does not play again when they come back.

  Nobody of the hall is in the scene of the recordings: the throne is empty behind the Tresayne of the scene, and no guard
  stands by the stairs. The client leaves the world's units in the picture, so those round the hall are kept out of that
  player's view while it plays, from when the picture goes black, as those of Elderoot's refuge are
  (`BezgelorWorld.Scripts.ElderootCinematics`). They come back as the scene ends, before the picture does, or when the
  client reports that it was closed.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Cinematic.TresayneIntro
  alias BezgelorWorld.Script.Context

  @quest 6371
  @achieved 2
  @completed 3
  @talk_step 0
  @sybil 58_572
  @answer 551_325

  # The Everpool Sanctum's hall, and how far from it a unit can be seen in the scene.
  @hall {2184.9, -716.1, -3379.3}
  @hall_range 200.0
  # From the hand-in the recording's screen goes black, the interface with it, and the scene comes out of the black 2.1 s
  # after it began to. The client is black after about 1 s, and the scene holds the black for 0.6 s more.
  @black_ms 1_400
  @scene_ms 1_500
  # The scene lasts 48.8 s, the last one going to black, and the client showed a unit sent again after some
  # 3.3 s: sent now, they are there when the picture comes back.
  @refill_ms 46_300

  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_objective_update(_player, @quest, @talk_step, progress, _ctx) when progress >= 1,
    do: [{:say, {:creature_id, @sybil}, {:text_id, @answer}}]

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: guid}, @quest, @completed, @achieved, ctx),
    do:
      {[
         {:fade, guid},
         {:timer, {:clear_hall, guid}, @black_ms, guid},
         {:timer, {:scene, guid}, @scene_ms, guid},
         {:timer, {:fill_hall, guid}, @refill_ms, guid}
       ], Map.put(cleared(ctx), {:black, guid}, true)}

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  @impl true
  def on_timer({:clear_hall, guid}, guid, ctx) do
    # (a player's pet stays: its owner's bars would not come back with it)
    units =
      for %{pet_owner: nil} = unit <- Context.creatures_in_range(ctx, @hall, @hall_range),
          do: unit.guid

    {[{:hide_from, guid, units}], Map.put(cleared(ctx), guid, units)}
  end

  # (the scene ends the black by itself)
  def on_timer({:scene, guid}, guid, ctx),
    do: {[{:cinematic, guid, TresayneIntro}], Map.delete(cleared(ctx), {:black, guid})}

  def on_timer({:fill_hall, guid}, guid, ctx), do: fill_hall(guid, ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_cinematic_end(guid, TresayneIntro, ctx), do: fill_hall(guid, ctx)
  def on_cinematic_end(_guid, _cinematic, _ctx), do: :ok

  # Who leaves the zone before the scene would keep the black screen in the next one, until they log in again.
  @impl true
  def on_remove_from_map(%{guid: guid}, ctx) do
    case Map.pop(cleared(ctx), {:black, guid}) do
      {nil, _} -> :ok
      {true, rest} -> {[{:cancel_timer, {:scene, guid}}, {:fade_end, guid}], rest}
    end
  end

  defp fill_hall(guid, ctx) do
    {units, rest} = Map.pop(cleared(ctx), guid, [])

    {[{:cancel_timer, {:fill_hall, guid}}, {:show_to, guid, units}], rest}
  end

  # The units taken from each player's view, and `{:black, guid}` for whoever waits for the scene.
  defp cleared(ctx), do: state(ctx) || %{}
end
