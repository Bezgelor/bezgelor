defmodule BezgelorProtocol.FallingTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.Falling
  alias BezgelorProtocol.Packets.World.ClientEntityCommand

  defp after_packets(packets) do
    Enum.reduce(packets, %{session_data: %{entity_guid: 1}}, fn commands, state ->
      Falling.note(state, %ClientEntityCommand{commands: commands})
    end).session_data
  end

  # Velocities and flags as a client of build 16042 sent them.
  test "a player in the air goes down at the speed its client says" do
    assert Falling.speed(after_packets([[set_velocity: {-1.5, -26.75, 0.5}, set_state: 0x04]])) ==
             26.75
  end

  test "each is kept until the client changes it" do
    packets = [
      [set_velocity: {0.0, -8.0, 0.0}, set_state: 0x16],
      [set_velocity: {0.0, -20.0, 0.0}],
      [set_rotation: {1.0, 0.0, 0.0}]
    ]

    assert Falling.speed(after_packets(packets)) == 20.0
  end

  test "a ride down a steep slope is no fall: the client is on the ground" do
    assert Falling.speed(after_packets([[set_velocity: {8.5, -17.0, 14.7}, set_state: 0x102]])) ==
             nil
  end

  test "nor is a dive or a slide: only the flag of the air counts" do
    for flags <- [0x280, 0x480, 0x80, 0x100],
        do:
          assert(
            Falling.speed(after_packets([[set_velocity: {0.0, -20.0, 0.0}, set_state: flags]])) ==
              nil
          )
  end

  test "nor is a landing, a jump upwards, a slow or an absurd speed, or no word of the client" do
    landed = [
      [set_velocity: {0.0, -60.0, 0.0}, set_state: 0x04],
      [set_velocity: {0.0, 0.0, 0.0}, set_state: 0x101]
    ]

    assert Falling.speed(after_packets(landed)) == nil

    for y <- [8.0, 0.0, -4.0, -91.0, -60_000.0],
        do:
          assert(
            Falling.speed(after_packets([[set_velocity: {0.0, y, 0.0}, set_state: 0x04]])) == nil
          )

    assert Falling.speed(after_packets([[set_velocity: {0.0, -20.0, 0.0}, set_state: 0]])) ==
             nil

    assert Falling.speed(after_packets([])) == nil
  end
end
