defmodule BezgelorWorld.Quest.ChecklistProgressTest do
  @moduledoc """
  Checklist objectives (QuestObjectiveType 10, 13, 14, 18): the client reads their progress
  as a bitmask with one bit per unit, the unit's QuestChecklistIdx (WildStar64.exe
  FUN_1405517a0 picks the types, FUN_140611680 tests `progress & (1 << idx)`, the objective's
  vtable +0x48 counts the bits for display). "Lighting the Way" (6780) objective 10601,
  "Light the Signal Flare" (type 14, count 5, Creature2 26016): a flare's lit look and its
  prompt follow its own bit (prerequisites 11689 and 11686, type 94).

  Player reports 20 and 21: a lit flare disappeared (the server destroyed the spent unit),
  and after one flare every flare showed lit and could not be used (the server sent the
  count 1, which is bit 0, and every flare's index read 0).
  """
  use BezgelorDb.DataCase

  import Bitwise

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.Packets.World.{ServerQuestList, ServerQuestObjectiveUpdate}
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Quest.{ChecklistIndex, DbStore, Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @quest 6780
  @flare 26_016
  @character_id 4_646
  @pos {-3796.6, -980.3, -6054.9}

  defp flares_objective do
    {:ok, info} = Info.get(@quest)
    index = Enum.find_index(info.objectives, &(&1.id == 10_601))
    {info, index, Enum.at(info.objectives, index)}
  end

  # Objective 0 (the kills) done, the flares not started.
  defp start_objectives(info) do
    [first | rest] = info.objectives
    [Info.max_progress(first) | List.duplicate(0, length(rest))]
  end

  defp log_with_quest do
    {info, _index, _objective} = flares_objective()

    QuestLog.new([
      %{id: @quest, state: 1, flags: 2, objectives: start_objectives(info), reset: nil}
    ])
  end

  defp light(log, unit, bit) do
    match? = fn quest_id, o -> quest_id == @quest and o.id == 10_601 end

    {:ok, log, events} =
      QuestLog.objective_update_by_unit(log, match?, 1, {{@flare, unit}, 300_000}, bit)

    sent = for {:send, %ServerQuestObjectiveUpdate{completed: c}} <- events, do: c
    {log, sent}
  end

  describe "the progress the client reads" do
    test "the objective is a checklist; others are not" do
      {info, _index, objective} = flares_objective()
      assert objective.type == 14 and objective.count == 5
      assert Info.checklist?(objective)
      refute Info.checklist?(hd(info.objectives))
    end

    test "each flare sets its own bit; the count is the number of flares" do
      {_info, index, _objective} = flares_objective()

      {log, sent} = light(log_with_quest(), [1.0, 2.0, 3.0, 1], 3)
      assert sent == [0b1000]
      assert Enum.at(log.quests[@quest].objectives, index) == 1

      {log, sent} = light(log, [4.0, 5.0, 6.0, 1], 0)
      assert sent == [0b1001]
      assert Enum.at(log.quests[@quest].objectives, index) == 2
    end

    test "the same unit counts once; two units that share an index still count apart" do
      {_info, index, _objective} = flares_objective()
      {log, _} = light(log_with_quest(), [1.0, 2.0, 3.0, 1], 2)
      {log, sent} = light(log, [1.0, 2.0, 3.0, 1], 2)
      assert sent == []

      # (Spawn data without indices, a script's spawn: the count goes on, with a high bit.)
      {log, sent} = light(log, [9.0, 9.0, 9.0, 1], 2)
      assert sent == [0b100 ||| 1 <<< 31]
      assert Enum.at(log.quests[@quest].objectives, index) == 2
    end

    test "progress without a unit's bit takes bits from 31 down, so the units' bits stay clear" do
      {_info, index, objective} = flares_objective()
      quest = %{id: @quest, objectives: List.replace_at([0, 0], index, 2)}
      assert QuestLog.wire_progress(quest, objective, index) == (1 <<< 31 ||| 1 <<< 30)

      quest = Map.put(quest, :checklist, %{index => 0b1})
      assert QuestLog.wire_progress(quest, objective, index) == (1 <<< 31 ||| 0b1)
      # (Not a checklist: the count as it is.)
      assert QuestLog.wire_progress(quest, hd(elem(flares_objective(), 0).objectives), 0) == 0
    end

    test "a step done without its units has the units' bits set, from 0 up" do
      {_info, index, objective} = flares_objective()
      quest = %{id: @quest, objectives: List.replace_at([0, 0], index, 5)}
      assert QuestLog.wire_progress(quest, objective, index) == 0b11111
      assert QuestLog.checklist_bit?(quest, objective, index, 4)

      # (the bits of the units that did it stay as they are, and only what is missing is added)
      quest = Map.put(quest, :checklist, %{index => 0b1101000})
      assert QuestLog.wire_progress(quest, objective, index) == 0b1101011
      quest = Map.put(quest, :checklist, %{index => 0b1111100})
      assert QuestLog.wire_progress(quest, objective, index) == 0b1111100

      # (an optional one can be done with the quest, nobody having used its units)
      quest = Map.delete(quest, :checklist)
      optional = Map.update!(objective, :flags, &Bitwise.bor(&1, 0x20))
      assert QuestLog.wire_progress(quest, optional, index) == Bitwise.bsl(0b11111, 27)
    end

    test "the quest list at login carries the mask" do
      {_info, index, _objective} = flares_objective()
      {log, _} = light(log_with_quest(), [1.0, 2.0, 3.0, 1], 4)
      %ServerQuestList{active: [%{objectives: objectives}]} = QuestLog.init_packet(log)
      assert Enum.at(objectives, index) == 0b10000
    end

    test "the database keeps the bits with the progress" do
      {_account, character} = account_with_character()
      {info, index, _objective} = flares_objective()
      objectives = List.replace_at(start_objectives(info), index, 2)

      quest = %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil,
        checklist: %{index => 0b101}
      }

      DbStore.save_quest(character.id, quest)

      assert [%{checklist: checklist, objectives: ^objectives}] = DbStore.load(character.id)
      assert checklist == %{index => 0b101}

      assert QuestLog.new(DbStore.load(character.id)).quests[@quest].checklist == %{
               index => 0b101
             }
    end
  end

  describe "checklist indices where the spawn data has none" do
    test "the flares of one objective get distinct indices; captured and other spawns stay" do
      flares =
        for n <- 1..3,
            do: %{
              id: 450 + n,
              creature_id: @flare,
              quest_checklist_idx: 0,
              position: [n * 1.0, 0.0, 0.0]
            }

      other = %{id: 1, creature_id: 1, quest_checklist_idx: 0, position: [0.0, 0.0, 0.0]}
      # The Bramble Traps (27768) carry 255, "none": not a checklist's units, left alone.
      trap = %{id: 2, creature_id: 27_768, quest_checklist_idx: 255, position: [0.0, 1.0, 0.0]}

      assigned = ChecklistIndex.assign([other, trap | flares])

      assert Enum.map(Enum.drop(assigned, 2), & &1.quest_checklist_idx) == [0, 1, 2]
      assert Enum.at(assigned, 0).quest_checklist_idx == 0
      assert Enum.at(assigned, 1).quest_checklist_idx == 255
    end

    test "spawns that carry captured indices keep them" do
      flares =
        for {n, idx} <- [{1, 4}, {2, 0}, {3, 7}],
            do: %{
              id: 450 + n,
              creature_id: @flare,
              quest_checklist_idx: idx,
              position: [n * 1.0, 0.0, 0.0]
            }

      assert ChecklistIndex.assign(flares) == flares
    end

    # bez-dkc2: a spawn without an index (a designed one) beside captured ones takes a bit that no
    # other unit of its objectives holds; the captured keep theirs.
    test "a spawn without an index beside captured ones takes a free bit" do
      flares =
        for {n, idx} <- [{1, 1}, {2, 0}, {3, nil}, {4, nil}],
            do: %{id: 450 + n, creature_id: @flare, quest_checklist_idx: idx, position: [n * 1.0, 0.0, 0.0]}

      assert Enum.map(ChecklistIndex.assign(flares), & &1.quest_checklist_idx) == [1, 0, 2, 3]
    end

    # "Unlikely Heroes" (4944): objective 6989 counts the Potential Recruit 18876 (one captured, index 1,
    # and two designed top-ups), objective 7149 talks to TargetGroup 1980 (the captured 18876,
    # 18878 and 18879: 1, 2 and 0). The top-ups read 0 and shared bit 0 with each other and 18879.
    test "the designed Potential Recruits of 4944 take bits free in both of their objectives" do
      {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(51)
      hunters = for %{creature_id: c} = d <- defs, c in [18_876, 18_878, 18_879], do: {c, !!d[:designed], d.quest_checklist_idx}

      assert Enum.sort(hunters) == [{18_876, false, 1}, {18_876, true, 3}, {18_876, true, 4}, {18_878, false, 2}, {18_879, false, 0}]
    end

    # bez-dkc2: the capture's INSERT block for the Primal Manifestations (73500) of "Jump through
    # Primal Manifestations" (10520 objective 21294, 10523 objective 21307, TargetGroup 14425) has
    # no QuestChecklistIdx column, so the spawn file reads 0 for all three; the zone numbers them.
    test "the New Player Experience's three Primal Manifestations are numbered 0 to 2" do
      {:ok, zone_data} = BezgelorData.Store.get_creature_spawns(3460)
      assert for(%{creature_id: 73_500} = d <- zone_data.creature_spawns, do: d.quest_checklist_idx) == [0, 0, 0]

      {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(3460)
      assert Enum.sort(for %{creature_id: 73_500} = d <- defs, do: d.quest_checklist_idx) == [0, 1, 2]
    end

    test "Levian Bay's twelve flares are numbered 0 to 11" do
      {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(1387)
      idx = for %{creature_id: @flare} = d <- defs, do: d.quest_checklist_idx
      assert length(idx) == 12
      assert Enum.sort(idx) == Enum.to_list(0..11)
    end

    # "Sabotage Exile Drop Pod Landing Beacons" (5865 objective 8995, a checklist over TargetGroup
    # 2858 = creature 26417): the three beacons read 0 in creature_spawns.json; the zone must give
    # them three distinct bits, or the first beacon lit shows the other two as done.
    test "Levian Bay's three drop pod beacons (26417, quest 5865) are numbered 0 to 2" do
      {:ok, zone_data} = BezgelorData.Store.get_creature_spawns(1387)
      assert for(%{creature_id: 26_417} = d <- zone_data.creature_spawns, do: d.quest_checklist_idx) == [0, 0, 0]

      {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(1387)
      assert Enum.sort(for %{creature_id: 26_417} = d <- defs, do: d.quest_checklist_idx) == [0, 1, 2]
    end
  end

  describe "in the zone" do
    setup do
      world_id = 960_000 + System.unique_integer([:positive])
      {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
      MemoryStore.reset(@character_id)

      on_exit(fn ->
        InstanceSupervisor.stop_instance(world_id, 1)
        MemoryStore.reset(@character_id)
      end)

      {:ok, zone: {world_id, 1}, w: world_id}
    end

    defp spawn_flare(w, position, idx) do
      {:ok, guid} = CreatureManager.spawn_creature(1, position, w)

      :ok =
        Instance.update_creature({w, 1}, guid, fn c ->
          entity =
            %{c.entity | creature_id: @flare, health: 100}
            |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

          c
          |> Map.put(:entity, entity)
          |> Map.put(:spawn_def, %{
            faction1: 219,
            faction2: 219,
            entity_type: 10,
            quest_checklist_idx: idx
          })
          |> Map.put(:spawn_position, position)
        end)

      guid
    end

    defp connection do
      test = self()

      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
            other -> send(test, {:conn, other})
          end

          loop.(loop)
        end

        loop.(loop)
      end)
    end

    defp enter(zone, conn) do
      player = %Entity{
        guid: EntityId.player(@character_id),
        type: :player,
        name: "Tester",
        level: 3,
        position: @pos,
        rotation: {0.0, 0.0, 0.0},
        health: 600,
        max_health: 600
      }

      character = %{id: @character_id, class: 1, race: 1, level: 3, total_xp: 0, faction_id: 167}
      :ok = Instance.enter(zone, player, character, conn)
      EntityId.player(@character_id)
    end

    defp quest, do: MemoryStore.dump(@character_id).quests[@quest]

    defp eventually(fun, deadline \\ System.monotonic_time(:millisecond) + 4_000) do
      cond do
        fun.() -> true
        System.monotonic_time(:millisecond) > deadline -> false
        true -> Process.sleep(25) && eventually(fun, deadline)
      end
    end

    defp offset(n), do: {elem(@pos, 0) + n * 0.5, elem(@pos, 1), elem(@pos, 2)}

    test "a lit flare stays for the player (the client shows it lit) and each flare is its own bit",
         %{zone: zone, w: w} do
      {info, index, _objective} = flares_objective()

      MemoryStore.save_quest(@character_id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: start_objectives(info),
        reset: nil
      })

      conn = connection()
      guid = enter(zone, conn)
      first = spawn_flare(w, offset(1), 0)
      second = spawn_flare(w, offset(2), 1)
      BezgelorWorld.CreatureViewers.add(first, conn)
      BezgelorWorld.CreatureViewers.add(second, conn)

      Instance.activate_unit(zone, guid, first, :cast, 11)
      assert eventually(fn -> Enum.at(quest().objectives, index) == 1 end)
      assert quest().checklist == %{index => 0b01}

      # Not destroyed in the player's view, not hidden: the client turns it lit by itself.
      refute_receive {:sent, :server_entity_destroy, _}, 300
      refute_received {:conn, {:hide_creature, ^first}}

      # Pressed again, it credits nothing; the second flare is the second bit.
      Instance.activate_unit(zone, guid, first, :cast, 12)
      Process.sleep(300)
      assert Enum.at(quest().objectives, index) == 1

      Instance.activate_unit(zone, guid, second, :cast, 13)
      assert eventually(fn -> Enum.at(quest().objectives, index) == 2 end)
      assert quest().checklist == %{index => 0b11}
      refute_receive {:sent, :server_entity_destroy, _}, 300
    end
  end
end
