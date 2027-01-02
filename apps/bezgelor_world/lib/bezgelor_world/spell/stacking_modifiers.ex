defmodule BezgelorWorld.Spell.StackingModifiers do
  @moduledoc """
  The UnitPropertyModifier rows (Spell4Effects ids) that grow with their aura's stacks: those whose
  tooltip names an amount per stack ("Increases Support Power by 1% per stack", "Stacks 7 times").
  A stack group only says how often a spell can lie on a unit. `tools/stacking_modifiers.py` derives
  the rows from the client's texts (its docstring has the rule) into
  `apps/bezgelor_data/priv/data/designed_stacking_modifiers.json`.

  A row marked `"held": true` there waits for a measurement and does not grow.

  `BezgelorWorld.Spell.PropertyModifiers` reads them. docs/design/designed-values.md, "Property
  modifiers grow with their stacks when the tooltip says so".
  """

  require Logger

  @file_name "designed_stacking_modifiers.json"

  @doc "Whether the modifier of Spell4Effects row `effect_id` counts once for each stack."
  @spec grows?(non_neg_integer()) :: boolean()
  def grows?(effect_id), do: MapSet.member?(rows(), effect_id)

  defp rows do
    case :persistent_term.get({__MODULE__, :rows}, nil) do
      nil ->
        rows = load()
        :persistent_term.put({__MODULE__, :rows}, rows)
        rows

      rows ->
        rows
    end
  end

  @doc false
  def parse(%{"modifiers" => modifiers}) when is_list(modifiers),
    do:
      for(
        %{"effect_id" => id} = row <- modifiers,
        is_integer(id),
        row["held"] != true,
        into: MapSet.new(),
        do: id
      )

  def parse(_), do: MapSet.new()

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      parse(json)
    else
      error ->
        Logger.warning("[Spell] No stacking modifiers (#{path}): #{inspect(error)}")
        parse(nil)
    end
  end
end
