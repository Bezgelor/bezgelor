defmodule BezgelorWorld.PublicEvent.LastResistanceLevelsTest do
  @moduledoc """
  Player reports 485 and 692 (Crimson Isle, levels 5): the Megatech Warbot of The Last Resistance
  (public event 142, Creature2 31792) "respawned" at level 24 and at level 44 after a player killed
  the level 6 one. The second Warbot is the event's own: its last objective (308) spawns one when
  none stands (`if_missing`). Creature2 31792 allows levels 1 to 50, and a unit spawned with no
  level took a random one in that range. A unit an event spawns now stands at the level of the
  zone's captured spawn of the same creature (the Warbot's captured Level stat is 6).

  The real Crimson Isle (world 870) with its captured spawns and the event's own definition, played
  as a player does: walk up to the station, kill the Warbot early, then the Contractors and Mercs.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.PublicEvent.Definitions

  @warbot 31_792
  @contractor 31_895
  @merc 31_864

  test "the Warbot the event spawns after the captured one was killed is level 6, like the captured one" do
    d = Definitions.get(142)

    zone =
      start_zone(
        world_id: 870,
        instance_id: 870_000 + System.unique_integer([:positive]),
        public_events: [d]
      )

    {ax, ay, az} = d.anchor

    player =
      enter(zone, connection(),
        position: {ax + 2.0, ay, az + 2.0},
        character: [level: 5],
        health: 100_000_000
      )

    await_packet(:server_public_event_start, 4_000)

    [captured] = creatures_of(zone, @warbot, d.anchor, 60.0)
    assert captured.entity.level == 6

    # Killed long before its step, as both reporters did.
    damage(zone, captured.entity.guid, player, 100_000_000)

    # (the Mercs come four and four)
    for {creature_id, count} <- [{@contractor, 5}, {@merc, 4}, {@merc, 4}] do
      units = eventually(fn -> alive(zone, creature_id, d.anchor, count) end, 4_000)
      assert units, "the event spawns #{count} of #{creature_id}"
      for u <- units, do: damage(zone, u.entity.guid, player, 100_000_000)
    end

    [spawned] =
      eventually(
        fn ->
          case Enum.reject(
                 alive(zone, @warbot, d.anchor, 1) || [],
                 &(&1.entity.guid == captured.entity.guid)
               ) do
            [_] = l -> l
            _ -> false
          end
        end,
        4_000
      )

    assert spawned.entity.level == 6
    assert spawned.entity.max_health == captured.entity.max_health
  end

  defp alive(zone, creature_id, anchor, count) do
    living =
      zone |> creatures_of(creature_id, anchor, 80.0) |> Enum.filter(&(&1.entity.health > 0))

    length(living) >= count and living
  end
end
