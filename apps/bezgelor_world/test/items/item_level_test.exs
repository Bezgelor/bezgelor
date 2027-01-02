defmodule BezgelorWorld.ItemLevelTest do
  @moduledoc """
  An item whose level belongs to the copy (`BezgelorData.ScaledItems`) keeps it wherever the copy goes, and its stats,
  durability and prices go by it.

  Expected values: the tooltips of the 16042 client, or the game's own items of a fixed level.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.MailFixtures, only: [player: 1, ctx: 1]

  alias BezgelorData.{ScaledItems, Store}
  alias BezgelorDb.Authorization
  alias BezgelorDb.Inventory, as: Stored
  alias BezgelorDb.Mail, as: MailDb
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.{ServerBuybackItemUpdated, ServerItemAdd}
  alias BezgelorWorld.{Durability, Inventory, ItemProperties, Mail, Repair, Runecrafting, Vendor}
  alias BezgelorWorld.Handler.ClientChatHandler
  alias BezgelorWorld.Spell.PlayerProperties

  # Pest Control Scalpels (an expedition's), Stormtalon's Claws (a dungeon's), Deflector of the Overseer (a shield).
  @scalpels 91_695
  @claws 91_697
  @shield 91_745
  # Invoker's Chestwrap
  @chest 91_421
  # A level-2 chest piece: its level is fixed.
  @fixed 81_359
  # Supply Officer Mazzu
  @vendor 24_491

  @assault 35
  @support 36
  @bag 1

  defp level(item_id, level) do
    {:ok, saved} = ScaledItems.at_level(item_id, level)
    saved
  end

  defp give(p, item_id, attrs) do
    model = Inventory.load(p.character.id)
    {:ok, model} = Inventory.create(model, item_id, 1, :no_reason, attrs: attrs)
    {:ok, packets} = Inventory.commit(model)
    {find(p, item_id), packets}
  end

  defp find(p, item_id), do: Enum.find(Stored.get_items(p.character.id), &(&1.item_id == item_id))

  defp own(stored), do: Map.take(stored, ScaledItems.fields())
  defp none, do: %{item_level: nil, item_quality: nil, prime_tier: nil}

  # The item as a model holds it, without a database.
  defp model(item_id, attrs, durability \\ 100) do
    Inventory.new(1, [
      Map.merge(
        %{
          id: 5,
          item_id: item_id,
          container_type: :bag,
          slot: 0,
          quantity: 1,
          max_stack: 1,
          durability: durability,
          bound: false
        },
        attrs
      )
    ])
  end

  # The items of these fixed levels, by level and by all that a price or an implicit stat looks at. The table is read
  # once: a read for each item compared took this test past a minute on a busy machine.
  defp fixed_twins(levels) do
    Store.list(:items)
    |> Enum.filter(&(&1.power_level in levels and not ScaledItems.scalable?(&1)))
    |> Enum.group_by(&{&1.power_level, twin_key(&1)})
  end

  defp twin_key(item), do: Map.take(item, [:type_id, :category_id, :family_id, :quality_id])

  describe "the level stays with the copy" do
    setup do
      {:ok, p: player("Level")}
    end

    test "saved, sent and read again", %{p: p} do
      saved = level(@scalpels, 65)
      {row, packets} = give(p, @scalpels, saved)

      assert own(row) == %{item_level: 65, item_quality: 4, prime_tier: 0}
      assert [%ServerItemAdd{effective_item_level: 262_209}] = packets
      # As the login reads it.
      assert BezgelorProtocol.Packets.World.NetworkItem.from_db(row).effective_item_level ==
               262_209
    end

    test "loot written behind keeps it in the cached inventory too", %{p: p} do
      model = Inventory.load(p.character.id)
      {:ok, model} = Inventory.create(model, @scalpels, 1, :loot, attrs: level(@scalpels, 65))
      {:ok, _} = Inventory.commit(model, write_behind: true)

      [item] =
        p.character.id
        |> Inventory.load()
        |> Inventory.items()
        |> Enum.filter(&(&1.item_id == @scalpels))

      assert own(item.stored).item_level == 65
      BezgelorDb.WriteBehind.flush(p.character.id)
      assert find(p, @scalpels).item_level == 65
    end

    test "worn, put in the bank and changed", %{p: p} do
      saved = level(@scalpels, 65)
      {row, _} = give(p, @scalpels, saved)

      for {location, index} <- [{0, 16}, {2, 3}, {@bag, 7}] do
        model = Inventory.load(p.character.id)

        {:ok, _} =
          model
          |> Inventory.move(Inventory.get_item_by_guid(model, row.id), {location, index})
          |> Inventory.commit()

        assert own(find(p, @scalpels)) == saved
      end

      # A rune change sends the item again.
      model = Inventory.load(p.character.id)
      item = Inventory.get_item_by_guid(model, row.id)

      {:ok, packets} =
        model
        |> Inventory.set_attrs(item, %{runes: %{"slots" => [1], "installed" => [0]}})
        |> Inventory.commit()

      assert [%ServerItemAdd{effective_item_level: 262_209}] = packets
      assert own(find(p, @scalpels)) == saved
    end

    test "a new level set on the copy is saved", %{p: p} do
      {row, _} = give(p, @scalpels, level(@scalpels, 65))
      model = Inventory.load(p.character.id)
      item = Inventory.get_item_by_guid(model, row.id)

      {:ok, packets} =
        model |> Inventory.set_attrs(item, level(@scalpels, 70)) |> Inventory.commit()

      assert [%ServerItemAdd{effective_item_level: 262_214}] = packets
      assert find(p, @scalpels).item_level == 70
    end

    test "traded", %{p: p} do
      saved = level(@scalpels, 65)
      {row, _} = give(p, @scalpels, saved)
      other = player("Other")

      {:ok, _} =
        BezgelorDb.Trades.execute(%{character_id: p.character.id, item_ids: [row.id]}, %{
          character_id: other.character.id
        })

      assert find(p, @scalpels) == nil
      assert own(find(other, @scalpels)) == saved
    end

    test "mailed by the server and taken", %{p: p} do
      saved = level(@scalpels, 65)

      {:ok, mail} =
        Mail.send_system(p.character.id,
          subject: "Your bags were full",
          items: [Map.merge(saved, %{item_id: @scalpels, quantity: 1}), {@fixed, 1}]
        )

      assert [first, second] = MailDb.get_mail(mail.id).attachments
      assert own(first) == saved
      assert own(second) == none()

      Mail.take_attachment(ctx(p), %{mail_id: mail.id, index: 0, mailbox_unit_id: 99})
      assert own(find(p, @scalpels)) == saved
    end

    test "server mail refuses a level on an item that has a fixed one, or half a level", %{p: p} do
      made_up = %{item_level: 65, item_quality: 4, prime_tier: 0}

      for {item_id, own} <- [
            {@fixed, made_up},
            {@scalpels, %{item_level: 65}},
            {@scalpels, %{made_up | item_level: 0}}
          ] do
        assert {:error, {:invalid_item_level, ^item_id}} =
                 Mail.send_system(p.character.id,
                   subject: "No",
                   items: [Map.merge(own, %{item_id: item_id, quantity: 1})]
                 )
      end
    end

    test "an item without one is stored and sent as before", %{p: p} do
      {row, [packet]} = give(p, @fixed, %{})
      assert own(row) == none()
      assert packet.effective_item_level == 2
      {row, [packet]} = give(p, @claws, %{})
      assert own(row) == none()
      assert packet.effective_item_level == 5
    end
  end

  describe "rune slots" do
    setup do
      {:ok, p: player("Runes")}
    end

    defp purple(item_id, level) do
      {:ok, saved} = ScaledItems.at_level(item_id, level, 5)
      saved
    end

    # ItemQuality: how many slots a quality starts with, and the most it can have.
    defp quality_slots(quality) do
      {:ok, row} = Store.get(:item_qualities, quality)
      {row.defaultRunes, row.maxRunes}
    end

    defp slots(row), do: Runecrafting.state(row, row.runes)

    # Seen in the client: 2 open slots on a blue copy with room for a third, 3 on a purple one and no "add" button.
    test "a purple copy starts with three, for the server and in what the client gets", %{p: p} do
      {row, [packet]} = give(p, @claws, purple(@claws, 80))
      assert %{max: 3, slots: [_, _, _]} = slots(row)
      assert [0, 0, 0] = packet.glyphs
      # Bits 3-5: slots bought. The client counts the others from the quality itself.
      assert Bitwise.band(Bitwise.bsr(packet.random_glyph_data, 3), 7) == 0
      # Quality 5 in the packed level.
      assert packet.effective_item_level == 80 + 5 * 65_536
    end

    test "a purple copy the server mails has three once it is taken", %{p: p} do
      saved = purple(@claws, 80)
      {:ok, mail} = Mail.send_system(p.character.id, subject: "Your bags were full", items: [Map.merge(saved, %{item_id: @claws, quantity: 1})])
      Mail.take_attachment(ctx(p), %{mail_id: mail.id, index: 0, mailbox_unit_id: 99})
      row = find(p, @claws)
      assert Map.take(row, Map.keys(saved)) == saved
      assert %{max: 3, slots: [_, _, _]} = slots(row)
    end

    test "an orange copy has no more than three either (the client's own limit, GameFormula 2382)" do
      {:ok, saved} = ScaledItems.at_level(@claws, 80, 6)

      assert %{max: 3, slots: [_, _, _]} =
               Runecrafting.state(Map.merge(saved, %{id: 1, item_id: @claws}), nil)

      {:ok, formula} = Store.get_game_formula(2382)
      assert formula.dataint03 == 3
      # An item of a fixed level and that quality keeps the limit of its quality.
      {start, most} = quality_slots(6)
      {:ok, row} = Store.get(:items, @fixed)
      row = Map.merge(row, %{id: @fixed, quality_id: 6})

      assert {BezgelorData.Runes.base_slots(row), BezgelorData.Runes.add_limit(row)} ==
               {start, most}
    end

    test "a blue copy, one without a level and a fixed item have the slots of their item", %{p: p} do
      {start, most} = quality_slots(4)

      for attrs <- [level(@claws, 80), %{}] do
        assert %{max: ^most, slots: slots} =
                 Runecrafting.state(Map.merge(attrs, %{id: 1, item_id: @claws}), nil)

        assert length(slots) == start
      end

      made_up = %{id: 1, item_id: @fixed, item_level: 80, item_quality: 6, prime_tier: 0}

      assert Runecrafting.state(made_up, nil) ==
               Runecrafting.state(%{id: 1, item_id: @fixed}, nil)

      {row, _} = give(p, @fixed, %{})
      assert slots(row) == Runecrafting.state(%{id: row.id, item_id: @fixed}, nil)
    end

    test "a blue copy can buy its third slot and stays what it is; a full or purple one is refused",
         %{p: p} do
      {:ok, _} = Stored.modify_currency(p.character.id, :gold, 100_000_000)
      ctx = %{character: Map.take(p.character, [:id, :name]), session: %{}}

      add = fn item_id ->
        Runecrafting.add_slot(ctx, %{
          item_guid: find(p, item_id).id,
          not_fusion: false,
          rune_type: 0
        })
      end

      saved = level(@claws, 80)
      give(p, @claws, saved)
      assert {:ok, packets, _} = add.(@claws)

      assert [%{effective_item_level: 262_224}] =
               for(%ServerItemAdd{} = packet <- packets, do: packet)

      assert {:error, :rune_slot_limit} = add.(@claws)
      assert own(find(p, @claws)) == saved
      assert length(slots(find(p, @claws)).slots) == 3

      give(p, @scalpels, purple(@scalpels, 65))
      assert {:error, :rune_slot_limit} = add.(@scalpels)
    end

    test "its rune prices go by its own level and quality" do
      price = fn attrs ->
        %{row: row} = Runecrafting.state(Map.merge(attrs, %{id: 1, item_id: @claws}), nil)
        Runecrafting.Prices.credits(:recover, row)
      end

      assert price.(level(@claws, 80)) ==
               Runecrafting.Prices.credits(:recover, %{quality_id: 4, power_level: 80})

      assert price.(purple(@claws, 80)) ==
               Runecrafting.Prices.credits(:recover, %{quality_id: 5, power_level: 80})

      assert price.(%{}) ==
               Runecrafting.Prices.credits(:recover, %{quality_id: 4, power_level: 5})
    end
  end

  describe "sold and bought back" do
    test "the copy comes back at its level" do
      {:ok, _} = Vendor.open(@vendor, 77)
      saved = level(@scalpels, 65)

      {:ok, _, [{1, paid}], [%ServerBuybackItemUpdated{item: %{unique_id: id}}]} =
        Vendor.sell(model(@scalpels, saved), %{location: @bag, bag_index: 0}, 1)

      {:ok, back, _, _} = Vendor.buyback(Inventory.new(1, []), %{1 => paid}, id)
      assert [%{stored: stored}] = Inventory.items(back)
      assert own(stored) == saved
      assert [{:insert, attrs}] = Inventory.changes(back)
      assert own(attrs) == saved
    end
  end

  describe "stats" do
    test "level 65 gives the ratings and secondary stats of the client's tooltip" do
      props = ItemProperties.sum([Map.put(level(@scalpels, 65), :item_id, @scalpels)])

      assert_in_delta props[@assault], 5429, 5429 * 0.011
      assert_in_delta props[@support], 1809, 1809 * 0.011

      assert [small, big] =
               props
               |> Map.drop([@assault, @support])
               |> Map.values()
               |> Enum.reject(&(&1 == 0))
               |> Enum.sort()

      assert_in_delta small, 149.9, 0.1
      assert_in_delta big, 349.9, 0.1
    end

    test "level 80 gives a weapon the ratings of the tooltip" do
      props = ItemProperties.sum([Map.put(level(@claws, 80), :item_id, @claws)])
      assert_in_delta props[@assault], 6682, 6682 * 0.011
      assert_in_delta props[@support], 2227, 2227 * 0.011
    end

    test "a worn item's level reaches the character's properties" do
      character = %{class: 5, level: 50}

      at = fn attrs ->
        PlayerProperties.for_character(character, [
          Map.merge(attrs, %{item_id: @scalpels, durability: 100})
        ])
      end

      assert at.(level(@scalpels, 65))[@assault] - at.(%{})[@assault] > 4000
    end

    test "a player scaled down has the item at most at that level" do
      item = Map.put(level(@scalpels, 65), :item_id, @scalpels)
      assert ItemProperties.sum([item], 20) == ItemProperties.sum([%{item | item_level: 20}])
    end

    test "secondary stats change curve at the level the client's table says" do
      {:ok, next} = Store.get_game_formula(2388)

      power = fn level ->
        props = ItemProperties.properties(@scalpels, nil, nil, level(@scalpels, level))
        props |> Map.drop([@assault, @support]) |> Map.values() |> Enum.sum()
      end

      # At its first level the second curve is its datafloat0; below, the first one is linear.
      {:ok, first} = Store.get_game_formula(2387)
      linear = &(first.datafloat0 + first.datafloat02 * &1)

      assert_in_delta power.(next.dataint0 - 1) / power.(65),
                      linear.(next.dataint0 - 1) / linear.(65),
                      0.0001

      assert_in_delta power.(next.dataint0) / power.(65), next.datafloat0 / linear.(65), 0.0001
    end

    test "armour and a shield give the armor, health, stats and capacity of the tooltip" do
      chest = ItemProperties.sum([Map.put(level(@chest, 80), :item_id, @chest)])
      # Max health, multi-hit, strikethrough, armor: the tooltip shows whole numbers.
      assert %{7 => 6000, 29 => 752, 32 => 250, 42 => 1128} ==
               chest |> Map.take([7, 29, 32, 42]) |> Map.new(fn {k, v} -> {k, trunc(v)} end)

      assert ItemProperties.sum([Map.put(level(@shield, 65), :item_id, @shield)])[41] == 14_625
    end

    test "a shield's capacity follows the level" do
      at = &ItemProperties.properties(@shield, nil, nil, level(@shield, &1))[41]
      assert at.(80) > at.(65)
      assert at.(65) > 5 * ItemProperties.properties(@shield)[41]
    end

    test "a level saved on an item whose level is fixed counts for nothing" do
      made_up = %{item_id: @fixed, item_level: 200, item_quality: 6, prime_tier: 0}
      assert ItemProperties.sum([made_up]) == ItemProperties.sum([@fixed])

      assert Durability.repair_cost(Map.put(made_up, :durability, 50)) ==
               Durability.repair_cost(@fixed, 50)
    end
  end

  describe "durability and prices" do
    test "durability is the tooltip's" do
      assert Durability.max_points(@scalpels, level(@scalpels, 65)) == 85
      assert Durability.max_points(@claws, level(@claws, 80)) == 100
      assert Durability.max_points(@claws) == 25
    end

    test "sale and repair are the tooltip's" do
      # {item, level, durability, sale, repair}, in copper
      for {id, level, durability, sale, repair} <- [
            {@scalpels, 65, 100, 26_617, 0},
            {@claws, 80, 95, 36_960, 3_360},
            {@chest, 80, 100, 36_000, 0},
            {@shield, 65, 100, 19_012, 0}
          ] do
        model = model(id, level(id, level), durability)
        [item] = Inventory.items(model)
        assert Vendor.sale_currency(item, 1.0, 1) == [{1, sale}]
        assert Repair.repair_all_cost(model) == repair
      end
    end

    test "value, sale and repair are those of the game's own items of that level" do
      twins = fixed_twins([65, 80])

      cases =
        for item <- Store.list(:items),
            ScaledItems.scalable?(item),
            item.power_level == 5,
            item.family_id in [1, 2],
            level <- [65, 80],
            twin <- Enum.take(Map.get(twins, {level, twin_key(item)}, []), 1),
            uniq: true,
            do: {item.type_id, level, item.id, twin.id}

      cases = Enum.uniq_by(cases, fn {type, level, _, _} -> {type, level} end)
      assert cases != []

      for {_type, level, id, twin} <- cases do
        saved = level(id, level)
        assert Vendor.item_value(id, saved) == Vendor.item_value(twin)
        damaged = Repair.repair_all_cost(model(id, saved, 40))
        assert damaged > 0
        assert damaged == Repair.repair_all_cost(model(twin, %{}, 40))
      end

      # Sales: against twins without a price of their own in the client's tables, as the scaled items are.
      sales =
        Enum.filter(cases, fn {_type, _level, _id, twin} ->
          Store.get(:item_vendor_prices, twin) == :error
        end)

      assert sales != []

      for {_type, level, id, twin} <- sales, durability <- [100, 90] do
        [item] = Inventory.items(model(id, level(id, level), durability))
        [plain] = Inventory.items(model(twin, %{}, durability))
        assert [{1, paid}] = Vendor.sale_currency(item, 1.0, 1)
        assert [{1, paid}] == Vendor.sale_currency(plain, 1.0, 1)
      end
    end
  end

  describe "/c item add <id> [quantity] [level]" do
    setup do
      previous = Application.get_env(:bezgelor_world, :gm_commands_for_all)
      Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

      on_exit(fn ->
        if previous == nil,
          do: Application.delete_env(:bezgelor_world, :gm_commands_for_all),
          else: Application.put_env(:bezgelor_world, :gm_commands_for_all, previous)
      end)

      p = player("Tester")
      {:ok, p: p, state: %{session_data: %{character_id: p.character.id}}}
    end

    defp run(state, line) do
      {packets, _state} = ClientChatHandler.command(line, state)
      [text] = for {:server_chat, payload} <- packets, do: chat_text(payload)
      text
    end

    defp chat_text(payload) do
      r = PacketReader.new(payload)

      r =
        Enum.reduce([14, 64, 3, 14, 64], r, fn bits, r ->
          with({:ok, _, r} <- PacketReader.read_bits(r, bits), do: r)
        end)

      {:ok, _name, r} = PacketReader.read_wide_string(r)
      {:ok, _realm, r} = PacketReader.read_wide_string(r)
      {:ok, _presence, r} = PacketReader.read_bits(r, 3)
      {:ok, text, _r} = PacketReader.read_wide_string(r)
      text
    end

    test "gives the copy the level", %{p: p, state: state} do
      assert run(state, "item add #{@claws} 1 80") ==
               "Added item #{@claws} x1 at level 80, quality 4."

      assert own(find(p, @claws)) == %{item_level: 80, item_quality: 4, prime_tier: 0}
    end

    test "gives the copy a higher quality", %{p: p, state: state} do
      assert run(state, "item add #{@claws} 1 80 5") ==
               "Added item #{@claws} x1 at level 80, quality 5."

      assert own(find(p, @claws)) == %{item_level: 80, item_quality: 5, prime_tier: 0}
    end

    test "refuses a fixed item and made-up levels, and gives nothing", %{p: p, state: state} do
      assert run(state, "item add #{@fixed} 1 80") ==
               "Item #{@fixed} has a fixed level: leave the level out."

      assert run(state, "item add 999999999 1 80") =~ "fixed level"

      for bad <- ~w(0 -5 141 80x lots) do
        assert run(state, "item add #{@claws} 1 #{bad}") ==
                 "The level must be a number from 1 to 140."
      end

      for bad <- ~w(0 3 7 -5 blue) do
        assert run(state, "item add #{@claws} 1 80 #{bad}") =~ "The quality must be"
      end

      assert run(state, "item add #{@fixed} 1 80 5") =~ "fixed level"
      assert run(state, "item add #{@claws} 1 80 5 9") =~ "Usage: /c item add"
      assert find(p, @claws) == nil
      assert find(p, @fixed) == nil
    end

    # The command alone gives the item as it is; its level and quality need the permission to grant items as well.
    test "only a role that may grant items chooses the level or the quality", %{p: p} do
      Application.put_env(:bezgelor_world, :gm_commands_for_all, false)
      ExUnit.CaptureIO.capture_io(fn -> BezgelorDb.Authorization.Sync.run() end)

      # A role that may give items to a character, and no more.
      {:ok, helper} = Authorization.create_role(%{name: "Item Helper"})
      key = Authorization.get_permission_by_key("characters.modify_items")
      {:ok, _} = Authorization.set_role_permissions(helper, [key.id])

      # {role, may add an item, may choose its level and quality}
      roles = [
        {"Tester", true, false},
        {"Item Helper", true, false},
        {"Game Master", false, false},
        {"Senior GM", true, true},
        {"Admin", true, true}
      ]

      for {role, add?, level?} <- roles do
        q = player("Role")
        {:ok, _} = Authorization.assign_role(q.account, Authorization.get_role_by_name(role))
        state = %{session_data: %{account_id: q.account.id, character_id: q.character.id}}

        for level <- ["65", "80 5"] do
          text = run(state, "item add #{@claws} 1 #{level}")
          assert String.starts_with?(text, "Added item") == level?, "#{role}: #{text}"
          if add? and not level?, do: assert(text =~ "economy.grant_items", "#{role}: #{text}")
        end

        assert find(q, @claws) != nil == level?, role
        # The item as it is.
        text = run(state, "item add #{@scalpels}")
        assert String.starts_with?(text, "Added item") == add?, "#{role}: #{text}"
        if add?, do: assert(own(find(q, @scalpels)) == none(), role)
      end

      # A session without an account: nothing.
      run(%{session_data: %{character_id: p.character.id}}, "item add #{@claws} 1 65")
      assert find(p, @claws) == nil
    end

    test "without a level works as before", %{p: p, state: state} do
      assert run(state, "item add #{@fixed}") == "Added item #{@fixed} x1."
      assert own(find(p, @fixed)) == none()
    end
  end
end
