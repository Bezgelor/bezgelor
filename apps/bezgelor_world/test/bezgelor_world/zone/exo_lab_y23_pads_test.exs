defmodule BezgelorWorld.Zone.ExoLabY23PadsTest do
  @moduledoc """
  Exo-Lab Y23 (Blighthaven, Dominion, issue 3149). "Science Without Bounds" (9003) lights the teleport pad in the Auric Gardens with
  its fifth step, and the pad moved nobody, so "Maximum Potency" (9004), "Containing the Destruction" (9005) and "Viral Antibodies" (9006)
  could not be reached. The pad outside is a unit (54201) without an activate spell, so it is walked into, once it is lit.
  From the laboratory below another pair of pads leads to the Empyreal Caverns.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.MapPads

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 300_000

  @world 1061
  @faction 166
  @quest 9003
  @pad 54_201
  @outside 42_410
  @inside 42_413
  @to_caverns 42_416
  @caverns 42_421
  # The quest on its last step, which is done inside.
  @lit [1, 1, 5, 1, 1, 0]
  # "Maximum Potency" and the marker of its last step.
  @bloom_quest 9004
  @bloom_marker 42_972
  @bloom 52_586

  # Whom and what the lab's quests need inside, and the WorldLocation2 of the room.
  @rooms %{
    # Furlo Gre and Mondo Zax, the devices of "Containing the Destruction".
    52_071 => 42_964,
    52_054 => 42_965,
    54_341 => 42_887,
    54_345 => 42_888,
    54_338 => 43_338,
    54_339 => 43_338,
    54_340 => 43_338
  }

  test "the surface pad takes a player down once the quest lights it, not before, and there is a way back" do
    zone = pad_zone(@world)
    id = walker()
    top = place(@outside)

    # Dark: the step before the last is still to do.
    save(id, @quest, 1, List.replace_at(@lit, 4, 0))
    guid = enter_at(zone, id, offset(top, 12.0), @faction)
    walk(zone, guid, [offset(top, 1.0)])
    refute_receive {:connection_message, {:use_portal, _}}, 1_000
    leave(zone, guid)

    # Lit on the quest's last step, with every step done, and once it is handed in, the next quest taken: also for those
    # who had the quests in their log before the pad led anywhere.
    done = List.replace_at(@lit, 5, 1)

    for {state, objectives} <- [{1, @lit}, {2, done}, {3, done}] do
      save(id, @quest, state, objectives)
      if state == 3, do: save(id, @bloom_quest, 1, [0, 0, 0])
      unit_carries(zone, id, @pad, @outside, @inside, @faction)
    end

    carries(zone, id, @inside, @outside, @faction)
  end

  test "the pads between the laboratory and the caverns lead to each other, and the bloom there does its step" do
    zone = pad_zone(@world)
    id = walker()
    carries(zone, id, @to_caverns, @caverns, @faction)
    carries(zone, id, @caverns, @to_caverns, @faction)

    save(id, @bloom_quest, 1, [1, 20, 0])
    assert [bloom] = creatures_of(zone, @bloom, place(@bloom_marker), 8.0)
    guid = enter_at(zone, id, offset(bloom.entity.position, 1.0), @faction)
    Instance.activate_unit(zone, guid, bloom.entity.guid, :cast, 1)

    assert eventually(
             fn ->
               get_in(MemoryStore.dump(id), [:quests, @bloom_quest]).objectives == [1, 20, 1]
             end,
             8_000
           ),
           "the bloom did not do the step"

    leave(zone, guid)
  end

  test "the lab's people and devices stand in their rooms, not on the pad that leads down" do
    units = DesignedSpawns.for_world(@world)

    for %{quest_id: quest, creature_id: creature, position: [x, y, z]} <- units,
        quest in 9003..9006 do
      assert distance({x, y, z}, place(@outside)) > 8.0,
             "creature #{creature} of #{quest} stands on the pad"
    end

    for {creature, marker} <- @rooms do
      assert [_ | _] = own = Enum.filter(units, &(&1.creature_id == creature))

      for %{position: [x, y, z]} <- own do
        assert distance({x, y, z}, place(marker)) < 8.0,
               "creature #{creature} stands at #{inspect({x, y, z})}, not at WorldLocation2 #{marker}"
      end
    end
  end

  # The quests that start or end in the camp (9002 and 9003, and 9470) need them there.
  test "their captured copies stay in Titian Collective" do
    units = units(@world)

    for {creature, at} <- [
          {52_054, {1425.2, -960.9, -5204.4}},
          {52_071, {1417.5, -960.9, -5213.8}}
        ] do
      assert Enum.any?(units, fn {id, position} ->
               id == creature and distance(position, at) < 1.0
             end),
             "nobody (#{creature}) at #{inspect(at)}"
    end
  end

  test "nobody stands where a player who comes back to them is carried off" do
    assert beside_pad(@world, @outside) == [@pad]
    for marker <- [@inside, @to_caverns, @caverns], do: assert(beside_pad(@world, marker) == [])

    assert behind_pad(
             @world,
             [@pad | ["wl42410-wl42413:out", "wl42416-wl42421:in", "wl42416-wl42421:out"]]
           ) == []
  end
end
