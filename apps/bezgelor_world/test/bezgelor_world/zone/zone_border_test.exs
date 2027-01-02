defmodule BezgelorWorld.Zone.ZoneBorderTest do
  @moduledoc """
  GitHub #1676: who climbs over the mountains out of a starting zone gets into the neighbour's ground, which is empty in
  this world, and had no way on but `/c stuck` (`BezgelorWorld.ZoneBorder`, `BezgelorWorld.Zone.BorderHooks`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.ServerMessages
  alias BezgelorWorld.Zone.BorderHooks
  alias BezgelorWorld.ZoneBorder

  @northern_wilds 426
  # WorldZones: Northern Wilds and its largest part (its name too), Algoroc beside it, Olyssia beside Levian Bay
  @home 35
  @inside 590
  @algoroc 13
  @olyssia 3030
  # In Algoroc's Annihilator Silo 14, 1.2 km from the edge of Northern Wilds.
  @silo {4291.0, -934.0, -3734.0}
  @camp {4139.0, -739.0, -5450.0}

  setup do
    before = Application.get_env(:bezgelor_world, :zone_border, [])
    Application.put_env(:bezgelor_world, :zone_border, wait_ms: 600, again_ms: 200)
    on_exit(fn -> Application.put_env(:bezgelor_world, :zone_border, before) end)
  end

  defp climb_out do
    zone =
      start_zone(
        world_id: @northern_wilds,
        instance_id: 816_760 + System.unique_integer([:positive]),
        load_timeout: 120_000
      )

    guid = enter(zone, connection(), position: @silo, character: [level: 3, faction_id: 167])
    {zone, guid}
  end

  # The system messages the player gets within `ms`.
  defp told(ms) do
    for {:server_chat, data} <- collect_packets_for(ms),
        do: ServerMessages.decode(:server_chat, data).text
  end

  test "who leaves Northern Wilds is warned, and taken back to one of its Holo-Crypts" do
    {zone, guid} = climb_out()
    collect_packets_for(300)
    Instance.zone_entered(zone, guid, @algoroc)

    assert Enum.any?(told(300), &(&1 =~ "You are leaving Northern Wilds"))
    refute_received {:teleport_to, _}

    assert_receive {:teleport_to, %{world_id: @northern_wilds, position: back}}, 3_000
    refute ZoneBorder.outside?(@northern_wilds, @algoroc, back)
  end

  test "another part of the neighbour's ground starts no second wait" do
    {zone, guid} = climb_out()
    Instance.zone_entered(zone, guid, @algoroc)
    Instance.zone_entered(zone, guid, 1886)
    assert_receive {:teleport_to, _}, 3_000
    refute_receive {:teleport_to, _}, 1_200
  end

  test "who turns back in time stays where they are" do
    {zone, guid} = climb_out()
    Instance.zone_entered(zone, guid, @algoroc)
    Instance.zone_entered(zone, guid, @inside)
    refute_receive {:teleport_to, _}, 1_500
  end

  test "who came back to the zone's own ground as the wait ends is not moved" do
    {zone, guid} = climb_out()
    Instance.zone_entered(zone, guid, @algoroc)
    Instance.player_moved(zone, guid, @camp, nil)
    refute_receive {:teleport_to, _}, 1_500
  end

  test "nobody is taken out of a fight" do
    {zone, guid} = climb_out()
    Instance.zone_entered(zone, guid, @algoroc)
    {world, instance} = zone
    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    # (the wait ends in the same step as the fight is there: the zone itself ends a fight that nobody hits in)
    :sys.replace_state(pid, fn %{players_in_combat: fighting} = s ->
      token = s.player_info[guid].border
      s = BorderHooks.due(%{s | players_in_combat: MapSet.put(fighting, guid)}, guid, token)
      # (a player who is taken back has no wait any more)
      assert is_reference(s.player_info[guid][:border]) and s.player_info[guid].border != token
      %{s | players_in_combat: fighting}
    end)

    assert_receive {:teleport_to, _}, 3_000
  end

  test "every unit and every own place of the four starting zones is inside" do
    for world <- [426, 870, 990, 1387] do
      for l <- Store.get_world_locations_for_world(world),
          l.worldZoneId not in [0, @algoroc, 1886, 2141, 3027] do
        at = {l.position0, l.position1, l.position2}

        refute ZoneBorder.outside?(world, l.worldZoneId, at),
               "#{world}: a place at #{inspect(at)}"
      end

      {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(world)
      assert length(spawns) > 500

      for s <- spawns do
        at = if is_list(s.position), do: List.to_tuple(s.position), else: s.position
        refute ZoneBorder.outside?(world, s.area_id, at), "#{world}: a unit at #{inspect(at)}"
      end
    end
  end

  test "the two places of Levian Bay under Olyssia's ground are inside, the open sea is not" do
    # Engineering Sublevel Theta (WorldLocation2 20018) and Security Hub Sigma (19971)
    refute ZoneBorder.outside?(1387, @olyssia, {-1906.0, -972.0, -6252.0})
    refute ZoneBorder.outside?(1387, @olyssia, {-1603.0, -1062.0, -5890.0})
    assert ZoneBorder.outside?(1387, @olyssia, {-900.0, -900.0, -5890.0})
  end

  test "no other world has such a border" do
    assert ZoneBorder.home(@northern_wilds) == @home

    for world <- [22, 51, 1061, 3460] do
      assert ZoneBorder.home(world) == nil
      refute ZoneBorder.outside?(world, @algoroc, @silo)
    end
  end
end
