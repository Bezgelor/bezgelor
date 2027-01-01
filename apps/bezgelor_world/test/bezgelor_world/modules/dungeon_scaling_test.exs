defmodule BezgelorWorld.Modules.DungeonScalingTest do
  @moduledoc """
  Dungeon scaling (apps/bezgelor_mod_dungeon_scaling) enabled through the registry, with a real instance of
  Evil from the Ether: a solo player's instance has its creatures at the curve's health, a group of five's is as
  core makes it, a disabled module changes nothing, and the instance admits the size it was made for.
  """
  use BezgelorDb.DataCase

  @moduletag :capture_log
  @moduletag timeout: 300_000

  alias Bezgelor.Modules
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.{Manager, Rules}
  alias BezgelorWorld.Zone.InstanceSupervisor

  @world 3404

  setup do
    on_exit(fn ->
      Bezgelor.Hooks.put_table(%{})

      for i <- Instances.list() do
        Instances.force_reset(i.key)
        InstanceSupervisor.stop_instance(elem(i.key, 0), elem(i.key, 1))
      end
    end)

    :ok = Modules.reload()
  end

  defp req(character_id, group_id, group_size) do
    %{
      character_id: character_id,
      group_id: group_id,
      group_size: group_size,
      world_id: @world,
      kind: Rules.kind(@world),
      difficulty: 0,
      prime_level: 0,
      rally: false,
      max_players: Rules.max_players(@world),
      lockout: Rules.lockout_period(@world),
      bypass_limit: true
    }
  end

  # creature id => maximum health of the instance's creatures
  defp healths(instance) do
    zone =
      {:via, Registry, {BezgelorWorld.ZoneRegistry, {instance.world_id, instance.instance_id}}}

    state = :sys.get_state(zone, 120_000)

    state.zone_creatures.creatures
    |> Map.values()
    |> Enum.group_by(& &1.entity.creature_id, & &1.entity.max_health)
    |> Map.new(fn {id, hs} -> {id, Enum.max(hs)} end)
  end

  test "a solo player's instance has the curve's health, and admits one" do
    {:ok, plain} = Manager.call({:resolve, req(8101, 78_101, 5)})
    base = healths(plain)

    :ok = Modules.enable(:dungeon_scaling)
    {:ok, solo} = Manager.call({:resolve, req(8102, 78_102, 1)})
    assert solo.max_players == 1
    assert %{health: 0.25, damage: 0.4} = solo.scale

    scaled = healths(solo)
    assert map_size(scaled) > 0
    assert Map.keys(scaled) == Map.keys(base)

    for {id, health} <- scaled do
      assert health == max(round(base[id] * 0.25), 1), "creature #{id}: #{health} of #{base[id]}"
    end

    assert {:error, :full} = Manager.call({:resolve, req(8103, 78_102, 2)})
  end

  test "a full group's instance is as core makes it" do
    :ok = Modules.enable(:dungeon_scaling)
    {:ok, full} = Manager.call({:resolve, req(8104, 78_104, 5)})
    assert full.max_players == Rules.max_players(@world)
    refute full.scale
  end

  test "with the module off nothing changes" do
    :ok = Modules.enable(:dungeon_scaling)
    :ok = Modules.disable(:dungeon_scaling)
    {:ok, solo} = Manager.call({:resolve, req(8105, 78_105, 1)})
    assert solo.max_players == Rules.max_players(@world)
    refute Map.get(solo, :scale)
  end
end
