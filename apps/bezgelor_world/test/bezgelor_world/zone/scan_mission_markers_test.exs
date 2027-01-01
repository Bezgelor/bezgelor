defmodule BezgelorWorld.Zone.ScanMissionMarkersTest do
  @moduledoc """
  Scan missions played in their zones:

    * "SPECIMEN SURVEY: Power of the Primal Elements" (3247; player report 3547): the Greater Primals carry
      uiFlags 0x80, so the client lets a player select one only when it offers a scan of it, and it offers one
      only for a unit it was told is an objective of the survey (ServerPathScientistAddSpecimenSurveyToCreature);
    * "ANALYSIS: Power of the Resonator" (3242; report 3545): towers, controllers, panel, keypad;
    * "ARCHAEOLOGY: Gigantic Ancient Remains" (814): a bone's scan sets its own bit, so the other stays open;
    * "BIOLOGY: Dreg Decryption" (1056): the Dreg of the camp count, those in the laboratory's tubes do not.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.MemoryStore

  @moduletag :path_missions

  setup_all do
    # Build the same scan index as the server's startup task.
    BezgelorWorld.Quest.ScanSteps.all()
    :ok
  end

  @scientist 2
  @defile 1061
  @primals_mission 3247
  @resonator 3242

  @primal_fire 56_646
  @fire_at {4888.622, -873.142, -5336.72}
  @water_at {4782.327, -872.3297, -5333.687}
  @other_fire_at {4838.079, -872.2891, -5303.254}

  @panel 56_579
  @panel_at {4389.611, -972.85, -4776.056}
  @west 56_563
  @west_at {4214.28, -985.929, -4738.605}

  defp scientist_at(world, zone_id, place, id, opts \\ []) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: world,
        instance_id: 820_000 + System.unique_integer([:positive]),
        scripts: nil
      )

    guid =
      enter(zone, Keyword.get_lazy(opts, :connection, &connection/0),
        id: id,
        position: place,
        character: [
          active_path: @scientist,
          world_zone_id: zone_id,
          faction_id: Keyword.get(opts, :faction, 167),
          level: Keyword.get(opts, :level, 50)
        ]
      )

    # (The nurseries are full of hostile elementals, and a death takes the scanbot.)
    BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    {zone, guid}
  end

  defp unit(zone, creature, place) do
    found =
      eventually(fn -> zone |> creatures_of(creature, place, 3.0) |> List.first() end, 10_000)

    assert found, "no #{creature} at #{inspect(place)}"
    found.entity.guid
  end

  defp read(data, sizes) do
    {values, _} =
      Enum.map_reduce(sizes, PacketReader.new(data), fn bits, r ->
        {:ok, v, r} = PacketReader.read_bits(r, bits)
        {v, r}
      end)

    values
  end

  defp flags({world, instance}, guid, mission) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)))
    progress = get_in(state.player_info, [guid, :path, :missions, mission])
    progress || %{objective_flags: 0, completed: false}
  end

  defp advance(zone, guid, mission, step),
    do: script_effect(zone, {:path_mission, guid, mission, step})

  defp script_effect(zone, effect), do: run(zone, &Instance.script_effects(&1, effect))

  defp scan(zone, guid, unit, done?) do
    Instance.set_target(zone, guid, unit)
    presser = hold_scan(zone, guid)
    assert eventually(done?, 20_000), "the scan did not end as it should"
    release_scan(presser)
  end

  test "a Greater Primal is marked as its objective of the survey, and one of a kind is enough" do
    {zone, guid} = scientist_at(@defile, 4182, @fire_at, 9_103_082)
    fire = unit(zone, @primal_fire, @fire_at)
    _ = collect_packets(300)

    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    packets = collect_packets_for(4_000)

    surveys =
      for {:server_path_scientist_add_specimen_survey_to_creature, data} <- packets,
          do: read(data, [32, 14, 32])

    assert [fire, 47, 0] in surveys

    assert [fire, 0, 1] in for(
             {:server_path_scientist_unit_scan_parameters, data} <- packets,
             do: read(data, [32, 32, 1])
           )

    scan(zone, guid, fire, fn -> flags(zone, guid, @primals_mission).objective_flags == 1 end)

    # Another Fire is the same objective: its scan, which the infusion shows to be over, counts nothing.
    other = unit(zone, @primal_fire, @other_fire_at)
    Instance.update_entity_position(zone, guid, @other_fire_at)
    run(zone, &update_in(&1.player_info[guid].auras, fn _ -> %{} end))
    scan(zone, guid, other, fn -> 63_167 in auras(zone, guid) end)
    assert flags(zone, guid, @primals_mission).objective_flags == 1
  end

  test "a mission is complete with the units its own episode has (Datacube on Lockdown, 3122)" do
    # It needs four; one target stands in its episode, the others in the Defile, another episode.
    place = {197.7014, -877.6505, -4096.056}
    {zone, guid} = scientist_at(@defile, 2834, place, 9_103_122)
    console = unit(zone, 50_790, place)
    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    assert BezgelorWorld.Path.Missions.needed_for(BezgelorData.Paths.mission(3122)) == 4
    refute flags(zone, guid, 3122).completed
    scan(zone, guid, console, fn -> flags(zone, guid, 3122).completed end)
  end

  defp hidden?(zone, guid, unit), do: unit in Instance.hidden_units(zone, guid)

  # "Hoogle Stones" (3184, #3400): shown to Scientists only (prerequisite 2966).
  # (Five real scans of 3.2 s, each with 5 s of cooldown.)
  @tag timeout: 240_000
  test "five Hoogle Stones finish the mission, and only a Scientist sees them" do
    at = {3639.447, -843.9, -2002.741}
    {zone, guid} = scientist_at(51, 2545, at, 9_103_184)
    Instance.path_mission(zone, guid, {:request_scanbot, 1})

    stones =
      for creature <- [54_358, 54_359],
          c <- creatures_of(zone, creature, at, 400.0),
          do: {c.entity.guid, c.entity.position}

    assert length(stones) == 18
    refute Enum.any?(stones, fn {unit, _} -> hidden?(zone, guid, unit) end)

    for {{unit, {x, y, z}}, n} <- stones |> Enum.take(5) |> Enum.with_index(1) do
      Instance.player_relocated(zone, guid, {x, y + 1.0, z + 3.0}, nil)
      scan(zone, guid, unit, fn -> flags(zone, guid, 3184).objective_flags >= n * 20 end)
    end

    assert flags(zone, guid, 3184).completed

    soldier =
      enter(zone, connection(),
        id: 9_103_185,
        position: at,
        character: [active_path: 0, world_zone_id: 2545, level: 50]
      )

    hides? = fn {unit, _} -> hidden?(zone, soldier, unit) end
    assert eventually(fn -> Enum.all?(stones, hides?) end, 5_000)
  end

  # "Forgotten Filtration" (1693, Dominion): four units for five scans.
  test "the fourth scan of Forgotten Filtration completes it" do
    place = {-2836.46, -889.0, -3266.26}
    {zone, guid} = scientist_at(22, 77, place, 9_101_693, faction: 166)
    valve = unit(zone, 31_370, place)
    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    advance(zone, guid, 1693, {:add, 60})
    refute flags(zone, guid, 1693).completed
    scan(zone, guid, valve, fn -> flags(zone, guid, 1693).completed end)
  end

  # Quest 5546 buys from these merchants, whose gate (8411) names the scan mission 1103.
  test "a Scientist who completed mission 1103 still sees the merchants of Wigwalli" do
    {:ok, defs, _} = BezgelorWorld.Zone.Creatures.world_spawn_defs(51)
    [x, y, z] = Enum.find(defs, &(&1.creature_id == 24_370)).position
    {zone, guid} = scientist_at(51, 227, {x, y, z}, 9_101_103)

    merchants =
      for id <- [24_370, 25_047, 25_050],
          c <- creatures_of(zone, id, {x, y, z}),
          do: c.entity.guid

    assert length(merchants) == 3
    advance(zone, guid, 1103, :complete)
    assert flags(zone, guid, 1103).completed
    refute Enum.any?(merchants, &hidden?(zone, guid, &1))
  end

  # The archive records the Dreg of the camp for 1056, not the Dreg Experiments (33370) in the tubes below it. A mark on
  # a tube tells the player to scan a unit the mission was not about.
  test "the scanbot marks the Dreg of the camp, and none in the laboratory's tubes" do
    tube_at = {-7036.722, -1045.079, -897.6528}
    {zone, guid} = scientist_at(870, 622, tube_at, 9_101_056, faction: 166)
    tube = unit(zone, 33_370, tube_at)
    _ = collect_packets(300)
    Instance.path_mission(zone, guid, {:request_scanbot, 1})

    marked =
      for {:server_path_scientist_unit_scan_parameters, data} <- collect_packets_for(4_000),
          [unit, _, 1] <- [read(data, [32, 32, 1])],
          do: unit

    camp = for c <- creatures_of(zone, 24_140, tube_at, 250.0), do: c.entity.guid
    assert Enum.any?(camp, &(&1 in marked))
    refute tube in marked
  end

  # "Power Outage" (3156): a wire is gone for the scientist who scanned it (prerequisite 23245).
  test "a scanned Sparking Wire goes, and the others stay" do
    place = {4688.0, -746.85, -2815.37}
    {zone, guid} = scientist_at(51, 1020, place, 9_103_156)
    wire = unit(zone, 53_027, place)
    other = unit(zone, 53_027, {4683.18, -739.29, -2828.7})
    refute hidden?(zone, guid, wire)
    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    scan(zone, guid, wire, fn -> flags(zone, guid, 3156).objective_flags == 0b1000000 end)
    assert eventually(fn -> hidden?(zone, guid, wire) end, 5_000)
    refute hidden?(zone, guid, other)
  end

  # Measure the packets delivered to the connection in the original window. Checking the
  # whole survey with the client parser can itself take longer than the window.
  defp scan_packets(ms) do
    deadline = System.monotonic_time(:millisecond) + ms
    packets = receive_scans(deadline, [])

    if BezgelorProtocol.ClientOracle.available?() do
      for {op, data} <- packets do
        assert :ok = BezgelorProtocol.ClientOracle.accepts?(op, data)
      end
    end

    packets
  end

  defp receive_scans(deadline, acc) do
    left = deadline - System.monotonic_time(:millisecond)

    if left > 0 do
      receive do
        {:"$gen_cast", {:send_packet, op, data}} ->
          receive_scans(deadline, [{op, data} | acc])
      after
        left -> Enum.reverse(acc)
      end
    else
      Enum.reverse(acc)
    end
  end

  test "a marked target that is killed keeps its mark: a corpse can be scanned" do
    # Rancid Peep, "A Strain Peep or Creeper or Skitter" of "Creatures of the Strain" (Exile 3188, Dominion 3198).
    peep = 37_962
    {:ok, defs, _} = BezgelorWorld.Zone.Creatures.world_spawn_defs(@defile)
    d = Enum.find(defs, &(&1.creature_id == peep))
    [x, y, z] = place(d.position)
    {zone, guid} = scientist_at(@defile, d.area_id, {x, y, z}, 9_103_086, connection: self())
    unit = unit(zone, peep, {x, y, z})
    Instance.path_mission(zone, guid, {:request_scanbot, 1})

    marked =
      for {:server_path_scientist_add_specimen_survey_to_creature, data} <-
            scan_packets(3_000),
          do: hd(read(data, [32, 14, 32]))

    assert unit in marked
    connection = run_get(zone, & &1.player_info[guid].connection)
    BezgelorWorld.CreatureViewers.add(unit, connection)
    _ = scan_packets(1_500)

    assert {:ok, :killed, _} = Instance.damage_creature(zone, unit, guid, 100_000_000)

    taken_back =
      for {:server_path_scientist_unit_scan_parameters, data} <- scan_packets(3_500),
          [^unit, _, 0] <- [read(data, [32, 32, 1])],
          do: unit

    assert taken_back == []
  end

  defp run_get({world, instance}, fun),
    do: fun.(:sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance))))

  test "a scanned Primal infuses the scientist with its element" do
    {zone, guid} = scientist_at(@defile, 4182, @fire_at, 9_103_083)
    fire = unit(zone, @primal_fire, @fire_at)
    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    scan(zone, guid, fire, fn -> 63_167 in auras(zone, guid) end)

    # The stack group of the six holds one: another element takes its place.
    water = unit(zone, 56_647, @water_at)
    Instance.update_entity_position(zone, guid, @water_at)
    scan(zone, guid, water, fn -> 63_162 in auras(zone, guid) end)
    refute 63_167 in auras(zone, guid)
  end

  defp auras({world, instance}, guid) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)))
    for {_, %{spell4_id: s}} <- get_in(state.player_info, [guid, :auras]) || %{}, do: s
  end

  test "the generator controllers show once the four towers are scanned" do
    {zone, guid} = scientist_at(@defile, 4181, @west_at, 9_103_081)
    west = unit(zone, @west, @west_at)
    assert MapSet.member?(Instance.hidden_units(zone, guid), west)

    for bit <- 0..3, do: advance(zone, guid, @resonator, {:check, bit})
    refute MapSet.member?(Instance.hidden_units(zone, guid), west)
  end

  test "the panel counts only with both controllers done, and says how it stands" do
    {zone, guid} = scientist_at(@defile, 3017, @panel_at, 9_103_084)
    panel = unit(zone, @panel, @panel_at)
    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    Instance.set_target(zone, guid, panel)
    _ = collect_packets(1_000)

    hold_scan(zone, guid)
    assert await_text("Power Infuser is offline", 15_000)
    assert flags(zone, guid, @resonator).objective_flags == 0

    for bit <- 0..5, do: advance(zone, guid, @resonator, {:check, bit})
    scan(zone, guid, panel, fn -> flags(zone, guid, @resonator).completed end)
    assert await_text("Power Infuser is online", 5_000)
  end

  test "the keypad's right code brings the Power Augmentors in and gives Augmented Strength" do
    {zone, guid} = scientist_at(@defile, 3017, @panel_at, 9_103_085)
    panel = unit(zone, @panel, @panel_at)

    use_panel = fn ->
      run(
        zone,
        &BezgelorWorld.Zone.ScriptHooks.unit_used(&1, guid, :activate, panel, fn s, e ->
          Instance.script_effects(s, e)
        end)
      )
    end

    # Before the mission is done the panel only says that it is offline.
    use_panel.()
    assert await_text("Power Infuser is offline", 5_000)
    assert creatures_of(zone, 63_306, @panel_at, 60.0) == []

    for bit <- [0, 1, 2, 3, 4, 5, 11], do: advance(zone, guid, @resonator, {:check, bit})
    assert flags(zone, guid, @resonator).completed

    # (inside the 9 m circle of the invisible caster)
    Instance.update_entity_position(zone, guid, {4397.0, -972.7, -4785.0})
    use_panel.()
    assert eventually(fn -> length(creatures_of(zone, 63_306, @panel_at, 60.0)) == 2 end, 3_000)
    assert eventually(fn -> 75_430 in auras(zone, guid) end, 12_000)
    assert eventually(fn -> creatures_of(zone, 63_306, @panel_at, 60.0) == [] end, 10_000)
  end

  defp run({world, instance}, fun),
    do: :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fun)

  defp await_text(text, timeout) do
    wanted = :unicode.characters_to_binary(text, :utf8, {:utf16, :little})

    receive do
      {:sent, :server_chat, data, :ok} -> holds?(data, wanted) or await_text(text, timeout)
      {:sent, _op, _data, _verdict} -> await_text(text, timeout)
    after
      timeout -> false
    end
  end

  # The text lies at any bit of the packet.
  defp holds?(data, wanted) do
    size = bit_size(wanted)
    bits = bits(data)
    needle = bits(wanted)
    size > 0 and :binary.match(bits, needle) != :nomatch
  end

  # One byte a bit, lowest bit first, as the packets are written.
  defp bits(data),
    do: for(<<b::8 <- data>>, i <- 0..7, into: <<>>, do: <<Bitwise.band(Bitwise.bsr(b, i), 1)>>)

  test "each of the two bones of Gigantic Ancient Remains (814) counts, whichever is first" do
    defs = bones()
    assert Enum.map(defs, & &1.quest_checklist_idx) |> Enum.sort() == [0, 1]
    second = Enum.find(defs, &(&1.quest_checklist_idx == 1))
    [x, y, z] = place(second.position)

    {zone, guid} = scientist_at(51, second[:area_id] || 0, {x, y, z}, 9_102_478)
    bone = unit(zone, second.creature_id, {x, y, z})
    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    scan(zone, guid, bone, fn -> flags(zone, guid, 814).objective_flags == 0b10 end)
  end

  defp place({x, y, z}), do: [x, y, z]
  defp place([_, _, _] = place), do: place

  defp bones do
    targets = BezgelorData.Paths.scan_targets(814)
    {:ok, defs, _} = BezgelorWorld.Zone.Creatures.world_spawn_defs(51)
    Enum.filter(defs, &(&1.creature_id in targets))
  end
end
