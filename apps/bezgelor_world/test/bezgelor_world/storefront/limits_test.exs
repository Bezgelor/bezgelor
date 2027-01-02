defmodule BezgelorWorld.Storefront.LimitsTest do
  @moduledoc """
  A purchase that gives an entitlement with a maximum: sold while a character of the receiving
  account can take all of it, else refused before anything is charged.

  The offers are retail's: 1547 (one bank slot, AccountItem 93, for the character that takes it),
  2509 (a bundle with two of them), 1550 (a costume slot, AccountItem 78, for the account) and 1748
  (service tokens, no entitlement).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{
    AccountCurrencies,
    AccountItems,
    Accounts,
    Authorization,
    Characters,
    CharacterServices,
    Entitlements,
    Storefront
  }

  alias BezgelorDb.Authorization.Sync
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Account.{Currencies, Items}
  alias BezgelorWorld.Storefront, as: Shop
  alias BezgelorWorld.Storefront.{Catalog, Limits, Mode}

  @protobucks 11
  @bank 27
  @costume 3
  @bank_offer 1547
  @bank_bundle 2509
  @costume_offer 1550
  # A character slot (Entitlement 12), the Aurin Engineer (62) and the Chua Warrior (61), and a
  # pack of two character slots, a bank slot, Fortune Coins and three items.
  @tier_offers [{1545, 12}, {2720, 62}, {2721, 61}]
  @adventure_pack 2615

  setup do
    {account, character} = account_with_character()
    Application.put_env(:bezgelor_world, :storefront_catalog, :retail)
    Catalog.reload()
    Mode.put(:paid)

    on_exit(fn ->
      Mode.put(:paid)
      Application.put_env(:bezgelor_world, :storefront_catalog, :designed)
      Catalog.reload()
    end)

    {:ok, _, _} = Currencies.grant(account.id, @protobucks, 50_000, "test")
    {:ok, account: account, character: character, ctx: ctx(account, character)}
  end

  defp ctx(account, character),
    do: %{account_id: account.id, character_id: character.id, character: character}

  defp buy(ctx, offer_id, overrides \\ %{}) do
    offer = Shop.offer(offer_id)
    assert offer, "offer #{offer_id} is not in the catalog"
    quantity = Map.get(overrides, :quantity, 1)

    request =
      Map.merge(
        %{
          offer_id: offer.id,
          currency_id: @protobucks,
          price: offer.premium_price * quantity / 1,
          category_id: offer.category_id,
          quantity: quantity,
          character_id: 0,
          friend_id: 0,
          gift_name: ""
        },
        overrides
      )

    {packets, _} = Shop.purchase(ctx, request)
    packets
  end

  defp sold?(packets),
    do: Enum.any?(packets, &match?(%World.ServerStorePurchaseOfferResult{success: true}, &1))

  # Everything a purchase could change, for the accounts named.
  defp state(account_ids) do
    for id <- account_ids do
      %{
        balances: Currencies.balances(id),
        ledger: Enum.map(AccountCurrencies.transactions(id, limit: 200), & &1.id),
        purchases: Enum.map(Storefront.purchases(id), & &1.id),
        items: Enum.map(AccountItems.list(id), & &1.id),
        pending: Enum.map(AccountItems.pending(id), & &1.id),
        entitlements: Entitlements.list_account(id)
      }
    end
  end

  # The purchase is refused with this store error, says nothing else and changes nothing.
  defp assert_refused(ctx, offer_id, overrides \\ %{}, error \\ 4, accounts \\ []) do
    accounts = [ctx.account_id | accounts]
    before = state(accounts)

    assert [%World.ServerStorePurchaseOfferResult{success: false, reason: ^error}] =
             buy(ctx, offer_id, overrides)

    assert state(accounts) == before
  end

  test "a character with every bank slot of the store is sold no other", %{
    ctx: ctx,
    character: c
  } do
    :ok = Entitlements.set_character(c.id, @bank, 7)
    assert sold?(buy(ctx, @bank_offer))
    # The one that waits in the account inventory counts.
    assert_refused(ctx, @bank_offer)

    [row] = AccountItems.list(ctx.account_id)
    Items.take(ctx, row.id)
    assert Entitlements.list_character(c.id) == %{@bank => 8}
    assert_refused(ctx, @bank_offer)
  end

  test "a bundle is sold only when all of it can be taken", %{ctx: ctx, character: c} do
    :ok = Entitlements.set_character(c.id, @bank, 7)
    assert_refused(ctx, @bank_bundle)

    :ok = Entitlements.set_character(c.id, @bank, 6)
    assert sold?(buy(ctx, @bank_bundle))
  end

  test "slots bought with credits and slots of the account count too", %{ctx: ctx, character: c} do
    :ok = CharacterServices.set_bank_slots_bought(c.id, 5)
    :ok = Entitlements.set_account(ctx.account_id, @bank, 3)
    assert_refused(ctx, @bank_offer)

    :ok = Entitlements.set_account(ctx.account_id, @bank, 2)
    assert sold?(buy(ctx, @bank_offer))
  end

  test "another character of the account with room is enough, unless the purchase names the full one",
       %{ctx: ctx, account: account, character: c} do
    :ok = Entitlements.set_character(c.id, @bank, 8)
    assert_refused(ctx, @bank_offer)

    other = create_character!(account.id)
    assert sold?(buy(ctx, @bank_offer))
    assert_refused(ctx, @bank_offer, %{character_id: c.id})

    :ok = Entitlements.set_character(other.id, @bank, 8)
    assert_refused(ctx, @bank_offer)
  end

  test "a deleted character has no room to offer", %{ctx: ctx, account: account, character: c} do
    :ok = Entitlements.set_character(c.id, @bank, 8)
    other = create_character!(account.id)
    {:ok, _} = BezgelorDb.Characters.delete_character(account.id, other.id)
    assert_refused(ctx, @bank_offer)
  end

  test "a pending item counts", %{ctx: ctx, character: c} do
    :ok = Entitlements.set_character(c.id, @bank, 7)
    {:ok, _} = AccountItems.add_pending(ctx.account_id, 93)
    assert_refused(ctx, @bank_offer)
  end

  test "an item bound to another character does not count for this one", %{
    ctx: ctx,
    account: account,
    character: c
  } do
    other = create_character!(account.id)
    :ok = Entitlements.set_character(c.id, @bank, 7)
    :ok = Entitlements.set_character(other.id, @bank, 7)
    {:ok, _} = AccountItems.add(account.id, 93, character_id: other.id)
    assert sold?(buy(ctx, @bank_offer, %{character_id: c.id}))
    assert_refused(ctx, @bank_offer)
  end

  test "an item bound to a deleted character does not count, nobody can take it", %{
    ctx: ctx,
    account: account
  } do
    other = create_character!(account.id)
    :ok = Entitlements.set_account(account.id, @costume, 7)
    {:ok, _} = AccountItems.add(account.id, 78, character_id: other.id)
    assert_refused(ctx, @costume_offer)

    {:ok, _} = Characters.delete_character(account.id, other.id)
    assert sold?(buy(ctx, @costume_offer))
    assert_refused(ctx, @costume_offer)
  end

  test "the quantity counts", %{ctx: ctx} do
    assert_refused(ctx, @bank_offer, %{quantity: 9})
    assert sold?(buy(ctx, @bank_offer, %{quantity: 8}))
  end

  # The store's character picker names the other character as it names the recipient of a gift.
  test "a bank slot for another character of the account goes by that character", %{
    ctx: ctx,
    account: account,
    character: c
  } do
    other = create_character!(account.id, %{name: "Banker#{System.unique_integer([:positive])}"})
    :ok = Entitlements.set_character(c.id, @bank, 8)

    assert_refused(ctx, @bank_offer, %{gift_name: c.name})
    assert sold?(buy(ctx, @bank_offer, %{gift_name: other.name}))

    # It is the other character's: the buyer can't take it.
    [row] = AccountItems.list(ctx.account_id)
    Items.take(ctx, row.id)
    assert Entitlements.list_character(c.id) == %{@bank => 8}

    Items.take(ctx(account, other), row.id)
    assert Entitlements.list_character(other.id) == %{@bank => 1}
    assert AccountItems.list(ctx.account_id) == []
  end

  test "a gift goes by the recipient's account and costs nothing when it is refused", %{ctx: ctx} do
    other = create_account("limitgift")
    friend = create_character!(other.id, %{name: "Limitee#{System.unique_integer([:positive])}"})
    :ok = Entitlements.set_character(friend.id, @bank, 7)

    assert_refused(ctx, @bank_bundle, %{gift_name: friend.name}, 18, [other.id])

    # The buyer's own slots don't matter.
    :ok = Entitlements.set_character(ctx.character_id, @bank, 8)
    :ok = Entitlements.set_character(friend.id, @bank, 6)
    assert sold?(buy(ctx, @bank_bundle, %{gift_name: friend.name}))
    assert_refused(ctx, @bank_bundle, %{gift_name: friend.name}, 18, [other.id])
  end

  test "a costume slot goes by the account's count", %{ctx: ctx, character: c} do
    # An old count of the character's own does not take the account's room.
    :ok = Entitlements.set_character(c.id, @costume, 8)
    :ok = Entitlements.set_account(ctx.account_id, @costume, 7)
    assert sold?(buy(ctx, @costume_offer))
    assert_refused(ctx, @costume_offer)
  end

  test "the free store refuses it too", %{ctx: ctx, character: c} do
    Mode.put(:free)
    :ok = Entitlements.set_character(c.id, @bank, 8)
    assert_refused(ctx, @bank_offer, %{price: 0.0})
  end

  describe "what the account's tier gives it already" do
    # The Player role makes an account Signature.
    defp signature!(account_id) do
      ExUnit.CaptureIO.capture_io(fn -> Sync.run() end)
      Accounts.grant_default_role(Accounts.get_by_id(account_id))
      assert Authorization.has_permission?(account_id, "account.signature")
    end

    test "is not sold to it, and nothing is stored for it", %{ctx: ctx} do
      signature!(ctx.account_id)

      for {offer, entitlement} <- @tier_offers do
        assert_refused(ctx, offer)
        refute Map.has_key?(Entitlements.list_account(ctx.account_id), entitlement)
      end
    end

    test "is sold to an account of the other tier, once for a combination", %{ctx: ctx} do
      if role = Authorization.get_role_by_name("Player"),
        do: Authorization.remove_role(Accounts.get_by_id(ctx.account_id), role)

      refute Authorization.has_permission?(ctx.account_id, "account.signature")
      for {offer, _} <- @tier_offers, do: assert(sold?(buy(ctx, offer)), "offer #{offer}")

      assert_refused(ctx, 2720)
      assert_refused(ctx, 2721)
      assert sold?(buy(ctx, 1545))
    end

    test "does not hold back a pack that gives other things too", %{ctx: ctx} do
      signature!(ctx.account_id)
      assert sold?(buy(ctx, @adventure_pack))
    end

    test "counts only when the purchase gives nothing else" do
      tier = %{12 => 12, 61 => 1, 62 => 1}
      assert [%{entitlement_id: 12, tier: 12, account: 1}] = Limits.of([133], tier)
      assert [%{tier: 12}, %{tier: 1}] = Limits.of([133, 2184], tier)
      assert [%{tier: 0}, %{tier: 0}] = Limits.of([133, 93], tier)
      assert [%{tier: 0}] = Limits.of([133, 249], tier)
      assert [%{tier: 0}] = Limits.of([133])
    end
  end

  test "an offer without an entitlement has no limit" do
    assert Limits.of([249, 206, 190]) == []
  end

  test "whose the entitlement is comes from the item" do
    assert [%{entitlement_id: @bank, max: 8, account: 3, character: 2, bank_slots?: true} = limit] =
             Limits.of([93, 92, 93, 249])

    assert limit.units[93] == {:character, 1}
    assert limit.units[92] == {:account, 3}

    # A disabled entitlement is given to nobody, so it has no limit to reach (AccountItem 26).
    assert Limits.of([26]) == []
  end
end
