defmodule BezgelorWorld.Handler.AccountHandler do
  @moduledoc """
  The account inventory messages (`BezgelorWorld.Account.Items`) and dye items
  (`BezgelorWorld.Account.Unlocks`). Handlers aren't told their opcode, so each
  message has its own module, registered in `BezgelorWorld.HandlerRegistration`:

    * `Take` - ClientAccountItemTake (0x0839)
    * `Claim` - ClientPendingAccountItemClaim (0x0233): works at the character list and in
      the world, because the client claims a pending item before it chooses a character
    * `GiftReturn`, `GiftByIdentity`, `GiftToFriend` - ClientAccountItemGiftReturn
      (0x07C6), ClientAccountItemGiftByIdentity (0x03F2),
      ClientAccountItemGiftToAccountFriend (0x03F1): refused (no gifting)
    * `GenericUnlock` - ClientItemGenericUnlock (0x0400): the player uses a dye
      item from its bags (NexusForever `ClientItemGenericUnlockHandler`)
  """

  alias BezgelorProtocol.Packets.World.ClientAccount
  alias BezgelorWorld.Account.{Items, Unlocks}
  alias BezgelorWorld.Appearance.Session
  alias BezgelorWorld.Inventory

  require Logger

  defmodule Take do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state) do
      Session.run(:client_account_item_take, ClientAccount, payload, state, fn ctx, %{id: id} ->
        Items.take(ctx, id)
      end)
    end
  end

  defmodule Claim do
    @moduledoc false
    # A claim works at the character list too (the client's pending items are drawn there, and it
    # claims one before it has a character), so the message runs with the account alone when the
    # player is not in the world, as the storefront's account messages do.
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.Packets.World.ClientAccount
    alias BezgelorWorld.Account.Items
    alias BezgelorWorld.Appearance.Session

    require Logger

    @impl true
    def handle(payload, state) do
      run(:client_pending_account_item_claim, payload, state)
    end

    defp run(opcode, payload, state) do
      session = state.session_data

      with {:ok, request} <- ClientAccount.read(opcode, payload),
           account_id when is_integer(account_id) <- session[:account_id] do
        ctx =
          if Map.get(session, :in_world, false) and is_integer(session[:character_id]),
            do: Session.ctx(state),
            else: %{account_id: account_id, character_id: nil, character: nil, session: session}

        Logger.metadata(account_id: account_id, character_id: ctx.character_id)
        {packets, effects} = Items.claim(ctx, request.transaction_id)
        Session.finish(state, packets, effects)
      else
        {:error, reason} ->
          Logger.warning("[AccountItem] could not read #{opcode}: #{inspect(reason)}")
          {:ok, state}

        _ ->
          Logger.debug("[AccountItem] #{opcode} without an account")
          {:ok, state}
      end
    end
  end

  defmodule GiftReturn do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state) do
      Session.run(:client_account_item_gift_return, ClientAccount, payload, state, fn _ctx, _message ->
        {Items.refuse_return(), []}
      end)
    end
  end

  defmodule GiftByIdentity do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state) do
      Session.run(:client_account_item_gift_by_identity, ClientAccount, payload, state, fn _ctx, _message ->
        {Items.refuse_gift(), []}
      end)
    end
  end

  defmodule GiftToFriend do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state) do
      Session.run(:client_account_item_gift_to_account_friend, ClientAccount, payload, state, fn _ctx, _message ->
        {Items.refuse_gift(), []}
      end)
    end
  end

  defmodule GenericUnlock do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state) do
      Session.run(:client_item_generic_unlock, ClientAccount, payload, state, fn ctx, message ->
        BezgelorWorld.Handler.AccountHandler.use_dye_item(ctx, message)
      end)
    end
  end

  @doc """
  Use the dye item at an item location (NexusForever `ClientItemGenericUnlockHandler`):
  its GenericUnlockSet unlocks for the account and, when something new was
  unlocked, the item is used up (one from the stack), with ItemUpdateReason
  GenericUnlock. An item that unlocks nothing, or only what the account already
  has, is left alone.
  """
  @spec use_dye_item(map(), %{location: integer(), bag_index: integer()}) :: {[struct()], [atom()]}
  def use_dye_item(ctx, %{location: location, bag_index: bag_index}) do
    model = Inventory.load(ctx.character_id)

    with %{item_id: item_id} = item <- Inventory.get_item(model, location, bag_index),
         set when set > 0 <- BezgelorData.Store.item_generic_unlock_set(item_id) do
      case Unlocks.unlock_set(ctx.account_id, set) do
        {:ok, packets} ->
          {consume_packets(model, item, location, bag_index), [:items_changed]}
          |> then(fn {used, effects} -> {packets ++ used, effects} end)

        {_status, packets} ->
          {packets, []}
      end
    else
      _ ->
        Logger.warning("[Unlock] item at #{location}/#{bag_index} doesn't unlock anything", character_id: ctx.character_id)
        {[], []}
    end
  end

  defp consume_packets(model, item, location, bag_index) do
    result =
      if item.quantity > 1,
        do: {:ok, Inventory.set_stack_count(model, item, item.quantity - 1, :generic_unlock)},
        else: Inventory.delete(model, {location, bag_index}, :generic_unlock)

    with {:ok, model} <- result,
         {:ok, packets} <- Inventory.commit(model) do
      packets
    else
      error ->
        Logger.error("[Unlock] could not use up the dye item: #{inspect(error)}")
        []
    end
  end
end
