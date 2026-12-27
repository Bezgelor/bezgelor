defmodule BezgelorWorld.Account.Entitlements do
  @moduledoc """
  Entitlements (NexusForever `EntitlementManager`, `AccountEntitlementManager`,
  `CharacterEntitlementManager`): counted unlocks such as CostumeSlots,
  AdditionalCostumeUnlocks, BaseCharacterSlots or ExtraBankSlots.

  A count belongs to an **account** or to a **character**. An account item says
  whose it gives (AccountItem.tbl `entitlementScopeEnum`: 1 the character that
  takes it, 2 the account, `item_scope/1`); anything else goes by the
  Entitlement.tbl `flags` (bit 0: character). What a character has is both
  counts together. `maxCount` caps it; a disabled entitlement (bit 1) can't be
  changed. Changes are checked as NexusForever does (not above the
  maximum, not below zero), stored, sent to the client
  (ServerAccountEntitlement / ServerEntitlement) and, when a reward property
  uses the entitlement, followed by ServerPremiumRewards with the new property
  values (`BezgelorWorld.Account.Rewards`).

  Every function takes a context `%{account_id: id, character_id: id | nil}`.
  Changing a character entitlement needs a character.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorDb.Entitlements, as: Db
  alias BezgelorProtocol.Packets.World.{ServerAccountEntitlement, ServerEntitlement}
  alias BezgelorWorld.Account.{Rewards, Tier}
  alias BezgelorWorld.{Bank, WorldManager}

  require Logger

  @character 1
  @disabled 2

  @type ctx :: %{required(:account_id) => integer(), optional(:character_id) => integer() | nil, optional(any()) => any()}
  @type error :: :unknown | :disabled | :over_max | :below_zero | :no_character

  @doc "`:account` or `:character` for an entitlement id, or `:error`."
  @spec scope(integer()) :: :account | :character | :error
  def scope(id) do
    case Store.get_entitlement(id) do
      {:ok, %{flags: flags}} -> if (flags &&& @character) != 0, do: :character, else: :account
      :error -> :error
    end
  end

  @doc """
  The scope an account item's own row gives its entitlement: `entitlementScopeEnum`
  1 is the character that takes it, 2 the account, and 0 or absent the
  entitlement's own flags (`scope/1`).
  """
  @spec item_scope(map()) :: :account | :character | :error
  def item_scope(%{entitlementId: id} = entry) do
    case Map.get(entry, :entitlementScopeEnum) do
      1 -> :character
      2 -> :account
      _ -> scope(id)
    end
  end

  @doc "All of Entitlement.tbl, `[%{id, max, scope, disabled?}]`."
  @spec definitions() :: [map()]
  def definitions do
    for e <- Store.list(:entitlements) |> Enum.sort_by(& &1.id) do
      %{
        id: e.id,
        max: e.maxCount,
        scope: if((e.flags &&& @character) != 0, do: :character, else: :account),
        disabled?: (e.flags &&& @disabled) != 0,
        name_text_id: Map.get(e, :localizedTextIdName, 0)
      }
    end
  end

  @doc "The counts a context has: `%{account: %{id => n}, character: %{id => n}}`."
  @spec counts(ctx()) :: Rewards.entitlements()
  def counts(ctx) do
    %{
      account: Db.list_account(ctx.account_id),
      character: if(ctx[:character_id], do: Db.list_character(ctx.character_id), else: %{})
    }
  end

  @doc """
  One entitlement's count for this context, as the client counts it: the
  account's and the character's counts together, never above the maximum (0 for
  an unknown id).
  """
  @spec count(ctx(), integer()) :: non_neg_integer()
  def count(ctx, id) do
    case Store.get_entitlement(id) do
      {:ok, %{maxCount: max}} -> min(stored(ctx, id, :account) + stored(ctx, id, :character), max)
      :error -> 0
    end
  end

  @doc "The count stored in one scope for this context (0 when it has none)."
  @spec stored(ctx(), integer(), :account | :character) :: non_neg_integer()
  def stored(ctx, id, :account), do: ctx.account_id |> Db.list_account() |> Map.get(id, 0)

  def stored(%{character_id: c}, id, :character) when c != nil,
    do: c |> Db.list_character() |> Map.get(id, 0)

  def stored(_ctx, _id, :character), do: 0

  @doc """
  Change an entitlement's count by `delta` (positive or negative) in its scope
  (`:scope` in `opts` overrides the entitlement's own). Returns the new count in
  that scope and the packets for the client: of the character `:to` in `opts`, else
  of the account's character in the world.
  """
  @spec add(ctx(), integer(), integer(), keyword()) ::
          {:ok, non_neg_integer(), [struct()]} | {:error, error()}
  def add(ctx, id, delta, opts \\ []) do
    scope = opts[:scope]

    with {:ok, _entry, scope} <- fetch(ctx, id, scope),
         :ok <- check_add(ctx, id, delta, scope) do
      store(ctx, id, scope, stored(ctx, id, scope) + delta, opts[:to])
    end
  end

  @doc """
  Whether `delta` may be added in `scope` (`nil` for the entitlement's own): not
  below zero, and not above the maximum. A character's count is checked with the
  account's counts together, since that is what the client counts; taking away
  is never refused for being over the maximum.
  """
  @spec check_add(ctx(), integer(), integer(), :account | :character | nil) ::
          :ok | {:error, error()}
  def check_add(ctx, id, delta, scope \\ nil) do
    with {:ok, entry, scope} <- fetch(ctx, id, scope),
         :ok <- check_enabled(entry),
         :ok <- check_change(entry, ctx, id, delta, scope) do
      :ok
    end
  end

  @doc "Set an entitlement's count (admin and GM tools)."
  @spec set(ctx(), integer(), non_neg_integer()) :: {:ok, non_neg_integer(), [struct()]} | {:error, error()}
  def set(ctx, id, amount) do
    with {:ok, entry, scope} <- fetch(ctx, id),
         :ok <- check_range(entry, amount) do
      store(ctx, id, scope, amount)
    end
  end

  @doc "The packets that describe the whole account state at login: every count."
  @spec all_account_packets(ctx()) :: [struct()]
  def all_account_packets(ctx) do
    for {id, count} <- Enum.sort(Db.list_account(ctx.account_id)),
        do: %ServerAccountEntitlement{entitlement_id: id, count: count}
  end

  defp fetch(ctx, id, scope \\ nil) do
    case Store.get_entitlement(id) do
      :error ->
        {:error, :unknown}

      {:ok, entry} ->
        scope = scope || if((entry.flags &&& @character) != 0, do: :character, else: :account)

        if scope == :character and ctx[:character_id] == nil,
          do: {:error, :no_character},
          else: {:ok, entry, scope}
    end
  end

  defp check_enabled(%{flags: flags}), do: if((flags &&& @disabled) != 0, do: {:error, :disabled}, else: :ok)

  defp check_range(_entry, amount) when amount < 0, do: {:error, :below_zero}
  defp check_range(%{maxCount: max}, amount) when amount > max, do: {:error, :over_max}
  defp check_range(_entry, _amount), do: :ok

  defp check_change(entry, ctx, id, delta, :account),
    do: check_range(entry, stored(ctx, id, :account) + delta)

  defp check_change(entry, ctx, id, delta, :character) do
    own = stored(ctx, id, :character)

    cond do
      own + delta < 0 ->
        {:error, :below_zero}

      delta > 0 and own + stored(ctx, id, :account) + delta > entry.maxCount ->
        {:error, :over_max}

      true ->
        :ok
    end
  end

  defp store(ctx, id, scope, amount, to \\ nil) do
    packet =
      case scope do
        :account ->
          Db.set_account(ctx.account_id, id, amount)
          %ServerAccountEntitlement{entitlement_id: id, count: amount}

        :character ->
          Db.set_character(ctx.character_id, id, amount)

          # For the bank's slots the client is told one count: these and the ones bought with credits.
          count =
            if id == Bank.entitlement(),
              do: Bank.Slots.client_count(ctx.character_id),
              else: amount

          %ServerEntitlement{entitlement: id, count: count}
      end

    rewards = reward_packet(ctx, id, to)
    packets = if rewards.properties == [], do: [packet], else: [packet, rewards]

    Logger.info("[Entitlement] #{scope} entitlement #{id} is now #{amount}",
      account_id: ctx.account_id,
      character_id: ctx[:character_id]
    )

    :telemetry.execute([:bezgelor, :account, :entitlement], %{count: amount}, %{id: id, scope: scope})
    {:ok, amount, packets}
  end

  # The bank window's slots are the account's and the character's own together, so they come from
  # the bank's own count, for the character whose client is told.
  defp reward_packet(ctx, id, to) do
    character_id = to || online_character(ctx.account_id) || ctx[:character_id]

    if id == Bank.entitlement() and character_id != nil do
      Bank.Slots.packet(character_id)
    else
      Rewards.packet(Tier.of(ctx.account_id), counts(ctx), only_entitlements: [id])
    end
  end

  defp online_character(account_id) do
    case WorldManager.get_session(account_id) do
      %{character_id: id} -> id
      _ -> nil
    end
  end
end
