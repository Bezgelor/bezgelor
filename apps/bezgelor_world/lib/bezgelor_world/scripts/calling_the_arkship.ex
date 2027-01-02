defmodule BezgelorWorld.Scripts.CallingTheArkship do
  @moduledoc """
  "Calling the Arkship" (Quest2 4926, Galeras), step 1 "Speak with Technician Nanci" (QuestObjective 6960): the
  scene retail's server script ran, in the order and at the times a recording of the live game shows
  ([Wildstar Calling The Arkship, 2016](https://www.youtube.com/watch?v=p02b2-jlGXQ), 0:31 to 0:49;
  docs/design/designed-values.md, Quests).

  Nanci (Creature2 18761, "Technician Nanci - Personal") asks what she can do (text 165147), the player answers
  (165148, a speech bubble only), she says that she just finished (165149), walks to the Radio Equipment (18825;
  WorldLocation2 13617 is the place before it) and says that it works again (165150). A Dominion mortar hits:
  Spell4 27300 "Q4926 - Dominion Mortar", whose damage row and camera shake (Spell4 27301, cast by a Proxy row)
  have a delay of 4 s; the script casts the shake itself, at the hit. Nanci dies, and the step is done.

  The scene is the player's own: from the accept on a copy of Nanci for that player alone stands in the place of the
  world's (a change at the talk would show: the client fades one out and the other in). Once the
  step is done the world's Nanci stays out of that player's view (ours, see designed-values.md). A player who leaves in the
  middle of it, or drops the quest, finds her where she stood.

  On the way up the mountain (step 2) Mayor Crofton calls about the Target Dummies (`Dummies`), the piles that give
  "Target This" (4758): "See those target dummies? ..." (text 176731), which no CommunicatorMessages row has.
  """
  use BezgelorWorld.Script, map: 51, objectives: [6960]

  alias BezgelorProtocol.Packets.World.{ServerStoryTextUnit, ServerUnitInUse}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.EldanInformationConstruct

  @quest 4926
  @index 0
  @objective 6960
  @target_this 4758
  @crofton 17_553
  @dummies_line 176_731
  @accepted 1
  # Accepted, achieved, completed.
  @held [1, 2, 3]
  @done [2, 3]

  @nanci 18_761
  # Where the world's Nanci is placed (designed_spawns.json), and how she stands there.
  @place {5245.442, -882.4587, -2349.449}
  @yaw 2.123731
  # "Q4926 - Calling Arkship - Invisible Unit".
  @mortar 18_784
  @mortar_shot 27_300
  @camera_shake 27_301

  @greeting 165_147
  @answer 165_148
  @finished 165_149
  @working 165_150
  @working_gesture 1362

  # WorldLocation2 13617, and the captured Radio Equipment (18825).
  @radio_place {5236.682, -883.254, -2355.228}
  @radio {5235.846, -883.195, -2357.428}

  # From the recording at a quarter second, after the greeting (0:31.25). The shot leaves so that its 4 s delay
  # ends at the hit (0:46.6); the step's message shows 1 s after the credit, as at the Radio Transmitter.
  @busy_ms 0
  @answer_ms 2_250
  @finished_ms 5_000
  @walk_ms 7_500
  @working_ms 11_000
  # The gesture lasts 4 s (`visual_effect`), and she holds it until the hit.
  @gesture_ms 14_700
  @shot_ms 11_400
  @hit_ms 15_400
  @credit_ms 16_250
  # The shake's effect goes out in a message of its own; it must not reach a dead unit.
  @death_after_hit_ms 100
  # Designed: the recording last shows her body at 0:57, as the player turns away, and does not show it go. 30 s after
  # the hit, the server's time for the corpse of a unit that does not respawn.
  @clear_ms 45_400

  # 10.5 m; the recording has 3.25 s from her first step to the radio.
  @walk_speed 3.2

  @doc "The scene's times in ms after the greeting."
  def timings,
    do: %{
      busy: @busy_ms,
      answer: @answer_ms,
      finished: @finished_ms,
      walk: @walk_ms,
      working: @working_ms,
      gesture: @gesture_ms,
      shot: @shot_ms,
      hit: @hit_ms,
      credit: @credit_ms,
      clear: @clear_ms
    }

  @impl true
  def on_load(_ctx), do: {[], %{running: MapSet.new(), told: MapSet.new()}}

  @impl true
  def on_activate(%{guid: player, alive?: true}, %{creature_id: @nanci}, :interact, ctx) do
    if open?(ctx, player) and not running?(ctx, player) do
      # (her copy is there from the accept or the arrival; `own_nanci/2` gives nothing then)
      {own_nanci(ctx, player) ++
         [{:say, nanci(player), {:text_id, @greeting}}] ++
         for({step, ms} <- timings(), do: {:timer, {step, player}, ms}),
       Map.update!(state(ctx), :running, &MapSet.put(&1, player))}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # The talk mark over her and the client's prompt go as the scene starts.
  @impl true
  def on_timer({:busy, player}, _data, ctx) do
    for unit <- Context.spawned(ctx, tag(player)),
        do: {:packet, player, %ServerUnitInUse{unit_id: unit, in_use: true}}
  end

  def on_timer({:answer, player}, _data, _ctx),
    do: [{:packet, player, %ServerStoryTextUnit{text_id: @answer, unit_id: player}}]

  def on_timer({:finished, player}, _data, _ctx),
    do: [{:say, nanci(player), {:text_id, @finished}}]

  def on_timer({:walk, player}, _data, _ctx),
    do: [{:move_to, nanci(player), @radio_place, @walk_speed}]

  def on_timer({:working, player}, _data, _ctx),
    do: [
      {:face, nanci(player), @radio},
      {:say, nanci(player), working_line()},
      {:visual_effect, nanci(player), @working_gesture}
    ]

  def on_timer({:gesture, player}, _data, _ctx),
    do: [{:visual_effect, nanci(player), @working_gesture}]

  def on_timer({:shot, player}, _data, _ctx),
    do: [
      {:spawn, @mortar, @radio_place, only_for: player, tag: mortar_tag(player)},
      {:cast, {:spawned, mortar_tag(player)}, @mortar_shot, nanci(player),
       spared: [player], skip_proxies: [@camera_shake]}
    ]

  def on_timer({:hit, player}, _data, _ctx),
    do: [
      {:cast, {:spawned, mortar_tag(player)}, @camera_shake, nanci(player), spared: [player]},
      {:timer, {:death, player}, @death_after_hit_ms}
    ]

  def on_timer({:death, player}, _data, _ctx), do: [{:kill, nanci(player)}]

  def on_timer({:credit, player}, _data, ctx) do
    if open?(ctx, player),
      do: [
        {:advance_objective, player, @objective, 1},
        {:log, :info, "[Script] Calling the Arkship: #{player} spoke with Technician Nanci"}
      ],
      else: :ok
  end

  def on_timer({:clear, player}, _data, ctx),
    do: {remove_units(ctx, player), Map.update!(state(ctx), :running, &MapSet.delete(&1, player))}

  def on_timer(_name, _data, _ctx), do: :ok

  # Once in a stay on the map, and not to who has the dummies' quest already.
  @impl true
  def on_signal(:dummies, player, ctx) do
    if on_the_way?(ctx, player) and player not in state(ctx).told do
      {[{:talking_head, player, {:text, @dummies_line, @crofton}}],
       Map.update!(state(ctx), :told, &MapSet.put(&1, player))}
    else
      :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # The quest taken: her own copy, long before the player comes to her. Dropped: the scene ends and the world's Nanci
  # is back.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, @accepted, _old, ctx),
    do: own_nanci(ctx, player)

  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) when new not in @held do
    {actions, state} = stop(ctx, player)
    {actions ++ for(unit <- world_nanci(ctx), do: {:show_to, player, unit}), state}
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # Who has done the step comes back to a town without her.
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    if done?(ctx, player),
      do: for(unit <- world_nanci(ctx), do: {:hide_from, player, unit}),
      else: own_nanci(ctx, player)
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx), do: stop(ctx, player)
  def on_remove_from_map(_entity, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  defp tag(player), do: {:nanci, player}
  defp mortar_tag(player), do: {:mortar, player}
  defp nanci(player), do: {:spawned, tag(player)}
  defp running?(ctx, player), do: player in state(ctx).running

  defp ended(ctx, player),
    do: Map.new(state(ctx), fn {k, players} -> {k, MapSet.delete(players, player)} end)

  # Her copy in place of the world's Nanci, for a player on the step who has none.
  defp own_nanci(ctx, player) do
    with true <- open?(ctx, player),
         [] <- Context.spawned(ctx, tag(player)),
         [_ | _] = units <- world_nanci(ctx) do
      for(unit <- units, do: {:hide_from, player, unit}) ++
        [
          {:spawn, @nanci, @place, only_for: player, tag: tag(player), yaw: @yaw},
          {:set_flags, nanci(player), %{passive: true}}
        ]
    else
      _ -> []
    end
  end

  defp open?(ctx, player),
    do: Context.quest_state(ctx, player, @quest) == @accepted and progress(ctx, player) == 0

  defp on_the_way?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == @accepted and progress(ctx, player) > 0 and
      Context.quest_state(ctx, player, @target_this) == nil
  end

  defp done?(ctx, player) do
    case Context.quest_state(ctx, player, @quest) do
      @accepted -> progress(ctx, player) > 0
      state -> state in @done
    end
  end

  defp progress(ctx, player),
    do: Enum.at(Context.quest_objectives(ctx, player, @quest) || [], @index, 0)

  # Not the copies this script spawned. By her place, alive or dead: killed she is back after a minute, and stays out of
  # the view of who entered meanwhile (GitHub #3707).
  defp world_nanci(ctx) do
    {x, _y, z} = @place
    copies = ctx.spawned |> Map.values() |> List.flatten()
    Context.placed_at(ctx, @nanci, {x, z}, 1.0) -- copies
  end

  # The text opens her gesture by its `$(self.visual=1362)` tag, which a chat line would print (`@working_gesture`).
  defp working_line do
    case BezgelorData.get_text(@working) do
      {:ok, text} -> EldanInformationConstruct.line_text(text)
      _ -> ""
    end
  end

  # (Nothing for a player without a copy of her.)
  defp stop(ctx, player) do
    if Context.spawned(ctx, tag(player)) == [] do
      {[], ended(ctx, player)}
    else
      timers = for step <- [:death | Map.keys(timings())], do: {:cancel_timer, {step, player}}
      {timers ++ remove_units(ctx, player), ended(ctx, player)}
    end
  end

  defp remove_units(ctx, player) do
    for tag <- [tag(player), mortar_tag(player)],
        Context.spawned(ctx, tag) != [],
        do: {:despawn, {:spawned, tag}}
  end

  defmodule Dummies do
    @moduledoc """
    A player comes to a pile of Target Dummies (Creature2 20228): told to the quest's map script. The reach is ours: in
    the recording the call stood in the client's queue as the player passed the first pile.
    """
    use BezgelorWorld.Script, creature: 20_228, range: 20.0

    @impl true
    def on_enter_range(%{type: :player, guid: player}, _ctx),
      do: [{:signal, :map, :dummies, player}]

    def on_enter_range(_entity, _ctx), do: :ok
  end
end
