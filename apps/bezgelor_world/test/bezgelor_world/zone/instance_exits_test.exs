defmodule BezgelorWorld.Zone.InstanceExitsTest do
  @moduledoc """
  The ways out of the dungeons, adventures, raids and expeditions, over the data: every exit portal the
  instance data names (`instances/*.json`, `exit_portal`) is a portal the server takes a player out
  through (walked into, with a trigger no smaller than the unit's drawn size; or clicked) and is one of
  two things, and each is asserted where it belongs:

    * a **standing exit**, which the data spawns: it stands in its instance where the data puts it, and
      leads out to the instance's entrance in the open world. A dungeon, adventure or raid with a
      standing exit has it standing from the start, before the first pull.
    * an exit the **map script** owns, marked in the data with `"spawned_by": "script"`: the data gives
      its position but no spawn of it, and the script puts it up (at its end, or from the start where the
      script does that). The tests at the bottom drive each of those scripts to the point it spawns the
      exit and assert the unit stands on the data's position: the Datascape's and the Genetic Archives'
      when their last boss dies, the Initialization Core's and Redmoon Terror's from their start and
      again when their last boss dies, and Fragment Zero's at the end of the expedition. `@script_driven`
      is the list of them; an exit the data gives to a script that no test here drives fails
      "an exit the data gives to a map script has no spawn of its own".

  An instance with no open-world entrance (Bay of Betrayal: a group-finder adventure) has no entrance
  to send a player back to, so its way out is asserted to return the player to the location they entered
  from (the session's, the database's), not to their faction's starting zone.

  Stormtalon's Lair (the owner on vm1, 2026-12-06: "In STL I couldn't leave via the portal"): the client draws a
  portal by the start (map props 154857 Instance_Portal_GRY and 154856 Instance_Vortex_BLU), whose unit is the
  Out portal 23701 (InstancePortal 14, type 2: walked into). The data had no unit there; its only exit (40770)
  appears after Stormtalon, at the far end. The owner walked about the start for two minutes and the log has no
  `[Portal]` line at all: the world had no walk-in pad to step into or pass by.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.ScriptCase
  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3]

  alias BezgelorWorld.Instances
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Instance, PortalPads}

  @kinds ["dungeon", "adventure", "raid", "expedition"]
  # Kinds a group must be able to leave from the start (an expedition ends in its own way).
  @from_the_start ["dungeon", "adventure", "raid"]
  # How far a spawn may stand from the place the instance data gives its exit.
  @placed_within 5.0
  # How far from the open-world entrance (its unit or a trigger where players stand) a way out may land.
  @lands_within 15.0

  # The world of an instance whose exits its map script puts up, and the exit unit that script spawns.
  # Every one of these is driven to its end by the tests at the bottom.
  @script_driven %{
    # Scripts.Datascape: Avatus's death
    1333 => 65_316,
    # Scripts.GeneticArchives: Dreadphage Ohmna's death
    1462 => 54_969,
    # Scripts.RedmoonTerror: from the start, and Laveka's death by her room
    3032 => 75_507,
    # Scripts.InitializationCoreY83: from the start, and the third Operant's death in the boss room
    3040 => 70_392,
    # Scripts.Shiphand.exit_ship/1 (the world's `shiphand.exit` block): the end of the expedition
    3180 => 69_013,
    # Scripts.RuinsOfKelVoreth: Trogun's death (a community tester, retail: not before)
    1336 => 40_771
  }

  defp instances, do: Enum.filter(BezgelorData.Instances.all(), &(&1["kind"] in @kinds))

  defp exits(instance),
    do: Enum.filter(instance["entrances"] || [], &(&1["kind"] == "exit_portal"))

  # An exit the map script puts up: the data holds its position and `"spawned_by": "script"`, no spawn.
  defp script_owned?(exit), do: exit["spawned_by"] == "script"

  defp standing_exits(instance), do: Enum.reject(exits(instance), &script_owned?/1)

  defp open_world_entrances(instance),
    do:
      Enum.filter(
        instance["entrances"] || [],
        &(&1["kind"] == "open_world_portal" and is_list(&1["position"]))
      )

  defp label(i), do: "#{i["slug"]} (#{i["world_id"]})"

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp vec([x, y, z]), do: {x / 1, y / 1, z / 1}

  test "the Out portal of Stormtalon's Lair stands on the portal drawn by the start, walked into, and leads to Galeras" do
    stl = BezgelorData.Instances.for_world(382)
    out = Enum.find(exits(stl), &(&1["creature_id"] == 23_701))
    assert out, "Stormtalon's Lair names no Out portal (23701)"

    assert Enum.any?(
             BezgelorData.Instances.spawns(stl, :normal),
             &(&1.creature_id == 23_701 and &1.phase == 0 and
                 distance(&1.position, {34.52, 21.72, -15.59}) < 1.0)
           ),
           "23701 does not stand from the start on the drawn portal (34.5, 21.7, -15.6)"

    assert PortalPads.walk_in?(23_701)
    assert {:ok, %{direction: :exit}} = Instances.portal(23_701)
    assert [%{position: {_, 13.33, _}, radius: 2.5}] = PortalPads.triggers_of(23_701)

    back = Instances.default_return(382, %{})
    assert back.world_id == 51
  end

  test "every standing exit portal stands in its instance where the data puts it" do
    missing =
      for i <- instances(),
          e <- standing_exits(i),
          spawns = BezgelorData.Instances.spawns(i, :normal),
          not (e["world_id"] in [nil, i["world_id"]] and
                 Enum.any?(spawns, fn s ->
                   s.creature_id == e["creature_id"] and
                     (not is_list(e["position"]) or
                        distance(s.position, vec(e["position"])) <= @placed_within)
                 end)),
          do: "#{label(i)}: exit #{e["creature_id"]}"

    assert missing == [], "standing exits with no unit in their instance: #{inspect(missing)}"
  end

  # The exits the map scripts own (`"spawned_by": "script"`): the data names the position the script puts the
  # unit on, and no spawn of it, so the static test above leaves them to the script tests at the bottom.
  test "an exit the data gives to a map script has no spawn of its own, says so, and a test here drives that script" do
    problems =
      for i <- instances(),
          e <- exits(i),
          script_owned?(e),
          problem <- script_owned_problem(i, e),
          do: "#{label(i)}: exit #{e["creature_id"]} #{problem}"

    assert problems == [],
           "script-owned exits the data or the tests do not account for: #{inspect(problems)}"
  end

  defp script_owned_problem(i, e) do
    spawn =
      Enum.any?(BezgelorData.Instances.spawns(i, :normal), &(&1.creature_id == e["creature_id"]))

    [
      {spawn, "is also a standing spawn, so the data and the script both put it up"},
      {not String.contains?(e["basis"] || "", "script"), "does not name the script in its basis"},
      {Map.get(@script_driven, i["world_id"]) != e["creature_id"],
       "no test here drives the script that spawns it"},
      {not is_list(e["position"]), "has no position for the script to place it on"}
    ]
    |> Enum.filter(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  test "every exit portal takes a player out: an exit portal, walked into with a trigger as wide as the unit, or clicked" do
    unusable =
      for i <- instances(),
          e <- exits(i),
          c = e["creature_id"],
          why = unusable(c),
          do: "#{label(i)}: exit #{c} #{why}"

    assert unusable == [], "exits that cannot take a player out: #{inspect(unusable)}"
  end

  defp unusable(c) do
    cond do
      not match?({:ok, %{direction: :exit}}, Instances.portal(c)) ->
        "is not an exit portal (#{inspect(Instances.portal(c))})"

      PortalPads.clickable_portal?(c) ->
        nil

      not PortalPads.walk_in?(c) ->
        "is neither clicked nor walked into"

      PortalPads.radius_of(c) < Unit.hit_radius(c) ->
        "has a trigger (#{PortalPads.radius_of(c)} m) smaller than its unit (#{Unit.hit_radius(c)} m)"

      true ->
        nil
    end
  end

  # An open-world entrance with no position is not a way out: `Instances.default_return/2` skips it and sends
  # the player to their faction's starting zone (the Supermall's two teleporters were like this until they were
  # given the positions of WorldLocation2 49201 and 49203). An instance whose portals are all unpositioned is not
  # queue-only by choice, so it fails here rather than slipping into the recorded-return test below.
  test "every open-world entrance has the position a way out lands on" do
    unpositioned =
      for i <- instances(),
          entrances = Enum.filter(i["entrances"] || [], &(&1["kind"] == "open_world_portal")),
          entrances != [],
          e <- entrances,
          not is_list(e["position"]),
          do: "#{label(i)}: entrance #{e["creature_id"] || e["label"]}"

    assert unpositioned == [], "open-world entrances with no position: #{inspect(unpositioned)}"
  end

  # The same for every other kind (Drusera's three instances had entrances without one): where the open world has the
  # portal standing, the entrance has its position, and no player without a saved place of entry is sent past it.
  # {instance, creature} => why its entrance has none.
  @placed_without_a_position %{
    {3406, 71_103} => "it stands at two places of world 22; the Dominion's way out is the room's other entrance, 71122"
  }

  test "an entrance whose portal stands in the open world has a position, in every instance" do
    entrances =
      for i <- BezgelorData.Instances.all(),
          %{"kind" => "open_world_portal", "creature_id" => creature, "world_id" => world} = e <- i["entrances"] || [],
          is_integer(creature),
          do: {i["world_id"], creature, world, e["position"]}

    placed =
      for world <- entrances |> Enum.map(&elem(&1, 2)) |> Enum.uniq(), into: %{} do
        # (a world without any spawn data has no portal standing)
        case BezgelorWorld.Zone.Creatures.world_spawn_defs(world) do
          {:ok, defs, _designed} -> {world, MapSet.new(defs, & &1.creature_id)}
          :error -> {world, MapSet.new()}
        end
      end

    missing =
      for {instance, creature, world, position} <- entrances,
          not is_list(position),
          creature in placed[world],
          do: {instance, creature}

    assert Enum.sort(missing) == @placed_without_a_position |> Map.keys() |> Enum.sort()
    # (the check looks at something: the portals of Drusera's three instances)
    assert for({i, c, _, p} <- entrances, i in [2173, 2189, 2352], is_list(p), do: c) |> Enum.sort() ==
             [50_377, 50_402, 50_431, 50_439, 50_853, 50_854]
  end

  test "every way out leads to the instance's entrance in the open world" do
    astray =
      for i <- instances(),
          exits(i) != [],
          entrances = open_world_entrances(i),
          entrances != [],
          back = Instances.default_return(i["world_id"], %{}),
          not Enum.any?(entrances, fn e ->
            places = [vec(e["position"]) | for(t <- e["triggers"] || [], do: vec(t["position"]))]

            back.world_id == e["world_id"] and
              Enum.any?(places, &(distance(&1, back.position) <= @lands_within))
          end),
          do: "#{label(i)} -> world #{back.world_id} #{inspect(back.position)}"

    assert astray == [], "exits that do not lead to their entrance: #{inspect(astray)}"
  end

  # An instance with open-world entrances on both continents (one per faction: Olyssia 22 for the Dominion,
  # Alizar 51 for the Exiles, as the entrances' Creature2 descriptions name them) sends each player out to
  # their own faction's; the first entrance of the document is not everyone's way back.
  test "an instance with entrances on both continents sends each faction out on its own" do
    split =
      for i <- BezgelorData.Instances.all(),
          worlds = i |> open_world_entrances() |> Enum.map(& &1["world_id"]) |> Enum.uniq(),
          length(worlds) > 1,
          do: i

    assert split |> Enum.map(& &1["world_id"]) |> Enum.sort() ==
             [1232, 1319, 2173, 2189, 2352, 3023, 3094, 3180, 3391, 3406]

    wrong =
      for i <- split,
          {faction, continent} <- [{166, 22}, {167, 51}],
          back = Instances.default_return(i["world_id"], %{faction_id: faction}),
          back.world_id != continent,
          do: "#{label(i)}: faction #{faction} -> world #{back.world_id}"

    assert wrong == [], "sent to the other faction's continent: #{inspect(wrong)}"

    # The Supermall's two teleporters: Illium (68653) and Thayd (68654).
    assert %{world_id: 22, position: {-3497.18, -884.964, -991.757}} =
             Instances.default_return(3094, %{faction_id: 166})

    # (Thayd's on the city's ground, not at its marker's height 5.4 m over it: a player sent there would drop)
    assert %{world_id: 51, position: {3717.78, -839.71, -1650.86}} =
             Instances.default_return(3094, %{faction_id: 167})
  end

  # An adventure a group joins through the group finder has no portal in the open world for the way back to
  # land on (no `open_world_portal` entrance at all): the player came from a capital, so the way out returns them
  # to the location they entered from (the session's `instance_return`, the database's
  # `character_instance_returns`), never to their faction's starting zone. `Instances.exit_location/1` is that
  # rule; it skips a saved place that lies inside an instanced world.
  test "an instance with no open-world entrance sends a player out to where they entered, not to their faction's start" do
    queue_only =
      for i <- instances(),
          exits(i) != [],
          Enum.all?(i["entrances"] || [], &(&1["kind"] != "open_world_portal")),
          do: i

    assert queue_only != [], "no instance is queue-only any more: this test asserts nothing"

    for i <- queue_only do
      # entered from Thayd (world 51) through the group finder
      entered_from = %{
        world_id: 51,
        zone_id: 0,
        position: {3717.78, -834.297, -1650.86},
        rotation: {0.0, 0.0, 0.0}
      }

      session = %{
        instance_id: 4,
        world_id: i["world_id"],
        character: %{faction_id: 167},
        instance_return: entered_from
      }

      back = Instances.exit_location(session)

      assert back.world_id == 51,
             "#{label(i)} leaves to world #{back.world_id}, not where the group entered"

      assert back.position == entered_from.position

      default = Instances.default_return(i["world_id"], %{faction_id: 167})

      refute back.world_id == default.world_id,
             "#{label(i)} leaves to the faction's start (world #{default.world_id})"
    end
  end

  # The Protogames Academy stands no exit portal before its end (#893, 2026-12-08): the way out at the start is the Exit
  # Panel of the saucer, which its map script answers (protogames_academy_test), and anywhere else `/c leave`, leaving the
  # group, or the group finder's own leave.
  @no_standing_portal ["protogames-academy"]

  test "every dungeon, adventure and raid the data gives a standing exit has it standing from the start" do
    none =
      for i <- instances(),
          i["kind"] in @from_the_start,
          standing = standing_exits(i),
          standing != [],
          ids = MapSet.new(standing, & &1["creature_id"]),
          not Enum.any?(
            BezgelorData.Instances.spawns(i, :normal),
            &(MapSet.member?(ids, &1.creature_id) and &1.phase == 0)
          ),
          do: label(i)

    assert none == [], "no way out from the start: #{inspect(none)}"
  end

  # Both raids had a way out only where their last boss dies.
  test "who has just arrived in the Datascape or the Genetic Archives has an exit in reach" do
    for {world_id, creature_id} <- [{1333, 30_345}, {1462, 59_200}] do
      instance = BezgelorData.Instances.for_world(world_id)
      exit = Enum.find(standing_exits(instance), &(&1["creature_id"] == creature_id))
      assert exit, "#{label(instance)} has no exit by its start"

      # (the start of the Datascape is high over the platform players drop onto: they stand at the exit's height)
      {_, y, _} = at = vec(exit["position"])
      {x, _, z} = BezgelorData.Instances.start(instance).position
      zone = raid_zone(world_id)
      _player = player_in(zone, {x, y, z})

      assert eventually(fn -> creatures_of(zone, creature_id, at, 1.0) != [] end, 3_000),
             "#{label(instance)}: no unit #{creature_id} before the first pull: #{inspect(script_errors(zone), limit: 3)}"

      assert BezgelorWorld.Interaction.within_reach?({x, y, z}, at)
      assert PortalPads.clickable_portal?(creature_id)
      assert {:ok, %{direction: :exit}} = Instances.portal(creature_id)
    end
  end

  # An instance with no standing exit must say which way out it has: a map script's (the tests at the bottom
  # drive each), or, where the client and the captures name none, its own data says so (the Crimelords of
  # Whitevale: "no standing exit; /c leave"), or the Protogames Academy's Exit Panel of the saucer.
  test "a dungeon, adventure and raid with no standing exit says so: a script spawns one, or the data names /c leave" do
    unexplained =
      for i <- instances(),
          i["kind"] in @from_the_start,
          standing_exits(i) == [],
          not accounted_for?(i),
          do: label(i)

    assert unexplained == [], "no standing exit and nothing says why: #{inspect(unexplained)}"
  end

  defp accounted_for?(i) do
    cond do
      exits(i) != [] -> Enum.all?(exits(i), &script_owned?/1)
      i["slug"] in @no_standing_portal -> true
      true -> Enum.any?(i["notes"] || [], &String.contains?(&1, "no standing exit"))
    end
  end

  # -- the exits the map scripts put up ------------------------------------------------------------
  #
  # Each of these starts the instance the way its script's own test does (the world, every script the
  # registry binds to it, a player) and drives it to the point the script spawns its exit. The unit must
  # then stand on the position the instance data gives the exit, within @placed_within.

  test "the Datascape's exit stands where the data puts it once Avatus dies" do
    exit = script_exit(1333)
    zone = raid_zone(1333, defeated: ["pair_alpha", "pair_beta", "pair_delta"])
    player = player_in(zone, {618.0, -196.0, -174.0})

    assert creatures_of(zone, exit["creature_id"], vec(exit["position"]), 500.0) == [],
           "#{exit["creature_id"]} stands before the kill"

    avatus = unit(zone, 30_505, {618.0, -196.0, -174.0}, 60.0)
    assert avatus, "Avatus is not in the Oculus"
    kill(zone, avatus, player)

    assert eventually(
             fn ->
               creatures_of(zone, exit["creature_id"], vec(exit["position"]), @placed_within) !=
                 []
             end,
             5_000
           ),
           "no exit #{exit["creature_id"]} at #{inspect(exit["position"])} after the kill: #{inspect(script_errors(zone), limit: 3)}"
  end

  test "the Genetic Archives' exit stands where the data puts it once Dreadphage Ohmna dies" do
    exit = script_exit(1462)
    zone = raid_zone(1462)
    player = player_in(zone, {2793.2, -446.44, -119.62})

    assert creatures_of(zone, exit["creature_id"], vec(exit["position"]), 500.0) == [],
           "#{exit["creature_id"]} stands before the kill"

    # the Ohmna seal: the four Malfunctioning minibosses break it
    for {id, at} <- [
          {56_174, {2624.7, -330.8, -376.7}},
          {56_106, {2962.0, -330.8, -376.5}},
          {54_935, {2624.8, -330.8, 135.0}},
          {55_066, {2962.0, -330.8, 134.4}}
        ] do
      miniboss = unit(zone, id, at)
      assert miniboss, "miniboss #{id} is not in the pit"
      kill(zone, miniboss, player)
    end

    ohmna = unit(zone, 49_395, {2793.2, -446.44, -119.62})
    assert ohmna, "Dreadphage Ohmna is not in the pit"
    kill(zone, ohmna, player)

    assert eventually(
             fn ->
               creatures_of(zone, exit["creature_id"], vec(exit["position"]), @placed_within) !=
                 []
             end,
             5_000
           ),
           "no exit #{exit["creature_id"]} at #{inspect(exit["position"])} after the kill: #{inspect(script_errors(zone), limit: 3)}"
  end

  test "the Initialization Core's exit stands where the data puts it, and again in the boss room once the Operants die" do
    exit = script_exit(3040)
    zone = raid_zone(3040)
    player = player_in(zone, {1268.2, -800.5, 845.0})

    # the start's panel: the script puts it up at the data's position, from the start
    assert eventually(
             fn ->
               creatures_of(zone, exit["creature_id"], vec(exit["position"]), @placed_within) !=
                 []
             end,
             3_000
           ),
           "no exit #{exit["creature_id"]} at #{inspect(exit["position"])}: #{inspect(script_errors(zone), limit: 3)}"

    for at <- [{1268.16, -800.51, 830.32}, {1227.63, -800.51, 900.47}, {1308.60, -800.51, 900.56}] do
      operant = unit(zone, 50_472, at)
      assert operant, "an Operant is not at #{inspect(at)}"
      kill(zone, operant, player)
    end

    assert eventually(
             fn ->
               creatures_of(zone, exit["creature_id"], {1268.0, -800.5, 940.0}, @placed_within) !=
                 []
             end,
             5_000
           ),
           "no exit #{exit["creature_id"]} in the boss room after the third Operant dies: #{inspect(script_errors(zone), limit: 3)}"
  end

  test "Redmoon Terror's exit ship stands where the data puts it, and again by Laveka's room once she dies" do
    exit = script_exit(3032)
    zone = raid_zone(3032)
    player = player_in(zone, {-723.72, 186.84, -265.19})

    # the ship beside the start: the script puts it up at the data's position, from the start
    assert eventually(
             fn ->
               creatures_of(zone, exit["creature_id"], vec(exit["position"]), @placed_within) !=
                 []
             end,
             3_000
           ),
           "no exit #{exit["creature_id"]} at #{inspect(exit["position"])}: #{inspect(script_errors(zone), limit: 3)}"

    laveka = unit(zone, 65_997, {-723.72, 186.84, -265.19})
    assert laveka, "Laveka the Dark-Hearted is not in her lair"
    {:ok, :damaged, _} = damage(zone, laveka, player, 10)

    fire(zone, BezgelorWorld.Scripts.RedmoonTerror, :on_signal, [
      "boss_engaged",
      %{"boss" => "laveka"}
    ])

    kill(zone, laveka, player)

    assert eventually(
             fn ->
               creatures_of(zone, exit["creature_id"], {-723.7, 186.8, -225.0}, @placed_within) !=
                 []
             end,
             5_000
           ),
           "no exit #{exit["creature_id"]} by Laveka's room after her death: #{inspect(script_errors(zone), limit: 3)}"
  end

  test "the Ruins of Kel Voreth's exit stands where the data puts it once Trogun is down, not before" do
    alias BezgelorWorld.Scripts.RuinsOfKelVoreth

    exit = script_exit(1336)

    zone =
      start_zone(
        scripts: [{:map, :all, RuinsOfKelVoreth, nil}, {:public_event, [161], RuinsOfKelVoreth.Event, nil}],
        instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []}
      )

    _player = player_in(zone, vec(exit["position"]))

    assert eventually(fn -> public_events(zone)[161] end, 5_000),
           "event 161 did not start: #{inspect(script_errors(zone), limit: 3)}"

    Process.sleep(500)
    assert creatures_of(zone, exit["creature_id"], vec(exit["position"]), 500.0) == [],
           "#{exit["creature_id"]} stands before Trogun is down"

    fire(zone, RuinsOfKelVoreth, :on_signal, [:boss_down, %{boss: "trogun"}])

    assert eventually(
             fn ->
               creatures_of(zone, exit["creature_id"], vec(exit["position"]), @placed_within) != []
             end,
             5_000
           ),
           "no exit #{exit["creature_id"]} at #{inspect(exit["position"])} after Trogun: #{inspect(script_errors(zone), limit: 3)}"
  end

  test "Fragment Zero's exit ship stands where the data puts it when the expedition ends" do
    alias BezgelorWorld.Scripts.FragmentZero

    exit = script_exit(3180)

    zone =
      start_zone(
        scripts: [
          {:map, :all, FragmentZero, nil},
          {:public_event, [680], FragmentZero.Event, nil}
        ]
      )

    _player = enter_sturdy(zone, connection(), position: vec(exit["position"]), id: 7_701)

    assert eventually(fn -> public_events(zone)[680] end, 5_000),
           "event 680 did not start: #{inspect(script_errors(zone), limit: 3)}"

    assert creatures_of(zone, exit["creature_id"], vec(exit["position"]), 500.0) == [],
           "#{exit["creature_id"]} stands before the end"

    assert :ok = activity(zone, {:stop, 680, :success})

    assert eventually(
             fn ->
               creatures_of(zone, exit["creature_id"], vec(exit["position"]), @placed_within) !=
                 []
             end,
             10_000
           ),
           "no exit #{exit["creature_id"]} at #{inspect(exit["position"])} after the end: #{inspect(script_errors(zone), limit: 3)}"
  end

  defp script_exit(world_id) do
    i = BezgelorData.Instances.for_world(world_id)
    assert i, "no instance on world #{world_id}"
    owned = Enum.filter(exits(i), &script_owned?/1)
    assert [exit] = owned, "#{label(i)} gives its script #{length(owned)} exits, not one"
    assert exit["creature_id"] == Map.fetch!(@script_driven, world_id)
    exit
  end

  # A raid instance with every script the registry binds to its world (the map's and every creature's), as
  # the raid's own test starts it; `defeated:` saves encounters, so the raid opens where the test needs it.
  defp raid_zone(world_id, opts \\ []) do
    scripts =
      for b <- Registry.all(),
          b.type in [:creature, :map],
          b.type == :creature or b.id == world_id do
        {b.type, [b.id], b.module, b.args}
      end

    start_zone(
      world_id: world_id,
      instance_id: 760_000 + System.unique_integer([:positive]),
      instance: %{
        kind: :raid,
        owner: nil,
        difficulty: 1,
        defeated: Keyword.get(opts, :defeated, [])
      },
      scripts: scripts
    )
  end

  defp player_in(zone, position, id \\ 7_701) do
    guid = enter(zone, connection(), position: position, id: id, character: [level: 50])
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: 10_000_000, max_health: 10_000_000})
    guid
  end

  defp unit(zone, creature_id, at, range \\ 30.0) do
    eventually(
      fn ->
        case creatures_of(zone, creature_id, at, range) |> Enum.filter(&(&1.ai.state != :dead)) do
          [c | _] -> c.entity.guid
          _ -> nil
        end
      end,
      3_000
    )
  end

  defp kill(zone, guid, killer) do
    assert {:ok, result, _} =
             damage(zone, guid, killer, Instance.get_creature(zone, guid).entity.health + 1)

    assert result == :killed, "#{guid} was #{result}, not killed"
  end

  defp fire(zone, module, hook, args) do
    id = Enum.find_value(script_list(zone), &if(&1.module == module, do: &1.id))
    assert id, "no #{inspect(module)} script in the zone: #{inspect(script_list(zone), limit: 3)}"
    Instance.scripts(zone, {:trigger, id, hook, args})
  end
end
