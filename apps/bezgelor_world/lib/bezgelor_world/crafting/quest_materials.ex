defmodule BezgelorWorld.Crafting.QuestMaterials do
  @moduledoc """
  Basic Rune Crafting (9097 in Thayd, 9101 in Illium) asks for one Lesser Life Rune: Health, made from the one set of
  materials the quest before it hands out. Other runes use the same materials, and one of those made first left the
  step without any (GitHub #1808). While the step is open, a rune craft that would leave less than the step's rune
  needs is refused (designed; what the original server did is not known).
  """

  alias BezgelorData.Names
  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorWorld.Crafting.Materials
  alias BezgelorWorld.{Inventory, SupplySatchel}
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Quest.Store, as: QuestStore

  require Logger

  @quests [9_097, 9_101]
  # QuestObjective type 33, CraftSchematic: its data is the schematic
  @craft_schematic 33

  @doc """
  `:ok`, or `{:error, :quest_materials}` when `count` crafts of the schematic would use up materials an open step
  needs. The quest log is read only for a rune that shares a material with a step's rune.
  """
  @spec check(integer(), map(), pos_integer()) :: :ok | {:error, :quest_materials}
  def check(character_id, schematic, count) do
    spent = schematic.id |> materials(count) |> Map.new()

    with [_ | _] = steps <- steps(schematic.id, spent),
         log = QuestLog.new(QuestStore.impl().load(character_id)),
         [_ | _] = open <-
           Enum.filter(steps, &QuestLog.objective_active?(log, &1.quest, &1.index)) do
      held = held(character_id, [spent | Enum.map(open, & &1.needs)])

      if enough?(held, spent) and Enum.any?(open, &short?(&1.needs, held, spent)),
        do: {:error, :quest_materials},
        else: :ok
    else
      _ -> :ok
    end
  rescue
    error ->
      Logger.warning("[Crafting] the check of a quest's rune materials failed: #{inspect(error)}",
        character_id: character_id
      )

      :ok
  end

  @doc "The chat line of the refusal."
  @spec message() :: String.t()
  def message do
    [%{schematic: asked} | _] = all_steps()
    rune = Names.name(:item, Data.schematic(asked).item2IdOutput)

    "These materials are needed for the #{rune} of Basic Rune Crafting. Make that rune before others."
  end

  # The steps whose rune shares a material with this craft; the step's own rune is always free
  defp steps(schematic_id, spent) do
    for step <- all_steps(),
        step.schematic != schematic_id,
        Enum.any?(step.needs, fn {item, _} -> is_map_key(spent, item) end),
        do: step
  end

  defp all_steps do
    for quest <- @quests,
        {:ok, info} <- [Info.get(quest)],
        {%{type: @craft_schematic, data: asked}, index} <- Enum.with_index(info.objectives),
        do: %{
          quest: quest,
          index: index,
          schematic: asked,
          needs: asked |> materials(1) |> Map.new()
        }
  end

  defp materials(schematic_id, count),
    do: schematic_id |> Data.schematic() |> Data.materials() |> Materials.needs(count)

  # What a craft can spend: the bags and the supply satchel, not the bank
  defp held(character_id, needs) do
    model = Inventory.load(character_id)
    satchel = SupplySatchel.load(character_id)

    for item <- needs |> Enum.flat_map(&Map.keys/1) |> Enum.uniq(),
        into: %{},
        do: {item, Inventory.item_count(model, item) + SupplySatchel.count(satchel, item)}
  end

  defp enough?(held, spent), do: Enum.all?(spent, fn {item, n} -> held[item] >= n end)

  defp short?(needs, held, spent),
    do:
      Enum.any?(needs, fn {item, n} ->
        is_map_key(spent, item) and held[item] - spent[item] < n
      end)
end
