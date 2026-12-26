defmodule BezgelorCore.AIPathLengthTest do
  @moduledoc """
  A walking creature keeps the length of its path (`movement_length`), so that asking where it is does not add the
  whole path up each time. These tests hold every position to the one worked out from the path alone, bit for bit:
  along whole legs, after a new leg, after a path put in its place, and at another speed.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorCore.{AI, Movement}

  # Not flat, so the points of a leg do not lie on one line.
  defp ground(x, z), do: 3.0 * :math.sin(x / 7.0) + 2.0 * :math.cos(z / 5.0)

  defp patrol(opts \\ []) do
    waypoints =
      for {x, z, pause} <- [
            {0.0, 0.0, 0},
            {31.7, 4.2, 0},
            {40.1, -22.9, 0},
            {11.3, -35.5, 500},
            {-8.8, -12.4, 0}
          ],
          do: %{position: {x, ground(x, z), z}, pause_ms: pause}

    AI.new(
      {0.0, 0.0, 0.0},
      Keyword.merge(
        [patrol_waypoints: waypoints, patrol_speed: 2.3, patrol_ground: &ground/2],
        opts
      )
    )
  end

  defp set_off(ai, from) do
    {:start_patrol, ai} =
      AI.tick(%{ai | state: :patrol, patrol_pause_until: nil, movement_start_time: nil}, %{
        position: from
      })

    ai
  end

  # Where the creature is by its path alone: the length added up again.
  defp from_path_alone(
         %AI{movement_path: path, movement_start_time: start, movement_duration: duration},
         now
       ),
       do: Movement.interpolate_path(path, min(1.0, (now - start) / max(1, duration)))

  defp bits({x, y, z}), do: {<<x::float-64>>, <<y::float-64>>, <<z::float-64>>}

  # Every 17 ms from before the start until after the end.
  defp assert_same_all_along(ai) do
    start = ai.movement_start_time

    for now <- (start - 34)..(start + ai.movement_duration + 300)//17 do
      assert bits(AI.current_position(ai, now)) == bits(from_path_alone(ai, now)),
             "#{now - start} ms after setting off"
    end
  end

  defp assert_keeps_its_length(ai) do
    assert {path, length} = ai.movement_length
    assert path == ai.movement_path
    assert length === Movement.path_length(ai.movement_path)
  end

  test "a patrol is where it was along each whole leg, one leg after the other" do
    Enum.reduce(1..6, patrol(), fn _, ai ->
      ai = set_off(ai, AI.current_position(ai, 0) || {0.0, 0.0, 0.0})
      assert length(ai.movement_path) > 10
      assert_keeps_its_length(ai)
      assert_same_all_along(ai)
      ai
    end)
  end

  test "a wander is where it was along its whole path" do
    for n <- 1..40 do
      path = Movement.random_path({n * 1.1, 0.5, -n * 0.7}, {0.0, 0.0, 0.0}, 25.0, &ground/2)

      ai =
        AI.start_wander(AI.new({0.0, 0.0, 0.0}), path, Movement.path_duration(path, 2.5), 1_000)

      assert_keeps_its_length(ai)
      assert_same_all_along(ai)
    end
  end

  test "a new path counts by its own length, also when only the path was replaced" do
    ai = set_off(patrol(), {0.0, 0.0, 0.0})
    other = Movement.direct_path({5.0, 1.0, 5.0}, {90.0, 8.0, -60.0}, &ground/2)

    replaced = %{ai | movement_path: other}
    assert_same_all_along(replaced)

    again = AI.start_wander(ai, other, 9_000, 77)
    assert_keeps_its_length(again)
    assert_same_all_along(again)
  end

  test "the kept length is the one that is used" do
    ai = set_off(patrol(), {0.0, 0.0, 0.0})
    half_way = ai.movement_start_time + div(ai.movement_duration, 2)
    {path, length} = ai.movement_length
    # A length that isn't true shows: the creature would be elsewhere.
    refute AI.current_position(%{ai | movement_length: {path, length / 2}}, half_way) ==
             AI.current_position(ai, half_way)
  end

  test "another speed changes how long the leg takes, not where it leads" do
    for speed <- [0.7, 2.3, 7.0, 14.5] do
      ai = set_off(patrol(patrol_speed: speed), {0.0, 0.0, 0.0})
      assert ai.movement_duration == Movement.path_duration(ai.movement_path, speed)
      assert_same_all_along(ai)
      # Slowed down or hurried on under way: the same path with another duration.
      assert_same_all_along(%{ai | movement_duration: div(ai.movement_duration, 3)})
      assert_same_all_along(%{ai | movement_duration: ai.movement_duration * 2})
    end
  end

  test "a creature that stands keeps no path and no length" do
    ai = set_off(patrol(), {0.0, 0.0, 0.0})

    for standing <- [
          AI.stop_patrol_leg(ai, ai.movement_start_time + 900),
          AI.complete_wander(ai),
          AI.without_path(ai)
        ] do
      assert %{
               movement_path: [],
               movement_start_time: nil,
               movement_duration: 0,
               movement_length: nil
             } = standing

      assert AI.current_position(standing, ai.movement_start_time + 900) == nil
    end
  end

  test "a creature made before the length was kept walks on, and its next leg keeps one" do
    old = patrol() |> set_off({0.0, 0.0, 0.0}) |> Map.delete(:movement_length)
    assert_same_all_along(old)

    assert %AI{movement_path: []} = AI.stop_patrol_leg(old, old.movement_start_time + 900)
    assert_keeps_its_length(set_off(old, {0.0, 0.0, 0.0}))
  end
end
