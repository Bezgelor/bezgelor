defmodule BezgelorWorld.Storefront.StorefrontTest do
  @moduledoc """
  Buying from the store over the database: paid and free mode, the checks, the account items
  and Cosmic Reward Points a purchase puts in, gifts, staff changes and atomicity.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{AccountCurrencies, AccountItems, Repo, Storefront}
  alias BezgelorDb.Schema.StorePurchase
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Account.Currencies
  alias BezgelorWorld.Storefront, as: Shop
  alias BezgelorWorld.Storefront.{Catalog, Featured, Mode}

  @protobucks 11
  @omnibits 6
  @loyalty 8

  setup do
    {account, character} = account_with_character()
    ctx = %{account_id: account.id, character_id: character.id, character: character}
    # a mount (kind :mount, quality-scaled price), found by kind so the test doesn't pin a name
    offer = Catalog.offers() |> Enum.find(&(&1.kind == :mount and &1.premium_price == 18))

    on_exit(fn -> Mode.put(:paid) end)
    Mode.put(:paid)
    {:ok, account: account, character: character, ctx: ctx, offer: offer}
  end

  defp catalog_groups do
    for %World.ServerStoreOffers{offer_groups: groups} <- Shop.catalog_packets(),
        group <- groups,
        do: group
  end

  defp request(offer, overrides \\ %{}) do
    Map.merge(
      %{
        offer_id: offer.id,
        currency_id: @protobucks,
        price: offer.premium_price / 1,
        category_id: offer.category_id,
        quantity: 1,
        character_id: 0,
        friend_id: 0,
        gift_name: ""
      },
      overrides
    )
  end

  defp unique, do: System.unique_integer([:positive])

  defp result(packets),
    do: Enum.find(packets, &match?(%World.ServerStorePurchaseOfferResult{}, &1))

  describe "paid mode" do
    test "a purchase without the currency is refused and changes nothing", %{
      ctx: ctx,
      offer: offer
    } do
      {packets, _} = Shop.purchase(ctx, request(offer))

      assert %{success: false, reason: 3} = result(packets)
      assert AccountItems.list(ctx.account_id) == []
      assert Storefront.purchases(ctx.account_id) == []
      assert Currencies.balances(ctx.account_id) == %{}
    end

    test "after a GM grant the purchase spends the coins, adds the account item and earns Cosmic points",
         %{ctx: ctx, offer: offer} do
      {:ok, 100, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")

      {packets, []} = Shop.purchase(ctx, request(offer))

      assert %{success: true} = result(packets)

      assert Enum.any?(
               packets,
               &match?(
                 %World.ServerAccountItemAdd{item: %{account_item_id: id}}
                 when id == offer.account_item_id,
                 &1
               )
             )

      # the store UI waits for this to confirm
      assert Enum.any?(
               packets,
               &match?(%World.ServerAccountCurrencyGrant{type: @protobucks, new_amount: 82}, &1)
             )

      # 2 Cosmic Reward Points per premium coin of the list price
      assert Enum.any?(
               packets,
               &match?(%World.ServerAccountCurrencyGrant{type: @loyalty, new_amount: 36}, &1)
             )

      # the whole account inventory follows the add, so the client's list holds the row either way
      add = Enum.find_index(packets, &match?(%World.ServerAccountItemAdd{}, &1))
      list = Enum.find_index(packets, &match?(%World.ServerAccountItems{items: [_ | _]}, &1))
      assert is_integer(list) and list > add

      assert %World.ServerAccountItems{items: [%{account_item_id: listed}]} =
               Enum.at(packets, list)

      assert listed == offer.account_item_id

      assert %{@protobucks => 82, @loyalty => 36} = Currencies.balances(ctx.account_id)
      assert [%{account_item_id: id}] = AccountItems.list(ctx.account_id)
      assert id == offer.account_item_id

      assert [
               %StorePurchase{
                 price: 18,
                 list_price: 18,
                 mode: "paid",
                 quantity: 1,
                 status: "completed",
                 loyalty_points: 36
               }
             ] =
               Storefront.purchases(ctx.account_id)
    end

    test "an item bound to a character carries that character's realm on the wire; an unbound one stays 0",
         %{ctx: ctx} do
      bound = %{id: 1, account_item_id: 875, character_id: 33}
      unbound = %{id: 2, account_item_id: 875, character_id: nil}

      assert %{realm_id: realm, character_id: 33} = BezgelorWorld.Account.Items.wire_item(bound)
      assert realm == BezgelorCore.Realm.id()
      assert realm != 0
      assert %{realm_id: 0} = BezgelorWorld.Account.Items.wire_item(unbound)
      _ = ctx
    end

    test "Omnibits pay at the alternative price", %{ctx: ctx, offer: offer} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @omnibits, 5_000, "gm")
      req = request(offer, %{currency_id: @omnibits, price: offer.alternative_price / 1})

      {packets, _} = Shop.purchase(ctx, req)
      assert %{success: true} = result(packets)
      assert Currencies.balances(ctx.account_id)[@omnibits] == 5_000 - offer.alternative_price
    end

    test "NCoin is the same price as the other premium currency", %{ctx: ctx, offer: offer} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, 7, 18, "gm")
      {packets, _} = Shop.purchase(ctx, request(offer, %{currency_id: 7}))
      assert %{success: true} = result(packets)
      assert Currencies.balances(ctx.account_id)[7] == 0
    end

    test "a stale price (the client's catalog is older) is refused", %{ctx: ctx, offer: offer} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")
      {packets, _} = Shop.purchase(ctx, request(offer, %{price: 1.0}))
      assert %{success: false, reason: 3} = result(packets)
      assert Currencies.balances(ctx.account_id)[@protobucks] == 100
    end

    test "an unknown or switched off offer is InvalidOffer", %{ctx: ctx, offer: offer} do
      {packets, _} = Shop.purchase(ctx, request(%{offer | id: 999_999}))
      assert %{success: false, reason: 2} = result(packets)

      {:ok, _} = Storefront.put_setting(offer.id, %{active: false}, "test")
      {packets, _} = Shop.purchase(ctx, request(offer))
      assert %{success: false, reason: 2} = result(packets)
    end

    test "staff prices apply to the catalog and to the check", %{ctx: ctx, offer: offer} do
      {:ok, _} =
        Storefront.put_setting(offer.id, %{premium_price: 5, alternative_price: 50}, "test")

      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 5, "gm")

      assert Shop.offer(offer.id).premium_price == 5
      {packets, _} = Shop.purchase(ctx, request(offer, %{price: 5.0}))
      assert %{success: true} = result(packets)
      assert Currencies.balances(ctx.account_id)[@protobucks] == 0
      # loyalty points follow the list price in force
      assert Currencies.balances(ctx.account_id)[@loyalty] == 10
    end

    test "a quantity buys several account items for the total", %{ctx: ctx, offer: offer} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")

      {packets, _} =
        Shop.purchase(ctx, request(offer, %{quantity: 3, price: offer.premium_price * 3.0}))

      assert %{success: true} = result(packets)
      assert length(AccountItems.list(ctx.account_id)) == 3
      assert Currencies.balances(ctx.account_id)[@protobucks] == 100 - 54
    end

    test "a character purchase binds the item to that character", %{
      ctx: ctx,
      offer: offer,
      character: character
    } do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")
      {packets, _} = Shop.purchase(ctx, request(offer, %{character_id: character.id}))
      assert %{success: true} = result(packets)
      assert [%{character_id: id}] = AccountItems.list(ctx.account_id)
      assert id == character.id
    end

    # Production report 6 / vm1 2026-11-30: "Title: Smart Shopper" (Learning to Shop) was refused "generic"
    # with 1 Omnibit and 1 coin in the wallet and the right price.
    test "the identity the client names may be the character's unit id in the world", %{
      ctx: ctx,
      offer: offer,
      character: character
    } do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")
      unit_id = BezgelorCore.EntityId.player(character.id)

      {packets, _} = Shop.purchase(ctx, request(offer, %{character_id: unit_id}))
      assert %{success: true} = result(packets)
      assert [%{character_id: id}] = AccountItems.list(ctx.account_id)
      assert id == character.id
    end

    test "an identity that is none of the account's characters is the character in play, never another account's",
         %{ctx: ctx, offer: offer, character: character} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")
      {_other_account, other} = account_with_character()

      for named <- [other.id, 987_654_321] do
        {packets, _} = Shop.purchase(ctx, request(offer, %{character_id: named}))
        assert %{success: true} = result(packets)
      end

      assert [%{character_id: a}, %{character_id: b}] = AccountItems.list(ctx.account_id)
      assert a == character.id and b == character.id
    end

    test "a unit id names its character with none in play, whichever of the character's two ids it is",
         %{
           ctx: ctx,
           offer: offer,
           character: character
         } do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")
      ctx = %{ctx | character_id: nil, character: nil}
      first = BezgelorCore.EntityId.player(character.id)

      for unit_id <- [first, BezgelorCore.EntityId.other(first)] do
        {packets, _} = Shop.purchase(ctx, request(offer, %{character_id: unit_id}))
        assert %{success: true} = result(packets)
      end

      assert Enum.map(AccountItems.list(ctx.account_id), & &1.character_id) == [
               character.id,
               character.id
             ]
    end

    test "with no character in play such an identity is refused, and the log says why", %{
      ctx: ctx,
      offer: offer
    } do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")
      ctx = %{ctx | character_id: nil, character: nil}

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          {packets, _} = Shop.purchase(ctx, request(offer, %{character_id: 987_654_321}))
          assert %{success: false, reason: 4} = result(packets)
        end)

      assert log =~
               "refused: generic (character 987654321 is none of account #{ctx.account_id}'s, and none is in play;"

      assert AccountItems.list(ctx.account_id) == []
      assert Currencies.balances(ctx.account_id)[@protobucks] == 100
    end

    test "a quantity of 0 (a single item) buys one", %{ctx: ctx, offer: offer} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")
      {packets, _} = Shop.purchase(ctx, request(offer, %{quantity: 0}))
      assert %{success: true} = result(packets)
      assert length(AccountItems.list(ctx.account_id)) == 1
    end

    test "an unrelated quantity on a single item (76, as the client sent for Title: Smart Shopper) buys one",
         %{
           ctx: ctx,
           offer: offer
         } do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")
      {packets, _} = Shop.purchase(ctx, request(offer, %{quantity: 76}))
      assert %{success: true} = result(packets)
      assert length(AccountItems.list(ctx.account_id)) == 1
    end

    test "Title: Smart Shopper costs 1 Omnibit or 1 coin and is bought for the account (Learning to Shop)",
         %{ctx: ctx} do
      offer = Catalog.offers() |> Enum.find(&(&1.id == 875))
      assert offer.premium_price == 1 and offer.alternative_price == 1

      {:ok, _, _} = Currencies.grant(ctx.account_id, @omnibits, 5, "gm")
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 5, "gm")

      for {currency, left} <- [{@omnibits, 4}, {@protobucks, 4}] do
        {packets, _} =
          Shop.purchase(ctx, request(offer, %{currency_id: currency, price: 1.0, quantity: 1}))

        assert %{success: true} = result(packets)
        assert Currencies.balances(ctx.account_id)[currency] == left
      end

      assert [%{account_item_id: 875}, %{account_item_id: 875}] =
               AccountItems.list(ctx.account_id)
    end

    test "two purchases at once can't spend the same coins", %{ctx: ctx, offer: offer} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 18, "gm")
      parent = self()

      tasks =
        for _ <- 1..2 do
          Task.async(fn ->
            Ecto.Adapters.SQL.Sandbox.allow(Repo, parent, self())
            Shop.purchase(ctx, request(offer))
          end)
        end

      results = for t <- tasks, {packets, _} = Task.await(t), do: result(packets).success
      assert Enum.sort(results) == [false, true]
      assert Currencies.balances(ctx.account_id)[@protobucks] == 0
      assert length(AccountItems.list(ctx.account_id)) == 1
    end
  end

  describe "free mode" do
    test "prices show as 0, nothing is charged and the purchase is granted", %{
      ctx: ctx,
      offer: offer
    } do
      Mode.put(:free)

      group = Enum.find(catalog_groups(), &(&1.id == offer.id))
      [wire] = group.offers
      assert wire.price_premium == 0.0 and wire.price_alternative == 0.0
      assert Enum.all?(wire.currency_data, &(&1.price == 0.0))

      {packets, _} = Shop.purchase(ctx, request(offer, %{price: 0.0}))

      assert %{success: true} = result(packets)
      # the UI still gets its currency update
      assert Enum.any?(
               packets,
               &match?(%World.ServerAccountCurrencyGrant{type: @protobucks, new_amount: 0}, &1)
             )

      assert [%StorePurchase{price: 0, list_price: 18, mode: "free"}] =
               Storefront.purchases(ctx.account_id)

      assert Currencies.balances(ctx.account_id)[@loyalty] == 36
    end

    test "the paid price is stale in free mode", %{ctx: ctx, offer: offer} do
      Mode.put(:free)
      {packets, _} = Shop.purchase(ctx, request(offer, %{price: 18.0}))
      assert %{success: false} = result(packets)
    end
  end

  describe "gifts" do
    test "a gift goes to the recipient's pending items", %{ctx: ctx, offer: offer} do
      other = create_account("gift")
      friend = create_character!(other.id, %{name: "Giftee#{System.unique_integer([:positive])}"})
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")

      {packets, _} = Shop.purchase(ctx, request(offer, %{gift_name: friend.name}))

      assert %{success: true} = result(packets)
      # nothing for the buyer's inventory, one pending item for the friend
      assert AccountItems.list(ctx.account_id) == []
      assert [%{account_item_id: id}] = AccountItems.pending(other.id)
      assert id == offer.account_item_id

      assert [%StorePurchase{gift_to_account_id: gift_to, gift_to_character: name}] =
               Storefront.purchases(ctx.account_id)

      assert gift_to == other.id and name == friend.name
    end

    test "an unknown name and a deleted character of your own are not valid recipients", %{
      ctx: ctx,
      offer: offer
    } do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")
      gone = create_character!(ctx.account_id, %{name: "Gone#{unique()}"})
      {:ok, _} = BezgelorDb.Characters.delete_character(ctx.account_id, gone.id)

      for name <- [gone.name, "Nobody Here"] do
        {packets, _} = Shop.purchase(ctx, request(offer, %{gift_name: name}))
        assert %{success: false, reason: 18} = result(packets)
      end

      assert AccountItems.list(ctx.account_id) == []
      assert Currencies.balances(ctx.account_id)[@protobucks] == 100
    end
  end

  # The store asks which character a purchase is for; another one than the character in play
  # comes as that character's name, in the field a gift's recipient has.
  describe "a purchase for another character of the account" do
    test "is bound to that character, costs once and is no gift", %{ctx: ctx, offer: offer} do
      sibling = create_character!(ctx.account_id, %{name: "Sib#{unique()}"})
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")

      {packets, _} =
        Shop.purchase(ctx, request(offer, %{gift_name: String.upcase(sibling.name)}))

      assert %{success: true} = result(packets)
      assert [row] = AccountItems.list(ctx.account_id)
      assert row.account_item_id == offer.account_item_id
      assert row.character_id == sibling.id
      assert AccountItems.pending(ctx.account_id) == []
      assert Currencies.balances(ctx.account_id)[@protobucks] == 82

      assert [%StorePurchase{gift_to_account_id: nil, gift_to_character: nil} = purchase] =
               Storefront.purchases(ctx.account_id)

      assert purchase.price == 18

      # the chat line says who can take it
      assert for(%World.Chat.ServerChat{text: text} <- packets, do: text) ==
               [Shop.claim_hint_text(sibling.name)]
    end

    test "the character in play by name is a purchase for itself", %{
      ctx: ctx,
      offer: offer,
      character: character
    } do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")

      {packets, _} = Shop.purchase(ctx, request(offer, %{gift_name: character.name}))

      assert %{success: true} = result(packets)
      assert [%{character_id: bound}] = AccountItems.list(ctx.account_id)
      assert bound == character.id

      assert for(%World.Chat.ServerChat{text: text} <- packets, do: text) ==
               [Shop.claim_hint_text()]
    end
  end

  describe "the Account Inventory hint" do
    defp hints(packets),
      do: for(%World.Chat.ServerChat{text: text} <- packets, do: text)

    test "a purchase into the Account Inventory says once where it waits and how to claim it",
         %{ctx: ctx} do
      # Title: Smart Shopper, the purchase Learning to Shop asks for
      offer = Catalog.offers() |> Enum.find(&(&1.id == 875))
      {:ok, _, _} = Currencies.grant(ctx.account_id, @omnibits, 5, "gm")

      {packets, _} =
        Shop.purchase(ctx, request(offer, %{currency_id: @omnibits, price: 1.0, quantity: 76}))

      assert %{success: true} = result(packets)
      assert [hint] = hints(packets)
      assert hint == Shop.claim_hint_text()
      assert hint =~ "Account Inventory" and hint =~ "Bind to Character"

      # after the result the store window waits for
      assert List.last(packets) == World.Chat.ServerChat.system(hint)
    end

    test "each purchase sends its own one, also for a quantity", %{ctx: ctx, offer: offer} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")

      for overrides <- [%{}, %{}, %{quantity: 2, price: 36.0}] do
        {packets, _} = Shop.purchase(ctx, request(offer, overrides))
        assert %{success: true} = result(packets)
        assert [_] = hints(packets)
      end

      assert length(AccountItems.list(ctx.account_id)) == 4
    end

    test "a gift, a refused purchase and one at the character list send none; nobody else gets one",
         %{ctx: ctx, offer: offer} do
      test = self()
      other = create_account("hintgift")
      friend = create_character!(other.id, %{name: "Hintee#{System.unique_integer([:positive])}"})

      sibling =
        create_character!(ctx.account_id, %{name: "Sib#{System.unique_integer([:positive])}"})

      # the gift recipient is online: anything sent to their connection arrives here
      connection =
        spawn_link(fn ->
          receive_loop = fn loop ->
            receive do
              {:"$gen_cast", {:send_packet, opcode, _}} ->
                send(test, {:to_friend, opcode})
                loop.(loop)
            end
          end

          receive_loop.(receive_loop)
        end)

      :ok =
        BezgelorWorld.WorldManager.register_session(other.id, friend.id, friend.name, connection)

      on_exit(fn -> BezgelorWorld.WorldManager.unregister_session(other.id) end)

      # refused (no coins)
      {packets, _} = Shop.purchase(ctx, request(offer))
      assert %{success: false} = result(packets)
      assert hints(packets) == []

      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")

      # a gift: nothing lands in the buyer's Account Inventory
      {packets, _} = Shop.purchase(ctx, request(offer, %{gift_name: friend.name}))
      assert %{success: true} = result(packets)
      assert hints(packets) == []
      assert_receive {:to_friend, :server_pending_account_item_add}
      refute_receive {:to_friend, :server_chat}, 100

      # at the character list (no character in play) chat is not shown
      {packets, _} = Shop.purchase(%{ctx | character_id: nil, character: nil}, request(offer))
      assert %{success: true} = result(packets)
      assert hints(packets) == []

      # a purchase bound to another of the buyer's characters: the hint is in the reply to the
      # buyer's own connection only
      {packets, _} = Shop.purchase(ctx, request(offer, %{character_id: sibling.id}))
      assert [_] = hints(packets)
      refute_receive {:to_friend, :server_chat}, 100
    end
  end

  describe "the database step" do
    test "a failure after the spend rolls everything back", %{ctx: ctx, offer: offer} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")

      params = %{
        offer_id: offer.id,
        offer_name: offer.name,
        quantity: 1,
        currency_id: @protobucks,
        price: 18,
        list_price: 18,
        mode: :paid,
        # AccountItem rows are plain integers; this one is not, so the item insert fails
        account_item_ids: ["not an id"],
        loyalty_points: 36
      }

      assert {:error, {:account_item, _changeset}} = Storefront.purchase(ctx.account_id, params)
      assert AccountCurrencies.balance(ctx.account_id, @protobucks) == 100
      assert AccountCurrencies.balance(ctx.account_id, @loyalty) == 0
      assert Storefront.purchases(ctx.account_id) == []
    end

    test "insufficient funds roll back and report it", %{ctx: ctx, offer: offer} do
      params = %{
        offer_id: offer.id,
        offer_name: offer.name,
        quantity: 1,
        currency_id: @protobucks,
        price: 18,
        list_price: 18,
        mode: :paid,
        account_item_ids: [offer.account_item_id],
        loyalty_points: 36
      }

      assert {:error, :insufficient_funds} = Storefront.purchase(ctx.account_id, params)
      assert AccountItems.list(ctx.account_id) == []
    end
  end

  describe "the catalog packets" do
    test "categories, offers and finalise; switched off offers are left out", %{offer: offer} do
      {:ok, _} = Storefront.put_setting(offer.id, %{active: false}, "test")

      [%World.ServerStoreCategories{categories: categories} | rest] = Shop.catalog_packets()
      assert [%World.ServerStoreFinalise{} | offer_packets] = Enum.reverse(rest)
      assert Enum.all?(offer_packets, &match?(%World.ServerStoreOffers{}, &1))
      groups = Enum.flat_map(offer_packets, & &1.offer_groups)

      refute Enum.any?(groups, &(&1.id == offer.id))
      assert length(groups) == Shop.active_count()
      assert Enum.any?(categories, &(&1.category_id == 31 and &1.visible))
      # its own category, and the featured one only for the page's offers
      assert Enum.all?(groups, fn g -> match?([{_cat, i} | _] when i > 0, g.categories) end)
      assert Enum.all?(groups, &(length(&1.categories) <= 2))
    end

    test "the purchase history lists the account's purchases", %{ctx: ctx, offer: offer} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @protobucks, 100, "gm")
      {_, _} = Shop.purchase(ctx, request(offer))

      assert %World.ServerStorePurchaseHistory{
               purchases: [%{name: name, price: 18, currency_id: @protobucks}]
             } =
               Shop.history_packet(ctx.account_id)

      assert name == offer.name
    end
  end

  # Bug report 4: every category showed and none had an offer. The client drops a message over
  # its size limit; ServerStoreOffers (and the ServerRealmEncrypted envelope it travels in) has no
  # entry in the client's size table, so the limit is the default 0x1FFFE = 131,070 bytes
  # (0x140335ec0, used by the receive path 0x140331990). The whole list was one 560 KB packet.
  test "the offers come in packets far under the client's per-message limit of 131,070 bytes" do
    packets = for %World.ServerStoreOffers{} = p <- Shop.catalog_packets(), do: p

    assert length(packets) > 50
    assert Enum.sum(Enum.map(packets, &length(&1.offer_groups))) == Shop.active_count()

    for packet <- packets do
      {:ok, writer} = World.ServerStoreOffers.write(packet, BezgelorProtocol.PacketWriter.new())
      size = writer |> BezgelorProtocol.PacketWriter.to_binary() |> byte_size()
      assert length(packet.offer_groups) <= 20
      assert size < 65_535
    end

    # categories first, finalise last, the offers between
    assert [%World.ServerStoreCategories{} | rest] = Shop.catalog_packets()
    assert %World.ServerStoreFinalise{} = List.last(rest)
  end

  # Bug report 3: the store window said the catalog was unavailable. The client's
  # StorefrontLib.GetCategoryTree lists only categories whose parent is the root 26
  # (0x1404eae60); ours had parent 0, so the tree was empty and BuildNavigation showed
  # Storefront_ErrorCatalogUnavailable.
  test "the top-level categories hang under the client's root category 26, none under 0" do
    [%World.ServerStoreCategories{categories: categories} | _] = Shop.catalog_packets()
    top = Enum.filter(categories, &(&1.parent_category_id == 26))
    ids = MapSet.new(categories, & &1.category_id)

    assert Enum.map(top, & &1.name) == [
             "Beginner Basics",
             "Mounts",
             "Pets",
             "Style",
             "Housing",
             "Account",
             "Fun and Utility"
           ]

    assert Enum.any?(top, & &1.visible)

    # The featured category is the one exception: parent 0, so no tab (see Catalog.wire_parent_id/1).
    assert Enum.map(Enum.filter(categories, &(&1.parent_category_id == 0)), & &1.category_id) ==
             [Catalog.featured_category_id()]

    # Every other category's parent is a category we send.
    for c <- categories,
        c.parent_category_id not in [0, 26],
        do: assert(c.parent_category_id in ids)

    refute 26 in ids
  end

  describe "the Featured Items page (category 76)" do
    test "the category is sent, named for the page, and kept out of the navigation" do
      [%World.ServerStoreCategories{categories: categories} | _] = Shop.catalog_packets()
      [featured] = Enum.filter(categories, &(&1.category_id == Catalog.featured_category_id()))

      assert featured.name == "Featured Items"
      assert featured.parent_category_id == 0
      assert featured.visible
    end

    test "the page's offers also name the featured category, at 1-based positions in page order" do
      featured_id = Catalog.featured_category_id()

      groups =
        for %World.ServerStoreOffers{offer_groups: gs} <- Shop.catalog_packets(),
            group <- gs,
            do: group

      page = for g <- groups, {^featured_id, pos} <- g.categories, do: {g.id, pos}
      assert length(page) in 8..12
      assert Enum.sort(Enum.map(page, &elem(&1, 1))) == Enum.to_list(1..length(page))

      # the page is Featured.select over the active offers, in its order
      expected = Featured.select(Enum.filter(Shop.catalog().offers, & &1.active))

      assert Enum.map(Enum.sort_by(page, &elem(&1, 1)), &elem(&1, 0)) ==
               Enum.map(expected, & &1.id)

      # every group keeps its own category first; the featured one is added only to the page's offers
      page_ids = Enum.map(page, &elem(&1, 0))

      for g <- groups do
        assert [{_own, own_index} | rest] = g.categories
        assert own_index > 0
        assert Enum.all?(rest, &match?({^featured_id, _}, &1))
        assert length(rest) == if(g.id in page_ids, do: 1, else: 0)
      end
    end
  end

  # Bug report 4, second cause: the client's catalog sweep (0x14044e0d0, armed by the finalise) erases
  # every offer whose expiry, or whose every currency entry's end time, is not in the future. We sent 0
  # for both, so one frame after the finalise every group was gone (see World.ServerStoreOffers).
  describe "offer times" do
    @filetime_unix_epoch 116_444_736_000_000_000
    @day 864_000_000_000

    defp now_filetime, do: @filetime_unix_epoch + System.os_time(:second) * 10_000_000

    setup do
      on_exit(fn -> Application.delete_env(:bezgelor_world, :storefront_offer_lifetime_days) end)
    end

    test "every offer and every currency entry ends in the future, the same moment for the whole catalog" do
      groups = catalog_groups()
      wires = for group <- groups, wire <- group.offers, do: wire

      assert length(wires) == Shop.active_count()
      expiries = wires |> Enum.map(& &1.expires_at) |> Enum.uniq()
      assert [expiry] = expiries
      assert expiry > now_filetime() + 13 * @day and expiry < now_filetime() + 15 * @day

      for wire <- wires do
        assert wire.currency_data != []
        assert Enum.all?(wire.currency_data, &(&1.ends_at == expiry))
      end
    end

    test "the lifetime is configurable, cut to what the client's 32-bit timer holds, and 0 sends 0" do
      Application.put_env(:bezgelor_world, :storefront_offer_lifetime_days, 3)
      assert_in_delta Shop.offer_expiry(), now_filetime() + 3 * @day, 2 * @day / 100

      Application.put_env(:bezgelor_world, :storefront_offer_lifetime_days, 400)
      assert_in_delta Shop.offer_expiry(), now_filetime() + 24 * @day, 2 * @day / 100

      Application.put_env(:bezgelor_world, :storefront_offer_lifetime_days, 0)
      assert Shop.offer_expiry() == 0
      [wire] = Enum.find(catalog_groups(), &(&1.id == hd(Catalog.offers()).id)).offers
      assert wire.expires_at == 0 and Enum.all?(wire.currency_data, &(&1.ends_at == 0))
    end

    test "the catalog's stats count the packets and bytes that go out" do
      packets = Shop.catalog_packets()
      stats = Shop.catalog_stats(packets)

      assert stats.packets == length(packets)
      assert stats.offer_packets == length(packets) - 2
      assert stats.groups == Shop.active_count()
      assert stats.largest < stats.bytes and stats.bytes > 500_000
    end
  end
end
