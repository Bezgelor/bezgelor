defmodule BezgelorWorld.Zone.LevianBayStoryChainTest do
  @moduledoc """
  Reports 479, 969, 986 and 1049 (Levian Bay, level 4-6 Dominion, The Elder Vault and Surfskitter
  Cave): after a hand-in in the Elder Vault no one offered a next quest, so the Dominion story
  stalled. The Elder Vault chain, from the client tables (Quest2 `preq_quest0-2`, Creature2
  `questIdGiven`/`questIdReceive`, CommunicatorMessages):

      5868 Enter the Station       Artemis Zin 26025 (Seaspine Point) -> Artemis Zin 26072 (Elder Vault)
      6789 Introduction to the ... 26072 -> The Caretaker 26071
      5859 Seizing Control         26071 -> 26071           (needs 5857 and 6789)
      5860 Automated Repairs       26071 -> 26071           (flag 0x400: offered once call 2596 Mentions it,
                                                             a server call of Security Hub Sigma, 1310)
      5959 The Key to Power        26071 -> 26071           (needs 5859 and 5860)
      5861 Unlocking Knowledge     26071 -> 26072
      8826 The Elder Cube          26072 -> 50949 (the copy of Artemis Zin shown from 8826 achieved on)
      5864 Unwelcome Guests        Kevo 26081 (Greyshore) -> 26081   (needs 5861)
      5865 Lost in the Fog         50949 -> 50949           (needs 8826)
      5866 A Daring Escape         50949 -> Artemis Zin 30240 in Ellevar (needs 5864 and 5865)

  The stall was 5860: its call rang only on entering Security Hub Sigma, so a player who missed it
  there had 5859 done and nothing offered (5959 needs 5860). Release 1.2.1 rings the zone's server
  calls on a quest change too (`PlayerQuests.zone_calls/2`) and hides the earlier Artemis Zin once
  the later copy shows (`Zone.VisibilityGates`). This test walks the chain in a Levian Bay instance:
  after each hand-in the next quest's giver stands in the world, is shown to the player, and takes
  the accept, and each receiver takes the hand-in.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @dominion 166
  @cassian 1
  @security_hub_sigma 1310
  @elder_vault 2599
  @caretaker_call 2596
  # ClientCinematicState: Ended.
  @cinematic_ended 3

  # Done before Enter the Station: Lighting the Way, Find Artemis Zin, Eldan Insecurity, Rerouting Power.
  @before [6780, 5856, 5857, 5867]

  # {quest, giver, receiver}; nil: the receiver is in another world.
  @chain [
    {5868, 26_025, 26_072},
    {6789, 26_072, 26_071},
    {5859, 26_071, 26_071},
    {5860, 26_071, 26_071},
    {5959, 26_071, 26_071},
    {5861, 26_071, 26_072},
    {8826, 26_072, 50_949},
    {5864, 26_081, 26_081},
    {5865, 50_949, 50_949},
    {5866, 50_949, nil}
  ]

  setup do
    id = 73_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for quest <- @before,
        do:
          MemoryStore.save_quest(id, %{id: quest, state: 3, flags: 0, objectives: [], reset: nil})

    # (the scripts a live zone runs: the Elder Cube's scene is one's)
    zone =
      start_zone(
        world_id: 1387,
        instance_id: 832_000 + System.unique_integer([:positive]),
        scripts: nil
      )

    {:ok, id: id, zone: zone}
  end

  test "after each hand-in the next quest of the Elder Vault chain is offered", %{
    id: id,
    zone: zone
  } do
    {_quest, first_giver, _} = hd(@chain)
    start = near(unit_of(zone, first_giver))

    guid =
      enter(zone, connection(),
        id: id,
        position: start,
        character: [level: 6, faction_id: @dominion, race: @cassian],
        health: 10_000
      )

    collect_packets(200)

    for {quest, giver, receiver} <- @chain do
      take(zone, guid, id, quest, giver)
      if quest == 5859, do: hear_automated_repairs(zone, guid)

      if receiver do
        {:ok, _} = Instance.quest_command(zone, guid, {:complete, quest})
        if quest == 8826, do: watch_elder_cube(zone, guid)
        hand_in(zone, guid, id, quest, receiver)
      end
    end
  end

  test "a player who finished Seizing Control without the call hears it in Security Hub Sigma", %{
    id: id,
    zone: zone
  } do
    for quest <- [5868, 6789, 5859],
        do:
          MemoryStore.save_quest(id, %{id: quest, state: 3, flags: 0, objectives: [], reset: nil})

    guid =
      enter(zone, connection(),
        id: id,
        position: near(unit_of(zone, 26_071)),
        character: [level: 6, faction_id: @dominion, race: @cassian],
        health: 10_000
      )

    Instance.zone_entered(zone, guid, @elder_vault)
    refute @caretaker_call in calls(collect_packets(500))

    Instance.zone_entered(zone, guid, @security_hub_sigma)
    assert @caretaker_call in calls(collect_packets(1_000))
  end

  # The player walks up to the quest's giver: the giver stands in the world, is shown to the player,
  # and the accept is taken (accepted, or achieved at once when its step is where the player stands).
  defp take(zone, guid, id, quest, giver) do
    unit = shown_unit(zone, guid, giver, quest, "giver")
    Instance.quest_accept(zone, guid, quest)

    assert eventually(fn -> state(id, quest) in [1, 2] end, 3_000),
           "quest #{quest} was not accepted from #{giver} (guid #{unit.entity.guid}): " <>
             "state #{inspect(state(id, quest))}"
  end

  defp hand_in(zone, guid, id, quest, receiver) do
    shown_unit(zone, guid, receiver, quest, "receiver")
    assert state(id, quest) == 2, "quest #{quest} is not achieved: #{inspect(state(id, quest))}"
    Instance.quest_complete(zone, guid, quest, 0, false)

    assert eventually(fn -> state(id, quest) == 3 end, 3_000),
           "quest #{quest} was not handed in to #{receiver}: state #{inspect(state(id, quest))}"
  end

  # "Seizing Control" sends the player into Security Hub Sigma: call 2596 rings there and Mentions
  # "Automated Repairs" (the client answers the call), then the player is back in the Elder Vault.
  defp hear_automated_repairs(zone, guid) do
    collect_packets(100)
    Instance.zone_entered(zone, guid, @security_hub_sigma)
    assert @caretaker_call in calls(collect_packets(1_000)), "call 2596 did not ring"
    Instance.communicator_action(zone, guid, 5860, true)
    Instance.zone_entered(zone, guid, @elder_vault)
    collect_packets(200)
  end

  # The client plays the cube's scene and reports its end; the later Artemis Zin comes into view then.
  defp watch_elder_cube(zone, guid) do
    await_packet(:server_cinematic_notify, 5_000)
    Instance.cinematic_state(zone, guid, @cinematic_ended)
  end

  # Move next to a unit of `creature` that the player sees (several copies may stand in the zone).
  defp shown_unit(zone, guid, creature, quest, role) do
    units = units_of(zone, creature)
    assert units != [], "no #{role} #{creature} of quest #{quest} in Levian Bay"

    shown =
      Enum.find(units, fn unit ->
        Instance.player_moved(zone, guid, near(unit), nil)
        not MapSet.member?(Instance.hidden_units(zone, guid), unit.entity.guid)
      end)

    assert shown, "#{role} #{creature} of quest #{quest} is hidden from the player"
    shown
  end

  defp units_of(zone, creature), do: creatures_of(zone, creature, {0.0, 0.0, 0.0}, 100_000.0)

  defp unit_of(zone, creature) do
    assert [unit | _] = units_of(zone, creature)
    unit
  end

  defp near(%{entity: %{position: {x, y, z}}}), do: {x + 2.0, y, z}

  defp state(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :state])

  defp calls(packets) do
    for {:server_communicator_message, payload} <- packets do
      {:ok, id, _reader} = PacketReader.read_bits(PacketReader.new(payload), 15)
      id
    end
  end
end
