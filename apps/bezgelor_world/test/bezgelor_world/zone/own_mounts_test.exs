defmodule BezgelorWorld.Zone.OwnMountsTest do
  @moduledoc "Which rides are the player's own (`Mounts.own?/1`), by the client's spell tables."
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Mounts

  test "the player's own are ground mounts, hoverboards and rented ones, not the rides of quests" do
    ride = fn spell, creature -> %{spell4_id: spell, creature_id: creature, vehicle_id: 1} end

    # Equivar, Trask, Spike Hover Board, Retroblade, a rented Velocirex
    for spell <- [2823, 29_347, 69_408, 71_061, 77_358],
        do: assert(Mounts.own?(ride.(spell, 8725)), "#{spell}")

    # Cargo Racers of "Lifty" (Q10611, Q10613), the Arctic Shredder of world 3009, a Speeder of Q5535, a script's ride
    for spell <- [88_620, 88_621, 84_405, 30_768, 0],
        do: refute(Mounts.own?(ride.(spell, 8725)), "#{spell}")

    refute Mounts.own?(nil)
  end
end
