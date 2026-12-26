defmodule BezgelorWorld.Scripts.GardenGateTest do
  @moduledoc """
  Player report 3967: the Garden Gate of Thayd's Arborian Gardens (Creature2 47494, entity type 4, on the map prop
  2966615) does not open. It was never spawned, so the client kept its own shut prop. It is now spawned from the
  captured data, shut, and opens when its own activation (spell 4534) succeeds (`BezgelorWorld.Scripts.GardenGate`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.GardenGate

  @gate 47_494
  @at {3689.381, -845.6207, -1956.435}
  # where the player of the report stood, 6 m from the gate
  @beside {3686.1, -845.2, -1961.6}

  setup do
    id = 72_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 802_000 + System.unique_integer([:positive]),
        scripts: [{:creature, [@gate], GardenGate, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  defp open?(zone, gate), do: Instance.get_creature(zone, gate)[:door_open] == true

  defp gate(zone) do
    assert [%{entity: %{guid: guid}} = unit] = creatures_of(zone, @gate, @at, 1.0)
    {guid, unit}
  end

  test "the gate stands shut, as a door on its prop", %{zone: zone} do
    {guid, unit} = gate(zone)
    refute open?(zone, guid)
    create = ServerEntityCreate.from_creature(unit)
    assert create.entity_type == ServerEntityCreate.door_type()
    assert create.active_prop_id == 2_966_615
  end

  test "using the gate from where the player stood opens it, and its timer shuts it again", %{
    id: id,
    zone: zone
  } do
    guid = enter(zone, connection(), id: id, position: @beside, health: 10_000)
    collect_packets(200)
    {gate, _} = gate(zone)

    Instance.activate_unit(zone, guid, gate)
    assert eventually(fn -> open?(zone, gate) end, 5_000)

    # A timer made for an earlier use finds a newer one and does nothing.
    trigger(zone, "GardenGate", :on_timer, [:close, 0])
    Process.sleep(300)
    assert open?(zone, gate)

    trigger(zone, "GardenGate", :on_timer, [:close, 1])
    assert eventually(fn -> not open?(zone, gate) end, 3_000)

    # it opens again the same way
    Instance.activate_unit(zone, guid, gate)
    assert eventually(fn -> open?(zone, gate) end, 5_000)
  end

  test "the script is bound to the gate" do
    assert {GardenGate, nil} in BezgelorWorld.Script.Registry.lookup(:creature, @gate)
  end
end
