defmodule BezgelorProtocol.Packets.World.Warplot do
  @moduledoc """
  The server's messages of a warplot battle, as the client reads them:

  | Opcode | Message | Fields |
  |---|---|---|
  | 0x0958 | ServerWarPlotPlugState | u32, u16, u16, count u8, then for each plug: plot index u8, health u32, maximum health u32, tier 2 bits |
  | 0x016B | ServerActionBarSetDynamic | the ShortcutSet 4 bits, unit u32, count 4 bits, then two lists of `count` u32 |

  The state fills the client's battle window (a plug's health in percent and its tier, 1 to 3). Its first three numbers
  are the decor in the crate, one that is not known and the decor placed (docs/community/protocol/families/housing.md):
  a warplot's decor is not part of a battle here, and they are sent as 0.

  The dynamic bar's lists are taken as the buttons' types (3 a game command, 6 a spell: the client's action bar
  shortcut types) and then their ids. **The order of the two lists is not confirmed in the client.**
  """
  import BezgelorProtocol.Packets.World.Housing.Macros

  alias BezgelorProtocol.PacketWriter

  # plugs: [%{index, health, max_health, tier}]
  packet ServerWarPlotPlugState, :server_war_plot_plug_state, plugs: [] do
    w =
      w
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_bits(0, 16)
      |> PacketWriter.write_bits(0, 16)
      |> PacketWriter.write_bits(length(p.plugs), 8)

    p.plugs
    |> Enum.reduce(w, fn plug, w ->
      w
      |> PacketWriter.write_bits(plug.index, 8)
      |> PacketWriter.write_bits(plug.health, 32)
      |> PacketWriter.write_bits(plug.max_health, 32)
      |> PacketWriter.write_bits(plug.tier, 2)
    end)
    |> PacketWriter.flush_bits()
  end

  # buttons: [{type, id}], at most 15
  packet ServerActionBarSetDynamic, :server_action_bar_set_dynamic,
    shortcut_set: 7,
    unit_id: 0,
    buttons: [] do
    {types, ids} = Enum.unzip(p.buttons)

    w =
      w
      |> PacketWriter.write_bits(p.shortcut_set, 4)
      |> PacketWriter.write_bits(p.unit_id, 32)
      |> PacketWriter.write_bits(length(p.buttons), 4)

    (types ++ ids)
    |> Enum.reduce(w, &PacketWriter.write_bits(&2, &1, 32))
    |> PacketWriter.flush_bits()
  end
end
