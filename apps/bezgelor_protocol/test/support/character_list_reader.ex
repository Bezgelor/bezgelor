defmodule BezgelorProtocol.CharacterListReader do
  @moduledoc """
  Reads the characters out of a `ServerCharacterList` message's bytes, in the order the client's own
  reader takes them (0x14007f720), for tests of what is really sent.
  """

  alias BezgelorProtocol.PacketReader

  @doc "The characters of the message, as maps."
  @spec characters(binary()) :: [map()]
  def characters(payload) do
    {_server_time, reader} = bits(PacketReader.new(payload), 64)
    {count, reader} = bits(reader, 32)
    {characters, _reader} = many(reader, count, &character/1)
    characters
  end

  defp character(reader) do
    {id, reader} = bits(reader, 64)
    {:ok, name, reader} = PacketReader.read_wide_string(reader)
    # sex, race, class, faction, level
    {_, reader} = fields(reader, [2, 5, 5, 32, 32])
    {appearance, reader} = visuals(reader)
    {gear, reader} = visuals(reader)
    # world, zone, realm, position and rotation, path, locked, needs a rename
    {_, reader} = fields(reader, [15, 15, 14, 32, 32, 32, 32, 32, 3, 1, 1])
    {gear_mask, reader} = bits(reader, 32)
    {pieces, reader} = bits(reader, 4)
    {costume_items, reader} = many(reader, pieces, &bits(&1, 32))
    {costume_dyes, reader} = many(reader, pieces, &bits(&1, 32))
    {bone_count, reader} = bits(reader, 32)
    {bones, reader} = many(reader, bone_count, &bits(&1, 32))
    {_last_logged_out, reader} = bits(reader, 32)

    {%{
       id: id,
       name: name,
       appearance: appearance,
       gear: gear,
       gear_mask: gear_mask,
       costume_items: costume_items,
       costume_dyes: costume_dyes,
       bones: length(bones)
     }, reader}
  end

  # {slot, display, dye} of each
  defp visuals(reader) do
    {count, reader} = bits(reader, 32)

    many(reader, count, fn reader ->
      {[slot, display, _colour_set, dye], reader} = fields(reader, [7, 15, 14, 32])
      {{slot, display, dye}, reader}
    end)
  end

  defp fields(reader, sizes), do: Enum.map_reduce(sizes, reader, &bits(&2, &1))

  defp many(reader, 0, _read), do: {[], reader}

  defp many(reader, count, read),
    do: Enum.map_reduce(1..count, reader, fn _, reader -> read.(reader) end)

  defp bits(reader, size) do
    {:ok, value, reader} = PacketReader.read_bits(reader, size)
    {value, reader}
  end
end
