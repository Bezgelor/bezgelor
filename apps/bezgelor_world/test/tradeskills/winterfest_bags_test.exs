defmodule BezgelorWorld.Crafting.WinterfestBagsTest do
  @moduledoc """
  The Winterfest Promotional Pack (85133, silver) and Bonus Bag (85134, gold) and the Proto-Bow Collection
  (85108) opened through the path a player takes: the item in the bags, `Salvage.use_item/2` (ClientItemUseLootBag),
  the answer in `TradeskillHandler.loot_bag_result/3`.

  What was seen (recordings, 6 and 4 openings): one roll per bag, one kind of item, no currency. The pack gave
  2 x Proto-Bow Collection, a Winterfest Festive Emblem or a Winterfest Sno-Blo-Matic; the bag a Superb hat in
  the opener's armour class or Papa Phineas's Jacket. The weights are the counts seen (our choice).
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorWorld.Appearance.Costumes, as: Wardrobe
  alias BezgelorWorld.{Housing, Inventory, SupplySatchel}
  alias BezgelorWorld.Crafting.{LootBags, Salvage}
  alias BezgelorWorld.Handler.TradeskillHandler
  alias BezgelorProtocol.Packets.World.{ServerItemAdd, ServerItemDelete}
  alias BezgelorWorld.Account.{Currencies, Unlocks}
  alias BezgelorWorld.Spell.EffectCoverage

  @pack 85_133
  @bag 85_134
  @collection 85_108
  @bows [85_102, 85_103, 85_104, 85_105, 85_106, 85_107]
  @emblem 50_448
  @sno_blo 50_436
  @cider 85_114
  @jacket 84_811
  # Class ids: warrior, engineer (heavy); medic, stalker (medium); esper, spellslinger (light)
  @heavy [1, 2]
  @medium [4, 5]
  @light [3, 7]
  # Item2Type of the hats: Merrymaker's (light) 3, Reveler's (medium) 10, Carouser's (heavy) 17
  @hat_type %{light: 3, medium: 10, heavy: 17}

  # A random source that returns the given floats in turn
  defp seq(values) do
    {:ok, agent} = Agent.start_link(fn -> values end)

    fn ->
      Agent.get_and_update(agent, fn
        [v | rest] -> {v, rest}
        [] -> {0.0, []}
      end)
    end
  end

  defp character(class, level) do
    {account, character} = account_with_character(class: class, level: level)
    c = %{id: character.id, name: character.name, level: level}
    %{c: c, cid: character.id, account_id: account.id, character: character}
  end

  defp give(cid, item_id, count) do
    {:ok, model} = Inventory.create(Inventory.load(cid), item_id, count)
    {:ok, _} = Inventory.commit(model)
  end

  defp count(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)

  defp item(cid, item_id),
    do: cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == item_id))

  # Everything but items that an opening could pay: the character's money and currencies, the account's
  # currencies (service tokens, OmniBits) and the account's dyes
  defp wealth(cid, account_id) do
    %{
      money: BezgelorDb.Inventory.money(cid),
      account: Currencies.balances(account_id),
      dyes: Unlocks.list(account_id)
    }
  end

  defp assert_no_currency(bag_id) do
    contents = LootBags.contents(bag_id)
    assert %{credits: 0, tokens: 0, currencies: [], dye: nil} = contents
    assert Map.get(contents, :omnibits, 0) == 0
  end

  # The one roll that was paid is in the bags, in full, and nothing else of the pack's items is
  defp assert_exactly_one_roll(cid, id, n) do
    assert count(cid, @pack) == 0
    assert count(cid, id) == n
    others = [@collection, @cider, @emblem, @sno_blo] -- [id]
    assert Enum.map(others, &count(cid, &1)) == [0, 0, 0]
  end

  defp item_guid_given(packets, item_id) do
    %ServerItemAdd{guid: guid} =
      Enum.find(packets, &match?(%ServerItemAdd{item_id: ^item_id}, &1))

    guid
  end

  # The item is found by its new guid (a refusal because the crate is still full is fine: it was found)
  defp refused_or_ok({:error, :crate_full, _packets}), do: {:ok, :found}
  defp refused_or_ok(other), do: other

  defp item_ids(cid), do: cid |> Inventory.load() |> Inventory.items() |> Enum.map(& &1.item_id)

  # Fill every free slot of the bags with the Failed Craft filler (Item2 81889)
  defp fill_bags(cid) do
    case Inventory.create(Inventory.load(cid), 81_889, 1) do
      {:ok, model} ->
        {:ok, _} = Inventory.commit(model)
        fill_bags(cid)

      {:error, :item_inventory_full} ->
        :ok
    end
  end

  describe "the Winterfest Promotional Pack (85133)" do
    test "gives 2 Proto-Bow Collections, 5 Ciders, an Emblem or a Sno-Blo-Matic: one kind of item, no currency" do
      for {rolls, expected} <- [
            {[0.0], {@collection, 2}},
            {[0.65], {@cider, 5}},
            {[0.8], {@emblem, 1}},
            {[0.95], {@sno_blo, 1}}
          ] do
        %{c: c, cid: cid, account_id: account_id} = character(1, 10)
        give(cid, @pack, 1)
        assert_no_currency(@pack)
        wealth = wealth(cid, account_id)

        assert {:ok, _packets, [^expected]} =
                 Salvage.salvage(c, item(cid, @pack).id, rand: seq(rolls))

        assert count(cid, @pack) == 0
        {id, n} = expected
        assert count(cid, id) == n
        assert wealth(cid, account_id) == wealth
        assert SupplySatchel.load(cid) == %{}
      end
    end

    test "the weights are the counts seen: 4 bows, 1 cider, 1 emblem, 1 Sno-Blo-Matic" do
      assert [
               {4, [{@collection, 2}]},
               {1, [{@cider, 5}]},
               {1, [{@emblem, 1}]},
               {1, [{@sno_blo, 1}]}
             ] = LootBags.contents(@pack).pick
    end

    test "an opened pack really rolls: 700 openings give all four, the bow most often" do
      counts =
        Enum.frequencies(
          for n <- 0..699 do
            [{id, _}] =
              LootBags.roll_pick(
                LootBags.contents(@pack).pick,
                %{class: 1, level: 10},
                seq([(n + 0.5) / 700, 0.0])
              )

            id
          end
        )

      assert counts[@collection] == 400
      assert counts[@cider] == 100
      assert counts[@emblem] == 100
      assert counts[@sno_blo] == 100
    end

    test "both decor items are decor the crate takes" do
      for id <- [@emblem, @sno_blo], do: assert(is_integer(BezgelorData.Housing.item_decor(id)))
    end

    test "decor from the pack is sent to the crate by the handler's answer; the bag item is used up" do
      %{c: c, cid: cid} = character(1, 14)
      give(cid, @pack, 1)

      # From the housing level on the crate makes the residence when there is none (as for any decor item)
      assert Housing.residence_of(cid) == nil

      {:ok, packets, yield} = Salvage.salvage(c, item(cid, @pack).id, rand: seq([0.8]))
      assert [{@emblem, 1}] = yield

      assert {:ok, answer} =
               TradeskillHandler.loot_bag_result(
                 {:ok, packets, yield},
                 %{session: %{}, character: c},
                 %{}
               )

      assert length(answer) >= length(packets)
      assert count(cid, @emblem) == 0
      residence = Housing.residence_of(cid)
      assert %{crated: 1} = BezgelorDb.Housing.decor_counts(residence.id)
    end

    test "below the housing level the decor stays in the bags and makes no residence (#1687)" do
      %{c: c, cid: cid} = character(1, 13)
      give(cid, @pack, 1)
      {:ok, packets, yield} = Salvage.salvage(c, item(cid, @pack).id, rand: seq([0.8]))
      assert [{@emblem, 1}] = yield

      assert {:ok, ^packets} =
               TradeskillHandler.loot_bag_result(
                 {:ok, packets, yield},
                 %{session: %{}, character: c},
                 %{}
               )

      assert count(cid, @emblem) == 1
      assert Housing.residence_of(cid) == nil
    end

    test "both decor items arrive in the crate as the decor their item row names (Emblem 1880, Sno-Blo-Matic 1873)" do
      for {roll, item_id, decor_id} <- [{0.8, @emblem, 1880}, {0.95, @sno_blo, 1873}] do
        %{c: c, cid: cid} = character(1, 14)
        give(cid, @pack, 1)
        {:ok, packets, yield} = Salvage.salvage(c, item(cid, @pack).id, rand: seq([roll]))
        assert [{^item_id, 1}] = yield
        assert BezgelorData.Housing.item_decor(item_id) == decor_id
        assert BezgelorData.Housing.decor(decor_id) != nil

        assert {:ok, _} =
                 TradeskillHandler.loot_bag_result(
                   {:ok, packets, yield},
                   %{session: %{}, character: c},
                   %{}
                 )

        residence = Housing.residence_of(cid)

        assert [^decor_id] =
                 for(
                   d <- BezgelorDb.Housing.load(residence.id).decor,
                   d.decor_type == 0,
                   do: d.decor_info_id
                 )
      end
    end

    test "a crate that refuses (full) leaves the decor in the bags, nothing lost" do
      %{c: c, cid: cid} = character(1, 14)
      give(cid, @pack, 1)
      limit = Application.get_env(:bezgelor_world, :housing_owned_decor_limit)
      Application.put_env(:bezgelor_world, :housing_owned_decor_limit, 0)

      on_exit(fn ->
        if limit,
          do: Application.put_env(:bezgelor_world, :housing_owned_decor_limit, limit),
          else: Application.delete_env(:bezgelor_world, :housing_owned_decor_limit)
      end)

      {:ok, packets, yield} = Salvage.salvage(c, item(cid, @pack).id, rand: seq([0.95]))
      assert [{@sno_blo, 1}] = yield

      assert {:ok, answer} =
               TradeskillHandler.loot_bag_result(
                 {:ok, packets, yield},
                 %{session: %{}, character: c},
                 %{}
               )

      # The client is told what happened to the item: deleted from its slot, given back (maybe under a new
      # guid), and the item it is then told of is the one in the bags, so it can still be used
      old_guid = item_guid_given(packets, @sno_blo)
      extra = answer -- packets
      assert Enum.any?(extra, &match?(%ServerItemDelete{guid: ^old_guid}, &1)), inspect(extra)

      assert %ServerItemAdd{guid: new_guid} =
               Enum.find(extra, &match?(%ServerItemAdd{item_id: @sno_blo}, &1))

      assert count(cid, @sno_blo) == 1
      assert item(cid, @sno_blo).id == new_guid

      assert {:ok, _} =
               Housing.add_item_to_crate_packets(%{character: c}, new_guid) |> refused_or_ok()

      assert %{crated: 0} = BezgelorDb.Housing.decor_counts(Housing.residence_of(cid).id)
    end

    test "another bag's decor is not sent to the crate: the opening is unchanged" do
      %{c: c, cid: cid} = character(1, 10)
      # Item2 15083 is a decor item (Barrel) that a bag could give
      assert BezgelorData.Housing.item_decor(15_083)
      refute LootBags.pack_decor?(15_083)
      give(cid, 15_083, 1)

      assert {:ok, [:packet]} =
               TradeskillHandler.loot_bag_result(
                 {:ok, [:packet], [{15_083, 1}]},
                 %{session: %{}, character: c},
                 %{}
               )

      assert count(cid, 15_083) == 1
      assert Housing.residence_of(cid) == nil
    end
  end

  describe "the Winterfest Bonus Bag (85134)" do
    test "a hat of the opener's own armour class, at level 50 a Superb hat, assault or support" do
      for {armour, classes} <- [heavy: @heavy, medium: @medium, light: @light],
          class <- classes,
          roll <- [0.0, 0.9] do
        %{c: c, cid: cid, account_id: account_id} = character(class, 50)
        give(cid, @bag, 1)
        assert_no_currency(@bag)
        wealth = wealth(cid, account_id)

        assert {:ok, _, [{hat, 1}]} =
                 Salvage.salvage(c, item(cid, @bag).id, rand: seq([0.0, roll]))

        assert {:ok, %{type_id: type, required_level: 50, quality_id: 5} = row} =
                 Store.get(:items, hat)

        assert type == @hat_type[armour], "class #{class} (#{armour}) got item #{hat}"
        assert Store.get_item_slot(hat) == Store.get_item_slot(85_500)
        assert BezgelorData.Names.text(row.name_text_id) =~ "Superb"
        assert count(cid, @bag) == 0
        assert count(cid, hat) == 1
        assert wealth(cid, account_id) == wealth
      end
    end

    test "light and medium armour give both the Cap (assault) and the Cover (support)" do
      for class <- [3, 4] do
        hats = LootBags.hats(class, 50)

        names =
          Enum.map(
            hats,
            &BezgelorData.Names.text(
              Store.get(:items, &1)
              |> elem(1)
              |> Map.fetch!(:name_text_id)
            )
          )

        assert Enum.any?(names, &(&1 =~ "Cap"))
        assert Enum.any?(names, &(&1 =~ "Cover"))
      end
    end

    # ItemSlot 3 (ArmorHead) has equippedSlotFlags 4: the equipped index 2. Every class gets, for both rolls, a hat
    # of its own armour class that the server lets into the head slot and that its level allows.
    test "each class gets its own class's hat and can wear it" do
      for class <- @heavy ++ @medium ++ @light, roll <- [0.0, 0.9] do
        %{c: c, cid: cid} = character(class, 50)
        give(cid, @bag, 1)
        {:ok, _, [{hat, 1}]} = Salvage.salvage(c, item(cid, @bag).id, rand: seq([0.0, roll]))

        armour = LootBags.armour_class(class)
        assert {:ok, %{type_id: type}} = Store.get(:items, hat)
        assert type == @hat_type[armour], "class #{class}: hat #{hat} is not #{armour}"

        model = Inventory.load(cid)
        worn = Inventory.get_item_by_guid(model, item(cid, hat).id)
        assert Inventory.can_move_item(model, worn, 0, 2) == nil
        assert BezgelorWorld.Marketplace.Rules.equippable_by?(hat, 1, class, 167, 50)
      end
    end

    test "a lower level gets the hat of its level step; below level 10 the lowest step" do
      for {level, step} <- [{50, 50}, {49, 40}, {40, 40}, {35, 30}, {20, 20}, {10, 10}, {3, 10}] do
        for class <- [1, 3, 5], hat <- LootBags.hats(class, level) do
          assert {:ok, %{required_level: ^step}} = Store.get(:items, hat)
        end
      end
    end

    test "Papa Phineas's Jacket, the one costume piece, and the weights are the counts seen" do
      assert [{3, :hat}, {1, [{@jacket, 1}]}] = LootBags.contents(@bag).pick
      %{c: c, cid: cid} = character(1, 50)
      give(cid, @bag, 1)
      assert {:ok, _, [{@jacket, 1}]} = Salvage.salvage(c, item(cid, @bag).id, rand: seq([0.99]))
      assert count(cid, @jacket) == 1
    end

    test "the jacket works as a costume piece: the wardrobe unlocks it from the bags" do
      %{c: c, cid: cid, account_id: account_id, character: character} = character(1, 50)
      give(cid, @bag, 1)
      {:ok, _, [{@jacket, 1}]} = Salvage.salvage(c, item(cid, @bag).id, rand: seq([0.99]))
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 10_000_000)

      ctx = %{account_id: account_id, character_id: cid, character: character}
      jacket = item(cid, @jacket)
      {packets, _} = Wardrobe.unlock_item(ctx, jacket.location, jacket.index)

      assert Enum.any?(packets, &match?(%{result: :unlock_success}, &1)), inspect(packets)
      assert BezgelorDb.Costumes.unlocked?(account_id, @jacket)
    end

    test "the jacket works as a costume piece: a costume with it as the chest piece is saved" do
      %{c: c, cid: cid, account_id: account_id} = character(1, 50)
      give(cid, @bag, 1)
      {:ok, _, [{@jacket, 1}]} = Salvage.salvage(c, item(cid, @bag).id, rand: seq([0.99]))
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 10_000_000)
      character = BezgelorDb.Characters.get_character(account_id, cid)
      ctx = %{account_id: account_id, character_id: cid, character: character}
      jacket = item(cid, @jacket)
      {_, _} = Wardrobe.unlock_item(ctx, jacket.location, jacket.index)

      empty = %{item2_id: 0, dye_ramp_ids: [0, 0, 0]}
      parts = for slot <- 0..6, do: if(slot == 0, do: %{empty | item2_id: @jacket}, else: empty)

      request = %{
        index: 0,
        type: 0,
        mannequin_decor_id: 0,
        parts: parts,
        visibility_mask: 0xFFFFFFFF,
        use_service_token: false
      }

      {packets, _} = Wardrobe.save(ctx, request)

      assert %{result: :saved} =
               Enum.find(
                 packets,
                 &match?(%BezgelorProtocol.Packets.World.ServerCostumeSaveResult{}, &1)
               )

      assert BezgelorDb.Costumes.get(cid, 0).items[0].item2_id == @jacket
    end
  end

  describe "the Proto-Bow Collection (85108)" do
    test "opens into one random Proto-Bow of the six" do
      for {roll, bow} <- Enum.zip([0.0, 0.2, 0.4, 0.55, 0.75, 0.99], @bows) do
        %{c: c, cid: cid} = character(1, 1)
        give(cid, @collection, 1)

        assert {:ok, _, [{^bow, 1}]} =
                 Salvage.salvage(c, item(cid, @collection).id, rand: seq([0.0, roll]))

        assert count(cid, @collection) == 0
        assert count(cid, bow) == 1
      end
    end

    test "the Winterfest Cider is a consumable like the bows: its spell's effect rows are handled or only visual" do
      assert %{spell4IdOnActivate: spell} = Store.get_item_special(@cider)

      rows =
        spell
        |> List.wrap()
        |> EffectCoverage.closure()
        |> Enum.flat_map(&Store.get_spell4_effects/1)

      assert rows != []
      assert Enum.all?(rows, &(EffectCoverage.outcome(&1) in [:handled, :visual])), inspect(rows)
    end

    test "each bow is a consumable whose spell the caster runs: every effect row is handled" do
      for bow <- @bows do
        assert {:ok, %{type_id: 143}} = Store.get(:items, bow)
        assert %{spell4IdOnActivate: spell} = Store.get_item_special(bow)
        assert spell > 0

        rows =
          spell
          |> List.wrap()
          |> EffectCoverage.closure()
          |> Enum.flat_map(&Store.get_spell4_effects/1)

        assert rows != [], "bow #{bow}: spell #{spell} has no effect rows"

        assert Enum.all?(rows, &(EffectCoverage.outcome(&1) in [:handled, :visual])),
               "bow #{bow}: #{inspect(rows)}"
      end
    end
  end

  describe "a full inventory and a double click" do
    test "a full bag loses nothing: the stack of two bags is kept, nothing is given" do
      %{c: c, cid: cid} = character(1, 50)
      give(cid, @bag, 2)
      fill_bags(cid)
      before = item_ids(cid) |> Enum.sort()

      assert {:error, :item_inventory_full} =
               Salvage.salvage(c, item(cid, @bag).id, rand: seq([0.0, 0.0]))

      assert count(cid, @bag) == 2
      assert item_ids(cid) |> Enum.sort() == before
    end

    test "the handler answers a full bag with the client's own message" do
      assert {:ok, [%{error_code: :item_inventory_full}]} =
               TradeskillHandler.loot_bag_result({:error, :item_inventory_full}, %{}, %{
                 item_guid: 1
               })
    end

    test "a double click pays once: the second request finds no bag" do
      %{c: c, cid: cid} = character(1, 10)
      give(cid, @pack, 1)
      bag = item(cid, @pack)
      request = %{location: bag.location, bag_index: bag.index, item_guid: bag.id}

      assert {:ok, _, [{id, n}]} = Salvage.use_item(c, request)
      assert {:error, :no_item} = Salvage.use_item(c, request)
      assert_exactly_one_roll(cid, id, n)
    end

    test "two clicks at the same moment pay once (a stack of one)" do
      %{c: c, cid: cid} = character(1, 10)
      give(cid, @pack, 1)
      bag = item(cid, @pack)
      request = %{location: bag.location, bag_index: bag.index, item_guid: bag.id}

      results =
        [1, 2]
        |> Enum.map(fn _ -> Task.async(fn -> Salvage.use_item(c, request) end) end)
        |> Enum.map(&Task.await(&1, 30_000))

      assert [{:ok, _, [{id, n}]}] = Enum.filter(results, &match?({:ok, _, _}, &1))
      assert Enum.count(results, &match?({:error, :no_item}, &1)) == 1
      assert_exactly_one_roll(cid, id, n)
    end

    test "two clicks at the same moment on a stack of two give two, never three" do
      %{c: c, cid: cid} = character(1, 10)
      give(cid, @pack, 2)
      bag = item(cid, @pack)
      request = %{location: bag.location, bag_index: bag.index, item_guid: bag.id}

      results =
        [1, 2, 3]
        |> Enum.map(fn _ -> Task.async(fn -> Salvage.use_item(c, request) end) end)
        |> Enum.map(&Task.await(&1, 30_000))

      assert Enum.count(results, &match?({:ok, _, _}, &1)) == 2
      assert count(cid, @pack) == 0
    end
  end

  describe "the weights in designed-values.md" do
    @doc_path Path.expand("../../../../docs/design/designed-values.md", __DIR__)

    # The documentation's row for each group of each table is checked against the table the code rolls
    test "every weight of the pack, the bag and the collection is in the table of the documentation" do
      lines = @doc_path |> File.read!() |> String.split("\n")

      for {bag, groups} <- [
            {@pack, LootBags.pick_table(@pack)},
            {@bag, LootBags.pick_table(@bag)}
          ],
          {weight, alts} <- groups do
        needle =
          case alts do
            :hat -> "a Superb Winterfest hat"
            [{id, _count}] -> "(#{id})"
          end

        rows =
          Enum.filter(
            lines,
            &(String.starts_with?(String.trim_leading(&1), "| #{bag_name(bag)} |") and
                &1 =~ needle)
          )

        assert [row] = rows, "no single row for #{inspect(alts)} of bag #{bag}"
        assert row =~ "| #{weight} |", "the weight of #{inspect(alts)} in #{row}"

        with [{id, count}] when count > 1 <- alts,
             do: assert(row =~ "#{count} x", "the count of #{id} in #{row}")
      end

      [{_, bows}] = LootBags.pick_table(@collection)
      assert length(bows) == 6
      assert Enum.any?(lines, &(&1 =~ "| Collection |" and &1 =~ "| 1 each |"))
    end

    defp bag_name(@pack), do: "Pack"
    defp bag_name(@bag), do: "Bag"
  end
end
