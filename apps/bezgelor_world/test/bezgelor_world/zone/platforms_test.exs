defmodule BezgelorWorld.Zone.PlatformsTest do
  @moduledoc """
  The captured moving platforms (`BezgelorWorld.Zone.Platforms`): Exo-Site N22's lifts (player reports 1000, 1015,
  1288, 1290), Walker's Bluff's in Thayd (report 1188) and every other captured Platform unit with a spline are
  spawned and run along their paths without being called.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{Entity, Spline}
  alias BezgelorProtocol.{CreatureMovement, CreatureView}
  alias BezgelorWorld.Zone.{Creatures, Platforms}

  @n22 33_523
  @walkers_bluff [52_712, 54_530]
  @ferry 23_206
  @door 53_573
  @skyboat 20_236
  # The N22 lift under report 1000's feet.
  @n22_at {3125.0, -946.0, -1792.0}

  defp defs(world) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world)
    Enum.filter(defs, & &1[:platform_spline])
  end

  defp loaded(world, now) do
    {_, cs} = Creatures.load_spawns(Creatures.new(world), spawns: defs(world))
    Platforms.index(cs, now)
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp find({creatures, platforms}, creature_id, near) do
    creatures
    |> Creatures.list()
    |> Enum.filter(&(&1.entity.creature_id == creature_id))
    |> Enum.min_by(&dist(&1.spawn_position, near))
    |> then(&{&1, Map.fetch!(platforms, &1.entity.guid)})
  end

  test "every captured platform with a path is spawned, the doors aside" do
    counts = for world <- [22, 51, 1061], into: %{}, do: {world, length(defs(world))}
    # 51: 46 captured, less the 4 that a designed lift is (Zone.Lifts, world_lifts_test.exs), and the 4 added ones
    assert counts == %{22 => 22, 51 => 46, 1061 => 25}

    ids = for world <- [22, 51, 1061], d <- defs(world), uniq: true, do: d.creature_id
    assert length(ids) == 22
    refute @door in ids

    assert Enum.count(defs(51), &(&1.creature_id == @n22)) == 2
    for id <- @walkers_bluff, do: assert(Enum.any?(defs(51), &(&1.creature_id == id)), "#{id}")
    for d <- defs(51), do: assert(d.entity_type == 11 and d.plain and d.keep_height)
  end

  # Issue 3249: a player stood at the foot of the lift path east of Metal Maw Prime's dome, and it had no platform.
  # Four are captured; those on 7367, 7369 and 7371 are a guess (`@uncaptured`).
  test "seven Eldan Elevators run at Augment Facility X426, one of them where the player stood" do
    elevators = Enum.filter(defs(51), &(&1.creature_id == 26_388))

    assert elevators |> Enum.map(& &1.platform_spline.spline_id) |> Enum.sort() ==
             [7355, 7367, 7368, 7369, 7370, 7371, 7372]

    foot = {2060.4, -1029.8, 411.6}
    {_creature, east} = find(loaded(51, 0), 26_388, foot)
    places = for s <- 0..80, do: Platforms.position(east, s * 500)

    # It comes down to where the player stood, and goes up to the level of the dome's floor (y -971).
    assert Enum.any?(places, &(dist(&1, foot) < 2.0))
    assert places |> Enum.map(&elem(&1, 1)) |> Enum.max() > -972.0

    # No two platforms in one shaft.
    for a <- elevators, b <- elevators, a.platform_spline != b.platform_spline do
      [ax, _, az] = a.position
      [bx, _, bz] = b.position
      assert dist({ax, 0.0, az}, {bx, 0.0, bz}) > 20.0
    end
  end

  test "a third platform runs at Exo-Site N22, a guess too" do
    ids = for %{creature_id: 53_664} = d <- defs(51), do: d.platform_spline.spline_id
    assert Enum.sort(ids) == [17_246, 17_247, 17_248]
  end

  test "each one runs without being called" do
    for world <- [22, 51, 1061] do
      {creatures, platforms} = loaded(world, 0)
      assert map_size(platforms) == length(defs(world))

      for {guid, platform} <- platforms do
        creature = Creatures.get(creatures, guid, 0)
        id = creature.entity.creature_id

        # starts by where the capture had it (a round at the start of its spline, below)
        if id not in [@skyboat, @ferry] do
          refute Spline.terminates?(platform.spline), "#{id} stops"

          assert dist(Platforms.position(platform, 0), creature.spawn_position) < 20.0,
                 "#{id} starts far off"
        end

        # and is somewhere else at some time within one cycle, an hour later too
        cycle = trunc(platform.spline.cycle_ms)
        late = if id in [@skyboat, @ferry], do: 0, else: 3_600_000
        positions = for k <- 1..8, do: Platforms.position(platform, late + div(cycle * k, 8))
        assert Enum.any?(positions, &(dist(&1, hd(positions)) > 1.0)), "#{id} stands still"
      end
    end
  end

  test "the ferry goes back on its captured spline and out on the client's other one, and does not turn at the piers" do
    world = loaded(51, 0)
    {creature, ferry} = find(world, @ferry, {1788.0, -1000.0, -207.0})
    assert [{6571, 3}, {6402, 0}] == for({spline, _} <- ferry.legs, do: {spline.spline_id, spline.mode})
    [out, back] = for {spline, _} <- ferry.legs, do: round(spline.cycle_ms)
    round = out + back + 24_000

    {path, _} =
      Enum.map_reduce(0..(round + 5_000)//250, zone(world, creature.spawn_position), fn now, state ->
        state = Platforms.tick(state, now)
        boat = Platforms.get(state, creature.entity.guid)
        {{now, Platforms.position(boat, now), Platforms.heading(boat, now), boat.spline.spline_id}, state}
      end)

    for [{now, {ax, _, az} = a, yaw, id}, {_, {bx, _, bz} = b, next, next_id}] <- Enum.chunk_every(path, 2, 1, :discard) do
      assert dist(a, b) < 4.0, "jumps at #{now}"
      turned = :math.atan2(:math.sin(next - yaw), :math.cos(next - yaw))
      assert abs(turned) < 0.2, "turns by #{turned} at #{now}"
      {dx, dz} = {bx - ax, bz - az}
      way = :math.sqrt(dx * dx + dz * dz)
      ahead = (-:math.sin(yaw) * dx - :math.cos(yaw) * dz) / max(way, 0.01)
      # (at the piers it lies broadside to its way)
      if way > 0.5 and id == next_id do
        if id == 6402, do: assert(ahead > -0.1, "astern at #{now}"), else: assert(ahead < 0.1, "ahead at #{now}")
      end
    end

    # It stands at both piers.
    for from <- [out, out + 12_000 + back], into: [] do
      at = for {now, position, _, _} <- path, now >= from and now <= from + 11_750, do: position
      assert Enum.all?(at, &(dist(&1, hd(at)) < 0.01))
    end
  end

  # The state of a zone with `loaded/2`'s platforms and one player, in view of nobody.
  defp zone({creatures, platforms}, player_at) do
    %{
      zone_creatures: creatures,
      platforms: platforms,
      players: MapSet.new([1]),
      player_info: %{1 => %{connection: self()}},
      entities: %{1 => %Entity{guid: 1, type: :player, position: player_at}},
      spatial_grid: BezgelorCore.SpatialGrid.new(50.0)
    }
  end

  # Thermock Lake's dock and the smuggler's ship: where the skyboats' two splines meet.
  @dock {4446.0, -946.0, -728.4}
  @ship {4316.9, -767.1, -379.8}
  @up_ms 61_876
  @down_ms 66_199
  @stand_ms 12_000

  defp boats(now) do
    world = loaded(51, now)
    {up, _} = find(world, @skyboat, {4445.3, -927.2, -626.6})
    {down, _} = find(world, @skyboat, {4248.1, -794.7, -442.5})
    {world, up.entity.guid, down.entity.guid}
  end

  test "the skyboats make a round of their two one-way splines, both started at once" do
    {{_, platforms}, up, down} = boats(0)
    ids = fn guid -> for {spline, _} <- platforms[guid].legs, do: spline.spline_id end
    assert ids.(up) == [5475, 6048]
    assert ids.(down) == [6048, 5475]
    assert dist(Platforms.position(platforms[up], 0), @dock) < 0.1
    assert dist(Platforms.position(platforms[down], 0), @ship) < 0.1

    # No other captured platform makes one.
    for world <- [22, 51, 1061], d <- defs(world), d.creature_id not in [@skyboat, @ferry], do: refute(Map.has_key?(d.platform_spline, :legs), "#{d.creature_id}")
  end

  test "a skyboat flies bow first, stands 12 s at each end and goes on from where it stands" do
    {world, up, _down} = boats(0)
    round = @up_ms + @down_ms + 2 * @stand_ms

    {path, _} =
      Enum.map_reduce(0..(round + 5_000)//250, zone(world, @dock), fn now, state ->
        state = Platforms.tick(state, now)
        boat = Platforms.get(state, up)
        {{now, Platforms.position(boat, now), Platforms.heading(boat, now)}, state}
      end)

    at = fn ms -> path |> Enum.find(fn {now, _, _} -> now >= ms end) |> elem(1) end
    for ms <- [@up_ms + 100, @up_ms + 11_500], do: assert(dist(at.(ms), @ship) < 0.1)
    for ms <- [round - 11_500, round - 300], do: assert(dist(at.(ms), @dock) < 0.1)
    assert dist(at.(@up_ms + @stand_ms + 1_000), @ship) > 2.0
    assert dist(at.(round + 1_000), @dock) > 2.0

    # Never a jump, never astern (yaw 0 looks along -z), at every quarter of a second of the round.
    for [{now, {ax, _, az} = a, yaw}, {_, {bx, _, bz} = b, _}] <- Enum.chunk_every(path, 2, 1, :discard) do
      assert dist(a, b) < 4.0, "jumps at #{now}"
      {dx, dz} = {bx - ax, bz - az}
      if dx * dx + dz * dz > 0.25, do: assert(-:math.sin(yaw) * dx - :math.cos(yaw) * dz > 0.0, "astern at #{now}")
    end
  end

  test "those who see a skyboat are told when it leaves, along the next spline from its start" do
    {world, up, down} = boats(0)
    BezgelorWorld.CreatureViewers.add(up, self())
    on_exit(fn -> BezgelorWorld.CreatureViewers.remove_all(self()) end)
    due = @up_ms + @stand_ms

    state = world |> zone(@dock) |> Platforms.tick(due - 200)
    refute_received {:"$gen_cast", _}
    # The timer that lets it leave on time.
    assert_receive {:platform_leaves, ^up}, 1_000
    assert Platforms.leave(state, up, due - 1) == state

    state = Platforms.leave(state, up, due + 1)
    boat = Platforms.get(state, up)
    assert {boat.spline.spline_id, boat.started} == {6048, due}
    # (what a player who comes now is sent goes by the unit's own record)
    assert Creatures.get(state.zone_creatures, up, 0).platform == boat

    # (the packet's second number is the time it was made)
    timeless = fn <<unit::binary-size(4), _time::binary-size(4), rest::binary>> -> {unit, rest} end
    assert_received {:"$gen_cast", {:send_packet, :server_entity_command, data}}
    assert timeless.(data) == timeless.(CreatureMovement.encode(up, CreatureMovement.platform_commands(boat.spline, 1)))
    assert Platforms.get(state, down).spline.spline_id == 6048
  end

  test "a round nobody watched is where it would be" do
    {world, up, _down} = boats(0)
    round = @up_ms + @down_ms + 2 * @stand_ms
    boat = world |> zone(@dock) |> Platforms.tick(1_000 * round + 10_000) |> Platforms.get(up)
    assert boat.spline.spline_id == 5475
    assert_in_delta boat.started, 1_000 * round, 4_000
  end

  test "a rider who stands still stays on the boat through its stand and the change of spline" do
    {world, up, _down} = boats(0)
    aboard = {2.0, 1.5, 4.0}
    boat = elem(world, 1)[up]
    state = zone(world, Platforms.to_world(boat, 30_000, aboard)) |> Platforms.platform_changed(1, up, 30_000)

    state =
      Enum.reduce(30_250..(@up_ms + @stand_ms + 20_000)//250, state, fn now, state ->
        state = Platforms.tick(state, now)
        boat = Platforms.get(state, up)
        assert dist(state.entities[1].position, Platforms.to_world(boat, now, aboard)) < 0.01, "off the deck at #{now}"
        state
      end)

    assert Platforms.get(state, up).spline.spline_id == 6048
    # Their connection is told where they are, once a second.
    told = Stream.repeatedly(fn -> receive do {:ridden, ^up, at} -> at after 0 -> nil end end) |> Enum.take_while(& &1)
    assert_in_delta length(told), div(@up_ms + @stand_ms + 20_000 - 30_000, 1_000), 1

    # Stepping off ends it.
    off = Platforms.platform_changed(state, 1, 0, 100_000)
    assert Platforms.tick(off, 100_250).entities[1].position == state.entities[1].position
  end

  test "a platform in a reversed mode faces half round from its nodes, as the client draws it" do
    {_, rock} = find(loaded(51, 0), 47_261, {3700.0, -940.9, 284.5})
    assert {rock.spline.spline_id, rock.spline.mode} == {14_517, 5}
    {:ok, %{nodes: nodes}} = BezgelorData.Store.get_spline(14_517)
    node = Enum.at(nodes, 1)
    # (its first travelled node, where a reversed round ends and begins)
    off = Platforms.heading(%{rock | started: 0}, 0) - 2 * :math.atan2(node.facing1, node.facing3)
    assert_in_delta abs(:math.atan2(:math.sin(off), :math.cos(off))), :math.pi(), 0.01
  end

  test "the other platforms carry who stands on them too: the tram, which turns by its way" do
    world = loaded(51, 0)
    {creature, _} = find(world, 26_736, {0.0, 0.0, 0.0})
    guid = creature.entity.guid
    boat = elem(world, 1)[guid]
    aboard = {3.0, 2.0, 1.0}
    state = zone(world, Platforms.to_world(boat, 0, aboard)) |> Platforms.platform_changed(1, guid, 0)

    headings =
      Enum.reduce(250..160_000//250, {state, []}, fn now, {state, headings} ->
        state = Platforms.tick(state, now)
        assert dist(state.entities[1].position, Platforms.to_world(boat, now, aboard)) < 0.01, "off the deck at #{now}"
        {state, [Platforms.heading(boat, now) | headings]}
      end)
      |> elem(1)

    assert Enum.max(headings) - Enum.min(headings) > 1.0
  end

  test "a rider of a platform that turns is turned with it" do
    {world, up, _down} = boats(0)
    boat = elem(world, 1)[up]
    # The boat's bow is at -z of its own, at any time of the flight.
    for now <- [1_000, 20_000, 40_000] do
      {x, _, z} = Platforms.position(boat, now)
      {bx, _, bz} = Platforms.to_world(boat, now, {0.0, 0.0, -10.0})
      yaw = Platforms.heading(boat, now)
      assert_in_delta bx - x, -10 * :math.sin(yaw), 1.0e-6
      assert_in_delta bz - z, -10 * :math.cos(yaw), 1.0e-6
    end

    assert abs(Platforms.heading(boat, 0) - Platforms.heading(boat, @up_ms)) > 1.5
  end

  test "a teleport away from the boat ends the ride, and so does the player's going" do
    {world, up, _down} = boats(0)
    state = zone(world, @dock) |> Platforms.platform_changed(1, up, 0)
    here = Platforms.position(Platforms.get(state, up), 0)
    assert Platforms.relocated(state, 1, here, 0).rail_riders == state.rail_riders
    assert Platforms.relocated(state, 1, {0.0, 0.0, 0.0}, 0).rail_riders == %{}

    gone = %{state | entities: %{}}
    assert Platforms.tick(gone, 250).rail_riders == %{}
    assert Platforms.tick(%{state | players: MapSet.new()}, 250).rail_riders == %{}
  end

  test "one in a saddle or in a taxi is not shown standing on the platform" do
    {world, up, _down} = boats(0)
    state = zone(world, @dock) |> Platforms.platform_changed(1, up, 0)
    assert {^up, _} = Platforms.standing_on(state, 1)

    for seat <- [:mount, :taxi] do
      assert Platforms.standing_on(put_in(state.player_info[1][seat], %{}), 1) == nil
      assert {^up, _} = Platforms.standing_on(put_in(state.player_info[1][seat], nil), 1)
    end
  end

  test "a rider the server moves aboard rides on from there; one who is not aboard is not carried" do
    {world, up, _down} = boats(0)
    boat = elem(world, 1)[up]
    state = zone(world, Platforms.to_world(boat, 0, {1.0, 2.0, 3.0})) |> Platforms.platform_changed(1, up, 0)

    moved = Platforms.rider_moved(state, 1, Platforms.to_world(boat, 0, {4.0, 2.0, -5.0}), 0) |> Platforms.tick(20_000)
    assert dist(moved.entities[1].position, Platforms.to_world(boat, 20_000, {4.0, 2.0, -5.0})) < 0.01

    {x, y, z} = Platforms.position(boat, 0)
    away = {x + 300.0, y, z}
    far = zone(world, away) |> Platforms.platform_changed(1, up, 0) |> Platforms.tick(20_000)
    assert far.entities[1].position == away

    # A corner of the largest deck a client names a place on.
    edge = {29.0, 39.0, 29.0}
    aboard = zone(world, Platforms.to_world(boat, 0, edge)) |> Platforms.platform_changed(1, up, 0) |> Platforms.tick(20_000)
    assert dist(aboard.entities[1].position, Platforms.to_world(boat, 20_000, edge)) < 0.01
  end

  test "the N22 lift goes up and down, and a new viewer gets it where it is now" do
    now = System.monotonic_time(:millisecond)
    {creature, lift} = find(loaded(51, now), @n22, @n22_at)

    heights = for s <- 0..120, do: elem(Platforms.position(lift, now + s * 1_000), 1)
    assert Enum.max(heights) - Enum.min(heights) > 40.0

    commands = CreatureMovement.platform_commands(lift.spline, 7_200_000)

    assert %{type: :set_position_spline, mode: 6, spline_id: id, position: t} =
             List.last(commands)

    assert id == lift.spline.spline_id
    assert t >= 0.0 and t < 2.0
    # the same place on the path as the time since the start
    assert dist(
             Spline.position_at(lift.spline, t * lift.spline.cycle_ms),
             Spline.position_at(lift.spline, 7_200_000)
           ) <
             0.01

    assert [{:server_entity_create, _} | rest] = CreatureView.packets_for(creature)
    assert Enum.any?(rest, &match?({:server_entity_command, _}, &1))
  end

  test "a platform turns as its spline says: the client gets the spline's facing with its path" do
    {_creature, lift} = find(loaded(51, 0), @n22, @n22_at)
    commands = CreatureMovement.platform_commands(lift.spline, 7_200_000)

    %{position: t, mode: mode, speed: speed} =
      Enum.find(commands, &(&1.type == :set_position_spline))

    assert %{spline_id: id, position: ^t, mode: ^mode, speed: ^speed} =
             Enum.find(commands, &(&1.type == :set_rotation_spline))

    assert id == lift.spline.spline_id
    refute Enum.any?(commands, &(&1.type in [:set_rotation, :set_rotation_defaults]))
  end

  # Spline2Node facings (quaternions about the up axis) of the paths these units ride.
  @facings [
    # (The N22 lift at 2741 -1647, Spline2 9889, 135 degrees, is a designed lift now: Zone.Lifts, whose
    # facing world_lifts_test.exs checks.)
    # N22 lift at 3125 -1792, Spline2 9978: (0, 0.26627, 0, 0.963899)
    {@n22, @n22_at, 2 * :math.atan2(0.26627, 0.963899)},
    # Walker's Bluff elevator, Spline2 16866: (0, 0.571352, 0, 0.820705) where the capture has it
    {52_712, {4312.0, -714.0, -1607.0}, 2 * :math.atan2(0.571352, 0.820705)}
  ]

  test "a platform is created facing its spline's way, which the capture's rotation (0) is not" do
    loaded = loaded(51, 0)

    for {id, at, yaw} <- @facings do
      {creature, platform} = find(loaded, id, at)
      assert_in_delta elem(creature.entity.rotation, 0), yaw, 1.0e-3, "#{id} at #{inspect(at)}"
      assert_in_delta platform.yaw, yaw, 1.0e-3
    end
  end

  test "the zone's record follows the platform while players are about" do
    {creatures, platforms} = loaded(51, 0)
    {creature, lift} = find({creatures, platforms}, @n22, @n22_at)
    guid = creature.entity.guid
    player = %Entity{guid: 1, type: :player, position: @n22_at}

    state = %{
      zone_creatures: creatures,
      platforms: platforms,
      players: MapSet.new([1]),
      entities: %{1 => player}
    }

    state = Platforms.tick(state, 20_000)

    assert Creatures.get(state.zone_creatures, guid, 0).entity.position ==
             Platforms.position(lift, 20_000)

    empty = Platforms.tick(%{state | players: MapSet.new()}, 33_000)

    assert Creatures.get(empty.zone_creatures, guid, 0).entity.position ==
             Platforms.position(lift, 20_000)
  end

  test "a rider is where the platform is, plus the offset" do
    {_creature, lift} = find(loaded(51, 0), @n22, @n22_at)
    assert Platforms.to_world(lift, 30_000, {0.0, 0.0, 0.0}) == Platforms.position(lift, 30_000)
    {_, y, _} = Platforms.to_world(lift, 30_000, {1.0, 0.5, 0.0})
    assert_in_delta y, elem(Platforms.position(lift, 30_000), 1) + 0.5, 1.0e-6
  end

  # Hycrest Insurrection's train: Population Enforcement Carrier 17741 on the client's spline 4508, 179.7 s long.
  @carrier 17_741
  @train 4508

  defp sent_off(now) do
    creatures = Creatures.new(1149)
    at = [-2584.8, -916.3, -1633.9]
    {{:ok, car}, creatures} = Creatures.spawn_dynamic(creatures, %{creature_id: @carrier, position: at, rotation: {0.0, 0.0, 0.0}, entity_type: 11, keep_height: true})
    {{:ok, guard}, creatures} = Creatures.spawn_dynamic(creatures, %{creature_id: 17_742, position: at, rotation: {0.0, 0.0, 0.0}, entity_type: 13, keep_height: true})
    player = %Entity{guid: 1, type: :player, position: {-2584.8, -910.2, -1633.9}}

    state = %{
      zone_creatures: creatures,
      platforms: %{},
      players: MapSet.new([1]),
      entities: %{1 => player},
      spatial_grid: BezgelorCore.SpatialGrid.new(50.0)
    }

    {:ok, state} = Platforms.start(state, car, @train, now)
    {Platforms.board(state, guard, car, {4.0, 6.1, 13.0}, :math.pi()), car, guard}
  end

  test "a platform sent off back and forth rests at each end and turns round (a lift of Exo-Lab A37)" do
    at = [-5122.45, -1147.0, 372.0]
    spawn = %{creature_id: 35_050, position: at, rotation: {0.0, 0.0, 0.0}, entity_type: 11, keep_height: true}
    {{:ok, lift}, creatures} = Creatures.spawn_dynamic(Creatures.new(22), spawn)
    {:ok, state} = Platforms.start(%{zone_creatures: creatures, platforms: %{}}, lift, 10_568, 0, :back_and_forth)
    platform = Platforms.get(state, lift)

    for {ms, height} <- [{1_000, -1147.0}, {6_000, -1132.7}, {12_500, -1147.0}, {19_700, -1132.7}] do
      {_, y, _} = Platforms.position(platform, ms)
      assert_in_delta y, height, 0.1, "at #{ms} ms"
    end
  end

  test "a platform a script sends off runs its spline once, turned as the road, and what is aboard goes along" do
    {state, car, guard} = sent_off(1_000)
    assert Platforms.get(state, car).spline.mode == 0
    place = &Creatures.get(&1.zone_creatures, &2, 0).entity
    assert_in_delta dist(place.(state, car).position, {-2584.8, -916.3, -1633.9}), 0.0, 0.1

    state = Platforms.tick(state, 61_000)
    platform = Platforms.get(state, car)
    {x, y, z} = Platforms.position(platform, 61_000)
    assert place.(state, car).position == {x, y, z}
    # It looks where it goes (forward is -z at yaw 0).
    {x2, _, z2} = Platforms.position(platform, 62_000)
    {yaw, _, _} = place.(state, car).rotation
    assert :math.cos(yaw - :math.atan2(x - x2, z - z2)) > 0.98
    # The guard keeps its place on the rear deck: 13 m behind, 4 m to the side, 6.1 m up.
    {gx, gy, gz} = place.(state, guard).position
    assert_in_delta gy, y + 6.1, 1.0e-6
    assert_in_delta :math.sqrt((gx - x) ** 2 + (gz - z) ** 2), :math.sqrt(13.0 ** 2 + 4.0 ** 2), 1.0e-6
    assert (gx - x) * (x2 - x) + (gz - z) * (z2 - z) < 0, "in front"
    # Home goes along: its fight never ends for having gone too far.
    assert Creatures.get(state.zone_creatures, guard, 0).spawn_position == {gx, gy, gz}

    # At the end of the road it stands.
    assert dist(Platforms.position(platform, 181_000), {-2320.4, -925.9, -1453.2}) < 0.2
    assert Platforms.position(platform, 500_000) == Platforms.position(platform, 190_000)
  end

  test "it turns the short way round, never through a full circle" do
    {state, car, _} = sent_off(0)
    platform = Platforms.get(state, car)
    yaws = for ms <- 0..180_000//500, do: Platforms.heading(platform, ms)
    assert yaws |> Enum.zip(tl(yaws)) |> Enum.all?(fn {a, b} -> abs(b - a) < 0.3 end)
  end

  test "a rider who stands still is carried along, and one who steps off is not" do
    {state, car, _} = sent_off(0)
    state = Platforms.platform_changed(state, 1, car, 0)
    state = Platforms.tick(state, 90_000)
    {_, y, _} = at = Platforms.position(Platforms.get(state, car), 90_000)
    {_, ry, _} = rider = state.entities[1].position
    assert_in_delta ry, y + 6.1, 0.2
    assert dist(rider, at) < 6.5
    state = state |> Platforms.platform_changed(1, 0, 90_000) |> Platforms.tick(120_000)
    assert state.entities[1].position == rider
  end

  test "stopped, it stands where it is, for those who watch and for those who come later" do
    {state, car, guard} = sent_off(0)
    {commands, state} = Platforms.halt(state, car, 100_000)
    at = Platforms.position(Platforms.get(state, car), 100_000)
    assert %{position: ^at} = Enum.find(commands, &(&1.type == :set_position))
    state = Platforms.tick(state, 170_000)
    assert Creatures.get(state.zone_creatures, car, 0).entity.position == at
    assert {[], ^state} = Platforms.halt(state, car, 170_000)

    # A late viewer: the car held at its place, the guard put on it by the client (SetPlatform), relative to it.
    view = &(&1 |> then(fn g -> Creatures.get(state.zone_creatures, g, 0) end) |> Creatures.view_state() |> CreatureView.packets_for() |> List.last())
    # (the packet's second number is the time it was made)
    timeless = fn <<unit::binary-size(4), _time::binary-size(4), rest::binary>> -> {unit, rest} end
    {:server_entity_command, held} = view.(car)
    assert timeless.(held) == timeless.(CreatureMovement.encode(car, commands))
    {:server_entity_command, aboard} = view.(guard)
    assert timeless.(aboard) == timeless.(CreatureMovement.encode(guard, [%{type: :set_platform, unit_id: car} | CreatureMovement.held_commands({4.0, 6.1, 13.0}, {:math.pi(), 0.0, 0.0})]))
  end

  test "a platform and what is aboard come into view together, the platform first" do
    {state, car, guard} = sent_off(0)
    {x, y, z} = Platforms.position(Platforms.get(state, car), 0)

    seen = fn from -> state.zone_creatures |> Creatures.view_diff(from, 200.0, 220.0, MapSet.new(), MapSet.new(), 0) |> elem(0) |> Enum.map(&elem(&1, 0)) end
    assert seen.({x, y, z}) == [car, guard]
    # (199 m from the car, the guard further off; 201 m from it, the guard nearer)
    for {dx, dz} <- [{1, 0}, {-1, 0}, {0, 1}, {0, -1}] do
      assert seen.({x + 199 * dx, y, z + 199 * dz}) == [car, guard]
      assert seen.({x + 201 * dx, y, z + 201 * dz}) == []
    end
  end

  test "its script takes it away: the zone keeps no record of it" do
    {state, car, _} = sent_off(0)
    state = %{state | zone_creatures: Creatures.remove(state.zone_creatures, car)}
    assert Platforms.tick(state, 1_000).platforms == %{}
  end

  # The exanite pillars of "Power by Proxy" (world 2967, issue #2436): Platform units of an instance document marked
  # `carries`, which their map's script moves.
  describe "a platform a script moves" do
    defp pillar(attrs \\ %{}) do
      %{
        entity: %Entity{
          guid: 7,
          position: {10.0, 20.0, 30.0},
          rotation: {:math.pi() / 2, 0.0, 0.0}
        },
        spawn_def: Map.merge(%{entity_type: 11, carries: true}, attrs),
        ai: BezgelorCore.AI.new({10.0, 20.0, 30.0})
      }
    end

    defp zone_with(creature), do: %{zone_creatures: %{creatures: %{7 => creature}}}

    test "carries a rider where the script's motion has it, turned as it stands" do
      pillar = pillar()
      assert Platforms.carrier(zone_with(pillar), 7) == pillar

      {x, y, z} = Platforms.carrier_to_world(pillar, 0, {1.0, 0.5, 0.0})
      assert_in_delta x, 10.0, 1.0e-6
      assert_in_delta y, 20.5, 1.0e-6
      assert_in_delta z, 29.0, 1.0e-6

      rising =
        Map.put(pillar, :move, %{
          from: {10.0, 20.0, 30.0},
          to: {10.0, 24.0, 30.0},
          started_at: 1_000,
          arrives_at: 2_000
        })

      for {now, height} <- [{1_000, 20.0}, {1_500, 22.0}, {5_000, 24.0}] do
        assert_in_delta elem(Platforms.carrier_to_world(rising, now, {0.0, 0.0, 0.0}), 1),
                        height,
                        1.0e-6
      end
    end

    test "no other unit is one: an unmarked platform, a marked unit of another type, nothing" do
      assert Platforms.carrier(zone_with(pillar(%{carries: nil})), 7) == nil
      assert Platforms.carrier(zone_with(pillar(%{entity_type: 0})), 7) == nil
      assert Platforms.carrier(zone_with(pillar()), 8) == nil
      for world <- [22, 51, 1061], d <- defs(world), do: refute(d[:carries])
    end
  end
end
