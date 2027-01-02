defmodule BezgelorWorld.Zone.ScanMarksTest do
  @moduledoc """
  A Scientist's scan targets are marked whether the scanbot is out or not.

  Two scans were reported as having nothing to scan while their units stood in the world: the Osiric Totems
  (53082) of "ANALYSIS: Totems of Osiric" (PathMission 3159, #2276) and the Iridescent Crystals (34077) of
  "ANALYSIS: Crystal Healing" (quests 7086 and 7092, #2458). The server marked a unit (scan info, then
  scannable) only while the player's scanbot was out. The client works out a unit's scan icon and its scan
  activation (WildStar64.exe 0x140570c90) from the path, the marks and the prerequisites and never asks for
  the scanbot, so a Scientist who had not summoned it yet saw no icon, and could not select a totem at all
  (uiFlags 0x80 with no AnimState prerequisite: the mouse pick skips it without a scan activation).

  Real data: the captured totems of world 51 and the crystals of the Northern Wastes (world 1658).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{CreatureViewers, Path}
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 300_000

  @scientist 2
  @soldier 0
  @exile 167
  @dominion 166

  @galeras 51
  @galeras_zone 29
  @totems_of_osiric 3159
  @osiric_totem 53_082
  @totem_info 716
  # A captured Osiric Totem's neighbourhood: where report 2898 stood on the Temple of Osiric plateau.
  @plateau {6644.4, -816.9, -2948.6}

  # Two open missions that want the same creatures. Algoroc (episode 41, Exile): 1978 with scan info 472 and
  # the survey 2138, which has none. Grimvault (zone 2067, episode 284, Exile): 2391 and 2392, 553 and 554.
  @algoroc_zone 13
  @surveyed 21_560
  @surveyed_info 472
  @surveyed_at {4522.3, -1100.2, -4148.4}
  @grimvault 1061
  @grimvault_zone 2067
  @wanted_twice 48_126
  @wanted_twice_infos [553, 554]
  @wanted_twice_at {1705.7, -973.9, -572.6}

  @wastes 1658
  @crystal 34_077
  @crystal_info 416
  @exile_healing 7086
  @dominion_healing 7092
  # Where report 3241 stood, 6 m from a crystal.
  @crystals_at {-28_600.2, -739.3, -29_180.3}

  setup do
    id = 79_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    Path.MemoryStore.reset(id)

    on_exit(fn ->
      MemoryStore.reset(id)
      Path.MemoryStore.reset(id)
    end)

    {:ok, id: id}
  end

  defp zone(world),
    do: start_zone(world_id: world, instance_id: 870_000 + System.unique_integer([:positive]))

  defp hold(id, quest),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: [0],
        reset: nil
      })

  defp quest(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest]) || %{}

  # The player enters with `units` in view: a real connection registers the units it is sent
  # (`BezgelorProtocol.CreatureView`), and only a unit the client has is marked.
  defp join(zone, id, units, position, character) do
    conn = connection()
    for unit <- units, do: CreatureViewers.add(unit.entity.guid, conn)
    on_exit(fn -> CreatureViewers.remove_all(conn) end)

    guid =
      enter(zone, conn,
        id: id,
        position: position,
        character: Keyword.merge([level: 50, active_path: @scientist], character)
      )

    # The zone gives a player the health of its level, and enemies stand among the units: this one lives through the scans.
    Instance.update_entity(zone, guid, &%{&1 | health: 1_000_000, max_health: 1_000_000})
    guid
  end

  # `{unit, PathScientistCreatureInfo}` of every scan mark, and the units told to be scannable, of `packets`.
  defp marks(packets) do
    marks =
      for {:server_path_scientist_add_creature_info_to_creature, data} <- packets do
        {:ok, unit, r} = PacketReader.read_bits(PacketReader.new(data), 32)
        {:ok, info, _} = PacketReader.read_bits(r, 14)
        {unit, info}
      end

    {marks, told(packets, 1)}
  end

  # The units of `packets` told to be scannable (1) or not (0).
  defp told(packets, scannable) do
    for {:server_path_scientist_unit_scan_parameters, data} <- packets,
        {:ok, unit, r} = PacketReader.read_bits(PacketReader.new(data), 32),
        {:ok, _flags, r} = PacketReader.read_bits(r, 32),
        {:ok, ^scannable, _} <- [PacketReader.read_bits(r, 1)],
        do: unit
  end

  # Every unit of `units` is told not to be scannable (15 s at most), and none of them is marked again.
  defp assert_withdrawn(units),
    do: assert_withdrawn(guids(units), [], System.monotonic_time(:millisecond) + 15_000)

  defp assert_withdrawn(units, packets, deadline) do
    packets = packets ++ collect_packets_for(500)
    left = units -- told(packets, 0)

    if left == [] do
      {marks, _} = marks(collect_packets_for(2_500))
      refute Enum.any?(marks, fn {unit, _} -> unit in units end)
    else
      assert System.monotonic_time(:millisecond) <= deadline, "still scannable: #{inspect(left)}"
      assert_withdrawn(units, packets, deadline)
    end
  end

  # Packets until every unit of `units` has been marked (15 s at most), then those of two more ticks.
  defp marked(units), do: marked(units, [], System.monotonic_time(:millisecond) + 15_000)

  defp marked(units, packets, deadline) do
    packets = packets ++ collect_packets_for(500)
    {marks, _} = marks(packets)

    if units -- Enum.map(marks, &elem(&1, 0)) == [] or
         System.monotonic_time(:millisecond) > deadline,
       do: marks(packets ++ collect_packets_for(2_500)),
       else: marked(units, packets, deadline)
  end

  # The Scan key pressed until `done?` holds (a press does nothing while a scan or the cooldown runs).
  defp scan(zone, guid, done?) do
    eventually(
      fn ->
        Instance.path_mission(zone, guid, :scan_with_scanbot)
        done?.()
      end,
      20_000
    )
  end

  defp guids(units), do: Enum.map(units, & &1.entity.guid)

  # `units`, each marked once with `info` and made scannable, and no scanbot summoned.
  defp assert_marked_without_a_bot(zone, guid, units, info) do
    {marks, scannable} = marked(guids(units))

    assert Enum.sort(for {unit, i} <- marks, unit in guids(units), do: {unit, i}) ==
             Enum.sort(for unit <- guids(units), do: {unit, info})

    assert guids(units) -- scannable == []
    {world, instance} = zone
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)))
    refute Map.has_key?(state.path_hooks.scanbots, guid)
  end

  test "Totems of Osiric: the totems are marked for an Exile Scientist without the scanbot", %{
    id: id
  } do
    zone = zone(@galeras)
    totems = creatures_of(zone, @osiric_totem, @plateau, 100.0)
    assert totems != []

    guid =
      join(zone, id, totems, @plateau,
        faction_id: @exile,
        world_zone_id: @galeras_zone,
        level: 28
      )

    assert_marked_without_a_bot(zone, guid, totems, @totem_info)
    assert script_errors(zone) == []
  end

  # Scannable, a totem is still offered for the buff of its scan info (716: Spell4 56842) with the mission
  # done (WildStar64.exe 0x140573e90), and the server refuses that scan.
  test "Totems of Osiric: with the mission complete the totems are no longer scannable", %{id: id} do
    zone = zone(@galeras)
    totems = creatures_of(zone, @osiric_totem, @plateau, 100.0)
    assert totems != []

    guid =
      join(zone, id, totems, @plateau,
        faction_id: @exile,
        world_zone_id: @galeras_zone,
        level: 28
      )

    assert_marked_without_a_bot(zone, guid, totems, @totem_info)
    assert {:ok, path} = Instance.path_admin(zone, id, {:complete_mission, @totems_of_osiric})
    assert %{completed: true} = path.missions[@totems_of_osiric]
    assert_withdrawn(totems)
    assert script_errors(zone) == []
  end

  # The client keeps a set of scan infos for a unit (WildStar64.exe 0x4842a0) and finds a mission's icon by its
  # info: with one info sent, the other mission showed nothing on the unit.
  test "a unit that two open missions want gets the scan info of each", %{id: id} do
    zone = zone(@grimvault)
    units = creatures_of(zone, @wanted_twice, @wanted_twice_at, 60.0)
    assert units != []

    join(zone, id, units, @wanted_twice_at, faction_id: @exile, world_zone_id: @grimvault_zone)
    {marks, scannable} = marked(guids(units))

    for unit <- guids(units) do
      assert Enum.sort(for {^unit, info} <- marks, do: info) == @wanted_twice_infos
      assert unit in scannable
    end

    assert script_errors(zone) == []
  end

  test "a survey without a scan info doesn't take another mission's info away", %{id: id} do
    zone = zone(@galeras)
    units = creatures_of(zone, @surveyed, @surveyed_at, 60.0)
    assert units != []

    guid =
      join(zone, id, units, @surveyed_at,
        faction_id: @exile,
        world_zone_id: @algoroc_zone,
        level: 10
      )

    assert_marked_without_a_bot(zone, guid, units, @surveyed_info)
    assert script_errors(zone) == []
  end

  test "a Scientist who changes path and comes back is told again what can be scanned", %{id: id} do
    zone = zone(@galeras)
    totems = creatures_of(zone, @osiric_totem, @plateau, 100.0)
    assert totems != []

    guid =
      join(zone, id, totems, @plateau,
        faction_id: @exile,
        world_zone_id: @galeras_zone,
        level: 28
      )

    assert_marked_without_a_bot(zone, guid, totems, @totem_info)

    # The totems stay in view all the while.
    assert {:ok, _} = Instance.path_admin(zone, id, {:force_change, @soldier})
    {none, _} = marks(collect_packets_for(3_000))
    refute Enum.any?(none, fn {unit, _} -> unit in guids(totems) end)
    assert {:ok, _} = Instance.path_admin(zone, id, {:force_change, @scientist})
    assert_marked_without_a_bot(zone, guid, totems, @totem_info)
    assert script_errors(zone) == []
  end

  test "Crystal Healing: the crystals are marked without the scanbot, and seven scans do the quest",
       %{id: id} do
    hold(id, @dominion_healing)
    zone = zone(@wastes)
    near = creatures_of(zone, @crystal, @crystals_at, 80.0)
    assert near != []

    guid = join(zone, id, near, @crystals_at, faction_id: @dominion)
    assert_marked_without_a_bot(zone, guid, near, @crystal_info)

    # Each crystal has a checklist bit of its own: scanned, it alone is done.
    crystals = creatures_of(zone, @crystal, @crystals_at, 2_000.0)
    bits = Enum.map(crystals, & &1.spawn_def.quest_checklist_idx)
    assert length(crystals) >= 7
    assert Enum.uniq(bits) == bits and Enum.all?(bits, &(&1 in 0..31))

    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    _ = await_packet(:server_path_scientist_scanbot_state, 30_000)

    for {crystal, n} <- crystals |> Enum.take(7) |> Enum.with_index(1) do
      {x, y, z} = crystal.entity.position
      Instance.player_moved(zone, guid, {x + 1.5, y, z}, nil)
      Instance.set_target(zone, guid, crystal.entity.guid)

      assert scan(zone, guid, fn -> quest(id, @dominion_healing)[:objectives] == [n] end),
             "crystal #{n}: #{inspect(quest(id, @dominion_healing))}"
    end

    assert %{state: 2} = quest(id, @dominion_healing)
    assert script_errors(zone) == []
  end

  test "Crystal Healing: the Exile quest marks the same crystals", %{id: id} do
    hold(id, @exile_healing)
    zone = zone(@wastes)
    near = creatures_of(zone, @crystal, @crystals_at, 80.0)
    assert near != []

    guid = join(zone, id, near, @crystals_at, faction_id: @exile)
    assert_marked_without_a_bot(zone, guid, near, @crystal_info)
  end

  test "the crystals are marked for the Scientist who has the quest, and for nobody else", %{
    id: id
  } do
    zone = zone(@wastes)
    crystals = creatures_of(zone, @crystal, @crystals_at, 200.0)
    assert crystals != []

    [soldier, scientist] = others = [id + 1_000_000, id + 2_000_000]

    reset = fn ->
      for id <- others, store <- [MemoryStore, Path.MemoryStore], do: store.reset(id)
    end

    reset.()
    on_exit(reset)

    # Without the quest, and with it on another path: both have the crystals in view.
    join(zone, id, crystals, @crystals_at, faction_id: @dominion)
    hold(soldier, @dominion_healing)
    join(zone, soldier, crystals, @crystals_at, faction_id: @dominion, active_path: @soldier)
    {marks, _} = marks(collect_packets_for(4_000))
    refute Enum.any?(marks, fn {unit, _} -> unit in guids(crystals) end)

    # The third has both. Every connection's packets come here: each crystal is marked once, for one player.
    hold(scientist, @dominion_healing)
    guid = join(zone, scientist, crystals, @crystals_at, faction_id: @dominion)
    assert_marked_without_a_bot(zone, guid, crystals, @crystal_info)
  end
end
