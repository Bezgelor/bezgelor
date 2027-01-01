defmodule BezgelorWorld.DustStalkerTest do
  @moduledoc """
  The Dust Stalker (quest 4516, "Boss Xagg's Due"): the instance data, its doors, its spawns, and
  the script that counts arriving as entering WorldZone 950.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances, as: Data
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.DustStalker
  alias BezgelorWorld.Zone.{InstanceHooks, PortalPads}

  test "world 1138 is a valid micro instance that starts at WorldZone 950's exit location" do
    doc = Data.for_world(1138)
    assert doc["slug"] == "dust-stalker"
    assert Data.validate(doc) == []
    assert Rules.kind(1138) == :micro
    assert Rules.instanced?(1138)
    assert %{position: {x, _, z}, world_location_id: 12_400} = Data.start(doc)
    assert_in_delta x, 0.242, 0.001
    assert_in_delta z, 9.787, 0.001
  end

  test "the access panel leads in without a dialog and the exit panel leads out" do
    assert {:ok, %{direction: :enter, world_id: 1138, dialog: false, creature_id: 16_670}} =
             Instances.portal(16_670)

    assert {:ok, %{direction: :exit}} = Instances.portal(23_758)
  end

  test "both panels are clicked, not walked into" do
    assert PortalPads.clickable_portal?(16_670)
    assert PortalPads.clickable_portal?(23_758)
    refute PortalPads.walk_in?(16_670)
    refute PortalPads.clickable_portal?(16_733)
    refute PortalPads.clickable_portal?(16_707)
  end

  test "the ship holds the quest's units, each at its objective's marker" do
    defs = InstanceHooks.spawn_defs(Data.for_world(1138), :normal)
    by_id = Map.new(defs, &{&1.creature_id, &1})
    assert Map.keys(by_id) |> Enum.sort() == [16_707, 16_733, 23_758]

    # QuestObjective 6189 (kill 16707) at WorldLocation2 17584, 7637 (use 16733) at 17585.
    assert [_, _, z] = by_id[16_707].position
    assert_in_delta z, 243.28, 0.01
    assert [_, _, z] = by_id[16_733].position
    assert_in_delta z, 258.96, 0.01
    assert by_id[16_707].faction1 == 771
    assert by_id[16_733].entity_type == 32
  end

  # The bridge console hung at its marker, on a ledge over the deck, with its back to the player; the exit panel, a wall
  # monitor, lay on the floor in the middle of the room.
  test "the bridge console stands on the deck facing the way in, the exit panel hangs on the hull" do
    doc = Data.for_world(1138)
    by_id = Map.new(InstanceHooks.spawn_defs(doc, :normal), &{&1.creature_id, &1})
    [_, deck, _] = by_id[16_707].position

    console = by_id[16_733]
    [_, y, z] = console.position
    # (the bow step is 0.22 over the deck)
    assert_in_delta y, deck, 0.25
    # (yaw 0 looks toward smaller z, where the entry is)
    assert hd(console.rotation) == 0

    %{position: {_, floor, entry_z}} = Data.start(doc)
    assert entry_z < z

    panel = by_id[23_758]
    [x, y, _] = panel.position
    assert_in_delta y - floor, 2.1, 0.2
    # (the rib's face; a quarter turn looks toward smaller x, into the room, and leans back as the rib does)
    assert_in_delta x, 6.72, 0.05
    [yaw, pitch, _] = panel.rotation
    assert_in_delta yaw, :math.pi() / 2, 0.001
    assert pitch < 0
    assert panel.keep_height
  end

  describe "in the zone" do
    setup do
      MemoryStore.reset(7701)
      on_exit(fn -> MemoryStore.reset(7701) end)
      {:ok, zone: start_zone(scripts: [{:map, :all, DustStalker, nil}])}
    end

    test "arriving credits 'Enter the Dust Stalker' (EnterZone 950)", %{zone: zone} do
      MemoryStore.save_quest(7701, %{
        id: 4516,
        state: 1,
        flags: 0,
        objectives: [0, 0, 0, 0, 0],
        reset: nil
      })

      enter(zone, connection(), position: {0.242, 0.083, 9.787}, character: %{level: 16})

      assert_receive {:sent, :server_quest_objective_update, data, _}, 3_000
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, index, _} = PacketReader.read_uint32(r)
      assert quest_id == 4516 and index == 0
    end
  end
end
