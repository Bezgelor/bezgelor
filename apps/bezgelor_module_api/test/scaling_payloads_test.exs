defmodule Bezgelor.Hooks.ScalingPayloadsTest do
  use ExUnit.Case, async: true

  alias Bezgelor.Hooks.{InstanceCreated, SpawnStats}

  defp created(overrides \\ []),
    do:
      struct!(
        InstanceCreated,
        [world_id: 1, instance_id: 2, kind: :dungeon, difficulty: 0, group_size: 3, capacity: 5] ++
          overrides
      )

  describe "InstanceCreated.sanitize/1" do
    test "keeps a capacity of 1 to 40, a scale inside its bounds and the level scaling flag" do
      p = created(capacity: 3, scale: %{health: 0.5, damage: 0.8}, forces_level_scaling: true)
      assert InstanceCreated.sanitize(p, created()) == p
    end

    test "clamps a capacity outside 1..40 and scale values outside 0.05..10" do
      p = created(capacity: 0, scale: %{health: 0.0, damage: 99})

      assert %{capacity: 1, scale: %{health: 0.05, damage: 10.0}} =
               InstanceCreated.sanitize(p, created())

      assert %{capacity: 40} = InstanceCreated.sanitize(created(capacity: 400), created())
    end

    test "turns anything that is not a number, a map or a boolean into what core had" do
      p = created(capacity: "five", scale: :junk, forces_level_scaling: :yes)

      assert %{capacity: 5, scale: nil, forces_level_scaling: false} =
               InstanceCreated.sanitize(p, created())
    end
  end

  describe "SpawnStats.sanitize/1" do
    test "keeps multipliers inside 0.05..10 and clamps the rest" do
      assert %{health_mult: 0.5, damage_mult: 2.0} =
               SpawnStats.sanitize(%SpawnStats{creature_id: 1, health_mult: 0.5, damage_mult: 2})

      assert %{health_mult: 0.05, damage_mult: 10.0} =
               SpawnStats.sanitize(%SpawnStats{
                 creature_id: 1,
                 health_mult: -3,
                 damage_mult: 1000
               })

      assert %{health_mult: 1.0, damage_mult: 1.0} =
               SpawnStats.sanitize(%SpawnStats{
                 creature_id: 1,
                 health_mult: "x",
                 damage_mult: nil
               })
    end
  end
end
