defmodule BezgelorWorld.Quest.ContractualOpportunitiesTest do
  @moduledoc """
  Issue 2617: a level 50 Dominion character in Illium could not take "Contractual Opportunities" from the Contract
  Agent (69999): the server said the quest was already held, and the player did not see it.

  The agent gives and receives two quests of that name, 9933 (Dominion) and 9934 (Exile). Neither has an objective, so
  an accept makes the quest Accepted and Achieved at once, and the same agent takes it in. Here the quest goes through
  a zone and the database store, as in the world: taken, asked for twice, kept over a relog, handed in, given back.
  What the client is told (ServerQuestStateChange, and ServerQuestInit at login) is compared with what the server holds.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{ClientOracle, PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerQuestList
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Quest.{DbStore, QuestLog, Relations}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @agent 69_999
  # The agent's captured spot in Illium (creature_spawns.json, world 22).
  @agent_pos {-3318.763, -887.142, -560.385}

  @accepted 1
  @achieved 2
  @completed 3
  @mentioned 5

  # The lookups the first accept reads, as a server has them from its start (`states/1` ends at a silence of 1.5 s).
  setup_all do
    BezgelorWorld.Warmup.run()
    :ok
  end

  setup do
    previous = Application.fetch_env!(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, DbStore)
    on_exit(fn -> Application.put_env(:bezgelor_world, :quest_store, previous) end)

    world_id = 940_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    {:ok, agent} = CreatureManager.spawn_creature(1, @agent_pos, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, agent, fn c ->
        c
        |> Map.put(:entity, %{c.entity | creature_id: @agent, health: 1000})
        |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 0})
      end)

    assert @agent in Relations.receivers(9933) and @agent in Relations.receivers(9934)
    {:ok, zone: {world_id, 1}}
  end

  # {the side's quest, the other side's, faction, race}
  for {side, quest, other, faction, race} <- [
        {"Dominion", 9933, 9934, 166, 5},
        {"Exile", 9934, 9933, 167, 1}
      ] do
    @quest quest
    @other other
    @faction faction
    @race race

    test "#{side} (#{quest}): taken once, held over a relog, handed in to the same agent", %{
      zone: zone
    } do
      character = character(@faction, @race)
      guid = enter(zone, character)

      # The other side's quest of the same name is not for this character.
      Instance.quest_accept(zone, guid, @other)
      assert states(@other) == []

      Instance.quest_accept(zone, guid, @quest)
      assert states(@quest) == [@accepted, @achieved]

      # Asked for again (a second click): refused, and the client is told again where the quest stands.
      Instance.quest_accept(zone, guid, @quest)
      assert states(@quest) == [@achieved]

      :ok = leave(zone, guid)
      list = login_list(character)
      assert [%{quest_id: @quest, state: @achieved, objectives: []}] = list.active
      assert list.inactive == [] and list.completed == []

      guid = enter(zone, character)
      Instance.quest_accept(zone, guid, @quest)
      assert states(@quest) == [@achieved]

      Instance.quest_complete(zone, guid, @quest, 0, false)
      assert states(@quest) == [@completed]

      :ok = leave(zone, guid)
      list = login_list(character)
      assert list.active == [] and list.inactive == []
      assert [%{quest_id: @quest}] = list.completed
    end

    test "#{side} (#{quest}): given back, it can be taken again after a relog", %{zone: zone} do
      character = character(@faction, @race)
      guid = enter(zone, character)
      Instance.quest_accept(zone, guid, @quest)
      assert states(@quest) == [@accepted, @achieved]

      # A call delivers the quest (CommunicatorMessages 7605, 7606), so it goes back to Mentioned.
      Instance.quest_abandon(zone, guid, @quest)
      assert states(@quest) == [@mentioned]

      :ok = leave(zone, guid)
      list = login_list(character)
      assert list.active == [] and list.completed == []
      assert [%{quest_id: @quest, state: @mentioned}] = list.inactive

      guid = enter(zone, character)
      Instance.quest_accept(zone, guid, @quest)
      assert states(@quest) == [@accepted, @achieved]
    end
  end

  defp character(faction, race) do
    {_account, character} = account_with_character(%{faction_id: faction, race: race})

    %{
      id: character.id,
      account_id: character.account_id,
      name: character.name,
      class: character.class,
      race: race,
      level: 50,
      total_xp: 0,
      faction_id: faction
    }
  end

  defp enter(zone, character) do
    player = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: 50,
      position: @agent_pos,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    :ok = Instance.enter(zone, player, character, connection())
    player.guid
  end

  defp leave(zone, guid) do
    _ = Instance.leave(zone, guid)
    :ok
  end

  # A "connection" that hands the test each packet the zone sends.
  defp connection do
    test = self()
    spawn_link(fn -> forward(test) end)
  end

  defp forward(test) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
      _ -> :ok
    end

    forward(test)
  end

  # The states the client is told for `quest`, in order, until the zone has been silent about quests for a while.
  defp states(quest) do
    receive do
      {:sent, :server_quest_state_change, data} ->
        if ClientOracle.available?(),
          do: assert(:ok = ClientOracle.accepts?(:server_quest_state_change, data))

        {:ok, id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
        {:ok, state, _} = PacketReader.read_uint32(r)
        if id == quest, do: [state | states(quest)], else: states(quest)
    after
      1_500 -> []
    end
  end

  # ServerQuestInit, as the next login builds it from the store.
  defp login_list(character) do
    list = character |> PlayerQuests.load() |> QuestLog.init_packet()

    if ClientOracle.available?() do
      {:ok, writer} = ServerQuestList.write(list, PacketWriter.new())
      assert :ok = ClientOracle.accepts?(ServerQuestList.opcode(), PacketWriter.to_binary(writer))
    end

    list
  end
end
