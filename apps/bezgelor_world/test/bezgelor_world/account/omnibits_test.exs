defmodule BezgelorWorld.Account.OmniBitsTest do
  use BezgelorDb.DataCase

  import Ecto.Query

  alias BezgelorDb.Schema.AccountCurrencyTransaction
  alias BezgelorProtocol.Packets.World.{ServerAccountCurrencyGrant, ServerLootNotify, ServerOmnibitsWeeklyBonus}
  alias BezgelorWorld.Account.OmniBits

  # Every OmniBits transaction of the account dated `at`.
  defp backdate(account_id, at) do
    from(t in AccountCurrencyTransaction, where: t.account_id == ^account_id and t.currency_id == 6)
    |> BezgelorDb.Repo.update_all(set: [inserted_at: DateTime.truncate(at, :second)])
  end

  # The result of `fun` and the database queries it made.
  defp queries(fun) do
    # Repo telemetry runs in the caller, including for unrelated tasks using the same database.
    id = make_ref()

    :ok =
      :telemetry.attach(
        id,
        [:bezgelor_db, :repo, :query],
        fn _, _, _, {caller, ref} -> if self() == caller, do: send(caller, {:query, ref}) end,
        {self(), id}
      )

    try do
      result = fun.()
      {result, count_queries(id, 0)}
    after
      :telemetry.detach(id)
    end
  end

  defp count_queries(id, n) do
    receive do
      {:query, ^id} -> count_queries(id, n + 1)
    after
      0 -> n
    end
  end

  test "a drop is 1 OmniBit, 3 for a Signature account (2 as its bonus), one more with the Cosmic drop rate" do
    assert OmniBits.split(0, 0, false, 120) == {1, 0}
    assert OmniBits.split(0, 1, false, 360) == {1, 2}
    assert OmniBits.split(0, 0, true, 120) == {2, 0}
    assert OmniBits.split(0, 1, true, 360) == {2, 2}
  end

  test "the week's limit (120, Signature 360) cuts the base first, then the bonus, and nothing past it" do
    assert OmniBits.weekly_limit(0) == 120 and OmniBits.weekly_limit(1) == 360
    assert OmniBits.split(119, 0, true, 120) == {1, 0}
    assert OmniBits.split(358, 1, false, 360) == {1, 1}
    assert OmniBits.split(360, 1, false, 360) == {0, 0}
  end

  test "the OmniBits burst out of the player, one bit per OmniBit" do
    [notify] = OmniBits.pinata(77, 3)
    assert notify.owner_unit_id == 77 and notify.explosion
    assert length(notify.items) == 3
    assert Enum.all?(notify.items, &(&1.type == :account_currency and &1.item_id == 6 and &1.amount == 1))
    assert OmniBits.pinata(nil, 3) == []
  end

  describe "the Cosmic Reward \"OmniBit Drop Rate\"" do
    # Entitlement 35 (CosmicRewardsOmnibitDropRate): the reward of Cosmic track 13 (AccountItem 174),
    # claimed by the player; Cosmic Reward Points alone don't give it.
    test "is the entitlement, not a Cosmic Reward Points balance" do
      {account, _character} = account_with_character()
      {:ok, _} = BezgelorDb.AccountCurrencies.add(account.id, 8, 56_000, "test")
      refute OmniBits.cosmic?(account.id)

      :ok = BezgelorDb.Entitlements.set_account(account.id, 35, 1)
      assert OmniBits.cosmic?(account.id)
    end
  end

  describe "a kill" do
    # A Thursday: the week began at the Wednesday 10:00 UTC reset.
    @now ~U[2026-12-03 12:00:00Z]

    test "drops 1 OmniBit at once, then nothing for a minute; the tooltip value leaves 119 of 120" do
      {account, _character} = account_with_character()

      assert [grant, %ServerLootNotify{owner_unit_id: 77}, %ServerOmnibitsWeeklyBonus{earned: earned}] =
               OmniBits.earn(account.id, 77, @now)

      assert %ServerAccountCurrencyGrant{type: 6, new_amount: 1, signature_bonus: 0} = grant
      # The client shows GameFormula 1251 (100 000) x reward property 33 (1.0 for Basic) minus this.
      assert OmniBits.client_weekly_max(0) == 100_000
      assert OmniBits.client_weekly_max(1) == 200_000
      assert earned == 100_000 - 119

      backdate(account.id, @now)
      assert OmniBits.earn(account.id, 77, DateTime.add(@now, 59)) == []
      assert [_, _, _] = OmniBits.earn(account.id, 77, DateTime.add(@now, 61))
    end

    test "costs one query when the week is used up (no tier, no balance lookups)" do
      {account, _character} = account_with_character()
      {:ok, _} = BezgelorDb.AccountCurrencies.add(account.id, 6, 360, "experience")
      backdate(account.id, DateTime.add(@now, -3600))

      assert queries(fn -> OmniBits.earn(account.id, 77, @now) end) == {[], 1}
    end

    test "a Basic account past its 120 costs the week's query and the tier's, nothing more" do
      {account, _character} = account_with_character()
      {:ok, _} = BezgelorDb.AccountCurrencies.add(account.id, 6, 120, "experience")
      backdate(account.id, DateTime.add(@now, -3600))

      {result, n} = queries(fn -> OmniBits.earn(account.id, 77, @now) end)
      assert result == []
      {_tier, tier_queries} = queries(fn -> BezgelorWorld.Account.Tier.of(account.id) end)
      assert n == 1 + tier_queries
    end

    test "costs one query inside the minute after a drop" do
      {account, _character} = account_with_character()
      {:ok, _} = BezgelorDb.AccountCurrencies.add(account.id, 6, 1, "experience")
      backdate(account.id, DateTime.add(@now, -30))

      assert queries(fn -> OmniBits.earn(account.id, 77, @now) end) == {[], 1}
    end
  end

  describe "never in the way of world entry or a kill" do
    test "world entry without an account sends no weekly packet and does not raise" do
      assert OmniBits.weekly_packets(nil) == []
    end

    test "a kill for an account that is gone drops nothing and does not raise (the zone keeps running)" do
      assert OmniBits.earn(-1, 77, DateTime.utc_now()) == []
    end
  end
end
