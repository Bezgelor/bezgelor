defmodule BezgelorCore.TelegraphPropertiesTest do
  @moduledoc """
  Property-based tests of telegraph hit testing (`BezgelorCore.Telegraph`):
  the rules hold for any placement, not only the hand-picked cases of
  `TelegraphTest`.

    * a circle hits exactly the units within its radius plus half their hit radius;
    * hits don't depend on where in the world the telegraph is, or which way
      the world is turned (translation and rotation invariance);
    * a bigger unit is never harder to hit (monotonic in hit radius);
    * cones and boxes are mirror-symmetric about the caster's facing;
    * a creature's cone hits a subset of what the same cone cast by a player
      hits (players get the edge test, creatures don't);
    * hits are 2D for circles and cones (height ignored), and boxes have a
      height limit.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias BezgelorCore.Telegraph

  @pi :math.pi()

  defp coord, do: StreamData.float(min: -5_000.0, max: 5_000.0)
  defp near, do: StreamData.float(min: -40.0, max: 40.0)
  defp yaw, do: StreamData.float(min: -@pi, max: @pi)
  defp hit_radius, do: StreamData.float(min: 0.0, max: 6.0)

  defp circle do
    gen all(r <- StreamData.float(min: 0.5, max: 30.0)) do
      %{damageShapeEnum: 0, param00: r}
    end
  end

  defp cone do
    gen all(
          shape <- StreamData.member_of([4, 8]),
          start <- StreamData.float(min: 0.0, max: 4.0),
          radius <- StreamData.float(min: 4.0, max: 30.0),
          angle <- StreamData.float(min: 10.0, max: 180.0)
        ) do
      %{damageShapeEnum: shape, param00: start, param01: radius, param02: angle}
    end
  end

  defp box do
    gen all(
          shape <- StreamData.member_of([2, 7]),
          width <- StreamData.float(min: 0.5, max: 10.0),
          height <- StreamData.float(min: 1.0, max: 20.0),
          length <- StreamData.float(min: 1.0, max: 30.0)
        ) do
      %{damageShapeEnum: shape, param00: width, param01: height, param02: length}
    end
  end

  defp any_shape, do: StreamData.one_of([circle(), cone(), box()])

  # Rotate {x, y, z} about the Y axis through `pivot` by `a` radians.
  defp rotate({x, y, z}, {px, _py, pz}, a) do
    dx = x - px
    dz = z - pz
    {px + dx * :math.cos(a) - dz * :math.sin(a), y, pz + dx * :math.sin(a) + dz * :math.cos(a)}
  end

  defp translate({x, y, z}, {dx, dy, dz}), do: {x + dx, y + dy, z + dz}

  defp on_the_spot?({dx, _dy, dz}), do: :math.sqrt(dx * dx + dz * dz) < 1.0e-6

  # How far the point is from the shape's boundary is unknown here, so
  # invariance is checked with a margin: a point counts only when nudging the
  # unit's radius by +-0.02 doesn't change the answer (floating-point edge),
  # nor turning a cone by a millionth of a radian (a unit on its side edge).
  defp robust(t, p, hr) do
    answers =
      for r <- [max(hr - 0.04, 0.0), hr + 0.04], turn <- [-1.0e-6, 1.0e-6] do
        Telegraph.inside?(%{t | yaw: t.yaw + turn}, p, r)
      end

    case Enum.uniq(answers) do
      [answer] -> {:ok, answer}
      _ -> :edge
    end
  end

  property "a circle hits exactly within its radius plus half the hit radius (2D)" do
    check all(
            td <- circle(),
            {cx, cy, cz} <- StreamData.tuple({coord(), coord(), coord()}),
            {dx, dy, dz} <- StreamData.tuple({near(), near(), near()}),
            hr <- hit_radius()
          ) do
      t = Telegraph.new(td, {cx, cy, cz}, 0.0)
      p = {cx + dx, cy + dy, cz + dz}
      d = :math.sqrt(dx * dx + dz * dz)
      expected = d <= td.param00 + hr / 2

      # Away from the exact boundary, where float rounding decides.
      if abs(d - (td.param00 + hr / 2)) > 1.0e-6,
        do: assert(Telegraph.inside?(t, p, hr) == expected)
    end
  end

  property "hits don't depend on where the telegraph is placed (translation)" do
    check all(
            td <- any_shape(),
            caster <- StreamData.tuple({coord(), coord(), coord()}),
            offset <- StreamData.tuple({near(), StreamData.float(min: -5.0, max: 5.0), near()}),
            shift <- StreamData.tuple({coord(), StreamData.float(min: -100.0, max: 100.0), coord()}),
            y <- yaw(),
            hr <- hit_radius(),
            player? <- StreamData.boolean(),
            max_runs: 400
          ) do
      p = translate(caster, offset)
      t1 = Telegraph.new(td, caster, y, caster_is_player: player?)
      t2 = Telegraph.new(td, translate(caster, shift), y, caster_is_player: player?)

      with {:ok, a} <- robust(t1, p, hr),
           {:ok, b} <- robust(t2, translate(p, shift), hr) do
        assert a == b, "#{inspect(td)} yaw #{y}: #{a} vs #{b}"
      end
    end
  end

  property "hits don't depend on which way the world is turned (rotation)" do
    check all(
            td <- any_shape(),
            caster <- StreamData.tuple({near(), StreamData.float(min: -5.0, max: 5.0), near()}),
            offset <- StreamData.tuple({near(), StreamData.float(min: -5.0, max: 5.0), near()}),
            y <- yaw(),
            turn <- yaw(),
            hr <- hit_radius(),
            player? <- StreamData.boolean(),
            max_runs: 400
          ) do
      p = translate(caster, offset)
      t1 = Telegraph.new(td, caster, y, caster_is_player: player?)
      # Yaw grows anticlockwise seen from above in the client's frame: turning
      # the world by `turn` about the caster turns its facing by -turn here
      # (X right, Z towards the viewer).
      t2 = Telegraph.new(td, caster, y - turn, caster_is_player: player?)

      # A unit on the caster's own spot stands in no direction from it: the angle to it is that of
      # atan2(0, 0), and whether a cone holds it depends on the cone's facing (seed 750252).
      with false <- on_the_spot?(offset),
           {:ok, a} <- robust(t1, p, hr),
           {:ok, b} <- robust(t2, rotate(p, caster, turn), hr) do
        assert a == b, "#{inspect(td)} yaw #{y} turn #{turn}: #{a} vs #{b}"
      end
    end
  end

  property "a bigger unit is never harder to hit" do
    check all(
            td <- any_shape(),
            offset <- StreamData.tuple({near(), StreamData.float(min: -5.0, max: 5.0), near()}),
            y <- yaw(),
            h1 <- hit_radius(),
            h2 <- hit_radius(),
            player? <- StreamData.boolean(),
            max_runs: 500
          ) do
      t = Telegraph.new(td, {0.0, 0.0, 0.0}, y, caster_is_player: player?)
      {small, big} = {min(h1, h2), max(h1, h2)}
      if Telegraph.inside?(t, offset, small), do: assert(Telegraph.inside?(t, offset, big))
    end
  end

  property "cones and boxes are mirror-symmetric about the caster's facing" do
    check all(
            td <- StreamData.one_of([cone(), box()]),
            ahead <- StreamData.float(min: -40.0, max: 40.0),
            side <- StreamData.float(min: 0.0, max: 40.0),
            hr <- hit_radius(),
            player? <- StreamData.boolean(),
            max_runs: 400
          ) do
      # Facing -Z (yaw 0): +X and -X are the two sides.
      t = Telegraph.new(td, {0.0, 0.0, 0.0}, 0.0, caster_is_player: player?)

      with {:ok, left} <- robust(t, {-side, 0.0, -ahead}, hr),
           {:ok, right} <- robust(t, {side, 0.0, -ahead}, hr) do
        assert left == right, "#{inspect(td)} at (#{side}, #{ahead}): #{left} vs #{right}"
      end
    end
  end

  property "a creature's cone hits a subset of what a player's would" do
    check all(
            td <- cone(),
            offset <- StreamData.tuple({near(), StreamData.float(min: -5.0, max: 5.0), near()}),
            y <- yaw(),
            hr <- hit_radius(),
            max_runs: 400
          ) do
      creature = Telegraph.new(td, {0.0, 0.0, 0.0}, y, caster_is_player: false)
      player = Telegraph.new(td, {0.0, 0.0, 0.0}, y, caster_is_player: true)
      if Telegraph.inside?(creature, offset, hr), do: assert(Telegraph.inside?(player, offset, hr))
    end
  end

  property "circles and cones ignore height; boxes stop at their height" do
    check all(
            td <- StreamData.one_of([circle(), cone(), box()]),
            {dx, dz} <- StreamData.tuple({near(), near()}),
            dy <- StreamData.float(min: -50.0, max: 50.0),
            hr <- hit_radius()
          ) do
      t = Telegraph.new(td, {0.0, 0.0, 0.0}, 0.0)
      flat = Telegraph.inside?(t, {dx, 0.0, dz}, hr)
      raised = Telegraph.inside?(t, {dx, dy, dz}, hr)

      case td.damageShapeEnum do
        s when s in [2, 7] -> if abs(dy) >= td.param01, do: refute(raised), else: assert(raised == flat)
        _ -> assert raised == flat
      end
    end
  end

  property "a unit at the caster's own position is inside a circle, outside a cone's dead zone" do
    check all(td <- StreamData.one_of([circle(), cone()]), y <- yaw()) do
      t = Telegraph.new(td, {10.0, 0.0, 10.0}, y)

      case td.damageShapeEnum do
        0 -> assert Telegraph.inside?(t, {10.0, 0.0, 10.0}, 0.0)
        _ -> if td.param00 > 0.01, do: refute(Telegraph.inside?(t, {10.0, 0.0, 10.0}, 0.0))
      end
    end
  end
end
