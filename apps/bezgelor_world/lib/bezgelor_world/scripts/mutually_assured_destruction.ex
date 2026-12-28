defmodule BezgelorWorld.Scripts.MutuallyAssuredDestruction do
  @moduledoc """
  "Mutually Assured Destruction" (Whitevale: 5707, Exile, and 5727, Dominion): the escape from the Terraformer, its last step
  (QuestObjective 13691 and 13692), which names nothing to use.

  Two recordings of the Dominion quest show it (`BezgelorWorld.Cinematic.TerraformerSelfDestruct` names them); the
  smoke, the throw and the cutscene's start agree to about a tenth of a second. From the step at the Terraformer Console on:

    * at once the panel "WARNING: SELF-DESTRUCT INITIATED" (text 344984), and the giver's call, which the client starts by
      itself (CommunicatorMessages 3689 and 3690);
    * after 1.1 s Spell4 39262 "Jetpack - Q5707/Q5727 Mutually Assured Destruction": smoke, and half a second later the player
      flies straight up, far over the tower;
    * after 3 s the cutscene, in which the tower breaks: the step is done then, for the client shows the broken tower to a
      player whose quest is achieved;
    * at its end the pack is gone and the player stands in their faction's camp (`BezgelorWorld.ObjectiveTeleports`).

  The pack itself is the client's data: the fallen soldier's jetpack (45445, 45446) puts the player under Spell4 44437, its
  action bar (`BezgelorWorld.Quest.TagAuras`).

  Ours: the Exile quest runs at the Dominion's times. The pack goes too when the quest is dropped. A player who skips the
  cutscene goes to the camp at once. One who comes back to the Blasted Fields with the escape still to do (left the world before
  the tower broke, or did the console before this script) gets the cutscene; one who leaves the world between the break
  and the scene's end is not taken to the camp. `hold_ms/0` after the cutscene started the player goes on if the
  client never reports its end.
  """
  use BezgelorWorld.Script, map: 51, objectives: [13_691, 13_692]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Cinematic.TerraformerSelfDestruct
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Spell.Prerequisite

  # Quest => its escape step.
  @escapes %{5707 => 13_691, 5727 => 13_692}
  @console_index 1
  @escape_index 2
  @accepted 1
  # Achieved, completed.
  @done [2, 3]

  @pack 44_437
  @throw 39_262
  @warning 344_984
  # The thrust's own condition: in trigger volume 5467, read as the Blasted Fields.
  @in_the_fields 18_259

  # ms after the console, read at an eighth of a second.
  @throw_ms 1_100
  @cutscene_ms 3_000
  # Designed: a moment for a player who comes back, and for a client that never reports the cutscene's end.
  @resume_ms 1_000
  @grace_ms 5_000

  @doc "How long after the cutscene starts the player leaves at the latest (ms)."
  def hold_ms, do: TerraformerSelfDestruct.duration_ms() + @grace_ms

  # The players in the scene, guid => quest.
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_objective_update(%{guid: guid}, quest, @console_index, progress, ctx)
      when is_map_key(@escapes, quest) and progress >= 1 do
    if escaping?(ctx, guid, quest) and not in_scene?(ctx, guid) do
      {[
         {:packet, guid, ServerStoryPanelCustomShow.new(:urgent, @warning)},
         {:timer, {:throw, guid}, @throw_ms},
         {:timer, {:cutscene, guid}, @cutscene_ms}
       ], Map.put(state(ctx), guid, quest)}
    else
      :ok
    end
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  # Back in the Blasted Fields or a place in them with the escape still to do.
  @impl true
  def on_enter_zone(%{guid: guid}, world_zone_id, ctx) do
    quest = Enum.find(Map.keys(@escapes), &escaping?(ctx, guid, &1))

    if quest && not in_scene?(ctx, guid) &&
         Prerequisite.met?(@in_the_fields, %{world_zone_id: world_zone_id}),
       do: {[{:timer, {:cutscene, guid}, @resume_ms}], Map.put(state(ctx), guid, quest)},
       else: :ok
  end

  @impl true
  def on_timer({:throw, guid}, _data, _ctx), do: [{:apply_aura, guid, @throw}]

  def on_timer({:cutscene, guid}, _data, _ctx),
    do: [
      {:cinematic, guid, TerraformerSelfDestruct},
      {:timer, {:broken, guid}, TerraformerSelfDestruct.broken_ms()},
      {:timer, {:over, guid}, hold_ms()}
    ]

  def on_timer({:broken, guid}, _data, ctx), do: escape(guid, Map.get(state(ctx), guid))
  def on_timer({:over, guid}, _data, ctx), do: over(guid, ctx)
  # (kept in the scene until the step's own move is held back, `on_objective_teleport/3`)
  def on_timer({:left, guid}, _data, ctx), do: {[], Map.delete(state(ctx), guid)}
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_cinematic_end(guid, TerraformerSelfDestruct, ctx), do: over(guid, ctx)
  def on_cinematic_end(_guid, _cinematic, _ctx), do: :ok

  # The step would move the player as it is done, in the middle of the cutscene: `over/2` does it.
  @impl true
  def on_objective_teleport(guid, objective, ctx) when objective in [13_691, 13_692] do
    if in_scene?(ctx, guid), do: [{:remove_aura, guid, @pack}], else: :ok
  end

  def on_objective_teleport(_guid, _objective, _ctx), do: :ok

  # Achieved, dropped or reset: the pack goes. Dropped in the middle of the scene: the scene ends with it.
  @impl true
  def on_quest_state_change(%{guid: guid}, quest, new, @accepted, ctx)
      when is_map_key(@escapes, quest) and new != @accepted do
    pack = [{:remove_aura, guid, @pack}]

    if new not in @done and in_scene?(ctx, guid),
      do: {pack ++ cancel(guid), Map.delete(state(ctx), guid)},
      else: pack
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{guid: guid}, ctx) do
    if in_scene?(ctx, guid),
      do: {cancel(guid), Map.delete(state(ctx), guid)},
      else: :ok
  end

  # The cutscene ended or was skipped (a test command plays it too: that moves nobody).
  defp over(guid, ctx) do
    case Map.fetch(state(ctx), guid) do
      {:ok, quest} ->
        # (skipped before the tower broke: the step is done now, and only then the player leaves the scene)
        step = if escaping?(ctx, guid, quest), do: escape(guid, quest), else: []

        {cancel(guid) ++
           step ++ [{:objective_teleport, guid, @escapes[quest]}, {:timer, {:left, guid}, 0}],
         state(ctx)}

      :error ->
        :ok
    end
  end

  defp escape(_guid, nil), do: :ok
  defp escape(guid, quest), do: [{:advance_objective, guid, @escapes[quest], 1}]

  defp cancel(guid),
    do: for(step <- [:throw, :cutscene, :broken, :over], do: {:cancel_timer, {step, guid}})

  defp in_scene?(ctx, guid), do: Map.has_key?(state(ctx), guid)

  # The console is done and the escape is not.
  defp escaping?(ctx, guid, quest) do
    Context.quest_state(ctx, guid, quest) == @accepted and
      case Context.quest_objectives(ctx, guid, quest) do
        objectives when is_list(objectives) ->
          (Enum.at(objectives, @console_index) || 0) >= 1 and
            (Enum.at(objectives, @escape_index) || 0) < 1

        _ ->
          false
      end
  end
end
