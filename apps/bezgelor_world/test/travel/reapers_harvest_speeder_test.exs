defmodule BezgelorWorld.Travel.ReapersHarvestSpeederTest do
  @moduledoc """
  "The Reaper's Harvest" (6901, Celestion): "Embark on Lukov's Speeder" (QuestObjective 12650) at
  Grimhold's Last Stand, then "Escape the blast" (12933, 60 s, marker WorldLocation2 26072 in the
  Grimhold Quarantine Zone). Reports: using the speeder completed the first step, but the player never
  sat on it and no ride came; the second step was left to walking or the player's own mount.

  The speeder players use, Creature2 32821 ("Q6901 - Vhandir's Speeder ... (Quest Target)"), is a
  plain unit with an activate spell (Spell4 46148, "Embarking": an Activate and a RavelSignal to the
  server's script) and no UnitVehicle. The vehicle the script seated the rider in is its twin,
  Creature2 33812 ("... (Quest Utility)": the same name, model and display, a Taxi with UnitVehicle
  414, one passenger seat), which has no spawn and no activate spell. Client Spline2 9983, which
  nothing else uses, starts 4.9 m from the speeder and runs 906 m to the quarantine camp beside the
  escape marker (its nodes are timed at 36 s, inside the step's 60 s).
  """
  use BezgelorWorld.ScriptCase, async: false

  import ExUnit.CaptureLog

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 60_000

  @quest 6901
  @speeder 32_821
  @utility 33_812
  @speeder_at {3826.217, -844.2133, -2487.238}

  setup do
    id = 73_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})
    zone = start_zone(world_id: 51, instance_id: 840_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "using Lukov's Speeder embarks and flies the rider out of the blast", %{id: id, zone: zone} do
    {x, y, z} = @speeder_at
    near = {x + 1.5, y, z}

    guid =
      enter(zone, connection(),
        id: id,
        position: near,
        character: [level: 14],
        health: 1_000
      )

    [%{entity: %{guid: speeder}}] = creatures_of(zone, @speeder, @speeder_at, 1.0)
    Instance.player_moved(zone, guid, near, {Telegraph.angle_to(near, @speeder_at), 0.0, 0.0})
    _ = collect_packets(300)

    # The activate spell's 2 s cast, then the ride.
    Instance.activate_unit(zone, guid, speeder, :cast, 7)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 5_000

    assert %{
             splines: [%{spline_id: 9983}],
             origin: %{position: @speeder_at},
             destination: %{world_id: 51, position: {dx, _, dz}},
             vehicle: %{creature_id: @utility, vehicle_id: 414, kind: :quest_vehicle}
           } = flight

    # The quarantine camp: about 30 m from the escape marker (WorldLocation2 26072).
    assert :math.sqrt((dx - 3203.26) ** 2 + (dz + 2889.47) ** 2) < 35.0
    assert objectives(id) == [1, 0]
  end

  # The use counts, so a player left standing has nothing to press again: the log says why.
  test "a ride that can't start is logged with its reason", %{id: id, zone: zone} do
    {x, y, z} = @speeder_at
    near = {x + 1.5, y, z}
    guid = enter(zone, connection(), id: id, position: near, character: [level: 14])

    [%{entity: %{guid: speeder}}] = creatures_of(zone, @speeder, @speeder_at, 1.0)
    Instance.player_moved(zone, guid, near, {Telegraph.angle_to(near, @speeder_at), 0.0, 0.0})
    _ = collect_packets(300)

    log =
      capture_log(fn ->
        Instance.activate_unit(zone, guid, speeder, :cast, 7)
        _ = collect_packets(500)
        {world, instance} = zone

        # On a taxi by the time the cast ends.
        :sys.replace_state(
          Instance.via_tuple(world, instance),
          &put_in(&1.player_info[guid].taxi, %{guid: 8})
        )

        assert_receive {:sent, :server_quest_objective_update, _data, _verdict}, 5_000
        _ = Instance.info(zone)
      end)

    assert log =~ "[Ride] zone 51/"
    assert log =~ "the ride of #{@utility} from creature #{@speeder}"
    assert log =~ "did not start: the player is on a taxi"
    refute log =~ "Scripted"
    refute_received {:connection_message, {:vehicle_route, _flight}}
  end

  test "the end of the ride is the escape" do
    assert BezgelorWorld.Escorts.rides(@utility) == [{@quest, 12_933}]

    assert {:ok, %{boarded_from: @speeder, quest_id: @quest, objective_id: 12_650}} =
             BezgelorData.Store.get_vehicle_route(@utility)
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
end
