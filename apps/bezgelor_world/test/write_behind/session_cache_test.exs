defmodule BezgelorWorld.WriteBehind.SessionCacheTest do
  @moduledoc """
  The inventory of a character that is in the world is read from its session
  cache (`BezgelorDb.WriteBehind`, "The session cache"): a zone process that
  loots or checks a quest item makes no query and waits for no write, and
  every other way an item can change (mail, the auction house, vendors, salvage,
  crafting, quest rewards, grants, GM commands) leaves the cache matching the
  database. The writes made by `BezgelorDb` functions directly are in
  `BezgelorDb.SessionCacheTest`.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 1, player: 2]

  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.WriteBehind
  alias BezgelorDb.WriteBehind.Tables
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.{Crafting, Inventory, Mail, Marketplace, SupplySatchel, Tradeskills}
  alias BezgelorWorld.Crafting.Salvage

  @moduletag :database

  # Item 175 does not stack; 50873 is a level 5 weapon; 15891 a commodity (stacks to 99);
  # 13179 Mazzu's first vendor item (525 credits, sells for 78); 5465 a salvageable
  # greatsword; Technologist 2958: 2 Omni-Plasm (satchel) + 5 Yellowbell -> 5 Yellowbell Serum.
  @single 175
  @weapon 50_873
  # Major Potion of Vision: stacks to 99.
  @commodity 11_531
  @vendor_item 13_179
  @sword 5465
  @omni_plasm 14_781
  @yellowbell 14_426

  setup tags do
    BezgelorDb.DataCase.checkout_sandbox(tags)
    :ok
  end

  # -- helpers ------------------------------------------------------------------------

  defp cid(p), do: p.character.id

  # The player enters the world: the session cache is opened and filled.
  defp enter_world(p) do
    DbInventory.seed_session(cid(p))
    assert {:hit, _, _} = Tables.session_read(cid(p), :inventory)
    p
  end

  # A new stack, written at once (not behind).
  defp give(p, item_id, count \\ 1) do
    {:ok, model} = Inventory.create(Inventory.load(cid(p)), item_id, count, :loot)
    {:ok, [%{guid: guid} | _]} = Inventory.commit(model, emit: false)
    guid
  end

  # A new stack, written behind (loot).
  defp loot(cid, item_id, count \\ 1) do
    {:ok, model} = Inventory.create(Inventory.load(cid), item_id, count, :loot)
    {:ok, [%{guid: guid}]} = Inventory.commit(model, write_behind: true, emit: false)
    guid
  end

  defp type(0), do: :equipped
  defp type(1), do: :bag
  defp type(2), do: :bank

  # What `Inventory.load/1` shows, and what the database has.
  defp loaded(cid) do
    for i <- Inventory.items(Inventory.load(cid)),
        do: {i.id, i.item_id, i.quantity, type(i.location), i.index}
  end

  defp stored(cid) do
    for r <- DbInventory.get_items(cid), r.container_type in [:equipped, :bag, :bank] do
      {r.id, r.item_id, r.quantity, r.container_type, r.slot}
    end
  end

  defp assert_fresh(p) do
    WriteBehind.flush(cid(p))
    assert Enum.sort(loaded(cid(p))) == Enum.sort(stored(cid(p)))
  end

  defp version(p) do
    case Tables.session_read(cid(p), :inventory) do
      {:hit, _, v} -> v
      {:miss, v} -> v
    end
  end

  # -- reads ------------------------------------------------------------------------------

  describe "an online character's inventory" do
    setup do
      p = player("Online") |> tap(&give(&1, @single))
      {:ok, p: enter_world(p)}
    end

    # No query of the Repo and no flush in the calling process while `fun` runs.
    defp without_database(fun) do
      test = self()
      id = "session-cache-world-#{System.unique_integer([:positive])}"

      :telemetry.attach_many(
        id,
        [[:bezgelor_db, :repo, :query], [:bezgelor_db, :write_behind, :flush]],
        fn event, _, meta, _ ->
          if self() == test, do: send(test, {:telemetry, event, meta[:query] || meta[:source]})
        end,
        nil
      )

      try do
        result = fun.()
        refute_received {:telemetry, _, _}
        result
      after
        :telemetry.detach(id)
      end
    end

    test "load/1 reads the cache: no query, no flush", %{p: p} do
      assert [%{item_id: @single}] =
               without_database(fn -> Inventory.items(Inventory.load(cid(p))) end)
    end

    test "load/1 after a write behind has been written is still served from memory", %{p: p} do
      guid = loot(cid(p), @weapon)
      :ok = WriteBehind.flush(cid(p))
      assert WriteBehind.pending(cid(p)) == 0

      model = without_database(fn -> Inventory.load(cid(p)) end)
      assert Inventory.get_item_by_guid(model, guid)
    end

    test "load/1 while a write is queued does not wait for it", %{p: p} do
      writer = start_writer(cid(p))
      :ok = :sys.suspend(writer)

      guid = loot(cid(p), @weapon)
      assert WriteBehind.pending(cid(p)) >= 1

      model = without_database(fn -> Inventory.load(cid(p)) end)
      assert Inventory.get_item_by_guid(model, guid)

      :ok = :sys.resume(writer)
      assert_fresh(p)
    end

    test "a loot check makes no query: load, add, commit behind", %{p: p} do
      # Item ids come from a stash the process reserves 32 at a time (`reserve_ids`).
      Process.put(:bezgelor_item_id_stash, DbInventory.reserve_item_ids(8))

      without_database(fn ->
        for item <- [@weapon, @sword] do
          {:ok, model} = Inventory.create(Inventory.load(cid(p)), item, 1, :loot)
          assert {:ok, [%{}]} = Inventory.commit(model, write_behind: true, emit: false)
        end
      end)

      assert_fresh(p)

      assert Enum.sort(Enum.map(loaded(cid(p)), &elem(&1, 1))) ==
               Enum.sort([@single, @weapon, @sword])
    end

    test "a quest check makes no query: does the character carry the item?", %{p: p} do
      loot(cid(p), @weapon)

      assert without_database(fn ->
               {Inventory.item_count(Inventory.load(cid(p)), @weapon),
                Inventory.item_count(Inventory.load(cid(p)), @single)}
             end) == {1, 1}

      assert_fresh(p)
    end

    test "a commit built from a stale model invalidates instead of putting", %{p: p} do
      first = Inventory.load(cid(p))
      second = Inventory.load(cid(p))

      {:ok, first} = Inventory.create(first, @weapon, 1, :loot)
      {:ok, _} = Inventory.commit(first, write_behind: true, emit: false)
      assert {:hit, _, _} = Tables.session_read(cid(p), :inventory)

      # `second` was loaded before the first commit: its state is not the cache's any more.
      second = Inventory.set_durability(second, Inventory.get_item(second, 1, 0), 50)
      {:ok, _} = Inventory.commit(second, write_behind: true, emit: false)

      assert {:miss, _} = Tables.session_read(cid(p), :inventory)
      assert_fresh(p)
    end

    test "a dropped write forgets the cache (the database never got it)", %{p: p} do
      Application.put_env(:bezgelor_db, :write_behind, max_attempts: 1, base_backoff_ms: 1)
      on_exit(fn -> Application.delete_env(:bezgelor_db, :write_behind) end)

      model = Inventory.load(cid(p))
      {:ok, model} = Inventory.create(model, @weapon, 1, :loot)

      # A change that cannot be written: the deletion of a row that does not exist.
      {_, known} = Enum.at(model.original, 0)
      ghost = %{known | id: -1, stored: %{known.stored | id: -1}}
      broken = %{model | original: Map.put(model.original, -1, ghost)}

      ExUnit.CaptureLog.capture_log(fn ->
        {:ok, _} = Inventory.commit(broken, write_behind: true, emit: false)
        WriteBehind.flush(cid(p))
      end)

      assert {:miss, _} = Tables.session_read(cid(p), :inventory)
      assert_fresh(p)
    end

    test "a character without a session reads the database as before" do
      q = player("Offline")
      give(q, @single)
      assert :closed = Tables.session_read(cid(q), :inventory)
      assert [%{item_id: @single}] = Inventory.items(Inventory.load(cid(q)))

      # and a write behind keeps its overlay until it is written
      guid = loot(cid(q), @weapon)
      assert Inventory.get_item_by_guid(Inventory.load(cid(q)), guid)
      assert_fresh(q)
      assert :error = WriteBehind.overlay(cid(q), :inventory)
    end
  end

  defp start_writer(cid) do
    :ok = WriteBehind.enqueue(cid, :character, fn -> :ok end, what: "start the writer")
    :ok = WriteBehind.flush(cid)
    [{pid, _}] = Registry.lookup(WriteBehind.registry(), cid)
    pid
  end

  # -- the writes that are not the character's own commit -----------------------------------

  # Each path changes the items of the players it returns, behind the cache's back.
  @paths ~w(mail_send mail_take auction_post commodity_order vendor_sell vendor_buy salvage craft
            quest_reward quest_take portal_grant gm_commit commit_in_transaction)a

  describe "every write leaves the cache matching the database" do
    for path <- @paths do
      test "#{path}" do
        {players, run} = scenario(unquote(path))
        Enum.each(players, &enter_world/1)
        before = Enum.map(players, &version/1)

        run.()

        # Something was written (the version moved) ...
        assert Enum.map(players, &version/1) != before
        # ... and what the zone would read is what the database has.
        Enum.each(players, &assert_fresh/1)
      end
    end
  end

  defp scenario(:mail_send) do
    {s, r} = {player("Sender"), player("Receiver")}
    guid = give(s, @single)

    {[s, r],
     fn ->
       assert_mail_ok(
         Mail.send_mail(BezgelorWorld.MailFixtures.ctx(s), send_req(r, %{item_guids: [guid]}))
       )
     end}
  end

  defp scenario(:mail_take) do
    {s, r} = {player("Sender"), player("Receiver")}
    guid = give(s, @single)

    assert_mail_ok(
      Mail.send_mail(BezgelorWorld.MailFixtures.ctx(s), send_req(r, %{item_guids: [guid]}))
    )

    [mail] = BezgelorDb.Mail.list_inbox(cid(r))

    {[s, r],
     fn ->
       Mail.take_attachment(BezgelorWorld.MailFixtures.ctx(r), %{
         mail_id: mail.id,
         index: hd(mail.attachments).index,
         mailbox_unit_id: 99
       })
     end}
  end

  defp scenario(:auction_post) do
    s = player("Seller")
    guid = give(s, @weapon)

    {[s],
     fn -> Marketplace.post_auction(mctx(s), %{item_guid: guid, min_bid: 100, buyout: 0}) end}
  end

  defp scenario(:commodity_order) do
    s = player("Seller")
    give(s, @commodity, 30)

    {[s],
     fn ->
       Marketplace.place_order(mctx(s), %{
         order_id: 0,
         item_id: @commodity,
         quantity: 20,
         price_per_unit: 1_000,
         price: 20_000,
         buy?: false,
         force_immediate?: false,
         listed_at: 0,
         expires_at: 0
       })
     end}
  end

  defp scenario(:vendor_sell) do
    p = player("Vendorseller", credits: 0)
    state = at_vendor(p)
    give(p, @vendor_item)

    # bag 1 slot 0, one item
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    {[p], fn -> BezgelorWorld.Handler.VendorSellHandler.handle(payload, state) end}
  end

  defp scenario(:vendor_buy) do
    p = player("Vendorbuyer", credits: 10_000)
    state = at_vendor(p)

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    {[p], fn -> BezgelorWorld.Handler.VendorPurchaseHandler.handle(payload, state) end}
  end

  defp scenario(:salvage) do
    p = player("Salvager")
    guid = give(p, @sword)
    c = %{id: cid(p), name: p.character.name}

    {[p],
     fn ->
       assert {:ok, _, _} = Salvage.salvage(c, guid, rand: seq([0.9, 0.5, 0.9, 0.9, 0.99, 0.99]))
     end}
  end

  defp scenario(:craft) do
    p = player("Crafter", level: 10)
    c = %{id: cid(p), name: p.character.name, level: 10}
    {:ok, _} = Tradeskills.learn(c, 16, 0)
    Tradeskills.enter_world(c.id, 50)
    give(p, @yellowbell, 5)
    before = SupplySatchel.load(c.id)
    {now, _, 0} = SupplySatchel.add(before, @omni_plasm, 2)
    SupplySatchel.save(c.id, before, now)
    ctx = %{character: c, session: %{}, station_check: fn _, _, _ -> true end}

    {[p],
     fn ->
       assert {:ok, _} =
                Crafting.auto_craft(ctx, %{schematic_id: 2958, station_unit_id: 1, count: 1})
     end}
  end

  defp scenario(:quest_reward) do
    p = player("Questgiver")
    {[p], fn -> BezgelorWorld.Quest.ItemRewards.handle(:item, cid(p), @single, 1) end}
  end

  defp scenario(:quest_take) do
    p = player("Questtaker")
    give(p, @single)
    {[p], fn -> BezgelorWorld.Quest.ItemRewards.handle(:take_item, cid(p), @single, 1) end}
  end

  defp scenario(:portal_grant) do
    p = player("Granted")
    {[p], fn -> assert :ok = BezgelorWorld.Portal.grant_item(cid(p), @single, 1) end}
  end

  # `/c item add` and the other GM commands: a synchronous commit with reason :gm.
  defp scenario(:gm_commit) do
    p = player("Gmgrant")

    {[p],
     fn ->
       {:ok, model} = Inventory.create(Inventory.load(cid(p)), @weapon, 1, :player_requested)
       {:ok, _} = Inventory.commit(model, reason: :gm)
     end}
  end

  # Mail, trade, crafting and the guild bank commit inside a transaction of their own.
  defp scenario(:commit_in_transaction) do
    p = player("Intx")
    give(p, @single)

    {[p],
     fn ->
       {:ok, _} =
         BezgelorDb.Repo.transaction(fn ->
           {:ok, model} = Inventory.create(Inventory.load(cid(p)), @weapon, 1, :loot)
           {:ok, _} = Inventory.commit(model, emit: false)
           # the transaction reads its own rows, the others still the committed state
           assert Enum.any?(loaded(cid(p)), &(elem(&1, 1) == @weapon))
         end)
     end}
  end

  defp assert_mail_ok(packets), do: assert(%{result: :ok} = List.last(packets))

  defp send_req(to, extra) do
    Map.merge(
      %{
        name: to.character.name,
        realm: "",
        subject: "Loot",
        message: "For you",
        credits: 0,
        cash_on_delivery: 0,
        delivery_speed: 0,
        mailbox_unit_id: 99,
        item_guids: []
      },
      extra
    )
  end

  defp mctx(p) do
    %{
      character_id: cid(p),
      character_name: p.character.name,
      account_id: p.account.id,
      access?: fn _kind -> true end
    }
  end

  # The player's state beside a unit of Mazzu (24491), whose shop is open in this process.
  defp at_vendor(p) do
    {_shop, state} =
      BezgelorWorld.VendorStand.open(%{session_data: %{character_id: cid(p)}}, 24_491)

    state
  end

  # A random source that replays a list.
  defp seq(values) do
    {:ok, pid} = Agent.start_link(fn -> values end)
    fn -> Agent.get_and_update(pid, fn [h | t] -> {h, t ++ [h]} end) end
  end

  # -- lifecycle ------------------------------------------------------------------------------

  describe "the session" do
    test "logout drops the cache; a reconnect seeds what the database has by then" do
      p = player("Relog")
      give(p, @single)
      enter_world(p)
      loot(cid(p), @weapon)

      # What the connection does when the character leaves the world.
      WriteBehind.flush(cid(p))
      WriteBehind.close_session(cid(p))
      assert :closed = Tables.session_read(cid(p), :inventory)
      refute WriteBehind.session?(cid(p))

      # While offline an item is added (a mail taken by a tool, a grant).
      assert :ok = BezgelorWorld.Portal.grant_item(cid(p), @sword, 1)

      # The next login seeds from the database, not from the dropped cache.
      enter_world(p)

      assert Enum.sort(Enum.map(loaded(cid(p)), &elem(&1, 1))) ==
               Enum.sort([@single, @weapon, @sword])

      assert_fresh(p)
    end

    test "a reconnect while the old session's writes are still queued waits for them" do
      p = player("Quickrelog")
      enter_world(p)
      writer = start_writer(cid(p))
      :ok = :sys.suspend(writer)
      guid = loot(cid(p), @weapon)

      test = self()

      spawn_link(fn ->
        Process.sleep(200)
        :sys.resume(writer)
        send(test, :resumed)
      end)

      # seed_session flushes the queued loot before it reads
      items = DbInventory.seed_session(cid(p))
      assert_receive :resumed, 1_000
      assert Enum.any?(items, &(&1.id == guid))
    end
  end
end
