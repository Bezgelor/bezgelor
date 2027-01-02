defmodule BezgelorWorld.Guild.BankTest do
  @moduledoc """
  The guild bank against the database: deposits, withdrawals, moves and
  credits move items and money in one transaction with the bank's rows,
  the member's daily counters and the log; each rule refuses with the
  GuildResult the client prints.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures,
    only: [
      player: 2,
      give: 3,
      give: 4,
      give_crafted: 1,
      crafted_state: 0,
      credits: 1,
      bag_items: 1
    ]

  alias BezgelorDb.Guilds
  alias BezgelorDb.Schema.GuildBankItem
  alias BezgelorProtocol.Packets.World.Guild.Messages, as: P
  alias BezgelorProtocol.Packets.World.NetworkItem
  alias BezgelorWorld.Guild.{Bank, Manager, Permissions, Result}
  alias BezgelorWorld.{Runecrafting, Social, SocialCase}

  @moduletag :database

  # Item2 6066 stacks to 6; 175 does not stack. Neither carries a bind bit: 1107 and 1, used
  # before, are bind-on-pickup (bind_flags 0x08), and the guild bank refuses soulbound items.
  @stackable 6_066
  @single 175

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
    Manager.reload()

    leader = player("Leader", faction_id: 166, level: 20, credits: 1_000_000)
    member = player("Member", faction_id: 166, level: 20, credits: 1_000_000)

    {:ok, guild} =
      Guilds.create(%{
        type: 1,
        name: "Bankers",
        leader_id: leader.character.id,
        ranks: Permissions.default_ranks(1, "Boss", "Officer", "Grunt"),
        data: %{}
      })

    # two bank tabs
    now = DateTime.utc_now()

    {:ok, _} =
      Guilds.apply_ops([
        {:perk, guild.id, 36, %{unlocked_at: now}},
        {:perk, guild.id, 3, %{unlocked_at: now}},
        {:member, guild.id, member.character.id, %{rank: 9, joined_at: now}}
      ])

    {:ok, gid: guild.id, leader: leader, member: member}
  end

  defp ctx(p), do: %{character_id: p.character.id, character_name: p.character.name}

  # The member sees and deposits in tab 0, withdraws `limit_id` items' worth.
  defp grant(gid, tab_bits, attrs \\ %{}) do
    {:ok, _} = Guilds.apply_ops([{:rank, gid, 9, Map.merge(%{bank_permissions: tab_bits}, attrs)}])
  end

  defp log(gid, kind), do: Guilds.events(gid, kind)

  describe "opening a tab" do
    test "the leader sees the tab's items", %{gid: gid, leader: l} do
      {:ok, _} = Guilds.insert_bank_item(%{guild_id: gid, tab: 0, slot: 3, item_id: @single, quantity: 1, max_stack: 1})

      assert [%P.BankTabInventory{id: ^gid, tab: 100, items: [%{location: 100, bag_index: 3, item_id: @single}]}] =
               Bank.open_tab(ctx(l), gid, 100)
    end

    test "a rank without the visible bit is refused, and a tab nobody bought", %{gid: gid, member: m, leader: l} do
      assert [%P.Result{result: code}] = Bank.open_tab(ctx(m), gid, 100)
      assert Result.atom(code) == :bank_tab_not_visible
      assert [%P.Result{result: code}] = Bank.open_tab(ctx(l), gid, 102)
      assert Result.atom(code) == :not_a_bank_tab
      assert [%P.Result{result: code}] = Bank.open_tab(%{character_id: 999_999, character_name: "Nobody"}, gid, 100)
      assert Result.atom(code) == :not_in_that_guild
    end
  end

  describe "deposit" do
    test "a whole stack leaves the bags and fills a bank slot, and is logged", %{gid: gid, leader: l} do
      item = give(l, @stackable, 5, 6)

      packets = Bank.deposit(ctx(l), gid, %{tab: 0, slot: 4, inventory_guid: item.id, count: 0})
      assert [%BezgelorProtocol.Packets.World.ServerItemDelete{}] = packets
      assert bag_items(l) == []

      assert [%{slot: 4, quantity: 5, item_id: @stackable, max_stack: 6}] = Guilds.bank_items(gid, 0)
      assert [%{type: 100_000, character_id: cid, item_id: @stackable, amount: 5}] = log(gid, {:tab, 0})
      assert cid == l.character.id
    end

    test "part of a stack is split off", %{gid: gid, leader: l} do
      item = give(l, @stackable, 5, 6)
      Bank.deposit(ctx(l), gid, %{tab: 0, slot: nil, inventory_guid: item.id, count: 2})

      assert [%{slot: 0, quantity: 2}] = Guilds.bank_items(gid, 0)
      assert [%{quantity: 3}] = bag_items(l)
    end

    test "dropping on the same item merges up to the stack limit", %{gid: gid, leader: l} do
      {:ok, _} = Guilds.insert_bank_item(%{guild_id: gid, tab: 0, slot: 1, item_id: @stackable, quantity: 4, max_stack: 6})
      item = give(l, @stackable, 5, 6)

      Bank.deposit(ctx(l), gid, %{tab: 0, slot: 1, inventory_guid: item.id, count: 0})
      assert [%{slot: 1, quantity: 6}] = Guilds.bank_items(gid, 0)
      assert [%{quantity: 3}] = bag_items(l)
      assert [%{amount: 2}] = log(gid, {:tab, 0})
    end

    test "a different item in the slot, a bound item, a missing tab or permission", %{gid: gid, leader: l, member: m} do
      {:ok, _} = Guilds.insert_bank_item(%{guild_id: gid, tab: 0, slot: 1, item_id: @single, quantity: 1, max_stack: 1})
      item = give(l, @stackable, 1, 6)

      assert [%P.Result{result: c}] = Bank.deposit(ctx(l), gid, %{tab: 0, slot: 1, inventory_guid: item.id, count: 0})
      assert Result.atom(c) == :cannot_deposit_bank_item

      assert [%P.Result{result: c}] = Bank.deposit(ctx(l), gid, %{tab: 4, slot: 0, inventory_guid: item.id, count: 0})
      assert Result.atom(c) == :not_a_bank_tab

      mine = give(m, @stackable, 1, 6)
      assert [%P.Result{result: c}] = Bank.deposit(ctx(m), gid, %{tab: 0, slot: 0, inventory_guid: mine.id, count: 0})
      assert Result.atom(c) == :bank_tab_not_visible

      grant(gid, Permissions.put_tab(0, 0, %{visible: true, deposit: false, limit_id: 8}))
      assert [%P.Result{result: c}] = Bank.deposit(ctx(m), gid, %{tab: 0, slot: 0, inventory_guid: mine.id, count: 0})
      assert Result.atom(c) == :bank_tab_does_not_accept_deposits

      # nothing moved
      assert [%{quantity: 1}] = bag_items(m)
      assert length(Guilds.bank_items(gid, 0)) == 1

      assert [%P.Result{result: c}] = Bank.deposit(ctx(m), gid, %{tab: 0, slot: 0, inventory_guid: 424_242, count: 0})
      assert Result.atom(c) in [:no_bank_item_selected, :bank_tab_does_not_accept_deposits]
    end

    test "an item that isn't in the bags is not deposited twice", %{gid: gid, leader: l} do
      item = give(l, @single, 1)
      Bank.deposit(ctx(l), gid, %{tab: 0, slot: 0, inventory_guid: item.id, count: 0})
      assert [%P.Result{result: c}] = Bank.deposit(ctx(l), gid, %{tab: 0, slot: 1, inventory_guid: item.id, count: 0})
      assert Result.atom(c) == :no_bank_item_selected
      assert length(Guilds.bank_items(gid, 0)) == 1
    end
  end

  describe "withdraw" do
    setup %{gid: gid} do
      {:ok, row} = Guilds.insert_bank_item(%{guild_id: gid, tab: 0, slot: 2, item_id: @stackable, quantity: 5, max_stack: 6})
      {:ok, row: row}
    end

    test "to the bags, stackable items merge, logged and counted for the day", %{gid: gid, leader: l} do
      give(l, @stackable, 3, 6)
      packets = Bank.withdraw(ctx(l), gid, %{tab: 0, slot: 2, count: 4})

      assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.ServerItemStackCountUpdate{}, &1))
      assert [%{quantity: 1}] = Guilds.bank_items(gid, 0)
      assert bag_items(l) |> Enum.map(& &1.quantity) |> Enum.sum() == 7

      assert [%{type: 100_001, amount: 4}] = log(gid, {:tab, 0}) |> Enum.filter(&(&1.type == 100_001))
      member = Guilds.get_member(gid, l.character.id)
      assert member.tab_withdrawals |> Enum.at(0) == 1
      assert member.withdraw_day == Date.utc_today()
    end

    test "a rank's daily limit counts withdrawals", %{gid: gid, member: m} do
      # limit id 2 = 1 withdrawal a day
      grant(gid, Permissions.put_tab(0, 0, %{visible: true, deposit: true, limit_id: 2}))

      assert [%BezgelorProtocol.Packets.World.ServerItemAdd{}] = Bank.withdraw(ctx(m), gid, %{tab: 0, slot: 2, count: 2})
      assert [%P.Result{result: c}] = Bank.withdraw(ctx(m), gid, %{tab: 0, slot: 2, count: 1})
      assert Result.atom(c) == :bank_tab_withdraws_exceeded
      assert [%{quantity: 3}] = Guilds.bank_items(gid, 0)
    end

    test "limit id 1 can see but not withdraw", %{gid: gid, member: m} do
      grant(gid, Permissions.put_tab(0, 0, %{visible: true, deposit: true, limit_id: 1}))
      assert [%P.Result{result: c}] = Bank.withdraw(ctx(m), gid, %{tab: 0, slot: 2, count: 1})
      assert Result.atom(c) == :bank_tab_cannot_withdraw
    end

    test "yesterday's count is forgotten", %{gid: gid, member: m} do
      grant(gid, Permissions.put_tab(0, 0, %{visible: true, deposit: true, limit_id: 2}))
      yesterday = Date.add(Date.utc_today(), -1)
      Guilds.transaction(fn -> Guilds.save_member(gid, m.character.id, %{withdraw_day: yesterday, tab_withdrawals: [1, 0, 0, 0, 0, 0, 0, 0, 0, 0]}) end)
      assert [%BezgelorProtocol.Packets.World.ServerItemAdd{}] = Bank.withdraw(ctx(m), gid, %{tab: 0, slot: 2, count: 1})
    end

    test "a full bag keeps the item in the bank", %{gid: gid, leader: l} do
      for _ <- 1..16, do: give(l, @single, 1)
      assert [%P.Result{result: c}] = Bank.withdraw(ctx(l), gid, %{tab: 0, slot: 2, count: 1})
      assert Result.atom(c) == :cannot_withdraw_bank_item
      assert [%{quantity: 5}] = Guilds.bank_items(gid, 0)
      assert log(gid, {:tab, 0}) == []
    end

    test "an empty slot", %{gid: gid, leader: l} do
      assert [%P.Result{result: c}] = Bank.withdraw(ctx(l), gid, %{tab: 0, slot: 9, count: 1})
      assert Result.atom(c) == :no_bank_item_selected
    end

    test "a slot past the tab's last one", %{gid: gid, leader: l} do
      for slot <- [128, 0x8000_0000, 0xFFFF_FFFF] do
        assert [%P.Result{result: c}] =
                 Bank.withdraw(ctx(l), gid, %{tab: 0, slot: slot, count: 1})

        assert Result.atom(c) == :no_bank_item_selected
      end

      assert [%{slot: 2, quantity: 5}] = Guilds.bank_items(gid, 0)
    end

    test "the same item can only be taken once", %{gid: gid, leader: l} do
      assert [_ | _] = Bank.withdraw(ctx(l), gid, %{tab: 0, slot: 2, count: 0})
      assert [%P.Result{result: c}] = Bank.withdraw(ctx(l), gid, %{tab: 0, slot: 2, count: 0})
      assert Result.atom(c) == :no_bank_item_selected
      assert Guilds.bank_items(gid, 0) == []
    end
  end

  describe "an item's own state" do
    # Into the bank, to another slot there, and out again.
    defp through_the_bank(gid, l, item) do
      Bank.deposit(ctx(l), gid, %{tab: 0, slot: 2, inventory_guid: item.id, count: 0})
      assert [_] = Guilds.bank_items(gid, 0)
      Bank.move(ctx(l), gid, %{from: {0, 2}, to: {0, 5}, count: 0})
      [%P.BankTabInventory{items: [shown]}] = Bank.open_tab(ctx(l), gid, 100)
      Bank.withdraw(ctx(l), gid, %{tab: 0, slot: 5, count: 0})
      assert [taken] = bag_items(l)
      {shown, taken}
    end

    test "a crafted item keeps its circuit, runes and imbuements", %{gid: gid, leader: l} do
      {_shown, taken} = through_the_bank(gid, l, give_crafted(l))
      assert Map.take(taken, Map.keys(crafted_state())) == crafted_state()
    end

    # The slots of an item nobody engraved are drawn from its row's id, and the bank gives it another row.
    test "an item nobody engraved keeps the rune slots it had", %{gid: gid, leader: l} do
      item = give(l, 81_698, 1)
      slots = Runecrafting.state(item, item.runes).slots
      assert length(slots) == 4

      {_shown, taken} = through_the_bank(gid, l, item)
      assert Runecrafting.state(taken, taken.runes).slots == slots
    end

    # Item2 61610, a chest piece whose level belongs to the copy.
    test "an item with a level of its own keeps it, and its rune slots", %{gid: gid, leader: l} do
      {:ok, own} = BezgelorData.ScaledItems.at_level(61_610, 65)
      item = l |> give(61_610, 1) |> Ecto.Changeset.change(own) |> BezgelorDb.Repo.update!()
      slots = Runecrafting.state(item, item.runes).slots

      {_shown, taken} = through_the_bank(gid, l, item)
      assert Map.take(taken, Map.keys(own)) == own
      assert Runecrafting.state(taken, taken.runes).slots == slots
    end

    test "the bank shows the item as the bags do", %{gid: gid, leader: l} do
      item = give_crafted(l)
      {shown, _taken} = through_the_bank(gid, l, item)

      fields = [
        :random_circuit_data,
        :random_glyph_data,
        :core_item_id,
        :microchips,
        :glyphs,
        :effective_item_level
      ]

      assert Map.take(shown, fields) == item |> NetworkItem.from_db() |> Map.take(fields)
    end
  end

  describe "moving inside the bank" do
    test "into an empty slot, splitting, merging and swapping", %{gid: gid, leader: l} do
      {:ok, _} = Guilds.insert_bank_item(%{guild_id: gid, tab: 0, slot: 0, item_id: @stackable, quantity: 5, max_stack: 6})
      {:ok, _} = Guilds.insert_bank_item(%{guild_id: gid, tab: 0, slot: 1, item_id: @single, quantity: 1, max_stack: 1})

      slots = fn tab -> Guilds.bank_items(gid, tab) |> Enum.map(&{&1.slot, &1.item_id, &1.quantity}) end

      assert [] = Bank.move(ctx(l), gid, %{from: {0, 0}, to: {0, 7}, count: 2})
      assert slots.(0) == [{0, @stackable, 3}, {1, @single, 1}, {7, @stackable, 2}]

      Bank.move(ctx(l), gid, %{from: {0, 7}, to: {0, 0}, count: 0})
      assert slots.(0) == [{0, @stackable, 5}, {1, @single, 1}]

      Bank.move(ctx(l), gid, %{from: {0, 0}, to: {0, 1}, count: 0})
      assert slots.(0) == [{0, @single, 1}, {1, @stackable, 5}]

      Bank.move(ctx(l), gid, %{from: {0, 1}, to: {1, 3}, count: 0})
      assert slots.(1) == [{3, @stackable, 5}]
      # moves are not logged
      assert log(gid, {:tab, 0}) == []
    end

    test "a different item can't take a partial stack's place, nor a rank without rights move", %{gid: gid, leader: l, member: m} do
      {:ok, _} = Guilds.insert_bank_item(%{guild_id: gid, tab: 0, slot: 0, item_id: @stackable, quantity: 5, max_stack: 6})
      {:ok, _} = Guilds.insert_bank_item(%{guild_id: gid, tab: 0, slot: 1, item_id: @single, quantity: 1, max_stack: 1})
      assert [%P.Result{result: c}] = Bank.move(ctx(l), gid, %{from: {0, 0}, to: {0, 1}, count: 2})
      assert Result.atom(c) == :cannot_deposit_bank_item

      grant(gid, Permissions.put_tab(0, 0, %{visible: true, deposit: false, limit_id: 1}))
      assert [%P.Result{result: c}] = Bank.move(ctx(m), gid, %{from: {0, 0}, to: {0, 5}, count: 0})
      assert Result.atom(c) == :bank_tab_does_not_accept_deposits
    end

    test "viewers are sent the changes", %{gid: gid, leader: l} do
      {:ok, _} = Guilds.insert_bank_item(%{guild_id: gid, tab: 0, slot: 0, item_id: @single, quantity: 1, max_stack: 1})
      Bank.move(ctx(l), gid, %{from: {0, 0}, to: {0, 4}, count: 0})
      Manager.sync()
      [row] = Guilds.bank_items(gid, 0)
      assert row.slot == 4
      assert GuildBankItem.guid(row) > 1_000_000_000_000
    end
  end

  describe "swapping two items" do
    for {name, from, to} <- [
          {"inside one tab", {0, 0}, {0, 3}},
          {"between two tabs, the same slot number", {0, 0}, {1, 0}},
          {"between two tabs, the same slot number, the other way", {1, 5}, {0, 5}},
          {"between two tabs, different slot numbers", {0, 0}, {1, 3}}
        ] do
      @tag from: from, to: to
      test "both items are there afterwards, with all they had: #{name}",
           %{gid: gid, leader: l} = c do
        first = put_worn(gid, c.from, @stackable, 5, 6, 1)
        second = put_worn(gid, c.to, @single, 1, 1, 2)
        swap = %{from: c.from, to: c.to, count: 0}

        assert [] = Bank.move(ctx(l), gid, swap)
        assert rows(gid) == Enum.sort([at(first, c.to), at(second, c.from)])
        assert shown(gid, l) == Enum.sort([{c.to, first.id}, {c.from, second.id}])

        # and back again
        assert [] = Bank.move(ctx(l), gid, swap)
        assert rows(gid) == Enum.sort([at(first, c.from), at(second, c.to)])
        assert shown(gid, l) == Enum.sort([{c.from, first.id}, {c.to, second.id}])
      end
    end

    # An item worn and marked in its own way (`n`), so that a mixed-up row shows.
    defp put_worn(gid, {tab, slot}, item_id, quantity, max_stack, n) do
      {:ok, row} =
        Guilds.insert_bank_item(%{
          guild_id: gid,
          tab: tab,
          slot: slot,
          item_id: item_id,
          quantity: quantity,
          max_stack: max_stack,
          durability: 10 + n,
          max_durability: 90 + n,
          charges: n,
          random_seed: 4_000 + n,
          enchant_id: 500 + n,
          gem_ids: [600 + n, 700 + n]
        })

      row
    end

    # Every bank row with all its columns.
    defp rows(gid), do: gid |> Guilds.all_bank_items() |> Enum.map(&columns/1) |> Enum.sort()
    defp at(row, {tab, slot}), do: columns(%{row | tab: tab, slot: slot})
    defp columns(row), do: row |> Map.from_struct() |> Map.delete(:__meta__)

    # What the bank window shows in the two tabs.
    defp shown(gid, p) do
      Enum.sort(
        for tab <- 0..1,
            %P.BankTabInventory{items: items} <- Bank.open_tab(ctx(p), gid, 100 + tab),
            item <- items,
            do: {{item.location - 100, item.bag_index}, GuildBankItem.id_of(item.guid)}
      )
    end
  end

  describe "moving to another tab" do
    # Limit ids: 1 = none, 2 = one a day, 4 = five a day, 8 = unlimited.
    defp two_tabs(gid, first, second) do
      full = %{visible: true, deposit: true, limit_id: 8}

      grant(
        gid,
        0
        |> Permissions.put_tab(0, Map.merge(full, first))
        |> Permissions.put_tab(1, Map.merge(full, second))
      )
    end

    defp put_item(gid, tab, slot, item_id, quantity, max_stack) do
      {:ok, _} =
        Guilds.insert_bank_item(%{
          guild_id: gid,
          tab: tab,
          slot: slot,
          item_id: item_id,
          quantity: quantity,
          max_stack: max_stack
        })
    end

    defp in_tab(gid, tab),
      do: gid |> Guilds.bank_items(tab) |> Enum.map(&{&1.slot, &1.item_id, &1.quantity})

    defp counted(gid, p),
      do: Enum.take(Guilds.get_member(gid, p.character.id).tab_withdrawals ++ [0, 0], 2)

    defp refusal([%P.Result{result: c}]), do: Result.atom(c)

    test "a whole stack, a part and a merge are one withdrawal each of the tab they leave", %{
      gid: gid,
      member: m
    } do
      two_tabs(gid, %{limit_id: 4}, %{})
      put_item(gid, 0, 0, @stackable, 5, 6)
      put_item(gid, 0, 1, @single, 1, 1)

      assert [] = Bank.move(ctx(m), gid, %{from: {0, 1}, to: {1, 9}, count: 0})
      assert counted(gid, m) == [1, 0]
      assert [] = Bank.move(ctx(m), gid, %{from: {0, 0}, to: {1, 0}, count: 2})
      assert counted(gid, m) == [2, 0]
      assert [] = Bank.move(ctx(m), gid, %{from: {0, 0}, to: {1, 0}, count: 0})
      assert counted(gid, m) == [3, 0]

      assert in_tab(gid, 0) == []
      assert in_tab(gid, 1) == [{0, @stackable, 5}, {9, @single, 1}]
      assert Guilds.get_member(gid, m.character.id).withdraw_day == Date.utc_today()
    end

    test "moves and withdrawals share the day's number", %{gid: gid, member: m} do
      two_tabs(gid, %{limit_id: 2}, %{})
      put_item(gid, 0, 0, @stackable, 5, 6)

      assert [] = Bank.move(ctx(m), gid, %{from: {0, 0}, to: {1, 0}, count: 1})

      assert refusal(Bank.move(ctx(m), gid, %{from: {0, 0}, to: {1, 1}, count: 1})) ==
               :bank_tab_withdraws_exceeded

      assert refusal(Bank.withdraw(ctx(m), gid, %{tab: 0, slot: 0, count: 1})) ==
               :bank_tab_withdraws_exceeded

      # the refused ones changed nothing
      assert in_tab(gid, 0) == [{0, @stackable, 4}]
      assert in_tab(gid, 1) == [{0, @stackable, 1}]
      assert counted(gid, m) == [1, 0]
    end

    test "inside one tab nothing is counted, also when the day's number is used up", %{
      gid: gid,
      member: m
    } do
      two_tabs(gid, %{limit_id: 2}, %{})
      put_item(gid, 0, 0, @stackable, 5, 6)
      put_item(gid, 0, 1, @single, 1, 1)
      assert [_ | _] = Bank.withdraw(ctx(m), gid, %{tab: 0, slot: 0, count: 1})

      assert [] = Bank.move(ctx(m), gid, %{from: {0, 0}, to: {0, 5}, count: 0})
      assert [] = Bank.move(ctx(m), gid, %{from: {0, 5}, to: {0, 1}, count: 0})
      assert in_tab(gid, 0) == [{1, @stackable, 4}, {5, @single, 1}]
      assert counted(gid, m) == [1, 0]
    end

    test "a swap between two tabs is one withdrawal in each", %{gid: gid, member: m} do
      two_tabs(gid, %{limit_id: 2}, %{limit_id: 4})
      put_item(gid, 0, 0, @stackable, 5, 6)
      put_item(gid, 1, 0, @single, 1, 1)

      assert [] = Bank.move(ctx(m), gid, %{from: {1, 0}, to: {0, 0}, count: 0})
      assert in_tab(gid, 0) == [{0, @single, 1}]
      assert in_tab(gid, 1) == [{0, @stackable, 5}]
      assert counted(gid, m) == [1, 1]

      # the first tab's number is used up
      assert refusal(Bank.move(ctx(m), gid, %{from: {1, 0}, to: {0, 0}, count: 0})) ==
               :bank_tab_withdraws_exceeded

      assert in_tab(gid, 0) == [{0, @single, 1}]
      assert counted(gid, m) == [1, 1]
    end

    test "a swap needs both rights in both tabs", %{gid: gid, member: m} do
      put_item(gid, 0, 0, @stackable, 5, 6)
      put_item(gid, 1, 0, @single, 1, 1)
      swap = fn -> refusal(Bank.move(ctx(m), gid, %{from: {1, 0}, to: {0, 0}, count: 0})) end

      two_tabs(gid, %{limit_id: 1}, %{})
      assert swap.() == :bank_tab_cannot_withdraw
      two_tabs(gid, %{}, %{deposit: false})
      assert swap.() == :bank_tab_does_not_accept_deposits
      two_tabs(gid, %{deposit: false}, %{})
      assert swap.() == :bank_tab_does_not_accept_deposits

      assert in_tab(gid, 0) == [{0, @stackable, 5}]
      assert in_tab(gid, 1) == [{0, @single, 1}]
    end

    test "a tab without withdrawals gives nothing to another", %{gid: gid, member: m} do
      two_tabs(gid, %{limit_id: 1}, %{})
      put_item(gid, 0, 0, @single, 1, 1)

      assert refusal(Bank.move(ctx(m), gid, %{from: {0, 0}, to: {1, 0}, count: 0})) ==
               :bank_tab_cannot_withdraw

      assert in_tab(gid, 0) == [{0, @single, 1}]
    end

    test "a rank without a limit is counted and never refused", %{gid: gid, leader: l} do
      for slot <- 0..2, do: put_item(gid, 0, slot, @single, 1, 1)

      for slot <- 0..2,
          do: assert([] = Bank.move(ctx(l), gid, %{from: {0, slot}, to: {1, slot}, count: 0}))

      assert counted(gid, l) == [3, 0]
    end

    test "each tab counts its own number, a small one and a large one", %{gid: gid, member: m} do
      two_tabs(gid, %{limit_id: 2}, %{limit_id: 4})
      for slot <- 0..1, do: put_item(gid, 0, slot, @single, 1, 1)
      for slot <- 0..5, do: put_item(gid, 1, slot, @single, 1, 1)
      move = fn from, to -> Bank.move(ctx(m), gid, %{from: from, to: to, count: 0}) end

      assert [] = move.({0, 0}, {1, 20})
      assert refusal(move.({0, 1}, {1, 21})) == :bank_tab_withdraws_exceeded
      assert counted(gid, m) == [1, 0]

      # the second tab's five are all there, and using them gives the first tab nothing back
      for slot <- 0..4, do: assert([] = move.({1, slot}, {0, 30 + slot}))
      assert refusal(move.({1, 5}, {0, 35})) == :bank_tab_withdraws_exceeded
      assert refusal(move.({0, 1}, {1, 21})) == :bank_tab_withdraws_exceeded
      assert counted(gid, m) == [1, 5]
    end

    test "the mover's client is told the day's new count", %{gid: gid, member: m} do
      two_tabs(gid, %{limit_id: 4}, %{limit_id: 4})
      put_item(gid, 0, 0, @stackable, 5, 6)
      put_item(gid, 1, 0, @single, 1, 1)
      Manager.reload()
      Manager.login(m.character, SocialCase.connection(:mover))
      Manager.sync()
      _login = SocialCase.packets(:mover)

      told = fn tabs ->
        Manager.sync()
        payload = SocialCase.expect(:mover, :server_guild_bank_withdraw)
        withdraw = %{money: 0, repair: 0, tabs: tabs ++ List.duplicate(0, 8)}
        assert payload == Social.encode(%P.BankWithdraw{id: gid, withdraw: withdraw})
      end

      Bank.move(ctx(m), gid, %{from: {0, 0}, to: {1, 5}, count: 1})
      told.([1, 0])
      Bank.move(ctx(m), gid, %{from: {0, 0}, to: {1, 0}, count: 0})
      told.([2, 1])

      # inside one tab nothing is counted, so there is nothing to tell
      Bank.move(ctx(m), gid, %{from: {0, 0}, to: {0, 7}, count: 0})
      Manager.sync()
      refute SocialCase.received?(:mover, :server_guild_bank_withdraw)
      Manager.logout(m.character.id)
      Manager.sync()
    end

    test "yesterday's count is forgotten", %{gid: gid, member: m} do
      two_tabs(gid, %{limit_id: 2}, %{limit_id: 2})
      for slot <- 0..1, do: put_item(gid, 0, slot, @single, 1, 1)
      count_so_far(gid, m, [1, 1], Date.add(Date.utc_today(), -1))

      assert [] = Bank.move(ctx(m), gid, %{from: {0, 0}, to: {1, 0}, count: 0})
      assert counted(gid, m) == [1, 0]
      assert Guilds.get_member(gid, m.character.id).withdraw_day == Date.utc_today()

      assert refusal(Bank.move(ctx(m), gid, %{from: {0, 1}, to: {1, 1}, count: 0})) ==
               :bank_tab_withdraws_exceeded
    end

    test "a swap refused for the second tab leaves the first tab's count as it was", %{
      gid: gid,
      member: m
    } do
      two_tabs(gid, %{limit_id: 3}, %{limit_id: 2})
      put_item(gid, 0, 0, @stackable, 5, 6)
      put_item(gid, 1, 0, @single, 1, 1)
      count_so_far(gid, m, [1, 1])

      assert refusal(Bank.move(ctx(m), gid, %{from: {0, 0}, to: {1, 0}, count: 0})) ==
               :bank_tab_withdraws_exceeded

      assert counted(gid, m) == [1, 1]

      # so the first tab's second withdrawal of the day is still there
      assert [] = Bank.move(ctx(m), gid, %{from: {0, 0}, to: {1, 1}, count: 0})
      assert counted(gid, m) == [2, 1]
    end

    # What the first and the second tab allow, the day's counts so far, the move, and the refusal. The bank holds:
    # tab 0: a stack of 5 of 6 in slot 0, a full one in slot 1; tab 1: a single item in slot 0, a full stack in slot 1.
    @refused [
      {"the target tab takes no deposits", %{}, %{deposit: false}, [0, 0], {0, 0}, {1, 9}, 0,
       :bank_tab_does_not_accept_deposits},
      {"the source tab gives nothing", %{limit_id: 1}, %{}, [0, 0], {0, 0}, {1, 9}, 0,
       :bank_tab_cannot_withdraw},
      {"the day's number is used up", %{limit_id: 2}, %{}, [1, 0], {0, 0}, {1, 9}, 0,
       :bank_tab_withdraws_exceeded},
      {"a part, the day's number used up", %{limit_id: 2}, %{}, [1, 0], {0, 0}, {1, 9}, 2,
       :bank_tab_withdraws_exceeded},
      {"a merge, the day's number used up", %{}, %{limit_id: 2}, [0, 1], {1, 1}, {0, 0}, 0,
       :bank_tab_withdraws_exceeded},
      {"a swap, the source tab takes no deposits", %{deposit: false}, %{}, [0, 0], {0, 0}, {1, 0},
       0, :bank_tab_does_not_accept_deposits},
      {"a swap, the other tab gives nothing", %{}, %{limit_id: 1}, [0, 0], {0, 0}, {1, 0}, 0,
       :bank_tab_cannot_withdraw},
      {"a swap, the other tab's number is used up", %{}, %{limit_id: 2}, [0, 1], {0, 0}, {1, 0},
       0, :bank_tab_withdraws_exceeded},
      {"a part onto another item", %{}, %{}, [0, 0], {0, 0}, {1, 0}, 2,
       :cannot_deposit_bank_item},
      {"a part onto a full stack", %{}, %{}, [0, 0], {0, 0}, {1, 1}, 2,
       :cannot_deposit_bank_item},
      {"an empty slot", %{}, %{}, [0, 0], {0, 9}, {1, 9}, 0, :no_bank_item_selected},
      {"from past the last slot", %{}, %{}, [0, 0], {0, 128}, {1, 9}, 0, :no_bank_item_selected},
      {"from the highest slot the client can name", %{}, %{}, [0, 0], {0, 0xFFFF_FFFF}, {1, 9}, 0,
       :no_bank_item_selected},
      {"onto itself", %{}, %{}, [0, 0], {0, 0}, {0, 0}, 0, :no_bank_item_selected},
      {"past the last slot", %{}, %{}, [0, 0], {0, 0}, {1, 128}, 0, :cannot_deposit_bank_item},
      {"before the first slot", %{}, %{}, [0, 0], {0, 0}, {1, -1}, 0, :cannot_deposit_bank_item},
      {"to a tab nobody bought", %{}, %{}, [0, 0], {0, 0}, {2, 0}, 0, :not_a_bank_tab},
      {"from a tab nobody bought", %{}, %{}, [0, 0], {2, 0}, {0, 9}, 0, :not_a_bank_tab},
      {"to a tab the rank can't see", %{}, %{visible: false}, [0, 0], {0, 0}, {1, 9}, 0,
       :bank_tab_not_visible},
      {"from a tab the rank can't see", %{visible: false}, %{}, [0, 0], {0, 0}, {1, 9}, 0,
       :bank_tab_not_visible},
      {"inside a tab without a right to it", %{deposit: false, limit_id: 1}, %{}, [0, 0], {0, 0},
       {0, 9}, 0, :bank_tab_does_not_accept_deposits}
    ]

    for {name, first, second, used, from, to, count, reason} <- @refused do
      @tag first: first, second: second, used: used
      @tag move: %{from: from, to: to, count: count}, reason: reason
      test "refused, and every row stays as it was: #{name}", %{gid: gid, member: m} = c do
        fill_bank(gid)
        two_tabs(gid, c.first, c.second)
        count_so_far(gid, m, c.used)
        before = everything(gid, m)

        assert refusal(Bank.move(ctx(m), gid, c.move)) == c.reason
        assert everything(gid, m) == before
      end
    end

    test "refused, and every row stays as it was: somebody outside the guild, no such guild, a circle",
         %{gid: gid, member: m, leader: l} do
      fill_bank(gid)
      before = everything(gid, m)
      move = %{from: {0, 0}, to: {1, 9}, count: 0}

      {:ok, circle} =
        Guilds.create(%{
          type: 2,
          name: "Circle",
          leader_id: l.character.id,
          ranks: Permissions.default_ranks(2, "Boss", "Officer", "Grunt"),
          data: %{}
        })

      outsider = player("Other", faction_id: 166, level: 20)
      assert refusal(Bank.move(ctx(outsider), gid, move)) == :not_in_that_guild
      assert refusal(Bank.move(ctx(l), circle.id + 1_000_000, move)) == :not_a_guild
      assert refusal(Bank.move(ctx(l), circle.id, move)) == :no_bank
      assert everything(gid, m) == before
    end

    defp fill_bank(gid) do
      put_worn(gid, {0, 0}, @stackable, 5, 6, 1)
      put_worn(gid, {0, 1}, @stackable, 6, 6, 2)
      put_worn(gid, {1, 0}, @single, 1, 1, 3)
      put_worn(gid, {1, 1}, @stackable, 6, 6, 4)
    end

    # Every bank row with all its columns, the member's counters and the logs of both tabs.
    defp everything(gid, p) do
      member = Guilds.get_member(gid, p.character.id)

      {rows(gid),
       Map.take(member, [:withdraw_day, :money_withdrawn, :repair_money, :tab_withdrawals]),
       log(gid, {:tab, 0}) ++ log(gid, {:tab, 1})}
    end

    defp count_so_far(gid, p, tabs, day \\ Date.utc_today()) do
      {:ok, :ok} =
        Guilds.transaction(fn ->
          Guilds.save_member(gid, p.character.id, %{withdraw_day: day, tab_withdrawals: tabs})
        end)
    end
  end

  describe "credits" do
    test "a deposit takes the character's credits into the bank and is logged", %{gid: gid, leader: l} do
      before = credits(l)
      assert [%BezgelorProtocol.Packets.World.ServerCombatReward{new_value: balance}] = Bank.money(ctx(l), gid, -25_000)
      assert balance == before - 25_000
      assert credits(l) == before - 25_000
      assert Guilds.get(gid).data.money == 25_000
      assert [%{type: 1000, amount: 25_000}] = log(gid, :money)
    end

    test "a deposit beyond the purse changes nothing", %{gid: gid, leader: l} do
      assert [%P.Result{result: c}] = Bank.money(ctx(l), gid, -5_000_000)
      assert Result.atom(c) == :insufficient_money_on_character
      assert Guilds.get(gid).data.money == 0
    end

    test "a withdrawal respects the rank's daily limit and the bank's balance", %{gid: gid, leader: l, member: m} do
      Bank.money(ctx(l), gid, -100_000)
      # the member rank can't take any
      assert [%P.Result{result: c}] = Bank.money(ctx(m), gid, 1_000)
      assert Result.atom(c) == :exceeded_money_withdraw_limit_today

      grant(gid, 0, %{money_withdrawal_limit: 30_000})
      assert [%BezgelorProtocol.Packets.World.ServerCombatReward{}] = Bank.money(ctx(m), gid, 20_000)
      assert [%P.Result{result: c}] = Bank.money(ctx(m), gid, 20_000)
      assert Result.atom(c) == :exceeded_money_withdraw_limit_today
      assert [%BezgelorProtocol.Packets.World.ServerCombatReward{}] = Bank.money(ctx(m), gid, 10_000)
      assert Guilds.get(gid).data.money == 70_000

      # the leader is unlimited but the bank can't go below zero
      assert [%P.Result{result: c}] = Bank.money(ctx(l), gid, 80_000)
      assert Result.atom(c) == :insufficient_money_in_guild
      assert [%{type: 1001}, %{type: 1001}, %{type: 1000}] = log(gid, :money)
    end

    test "zero is nothing", %{gid: gid, leader: l} do
      assert Bank.money(ctx(l), gid, 0) == []
    end
  end

  describe "repairs paid by the guild" do
    test "the repair limit and the bank's credits decide", %{gid: gid, leader: l, member: m} do
      Bank.money(ctx(l), gid, -50_000)
      assert {:error, :exceeded_money_withdraw_limit_today} = Bank.pay_repair(ctx(m), gid, 100)

      grant(gid, 0, %{repair_limit: 1_000})
      assert :ok = Bank.pay_repair(ctx(m), gid, 600)
      assert {:error, :exceeded_money_withdraw_limit_today} = Bank.pay_repair(ctx(m), gid, 600)
      assert :ok = Bank.pay_repair(ctx(m), gid, 400)
      assert Guilds.get(gid).data.money == 49_000

      assert {:error, :insufficient_money_in_guild} = Bank.pay_repair(ctx(l), gid, 60_000)
      assert [%{type: 2000, amount: 400}, %{amount: 600}] = log(gid, :repair)
      assert Guilds.get_member(gid, m.character.id).repair_money == 1_000
    end
  end

  describe "game master" do
    test "gives items and credits, and takes them", %{gid: gid} do
      assert :ok = Bank.admin(gid, {:give, 0, @stackable, 8}, "gm")
      assert [%{quantity: 6}, %{quantity: 2}] = Guilds.bank_items(gid, 0)
      assert :ok = Bank.admin(gid, {:money, 5_000}, "gm")
      assert Guilds.get(gid).data.money == 5_000
      assert {:error, :insufficient_money_in_guild} = Bank.admin(gid, {:money, -6_000}, "gm")

      [first | _] = Guilds.bank_items(gid, 0)
      assert :ok = Bank.admin(gid, {:take, first.id}, "gm")
      assert length(Guilds.bank_items(gid, 0)) == 1

      assert {:error, :not_a_bank_tab} = Bank.admin(gid, {:give, 4, @single, 1}, "gm")
      assert {:error, :unknown_item} = Bank.admin(gid, {:give, 0, 999_999_999, 1}, "gm")
      assert {:error, :not_found} = Bank.admin(gid, {:take, 999_999}, "gm")
    end
  end

  test "a circle has no bank", %{leader: l} do
    {:ok, circle} =
      Guilds.create(%{
        type: 2,
        name: "Circle",
        leader_id: l.character.id,
        ranks: Permissions.default_ranks(2, "Boss", "Officer", "Grunt"),
        data: %{}
      })

    assert [%P.Result{result: c}] = Bank.money(ctx(l), circle.id, -100)
    assert Result.atom(c) == :no_bank
  end

end
