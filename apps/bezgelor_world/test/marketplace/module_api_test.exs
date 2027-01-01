defmodule BezgelorWorld.ModuleApiTest do
  @moduledoc """
  What a server module may do (`Bezgelor.Module.Api`, carried out by `BezgelorWorld.ModuleApi`): own characters
  that never log in, mint credits and items against daily caps, and act in the commodity exchange and the
  auction house as those characters, through the transactions a player's request is.
  """
  use ExUnit.Case, async: false

  alias Bezgelor.Events
  alias Bezgelor.Events.Sink.Memory
  alias Bezgelor.Module.Api
  alias Bezgelor.Module.Api.Market
  alias BezgelorDb.Marketplace, as: Db
  alias BezgelorDb.{Accounts, Mail, Modules, Repo}

  @moduletag :database

  # Item2 15891 stacks to 99 (a crafting material); 50873 is a level 5 weapon the auction house accepts
  # (marketplace_test.exs).
  @commodity 15_891
  @weapon 50_873

  @ctx %{
    module: :test_module,
    settings: %{mint_items_per_day: 100, mint_credits_per_day: 1_000_000}
  }

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    Events.flush()
    Memory.clear()
    {:ok, a: character("Alpha Seller"), b: character("Beta Buyer")}
  end

  defp character(name) do
    {:ok, who} = Api.character(@ctx, "#{name} #{System.unique_integer([:positive])}" |> letters())
    who
  end

  # Names are letters and single spaces.
  defp letters(name), do: String.replace(name, ~r/\d/, fn d -> <<?a + String.to_integer(d)>> end)

  defp credits(%{id: id}) do
    {:ok, total} = Mail.adjust_credits(id, 0)
    total
  end

  describe "character/2" do
    test "makes the character once, on an account of kind module that nobody can sign in to", %{
      a: a
    } do
      assert {:ok, again} = Api.character(@ctx, a.name)
      assert again == a

      character = Repo.get!(BezgelorDb.Schema.Character, a.id)
      account = Accounts.get_by_id(character.account_id)
      assert account.kind == "module"
      assert account.salt == "none"
    end

    test "a module's name belongs to it: another module asking for it gets its own character or a refusal",
         %{a: a} do
      assert {:error, _} = Api.character(%{@ctx | module: :other_module}, a.name)
    end
  end

  describe "mint/3" do
    test "credits arrive as a gain with source module, and count against the daily cap", %{a: a} do
      assert :ok = Api.mint(:credits, %{character_id: a.id, amount: 600_000}, @ctx)
      assert credits(a) == 600_000
      Events.flush()

      assert [%{data: %{"source" => "module", "module" => "test_module"}, amount: 600_000}] =
               Memory.events(type: "currency.changed", character_id: a.id)

      assert {:error, :cap} = Api.mint(:credits, %{character_id: a.id, amount: 500_000}, @ctx)
      assert credits(a) == 600_000
      assert Modules.minted("test_module", "credits") == 600_000
      assert :ok = Api.mint(:credits, %{character_id: a.id, amount: 400_000}, @ctx)
    end

    test "a module with no cap in its settings mints nothing", %{a: a} do
      ctx = %{@ctx | settings: %{}}
      assert {:error, :cap} = Api.mint(:credits, %{character_id: a.id, amount: 1}, ctx)
      assert credits(a) == 0
    end

    test "without a backend nothing happens" do
      backend = Api.backend()
      Api.put_backend(nil)
      on_exit(fn -> Api.put_backend(backend) end)
      assert {:error, :no_backend} = Api.character(@ctx, "Nobody Here")
    end
  end

  describe "the commodity exchange" do
    test "a sell order mints its items into the book and counts them", %{a: a} do
      assert {:ok, %{rests: 10, filled: 0, order_id: id}} =
               Market.place_order(@ctx, a, %{
                 side: :sell,
                 item_id: @commodity,
                 count: 10,
                 price: 100
               })

      assert is_integer(id)
      assert Db.holdings().items == %{@commodity => 10}
      assert Modules.minted("test_module", "item") == 10
    end

    test "the order is told to the economy log, and the minted items are a gain with source module",
         %{a: a, b: b} do
      {:ok, _} =
        Market.place_order(@ctx, a, %{side: :sell, item_id: @commodity, count: 10, price: 100})

      :ok = Api.mint(:credits, %{character_id: b.id, amount: 10_000}, @ctx)

      {:ok, _} =
        Market.place_order(@ctx, b, %{side: :buy, item_id: @commodity, count: 4, price: 100})

      Events.flush()

      assert [%{data: %{"source" => "module", "module" => "test_module"}, amount: 10}] =
               Memory.events(type: "item.acquired", character_id: a.id)

      assert [_] = Memory.events(type: "market.order_placed", character_id: a.id)
      assert [_] = Memory.events(type: "market.trade")

      assert [%{data: %{"sink" => "market"}}] =
               Memory.events(type: "currency.changed", character_id: b.id)
               |> Enum.filter(&(&1.data["sink"] == "market"))
    end

    test "an item the exchange does not take is refused, and nothing is minted", %{a: a} do
      assert {:error, :item_bad_id} =
               Market.place_order(@ctx, a, %{side: :sell, item_id: @weapon, count: 1, price: 100})

      assert Modules.minted("test_module", "item") == 0
    end

    test "a switched-off exchange refuses a module as it does a player", %{a: a} do
      BezgelorWorld.Marketplace.set_disabled([:commodities, :auctions])
      on_exit(fn -> BezgelorWorld.Marketplace.set_disabled([]) end)

      assert {:error, :commodity_disabled} =
               Market.place_order(@ctx, a, %{
                 side: :sell,
                 item_id: @commodity,
                 count: 1,
                 price: 100
               })

      assert {:error, :item_auction_disabled} =
               Market.post_auction(@ctx, a, %{
                 item_id: @weapon,
                 count: 1,
                 min_bid: 500,
                 buyout: 2_000
               })

      assert Modules.minted("test_module", "item") == 0
    end

    test "an order past the item cap is refused and leaves no trace", %{a: a} do
      ctx = %{@ctx | settings: %{mint_items_per_day: 5, mint_credits_per_day: 0}}

      assert {:error, :cap} =
               Market.place_order(ctx, a, %{
                 side: :sell,
                 item_id: @commodity,
                 count: 10,
                 price: 100
               })

      assert Db.holdings().items == %{}
      assert Modules.minted("test_module", "item") == 0
    end

    test "another module character buys from it with minted credits", %{a: a, b: b} do
      {:ok, _} =
        Market.place_order(@ctx, a, %{side: :sell, item_id: @commodity, count: 10, price: 100})

      :ok = Api.mint(:credits, %{character_id: b.id, amount: 10_000}, @ctx)

      assert {:ok, %{filled: 4}} =
               Market.place_order(@ctx, b, %{
                 side: :buy,
                 item_id: @commodity,
                 count: 4,
                 price: 100
               })

      assert credits(b) < 10_000
      assert Db.holdings().items == %{@commodity => 6}
    end

    test "a buyer without the credits is refused", %{a: a, b: b} do
      {:ok, _} =
        Market.place_order(@ctx, a, %{side: :sell, item_id: @commodity, count: 10, price: 100})

      assert {:error, :not_enough_cash} =
               Market.place_order(@ctx, b, %{
                 side: :buy,
                 item_id: @commodity,
                 count: 4,
                 price: 100
               })
    end

    test "a bad request is refused", %{a: a} do
      assert {:error, :bad_request} =
               Market.place_order(@ctx, a, %{
                 side: :sell,
                 item_id: @commodity,
                 count: 0,
                 price: 100
               })

      assert {:error, :bad_request} =
               Market.place_order(@ctx, a, %{side: :sell, item_id: @commodity, count: 1, price: 0})
    end
  end

  describe "the auction house" do
    test "a listing pays its fee from the character's credits and mints the item", %{a: a} do
      :ok = Api.mint(:credits, %{character_id: a.id, amount: 100_000}, @ctx)

      assert {:ok, %{auction_id: id, fee: fee}} =
               Market.post_auction(@ctx, a, %{
                 item_id: @weapon,
                 count: 1,
                 min_bid: 500,
                 buyout: 2_000
               })

      assert fee > 0
      assert credits(a) == 100_000 - fee
      assert %{seller_id: seller, item_id: @weapon, buyout: 2_000} = Db.get_auction(id)
      assert seller == a.id
      assert Modules.minted("test_module", "item") == 1
    end

    test "no credits for the fee: refused, and the item is not counted", %{a: a} do
      assert {:error, :not_enough_cash} =
               Market.post_auction(@ctx, a, %{
                 item_id: @weapon,
                 count: 1,
                 min_bid: 500,
                 buyout: 2_000
               })

      assert Modules.minted("test_module", "item") == 0
    end

    test "another character buys it out; a bid below the minimum is refused", %{a: a, b: b} do
      :ok = Api.mint(:credits, %{character_id: a.id, amount: 100_000}, @ctx)
      :ok = Api.mint(:credits, %{character_id: b.id, amount: 100_000}, @ctx)

      {:ok, %{auction_id: id}} =
        Market.post_auction(@ctx, a, %{item_id: @weapon, count: 1, min_bid: 500, buyout: 2_000})

      assert {:error, :bid_too_low} = Market.bid(@ctx, b, %{auction_id: id, amount: 100})
      assert {:ok, %{kind: :buyout}} = Market.buy(@ctx, b, %{auction_id: id, buyout: 2_000})
      assert credits(b) == 100_000 - 2_000
      assert {:error, :not_found} = Market.buy(@ctx, b, %{auction_id: id, buyout: 2_000})
    end

    test "a character cannot buy its own listing", %{a: a} do
      :ok = Api.mint(:credits, %{character_id: a.id, amount: 100_000}, @ctx)

      {:ok, %{auction_id: id}} =
        Market.post_auction(@ctx, a, %{item_id: @weapon, count: 1, min_bid: 500, buyout: 2_000})

      assert {:error, :own_item} = Market.buy(@ctx, a, %{auction_id: id, buyout: 2_000})
    end
  end

  describe "the market hooks" do
    alias Bezgelor.Hooks.{MarketListed, MarketTraded}

    setup do
      Process.register(self(), :market_hook_probe)

      Bezgelor.Hooks.put_table(%{
        {:event, :market_listed} => [{:probe, :market_hook_probe}],
        {:event, :market_traded} => [{:probe, :market_hook_probe}]
      })

      on_exit(fn -> Bezgelor.Hooks.put_table(%{}) end)
    end

    test "a listing and a resting sell order are heard as market_listed", %{a: a} do
      :ok = Api.mint(:credits, %{character_id: a.id, amount: 100_000}, @ctx)

      {:ok, %{auction_id: id}} =
        Market.post_auction(@ctx, a, %{item_id: @weapon, count: 1, min_bid: 500, buyout: 2_000})

      assert_receive {:bezgelor_event, :market_listed,
                      %MarketListed{
                        kind: :auction,
                        item_id: @weapon,
                        auction_id: ^id,
                        buyout: 2_000,
                        price: 2_000,
                        min_bid: 500,
                        character_id: seller
                      }}

      assert seller == a.id

      {:ok, _} =
        Market.place_order(@ctx, a, %{side: :sell, item_id: @commodity, count: 10, price: 100})

      assert_receive {:bezgelor_event, :market_listed,
                      %MarketListed{
                        kind: :order,
                        side: :sell,
                        item_id: @commodity,
                        quantity: 10,
                        price: 100
                      }}
    end

    test "a sale and a trade are heard as market_traded", %{a: a, b: b} do
      :ok = Api.mint(:credits, %{character_id: a.id, amount: 100_000}, @ctx)
      :ok = Api.mint(:credits, %{character_id: b.id, amount: 100_000}, @ctx)

      {:ok, %{auction_id: id}} =
        Market.post_auction(@ctx, a, %{item_id: @weapon, count: 1, min_bid: 500, buyout: 2_000})

      {:ok, _} = Market.buy(@ctx, b, %{auction_id: id, buyout: 2_000})

      assert_receive {:bezgelor_event, :market_traded,
                      %MarketTraded{kind: :auction, item_id: @weapon, amount: 2_000, fee: fee} =
                        sale}

      assert is_integer(fee) and fee > 0
      assert sale.buyer_character_id == b.id and sale.seller_character_id == a.id

      {:ok, _} =
        Market.place_order(@ctx, a, %{side: :sell, item_id: @commodity, count: 5, price: 100})

      {:ok, _} =
        Market.place_order(@ctx, b, %{side: :buy, item_id: @commodity, count: 5, price: 100})

      assert_receive {:bezgelor_event, :market_traded,
                      %MarketTraded{kind: :trade, item_id: @commodity, quantity: 5}}
    end

    test "what rests of a partly filled order is what is announced", %{a: a, b: b} do
      :ok = Api.mint(:credits, %{character_id: b.id, amount: 100_000}, @ctx)

      {:ok, _} =
        Market.place_order(@ctx, a, %{side: :sell, item_id: @commodity, count: 3, price: 100})

      {:ok, %{filled: 3, rests: 2}} =
        Market.place_order(@ctx, b, %{side: :buy, item_id: @commodity, count: 5, price: 100})

      assert_receive {:bezgelor_event, :market_listed,
                      %MarketListed{kind: :order, side: :buy, quantity: 2}}
    end

    test "a buy order that rests is announced with its side, so a listener can tell it from a sale",
         %{b: b} do
      :ok = Api.mint(:credits, %{character_id: b.id, amount: 100_000}, @ctx)

      {:ok, _} =
        Market.place_order(@ctx, b, %{side: :buy, item_id: @commodity, count: 5, price: 100})

      assert_receive {:bezgelor_event, :market_listed, %MarketListed{kind: :order, side: :buy}}
    end
  end

  # Issue #2309.
  describe "mail_reward/3" do
    defp reward(extra \\ %{}) do
      Map.merge(
        %{
          key: "steady:10",
          subject: "Ten levels",
          message: "Well done.",
          items: [{@weapon, 1}],
          credits: 500
        },
        extra
      )
    end

    test "pays a key once, however often it is asked", %{a: a, b: b} do
      assert {:ok, :sent} = Api.mail_reward(@ctx, b.id, reward())
      for _ <- 1..3, do: assert({:ok, :already_sent} = Api.mail_reward(@ctx, b.id, reward()))

      assert [mail] = Mail.list_all(b.id)

      assert %{subject: "Ten levels", message: "Well done.", currency_amount: 500} = mail
      assert mail.sender_name == "Server"
      assert [%{item_id: @weapon, quantity: 1}] = mail.attachments

      # A deleted mail does not bring the reward back.
      Repo.delete!(mail)
      assert {:ok, :already_sent} = Api.mail_reward(@ctx, b.id, reward(%{subject: "Again"}))
      assert Mail.list_all(b.id) == []

      # Another key, another character and another module each have their own.
      assert {:ok, :sent} = Api.mail_reward(@ctx, b.id, reward(%{key: "steady:20"}))
      assert {:ok, :sent} = Api.mail_reward(@ctx, a.id, reward())
      assert {:ok, :sent} = Api.mail_reward(%{@ctx | module: :other_module}, b.id, reward())
      assert length(Mail.list_all(b.id)) == 2
    end

    test "asked from several places at once it is still paid once", %{b: b} do
      answers =
        1..6
        |> Enum.map(fn _ -> Task.async(fn -> Api.mail_reward(@ctx, b.id, reward()) end) end)
        |> Task.await_many(30_000)

      assert Enum.count(answers, &(&1 == {:ok, :sent})) == 1
      assert Enum.count(answers, &(&1 == {:ok, :already_sent})) == 5
      assert [_mail] = Mail.list_all(b.id)
    end

    test "a reward that cannot be sent keeps its key, so the next try pays", %{b: b} do
      assert {:error, {:unknown_item, 999_999_999}} =
               Api.mail_reward(@ctx, b.id, reward(%{items: [{999_999_999, 1}]}))

      assert Mail.list_all(b.id) == []
      assert {:ok, :sent} = Api.mail_reward(@ctx, b.id, reward())
      assert [_mail] = Mail.list_all(b.id)
    end

    test "the log and the event name the module", %{b: b} do
      {:ok, :sent} = Api.mail_reward(@ctx, b.id, reward())

      assert [%{details: %{"source" => "module:test_module"}}] =
               Mail.search_log(recipient_id: b.id)
    end

    test "a reward without a key, a subject or a gift is refused", %{b: b} do
      assert {:error, :bad_key} = Api.mail_reward(@ctx, b.id, reward(%{key: ""}))

      assert {:error, :bad_key} =
               Api.mail_reward(@ctx, b.id, reward(%{key: String.duplicate("k", 129)}))

      assert {:error, :nothing_to_send} =
               Api.mail_reward(@ctx, b.id, reward(%{items: [], credits: 0}))

      assert {:error, :bad_request} = Api.mail_reward(@ctx, b.id, Map.delete(reward(), :subject))
      assert {:error, :no_such_character} = Api.mail_reward(@ctx, -1, reward())
      assert Mail.list_all(b.id) == []
    end
  end

  describe "grant_title/3 and tell/3" do
    # CharacterTitle 78, "The Dauntless".
    @title 78

    test "a title is the character's from then on, and a second grant changes nothing", %{b: b} do
      assert :ok = Api.grant_title(@ctx, b.id, @title)
      assert :ok = Api.grant_title(@ctx, b.id, @title)
      {:ok, state} = BezgelorWorld.Progress.state(b.id)
      assert BezgelorWorld.Progress.Titles.owned?(state.titles, @title)
    end

    test "an unknown title or character is an error", %{b: b} do
      assert {:error, :unknown_title} = Api.grant_title(@ctx, b.id, 16_000)
      assert {:error, :no_character} = Api.grant_title(@ctx, -1, @title)
      assert {:error, :bad_request} = Api.grant_title(@ctx, b.id, "78")
    end

    test "a line for somebody who is not in the world is nobody's", %{b: b} do
      assert :ok = Api.tell(@ctx, b.id, "Hello.")
      assert {:error, :bad_request} = Api.tell(@ctx, b.id, :hello)
    end
  end

  describe "item_value/2 and open_quantity/3" do
    test "the value is the vendor's, the quantity what rests as sell orders", %{a: a} do
      assert Market.item_value(@ctx, @commodity) == BezgelorWorld.Vendor.item_value(@commodity)
      assert Market.item_value(@ctx, 999_999_999) == 0
      assert Market.open_quantity(@ctx, a, @commodity) == 0

      {:ok, _} =
        Market.place_order(@ctx, a, %{side: :sell, item_id: @commodity, count: 7, price: 100})

      assert Market.open_quantity(@ctx, a, @commodity) == 7
    end
  end
end
