defmodule BezgelorWorld.Script.UltimateProtogamesRoomsTest do
  @moduledoc """
  Where a group of the Ultimate Protogames (world 2980) stands, and what stands in its way. Report 2640: nobody got
  from the second room, Bev-O-Rage's, to its boss. Two causes, in three rooms:

    * a room's start in the wrong place: Bev-O-Rage's under the walkway with no floor for 38 m, Hut-Hut's among the
      stands, the Prototentiary's outside its first gate and 5 m up;
    * doors of the client's map that no unit was bound to, and the client keeps such a prop shut: a wall across
      Bev-O-Rage's lane, eight laser fences between the Prototentiary's court and the Warden.

  The floors below were measured on the client's own geometry with `tools/placement_check/room_walk.py`, which also
  walks every room from its start to each boss; it needs the client's files, so it cannot run here.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.UltimateProtogames, as: Dungeon

  @lobby {-12_543.22, -775.67, -2_762.08}
  @exit_portal 67_513

  # The floor under each room's start: {x, z, height}.
  @floors %{
    "bev_o_rage" => {-12_737.42, 1_512.78, -809.45},
    "slimy_feast" => {-12_176.2, 5_345.81, -198.14},
    "hut_hut" => {-12_430.67, -6_863.18, -788.25},
    "elemental_hospital" => {-24_985.94, -11_038.58, -957.12},
    "prototentiary" => {-20_812.42, -7_027.07, -945.82},
    "lost_and_found" => {-16_533.12, -10_966.83, -907.57},
    "squirgnasium" => {-28_745.04, -2_920.22, -22.24},
    "destruct_o_derby" => {-29_033.98, 1_552.81, -940.88},
    "petting_zoo" => {-16_890.97, 5_593.37, -799.0},
    "hms_phineas" => {-28_982.19, -6_877.52, -895.37}
  }

  @wall {65_751, 6_134_539, {-12_737.68, -825.45, 1_352.04}}

  # The gates in the order of the way from the start to the Warden.
  @gates [
    {62_328, 6_054_494, {-20_826.54, -944.86, -7_014.0}},
    {62_328, 6_054_527, {-20_859.98, -945.43, -6_984.42}},
    {62_328, 6_054_531, {-20_888.42, -945.26, -6_949.65}},
    {62_328, 6_054_538, {-20_883.12, -945.32, -6_879.51}},
    {62_328, 6_054_576, {-20_858.95, -945.11, -6_854.47}},
    {62_328, 6_054_579, {-20_782.44, -945.57, -6_844.6}},
    {62_328, 6_876_346, {-20_746.29, -945.43, -6_867.76}},
    {62_328, 6_054_585, {-20_718.09, -944.94, -6_904.65}}
  ]

  defp rooms, do: Dungeon.routes()["rooms"]
  defp start_of(key), do: rooms()[key]["start"] |> List.to_tuple()

  defp away({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # -- the starts --------------------------------------------------------------------------------

  test "every room's start stands on the floor measured under it" do
    assert Enum.sort(Map.keys(rooms())) == Enum.sort(Map.keys(@floors))

    for {key, {x, z, floor}} <- @floors do
      {sx, sy, sz} = start_of(key)

      assert abs(sx - x) < 0.05 and abs(sz - z) < 0.05,
             "#{key} starts at #{sx}, #{sz}: measure the floor there (tools/placement_check/room_walk.py)"

      over = sy - floor
      assert over > -0.5 and over < 0.6, "#{key} starts #{Float.round(over, 2)} m over its floor"
    end
  end

  # -- the doors ----------------------------------------------------------------------------------

  defp dungeon do
    start_zone(
      world_id: 2980,
      instance_id: 896_000 + System.unique_integer([:positive]),
      instance: %{kind: :dungeon, owner: {:solo, 1}, difficulty: 0, defeated: []},
      scripts: [{:map, :all, Dungeon, nil}]
    )
  end

  # The door unit as a client is told of it: a door (entity type 4), bound to the prop, StandState 4 (open).
  defp assert_open_door(zone, {creature_id, prop, at}) do
    creates =
      zone |> creatures_of(creature_id, at, 0.5) |> Enum.map(&ServerEntityCreate.from_creature/1)

    assert create = Enum.find(creates, &(&1.active_prop_id == prop)), "no door on prop #{prop}"
    assert create.entity_type == 4
    assert {12, 2, 4} in create.stats, "the door on #{prop} is not open: #{inspect(create.stats)}"
  end

  test "the wall across Bev-O-Rage's lane stands open when the group arrives" do
    zone = dungeon()
    assert_open_door(zone, @wall)

    # It is the only one, and it lies between the start and the boss.
    {id, _prop, {_, _, wall_z} = at} = @wall
    assert length(creatures_of(zone, id, at, 500.0)) == 1
    {_, _, start_z} = start_of("bev_o_rage")

    boss =
      Enum.find(Instances.spawns(Instances.for_world(2980), :normal), &(&1.id == "up-bev-o-rage"))

    {_, _, boss_z} = boss.position
    assert start_z > wall_z and wall_z > boss_z
    assert script_errors(zone) == []
  end

  test "the Prototentiary's eight gates stand open, every one bound to its own prop" do
    zone = dungeon()
    for gate <- @gates, do: assert_open_door(zone, gate)

    {id, _prop, at} = hd(@gates)
    doors = for g <- creatures_of(zone, id, at, 500.0), do: ServerEntityCreate.from_creature(g)

    assert Enum.sort(Enum.map(doors, & &1.active_prop_id)) ==
             Enum.sort(for {_, p, _} <- @gates, do: p)

    assert script_errors(zone) == []
  end

  # -- a run ----------------------------------------------------------------------------------------

  # A run in a zone of its own world (no doors there): the script, its rooms and bosses.
  defp run_zone(event_rooms) do
    Application.put_env(:bezgelor_world, :protogames_event_rooms, event_rooms)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :protogames_event_rooms) end)

    zone =
      start_zone(
        scripts: [{:map, :all, Dungeon, nil}],
        instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[594] end, 3_000), "event 594 did not start"
    zone
  end

  defp run(zone), do: script_state(zone, "UltimateProtogames")
  defp timer(zone, name), do: trigger(zone, "UltimateProtogames", :on_timer, [name, nil])
  defp signal(zone, name, data), do: Instance.scripts(zone, {:signal_maps, name, data})

  defp assert_checkpoint(state, key) do
    position = start_of(key)
    name = rooms()[key]["name"]

    assert Dungeon.checkpoint(state) ==
             {:ok, %{world_id: 2980, position: position, rotation: {0.0, 0.0, 0.0}}, name}
  end

  test "each possible event draw uses the selected room's ring, including before stepping out" do
    [first, second, third] = Dungeon.routes()["order"]["event_groups"]

    for a <- first, b <- second, c <- third do
      route = [a, "slimy_feast", b, "bev_o_rage", c, "hut_hut"]

      for {key, index} <- Enum.with_index(route), done <- [true, false] do
        room = %{key: key, cfg: rooms()[key], index: index, done: done}
        assert_checkpoint(%{rooms: route, index: index, room: room, complete: false}, key)
      end
    end
  end

  defp position(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity.position
  end

  defp assert_at(zone, guid, place, what) do
    assert eventually(fn -> away(position(zone, guid), place) < 0.5 end, 3_000),
           "#{what}: the player stands at #{inspect(position(zone, guid))}, not at #{inspect(place)}"
  end

  # The group is carried to room `i` (0 to 5) and begins it by walking off.
  defp go(zone, guid, i) do
    if i == 0, do: signal(zone, "start", %{}), else: timer(zone, {:next, i})
    assert eventually(fn -> run(zone).index == i end, 3_000), "room #{i + 1} did not come"
    key = Enum.at(run(zone).rooms, i)
    assert_at(zone, guid, start_of(key), "room #{i + 1}, #{key}")

    walk_off(zone, guid, key)
    timer(zone, {:arrive, i})
    assert eventually(fn -> run(zone).room.done == false end, 3_000), "#{key} did not begin"
    key
  end

  defp walk_off(zone, guid, key) do
    {x, y, z} = start_of(key)
    Instance.player_moved(zone, guid, {x + 15.0, y, z}, {0.0, 0.0, 0.0})
  end

  test "a whole run: at every transfer the player stands at the start of the room, the last boss ends it" do
    zone = run_zone(["prototentiary", "squirgnasium", "hms_phineas"])
    assert Dungeon.checkpoint(run(zone)) == nil
    player = enter(zone, connection(), position: @lobby, health: 100_000_000)

    keys = for i <- 0..5, do: go(zone, player, i)

    assert keys ==
             ~w(prototentiary slimy_feast squirgnasium bev_o_rage hms_phineas hut_hut)

    # Hut-Hut stands in the middle of the field, 74 m from where the group arrives, and faces it.
    at = {-12_503.82, -788.21, -6_876.03}
    assert eventually(fn -> creatures_of(zone, 61_417, at, 3.0) != [] end, 3_000), "Hut-Hut"

    signal(zone, "boss_down", %{"boss" => "hut_hut"})
    assert eventually(fn -> run(zone).complete end, 3_000)
    assert_checkpoint(run(zone), "hut_hut")

    assert eventually(
             fn -> creatures_of(zone, @exit_portal, start_of("hut_hut"), 8.0) != [] end,
             3_000
           ),
           "the exit portal by the start of the last room"

    assert script_errors(zone) == []
  end

  test "a wipe in the second room puts the group back at its start" do
    zone = run_zone(["petting_zoo", "squirgnasium", "hms_phineas"])
    player = enter(zone, connection(), position: @lobby, health: 100_000_000)
    for i <- 0..1, do: go(zone, player, i)

    assert eventually(
             fn -> away(position(zone, player), start_of("slimy_feast")) > 10.0 end,
             3_000
           )

    signal(zone, "boss_reset", %{"boss" => "slimy_feast"})
    assert_checkpoint(run(zone), "slimy_feast")
    timer(zone, {:regroup, 1})
    assert_at(zone, player, start_of("slimy_feast"), "after a wipe")
    assert_checkpoint(run(zone), "slimy_feast")
  end

  # What an entry finds: a login the place where the player left, the portal the lobby (`Instances.login_spawn/2`).
  test "whoever enters during the second room stands in the second room" do
    zone = run_zone(["petting_zoo", "squirgnasium", "hms_phineas"])
    first = enter(zone, connection(), position: @lobby, health: 100_000_000)
    for i <- 0..1, do: go(zone, first, i)
    second_room = start_of("slimy_feast")

    # They left in the first room, and the group has moved on since.
    back = enter(zone, connection(), id: 7_702, login: true, position: start_of("petting_zoo"))
    assert_at(zone, back, second_room, "back by a login")

    late = enter(zone, connection(), id: 7_703, login: false, position: @lobby)
    assert_at(zone, late, second_room, "in by the portal")

    # Whoever is in the room already is left where they are, after a login too.
    {x, y, z} = second_room
    lane = {x, y, z - 100.0}
    same = enter(zone, connection(), id: 7_704, login: true, position: lane)
    Process.sleep(300)
    assert away(position(zone, same), lane) < 0.5
    assert away(position(zone, first), second_room) > 10.0
  end

  test "a move that the client lost on its loading screen is made again, one that it kept is not" do
    zone = run_zone(["petting_zoo", "squirgnasium", "hms_phineas"])
    first = enter(zone, connection(), position: @lobby, health: 100_000_000)
    for i <- 0..1, do: go(zone, first, i)
    second_room = start_of("slimy_feast")

    late = enter(zone, connection(), id: 7_703, login: false, position: @lobby)
    assert_at(zone, late, second_room, "in by the portal")

    for look <- [2_000, 6_000] do
      # Its client walks on in the lobby.
      Instance.player_moved(zone, late, @lobby, {0.0, 0.0, 0.0})
      assert_at(zone, late, @lobby, "the client in the lobby")
      timer(zone, {:catch_up, late, look})
      assert_at(zone, late, second_room, "after the look at #{look} ms")
    end

    # Its client walks on in the room.
    {x, y, z} = second_room
    Instance.player_moved(zone, late, {x, y, z - 20.0}, {0.0, 0.0, 0.0})
    assert_at(zone, late, {x, y, z - 20.0}, "the client in the room")
    timer(zone, {:catch_up, late, 6_000})
    Process.sleep(300)
    assert away(position(zone, late), {x, y, z - 20.0}) < 0.5
    assert script_errors(zone) == []
  end

  test "before the run whoever enters stays in the lobby, after it they stand in the last room" do
    zone = run_zone(["petting_zoo", "squirgnasium", "hms_phineas"])
    early = enter(zone, connection(), position: @lobby, health: 100_000_000)
    Process.sleep(300)
    assert away(position(zone, early), @lobby) < 0.5

    for i <- 0..5, do: go(zone, early, i)
    signal(zone, "boss_down", %{"boss" => "hut_hut"})
    assert eventually(fn -> run(zone).complete end, 3_000)

    # Who fell with the last boss comes back to its drops and the exit portal.
    late = enter(zone, connection(), id: 7_702, login: false, position: @lobby)
    assert_at(zone, late, start_of("hut_hut"), "after the end")
  end

  test "a tester reaches every room by its name, whatever the draw was" do
    zone = run_zone(["petting_zoo", "squirgnasium", "hms_phineas"])
    player = enter(zone, connection(), position: @lobby, health: 100_000_000)

    for {key, index} <- [{"prototentiary", 0}, {"bev_o_rage", 0}, {"hut_hut", 5}] do
      signal(zone, "room", %{boss: key})
      assert eventually(fn -> (r = run(zone).room) && r.key == key end, 3_000), key
      assert run(zone).index == index
      assert_at(zone, player, start_of(key), key)
      walk_off(zone, player, key)
      timer(zone, {:arrive, index})
      assert eventually(fn -> run(zone).room.done == false end, 3_000), "#{key} did not begin"
    end

    # The boss of a room left half-way is gone.
    at = {-20_819.11, -944.86, -7_005.36}
    assert eventually(fn -> creatures_of(zone, 62_428, at, 20.0) == [] end, 3_000)

    signal(zone, "room", %{boss: "no_such_room"})
    Process.sleep(200)
    assert run(zone).room.key == "hut_hut"
    assert script_errors(zone) == []
  end
end
