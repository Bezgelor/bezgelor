defmodule BezgelorWorld.Bank.Slots do
  @moduledoc """
  How many bank bag slots a character has: the free ones, those from the store
  (ExtraBankSlots, Entitlement 27) and those the character bought with credits
  (`characters.bank_slots_bought`), ten at most. A slot from the store belongs to
  the character that took it or to every character of the account, as the account
  item's own row says (`BezgelorWorld.Account.Entitlements.item_scope/1`).

  The one count for the bank's locks (`BezgelorWorld.Bank.Access`), for the bank
  window at world entry and after a purchase (reward property 13), and for the
  chat command and the portal (`BezgelorWorld.Services`).
  """

  alias BezgelorDb.CharacterServices
  alias BezgelorProtocol.Packets.World.ServerRewardPropertySet
  alias BezgelorWorld.Bank

  @type t :: %{
          own: non_neg_integer(),
          account: non_neg_integer(),
          claimed: non_neg_integer(),
          total: pos_integer()
        }

  @doc """
  A character's slots: `own` bought with credits, `account` from the store for
  the whole account, `claimed` from the store for this character, `total` it can
  use.
  """
  @spec of(integer() | nil) :: t()
  def of(character_id) do
    %{own: own, account: account, claimed: claimed} =
      (character_id && CharacterServices.bank_slots(character_id, Bank.entitlement())) ||
        %{own: 0, account: 0, claimed: 0}

    %{
      own: own,
      account: account,
      claimed: claimed,
      total: Bank.bag_slots(own + account + claimed)
    }
  end

  @doc """
  The character's part of the entitlement, as the client is told it: the slots it
  bought with credits and those it took from the store, without the account's.
  """
  @spec client_count(integer() | nil) :: non_neg_integer()
  def client_count(character_id) do
    %{own: own, claimed: claimed} = of(character_id)
    own + claimed
  end

  @doc "The packet that tells the client's bank window how many slots are open."
  @spec packet(integer() | nil) :: ServerRewardPropertySet.t()
  def packet(character_id), do: ServerRewardPropertySet.with_bank_slots(of(character_id).total)
end
