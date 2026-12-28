defmodule BezgelorWorld.Tradeskills.QuestHooks do
  @moduledoc """
  Tradeskill quests ("work orders", quest category 53, 681 quests of type 5):
  their objectives are driven by crafting and learning, which happen in the
  player's connection, so they reach the quest log through the zone
  (`BezgelorWorld.Zone.Instance.quest_objective/5`, `items_changed/3`).

  | QuestObjectiveType | Data | Advanced by |
  |---|---|---|
  | 33 CraftSchematic | schematic | each craft of that schematic (or of the variant the cursor landed on) |
  | 38 ObtainSchematic | schematic | the count of the schematic's output item (like CollectItem) |
  | 31 (draw a row of a set) | set | the count in the bags of the item the drawn row names |
  | 4 CollectItem | item | the item count in the bags plus, for a crafting material, the supply satchel |
  | 37 LearnTradeskill | 0 | learning a tradeskill |

  The reward of such a quest is the quest system's (experience, Crafting
  Vouchers CurrencyType 4, items), repeated daily by Quest2's repeat period.
  Objective type 31 (260 objectives: "Unknown31" in NexusForever, no text) draws
  its row from a set (`BezgelorWorld.Tradeskills.WorkOrders`).
  """

  alias BezgelorWorld.Zone.Instance

  @craft_schematic 33
  @learn_tradeskill 37

  @doc "A craft of `schematic_id` (and the `variant_id` it made, if different) finished `count` times."
  @spec crafted(map(), non_neg_integer(), non_neg_integer(), non_neg_integer()) :: :ok
  def crafted(session, schematic_id, variant_id, count) do
    with {zone, guid} <- target(session) do
      Instance.quest_objective(zone, guid, @craft_schematic, schematic_id, count)
      if variant_id != schematic_id, do: Instance.quest_objective(zone, guid, @craft_schematic, variant_id, count)
      Instance.items_changed(zone, guid, :all)
    end

    :ok
  end

  @doc "The bags changed because of a tradeskill (salvage, a rune recovered, a harvest pick-up): recount the objectives that count items."
  @spec items_changed(map()) :: :ok
  def items_changed(session) do
    with {zone, guid} <- target(session), do: Instance.items_changed(zone, guid, :all)
    :ok
  end

  @doc "A tradeskill was learned."
  @spec learned(map()) :: :ok
  def learned(session) do
    with {zone, guid} <- target(session), do: Instance.quest_objective(zone, guid, @learn_tradeskill, 0, 1)
    :ok
  end

  defp target(%{world_id: world_id, entity_guid: guid} = session) when not is_nil(world_id) and not is_nil(guid),
    do: {{world_id, Map.get(session, :instance_id) || 1}, guid}

  defp target(_session), do: nil
end
