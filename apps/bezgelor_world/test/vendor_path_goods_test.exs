defmodule BezgelorWorld.VendorPathGoodsTest do
  @moduledoc """
  The Path Hoard-O-Tron 4000 (Thayd, Illium) sells a good to who has reached the path level that gives it, and names the
  client's requirement on the goods this buyer lacks the level for (`BezgelorWorld.Vendor.PathGoods`).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorData.{Paths, Store}
  alias BezgelorDb.Achievements
  alias BezgelorDb.Paths, as: DbPaths

  alias BezgelorProtocol.Packets.World.{
    ClientEntityInteract,
    ServerGenericError,
    ServerVendorItemsUpdated
  }

  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.NpcHandler
  alias BezgelorWorld.{Inventory, Vendor, VendorStand}
  alias BezgelorWorld.Vendor.PathGoods

  @thayd 65_986
  @illium 66_022
  @unlocks 49_985..49_992
  # Enough of every currency.
  @rich Map.new(1..60, &{&1, 1_000_000_000})

  # {what, merchant, item, path, level, requirement} (Soldier 0, Settler 1, Scientist 2, Explorer 3)
  @one_path [
    {"clothes, Thayd", @thayd, 44_809, 0, 19, 33_831},
    {"clothes, Illium", @illium, 19_297, 3, 19, 33_918},
    {"decor", @thayd, 31_319, 1, 10, 33_848},
    {"a rear flair", @illium, 40_425, 2, 24, 33_893},
    {"a side flair", @thayd, 40_411, 3, 26, 33_923},
    {"an AMP unlock", @illium, 49_985, 0, 15, 33_827},
    {"an ability point unlock", @thayd, 49_990, 1, 30, 33_866}
  ]
  # {item, level on any path, achievement, requirement}
  @kits [
    {20_547, 8, 3_368, 30_320},
    {20_565, 11, 3_369, 30_321},
    {20_587, 15, 3_370, 30_322},
    {20_750, 20, 3_371, 30_323},
    {20_665, 25, 3_372, 30_324},
    {20_704, 29, 3_373, 30_325}
  ]
  @flairs [40_409, 40_424, 40_430, 40_433]

  setup do
    {_account, character} = account_with_character()
    {:ok, id: character.id}
  end

  defp reach(id, path, level, short \\ 0) do
    entry = %{
      path: path,
      total_xp: Paths.xp_for_level(path, level) - short,
      unlocked: true,
      level_rewarded: 0
    }

    :ok = DbPaths.save_entry(id, entry)
  end

  defp open(merchant, id) do
    {:ok, shop} = Vendor.open(merchant, 77, id)
    shop
  end

  defp good(shop, item), do: Enum.find(shop.items, &(&1.item_id == item))

  # The good as this buyer's window gets it: the 17 bits of its requirement in the packet, 0 without one.
  defp sent(merchant, item, id) do
    shop = open(merchant, id)

    {:ok, writer} =
      ServerVendorItemsUpdated.write(%{shop | items: [good(shop, item)]}, PacketWriter.new())

    # guid, no categories, one item: index 32, 4 bits, item id 32, two words, then the requirement
    <<_head::binary-size(12), bits::binary>> = PacketWriter.to_binary(writer)
    number = :binary.decode_unsigned(bits, :little)
    assert number |> Bitwise.bsr(36) |> Bitwise.band(0xFFFFFFFF) == item
    number |> Bitwise.bsr(32 + 4 + 32 * 3) |> Bitwise.band(0x1FFFF)
  end

  defp buy(merchant, item, id) do
    %{index: index} = merchant |> open(id) |> good(item)

    case Vendor.purchase(Inventory.new(id, []), @rich, index, 1) do
      {:ok, model, [_ | _], _} -> if Inventory.has_item_count?(model, item, 1), do: :bought
      {:error, %ServerGenericError{error: error}} -> {:refused, error}
    end
  end

  defp refused, do: {:refused, ServerGenericError.vendor_failed_pre_req()}

  describe "the table" do
    test "every good of both merchants asks for something, except the four Front Flairs" do
      for merchant <- PathGoods.merchants() do
        {:ok, %{items: items}} = Vendor.stock(merchant)
        assert length(items) == 54

        assert for(%{item_id: id} <- items, PathGoods.requirement(id) == nil, do: id)
               |> Enum.sort() == @flairs
      end

      assert PathGoods.merchants() == [@thayd, @illium]
      assert Enum.sort(PathGoods.front_flairs()) == @flairs
    end

    test "a path's level is the one that gives the good, and the client's requirement says so" do
      for item <- offered(), {:path, path, level, row} <- [PathGoods.requirement(item)] do
        # (52: the active path; 91: its level)
        assert {:ok,
                %{prerequisiteTypeId0: 52, value0: ^path, prerequisiteTypeId1: 91, value1: ^level}} =
                 Store.get_prerequisite(row),
               "item #{item}"

        # The unlocks are no reward of a level: the update of September 11, 2014 names theirs.
        if item in @unlocks,
          do: assert(level == if(item < 49_989, do: 15, else: 30)),
          else:
            assert(
              item in Enum.map(Paths.level_rewards(path, level), & &1.item2Id),
              "item #{item}"
            )
      end
    end

    test "a kit's requirement is its achievement" do
      for {item, level, achievement, row} <- @kits do
        assert PathGoods.requirement(item) == {:any_path, level, achievement, row}

        assert {:ok, %{prerequisiteTypeId0: 7, objectId0: ^achievement}} =
                 Store.get_prerequisite(row)
      end
    end

    defp offered do
      for merchant <- PathGoods.merchants(),
          {:ok, %{items: items}} = Vendor.stock(merchant),
          %{item_id: id} <- items,
          uniq: true,
          do: id
    end
  end

  describe "a good of one path" do
    test "is sold to who has the level, without a requirement", %{id: id} do
      for {what, merchant, item, path, level, _row} <- @one_path do
        reach(id, path, level)
        assert sent(merchant, item, id) == 0, what
        assert buy(merchant, item, id) == :bought, what
      end
    end

    test "is refused to who lacks the level by a point, with the client's requirement", %{id: id} do
      for {what, merchant, item, path, level, row} <- @one_path do
        reach(id, path, level, 1)
        assert sent(merchant, item, id) == row, what
        assert buy(merchant, item, id) == refused(), what
      end
    end

    # The character's active path is the Soldier's (0) all along.
    test "asks for its own path, active or not; another path's level does not do", %{id: id} do
      for {what, merchant, item, path, _level, row} <- @one_path do
        for other <- 0..3, do: reach(id, other, if(other == path, do: 1, else: 30))
        assert sent(merchant, item, id) == row, what
        assert buy(merchant, item, id) == refused(), what
      end
    end
  end

  describe "a FABkit" do
    test "is sold to who has the level on any path", %{id: id} do
      for {{item, level, _, _}, path} <- Enum.zip(@kits, Stream.cycle(0..3)) do
        for other <- 0..3, do: reach(id, other, if(other == path, do: level, else: 1))
        assert sent(@illium, item, id) == 0
        assert buy(@illium, item, id) == :bought
      end
    end

    test "is refused below the level on every path, and sold below it with its achievement", %{
      id: id
    } do
      for {item, level, achievement, row} <- @kits do
        for path <- 0..3, do: reach(id, path, level, 1)
        assert sent(@thayd, item, id) == row
        assert buy(@thayd, item, id) == refused()

        done = %{
          achievement_id: achievement,
          data0: 1,
          data1: 0,
          date_completed: ~U[2026-12-01 12:00:00Z]
        }

        :ok = Achievements.save_all(id, [done])
        assert sent(@thayd, item, id) == 0
        assert buy(@thayd, item, id) == :bought
      end
    end
  end

  test "a Front Flair is sold to everybody", %{id: id} do
    for merchant <- [@thayd, @illium], item <- @flairs do
      assert PathGoods.on_sale?(item)
      assert sent(merchant, item, id) == 0
      assert buy(merchant, item, id) == :bought
    end
  end

  test "a new character's window names a requirement on every good but the flairs", %{id: id} do
    for merchant <- [@thayd, @illium] do
      {asked, free} =
        Enum.split_with(open(merchant, id).items, &Map.has_key?(&1, :prerequisite_id))

      assert length(asked) == 50
      assert free |> Enum.map(& &1.item_id) |> Enum.sort() == @flairs
    end
  end

  test "using the merchant opens the window with the buyer's own requirements", %{id: id} do
    session = %{character_id: id, entity_guid: EntityId.player(id)}
    {unit, state} = VendorStand.stand(%{session_data: session}, @thayd)
    use_it = %ClientEntityInteract{unit_id: unit, type: ClientEntityInteract.vendor()}
    clothes = 44_809

    :ok = NpcHandler.handle_interact(self(), use_it, state.session_data)
    assert_receive {:send_packet, %ServerVendorItemsUpdated{} = shop}
    assert good(shop, clothes).prerequisite_id == 33_831

    reach(id, 0, 19)
    :ok = NpcHandler.handle_interact(self(), use_it, state.session_data)
    assert_receive {:send_packet, %ServerVendorItemsUpdated{} = shop}
    refute Map.has_key?(good(shop, clothes), :prerequisite_id)
  end
end
