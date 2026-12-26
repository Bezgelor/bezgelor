defmodule BezgelorCore.Movement do
  @moduledoc """
  Movement generation and path calculation for entities.

  ## Overview

  This module provides movement generators that calculate waypoint paths:

  - `DirectMovementGenerator` - Straight-line path from A to B
  - `RandomMovementGenerator` - Random wandering within a leash radius

  Generators produce lists of waypoints that can be sent to clients
  via ServerEntityCommand packets.

  ## Usage

      # Direct movement to a target
      path = Movement.direct_path(current_pos, target_pos)

      # Random wander from current position
      path = Movement.random_path(current_pos, leash_pos, wander_range)

  ## Path Format

  Paths are lists of `{x, y, z}` tuples representing waypoints.
  Waypoints are generated at `@step_size` intervals (2.0 units by default).
  """

  alias BezgelorCore.Types.Vector3

  # Distance between waypoints (same as NexusForever)
  @step_size 2.0

  # Spline modes for path playback
  @type spline_mode :: :one_shot | :loop | :back_and_forth

  @type position :: {float(), float(), float()}
  @type path :: [position()]

  @doc """
  Calculate a direct path from start to destination.

  Generates waypoints at 2-unit intervals along a straight line.
  The final waypoint is always the exact destination.

  ## Parameters
    - `start` - Starting position as {x, y, z}
    - `destination` - Target position as {x, y, z}
    - `terrain_fn` - Optional function to get terrain height: fn(x, z) -> y

  ## Returns
  List of waypoint positions [{x, y, z}, ...]

  ## Example

      iex> Movement.direct_path({0.0, 0.0, 0.0}, {10.0, 0.0, 0.0})
      [{0.0, 0.0, 0.0}, {2.0, 0.0, 0.0}, {4.0, 0.0, 0.0}, {6.0, 0.0, 0.0}, {8.0, 0.0, 0.0}, {10.0, 0.0, 0.0}]
  """
  @spec direct_path(position(), position(), (float(), float() -> float()) | nil) :: path()
  def direct_path(start, destination, terrain_fn \\ nil)

  def direct_path({sx, sy, sz} = start, {dx, dy, dz} = destination, terrain_fn) do
    start_vec = %Vector3{x: sx, y: sy, z: sz}
    dest_vec = %Vector3{x: dx, y: dy, z: dz}

    distance = Vector3.distance_2d(start_vec, dest_vec)

    if distance < @step_size do
      # Too close, just return start and destination
      [start, destination]
    else
      angle = Vector3.angle_to(start_vec, dest_vec)
      num_steps = floor(distance / @step_size)

      # Generate intermediate waypoints
      waypoints =
        for i <- 0..(num_steps - 1) do
          point = Vector3.get_point_2d(start_vec, angle, @step_size * i)

          # Apply terrain height if provided
          y =
            if terrain_fn do
              terrain_fn.(point.x, point.z)
            else
              # Interpolate Y between start and dest
              progress = i / num_steps
              sy + (dy - sy) * progress
            end

          {point.x, y, point.z}
        end

      # Always end at exact destination
      waypoints ++ [destination]
    end
  end

  @doc """
  Calculate a random wandering path from current position.

  Picks a random point within `wander_range` of the `leash_position`,
  then generates a direct path to that point.

  ## Parameters
    - `current_pos` - Current entity position
    - `leash_pos` - Center point for wandering (usually spawn position)
    - `wander_range` - Maximum distance from leash center
    - `terrain_fn` - Optional function to get terrain height

  ## Returns
  List of waypoint positions [{x, y, z}, ...]
  """
  @spec random_path(position(), position(), float(), (float(), float() -> float()) | nil) ::
          path()
  def random_path(current_pos, leash_pos, wander_range, terrain_fn \\ nil) do
    {lx, ly, lz} = leash_pos
    leash_vec = %Vector3{x: lx, y: ly, z: lz}

    # Pick random destination within wander range of leash
    dest_vec = Vector3.get_random_point_2d(leash_vec, wander_range)

    # Get terrain height for destination if available
    dest_y =
      if terrain_fn do
        terrain_fn.(dest_vec.x, dest_vec.z)
      else
        ly
      end

    destination = {dest_vec.x, dest_y, dest_vec.z}

    direct_path(current_pos, destination, terrain_fn)
  end

  @doc """
  Calculate path to follow a target entity.

  Calculates position behind the target and generates path to that point.
  Used for pets, companions, and escorting NPCs.

  ## Parameters
    - `current_pos` - Follower's current position
    - `target_pos` - Target entity position
    - `target_rotation` - Target's facing direction (radians)
    - `follow_distance` - How far behind to follow
    - `terrain_fn` - Optional terrain height function

  ## Returns
  List of waypoint positions or empty list if already close enough.
  """
  @spec follow_path(position(), position(), float(), float(), (float(), float() -> float()) | nil) ::
          path()
  def follow_path(current_pos, target_pos, target_rotation, follow_distance, terrain_fn \\ nil) do
    {tx, ty, tz} = target_pos
    target_vec = %Vector3{x: tx, y: ty, z: tz}

    # Calculate position behind target
    # Rotation is facing direction, so we go in opposite direction
    behind_angle = target_rotation + :math.pi()
    dest_vec = Vector3.get_point_2d(target_vec, behind_angle, follow_distance)

    # Get terrain height if available
    dest_y =
      if terrain_fn do
        terrain_fn.(dest_vec.x, dest_vec.z)
      else
        ty
      end

    destination = {dest_vec.x, dest_y, dest_vec.z}

    # Only generate path if we need to move
    {cx, cy, cz} = current_pos
    current_vec = %Vector3{x: cx, y: cy, z: cz}
    dest_check = %Vector3{x: dest_vec.x, y: dest_y, z: dest_vec.z}

    if Vector3.distance_2d(current_vec, dest_check) > @step_size do
      direct_path(current_pos, destination, terrain_fn)
    else
      []
    end
  end

  @doc """
  Calculate the total length of a path.
  """
  @spec path_length(path()) :: float()
  def path_length([]), do: 0.0
  def path_length([_single]), do: 0.0

  def path_length([first | rest]), do: sum_segments(first, rest, 0.0)

  # The segments' lengths added left to right from 0.0, the same sum in the same order as
  # `Vector3.distance/2` over each pair of waypoints, so it rounds the same way. Walked on the
  # tuples: no pair lists and no Vector3 structs are built. This runs each time a creature
  # sets off (`AI` keeps the length with the path), and in `interpolate_path/2` for a path whose length
  # nobody kept, so what it leaves for the garbage collector matters as much as its steps.
  defp sum_segments(_previous, [], acc), do: acc

  # Every coordinate a float, as in nearly every path: with the guards the compiler keeps the
  # arithmetic in float registers, and only the square root's argument and result and the sum go
  # on the heap. Same operations, same order, same results as the clause below.
  defp sum_segments({x1, y1, z1}, [{x2, y2, z2} = next | rest], acc)
       when is_float(x1) and is_float(y1) and is_float(z1) and is_float(x2) and is_float(y2) and
              is_float(z2) and is_float(acc) do
    dx = x2 - x1
    dy = y2 - y1
    dz = z2 - z1
    sum_segments(next, rest, acc + :math.sqrt(dx * dx + dy * dy + dz * dz))
  end

  # Any coordinate an integer.
  defp sum_segments({x1, y1, z1}, [{x2, y2, z2} = next | rest], acc),
    do: sum_segments(next, rest, acc + segment_length(x1, y1, z1, x2, y2, z2))

  # `Vector3.distance/2` on the coordinates: the same operations in the same order.
  defp segment_length(x1, y1, z1, x2, y2, z2) do
    dx = x2 - x1
    dy = y2 - y1
    dz = z2 - z1
    :math.sqrt(dx * dx + dy * dy + dz * dz)
  end

  @doc """
  Calculate travel time for a path at a given speed.

  ## Parameters
    - `path` - List of waypoints
    - `speed` - Movement speed in units per second

  ## Returns
  Time in milliseconds to traverse the path.
  """
  @spec path_duration(path(), float()) :: non_neg_integer()
  def path_duration(path, speed) when speed > 0 do
    length = path_length(path)
    round(length / speed * 1000)
  end

  def path_duration(_path, _speed), do: 0

  @doc """
  Get position along a path at a given progress.

  ## Parameters
    - `path` - List of waypoints
    - `progress` - Progress along path (0.0 to 1.0)

  ## Returns
  Interpolated position at the given progress.
  """
  @spec interpolate_path(path(), float()) :: position()
  def interpolate_path([], _progress), do: {0.0, 0.0, 0.0}
  def interpolate_path([single], _progress), do: single
  def interpolate_path(path, progress) when progress <= 0.0, do: hd(path)
  def interpolate_path(path, progress) when progress >= 1.0, do: List.last(path)

  def interpolate_path(path, progress), do: interpolate_path(path, progress, path_length(path))

  @doc """
  `interpolate_path/2` for a caller that has kept the path's length (`path_length/1`), so it is not added up again.
  """
  @spec interpolate_path(path(), float(), float()) :: position()
  def interpolate_path([], _progress, _length), do: {0.0, 0.0, 0.0}
  def interpolate_path([single], _progress, _length), do: single
  def interpolate_path(path, progress, _length) when progress <= 0.0, do: hd(path)
  def interpolate_path(path, progress, _length) when progress >= 1.0, do: List.last(path)

  def interpolate_path([first | rest], progress, length),
    do: find_position_at_distance(first, rest, length * progress, 0.0)

  @doc """
  The part of a path still ahead at a given progress (0.0 to 1.0 of its length): the
  position reached there, then every later point of the path, so a unit sent it carries on
  along the same route (round its corners) to the same end.
  """
  @spec remaining_path(path(), float()) :: path()
  def remaining_path([_, _ | _] = path, progress) do
    target = path_length(path) * min(max(progress, 0.0), 1.0)
    drop_travelled(path, target, 0.0)
  end

  def remaining_path(path, _progress), do: path

  defp drop_travelled([last], _target, _accumulated), do: [last]

  defp drop_travelled([{x1, y1, z1} = current, {x2, y2, z2} = next | rest], target, accumulated) do
    v1 = %Vector3{x: x1, y: y1, z: z1}
    v2 = %Vector3{x: x2, y: y2, z: z2}
    segment_length = Vector3.distance(v1, v2)

    cond do
      accumulated + segment_length <= target ->
        drop_travelled([next | rest], target, accumulated + segment_length)

      target <= accumulated ->
        [current, next | rest]

      true ->
        along =
          Vector3.multiply(Vector3.subtract(v2, v1), (target - accumulated) / segment_length)

        [Vector3.to_tuple(Vector3.add(v1, along)), next | rest]
    end
  end

  defp find_position_at_distance(current, [], _target, _accumulated), do: current

  # Every coordinate a float: as `sum_segments/3`, the arithmetic stays in float registers.
  # `dx` is `x2 - x1`, the value the clause below computes again.
  defp find_position_at_distance(
         {x1, y1, z1} = current,
         [{x2, y2, z2} = next | rest],
         target,
         accumulated
       )
       when is_float(x1) and is_float(y1) and is_float(z1) and is_float(x2) and is_float(y2) and
              is_float(z2) and is_float(target) and is_float(accumulated) do
    dx = x2 - x1
    dy = y2 - y1
    dz = z2 - z1
    segment_length = :math.sqrt(dx * dx + dy * dy + dz * dz)

    cond do
      accumulated + segment_length < target ->
        find_position_at_distance(next, rest, target, accumulated + segment_length)

      # See the clause below.
      segment_length == 0.0 ->
        current

      true ->
        segment_progress = (target - accumulated) / segment_length
        {x1 + dx * segment_progress, y1 + dy * segment_progress, z1 + dz * segment_progress}
    end
  end

  # Any coordinate an integer.
  defp find_position_at_distance(
         {x1, y1, z1} = current,
         [{x2, y2, z2} = next | rest],
         target,
         accumulated
       ) do
    segment_length = segment_length(x1, y1, z1, x2, y2, z2)

    cond do
      accumulated + segment_length < target ->
        find_position_at_distance(next, rest, target, accumulated + segment_length)

      # The target falls in a segment of length 0. That happens only at the start of a path whose
      # first points are the same, with the target at distance 0.0: every point the same, or a
      # progress so small that length * progress rounds to 0.0. The division below would be
      # 0.0 / 0.0, which raises ArithmeticError; the position there is the path's first point, as
      # at progress 0. Every other segment divides as before.
      segment_length == 0.0 ->
        current

      true ->
        # Target is in this segment. `Vector3.add(v1, Vector3.multiply(Vector3.subtract(v2, v1), p))`
        # worked out on the coordinates, with the same operations in the same order.
        segment_progress = (target - accumulated) / segment_length

        {x1 + (x2 - x1) * segment_progress, y1 + (y2 - y1) * segment_progress,
         z1 + (z2 - z1) * segment_progress}
    end
  end

  @doc """
  Check if a position is within leash range of spawn.
  """
  @spec within_leash?(position(), position(), float()) :: boolean()
  def within_leash?({x1, y1, z1}, {x2, y2, z2}, leash_range) do
    v1 = %Vector3{x: x1, y: y1, z: z1}
    v2 = %Vector3{x: x2, y: y2, z: z2}
    Vector3.distance_2d(v1, v2) <= leash_range
  end
end
