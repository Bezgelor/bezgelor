defmodule BezgelorWorld.Warplots.Tokens do
  @moduledoc """
  A warparty's boss tokens: what the Boss Summoner plug summons its boss with (`BezgelorData.Warplots.boss_tokens/0`).

  They are items of the warparty's bank (`Guild.Bank`, the one tab of a guild of type 3), and come from:

    * the **Warplot Vendor** of the warplot (Creature2 56121), who sells three of them for War Coins: Item2 flag 0x200
      makes the price War Coins, which are the warparty's. The token goes straight to the bank;
    * the **bosses** of the veteran dungeons and raids (`BezgelorData.Warplots.token_drops/1`), whose tokens a member
      puts there.

  The client asks for the list (ClientWarPartyBossTokensRequest) when it opens the window of the warplot battle, and
  shows and uses only the tokens it is told of.
  """

  alias BezgelorData.Warplots, as: Data
  alias BezgelorDb.Guilds
  alias BezgelorDb.Warplots, as: Db
  alias BezgelorProtocol.Packets.World.Guild.Messages, as: G
  alias BezgelorWorld.Guild.{Bank, Manager}
  alias BezgelorWorld.Vendor
  alias BezgelorWorld.Warplots
  alias BezgelorWorld.Warplots.Rules

  require Logger

  # Vendor prices name War Coins with currency 15.
  @war_coins 15

  # The most of one purchase: a stack.
  @most 100

  @doc "The list the client asks for: the tokens of warparty `guild_id`, none for someone who is not in it."
  @spec list(integer(), integer()) :: struct()
  def list(guild_id, character_id) do
    tokens =
      if match?({:warparty, _}, Warplots.relation(guild_id, character_id)),
        do: held(guild_id),
        else: []

    %G.WarPartyBossTokens{id: guild_id, tokens: tokens}
  end

  @doc "The boss tokens in a warparty's bank, `[{item_id, count}]` in the order of the table."
  @spec held(integer()) :: [{pos_integer(), pos_integer()}]
  def held(guild_id) do
    counts =
      for item <- Guilds.bank_items(guild_id, 0), reduce: %{} do
        acc -> Map.update(acc, item.item_id, item.quantity, &(&1 + item.quantity))
      end

    for %{item_id: item_id} <- Data.boss_tokens(), count = counts[item_id], do: {item_id, count}
  end

  @doc "The War Coins an item costs at a vendor, or nil when its price is another currency."
  @spec price(non_neg_integer()) :: pos_integer() | nil
  def price(item_id) do
    case Vendor.buy_price(item_id) do
      [{@war_coins, coins}, _] when coins > 0 -> coins
      _ -> nil
    end
  end

  @doc """
  A member buys `count` of an item priced in War Coins: the warparty pays and the item goes to its bank, in one
  transaction. Spending the coins asks for the permission to add plugs, what they are for (designed: no permission of
  the client's is about the vendor). `:ok` or `{:error, reason}`.
  """
  @spec buy(map(), pos_integer(), pos_integer()) :: :ok | {:error, atom()}
  def buy(%{id: cid, name: name}, item_id, count) do
    with coins when is_integer(coins) <- price(item_id) || {:error, :not_for_war_coins},
         true <- count in 1..@most || {:error, :count},
         %{id: gid} = guild <- Warplots.warparty(cid) || {:error, :no_warparty},
         true <- Rules.may?(Warplots.relation(gid, cid), :add_plug) || {:error, :no_permission},
         {:ok, {left, packets}} <- pay(gid, cid, item_id, count, coins * count) do
      Logger.info(
        "[Warplot] #{name} buys #{count} x item #{item_id} for #{coins * count} War Coins of #{guild.name}: #{left} left"
      )

      Manager.bank_changed(gid, %{war_coins: left, tab_packets: packets})
      :ok
    end
  end

  defp pay(gid, cid, item_id, count, coins) do
    Guilds.transaction(fn ->
      case Db.adjust_war_coins(gid, -coins) do
        {:ok, left} -> {left, Bank.put!(gid, item_id, count, cid)}
        {:error, reason} -> Guilds.rollback(reason)
      end
    end)
  end

  @doc """
  The spell of a boss token a member chose in the battle window (ClientCastGuildBossToken): `{:ok, spell4_id}` when the
  warparty has the token, or `{:error, reason}`. What the battle asks of the caster is the spell's own prerequisite.
  """
  @spec castable(integer(), integer(), non_neg_integer()) ::
          {:ok, pos_integer()} | {:error, atom()}
  def castable(guild_id, character_id, item_id) do
    with %{spell4_id: spell} <- Data.token_of_item(item_id) || {:error, :no_such_token},
         {:warparty, _} = relation <- Warplots.relation(guild_id, character_id),
         true <- Rules.may?(relation, :activate_plug) || {:error, :may_not_summon},
         true <- List.keymember?(held(guild_id), item_id, 0) || {:error, :no_such_token} do
      {:ok, spell}
    else
      :visitor -> {:error, :no_warparty}
      refused -> refused
    end
  end

  @doc """
  A boss was summoned with a token: it is taken from the warparty's bank. `:ok`, or `{:error, reason}` when it is gone
  by then (the boss stays: only one is out at a time, so a warparty gains no more than that one).
  """
  @spec spend(integer(), pos_integer(), integer()) :: :ok | {:error, atom()}
  def spend(gid, item_id, cid) do
    case Guilds.transaction(fn -> Bank.take!(gid, item_id, 1, cid) end) do
      {:ok, packets} ->
        Logger.info("[Warplot] boss token #{item_id} of warparty #{gid} used by #{cid}")
        Manager.bank_changed(gid, %{tab_packets: packets})
        :ok

      {:error, reason} ->
        Logger.warning(
          "[Warplot] boss token #{item_id} of warparty #{gid} not taken: #{inspect(reason)}"
        )

        {:error, reason}
    end
  end

  @doc "What the member is told when a purchase is refused."
  @spec refusal(atom()) :: String.t()
  def refusal(:insufficient), do: "Your warparty does not have enough War Coins."
  def refusal(:no_warparty), do: Warplots.refusal(:no_warparty)
  def refusal(:no_permission), do: "Your warparty rank may not spend War Coins."
  def refusal(:no_such_token), do: "Your warparty does not have that boss token."
  def refusal(:may_not_summon), do: "Your warparty rank may not use plugs."
  def refusal(:not_in_world), do: "That is not possible here."
  def refusal(:cannot_deposit_bank_item), do: "The warparty bank is full."
  def refusal(_), do: "You can't buy that right now."
end
