defmodule BezgelorWorld.Tradeskills.RightClickContainersTest do
  @moduledoc """
  A right-click on a container in the bags sends ClientItemUseLootBag (0x015E), the same message as the
  inventory's Salvage button. The players' reports name Challenger's Gear Bags and Crates, Renown
  Vouchers and Expedition Merits that stayed in the bags. Each case below is the reported item, for the
  reporter's class and level, through the handler with the bytes the client sends: the item goes and
  its contents arrive.
  """
  use BezgelorDb.DataCase

  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.TradeskillHandler
  alias BezgelorWorld.Inventory

  @warrior 1
  @medic 4
  @stalker 5
  @spellslinger 7

  defp character(class, level) do
    {_account, character} = account_with_character(class: class, level: level)
    stored = %{id: character.id, name: character.name, level: level}

    state = %{
      session_data: %{character: stored, entity_guid: BezgelorCore.EntityId.player(character.id)}
    }

    {character.id, state}
  end

  defp give(cid, item_id) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, 1, :admin)
    {:ok, _} = Inventory.commit(model)
  end

  defp count(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)

  # The client's ClientItemUseLootBag: ItemLocation (9 bits), the bag index, the item's guid
  defp right_click(cid, item_id, state) do
    item = cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == item_id))

    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(item.location, 9)
      |> PacketWriter.write_uint32(item.index)
      |> PacketWriter.write_uint64(item.id)
      |> PacketWriter.to_binary()

    TradeskillHandler.UseLootBag.handle(payload, state)
  end

  defp gear(cid, bag) do
    cid |> Inventory.load() |> Inventory.items() |> Enum.reject(&(&1.item_id == bag))
  end

  # {item, class, level}: 85149 Combat Shield and 85152 Implant and 85156 Helm (the level-six tier),
  # 85163 Implant, 85166 Shoulders and 85238 Crate (the level-14 tier), 85193 Combat Shield (level 35)
  @gear_bags [
    {85_149, @warrior, 6},
    {85_152, @spellslinger, 8},
    {85_156, @spellslinger, 8},
    {85_163, @stalker, 14},
    {85_238, @stalker, 14},
    {85_166, @medic, 12},
    {85_237, @medic, 6},
    {85_193, @warrior, 35}
  ]

  test "a right-click opens a Challenger's Gear Bag or Crate into one piece of gear for the class" do
    for {bag, class, level} <- @gear_bags do
      {cid, state} = character(class, level)
      give(cid, bag)

      assert {:reply_multi_world_encrypted, [_ | _], _} = right_click(cid, bag, state),
             "bag #{bag}"

      assert count(cid, bag) == 0, "bag #{bag} is used up"
      assert [%{item_id: reward}] = gear(cid, bag), "bag #{bag} gives one item"
      {:ok, row} = BezgelorData.Store.get(:items, reward)
      wearable = BezgelorWorld.DayOne.ScenarioKit.slots(class)

      assert List.keyfind(wearable, row.type_id, 0),
             "bag #{bag} gives gear class #{class} can wear"
    end
  end

  # 77718 "Opening this item will provide 150 Renown.", 84803 "Contains 500 Renown.",
  # 71833 Expedition Merit "Can be redeemed for 20 Renown and a bit of money."
  test "a right-click opens a Renown Voucher or an Expedition Merit into the Renown it names" do
    {cid, state} = character(@medic, 16)

    for {box, renown} <- [{77_718, 150}, {84_803, 500}, {71_833, 20}] do
      give(cid, box)
      before = BezgelorDb.Inventory.get_currency(cid, :renown)

      assert {:reply_multi_world_encrypted, [_ | _], _} = right_click(cid, box, state),
             "box #{box}"

      assert count(cid, box) == 0, "box #{box} is used up"
      assert BezgelorDb.Inventory.get_currency(cid, :renown) == before + renown, "box #{box}"
    end
  end

  # The Expedition Merits' "a bit of money" names no sum: they pay their Renown times the opener's
  # level in copper (Crafting.LootBags.voucher/1, a designed guess). A Renown voucher whose tooltip
  # names no money pays none.
  test "an Expedition Merit also pays a bit of money, its Renown times the opener's level in copper" do
    {cid, state} = character(@medic, 16)

    for {box, copper} <- [{71_833, 20 * 16}, {71_834, 80 * 16}, {55_179, 320 * 16}, {84_803, 0}] do
      give(cid, box)
      before = BezgelorDb.Inventory.get_currency(cid, :gold)

      assert {:reply_multi_world_encrypted, [_ | _], _} = right_click(cid, box, state),
             "box #{box}"

      assert count(cid, box) == 0, "box #{box} is used up"
      assert BezgelorDb.Inventory.get_currency(cid, :gold) == before + copper, "box #{box}"
    end
  end
end
