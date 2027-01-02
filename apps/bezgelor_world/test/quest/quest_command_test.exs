defmodule BezgelorWorld.Quest.QuestCommandTest do
  @moduledoc """
  The tester command `/c quest` in a zone instance, on real data: "Skeech Incursion" (5960, a Dominion
  task) for a level 6 Dominion character. `prep` completes the quests before it, `add` gives it whatever
  they say, `complete` and `finish` hand it in with its rewards, `reset` takes it away again. Each sends
  the client the packets of the normal path (every one passes the client's parser when the oracle is
  available) and is written to the quest store, which is read back after the zone has the log.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorProtocol.Packets.World.ServerQuestList
  alias BezgelorWorld.CreatureManager

  alias BezgelorWorld.Quest.{
    ClientActivation,
    Communicator,
    Experience,
    Info,
    MemoryStore,
    QuestLog,
    Relations
  }

  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @character_id 4343
  @quest 5960
  @caretaker 26071
  # The chain of 5960 (Quest.Chain): preq_quest fields and Prerequisite rows, earlier quests first.
  # 5856 accepts 5855 or 6780; 5855 is for Mechari only, so this Human gets 6780.
  @chain [6780, 5856, 5857, 5868, 6789, 5859, 5860, 5959]
  # The quests the calls of the chain's skipped steps deliver: 5867 (call 2678, while 5857 is in
  # progress) and 5960 (call 2624, while objective 0 of 5959 is done). Both have Quest2 flag 0x400.
  @heard [5867, 5960]
  # Levian Bay, near the Caretaker (creature_spawns.json).
  @position {1000.0, -500.0, -1000.0}

  setup do
    world_id = 950_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(@character_id)
    end)

    zone = {world_id, 1}
    guid = enter(zone, fake_connection())
    {:ok, zone: zone, guid: guid, world_id: world_id}
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  # A level 6 Dominion Human.
  defp enter(zone, conn) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Tester",
      level: 6,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: @character_id,
      class: 1,
      race: 1,
      level: 6,
      total_xp: Experience.min_xp_for_level(6),
      faction_id: 166
    }

    :ok = Instance.enter(zone, player, character, conn)
    EntityId.player(@character_id)
  end

  defp cmd(zone, guid, request) do
    assert {:ok, reply} = Instance.quest_command(zone, guid, request)
    reply
  end

  # Every packet the zone has sent so far, oldest first, each checked by the client oracle when present.
  defp flush(acc \\ []) do
    receive do
      {:sent, opcode, data} ->
        if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data))
        flush([{opcode, data} | acc])
    after
      300 -> Enum.reverse(acc)
    end
  end

  # [{quest id, state}] of the quest state changes.
  defp state_changes(packets) do
    for {:server_quest_state_change, data} <- packets do
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, state, _} = PacketReader.read_uint32(r)
      {quest_id, state}
    end
  end

  defp objective_updates(packets) do
    for {:server_quest_objective_update, data} <- packets do
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, index, r} = PacketReader.read_uint32(r)
      {:ok, completed, _} = PacketReader.read_uint32(r)
      {quest_id, index, completed}
    end
  end

  defp stored(quest_id), do: get_in(MemoryStore.dump(@character_id), [:quests, quest_id])

  # The log a relog would load.
  defp reloaded, do: PlayerQuests.load(%{id: @character_id})

  test "the Caretaker gives 5960, and its chain is what prep completes" do
    assert Relations.givers(@quest) == [@caretaker]
    assert {:ok, @chain, false} = BezgelorWorld.Quest.Chain.required(@quest)
  end

  test "prep completes the chain, then the normal accept offers 5960", %{
    zone: zone,
    guid: guid,
    world_id: w
  } do
    {:ok, pos_guid} = CreatureManager.spawn_creature(1, @position, w)

    :ok =
      Instance.update_creature(zone, pos_guid, fn c ->
        Map.put(c, :entity, %{c.entity | creature_id: @caretaker, health: 1000})
      end)

    flush()

    # Without the chain done, the giver does not offer it: the accept is refused, and the player is told why in one chat line.
    Instance.quest_accept(zone, guid, @quest)
    assert [{:server_chat, _}] = flush()
    assert stored(@quest) == nil

    assert {:prepped, @quest, done, false, [], nil, @heard} = cmd(zone, guid, {:prep, @quest})
    assert done == @chain
    packets = flush()

    # The client is told each earlier quest went Accepted, Achieved, Completed, in chain order.
    changes = state_changes(packets)
    assert Enum.filter(changes, &(elem(&1, 0) == 5959)) == [{5959, 1}, {5959, 2}, {5959, 3}]
    assert Enum.uniq(for {id, 3} <- changes, do: id) == @chain

    # 5960 (Quest2 flag 0x400) is offered only after a call: 2624, the Caretaker's, rings while
    # objective 0 of 5959 is done. The skipped steps rang none, so prep counts it as heard: Mentioned,
    # right after 5959's completion, as the client's ClientCommunicatorAction would have made it.
    assert Enum.filter(changes, &(elem(&1, 0) == @quest)) == [{@quest, 5}]

    assert Enum.find_index(changes, &(&1 == {@quest, 5})) >
             Enum.find_index(changes, &(&1 == {5959, 3}))

    # Stored as real completions, and the log a relog loads has them, and the Mention.
    for id <- @chain, do: assert(%{state: 3} = stored(id))
    assert %{state: 5} = stored(@quest)
    log = reloaded()
    for id <- @chain, do: assert(QuestLog.quest_state(log, id) == 3)
    assert QuestLog.quest_state(log, @quest) == 5

    # Prep again: nothing left to complete or to hear.
    assert {:prepped, @quest, [], false, [], nil, []} = cmd(zone, guid, {:prep, @quest})

    # The real accept path takes it now.
    Instance.quest_accept(zone, guid, @quest)
    assert [{@quest, 1}] = Enum.filter(state_changes(flush()), &(elem(&1, 0) == @quest))
    assert %{state: 1} = stored(@quest)
  end

  # The log as `ClientActivation` reads it: %{quest_id => {state, progress}}.
  defp client_quests(log),
    do: Map.new(log.quests, fn {id, q} -> {id, {q.state, q.objectives}} end)

  defp caretaker_offers?(log),
    do: {:new, @quest} in ClientActivation.dialog(@caretaker, client_quests(log))

  # The client's ServerQuestInit structure (0x1405fb350 reads it): the counts of the completed,
  # inactive and active lists, at +0, +0x10 and +0x20.
  defp client_init_counts(log) do
    payload = ClientOracle.encode(ServerQuestList, QuestLog.init_packet(log))
    assert :ok = ClientOracle.accepts?(ServerQuestList.opcode(), payload)
    {:ok, %{struct: hex}} = ClientOracle.unpack(ServerQuestList.opcode(), payload)

    <<completed::little-32, _::binary-size(12), inactive::little-32, _::binary-size(12),
      active::little-32, _::binary>> = Base.decode16!(hex, case: :mixed)

    {completed, inactive, active}
  end

  test "done the normal way, 5959 opens call 2624's window; the client's Mention is what the Caretaker needs",
       %{zone: zone, guid: guid} do
    # The quests before 5959, then 5959 taken and its objectives done through objective updates.
    assert {:prepped, 5959, _, false, [], nil, _} = cmd(zone, guid, {:prep, 5959})
    {:added, 5959, _} = cmd(zone, guid, {:add, 5959})
    flush()
    log = reloaded()
    refute Communicator.quest_condition?(log, 5959, 5)

    assert {:ready, 5959} = cmd(zone, guid, {:complete, 5959})
    packets = flush()
    {:ok, info} = Info.get(5959)
    goal = Info.max_progress(hd(info.objectives))
    assert {5959, 0, goal} in objective_updates(packets)
    assert [{5959, 2}] = state_changes(packets)

    # While 5959 is in progress with objective 0 done, call 2624's condition holds (the client's
    # 0x14043d870, state 5 = "objective 0 complete"); so does 5960's prerequisite 9138 (type 68).
    log = reloaded()
    assert Communicator.quest_condition?(log, 5959, 5)
    assert Prerequisite.met?(9138, %{quests: log})
    # No call has rung yet: the Caretaker does not offer 5960 to a real client.
    refute caretaker_offers?(log)

    # The client rings the call and says so (ClientCommunicatorAction, Engaged).
    Instance.communicator_action(zone, guid, @quest, true)
    assert [{@quest, 5}] = state_changes(flush())

    assert {:finished, 5959, _} = cmd(zone, guid, {:finish, 5959})
    assert {5959, 3} in state_changes(flush())

    # After the turn-in the call's window is shut (5959 reads as Completed), the prerequisite still
    # holds (a Completed quest has every objective done, FUN_1405510d0), and a relog keeps the Mention.
    log = reloaded()
    refute Communicator.quest_condition?(log, 5959, 5)
    assert Prerequisite.met?(9138, %{quests: log})
    assert QuestLog.quest_state(log, 5959) == 3
    assert QuestLog.quest_state(log, @quest) == 5
    assert caretaker_offers?(log)

    init = QuestLog.init_packet(log)
    assert %{quest_id: 5959, completed_today: false} in init.completed
    assert %{quest_id: @quest, state: 5} in init.inactive

    if ClientOracle.available?() do
      {completed, inactive, 0} = client_init_counts(log)
      assert completed == length(init.completed)
      assert inactive == length(init.inactive)
    end
  end

  test "prep mends a chain whose call was never heard (prepped before, 5960 not Mentioned)", %{
    zone: zone,
    guid: guid
  } do
    {:prepped, @quest, _, false, [], nil, @heard} = cmd(zone, guid, {:prep, @quest})
    # As the owner's character was: the chain done, 5960 never Mentioned.
    Instance.communicator_action(zone, guid, @quest, false)
    flush()
    assert stored(@quest) == nil
    refute caretaker_offers?(reloaded())
    assert {:no_trace, @quest} = cmd(zone, guid, {:reset, @quest})

    assert {:prepped, @quest, [], false, [], nil, [@quest]} = cmd(zone, guid, {:prep, @quest})
    assert [{@quest, 5}] = state_changes(flush())
    assert %{state: 5} = stored(@quest)
    assert caretaker_offers?(reloaded())

    if ClientOracle.available?() do
      assert {8, 2, 0} = client_init_counts(reloaded())
    end
  end

  test "add gives 5960 at once, with its tracker and objectives, and says what it skipped", %{
    zone: zone,
    guid: guid
  } do
    flush()

    assert {:added, @quest, skipped} = cmd(zone, guid, {:add, @quest})
    assert Enum.any?(skipped, &String.contains?(&1, "first")), "skipped: #{inspect(skipped)}"

    assert [{@quest, 1}] = state_changes(flush())
    {:ok, info} = Info.get(@quest)
    assert %{state: 1, flags: flags, objectives: objectives} = stored(@quest)
    assert Bitwise.band(flags, QuestLog.tracked_flag()) != 0
    assert objectives == List.duplicate(0, length(info.objectives))

    assert {:list, [%{id: @quest, state: 1, progress: [{0, 1000}, {0, 5}]}]} =
             cmd(zone, guid, :list)

    # Taking it twice is refused, and nothing is sent.
    assert {:already_have, @quest} = cmd(zone, guid, {:add, @quest})
    assert flush() == []
  end

  test "complete fills the objectives, finish hands in with the rewards", %{
    zone: zone,
    guid: guid
  } do
    assert {:no_quest, @quest} = cmd(zone, guid, {:complete, @quest})
    assert {:no_quest, @quest} = cmd(zone, guid, {:finish, @quest})

    {:added, @quest, _} = cmd(zone, guid, {:add, @quest})
    flush()

    assert {:ready, @quest} = cmd(zone, guid, {:complete, @quest})
    packets = flush()
    # (The second objective is a checklist: the client reads a bit per unit, five of them.)
    assert [{0, 1000}, {1, mask}] =
             Enum.sort(for {@quest, i, c} <- objective_updates(packets), do: {i, c})

    assert mask |> Integer.digits(2) |> Enum.count(&(&1 == 1)) == 5
    assert [{@quest, 2}] = state_changes(packets)
    assert %{state: 2, objectives: [1000, 5]} = stored(@quest)
    assert {:list, [%{id: @quest, state: 2}]} = cmd(zone, guid, :list)
    assert {:already_ready, @quest} = cmd(zone, guid, {:complete, @quest})

    assert {:finished, @quest, true} = cmd(zone, guid, {:finish, @quest})
    packets = flush()
    assert [{@quest, 3}] = state_changes(packets)
    assert Enum.any?(packets, &match?({:server_experience_gained, _}, &1))
    assert %{state: 3} = stored(@quest)
    # Quest2Reward money (credits) was paid.
    assert get_in(MemoryStore.dump(@character_id), [:currency, 1]) ==
             Info.reward_money(elem(Info.get(@quest), 1))

    assert QuestLog.quest_state(reloaded(), @quest) == 3

    assert {:list, []} = cmd(zone, guid, :list)
    assert {:already_done, @quest} = cmd(zone, guid, {:finish, @quest})
  end

  test "step gives the quest when needed and fills only the steps before the one named", %{
    zone: zone,
    guid: guid
  } do
    flush()

    # Not in the log: given first, then step 0 (the 1000-count objective) filled; step 1 left to play.
    assert {:stepped, @quest, 1} = cmd(zone, guid, {:step, @quest, 1})
    packets = flush()
    assert [{@quest, 1}] = state_changes(packets)
    assert [{0, 1000}] = for({@quest, i, c} <- objective_updates(packets), do: {i, c})
    assert %{state: 1, objectives: [1000, 0]} = stored(@quest)

    # Step 1 again changes nothing; a step past the last is refused and changes nothing either.
    assert {:stepped, @quest, 1} = cmd(zone, guid, {:step, @quest, 1})
    assert [] = state_changes(flush())
    assert %{state: 1, objectives: [1000, 0]} = stored(@quest)
    assert {:no_step, @quest, 7} = cmd(zone, guid, {:step, @quest, 7})
    assert %{state: 1, objectives: [1000, 0]} = stored(@quest)
    flush()

    # Step 0 on a quest past it puts it back at step 0: the client is told the quest was dropped and
    # given again, so it no longer holds step 0 as done (a unit tied to an open step offers itself only
    # then: the Mark IX Rocket Bike of "Storm the Gates" 4670, Creature2 questAnimStateId).
    assert {:stepped, @quest, 0} = cmd(zone, guid, {:step, @quest, 0})
    assert [{@quest, 6}, {@quest, 1}] = state_changes(flush())
    assert %{state: 1, objectives: [0, 0]} = stored(@quest)
  end

  test "finish on a quest still in progress fills the objectives first", %{zone: zone, guid: guid} do
    {:added, @quest, _} = cmd(zone, guid, {:add, @quest})
    flush()
    assert {:finished, @quest, true} = cmd(zone, guid, {:finish, @quest})
    assert [{@quest, 2}, {@quest, 3}] = state_changes(flush())
  end

  test "reset takes the quest out of the log and history, and add gives it again", %{
    zone: zone,
    guid: guid
  } do
    assert {:no_trace, @quest} = cmd(zone, guid, {:reset, @quest})

    {:added, @quest, _} = cmd(zone, guid, {:add, @quest})
    {:ready, @quest} = cmd(zone, guid, {:complete, @quest})
    {:finished, @quest, _} = cmd(zone, guid, {:finish, @quest})
    flush()

    assert {:reset, @quest, 3} = cmd(zone, guid, {:reset, @quest})
    assert [{@quest, 6}] = state_changes(flush())
    assert stored(@quest) == nil
    assert QuestLog.quest_state(reloaded(), @quest) == nil

    # Done twice over: the second time there is nothing to reset.
    assert {:no_trace, @quest} = cmd(zone, guid, {:reset, @quest})

    assert {:added, @quest, _} = cmd(zone, guid, {:add, @quest})
    assert [{@quest, 1}] = state_changes(flush())
    assert %{state: 1, objectives: [0, 0]} = stored(@quest)

    # An active quest resets too.
    assert {:reset, @quest, 1} = cmd(zone, guid, {:reset, @quest})
    assert stored(@quest) == nil
  end

  test "reset takes away an imbuement quest that is set aside, its item not worn", %{
    zone: zone,
    guid: guid
  } do
    # "The Old Ultrabot Violence", of a weapon this character does not wear.
    imbuement = 9258
    {:added, ^imbuement, _} = cmd(zone, guid, {:add, imbuement})
    Instance.items_changed(zone, guid, [])
    assert {:list, []} = cmd(zone, guid, :list)
    assert %{state: 1} = stored(imbuement)
    flush()

    assert {:reset, ^imbuement, 1} = cmd(zone, guid, {:reset, imbuement})
    assert [{^imbuement, 6}] = state_changes(flush())
    assert stored(imbuement) == nil
    assert {:no_trace, ^imbuement} = cmd(zone, guid, {:reset, imbuement})
  end

  test "add on a finished quest forgets the history first, so a relog does not bring it back", %{
    zone: zone,
    guid: guid
  } do
    {:added, @quest, _} = cmd(zone, guid, {:add, @quest})
    {:finished, @quest, _} = cmd(zone, guid, {:finish, @quest})
    assert %{state: 3} = stored(@quest)

    assert {:added, @quest, _} = cmd(zone, guid, {:add, @quest})
    assert %{state: 1} = stored(@quest)
    assert QuestLog.quest_state(reloaded(), @quest) == 1
  end
end

defmodule BezgelorWorld.Quest.QuestCommandPersistenceTest do
  @moduledoc """
  `/c quest` against the database (`BezgelorWorld.Quest.DbStore`): what a relog loads after each command.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Quest.{DbStore, Experience, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @quest 5960
  @chain [6780, 5856, 5857, 5868, 6789, 5859, 5860, 5959]
  @heard [5867, 5960]

  setup do
    saved = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, DbStore)

    on_exit(fn ->
      case saved do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    {_account, character} = account_with_character(%{race: 1, faction_id: 166})
    world_id = 951_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    test = self()
    conn = spawn_link(fn -> forward(test) end)

    player = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: "Tester",
      level: 6,
      position: {1000.0, -500.0, -1000.0},
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    info = %{
      id: character.id,
      class: 1,
      race: 1,
      level: 6,
      total_xp: Experience.min_xp_for_level(6),
      faction_id: 166
    }

    zone = {world_id, 1}
    :ok = Instance.enter(zone, player, info, conn)
    {:ok, zone: zone, guid: player.guid, character_id: character.id}
  end

  defp forward(test) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
    end

    forward(test)
  end

  defp cmd(zone, guid, request) do
    assert {:ok, reply} = Instance.quest_command(zone, guid, request)
    reply
  end

  defp relog(character_id), do: character_id |> DbStore.load() |> QuestLog.new()

  test "every command is in the database when the player logs in again", %{
    zone: zone,
    guid: guid,
    character_id: id
  } do
    assert {:prepped, @quest, done, false, [], nil, @heard} = cmd(zone, guid, {:prep, @quest})
    assert done == @chain
    log = relog(id)
    for quest_id <- @chain, do: assert(QuestLog.quest_state(log, quest_id) == 3)
    assert QuestLog.quest_state(log, @quest) == 5

    assert {:added, @quest, _} = cmd(zone, guid, {:add, @quest})
    assert QuestLog.quest_state(relog(id), @quest) == 1

    assert {:ready, @quest} = cmd(zone, guid, {:complete, @quest})
    assert %{state: 2, objectives: [1000, 5]} = relog(id).quests[@quest]

    assert {:finished, @quest, true} = cmd(zone, guid, {:finish, @quest})
    assert QuestLog.quest_state(relog(id), @quest) == 3

    # Reset removes the active row and the history row: a relog does not bring it back.
    assert {:reset, @quest, 3} = cmd(zone, guid, {:reset, @quest})
    assert QuestLog.quest_state(relog(id), @quest) == nil

    # Add on a finished quest forgets its history, so it comes back as Accepted.
    {:added, @quest, _} = cmd(zone, guid, {:add, @quest})
    {:finished, @quest, _} = cmd(zone, guid, {:finish, @quest})
    assert {:added, @quest, _} = cmd(zone, guid, {:add, @quest})
    assert QuestLog.quest_state(relog(id), @quest) == 1
  end
end
