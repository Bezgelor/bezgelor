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
  # 3 m each side of its axis (plus half the unit's hit radius), 30 m ahead and nothing behind,
  # whichever way it faces, and 10 m up and down from the caster's height.
  test "the Sim-Turret's 30 m line (telegraph 16212): its sides, its back and its height" do
    td = %{id: 16_212, damageShapeEnum: 7, param00: 3.0, param01: 10.0, param02: 30.0}
    yaw = Telegraph.angle_to(@origin, {20.0, 0.0, 20.0})
    t = Telegraph.new(td, @origin, yaw)
    along = fn d, side -> {(d + side) / :math.sqrt(2), 0.0, (d - side) / :math.sqrt(2)} end

    assert Telegraph.inside?(t, along.(20.0, 0.0), 1.0)
    assert Telegraph.inside?(t, along.(20.0, 3.4), 1.0)
    refute Telegraph.inside?(t, along.(20.0, 3.6), 1.0)
    refute Telegraph.inside?(t, along.(20.0, -3.6), 1.0)
    refute Telegraph.inside?(t, along.(31.0, 0.0), 1.0)
    # Behind it: the same line facing the other way misses.
    refute Telegraph.inside?(t, along.(-20.0, 0.0), 1.0)
    refute Telegraph.inside?(Telegraph.new(td, @origin, yaw + :math.pi()), along.(20.0, 0.0), 1.0)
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

    # Its corners are 30 m out on those lines.
    refute Telegraph.inside?(t, {232.0, -118.0, -243.0}, 0.0)
    refute Telegraph.inside?(t, {200.0, -118.0, -275.0}, 0.0)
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

    test "the same squares under other rows' ids read as before" do
      lane = slam(@origin, 0.0, 10)
      assert squares(lane, on_lane(@origin, 0.0, 6.0, 0.0)) == [true, true, true, false]
      assert squares(lane, on_lane(@origin, 0.0, 6.0, 4.4)) == [true, true, true, false]
      assert squares(lane, on_lane(@origin, 0.0, -2.4, 0.0)) == [true, false, false, false]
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
