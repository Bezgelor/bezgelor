defmodule BezgelorWorld.Ability.Matrix do
  @moduledoc """
  Buying Primal Matrix nodes: the checks the zone makes before `BezgelorData.PrimalMatrix.add/2` and the
  payment. The essences (account currencies) and the character's nodes change in one transaction, so a
  refused save costs nothing. `BezgelorWorld.Zone.SpecHooks` applies the result to the player.

  Who may buy: a character of level 50, alive and out of combat. The client's text asks for "a level 50
  character on your account", but its window is covered by the character's own level, so a lower
  character has no way to save (our reading). The nodes are the character's, the essences the account's.
  """

  alias BezgelorData.PrimalMatrix
  alias BezgelorDb.Characters
  alias BezgelorWorld.Account.Currencies

  @doc """
  Buy `additions` (`[{node_id, times}]`) for `character`. Returns its nodes after it, what it paid and
  the packets with the new balances.
  """
  @spec buy(map(), BezgelorWorld.Ability.Loadout.ctx(), [{non_neg_integer(), non_neg_integer()}]) ::
          {:ok, PrimalMatrix.allocations(), %{pos_integer() => pos_integer()}, [struct()]}
          | {:error, atom()}
  def buy(character, ctx, additions) do
    old = PrimalMatrix.allocations(character)

    with :ok <- allowed(ctx),
         {:ok, new, cost} <- PrimalMatrix.add(old, additions),
         {:ok, packets} <- pay(character, old, new, cost, additions) do
      {:ok, new, cost, packets}
    end
  end

  defp allowed(%{alive?: false}), do: {:error, :dead}
  defp allowed(%{in_combat?: true}), do: {:error, :in_combat}

  defp allowed(%{level: level}),
    do: if(level >= PrimalMatrix.min_level(), do: :ok, else: {:error, :level})

  defp pay(character, old, new, cost, additions) do
    Currencies.spend_all(character.account_id, cost, "primal_matrix",
      details: %{
        character_id: character.id,
        nodes: Map.new(additions, fn {id, count} -> {to_string(id), count} end)
      },
      write: fn -> Characters.save_primal_matrix(character.id, old, new) end
    )
  end
end
