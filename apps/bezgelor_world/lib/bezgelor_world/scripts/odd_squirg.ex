defmodule BezgelorWorld.Scripts.OddSquirg do
  @moduledoc """
  "The Squirg and I" (Exile 8811, Dominion 8817; Whitevale; #2994, #2800): once the ten attacks are done,
  the Odd Squirg comes to the player, who hands the quest in to it where they stand.

  The step says "Communicate with the Odd Squirg" and Quest2 has no receiver location for either quest, so
  the client draws no marker and no arrow. What says that the receiver comes to the player:

    * Creature2 has three Odd Squirgs: the giver 46520, a "Companion" 46538 and the "Quest Receiver" 46670,
      which has no visibility prerequisite and greets with "Together we will do great things".
    * Jabbithole's contributors saw an Odd Squirg at 15 places. Two are the giver's (3996, 379); the other 13
      lie up to 600 m from it, all over the Blasted Fields, where the attacks are made
      (npcs/odd-squirg-2, archived 2017-09-16).

  Each player with the quest achieved has a receiver of their own (`only_for`), `beside/0` m in front of them
  and turned to them. It waits there; when the player is more than `leash/0` m away from it and has
  stopped, it stands in front of them again. It goes when the quest is handed in or abandoned and when
  the player leaves the world, and is there again when they come back. The receiver beside the giver
  (`designed_spawns.json`) stays. Designed: docs/design/designed-values.md, Quests.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Script.Context

  @quests [8811, 8817]
  @receiver 46_670
  @achieved 2

  @beside_m 3.0
  @leash_m 25.0
  @tick_ms 1_000
  # Less than this between two looks: the player has stopped.
  @still_m 1.0

  @flags %{passive: true, stationary: true, invulnerable: true}

  @doc "How far in front of the player the squirg stands (metres)."
  def beside, do: @beside_m

  @doc "How far the player may go from the squirg before it comes again (metres)."
  def leash, do: @leash_m

  # The state: the players whose squirg is out, each with where they were at the last look.
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_quest_state_change(%{guid: guid} = player, quest_id, _new, _old, ctx)
      when quest_id in @quests,
      do: if(waiting?(ctx, guid), do: come(player, ctx), else: go(guid, ctx))

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  @impl true
  def on_add_to_map(%{type: :player, guid: guid} = player, ctx),
    do: if(waiting?(ctx, guid), do: come(player, ctx), else: :ok)

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx), do: go(guid, ctx)
  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_timer({:look, guid}, _data, ctx) do
    with {:ok, last} <- Map.fetch(state(ctx), guid),
         %{position: at} = player <- Context.player(ctx, guid) do
      state = Map.put(state(ctx), guid, at)
      look = {:timer, {:look, guid}, @tick_ms}

      if player.alive? and Context.distance(at, last) < @still_m and left_behind?(ctx, guid, at),
        do: {despawn(ctx, guid) ++ stand(player) ++ [look], state},
        else: {[look], state}
    else
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  # Is one of the two quests achieved and not handed in?
  defp waiting?(ctx, guid),
    do: Enum.any?(@quests, &(Context.quest_state(ctx, guid, &1) == @achieved))

  defp come(%{guid: guid} = player, ctx) do
    if Map.has_key?(state(ctx), guid),
      do: :ok,
      else:
        {stand(player) ++ [{:timer, {:look, guid}, @tick_ms}],
         Map.put(state(ctx), guid, player.position)}
  end

  defp go(guid, ctx) do
    if Map.has_key?(state(ctx), guid),
      do: {despawn(ctx, guid) ++ [{:cancel_timer, {:look, guid}}], Map.delete(state(ctx), guid)},
      else: :ok
  end

  # In front of the player, turned to them.
  defp stand(%{guid: guid, position: {x, y, z}, rotation: {yaw, _, _}}) do
    at = {x - :math.sin(yaw) * @beside_m, y, z - :math.cos(yaw) * @beside_m}

    [
      {:spawn, @receiver, at, tag: {:squirg, guid}, only_for: guid, yaw: yaw + :math.pi()},
      {:set_flags, {:spawned, {:squirg, guid}}, @flags}
    ]
  end

  defp left_behind?(ctx, guid, at) do
    not Enum.any?(Context.spawned(ctx, {:squirg, guid}), fn unit ->
      case Context.creature(ctx, unit) do
        %{position: there} -> Context.distance(there, at) <= @leash_m
        nil -> false
      end
    end)
  end

  defp despawn(ctx, guid) do
    if Context.spawned(ctx, {:squirg, guid}) == [],
      do: [],
      else: [{:despawn, {:spawned, {:squirg, guid}}}]
  end
end
