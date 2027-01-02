defmodule BezgelorProtocol.Packets.World.ServerEntityVisualUpdate do
  @moduledoc """
  ServerEntityVisualUpdate (0x0905): an entity's complete visual set changed
  (NexusForever `WorldEntity.BuildVisualUpdate`, emitted to the entity and
  everyone who sees it after `AddVisual`/`RemoveVisual`, e.g. on equip).

  NexusForever layout:
  ```
  UnitId u32, Race 5, Sex 2, CreatureId 18, DisplayInfo 17, OutfitInfo 15,
  ItemColorSetId u32, Unknown6 bool, ItemVisuals count u32,
  ItemVisual[] {Slot 7 (ItemSlot), DisplayId 15, ColourSetId 14, DyeData u32}
  ```

  `item_visuals` are `{slot, display_id, colour_set_id, dye_data}` tuples, as in
  `ServerEntityCreate`; the list replaces the entity's visuals, so it includes
  the body (appearance) visuals as well as gear.

  `read/1` reads a message this module (or any other writer of the layout) wrote,
  field by field: a test that checks what a player is sent reads the struct rather
  than the bits.

  `unknown6` (the bit after `item_color_set_id`): the client's handler (`0x1403dbb70`) always
  applies the race and sex to the unit's current look (unit `+0xd8` and `+0x34`), but writes the
  second copy it keeps of them (`+0xe8` and `+0xec`, in `0x14045a840` and `0x14045a8f0`) only
  when this bit is 0, and stores the bit itself at `+0xf0`. The unit's model refresh
  (`0x140467990`) looks something up by race and sex (`0x1400323e0`) and hands it to the model
  only when the bit is 0 and the second copy still equals the current one, so a set bit marks a
  look whose race and sex are not the unit's own. That may be a disguise (the client has the
  spell effects Disguise, MimicDisguise and DisguiseOutfit), but it is a reading: no sender of a
  set bit has been found, and neither `Unit:GetRaceId` nor `Unit:GetGender` reads the second
  copy or the bit.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.PacketWriter

  defstruct unit_id: 0,
            race: 0,
            sex: 0,
            creature_id: 0,
            display_info: 0,
            outfit_info: 0,
            item_color_set_id: 0,
            unknown6: false,
            item_visuals: []

  @type t :: %__MODULE__{}

  @impl true
  def opcode, do: :server_entity_visual_update

  # Not the Readable behaviour: it and Writable both declare `opcode/0`, and a module that names both
  # warns about the conflict. `read/1` is the test helper the moduledoc describes.
  def read(reader) do
    with {:ok, unit_id, reader} <- PacketReader.read_uint32(reader),
         {:ok, race, reader} <- PacketReader.read_bits(reader, 5),
         {:ok, sex, reader} <- PacketReader.read_bits(reader, 2),
         {:ok, creature_id, reader} <- PacketReader.read_bits(reader, 18),
         {:ok, display_info, reader} <- PacketReader.read_bits(reader, 17),
         {:ok, outfit_info, reader} <- PacketReader.read_bits(reader, 15),
         {:ok, item_color_set_id, reader} <- PacketReader.read_uint32(reader),
         {:ok, unknown6, reader} <- PacketReader.read_bits(reader, 1),
         {:ok, count, reader} <- PacketReader.read_uint32(reader),
         {:ok, item_visuals, reader} <- read_visuals(reader, count) do
      {:ok,
       %__MODULE__{
         unit_id: unit_id,
         race: race,
         sex: sex,
         creature_id: creature_id,
         display_info: display_info,
         outfit_info: outfit_info,
         item_color_set_id: item_color_set_id,
         unknown6: unknown6 == 1,
         item_visuals: item_visuals
       }, reader}
    end
  end

  defp read_visuals(reader, count), do: read_visuals(reader, count, [])

  defp read_visuals(reader, 0, acc), do: {:ok, Enum.reverse(acc), reader}

  defp read_visuals(reader, count, acc) do
    with {:ok, slot, reader} <- PacketReader.read_bits(reader, 7),
         {:ok, display_id, reader} <- PacketReader.read_bits(reader, 15),
         {:ok, colour_set_id, reader} <- PacketReader.read_bits(reader, 14),
         {:ok, dye_data, reader} <- PacketReader.read_uint32(reader) do
      read_visuals(reader, count - 1, [{slot, display_id, colour_set_id, dye_data} | acc])
    end
  end

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_uint32(p.unit_id)
      |> PacketWriter.write_bits(p.race, 5)
      |> PacketWriter.write_bits(p.sex, 2)
      |> PacketWriter.write_bits(p.creature_id, 18)
      # One the client does not have would stop its game for an error report
      |> PacketWriter.write_bits(Store.display_info_or_none(p.display_info), 17)
      |> PacketWriter.write_bits(p.outfit_info, 15)
      |> PacketWriter.write_uint32(p.item_color_set_id)
      |> PacketWriter.write_bits(if(p.unknown6, do: 1, else: 0), 1)
      |> PacketWriter.write_uint32(length(p.item_visuals))

    writer =
      Enum.reduce(p.item_visuals, writer, fn {slot, display_id, colour_set_id, dye_data}, w ->
        w
        |> PacketWriter.write_bits(slot, 7)
        |> PacketWriter.write_bits(display_id, 15)
        |> PacketWriter.write_bits(colour_set_id, 14)
        |> PacketWriter.write_uint32(Bitwise.band(dye_data, 0xFFFFFFFF))
      end)

    {:ok, writer}
  end
end
