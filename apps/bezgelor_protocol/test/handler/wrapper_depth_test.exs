defmodule BezgelorProtocol.Handler.WrapperDepthTest do
  @moduledoc """
  A wrapper message (ClientEncrypted, ClientPacked, ClientPackedWorld) may hold another wrapper:
  the client sends ClientPackedWorld inside ClientEncrypted. The wrappers are not counted against
  the message rates, and each ClientEncrypted layer is decrypted in full, so a frame of wrappers
  nested thousands deep costs the connection seconds of work for one frame. A message more than
  the limit of wrappers deep (`BezgelorProtocol.RateLimit`) is dropped unread.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  import ExUnit.CaptureLog

  alias BezgelorCrypto.PacketCrypt
  alias BezgelorProtocol.Handler.EncryptedHandler
  alias BezgelorProtocol.{Opcode, PacketWriter}

  # BezgelorProtocol.RateLimit's limit: a message may be this many wrappers deep.
  @limit 8

  # A server message: no handler is registered for it, so reaching it is reported as unhandled.
  @innermost :server_hello

  setup do
    test = self()
    id = "wrapper-depth-test-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      id,
      [:bezgelor, :packet, :unhandled],
      fn _event, _measurements, meta, _ ->
        if self() == test, do: send(test, {:reached, meta.opcode})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  defp cipher, do: PacketCrypt.new(PacketCrypt.key_from_auth_build())

  defp state, do: %{connection_type: :world, session_data: %{}, encryption: cipher()}

  defp message(opcode, payload), do: <<Opcode.to_integer(opcode)::little-16, payload::binary>>

  # The payload of each wrapper around `inner`, a whole message (opcode and payload).
  defp wrap(:client_encrypted, inner) do
    {:ok, encrypted} = PacketCrypt.encrypt(cipher(), inner)
    <<byte_size(encrypted) + 4::little-32, encrypted::binary>>
  end

  defp wrap(:client_packed, inner), do: <<byte_size(inner) + 4::little-32, inner::binary>>

  defp wrap(:client_packed_world, inner) do
    PacketWriter.new()
    |> PacketWriter.write_bits(11, 5)
    |> PacketWriter.flush_bits()
    |> PacketWriter.write_uint32(byte_size(inner) + 4)
    |> PacketWriter.write_bytes(inner)
    |> PacketWriter.to_binary()
  end

  # The innermost message inside `wrappers`, outermost first. The outermost is ClientEncrypted:
  # its payload goes to the handler as the connection would give it.
  defp nested([:client_encrypted | inner]) do
    inner_message =
      inner
      |> Enum.reverse()
      |> Enum.reduce(message(@innermost, <<0, 0>>), fn wrapper, acc ->
        message(wrapper, wrap(wrapper, acc))
      end)

    wrap(:client_encrypted, inner_message)
  end

  defp handle(wrappers) do
    {result, log} = with_log(fn -> EncryptedHandler.handle(nested(wrappers), state()) end)
    assert {:ok, _state} = result
    log
  end

  test "the client's own nesting, ClientPackedWorld inside ClientEncrypted, reaches the message" do
    handle([:client_encrypted, :client_packed_world])
    assert_received {:reached, @innermost}
  end

  test "a message as deep as the limit allows still arrives" do
    handle(List.duplicate(:client_encrypted, @limit))
    assert_received {:reached, @innermost}
  end

  test "a message one wrapper deeper than the limit is dropped unread and reported" do
    log = handle(List.duplicate(:client_encrypted, @limit + 1))

    refute_received {:reached, _}
    assert log =~ "wrappers"
  end

  test "a frame of ClientEncrypted nested 2,000 deep is not unwrapped to the bottom" do
    handle(List.duplicate(:client_encrypted, 2_000))
    refute_received {:reached, _}
  end

  test "every kind of wrapper counts: ClientPacked and ClientPackedWorld between ClientEncrypted" do
    kinds = [:client_encrypted, :client_packed, :client_encrypted, :client_packed_world]
    times = div(@limit, 4) + 1

    handle(List.flatten(List.duplicate(kinds, times)))
    refute_received {:reached, _}
  end

  test "the depth is counted for each frame: after a dropped one the next message arrives" do
    handle(List.duplicate(:client_encrypted, @limit + 1))
    refute_received {:reached, _}

    handle([:client_encrypted, :client_packed_world])
    assert_received {:reached, @innermost}
  end
end
