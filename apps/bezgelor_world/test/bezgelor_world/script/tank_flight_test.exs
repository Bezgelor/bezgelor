defmodule BezgelorWorld.Script.TankFlightTest do
  @moduledoc "The flight of a thrown Plasma Tank in Phage Maw's room, pure (GitHub #209)."
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Scripts.GeneticArchives.TankFlight

  @moduletag :no_client_data

  @thrower 1
  @friend 2
  @generator 50
  @from {0.0, 0.0, 0.0}
  @open {{0.0, 0.0, 0.0}, 500.0}

  defp towards(at, room \\ @open),
    do: TankFlight.new(@thrower, @from, Telegraph.angle_to(@from, at), 1_000, room)

  test "it flies 50 m in 5 s the way the thrower looks, then lies there" do
    flight = towards({30.0, 0.0, 40.0})
    assert {:flies, flight} = TankFlight.look(flight, 5_900, [], [])
    assert {:lands, {x, y, z}} = TankFlight.look(flight, 6_000, [], [])
    assert_in_delta x, 30.0, 0.01
    assert_in_delta y, 0.0, 0.01
    assert_in_delta z, 40.0, 0.01
  end

  test "a generator stops it at 11.5 m from its middle, a player at 4.5 m" do
    ahead = {40.0, 0.0, 0.0}
    flight = towards(ahead)
    assert {:flies, _} = TankFlight.look(flight, 1_000 + 2_800, [{@generator, ahead}], [])

    assert TankFlight.look(flight, 1_000 + 2_850, [{@generator, ahead}], []) ==
             {:generator, @generator}

    assert {:flies, _} = TankFlight.look(flight, 1_000 + 3_500, [], [{@friend, ahead}])
    assert TankFlight.look(flight, 1_000 + 3_550, [], [{@friend, ahead}]) == {:player, @friend}
  end

  test "one beside its way does not catch it, and one it passed between two looks does" do
    flight = towards({50.0, 0.0, 0.0})
    assert {:lands, _} = TankFlight.look(flight, 9_000, [], [{@friend, {25.0, 0.0, 5.0}}])
    assert {:player, @friend} = TankFlight.look(flight, 9_000, [], [{@friend, {25.0, 0.0, 4.0}}])
  end

  test "nobody catches it in the first 750 ms, and the thrower never does" do
    flight = towards({50.0, 0.0, 0.0})
    beside = {@friend, {1.0, 0.0, 0.0}}
    assert {:lands, _} = TankFlight.look(flight, 9_000, [], [beside])
    assert {:lands, _} = TankFlight.look(flight, 9_000, [], [{@thrower, {25.0, 0.0, 0.0}}])
  end

  test "it comes down inside the room" do
    flight = towards({50.0, 0.0, 0.0}, {{0.0, 0.0, 0.0}, 20.0})
    assert {:lands, {x, _, _}} = TankFlight.look(flight, 9_000, [], [])
    assert_in_delta x, 20.0, 0.01

    # Thrown out of the room from its edge: it drops at the thrower's feet.
    out = TankFlight.new(@thrower, {20.0, 0.0, 0.0}, flight.yaw, 0, {{0.0, 0.0, 0.0}, 20.0})
    assert {:lands, {x, _, _}} = TankFlight.look(out, 750, [], [])
    assert_in_delta x, 20.0, 0.01
  end
end
