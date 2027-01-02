defmodule BezgelorWorld.Scripts.SettlerRepairsTest do
  @moduledoc """
  Issue 993: a Settler's use of a Broken Banner (26306, 26293) or a Broken Scanbot (26320) "casts,
  then nothing happens". A Settler now repairs it (`BezgelorWorld.Scripts.SettlerRepairs`).
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag :no_client_data
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.SettlerRepairs
  alias BezgelorWorld.Zone.Instance

  # Report 1560 (Northern Wilds, Settler's Reach): the captured Broken Banner Exile there.
  @banner {4381.865, -750.2659, -5678.69}
  @beside {4380.1, -750.5, -5679.6}
  @broken 26_306
  @repaired 26_305
  @settler 1
  @soldier 0

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 426,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, SettlerRepairs, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  defp at_banner(zone, creature_id), do: creatures_of(zone, creature_id, @banner, 1.0)

  @tag skip: @needs_client_data
  test "a Settler repairs the Broken Banner: the Exile Banner stands in its place, then the broken one comes back",
       %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [active_path: @settler],
        health: 10_000
      )

    collect_packets(200)
    assert [%{entity: %{guid: unit}}] = at_banner(zone, @broken)

    Instance.activate_unit(zone, guid, unit)

    assert eventually(fn -> at_banner(zone, @repaired) != [] end, 3_000)
    assert at_banner(zone, @broken) == []
    # The Exile Banner is captured as SimpleCollidable (32), as its CreationTypeEnum 20 says.
    assert [%{spawn_def: %{entity_type: 32}}] = at_banner(zone, @repaired)

    trigger(zone, "SettlerRepairs", :on_timer, [
      {:back, 1},
      %{creature_id: @broken, position: @banner, yaw: 1.603206}
    ])

    assert eventually(fn -> at_banner(zone, @broken) != [] end, 3_000)
    assert at_banner(zone, @repaired) == []
  end

  @tag skip: @needs_client_data
  test "a player of another path does not repair it", %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [active_path: @soldier],
        health: 10_000
      )

    collect_packets(200)
    assert [%{entity: %{guid: unit}}] = at_banner(zone, @broken)

    Instance.activate_unit(zone, guid, unit)
    collect_packets(500)

    assert [_] = at_banner(zone, @broken)
    assert at_banner(zone, @repaired) == []
  end

  # Issue 3304: "the units remain in their dormant state instead of being built", creature 31442,
  # Celestion, Sylvan Glade. The captured Flower Bed nearest to the place of the report.
  @bed {2880.013, -929.5934, -2348.068}

  @tag skip: @needs_client_data
  test "a Settler plants seeds in a Flower Bed: Purple Pine Flowers stand in its place", %{id: id} do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, SettlerRepairs, nil}]
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: {2878.5, -929.6, -2347.2},
        character: [active_path: @settler],
        health: 10_000
      )

    collect_packets(200)
    assert [%{entity: %{guid: unit}}] = creatures_of(zone, 31_442, @bed, 1.0)

    Instance.activate_unit(zone, guid, unit)

    assert eventually(fn -> creatures_of(zone, 31_443, @bed, 1.0) != [] end, 3_000)
    assert creatures_of(zone, 31_442, @bed, 1.0) == []
  end

  test "the Flower Bed has a planted form" do
    assert SettlerRepairs.pairs()[31_442] == 31_443
  end

  # The zone stops another path's use before the script hears it; the script's own rule is checked here.
  test "the script repairs only for a Settler" do
    unit = %{guid: 1, creature_id: @broken, position: @banner, rotation: {0.0, 0.0, 0.0}}

    for path <- [0, 2, 3] do
      assert :ok ==
               SettlerRepairs.on_activate(
                 %{type: :player, path: path, name: "P"},
                 unit,
                 :activate,
                 nil
               )
    end
  end

  @tag skip: @needs_client_data
  test "every pair is a Settler object with the Activate spell and a repaired form" do
    pairs = SettlerRepairs.pairs()
    # the objects reported on the issue: Broken Banner Exile and Dominion, Broken Science Bot
    for id <- [26_306, 26_293, 26_320], do: assert(Map.has_key?(pairs, id), "#{id} is repaired")

    for {broken, repaired} <- pairs do
      assert {:ok, b} = BezgelorData.get_creature(broken)
      assert {:ok, r} = BezgelorData.get_creature(repaired)
      assert hd(b.spells) == 1817, "#{broken} is used with Activate"
      assert b.description =~ "Settler", "#{broken} is a Settler object"
      assert r.description =~ "Settler", "#{repaired} is a Settler object"
    end

    # the fire pits have their own script
    refute Map.has_key?(pairs, 34_127) or Map.has_key?(pairs, 27_391)
  end

  test "the script is bound to every world with a captured broken object" do
    for world <- [22, 51, 426, 870, 990, 1061, 1387] do
      assert {SettlerRepairs, nil} in BezgelorWorld.Script.Registry.lookup(:map, world)
    end

    assert SettlerRepairs.repaired_ms() == 600_000
  end
end
