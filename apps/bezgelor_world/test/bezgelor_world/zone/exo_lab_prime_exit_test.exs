defmodule BezgelorWorld.Zone.ExoLabPrimeExitTest do
  @moduledoc """
  Report 1278 ("Opening Doors: Exo-Lab Prime exit teleporter does not return to Illium"): the
  Drusera micro instance of world 2173 had no way out but `/c leave`. Its walk-in exit pad
  (Creature2 48308, "Instance Exit Teleporter", WorldLocation2 38712 in WorldZone 2598) is an
  Eldan teleporter record with `exit: "instance"`: stepping onto it sends the connection
  `Instances.exit_instance/2`, which takes the player to the location saved when they entered,
  whichever entrance that was (quest 8870's portal in world 22, quest 8869's in world 51).

  The pad is the pod the client's map draws at the entrance, where the recordings show the player
  arrive (docs/design/designed-values.md, "Drusera micro instances"); that it is the way out too is
  taken from the pads that work both ways.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.{Instances, Teleporters}
  alias BezgelorWorld.Zone.TeleporterHooks

  # WorldLocation2 38712, the pad's trigger (eldan_teleporters.json "exo-lab-prime:exit").
  @pad {0.0, -147.97, -304.185}
  # Two metres outside the pad's 4-unit trigger.
  @beside {-6.0, -147.97, -304.185}

  test "the exit pad is a walk-in record of world 2173 that leaves the instance" do
    assert %{id: "exo-lab-prime:exit", world_id: 2173, exit: "instance"} =
             Teleporters.get("exo-lab-prime:exit")

    assert Enum.any?(Teleporters.for_world(2173), &(&1.id == "exo-lab-prime:exit"))
  end

  test "stepping onto the exit pad sends the connection an instance exit" do
    cast = fn state, _spell -> state end
    guid = 1

    state = %{
      zone_id: 2173,
      player_info: %{guid => %{connection: self(), character: %{name: "Exit"}}}
    }

    # A player first seen beside the pad is not fired; then one step onto it.
    state = TeleporterHooks.moved(state, guid, @beside, cast)
    _ = TeleporterHooks.moved(state, guid, @pad, cast)

    assert_receive {:run, _from, _ref, fun}, 1_000
    assert is_function(fun, 1)
  end

  test "the lab of Straining to be Heard is left by the pod the player arrives on" do
    assert %{world_id: 2189, exit: "instance"} = pad = Teleporters.get("exo-lab-x39:exit")

    %{position: arrival} =
      BezgelorData.Instances.start(BezgelorData.Instances.for_world(2189), nil)

    # The arrival stands on it, so it is not armed until the player has stepped off.
    assert Teleporters.step([pad], arrival, nil) |> elem(1) |> MapSet.member?(pad.id)
  end

  test "walking forward from the portal's arrival does not fire the exit pad" do
    # Owner report (T2-Q-OPENINGDOORS): after arriving in the lab, the first steps forward sent the
    # player straight back out. The arrival disarms the pads it stands in, so it must be on the pad.
    doc = BezgelorData.Instances.for_world(2173)
    %{position: {x, y, z} = arrival} = BezgelorData.Instances.start(doc, nil)

    pad = Teleporters.get("exo-lab-prime:exit")
    assert Teleporters.step([pad], arrival, nil) |> elem(1) |> MapSet.member?(pad.id)

    guid = 1
    cast = fn state, _spell -> state end

    state = %{
      zone_id: 2173,
      player_info: %{guid => %{connection: self(), character: %{name: "Walker"}}}
    }

    state = TeleporterHooks.moved(state, guid, arrival, cast)

    # one metre at a time, 20 m toward the lab (+z)
    Enum.reduce(1..20, state, fn n, acc ->
      TeleporterHooks.moved(acc, guid, {x, y, z + n * 1.0}, cast)
    end)

    refute_received {:run, _, _, _}
  end

  test "an instance exit returns to the location saved at entry, from either entrance" do
    # Quest 8870's portal (world 22, Illium): the open-world place the player entered from.
    illium = %{
      world_id: 22,
      zone_id: 2191,
      position: {-2751.9, -867.2, -1184.0},
      rotation: {0.0, 0.0, 0.0}
    }

    # Quest 8869's portal (world 51): another open-world place.
    world51 = %{
      world_id: 51,
      zone_id: 1,
      position: {100.0, 20.0, 30.0},
      rotation: {0.0, 1.0, 0.0}
    }

    assert Instances.exit_location(%{instance_return: illium}) == illium
    assert Instances.exit_location(%{instance_return: world51}) == world51
  end
end
