defmodule BezgelorWorld.Zone.ExoLabZ42PadsTest do
  @moduledoc """
  Exo-Lab Z42 (Blighthaven, Exile, issue 3149). "Clean Room" (8993) lights the teleport pad in the Gilded Fields with
  its fifth step, and the pad moved nobody, so "Active Ingredients" (8995), "Synthesis" (8996) and "Contamination" (8997)
  could not be reached. The pad outside is a unit (54200) without an activate spell, so it is walked into, once it is lit.
  From the laboratory below another pair of pads leads to the Ethereal Caverns.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.MapPads

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 300_000

  @world 1061
  @faction 167
  @quest 8993
  @pad 54_200
  @outside 41_291
  @inside 41_292
  @to_caverns 41_294
  @caverns 41_301
  # The quest on its last step, which is done inside.
  @lit [1, 1, 5, 1, 1, 0]
  # "Active Ingredients" and the marker of its last step.
  @bloom_quest 8995
  @bloom_marker 41_953
  @bloom 52_586

  # Whom and what the lab's quests need inside, and the WorldLocation2 of the room.
  @rooms %{
    # Lucy and Victor Lazarin, the devices of "Synthesis", Victor of "Contamination".
    52_047 => 41_951,
    52_044 => 41_957,
    53_000 => 41_699,
    53_203 => 41_833,
    52_832 => 41_963,
    52_836 => 41_963,
    53_001 => 41_963,
    53_201 => 41_984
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
        quest in 8993..8997 do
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

  # The quests that start or end in the camp (8993 and 8994, and 9471) need them there.
  test "their captured copies stay in Aurelian Enclave" do
    units = units(@world)

    for {creature, at} <- [
          {52_044, {1495.6, -949.8, -4891.7}},
          {52_047, {1496.8, -949.7, -4884.9}}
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
             [@pad | ["wl41291-wl41292:out", "wl41294-wl41301:in", "wl41294-wl41301:out"]]
           ) == []
  end
end
