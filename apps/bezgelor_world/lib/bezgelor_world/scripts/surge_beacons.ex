defmodule BezgelorWorld.Scripts.SurgeBeacons do
  @moduledoc """
  "Electrical Disturbance" (quest 7488, Crimson Badlands; GitHub #3592): the player places a Surge Beacon on each of two
  rock overlooks. What stands there before is a mound of earth, the unit that is used (Creature2 36371 and 36373, "Surge
  Beacon Placement"). The beacon itself (36379, "Q7488_SurgeBeacon") comes with the use: a recording of the live game
  (https://www.youtube.com/watch?v=vJ6zW65HGVA&t=181, 2015) shows neither before it, and each with its impact and the
  glow of its own Creature2ActionSet (3428) from that moment.

  Designed (docs/design/designed-values.md, "The Surge Beacons of Electrical Disturbance"): each beacon is its player's
  alone, and stands until the quest is handed in or dropped. It goes with a player who leaves the zone, and stands
  there again, without its impact, when they come back.
  """
  use BezgelorWorld.Script, map: 2997

  alias BezgelorWorld.Script.Context

  @quest 7488
  @beacon 36_379
  # The steps' markers, WorldLocation2 28599 and 28609, by the step's index.
  @places %{
    0 => {-22_165.033, -916.294, -28_302.332},
    1 => {-22_446.363, -869.218, -28_440.229}
  }

  # Entity type Simple, as the archive's other props are.
  @simple 10
  @held [1, 2]

  @doc "The beacon's Creature2 id."
  def beacon, do: @beacon

  @doc "Where the beacon of each step comes down, by the step's index."
  def places, do: @places

  # (`/c quest finish` does the steps and the hand-in at once: no beacon for a quest that is over)
  @impl true
  def on_objective_update(%{guid: guid}, @quest, index, progress, ctx)
      when is_map_key(@places, index) and progress > 0 do
    if Context.quest_state(ctx, guid, @quest) in @held,
      do: beacon(ctx, guid, index, true),
      else: []
  end

  def on_objective_update(_player, _quest_id, _index, _progress, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: guid}, @quest, new, _old, ctx) when new not in @held,
    do: take_away(ctx, guid)

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  @impl true
  def on_add_to_map(%{type: :player, guid: guid}, ctx) do
    with state when state in @held <- Context.quest_state(ctx, guid, @quest),
         [_ | _] = progress <- Context.quest_objectives(ctx, guid, @quest) do
      for {count, index} <- Enum.with_index(progress),
          is_map_key(@places, index) and count > 0,
          action <- beacon(ctx, guid, index, false),
          do: action
    else
      _ -> :ok
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx), do: take_away(ctx, guid)
  def on_remove_from_map(_entity, _ctx), do: :ok

  # (at its own height: the overlook is a rock of the map, 80 m over the terrain)
  defp beacon(ctx, guid, index, birth) do
    tag = tag(guid, index)

    if Context.spawned(ctx, tag) == [],
      do: [
        {:spawn, @beacon, @places[index],
         %{tag: tag, only_for: guid, birth: birth, entity_type: @simple, keep_height: true}}
      ],
      else: []
  end

  defp take_away(ctx, guid),
    do:
      for(
        index <- Map.keys(@places),
        unit <- Context.spawned(ctx, tag(guid, index)),
        do: {:despawn, unit}
      )

  defp tag(guid, index), do: {:surge_beacon, guid, index}
end
