defmodule BezgelorWorld.TutorialTest do
  @moduledoc "The New Player Experience's pure rules (`BezgelorWorld.Tutorial`) on the real spec."
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.ClientActivation
  alias BezgelorWorld.Tutorial

  @exile %{guid: 7, name: "Ex", faction: 167, position: {0.0, 0.0, 0.0}}
  @dominion %{guid: 8, name: "Dom", faction: 166, position: {0.0, 0.0, 0.0}}

  setup_all do
    {:ok, spec: Tutorial.spec(3460)}
  end

  defp quests(map), do: fn id -> Map.get(map, id) end

  test "the spec loads from the instance data and validates", %{spec: spec} do
    assert spec.variant == "npe"
    assert spec.factions["exile"].quests.navigate_1 == 10_513
    assert spec.factions["dominion"].quests.voyage == 10_530
    assert BezgelorData.Instances.validate(BezgelorData.Instances.for_world(3460)) == []
    assert Tutorial.spec(426) == nil
  end

  test "first arrival: spawns, the other faction's guide removed, the cinematic, the first quest", %{spec: spec} do
    actions = Tutorial.arrival(spec, @dominion, quests(%{}), false)
    assert {:despawn, {:creature_id, 73_491}} in actions
    assert Enum.any?(actions, &match?({:spawn, 74_861, _, _}, &1))
    assert {:quest_push, 8, 10_521} in actions
    assert {:cinematic, 8, BezgelorWorld.Cinematic.NoviceTutorialOnEnter} in actions

    # An Exile keeps Dorian; the instance's spawns come once.
    exile = Tutorial.arrival(spec, @exile, quests(%{}), true)
    refute Enum.any?(exile, &match?({:spawn, _, _, _}, &1))
    refute Enum.any?(exile, &match?({:despawn, _}, &1))
  end

  test "resume: an Achieved receiver-less quest is completed, a missing pushed quest is pushed", %{spec: spec} do
    q = quests(%{10_513 => {3, [1, 1, 1, 1, 1]}, 10_527 => {2, [1, 1, 1, 1, 1]}})
    actions = Tutorial.arrival(spec, @exile, q, true)
    assert {:quest_finish, 7, 10_527} in actions
    refute Enum.any?(actions, &match?({:cinematic, _, _}, &1))

    q = quests(%{10_513 => {3, []}, 10_527 => {3, []}})
    assert {:quest_push, 7, 10_529} in Tutorial.resume(spec, @exile, q)
  end

  test "the second Navigating Nexus done: teleport into the combat lane (+ the cinematic for Exiles)", %{spec: spec} do
    q = quests(%{10_527 => {3, []}})
    exile = Tutorial.quest_changed(spec, @exile, 10_527, 3, q)
    # The Exile lane's valley floor, facing Dorian: his lane's creatures and Dorian in view, clear of the beasts.
    assert [{:teleport, 7, %{world_id: 3460, position: {-173.1, -879.5, 263.1}}} | _] = exile
    # Not played in the old sub-zone (the client is loading): scheduled for the arrival.
    assert {:cinematic_on_arrival, 7, BezgelorWorld.Cinematic.NoviceTutorialCombatProjector} in exile
    refute Enum.any?(exile, &match?({:cinematic, _, _}, &1))

    dominion = Tutorial.quest_changed(spec, @dominion, 10_532, 3, quests(%{10_532 => {3, []}}))
    refute Enum.any?(dominion, &match?({:cinematic, _, _}, &1) or match?({:cinematic_on_arrival, _, _}, &1))
    assert {:quest_push, 8, 10_533} in dominion
  end

  test "a projector is refused before its step and far away", %{spec: spec} do
    projector = %{creature_id: 73_741, position: {0.0, 0.0, 5.0}}
    assert [{:log, :info, _}] = Tutorial.activated(spec, @exile, projector, :activate, quests(%{}))
    assert [] = Tutorial.activated(spec, @exile, %{projector | position: {100.0, 0.0, 0.0}}, :activate, quests(%{10_525 => {1, [0, 0, 0, 0, 0, 0]}}))

    assert [{:teleport, 7, %{position: {1399.85, _, _}}} | rest] =
             Tutorial.activated(spec, @exile, projector, :activate, quests(%{10_525 => {1, [0, 0, 0, 0, 0, 0]}}))

    assert {:quest_objective, 7, 17, 4965, 1} in rest
  end

  test "a departure needs the briefing first", %{spec: spec} do
    terminal = %{creature_id: 73_606, position: {0.0, 0.0, 1.0}}
    assert [{:log, :info, _}] = Tutorial.activated(spec, @exile, terminal, :activate, quests(%{10_528 => {1, [0, 0, 0, 0, 0]}}))
    actions = Tutorial.activated(spec, @exile, terminal, :activate, quests(%{10_528 => {1, [1, 1, 0, 0, 0]}}))
    assert {:advance_objective, 7, 21_328, 1} in actions
    assert Enum.any?(actions, &match?({:teleport, 7, %{world_id: 426}}, &1))
  end

  test "the guide's talk completes 'accept the quest from Dorian Walker'", %{spec: spec} do
    dorian = %{creature_id: 73_491, position: {1.0, 0.0, 0.0}}
    assert [{:quest_objective, 7, 12, 73_491, 1}] = Tutorial.activated(spec, @exile, dorian, :interact, quests(%{10_529 => {1, [0]}}))
  end

  test "the client can't talk to the guide at 'accept the quest': coming within dialog range does it", %{spec: spec} do
    # Report 32: in the combat simulation with 10533 accepted, a right-click on Artemis
    # sends nothing. Everything she gives or receives waits on later quests, and the
    # SucceedCSI objective on her gives the client nothing to use.
    log = %{10_521 => {3, []}, 10_532 => {3, []}, 10_533 => {1, [0]}}
    assert ClientActivation.dialog(74_861, log) == []
    assert ClientActivation.dialog(73_491, %{10_513 => {3, []}, 10_527 => {3, []}, 10_529 => {1, [0]}}) == []

    artemis = %{creature_id: 74_861, position: {0.0, 0.0, 5.0}}
    assert {:quest_objective, 8, 12, 74_861, 1} in Tutorial.guide(spec, @dominion, [artemis], quests(log))
    assert Tutorial.guide(spec, @dominion, [%{artemis | position: {0.0, 0.0, 7.0}}], quests(log)) == []
    assert Tutorial.guide(spec, @dominion, [artemis], quests(%{log | 10_533 => {3, [1]}})) == []
    # The other side's guide doesn't count.
    assert Tutorial.guide(spec, @exile, [artemis], quests(%{10_529 => {1, [0]}})) == []

    # Once The Face of the Enemy is done she offers A Claim to Stake: a dialog the client opens.
    assert ClientActivation.dialog(74_861, Map.merge(log, %{10_533 => {3, [1]}, 10_524 => {3, []}})) == [{:new, 10_526}]
  end

  # GitHub #5057: an Exile ran past Dorian and fought through the whole lane before the quest that counts it began.
  test "who runs past the guide into the first area of The Face of the Enemy has met the guide too", %{spec: spec} do
    for {player, meet, combat, guide} <- [{@exile, 10_529, 10_518, 73_491}, {@dominion, 10_533, 10_524, 74_861}] do
      {:ok, info} = BezgelorWorld.Quest.Info.get(combat)
      {:ok, area} = BezgelorData.Store.get_world_location(hd(hd(info.objectives).locations))
      middle = {area.position0, area.position1, area.position2}
      pending = quests(%{meet => {1, [0]}})

      assert {:quest_objective, player.guid, 12, guide, 1} in Tutorial.guide(spec, %{player | position: middle}, [], pending)
      assert Tutorial.guide(spec, %{player | position: middle}, [], quests(%{meet => {3, [1]}})) == []

      # Not yet where the lane begins: there the guide is a few steps ahead.
      side = spec.factions[Tutorial.faction_key(player.faction)]
      landing = spec.locations[side.combat_location].position
      assert Tutorial.guide(spec, %{player | position: landing}, [], pending) == []
    end
  end

  test "The Face of the Enemy has nothing a client could offer it with: it is pushed, in both lanes" do
    # Owner report (vm1, f34a9012e1): the quest was accepted without a word from Dorian. The client
    # builds a quest offer itself (no server packet carries one: `ServerDialogStart`), from a giver's
    # Creature2 questIdGiven or a call's questIdDelivered, and shows the quest's own offer texts. The
    # combat quest and its "accept the quest from" step have none of these, unlike the quests the guides
    # do give (Servicing Circuitry 10519, A Claim to Stake 10525/10526).
    alias BezgelorWorld.Quest.{Info, Relations}

    delivered = MapSet.new(BezgelorData.Store.list(:communicator_messages), &Map.get(&1, :questIdDelivered, 0))

    for quest <- [10_529, 10_518, 10_533, 10_524] do
      assert Relations.givers(quest) == [], "#{quest} has a giver"
      refute MapSet.member?(delivered, quest), "#{quest} is delivered by a call"
      assert Info.field(elem(Info.get(quest), 1), :localizedTextIdText) == 0, "#{quest} has offer text"
    end

    for quest <- [10_519, 10_525, 10_526] do
      assert Relations.givers(quest) != []
      assert Info.field(elem(Info.get(quest), 1), :localizedTextIdText) != 0
    end

    refute 10_518 in Relations.given_by(73_491)
    refute 10_524 in Relations.given_by(74_861)
  end

  test "each manifestation passed through gives its Primal Power buff, obj0/1/2 in order", %{spec: spec} do
    # The zone credits the pass (Zone.PassThrough); the objective's new progress picks the buff.
    for {progress, buff} <- [{1, 85_708}, {2, 86_888}, {3, 86_889}] do
      q = quests(%{10_523 => {1, [progress, 1, 0, 0, 0]}})
      assert {:apply_aura, 8, buff} in Tutorial.objective_changed(spec, @dominion, 10_523, 0, q, false)

      q = quests(%{10_520 => {1, [progress, 1, 0, 0, 0]}})
      assert {:apply_aura, 7, buff} in Tutorial.objective_changed(spec, @exile, 10_520, 0, q, false)
    end

    # The quest's other objectives give none.
    q = quests(%{10_523 => {1, [3, 1, 1, 0, 0]}})
    refute Enum.any?(Tutorial.objective_changed(spec, @dominion, 10_523, 2, q, true), &match?({:apply_aura, _, _}, &1))
  end

  test "prompts: movement on the first quest, Dorian's call for an Exile, Artemis's for the Dominion", %{spec: spec} do
    exile = Tutorial.prompts(spec, @exile, {:accepted, :navigate_1})
    assert {:tutorial, 7, 122} in exile
    assert Enum.any?(exile, &match?({:packet, 7, %{communicator_messages_id: 7976}}, &1))
    assert Enum.any?(Tutorial.prompts(spec, @dominion, {:accepted, :navigate_1}), &match?({:packet, 8, %{communicator_messages_id: 7995}}, &1))
    assert Tutorial.prompts(spec, @exile, {:accepted, :circuits}) == []
  end
end
