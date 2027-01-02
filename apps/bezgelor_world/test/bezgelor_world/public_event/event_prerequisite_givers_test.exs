defmodule BezgelorWorld.PublicEvent.EventPrerequisiteGiversTest do
  @moduledoc """
  Quests gated on a public event (Prerequisite type 117) against the area of that event. The server makes every
  player inside an area event's join radius a member, and type 117 reads exactly those memberships. So:

    * NotEqual ("not while in the event"): the quest's giver must stand outside the event's area, beyond the
      distance at which a member leaves it, or a player at the giver can never take the quest while the event runs.
      "Mining Opportunity" (5284) was refused to everyone while Pikefall Expedition (49) was centred on its giver;
    * Equal ("only while in the event"): the giver must stand inside the join radius.

  Checked for every quest whose prerequisite names an event that the server defines with an area of its own. There is
  none now: the one defined event with such a quest (49) takes in a whole zone.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: EventData
  alias BezgelorData.Store
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Zone.PublicEvents

  @public_event 117
  @equal 1
  @not_equal 2

  # "Mining Opportunity", given by "Loftite" Pike (21146), refused to members of Pikefall Expedition (49).
  @mining_opportunity 5284
  @pikefall 49
  @loftite_pike 21_146

  # {quest id, comparison, event id} for every type 117 condition of a quest's accept prerequisite.
  defp event_gated_quests do
    for quest <- Store.list(:quests),
        prerequisite = Map.get(quest, :prerequisiteId, 0),
        prerequisite not in [0, nil],
        {:ok, row} <- [Store.get_prerequisite(prerequisite)],
        i <- 0..2,
        Map.get(row, :"prerequisiteTypeId#{i}") == @public_event,
        uniq: true,
        do:
          {quest.id, Map.get(row, :"prerequisiteComparisonId#{i}"), Map.get(row, :"objectId#{i}")}
  end

  defp spawn_positions(creature_id, world_id) do
    for zone <- Store.get_all_spawn_zones(),
        zone.world_id == world_id,
        spawn <- zone.creature_spawns,
        spawn.creature_id == creature_id,
        do: position(spawn.position)
  end

  defp position([x, y, z]), do: {x / 1, y / 1, z / 1}
  defp position({x, y, z}), do: {x / 1, y / 1, z / 1}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # Every {quest, comparison, event, giver, position, distance} where the event has an area on this server.
  defp checked do
    for {quest_id, comparison, event_id} <- event_gated_quests(),
        {anchor, join, leave} <- [PublicEvents.area(event_id)],
        %{world_id: world_id} <- [EventData.template(event_id)],
        giver <- Relations.givers(quest_id),
        pos <- spawn_positions(giver, world_id),
        do: %{
          quest: quest_id,
          comparison: comparison,
          event: event_id,
          giver: giver,
          distance: distance(pos, anchor),
          join: join,
          leave: leave
        }
  end

  test "a quest refused to an event's members has its giver outside that event's area" do
    rows = checked()

    inside =
      for %{comparison: @not_equal, distance: d, leave: leave} = row <- rows, d <= leave, do: row

    assert inside == [],
           "givers standing in the area of the event their quest is refused in (NotEqual): " <>
             Enum.map_join(inside, "; ", fn r ->
               "quest #{r.quest}, event #{r.event}, giver #{r.giver} at #{Float.round(r.distance, 1)} (leaves beyond #{r.leave})"
             end)
  end

  test "a quest that needs an event has its giver inside that event's join radius" do
    outside =
      for %{comparison: @equal, distance: d, join: join} = row <- checked(), d > join, do: row

    assert outside == [],
           "givers outside the event their quest needs (Equal): " <>
             Enum.map_join(outside, "; ", fn r ->
               "quest #{r.quest}, event #{r.event}, giver #{r.giver} at #{Float.round(r.distance, 1)} (joins within #{r.join})"
             end)
  end

  test "\"Mining Opportunity\" (5284) is refused to the members of the event it starts, which has no area of its own" do
    # Everybody in Demonclaw Pass is a member while it runs, Pike's place included: he is away then, and offers
    # the quest again once it is over.
    assert {@mining_opportunity, @not_equal, @pikefall} in event_gated_quests()
    assert @loftite_pike in Relations.givers(@mining_opportunity)
    assert %{scope: :zone, start: %{kind: :script}} = BezgelorWorld.PublicEvent.Definitions.get(@pikefall)
    assert PublicEvents.area(@pikefall) == nil
  end
end
