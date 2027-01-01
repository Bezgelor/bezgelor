defmodule BezgelorWorld.Quest.ObjectiveTypesTest do
  @moduledoc """
  The objective types beyond NexusForever's (see
  `BezgelorWorld.Quest.ObjectiveRules`), the communicator and CompleteQuest,
  run in a zone instance with real client data at Northern Wilds positions.
  Every packet the player is sent is checked against the client's parser.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog, Relations}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @character_id 4343

  # Northern Wilds spawns (creature_spawns.json, world 426).
  @durek_camp {4339.0, -751.7, -5678.9}
  @crate_pos {4301.2, -733.2, -5525.7}
  @control_panel_pos {4146.6, -722.0, -5729.9}
  # WorldLocation2 7807, the marker of "Follow the power cables" (radius 96).
  @power_cables {4109.4, -683.0, -5880.7}
  @guardian_pos {4098.1, -696.4, -5866.5}
  @tower_crystal {4105.993, -695.3643, -5835.212}
  @icefury {4393.8, -719.1, -5282.5}

  # The first zone entry consults these indexes before sending quest credit.
  setup_all do
    BezgelorWorld.Challenge.warm()
    BezgelorWorld.Zone.LiveEventAuras.spells()
    Relations.warm_faction_groups()
    :ok
  end

  setup context do
    # Map markers (WorldLocation2) belong to a world: tests that need them run
    # in a Northern Wilds (426) instance of their own (instance id).
    {world_id, instance_id} =
      if context[:northern_wilds],
        do: {426, 900 + rem(System.unique_integer([:positive]), 90_000)},
        else: {950_000 + System.unique_integer([:positive]), 1}

    {:ok, _} =
      InstanceSupervisor.start_instance(world_id, instance_id, %{id: world_id, name: "Test"})

    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, instance_id)
      MemoryStore.reset(@character_id)
    end)

    {:ok, zone: {world_id, instance_id}, world_id: {world_id, instance_id}}
  end

  defp spawn_creature({world_id, instance_id}, creature_id, position, health \\ 1000, overrides \\ %{}) do
    # (Units are told apart by creature and spawn position: each at its own spot.)
    {x, y, z} = position
    position = {x + rem(System.unique_integer([:positive, :monotonic]), 200) * 0.1, y, z}
    {:ok, guid} = Instance.spawn_creature({world_id, instance_id}, 1, position)

    :ok =
      Instance.update_creature({world_id, instance_id}, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: health, position: position}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, Map.merge(%{faction1: 171, faction2: 171, entity_type: 0}, overrides))
      end)

    guid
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

  defp enter(zone, position, character \\ %{}) do
    id = Map.get(character, :id, @character_id)

    player = %Entity{
      guid: EntityId.player(id),
      type: :player,
      name: "Tester",
      level: 3,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character =
      Map.merge(
        %{id: id, class: 1, race: 1, level: 3, total_xp: 1710, faction_id: 167},
        character
      )

    :ok = Instance.enter(zone, player, character, fake_connection())
    player.guid
  end

  defp seed(quest_id, state, objectives, id \\ @character_id),
    do:
      MemoryStore.save_quest(id, %{
        id: quest_id,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp receive_packet(opcode, timeout \\ 1_000) do
    assert_receive {:sent, ^opcode, data}, timeout
    if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data))
    decode(opcode, data)
  end

  defp decode(:server_quest_state_change, data) do
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, state, _} = PacketReader.read_uint32(r)
    %{quest_id: quest_id, state: state}
  end

  defp decode(:server_quest_objective_update, data) do
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, completed, _} = PacketReader.read_uint32(r)
    %{quest_id: quest_id, index: index, completed: completed}
  end

  defp decode(:server_communicator_message, data) do
    {:ok, id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, check, _} = PacketReader.read_bit(r)
    %{id: id, check_conditions: check == 1}
  end

  defp decode(_opcode, data), do: data

  defp drain_and_check do
    receive do
      {:sent, opcode, data} ->
        if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data))
        [opcode | drain_and_check()]
    after
      200 -> []
    end
  end

  test "Scattered Supplies (3741): VirtualCollect from activating Exile Supply Crates", %{
    zone: zone,
    world_id: w
  } do
    spawn_creature(w, 11066, @durek_camp)
    guid = enter(zone, @durek_camp)

    Instance.quest_accept(zone, guid, 3741)
    assert %{quest_id: 3741, state: 1} = receive_packet(:server_quest_state_change, 5_000)

    # The crates are CollectableUnit objects (entity type 8) in TargetGroup 4372.
    Instance.player_moved(zone, guid, @crate_pos, nil)

    for n <- 1..6 do
      crate = spawn_creature(w, 12919, @crate_pos, 100, %{entity_type: 8})
      Instance.activate_unit(zone, guid, crate)
      # (The crate's Creature2 activateSpellCastTime, 2 s, on the instant 1817: the count comes when it ends.)
      assert %{quest_id: 3741, index: 0, completed: ^n} = receive_packet(:server_quest_objective_update, 4_000)
    end

    assert %{quest_id: 3741, state: 2} = receive_packet(:server_quest_state_change)

    Instance.player_moved(zone, guid, @durek_camp, nil)
    Instance.quest_complete(zone, guid, 3741, 0, false)
    assert %{quest_id: 3741, state: 3} = receive_packet(:server_quest_state_change)
    drain_and_check()
  end

  test "The Tower (3667): quest-state prerequisite 3560, then the Master Control Panel", %{
    zone: zone,
    world_id: w
  } do
    # After Reporting for Duty; Prerequisite 3560 = "3486 isn't Completed"
    # (PrerequisiteType QuestState), which the server now evaluates too.
    seed(3480, 3, [])
    spawn_creature(w, 11063, @control_panel_pos)
    panel = spawn_creature(w, 11194, @control_panel_pos, 1000, %{faction1: 219, faction2: 219})
    guid = enter(zone, @control_panel_pos)

    Instance.quest_accept(zone, guid, 3667)
    assert %{quest_id: 3667, state: 1} = receive_packet(:server_quest_state_change, 5_000)

    Instance.activate_unit(zone, guid, panel)
    assert %{quest_id: 3667, index: 0, completed: 1} = receive_packet(:server_quest_objective_update)
    assert %{quest_id: 3667, state: 2} = receive_packet(:server_quest_state_change)

    # Turned in at the panel itself.
    Instance.quest_complete(zone, guid, 3667, 0, false)
    assert %{quest_id: 3667, state: 3} = receive_packet(:server_quest_state_change)
    drain_and_check()
  end

  test "The Tower is refused once Empowered Tower is completed (Prerequisite 3560)", %{
    zone: zone,
    world_id: w
  } do
    seed(3480, 3, [])
    seed(3486, 3, [])
    spawn_creature(w, 11063, @control_panel_pos)
    guid = enter(zone, @control_panel_pos)

    Instance.quest_accept(zone, guid, 3667)
    refute_receive {:sent, :server_quest_state_change, _}, 500
  end

  @tag :northern_wilds
  test "Empowered Tower (3486): a map marker, then crystals from touch or guardian kills", %{
    zone: zone,
    world_id: w
  } do
    # Vacuuming crystals also picks up gold and items, which require a persisted character.
    {_, character} = account_with_character()
    on_exit(fn -> MemoryStore.reset(character.id) end)

    # "The Tower" (its prerequisite) is done.
    seed(3667, 3, [], character.id)
    spawn_creature(w, 11194, @control_panel_pos, 1000, %{faction1: 219, faction2: 219})
    guid = enter(zone, @control_panel_pos, %{id: character.id})

    Instance.quest_accept(zone, guid, 3486)
    assert %{quest_id: 3486, state: 1} = receive_packet(:server_quest_state_change, 5_000)

    # The crystal objective is sequential: a Crystal Guardian killed before the
    # power cables are followed doesn't count.
    early = spawn_creature(w, 11925, @control_panel_pos, 10, %{faction1: 311, faction2: 311})
    {:ok, :killed, _} = Instance.damage_creature(w, early, guid, 10)
    # (nor does it leave its crystal)
    refute Enum.any?(Instance.loot_list(GenServer.whereis(Instance.via_tuple(elem(w, 0), elem(w, 1)))).drops, &(&1.drop.kind == :virtual))
    refute_receive {:sent, :server_quest_objective_update, _}, 300

    # Follow the cables north: inside WorldLocation2 7807.
    Instance.player_moved(zone, guid, @power_cables, nil)
    assert %{quest_id: 3486, index: 0, completed: 1} = receive_packet(:server_quest_objective_update)

    # Moving about inside it again changes nothing.
    Instance.player_moved(zone, guid, @guardian_pos, nil)
    refute_receive {:sent, :server_quest_objective_update, _}, 300

    {x, y, z} = @tower_crystal
    before_crystal = {x - 6.0, y, z}
    after_crystal = {x + 6.0, y, z}
    Instance.player_relocated(zone, guid, before_crystal, nil)
    Instance.player_moved(zone, guid, after_crystal, nil)

    assert %{quest_id: 3486, index: 1, completed: 1} =
             receive_packet(:server_quest_objective_update)

    Instance.player_moved(zone, guid, before_crystal, nil)
    refute_receive {:sent, :server_quest_objective_update, _}, 300

    # (to where the guardians stand: loot is taken from within 30 m)
    Instance.player_relocated(zone, guid, @guardian_pos, nil)

    for n <- 2..5 do
      guardian = spawn_creature(w, 11925, @guardian_pos, 10, %{faction1: 311, faction2: 311})
      {:ok, :killed, _} = Instance.damage_creature(w, guardian, guid, 10)
      # Its crystal is loot: the step moves when it is taken.
      refute_receive {:sent, :server_quest_objective_update, _}, 100
      Instance.loot(zone, guid, :vacuum)
      assert %{quest_id: 3486, index: 1, completed: ^n} = receive_packet(:server_quest_objective_update)
    end

    assert %{quest_id: 3486, state: 2} = receive_packet(:server_quest_state_change)
    assert %{quests: %{3486 => %{state: 2, objectives: [1, 5]}}} = MemoryStore.dump(character.id)
    assert :ok = BezgelorDb.WriteBehind.flush(character.id)
    drain_and_check()
  end

  test "ActivateEntity with data 0 and a TargetGroup: Rescue Exile Prisoners (3668)", %{
    zone: zone,
    world_id: w
  } do
    # Scientist Lusk already found; the rescue (TargetGroup 7261 = 14124) is next.
    seed(3668, 1, [1, 0, 0])
    guid = enter(zone, @durek_camp)

    # Someone else (a Trapped Survivor) doesn't count.
    other = spawn_creature(w, 11070, @durek_camp, 100, %{faction1: 219, faction2: 219})
    Instance.activate_unit(zone, guid, other)
    refute_receive {:sent, :server_quest_objective_update, _}, 300

    for n <- 1..5 do
      prisoner = spawn_creature(w, 14124, @durek_camp, 100, %{faction1: 219, faction2: 219})
      Instance.activate_unit(zone, guid, prisoner)
      # (Their activate spell is a 2 s cast: the rescue counts when it completes.)
      assert %{quest_id: 3668, index: 1, completed: ^n} = receive_packet(:server_quest_objective_update, 4_000)
    end

    drain_and_check()
  end

  test "ActivateEntity whose data is its TargetGroup: Captives of the Dominion (3781)", %{
    zone: zone,
    world_id: w
  } do
    seed(3781, 1, [0])
    guid = enter(zone, @icefury)

    for {creature_id, n} <- [{12537, 1}, {21015, 2}, {21016, 3}] do
      captive = spawn_creature(w, creature_id, @icefury, 100, %{faction1: 219, faction2: 219})
      Instance.activate_unit(zone, guid, captive)
      # (The captives' Creature2 activateSpellCastTime: 1.5 s.)
      assert %{quest_id: 3781, index: 0, completed: ^n} = receive_packet(:server_quest_objective_update, 4_000)
    end

    assert %{quest_id: 3781, state: 2} = receive_packet(:server_quest_state_change)
    drain_and_check()
  end

  test "EnterZone counts the zone's parents; server communicator calls on zone entry", %{zone: zone} do
    # "Bloodrush" (3165): enter WorldZone 495; Zonaga's Lair (496) is inside it.
    seed(3165, 1, [0, 0])
    guid = enter(zone, @durek_camp)

    Instance.zone_entered(zone, guid, 496)
    # (The update follows the cast in 1.1 to 2.0 s on a test lease, past the 1 s default wait.)
    assert %{quest_id: 3165, index: 0, completed: 1} =
             receive_packet(:server_quest_objective_update, 3_000)
    # (Call 3458 there delivers a Dominion quest: not deliverable to an Exile.)
    refute_receive {:sent, :server_communicator_message, _}, 200

    # The Landing Site (647) is in Northern Wilds (35): CommunicatorMessages 7057
    # (server started, Flags 1) delivers "Reporting for Duty" while it's unknown. One call rings
    # per zone entry (calls sent together hide each other in the Datachron): the sub-zone's own
    # 5020 first, 7057 at a later entry (here with no gap between calls).
    saved = Application.get_env(:bezgelor_world, :communicator_call_gap_ms)
    Application.put_env(:bezgelor_world, :communicator_call_gap_ms, 0)

    on_exit(fn ->
      if saved == nil,
        do: Application.delete_env(:bezgelor_world, :communicator_call_gap_ms),
        else: Application.put_env(:bezgelor_world, :communicator_call_gap_ms, saved)
    end)

    Instance.zone_entered(zone, guid, 647)
    assert %{id: 5020} = receive_packet(:server_communicator_message, 3_000)
    assert [] = communicator_calls()
    Instance.zone_entered(zone, guid, 647)
    assert %{id: 7057, check_conditions: true} =
             receive_packet(:server_communicator_message, 3_000)

    drain_and_check()
  end

  test "no communicator call for a quest the player already has", %{zone: zone} do
    seed(3480, 1, [0, 0])
    guid = enter(zone, @durek_camp)

    Instance.zone_entered(zone, guid, 647)
    refute Enum.any?(communicator_calls(), &(&1.id == 7057))
  end

  # Every ServerCommunicatorMessage sent in the next moments, decoded.
  defp communicator_calls do
    receive do
      {:sent, :server_communicator_message, _} = msg ->
        send(self(), msg)
        [receive_packet(:server_communicator_message) | communicator_calls()]
    after
      300 -> []
    end
  end

  test "a quest offered by a communicator call is Mentioned and accepted without a giver", %{
    zone: zone
  } do
    # No Commander Durek anywhere near.
    guid = enter(zone, @durek_camp)

    # ClientCommunicatorAction {3480, Engaged}: Mentioned, stored.
    Instance.communicator_action(zone, guid, 3480, true)
    assert %{quest_id: 3480, state: 5} = receive_packet(:server_quest_state_change)
    assert %{3480 => %{state: 5}} = MemoryStore.dump(@character_id).quests

    Instance.quest_accept(zone, guid, 3480)
    assert %{quest_id: 3480, state: 1} = receive_packet(:server_quest_state_change, 5_000)

    # Withdrawing an offer the player took changes nothing.
    Instance.communicator_action(zone, guid, 3480, false)
    refute_receive {:sent, :server_quest_state_change, _}, 200
    assert %{3480 => %{state: 1}} = MemoryStore.dump(@character_id).quests
  end

  test "a withdrawn offer forgets the Mentioned quest", %{zone: zone} do
    guid = enter(zone, @durek_camp)
    Instance.communicator_action(zone, guid, 3480, true)
    assert %{state: 5} = receive_packet(:server_quest_state_change)

    Instance.communicator_action(zone, guid, 3480, false)
    Process.sleep(100)
    assert MemoryStore.dump(@character_id).quests == %{}
  end

  test "CompleteQuest: turning in a quest progresses the quests that ask for it", %{
    zone: zone,
    world_id: w
  } do
    # "All In Good Faith" (6587) asks for "Spirits To Tend" (6593) among others.
    # (Its CompleteQuest objective is sequential: the first two are done.)
    seed(6587, 1, [3, 1, 0, 0, 0, 0])
    seed(6593, 2, [5])
    [receiver | _] = Relations.receivers(6593)
    spawn_creature(w, receiver, @durek_camp)
    guid = enter(zone, @durek_camp, %{faction_id: 166})

    Instance.quest_complete(zone, guid, 6593, 0, false)
    assert %{quest_id: 6593, state: 3} = receive_packet(:server_quest_state_change, 5_000)
    assert %{quest_id: 6587, index: 2, completed: 1} = receive_packet(:server_quest_objective_update)
    drain_and_check()
  end

  describe "PlayerQuests" do
    defp info(quests), do: %{character: %{id: nil, level: 3}, quests: QuestLog.new(quests), guid: 1}

    defp sent_types(out), do: for({:player, opcode, _} <- out, do: opcode)

    test "SpellSuccess needs a target in the objective's TargetGroup" do
      # "Stick It to Them!" (3651): Shooting Glop (23229) at TargetGroup 3980,
      # a group of groups (type 11) whose group 3981 lists creature 26201.
      info = info([%{id: 3651, state: 1, objectives: [0]}])
      target = 26201
      assert 3980 in Relations.target_groups(target)

      assert {_, []} = PlayerQuests.spell_succeeded(info, 23229, [])
      assert {_, []} = PlayerQuests.spell_succeeded(info, 23230, [target])

      {info, out} = PlayerQuests.spell_succeeded(info, 23229, [target])
      assert sent_types(out) == [:server_quest_objective_update]
      assert QuestLog.active(info.quests) |> hd() |> Map.get(:objectives) == [1]
    end

    test "kills count for groups of groups: Securing the Area (3797), TargetGroup 1177" do
      # 1177 (type 11) = groups 1160, 1113, ...: Rootbrute Grimspores and yetis.
      info = info([%{id: 3797, state: 1, objectives: [0]}])
      {info, out} = PlayerQuests.creature_killed(info, 11945)
      assert sent_types(out) == [:server_quest_objective_update]
      # Dynamic (per mille), weighted by rank (`BezgelorWorld.Quest.KillCredit`): the creature
      # 11945 is a Challenger (XpMultiplier 1.0): 1.0 / (0.27 * 8) = 463 per mille.
      assert [%{objectives: [463]}] = QuestLog.active(info.quests)
    end

    test "TargetGroup type 9 lists creatures: Rescue Trapped Aurin (A Fiery Escape 6671, 11515)" do
      # TalkToTargetGroup 3665, a type 9 group = the Trapped Aurin 31523 and 31524 (#2758). Found by the
      # day-one run: type 9 groups weren't expanded, so 51 objectives never moved.
      assert 3665 in Relations.target_groups(31523)
      info = info([%{id: 6671, state: 1, objectives: [0, 0, 0, 0, 0, 0]}])
      {info, out} = PlayerQuests.interacted(info, 31523)
      assert sent_types(out) == [:server_quest_objective_update]
      assert [%{objectives: [0, 1, 0, 0, 0, 0]}] = QuestLog.active(info.quests)
    end

    test "ActivateEntity whose data isn't a creature counts its TargetGroup: By Leaps and Bounds (3777)" do
      # 5076 "Collect a Loftite Crystal by jumping through it": data 6952 (no
      # Creature2 row), TargetGroup 7534 = Loftite Crystal 13120. The client
      # matches ActivateEntity by the group. Found by the day-one run.
      info = info([%{id: 3777, state: 1, objectives: [1, 0, 0]}])
      {info, out} = PlayerQuests.activated(info, 13120)
      assert :server_quest_objective_update in sent_types(out)
      assert [%{objectives: [1, 1, _]}] = QuestLog.active(info.quests)
    end

    test "QuestAdvanceObjective advances an objective by id" do
      info = info([%{id: 3651, state: 1, objectives: [0]}])
      {info, out} = PlayerQuests.objective_advanced(info, 4718, 2)
      assert sent_types(out) == [:server_quest_objective_update]
      assert QuestLog.active(info.quests) |> hd() |> Map.get(:objectives) == [2]
    end

    test "a hidden objective nothing drives completes with the others: Contact with Thayd (3673)" do
      info = info([%{id: 3673, state: 1, objectives: [0, 0, 0, 0, 0]}])

      info =
        Enum.reduce([12521, 13150, 13151], info, fn flare, info ->
          {info, _out} = PlayerQuests.activated(info, flare)
          info
        end)

      assert [%{state: 2, objectives: [3, 1, 1, 1, 1]}] = QuestLog.active(info.quests)
    end
  end
end
