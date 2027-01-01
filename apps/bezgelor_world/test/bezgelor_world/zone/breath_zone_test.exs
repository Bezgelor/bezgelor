defmodule BezgelorWorld.Zone.BreathZoneTest do
  @moduledoc """
  Breath under water in a real zone instance: the client's SetMode reaches the zone
  (`Instance.player_mode/3`), the zone's own tick steps the meter, and an empty one takes health
  through the zone's damage pipeline.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase
  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorWorld.Zone.Instance

  setup do
    {zone, _world_id} = start_zone(953_000)
    {:ok, zone: zone}
  end

  defp info(zone, guid),
    do: :sys.get_state(Instance.via_tuple(elem(zone, 0), 1)).player_info[guid]

  defp empty_meter(zone, guid) do
    :sys.replace_state(Instance.via_tuple(elem(zone, 0), 1), fn state ->
      put_in(state.player_info[guid][:breath], 0.0)
    end)
  end

  # The masks of the player's health updates so far: unit id (32), health (32), mask (18 bits).
  defp health_update_masks(id) do
    receive do
      {:sent, ^id, :server_player_health_update, payload} ->
        r = BezgelorProtocol.PacketReader.new(payload)
        {:ok, _unit, r} = BezgelorProtocol.PacketReader.read_uint32(r)
        {:ok, _health, r} = BezgelorProtocol.PacketReader.read_uint32(r)
        {:ok, mask, _r} = BezgelorProtocol.PacketReader.read_bits(r, 18)
        [mask | health_update_masks(id)]
    after
      0 -> []
    end
  end

  test "a swimmer's meter runs down on the zone's tick and the client is told", %{zone: zone} do
    guid = enter_player(zone, 1, health: 1_000)
    Instance.player_mode(zone, guid, 1)

    wait_until(fn -> (info(zone, guid)[:breath] || 100.0) < 100.0 end, 6_000)
    assert_receive {:sent, 1, :server_entity_stat_update_float, _}, 6_000
  end

  test "an empty meter takes health with the Suffocate flag; coming out of the water stops it",
       %{zone: zone} do
    guid = enter_player(zone, 2, health: 1_000)

    # The zone sets a player's health by their level, whatever they enter with.
    full = player(zone, guid).health

    # In the water first, then the empty meter: a tick between the two the other way round finds an
    # empty meter on dry land, fills it by a step, and the swimmer has air for half a minute.
    Instance.player_mode(zone, guid, 1)
    empty_meter(zone, guid)
    wait_until(fn -> player(zone, guid).health < full end, 6_000)

    wait_until(
      fn ->
        Process.put(:masks, (Process.get(:masks) || []) ++ health_update_masks(2))
        0x200 in Process.get(:masks)
      end,
      6_000
    )

    Instance.player_mode(zone, guid, 0)
    # It fills again from empty (25 points every 2 s).
    wait_until(fn -> (info(zone, guid)[:breath] || 100.0) > 0.0 end, 6_000)

    # From here on: no more health updates with the Suffocate flag. The health itself may rise, the
    # zone heals a player out of combat every 250 ms.
    health = player(zone, guid).health
    _ = health_update_masks(2)
    Process.sleep(1_500)
    refute 0x200 in health_update_masks(2)
    assert player(zone, guid).health >= health
  end

  test "a player who never swims has no breath state", %{zone: zone} do
    guid = enter_player(zone, 3, health: 1_000)
    Process.sleep(1_500)
    refute Map.has_key?(info(zone, guid), :breath)
    refute Map.has_key?(info(zone, guid), :swim)
  end
end
