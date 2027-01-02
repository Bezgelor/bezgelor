defmodule BezgelorProtocol.ConnectionCreatureCommandFilterTest do
  @moduledoc """
  ServerEntityCommand for a creature reaches a world connection only when the client was sent that
  creature, and one for another player, a mount or a taxi only while its own player is in a zone. The
  client fails the message for a unit it does not know ("unknown <unit id>", then "Invalid or foreign
  Message Id #1592"; the owner's client, 2026-12-05, a death-wake teleport within world 426 while the
  client was still loading).
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorCore.EntityId
  alias BezgelorCrypto.PacketCrypt
  alias BezgelorProtocol.Connection

  defmodule Transport do
    @moduledoc false
    def send(pid, packet) do
      Kernel.send(pid, {:sent, packet})
      :ok
    end
  end

  @player 0x2000_0007
  @creature 0x4000_1C28
  @other_creature 0x4000_1C2A
  @other_player 0x2000_0008
  @vehicle 0x7000_0003

  defp world_state(session_data) do
    %{
      connection_type: :world,
      state: :authenticated,
      socket: self(),
      transport: Transport,
      encryption: PacketCrypt.new(PacketCrypt.key_from_auth_build()),
      session_data: session_data
    }
  end

  # The session as Teleport.leave_map/2 leaves it: the world keys, the visible set among them, dropped
  # until the destination's view is sent.
  defp after_teleport do
    world_state(%{character_id: 7, entity: %{guid: @player}, hidden_creatures: MapSet.new()})
  end

  defp command(guid), do: <<guid::little-32, 0::32, 0::16>>

  defp cast(state, guid) do
    {:noreply, state} = Connection.handle_cast({:send_packet, :server_entity_command, command(guid)}, state)
    state
  end

  defp sent? do
    receive do
      {:sent, _} -> true
    after
      0 -> false
    end
  end

  test "after a teleport, before the destination's creatures were sent, a creature command is dropped" do
    after_teleport() |> cast(@creature)
    refute sent?()
  end

  test "with nothing sent yet (an empty visible set) a creature command is dropped" do
    world_state(%{entity_guid: @player, visible_creatures: MapSet.new()}) |> cast(@creature)
    refute sent?()
  end

  test "commands for the player's own unit go out while the client loads" do
    after_teleport() |> cast(@player)
    assert sent?()
  end

  test "a move of another player or a mount that the left map sent is dropped between two maps" do
    for guid <- [@other_player, @vehicle] do
      state = after_teleport() |> cast(guid)
      refute sent?(), "unit #{guid} belongs to the map the client has unloaded"

      # (the world entry sets it)
      put_in(state.session_data[:entity_guid], @player) |> cast(guid)
      assert sent?()
    end
  end

  test "a move of the player's own unit under the id it had on the left map is dropped" do
    # A character of its own: its second id lasts as long as the server runs.
    id = 0x0FFF_FF00 + rem(System.unique_integer([:positive]), 200)
    old = EntityId.player(id)
    new = EntityId.next_player(id)
    state = world_state(%{character_id: id, entity: %{guid: old}, hidden_creatures: MapSet.new()})

    cast(state, old)
    refute sent?()
    cast(state, new)
    assert sent?()
  end

  test "commands for a creature that was sent go out; for one that was not, they are dropped" do
    state = world_state(%{entity_guid: @player, visible_creatures: MapSet.new([@creature])})
    cast(state, @creature)
    assert sent?()
    cast(state, @other_creature)
    refute sent?()
  end

  test "a creature that comes into view later gets its commands from then on" do
    state = after_teleport() |> cast(@creature)
    refute sent?()

    # (the world entry sets it)
    state = put_in(state.session_data[:entity_guid], @player)
    {:noreply, state} = Connection.handle_info({:remember_creature, @creature}, state)
    cast(state, @creature)
    assert sent?()
  end

  test "moves sent together are one write of the same packets, without those for a creature it was not sent" do
    state = world_state(%{entity_guid: @player, visible_creatures: MapSet.new([@creature])})

    singly =
      for guid <- [@player, @creature] do
        cast(state, guid)
        assert_received {:sent, packet}
        IO.iodata_to_binary(packet)
      end

    moves = Enum.map([@player, @other_creature, @creature], &command/1)
    {:noreply, ^state} = Connection.handle_cast({:send_moves, moves}, state)
    assert_received {:sent, together}
    assert IO.iodata_to_binary(together) == Enum.join(singly)
    refute sent?()
  end

  test "moves sent together are held to the same rules as one: in no zone only the player's own, standing by none" do
    moves = Enum.map([@other_player, @vehicle, @player], &command/1)
    after_teleport() |> cast(@player)
    assert_received {:sent, own}

    Connection.handle_cast({:send_moves, moves}, after_teleport())
    assert_received {:sent, together}
    assert IO.iodata_to_binary(together) == IO.iodata_to_binary(own)

    standing_by = Map.put(world_state(%{entity_guid: @player}), :standing_by, %{})
    assert Connection.handle_cast({:send_moves, moves}, standing_by) == {:noreply, standing_by}
    refute sent?()
  end

  test "moves with none left to send write nothing, and a closed connection takes none" do
    state = world_state(%{entity_guid: @player, visible_creatures: MapSet.new()})
    Connection.handle_cast({:send_moves, [command(@creature), command(@creature)]}, state)
    Connection.handle_cast({:send_moves, [command(@player), command(@player)]}, %{state | state: :disconnected})
    refute sent?()
  end

  test "a creature the left map sent while the player teleports is not remembered" do
    {:noreply, state} = Connection.handle_info({:remember_creature, @creature}, after_teleport())
    cast(state, @creature)
    refute sent?()
  end
end
