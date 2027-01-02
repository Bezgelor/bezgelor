defmodule BezgelorWorld.Zone.BlueHorizonMuseumTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.InstanceSupervisor

  setup_all do
    instance = 830_000 + System.unique_integer([:positive])

    # The Blue Horizon Museum (Thayd, 51) and the New Imperial Museum of Illium (22).
    for world <- [51, 22] do
      {:ok, pid} = InstanceSupervisor.start_instance(world, instance, %{id: world, scripts: []})
      on_exit(fn -> InstanceSupervisor.stop_instance(world, instance) end)
      # Wait for the entire instance to index its captured and designed spawns.
      _ = :sys.get_state(pid, 60_000)
    end

    {:ok, instance: instance}
  end

  for {world, faction, quest_id, pedestal_id, exhibit_id, display_id, position} <- [
        {51, 167, 9136, 53_739, 53_740, 30_283, {4253.442, -664.3877, -1661.673}},
        {51, 167, 9137, 53_756, 53_757, 24_323, {4262.248, -664.3877, -1658.131}},
        {51, 167, 9093, 53_434, 53_570, 28_700, {4297.036, -664.388, -1644.322}},
        {22, 166, 9092, 53_610, 53_612, 24_324, {-3372.154, -1033.205, -1673.113}}
      ] do
    test "quest #{quest_id} replaces only that player's used museum pedestal", %{
      instance: instance
    } do
      zone = {unquote(world), instance}
      character = [level: 17, faction_id: unquote(faction)]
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

      player = enter(zone, conn, id: id, position: position, character: character)
      visitor_id = id + 1_000_000
      on_exit(fn -> MemoryStore.reset(visitor_id) end)

      visitor =
        enter(zone, visitor_conn, id: visitor_id, position: position, character: character)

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

      player = enter(zone, connection(), id: id, position: position, character: character)
      hidden = Instance.hidden_units(zone, player)
      assert MapSet.member?(hidden, pedestal_guid)
      refute MapSet.member?(hidden, exhibit_guid)

      Instance.leave(zone, player)
      Instance.leave(zone, visitor)
    end
  end

  defp quest_state(id, quest_id), do: get_in(MemoryStore.dump(id), [:quests, quest_id, :state])
end
