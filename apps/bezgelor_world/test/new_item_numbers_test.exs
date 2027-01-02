defmodule BezgelorWorld.NewItemNumbersTest do
  @moduledoc """
  Every way an item is made: a new item with random stats draws a number of its own
  (`random_seed`), which decides its stats, and the message that brings it, its row and every window
  that shows it have the same ones. Loot is in `BezgelorWorld.Loot.ZoneLootTest`, a new character's
  gear in `BezgelorProtocol.Handler.CharacterCreateStartTest`, and items that go away and come back
  in `BezgelorWorld.RandomStatsAwayAndBackTest`.
  """
  use BezgelorDb.DataCase

  import Bitwise

  import BezgelorWorld.MailFixtures,
    only: [player: 1, player: 2, ctx: 1, give: 3, credits: 1, bag_items: 1]

  alias BezgelorData.{RandomStats, Store}
  alias BezgelorDb.{Guilds, ItemNumber}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.Mail, as: DbMail
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Guild.Messages, as: P
  alias BezgelorProtocol.Packets.World.{NetworkItem, ServerItemAdd}
  alias BezgelorWorld.Crafting.Salvage
  alias BezgelorWorld.Guild.{Bank, Manager, Permissions}
  alias BezgelorWorld.Handler.ClientChatHandler
  alias BezgelorWorld.Mail.Rules
  alias BezgelorWorld.Quest.ItemRewards

  alias BezgelorWorld.{
    Inventory,
    ItemProperties,
    Mail,
    Portal,
    RandomStatTable,
    Runecrafting,
    Services,
    Vendor
  }

  alias BezgelorWorld.Zone.PlayerPaths

  # A level 5 weapon with one random slot, and level 35 armour with two (one rune slot to be bought).
  @weapon 50_873
  @armour 66_464
  # Amylee Silverstand sells this level 11 armour (one random slot).
  @seller 312
  @sold 1_471
  # The reward of quest 9376, a gadget with three random slots, and one of a path's rewards.
  @quest_reward 48_169
  @path_reward 7_360
  # A Challenger's crate: one piece of level 6 gear for the class.
  @crate 85_237
  # No random slot.
  @plain 1

  setup do
    RandomStatTable.put()
    {:ok, a: player("Maker")}
  end

  # Items just made: each has a number, no two the same, and none that of its row.
  defp assert_numbered(made, count) do
    assert length(made) == count
    assert Enum.all?(made, &is_integer(&1.random_seed))
    assert made |> Enum.map(& &1.random_seed) |> Enum.uniq() |> length() == count
    for item <- made, do: assert(ItemNumber.of(item) == item.random_seed)
    for item <- made, do: refute(item.random_seed == ItemNumber.of(%{id: item.id}))
    for item <- made, do: assert(RandomStats.roll(item.item_id, item.random_seed) != [])
    made
  end

  defp bytes(item) do
    PacketWriter.new()
    |> NetworkItem.write_item(item)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  # What the client was sent when they came is what it is sent at the next login.
  defp assert_sent(packets, rows) do
    sent = for %ServerItemAdd{} = add <- packets, do: add |> Map.from_struct() |> bytes()
    assert Enum.sort(sent) == rows |> Enum.map(&bytes(NetworkItem.from_db(&1))) |> Enum.sort()
  end

  # The bytes of the stats (the top one marks the item's rune slots, which a new item has once it is in
  # the bags).
  defp stats(item), do: item.random_circuit_data &&& 0x00FF_FFFF_FFFF_FFFF

  defp bag(p, item_id), do: p |> bag_items() |> Enum.filter(&(&1.item_id == item_id))

  test "bought from a vendor, and bought back", %{a: a} do
    {:ok, packet} = Vendor.open(@seller, 77)
    %{index: index} = Enum.find(packet.items, &(&1.item_id == @sold))
    model = Inventory.load(a.character.id)

    assert {:ok, model, [_ | _], _} = Vendor.purchase(model, %{1 => credits(a)}, index, 2)
    {:ok, packets} = Inventory.commit(model)
    [one, _two] = made = a |> bag(@sold) |> assert_numbered(2)
    assert_sent(packets, made)

    model = Inventory.load(a.character.id)

    {:ok, model, _, [%{item: entry}]} =
      Vendor.sell(model, %{location: 1, bag_index: one.slot}, 1)

    {:ok, _} = Inventory.commit(model)
    model = Inventory.load(a.character.id)
    {:ok, model, _, _} = Vendor.buyback(model, %{1 => credits(a)}, entry.unique_id)
    {:ok, _} = Inventory.commit(model)
    assert one.random_seed in Enum.map(bag(a, @sold), & &1.random_seed)
  end

  test "a quest's reward, in the bags and by mail", %{a: a} do
    cid = a.character.id
    packets = for _ <- 1..2, p <- ItemRewards.handle(:item, cid, @quest_reward, 1), do: p
    made = a |> bag(@quest_reward) |> assert_numbered(2)
    assert_sent(packets, made)

    for _ <- 1..14, do: give(a, @plain, 1)
    assert [] = ItemRewards.handle(:item, cid, @quest_reward, 1)
    assert [%{attachments: attachments}] = DbMail.list_inbox(cid)
    assert_numbered(attachments, 1)
  end

  test "a path's reward", %{a: a} do
    info = %{character: %{id: a.character.id}, connection: self()}
    {_info, _out} = PlayerPaths.give_items(info, [{@path_reward, 1}, {@path_reward, 1}])
    a |> bag(@path_reward) |> assert_numbered(2)
  end

  test "gear out of a reward bag" do
    a = player("Opener", level: 6)
    c = %{id: a.character.id, name: a.character.name, level: 6}
    crates = for _ <- 1..6, do: give(a, @crate, 1)

    # the same draws each time: six of one kind
    for crate <- crates, do: {:ok, _, [_]} = Salvage.salvage(c, crate.id, rand: fn -> 0.0 end)

    assert [%{item_id: item_id} | _] = made = bag_items(a)
    assert RandomStats.random?(item_id)
    assert_numbered(made, 6)
  end

  test "from a game master: into the bags, the bank, and to a character who is away", %{a: a} do
    previous = Application.get_env(:bezgelor_world, :gm_commands_for_all)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      if previous == nil,
        do: Application.delete_env(:bezgelor_world, :gm_commands_for_all),
        else: Application.put_env(:bezgelor_world, :gm_commands_for_all, previous)
    end)

    cid = a.character.id
    state = %{session_data: %{character_id: cid}}
    {_packets, _state} = ClientChatHandler.command("item add #{@weapon} 2", state)
    a |> bag(@weapon) |> assert_numbered(2)

    :ok = Portal.grant_item(cid, @armour, 2)
    a |> bag(@armour) |> assert_numbered(2)

    {:ok, _} = Services.bank_grant(cid, @weapon, 2)
    cid |> DbInventory.get_items(:bank) |> assert_numbered(2)
  end

  test "sent by the server: the letter shows the stats it has in the bags", %{a: a} do
    cid = a.character.id
    {:ok, _} = Mail.send_system(cid, subject: "For you", items: [{@weapon, 2}, {@plain, 1}])
    assert [%{attachments: attachments} = mail] = DbMail.list_inbox(cid)

    assert [%{random_seed: nil}] = Enum.filter(attachments, &(&1.item_id == @plain))
    sent = attachments |> Enum.filter(&(&1.item_id == @weapon)) |> assert_numbered(2)

    shown =
      for %{item_id: @weapon} = item <- Rules.to_wire(mail, DateTime.utc_now()).attachments,
          do: stats(item)

    Mail.take_all(ctx(a), %{mail_ids: [mail.id], mailbox_unit_id: 1})
    taken = bag(a, @weapon)

    assert Enum.sort(Enum.map(taken, & &1.random_seed)) ==
             Enum.sort(Enum.map(sent, & &1.random_seed))

    in_bags = Enum.map(taken, &stats(NetworkItem.from_db(&1)))
    assert 0 not in in_bags
    assert Enum.sort(in_bags) == Enum.sort(shown)
  end

  test "put into a guild's bank: the tab shows the stats it has in the bags" do
    Manager.reload()
    leader = player("Keeper", faction_id: 166, level: 20)

    {:ok, %{id: gid}} =
      Guilds.create(%{
        type: 1,
        name: "Givers",
        leader_id: leader.character.id,
        ranks: Permissions.default_ranks(1, "Boss", "Officer", "Grunt"),
        data: %{}
      })

    # (the perks of two bank tabs)
    now = DateTime.utc_now()
    {:ok, _} = Guilds.apply_ops(for perk <- [36, 3], do: {:perk, gid, perk, %{unlocked_at: now}})
    assert :ok = Bank.admin(gid, {:give, 0, @weapon, 2}, "gm")
    [one, _two] = gid |> Guilds.bank_items(0) |> assert_numbered(2)

    member = Map.take(ctx(leader), [:character_id, :character_name])
    assert [%P.BankTabInventory{items: items}] = Bank.open_tab(member, gid, 100)
    shown = Enum.find(items, &(&1.bag_index == one.slot))

    Bank.withdraw(member, gid, %{tab: 0, slot: one.slot, count: 0})
    assert [row] = bag(leader, @weapon)
    assert row.random_seed == one.random_seed
    assert stats(NetworkItem.from_db(row)) == stats(shown)
  end

  test "a rune slot bought for it leaves its stats alone, with a number of its own or its row's",
       %{a: a} do
    cid = a.character.id
    old = give(a, @armour, 1)
    assert old.random_seed == nil
    :ok = Portal.grant_item(cid, @armour, 1)
    # (what the two slots cost)
    {:ok, _} = DbInventory.modify_currency(cid, :gold, 1_000_000)

    for row <- bag(a, @armour) do
      before = NetworkItem.from_db(row).random_circuit_data

      assert {:ok, packets, _} =
               Runecrafting.add_slot(%{character: %{id: cid, name: "Maker"}, session: %{}}, %{
                 item_guid: row.id,
                 not_fusion: false,
                 rune_type: 0
               })

      assert %ServerItemAdd{random_circuit_data: ^before} =
               Enum.find(packets, &match?(%ServerItemAdd{}, &1))

      after_it = Enum.find(bag(a, @armour), &(&1.id == row.id))
      assert after_it.runes != nil
      assert ItemNumber.of(after_it) == ItemNumber.of(row)
    end
  end

  describe "what draws no number" do
    test "an item without random slots", %{a: a} do
      :ok = Portal.grant_item(a.character.id, @plain, 1)
      assert [%{random_seed: nil}] = bag_items(a)
    end

    test "an item that brings its own", %{a: a} do
      {:ok, model} =
        a.character.id
        |> Inventory.load()
        |> Inventory.add(@weapon, 1, :mail, %{random_seed: 5})

      {:ok, _} = Inventory.commit(model)
      assert [%{random_seed: 5}] = bag_items(a)
    end

    test "an item made before: it keeps the stats of its row", %{a: a} do
      old = give(a, @weapon, 1)
      other = give(a, @plain, 1)
      cid = a.character.id

      # another change of the bags writes nothing into it
      {:ok, model, _} = cid |> Inventory.load() |> Inventory.take_whole(other.id)
      {:ok, _} = Inventory.commit(model)
      assert [%{random_seed: nil} = row] = bag_items(a)
      assert RandomStats.roll(@weapon, ItemNumber.of(row)) == RandomStats.roll(@weapon, old.id)
    end
  end

  # So such an item is no stack: it is never split, merged or sold on the commodity exchange. And no
  # recipe makes one: crafted gear has the stats its maker chose.
  test "no item with random slots stacks, and no recipe makes one" do
    random = for %{id: id} = item <- Store.list(:items), RandomStats.random?(id), do: item
    assert length(random) > 20_000
    assert Enum.all?(random, &(&1.max_stack_count == 1))

    for recipe <- Store.list(:tradeskill_schematics),
        output <- [recipe.item2IdOutput, recipe.item2IdOutputCrit, recipe.item2IdOutputFail] do
      refute RandomStats.random?(output), "recipe #{recipe.id} makes item #{output}"
    end
  end

  describe "an item players own from before" do
    # What is written to the database while `fun` runs.
    defp writes(fun) do
      id = {__MODULE__, make_ref()}
      me = self()

      :telemetry.attach(
        id,
        [:bezgelor_db, :repo, :query],
        fn _event, _measures, %{query: query}, _config ->
          if query =~ ~r/^\s*(INSERT|UPDATE|DELETE)/i, do: send(me, {:wrote, id, query})
        end,
        nil
      )

      result = fun.()
      :telemetry.detach(id)
      {result, written(id, [])}
    end

    defp written(id, acc) do
      receive do
        {:wrote, ^id, query} -> written(id, [query | acc])
      after
        0 -> Enum.reverse(acc)
      end
    end

    # What a login does with it: the bags are read, sent, and the worn gear is counted.
    defp look(cid) do
      rows = DbInventory.get_items(cid)

      {rows |> Enum.map(&bytes(NetworkItem.from_db(&1))) |> Enum.sort(),
       rows |> Enum.sort_by(& &1.id) |> ItemProperties.sum()}
    end

    test "has its one roll at the first look, and nothing is written for it", %{a: a} do
      rows = for item_id <- [@weapon, @armour, @armour], do: give(a, item_id, 1)
      {first, writes} = writes(fn -> look(a.character.id) end)
      assert writes == []
      assert look(a.character.id) == first

      assert Enum.all?(rows, &(RandomStats.roll(&1.item_id, ItemNumber.of(&1)) != []))
      assert Enum.all?(bag_items(a), &(&1.random_seed == nil))
      # (the count does see a write)
      assert {_, [_ | _]} = writes(fn -> give(a, @plain, 1) end)
    end

    test "has the same one for everybody who looks at once", %{a: a} do
      for item_id <- [@weapon, @armour, @armour], do: give(a, item_id, 1)
      cid = a.character.id

      looks =
        1..12
        |> Task.async_stream(fn _ -> look(cid) end, max_concurrency: 12)
        |> Enum.map(fn {:ok, look} -> look end)

      assert [_one] = Enum.uniq(looks)
    end
  end
end
