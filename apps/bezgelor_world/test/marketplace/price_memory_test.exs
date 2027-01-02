defmodule BezgelorWorld.Marketplace.PriceMemoryTest do
  @moduledoc """
  The short price memory of the commodity exchange: a repeated request within five
  seconds runs no query, a change of an item's orders forgets its answer at once,
  a reader that began before the change cannot make its old answer current, and
  after five seconds the book is read again. Non-commodity ids are not remembered.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]
  import BezgelorWorld.MailFixtures, except: [ctx: 1, ctx: 2]

  alias BezgelorDb.Repo
  alias BezgelorDb.Marketplace, as: Db
  alias BezgelorProtocol.Packets.World.{ServerCommodityInfoResults, ServerCommodityOrderResult}
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.Handler.MarketplaceHandler
  alias BezgelorWorld.Marketplace
  alias BezgelorWorld.Marketplace.PriceMemory
  alias BezgelorWorld.Marketplace.Rules

  @moduletag :database

  # Major Potion of Vision: stacks to 99.
  @commodity 11_531
  @not_commodity 12_886

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    PriceMemory.clear()
    on_exit(&PriceMemory.clear/0)
    {:ok, seller: player("Seller"), buyer: player("Buyer")}
  end

  defp mctx(p) do
    %{
      character_id: p.character.id,
      character_name: p.character.name,
      account_id: p.account.id,
      access?: fn _ -> true end
    }
  end

  defp order(p, buy?, quantity, price, item \\ @commodity) do
    packets =
      Marketplace.place_order(mctx(p), %{
        order_id: 0,
        item_id: item,
        quantity: quantity,
        price_per_unit: price,
        price: quantity * price,
        buy?: buy?,
        force_immediate?: false,
        listed_at: 0,
        expires_at: 0
      })

    Enum.find(packets, &match?(%ServerCommodityOrderResult{}, &1))
  end

  defp info(p, item \\ @commodity) do
    [%ServerCommodityInfoResults{} = reply] = Marketplace.commodity_info(mctx(p), %{item_id: item})
    reply
  end

  # Count Repo query telemetry events while `fun` runs.
  defp queries(fun) do
    parent = self()
    id = "price-memory-test-#{System.unique_integer([:positive])}"
    prefix = Repo.config()[:telemetry_prefix] ++ [:query]

    :telemetry.attach(id, prefix, fn _event, _measure, _meta, _ ->
      if self() == parent, do: send(parent, :repo_query)
    end, nil)

    try do
      result = fun.()
      {result, drain_queries(0)}
    after
      :telemetry.detach(id)
    end
  end

  defp drain_queries(n) do
    receive do
      :repo_query -> drain_queries(n + 1)
    after
      0 -> n
    end
  end

  test "a second request within five seconds runs no query", %{seller: s, buyer: b} do
    give(s, @commodity, 30, 99)
    %ServerCommodityOrderResult{result: :ok} = order(s, false, 20, 1_000)

    {first, first_queries} = queries(fn -> info(b) end)
    assert first_queries == 1
    assert first.sell_count == 20

    # Change a row behind the memory's back: the cached answer still comes back.
    [row] = Repo.all(from o in BezgelorDb.Schema.MarketOrder, where: o.item_id == ^@commodity, limit: 1)
    Repo.update_all(from(o in BezgelorDb.Schema.MarketOrder, where: o.id == ^row.id), set: [remaining: 1])

    {second, second_queries} = queries(fn -> info(b) end)
    assert second_queries == 0
    assert second == first
    assert Db.get_order(row.id).remaining == 1
  end

  test "the player's own order shows at once", %{seller: s, buyer: b} do
    give(s, @commodity, 10, 99)
    assert %{buy_count: 0, sell_count: 0} = info(b)
    assert %{sell_count: 0} = info(s)

    %ServerCommodityOrderResult{result: :ok} = order(s, false, 3, 2_000)
    assert %{sell_count: 3, sell_prices: [2_000, _, _]} = info(b)
    assert %{sell_count: 3} = info(s)

    %ServerCommodityOrderResult{result: :ok} = order(b, true, 4, 1_500)
    assert %{buy_count: 4, buy_prices: [1_500, 1_500, 1_500]} = info(b)
  end

  test "another player's fill shows at once", %{seller: s, buyer: b} do
    give(s, @commodity, 20, 99)
    %ServerCommodityOrderResult{result: :ok} = order(s, false, 10, 1_000)
    assert %{sell_count: 10} = info(b)

    %ServerCommodityOrderResult{result: :ok} = order(b, true, 4, 1_000)
    assert %{sell_count: 6, buy_count: 0} = info(s)
    assert %{sell_count: 6} = info(b)
  end

  test "a cancel shows at once", %{seller: s, buyer: b} do
    give(s, @commodity, 10, 99)
    %ServerCommodityOrderResult{result: :ok, order: %{order_id: id}} = order(s, false, 10, 1_000)
    assert %{sell_count: 10} = info(b)

    assert [%{type: :cancel}] = Marketplace.cancel_order(mctx(s), %{order_id: id, item_id: @commodity, buy?: false})
    assert %{sell_count: 0, sell_prices: [0, 0, 0]} = info(b)
  end

  test "a staff cancel shows at once", %{seller: s, buyer: b} do
    give(s, @commodity, 10, 99)
    %ServerCommodityOrderResult{result: :ok, order: %{order_id: id}} = order(s, false, 10, 1_000)
    assert %{sell_count: 10} = info(b)

    assert {:ok, _} = Marketplace.admin_cancel_order(id, 1)
    assert %{sell_count: 0} = info(b)
  end

  test "an expiry shows at once", %{seller: s, buyer: b} do
    give(s, @commodity, 10, 99)
    %ServerCommodityOrderResult{result: :ok} = order(s, false, 10, 1_000)
    assert %{sell_count: 10} = info(b)

    later = DateTime.add(DateTime.utc_now(), 8 * 86_400, :second)
    assert %{orders: 1} = Marketplace.sweep(now: later)
    assert %{sell_count: 0} = info(b)
  end

  test "after a refused order the book is read again", %{seller: s, buyer: b} do
    give(s, @commodity, 10, 99)
    %ServerCommodityOrderResult{result: :ok, order: %{order_id: id}} = order(s, false, 10, 1_000)
    assert %{sell_count: 10} = info(b)

    # The offer ends, no sweep has come by, and the memory still shows it.
    ended = DateTime.add(DateTime.utc_now(), -1, :second)
    Repo.update_all(from(o in BezgelorDb.Schema.MarketOrder, where: o.id == ^id), set: [expires_at: ended])
    assert %{sell_count: 10} = info(b)

    assert %ServerCommodityOrderResult{result: refused} = order(b, true, 100_000, 1_000)
    assert refused != :ok
    assert %{sell_count: 0} = info(b)
  end

  test "a reader that began before a change does not store its old answer", %{seller: s, buyer: b} do
    give(s, @commodity, 20, 99)
    %ServerCommodityOrderResult{result: :ok} = order(s, false, 10, 1_000)

    old_version = PriceMemory.version(@commodity)
    {old_book, _} = queries(fn -> Db.commodity_book(@commodity, DateTime.utc_now()) end)
    assert old_book.sell_units == 10

    %ServerCommodityOrderResult{result: :ok} = order(s, false, 5, 2_000)
    PriceMemory.put(@commodity, old_version, old_book, System.monotonic_time(:millisecond))
    assert :miss = PriceMemory.get(@commodity)
    assert %{sell_count: 15} = info(b)
  end

  test "after five seconds the book is read again", %{seller: s, buyer: b} do
    give(s, @commodity, 20, 99)
    %ServerCommodityOrderResult{result: :ok} = order(s, false, 10, 1_000)

    now = System.monotonic_time(:millisecond)
    book = PriceMemory.fetch(@commodity, now, fn -> Db.commodity_book(@commodity, DateTime.utc_now()) end)
    assert book.sell_units == 10
    assert PriceMemory.get(@commodity, now + 4_999) == {:ok, book}
    assert :miss = PriceMemory.get(@commodity, now + 5_000)

    # Stored by a reader whose five seconds ended before now: commodity_info reads again.
    PriceMemory.put(@commodity, PriceMemory.version(@commodity), book, now - 5_000)
    {again, query_count} = queries(fn -> info(b) end)
    assert query_count > 0
    assert again.sell_count == 10
  end

  test "only commodity items are remembered", %{buyer: b} do
    refute Rules.commodity_item?(@not_commodity)
    assert %{sell_count: 0} = info(b, @not_commodity)
    assert :miss = PriceMemory.get(@not_commodity)
  end

  test "60 commodity info requests through the real handler get 60 answers twice", %{buyer: b} do
    items =
      BezgelorData.Store.list(:items)
      |> Enum.map(& &1.id)
      |> Enum.filter(&Rules.commodity_item?/1)
      |> Enum.take(60)

    assert length(items) == 60

    state = %{
      session_data: %{
        character: %{id: b.character.id, name: b.character.name},
        account_id: b.account.id,
        in_world: true,
        market_unit: {:commodity, 45_060}
      }
    }

    for round <- 1..2 do
      answers =
        Enum.reduce(items, [], fn item_id, acc ->
          payload = PacketWriter.new() |> PacketWriter.write_bits(item_id, 18) |> PacketWriter.to_binary()

          assert {:reply_multi_world_encrypted, [{opcode, <<answer::binary>>}], _state} =
                   MarketplaceHandler.CommodityInfo.handle(payload, state)

          assert opcode == :server_commodity_info_results
          {:ok, answered, _rest} = answer |> PacketReader.new() |> PacketReader.read_bits(18)
          [answered | acc]
        end)

      assert Enum.reverse(answers) == items, "round #{round} did not answer every item"
    end
  end

  test "a database error is not remembered", %{buyer: _b} do
    now = System.monotonic_time(:millisecond)

    assert_raise RuntimeError, "boom", fn ->
      PriceMemory.fetch(@commodity, now, fn -> raise "boom" end)
    end

    assert :miss = PriceMemory.get(@commodity)
  end
end
