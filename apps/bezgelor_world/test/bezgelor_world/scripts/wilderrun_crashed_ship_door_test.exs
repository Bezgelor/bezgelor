defmodule BezgelorWorld.Scripts.WilderrunCrashedShipDoorTest do
  @moduledoc """
  GitHub #922 (player report 3253): in Wilderrun's Torine Hunting Grounds a Door Control Panel inside the crashed
  ship does nothing when used. The captured door (30039, entity type 4 on map prop 1238263) was never spawned, so
  the panel (30041) had nothing to open (`BezgelorWorld.Scripts.PanelDoors`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.PanelDoors

  @door 30_039
  @panel 30_041
  @door_at {2679.054, -662.1925, -2814.997}
  @panel_at {2685.735, -655.3585, -2820.867}
  # Where report 3253 was filed.
  @report_at {2688.9, -660.7, -2816.2}

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 870_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, PanelDoors, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  defp open?(zone, door), do: Instance.get_creature(zone, door)[:door_open] == true

  test "the door stands shut on its map prop; the panel opens it, and it closes again", %{id: id, zone: zone} do
    guid = enter(zone, connection(), id: id, position: @report_at, health: 100_000)
    collect_packets(200)

    assert [%{entity: %{guid: panel}}] = creatures_of(zone, @panel, @panel_at, 0.1)
    assert [%{entity: %{guid: door}} = unit] = creatures_of(zone, @door, @door_at, 3.0)
    assert unit.spawn_def[:active_prop_id] == 1_238_263
    refute open?(zone, door)

    Instance.activate_unit(zone, guid, panel)
    assert eventually(fn -> open?(zone, door) end, 5_000)

    trigger(zone, "PanelDoors", :on_timer, [{:close, door}, 1])
    assert eventually(fn -> not open?(zone, door) end, 3_000)
  end

  test "the script is bound to world 22 (Wilderrun's), with the designed time" do
    assert {PanelDoors, nil} in BezgelorWorld.Script.Registry.lookup(:map, 22)
    assert PanelDoors.open_ms() == 60_000
  end
end
