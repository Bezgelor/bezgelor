defmodule BezgelorProtocol.ClientPackets do
  @moduledoc """
  Builds client-to-server payloads the way the real client packs them, for tests of
  the server side (readers, handlers, connections). Layouts are from the decompiled
  client's pack functions (ghidra `decomp/msgs`).
  """

  alias BezgelorProtocol.PacketWriter

  @doc """
  ClientHelloAuth (0x0592): build, crypt key, email (fixed wide string: uint16 length
  in characters including the NUL, then UTF-16LE), two 16-byte ids, four uint32, the
  hardware block, datacenter id.

  Options: `:build` (16042), `:crypt_key` (0x1588), `:email`, `:uuid_1`, `:game_token`
  (16 raw bytes each), `:inet_address`, `:language`, `:game_mode`, `:unused`,
  `:datacenter_id`.
  """
  @spec client_hello_auth(keyword()) :: binary()
  def client_hello_auth(opts \\ []) do
    email = Keyword.get(opts, :email, "test@example.com")
    utf16_email = :unicode.characters_to_binary(email <> <<0>>, :utf8, {:utf16, :little})

    PacketWriter.new()
    |> PacketWriter.write_uint32(Keyword.get(opts, :build, 16_042))
    |> PacketWriter.write_uint64(Keyword.get(opts, :crypt_key, 0x1588))
    |> PacketWriter.write_uint16(String.length(email) + 1)
    |> PacketWriter.write_bytes(utf16_email)
    |> PacketWriter.write_bytes(Keyword.get(opts, :uuid_1, :binary.copy(<<1>>, 16)))
    |> PacketWriter.write_bytes(Keyword.get(opts, :game_token, :binary.copy(<<2>>, 16)))
    |> PacketWriter.write_uint32(Keyword.get(opts, :inet_address, 0))
    |> PacketWriter.write_uint32(Keyword.get(opts, :language, 0))
    |> PacketWriter.write_uint32(Keyword.get(opts, :game_mode, 0))
    |> PacketWriter.write_uint32(Keyword.get(opts, :unused, 0))
    |> write_hardware_info()
    |> PacketWriter.write_uint32(Keyword.get(opts, :datacenter_id, 0))
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  # 1.0 as an IEEE half float
  @half_one 0x3C00

  @doc """
  One ClientEntityCommand (0x0637) command of a kind the server steps over, or of the velocity and the default
  state (8, 10, 26): the 5-bit kind, then its model with sample values. Kinds 4, 5, 6, 7, 8, 10, 16, 17, 20, 23, 26
  and 28; the list kinds carry two elements. The widths are checked against the client's own 0x0637 reader in
  `test/client_oracle/client_entity_command_packets_test.exs`.
  """
  @spec movement_command(PacketWriter.t(), non_neg_integer()) :: PacketWriter.t()
  def movement_command(w, kind) do
    w = PacketWriter.write_bits(w, kind, 5)

    case kind do
      # SetPositionPath: points, speed (half), type, mode, time offset, blend
      4 ->
        w
        |> PacketWriter.write_bits(2, 10)
        |> floats([1.0, 2.0, 3.0, 4.0, 5.0, 6.0])
        |> PacketWriter.write_bits(@half_one, 16)
        |> PacketWriter.write_bits(0, 2)
        |> PacketWriter.write_bits(1, 4)
        |> PacketWriter.write_uint32(0)
        |> PacketWriter.write_bits(0, 1)

      # SetPositionSpline: spline, speed, position, offset (3 halves), mode, time offset, 3 bits
      5 ->
        w
        |> PacketWriter.write_uint32(7)
        |> floats([1.0, 0.0])
        |> halves(3)
        |> PacketWriter.write_bits(1, 4)
        |> PacketWriter.write_uint32(0)
        |> PacketWriter.write_bits(0b100, 3)

      # SetPositionMultiSpline: splines, speed (half), position, takeoff, landing, offset,
      # mode, time offset, flags, 2 bits
      6 ->
        w
        |> PacketWriter.write_bits(2, 10)
        |> PacketWriter.write_uint32(100)
        |> PacketWriter.write_uint32(101)
        |> PacketWriter.write_bits(@half_one, 16)
        |> floats([0.0, 5.0, 5.0])
        |> halves(3)
        |> PacketWriter.write_bits(1, 4)
        |> PacketWriter.write_uint32(0)
        |> PacketWriter.write_uint32(0)
        |> PacketWriter.write_bits(0, 2)

      # SetPositionProjectile: end, start, flight time, gravity, time offset, blend
      7 ->
        w
        |> floats([1.0, 2.0, 3.0, 4.0, 5.0, 6.0])
        |> PacketWriter.write_uint32(1500)
        |> floats([-9.8])
        |> PacketWriter.write_uint32(0)
        |> PacketWriter.write_bits(0, 1)

      # SetVelocity: three halves, blend
      8 ->
        w
        |> halves(3)
        |> PacketWriter.write_bits(0, 1)

      # SetVelocityDefaults, SetStateDefault: blend
      kind when kind in [10, 26] ->
        PacketWriter.write_bits(w, 0, 1)

      # SetRotationSpline: spline, speed (half), position, mode, time offset, 2 bits
      16 ->
        w
        |> PacketWriter.write_uint32(7)
        |> PacketWriter.write_bits(@half_one, 16)
        |> floats([0.0])
        |> PacketWriter.write_bits(1, 4)
        |> PacketWriter.write_uint32(0)
        |> PacketWriter.write_bits(0, 2)

      # SetRotationMultiSpline: splines, speed (half), position, takeoff, landing, mode,
      # time offset, flags, blend
      17 ->
        w
        |> PacketWriter.write_bits(2, 10)
        |> PacketWriter.write_uint32(100)
        |> PacketWriter.write_uint32(101)
        |> PacketWriter.write_bits(@half_one, 16)
        |> floats([0.0, 5.0, 5.0])
        |> PacketWriter.write_bits(1, 4)
        |> PacketWriter.write_uint32(0)
        |> PacketWriter.write_uint32(0)
        |> PacketWriter.write_bits(0, 1)

      # SetRotationSpin: rotation, duration, turn rate (half), time offset, blend
      20 ->
        w
        |> floats([0.5, 0.0, 0.0])
        |> PacketWriter.write_uint32(2000)
        |> PacketWriter.write_bits(@half_one, 16)
        |> PacketWriter.write_uint32(0)
        |> PacketWriter.write_bits(0, 1)

      # SetScaleKeys: count (8 bits), times, scales (halves), type, time offset, blend
      23 ->
        w
        |> PacketWriter.write_bits(2, 8)
        |> PacketWriter.write_uint32(100)
        |> PacketWriter.write_uint32(200)
        |> halves(2)
        |> PacketWriter.write_bits(0, 2)
        |> PacketWriter.write_uint32(0)
        |> PacketWriter.write_bits(0, 1)

      # SetModeKeys: count (8 bits), times, modes, time offset
      28 ->
        w
        |> PacketWriter.write_bits(2, 8)
        |> PacketWriter.write_uint32(100)
        |> PacketWriter.write_uint32(200)
        |> PacketWriter.write_uint32(1)
        |> PacketWriter.write_uint32(2)
        |> PacketWriter.write_uint32(0)
    end
  end

  defp floats(w, values), do: Enum.reduce(values, w, &PacketWriter.write_float32(&2, &1))

  defp halves(w, n),
    do: Enum.reduce(1..n, w, fn _, w -> PacketWriter.write_bits(w, @half_one, 16) end)

  # CPU (3 wide strings, 5 uint32), memory, GPU (1 wide string, 5 uint32), 4 uint32 of
  # OS information.
  defp write_hardware_info(writer) do
    writer =
      Enum.reduce(["Intel", "Core", "Test CPU"], writer, &PacketWriter.write_wide_string(&2, &1))

    writer = Enum.reduce(1..5, writer, fn n, w -> PacketWriter.write_uint32(w, n) end)
    writer = PacketWriter.write_uint32(writer, 16_384)
    writer = PacketWriter.write_wide_string(writer, "Test GPU")
    writer = Enum.reduce(1..5, writer, fn n, w -> PacketWriter.write_uint32(w, n) end)
    Enum.reduce(1..4, writer, fn n, w -> PacketWriter.write_uint32(w, n) end)
  end
end
