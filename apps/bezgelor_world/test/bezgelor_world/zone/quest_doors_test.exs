defmodule BezgelorWorld.Zone.QuestDoorsTest do
  @moduledoc """
  Player reports after 1.1.0 (four accounts, levels 14 to 23): five doors into quest interiors, four on the
  Eastern continent (world 22) and one in Algoroc (world 51), did nothing. Their activate spells are Activate
  only, so nothing in the client data moves the player. Each entrance and its way back is an exit unit of `objective_teleports.json` now, for anyone
  (`BezgelorWorld.ObjectiveTeleports`): the entrance lands on the interior zone's exit marker, the exit on the
  marker of the quest step at the entrance.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.{Challenge, ObjectiveTeleports}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Instance, PlayerChallenges}

  @world 22

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  # ClientActivateUnitCast; a ClientSideInteraction prompt, if the spell has one, answered yes. A door
  # without an activation time (Spell4 1817, instant) goes off at once, with no spell start to answer.
  defp press(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> :instant
    end
  end

  defp unit(zone, creature_id, near) do
    assert [creature | _] = creatures_of(zone, creature_id, near, 30.0)
    creature.entity.guid
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # {name, quests in the log, creature, where the player stands, where it lands (the WorldLocation2)}
  @doors [
    {"the Wishing Well ladder into the Poxbrew Enclave (The New Plague)",
     [{5616, 3, [1, 1]}, {5618, 1, [0, 0, 0, 0, 0]}], 24_936, {-2023.8, -882.4, -1697.1},
     {-2126.42, -1014.72, -1817.2}},
    {"the Poxbrew Enclave Exit back to the Wishing Well", [{5618, 1, [0, 0, 0, 0, 0]}], 34_097,
     {-2126.4, -1014.7, -1818.0}, {-2025.87, -882.71, -1699.64}},
    {"the mound into the Malignant Burrow (The Ground Beneath Your Feet)", [{6331, 1, [0, 0]}],
     28_137, {-1576.8, -928.3, -1474.0}, {-1547.18, -1002.87, -1369.01}},
    {"the Malignant Burrow exit back to the mound", [{6331, 1, [1, 0]}], 28_149,
     {-1552.0, -999.0, -1376.0}, {-1569.52, -928.97, -1467.03}},
    {"the Hycrest Basement Door into the Interrogation Center (The Truth Comes Out)",
     [{3753, 1, [1, 0, 0]}], 25_338, {-2363.5, -864.2, -1981.9}, {-2505.56, -923.14, -1830.13}},
    {"the Hycrest Basement Door back out to the barracks", [{3753, 1, [1, 1, 0]}], 25_339,
     {-2504.0, -923.1, -1831.0}, {-2362.07, -864.19, -1982.66}},
    {"the door into Clugg's Panic Room (Put Him Down)", [{6315, 1, [0]}], 28_154,
     {-1580.7, -906.8, -928.8}, {-1612.22, -952.6, -929.18}},
    {"the Panic Room exit back to Clugg's Manor", [{6315, 1, [0]}], 28_158,
     {-1612.2, -952.6, -929.2}, {-1578.94, -906.73, -934.88}}
  ]

  for {name, quests, creature, at, to} <- @doors do
    test "#{name} moves the player", %{id: id} do
      for {quest, state, objectives} <- unquote(Macro.escape(quests)) do
        MemoryStore.save_quest(id, %{
          id: quest,
          state: state,
          flags: 2,
          objectives: objectives,
          reset: nil
        })
      end

      zone =
        start_zone(world_id: @world, instance_id: 800_000 + System.unique_integer([:positive]))

      at = unquote(Macro.escape(at))

      guid =
        enter(zone, connection(), id: id, position: at, character: [level: 18], health: 10_000)

      collect_packets(200)

      press(zone, guid, unit(zone, unquote(creature), at))

      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == @world
      assert distance(location.position, unquote(Macro.escape(to))) < 0.5
    end
  end

  # Algoroc (world 51), "Underground" 5387: the trap door to Professor McManus's Hideout and its Escape Ladder.
  for {name, creature, at, to} <- [
        {"the Deadrock Prison trap door into the hideout", 37_378, {1383.5, -982.1, 119.5},
         {1451.6, -1088.36, 56.18}},
        {"the hideout's Escape Ladder back to the trap door", 37_578, {1452.5, -1088.4, 57.5},
         {1382.81, -982.09, 117.75}}
      ] do
    test "#{name} moves the player", %{id: id} do
      MemoryStore.save_quest(id, %{
        id: 5387,
        state: 1,
        flags: 2,
        objectives: [1, 1, 1, 0],
        reset: nil
      })

      zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))
      at = unquote(Macro.escape(at))

      guid =
        enter(zone, connection(), id: id, position: at, character: [level: 23], health: 10_000)

      collect_packets(200)
      press(zone, guid, unit(zone, unquote(creature), at))

      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == 51
      assert distance(location.position, unquote(Macro.escape(to))) < 0.5
    end
  end

  # "Deadly Samples" (5640, GitHub #3181): a Slank Trap "in the basement" of each of four buildings. The traps stood at the
  # doors outside, and the doors led nowhere. {building, objective index, trap, door outside, where a player stands at it,
  # door inside, the place inside it, the place outside (the objective's marker)}
  @basements [
    {"the barracks", 0, 33_934, 24_470, {-2366.1, -867.8, -2001.5}, 24_480,
     {-2373.36, -899.51, -1965.5}, {-2365.1, -867.84, -2001.69}},
    {"the church", 1, 33_935, 24_467, {-2271.0, -871.8, -1905.9}, 24_477,
     {-2281.32, -898.79, -1877.12}, {-2270.08, -871.85, -1906.06}},
    {"the town hall", 2, 33_937, 24_468, {-2512.8, -886.5, -1800.6}, 24_478,
     {-2505.56, -923.14, -1782.5}, {-2513.72, -886.46, -1799.73}},
    {"the Governor's Residence", 3, 33_938, 24_469, {-2596.5, -866.2, -1934.5}, 24_479,
     {-2593.82, -894.5, -1901.17}, {-2595.72, -866.21, -1935.09}}
  ]

  for {building, index, trap, outside, at, inside, landing, back} <- @basements do
    test "the basement of #{building}: the door leads in, the trap is there, and the door leads out",
         %{id: id} do
      index = unquote(index)

      MemoryStore.save_quest(id, %{
        id: 5640,
        state: 1,
        flags: 2,
        objectives: for(n <- 0..3, do: if(n < index, do: 1, else: 0)),
        reset: nil
      })

      zone =
        start_zone(world_id: @world, instance_id: 800_000 + System.unique_integer([:positive]))

      at = unquote(Macro.escape(at))
      landing = unquote(Macro.escape(landing))

      guid =
        enter(zone, connection(),
          id: id,
          position: at,
          character: [level: 18, faction_id: 166],
          health: 10_000
        )

      collect_packets(200)

      press(zone, guid, unit(zone, unquote(outside), at))
      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == @world
      assert distance(location.position, landing) < 0.5

      # The trap is in the room under the stairs, not at the door outside.
      trap = unit(zone, unquote(trap), landing)

      assert [%{entity: %{position: {x, y, z}}}] =
               creatures_of(zone, unquote(trap), landing, 30.0)

      assert creatures_of(zone, unquote(trap), at, 5.0) == []
      Instance.player_moved(zone, guid, {x + 1.5, y, z}, {0.0, 0.0, 0.0})
      collect_packets(200)
      press(zone, guid, trap)

      assert eventually(
               fn ->
                 %{quests: %{5640 => quest}} = MemoryStore.dump(id)
                 Enum.at(quest.objectives, index) == 1 or quest.state != 1
               end,
               8_000
             )

      Instance.player_moved(zone, guid, landing, {0.0, 0.0, 0.0})
      collect_packets(200)
      press(zone, guid, unit(zone, unquote(inside), landing))
      assert_receive {:teleport_to, location}, 8_000
      assert distance(location.position, unquote(Macro.escape(back))) < 0.5
    end
  end

  # Five more doors whose activate spells are Activate only, each with its way back: the units, the
  # places they lead to and the client's own pairings (designed-values.md, "Objective teleports: five
  # more doors"). {name, world, creature, where the player stands, where it lands (the WorldLocation2)}
  @more_doors [
    {"the Slave Den entrance in the Toiling Fields (Breaker of Bonds)", 22, 27_568,
     {-1683.8, -919.9, -806.5}, {-1663.04, -943.42, -1021.0}},
    {"the Slave Den exit back to the Toiling Fields", 22, 28_160, {-1661.2, -942.2, -1020.9},
     {-1682.2, -920.47, -804.3}},
    {"the Whitevale Geyser into Flurry's Pass", 51, 24_927, {3870.6, -982.1, 168.6},
     {3628.58, -1057.25, 7.76}},
    {"the Flurry's Pass Geyser back to the Blasted Fields", 51, 24_928, {3621.7, -1057.3, 14.2},
     {3865.24, -984.8, 173.34}},
    {"the Spider Burrow into Shadow Queen's Den (Invading Arachnids, Silk Prison)", 51, 47_690,
     {2427.0, -937.5, -2213.3}, {2456.37, -977.4, -2195.91}},
    {"the Burrow to Celestion back to the Verdant Vale", 51, 47_691, {2451.5, -977.9, -2193.9},
     {2426.32, -936.94, -2211.11}},
    {"the Thayd lever down to the Exile War Room", 51, 62_142, {3871.8, -892.3, -3067.0},
     {3757.7, -1103.81, -1340.56}},
    {"the Exile War Room lever back to Pilgrim's Promenade", 51, 62_159,
     {3769.8, -1104.0, -1346.2}, {3871.8, -892.13, -3067.43}},
    {"the Dusty Vending Machine into Viscera Enclave (Painting a Picture)", 51, 22_832,
     {2703.2, -950.6, -999.0}, {2680.48, -1005.74, -941.57}},
    {"the Enclave Exit back to the Abandoned Lodge", 51, 22_833, {2687.4, -1004.1, -940.6},
     {2705.84, -950.43, -995.8}}
  ]

  for {name, world, creature, at, to} <- @more_doors do
    test "#{name} moves a player with no quest", %{id: id} do
      world = unquote(world)

      zone =
        start_zone(world_id: world, instance_id: 800_000 + System.unique_integer([:positive]))

      at = unquote(Macro.escape(at))

      guid =
        enter(zone, connection(), id: id, position: at, character: [level: 50], health: 10_000)

      collect_packets(200)
      press(zone, guid, unit(zone, unquote(creature), at))

      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == world
      assert distance(location.position, unquote(Macro.escape(to))) < 0.5
    end
  end

  # The crashed ships of Western Grimvault (reports 3045 and 3549, issues 2536 and 3267) and the department
  # behind each sick bay: consoles whose prompts are Activate only.
  # {name, creature, where the player stands, where it lands (the WorldLocation2)}
  @ship_doors [
    {"the Fist of Azrion Entry Console", 38_466, {691.1, -1009.3, -4120.0},
     {1533.38, -1529.92, -4261.98}},
    {"the Fist of Azrion Exit Console", 38_467, {1535.6, -1529.7, -4266.8},
     {691.09, -1009.31, -4120.0}},
    {"the Widowmaker Entry Console", 46_791, {804.7, -1044.6, -4141.8},
     {2030.7, -1530.09, -4262.52}},
    {"the Widowmaker Exit Console", 46_792, {2035.6, -1529.7, -4266.8},
     {804.7, -1044.56, -4141.81}},
    {"the Department YYZ Entry Console", 38_482, {1255.0, -1426.1, -4134.9},
     {977.87, -1345.33, -3919.71}},
    {"the Department YYZ Exit Console", 38_481, {982.5, -1345.5, -3915.6},
     {1255.02, -1426.26, -4136.61}},
    {"the Department 5150 Entry Console", 46_796, {1754.3, -1426.1, -4135.0},
     {977.87, -1345.48, -3707.23}},
    {"the Department 5150 Exit Console", 46_797, {982.5, -1345.5, -3707.6},
     {1754.56, -1426.26, -4137.42}}
  ]

  for {name, creature, at, to} <- @ship_doors do
    test "#{name} moves a player with no quest", %{id: id} do
      zone =
        start_zone(world_id: 1061, instance_id: 800_000 + System.unique_integer([:positive]))

      at = unquote(Macro.escape(at))

      guid =
        enter(zone, connection(), id: id, position: at, character: [level: 50], health: 10_000)

      collect_packets(200)
      press(zone, guid, unit(zone, unquote(creature), at))

      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == 1061
      assert distance(location.position, unquote(Macro.escape(to))) < 0.5
    end
  end

  # Retest r11 E1 (2026-12-03): the trap door credits "Enter the Hideout" (13895), after which no step of
  # 5387 uses it, so it was hidden from the player as a spent unit (bez-g3x) for its 5 minute respawn: a
  # player who climbed back out before killing McManus found no door. A door is used again; it stays.
  test "the Deadrock trap door that credited its step stays in view to go back in", %{id: id} do
    MemoryStore.save_quest(id, %{
      id: 5387,
      state: 1,
      flags: 2,
      objectives: [1, 1, 0, 0],
      reset: nil
    })

    zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))
    at = {1383.5, -982.1, 119.5}
    guid = enter(zone, connection(), id: id, position: at, character: [level: 23], health: 10_000)
    collect_packets(200)

    door = unit(zone, 37_378, at)
    press(zone, guid, door)
    assert_receive {:teleport_to, _}, 8_000

    assert [%{objectives: [1, 1, 1, 0]}] =
             id |> MemoryStore.load() |> Enum.filter(&(&1.id == 5387))

    refute_receive {:connection_message, {:hide_creature, ^door}}, 500
  end

  # Player report 3379 (issue 2881), "Calling the Arkship" (4926): the Secret Door on the peak of Mount Tempest
  # (Creature2 20386, "Upper Secret Door", Spell4 1817 Activate only) did nothing. A recording of the live game shows
  # it used with the call made (the quest achieved): the player stands beside the "Lower Secret Door" (20385). The
  # landings are WorldLocation2 15114 and 15115, one beside each door.
  for {name, quests, creature, at, to} <- [
        {"the Secret Door on Mount Tempest down to Tempest Refuge, the arkship called",
         [{4926, 2, [1, 1]}], 20_386, {5249.4, -771.1, -2406.2}, {5294.15, -861.32, -2417.19}},
        {"the Secret Door on Mount Tempest, for a player without the quest", [], 20_386,
         {5249.4, -771.1, -2406.2}, {5294.15, -861.32, -2417.19}},
        {"the Secret Door in Tempest Refuge back up to the peak", [], 20_385,
         {5294.1, -861.3, -2417.2}, {5249.93, -771.06, -2406.69}}
      ] do
    test "#{name} moves the player", %{id: id} do
      for {quest, state, objectives} <- unquote(Macro.escape(quests)) do
        MemoryStore.save_quest(id, %{
          id: quest,
          state: state,
          flags: 2,
          objectives: objectives,
          reset: nil
        })
      end

      zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))
      at = unquote(Macro.escape(at))

      guid =
        enter(zone, connection(), id: id, position: at, character: [level: 17], health: 10_000)

      collect_packets(200)
      press(zone, guid, unit(zone, unquote(creature), at))

      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == 51
      assert distance(location.position, unquote(Macro.escape(to))) < 0.5
    end
  end

  # The race "Scaling Mount Tempest" (184): its start marker is 28 m from the lower door, its finish 4 m from the upper.
  @race 184

  test "the Secret Doors cut from one end to the other, without a loading screen" do
    for door <- [20_386, 20_385],
        do: assert(%{to: %{loading_screen: false}} = ObjectiveTeleports.exit_unit(door, nil))

    refute Map.has_key?(ObjectiveTeleports.exit_unit(22_832, nil).to, :loading_screen)
  end

  test "the lower Secret Door carries nobody up while the race up the mountain runs", %{id: id} do
    {zone, guid} = racer(id, {5294.1, -861.3, -2417.2}, 1114)

    Instance.activity(
      zone,
      guid,
      {:challenge, %{challenge_id: @race, choice: :activate, data: 0}}
    )

    assert eventually(fn -> racing?(zone, guid) end, 3_000)

    press(zone, guid, unit(zone, 20_385, {5294.1, -861.3, -2417.2}))
    refute_receive {:teleport_to, _}, 2_000
  end

  test "coming down by the upper Secret Door does not start the race", %{id: id} do
    {zone, guid} = racer(id, {5249.4, -771.1, -2406.2}, 32)
    # (the check after the entry only records: one more on the peak)
    Process.sleep(2_200)
    press(zone, guid, unit(zone, 20_386, {5249.4, -771.1, -2406.2}))
    assert_receive {:teleport_to, location}, 8_000

    Instance.player_relocated(zone, guid, location.position, nil)
    Instance.zone_entered(zone, guid, 1114)
    Process.sleep(3_200)
    refute racing?(zone, guid)

    # Whoever then walks away and in again, into the circle round the start (WorldLocation2 15676), starts it.
    Instance.player_moved(zone, guid, {5245.4, -882.4, -2349.5}, nil)
    assert eventually(fn -> @race not in challenges(zone, guid).inside end, 5_000)
    refute racing?(zone, guid)
    Instance.player_moved(zone, guid, {5315.0, -860.4, -2420.0}, nil)
    assert eventually(fn -> racing?(zone, guid) end, 3_000)
  end

  # An accepted offer has no start-place check: taken along to the peak it would end at the finish at once.
  test "a group member's offer of the race ends when the door lands the player" do
    now = System.system_time(:millisecond)
    other = 415
    {s, _} = Challenge.offered(%Challenge{inside: MapSet.new()}, @race, 7, now)
    {s, _} = Challenge.offered(s, other, 7, now)

    state = %{
      player_challenges: %{1 => %{challenges: s, character_id: nil, zones: [32]}},
      player_info: %{1 => %{connection: self()}}
    }

    ctx = %{zones: [32], position: {5249.9, -771.1, -2406.7}, world_id: 51}
    {taken, _} = Challenge.accept_shared(s, @race, now, ctx)
    assert Challenge.active?(taken, @race), "without the door the offer starts it"

    state = state |> PlayerChallenges.by_door(1, @race) |> PlayerChallenges.door_landed(1)
    landed = state.player_challenges[1].challenges
    {landed, _} = Challenge.accept_shared(landed, @race, now, ctx)
    refute Challenge.active?(landed, @race)
    assert Map.keys(landed.shares) == [other]
    assert_receive {:"$gen_cast", {:send_packet, :server_challenge_share_timeout, _}}
    refute_receive {:"$gen_cast", {:send_packet, :server_challenge_share_timeout, _}}, 50
  end

  # The door's move can wait at the connection (`BezgelorProtocol.Teleport.wait_ms/1`), after the door was asked.
  test "a race begun between the door's use and the landing ends at the landing, no other does" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.activate(%Challenge{inside: MapSet.new()}, @race, now, %{force: true})
    assert Challenge.active?(s, @race)

    state = %{
      player_challenges: %{1 => %{challenges: s, character_id: nil, zones: [32]}},
      player_info: %{1 => %{connection: self()}},
      zone_id: 51
    }

    # Moved by anything else (a recall): it runs on.
    moved = PlayerChallenges.door_landed(state, 1)
    assert Challenge.active?(moved.player_challenges[1].challenges, @race)

    landed = state |> PlayerChallenges.by_door(1, @race) |> PlayerChallenges.door_landed(1)
    refute Challenge.active?(landed.player_challenges[1].challenges, @race)
    assert_receive {:"$gen_cast", {:send_packet, :server_challenge_result, _}}
  end

  defp racer(id, at, world_zone) do
    zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))
    character = [level: 17, faction_id: 167, world_zone_id: world_zone]
    guid = enter(zone, connection(), id: id, position: at, character: character, health: 10_000)

    assert eventually(
             fn -> match?(%{unlocked: true}, challenges(zone, guid).records[@race]) end,
             5_000
           )

    collect_packets_for(200)
    {zone, guid}
  end

  defp racing?(zone, guid), do: is_map_key(challenges(zone, guid).active, @race)
  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges

  # Player report 2138 (level 11 Exile): the Sylvan Glade Spider Burrow (Creature2 48214, "Surface
  # Entrace - DJU", Spell4 1817 Activate only) did nothing. It leads into Shadow Queen's Den by its micro
  # exit (48215), and the way back lands beside it (WorldLocation2 38759 and 38760).
  for {name, creature, at, to} <- [
        {"the Sylvan Glade Spider Burrow into Shadow Queen's Den", 48_214,
         {2825.5, -914.0, -2675.8}, {2350.69, -1032.52, -1909.88}},
        {"the den's Spider Burrow exit back to Sylvan Glade", 48_215, {2349.0, -1032.5, -1906.0},
         {2827.49, -913.3, -2680.4}}
      ] do
    test "#{name} moves a level 11 player with no quest", %{id: id} do
      zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))
      at = unquote(Macro.escape(at))

      guid =
        enter(zone, connection(), id: id, position: at, character: [level: 11], health: 10_000)

      collect_packets(200)
      press(zone, guid, unit(zone, unquote(creature), at))

      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == 51
      assert distance(location.position, unquote(Macro.escape(to))) < 0.5
    end
  end

  test "a player with none of the quests can use a door and leave by its exit", %{id: id} do
    zone = start_zone(world_id: @world, instance_id: 800_000 + System.unique_integer([:positive]))
    at = {-1580.7, -906.8, -928.8}
    guid = enter(zone, connection(), id: id, position: at, character: [level: 18], health: 10_000)
    collect_packets(200)

    press(zone, guid, unit(zone, 28_154, at))
    assert_receive {:teleport_to, location}, 8_000
    assert distance(location.position, {-1612.22, -952.6, -929.18}) < 0.5
  end
end
