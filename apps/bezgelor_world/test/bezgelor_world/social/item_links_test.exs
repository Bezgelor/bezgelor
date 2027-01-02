defmodule BezgelorWorld.Social.ItemLinksTest do
  @moduledoc """
  An item linked in chat shows the other players the item itself: its chosen stats, its power core,
  its runes and its own level. The client sends the item's guid, which means nothing to another
  client, so the server puts the whole item in its place (`Chat.Formats.item_link/1`). The lines go
  through the message handlers, as the connection calls them.
  """
  use BezgelorDb.DataCase, async: false

  import Bitwise

  import BezgelorWorld.SocialCase, except: [create_character: 1, create_character: 2, start_db: 0]

  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Chat.{Formats, ServerChat}
  alias BezgelorProtocol.Packets.World.NetworkItem
  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.Handler.{ClientChatHandler, SocialHandler}
  alias BezgelorWorld.Social.{Chat, Friends, Presence}

  # A module with two sockets (made with a circuit board, no rune slots) and armour with rune slots.
  @module_item 84_036
  @armour 1_137
  # A shield whose level belongs to each copy (Item2 flag 0x100000).
  @shield 91_745

  @circuit %{
    "props" => [34, 29, 0, 0, 0],
    "mults" => [1.0625, 0.875],
    "apsp" => 1,
    "apsp_max" => 5,
    "core" => 13_940
  }

  @runes %{"slots" => [1, 4, 6], "installed" => [22_000, 0, 22_001]}

  # What the client writes for a link: three characters, and a format over them.
  @text "look [I]"

  # The longest message the client takes when its table names no other limit (0x140335ec0).
  @client_limit 131_070

  setup do
    on_exit(fn ->
      for %{character_id: id} <- Presence.all(), do: Presence.offline(id)

      Presence.sync()
      Friends.sync()
      Chat.sync()
    end)

    a = BezgelorWorld.SocialCase.create_character("Alfa")
    b = BezgelorWorld.SocialCase.create_character("Bravo")
    pids = %{a: login(a, :a), b: login(b, :b)}
    for tag <- [:a, :b], do: packets(tag)
    {:ok, a: a, b: b, pids: pids}
  end

  defp put_item(character, item_id, attrs) do
    {:ok, [item]} =
      DbInventory.add_item(character.id, item_id, 1, Map.put(attrs, :max_stack, 1))

    BezgelorDb.Repo.get!(BezgelorDb.Schema.InventoryItem, item.id)
  end

  defp state(character), do: %{session_data: %{character: character, entity_guid: 1}}
  defp payload(fun), do: PacketWriter.new() |> fun.() |> PacketWriter.to_binary()

  defp text(w, text, formats) do
    w
    |> PacketWriter.write_wide_string(text)
    |> PacketWriter.write_bits(length(formats), 5)
    |> Formats.write_list(formats)
    |> PacketWriter.write_uint16(3)
  end

  defp whisper(a, b, text, formats) do
    line =
      payload(fn w ->
        w
        |> PacketWriter.write_wide_string(b.name)
        |> PacketWriter.write_wide_string("")
        |> text(text, formats)
        |> PacketWriter.write_bits(0, 1)
      end)

    assert {:reply_multi_world_encrypted, [{:server_chat_accept, _}], _} =
             SocialHandler.Whisper.handle(line, state(a))

    expect(:b, :server_chat)
  end

  defp party(a, text, formats) do
    line =
      payload(fn w ->
        w
        |> PacketWriter.write_bits(7, 14)
        |> PacketWriter.write_uint64(0)
        |> text(text, formats)
      end)

    assert {:reply_multi_world_encrypted, [{:server_chat_accept, _}], _} =
             ClientChatHandler.handle(line, state(a))

    expect(:b, :server_chat)
  end

  defp link(item, start \\ 5),
    do: %{type: 9, start: start, stop: start + 3, model: {:item_guid, item.id}}

  defp whispered(a, text, formats) do
    encode(%ServerChat{
      channel_type: 6,
      from_realm_id: 1,
      from_id: a.id,
      from_name: a.name,
      text: text,
      formats: formats
    })
  end

  # The module as the client is to read it: each stat plus one, the slider at a fifth, the byte
  # that says there is data; five multipliers; the level of its power core (the module's own is 22).
  defp module_link(item) do
    Formats.item_full(
      guid: item.id,
      item2_id: @module_item,
      circuit_data: 35 ||| 30 <<< 8 ||| 51 <<< 48 ||| 1 <<< 56,
      effective_item_level: 12,
      world_requirement_item2_id: 13_940,
      charge_amounts: [1.0625, 0.875, 1.0, 1.0, 1.0]
    )
  end

  test "a whisper shows a crafted item's stats", %{a: a, b: b} do
    item = put_item(a, @module_item, %{circuit: @circuit})

    assert whisper(a, b, @text, [link(item)]) ==
             whispered(a, @text, [%{type: 8, start: 5, stop: 8, model: module_link(item)}])
  end

  test "a runed item is linked with its slots and runes, as its owner sees them", %{a: a, b: b} do
    item = put_item(a, @armour, %{runes: @runes})
    own = NetworkItem.from_db(item)
    assert own.glyphs == [22_000, 0, 22_001]
    assert own.effective_item_level == 11

    model =
      Formats.item_full(
        guid: item.id,
        item2_id: @armour,
        circuit_data: own.random_circuit_data,
        rune_data: own.random_glyph_data,
        effective_item_level: 11,
        rune_slot_item2_ids: own.glyphs
      )

    assert whisper(a, b, @text, [link(item)]) ==
             whispered(a, @text, [%{type: 8, start: 5, stop: 8, model: model}])
  end

  # A level 5 weapon with a random slot: one with a number of its own, and one of its row's.
  test "an item is linked with the random stats its owner sees", %{a: a, b: b} do
    BezgelorWorld.RandomStatTable.put()

    for state <- [%{random_seed: 5}, %{}] do
      item = put_item(a, 50_873, state)
      own = NetworkItem.from_db(item)

      assert [{0, place, _stat}] =
               BezgelorData.RandomStats.roll(50_873, BezgelorDb.ItemNumber.of(item))

      assert (own.random_circuit_data &&& 0x00FF_FFFF_FFFF_FFFF) == place

      model =
        Formats.item_full(
          guid: item.id,
          item2_id: 50_873,
          circuit_data: own.random_circuit_data,
          rune_data: own.random_glyph_data,
          effective_item_level: own.effective_item_level,
          rune_slot_item2_ids: own.glyphs
        )

      assert whisper(a, b, @text, [link(item)]) ==
               whispered(a, @text, [%{type: 8, start: 5, stop: 8, model: model}])
    end
  end

  test "a shield with a level of its own is linked with that level", %{a: a, b: b} do
    # No circuit and no rune slots: the level is all there is to tell.
    item = put_item(a, @shield, %{item_level: 80, item_quality: 4, prime_tier: 0})

    model =
      Formats.item_full(
        guid: item.id,
        item2_id: @shield,
        effective_item_level: 80 ||| 4 <<< 16
      )

    assert whisper(a, b, @text, [link(item)]) ==
             whispered(a, @text, [%{type: 8, start: 5, stop: 8, model: model}])
  end

  test "an item with nothing of its own is linked by its id", %{a: a, b: b} do
    item = put_item(a, @module_item, %{})

    assert whisper(a, b, @text, [link(item)]) ==
             whispered(a, @text, [%{type: 4, start: 5, stop: 8, model: {:item_id, @module_item}}])
  end

  test "a line in the party carries its links", %{a: a, b: b, pids: pids} do
    item = put_item(a, @module_item, %{circuit: @circuit})
    group(a, b, pids)
    quest = %{type: 5, start: 0, stop: 4, model: {:quest_id, 77}}

    assert party(a, @text, [quest, link(item)]) ==
             encode(%ServerChat{
               channel_type: 7,
               from_realm_id: BezgelorCore.Realm.id(),
               from_id: a.id,
               from_name: a.name,
               text: @text,
               formats: [quest, %{type: 8, start: 5, stop: 8, model: module_link(item)}],
               unit_id: Presence.get(a.id).guid
             })
  end

  test "a line full of links stays far below the client's limit", %{a: a, b: b} do
    item = put_item(a, @module_item, %{circuit: @circuit})
    # 31 links: the count has five bits.
    text = String.duplicate("[I]", 31)
    links = for n <- 0..30, do: link(item, 3 * n)

    line = whisper(a, b, text, links)

    assert line ==
             whispered(a, text, for(l <- links, do: %{l | type: 8, model: module_link(item)}))

    assert byte_size(line) < div(@client_limit, 20)
  end

  test "a link to an item the sender does not have is left out, the line still goes", %{
    a: a,
    b: b
  } do
    item = put_item(b, @module_item, %{circuit: @circuit})
    assert whisper(a, b, @text, [link(item)]) == whispered(a, @text, [])
  end

  test "only the server writes a whole item into a line", %{a: a, b: b} do
    item = put_item(a, @module_item, %{circuit: @circuit})
    whole = %{type: 8, start: 5, stop: 8, model: module_link(item)}
    assert whisper(a, b, @text, [whole]) == whispered(a, @text, [])
  end

  defp group(a, b, pids) do
    for {character, tag} <- [{a, :a}, {b, :b}] do
      Manager.player_online(character.id, %{
        name: character.name,
        faction: character.faction_id,
        race: character.race,
        class: character.class,
        sex: character.sex,
        level: character.level,
        path: 0,
        guid: Presence.get(character.id).guid,
        connection: pids[tag],
        world_id: 1,
        world_zone_id: 100,
        instance_id: 1,
        position: {0.0, 0.0, 0.0},
        health: 600,
        health_max: 600
      })
    end

    {:ok, _} = Manager.form_group([a.id, b.id], a.id)

    on_exit(fn ->
      group = Manager.group_id(a.id)

      for cid <- [a.id, b.id] do
        if group, do: Manager.leave_group(cid, group)
        Manager.player_offline(cid)
      end

      Manager.sync()
    end)
  end
end
