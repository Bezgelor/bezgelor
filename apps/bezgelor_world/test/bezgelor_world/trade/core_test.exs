defmodule BezgelorWorld.Trade.CoreTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.Packets.World.{
    ServerItemError,
    ServerP2PTradeInvite,
    ServerP2PTradeItemRemoved,
    ServerP2PTradeResult,
    ServerP2PTradeUpdateItem,
    ServerP2PTradeUpdateMoney
  }

  alias BezgelorWorld.Trade.Core

  @a %{character_id: 1, guid: 0x2000_0001, name: "Alice"}
  @b %{character_id: 2, guid: 0x2000_0002, name: "Bob"}

  defp new, do: Core.new(77, @a, @b, 0)

  defp open do
    {:ok, core, _} = Core.accept_invite(new(), :b, 10)
    core
  end

  defp item(guid, item_id \\ 100, quantity \\ 1), do: %{guid: guid, item_id: item_id, quantity: quantity}

  defp sent(effects, who), do: for({:send, ^who, packet} <- effects, do: packet)
  defp results(effects, who), do: for(%ServerP2PTradeResult{} = r <- sent(effects, who), do: {r.result, r.cancelled})
  defp events(effects), do: for({:event, name, attrs} <- effects, do: {name, attrs})

  describe "the invite" do
    test "the target gets the prompt with the inviter's unit id" do
      assert [{:send, :b, %ServerP2PTradeInvite{inviter_unit_id: 0x2000_0001}}] = Core.invite(new())
    end

    test "accepting opens the window for both and starts the trade" do
      {:ok, core, effects} = Core.accept_invite(new(), :b, 10)
      assert core.phase == :open
      assert results(effects, :both) == [{:player_accepted_invite, false}]
      assert [{:trade_started, _}] = events(effects)
    end

    test "only the target can accept, and only an invite" do
      assert {:error, :not_invited} = Core.accept_invite(new(), :a, 10)
      assert {:error, :not_invited} = Core.accept_invite(open(), :b, 10)
    end

    test "declining tells the initiator, ends the trade and says nothing to the decliner" do
      {:ok, core, effects} = Core.decline_invite(new(), :b)
      assert core.phase == :closed
      assert results(effects, :a) == [{:player_declined_invite, true}]
      assert sent(effects, :b) == []
      assert {:end, :declined} in effects
      assert [{:trade_declined, %{reason: :declined}}] = events(effects)
    end

    test "the initiator cancelling an unanswered invite closes the target's prompt too" do
      {:ok, core, effects} = Core.cancel(new(), :cancelled, :a)
      assert core.phase == :closed
      assert results(effects, :a) == [{:player_canceled, true}]
      assert results(effects, :b) == [{:player_canceled, true}]
      assert [{:trade_declined, %{phase: :invited}}] = events(effects)
    end
  end

  describe "offers" do
    test "an item goes to both players as a trade entry and numbers each player's list" do
      {:ok, core, effects} = Core.add_item(open(), :a, item(11, 500, 3), 8)
      assert [%{guid: 11, index: 0}] = core.a.items

      assert [
               %ServerP2PTradeUpdateItem{
                 trade_index: 0,
                 owner_unit_id: 0x2000_0001,
                 item_id: 500,
                 item_guid: 11,
                 quantity: 3
               }
             ] = sent(effects, :both)

      {:ok, core, effects} = Core.add_item(core, :a, item(12), 8)
      assert [%{index: 0}, %{index: 1}] = core.a.items
      assert [%ServerP2PTradeUpdateItem{trade_index: 1}] = sent(effects, :both)

      {:ok, core, _} = Core.add_item(core, :b, item(21), 8)
      assert [%{index: 0}] = core.b.items
    end

    test "the limit and duplicates are refused" do
      {:ok, core, _} = Core.add_item(open(), :a, item(1), 2)
      {:ok, core, _} = Core.add_item(core, :a, item(2), 2)
      assert {:error, :too_many_items} = Core.add_item(core, :a, item(3), 2)
      assert {:error, :duplicate_item} = Core.add_item(core, :b, item(1), 2)
      assert {:error, :not_open} = Core.add_item(new(), :a, item(1), 2)
    end

    test "removing an item tells both; an item not offered is refused" do
      {:ok, core, _} = Core.add_item(open(), :a, item(1), 8)
      assert {:error, :not_offered} = Core.remove_item(core, :b, 1)
      {:ok, core, effects} = Core.remove_item(core, :a, 1)
      assert core.a.items == []
      assert [%ServerP2PTradeItemRemoved{item_guid: 1}] = sent(effects, :both)
    end

    test "money goes to both against the owner's unit id; an unchanged amount says nothing" do
      {:ok, core, effects} = Core.set_credits(open(), :b, 250)
      assert core.b.credits == 250
      assert [%ServerP2PTradeUpdateMoney{unit_id: 0x2000_0002, credits: 250}] = sent(effects, :both)
      assert {:ok, ^core, []} = Core.set_credits(core, :b, 250)
    end
  end

  describe "committing" do
    test "the first commit locks, the second runs the exchange" do
      {:ok, core, _} = Core.add_item(open(), :a, item(1), 8)
      {:ok, core, effects} = Core.commit(core, :a)
      assert results(effects, :both) == [{:initiator_committed, false}]
      refute :execute in effects

      {:ok, core, effects} = Core.commit(core, :b)
      assert results(effects, :both) == [{:target_committed, false}]
      assert :execute in effects
      assert core.a.committed? and core.b.committed?
    end

    test "a second commit by the same player takes it back" do
      {:ok, core, _} = Core.set_credits(open(), :a, 5)
      {:ok, core, _} = Core.commit(core, :a)
      {:ok, core, effects} = Core.commit(core, :a)
      assert results(effects, :both) == [{:initiator_uncommitted, false}]
      refute core.a.committed?
    end

    test "any change unlocks both players, then shows the change" do
      {:ok, core, _} = Core.set_credits(open(), :a, 5)
      {:ok, core, _} = Core.commit(core, :a)
      {:ok, core, _} = Core.commit(core, :b)
      assert core.a.committed? and core.b.committed?

      {:ok, core, effects} = Core.add_item(core, :b, item(9), 8)
      refute core.a.committed? or core.b.committed?

      assert [
               {:send, :both, %ServerP2PTradeResult{result: :initiator_uncommitted}},
               {:send, :both, %ServerP2PTradeResult{result: :target_uncommitted}},
               {:send, :both, %ServerP2PTradeUpdateItem{}}
             ] = effects
    end

    test "a partner's change unlocks me too" do
      {:ok, core, _} = Core.set_credits(open(), :a, 5)
      {:ok, core, _} = Core.commit(core, :a)
      {:ok, core, effects} = Core.set_credits(core, :b, 1)
      refute core.a.committed?
      assert {:initiator_uncommitted, false} in results(effects, :both)
    end

    test "an empty trade can't be committed" do
      {:ok, core, effects} = Core.commit(open(), :a)
      assert results(effects, :a) == [{:nothing_to_trade, false}]
      refute core.a.committed?
    end

    test "offers for the exchange" do
      {:ok, core, _} = Core.add_item(open(), :a, item(1), 8)
      {:ok, core, _} = Core.add_item(core, :a, item(2), 8)
      {:ok, core, _} = Core.set_credits(core, :b, 40)

      assert {%{character_id: 1, item_ids: [1, 2], credits: 0}, %{character_id: 2, item_ids: [], credits: 40}} =
               Core.offers(core)
    end
  end

  describe "ending" do
    test "completed tells both, with the trade's numbers" do
      {:ok, core, _} = Core.add_item(open(), :a, item(1, 55, 4), 8)
      {:ok, core, _} = Core.set_credits(core, :b, 40)
      {:ok, core, effects} = Core.completed(core, 5_010)
      assert core.phase == :closed
      assert results(effects, :both) == [{:finished_success, true}]
      assert {:end, :completed} in effects

      assert [
               {:trade_completed,
                %{items_out: [[55, 4]], items_in: [], credits_out: 0, credits_in: 40, duration_s: 5}}
             ] = events(effects)
    end

    for {reason, code} <- [
          cancelled: :player_canceled,
          death: :player_canceled,
          combat: :player_canceled,
          timeout: :player_canceled,
          range: :missing_player,
          zone_change: :missing_player,
          error: :db_failed
        ] do
      test "cancel for #{reason} tells both with #{code}" do
        {:ok, core, effects} = Core.cancel(open(), unquote(reason), :a)
        assert core.phase == :closed
        assert results(effects, :a) == [{unquote(code), true}]
        assert results(effects, :b) == [{unquote(code), true}]
        assert {:end, unquote(reason)} in effects
        assert [{:trade_cancelled, %{reason: unquote(reason), phase: :open, by: :a}}] = events(effects)
      end
    end

    test "a player who logs out is not written to" do
      {:ok, _core, effects} = Core.cancel(open(), :logout, :a)
      assert sent(effects, :a) == []
      assert results(effects, :b) == [{:player_log_out, true}]
    end

    test "a closed trade can't be cancelled again" do
      {:ok, core, _} = Core.cancel(open(), :cancelled, :a)
      assert {:error, :closed} = Core.cancel(core, :cancelled, :b)
    end
  end

  describe "a refused exchange" do
    defp committed do
      {:ok, core, _} = Core.add_item(open(), :a, item(1), 8)
      {:ok, core, _} = Core.add_item(core, :b, item(2), 8)
      {:ok, core, _} = Core.set_credits(core, :a, 90)
      {:ok, core, _} = Core.commit(core, :a)
      {:ok, core, _} = Core.commit(core, :b)
      core
    end

    test "a full bag unlocks both, keeps the window open and tells the player with the full bag" do
      {:ok, core, effects} = Core.refused(committed(), {:inventory_full, 2})
      assert core.phase == :open
      refute core.a.committed? or core.b.committed?
      assert [%ServerItemError{error_code: :item_inventory_full}] = sent(effects, :b)
      assert [{:trade_refused, %{reason: :inventory_full, blame_character_id: 2}}] = events(effects)
      refute Enum.any?(effects, &match?({:end, _}, &1))
    end

    test "money that is gone is taken out of the offer" do
      {:ok, core, effects} = Core.refused(committed(), {:insufficient_funds, 1})
      assert core.a.credits == 0
      assert core.phase == :open
      assert Enum.any?(sent(effects, :both), &match?(%ServerP2PTradeUpdateMoney{unit_id: 0x2000_0001, credits: 0}, &1))
    end

    test "an item that vanished or is refused is taken out of the offer" do
      {:ok, core, effects} = Core.refused(committed(), {:item_missing, 2, 2})
      assert core.b.items == []
      assert %ServerP2PTradeItemRemoved{item_guid: 2} in sent(effects, :both)

      {:ok, core, _} = Core.refused(committed(), {:item_refused, 1, 1, :soulbound})
      assert core.a.items == []
      assert core.phase == :open
    end

    test "a conflict with another write, or writes still waiting, keep the trade open to try again" do
      for reason <- [:conflict, :timeout] do
        {:ok, core, _} = Core.refused(committed(), reason)
        assert core.phase == :open
        assert length(core.a.items) == 1
      end
    end

    test "anything else cancels" do
      {:ok, core, effects} = Core.refused(committed(), :db_error)
      assert core.phase == :closed
      assert {:end, :error} in effects
    end
  end
end
