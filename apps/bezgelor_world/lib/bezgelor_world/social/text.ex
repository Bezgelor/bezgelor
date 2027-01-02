defmodule BezgelorWorld.Social.Text do
  @moduledoc """
  What the chat paths do with the text of a line before it goes out.

  The client does its own profanity filtering (the ChatLog addon's
  `chat.filter` console variable, `ChatChannel:SetProfanity`) and marks words
  with format type 7 for itself, so the server doesn't censor. Formats
  (item, quest and map links) are checked to lie inside the text, item links
  by guid become links that show the item, with its chosen stats and runes, to
  anyone (`Chat.Formats.relay/2`), anything the server can't resolve is dropped.
  """

  alias BezgelorProtocol.Packets.World.Chat.Formats
  alias BezgelorWorld.Social.Config

  @doc "Is the line empty or too long?"
  @spec invalid?(String.t()) :: boolean()
  def invalid?(text), do: String.trim(text) == "" or String.length(text) > Config.get(:max_text_length)

  @doc """
  The formats to send other players for the ones the client sent:
  invalid ones (out of range) are dropped, item guids turned into the items.
  """
  @spec relay_formats(non_neg_integer(), list(), String.t()) :: list()
  def relay_formats(_character_id, [], _text), do: []

  def relay_formats(character_id, formats, text) do
    formats
    |> Enum.filter(&Formats.valid?([&1], text))
    |> Formats.relay(item_links(character_id, formats))
  end

  # The bags are read once a line, and only for a line that links an item.
  defp item_links(character_id, formats) do
    if Enum.any?(formats, &match?(%{model: {:item_guid, _}}, &1)) do
      model = BezgelorWorld.Inventory.load(character_id)
      &item_link(model, &1)
    else
      fn _guid -> nil end
    end
  rescue
    _ -> fn _guid -> nil end
  end

  # The link of the item with this guid in the character's inventory, or nil.
  defp item_link(model, guid) do
    case BezgelorWorld.Inventory.get_item_by_guid(model, guid) do
      %{stored: row} -> Formats.item_link(row)
      _ -> nil
    end
  end
end
