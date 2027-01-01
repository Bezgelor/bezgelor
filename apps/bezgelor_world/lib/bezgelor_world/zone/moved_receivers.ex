defmodule BezgelorWorld.Zone.MovedReceivers do
  @moduledoc """
  A quest's hand-in NPC that stands at one of two places near each other, as the story goes (#1457, #2273).

  A quest can list up to three alternate receiver locations (Quest2 `worldLocation2IdAltReceiver00-02`), each with a
  prerequisite (`prerequisiteIdAltReceiver00-02`); the client marks the one whose prerequisite holds. Arwick
  Redleaf (30542) of Woodhaven waits by the mailbox (WorldLocation2 23430) until "The Watcher's Way" (6619) is
  achieved, and by the bridge (24402), 74 m away, from then on: all seven quests that name both places say so. The
  zone has a unit of him at each, one captured and one designed (`tools/designed_spawns/generate.py`,
  `place_far_receivers`), so a player saw both at once.

  A player does not see the unit at an alternate location whose prerequisites their quest log does not meet while
  another unit of the same creature, at most 200 m away (the range units are shown in), stands at one whose
  prerequisite it does meet. The unit stays in view all the same:

    * when neither place's prerequisite is met, or both are;
    * while the player has a quest ready to hand in whose own receiver location (`WorldLocation2IdReceiver`) is where
      it stands ("Journey to Woodhaven" 6805 is handed in by the mailbox at any time). An accepted one does not
      count: the bridge is The Watcher's Way's own receiver location, and Arwick would stand at both places again;
    * while an open objective names the creature: either unit may be the marked one;
    * when a prerequisite is not one of quest conditions alone (`VisibilityGates.quest_gate?/1`).

  Four creatures have such a pair: Arwick Redleaf, Huntress Kezzia (9611, Deradune), Governor Aluviel (7030,
  Algoroc) and Inventor Tazzo (22856, Whitevale). Pairs farther apart are never in view together, and the far unit
  may be the only giver of the creature's quests around, so both stay. Derived from the client's own rows; that
  retail hid the other unit is our reading (docs/design/designed-values.md, Quests).
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.VisibilityGates

  # A receiver stands on its location or near it: the eight units of the four pairs are 0.03 to 3 m from theirs.
  @at_location 8.0
  @view_range 200.0
  @accepted 1
  @achieved 2

  @type entry :: %{
          creature: non_neg_integer(),
          gates: [non_neg_integer()],
          others: [non_neg_integer()],
          own: [non_neg_integer()]
        }

  @doc "The units of `zone_creatures`, in world `world_id`, that have such a pair, by unit id."
  @spec index(non_neg_integer(), map()) :: %{non_neg_integer() => entry()}
  def index(world_id, %{creatures: creatures}) do
    creatures
    |> Enum.group_by(fn {_unit, c} -> creature_id(c) end, fn {unit, c} -> {unit, position(c)} end)
    |> Enum.filter(fn {id, units} -> is_integer(id) and match?([_, _ | _], units) end)
    |> Enum.reduce(%{}, fn {id, units}, acc -> Map.merge(acc, pairs(world_id, id, units)) end)
  end

  def index(_world_id, _zone_creatures), do: %{}

  @doc "The units of `index` (`index/2`) that a player with quest log `log` does not see."
  @spec hidden(%{non_neg_integer() => entry()}, struct() | nil) :: MapSet.t()
  def hidden(index, %QuestLog{} = log) when map_size(index) > 0 do
    met = for {unit, %{gates: gates}} <- index, met?(gates, log), into: MapSet.new(), do: unit

    for {unit, entry} <- index,
        not MapSet.member?(met, unit),
        Enum.any?(entry.others, &MapSet.member?(met, &1)),
        not Enum.any?(entry.own, &held?(log, &1)),
        not named?(log, entry.creature),
        into: MapSet.new(),
        do: unit
  end

  def hidden(_index, _log), do: MapSet.new()

  defp pairs(world_id, creature_id, units) do
    quests =
      for id <- Relations.received_by(creature_id),
          {:ok, quest} <- [Store.get_quest(id)],
          do: {id, quest}

    places =
      for {_id, quest} <- quests,
          {location, gate} <- alternates(quest),
          at = place(location, world_id),
          at != nil,
          uniq: true,
          do: {at, gate}

    if places == [] or
         not Enum.all?(places, fn {_at, gate} -> VisibilityGates.quest_gate?(gate) end) do
      %{}
    else
      own =
        for {id, quest} <- quests,
            at = place(own_location(quest), world_id),
            at != nil,
            do: {at, id}

      standing =
        for {unit, {_, _, _} = at} <- units,
            gates = near(places, at),
            gates != [],
            do: {unit, at, gates}

      for {unit, at, gates} <- standing,
          others =
            for(
              {other, there, _} <- standing,
              other != unit,
              distance(at, there) <= @view_range,
              do: other
            ),
          others != [],
          into: %{},
          do: {unit, %{creature: creature_id, gates: gates, others: others, own: near(own, at)}}
    end
  end

  defp near(places, at),
    do: for({there, value} <- places, distance(there, at) <= @at_location, uniq: true, do: value)

  defp alternates(quest) do
    for {location, gate} <- [
          {:worldLocation2IdAltReceiver00, :prerequisiteIdAltReceiver00},
          {:worldLocation2IdAltReceiver01, :prerequisiteIdAltReceiver01},
          {:worldLocation2IdAltReceiver02, :prerequisiteIdAltReceiver02}
        ],
        (Map.get(quest, location) || 0) != 0,
        (Map.get(quest, gate) || 0) != 0,
        do: {Map.get(quest, location), Map.get(quest, gate)}
  end

  defp own_location(quest),
    do:
      Map.get(quest, :WorldLocation2IdReceiver) || Map.get(quest, :worldLocation2IdReceiver) || 0

  defp place(0, _world_id), do: nil

  defp place(location, world_id) do
    case Store.get_world_location(location) do
      {:ok, %{worldId: ^world_id} = l} -> {l.position0, l.position1, l.position2}
      _ -> nil
    end
  end

  defp met?(gates, log), do: Enum.any?(gates, &VisibilityGates.shown?(&1, log))

  defp held?(log, quest_id), do: QuestLog.quest_state(log, quest_id) == @achieved

  defp named?(log, creature_id) do
    groups = Relations.target_groups(creature_id)

    Enum.any?(QuestLog.active(log), fn quest ->
      with %{id: id, state: @accepted} <- quest,
           {:ok, info} <- Info.get(id) do
        info.objectives
        |> Enum.with_index()
        |> Enum.any?(fn {objective, index} ->
          QuestLog.objective_active?(log, id, index) and
            Enum.any?(
              [:kill, :activate, :interact],
              &ObjectiveRules.matches?(objective, {&1, creature_id}, groups)
            )
        end)
      else
        _ -> false
      end
    end)
  end

  defp distance({a, b, c}, {x, y, z}), do: :math.sqrt((a - x) ** 2 + (b - y) ** 2 + (c - z) ** 2)

  defp creature_id(%{entity: %{creature_id: id}}) when is_integer(id), do: id
  defp creature_id(_creature), do: nil

  defp position(%{entity: %{position: {_, _, _} = position}}), do: position
  defp position(_creature), do: nil
end
