defmodule BezgelorCore.MovementInterpolateTest do
  @moduledoc """
  `Movement.path_length/1` and `Movement.interpolate_path/2` walk the waypoint tuples instead of
  building pair lists and Vector3 structs. These tests hold them to the code they replaced (kept
  below as `Reference`, as it was) on many random paths and progress values.

  The new code has two clauses per step: one for all-float coordinates (arithmetic in float
  registers) and one for any integer among them. The random paths exercise both, and paths that
  mix them switch between the two from one segment to the next.

  The comparison is exact, bit for bit, not within an epsilon: the new code does the same
  floating-point operations in the same order (the sum from 0.0 left to right, then
  `x1 + (x2 - x1) * p` for each coordinate), and IEEE 754 arithmetic on the same operands in the
  same order gives the same bits. A tolerance would hide a reordering of the sum, which could
  move a creature by a rounding step and change which segment a progress falls in.

  One outcome differs on purpose: where the old code divided 0.0 by 0.0 (a target at distance 0.0
  inside a segment of length 0, at the start of a path) and raised ArithmeticError, the new code
  gives the path's first point. `before/2` is the old outcome with that one case replaced, and
  every other outcome, other errors included, must match the old one exactly.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorCore.Movement

  defmodule Reference do
    @moduledoc false
    # Movement.path_length/1 and Movement.interpolate_path/2 before the change, unchanged.
    alias BezgelorCore.Types.Vector3

    def path_length([]), do: 0.0
    def path_length([_single]), do: 0.0

    def path_length(path) do
      path
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.reduce(0.0, fn [{x1, y1, z1}, {x2, y2, z2}], acc ->
        v1 = %Vector3{x: x1, y: y1, z: z1}
        v2 = %Vector3{x: x2, y: y2, z: z2}
        acc + Vector3.distance(v1, v2)
      end)
    end

    def path_duration(path, speed) when speed > 0 do
      length = path_length(path)
      round(length / speed * 1000)
    end

    def path_duration(_path, _speed), do: 0

    def interpolate_path([], _progress), do: {0.0, 0.0, 0.0}
    def interpolate_path([single], _progress), do: single
    def interpolate_path(path, progress) when progress <= 0.0, do: hd(path)
    def interpolate_path(path, progress) when progress >= 1.0, do: List.last(path)

    def interpolate_path(path, progress) do
      total_length = path_length(path)
      target_distance = total_length * progress

      find_position_at_distance(path, target_distance, 0.0)
    end

    defp find_position_at_distance([current], _target, _accumulated), do: current

    defp find_position_at_distance(
           [{x1, y1, z1} = _current, {x2, y2, z2} = next | rest],
           target,
           accumulated
         ) do
      v1 = %Vector3{x: x1, y: y1, z: z1}
      v2 = %Vector3{x: x2, y: y2, z: z2}
      segment_length = Vector3.distance(v1, v2)

      if accumulated + segment_length >= target do
        segment_progress = (target - accumulated) / segment_length

        interpolated =
          Vector3.add(v1, Vector3.multiply(Vector3.subtract(v2, v1), segment_progress))

        Vector3.to_tuple(interpolated)
      else
        find_position_at_distance([next | rest], target, accumulated + segment_length)
      end
    end
  end

  # -- generators (seeded, so a failure repeats) --------------------------------------------

  defp seed(n), do: :rand.seed(:exsss, {n, n * 7 + 1, n * 13 + 2})

  defp uniform(lo, hi), do: lo + :rand.uniform_real() * (hi - lo)

  # A walk like Movement.direct_path/3 makes: steps of about 2 units, the height drifting.
  defp walk_path(n) do
    start = {uniform(-8000.0, 8000.0), uniform(-1000.0, 1000.0), uniform(-8000.0, 8000.0)}

    Enum.reduce(1..(n - 1)//1, [start], fn _, [{x, y, z} | _] = acc ->
      angle = uniform(0.0, 2 * :math.pi())
      step = if :rand.uniform(10) == 1, do: uniform(0.0, 2.0), else: 2.0
      [{x + step * :math.cos(angle), y + uniform(-0.5, 0.5), z + step * :math.sin(angle)} | acc]
    end)
    |> Enum.reverse()
  end

  # Floats and integers mixed: some coordinates of a walk made whole numbers.
  defp mixed_path(n) do
    for {x, y, z} <- walk_path(n),
        do: {maybe_integer(x), maybe_integer(y), maybe_integer(z)}
  end

  defp maybe_integer(v), do: if(:rand.uniform(4) == 1, do: trunc(v), else: v)

  # Points anywhere in a wide box: long, uneven segments.
  defp scattered_path(n),
    do:
      for(
        _ <- 1..n,
        do: {uniform(-5000.0, 5000.0), uniform(-500.0, 500.0), uniform(-5000.0, 5000.0)}
      )

  # Whole-number coordinates (a waypoint given as integers stays integers).
  defp integer_path(n),
    do:
      for(
        _ <- 1..n,
        do: {:rand.uniform(400) - 200, :rand.uniform(40) - 20, :rand.uniform(400) - 200}
      )

  # Repeated points (zero-length segments) between others, not all the same.
  defp repeating_path(n) do
    base = walk_path(max(2, div(n, 2)))
    Enum.flat_map(base, fn p -> List.duplicate(p, :rand.uniform(3)) end)
  end

  # Far from the origin with tiny steps: the most rounding in each subtraction.
  defp far_tiny_path(n) do
    {x0, y0, z0} = {uniform(1.0e6, 2.0e6), uniform(-1.0e5, 1.0e5), uniform(-2.0e6, -1.0e6)}

    for i <- 0..(n - 1)//1,
        do:
          {x0 + i * uniform(1.0e-6, 1.0e-3), y0 + uniform(-1.0e-6, 1.0e-6),
           z0 + i * uniform(1.0e-6, 1.0e-3)}
  end

  # One point repeated, sometimes written with integers, -0.0 or a mix (equal as numbers).
  defp one_point_path(n) do
    {x, y, z} = {uniform(-100.0, 100.0), uniform(-10.0, 10.0), uniform(-100.0, 100.0)}
    forms = [{x, y, z}, {0, 0, 0}, {0.0, 0.0, 0.0}, {-0.0, 0.0, -0.0}, {0, -0.0, 0.0}]
    p = Enum.random(forms)

    if elem(p, 0) == 0,
      do: for(_ <- 1..n, do: Enum.random(Enum.drop(forms, 1))),
      else: List.duplicate(p, n)
  end

  # A walk whose first point is repeated: a zero-length segment at the start.
  defp leading_repeat_path(n) do
    [first | _] = path = walk_path(max(2, n - 1))
    [first | path]
  end

  defp random_path do
    n = Enum.random([2, 2, 3, 4, 5, 8, 10, 16, 30, 64, 150])

    case :rand.uniform(8) do
      1 -> walk_path(n)
      2 -> scattered_path(n)
      3 -> integer_path(n)
      4 -> repeating_path(n)
      5 -> far_tiny_path(n)
      6 -> mixed_path(n)
      7 -> one_point_path(n)
      8 -> leading_repeat_path(n)
    end
  end

  # Progress values: random, the edges, outside 0..1, and each waypoint's own fraction of the
  # length (the target then falls exactly on a segment's end, where `>=` decides the segment).
  defp progresses(path) do
    total = Reference.path_length(path)

    breakpoints =
      if total > 0.0 do
        path
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.map_reduce(0.0, fn [a, b], acc ->
          acc = acc + Reference.path_length([a, b])
          {acc / total, acc}
        end)
        |> elem(0)
        # A long path's breakpoints, a sample of them (all of a short path's).
        |> Enum.take_random(24)
      else
        []
      end

    random = for _ <- 1..8, do: :rand.uniform_real()

    # (5.0e-324 and 1.0e-320: so small that length * progress can round to 0.0.)
    [0.0, 1.0, 0, 1, -0.25, 1.5, 1.0e-12, 1.0 - 1.0e-12, 0.5, 5.0e-324, 1.0e-320] ++
      random ++ breakpoints
  end

  # The value and its exact bits (so 0.0 and -0.0, or a last-bit difference, show).
  defp exact({x, y, z} = position), do: {position, bits(x), bits(y), bits(z)}
  defp bits(f) when is_float(f), do: <<f::float-64>>
  defp bits(i), do: i

  defp outcome(fun) do
    {:ok, exact(fun.())}
  rescue
    e -> {:raised, e.__struct__}
  end

  defp length_of(path) do
    {:ok, Movement.path_length(path)}
  rescue
    ArithmeticError -> :raised
  end

  # The old outcome, with the 0.0 / 0.0 case given the path's first point. That case is a target
  # of 0.0 (length * progress rounds to 0) with the path's first segment of length 0.
  defp before(path, progress) do
    case outcome(fn -> Reference.interpolate_path(path, progress) end) do
      {:raised, ArithmeticError} = raised ->
        [a, b | _] = path

        if Reference.path_length(path) * progress == 0.0 and Reference.path_length([a, b]) == 0.0,
          do: {:ok, exact(a)},
          else: raised

      other ->
        other
    end
  end

  # -- tests --------------------------------------------------------------------------

  test "interpolate_path/2 gives the same position, bit for bit, as before on random paths" do
    seed(1)

    count =
      Enum.reduce(1..2000, 0, fn _, count ->
        path = random_path()

        Enum.reduce(progresses(path), count, fn progress, count ->
          expected = before(path, progress)
          actual = outcome(fn -> Movement.interpolate_path(path, progress) end)

          # (The message is built only for a difference.)
          if actual != expected do
            flunk(
              "progress #{inspect(progress)} on #{inspect(path, limit: :infinity)}: " <>
                "#{inspect(actual)}, before #{inspect(expected)}"
            )
          end

          # The same with the path's length handed in, unless the path has none (the sum raises).
          with {:ok, length} <- length_of(path) do
            assert outcome(fn -> Movement.interpolate_path(path, progress, length) end) == actual
          end

          count + 1
        end)
      end)

    assert count > 30_000
  end

  test "path_length/1 and path_duration/2 are the same, bit for bit, as before" do
    seed(2)

    for _ <- 1..3000 do
      path = random_path()
      assert bits(Movement.path_length(path)) == bits(Reference.path_length(path))

      for speed <- [0, -1.0, 0.7, 2.0, 2.5, 7.0] do
        assert Movement.path_duration(path, speed) == Reference.path_duration(path, speed)
      end
    end

    for path <- [[], [{1.0, 2.0, 3.0}]] do
      assert bits(Movement.path_length(path)) == bits(Reference.path_length(path))
    end
  end

  test "the short paths and the edges are as before" do
    for path <- [[], [{3.0, 4.0, 5.0}], [{1, 2, 3}]], progress <- [-1.0, 0.0, 0.5, 1.0, 2.0] do
      assert Movement.interpolate_path(path, progress) ===
               Reference.interpolate_path(path, progress)
    end

    path = [{0.0, 0.0, 0.0}, {2.0, 0.0, 0.0}, {4.0, 0.0, 0.0}]
    assert Movement.interpolate_path(path, 0.25) === {1.0, 0.0, 0.0}
    assert Movement.interpolate_path(path, 0.5) === {2.0, 0.0, 0.0}
    assert Movement.interpolate_path(path, 0.75) === {3.0, 0.0, 0.0}
  end

  test "a path of one point repeated gives that point between its ends (before: 0.0 / 0.0 raised)" do
    for path <- [
          [{1.0, 2.0, 3.0}, {1.0, 2.0, 3.0}],
          List.duplicate({5, 5, 5}, 4),
          # Equal as numbers, written differently: the first point comes back as it is written.
          [{0, -0.0, 0.0}, {0.0, 0.0, -0.0}, {0, 0, 0}],
          [{-0.0, 0.0, 0.0}, {0, 0, 0}]
        ],
        progress <- [0.5, 5.0e-324, 0.9999999999999999] do
      assert {:raised, ArithmeticError} =
               outcome(fn -> Reference.interpolate_path(path, progress) end)

      assert outcome(fn -> Movement.interpolate_path(path, progress) end) ==
               {:ok, exact(hd(path))}

      # Its ends are its point, as before.
      assert Movement.interpolate_path(path, 0.0) === hd(path)
      assert Movement.interpolate_path(path, 1.0) === List.last(path)
    end
  end

  test "a first segment of length 0 with a target of 0.0 gives the first point (before: raised)" do
    # A length under 0.5 times 5.0e-324 rounds to 0.0: the target is at the start, in the
    # zero-length first segment.
    for path <- [
          [{0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}, {0.1, 0.0, 0.0}],
          [{0, 0, 0}, {0.0, -0.0, 0.0}, {0.1, 0.0, 0.0}, {0.3, 0.1, 0.0}]
        ] do
      assert {:raised, ArithmeticError} =
               outcome(fn -> Reference.interpolate_path(path, 5.0e-324) end)

      assert outcome(fn -> Movement.interpolate_path(path, 5.0e-324) end) ==
               {:ok, exact(hd(path))}

      # A target past 0.0 skips the zero-length segment and divides in the next, as before.
      assert exact(Movement.interpolate_path(path, 0.25)) ==
               exact(Reference.interpolate_path(path, 0.25))
    end
  end

  test "a target of 0.0 in a segment longer than 0 divides as before (no shortcut to the first point)" do
    # 0.5 * 5.0e-324 rounds to 0.0, so the target is 0.0, but the first segment is 0.5 long:
    # 0.0 / 0.5 gives {0.0, 1.0, 2.0}, not the first point {-0.0, 1, 2} as written.
    path = [{-0.0, 1, 2}, {0.5, 1, 2}]
    assert exact(Movement.interpolate_path(path, 5.0e-324)) == exact({0.0, 1.0, 2.0})

    assert exact(Movement.interpolate_path(path, 5.0e-324)) ==
             exact(Reference.interpolate_path(path, 5.0e-324))
  end

  test "a segment too long for a float raises as before" do
    for path <- [
          [{0.0, 0.0, 0.0}, {1.0e200, 0.0, 0.0}],
          [{0, 0, 0}, {1.0e200, 0, 0}],
          [{0.0, 0.0, 0.0}, {1.0, 1.0, 1.0}, {0.0, -1.0e180, 0.0}]
        ],
        progress <- [0.5, 0.999] do
      assert {:raised, ArithmeticError} =
               outcome(fn -> Movement.interpolate_path(path, progress) end)

      assert {:raised, ArithmeticError} =
               outcome(fn -> Reference.interpolate_path(path, progress) end)

      assert {:raised, ArithmeticError} = outcome(fn -> {Movement.path_length(path), 0, 0} end)
      assert {:raised, ArithmeticError} = outcome(fn -> {Reference.path_length(path), 0, 0} end)
    end
  end

  test "a creature's wander, at the progress its behaviour asks for, is where it was before" do
    seed(3)

    for _ <- 1..500 do
      path =
        Movement.random_path(
          {uniform(-100.0, 100.0), 0.0, uniform(-100.0, 100.0)},
          {0.0, 0.0, 0.0},
          15.0
        )

      duration = Movement.path_duration(path, 2.5)

      for elapsed <- [0, 1, div(duration, 3), duration - 1, duration, duration + 250] do
        progress = min(1.0, elapsed / max(1, duration))

        assert exact(Movement.interpolate_path(path, progress)) ==
                 exact(Reference.interpolate_path(path, progress))
      end
    end
  end
end
