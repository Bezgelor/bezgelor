defmodule BezgelorWorld.Matching.OutpostM13CinematicsTest do
  @moduledoc """
  Outpost M-13's two cinematics in a real zone instance (ScriptCase), with the scripts the registry binds to world 1319: the
  arrival plays once to each player who lands on the surface, and the shuttle's ladder (Creature2 36660) shows the departure
  before its player leaves.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Cinematic.{OutpostM13Arrival, OutpostM13Departure}
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Script
  alias BezgelorWorld.Scripts.OutpostM13

  @world 1319
  @ladder 36_660
  @ship {9687.39, -928.88, 5036.08}
  @ladder_at {-403.96, -487.69, 115.41}

  defp m13,
    do:
      start_zone(
        world_id: @world,
        instance_id: 910_000 + System.unique_integer([:positive]),
        instance: %{kind: :expedition, owner: {:solo, 1}},
        scripts:
          for(
            {type, id} <- [map: @world, public_event: 108],
            {module, args} <- Script.Registry.lookup(type, id),
            do: {type, [id], module, args}
          )
      )

  defp fire(zone, hook, args, module \\ OutpostM13) do
    %{id: id} = Enum.find(script_list(zone), &(&1.module == module))
    Instance.scripts(zone, {:trigger, id, hook, args})
  end

  defp landed(zone, id, at \\ OutpostM13.Event.arrival_position()) do
    :ok = fire(zone, :on_public_event_objective, [108, 262, :succeeded, 1])
    enter(zone, connection(), position: at, id: id, health: 100_000_000)
    player_guid(id)
  end

  defp played(zone, guid, module),
    do: Enum.count(actions(zone), &match?({_, {:cinematic, ^guid, ^module}}, &1))

  # What the player's connection does with `{:use_portal, unit}`.
  defp climb({world, instance} = zone, guid) do
    :ok = fire(zone, :on_public_event_phase, [6], OutpostM13.Event)
    assert eventually(fn -> creatures_of(zone, @ladder, @ladder_at, 5.0) != [] end, 5_000)
    [ladder | _] = creatures_of(zone, @ladder, @ladder_at, 5.0)

    session = %{
      character_name: "Climber",
      character: %{level: 14, faction_id: 167},
      entity: %{position: ladder.entity.position},
      entity_guid: guid,
      world_id: world,
      zone_id: world,
      zone_key: zone,
      instance_id: instance
    }

    Instances.portal_interact(%{session_data: session}, ladder.entity.guid)
  end

  defp left?(timeout), do: match?({:ok, _}, leaving(timeout))

  defp leaving(timeout) do
    receive do
      {:connection_message, {:run, _, _, fun}} when is_function(fun, 1) -> {:ok, fun}
    after
      timeout -> :no
    end
  end

  test "landing on the surface plays the arrival, once for each player" do
    zone = m13()
    guid = landed(zone, 7_911)
    assert_action(zone, {:cinematic, ^guid, OutpostM13Arrival}, 3_000)

    # (comes back to the same place: not again, the surface's auras all the same)
    before = Enum.count(actions(zone), &match?({_, {:apply_aura, ^guid, 34_077}}, &1))
    player = %{type: :player, guid: guid, position: OutpostM13.Event.arrival_position()}
    :ok = fire(zone, :on_add_to_map, [player])
    assert Enum.count(actions(zone), &match?({_, {:apply_aura, ^guid, 34_077}}, &1)) == before + 1
    assert played(zone, guid, OutpostM13Arrival) == 1

    other = landed(zone, 7_912)
    assert_action(zone, {:cinematic, ^other, OutpostM13Arrival}, 3_000)
  end

  # The cinematics take the parked ships away through an actor on the prop (`Cinematic.ShiphandScene`); the world's own unit on
  # it gets the prop back.
  test "the two parked ships are bound to a unit, at the props' places and facings" do
    zone = m13()

    for {prop, at, yaw} <- [
          {1_050_346, {-103.514, -526.743, -165.36}, 1.9387},
          {1_250_626, {-414.235, -487.49, 109.544}, 1.4443}
        ] do
      assert [ship] = creatures_of(zone, 34_156, at, 0.01)
      create = ServerEntityCreate.from_creature(ship)
      assert create.active_prop_id == prop
      assert create.entity_type == 10
      assert_in_delta elem(ship.entity.rotation, 0), yaw, 0.001
      assert_in_delta elem(ship.entity.position, 1), elem(at, 1), 0.001
    end
  end

  test "no arrival in the ship, nor for a player who comes into the map elsewhere" do
    zone = m13()
    enter(zone, connection(), position: @ship, id: 7_913, health: 100_000_000)
    late = landed(zone, 7_914, @ship)
    assert_action(zone, {:apply_aura, ^late, 34_077}, 3_000)
    for id <- [7_913, 7_914], do: assert(played(zone, player_guid(id), OutpostM13Arrival) == 0)
  end

  test "the ladder shows the departure, and its end takes the player out" do
    zone = m13()
    guid = landed(zone, 7_915, @ladder_at)

    assert {[], _} = climb(zone, guid)
    assert played(zone, guid, OutpostM13Departure) == 1
    refute left?(300)

    # (a second click under way changes nothing)
    assert {[], _} = climb(zone, guid)
    assert played(zone, guid, OutpostM13Departure) == 1

    Instance.cinematic_state(zone, guid, 3)
    assert left?(2_000)
    # (once)
    refute left?(300)
  end

  test "a player whose client never reports the end leaves by the timer" do
    zone = m13()
    guid = landed(zone, 7_916, @ladder_at)
    assert {[], _} = climb(zone, guid)
    :ok = fire(zone, :on_timer, [{:departed, guid}, nil])
    assert left?(2_000)
  end

  test "a player who left another way is not taken out later" do
    zone = m13()
    guid = landed(zone, 7_917, @ladder_at)
    assert {[], _} = climb(zone, guid)
    :ok = fire(zone, :on_remove_from_map, [%{type: :player, guid: guid}])
    :ok = fire(zone, :on_timer, [{:departed, guid}, nil])
    refute left?(300)
  end

  test "an exit portal holds nobody where no script asks for it, or where the script fails" do
    defmodule FailingExit do
      use BezgelorWorld.Script, map: 1319
      @impl true
      def on_exit_portal(_player, _creature_id, _ctx), do: raise("no")
    end

    for scripts <- [[], [{:map, :all, FailingExit, nil}]] do
      zone = start_zone(scripts: scripts)
      assert Instance.scripts(zone, {:exit_portal, 1, @ladder}) == :leave
    end
  end
end
