defmodule BezgelorMod.DungeonScalingTest do
  use ExUnit.Case, async: true

  alias Bezgelor.Hooks.{InstanceCreated, SpawnStats}
  alias BezgelorMod.DungeonScaling, as: Mod

  defp settings(overrides \\ %{}),
    do: Map.merge(Bezgelor.Module.Settings.defaults(Mod.settings()), Map.new(overrides))

  defp created(overrides \\ []),
    do:
      struct!(
        InstanceCreated,
        [world_id: 100, instance_id: 2, kind: :dungeon, group_size: 1, capacity: 5] ++ overrides
      )

  defp run(payload, s \\ settings()), do: Mod.filter(:instance_created, payload, %{settings: s})

  test "it filters the two instance hooks" do
    assert Mod.hooks() == [filter: [instance_created: 50, creature_spawn_stats: 50]]
  end

  describe "instance_created" do
    test "a solo player gets an instance for one, with the curve's scale for one" do
      assert %{capacity: 1, scale: %{health: 0.25, damage: 0.4}} = run(created(group_size: 1))
    end

    test "a full group of five gets a full-strength instance for five" do
      assert %{capacity: 5, scale: nil} = run(created(group_size: 5))
    end

    test "in between, the curve's value for the group size" do
      assert %{capacity: 3, scale: %{health: 0.7, damage: 0.8}} = run(created(group_size: 3))
    end

    test "the capacity is never above what the map admits" do
      assert %{capacity: 5} = run(created(group_size: 9))
    end

    test "kinds the setting does not list are left as they are" do
      for kind <- [:micro, :tutorial, :pvp, :open] do
        p = created(kind: kind)
        assert run(p) == p
      end

      p = created(kind: :raid, capacity: 20, group_size: 2)
      assert %{capacity: 2} = run(p)
      assert run(p, settings(kinds: "dungeon")) == p
    end

    test "the curve is for five players: a bigger map's group is counted as a share of its size" do
      raid = [kind: :raid, capacity: 20]
      assert %{capacity: 4, scale: %{health: 0.25}} = run(created([group_size: 4] ++ raid))
      assert %{capacity: 20, scale: nil} = run(created([group_size: 20] ++ raid))
      assert %{capacity: 10, scale: %{health: 0.7}} = run(created([group_size: 10] ++ raid))
    end

    test "a world list limits it to those worlds" do
      p = created(world_id: 100)
      assert %{capacity: 1} = run(p, settings(worlds: "100, 200"))
      assert run(p, settings(worlds: "300")) == p
    end

    test "scale_players_level asks the client to scale levels, and otherwise leaves the flag alone" do
      refute run(created()).forces_level_scaling
      assert run(created(), settings(scale_players_level: true)).forces_level_scaling
      assert run(created(forces_level_scaling: true)).forces_level_scaling
    end

    test "the curves are settings" do
      s = settings(health_curve: "1:0.5,5:1.0", damage_curve: "1:2.0")
      assert %{scale: %{health: 0.5, damage: 2.0}} = run(created(), s)
    end
  end

  describe "creature_spawn_stats" do
    defp stats(instance), do: %SpawnStats{creature_id: 1, level: 20, instance: instance}

    defp spawned(instance, s \\ settings()),
      do: Mod.filter(:creature_spawn_stats, stats(instance), %{settings: s})

    test "an instance's scale multiplies the creature's health and damage" do
      assert %{health_mult: 0.25, damage_mult: 0.4} =
               spawned(%{world_id: 100, kind: :dungeon, scale: %{health: 0.25, damage: 0.4}})
    end

    test "the open world and an instance with no scale are left alone" do
      assert spawned(nil) == stats(nil)
      i = %{world_id: 100, kind: :dungeon, scale: nil}
      assert spawned(i) == stats(i)
    end
  end
end
