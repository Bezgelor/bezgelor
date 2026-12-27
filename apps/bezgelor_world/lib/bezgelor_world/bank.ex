defmodule BezgelorWorld.Bank do
  @moduledoc """
  The personal bank: who is a banker, how many bank bag slots a character has,
  what the next one costs, and whether an item move touches the bank. Pure
  functions over client table data and designed values; the item moves
  themselves are `BezgelorWorld.Inventory` (the bank is InventoryLocation 2,
  its bags EquippedItem BankBag0-9 = 21-30), run by the item handlers.

  ## What the client does and what the server supplies

  The client opens and closes the bank window itself (interaction type 0x42,
  `Bank`; `ShowBank` / `HideBank`). The server supplies:

    * the bank's contents (the player's items at InventoryLocation 2, sent in
      ServerPlayerCreate like every other stored item);
    * the number of bank bag slots: the client's `GameLib.GetNumBankBagSlots()`
      is the reward property BankSlots (RewardPropertyType 13), sent in
      ServerRewardPropertySet. Slots beyond it are locked in the window, the
      next one shows the store-unlock button (`StorefrontLib.BankSlots`);
    * the answers to item moves (ServerItemMove / Swap / StackCountUpdate).

  ## Bank bag slots

  Retail grants the slots by premium tier (RewardPropertyPremiumModifier,
  property 13: 2 for the free tiers, 3 to 9 for subscribers) plus the
  ExtraBankSlots entitlement (Entitlement 27, `maxCount` 8) bought from the
  store, for the character that takes it or for the whole account, as the
  account item's row says. A character has the free tier's #{2} slots, those
  from the store that are its own or its account's, and those it bought itself
  with credits at the designed price `slot_price/1`. Maximum #{10}: BankBag0-9.
  `BezgelorWorld.Bank.Slots` is the one place that counts them.

  ## Access

  A bank move needs the player to be interacting with a banker: a creature
  whose Creature2 `activationFlags` has bit 0 (the Banker NPCs and the
  Personal Depositron terminals) within reach (GameFormula 237, the mailbox
  range). `NpcHandler` records the unit on interaction type 0x42 and clears it
  on any other interaction (including the client's close, type 0x65).
  """

  alias BezgelorData.Store

  import Bitwise

  @interaction_bank 0x42
  # Creature2.activationFlags bit 0: Banker NPCs and Personal Depositron terminals
  # (every spawned creature with it is one; guild banks are bit 15).
  @flag_banker 0x1

  # InventoryLocation / EquippedItem
  @location_equipped 0
  @location_bank 2
  @bank_bag_first 21
  @bank_bag_last 30

  # RewardPropertyPremiumModifier 30 (premium system 1, tier 0, BankSlots): the
  # free tier's bank bag slots.
  @base_bag_slots 2
  # Entitlement 27 (ExtraBankSlots) maxCount
  @max_bought 8
  # RewardPropertyType.BankSlots
  @reward_property_bank_slots 13
  # EntitlementType.ExtraBankSlots
  @entitlement_extra_bank_slots 27

  # Designed price of the n-th bought slot: 5 gold times n (copper; 10 000
  # copper = 1 gold). 5, 10, ... 40 gold, 180 gold for all eight.
  @slot_price_step 50_000

  @doc "InteractionType.Bank."
  def interaction_type, do: @interaction_bank

  @doc "RewardPropertyType.BankSlots (what GetNumBankBagSlots reads)."
  def reward_property, do: @reward_property_bank_slots

  @doc "EntitlementType.ExtraBankSlots."
  def entitlement, do: @entitlement_extra_bank_slots

  @doc "The free bank bag slots every character has."
  def base_bag_slots, do: @base_bag_slots

  @doc "How many bank bag slots can be bought."
  def max_bought, do: @max_bought

  @doc "The most bank bag slots there are (BankBag0-9)."
  def max_bag_slots, do: @base_bag_slots + @max_bought

  @doc "Is this creature a banker (Creature2.activationFlags bit 0)?"
  @spec banker?(non_neg_integer() | nil) :: boolean()
  def banker?(creature_id) when is_integer(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{activationFlags: flags}} when is_integer(flags) -> (flags &&& @flag_banker) != 0
      _ -> false
    end
  end

  def banker?(_), do: false

  @doc "The free bank bag slots plus `bought` ones, from the store and with credits (`Bank.Slots`)."
  @spec bag_slots(non_neg_integer()) :: pos_integer()
  def bag_slots(bought), do: @base_bag_slots + min(max(bought, 0), @max_bought)

  @doc """
  The price in copper of the next bank bag slot for a character that has bought
  `bought`, or `:none` when all of them are bought.
  """
  @spec slot_price(non_neg_integer()) :: pos_integer() | :none
  def slot_price(bought) when bought >= @max_bought, do: :none
  def slot_price(bought), do: (bought + 1) * slot_price_step()

  @doc """
  The price step of a bought slot in copper
  (`config :bezgelor_world, :bank_slot_price_step`, 5 gold by default).
  """
  def slot_price_step,
    do: Application.get_env(:bezgelor_world, :bank_slot_price_step, @slot_price_step)

  @doc "Is `index` an EquippedItem bank bag slot (BankBag0-9)?"
  @spec bank_bag_index?(non_neg_integer()) :: boolean()
  def bank_bag_index?(index), do: index in @bank_bag_first..@bank_bag_last

  @doc """
  May a bag go into EquippedItem slot `index` for a character with
  `slots` bank bag slots? Inventory bag slots (17-20) always; bank bag slots
  only up to the unlocked ones.
  """
  @spec bag_slot_unlocked?(non_neg_integer(), non_neg_integer()) :: boolean()
  def bag_slot_unlocked?(index, slots) do
    not bank_bag_index?(index) or index - @bank_bag_first < slots
  end

  @doc """
  Does moving an item `from` -> `to` (`%{location:, bag_index:}`) touch the
  bank (its contents or a bank bag slot)? Such moves need an open bank.
  """
  @spec touches_bank?(map(), map()) :: boolean()
  def touches_bank?(from, to), do: bank_location?(from) or bank_location?(to)

  defp bank_location?(%{location: @location_bank}), do: true

  defp bank_location?(%{location: @location_equipped, bag_index: index}),
    do: bank_bag_index?(index)

  defp bank_location?(_), do: false
end
