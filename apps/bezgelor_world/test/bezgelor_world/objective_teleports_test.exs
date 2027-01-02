defmodule BezgelorWorld.ObjectiveTeleportsTest do
  @moduledoc """
  Quest steps that move the player where nothing in the client data does
  (`BezgelorWorld.ObjectiveTeleports`, bez-8ta3), from production reports:
  17 (Enter the Station, bez-6d35), 7 and 9 (Last Resistance, bez-in1x), 16 (The Path to
  Celestion, bez-pcj2).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.ObjectiveTeleports
  alias BezgelorWorld.Quest.{Info, ObjectiveRules}

  defp log(quests),
    do: %{
      quests:
        Map.new(quests, fn {id, objectives} -> {id, %{state: 1, objectives: objectives}} end)
    }

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  test "completing 'Use the Teleporter' (9206) of Enter the Station moves the player into the Elder Vault (zone 2599)" do
    assert [entry] =
             ObjectiveTeleports.completed(log([{5868, [1, 0, 0]}]), log([{5868, [1, 1, 0]}]))

    assert entry.objective == 9206
    assert entry.to.world_id == 1387
    assert entry.to.world_zone == 2599
    assert entry.to.position == {-2712.117, -1322.585, -5896.122}
    # The zone is not part of the teleport (the client's ClientZoneChange credits EnterZone).
    refute Map.has_key?(entry.to, :zone_id)

    # The quest's receiver (WorldLocation2 19370) is in view of the arrival (the 200 m view range).
    {:ok, receiver} = BezgelorData.Store.get_world_location(19370)

    assert dist(entry.to.position, {receiver.position0, receiver.position1, receiver.position2}) <
             200.0
  end

  # Report 199 (Secrets of the Falkrin, 5515): "the air cannon that should send me there does not work".
  # The whirlwind (Creature2 25652) has no activate spell; the step 'Use the whirlwind' (8197) is
  # credited at the tower, and the nest is the map marker of the kill step after it (WorldLocation2 19137).
  test "using the whirlwind of Secrets of the Falkrin (8197) carries the player to Mother Falkrin's nest" do
    assert [entry] =
             ObjectiveTeleports.completed(log([{5515, [1, 0, 0]}]), log([{5515, [1, 1, 0]}]))

    assert entry.objective == 8197
    assert entry.to.world_id == 22

    {:ok, nest} = BezgelorData.Store.get_world_location(19137)
    assert dist(entry.to.position, {nest.position0, nest.position1, nest.position2}) < 1.0
  end

  test "an objective moves the player once: not again while it stays complete, not for other progress" do
    done = log([{5868, [1, 1, 0]}])
    assert ObjectiveTeleports.completed(done, log([{5868, [1, 1, 1]}])) == []
    assert ObjectiveTeleports.completed(log([{5868, [0, 0, 0]}]), log([{5868, [1, 0, 0]}])) == []
    assert ObjectiveTeleports.completed(nil, nil) == []
  end

  test "Lost in the Fog's teleporter (9255) comes out at the Surfskitter Cave pad, the way to Greyshore" do
    assert [entry] = ObjectiveTeleports.completed(log([{5865, [0, 0]}]), log([{5865, [1, 0]}]))
    assert entry.to.world_id == 1387
    assert entry.to.world_zone == 1311
    assert_in_delta elem(entry.to.position, 0), -2229.48, 0.1
    assert_in_delta elem(entry.to.position, 1), -978.95, 0.1
    assert_in_delta elem(entry.to.position, 2), -5188.83, 0.1
  end

  # The Bloodfire Landing Pad, where the taxi kiosk and the console back to Crimson Isle stand (#3965): the client's
  # arrival of its rides to Bloodfire Village (TaxiNode 68).
  test "launching the transport ship (8366) of Last Resistance takes the player to Deradune" do
    assert [entry] =
             ObjectiveTeleports.completed(log([{5594, [1, 1, 0]}]), log([{5594, [1, 1, 1]}]))

    assert entry.to.world_id == 22
    assert {:ok, pad} = BezgelorData.Store.get_world_location(25_280)
    assert entry.to.position == {pad.position0, pad.position1, pad.position2}
  end

  # Reports 344, 533 and 567: "After interacting with the ship's console, the cutscene does not play, and the
  # player is not brought to Ellevar." The Navigation Controls (46980) cast 'Leave Levian Bay for Ellevar
  # Confirmation' (Spell4 45616), an Activate effect only, so the step completed and nobody moved.
  test "using the Navigation Controls (8999) of A Daring Escape takes the player out of Levian Bay to Ellevar" do
    assert [entry] = ObjectiveTeleports.completed(log([{5866, [1, 0]}]), log([{5866, [1, 1]}]))
    assert entry.objective == 8999

    # The arrival of the client's 'Teleport to Ellevar from Skymap' (Spell4 39105): world 22, zone 1901
    # (Eastern Highlands, Western Ellevar), not Levian Bay (world 1387).
    assert entry.to.world_id == 22
    assert entry.to.world_zone == 1901
    {:ok, arrival} = BezgelorData.Store.get_world_location(24957)

    assert dist(entry.to.position, {arrival.position0, arrival.position1, arrival.position2}) <
             1.0

    # The quest is handed in to Artemis Zin at Lightreach Mission (WorldLocation2 45329), a short walk away.
    {:ok, receiver} = BezgelorData.Store.get_world_location(45329)
    assert receiver.worldId == 22

    assert dist(entry.to.position, {receiver.position0, receiver.position1, receiver.position2}) <
             250.0

    # Killing the warbot (8998) moves nobody; the controls move a player once.
    assert ObjectiveTeleports.completed(log([{5866, [0, 0]}]), log([{5866, [1, 0]}])) == []
    assert ObjectiveTeleports.completed(log([{5866, [1, 1]}]), log([{5866, [1, 1]}])) == []
  end

  # The Emissary (5263, Whitevale; GitHub #2181): each Special Agent Boyd offers "Go to Avra's Lair?" (Spell4 40565,
  # a client Yes/No with no teleport). A Yes takes a player on the quest into Avra's Lair (WorldZone 1117), at the
  # entrance (WorldLocation2 15903), where the debriefing with Avra Darkos and the pads back are.
  test "Special Agent Boyd takes a player on The Emissary into Avra's Lair, and nobody else" do
    {:ok, marker} = BezgelorData.Store.get_world_location(15_903)

    for boyd <- [21_688, 27_100, 27_101], progress <- [[0, 0, 0, 0, 0, 0], [1, 1, 0, 0, 0, 0]] do
      entry = ObjectiveTeleports.exit_unit(boyd, log([{5263, progress}]))
      assert entry.to.world_id == 51
      assert entry.to.position == {marker.position0, marker.position1, marker.position2}
    end

    # the fourth Boyd, for the quest handed in to Avra in the lair (Escape from Junction Snowshadow 5112)
    entry = ObjectiveTeleports.exit_unit(21_969, log([{5112, [1, 1, 1, 0, 0]}]))
    assert entry.to.position == {marker.position0, marker.position1, marker.position2}
    assert ObjectiveTeleports.exit_unit(21_969, log([{5263, [0, 0, 0, 0, 0, 0]}])) == nil

    assert ObjectiveTeleports.exit_unit(21_688, log([])) == nil
    assert ObjectiveTeleports.exit_unit(21_688, nil) == nil
  end

  test "the Portal to Celestion moves a player on The Path to Celestion into Greenbough Glen, and anyone else too" do
    entry = ObjectiveTeleports.exit_unit(32269, log([{6844, [0]}]))
    assert entry.to.world_id == 51

    # The spot a test character stood at in Greenbough Glen (1558), the zone objective 12559 asks for; it
    # replaced the quest's receiver, Glenview's Bulwark (1569), 158 m away in another zone.
    assert entry.to.world_zone == 1558
    assert entry.to.position == {883.349, -908.834, -3116.26}

    # The facing that character stood in (-3.0928 rad). The data's yaw is in degrees, so a radian value
    # there (the first attempt) turned the player the wrong way (on a test server, 2026-11-30).
    {yaw, 0.0, 0.0} = entry.to.rotation
    assert_in_delta yaw, -3.0928, 0.001

    # The client offers the portal to whoever has beaten the Firestorm Tank (prerequisiteIdAnimState 11752,
    # achievement 1724), also to a player who never took the quest or dropped it.
    for log <- [log([]), log([{6312, [1]}]), nil] do
      anyone = ObjectiveTeleports.exit_unit(32269, log)
      assert anyone.quest == nil
      assert anyone.to == entry.to
    end

    assert ObjectiveTeleports.exit_unit(12_345, log([{6844, [0]}])) == nil
  end

  # The portal beside the Celestion arrival (Creature2 37049, Spell4 44214: Activate and a RavelSignal)
  # moved players back to Everstar Grove and the client crashed after the move (client test of
  # 1.1.1). Draft: its cast leaves the RavelSignal out (SupportEffects), so the move is made again;
  # it is not client-tested yet (see the PR).
  test "the Portal from Everstar Grove in Celestion takes a player of the Path to Celestion back" do
    entry = ObjectiveTeleports.exit_unit(37049, log([{6844, [1]}]))
    assert entry.to.world_id == 990
    assert entry.to.world_zone == 2432
    assert ObjectiveTeleports.exit_unit(37049, log([{6844, [0]}])) == entry
    assert ObjectiveTeleports.exit_unit(37049, log([])) == nil
    # The Portal to Celestion still takes a player of The Path to Celestion there.
    assert ObjectiveTeleports.exit_unit(32269, log([{6844, [1]}])) != nil
  end

  # One Psionic Portal (Creature2 52961) leads out of the Mind of the Globellum for both factions'
  # "Psychic Rescue in Progress", each back to its own dynamo: an exit unit has one entry per quest.
  test "the Psionic Portal returns each faction's Psychic Rescue to its own side, and anyone else to their faction's" do
    dominion = ObjectiveTeleports.exit_unit(52961, log([{9063, [1, 1, 9, 9, 0]}]))
    exile = ObjectiveTeleports.exit_unit(52961, log([{9122, [1, 1, 9, 9, 0]}]))
    anyone = ObjectiveTeleports.exit_unit(52961, log([{5868, [0, 0, 0]}]))

    assert {dominion.quest, dominion.objective} == {9063, 16623}
    assert {exile.quest, exile.objective} == {9122, 16579}
    assert anyone.quest == nil
    assert ObjectiveTeleports.exit_unit(52961, nil).quest == nil

    for {entry, marker} <- [
          {dominion, 41632},
          {exile, 42125},
          {anyone, 41632},
          {ObjectiveTeleports.for_faction(anyone, 167), 42125}
        ] do
      {:ok, l} = BezgelorData.Store.get_world_location(marker)
      assert entry.to.world_id == 1061
      assert dist(entry.to.position, {l.position0, l.position1, l.position2}) < 0.01
    end

    # The landings (WorldLocation2 42125 and 41632) are on open floor 3.2 and 3.6 m from the steps' own markers (42126 and
    # 41667), where the portals in stand: the steps' EnterArea counts there.
    {:ok, psychic_rescue} = Info.get(9122)
    way_out = Enum.find(psychic_rescue.objectives, &(&1.id == 16_579))
    assert ObjectiveRules.at_location?(way_out, 1061, exile.to.position)
    {:ok, dominion_rescue} = Info.get(9063)

    assert ObjectiveRules.at_location?(
             Enum.find(dominion_rescue.objectives, &(&1.id == 16_623)),
             1061,
             dominion.to.position
           )

    # The two return spots are the two dynamos' sides of the Blighthaven, 280 m apart.
    assert dist(dominion.to.position, exile.to.position) > 200.0
  end

  test "the Psionic Portal in each camp leads into the Mind of the Globellum, the dynamos lead nowhere" do
    for {dynamo, quest, objective, marker} <- [
          {60192, 9063, 16364, 41667},
          {60193, 9122, 16478, 42126}
        ] do
      {:ok, l} = BezgelorData.Store.get_world_location(marker)
      entry = ObjectiveTeleports.placed(52961, 1061, {l.position0, l.position1, l.position2})
      assert {entry.quest, entry.objective} == {quest, objective}
      # Zone 2890 is the Mind of the Globellum: arriving credits the EnterZone step.
      assert entry.to.world_zone == 2890
      assert ObjectiveTeleports.exit_unit(dynamo, log([{quest, [0, 0, 0, 0, 0]}])) == nil
      assert ObjectiveTeleports.placed(52961, 22, {l.position0, l.position1, l.position2}) == nil
    end

    # Not those in the Mind.
    for marker <- [41631, 42113, 42117] do
      {:ok, l} = BezgelorData.Store.get_world_location(marker)

      assert ObjectiveTeleports.placed(52961, 1061, {l.position0, l.position1, l.position2}) ==
               nil
    end
  end

  # Walk Like a Pirate Day (10588 Exile, 10593 Dominion): "Use the Transit to Palaver Point" (EnterZone 6016).
  # The transits (Exile 75392 in Deadstar Ravine, Dominion 75404 in Owanee Basin) are instance portals whose
  # InstancePortal row (262) names no world, so the portal was refused with unknown_destination.
  test "the Transits to Palaver Point take anyone to Palaver Point (WorldLocation2 53094)" do
    {:ok, arrival} = BezgelorData.Store.get_world_location(53_094)

    for transit <- [75_392, 75_404] do
      # The portal row alone has no destination: the exit unit is what moves the player.
      assert BezgelorWorld.Instances.portal(transit) == {:error, :unknown_destination}

      # Quest-free, as the portal path reads it (`Instances.portal_or_exit_unit/1`).
      assert %{quest: nil, to: to} = ObjectiveTeleports.exit_unit(transit, nil)
      assert to.world_id == 3519
      assert to.world_zone == 6016
      assert to.position == {arrival.position0, arrival.position1, arrival.position2}

      # A player on the quest is served by the same entry.
      assert %{quest: nil} = ObjectiveTeleports.exit_unit(transit, log([{10_588, [0, 0, 0]}]))
    end
  end

  # Reports 1495 and 1508: the "Black Hoods Sewer Exit" (Creature2 33186) at the far end of the Poxbrew Enclave's
  # cave did nothing when clicked, and players were stuck in the cave. Its activate spell (Spell4 31722) is Activate
  # only, as is the Enclave's other exit (34097), and both say "Exiting the Poxbrew Enclave": it leads out the way
  # the Enclave does, to the Wishing Well the player came in by.
  test "the Black Hoods Sewer Exit takes anyone out of the Poxbrew Enclave, to the Wishing Well" do
    {:ok, well} = BezgelorData.Store.get_world_location(9306)

    assert %{quest: nil, to: to} = sewer = ObjectiveTeleports.exit_unit(33_186, nil)
    assert to.world_id == 22
    assert to.position == {well.position0, well.position1, well.position2}

    # the same way out as the Enclave's own exit, for a player on a quest too
    assert ObjectiveTeleports.exit_unit(34_097, nil).to == to
    assert ObjectiveTeleports.exit_unit(33_186, log([{5616, [1]}])) == sewer

    # out of the cave: the arrival is on the surface, more than 100 m above the exit
    assert elem(to.position, 1) - -1016.051 > 100.0
  end

  test "every entry of the table with a destination loads; a known gap (to: null) does not" do
    table = ObjectiveTeleports.all()
    entries = Enum.flat_map(table.by_quest, &elem(&1, 1)) ++ Map.values(table.units) ++ Enum.concat(Map.values(table.placed))

    # The eight hand-written entries with a destination (Enter the Station's two, Last Resistance, A Daring
    # Escape, Camp Icefury's ship controls, the Celestion portal, the whirlwind of 5515, the Woodhaven
    # hoverbike) and the generated
    # one (13949), the Recombination Chamber's Exit Teleporter (33884, issue 2747), and five doors with their ways back (ten units: four Eastern, Deadrock
    # Prison's trap door), five more doors with theirs (ten units: the Slave Den, the Whitevale Geyser,
    # the Spider Burrow, the Exile War Room's levers, Viscera Enclave's vending machine) and the
    # Ikthian Expressway's two teleporters home, and Psychic Rescue's five (the portal in each camp,
    # the one out for each quest and for anyone else), and Solid Gold Gangster's way onto Lady
    # Lugwrench (15134; its way back is the ship's own unit), and two Explorer doors with their ways
    # back from the generator's `explorer_door` rule (four units: Fortune's Fool, Snow Sprout Farm into
    # Flurry's Pass), and the Abandoned Protostar Tunnel into Prosperity Caverns with its way back, and Walk
    # Like a Pirate Day's two Transits to Palaver Point (Exile 75392, Dominion 75404), the zone exits for
    # anyone (the Ship Controls of Crimson Isle 39962 and Camp Icefury 27196, Levian Bay's Navigation Controls
    # 46980, First Strike Mine's Escape Tunnel 69892), the consoles back to the starting zones (Tremor
    # Ridge's 45102, Bloodfire Village's 45366), and the portal back from Celestion (37049, not yet tried in the
    # client). (The capital ships to Whitevale are transport ships now, transport_ships.json.) Plus the
    # Poxbrew Enclave's Black Hoods Sewer Exit (33186, reports 1495 and 1508), and the New Imperial Museum of
    # Illium's way in from the spaceport and way out (62464, 62465; reports 1671, 1721). The explorer_door
    # rule also writes the Explorer doors whose units have a prompt and no activate spell (18 units, 9 pairs,
    # issue 922: the Necrohive Entrance 26655, the Chua exits 25037 and 25038, ...), and the Harmonious Portal's
    # way to the Keeper's Sanctuary (59643, quest 9068, bez-933). Plus the Sylvan Glade Spider Burrow into
    # Shadow Queen's Den and its way back (48214, 48215; report 2138). Plus the three Special Agent Boyds of The
    # Emissary into Avra's Lair (21688, 27100, 27101; GitHub #2181). Plus the XAS Research Cave's two transfer pods
    # (22819, 22820; reports 2377, 2435). Plus the XAS Warp Pipe from the pond back to the XAS camp (37651; report 2693). Plus the four doors and elevators of the Enigma Chamber (Illium's door 62188 and its way
    # back 62189, the Reception's elevator 62186 and its way back 62187; The Arkship Heist). Plus the twelve units
    # of the Explorer doors of missions 13, 15, 20 and 35: the eight in have neither prompt nor activate spell, the four
    # ways back have both. Plus the Air Vent of
    # Wilderrun's Ancient Crash Site (49609, #2792). Plus the Exanite Resonance Tower: the four quest steps that find
    # the traitor (9179, 9180, 9185, 9186), its control panel for each of them (25454) and the panel back (51123).
    # Plus Mount Tempest's two Secret Doors
    # (20386 down, 20385 up; report 3379).
    # Plus the teleport pad of the Strange Glade (40754, The Gatekeeper; issue 3149).
    # Plus the escape from the Terraformer (13691, 13692; Mutually Assured Destruction, issue 3349).
    # Plus the eight consoles of the crashed ships of Western Grimvault: into and out of each ship and each department
    # behind the sick bays (issues 2536 and 3267). Plus Boyd's prompt for quest 5112 (21969) and the Boyd inside
    # Avra's Lair, the way out (21971; GitHub #2880).
    # Plus the Surface Portal out of the Nursery (54034; The Never-Ending Corruption, issue 3265).
    # Plus the Portal to Surface of the Genesis Chamber (59947; Descent Into Madness).
    # Plus the Portal to Celestion for a player who is not on its quest (32269).
    # Plus the back door of the ICI's bunker, onto its roof (20368; Escape from Junction Snowshadow, issue 3835).
    # Plus the two panels of Exo-Lab A37's secret room (26475 in, 26476 out; Dark Mysteries, report 4116).
    # Plus the two panels of the Command Centers, into the Rotted Depths (39084, 40717; missions 2210 and 2379).
    # Plus the Lost Caverns' three exits to the surface (23264, 23718, 23720; GitHub #2915).
    # Plus the Rusted Vent, the second way of Explorer door 57 (51343).
    # Plus the two Windmill Doors of Galeras (21213 up, 21223 down; GitHub #1452).
    # Plus the Escape Rift at the end of Power by Proxy (54352, quest 9086 achieved; issue 2436).
    # Plus the Eldan Dig Door down into the XT-9 Element Augment Complex (37753; Augment Aggression, issue 3149).
    # Plus the three holes into Cragroach Cavern (37812, 37813, 37814) and the ladders back (37804, 37803, 37802; Miner Yeti
    # Report, issue 3149).
    # Plus the pad down into Exo-Lab Z42 (54200; Clean Room, issue 3149).
    # Plus the pad down into Exo-Lab Y23 (54201; Science Without Bounds, issue 3149).
    #
    # The number follows the table: every row with a destination loads, a unit once per quest. An Explorer door of
    # two missions has a row for each, with the same destination.
    rows =
      :code.priv_dir(:bezgelor_data)
      |> Path.join("data/objective_teleports.json")
      |> File.read!()
      |> Jason.decode!()
      |> Map.fetch!("teleports")
      |> Enum.filter(& &1["to"])

    {unit_rows, step_rows} = Enum.split_with(rows, & &1["creature"])
    units = Enum.uniq_by(unit_rows, &{&1["creature"], &1["quest"], &1["from"]})
    assert units == Enum.uniq_by(unit_rows, &{&1["creature"], &1["quest"], &1["from"], &1["to"]})
    assert length(entries) == length(step_rows) + length(units)
    assert length(entries) == 164
    assert Enum.any?(entries, &(&1.creature == 33_186 and &1.quest == nil))
    # (the hoverbike 60247 outside Woodhaven is a ride: vehicle_routes.json)
    refute Enum.any?(entries, &(&1.creature == 60_247))
    assert Enum.any?(entries, &(&1.creature == 37049 and &1.to.world_id == 990))
    refute Enum.any?(entries, &(&1.objective == 11_518))
    for e <- entries, do: assert(is_integer(e.to.world_id) and tuple_size(e.to.position) == 3)
  end

  # The zone's exit marker (45985) lies in the housing of the lever that leads out.
  test "the lever in Thayd leads onto the platform of the Secret Ops Center, not to its zone's exit marker" do
    {:ok, inside} = BezgelorProtocol.Teleport.world_location(46_297)
    {:ok, exit} = BezgelorProtocol.Teleport.world_location(45_985)
    assert %{to: to} = ObjectiveTeleports.exit_unit(62_142, nil)
    assert to.position == inside.position
    assert to.position != exit.position
  end
end
