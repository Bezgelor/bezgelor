defmodule BezgelorWorld.Crafting.QuestMaterials do
  @moduledoc """
  Basic Rune Crafting (9097 in Thayd, 9101 in Illium) asks for one Lesser Life Rune: Health, made from the one set of
  materials the quest before it hands out. Other runes use the same materials, and one of those made first left the
  step without any (GitHub #1808). While the step is open, a rune craft that would leave less than the step's rune
  needs is refused (designed; what the original server did is not known). Between the quest before and the step the
  first such craft of a session is held back once with a warning, and the next one goes through (`decide/4`).
  """

  alias BezgelorData.Names
  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Crafting.Materials
  alias BezgelorWorld.{Inventory, SupplySatchel}
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Quest.Store, as: QuestStore

  require Logger

  @quests [9_097, 9_101]
  # QuestObjective type 33, CraftSchematic: its data is the schematic
  @craft_schematic 33
  @dominion 166
  @exile 167
  @accepted 1
  @achieved 2
  @completed 3
  @ignored 7
  # The quest that hands out the materials, and the quest with the step, for each side
  @sides %{@exile => {9_096, 9_097}, @dominion => {9_100, 9_101}}
  @warning_tail " of Basic Rune Crafting needs these materials. Craft again if you want to use them anyway."

  @doc """
  `:ok`, `{:error, :quest_materials}` when `count` crafts of the schematic would use up materials an open step
  needs, or `{:warn, :quest_materials_warning}` once (`told?` false) when the step of the character's side can
  still come and the craft would leave fewer of its rune's materials than the step needs. The quest log is read
  only for a rune that shares a material with a step's rune.
  """
  @spec decide(integer(), map(), pos_integer(), boolean()) ::
          :ok | {:error, :quest_materials} | {:warn, :quest_materials_warning}
  def decide(character_id, schematic, count, told?) do
    spent = schematic.id |> materials(count) |> Map.new()

    case steps(schematic.id, spent) do
      [] ->
        :ok

      steps ->
        log = QuestLog.new(QuestStore.impl().load(character_id))
        open = Enum.filter(steps, &QuestLog.objective_active?(log, &1.quest, &1.index))

        cond do
          open != [] ->
            held = held(character_id, [spent | Enum.map(open, & &1.needs)])

            if enough?(held, spent) and Enum.any?(open, &short?(&1.needs, held, spent)),
              do: {:error, :quest_materials},
              else: :ok

          told? ->
            :ok

          true ->
            warn(character_id, steps, spent, log)
        end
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
    "These materials are needed for the #{rune_name()} of Basic Rune Crafting. Make that rune before others."
  end

  @doc "The chat line of the warning before the step is accepted."
  @spec warning() :: String.t()
  def warning, do: "The #{rune_name()}#{@warning_tail}"

  @doc "Is this packet that warning? Reads no table, so it also answers without quest data."
  @spec warning?(struct()) :: boolean()
  def warning?(%ServerChat{text: text}) when is_binary(text),
    do: String.ends_with?(text, @warning_tail)
  def warning?(_packet), do: false

  defp rune_name do
    [%{schematic: asked} | _] = all_steps()
    Names.name(:item, Data.schematic(asked).item2IdOutput)
  end

  # The log is looked at before the character: most crafts end here without another read
  defp warn(character_id, steps, spent, log) do
    with [_ | _] = coming <- Enum.filter(steps, &can_still_come?(log, &1.quest)),
         %{faction_id: faction} <- BezgelorDb.Characters.get_character(character_id),
         {_prequel, quest} <- @sides[faction],
         %{needs: needs} <- Enum.find(coming, &(&1.quest == quest)) do
      held = held(character_id, [spent, needs])

      if enough?(held, spent) and short?(needs, held, spent),
        do: {:warn, :quest_materials_warning},
        else: :ok
    else
      _ -> :ok
    end
  end

  # The quest before is handed in and the step's quest was not taken yet
  defp can_still_come?(log, quest) do
    Enum.any?(@sides, fn {_faction, {prequel, step_quest}} ->
      step_quest == quest and QuestLog.quest_state(log, prequel) == @completed and
        QuestLog.quest_state(log, quest) not in [@accepted, @achieved, @completed, @ignored]
    end)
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

  # What a craft can spend: the bags, the supply satchel and the bank
  defp held(character_id, needs) do
    model = Inventory.load(character_id)
    satchel = SupplySatchel.load(character_id)

    for item <- needs |> Enum.flat_map(&Map.keys/1) |> Enum.uniq(),
        into: %{},
        do:
          {item,
           Inventory.item_count(model, item) + Inventory.bank_count(model, item) +
             SupplySatchel.count(satchel, item)}
  end

  defp enough?(held, spent), do: Enum.all?(spent, fn {item, n} -> held[item] >= n end)

  defp short?(needs, held, spent),
    do:
      Enum.any?(needs, fn {item, n} ->
        is_map_key(spent, item) and held[item] - spent[item] < n
      end)
end
