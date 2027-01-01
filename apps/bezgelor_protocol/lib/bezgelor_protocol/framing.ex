defmodule BezgelorProtocol.Framing do
  @moduledoc """
  Packet framing for WildStar protocol.

  ## Overview

  Handles assembling and disassembling packets from/to the wire format.
  Packets are length-prefixed with a 6-byte header.

  ## Wire Format

      ┌──────────────┬──────────────┬─────────────────────┐
      │ Size (4 bytes)│ Opcode (2 bytes)│ Payload (variable) │
      └──────────────┴──────────────┴─────────────────────┘

  Size includes the full header (6 bytes), so:
  - size = 6 + payload_length
  - payload_length = size - 6

  The client reads Size, then reads (Size - 4) bytes to get opcode + payload.
  """

  alias BezgelorProtocol.Packet

  @header_size Packet.header_size()

  @doc """
  Frame a packet payload with header for transmission.

  Returns the complete packet binary ready to send.
  """
  @spec frame_packet(non_neg_integer(), binary()) :: binary()
  def frame_packet(opcode, payload) when is_binary(payload) do
    size = Packet.packet_size(byte_size(payload))
    header = Packet.build_header(size, opcode)
    header <> payload
  end

  @doc "The message to encrypt, including the two-byte opcode."
  @spec inner_packet(non_neg_integer(), binary()) :: binary()
  def inner_packet(opcode, payload) when is_binary(payload) do
    <<opcode::little-16, payload::binary>>
  end

  @doc """
  Frame an encrypted message for the world or realm connection.

  The inner size includes its own four bytes. Build both headers before copying
  the encrypted data so the complete payload only needs to be copied once.
  """
  @spec frame_encrypted_packet(non_neg_integer(), binary()) :: binary()
  def frame_encrypted_packet(opcode, encrypted) when is_binary(encrypted) do
    size = byte_size(encrypted) + 4
    header = Packet.build_header(Packet.packet_size(size), opcode)
    <<header::binary, size::little-32, encrypted::binary>>
  end

  @doc """
  Parse packets from a binary buffer.

  Returns `{:ok, packets, remaining}` where:
  - `packets` is a list of `{opcode, payload}` tuples
  - `remaining` is any leftover data (incomplete packet)

  This function extracts as many complete packets as possible.

  Returns `{:error, {:invalid_frame_size, size}}` for a size field that describes no frame
  (below the 6-byte header it counts) or, with `max_frame_bytes:`, a frame over that limit;
  the limit is checked on the header alone, so an oversized frame is refused before its body
  is buffered. Nothing after such a header can be framed, so the caller drops the connection.

  ## Options

  - `:max_frame_bytes` - the largest whole frame (header included) accepted, or `:infinity`
    (the default; a peer's frames should always be parsed with a limit,
    `BezgelorProtocol.ConnectionLimits`)
  """
  @spec parse_packets(binary(), keyword()) ::
          {:ok, [{non_neg_integer(), binary()}], binary()}
          | {:error, {:invalid_frame_size, non_neg_integer()}}
  def parse_packets(data, opts \\ []) when is_binary(data) do
    parse_packets_acc(data, Keyword.get(opts, :max_frame_bytes, :infinity), [])
  end

  defp parse_packets_acc(data, _max, acc) when byte_size(data) < @header_size do
    {:ok, Enum.reverse(acc), data}
  end

  defp parse_packets_acc(data, max, acc) do
    case Packet.parse_header(binary_part(data, 0, @header_size)) do
      {:ok, size, _opcode} when size < @header_size or (max != :infinity and size > max) ->
        {:error, {:invalid_frame_size, size}}

      {:ok, size, opcode} ->
        payload_size = Packet.payload_size(size)
        total_size = @header_size + payload_size

        if byte_size(data) >= total_size do
          payload = binary_part(data, @header_size, payload_size)
          remaining = binary_part(data, total_size, byte_size(data) - total_size)
          parse_packets_acc(remaining, max, [{opcode, payload} | acc])
        else
          {:ok, Enum.reverse(acc), data}
        end

      {:error, _} ->
        {:ok, Enum.reverse(acc), data}
    end
  end
end
