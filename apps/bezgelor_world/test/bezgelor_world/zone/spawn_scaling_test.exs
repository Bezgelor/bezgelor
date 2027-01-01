defmodule BezgelorWorld.Zone.SpawnScalingTest do
  @moduledoc """
  Hook `creature_spawn_stats` at its call site, `Zone.Creatures` creating a creature from a spawn definition:
  the health and damage a module scales, and the scale a script's own health and damage tuning keeps.
  """
  use ExUnit.Case, async: false

  alias Bezgelor.Hooks
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Zone.{Creatures, SpawnScaling}

  @world 51
  # Captain Thokov (designed_spawns.json), as in holds_fire_test.exs.
  @creature 13_147
  @damage_properties [141, 142, 143]

  defmodule Halver do
    def filter(:creature_spawn_stats, stats, _ctx) do
      send(Process.whereis(:spawn_scaling_test), {:stats, stats})
      %{stats | health_mult: stats.health_mult * 0.5, damage_mult: stats.damage_mult * 0.4}
    end
  end

  setup do
    Process.register(self(), :spawn_scaling_test)
    on_exit(fn -> Hooks.put_table(%{}) end)

    spawn_def =
      BezgelorWorld.DesignedSpawns.for_world(@world)
      |> Enum.find(&(&1.creature_id == @creature))

    {:ok, spawn_def: spawn_def}
  end

  defp spawned(spawn_def) do
    {1, cs} = Creatures.load_spawns(Creatures.new(@world), spawns: [spawn_def])
    [c] = Map.values(cs.creatures)
    c
  end

  defp filter_on, do: Hooks.put_table(%{creature_spawn_stats: [{Halver, :halver, 10}]})

  defp scaled(spawn_def),
    do:
      Map.put(spawn_def, :instance, %{
        world_id: @world,
        kind: :dungeon,
        scale: %{health: 1.0, damage: 1.0}
      })

  test "with no module on the hook a creature has the health core computed", %{
    spawn_def: spawn_def
  } do
    c = spawned(spawn_def)
    level = c.entity.level
    assert c.entity.max_health == CreatureProperties.max_health(@creature, level)
    assert c.entity.health == c.entity.max_health
    refute Map.get(c, :scaling)
  end

  test "a module's health multiplier changes the creature's maximum and current health", %{
    spawn_def: spawn_def
  } do
    base = spawned(spawn_def).entity.max_health
    filter_on()
    c = spawned(scaled(spawn_def))

    assert c.entity.max_health == round(base * 0.5)
    assert c.entity.health == c.entity.max_health

    assert_received {:stats,
                     %{creature_id: @creature, health_mult: 1.0, instance: %{kind: :dungeon}}}
  end

  test "a module's damage multiplier scales the damage-dealt properties", %{spawn_def: spawn_def} do
    filter_on()
    c = spawned(scaled(spawn_def))
    base = CreatureProperties.properties(@creature, c.entity.level)

    for p <- @damage_properties do
      assert_in_delta c.entity.properties[p], (base[p] || 1.0) * 0.4, 1.0e-6
    end
  end

  test "a creature outside an instance is offered to the filter with no instance", %{
    spawn_def: spawn_def
  } do
    filter_on()
    spawned(spawn_def)
    assert_received {:stats, %{instance: nil}}
  end

  test "the scale is kept on the creature so a script's own tuning composes with it", %{
    spawn_def: spawn_def
  } do
    filter_on()
    c = spawned(scaled(spawn_def))
    assert %{health: 0.5, damage: 0.4} = c.scaling
    assert SpawnScaling.max_health(c, 1_000_000) == 500_000
    assert SpawnScaling.damage_scale(c, 2.0) == 0.8
    assert SpawnScaling.max_health(%{}, 1_000_000) == 1_000_000
    assert SpawnScaling.damage_scale(%{}, 2.0) == 2.0
  end

  test "a raising filter leaves the creature as core made it", %{spawn_def: spawn_def} do
    base = spawned(spawn_def).entity.max_health
    Hooks.put_table(%{creature_spawn_stats: [{__MODULE__.Raiser, :raiser, 10}]})
    assert spawned(scaled(spawn_def)).entity.max_health == base
  end

  defmodule Raiser do
    def filter(:creature_spawn_stats, _stats, _ctx), do: raise("boom")
  end
end
