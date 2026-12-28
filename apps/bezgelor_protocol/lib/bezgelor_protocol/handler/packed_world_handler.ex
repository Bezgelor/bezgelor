defmodule BezgelorProtocol.Handler.PackedWorldHandler do
  @moduledoc """
  Handles ClientPackedWorld packets (opcode 0x038C).

  This is similar to ClientEncrypted but the inner packet is NOT encrypted.
  Used on the world server after the session encryption has been established.

  ## Packet Structure

  - Unknown0: 5 bits (hardcoded 11 or 19 in client)
  - Length: uint32 (after byte alignment)
  - Data: length - 4 bytes (inner packet: opcode + payload)
  """

  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.{Opcode, PacketReader, PacketRegistry}

  require Logger

  @impl true
  def handle(payload, state) do
    # A wrapper too many wrappers deep is dropped unread (BezgelorProtocol.RateLimit.wrapper/2).
    BezgelorProtocol.RateLimit.wrapper(state, fn -> open(payload, state) end)
  end

  defp open(payload, state) do
    case parse_and_dispatch(payload, state) do
      # A refused sign-in ends the connection, in a wrapper as without one (RateLimit.dispatch/4).
      {:error, {:sign_in_refused, _reason}} = refused ->
        refused

      {:error, reason} ->
        Logger.warning("PackedWorldHandler: failed to process - #{inspect(reason)}")
        BezgelorProtocol.RateLimit.failed(state, reason)

      # {:ok, _} and every reply shape go back to the Connection unchanged.
      result ->
        result
    end
  end

  defp parse_and_dispatch(payload, state) do
    # Parse inner packet (no decryption needed)
    with {:ok, inner_data} <- inner_data(payload),
         {:ok, inner_opcode, inner_payload} <- parse_inner_packet(inner_data),
         {:ok, handler} <- lookup_handler(inner_opcode, state) do
      # Log with same format as Connection - shows the actual opcode being handled
      Logger.debug("[World] Recv: #{Opcode.name(inner_opcode)} (#{byte_size(inner_payload)} bytes)")

      BezgelorProtocol.RateLimit.dispatch(state, inner_opcode, inner_payload, handler)
    end
  end

  # Unknown0 (5 bits), then from the next whole byte the length (uint32), which counts itself, so
  # the inner packet is the length - 4 bytes after it. The client writes the length: under 4, or
  # beyond the bytes received, it describes no message.
  defp inner_data(payload) do
    reader = PacketReader.new(payload)

    with {:ok, _unknown0, reader} <- PacketReader.read_bits(reader, 5),
         reader = PacketReader.reset_bits(reader),
         {:ok, length, reader} when length >= 4 <- PacketReader.read_uint32(reader),
         {:ok, inner_data, _reader} <- PacketReader.read_bytes(reader, length - 4) do
      {:ok, inner_data}
    else
      {:ok, length, _reader} -> {:error, {:invalid_length, length}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp parse_inner_packet(data) when byte_size(data) < 2 do
    {:error, :packet_too_short}
  end

  defp parse_inner_packet(data) do
    reader = PacketReader.new(data)

    with {:ok, opcode_int, reader} <- PacketReader.read_uint16(reader),
         {:ok, opcode} <- Opcode.from_integer(opcode_int) do
      # Extract remaining bytes from reader
      %{data: data, byte_pos: pos} = reader
      inner_payload = binary_part(data, pos, byte_size(data) - pos)
      {:ok, opcode, inner_payload}
    else
      {:error, :unknown_opcode} ->
        <<opcode_int::little-16, _rest::binary>> = data
        Logger.warning("PackedWorldHandler: unknown inner opcode 0x#{Integer.to_string(opcode_int, 16)}")
        {:error, {:unknown_opcode, opcode_int}}

      error ->
        error
    end
  end

  defp lookup_handler(opcode, state) do
    case PacketRegistry.lookup(opcode) do
      nil ->
        Logger.warning("PackedWorldHandler: no handler for inner opcode #{opcode}")
        BezgelorProtocol.PacketEvents.unhandled(state, opcode)
        {:error, {:no_handler, opcode}}

      handler ->
        {:ok, handler}
    end
  end
end
