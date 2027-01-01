defmodule BezgelorWorld.Quest.DayOneExpeditionTest do
  @moduledoc """
  The day-one bot's plan for the expedition quests of the 2026-10-27 drills (bez-42c, bez-7p7s).

    * Steady Traveler, objective 9872 "Use the transport ship" (EnterZone 1582, TargetGroup 8032 =
      the transport portals 23765 and 51752, InstancePortal 15, type 1): the bot clicks a transport.
      It used to walk to the objective's marker in Auroria (zone 620) and report zone 1582 with a
      ClientZoneChange, which the server ignores ("client reports zone 1582, the server has 620").
    * Fragment Zero, quest 9837 is gated on InSubZone 483 (prerequisite 30124) and 9838 on InSubZone 13
      (30122). The bot checks the prerequisites with the zone it stands in (`Knowledge.area_at/2`); a
      zone gate that reads no zone is unhandled and fails, so the quest was never taken.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.Quest.Info
  alias BezgelorWorld.Spell.Prerequisite

  # The Fragment Zero giver 68637 in world 22 (creature_spawns.json) and the Exile one in world 51.
  @giver_22 {-5660.83, -976.7577, -856.7335}
  @giver_51 {3686.456, -1024.256, -4612.917}

  describe "the Steady Traveler transport (6426, objective 9872)" do
    test "the plan clicks the transport portals of the TargetGroup" do
      {:ok, info} = Info.get(6426)
      [objective] = Enum.filter(info.objectives, &(&1.id == 9872))

      assert {:activate, units} = Knowledge.plan(objective)
      assert Enum.sort(units) == [23765, 51752]
    end

    test "an EnterZone without a TargetGroup clicks the entrance portals of the instance the zone holds" do
      assert Knowledge.plan(%{id: 1, type: 17, data: 1582, target_group: 0, locations: []}) ==
               {:activate, [23765, 36642, 51752, 51805]}
    end

    test "an EnterZone for a zone that holds no instanced map keeps the walk-in plan" do
      assert Knowledge.plan(%{id: 1, type: 17, data: 620, target_group: 0, locations: []}) ==
               {:zone, 620}
    end

    test "the bot sends no 0x24 after a click on a transport (the client does not), but does after other uses" do
      refute Knowledge.interact_after_use?(23765)
      refute Knowledge.interact_after_use?(51752)
      # A creature that is not a portal keeps the F press.
      assert Knowledge.interact_after_use?(52800)
    end
  end

  describe "Evil from the Ether's transport (10112, objective 19328)" do
    test "EnterZone 4816 without a TargetGroup clicks the Whitevale transport portal 70993" do
      {:ok, info} = Info.get(10112)
      [objective] = Enum.filter(info.objectives, &(&1.id == 19328))

      assert objective.target_group in [0, nil]
      assert Knowledge.plan(objective) == {:activate, [70_993]}
    end
  end

  describe "Evil from the Ether for the Dominion (10113, objective 19330) and the expedition's own quest (10114)" do
    test "the Dominion EnterZone 4816 clicks the same transport portal 70993 (one stands at its marker 50668 too)" do
      {:ok, info} = Info.get(10113)
      [objective] = Enum.filter(info.objectives, &(&1.id == 19330))

      assert objective.target_group in [0, nil]
      assert Knowledge.plan(objective) == {:activate, [70_993]}
    end

    test "10114's objective 19332 names Axiom (32326), the boss of Rage Logic in world 1627: no unit of it stands in world 3404" do
      {:ok, info} = Info.get(10114)
      [objective] = Enum.filter(info.objectives, &(&1.id == 19332))

      assert {:activate, [32_326]} = Knowledge.plan(objective)
      assert Knowledge.spawns_of(3404, [32_326]) == []
      assert Knowledge.spawns_of(1627, [32_326]) != []
    end

    test "a use that changes the world is settled before the objective is read again" do
      refute BezgelorWorld.DayOne.Bot.world_change_pending?()
      Process.put(:day_one_change_world, true)
      assert BezgelorWorld.DayOne.Bot.world_change_pending?()
      Process.delete(:day_one_change_world)
    end
  end

  describe "the zone a player is in (InSubZone, prerequisite type 26)" do
    test "the Fragment Zero giver in world 22 stands in zone 484, inside 483: 30124 holds there" do
      zone = Knowledge.area_at(22, @giver_22)

      assert zone == 484
      assert Prerequisite.met?(30124, %{world_zone_id: zone})
      refute Prerequisite.met?(30124, %{})
    end

    test "9838 needs zone 13: its giver stands in world 51 (zone 23, inside 13), not in world 22" do
      assert Prerequisite.met?(30122, %{world_zone_id: Knowledge.area_at(51, @giver_51)})
      refute Prerequisite.met?(30122, %{world_zone_id: Knowledge.area_at(22, @giver_22)})
    end
  end
end
