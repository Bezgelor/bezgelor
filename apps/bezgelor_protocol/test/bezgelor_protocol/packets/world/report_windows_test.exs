defmodule BezgelorProtocol.Packets.World.ReportWindowsTest do
  @moduledoc """
  The readers of the client's two report windows. Both are client-to-server messages, so the
  client oracle (which runs the client's *unpack* functions) cannot check them; the byte layouts
  below are written the way the decompiled pack functions write them
  (`Msg_0830_ClientReportBug_pack` 0x14007c990, `Msg_06c5_ClientIncidentReport_pack`
  0x14009fd30): 16/32/32 bits and a wide string; a 14+64 bit identity, 3 + 4 bits, a wide
  string, 64 + 32 bits and a flag bit.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ClientIncidentReport, ClientReportBug}

  defp bits(writer, value, count), do: PacketWriter.write_bits(writer, value, count)

  defp finish(writer), do: PacketWriter.to_binary(writer)

  describe "ClientReportBug" do
    test "reads subcategory, unit, quest and description" do
      payload =
        PacketWriter.new()
        |> bits(19, 16)
        |> bits(0x12345, 32)
        |> bits(3480, 32)
        |> PacketWriter.write_wide_string("Hunting Nex does not count")
        |> finish()

      assert {:ok, packet, _} = ClientReportBug.read(PacketReader.new(payload))
      assert packet.subcategory_id == 19
      assert packet.unit_id == 0x12345
      assert packet.quest_id == 3480
      assert packet.description == "Hunting Nex does not count"
    end

    test "a description over 127 characters uses the 15-bit length (the window allows 500)" do
      text = String.duplicate("ä", 400)

      payload =
        PacketWriter.new()
        |> bits(37, 16)
        |> bits(0, 32)
        |> bits(0, 32)
        |> PacketWriter.write_wide_string(text)
        |> finish()

      assert {:ok, packet, _} = ClientReportBug.read(PacketReader.new(payload))
      assert packet.description == text
      assert packet.quest_id == 0
    end

    test "a cut-short message is an error, not a crash" do
      payload = PacketWriter.new() |> bits(19, 16) |> finish()
      assert {:error, _} = ClientReportBug.read(PacketReader.new(payload))
    end
  end

  describe "ClientIncidentReport (Report Player)" do
    test "reads identity, reason, source, name, ids and the ignore flag" do
      payload =
        PacketWriter.new()
        |> bits(1, 14)
        |> bits(987_654_321, 64)
        |> bits(2, 3)
        |> bits(5, 4)
        |> PacketWriter.write_wide_string("Spammy McSpamface")
        |> bits(77, 64)
        |> bits(9, 32)
        |> bits(1, 1)
        |> finish()

      assert {:ok, packet, _} = ClientIncidentReport.read(PacketReader.new(payload))
      assert packet.realm_id == 1
      assert packet.character_id == 987_654_321
      assert ClientIncidentReport.reason(packet) == :cheat
      assert ClientIncidentReport.source(packet) == :chat
      assert packet.name == "Spammy McSpamface"
      assert packet.context_id == 77
      assert packet.extra_id == 9
      assert packet.permanent_ignore
    end

    test "the text field is the typed name of the Default source, and else what was reported" do
      typed = %ClientIncidentReport{source: 0, name: " Spammy "}
      assert ClientIncidentReport.typed_name(typed) == "Spammy"
      assert ClientIncidentReport.text(typed) == nil

      line = %ClientIncidentReport{source: 5, name: "cheap gold", context_id: 9}
      assert ClientIncidentReport.typed_name(line) == nil
      assert ClientIncidentReport.text(line) == "cheap gold"
      assert ClientIncidentReport.mail_id(line) == nil

      mail = %ClientIncidentReport{source: 1, name: "", context_id: 4711}
      assert ClientIncidentReport.text(mail) == nil
      assert ClientIncidentReport.mail_id(mail) == 4711
    end

    test "the last number is a float: days from now, negative for the past" do
      <<half_a_day::32>> = <<-0.5::float-32>>

      assert ClientIncidentReport.days_from_now(%ClientIncidentReport{extra_id: half_a_day}) ==
               -0.5

      assert ClientIncidentReport.days_from_now(%ClientIncidentReport{extra_id: 0}) == 0.0
      # not a number
      assert ClientIncidentReport.days_from_now(%ClientIncidentReport{extra_id: 0x7FC00000}) ==
               nil
    end

    test "unknown enum values are :unknown, not a crash" do
      payload =
        PacketWriter.new()
        |> bits(0, 14)
        |> bits(0, 64)
        |> bits(7, 3)
        |> bits(15, 4)
        |> PacketWriter.write_wide_string("")
        |> bits(0, 64)
        |> bits(0, 32)
        |> bits(0, 1)
        |> finish()

      assert {:ok, packet, _} = ClientIncidentReport.read(PacketReader.new(payload))
      assert ClientIncidentReport.reason(packet) == :unknown
      assert ClientIncidentReport.source(packet) == :unknown
      refute packet.permanent_ignore
    end
  end
end
