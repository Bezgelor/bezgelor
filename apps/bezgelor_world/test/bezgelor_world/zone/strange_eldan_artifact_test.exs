defmodule BezgelorWorld.Zone.StrangeEldanArtifactTest do
  @moduledoc """
  "Boon of Hydris" (6785, Ellevar), player report 2866 (issue #2391): "Interacting with the strange
  Eldan artifact does nothing, so it cannot be activated."

  The Strange Eldan Artifact (Creature2 31341) is captured in Ellevar (world 22) at the bed of Lake
  Larallen, at -2749.363, -896.278, -3276.06 (area 77). Its Creature2 row names it a quest giver
  (`questIdGiven00` 6785) with no activate spell of its own, so a right-click on it is the quest
  dialog: the client's "QuestNew" activation, ClientEntityInteract TalkTo (0x25), which the server
  answers with ServerDialogStart; the client builds the offer from the row and the quest log it was
  sent, and the player accepts with ClientQuestAccept.

  6785 is a Dominion quest (Quest2 `questPlayerFactionEnum` 1, `preq_level` 5), a task (type 11); its
  exclusion (`questIdExclusionPreq0`) is "The Sunken Temple" (6794), the group quest of the same
  temple. A player with 6794 in the log cannot take 6785 (`QuestLog.shut_out_by/3`), so the client
  offers no 6785 then: `Quest.ClientActivation` is the server's model of what a real client offers.

  The unit also carries a gate of its own, `prerequisiteIdAnimState` 11808: item 17404 ("Strange
  Eldan Relic", the item that starts 6785) not held, and 6785 not in the log (QuestState, Equal, 0).
  A player who has taken or finished 6785, or who holds the relic, is offered nothing at all on the
  artifact: the relic is the way into 6785 for them. The second state below is the end of that gate;
  the third is 6785's exclusion.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.{ClientEntityInteract, ServerDialogStart}
  alias BezgelorWorld.Handler.NpcHandler
  alias BezgelorWorld.Quest.{ClientActivation, MemoryStore}

  @world 22
  @artifact 31_341
  # The captured spawn of 31341 in Ellevar (creature_spawns.json, spawn 2001, area 77).
  @at {-2749.363, -896.278, -3276.06}
  @quest 6785
  @group_quest 6794
  @relic 17_404

  # One zone for the module: Ellevar's spawns and its terrain take longer to load than the zone
  # instance's first call waits, so they are built once here first.
  setup_all do
    {:ok, _defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(@world)
    instance_id = 860_000 + System.unique_integer([:positive])
    {:ok, zone: start_zone(world_id: @world, instance_id: instance_id)}
  end

  setup do
    id = 86_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  # A level 18 Dominion Medic, as the report's player, three metres from the artifact.
  defp player_at(zone, id) do
    {x, y, z} = @at

    enter(zone, connection(),
      id: id,
      position: {x + 3.0, y, z},
      character: [level: 18, faction_id: 166, race: 2, class: 4]
    )
  end

  defp artifact(zone) do
    [unit] = creatures_of(zone, @artifact, @at, 2.0)
    unit
  end

  # The quest log the client is sent, as `ClientActivation` reads it: %{quest id => {state, progress}}.
  defp client_quests(id) do
    for {quest_id, quest} <- MemoryStore.dump(id).quests, into: %{} do
      {quest_id, {quest.state, quest.objectives}}
    end
  end

  # A right-click on a quest giver: ClientEntityInteract TalkTo, answered with ServerDialogStart.
  defp talk(zone, guid, unit, id) do
    {world_id, instance_id} = zone

    session = %{
      world_id: world_id,
      instance_id: instance_id,
      entity_guid: guid,
      character: %{id: id}
    }

    NpcHandler.handle_interact(
      self(),
      %ClientEntityInteract{unit_id: unit.entity.guid, type: ClientEntityInteract.talk_to()},
      session
    )

    assert_receive {:send_packet, %ServerDialogStart{dialog_unit_id: dialog}}, 3_000
    dialog
  end

  defp accept(zone, guid, quest_id) do
    Instance.quest_accept(zone, guid, quest_id)
    Enum.map(collect_packets_for(2_000), &elem(&1, 0))
  end

  test "an 18 Dominion Medic who has neither quests is offered Boon of Hydris at the artifact",
       %{id: id, zone: zone} do
    guid = player_at(zone, id)
    unit = artifact(zone)

    refute unit.entity.guid in Instance.hidden_units(zone, guid)
    assert ClientActivation.dialog(@artifact, client_quests(id)) == [{:new, @quest}]

    # The right-click is the quest dialog, and the quest is accepted from it.
    assert talk(zone, guid, unit, id) == unit.entity.guid
    assert :server_quest_state_change in accept(zone, guid, @quest)
    assert get_in(MemoryStore.dump(id), [:quests, @quest, :state]) == 1

    assert script_errors(zone) == []
  end

  test "with Boon of Hydris completed, the artifact offers nothing", %{id: id, zone: zone} do
    MemoryStore.save_quest(id, %{id: @quest, state: 3, flags: 0, objectives: [1], reset: nil})
    guid = player_at(zone, id)
    unit = artifact(zone)

    refute unit.entity.guid in Instance.hidden_units(zone, guid)
    assert ClientActivation.dialog(@artifact, client_quests(id)) == []

    # A client whose click came anyway is refused: a finished quest is not taken again.
    refute :server_quest_state_change in accept(zone, guid, @quest)
    assert get_in(MemoryStore.dump(id), [:quests, @quest, :state]) == 3

    assert script_errors(zone) == []
  end

  test "with The Sunken Temple taken, Boon of Hydris is excluded and not offered",
       %{id: id, zone: zone} do
    MemoryStore.save_quest(id, %{
      id: @group_quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    guid = player_at(zone, id)
    unit = artifact(zone)

    # The artifact is in view, and still offers nothing: 6785 excludes 6794 (Quest2
    # questIdExclusionPreq0), so the client's dialog leaves 6785 out, and the unit has no other quest,
    # activate spell or prompt to click.
    refute unit.entity.guid in Instance.hidden_units(zone, guid)

    refute Enum.any?(
             ClientActivation.dialog(@artifact, client_quests(id)),
             &match?({_, @quest}, &1)
           )

    # A client whose click came anyway is refused, and 6794 stays the player's quest.
    refute :server_quest_state_change in accept(zone, guid, @quest)
    assert Map.keys(MemoryStore.dump(id).quests) == [@group_quest]

    assert script_errors(zone) == []
  end

  test "the relic the quest is started from is the one that keeps the artifact quiet" do
    # Item2QuestActivation 17404 starts 6785, and prerequisite 11808 (the unit's gate) asks for the
    # relic not held and 6785 not in the log: both are the same item.
    assert BezgelorData.Store.item_quest_activation(@relic) == @quest

    assert {:ok, row} = BezgelorData.Store.get_prerequisite(11_808)
    assert {14, 2, 17_404} in conditions(row)
    assert {6, 1, @quest, 0} in conditions(row)
  end

  defp conditions(row) do
    for i <- 0..2, reduce: [] do
      acc ->
        case {Map.get(row, :"prerequisiteTypeId#{i}", 0),
              Map.get(row, :"prerequisiteComparisonId#{i}", 0)} do
          {0, _} -> acc
          {14, _} -> [{14, 2, Map.get(row, :"value#{i}")} | acc]
          {6, _} -> [{6, 1, Map.get(row, :"objectId#{i}"), Map.get(row, :"value#{i}")} | acc]
          _ -> acc
        end
    end
  end
end
