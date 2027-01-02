defmodule BezgelorWorld.Progress.ZoneProgressTest do
  @moduledoc """
  Achievements, titles and reputation driven through a real zone instance and
  a real tracker: a kill advances an achievement and grants its title, a quest
  turn-in raises reputation and ticks the quest achievements, an active title
  reaches everyone in the zone. Every packet the player is sent is checked
  against the client's parser.

  The zone is real, so it reads the database as it does in play: a kill of a
  creature that drops a quest's starter item looks in the killer's bags
  (`PlayerQuests.starter_drops/2`). The tests share a sandbox with the zone.
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.{MemoryStore, Titles}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @character_id 4343
  @other_character_id 4344
  @position {4125.596, -686.9635, -5246.481}

  # "Tree Hugger" (Algoroc): kill creature 18902, from Nooks Barkbiter (18900)
  # to Explorer Rokgore (16846); 188 reputation with The Algoroc Accord (260).
  @quest 4949
  @giver 18_900
  @receiver 16_846
  @target 18_902
  @algoroc 260

  setup do
    world_id = 950_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    MemoryStore.reset(@character_id)
    MemoryStore.reset(@other_character_id)

    on_exit(fn ->
      Progress.stop(@character_id)
      Progress.stop(@other_character_id)
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(@character_id)
      MemoryStore.reset(@other_character_id)
    end)

    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  defp spawn_creature(world_id, creature_id, position, health, faction \\ 1208) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: health, faction: faction}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: faction, faction2: faction, entity_type: 0})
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

  # Enter the zone and start the tracker, as the world entry handler does.
  defp join(zone, world_id, conn, id \\ @character_id, level \\ 6) do
    player = %Entity{
      guid: EntityId.player(id),
      type: :player,
      name: "Tester#{id}",
      level: level,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: id,
      name: "Tester#{id}",
      class: 1,
      race: 1,
      level: level,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: world_id,
      world_zone_id: 0,
      title: 0
    }

    :ok = Instance.enter(zone, player, character, conn)
    {:ok, _} = Progress.start_tracker(conn, character)
    Progress.attach_zone(id, zone, player.guid)
    player.guid
  end

  defp receive_packet(opcode, timeout \\ 1_000) do
    assert_receive {:sent, ^opcode, data}, timeout
    if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data))
    decode(opcode, data)
  end

  defp decode(:server_achievement_update, data) do
    r = PacketReader.new(data)
    {:ok, deleted, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_bits(r, 32)

    {entries, _} =
      Enum.map_reduce(1..max(count, 1)//1, r, fn _, r ->
        {:ok, id, r} = PacketReader.read_bits(r, 15)
        {:ok, d0, r} = PacketReader.read_bits(r, 32)
        {:ok, d1, r} = PacketReader.read_bits(r, 32)
        {:ok, done, r} = PacketReader.read_bits(r, 64)
        {%{id: id, data0: d0, data1: d1, completed: done != 0}, r}
      end)

    %{deleted: deleted == 1, entries: if(count == 0, do: [], else: entries)}
  end

  defp decode(:server_title_update, data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 14)
    {:ok, owned, r} = PacketReader.read_bits(r, 1)
    {:ok, revoked, _} = PacketReader.read_bits(r, 1)
    %{title_id: id, already_owned: owned == 1, revoked: revoked == 1}
  end

  defp decode(:server_title_set, data) do
    r = PacketReader.new(data)
    {:ok, guid, r} = PacketReader.read_bits(r, 32)
    {:ok, title, _} = PacketReader.read_bits(r, 14)
    %{guid: guid, title: title}
  end

  defp decode(:server_reputation_update, data) do
    r = PacketReader.new(data)
    {:ok, faction, r} = PacketReader.read_bits(r, 14)
    {:ok, bits, _} = PacketReader.read_bits(r, 32)
    <<value::float-32>> = <<bits::32>>
    %{faction_id: faction, value: value}
  end

  defp decode(:server_quest_state_change, data) do
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, state, _} = PacketReader.read_uint32(r)
    %{quest_id: quest_id, state: state}
  end

  defp decode(_opcode, data), do: data

  # An achievement update that includes `id`, skipping others.
  defp achievement_update(id, timeout \\ 1_000) do
    update = receive_packet(:server_achievement_update, timeout)

    case Enum.find(update.entries, &(&1.id == id)) do
      nil -> achievement_update(id, timeout)
      entry -> entry
    end
  end

  # Wait for the tracker to settle (it handles messages in order).
  defp sync(character_id), do: Progress.state(character_id)

  defp drain_and_check do
    receive do
      {:sent, opcode, data} ->
        if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data))
        [opcode | drain_and_check()]
    after
      200 -> []
    end
  end

  test "a kill advances its achievement, grants the title and persists both", %{zone: zone, world_id: w} do
    conn = fake_connection()
    guid = join(zone, w, conn)

    # 4127 Gut Gouger: kill Creature2 38086 (a boss in the data); title 159, 25 points
    boss = spawn_creature(w, 38_086, @position, 30)
    {:ok, :killed, _} = CreatureManager.damage_creature(w, boss, guid, 30)

    assert %{completed: true, data0: 1} = achievement_update(4127)
    assert %{title_id: 159, already_owned: false, revoked: false} = receive_packet(:server_title_update)

    {:ok, state} = sync(@character_id)
    assert Titles.owned?(state.titles, 159)

    stored = MemoryStore.load(@character_id)
    assert Enum.any?(stored.achievements, &(&1.achievement_id == 4127 and &1.date_completed))
    assert Enum.any?(stored.titles, &(&1.title_id == 159 and not &1.revoked))

    drain_and_check()
  end

  # Report: a Dominion soldier (faction 170) paid Galeras and Whitevale at once, wherever it stood.
  test "a kill pays the reputation of the zone the creature stands in, and no other", %{
    zone: zone,
    world_id: w
  } do
    guid = join(zone, w, fake_connection())

    kill = fn area_id ->
      soldier = spawn_creature(w, @target, @position, 30, 170)

      :ok =
        Instance.update_creature(zone, soldier, fn c ->
          put_in(c, [:spawn_def, :area_id], area_id)
        end)

      {:ok, :killed, _} = CreatureManager.damage_creature(w, soldier, guid, 30)
    end

    # 121 Eastern Galeras: OPERATION: Galeras (261), not The Whitevale Frontier (905)
    kill.(121)
    assert %{faction_id: 261, value: 5.0} = receive_packet(:server_reputation_update, 2_000)

    # 143 Central Whitevale
    kill.(143)
    assert %{faction_id: 905, value: 5.0} = receive_packet(:server_reputation_update, 2_000)

    # 122 Thayd: nothing. A spawn with no zone of its own counts for the killer's: 29 Galeras.
    kill.(122)
    Instance.update_entity(zone, guid, &%{&1 | zone_id: 29})
    kill.(0)
    assert %{faction_id: 261, value: 5.0} = receive_packet(:server_reputation_update, 2_000)

    {:ok, state} = sync(@character_id)
    assert state.reputation == %{261 => 10.0, 905 => 5.0}
  end

  test "an active title is shown to everyone in the zone", %{zone: zone, world_id: w} do
    conn = fake_connection()
    guid = join(zone, w, conn)
    other_conn = fake_connection()
    other = join(zone, w, other_conn, @other_character_id)

    # drain the entity introductions
    drain_and_check()

    assert :ok = Progress.command(@character_id, {:grant_title, 159})
    assert %{title_id: 159} = receive_packet(:server_title_update)

    assert :ok = Progress.command(@character_id, {:set_active_title, 159})
    assert %{guid: ^guid, title: 159} = receive_packet(:server_title_set)
    # the other player sees it too
    assert_receive {:sent, :server_title_set, data}, 1_000
    assert %{guid: ^guid, title: 159} = decode(:server_title_set, data)
    assert MemoryStore.load(@character_id).active_title == 159

    # a title the player does not own is refused
    assert {:error, :not_owned} = Progress.command(@character_id, {:set_active_title, 160})
    refute_receive {:sent, :server_title_set, _}, 200

    drain_and_check()
    _ = other
  end

  test "a quest turn-in raises reputation, ticks the quest achievements and counts credits", %{zone: zone, world_id: w} do
    conn = fake_connection()
    spawn_creature(w, @giver, @position, 1000, 171)
    spawn_creature(w, @receiver, @position, 1000, 171)
    guid = join(zone, w, conn)

    Instance.quest_accept(zone, guid, @quest)
    assert %{quest_id: @quest, state: 1} = receive_packet(:server_quest_state_change, 5_000)

    # the objective: kill Creature2 18902 once
    target = spawn_creature(w, @target, @position, 30)
    {:ok, :killed, _} = CreatureManager.damage_creature(w, target, guid, 30)
    assert %{quest_id: @quest, state: 2} = receive_packet(:server_quest_state_change, 2_000)

    Instance.quest_complete(zone, guid, @quest, 0, false)

    # difficulty 2 (x0.5) of conLevel 6's 376 base: 188 reputation
    assert %{faction_id: @algoroc, value: 188.0} = receive_packet(:server_reputation_update, 2_000)
    assert %{quest_id: @quest, state: 3} = receive_packet(:server_quest_state_change)

    # Quest Finder: Algoroc (3529): this quest is one of its 27 rows
    assert %{completed: false, data0: 1, data1: 0} = achievement_update(3529)
    row = Enum.find(BezgelorData.Store.get_achievement_checklists(3529), &(&1.objectId == @quest))
    # The client counts quests. The tracker and store keep the individual bits for duplicate detection.
    bits = Bitwise.bsl(1, row.bit)
    {:ok, state} = sync(@character_id)
    assert %{data0: ^bits, data1: 0} = state.achievements.rows[3529]
    assert state.reputation[@algoroc] == 188.0

    stored = MemoryStore.load(@character_id)
    assert %{data0: ^bits, data1: 0} = Enum.find(stored.achievements, &(&1.achievement_id == 3529))
    assert stored.reputations[@algoroc] == 188.0

    drain_and_check()
  end

  test "events with no tracker are dropped without a fuss", %{zone: _zone} do
    handler = {:handler, self()}
    :telemetry.attach(handler, [:bezgelor, :progress, :dropped], fn _, m, meta, pid -> send(pid, {:dropped, m, meta}) end, self())
    on_exit(fn -> :telemetry.detach(handler) end)

    assert :ok = Progress.publish(999_999, {:kill, 1, 0})
    assert_receive {:dropped, %{count: 1}, %{kind: :kill}}
    assert :ok = Progress.publish(nil, {:kill, 1, 0})
  end
end
