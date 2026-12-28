defmodule BezgelorWorld.Matching.InfestationCinematicsTest do
  @moduledoc """
  Infestation's two cinematics in a real zone instance (ScriptCase), with the scripts the registry binds to world 1232: the
  arrival plays once to each player at the entrance, and "Return to Nexus" (Creature2 22806) shows the departure before its
  player leaves, once the mission is done.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Cinematic.{InfestationArrival, InfestationDeparture}
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Script
  alias BezgelorWorld.Scripts.InfestationCinematics

  @world 1232
  @exit 22_806
  @entrance {0.03, -499.92, 11.48}
  @elsewhere {-80.0, -512.0, 139.0}
  @exit_at {5.68, -498.0, -12.35}

  defp infestation,
    do:
      start_zone(
        world_id: @world,
        instance_id: 920_000 + System.unique_integer([:positive]),
        instance: %{kind: :expedition, owner: {:solo, 1}},
        scripts:
          for(
            {type, id} <- [map: @world, public_event: 95],
            {module, args} <- Script.Registry.lookup(type, id),
            do: {type, [id], module, args}
          )
      )

  defp fire(zone, hook, args) do
    %{id: id} = Enum.find(script_list(zone), &(&1.module == InfestationCinematics))
    Instance.scripts(zone, {:trigger, id, hook, args})
  end

  defp board(zone, id, at \\ @entrance) do
    enter(zone, connection(), position: at, id: id, health: 100_000_000)
    player_guid(id)
  end

  defp done(zone), do: :ok = fire(zone, :on_public_event_finish, [95, :success])

  defp played(zone, guid, module),
    do: Enum.count(actions(zone), &match?({_, {:cinematic, ^guid, ^module}}, &1))

  defp exit_unit(zone) do
    assert eventually(fn -> creatures_of(zone, @exit, @exit_at, 5.0) != [] end, 5_000)
    hd(creatures_of(zone, @exit, @exit_at, 5.0))
  end

  # What the player's connection does with `{:use_portal, unit}`.
  defp use_exit({world, instance} = zone, guid) do
    unit = exit_unit(zone)

    session = %{
      character_name: "Shiphand",
      character: %{level: 19, faction_id: 167},
      entity: %{position: unit.entity.position},
      entity_guid: guid,
      world_id: world,
      zone_id: world,
      zone_key: zone,
      instance_id: instance
    }

    Instances.portal_interact(%{session_data: session}, unit.entity.guid)
  end

  defp left?(timeout) do
    receive do
      {:connection_message, {:run, _, _, fun}} when is_function(fun, 1) -> true
    after
      timeout -> false
    end
  end

  test "boarding plays the arrival, once for each player" do
    zone = infestation()
    guid = board(zone, 7_921)
    assert_action(zone, {:cinematic, ^guid, InfestationArrival}, 3_000)

    :ok = fire(zone, :on_add_to_map, [%{type: :player, guid: guid, position: @entrance}])
    assert played(zone, guid, InfestationArrival) == 1

    other = board(zone, 7_922)
    assert_action(zone, {:cinematic, ^other, InfestationArrival}, 3_000)
    assert played(zone, guid, InfestationArrival) == 1
  end

  test "no arrival for a player who comes back elsewhere in the ship" do
    zone = infestation()
    late = board(zone, 7_923, @elsewhere)
    first = board(zone, 7_924)
    assert_action(zone, {:cinematic, ^first, InfestationArrival}, 3_000)
    assert played(zone, late, InfestationArrival) == 0
  end

  test "with the mission done, the exit shows the departure, and its end takes the player out" do
    zone = infestation()
    guid = board(zone, 7_925)
    assert_action(zone, {:cinematic, ^guid, InfestationArrival}, 3_000)
    Instance.cinematic_state(zone, guid, 3)
    done(zone)

    assert {[], _} = use_exit(zone, guid)
    assert played(zone, guid, InfestationDeparture) == 1
    refute left?(300)

    # (a second click under way changes nothing)
    assert {[], _} = use_exit(zone, guid)
    assert played(zone, guid, InfestationDeparture) == 1

    Instance.cinematic_state(zone, guid, 3)
    assert left?(2_000)
    # (once)
    refute left?(300)
  end

  test "the exit lets a player out at once while the mission is open, or when it failed" do
    zone = infestation()
    guid = board(zone, 7_926)
    exit_unit(zone)
    assert Instance.scripts(zone, {:exit_portal, guid, @exit}) == :leave

    :ok = fire(zone, :on_public_event_finish, [95, :failure])
    assert Instance.scripts(zone, {:exit_portal, guid, @exit}) == :leave
    assert played(zone, guid, InfestationDeparture) == 0
  end

  test "a player whose client never reports the end leaves by the timer" do
    zone = infestation()
    guid = board(zone, 7_927)
    done(zone)
    assert {[], _} = use_exit(zone, guid)
    :ok = fire(zone, :on_timer, [{:departed, guid}, nil])
    assert left?(2_000)
  end

  test "a player who left another way is not taken out later" do
    zone = infestation()
    guid = board(zone, 7_928)
    done(zone)
    assert {[], _} = use_exit(zone, guid)
    :ok = fire(zone, :on_remove_from_map, [%{type: :player, guid: guid}])
    :ok = fire(zone, :on_timer, [{:departed, guid}, nil])
    refute left?(300)
  end
end
