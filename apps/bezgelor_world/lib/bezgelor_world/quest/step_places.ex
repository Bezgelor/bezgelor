defmodule BezgelorWorld.Quest.StepPlaces do
  @moduledoc """
  Steps done by one unit out of several of the same creature: the one that stands at the step's own place.

  "A Rose Forgotten" (Exile 9614, Dominion 9615; The Defile, GitHub #3574): Doctor Rose left a journal (63334) at her cryo
  pod and three more on her way, and four steps in a row name that one creature. A use is recorded per step, so reading
  the pod's journal again did the next step, and once more the one after it. In a recording of the live game each step is
  done by the next journal on the way. The places are WorldLocation2 rows: the first step's marker, and three that no
  other table names, where the Jabbithole archive's users saw a journal.

  A unit is told by where it spawns (`BezgelorWorld.Zone.Creatures.unit_ref/2`). Pure.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.QuestLog

  @journal 63_334

  # quest => the creature of its steps, and for each step its index, its QuestObjective and its WorldLocation2.
  @quests %{
    9614 =>
      {@journal,
       [{0, 18_375, 46_689}, {1, 18_377, 46_687}, {2, 18_395, 46_707}, {3, 18_396, 46_708}]},
    9615 =>
      {@journal,
       [{0, 18_378, 46_689}, {1, 18_379, 46_687}, {2, 18_399, 46_707}, {3, 18_400, 46_708}]}
  }

  @places for {_quest, {_creature, steps}} <- @quests,
              {_index, objective, location} <- steps,
              into: %{},
              do: {objective, location}
  @creatures @quests |> Map.values() |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

  # A unit stands on its row; the heights of the rows are the units' own.
  @reach 5.0

  @type unit_key ::
          {{non_neg_integer(), [number()]}, non_neg_integer()}
          | {number(), number(), number()}
          | nil

  @doc "The WorldLocation2 of the unit that does QuestObjective `objective_id`, or nil: any unit of its creature does it."
  @spec place(term()) :: pos_integer() | nil
  def place(objective_id), do: Map.get(@places, objective_id)

  @doc """
  Does QuestObjective `objective_id` have a place of its own, with the unit standing elsewhere? The unit is its `unit_ref` or its position;
  one that is not known (nil) is taken as the right one.
  """
  @spec elsewhere?(term(), unit_key()) :: boolean()
  def elsewhere?(objective_id, _unit) when not is_map_key(@places, objective_id), do: false

  def elsewhere?(objective_id, unit) do
    case position(unit) do
      nil -> false
      position -> not at?(place(objective_id), position)
    end
  end

  @doc "Is the unit one whose own step is done, in a quest of `log` that is still in progress? It has nothing left for the player."
  @spec done?(QuestLog.t(), unit_key()) :: boolean()
  def done?(log, {{creature_id, _place}, _period} = unit) when creature_id in @creatures do
    position = position(unit)

    Enum.any?(@quests, fn {quest_id, {creature, steps}} ->
      creature == creature_id and
        QuestLog.quest_state(log, quest_id) in [
          QuestLog.state(:accepted),
          QuestLog.state(:achieved)
        ] and
        Enum.any?(steps, fn {index, _objective, location} ->
          QuestLog.objective_complete?(log, quest_id, index) and at?(location, position)
        end)
    end)
  end

  def done?(_log, _unit), do: false

  defp position({{_creature_id, [x, y, z | _]}, _period}), do: {x, y, z}
  defp position({x, y, z}) when is_number(x), do: {x, y, z}
  defp position(_unit), do: nil

  defp at?(location_id, {x, y, z}) do
    case Store.get_world_location(location_id) do
      {:ok, l} ->
        :math.sqrt((x - l.position0) ** 2 + (y - l.position1) ** 2 + (z - l.position2) ** 2) <=
          @reach

      _ ->
        false
    end
  end
end
