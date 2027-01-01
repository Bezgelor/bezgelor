defmodule BezgelorWorld.Instances.ScalingTest do
  @moduledoc """
  Hook `instance_created` at its call site, `Instances.Manager` creating an instance: the capacity and the
  scale a module sets are fixed for the instance's life, and an instance scaled for N admits N.
  """
  use BezgelorDb.DataCase

  @moduletag :capture_log

  alias Bezgelor.Hooks
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.{Manager, Rules}
  alias BezgelorWorld.Zone.InstanceSupervisor

  # Evil from the Ether, an expedition with its own instance data (instance_session_test.exs).
  @world 3404

  defmodule ForGroup do
    def filter(:instance_created, p, _ctx) do
      send(:scaling_test, {:created, p})

      %{
        p
        | capacity: p.group_size,
          scale: %{health: 0.25, damage: 0.4},
          forces_level_scaling: true
      }
    end
  end

  setup do
    Process.register(self(), :scaling_test)

    on_exit(fn ->
      Hooks.put_table(%{})

      for i <- Instances.list(),
          do:
            (
              Instances.force_reset(i.key)
              InstanceSupervisor.stop_instance(elem(i.key, 0), elem(i.key, 1))
            )
    end)

    :ok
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

  defp filter_on, do: Hooks.put_table(%{instance_created: [{ForGroup, :for_group, 10}]})

  test "with no module on the hook the instance is as core made it" do
    assert {:ok, instance} = Manager.call({:resolve, req(9001, 77_001, 1)})
    assert instance.max_players == Rules.max_players(@world)
    refute Map.get(instance, :scale)
    refute_received {:created, _}
  end

  test "a module's capacity and scale are stored on the instance, once, when it is created" do
    filter_on()
    assert {:ok, instance} = Manager.call({:resolve, req(9002, 77_002, 1)})
    assert instance.max_players == 1
    assert instance.scale == %{health: 0.25, damage: 0.4}
    assert_received {:created, %{world_id: @world, kind: :expedition, group_size: 1, capacity: 5}}

    # entering it again does not ask the module again
    assert {:ok, again} = Manager.call({:resolve, req(9002, 77_002, 1)})
    assert again.key == instance.key and again.scale == instance.scale and again.max_players == 1
    refute_received {:created, _}
  end

  test "an instance scaled for one admits one: a player who joins the group later cannot enter" do
    filter_on()
    assert {:ok, _} = Manager.call({:resolve, req(9003, 77_003, 1)})
    assert {:error, :full} = Manager.call({:resolve, req(9004, 77_003, 2)})
  end

  test "the instance tells the client to scale levels only when the module says so" do
    filter_on()
    assert {:ok, instance} = Manager.call({:resolve, req(9005, 77_005, 3)})
    assert %{flags: flags} = Rules.settings(instance)
    assert Bitwise.band(flags, 1) == 1

    Hooks.put_table(%{})
    assert {:ok, other} = Manager.call({:resolve, req(9006, 77_006, 3)})
    assert %{flags: 0} = Rules.settings(other)
  end

  test "the scale reaches the zone instance's data" do
    filter_on()
    assert {:ok, instance} = Manager.call({:resolve, req(9007, 77_007, 4)})

    zone =
      {:via, Registry, {BezgelorWorld.ZoneRegistry, {instance.world_id, instance.instance_id}}}

    assert %{instance: %{scale: %{health: 0.25}}} = GenServer.call(zone, :info, 60_000)
  end

  test "a group's size is the members core finds for the character" do
    assert Instances.group_size(123_456_789) == 1
  end
end
