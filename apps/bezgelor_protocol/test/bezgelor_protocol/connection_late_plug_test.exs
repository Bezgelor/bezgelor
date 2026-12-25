defmodule BezgelorProtocol.ConnectionLatePlugTest do
  @moduledoc """
  A plug (ServerEntityCreate, entity type 15) that waited in the connection's mailbox while a teleport took the
  player off its map is not sent: it is the left map's, and the destination's plugs come with the map entry. Only
  the creates of plugs are held back, and only while the player is in no zone.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorCrypto.PacketCrypt
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityDestroy}

  defmodule Transport do
    @moduledoc false
    def send(pid, packet) do
      Kernel.send(pid, {:sent, packet})
      :ok
    end
  end

  @player 0x2000_0007
  @plug 0x6E00_07B9

  defp state(session_data) do
    %{
      connection_type: :world,
      state: :authenticated,
      socket: self(),
      transport: Transport,
      encryption: PacketCrypt.new(PacketCrypt.key_from_auth_build()),
      session_data: session_data
    }
  end

  # The session as Teleport.leave_map/2 leaves it, and as the world entry sets it again.
  defp loading, do: state(%{character_id: 7, entity: %{guid: @player}, in_world: true})
  defp in_world, do: state(%{character_id: 7, entity_guid: @player, in_world: true})

  defp sent?(state, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())

    {:noreply, _} =
      Connection.handle_cast(
        {:send_packet, module.opcode(), PacketWriter.to_binary(writer)},
        state
      )

    receive do
      {:sent, _} -> true
    after
      0 -> false
    end
  end

  defp plug do
    %ServerEntityCreate{
      guid: @plug,
      entity_type: ServerEntityCreate.plug_type(),
      socket_id: 1976,
      plug_id: 3245,
      plug_flags: 63,
      faction1: 0,
      faction2: 0
    }
  end

  test "a plug's create goes out to a player in a zone, and not to one between two maps" do
    assert sent?(in_world(), plug())
    refute sent?(loading(), plug())
  end

  test "between two maps a plug is still taken away, and any other unit is still created" do
    assert sent?(loading(), %ServerEntityDestroy{guid: @plug})

    other = %ServerEntityCreate{
      guid: 0x4000_0007,
      entity_type: 0,
      creature_id: 2370,
      faction1: 0,
      faction2: 0
    }

    assert sent?(loading(), other)
  end
end
