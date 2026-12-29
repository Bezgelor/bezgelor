defmodule BezgelorWorld.Quest.ReceiverLocationTest do
  @moduledoc """
  Player reports on Positive Probability (5843, Auroria): after Golthox falls at Mozyk Henge the quest's
  marker points there, and Preceptor Alpha is not at it. The quest's receiver location is WorldLocation2
  42622 at the henge; its alternate receiver location 9796 is the hub, where the capture has Preceptor
  Alpha 13746, 490 m away. `tools/designed_spawns/generate.py` took a receiver at the alternate location
  for one at the hand-in, so 26070, the Preceptor Alpha of this hand-in (Creature2 questIdReceive 5843,
  no visibility prerequisite, no captured spawn), stood nowhere. The quest's own receiver location now
  needs a receiver near it, whatever stands at the alternates.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Zone.VisibilityGates

  @positive_probability 5843
  @preceptor_alpha 26_070
  @hub_preceptor_alpha 13_746
  @receiver_location 42_622
  @alternate_location 9_796

  test "the quest is handed in at Mozyk Henge, and in the hub as an alternate" do
    {:ok, quest} = Store.get_quest(@positive_probability)

    assert (Map.get(quest, :WorldLocation2IdReceiver) || Map.get(quest, :worldLocation2IdReceiver)) ==
             @receiver_location

    assert Map.get(quest, :worldLocation2IdAltReceiver00) == @alternate_location
    assert @preceptor_alpha in Relations.receivers(@positive_probability)
    assert @hub_preceptor_alpha in Relations.receivers(@positive_probability)
    assert VisibilityGates.gate(@preceptor_alpha) in [nil, 0]
  end

  test "Preceptor Alpha stands at the quest's receiver location" do
    at = location(@receiver_location)

    assert [preceptor] =
             Enum.filter(DesignedSpawns.for_world(22), &(&1.creature_id == @preceptor_alpha))

    assert preceptor.quest_id == @positive_probability
    assert dist(List.to_tuple(preceptor.position), at) <= 10.0
  end

  test "Into Augment Facility X426 (5823): the Caretaker shown for its hand-in stands at its receiver location" do
    # The same rule: the Caretaker 0 (26054) is captured 156 m from the receiver location 19460, and
    # the copies at the alternates did not count for it. 26056 is the copy shown once 5823 is achieved.
    at = location(19_460)

    assert Enum.any?(
             DesignedSpawns.for_world(51),
             &(&1.creature_id == 26_056 and &1.quest_id == 5823 and
                 dist(List.to_tuple(&1.position), at) <= 10.0)
           )
  end

  test "Getting a Head (5863): an Analyst Spector stands at each alternate receiver location" do
    # The quest has no receiver location of its own (WorldLocation2IdReceiver 0), only alternates; the
    # client marks the one whose prerequisite holds (45847 before 5868 is done, 19617 or 19372 after).
    # The capture has Analyst Spector 47076 at 45847 only, so a player past 5868 found nobody (reports
    # 139, 305). 19372 is in the Elder Vault, at the floor height of the vault's captured objects.
    {:ok, quest} = Store.get_quest(5863)

    assert (Map.get(quest, :WorldLocation2IdReceiver) || Map.get(quest, :worldLocation2IdReceiver) ||
              0) ==
             0

    spectors = [26_084, 32_926, 47_076]
    {:ok, %{creature_spawns: captured}} = Store.get_creature_spawns(1387)

    spots =
      for(s <- captured, s.creature_id in spectors, do: List.to_tuple(s.position)) ++
        for s <- DesignedSpawns.for_world(1387),
            s.creature_id in spectors,
            do: List.to_tuple(s.position)

    for loc <- [19_617, 19_372, 45_847] do
      at = location(loc)

      assert Enum.any?(spots, &(dist(&1, at) <= 50.0)),
             "no Analyst Spector within 50 m of alternate receiver location #{loc}"
    end
  end

  test "Sanctuary Enshrined (6618): Arwick Redleaf stands at its alternate receiver location 24402" do
    at = location(24_402)

    assert Enum.any?(
             DesignedSpawns.for_world(51),
             &(&1.creature_id == 30_542 and &1.quest_id == 6618 and
                 dist(List.to_tuple(&1.position), at) <= 10.0)
           )
  end

  test "Soulrot Survivor (7907): Adventurer Kiyai stands at the Ulgar Skybridge alternate location 30729" do
    # The quest is handed in to Kiyai (37927, no visibility prerequisite) at the camp (31409, where the
    # capture has her) or, once 7904 is completed and while 7909 is neither achieved nor completed
    # (prerequisite 15671), at 30729 on the Ulgar Skybridge in Kel Ulgar, where its completion text sends
    # the player ("Return to Kiyai on the Ulgar Skybridge", WorldLocation2 29914, 6 m away). Nobody
    # stood there but Shinequester Andro (report 2512).
    {:ok, quest} = Store.get_quest(7907)
    assert Map.get(quest, :worldLocation2IdAltReceiver00) == 30_729
    assert Map.get(quest, :prerequisiteIdAltReceiver00) == 15_671
    assert 37_927 in Relations.receivers(7907)

    at = location(30_729)
    {:ok, %{creature_spawns: captured}} = Store.get_creature_spawns(22)

    spots =
      for(s <- captured, s.creature_id == 37_927, do: List.to_tuple(s.position)) ++
        for s <- DesignedSpawns.for_world(22),
            s.creature_id == 37_927,
            do: List.to_tuple(s.position)

    assert Enum.any?(spots, &(dist(&1, at) <= 50.0)),
           "no Adventurer Kiyai within 50 m of alternate receiver location 30729"
  end

  test "Every Defiler Has Its Day: Drusera stands in the Exile camp and in the Dominion camp" do
    # The twins 9955 (Exile) and 9954 (Dominion) share the receiver Drusera 68209. The capture has her at
    # 9955's receiver location only, so a Dominion player found her in the Exile camp (GitHub #2770).
    {:ok, %{creature_spawns: captured}} = Store.get_creature_spawns(1061)

    spots =
      for s <- captured ++ DesignedSpawns.for_world(1061),
          s.creature_id == 68_209,
          do: List.to_tuple(s.position)

    for {quest_id, location_id} <- [{9955, 48_860}, {9954, 48_861}] do
      {:ok, quest} = Store.get_quest(quest_id)

      assert (Map.get(quest, :WorldLocation2IdReceiver) ||
                Map.get(quest, :worldLocation2IdReceiver)) == location_id

      assert 68_209 in Relations.receivers(quest_id)

      assert Enum.count(spots, &(dist(&1, location(location_id)) <= 10.0)) == 1,
             "no single Drusera at quest #{quest_id}'s receiver location #{location_id}"
    end
  end

  defp location(id) do
    {:ok, wl} = Store.get(:world_locations, id)
    {wl.position0, wl.position1, wl.position2}
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))
end
