defmodule BezgelorWorld.Crafting.ClassWeaponChestTest do
  @moduledoc """
  The eight class weapon chests (74763 Triton, 74899 Bloodforged, 74906 Freebooter's, 74913 Fringer's, 74920
  Techno-Phage, 74927 Freelancer's, 85030 Overcharged and 89031 Fringer) opened through the path a player
  takes: the chest in the bags, ClientItemUseLootBag (the right-click message) handled by
  `TradeskillHandler.UseLootBag`, and the costume weapon of the opener's class given in its place.

  The client's own tooltips say that each holds one weapon of its set for your class (texts 690893, 691252, 691274,
  691297, 691311, 691328, 733455 and 755591). Each set's six costume weapons are Item2Type 192, one per class
  by classRequired. In the six 74xxx sets the order is Esper, Warrior, Medic, Engineer, Stalker, Spellslinger
  (class ids 3 1 4 2 5 7); in 85024 to 85029 it is Warrior, Esper, Medic, Spellslinger, Stalker, Engineer
  (1 3 4 7 5 2).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.{Inventory, SupplySatchel}
  alias BezgelorWorld.Appearance.Costumes, as: Wardrobe
  alias BezgelorWorld.Crafting.{LootBags, Salvage}
  alias BezgelorWorld.Handler.TradeskillHandler

  # Chest -> %{class => its costume weapon}, written out from the client's Item2 table
  @chests %{
    74_763 => %{
      3 => 74_757,
      1 => 74_758,
      4 => 74_759,
      2 => 74_760,
      5 => 74_761,
      7 => 74_762
    },
    74_899 => %{
      3 => 74_893,
      1 => 74_894,
      4 => 74_895,
      2 => 74_896,
      5 => 74_897,
      7 => 74_898
    },
    74_906 => %{
      3 => 74_900,
      1 => 74_901,
      4 => 74_902,
      2 => 74_903,
      5 => 74_904,
      7 => 74_905
    },
    74_913 => %{
      3 => 74_907,
      1 => 74_908,
      4 => 74_909,
      2 => 74_910,
      5 => 74_911,
      7 => 74_912
    },
    74_920 => %{
      3 => 74_914,
      1 => 74_915,
      4 => 74_916,
      2 => 74_917,
      5 => 74_918,
      7 => 74_919
    },
    74_927 => %{
      3 => 74_921,
      1 => 74_922,
      4 => 74_923,
      2 => 74_924,
      5 => 74_925,
      7 => 74_926
    },
    85_030 => %{
      1 => 85_024,
      3 => 85_025,
      4 => 85_026,
      7 => 85_027,
      5 => 85_028,
      2 => 85_029
    },
    89_031 => %{
      3 => 74_907,
      1 => 74_908,
      4 => 74_909,
      2 => 74_910,
      5 => 74_911,
      7 => 74_912
    }
  }
  # One chest of each class order: the 74xxx sets and 85024 to 85029
  @one_each [74_913, 85_030]
  @all_weapons @chests |> Map.values() |> Enum.flat_map(&Map.values/1) |> Enum.uniq()
  @filler 81_889
  # The handler's chat line for a chest of a class with no weapon in its set
  @refused "Opening this item isn't enabled on this server. It's still in your inventory."

  defp character(class, level \\ 50) do
    {account, character} = account_with_character(class: class, level: level)
    stored = %{id: character.id, name: character.name, level: level}

    state = %{
      session_data: %{character: stored, entity_guid: EntityId.player(character.id)}
    }

    %{
      c: %{id: character.id, name: character.name, level: level},
      cid: character.id,
      account_id: account.id,
      character: character,
      state: state
    }
  end

  defp give(cid, item_id, count \\ 1) do
    {:ok, model} = Inventory.create(Inventory.load(cid), item_id, count)
    {:ok, _} = Inventory.commit(model)
  end

  defp count(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)

  defp item(cid, item_id),
    do: cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == item_id))

  defp item_ids(cid), do: cid |> Inventory.load() |> Inventory.items() |> Enum.map(& &1.item_id)

  # The client's ClientItemUseLootBag: ItemLocation (9 bits), the bag index, the item's guid
  defp right_click(cid, item_id, state) do
    item = item(cid, item_id)

    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(item.location, 9)
      |> PacketWriter.write_uint32(item.index)
      |> PacketWriter.write_uint64(item.id)
      |> PacketWriter.to_binary()

    TradeskillHandler.UseLootBag.handle(payload, state)
  end

  # The item ids the reply's ServerItemAdd packets name: guid, unknown0, item id (18 bits)
  defp added_items(packets) do
    for {:server_item_add, payload} <- packets do
      {:ok, _guid, reader} = PacketReader.read_bits(PacketReader.new(payload), 64)
      {:ok, _unknown, reader} = PacketReader.read_bits(reader, 64)
      {:ok, item_id, _reader} = PacketReader.read_bits(reader, 18)
      item_id
    end
  end

  # The text of the reply's ServerChat lines
  defp chat_texts(packets) do
    for {:server_chat, payload} <- packets do
      {:ok, _channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
      {:ok, _id, r} = PacketReader.read_bits(r, 64)
      {:ok, _flags, r} = PacketReader.read_bits(r, 3)
      {:ok, _realm, r} = PacketReader.read_bits(r, 14)
      {:ok, _from, r} = PacketReader.read_bits(r, 64)
      {:ok, _name, r} = PacketReader.read_wide_string(r)
      {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
      {:ok, _presence, r} = PacketReader.read_bits(r, 3)
      {:ok, text, _r} = PacketReader.read_wide_string(r)
      text
    end
  end

  # Fill every free slot of the bags with the Failed Craft filler (Item2 81889, non-stackable, one per slot)
  defp fill_bags(cid) do
    case Inventory.create(Inventory.load(cid), @filler, 1) do
      {:ok, model} ->
        {:ok, _} = Inventory.commit(model)
        fill_bags(cid)

      {:error, :item_inventory_full} ->
        :ok
    end
  end

  describe "the eight class weapon chests" do
    test "every class opens every chest into exactly its own weapon, one, and the chest is gone" do
      for {chest, weapons} <- @chests, {class, weapon} <- weapons do
        %{cid: cid, state: state} = character(class)
        give(cid, chest)

        assert {:reply_multi_world_encrypted, packets, _} = right_click(cid, chest, state),
               "class #{class}, chest #{chest}: no reply"

        assert added_items(packets) == [weapon],
               "class #{class}, chest #{chest}: the reply names weapon #{weapon}, got #{inspect(added_items(packets))}"

        assert count(cid, chest) == 0, "class #{class}, chest #{chest}: the chest is gone"
        assert count(cid, weapon) == 1, "class #{class}, chest #{chest}: one weapon #{weapon}"
        assert item_ids(cid) == [weapon], "class #{class}, chest #{chest}: nothing else is given"
        assert SupplySatchel.load(cid) == %{}
      end
    end

    test "an opened chest still gives its weapon with full bags of non-stackable items: its own slot is free" do
      for chest <- @one_each, {class, weapon} <- Map.take(@chests[chest], [1, 3]) do
        %{cid: cid, state: state} = character(class)
        give(cid, chest)
        fill_bags(cid)
        assert Inventory.load(cid) |> Inventory.free_slots(1) == 0
        fillers = count(cid, @filler)

        assert {:reply_multi_world_encrypted, packets, _} = right_click(cid, chest, state),
               "class #{class}, chest #{chest}"

        assert added_items(packets) == [weapon], "class #{class}, chest #{chest}"
        assert count(cid, chest) == 0
        assert count(cid, weapon) == 1
        assert count(cid, @filler) == fillers
      end
    end

    test "one of a stack of two 74913 opened with room: one chest left, one weapon" do
      %{cid: cid, state: state} = character(1)
      give(cid, 74_913, 2)

      assert {:reply_multi_world_encrypted, packets, _} = right_click(cid, 74_913, state)

      assert added_items(packets) == [74_908]
      assert count(cid, 74_913) == 1
      assert count(cid, 74_908) == 1
      assert item_ids(cid) |> Enum.sort() == [74_908, 74_913]
    end

    test "a stack of two 74913 with full bags is refused and kept, nothing given" do
      %{cid: cid, state: state} = character(1)
      give(cid, 74_913, 2)
      fill_bags(cid)
      before = item_ids(cid) |> Enum.sort()

      assert {:error, :item_inventory_full} = Salvage.salvage(%{id: cid}, item(cid, 74_913).id)
      assert count(cid, 74_913) == 2
      assert item_ids(cid) |> Enum.sort() == before

      # Through the client's message the handler answers with the inventory-full error and keeps the stack
      assert {:reply_multi_world_encrypted, [{:server_item_error, error}], _} =
               right_click(cid, 74_913, state)

      assert is_binary(error)
      assert count(cid, 74_913) == 2
    end

    test "a character of a class with no weapon in the chest is refused, told the text, and keeps the chest" do
      for chest <- @one_each do
        %{cid: cid, state: state} = character(6)
        give(cid, chest)

        assert {:reply_multi_world_encrypted, packets, _} = right_click(cid, chest, state),
               "chest #{chest}"

        assert [{:server_chat, _}] = packets, "chest #{chest}: refused with a chat notice"
        assert chat_texts(packets) == [@refused], "chest #{chest}: the chat line gives the reason"
        assert count(cid, chest) == 1
        assert Enum.all?(@all_weapons, &(count(cid, &1) == 0))

        assert {:error, :not_openable} = Salvage.salvage(%{id: cid}, item(cid, chest).id)
        assert count(cid, chest) == 1
      end
    end

    test "the weapon given unlocks in the wardrobe rule (Item2Type 192, primary weapon slot)" do
      cases =
        for {class, weapon} <- @chests[89_031], do: {89_031, class, weapon}

      cases =
        cases ++
          for({class, weapon} <- Map.take(@chests[85_030], [1]), do: {85_030, class, weapon})

      for {chest, class, weapon} <- cases do
        %{cid: cid, account_id: account_id, character: character, state: state} = character(class)
        give(cid, chest)
        assert {:reply_multi_world_encrypted, _, _} = right_click(cid, chest, state)
        assert count(cid, weapon) == 1

        assert {:ok, %{type_id: 192}} = Store.get(:items, weapon)
        assert Store.get_item_slot(weapon) == 20

        {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 10_000_000)
        ctx = %{account_id: account_id, character_id: cid, character: character}
        given = item(cid, weapon)
        {packets, _} = Wardrobe.unlock_item(ctx, given.location, given.index)

        assert Enum.any?(packets, &match?(%{result: :unlock_success}, &1)), inspect(packets)
        assert BezgelorDb.Costumes.unlocked?(account_id, weapon)
      end
    end

    test "the chests are pick bags with one class weapon roll" do
      for {chest, weapons} <- @chests do
        assert [{1, {:class_weapon, ids}}] = LootBags.contents(chest).pick

        assert Enum.sort(ids) == weapon_ids(weapons),
               "chest #{chest}: the roll covers its six weapons"
      end
    end
  end

  defp weapon_ids(weapons), do: weapons |> Map.values() |> Enum.sort()
end
