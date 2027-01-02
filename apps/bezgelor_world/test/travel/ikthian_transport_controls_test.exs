defmodule BezgelorWorld.Travel.IkthianTransportControlsTest do
  @moduledoc """
  The Ikthian Transport Controls (34958) on the way to the Diluvian Depths (Eastern Ellevar, world 22; GitHub #3716): one
  below and one at the cave. A player on "Dead End" (6635) sees 30844 below in its place, whose use is the quest's last
  step and carries nobody before it. Using one sends the player to the other end on an Ikthian disc: 36693 along the client's
  Spline2 10535 up, 36696 along 10536 down. No quest step asks for it, so everybody who sees the controls may use them.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.VehicleRoutes

  @moduletag timeout: 120_000

  @controls 34_958
  @quest_controls 30_844
  @dead_end 6635
  @below {-1124.975, -739.4112, -3566.684}
  @cave {-966.9274, -641.202, -3436.564}

  setup_all do
    {:ok,
     zone: start_zone(world_id: 22, instance_id: 840_000 + System.unique_integer([:positive]))}
  end

  for {name, from, to, disc, spline} <- [
        {"below", @below, @cave, 36_693, 10_535},
        {"at the cave", @cave, @below, 36_696, 10_536}
      ] do
    test "the controls #{name} send the player to the other end", %{zone: zone} do
      from = unquote(Macro.escape(from))
      {x, y, z} = from
      near = {x + 1.5, y, z}
      guid = enter(zone, connection(), position: near, character: [level: 25], health: 1_000)
      [%{entity: %{guid: controls}}] = creatures_of(zone, @controls, from, 1.0)
      Instance.player_moved(zone, guid, near, {Telegraph.angle_to(near, from), 0.0, 0.0})
      _ = collect_packets(300)

      # The controls' own 2 s cast, then the ride.
      Instance.activate_unit(zone, guid, controls, :cast, 7)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 5_000

      assert %{creature_id: unquote(disc), kind: :quest_vehicle} = flight.vehicle
      assert [%{spline_id: unquote(spline), cycle_ms: ms}] = flight.splines
      # (the nodes' own times)
      assert round(ms / 1000) in 11..12

      # Set down on the ground, nearer to the other controls than to these.
      {dx, dy, dz} = flight.destination.position
      {tx, ty, tz} = unquote(Macro.escape(to))
      assert_in_delta dy, ty, 5.0
      assert :math.sqrt((dx - tx) ** 2 + (dz - tz) ** 2) < 52.0
    end
  end

  test "a player on Dead End does its last step at the quest's own controls and is carried up", %{
    zone: zone
  } do
    [%{entity: %{guid: controls, position: {x, y, z} = at}}] =
      creatures_of(zone, @quest_controls, @below, 5.0)

    near = {x + 1.5, y, z}
    guid = enter(zone, connection(), position: near, character: [level: 25], health: 1_000)
    {:ok, _} = Instance.quest_command(zone, guid, {:add, @dead_end})
    Instance.player_moved(zone, guid, near, {Telegraph.angle_to(near, at), 0.0, 0.0})
    _ = collect_packets(300)

    # With enemies left there are no controls at the cave for the way back: nobody is carried up.
    Instance.activate_unit(zone, guid, controls, :cast, 7)
    refute_receive {:connection_message, {:vehicle_route, _}}, 4_000

    {:ok, _} = Instance.quest_command(zone, guid, {:step, @dead_end, 1})
    refute achieved?(zone, guid)
    Instance.activate_unit(zone, guid, controls, :cast, 8)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 5_000
    assert %{vehicle: %{creature_id: 36_693}, splines: [%{spline_id: 10_535}]} = flight
    # (the controls at the cave are hidden while the quest is accepted, prerequisite 13181, and not any more)
    assert achieved?(zone, guid)
  end

  defp achieved?({world_id, instance_id}, guid) do
    state = :sys.get_state(Instance.via_tuple(world_id, instance_id))
    QuestLog.quest_state(state.player_info[guid].quests, @dead_end) == QuestLog.state(:achieved)
  end

  test "each copy of the controls has the disc that starts beside it, another place none of its own" do
    assert {:ok, %{creature_id: 36_693}} = VehicleRoutes.boarded_from(@controls, 22, @below)
    assert {:ok, %{creature_id: 36_693}} = VehicleRoutes.boarded_from(@quest_controls, 22, @below)
    assert {:ok, %{creature_id: 36_696}} = VehicleRoutes.boarded_from(@controls, 22, @cave)
    assert :error = VehicleRoutes.boarded_from(@controls, 51, @below)
  end
end
