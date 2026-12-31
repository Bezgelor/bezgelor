defmodule BezgelorWorld.Account.MultiClaimVendorTest do
  @moduledoc """
  Nobody pays for an item that can be claimed again (GitHub #2978, our own choice): a Multi-Claim account
  item stays when it is taken, so whatever its item fetched could be fetched for ever. That is so for the
  ones the server hands out, the ones a player can pass on to a friend, and the ones the seller's own account
  still holds. The items under test
  come from the client's rows (AccountItem flags bit 1 and item2Id) and the store's file, the prices from
  `Vendor.sell_price/1`, which the rule leaves alone.
  """
  use BezgelorDb.DataCase

  @moduletag :capture_log

  import Bitwise

  alias BezgelorCore.HotLoad
  alias BezgelorData.{Derived, Store}
  alias BezgelorDb.{AccountCurrencies, AccountItems}
  alias BezgelorDb.Inventory, as: Db
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Account.Items
  alias BezgelorWorld.Crafting.Salvage
  alias BezgelorWorld.Rewards.Tracks

  alias BezgelorWorld.Handler.{
    TradeskillHandler,
    VendorBuybackHandler,
    VendorSellHandler,
    VendorSellJunkHandler
  }

  alias BezgelorWorld.{Inventory, Storefront, Vendor, VendorStand}

  # Supply Officer Mazzu, multiplier 1.0; Item2Location of the bags; GenericError Vendor_IWontBuyThat
  @vendor 24_491
  @bags 1
  @wont_buy 0x17
  @junk 94
  # Item2Type of a hoverboard
  @hoverboard 367
  @gold 100_000
  # Cosmic Reward Points of the highest tier an account item asks for
  @every_tier 1_200_000

  setup do
    {account, character} = account_with_character()
    {:ok, _} = Db.modify_currency(character.id, :gold, @gold)

    session = %{
      character_id: character.id,
      character: character,
      account_id: account.id,
      in_world: true,
      entity_guid: 1
    }

    ctx = %{account_id: account.id, character_id: character.id, character: character}
    {_shop, state} = VendorStand.open(%{session_data: session}, @vendor)
    {:ok, account: account, cid: character.id, ctx: ctx, state: state}
  end

  # -- the client's rows ---------------------------------------------------------------

  defp rows,
    do:
      for(
        r <- Store.list(:account_items),
        r.item2Id > 0,
        match?({:ok, _}, Store.get(:items, r.item2Id)),
        do: r
      )

  defp multi_rows, do: Enum.filter(rows(), &((&1.flags &&& 2) != 0))
  defp multi_ids, do: multi_rows() |> Enum.map(& &1.item2Id) |> Enum.uniq()
  defp item(id), do: Store.get(:items, id) |> elem(1)
  defp price(id), do: for({type, n} <- Vendor.sell_price(id), type != 0 and n > 0, do: {type, n})
  defp pays?(id), do: price(id) != []

  # The Multi-Claim rows the server hands out: the live store (the tests run on the designed one), the login
  # calendar, the reward tracks and the chests, by AccountItem id
  defp handed_out_rows do
    file = Path.join(:code.priv_dir(:bezgelor_data), "data/store_catalog.json")
    catalog = file |> File.read!() |> Jason.decode!()
    sold = for g <- catalog["groups"], o <- g["offers"], [id, _n] <- o["items"], do: id
    chests = for c <- Store.list(:decor_chests), id <- c.account_items, do: id
    ids = MapSet.union(MapSet.new(sold ++ chests), Storefront.Catalog.reward_only())
    Enum.filter(multi_rows(), &(&1.id in ids))
  end

  # The items with a price: of the rows handed out, and the rows (one an item) of nobody's any more. The store
  # sold those until it had retail's catalog, so an account may still hold one.
  defp refused_ids,
    do: handed_out_rows() |> Enum.map(& &1.item2Id) |> Enum.uniq() |> Enum.filter(&pays?/1)

  defp old_rows do
    given = MapSet.new(handed_out_rows(), & &1.item2Id)

    multi_rows()
    |> Enum.uniq_by(& &1.item2Id)
    |> Enum.filter(&(&1.item2Id not in given and pays?(&1.item2Id)))
  end

  # Those a player can pass on (Item2 bindFlags bit 3: bound when picked up), junk aside, and the others
  defp passed_on_rows,
    do:
      Enum.filter(
        old_rows(),
        &((item(&1.item2Id).bind_flags &&& 8) == 0 and item(&1.item2Id).category_id != @junk)
      )

  defp kept_rows, do: old_rows() -- passed_on_rows()

  defp junk_rows, do: Enum.filter(old_rows(), &(item(&1.item2Id).category_id == @junk))

  # -- helpers -------------------------------------------------------------------------

  defp gold(cid), do: Db.get_currency(cid, :gold)
  defp count(cid, id), do: Inventory.item_count(Inventory.load(cid), id)

  defp give(cid, id, n \\ 1) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(id, n, :admin)
    {:ok, _} = Inventory.commit(model)
    find(cid, id)
  end

  defp find(cid, id),
    do: cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == id))

  defp destroy(cid, id) do
    held = find(cid, id)

    {:ok, model} =
      cid |> Inventory.load() |> Inventory.delete({held.location, held.index}, :no_reason)

    {:ok, _} = Inventory.commit(model)
  end

  defp sell(state, held, n) do
    PacketWriter.new()
    |> PacketWriter.write_bits(@bags, 9)
    |> PacketWriter.write_uint32(held.index)
    |> PacketWriter.write_uint32(n)
    |> PacketWriter.to_binary()
    |> VendorSellHandler.handle(state)
    |> packets()
  end

  defp packets({:reply_multi_world_encrypted, packets, _state}), do: packets
  defp packets({:ok, _state}), do: []

  defp refused, do: [{:server_generic_error, <<@wont_buy>>}]

  # -- vendors -------------------------------------------------------------------------

  test "take, sell and take again: every Multi-Claim item the server hands out pays nothing and is kept",
       ctx do
    paying = Enum.filter(handed_out_rows(), &pays?(&1.item2Id))
    assert paying != []

    # The Cosmic Rewards' items ask for the points of their tier (prerequisite type 270): the account has them all.
    {:ok, _} = AccountCurrencies.add(ctx.account.id, Tracks.loyalty_currency(), @every_tier, "test")

    for row <- paying do
      {:ok, stored} = AccountItems.add(ctx.account.id, row.id)

      for _again <- 1..2 do
        {_packets, effects} = Items.take(ctx.ctx, stored.id)
        assert {:redeemed, row.item2Id} in effects, "account item #{row.id} refused"

        assert sell(ctx.state, find(ctx.cid, row.item2Id), 1) == refused(),
               "item #{row.item2Id} sold"

        assert count(ctx.cid, row.item2Id) == 1
        assert gold(ctx.cid) == @gold
        assert Vendor.session().buyback == []
        destroy(ctx.cid, row.item2Id)
      end

      assert [_] = AccountItems.list(ctx.account.id)
      AccountItems.take(ctx.account.id, stored.id)
    end
  end

  test "an item the server hands out never pays, however it was got", ctx do
    assert refused_ids() != []

    for id <- refused_ids() do
      assert sell(ctx.state, give(ctx.cid, id), 1) == refused(), "item #{id} sold"
      destroy(ctx.cid, id)
    end

    assert gold(ctx.cid) == @gold
    assert Vendor.session().buyback == []
  end

  test "an old store item still in the account inventory: claimed, refused, claimed again", ctx do
    assert old_rows() != []
    # The account's other character, with a vendor of its own
    other =
      create_character!(ctx.account.id, %{name: "Other#{System.unique_integer([:positive])}"})

    other_state =
      update_in(
        ctx.state,
        [:session_data],
        &%{&1 | character_id: other.id, character: other}
      )

    ctx50 = %{ctx.ctx | character: %{ctx.ctx.character | level: 50}}
    prereq = Items.results().prereq

    claimed =
      for row <- old_rows(), reduce: 0 do
        claimed ->
          id = row.item2Id
          {:ok, stored} = AccountItems.add(ctx.account.id, row.id)

          takes =
            for _again <- 1..2 do
              {packets, effects} = Items.take(ctx50, stored.id)

              # A row whose own condition this character lacks (a pet it must know) is given by hand
              if {:redeemed, id} not in effects do
                assert [%{result: ^prereq}] = packets
                give(ctx.cid, id)
              end

              assert sell(ctx.state, find(ctx.cid, id), 1) == refused(), "item #{id} sold"
              assert count(ctx.cid, id) == 1
              destroy(ctx.cid, id)
              {:redeemed, id} in effects
            end

          assert sell(other_state, give(other.id, id), 1) == refused(),
                 "item #{id} sold by the other character"

          destroy(other.id, id)
          AccountItems.take(ctx.account.id, stored.id)
          if Enum.all?(takes), do: claimed + 1, else: claimed
      end

    assert claimed >= length(old_rows()) - 1

    assert gold(ctx.cid) == @gold
    assert gold(other.id) == 0
    assert Vendor.session().buyback == []
  end

  test "an old store item that can be passed on never pays, so a friend can't sell it either",
       ctx do
    assert passed_on_rows() != []

    for %{item2Id: id} <- passed_on_rows() do
      assert BezgelorWorld.Trade.Rules.tradable(%{item_id: id, bound: false}) == :ok
      assert sell(ctx.state, give(ctx.cid, id), 1) == refused(), "item #{id} sold"
      destroy(ctx.cid, id)
    end

    assert gold(ctx.cid) == @gold
  end

  test "with no account item it is sold for its price and bought back, a hoverboard too", ctx do
    # Another account's row doesn't count, nor does this account's row of another item
    {stranger, _} = account_with_character()
    {:ok, _} = AccountItems.add(ctx.account.id, hd(handed_out_rows()).id)
    assert Enum.any?(kept_rows(), &(item(&1.item2Id).type_id == @hoverboard))

    for row <- kept_rows() do
      id = row.item2Id
      {:ok, _} = AccountItems.add(stranger.id, row.id)
      [{1, each}] = price(id)
      sell(ctx.state, give(ctx.cid, id), 1)
      assert count(ctx.cid, id) == 0, "item #{id} was not sold"
      assert gold(ctx.cid) == @gold + each

      assert [%{item_id: ^id, unique_id: unique}] = Vendor.session().buyback

      payload =
        PacketWriter.new() |> PacketWriter.write_uint32(unique) |> PacketWriter.to_binary()

      assert {:reply_multi_world_encrypted, _, _} =
               VendorBuybackHandler.handle(payload, ctx.state)

      assert count(ctx.cid, id) == 1
      assert gold(ctx.cid) == @gold
      destroy(ctx.cid, id)
    end
  end

  test "a stack is refused whole and in part", ctx do
    row =
      Enum.find(old_rows(), &(item(&1.item2Id).max_stack_count > 2)) ||
        flunk("no stacking Multi-Claim item")

    {:ok, _} = AccountItems.add(ctx.account.id, row.id)
    held = give(ctx.cid, row.item2Id, 3)

    # 0 is the whole stack
    for n <- [1, 3, 0], do: assert(sell(ctx.state, held, n) == refused())
    assert count(ctx.cid, row.item2Id) == 3
    assert gold(ctx.cid) == @gold
  end

  test "junk that creatures drop sells by hand, as a stack and with Sell Junk; the server hands out none of it",
       ctx do
    junk = Enum.map(junk_rows(), & &1.item2Id)
    assert junk != []
    refute Enum.any?(handed_out_rows(), &(item(&1.item2Id).category_id == @junk))

    for id <- junk do
      [{1, each}] = price(id)
      n = min(item(id).max_stack_count, 3)
      before = gold(ctx.cid)
      sell(ctx.state, give(ctx.cid, id, n), n)
      assert count(ctx.cid, id) == 0
      assert gold(ctx.cid) == before + n * each
    end

    before = gold(ctx.cid)
    for id <- junk, do: give(ctx.cid, id, 3)
    assert {:reply_multi_world_encrypted, _, _} = VendorSellJunkHandler.handle(<<>>, ctx.state)

    assert gold(ctx.cid) ==
             before + 3 * Enum.sum(for(id <- junk, [{1, each}] = price(id), do: each))

    for id <- junk, do: assert(count(ctx.cid, id) == 0)
  end

  test "Sell Junk keeps the junk the account can claim again and sells the rest", ctx do
    [%{item2Id: kept} = row | _] = junk_rows()
    {:ok, _} = AccountItems.add(ctx.account.id, row.id)

    sold =
      Store.list(:items)
      |> Enum.sort_by(& &1.id)
      |> Enum.find(
        &(&1.category_id == @junk and &1.id != kept and match?([{1, _}], price(&1.id)))
      )

    give(ctx.cid, kept)
    give(ctx.cid, sold.id)
    [{1, each}] = price(sold.id)
    assert {:reply_multi_world_encrypted, _, _} = VendorSellJunkHandler.handle(<<>>, ctx.state)
    assert {count(ctx.cid, kept), count(ctx.cid, sold.id)} == {1, 0}
    assert gold(ctx.cid) == @gold + each
  end

  # -- the lookup ----------------------------------------------------------------------

  # How often `fun` reads the whole AccountItem table, once what is kept of it is forgotten.
  defp table_reads(fun) do
    reload(fn -> :ok end)
    collector = self()
    tracer = spawn_link(fn -> count_reads(0, collector) end)
    pattern = [{[:account_items], [], []}]
    :erlang.trace_pattern({Store, :list, 1}, pattern, [:global])
    :erlang.trace(self(), true, [:call, {:tracer, tracer}])

    try do
      fun.()
    after
      :erlang.trace(self(), false, [:call])
      :erlang.trace_pattern({Store, :list, 1}, false, [:global])
    end

    ref = :erlang.trace_delivered(self())
    assert_receive {:trace_delivered, _, ^ref}
    send(tracer, :stop)
    assert_receive {:reads, n}
    n
  end

  defp count_reads(n, collector) do
    receive do
      {:trace, _, :call, _} -> count_reads(n + 1, collector)
      :stop -> send(collector, {:reads, n})
    end
  end

  # How often `fun` asks the database whose account a character is on, or for account inventory rows
  defp account_queries(fun) do
    test = self()
    handler = {__MODULE__, make_ref()}
    event = BezgelorDb.Repo.config()[:telemetry_prefix] || [:bezgelor_db, :repo]

    note = fn _event, _times, meta, _config ->
      if self() == test and meta.source in ["characters", "account_items"],
        do: send(test, {handler, :query})
    end

    :telemetry.attach(handler, event ++ [:query], note, nil)
    fun.()
    :telemetry.detach(handler)

    Stream.repeatedly(fn -> receive(do: ({^handler, :query} -> true), after: (0 -> false)) end)
    |> Enum.take_while(& &1)
    |> length()
  end

  # What the Store does around replacing its tables
  defp reload(change) do
    Derived.loading()
    change.()
    Derived.loaded()
  end

  defp bags_of(ids) do
    items =
      for {id, slot} <- Enum.with_index(ids) do
        %{
          id: slot + 1,
          item_id: id,
          container_type: :bag,
          slot: slot,
          quantity: 1,
          max_stack: 1,
          durability: 100,
          bound: false
        }
      end

    Inventory.new(1, items)
  end

  test "Sell Junk and many sales read the whole table once at most, and ask the database for none",
       ctx do
    all =
      Store.list(:items)
      |> Enum.map(& &1.id)
      |> Enum.sort()
      |> Enum.filter(&match?([{1, _}], price(&1)))

    multi = MapSet.new(multi_ids())
    junk = all |> Enum.filter(&(Vendor.junk?(&1) and &1 not in multi)) |> Enum.take(200)
    other = all |> Enum.reject(&(Vendor.junk?(&1) or &1 in multi)) |> Enum.take(200)
    assert length(junk) == 200 and length(other) == 200

    assert table_reads(fn ->
             assert {:ok, _, [{1, _}], sold} = Vendor.sell_junk(bags_of(junk))
             assert length(sold) == 200
           end) <= 1

    assert table_reads(fn ->
             model = bags_of(other)
             for slot <- 0..199, do: Vendor.sell(model, %{location: @bags, bag_index: slot}, 1)
           end) == 1

    assert account_queries(fn ->
             assert {:ok, _, [{1, _}], _} = Vendor.sell_junk(bags_of(junk), ctx.account.id)
             model = bags_of(other)

             for slot <- 0..199,
                 do: Vendor.sell(model, %{location: @bags, bag_index: slot}, 1, ctx.account.id)
           end) == 0
  end

  test "the account inventory is looked up only for an old Multi-Claim item with a price", ctx do
    free = Enum.reject(multi_ids(), &pays?/1)
    assert free != []
    [old | _] = kept_rows()

    looks = fn ids ->
      account_queries(fn ->
        model = bags_of(ids)

        for slot <- 0..(length(ids) - 1),
            do: Vendor.sell(model, %{location: @bags, bag_index: slot}, 1, ctx.account.id)
      end)
    end

    assert looks.(Enum.take(free, 50)) == 0
    assert looks.(refused_ids()) == 0
    assert looks.(Enum.map(passed_on_rows(), & &1.item2Id)) == 0
    assert looks.([old.item2Id]) == 1
  end

  test "the items follow the table when the game data is loaded again" do
    multi = MapSet.new(multi_ids())
    given = Items.handed_out()

    row =
      Enum.find(rows(), &((&1.flags &&& 2) == 0 and &1.id in given and &1.item2Id not in multi))

    refute Items.claimable_again?(row.item2Id)
    table = :bezgelor_data_account_items
    on_exit(fn -> reload(fn -> :ets.insert(table, {row.id, row}) end) end)

    reload(fn ->
      :ets.insert(table, {row.id, %{row | flags: row.flags ||| 2}})
      # Asked while the data is being replaced: answered from the table, and not kept
      assert Items.claimable_again?(row.item2Id)
      :ets.insert(table, {row.id, row})
      refute Items.claimable_again?(row.item2Id)
      :ets.insert(table, {row.id, %{row | flags: row.flags ||| 2}})
    end)

    assert Items.claimable_again?(row.item2Id)
    reload(fn -> :ets.insert(table, {row.id, row}) end)
    refute Items.claimable_again?(row.item2Id)
  end

  test "the items are worked out again when the code is hot loaded" do
    id = hd(refused_ids())
    assert Items.claimable_again?(id)
    path = :code.which(Items)
    on_exit(fn -> {:ok, _} = HotLoad.apply([{Items, List.to_string(path)}]) end)

    # The same module with one more function: another checksum, as any change to it gives
    {:ok, {_, [abstract_code: {:raw_abstract_v1, forms}]}} =
      :beam_lib.chunks(path, [:abstract_code])

    {eof, forms} = List.pop_at(forms, -1)
    extra = {:function, 1, :hot_loaded, 0, [{:clause, 1, [], [], [{:atom, 1, true}]}]}
    export = {:attribute, 1, :export, [hot_loaded: 0]}
    [file, module | rest] = forms

    {:ok, _, beam} =
      :compile.noenv_forms([file, module, export | rest] ++ [extra, eof], [:debug_info])

    file = Path.join(System.tmp_dir!(), "multi_claim_#{System.unique_integer([:positive])}.beam")
    File.write!(file, beam)

    reads =
      table_reads(fn ->
        assert Items.claimable_again?(id)
        assert {:ok, %{loaded: [Items]}} = HotLoad.apply([{Items, file}])
        assert apply(Items, :hot_loaded, [])
        assert Items.claimable_again?(id)
        refute Items.claimable_again?(0)
      end)

    File.rm!(file)
    assert reads == 2
  end

  test "one sold before the rule is bought back for exactly what was paid, and then can't be sold",
       ctx do
    id = Enum.find(refused_ids(), &match?([{1, n}] when n > 1, price(&1)))
    [{1, paid}] = price(id)

    # The entry the release before left in the connection
    entry = %{
      unique_id: 1,
      item_id: id,
      quantity: 1,
      currencies: [{1, paid}],
      durability: 0,
      sold_at: System.monotonic_time(:millisecond)
    }

    Vendor.restore_session(%{Vendor.session() | buyback: [entry], next_id: 2})
    payload = PacketWriter.new() |> PacketWriter.write_uint32(1) |> PacketWriter.to_binary()

    assert {:reply_multi_world_encrypted, _, _} = VendorBuybackHandler.handle(payload, ctx.state)
    assert gold(ctx.cid) == @gold - paid
    assert Vendor.session().buyback == []
    assert sell(ctx.state, find(ctx.cid, id), 1) == refused()
    assert gold(ctx.cid) == @gold - paid
  end

  test "an account item that is not Multi-Claim, and any other item, still pays its price", ctx do
    multi = MapSet.new(multi_ids())

    normal =
      for r <- rows(), (r.flags &&& 2) == 0, r.item2Id not in multi, uniq: true, do: r.item2Id

    normal = Enum.filter(normal, &match?([{1, _}], price(&1)))
    assert normal != []
    account = MapSet.new(rows(), & &1.item2Id)

    ordinary =
      Store.list(:items)
      |> Enum.map(& &1.id)
      |> Enum.sort()
      |> Enum.reject(&(&1 in account))
      |> Enum.filter(&match?([{1, _}], price(&1)))

    for id <- normal ++ Enum.take(ordinary, 25) do
      before = gold(ctx.cid)
      [{1, each}] = price(id)
      held = give(ctx.cid, id)
      sell(ctx.state, held, 1)
      assert count(ctx.cid, id) == 0, "item #{id} was not sold"
      assert gold(ctx.cid) == before + each
    end
  end

  # -- salvage -------------------------------------------------------------------------

  defp salvage(ctx, held) do
    message = %{location: @bags, bag_index: held.index, item_guid: held.id}

    TradeskillHandler.run(
      %{character: %{id: ctx.cid, name: "T", level: 50}, session: %{}},
      :client_item_use_loot_bag,
      message
    )
  end

  defp everything(cid) do
    bags = for i <- Inventory.items(Inventory.load(cid)), do: {i.item_id, i.quantity}
    {Enum.sort(bags), BezgelorWorld.SupplySatchel.load(cid), gold(cid)}
  end

  defp rolls?(id),
    do:
      Salvage.salvageable?(Map.put(item(id), :id, id)) and
        Salvage.rolls_materials?(item(id).type_id)

  defp refuse_salvage(ctx, id) do
    held = give(ctx.cid, id)
    before = everything(ctx.cid)
    assert {:ok, [%BezgelorProtocol.Packets.World.Chat.ServerChat{}]} = salvage(ctx, held)
    assert everything(ctx.cid) == before, "item #{id} was salvaged"
    destroy(ctx.cid, id)
  end

  test "salvaging an item the server hands out gives nothing, keeps it and tells the player",
       ctx do
    rolling = handed_out_rows() |> Enum.map(& &1.item2Id) |> Enum.uniq() |> Enum.filter(&rolls?/1)

    login =
      for r <- Store.list(:daily_login_rewards),
          {:ok, a} <- [Store.get_account_item(r.rewardObjectValue)],
          do: a.item2Id

    assert Enum.any?(rolling, &(&1 in login))
    for id <- rolling, do: refuse_salvage(ctx, id)
  end

  test "an old store item salvages, unless the account can claim it again", ctx do
    given = MapSet.new(handed_out_rows(), & &1.item2Id)
    rows = Enum.filter(multi_rows(), &(&1.item2Id not in given and rolls?(&1.item2Id)))
    assert rows != []

    for row <- Enum.uniq_by(rows, & &1.item2Id) do
      {:ok, stored} = AccountItems.add(ctx.account.id, row.id)
      refuse_salvage(ctx, row.item2Id)
      AccountItems.take(ctx.account.id, stored.id)

      held = give(ctx.cid, row.item2Id)
      {_, satchel, _} = everything(ctx.cid)
      assert {:ok, _packets} = salvage(ctx, held)
      assert count(ctx.cid, row.item2Id) == 0
      assert BezgelorWorld.SupplySatchel.load(ctx.cid) != satchel
    end
  end

  test "salvage looks up the account only for an old Multi-Claim item, never for normal gear",
       ctx do
    multi = MapSet.new(multi_ids())
    given = MapSet.new(handed_out_rows(), & &1.item2Id)
    {handed_out, old} = multi |> Enum.filter(&rolls?/1) |> Enum.split_with(&(&1 in given))
    assert handed_out != [] and old != []

    # One item of every type that salvages into materials
    gear =
      Store.list(:items)
      |> Enum.sort_by(& &1.id)
      |> Enum.filter(&(&1.id not in multi and rolls?(&1.id)))
      |> Enum.uniq_by(& &1.type_id)
      |> Enum.map(& &1.id)

    assert length(gear) > 20

    looks = fn id ->
      held = give(ctx.cid, id)
      looks = account_queries(fn -> assert {:ok, _packets} = salvage(ctx, held) end)
      if find(ctx.cid, id), do: destroy(ctx.cid, id)
      looks
    end

    for id <- gear, do: assert(looks.(id) == 0, "salvaging item #{id} looks up the account")
    assert looks.(hd(handed_out)) == 0
    # The character's account, and what that account holds
    assert looks.(hd(old)) == 2
  end

  test "a Multi-Claim chest opens, and what it gives is worth nothing to a vendor or in salvage",
       ctx do
    chests = Enum.filter(multi_ids(), &BezgelorWorld.Crafting.LootBags.contents/1)
    assert chests != []

    for id <- chests do
      held = give(ctx.cid, id)
      assert {:ok, _packets} = salvage(ctx, held)
      assert count(ctx.cid, id) == 0
      got = for i <- Inventory.items(Inventory.load(ctx.cid)), do: i.item_id
      assert got != [], "chest #{id} gave nothing"

      for given <- got do
        assert price(given) == [], "chest #{id} gives item #{given}, which a vendor buys"
        refute Salvage.salvageable?(Map.put(item(given), :id, given))
        destroy(ctx.cid, given)
      end
    end

    assert gold(ctx.cid) == @gold
  end

  test "decor that is not Multi-Claim still salvages into materials", ctx do
    multi = MapSet.new(multi_ids())

    types =
      for id <- multi,
          Salvage.rolls_materials?(item(id).type_id),
          into: MapSet.new(),
          do: item(id).type_id

    for type <- types do
      row =
        Store.list(:items)
        |> Enum.sort_by(& &1.id)
        |> Enum.find(&(&1.type_id == type and &1.id not in multi and Salvage.salvageable?(&1)))

      give(ctx.cid, row.id)
      {_, satchel, _} = everything(ctx.cid)
      assert {:ok, _packets} = salvage(ctx, find(ctx.cid, row.id))
      assert count(ctx.cid, row.id) == 0
      assert BezgelorWorld.SupplySatchel.load(ctx.cid) != satchel
    end
  end
end
