defmodule BezgelorWorld.Social.PartyChatLinksTest do
  @moduledoc """
  The links of a party line reach the other members: from the client's message through
  `ClientChatHandler` and the group to the member's connection.
  """
  use ExUnit.Case, async: false
  @moduletag no_client_data: :database
  @moduletag :database

  import BezgelorWorld.SocialCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.Inventory
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.Chat.Formats
  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.Handler.ClientChatHandler

  @party_channel 7

  setup do
    start_db()
    a = create_character("Alfa")
    b = create_character("Bravo")

    for {c, tag} <- [{a, :a}, {b, :b}] do
      pid = login(c, tag)
      Manager.player_online(c.id, member(c, pid))
    end

    {:ok, _group} = Manager.form_group([a.id, b.id], a.id)
    on_exit(fn -> for c <- [a, b], do: Manager.player_offline(c.id) end)
    for tag <- [:a, :b], do: packets(tag)
    {:ok, a: a, b: b}
  end

  defp member(c, connection) do
    %{
      name: c.name,
      faction: 166,
      race: 1,
      class: 1,
      sex: 0,
      level: 5,
      path: 0,
      guid: EntityId.player(c.id),
      connection: connection,
      world_id: 426,
      world_zone_id: 647,
      instance_id: 1,
      position: {0.0, 0.0, 0.0},
      health: 600,
      health_max: 600
    }
  end

  # ClientChat, as the client writes it.
  defp say_in_party(c, text, formats) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(@party_channel, 14)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(text)
      |> PacketWriter.write_bits(length(formats), 5)
      |> Formats.write_list(formats)
      |> PacketWriter.write_uint16(17)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    session = %{session_data: %{character: c, character_id: c.id, character_name: c.name}}
    ClientChatHandler.handle(payload, session)
    Manager.sync()
  end

  # The text of a ServerChat and its formats.
  defp line(payload) do
    {:ok, @party_channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
    {:ok, _chat_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _flags, r} = PacketReader.read_bits(r, 3)
    {:ok, _from_realm_id, r} = PacketReader.read_bits(r, 14)
    {:ok, _from_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _from_name, r} = PacketReader.read_wide_string(r)
    {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, r} = PacketReader.read_wide_string(r)
    {:ok, count, r} = PacketReader.read_bits(r, 5)
    {:ok, formats, _r} = Formats.read_list(r, count)
    {text, formats}
  end

  test "a quest link reaches the other member", %{a: a} do
    link = %{type: 5, start: 5, stop: 8, model: {:quest_id, 77}}
    say_in_party(a, "Help [Q]", [link])
    assert line(expect(:b, :server_chat)) == {"Help [Q]", [link]}
  end

  # The client links an item by its guid, which another client does not know: the member is sent the item's id.
  test "an item link reaches the other member as the item", %{a: a} do
    {:ok, [item]} = Inventory.add_item(a.id, 14_924, 1)
    say_in_party(a, "Look [I]", [%{type: 9, start: 5, stop: 8, model: {:item_guid, item.id}}])

    assert line(expect(:b, :server_chat)) ==
             {"Look [I]", [%{type: 4, start: 5, stop: 8, model: {:item_id, 14_924}}]}
  end

  test "also behind an emoji, which takes two places in the client's string", %{a: a} do
    link = %{type: 5, start: 3, stop: 6, model: {:quest_id, 77}}
    say_in_party(a, "\u{1F600} [Q]", [link])
    assert line(expect(:b, :server_chat)) == {"\u{1F600} [Q]", [link]}
  end

  test "a link past the end of the line is dropped", %{a: a} do
    say_in_party(a, "[Q]", [%{type: 5, start: 0, stop: 4, model: {:quest_id, 77}}])
    assert line(expect(:b, :server_chat)) == {"[Q]", []}
  end
end
