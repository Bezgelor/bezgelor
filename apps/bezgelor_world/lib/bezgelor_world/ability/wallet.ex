defmodule BezgelorWorld.Ability.Wallet do
  @moduledoc """
  The credits an AMP respec costs: what the character has and taking it away.
  With `config :bezgelor_world, :ability_store, :memory` (the zone tests) the
  credits are kept in an ETS table (`set_memory/2`), otherwise they are the
  character's credits in the database, changed the way vendors change them
  (`BezgelorWorld.Vendor.apply_currency/2`, which also yields the
  ServerCombatReward packets that update the client's money).
  """

  require Logger

  @credits 1
  @table __MODULE__

  @doc "Publish an AMP charge that was committed with the build, outside its transaction."
  @spec committed_charge(integer(), non_neg_integer(), non_neg_integer() | nil) :: [struct()]
  def committed_charge(_character_id, _amount, nil), do: []

  def committed_charge(character_id, amount, balance) do
    BezgelorWorld.EconomyEvents.currency(character_id, @credits, -amount, balance, :ability)
    [BezgelorProtocol.Packets.World.ServerCombatReward.currency(@credits, balance)]
  end

  @doc "The character's credits (copper)."
  @spec credits(integer()) :: non_neg_integer()
  def credits(character_id) do
    case store() do
      :memory ->
        ensure_table()

        case :ets.lookup(@table, character_id) do
          [{_, amount}] -> amount
          [] -> 0
        end

      :db ->
        Map.get(BezgelorDb.Inventory.money(character_id), @credits, 0)
    end
  end

  @doc """
  Take `amount` credits. `{:ok, packets}` (ServerCombatReward structs for the
  client's money), `{:error, :insufficient}` (nothing is taken) or
  `{:error, :unavailable}`: the database refused the write (the zone process calls this, so a raise
  would stop the zone for everyone in it). Nothing is taken then either.
  """
  @spec charge(integer(), non_neg_integer()) ::
          {:ok, [struct()]} | {:error, :insufficient | :unavailable}
  def charge(_character_id, 0), do: {:ok, []}

  def charge(character_id, amount) do
    if credits(character_id) < amount do
      {:error, :insufficient}
    else
      case store() do
        :memory ->
          :ets.insert(@table, {character_id, credits(character_id) - amount})
          {:ok, []}

        :db ->
          try do
            {:ok,
             BezgelorWorld.Vendor.apply_currency(character_id, [{@credits, -amount}], :ability)}
          rescue
            error ->
              Logger.error(
                "[Wallet] charging #{amount} credits to character #{character_id} failed: " <>
                  Exception.message(error)
              )

              {:error, :unavailable}
          end
      end
    end
  end

  @doc """
  `charge/2` as part of a transaction that is open (`BezgelorWorld.Zone.PendingSaves`): `{:error, :insufficient_credits}`
  leaves it whole, and what the database refuses raises, which rolls it back.
  """
  @spec pay(integer(), pos_integer()) :: {:ok, [struct()]} | {:error, :insufficient_credits}
  def pay(character_id, amount) do
    if credits(character_id) < amount,
      do: {:error, :insufficient_credits},
      else: {:ok, BezgelorWorld.Vendor.apply_currency(character_id, [{@credits, -amount}], :ability)}
  end

  @doc "Are the credits the character's in the database?"
  @spec stored?() :: boolean()
  def stored?, do: store() == :db

  @doc "Set a character's credits in the in-memory wallet (tests)."
  @spec set_memory(integer(), non_neg_integer()) :: :ok
  def set_memory(character_id, amount) do
    ensure_table()
    :ets.insert(@table, {character_id, amount})
    :ok
  end

  defp store, do: Application.get_env(:bezgelor_world, :ability_store, :db)

  defp ensure_table do
    if :ets.whereis(@table) == :undefined do
      caller = self()

      spawn(fn ->
        try do
          :ets.new(@table, [:named_table, :public, :set])
        rescue
          ArgumentError -> :already_created
        end

        send(caller, {@table, :ready})
        Process.sleep(:infinity)
      end)

      receive do
        {@table, :ready} -> :ok
      after
        1_000 -> :ok
      end
    end

    :ok
  end
end
