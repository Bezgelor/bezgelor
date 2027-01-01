defmodule BezgelorWorld.Zone.BlueHorizonMuseumTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{InstanceSupervisor, PlayerQuests}

  setup_all do
    instance = 830_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(51, instance, %{id: 51, scripts: []})
    on_exit(fn -> InstanceSupervisor.stop_instance(51, instance) end)
    # Wait for the entire Thayd instance to index its captured and designed spawns.
    _ = :sys.get_state(pid, 60_000)
    {:ok, zone: {51, instance}}
  end

  for {quest_id, pedestal_id, exhibit_id, display_id, position} <- [
        {9136, 53_739, 53_740, 30_283, {4253.442, -664.3877, -1661.673}},
        {9137, 53_756, 53_757, 24_323, {4262.248, -664.3877, -1658.131}}
      ] do
    test "quest #{quest_id} replaces only that player's used museum pedestal", %{zone: zone} do
      quest_id = unquote(quest_id)
      pedestal_id = unquote(pedestal_id)
      exhibit_id = unquote(exhibit_id)
      display_id = unquote(display_id)
      position = unquote(Macro.escape(position))
      id = 75_000 + System.unique_integer([:positive])
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: quest_id,
        state: QuestLog.state(:accepted),
        flags: 2,
        objectives: [0],
        reset: nil
      })

      conn = connection()
      visitor_conn = connection()

      on_exit(fn ->
        CreatureViewers.remove_all(conn)
        CreatureViewers.remove_all(visitor_conn)
      end)

      player = enter(zone, conn, id: id, position: position, character: [level: 17])
      visitor_id = id + 1_000_000
      on_exit(fn -> MemoryStore.reset(visitor_id) end)

      visitor =
        enter(zone, visitor_conn, id: visitor_id, position: position, character: [level: 17])

      [pedestal] = creatures_of(zone, pedestal_id, position, 2.0)
      pedestal_guid = pedestal.entity.guid
      hidden_before = Instance.hidden_units(zone, player)
      refute MapSet.member?(hidden_before, pedestal_guid)
      # The fake connections do not send the initial world view.
      CreatureViewers.add(pedestal_guid, conn)
      CreatureViewers.add(pedestal_guid, visitor_conn)

      Instance.activate_unit(zone, player, pedestal_guid, :cast, 1)
      assert eventually(fn -> quest_state(id, quest_id) == QuestLog.state(:achieved) end, 10_000)
      assert MapSet.member?(Instance.hidden_units(zone, player), pedestal_guid)

      assert [exhibit] = creatures_of(zone, exhibit_id, position, 2.0)
      exhibit_guid = exhibit.entity.guid
      assert exhibit.entity.display_info == display_id
      assert MapSet.member?(hidden_before, exhibit_guid)
      refute MapSet.member?(Instance.hidden_units(zone, player), exhibit_guid)
      assert_receive {:connection_message, {:unhide_creature, ^exhibit_guid}}, 1_000

      assert_receive {:sent, :server_entity_create, <<^exhibit_guid::little-32, _::binary>>, :ok},
                     3_000

      assert_receive {:sent, :server_entity_destroy, <<^pedestal_guid::little-32, _::binary>>,
                      :ok}

      assert conn in CreatureViewers.viewers(exhibit_guid)
      refute visitor_conn in CreatureViewers.viewers(exhibit_guid)
      refute conn in CreatureViewers.viewers(pedestal_guid)
      assert visitor_conn in CreatureViewers.viewers(pedestal_guid)

      visitor_hidden = Instance.hidden_units(zone, visitor)
      refute MapSet.member?(visitor_hidden, pedestal_guid)
      assert MapSet.member?(visitor_hidden, exhibit_guid)

      Instance.quest_complete(zone, player, quest_id, 0, false)
      assert eventually(fn -> quest_state(id, quest_id) == QuestLog.state(:completed) end, 10_000)
      Instance.leave(zone, player)

      player = enter(zone, connection(), id: id, position: position, character: [level: 17])
      hidden = Instance.hidden_units(zone, player)
      assert MapSet.member?(hidden, pedestal_guid)
      refute MapSet.member?(hidden, exhibit_guid)

      Instance.leave(zone, player)
      Instance.leave(zone, visitor)
    end
  end

  # Creature2 53877 is drawn as a test tube by its action set, and 53853 as the squirg alone.
  test "the squirg of quest 9145 stands in its tube, which stays for who has used it", %{
    zone: zone
  } do
    position = {4277.57, -664.3878, -1652.095}
    id = 75_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: 9145,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: [0],
      reset: nil
    })

    conn = connection()
    on_exit(fn -> CreatureViewers.remove_all(conn) end)
    player = enter(zone, conn, id: id, position: position, character: [level: 41])

    [tube] = creatures_of(zone, 53_877, position, 2.0)
    [squirg] = creatures_of(zone, 53_853, position, 2.0)
    tube_guid = tube.entity.guid
    squirg_guid = squirg.entity.guid
    hidden = Instance.hidden_units(zone, player)
    refute MapSet.member?(hidden, tube_guid)
    assert MapSet.member?(hidden, squirg_guid)

    Instance.activate_unit(zone, player, tube_guid, :cast, 1)
    assert eventually(fn -> quest_state(id, 9145) == QuestLog.state(:achieved) end, 10_000)
    refute MapSet.member?(Instance.hidden_units(zone, player), squirg_guid)

    # (a used unit goes once the visual of its spell has played)
    refute eventually(
             fn -> MapSet.member?(Instance.hidden_units(zone, player), tube_guid) end,
             5_000
           ),
           "the squirg stands there without its tube"

    Instance.quest_complete(zone, player, 9145, 0, false)
    assert eventually(fn -> quest_state(id, 9145) == QuestLog.state(:completed) end, 10_000)
    Instance.leave(zone, player)

    player = enter(zone, connection(), id: id, position: position, character: [level: 41])
    hidden = Instance.hidden_units(zone, player)
    refute MapSet.member?(hidden, tube_guid)
    refute MapSet.member?(hidden, squirg_guid)
    Instance.leave(zone, player)
  end

  # Creature2ActionSet 3035: "PRP_GeneticArchives_TesttubeStrain_000.m3 [Inf]".
  test "of the 16 relics only those shown in a test tube keep what they are put in" do
    relics =
      for {_world, spawns} <- BezgelorWorld.DesignedSpawns.all(),
          %{switch: :museum_displays, quest_id: quest_id} <- spawns do
        {:ok, %{objectives: [%{data: unit}]}} = BezgelorWorld.Quest.Info.get(quest_id)
        unit
      end

    assert length(relics) == 16

    for unit <- relics do
      {:ok, row} = BezgelorData.Store.get_creature_full(unit)
      tube? = row[:creature2ActionSetId] == 3035
      assert PlayerQuests.kept_when_used?(unit) == tube?, "relic unit #{unit}"
    end
  end

  defp quest_state(id, quest_id), do: get_in(MemoryStore.dump(id), [:quests, quest_id, :state])
end
