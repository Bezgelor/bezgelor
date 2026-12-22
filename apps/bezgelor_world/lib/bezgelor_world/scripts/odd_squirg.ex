defmodule BezgelorWorld.Scripts.OddSquirg do
  @moduledoc """
  "The Squirg and I" (Exile 8811, Dominion 8817; Whitevale; #2994, #2800): once the ten attacks are done,
  the Odd Squirg comes to the player, who hands the quest in to it where they stand.

  The step says "Communicate with the Odd Squirg" and Quest2 has no receiver location for either quest, so
  the client draws no marker and no arrow. That the receiver came to the player is derived, from:

    * Creature2 has three Odd Squirgs: the giver 46520, a "Companion" 46538 and the "Quest Receiver" 46670,
      which has no visibility prerequisite and greets with "Together we will do great things".
    * Jabbithole's page of the Odd Squirg (npcs/odd-squirg-2, archived 2017-09-16) has 97 pins: two at the
      giver's (3996, 379), 95 elsewhere, up to 612 m from it. The page lists the quests under both "starts" and
      "completes", so it puts the units of that name together, and the pins may be the Companion's.

  Each player with the quest achieved has a receiver of their own (`only_for`), `beside/0` m in front of them
  and turned to them, or at their own spot where the ground in front is not level with them (`stand/2`). It
  waits there; when the player is more than `leash/0` m away from it and has stopped, it stands by them
  again. It goes when the quest is handed in or abandoned and when the player leaves Whitevale or the world,
  and is there again when they come back. The receiver beside the giver
  (`designed_spawns.json`) stays. Designed: docs/design/designed-values.md, Quests.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorData.{Terrain, ZoneMap}
  alias BezgelorProtocol.WorldZone
  alias BezgelorWorld.Script.Context

  @quests [8811, 8817]
  @receiver 46_670
  @achieved 2
  # The WorldZone the quest and its attacks are in.
  @whitevale 137

  @beside_m 3.0
  @leash_m 25.0
  @tick_ms 1_000
  # The ground in front may be this much higher or lower than the player (metres).
  @step_m 1.5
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

      cond do
        not whitevale?(ctx, at) ->
          {despawn(ctx, guid) ++ [look], state}

        player.alive? and Context.distance(at, last) < @still_m and left_behind?(ctx, guid, at) ->
          {despawn(ctx, guid) ++ stand(player, ctx) ++ [look], state}

        true ->
          {[look], state}
      end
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
        {if(whitevale?(ctx, player.position), do: stand(player, ctx), else: []) ++
           [{:timer, {:look, guid}, @tick_ms}], Map.put(state(ctx), guid, player.position)}
  end

  defp go(guid, ctx) do
    if Map.has_key?(state(ctx), guid),
      do: {despawn(ctx, guid) ++ [{:cancel_timer, {:look, guid}}], Map.delete(state(ctx), guid)},
      else: :ok
  end

  # Whether the spot is in Whitevale. A spot the map gives no zone for counts as in it: a player must not lose
  # the squirg to a gap in the map, or on a server without the zone files.
  defp whitevale?(ctx, at) do
    case ZoneMap.zone_at(ctx.world_id, at) do
      {:ok, zone} -> @whitevale in [zone | WorldZone.ancestors(zone)]
      _ -> true
    end
  end

  # In front of the player, turned to them. At a cliff or a slope, on a bridge or a floor above the ground, or
  # where the ground is not known, it stands where the player does, a spot they are sure to reach.
  defp stand(%{guid: guid, position: {x, y, z} = here, rotation: {yaw, _, _}}, ctx) do
    {ax, az} = {x - :math.sin(yaw) * @beside_m, z - :math.cos(yaw) * @beside_m}
    ground = Terrain.height_at(ctx.world_id, ax, az)
    at = if ground != nil and abs(ground - y) <= @step_m, do: {ax, ground, az}, else: here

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
