defmodule BezgelorCore.TelegraphTest do
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph

  # Conventions (NexusForever MathsExtensions): at yaw 0 the caster faces -Z;
  # positive angles are to the caster's left.
  @origin {0.0, 0.0, 0.0}

  # TelegraphDamage 168 (Warrior Relentless Strikes / Rampage / Kick): cone,
  # start 1, radius 7, angle 100.
  @cone_168 %{id: 168, damageShapeEnum: 4, param00: 1.0, param01: 7.0, param02: 100.0}

  defp ahead(distance, degrees_left \\ 0) do
    a = degrees_left * :math.pi() / 180 + :math.pi() / 2
    Telegraph.point_for_telegraph(@origin, a, distance)
  end

  describe "cone (telegraph 168)" do
    setup do: %{t: Telegraph.new(@cone_168, @origin, 0.0)}

    test "hits a unit straight ahead within range", %{t: t} do
      assert Telegraph.inside?(t, ahead(5.0), 1.0)
    end

    test "misses a unit behind the caster", %{t: t} do
      refute Telegraph.inside?(t, {0.0, 0.0, 5.0}, 1.0)
    end

    test "misses beyond the radius and inside the start radius", %{t: t} do
      refute Telegraph.inside?(t, ahead(10.0), 1.0)
      refute Telegraph.inside?(t, ahead(0.3), 1.0)
    end

    test "hits within the half-angle on either side, misses well outside it", %{t: t} do
      assert Telegraph.inside?(t, ahead(4.0, 45), 1.0)
      assert Telegraph.inside?(t, ahead(4.0, -45), 1.0)
      refute Telegraph.inside?(t, ahead(4.0, 80), 1.0)
      refute Telegraph.inside?(t, ahead(4.0, -120), 1.0)
    end

    test "follows the caster's yaw" do
      # Facing +Z (yaw pi): a unit at +Z is ahead, a unit at -Z is behind.
      t = Telegraph.new(@cone_168, @origin, :math.pi())
      assert Telegraph.inside?(t, {0.0, 0.0, 5.0}, 1.0)
      refute Telegraph.inside?(t, {0.0, 0.0, -5.0}, 1.0)
    end
  end

  # Whose cone it is. A player's is widened by half of param00 in degrees (NexusForever); a creature's keeps the row's
  # angle, takes a unit whose body reaches half a hit radius over its side, and nobody whose middle is beside what the
  # client draws (0x14054D170, case 4).
  describe "a creature's cone" do
    # Electrostatic Pulse (39074): five cones from 17 to 26 m, and five from 28 to 40 m in the gaps between them.
    @inner_cone %{id: 2027, damageShapeEnum: 4, param00: 17.0, param01: 26.0, param02: 40.0}
    @outer_cone %{id: 2032, damageShapeEnum: 4, param00: 28.0, param01: 40.0, param02: 40.0, rotationDegrees: 36.0}

    defp creatures(td, opts \\ []), do: Telegraph.new(td, @origin, 0.0, [whole_lane_edge: false] ++ opts)

    # Hit up to `degrees` off the middle of the cone, to either side, and not a tenth of a degree farther.
    defp assert_side(t, distance, degrees, hit_radius \\ 1.0) do
      middle = Map.get(t.telegraph_damage, :rotationDegrees, 0.0)

      for side <- [1, -1] do
        assert Telegraph.inside?(t, ahead(distance, middle + side * (degrees - 0.05)), hit_radius),
               "no hit #{degrees - 0.05} degrees off at #{distance} m"

        refute Telegraph.inside?(t, ahead(distance, middle + side * (degrees + 0.05)), hit_radius),
               "a hit #{degrees + 0.05} degrees off at #{distance} m"
      end
    end

    test "Electrostatic Pulse's inner and outer cones end at their sides, not metres beside them" do
      for {td, distance, degrees} <- [{@inner_cone, 21.5, 21.333}, {@outer_cone, 34.0, 20.843}] do
        t = creatures(td, caster_hit_radius: 1.955)
        middle = Map.get(td, :rotationDegrees, 0.0)
        assert Telegraph.inside?(t, ahead(distance, middle), 1.0)
        assert_side(t, distance, degrees)

        for off <- [24.7, 25.1], side <- [1, -1] do
          refute Telegraph.inside?(t, ahead(distance, middle + side * off), 1.0), "a hit #{off} degrees off at #{distance} m"
        end
      end
    end

    test "where the client draws less than half a hit radius beside the row's side, a cone ends at the drawn side" do
      # {far end, angle, distance, the drawn half angle}: near the tip, turned out by 5.25 degrees, and by the most, 7; the
      # wide cones, 90 degrees and past 180, also farther out
      for {p1, angle, distance, drawn} <- [
            {10.0, 60.0, 2.0, 35.248},
            {4.0, 30.0, 1.5, 22.0},
            {10.0, 90.0, 9.0, 47.49},
            # (here the client draws less than the row's own angle, which counts)
            {10.0, 150.0, 9.0, 75.0},
            {10.0, 270.0, 9.0, 137.49}
          ] do
        assert_side(creatures(%{damageShapeEnum: 4, param00: 0.0, param01: p1, param02: angle}), distance, drawn)
      end
    end

    test "a cone drawn at its bare size, and a long cone, end at the row's own angle" do
      row = %{param00: 5.0, param01: 30.0, param02: 40.0}

      for more <- [%{damageShapeEnum: 4, telegraphDamageFlags: 0x240}, %{damageShapeEnum: 8}] do
        assert_side(creatures(Map.merge(row, more)), 20.0, 20.0)
      end
    end

    # The server adds half the caster's hit radius to a cone's far end and takes it off its start; the client draws neither.
    test "a cone begins and ends where the client draws it, however large its caster is" do
      # {row, begins, ends}: a whole hit radius of the player outside the row's radii, or the bare radii
      for {more, first, last} <- [
            {%{damageShapeEnum: 4}, 9.0, 21.0},
            {%{damageShapeEnum: 8}, 9.0, 21.0},
            {%{damageShapeEnum: 4, telegraphDamageFlags: 0x200}, 10.0, 20.0}
          ] do
        td = Map.merge(%{param00: 10.0, param01: 20.0, param02: 60.0}, more)
        large = creatures(td, caster_hit_radius: 12.0)
        for d <- [first + 0.1, 15.0, last - 0.1], do: assert(Telegraph.inside?(large, ahead(d), 1.0), "no hit at #{d} m")
        for d <- [first - 0.1, 5.0, last + 0.1, 26.0], do: refute(Telegraph.inside?(large, ahead(d), 1.0), "a hit at #{d} m")

        # A caster of a player's size, as before: half a hit radius of each.
        small = creatures(td, caster_hit_radius: 0.0)
        reach = if td[:telegraphDamageFlags], do: 20.0, else: 20.5
        assert Telegraph.inside?(small, ahead(reach - 0.1), 1.0)
        refute Telegraph.inside?(small, ahead(reach + 0.1), 1.0)
      end

      # A player's cone, and a class pet's, still grow with their caster.
      t = Telegraph.new(%{damageShapeEnum: 4, param00: 10.0, param01: 20.0, param02: 60.0}, @origin, 0.0, caster_hit_radius: 12.0)
      for d <- [3.6, 26.4], do: assert(Telegraph.inside?(t, ahead(d), 1.0))
    end

    # Marauder turret Burst Fire (77485) and Hammer Vortex (47140): a degree or two wide, from far out. The edge test looks
    # no farther than NexusForever's widened angle, for these as for every cone.
    test "a narrow cone that starts far out takes a unit whose body reaches half a hit radius over its side" do
      burst = creatures(%{id: 14_408, damageShapeEnum: 4, param00: 18.0, param01: 25.0, param02: 1.0})
      assert_side(burst, 21.5, 0.5 + 1.333)
    end

    # A row the client never draws is seen as the rows drawn over it: Sweeping Slice's 8 m (35378) lie under a row of the same end drawn
    # at its bare size, and Crushing Swing (49913) strikes with three cones of 50 degrees under one of 150.
    test "a hidden cone takes nobody outside its own shape where nothing is drawn" do
      hidden = %{damageShapeEnum: 4, param00: 0.0, param01: 8.0, param02: 60.0, telegraphDamageFlags: 0x40}
      t = Telegraph.shown_as(creatures(hidden, caster_hit_radius: 2.0), [creatures(%{hidden | param02: 180.0, telegraphDamageFlags: 0x200})])
      assert Telegraph.inside?(t, ahead(7.9), 1.0)
      refute Telegraph.inside?(t, ahead(8.1), 1.0)
      # (alone it reaches as far as it would be drawn; its sides lie under the drawn row)
      assert Telegraph.inside?(%{t | drawn_by: []}, ahead(8.9), 1.0)
      assert_side(t, 6.0, 34.78)

      piece = creatures(%{hidden | param01: 13.0, param02: 50.0} |> Map.put(:rotationDegrees, 50.0))
      t = Telegraph.shown_as(piece, [creatures(%{damageShapeEnum: 4, param00: 0.0, param01: 13.0, param02: 150.0})])
      for degrees <- [24.0, 74.9], do: assert(Telegraph.inside?(t, ahead(12.0, degrees), 1.0))
      # (that one is drawn with the player's body added)
      assert Telegraph.inside?(t, ahead(13.4, 50.0), 1.0)
      refute Telegraph.inside?(t, ahead(12.0, 75.1), 1.0)
      assert Telegraph.inside?(piece, ahead(12.0, 76.0), 1.0)

      # What is drawn goes where the cone goes: a field that moves with a unit.
      {x, y, z} = ahead(12.0, 74.9)
      assert Telegraph.inside?(%{t | position: {30.0, 0.0, -4.0}}, {x + 30.0, y, z - 4.0}, 1.0)
      refute Telegraph.inside?(%{t | position: {30.0, 0.0, -4.0}}, {x, y, z}, 1.0)
    end

    # A healer's Dual Fire (45123): 25 m from its caster, under a row drawn at its bare size from 2 m behind them, 27 m long.
    test "a hidden cone ends where a cone with another tip is drawn, wherever it is and whichever way it faces" do
      row = %{damageShapeEnum: 4, param00: 0.0, param01: 25.0, param02: 35.0, telegraphDamageFlags: 0x40}
      drawn = Map.merge(row, %{param00: 3.0, param01: 27.0, zPositionOffset: -2.0, telegraphDamageFlags: 0x220})

      for {at, yaw} <- [{@origin, 0.0}, {{40.0, 3.0, -7.0}, 2.2}, {{-8.0, 0.0, 15.0}, -1.1}], side <- [0.0, 1.5] do
        [t, shown] = for td <- [row, Map.put(drawn, :xPositionOffset, side)], do: Telegraph.new(td, at, yaw, whole_lane_edge: false, caster_hit_radius: 2.0)
        t = Telegraph.shown_as(t, [shown])
        unit = fn d, degrees -> Telegraph.point_for_telegraph(at, yaw + (90 + degrees) * :math.pi() / 180, d) end

        for d <- [1.0, 24.9], do: assert(Telegraph.inside?(t, unit.(d, 0.0), 1.0), "no hit at #{d} m")
        for d <- [25.1, 25.9], do: refute(Telegraph.inside?(t, unit.(d, 0.0), 1.0), "a hit at #{d} m")

        # Its body over the row's own side (17.5 degrees), where the row 2 m farther back is drawn too; not on the side that one is moved
        # away from.
        [beside, drawn_there] = for t <- [t, shown], do: for(degrees <- [17.8, -17.8], do: Telegraph.inside?(t, unit.(24.0, degrees), 1.0))
        assert beside == drawn_there
        assert Enum.count(beside, & &1) == if(side == 0.0, do: 2, else: 1)
      end
    end

    test "a hidden cone takes whoever is in its own shape, also past the end of what is drawn" do
      row = %{damageShapeEnum: 4, param00: 0.0, param01: 45.0, param02: 120.0, telegraphDamageFlags: 0x40}
      t = Telegraph.shown_as(creatures(row), [creatures(%{row | param01: 35.0, telegraphDamageFlags: 0})])
      assert Telegraph.inside?(t, ahead(44.9), 1.0)
      refute Telegraph.inside?(t, ahead(45.1), 1.0)
    end

    test "near its tip a cone takes nobody farther off its middle than NexusForever's widened angle" do
      row = %{damageShapeEnum: 4, param00: 0.0, param01: 10.0, param02: 5.0}
      assert_side(creatures(row), 3.0, 5.0)
      assert_side(Telegraph.new(row, @origin, 0.0), 3.0, 5.0)
      assert_side(Telegraph.new(%{row | param00: 4.0}, @origin, 0.0), 5.0, 7.0)

      # The gap of a pie, which has the same test, is no wider either.
      pie = Telegraph.new(%{row | damageShapeEnum: 5, param02: 10.0}, @origin, 0.0)
      refute Telegraph.inside?(pie, ahead(1.5, 9.0), 1.0)
      assert Telegraph.inside?(pie, ahead(1.5, 11.0), 1.0)
    end

    test "all round is all round, and on the tip a unit is in the cone whichever way it points" do
      t = creatures(%{damageShapeEnum: 4, param00: 0.0, param01: 10.0, param02: 360.0})
      for degrees <- [0, 90, 179, 180, -90], do: assert(Telegraph.inside?(t, ahead(5.0, degrees), 1.0))

      for yaw <- [0.0, 1.0, 2.5, -2.0] do
        t = Telegraph.new(%{damageShapeEnum: 4, param00: 0.0, param01: 10.0, param02: 30.0}, @origin, yaw, whole_lane_edge: false)
        assert Telegraph.inside?(t, @origin, 1.0)
      end
    end

    test "a player's cone stays as it was: wider by half of param00 in degrees, and by half a hit radius" do
      for {td, distance, degrees} <- [{@inner_cone, 21.5, 24.25 + 1.333}, {@outer_cone, 34.0, 27.0 + 0.843}] do
        assert_side(Telegraph.new(td, @origin, 0.0), distance, degrees)
      end

      assert_side(Telegraph.new(%{damageShapeEnum: 4, param00: 0.0, param01: 10.0, param02: 60.0}, @origin, 0.0), 2.0, 44.478)
    end
  end

  test "circle hits within radius plus half the unit's hit radius" do
    t = Telegraph.new(%{damageShapeEnum: 0, param00: 5.0}, @origin, 0.0)
    assert Telegraph.inside?(t, {5.4, 0.0, 0.0}, 1.0)
    refute Telegraph.inside?(t, {6.0, 0.0, 0.0}, 1.0)
  end

  test "rectangle extends forward only; square extends both ways" do
    dims = %{param00: 2.0, param01: 5.0, param02: 10.0}
    rect = Telegraph.new(Map.put(dims, :damageShapeEnum, 7), @origin, 0.0)
    square = Telegraph.new(Map.put(dims, :damageShapeEnum, 2), @origin, 0.0)

    assert Telegraph.inside?(rect, ahead(5.0), 0.0)
    refute Telegraph.inside?(rect, {0.0, 0.0, 5.0}, 0.0)
    assert Telegraph.inside?(square, {0.0, 0.0, 5.0}, 0.0)
    # height limit
    refute Telegraph.inside?(rect, {0.0, 6.0, -5.0}, 0.0)
  end

  # The NPE Sim-Turret's Charging line (TelegraphDamage 16212: Rectangle, param00 3, param01 10,
  # param02 30, no offsets), cast by a turret on a stair above or below the player: the box reaches
  # 1.5 m each side of its axis, 30 m ahead and nothing behind, each plus half the unit's hit radius (a creature's lane),
  # whichever way it faces, and 10 m up and down from the caster's height.
  test "the Sim-Turret's 30 m line (telegraph 16212): its sides, its back and its height" do
    td = %{id: 16_212, damageShapeEnum: 7, param00: 3.0, param01: 10.0, param02: 30.0}
    yaw = Telegraph.angle_to(@origin, {20.0, 0.0, 20.0})
    t = Telegraph.new(td, @origin, yaw, whole_lane_edge: false)
    along = fn d, side -> {(d + side) / :math.sqrt(2), 0.0, (d - side) / :math.sqrt(2)} end

    assert Telegraph.inside?(t, along.(20.0, 0.0), 1.0)
    assert Telegraph.inside?(t, along.(20.0, 1.9), 1.0)
    refute Telegraph.inside?(t, along.(20.0, 2.1), 1.0)
    refute Telegraph.inside?(t, along.(20.0, -2.1), 1.0)
    assert Telegraph.inside?(t, along.(30.4, 0.0), 1.0)
    refute Telegraph.inside?(t, along.(30.6, 0.0), 1.0)
    # Behind it: the same line facing the other way misses.
    refute Telegraph.inside?(t, along.(-20.0, 0.0), 1.0)
    refute Telegraph.inside?(Telegraph.new(td, @origin, yaw + :math.pi(), whole_lane_edge: false), along.(20.0, 0.0), 1.0)
    # A stair 4 m below or above is in; 11 m is out.
    {x, _, z} = along.(20.0, 0.0)
    assert Telegraph.inside?(t, {x, -4.0, z}, 1.0)
    assert Telegraph.inside?(t, {x, 4.0, z}, 1.0)
    refute Telegraph.inside?(t, {x, -11.0, z}, 1.0)
  end

  # Report 58 (2026-10-22): Mending Probes' TelegraphDamage 2312, a 21.2 m square turned 45
  # degrees round the caster, has its corners on the caster's x and z lines. A unit due east or
  # west of the caster on exactly its z (M.A.C. of the Combat Training Room stands on the
  # arrival's z) lies on the line through two corners, which the ray test counted wrongly.
  test "a square turned 45 degrees takes units on the lines through its corners" do
    td = %{
      damageShapeEnum: 2,
      param00: 21.2,
      param01: 20.0,
      param02: 21.2,
      yPositionOffset: -7.5,
      rotationDegrees: 45.0
    }

    t = Telegraph.new(td, {200.0, -118.0, -243.0}, 0.0)

    for p <- [
          {206.0, -118.0, -243.0},
          {194.0, -118.0, -243.0},
          {200.0, -118.0, -249.0},
          {200.0, -118.0, -237.0},
          {203.0, -118.0, -243.0}
        ],
        do: assert(Telegraph.inside?(t, p, 0.0), inspect(p))

    # Its corners are 15 m out on those lines, the ability's range.
    assert Telegraph.inside?(t, {214.9, -118.0, -243.0}, 0.0)
    refute Telegraph.inside?(t, {215.1, -118.0, -243.0}, 0.0)
    refute Telegraph.inside?(t, {200.0, -118.0, -258.1}, 0.0)
  end

  # The client halves a Square's three sizes, and a Rectangle's width, into the half sizes it draws with (0x14054D170,
  # cases 0x14054D387 and 0x14054D433): param00 and param02 are whole sizes, as the ranges of the abilities say.
  describe "whole sizes" do
    test "a 10 x 10 square covers 10 x 10, not 20 x 20" do
      t = Telegraph.new(%{damageShapeEnum: 2, param00: 10.0, param01: 10.0, param02: 10.0}, @origin, 0.0)

      for {x, z} <- [{4.9, 0.0}, {-4.9, 0.0}, {0.0, 4.9}, {0.0, -4.9}, {4.9, -4.9}, {-4.9, 4.9}],
          do: assert(Telegraph.inside?(t, {x, 0.0, z}, 0.0), inspect({x, z}))

      for {x, z} <- [{5.1, 0.0}, {-5.1, 0.0}, {0.0, 5.1}, {0.0, -5.1}, {5.1, -5.1}],
          do: refute(Telegraph.inside?(t, {x, 0.0, z}, 0.0), inspect({x, z}))
    end

    test "a square's width is param00 and its length param02" do
      t = Telegraph.new(%{damageShapeEnum: 2, param00: 4.0, param01: 10.0, param02: 20.0}, @origin, 0.0)
      assert Telegraph.inside?(t, ahead(9.9), 0.0)
      refute Telegraph.inside?(t, ahead(10.1), 0.0)
      assert Telegraph.inside?(t, {1.9, 0.0, 0.0}, 0.0)
      refute Telegraph.inside?(t, {2.1, 0.0, 0.0}, 0.0)
    end

    test "a rectangle is param00 wide and starts at the caster, param02 long" do
      t = Telegraph.new(%{damageShapeEnum: 7, param00: 5.0, param01: 10.0, param02: 20.0}, @origin, 0.0)
      assert Telegraph.inside?(t, ahead(19.9), 0.0)
      refute Telegraph.inside?(t, ahead(20.1), 0.0)
      refute Telegraph.inside?(t, ahead(-0.1), 0.0)
      assert Telegraph.inside?(t, {2.4, 0.0, -10.0}, 0.0)
      refute Telegraph.inside?(t, {2.6, 0.0, -10.0}, 0.0)
    end

    # Collider 34750 (GitHub #2288): rows of 15 x 10.5, 7 m ahead and 1.7 m to a side, turned 45 degrees either way. At
    # whole sizes their far corners meet in one point 16 m ahead.
    test "Collider's crossed squares end where they are drawn" do
      rows =
        for {turn, side} <- [{45.0, 1.7}, {-45.0, -1.7}],
            do:
              Telegraph.new(
                %{
                  damageShapeEnum: 2,
                  param00: 15.0,
                  param01: 15.0,
                  param02: 10.5,
                  xPositionOffset: side,
                  zPositionOffset: 7.0,
                  rotationDegrees: turn
                },
                @origin,
                0.0
              )

      hit? = fn p -> Enum.any?(rows, &Telegraph.inside?(&1, p, 1.0)) end
      assert hit?.(ahead(7.0))
      assert hit?.(ahead(15.9))
      refute hit?.(ahead(17.0))
      refute hit?.({12.0, 0.0, -7.0})
      refute hit?.(ahead(-6.0))
    end

    # Superheated Vapor Dispersion 47469: a 19.052 x 11 square and two 120 degree cones of 11 m, back to back, are one
    # hexagon with sides of 11 m; the square's corners are the cones' only when its sizes are whole sizes.
    test "Superheated Vapor Dispersion's square and cones make a hexagon" do
      square = %{damageShapeEnum: 2, param00: 19.052, param01: 10.0, param02: 11.0}
      corner = {19.052 / 2, 0.0, -5.5}
      assert_in_delta Telegraph.distance(@origin, corner), 11.0, 0.01
      assert_in_delta Telegraph.reach(square), 11.0, 0.01
      t = Telegraph.new(square, @origin, 0.0)
      assert Telegraph.inside?(t, {9.5, 0.0, -5.4}, 0.0)
      refute Telegraph.inside?(t, {9.6, 0.0, -5.4}, 0.0)
      refute Telegraph.inside?(t, {9.5, 0.0, -5.6}, 0.0)
    end

    test "the reach and the search radius go to a square's corner and a rectangle's far end" do
      probes = %{damageShapeEnum: 2, param00: 35.355, param01: 4.0, param02: 35.355}
      assert_in_delta Telegraph.reach(probes), 25.0, 0.01
      assert_in_delta Telegraph.search_radius(Telegraph.new(probes, @origin, 0.0)), 25.0, 0.01

      # Laser Blast 60437: a square used as a lane, from its caster to 130 m ahead.
      ahead = %{damageShapeEnum: 2, param00: 12.0, param01: 20.0, param02: 130.0, zPositionOffset: 65.0}
      assert_in_delta Telegraph.reach(ahead), 130.28, 0.01

      lane = %{damageShapeEnum: 7, param00: 6.0, param01: 4.0, param02: 40.0}
      assert Telegraph.reach(lane) == 40.0
      assert_in_delta Telegraph.search_radius(Telegraph.new(lane, @origin, 0.0)), 40.11, 0.01
    end

    # Retail logs: a foe whose body touches a lane is hit; other shapes are not shown to and keep half the radius.
    test "a rectangle's edge takes the whole hit radius, a square's half of it" do
      lane = Telegraph.new(%{damageShapeEnum: 7, param00: 5.0, param01: 10.0, param02: 20.0}, @origin, 0.0)
      square = Telegraph.new(%{damageShapeEnum: 2, param00: 5.0, param01: 10.0, param02: 20.0}, @origin, 0.0)

      for {what, t, reach} <- [{"lane", lane, 2.0}, {"square", square, 1.0}], side <- [1, -1] do
        assert Telegraph.inside?(t, {side * (2.4 + reach), 0.0, -5.0}, 2.0), "#{what}, just touched"
        refute Telegraph.inside?(t, {side * (2.6 + reach), 0.0, -5.0}, 2.0), "#{what}, just missed"
      end

      assert Telegraph.inside?(lane, ahead(21.9), 2.0)
      refute Telegraph.inside?(lane, ahead(22.1), 2.0)
      assert Telegraph.inside?(lane, ahead(-1.9), 2.0)
      refute Telegraph.inside?(lane, ahead(-2.1), 2.0)
    end

    test "a creature's rectangle takes half the hit radius at its sides and both ends, whole or in pieces" do
      row = %{damageShapeEnum: 7, param00: 5.0, param01: 10.0, param02: 20.0}

      for td <- [row, Map.put(row, :segment?, true)], opts <- [[whole_lane_edge: false], [caster_is_player: false]] do
        lane = Telegraph.new(td, @origin, 0.0, opts)

        for side <- [1, -1] do
          assert Telegraph.inside?(lane, {side * 3.4, 0.0, -5.0}, 2.0)
          refute Telegraph.inside?(lane, {side * 3.6, 0.0, -5.0}, 2.0)
        end

        assert Telegraph.inside?(lane, ahead(20.9), 2.0)
        refute Telegraph.inside?(lane, ahead(21.1), 2.0)
        assert Telegraph.inside?(lane, ahead(-0.9), 2.0)
        refute Telegraph.inside?(lane, ahead(-1.1), 2.0)
      end
    end

    # A piece of a lane that goes off piece after piece: half the radius at the two ends, the whole at the sides.
    test "a segment's ends take half the hit radius, its sides the whole" do
      row = %{damageShapeEnum: 7, param00: 5.0, param01: 10.0, param02: 20.0, segment?: true}
      lane = Telegraph.new(row, @origin, 0.0)

      assert Telegraph.inside?(lane, ahead(20.9), 2.0)
      refute Telegraph.inside?(lane, ahead(21.1), 2.0)
      assert Telegraph.inside?(lane, ahead(-0.9), 2.0)
      refute Telegraph.inside?(lane, ahead(-1.1), 2.0)

      for side <- [1, -1] do
        assert Telegraph.inside?(lane, {side * 4.4, 0.0, -10.0}, 2.0)
        refute Telegraph.inside?(lane, {side * 4.6, 0.0, -10.0}, 2.0)
      end
    end

    test "in_frame/2 gives a point as the telegraph faces it" do
      for yaw <- [0.0, 0.7, -2.0] do
        t = Telegraph.new(%{damageShapeEnum: 7, param00: 5.0, param01: 10.0, param02: 20.0}, {3.0, 1.0, -4.0}, yaw)
        next = Telegraph.new(%{damageShapeEnum: 7, zPositionOffset: 6.0}, {3.0, 1.0, -4.0}, yaw)
        assert {along, across} = Telegraph.in_frame(t, next.position)
        assert_in_delta along, 6.0, 0.001
        assert_in_delta across, 0.0, 0.001
      end
    end

    test "the height stays param01 up and down" do
      t = Telegraph.new(%{damageShapeEnum: 2, param00: 10.0, param01: 10.0, param02: 10.0}, @origin, 0.0)
      assert Telegraph.inside?(t, {0.0, 9.9, 0.0}, 0.0)
      refute Telegraph.inside?(t, {0.0, 10.1, 0.0}, 0.0)
    end
  end

  test "position offsets move the telegraph forward" do
    t = Telegraph.new(%{damageShapeEnum: 0, param00: 1.0, zPositionOffset: 3.0}, @origin, 0.0)
    assert Telegraph.inside?(t, ahead(3.0), 0.0)
    refute Telegraph.inside?(t, @origin, 0.0)
  end

  test "rotation offsets turn the telegraph" do
    # Rotated 180 degrees: the cone now points behind the caster.
    t = Telegraph.new(Map.put(@cone_168, :rotationDegrees, 180.0), @origin, 0.0)
    assert Telegraph.inside?(t, {0.0, 0.0, 5.0}, 1.0)
    refute Telegraph.inside?(t, ahead(5.0), 1.0)
  end

  test "a ring hits the band between its radii (Static Wave's 42-70 m step, TelegraphDamage 2288)" do
    t = Telegraph.new(%{damageShapeEnum: 1, param00: 42.0, param01: 70.0}, @origin, 0.0)
    assert Telegraph.inside?(t, ahead(50.0), 1.0)
    refute Telegraph.inside?(t, ahead(20.0), 1.0)
    refute Telegraph.inside?(t, ahead(80.0), 1.0)
  end

  test "a cross hits both arms of its X and not the diagonals (Thunder Cross, TelegraphDamage 1854)" do
    t =
      Telegraph.new(
        %{damageShapeEnum: 3, param00: 10.0, param01: 10.0, param02: 34.0},
        @origin,
        0.0
      )

    assert Telegraph.inside?(t, ahead(15.0), 1.0)
    assert Telegraph.inside?(t, {15.0, 0.0, 0.0}, 1.0)
    assert Telegraph.inside?(t, {3.0, 0.0, 14.0}, 1.0)
    refute Telegraph.inside?(t, {8.0, 0.0, 8.0}, 1.0)
    refute Telegraph.inside?(t, ahead(20.0), 1.0)
  end

  test "unhandled shapes hit nothing" do
    t = Telegraph.new(%{damageShapeEnum: 6, param00: 100.0}, @origin, 0.0)
    refute Telegraph.inside?(t, ahead(1.0), 1.0)
  end

  test "an ellipsoid hits only where it is listed: Exanite Shards' 2 m blade (7403)" do
    td = %{id: 7403, damageShapeEnum: 6, param00: 2.0, param01: 14.0, param02: 2.0}
    t = Telegraph.new(td, @origin, 0.0)
    # (a unit's hit radius of 1.0 counts half: 2.5 m either way)
    assert Telegraph.inside?(t, ahead(2.4), 1.0)
    assert Telegraph.inside?(t, {2.4, 0.0, 0.0}, 1.0)
    refute Telegraph.inside?(t, ahead(2.6), 1.0)
    refute Telegraph.inside?(t, {2.0, 0.0, 2.0}, 1.0)
    refute Telegraph.inside?(t, {0.0, 14.0, 0.0}, 1.0)
    assert Telegraph.reach(td) == 2.0
    refute Telegraph.inside?(Telegraph.new(%{td | id: 1}, @origin, 0.0), ahead(1.0), 1.0)
  end

  test "Electro-Drill's ellipsoid (16373) hits 1.5 m to each side and 2 m along its way" do
    td = %{id: 16_373, damageShapeEnum: 6, param00: 1.5, param01: 1.5, param02: 2.0}
    t = Telegraph.new(td, @origin, 0.0)
    # (a unit's hit radius of 1.0 counts half)
    assert Telegraph.inside?(t, ahead(2.4), 1.0)
    refute Telegraph.inside?(t, ahead(2.6), 1.0)
    assert Telegraph.inside?(t, {1.9, 0.0, 0.0}, 1.0)
    refute Telegraph.inside?(t, {2.1, 0.0, 0.0}, 1.0)
    refute Telegraph.inside?(t, {0.0, 1.5, 0.0}, 1.0)
  end

  describe "Frigid Slam's four squares (4288 to 4291, GitHub #2288)" do
    # Each 4 m wide and long, their middles 2, 6, 10, and 14 m ahead: one lane from the caster's feet to 16 m.
    defp slam(origin, yaw, first_id \\ 4288) do
      for {offset, i} <- Enum.with_index([2.0, 6.0, 10.0, 14.0]) do
        td = %{
          id: first_id + i,
          damageShapeEnum: 2,
          param00: 4.0,
          param01: 10.0,
          param02: 4.0,
          zPositionOffset: offset
        }

        Telegraph.new(td, origin, yaw)
      end
    end

    # `along` metres ahead of the caster and `side` metres to its left (negative: right).
    defp on_lane(origin, yaw, along, side) do
      ahead = Telegraph.point_for_telegraph(origin, yaw + :math.pi() / 2, along)
      Telegraph.point_for_telegraph(ahead, yaw + :math.pi(), side)
    end

    defp squares(lane, point), do: Enum.map(lane, &Telegraph.inside?(&1, point, 1.0))

    @places for x <- [@origin, {4123.37, -812.5, -2874.91}],
                yaw <- [0.0, 0.7, 2.4, -1.3, :math.pi(), 5.9],
                do: {x, yaw}

    test "a point on the lane, a seam too, is on exactly one square" do
      for {origin, yaw} <- @places, tenth <- 1..159, side <- [0.0, 1.0, -1.9] do
        along = tenth / 10
        on = squares(slam(origin, yaw), on_lane(origin, yaw, along, side))

        assert on == for(i <- 0..3, do: i == floor(along / 4)),
               "#{along} m ahead, #{side} m aside, facing #{yaw}: #{inspect(on)}"
      end
    end

    test "beside the lane, behind the caster and past the end nobody is hit, however big" do
      for {origin, yaw} <- @places,
          {along, side} <- [
            {6.0, 2.1},
            {6.0, -2.1},
            {4.0, 2.1},
            {2.0, 3.5},
            {-0.1, 0.0},
            {-1.5, 0.0},
            {16.1, 0.0},
            {17.5, 0.0}
          ],
          t <- slam(origin, yaw) do
        refute Telegraph.inside?(t, on_lane(origin, yaw, along, side), 1.0),
               "#{along} m ahead, #{side} m aside"

        refute Telegraph.inside?(t, on_lane(origin, yaw, along, side), 6.0),
               "#{along} m ahead, #{side} m aside"
      end
    end

    test "its height is every box's" do
      [first | _] = slam(@origin, 0.0)
      assert Telegraph.inside?(first, {0.0, 9.9, -2.0}, 1.0)
      refute Telegraph.inside?(first, {0.0, 10.0, -2.0}, 1.0)
      refute Telegraph.inside?(first, {0.0, -10.0, -2.0}, 1.0)
    end

    # (their whole sizes and half the hit radius, so two of them at a seam)
    test "the same squares under other rows' ids read as every square" do
      lane = slam(@origin, 0.0, 10)
      assert squares(lane, on_lane(@origin, 0.0, 6.0, 0.0)) == [false, true, false, false]
      assert squares(lane, on_lane(@origin, 0.0, 8.0, 0.0)) == [false, true, true, false]
      assert squares(lane, on_lane(@origin, 0.0, 6.0, 2.4)) == [false, true, false, false]
      assert squares(lane, on_lane(@origin, 0.0, 6.0, 2.6)) == [false, false, false, false]
      assert squares(lane, on_lane(@origin, 0.0, -0.4, 0.0)) == [true, false, false, false]
      assert squares(lane, on_lane(@origin, 0.0, -0.6, 0.0)) == [false, false, false, false]
    end
  end

  describe "Lateral Slice's hidden squares (109 to 115 and 628 to 634)" do
    # Each 4 m wide and 2 m long, 2.5 m ahead: in the middle, or 4 m to one side.
    @middle [109, 112, 115, 628, 631, 634]
    @one_side [110, 111, 629, 630]
    @other_side [113, 114, 632, 633]

    defp slice(origin, yaw) do
      for {ids, x} <- [{@middle, 0.0}, {@one_side, -4.0}, {@other_side, 4.0}], id <- ids do
        td = %{
          id: id,
          damageShapeEnum: 2,
          param00: 4.0,
          param01: 10.0,
          param02: 2.0,
          xPositionOffset: x,
          zPositionOffset: 2.5
        }

        {id, Telegraph.new(td, origin, yaw)}
      end
    end

    test "a point is on the squares of the middle or of one side, never on both" do
      for {origin, yaw} <- @places, tenth <- -59..59, along <- [1.6, 2.5, 3.4] do
        side = tenth / 10
        point = on_lane(origin, yaw, along, side)
        on = for {id, t} <- slice(origin, yaw), Telegraph.inside?(t, point, 1.0), do: id

        allowed =
          cond do
            abs(side) < 1.95 -> [@middle]
            abs(side) > 2.05 -> [@one_side, @other_side]
            true -> [@middle, @one_side, @other_side]
          end

        assert on in allowed, "#{side} m aside, #{along} m ahead, facing #{yaw}: #{inspect(on)}"
      end
    end

    test "each side's squares lie where the same box of any other spell lies" do
      for {origin, yaw} <- @places, side <- [-5.0, -4.0, -3.0, 3.0, 4.0, 5.0] do
        point = on_lane(origin, yaw, 2.5, side)

        for {id, t} <- slice(origin, yaw) do
          plain = put_in(t.telegraph_damage[:id], 1)

          assert Telegraph.inside?(t, point, 1.0) == Telegraph.inside?(plain, point, 1.0),
                 "#{id}: #{side} m aside, facing #{yaw}"
        end
      end
    end

    test "in front of them, behind them and past their ends nobody is hit" do
      for {origin, yaw} <- @places,
          {along, side} <- [{1.4, 0.0}, {3.6, 0.0}, {3.6, 2.0}, {2.5, 6.1}, {2.5, -6.1}],
          {id, t} <- slice(origin, yaw) do
        refute Telegraph.inside?(t, on_lane(origin, yaw, along, side), 1.0),
               "#{id}: #{along} m ahead, #{side} m aside"
      end
    end
  end

  describe "a cone's answer does not depend on how the facing is written" do
    # A facing outside -pi..pi (the yaw plus a turn can leave the range) names the same direction as
    # the facing minus a whole turn. The side of the edge a unit past the half-angle is tested against
    # came from an angle that folded a difference below -2 pi into 2 pi too much, so the edge test
    # of the unit's radius used the far edge and missed (seed 504193 of the rotation property).
    test "facings of 4.621, 5.5 and -4.2 rad answer as the same facing less (or plus) a whole turn" do
      tau = 2 * :math.pi()

      # (degrees off the facing, hit?) for the 100 degree cone 168, a unit of radius 1 at 4 m:
      # 52 degrees is 0.14 m outside the edge (its radius crosses it), 70 degrees is 1.37 m outside.
      cases = [{0, true}, {45, true}, {-45, true}, {52, true}, {-52, true}, {70, false}, {-70, false}, {130, false}, {-130, false}]

      for yaw <- [0.0, 4.621, 5.5, -4.2], {degrees, hit?} <- cases do
        point =
          Telegraph.point_for_telegraph(@origin, yaw + degrees * :math.pi() / 180 + :math.pi() / 2, 4.0)

        wrapped = if yaw > 0, do: yaw - tau, else: yaw + tau

        assert Telegraph.inside?(Telegraph.new(@cone_168, @origin, yaw), point, 1.0) == hit?,
               "facing #{yaw}, #{degrees} degrees off"

        assert Telegraph.inside?(Telegraph.new(@cone_168, @origin, wrapped), point, 1.0) == hit?,
               "facing #{wrapped}, #{degrees} degrees off"
      end
    end
  end

  # GitHub #4191: two equal points have no direction between them, and `angle_to/2` gives -pi/2 for them. So a
  # cone took or missed a unit on its tip by the caster's facing (a 100 degree cone took it in 28 % of a creature's
  # facings and 56 % of a player's).
  describe "a unit exactly at the start of an area" do
    @facings for i <- 0..35, do: -:math.pi() + i * :math.pi() / 18

    # Rows of TelegraphDamage's shapes: a pie (3029, the Marauders' cleave), a lane and a square.
    @pie_3029 %{id: 3029, damageShapeEnum: 5, param00: 0.0, param01: 7.0, param02: 90.0}
    @lane %{damageShapeEnum: 7, param00: 2.0, param01: 5.0, param02: 20.0}
    @square %{damageShapeEnum: 2, param00: 2.0, param01: 5.0, param02: 2.0}

    defp missed_facings(row, at, opts \\ [], hit_radius \\ 1.0) do
      Enum.reject(@facings, &Telegraph.inside?(Telegraph.new(row, @origin, &1, opts), at, hit_radius))
    end

    test "a cone takes it whichever way it points, a player's and a creature's" do
      for player? <- [true, false], shape <- [4, 8], angle <- [15.0, 100.0, 180.0] do
        row = %{damageShapeEnum: shape, param00: 0.0, param01: 15.0, param02: angle}

        assert missed_facings(row, @origin, caster_is_player: player?) == [],
               "shape #{shape}, #{angle} degrees, a player's: #{player?}"
      end

      assert missed_facings(@cone_168, @origin, caster_hit_radius: 1.0) == []
    end

    test "a cone moved by its offset takes a unit at its moved tip" do
      row = %{damageShapeEnum: 4, param00: 0.0, param01: 15.0, param02: 60.0, zPositionOffset: -4.0}

      missed =
        Enum.reject(@facings, fn yaw ->
          t = Telegraph.new(row, {5_000.3, -900.0, -3_000.7}, yaw)
          # A client's position is not the same float as the one worked out here.
          {x, y, z} = t.position
          Telegraph.inside?(t, {x + 0.0005, y, z - 0.0005}, 1.0)
        end)

      assert missed == []
    end

    test "a cone that starts further out than the unit reaches still misses it, whichever way it points" do
      row = %{damageShapeEnum: 4, param00: 5.0, param01: 29.0, param02: 180.0}
      assert missed_facings(row, @origin) == @facings
      # A unit wide enough to reach into it (half of 12 m) is taken.
      assert missed_facings(row, @origin, [], 12.0) == []
    end

    test "a pie takes it whichever way its gap points" do
      assert missed_facings(@pie_3029, @origin) == []
    end

    # Icebox's Frost Blast: 90 m with a gap of 90 degrees, and its centre is free for 8 m.
    test "a pie with a free centre misses it whichever way its gap points" do
      row = %{id: 14_208, damageShapeEnum: 5, param00: 8.0, param01: 90.0, param02: 90.0}
      assert missed_facings(row, @origin) == @facings
    end

    test "a lane and a square take it whichever way they point" do
      assert missed_facings(@lane, @origin) == []
      assert missed_facings(@square, @origin) == []
    end

    test "a step behind a creature's cone is still outside" do
      t = Telegraph.new(@cone_168, @origin, 0.0, caster_is_player: false, caster_hit_radius: 1.0)
      refute Telegraph.inside?(t, {0.0, 0.0, 0.1}, 1.0)
    end
  end
end
