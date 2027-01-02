defmodule BezgelorWorld.BlackheartHollowZoneTest do
  @moduledoc """
  "Summoning Lessons" (challenge 431, Auroria): "You must be inside Blackheart Hollow for the Summoning Lessons
  Challenge", WorldZone 1391. The hollow is a cave under The Western Battlefront (1550), which is what the terrain
  map gives for most of it. The client has the cave's parts as zones of their own, 1898 to 1900, inside 1391, and
  marks them with WorldLocation2 27996 to 27998 and 51151, whose radii (158 to 160 m) are the cave's.

  The server took the client's report of such a part only near its markers' centers, so for three of the five
  Blackheart Summoning Staffs (Creature2 29741) that start the challenge, and a third of the Skeech it counts, the
  player stayed in 1550, outside the challenge's area (`WorldZone.inside_circle?/3`).

  The staffs' places are the captured ones. The tests need the generated Western zone map
  (`BEZGELOR_TERRAIN_DIR`) and skip without it.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.ZoneMap
  alias BezgelorProtocol.WorldZone
  alias BezgelorWorld.Challenge

  @world 22
  @battlefront 1550
  @hollow 1391
  @part 1899

  @lessons 431
  @staff 29_741
  @staffs [
    {-1860.435, -951.944, -565.6317},
    {-1757.156, -968.0873, -260.6637},
    {-1806.508, -952.4332, -488.7751},
    {-1753.481, -951.8863, -443.1292},
    {-1850.597, -952.0533, -392.7803}
  ]
  # The battlefront west of the cave (WorldLocation2 24944), outside every circle.
  @battlefield {-1966.0, -921.0, -327.0}
  # On the battlefront's ground (y -915.6 there), 38 m over the middle of the cave's circle 27997.
  @above {-1864.4, -914.5, -458.0}

  defp map?, do: ZoneMap.available?(@world)

  defp state(position, zone_id \\ @battlefront) do
    %{
      session_data: %{
        world_id: @world,
        entity: %{position: position},
        zone_id: zone_id,
        character_name: "Tester"
      }
    }
  end

  defp report(position), do: WorldZone.reported(state(position), @battlefront, @part)
  defp zone(state), do: state.session_data.zone_id

  @tag :terrain
  test "the client's report of the cave is taken at each of the five staffs, and not outside it" do
    if map?() do
      assert @hollow in WorldZone.ancestors(@part)
      refute @battlefront in WorldZone.ancestors(@part)

      for staff <- @staffs do
        assert zone(report(staff)) == @part, "at the staff #{inspect(staff)}"
      end

      refute WorldZone.inside_circle?(@world, @part, @battlefield)
      assert zone(report(@battlefield)) == @battlefront
    end
  end

  @tag :terrain
  test "walking through the cave keeps the player in it, and the client's report takes them out" do
    if map?() do
      [first | rest] = @staffs
      inside = Enum.reduce(rest, report(first), &WorldZone.moved(&2, &1))
      assert zone(inside) == @part

      # (as the connection does it: the unit's position first, then the zone's look at it, then the client's report,
      # which is judged where the player stands)
      out =
        inside
        |> put_in([:session_data, :entity, :position], @battlefield)
        |> WorldZone.moved(@battlefield)
        |> WorldZone.reported(@part, @battlefront)

      assert zone(out) == @battlefront

      # (a report of the zone above ends it even where the player still stands in the circle)
      third = Enum.at(@staffs, 2)
      left = WorldZone.reported(report(third), @part, @battlefront)
      assert zone(left) == @battlefront
      {x, y, z} = third
      assert zone(WorldZone.moved(left, {x + 3.0, y, z})) == @battlefront
    end
  end

  # The server moves the player (Translocate, /stuck, a group's summon): the client reports no zone when it stays in one.
  defp put_at(state, position) do
    state
    |> WorldZone.teleported(position)
    |> put_in([:session_data, :entity, :position], position)
    |> WorldZone.moved(position)
  end

  @tag :terrain
  test "a teleport within the cave keeps the player in it, one out of it does not" do
    if map?() do
      [first, _, deep | _] = @staffs
      # (no marker of the part is near the third staff: only its circle says that this is the cave)
      assert zone(put_at(report(first), deep)) == @part
      assert zone(put_at(report(first), @battlefield)) == @battlefront
      assert zone(put_at(report(first), @above)) == @battlefront
    end
  end

  # A place in the cave where clients do report its first part, 1898, while the terrain map gives the battlefront: 82 m
  # from the middle of that part's only circle (27996, 159 m), 38 m under the terrain.
  @first_part 1898
  @passage {-1846.16, -952.47, -468.73}

  @tag :terrain
  test "the client's report of the first part is taken in the passage, and kept there" do
    if map?() do
      assert {:ok, @battlefront} = ZoneMap.zone_at(@world, @passage)
      taken = WorldZone.reported(state(@passage), @battlefront, @first_part)
      assert zone(taken) == @first_part

      {x, y, z} = @passage
      assert zone(WorldZone.moved(taken, {x + 3.0, y, z})) == @first_part

      # (it lies in the second part's circle too: the client's next report decides)
      assert zone(WorldZone.reported(taken, @first_part, @part)) == @part
    end
  end

  @below {-1864.4, -952.5, -458.0}

  @tag :terrain
  test "from the ground above the cave the report is refused, and the server does not guess it either" do
    if map?() do
      assert WorldZone.inside_circle?(@world, @part, @below)
      refute WorldZone.inside_circle?(@world, @part, @above)
      assert zone(report(@above)) == @battlefront
      assert zone(WorldZone.moved(state(@above), @above)) == @battlefront
      assert zone(WorldZone.moved(state(@below), @below)) != @battlefront
    end
  end

  @tag :terrain
  test "a report refused at the mouth counts once the player is down in the cave, until the next report" do
    if map?() do
      waiting = report(@above)

      # (the third staff: no marker of the cave within 40 m, so only the report can put the player in it)
      deep = Enum.at(@staffs, 2)
      assert zone(WorldZone.moved(waiting, deep)) == @part

      gone = WorldZone.reported(waiting, @part, @battlefront)
      assert zone(WorldZone.moved(gone, deep)) == @battlefront
    end
  end

  # Two caves side by side, both under Witchwake's ground: the Jagged Rock Mine (2851), a place in it (WorldLocation2
  # 7012), and Witchwake Cavern (1369), which has only small markers. Its marker 20583 and the way to it lie in the
  # mine's circles.
  @mine 2851
  @cavern 1369
  @ground 1339
  @in_mine {-5399.505, -991.896, 56.886}
  @cavern_door {-5371.7, -961.2, 45.1}
  @in_cavern {-5351.902, -939.342, 36.714}

  # The zone map alone, without the terrain's heights beside it.
  defp no_heights do
    dir = Path.join(System.tmp_dir!(), "bezgelor_hollow_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    zones = BezgelorData.Terrain.map_name(@world) <> ".bzz"
    File.ln_s!(Path.join(BezgelorData.Terrain.dir(), zones), Path.join(dir, zones))
    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, dir)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(dir)
    end)
  end

  defp at_the_door do
    in_mine = WorldZone.reported(state(@in_mine, @ground), @ground, @mine)
    assert zone(in_mine) == @mine

    # (31 m from the marker, with the mine's circle about the player: taken by the cave's markers about level with it
    # (`WorldZone.cave_here?/4`); without the terrain's heights the report is refused and waits)
    in_mine
    |> put_in([:session_data, :entity, :position], @cavern_door)
    |> WorldZone.moved(@cavern_door)
    |> WorldZone.reported(@mine, @cavern)
  end

  @tag :terrain
  test "a report of the neighbouring cave made at its door counts there, in the circle of the other" do
    if map?() do
      door = at_the_door()
      assert zone(door) == @cavern
      assert WorldZone.inside_circle?(@world, @mine, @in_cavern)
      refute WorldZone.inside_circle?(@world, @cavern, @in_cavern)

      assert zone(WorldZone.moved(door, @in_cavern)) == @cavern
    end
  end

  # On the ground over the door, a few steps on (a place is looked up again after 2 m of way, height not counted).
  @over_the_door {-5368.7, -896.3, 45.1}

  @tag :terrain
  test "a report that waits is not replaced by the older one of the zone the player leaves" do
    if map?() do
      no_heights()
      door = at_the_door()
      assert zone(door) == @mine
      up = WorldZone.moved(door, @over_the_door)
      assert zone(up) == @ground
      assert zone(WorldZone.moved(up, @in_cavern)) == @cavern
    end
  end

  # WorldLocation2 8646: Zone 1379, radius 300 m, 40 m under the terrain that the map gives to 1339.
  @wide_zone 1379
  @in_wide {-5356.0, -944.0, 175.0}

  @tag :terrain
  test "the circle of a marker wider than any cave does nothing" do
    if map?() do
      {:ok, %{worldZoneId: @wide_zone, radius: radius} = wide} =
        BezgelorData.Store.get_world_location(8646)

      {x, y, z} = @in_wide

      assert :math.sqrt(
               (x - wide.position0) ** 2 + (y - wide.position1) ** 2 + (z - wide.position2) ** 2
             ) < radius

      assert BezgelorData.Terrain.height_at(@world, x, z) - y > 30.0

      refute WorldZone.inside_circle?(@world, @wide_zone, @in_wide)
      # (The client's report of the zone is taken there all the same: its markers stand about level with the player.)
      assert WorldZone.cave_here?(@world, @wide_zone, @in_wide)
    end
  end

  @tag :terrain
  test "without the terrain's heights no circle counts" do
    if map?() do
      assert WorldZone.inside_circle?(@world, @part, @below)
      previous = Application.get_env(:bezgelor_data, :terrain_dir)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
          else: Application.delete_env(:bezgelor_data, :terrain_dir)
      end)

      Application.put_env(:bezgelor_data, :terrain_dir, "/nonexistent")
      refute WorldZone.inside_circle?(@world, @part, @below)
    end
  end

  @tag :terrain
  test "each of the five staffs starts Summoning Lessons" do
    if map?() do
      assert Challenge.starters(@lessons) == [@staff]
      now = System.system_time(:millisecond)

      for staff <- @staffs do
        zone_id = zone(report(staff))

        ctx = %{
          position: staff,
          world_id: @world,
          zones: [zone_id | WorldZone.ancestors(zone_id)]
        }

        {s, _} = Challenge.event(%Challenge{}, {:activate, @staff, []}, now, ctx)
        assert Challenge.active?(s, @lessons), "the staff at #{inspect(staff)} started nothing"
      end
    end
  end
end
