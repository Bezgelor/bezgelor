defmodule BezgelorProtocol.FramingTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{Framing, PacketWriter}

  describe "frame_packet/2" do
    test "frames payload with header" do
      payload = <<1, 2, 3, 4>>
      opcode = 0x0003

      framed = Framing.frame_packet(opcode, payload)

      # The size field counts the whole 6-byte header (size + opcode) plus the payload:
      # 6 + 4 = 10.
      assert framed == <<10, 0, 0, 0, 3, 0, 1, 2, 3, 4>>
    end
  end

  test "the inner message keeps both opcode bytes and every payload byte" do
    for opcode <- [0, 0x1234, 0xFFFF], payload <- [<<>>, <<0, 255>>, :binary.copy(<<42>>, 257)] do
      expected =
        PacketWriter.new()
        |> PacketWriter.write_bits(opcode, 16)
        |> PacketWriter.write_bytes(payload)
        |> PacketWriter.to_binary()

      assert Framing.inner_packet(opcode, payload) == expected
    end
  end

  test "both encrypted wrappers count the size field and preserve the next frame" do
    next = Framing.frame_packet(0x1234, <<1>>)

    for opcode <- [0x03DC, 0x0076], n <- [0, 16, 240, 256, 65_536] do
      data = :binary.copy(<<0xAB>>, n)
      frame = Framing.frame_encrypted_packet(opcode, data)
      expected = <<n + 4::little-32, data::binary>>
      assert frame == Framing.frame_packet(opcode, expected)

      assert {:ok, [{^opcode, ^expected}, {0x1234, <<1>>}], <<>>} =
               Framing.parse_packets(frame <> next)
    end
  end

  describe "parse_packets/1" do
    test "parses single complete packet" do
      data = <<10, 0, 0, 0, 3, 0, 1, 2, 3, 4>>

      assert {:ok, [{0x0003, <<1, 2, 3, 4>>}], <<>>} = Framing.parse_packets(data)
    end

    test "parses multiple packets" do
      packet1 = <<8, 0, 0, 0, 3, 0, 1, 2>>
      packet2 = <<7, 0, 0, 0, 4, 0, 0xFF>>
      data = packet1 <> packet2

      assert {:ok, packets, <<>>} = Framing.parse_packets(data)
      assert length(packets) == 2
      assert {0x0003, <<1, 2>>} in packets
      assert {0x0004, <<0xFF>>} in packets
    end

    test "returns remaining data for incomplete packet" do
      # Complete packet + incomplete
      complete = <<8, 0, 0, 0, 3, 0, 1, 2>>
      incomplete = <<10, 0, 0, 0, 4, 0>>  # Says 10 bytes (4 payload bytes) but only the 6 header bytes are present

      data = complete <> incomplete

      assert {:ok, [{0x0003, <<1, 2>>}], ^incomplete} = Framing.parse_packets(data)
    end

    test "returns all data when header incomplete" do
      data = <<6, 0, 0>>  # Only 3 bytes, the header needs 6

      assert {:ok, [], ^data} = Framing.parse_packets(data)
    end
  end

  # The size field counts the 6-byte header, so a size below 6 describes no frame at all.
  # Taken as one, its payload length (size - 6) is negative: a size of 0 gave a frame of no
  # bytes that never consumed the buffer, and the parser went round for ever.
  describe "parse_packets/2 with a size field that describes no frame" do
    test "a size of 0 is refused" do
      assert {:error, {:invalid_frame_size, 0}} = bounded_parse(<<0, 0, 0, 0, 0, 0>>)
    end

    test "sizes 1 to 5 are refused" do
      for size <- 1..5 do
        assert {:error, {:invalid_frame_size, ^size}} =
                 bounded_parse(<<size::little-32, 0x03, 0x00, 1, 2, 3, 4, 5, 6>>)
      end
    end

    test "a bad frame after good ones is refused too" do
      good = <<8, 0, 0, 0, 3, 0, 1, 2>>
      assert {:error, {:invalid_frame_size, 0}} = bounded_parse(good <> <<0, 0, 0, 0, 0, 0>>)
    end

    test "a size of exactly 6 is a frame with an empty payload" do
      assert {:ok, [{0x0241, <<>>}], <<>>} = bounded_parse(<<6, 0, 0, 0, 0x41, 0x02>>)
    end
  end

  describe "parse_packets/2 with :max_frame_bytes" do
    test "a frame over the maximum is refused as soon as its header arrives" do
      # Only the header: the parser must not wait for (and buffer) 4 GiB.
      assert {:error, {:invalid_frame_size, 0xFFFFFFFF}} =
               bounded_parse(<<0xFF, 0xFF, 0xFF, 0xFF, 3, 0>>, max_frame_bytes: 1_000)

      assert {:error, {:invalid_frame_size, 1_001}} =
               bounded_parse(<<1_001::little-32, 3, 0>>, max_frame_bytes: 1_000)
    end

    test "a frame of exactly the maximum is accepted" do
      payload = :binary.copy(<<7>>, 994)
      frame = <<1_000::little-32, 3, 0>> <> payload
      assert {:ok, [{3, ^payload}], <<>>} = bounded_parse(frame, max_frame_bytes: 1_000)
    end

    test "several normal frames in one buffer parse in order, with the incomplete rest kept" do
      frames = <<8, 0, 0, 0, 3, 0, 1, 2>> <> <<7, 0, 0, 0, 4, 0, 0xFF>> <> <<6, 0, 0, 0, 5, 0>>
      partial = <<10, 0, 0, 0, 6, 0, 1>>

      assert {:ok, [{3, <<1, 2>>}, {4, <<0xFF>>}, {5, <<>>}], ^partial} =
               bounded_parse(frames <> partial, max_frame_bytes: 1_000)
    end
  end

  # Runs the parser in a process with a small heap ceiling and a deadline, so a parser that
  # never ends fails the test instead of taking the machine's memory.
  defp bounded_parse(data, opts \\ []) do
    parent = self()

    {pid, ref} =
      :erlang.spawn_opt(
        fn ->
          result =
            if opts == [], do: Framing.parse_packets(data), else: Framing.parse_packets(data, opts)

          send(parent, {:parsed, self(), result})
        end,
        [:monitor, {:max_heap_size, %{size: 4_000_000, kill: true, error_logger: false}}]
      )

    receive do
      {:parsed, ^pid, result} ->
        Process.demonitor(ref, [:flush])
        result

      {:DOWN, ^ref, :process, ^pid, reason} ->
        flunk("the parser died (#{inspect(reason)}): it did not stop on this input")
    after
      2_000 ->
        Process.exit(pid, :kill)
        flunk("the parser did not return within 2 s on this input")
    end
  end
end
