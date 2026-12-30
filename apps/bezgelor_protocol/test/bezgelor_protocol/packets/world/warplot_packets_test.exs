defmodule BezgelorProtocol.Packets.World.WarplotPacketsTest do
  @moduledoc """
  The messages of a warplot battle, read back bit by bit in the layouts the client reads (`Packets.World.Warplot`, the
  StructuredPlug entity model of `ServerEntityCreate`, the results of `Packets.World.Guild.Messages`).
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorProtocol.Packets.World.Warplot.{ServerActionBarSetDynamic, ServerWarPlotPlugState}

  defp written(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketReader.new(PacketWriter.to_binary(PacketWriter.flush_bits(writer)))
  end

  # The numbers of `widths` bits each, in order, and the reader after them.
  defp read(reader, widths) do
    Enum.map_reduce(widths, reader, fn width, reader ->
      {:ok, value, reader} = PacketReader.read_bits(reader, width)
      {value, reader}
    end)
  end

  test "ServerWarPlotPlugState (0x0958): every plug's plot, health and tier" do
    assert ServerWarPlotPlugState.opcode() == :server_war_plot_plug_state

    plugs = [
      %{index: 3, health: 56_513, max_health: 1_130_266, tier: 1},
      %{index: 8, health: 0, max_health: 1_632_606, tier: 3}
    ]

    {values, _} =
      read(written(%ServerWarPlotPlugState{plugs: plugs}), [
        32,
        16,
        16,
        8,
        8,
        32,
        32,
        2,
        8,
        32,
        32,
        2
      ])

    assert values == [0, 0, 0, 2, 3, 56_513, 1_130_266, 1, 8, 0, 1_632_606, 3]
  end

  test "ServerActionBarSetDynamic (0x016B): the bar's set, its unit, the types and then the ids" do
    assert ServerActionBarSetDynamic.opcode() == :server_action_bar_set_dynamic

    bar = %ServerActionBarSetDynamic{
      shortcut_set: 7,
      unit_id: 99,
      buttons: [{6, 43_715}, {3, 23}]
    }

    {values, _} = read(written(bar), [4, 32, 4, 32, 32, 32, 32])
    assert values == [7, 99, 2, 6, 3, 43_715, 23]
  end

  test "ServerEntityCreate: the building of a plug (StructuredPlug, 17) has its tier and its row" do
    assert ServerEntityCreate.structured_plug_type() == 17

    unit = %ServerEntityCreate{
      guid: 5,
      entity_type: 17,
      creature_id: 39_459,
      plug_tier: 2,
      plug_info_id: 141,
      create_flags: 3
    }

    {values, _} = read(written(unit), [32, 6, 18, 2, 14, 8])
    assert values == [5, 17, 39_459, 2, 141, 3]
  end
end
