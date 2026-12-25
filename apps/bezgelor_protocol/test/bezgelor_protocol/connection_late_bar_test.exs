defmodule BezgelorProtocol.ConnectionLateBarTest do
  @moduledoc """
  An action bar message (ServerShowActionBar) that waited in the connection's mailbox while a teleport took the player
  off its map is not sent when the map entry has shown a bar in the same slot (the house's, `:entry_bars`): it is the
  left map's, and would hide the destination's bar. Everywhere else it is passed on.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorCrypto.PacketCrypt
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.Housing.ServerShowActionBar

  defmodule Transport do
    @moduledoc false
    def send(pid, packet) do
      Kernel.send(pid, {:sent, packet})
      :ok
    end
  end

  @player 0x2000_0007
  @floating 7
  @vehicle 0

  defp state(session_data) do
    %{
      connection_type: :world,
      state: :authenticated,
      socket: self(),
      transport: Transport,
      encryption: PacketCrypt.new(PacketCrypt.key_from_auth_build()),
      session_data: Map.merge(%{character_id: 7, in_world: true}, session_data)
    }
  end

  # The session between two maps, as the map entry leaves it: into a residence, and into the open world.
  defp to_a_house, do: state(%{entry_bars: [@floating]})
  defp to_the_open_world, do: state(%{entry_bars: []})
  # The world entry has set the unit again.
  defp at_home, do: state(%{entry_bars: [@floating], entity_guid: @player})

  defp sent?(state, slot, set) do
    {:ok, writer} =
      ServerShowActionBar.write(
        %ServerShowActionBar{
          shortcut_set: slot,
          shortcut_set_id: set,
          unit_id: if(set == 0, do: 0, else: @player)
        },
        PacketWriter.new()
      )

    {:noreply, _} =
      Connection.handle_cast(
        {:send_packet, ServerShowActionBar.opcode(), PacketWriter.to_binary(writer)},
        state
      )

    receive do
      {:sent, _} -> true
    after
      0 -> false
    end
  end

  test "on the way into a house, the left map's messages for the house bar's slot are dropped" do
    refute sent?(to_a_house(), @floating, 0)
    refute sent?(to_a_house(), @floating, 419)
  end

  test "on the way into a house, a bar in another slot is still hidden" do
    assert sent?(to_a_house(), @vehicle, 0)
  end

  test "on the way to a map whose entry shows no bar, the slot is still hidden" do
    assert sent?(to_the_open_world(), @floating, 0)
    assert sent?(state(%{}), @floating, 0)
  end

  test "at home, the zone's own messages for the slot go out" do
    assert sent?(at_home(), @floating, 419)
    assert sent?(at_home(), @floating, 0)
  end
end
