defmodule BezgelorWorld.Zone.SiblingPropUnitsTest do
  @moduledoc """
  The Scientist's "Scan Massive Skulls throughout Malgrave": the skull of Rattlebone Sands is under the map (player report,
  #3289). The captured unit there has no ActivePropId, as the other Massive Skulls (35261) have. Its own model is an empty
  box, and its place is the map skull's foot, 4 m under the sand. `tools/research/npe/prop_bindings.py`
  (`sibling_bindings`) binds it to the skull of the map, and with it the three other captured units with the same gap.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{ClientOracle, CreatureView}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate

  @skull 35_261

  # What the client is told about the unit.
  defp create(creature) do
    [{:server_entity_create, data} | _] = CreatureView.packets_for(creature)

    if ClientOracle.available?(),
      do: assert(ClientOracle.accepts?(:server_entity_create, data) == :ok)

    ServerEntityCreate.from_creature(creature)
  end

  defp unit_at(zone, creature_id, at) do
    case creatures_of(zone, creature_id, at, 1.0) do
      [unit] -> unit
      other -> flunk("#{length(other)} units #{creature_id} near #{inspect(at)}")
    end
  end

  test "Malgrave: every Massive Skull is a skull of the map, the one in Rattlebone Sands too" do
    zone = start_zone(world_id: 1061, instance_id: 752_000 + System.unique_integer([:positive]))

    assert create(unit_at(zone, @skull, {1856.669, -936.6918, 3656.994})).active_prop_id == 144_791
    # A captured one, for comparison.
    assert create(unit_at(zone, @skull, {2024.099, -936.3165, 3920.735})).active_prop_id == 114_340

    # The two Eldan Teleport Pads of Grimvault whose capture has no ActivePropId either.
    assert create(unit_at(zone, 64_946, {3980.711, -977.5615, -5079.671})).active_prop_id == 6_665_435
    assert create(unit_at(zone, 64_946, {4625.853, -942.8999, -4426.348})).active_prop_id == 6_665_523
  end

  test "Wilderrun: the Kel Ulgar Forge without an ActivePropId is its forge of the map" do
    zone = start_zone(world_id: 22, instance_id: 753_000 + System.unique_integer([:positive]))
    assert create(unit_at(zone, 38_061, {3265.0, -819.0723, -3975.261})).active_prop_id == 1_397_895
  end
end
