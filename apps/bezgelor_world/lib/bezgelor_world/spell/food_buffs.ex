defmodule BezgelorWorld.Spell.FoodBuffs do
  @moduledoc """
  The buff food and drink give after a meal. Eating is a channel (Smoked Cubacon, Item2 18489:
  Spell4 82357, a pulse each second proxying the restore spell 82351); the buff its tooltip
  promises (Spell4 34816, 30 minutes) is linked by no client table. `tools/food_buffs.py` derives
  the links from the tooltips (its docstring has the rule) into
  `apps/bezgelor_data/priv/data/designed_food_buffs.json`. Food and drink of the vendors have theirs by the
  client's names of the two spells (Gladedancer Brew 53917 and "Energized!" 53916).

  `BezgelorWorld.Spell.DesignedLinks.on_finish/1` casts the buff on the eater when the channel's
  last pulse executes: a meal stopped earlier gives none. Designed, docs/design/designed-values.md,
  "Spells: auras and effects" ("Food buffs").
  """

  require Logger

  @file_name "designed_food_buffs.json"

  @doc "The buff Spell4 the channel `spell4_id` casts when it ends, or nil."
  @spec buff(non_neg_integer()) :: non_neg_integer() | nil
  def buff(spell4_id), do: Map.get(data(), spell4_id)

  @doc "Whether `spell4_id` is one of the food buffs (a channel's buff, not the channel)."
  @spec buff_spell?(non_neg_integer()) :: boolean()
  def buff_spell?(spell4_id), do: spell4_id in Map.values(data())

  defp data do
    case :persistent_term.get({__MODULE__, :data}, nil) do
      nil ->
        data = load()
        :persistent_term.put({__MODULE__, :data}, data)
        data

      data ->
        data
    end
  end

  @doc false
  def parse(%{"buffs" => buffs}) when is_list(buffs) do
    for %{"spell4_id" => spell, "buff_spell4_id" => buff} <- buffs,
        is_integer(spell) and is_integer(buff),
        into: %{},
        do: {spell, buff}
  end

  def parse(_), do: %{}

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      parse(json)
    else
      error ->
        Logger.warning("[Spell] No food buffs (#{path}): #{inspect(error)}")
        parse(nil)
    end
  end
end
