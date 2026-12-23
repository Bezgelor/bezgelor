defmodule BezgelorWorld.Tutorial.NpeFlowTest do
  @moduledoc """
  The New Player Experience (world 3460) run in a zone instance with the NF
  capture's spawns and the tutorial map script: every step of the Exile chain
  from the cryo start to the departure for Northern Wilds, and the Dominion
  side's extrapolated spawns, guide and departure. The Sim-Turrets run their
  encounter data (Turret Immune until an interrupt gives their Moment of
  Opportunity; `NpeTurretTest` has the details). Every packet the player is
  sent is checked by the client's parser (ScriptCase).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.{Encounter, EncounterSpec}
  alias BezgelorWorld.Scripts.TutorialMap
  alias BezgelorWorld.Spell.Unit

  @start {29.13, -853.87, -560.19}

  setup do
    id = 60_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 3460,
        instance_id: 700_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, TutorialMap, nil} | turret_bindings()]
      )

    {:ok, id: id, zone: zone}
  end

  # The Sim-Turrets' encounter scripts (new-player-experience.json), as the registry binds them.
  defp turret_bindings do
    for {_source, spec} <- EncounterSpec.load_instance_encounters(), spec.creature_id in [73_494, 74_862],
        do: {:creature, [spec.creature_id], Encounter, spec}
  end

  defp quest(id, quest_id), do: id |> MemoryStore.dump() |> get_in([:quests, quest_id])
  defp state(id, quest_id), do: (quest(id, quest_id) || %{})[:state]

  defp await_state(id, quest_id, expected, timeout \\ 3_000) do
    eventually(fn -> state(id, quest_id) == expected end, timeout) ||
      flunk("quest #{quest_id}: #{inspect(quest(id, quest_id))}, expected #{expected}")
  end

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    # The quest/location work happens in the zone process.
    _ = Instance.info(zone)
  end

  defp unit(zone, creature_id, near, range \\ 400.0) do
    case creatures_of(zone, creature_id, near, range) do
      [c | _] -> c.entity.guid
      [] -> flunk("no creature #{creature_id} near #{inspect(near)}")
    end
  end

  # Each is killed by the player's own cast (the Warrior's builder, the real
  # damage path with its faction and target checks): it is set 2 units in front
  # of the player, its health lowered so that a hit or two is enough.
  defp kill(zone, guid, creature_id, near, n) do
    targets = zone |> creatures_of(creature_id, near, 200.0) |> Enum.take(n)
    assert length(targets) == n, "#{length(targets)} of #{n} creatures #{creature_id} near #{inspect(near)}"

    Enum.each(targets, fn c ->
      move(zone, guid, c.entity.position)
      strike_down(zone, guid, c.entity.guid)
    end)

    _ = Instance.info(zone)
  end

  @warrior_builder 18_309

  # The target, 2 units in front of the player (Telegraph's facing), a fresh AI
  # anchored there (no leash back to where it fought before), at most 1 health.
  defp place(zone, guid, target) do
    {:ok, me} = Instance.get_entity(zone, guid)
    {yaw, _, _} = me.rotation
    front = BezgelorCore.Telegraph.point_for_telegraph(me.position, yaw + :math.pi() / 2, 2.0)

    Instance.update_creature(zone, target, fn c ->
      %{c | entity: %{c.entity | position: front, health: min(c.entity.health, 1)}, ai: BezgelorCore.AI.new(front, wander_enabled: false)}
      |> Map.put(:spawn_position, front)
      |> Map.delete(:leash_position)
      # and no move under way: a creature's position is its move's (`CreatureCombat.current_position/2`),
      # so the next tick would put it back at the end of the last one, metres away
      |> Map.delete(:move)
    end)
  end

  defp strike_down(zone, guid, target) do
    dead? = fn ->
      case Instance.get_creature(zone, target) do
        %{entity: %{health: h}} -> h <= 0
        _ -> true
      end
    end

    killed =
      Enum.reduce_while(1..10, false, fn n, _ ->
        # The lane's other sims join in: the level 1 player is kept standing. The
        # target is set in front again each time (it moves while it fights).
        :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000, max_health: 100_000})
        place(zone, guid, target)
        Instance.cast_spell(zone, guid, %{spell4_base_id: @warrior_builder, target_id: target, client_cast_id: n})
        if eventually(dead?, 1_500), do: {:halt, true}, else: {:cont, false}
      end)

    c = Instance.get_creature(zone, target)
    {:ok, me} = Instance.get_entity(zone, guid)

    assert killed,
           "ten casts did not kill #{c.entity.creature_id} (health #{c.entity.health}, at #{inspect(c.entity.position)}); " <>
             "the player: health #{me.health} at #{inspect(me.position)}"
  end

  @kick 38_017
  @turret_moo 85_472

  # The Sim-Turrets ("Interrupt the Sim-Turret ... then destroy it"): Turret Immune until
  # an interrupt lands mid-charge. Each is kicked while it charges (Kick has a 20 s
  # cooldown: tried until it is ready), then struck down in its Moment of Opportunity.
  # They stand still: the player goes to them (moving one would reset its AI, and the
  # reset gives it Turret Immune again).
  defp interrupt_and_kill(zone, guid, creature_id, near, n) do
    targets = zone |> creatures_of(creature_id, near, 200.0) |> Enum.take(n)
    assert length(targets) == n, "#{length(targets)} of #{n} turrets #{creature_id} near #{inspect(near)}"

    targets
    |> Enum.with_index()
    |> Enum.each(fn {c, i} ->
      t = c.entity.guid
      stand_facing(zone, guid, c.entity.position, 2.5)

      opened =
        eventually(
          fn ->
            :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000, max_health: 100_000})

            if (tc = Instance.get_creature(zone, t)) && is_integer(tc[:casting_until]) and
                 tc.casting_until > System.monotonic_time(:millisecond),
               do: Instance.cast_spell(zone, guid, %{spell4_base_id: @kick, target_id: t, client_cast_id: 500 + i})

            Process.sleep(500)
            @turret_moo in Unit.from_creature(Instance.get_creature(zone, t)).auras
          end,
          35_000
        )

      assert opened, "turret #{t} was never interrupted"

      killed =
        Enum.reduce_while(1..10, false, fn n, _ ->
          :ok = Instance.update_creature(zone, t, fn tc -> %{tc | entity: %{tc.entity | health: min(tc.entity.health, 1)}} end)
          stand_facing(zone, guid, c.entity.position, 2.0)
          Instance.cast_spell(zone, guid, %{spell4_base_id: @warrior_builder, target_id: t, client_cast_id: 600 + 10 * i + n})

          dead? = fn ->
            case Instance.get_creature(zone, t) do
              %{entity: %{health: h}} -> h <= 0
              _ -> true
            end
          end

          if eventually(dead?, 1_500), do: {:halt, true}, else: {:cont, false}
        end)

      assert killed, "turret #{t} was not destroyed in its Moment of Opportunity"
    end)

    _ = Instance.info(zone)
  end

  # Stand `d` units from `target` (along +x), facing it.
  defp stand_facing(zone, guid, {x, y, z} = target, d) do
    me = {x + d, y, z}
    Instance.player_moved(zone, guid, me, {BezgelorCore.Telegraph.angle_to(me, target), 0.0, 0.0})
    _ = Instance.info(zone)
  end

  # ClientActivateUnitCast on a unit. The activation counts when its activate spell
  # succeeds, so this waits for the cast (up to 2 s here) to end before the player
  # moves on: moving cancels a cast with a cast time.
  defp use_unit(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit)
    Process.sleep(2_300)
    _ = Instance.info(zone)
  end

  # A Departures Terminal's activate spell is a ClientSideInteraction (yes/no):
  # the activation starts the player's cast (ServerSpellStart opens the window),
  # nothing moves until the client answers; "no" fails the cast, "yes" departs. A yes/no
  # window starts as it opens, so the client's first answer is 3 (started), then 0 or 1.
  #
  # The terminal's own ServerSpellStart is waited for, not the first one to arrive: each
  # `enter` here has its own fake connection, and one that is still putting the packets of
  # the fight before through the client's parser goes on delivering them after the player
  # has moved on (on a loaded machine, more than 100 ms apart). The Dominion run took the
  # level-up and combat starts of its lane fight (410, 77398 the level 2 visual of a
  # player by then level 3, 5649, 53865) for the terminal's.
  @terminal_spells [34_680, 34_681, 37_270, 50_279]

  defp depart(zone, guid, terminal) do
    collect_packets(100)
    Instance.activate_unit(zone, guid, terminal)
    {cast_id, spell4_id} = spell_start(await_spell_start(@terminal_spells, 3_000))
    assert spell4_id in @terminal_spells
    refute_received {:teleport_to, _}

    Instance.client_side_interaction(zone, guid, cast_id, 3)
    refute_received {:teleport_to, _}
    Instance.client_side_interaction(zone, guid, cast_id, 0)
    await_packet(:server_spell_interrupted1)
    refute_received {:teleport_to, _}

    Instance.activate_unit(zone, guid, terminal)
    {cast_id, _} = spell_start(await_spell_start(@terminal_spells, 3_000))
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
    await_packet(:server_spell_go)
    await_teleport()
  end

  defp spell_start(payload) do
    r = BezgelorProtocol.PacketReader.new(payload)
    {:ok, cast_id, r} = BezgelorProtocol.PacketReader.read_uint32(r)
    {:ok, spell4_id, _} = BezgelorProtocol.PacketReader.read_bits(r, 18)
    {cast_id, spell4_id}
  end

  defp await_teleport(timeout \\ 3_000) do
    receive do
      {:teleport_to, location} -> location
    after
      timeout -> flunk("no teleport")
    end
  end

  # The whole Exile flow takes about a minute (59 s before a player's Go stopped waiting for the
  # effect delay, 62 s after, on a busy machine), which is the default test timeout.
  @tag timeout: 180_000
  test "Exile: cryo start to the Northern Wilds departure", %{id: id, zone: zone} do
    guid = enter(zone, connection(), id: id, position: @start, character: [level: 1], health: 100_000)

    # Arrival: the cryo cinematic and the first quest, pushed.
    assert_action(zone, {:cinematic, ^guid, BezgelorWorld.Cinematic.NoviceTutorialOnEnter})
    await_state(id, 10_513, 1)
    # The movement and camera popups and Dorian's call (the client raises none itself).
    assert_action(zone, {:tutorial, ^guid, 122})
    assert_action(zone, {:tutorial, ^guid, 124})
    assert_action(zone, {:packet, ^guid, %{communicator_messages_id: 7976}})

    # Navigating Nexus: the three blue circles. The server completes it (no receiver),
    # opens the barrier and pushes part two.
    for p <- [{32.6, -854.6, -544.8}, {54.1, -854.6, -540.2}, {48.8, -851.7, -519.4}], do: move(zone, guid, p)
    await_state(id, 10_513, 3)
    assert_action(zone, {:despawn, {:creature_id, 73_610}})
    await_state(id, 10_527, 1)

    # Part two: the jump platform, the hoverboard projector, the ride's end, the Combat Projector.
    move(zone, guid, {57.4, -847.1, -504.7})
    use_unit(zone, guid, unit(zone, 73_419, {55.9, -848.9, -501.2}))
    move(zone, guid, {48.0, -830.3, 156.5})
    use_unit(zone, guid, unit(zone, 73_735, {48.0, -830.3, 156.5}))
    await_state(id, 10_527, 3)

    # The combat simulation: teleport, the combat cinematic, "accept the quest from Dorian".
    combat = await_teleport()
    # The Exile lane spot the owner named (bez-shn8), with a Dorian beside it: the kill-five area
    # itself (51739) dropped the player among the beasts, and the retail camera spot (51615) is
    # on the ridge, out of sight of the lane (bez-0wb3). The lane's captured Dorian is 364 m away.
    assert combat.world_id == 3460 and combat.position == {-173.1, -879.5, 263.1}
    await_state(id, 10_529, 1)
    # The cinematic waits for the arrival: nothing is played in the old sub-zone, where its
    # packets would reach the client during the loading screen (before ClientEnteredWorld).
    combat_cinematic = fn ->
      Enum.count(actions(zone), &match?({_, {:cinematic, ^guid, BezgelorWorld.Cinematic.NoviceTutorialCombatProjector}}, &1))
    end

    assert combat_cinematic.() == 0
    # The teleport lands (the player leaves the map and is added again): it plays, once.
    {:ok, _} = Instance.leave(zone, guid)
    assert enter(zone, connection(), id: id, position: combat.position, character: [level: 1], health: 100_000, login: false) == guid
    assert_action(zone, {:cinematic, ^guid, BezgelorWorld.Cinematic.NoviceTutorialCombatProjector})
    assert combat_cinematic.() == 1
    # Any other entry (a relog, another teleport) does not play it again.
    {:ok, _} = Instance.leave(zone, guid)
    assert enter(zone, connection(), id: id, position: combat.position, character: [level: 1], health: 100_000) == guid
    _ = Instance.info(zone)
    assert combat_cinematic.() == 1
    # The client can't talk to Dorian at this step (Quest.ClientActivation): coming up to
    # him does it.
    arrival_dorian = {-173.1, -881.5, 275.1}
    dorian = {-167.5, -847.9, 625.6}
    move(zone, guid, arrival_dorian)
    await_state(id, 10_529, 3)
    await_state(id, 10_518, 1)
    assert_action(zone, {:tutorial, ^guid, 363})

    # The Face of the Enemy, in its sequential order: five Virtual Battle Beasts
    # (objective 21286: the "virtual enemies" of the Exile simulation, Dominion-faction
    # on purpose), then the mines, the Sim-Turrets, the Legionnaires.
    kill(zone, guid, 73_464, {-131.1, -875.2, 333.3}, 5)
    for {creature, at} <- [{73_463, {-70.4, -868.6, 383.6}}, {73_667, {-87.9, -868.7, 414.0}}, {73_668, {-119.4, -868.8, 425.0}}] do
      move(zone, guid, at)
      use_unit(zone, guid, unit(zone, creature, at, 10.0))
    end

    interrupt_and_kill(zone, guid, 73_494, {-110.0, -864.7, 485.0}, 2)
    kill(zone, guid, 73_492, {-130.0, -860.0, 560.0}, 3)
    await_state(id, 10_518, 3)

    # A Claim to Stake: Dorian gives it; the Housing Projector moves the player to the skyplot.
    move(zone, guid, dorian)
    Instance.quest_accept(zone, guid, 10_525)
    await_state(id, 10_525, 1)
    use_unit(zone, guid, unit(zone, 73_741, {-176.4, -848.0, 626.1}, 20.0))
    skyplot = await_teleport()
    assert skyplot.position == {1399.85, -494.3, 238.02}
    move(zone, guid, skyplot.position)

    for {creature, n} <- [{73_422, 2}, {73_662, 2}, {73_663, 1}, {73_664, 1}] do
      zone
      |> creatures_of(creature, {1290.0, -494.0, 200.0}, 300.0)
      |> Enum.take(n)
      |> Enum.each(fn c ->
        move(zone, guid, c.entity.position)
        Instance.entity_interact(zone, guid, c.entity.guid)
      end)
    end

    move(zone, guid, {1357.6, -493.6, 166.5})
    await_state(id, 10_525, 2)
    Instance.quest_complete(zone, guid, 10_525, 0, false)
    await_state(id, 10_525, 3)

    # Lots in Store!: the Mission Projector to the Solitude of Secrets; the store steps are optional.
    Instance.quest_accept(zone, guid, 10_540)
    await_state(id, 10_540, 1)
    move(zone, guid, {1373.3, -494.3, 149.9})
    use_unit(zone, guid, unit(zone, 73_743, {1373.3, -494.3, 149.9}, 20.0))
    solitude = await_teleport()
    move(zone, guid, solitude.position)
    await_state(id, 10_540, 2)
    move(zone, guid, {611.1, -399.6, 283.2})
    Instance.quest_complete(zone, guid, 10_540, 0, false)
    await_state(id, 10_540, 3)

    # Servicing Circuitry: three switches.
    Instance.quest_accept(zone, guid, 10_519)
    await_state(id, 10_519, 1)

    for {creature, at} <- [{73_498, {577.8, -426.0, 234.0}}, {74_745, {539.5, -426.0, 262.7}}, {74_746, {513.2, -426.0, 257.4}}] do
      move(zone, guid, at)
      use_unit(zone, guid, unit(zone, creature, at, 10.0))
    end

    await_state(id, 10_519, 2)
    move(zone, guid, {611.1, -399.6, 283.2})
    Instance.quest_complete(zone, guid, 10_519, 0, false)
    await_state(id, 10_519, 3)

    # Deconstruct the Construct: the manifestations (the zone credits passing through,
    # Zone.PassThrough), the platform (the construct appears), the kill, the Cryo Projector
    # to the docking bay. The player stands on the walkway at each manifestation (its
    # direction marker, WorldLocation2 51700 / 51699 / 51698), 4.7 to 5.1 m above its spawn
    # point, where a client is: not at the spawn point under the walkway.
    Instance.quest_accept(zone, guid, 10_520)
    await_state(id, 10_520, 1)

    for at <- [{465.2, -405.5, 280.7}, {482.6, -416.3, 296.2}, {508.6, -424.2, 294.1}] do
      move(zone, guid, at)
      Process.sleep(400)
    end

    assert eventually(fn -> Enum.at(quest(id, 10_520).objectives, 0) == 3 end, 3_000)
    move(zone, guid, {508.6, -424.2, 294.1})
    move(zone, guid, {473.0, -393.2, 255.8})
    assert eventually(fn -> creatures_of(zone, 73_499, {429.3, -388.9, 253.8}, 60.0) != [] end, 2_000)
    kill(zone, guid, 73_499, {429.3, -388.9, 253.8}, 1)
    move(zone, guid, {389.0, -383.6, 251.6})
    use_unit(zone, guid, unit(zone, 73_745, {389.0, -383.7, 251.6}, 10.0))
    docking = await_teleport()
    move(zone, guid, docking.position)
    await_state(id, 10_520, 2)
    move(zone, guid, {-4316.0, -446.8, -4100.3})
    Instance.quest_complete(zone, guid, 10_520, 0, false)
    await_state(id, 10_520, 3)

    # Bon Voyage: the briefing, then the Northern Wilds terminal takes the player to Nexus.
    Instance.quest_accept(zone, guid, 10_528)
    await_state(id, 10_528, 1)
    move(zone, guid, {-4300.0, -446.8, -4106.2})
    Instance.entity_interact(zone, guid, unit(zone, 73_604, {-4300.0, -446.8, -4106.2}, 10.0))
    move(zone, guid, {-4152.1, -449.6, -4187.1})
    nexus = depart(zone, guid, unit(zone, 73_606, {-4152.1, -449.6, -4187.1}, 10.0))
    assert nexus.world_id == 426
    await_state(id, 10_528, 2)
  end

  # bez-ox4: the Hoverboard Projector's activate spell (86744) is a normal
  # 1500 ms cast, not a ClientSideInteraction. Activating it casts the spell,
  # whose proxy casts the hoverboard's SummonMount (85562): the board is
  # summoned under the player (vehicle 411, creature 58424) and the quest
  # objective credits. Before the fix the activation only credited the
  # objective with no cast, no feedback, and no mount bar spell.
  test "the Hoverboard Projector's activation casts the hoverboard's SummonMount", %{id: id, zone: zone} do
    # Part two, at the projector: quest 10532 accepted with the jump steps done.
    MemoryStore.save_quest(id, %{id: 10_527, state: 3, flags: 0, objectives: [], reset: nil})
    MemoryStore.save_quest(id, %{id: 10_532, state: 1, flags: 0, objectives: [1, 1, 0, 0, 0], reset: nil})

    guid =
      enter(zone, connection(),
        id: id,
        position: {57.4, -847.1, -504.7},
        character: [level: 1],
        health: 100_000
      )

    collect_packets(100)
    projector = unit(zone, 73_419, {55.9, -848.9, -501.2})
    Instance.activate_unit(zone, guid, projector)

    # The player's cast starts (ServerSpellStart carries 86744)...
    {cast_id, spell4_id} = spell_start(await_packet(:server_spell_start))
    assert spell4_id == 86_744

    # ...its 1500 ms execute the hoverboard's SummonMount proxy: the board
    # appears (an entity of creature 58424) and the quest objective credits.
    assert eventually(fn ->
             creatures_of(zone, 58_424, {55.9, -848.9, -501.2}, 400.0) != [] or
               Enum.any?(collect_packets(0), fn {op, _} -> op == :server_vehicle_passenger_add end)
           end, 5_000)

    assert eventually(fn -> Enum.at(quest(id, 10_532).objectives, 2) == 1 end, 3_000)
    _ = cast_id
  end

  # The ride through the rings is the step after the projector's, so a player who got off takes a board again
  # (GitHub #2416, report 2895). The projector went out of view with its own step counted.
  test "a player who leaves the hoverboard takes another from the projector", %{
    id: id,
    zone: zone
  } do
    for quest <- [10_527, 10_532] do
      MemoryStore.reset(id)
      assert {:ok, %{objectives: objectives}} = BezgelorWorld.Quest.Info.get(quest)
      index = Enum.find_index(objectives, &(&1.type == 12 and &1.data == 73_419))
      assert is_integer(index)
      before = List.duplicate(1, index) ++ List.duplicate(0, length(objectives) - index)
      MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 0, objectives: before, reset: nil})

      guid =
        enter(zone, connection(),
          id: id,
          position: {57.4, -847.1, -504.7},
          character: [level: 1],
          health: 100_000
        )

      collect_packets(100)
      projector = unit(zone, 73_419, {55.9, -848.9, -501.2})

      for ride <- 1..2 do
        Instance.activate_unit(zone, guid, projector)

        assert eventually(fn -> mounted?(zone, guid) end, 5_000),
               "ride #{ride} of quest #{quest}: no board"

        assert eventually(fn -> Enum.at(quest(id, quest).objectives, index) == 1 end, 3_000)

        Instance.dismount(zone, guid)
        assert eventually(fn -> not mounted?(zone, guid) end, 3_000)

        # The client offers the projector to a player who is not under the board's spell (prerequisite 41795), so
        # the spell's end reaches it with the ride's.
        packets = collect_packets(200)

        boards =
          for {:server_spell_start, p} <- packets, {cast, 85_562} <- [spell_start(p)], do: cast

        assert boards != [], "ride #{ride} of quest #{quest}: the board's spell did not start"
        finished = for {:server_spell_finish, <<cast::little-32, _::binary>>} <- packets, do: cast

        assert boards -- finished == [],
               "ride #{ride} of quest #{quest}: the board's spell did not end"
      end

      # The quest's later steps are still to do: it is the ride that is taken again, not the step.
      assert %{state: 1} = quest(id, quest)
      Instance.leave(zone, guid)
      _ = Instance.info(zone)
    end
  end

  defp mounted?({world_id, instance_id}, guid) do
    state = GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state)
    get_in(state.player_info, [guid, :mount]) != nil
  end

  test "Dominion: Artemis Zin replaces Dorian, the Dominion lane is populated, Levian Bay departure",
       %{id: id, zone: zone} do
    guid = enter(zone, connection(), id: id, position: @start, character: [faction_id: 166, race: 12, level: 1])
    await_state(id, 10_521, 1)

    # The extrapolated Dominion spawns (Daguns, Artemis in the combat lane and the Solitude).
    assert eventually(fn -> creatures_of(zone, 73_465, {37.9, -875.5, 289.1}, 80.0) != [] end, 2_000)
    assert creatures_of(zone, 74_861, {611.1, -399.6, 283.2}, 5.0) != []
    assert creatures_of(zone, 73_491, {611.1, -399.6, 283.2}, 5.0) == []

    # The Face of the Enemy in the Dominion lane, fought with the player's own casts:
    # Daguns (1442), the mines, the Sim-Turrets (219), the Elite Exiles (171).
    for q <- [10_521, 10_532, 10_533], do: MemoryStore.save_quest(id, %{id: q, state: 3, flags: 0, objectives: [], reset: nil})
    artemis = {142.5, -849.5, 544.8}
    ^guid = enter(zone, connection(), id: id, position: artemis, character: [faction_id: 166, race: 12, level: 1], health: 100_000)
    Instance.quest_accept(zone, guid, 10_524)
    await_state(id, 10_524, 1)
    kill(zone, guid, 73_465, {37.9, -875.5, 289.1}, 5)

    for {creature, at} <- [{73_463, {73.0, -872.1, 357.6}}, {73_667, {53.5, -872.1, 374.5}}, {73_668, {43.1, -872.1, 395.2}}] do
      move(zone, guid, at)
      use_unit(zone, guid, unit(zone, creature, at, 10.0))
    end

    interrupt_and_kill(zone, guid, 74_862, {97.5, -864.2, 427.4}, 2)
    assert eventually(fn -> creatures_of(zone, 73_473, {147.0, -855.0, 500.0}, 80.0) != [] end, 2_000)
    kill(zone, guid, 73_473, {147.0, -855.0, 500.0}, 3)
    await_state(id, 10_524, 3)

    # Fast-forward to Bon Voyage (the chain itself is the Exile test's).
    for q <- [10_521, 10_532, 10_533, 10_524, 10_526, 10_541, 10_522, 10_523],
        do: MemoryStore.save_quest(id, %{id: q, state: 3, flags: 0, objectives: [], reset: nil})

    guid2 = enter(zone, connection(), id: id, position: {-3638.4, -437.9, -4357.5}, character: [faction_id: 166, race: 12, level: 3])
    assert guid2 == guid
    Instance.quest_accept(zone, guid, 10_530)
    await_state(id, 10_530, 1)
    Instance.entity_interact(zone, guid, unit(zone, 74_778, {-3638.4, -437.9, -4357.5}, 10.0))
    move(zone, guid, {-3570.5, -436.9, -4316.3})
    assert depart(zone, guid, unit(zone, 74_773, {-3570.5, -436.9, -4316.3}, 10.0)).world_id == 1387
  end
end
