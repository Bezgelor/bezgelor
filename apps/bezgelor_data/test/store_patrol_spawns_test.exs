defmodule BezgelorData.StorePatrolSpawnsTest do
  @moduledoc """
  A placed creature that walks a spline (`entity_splines.json`, from the NexusForever world data) carries the path of
  that spline in the Store, worked out at every start.
  """
  use ExUnit.Case

  alias BezgelorData.{DataDir, Store}

  defp placed(world) do
    {:ok, zone} = Store.get_creature_spawns(world)
    Map.new(zone.creature_spawns, &{{&1.creature_id, &1.position}, &1})
  end

  # A negative speed in the data stands for the default.
  defp path(%{"spline_id" => id, "speed" => speed}) do
    with {:ok, %{waypoints: waypoints}} <- Store.get_spline_as_patrol(id),
         do: {if(speed < 0, do: 3.0, else: speed), waypoints},
         else: (:error -> nil)
  end

  test "every placed creature with a spline has the spline's path and speed" do
    walks =
      DataDir.resolve("entity_splines.json")
      |> File.read!()
      |> Jason.decode!()
      |> Map.fetch!("by_world")

    checked =
      for {world, entities} <- walks,
          spawns = placed(String.to_integer(world)),
          # a few creatures of one kind stand within a yard of each other, each with a spline of its own
          {{id, [x, y, z]}, near} <-
            Enum.group_by(
              entities,
              &{&1["creature_id"], Enum.map(&1["position"], fn c -> round(c) end)}
            ),
          %{"position" => position} <- near,
          spawn = spawns[{id, position}],
          paths = for(%{"spline" => s} <- near, path = path(s), do: path),
          paths != [] do
        assert {spawn[:patrol_speed], spawn[:patrol_waypoints]} in paths,
               "creature #{id} at #{x}, #{y}, #{z} in world #{world} does not walk its spline"
      end

    assert length(checked) > 3000
  end
end
