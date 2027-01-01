defmodule BezgelorProtocol.Handler.ClientNoticeHandlerTest do
  @moduledoc """
  Client messages that only tell the server something happened and wait for no reply
  (the admin "Client messages without a handler" list): each has a handler that does
  nothing, so it leaves that list.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorProtocol.Handler.ClientNoticeHandler
  alias BezgelorProtocol.PacketRegistry

  @notices [
    :client_cinematic_camera_subject_pos_vel,
    :client_cinematic_camera_subject_spline,
    :client_cinematic_camera_subject_unit,
    :client_cinematic_white_out_finished,
    :client_fortune_notify_storefront
  ]

  test "every notice has the no-op handler" do
    for opcode <- @notices do
      assert PacketRegistry.lookup(opcode) == ClientNoticeHandler, "no handler for #{opcode}"
    end
  end

  test "the handler leaves the session untouched, whatever the body" do
    state = %{session_data: %{character_id: 7}}

    for payload <- [<<>>, <<0>>, :binary.copy(<<1>>, 24)] do
      assert ClientNoticeHandler.handle(payload, state) == {:ok, state}
    end
  end

  test "a notice no longer counts as unhandled" do
    rows = for opcode <- @notices, do: %{opcode: Atom.to_string(opcode)}
    assert BezgelorProtocol.PacketEvents.still_unhandled(rows) == []
  end

  test "a bare 0x0001 (the network layer's pong) is ignored too" do
    # The server never pings, so a pong is unsolicited; the client's frame reader sends it bare.
    assert PacketRegistry.lookup(:state2) == ClientNoticeHandler
  end
end
