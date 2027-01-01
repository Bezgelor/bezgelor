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

  # Issue 993: an Unbuilt Barricade at Tremor Ridge, Barricade Materials in the Crystal Shards, Construction Gear at the
  # Glitterfur Caravan, a Fallow Patch in Celestion and the Ruined Shrine of Malgrave ended their use and nothing changed.
  for {name, world, broken, built, at} <- [
        {"an Unbuilt Barricade", 51, 30_221, 31_601, {3552.8, -1026.7, -4504.2}},
        {"Barricade Materials", 51, 53_473, 53_472, {3626.504, -1071.22, -4332.869}},
        {"Construction Gear", 22, 30_187, 30_186, {-2668.8, -793.1, -3766.3}},
        {"a Fallow Patch", 51, 33_861, 33_864, {2683.186, -925.11, -2404.216}},
        {"the Ruined Shrine", 1061, 35_524, 35_525, {1589.414, -977.2618, 4201.65}}
      ] do
    @tag skip: @needs_client_data
    test "a Settler builds #{name}", %{id: id} do
      {broken, built, at} = {unquote(broken), unquote(built), unquote(Macro.escape(at))}
      {x, y, z} = at

      zone =
        start_zone(
          world_id: unquote(world),
          instance_id: 800_000 + System.unique_integer([:positive]),
          scripts: [{:map, :all, SettlerRepairs, nil}]
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: {x + 1.0, y + 0.1, z + 1.0},
          character: [active_path: @settler],
          health: 10_000
        )

      collect_packets(200)
      assert [%{entity: %{guid: unit}}] = creatures_of(zone, broken, at, 1.0)

      Instance.activate_unit(zone, guid, unit)

      assert eventually(fn -> creatures_of(zone, built, at, 1.0) != [] end, 3_000)
      assert creatures_of(zone, broken, at, 1.0) == []
    end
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
      # the barricades and the sandbags have instant spells of their own (70384, 70385)
      own = %{30_221 => 70_384, 53_473 => 70_384, 30_187 => 70_385}

      assert hd(b.spells) == Map.get(own, broken, 1817),
             "#{broken} is used with its activate spell"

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
