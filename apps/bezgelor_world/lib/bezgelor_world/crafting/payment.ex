defmodule BezgelorWorld.Crafting.Payment do
  @moduledoc """
  Taking materials a player pays with, from the supply satchel and the bags together
  (`Crafting.Materials.plan/4`: the satchel first). Housing plugs (`Housing.PlugPayment`) and a
  Settler's builds (`Zone.PlayerPaths.take_items/2`) pay through it.

  What is counted is what is taken: one plan decides both. All of it runs in the caller's
  transaction, which must roll back on an error, so a payment that fails takes nothing.
  """

  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorWorld.Crafting.Materials
  alias BezgelorWorld.{Inventory, SupplySatchel}

  @typedoc "What changed, for the economy events: `[{item_id, amount}]`, negative for what was taken."
  @type deltas :: [{non_neg_integer(), integer()}]

  @doc """
  Take `needs` (`[{item_id, count}]`) from the character, inside a transaction that holds the
  character's lock (`BezgelorDb.Tradeskills.lock_character!/1`). Returns the packets to send once it
  has committed and the deltas to report, or `{:error, {:missing, item_id, short_by}}`.
  """
  @spec take(integer(), [{non_neg_integer(), pos_integer()}], atom()) ::
          {:ok, [struct()], deltas()} | {:error, term()}
  def take(_character_id, [], _reason), do: {:ok, [], []}

  def take(character_id, needs, reason) do
    needs = Materials.needs(needs, 1)
    model = Inventory.load(character_id)
    satchel = SupplySatchel.load(character_id)
    bags = Map.new(needs, fn {item, _} -> {item, Inventory.item_count(model, item)} end)

    with {:ok, plan} <- Materials.plan(needs, bags, satchel, &SupplySatchel.material_id/1),
         {:ok, left} <- take_satchel(satchel, plan.satchel),
         model =
           Enum.reduce(plan.bags, model, fn {item, n}, m ->
             Inventory.remove_count(m, item, n, reason)
           end),
         {:ok, packets} <- Inventory.commit(model, emit: false) do
      satchel_deltas = for {material, n} <- plan.satchel, do: {material_item(material), -n}
      deltas = merge(Inventory.item_deltas(model) ++ satchel_deltas)
      {:ok, packets ++ SupplySatchel.save(character_id, satchel, left), deltas}
    end
  end

  defp take_satchel(satchel, takes) do
    Enum.reduce_while(takes, {:ok, satchel}, fn {material, n}, {:ok, s} ->
      case SupplySatchel.take(s, material, n) do
        {:ok, s} -> {:cont, {:ok, s}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp material_item(material_id) do
    case Data.material(material_id) do
      %{item2IdStatRevolution: item} -> item
      _ -> 0
    end
  end

  defp merge(deltas) do
    deltas
    |> Enum.reduce(%{}, fn {item, n}, acc -> Map.update(acc, item, n, &(&1 + n)) end)
    |> Enum.reject(fn {_, n} -> n == 0 end)
  end
end
