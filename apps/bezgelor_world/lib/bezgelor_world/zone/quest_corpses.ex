defmodule BezgelorWorld.Zone.QuestCorpses do
  @moduledoc """
  Bodies a quest works on, left by the creature the player killed.

  "Rig dead Corrupted Cankertails to explode" (Garbage Collection, 7669 for the Dominion and 8059 for the Exiles).
  The giver says how: "Kill scrab and inject their corpses with this." The body is a creature of its own in the
  client's tables: Creature2 39225 "Corrupted Cankertail DEAD - D4" has the living one's (37965) model, scale and
  difficulty, the activate spell 41350 "Planting Explosives", and is in the steps' TargetGroup 4952. No capture has
  it, because it comes only with a kill. The smaller dead ones (39197) lie about the battlefield by themselves and
  count as before.

  A kill therefore counts nothing by itself (`BezgelorWorld.Quest.ObjectiveRules.tool_only?/1`). It leaves the body
  for every player who takes quest credit for it and has the step open, each a body that nobody else sees
  (`only_for`): one kill serves the whole party. The other quest units work the same way, a use counts for its
  player and takes the unit from that player's view alone.

  Designed (docs/design/designed-values.md, "Quest abilities"):

    * the body comes `@lie_down_ms` after the kill, when the creature has fallen and its loot has burst out of it.
      The creature's own corpse stays and goes as every corpse does, its loot is not touched;
    * it lies for `@body_life_ms`, twice as long as an ordinary corpse at the most.

  The zone calls `killed/3` for each player with quest credit and `info/2` for the `{:quest_corpse, msg}` timers.
  """

  alias BezgelorCore.Entity
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.Creatures

  require Logger

  # The living creature => its body and the steps (quest, QuestObjective) that work on it.
  @bodies %{37_965 => %{body: 39_225, steps: [{7669, 14_394}, {8059, 14_584}]}}

  @lie_down_ms 2_000
  @body_life_ms 60_000

  # Faction2 219, Friendly To All: the body's own faction in its Creature2 row.
  @friendly_to_all 219

  @doc "How long after the kill the body comes and how long it lies, in ms (designed)."
  @spec times() :: %{lie_down: pos_integer(), life: pos_integer()}
  def times, do: %{lie_down: @lie_down_ms, life: @body_life_ms}

  @doc "The body Creature2 `creature_id` leaves, or nil."
  @spec body(term()) :: pos_integer() | nil
  def body(creature_id), do: get_in(@bodies, [creature_id, :body])

  @doc """
  Player `guid` takes quest credit for the kill of `creature`: its body comes when the player has a step for it.
  `creature` is the entity as it fell. It is not looked up again: what else hears of the kill may have taken it out
  of the zone by now.
  """
  @spec killed(map(), non_neg_integer(), Entity.t()) :: map()
  def killed(state, guid, %Entity{creature_id: creature_id} = creature) do
    if step_open?(state, guid, creature_id),
      do:
        Process.send_after(
          self(),
          {:quest_corpse, {:lay, guid, place(creature)}},
          @lie_down_ms
        )

    state
  end

  @doc "The zone's `{:quest_corpse, msg}` timers: a body comes, or its time is up."
  @spec info(map(), term()) :: map()
  def info(state, {:lay, guid, %{creature_id: creature_id} = place}) do
    # Left the zone, or done with the step in the meantime.
    if step_open?(state, guid, creature_id), do: lay(state, guid, place), else: state
  end

  def info(state, {:gone, body}) do
    case Map.get(state.zone_creatures.creatures, body) do
      %{spawn_def: %{quest_corpse: true}} ->
        %{state | zone_creatures: Creatures.remove(state.zone_creatures, body)}

      _ ->
        state
    end
  end

  def info(state, _msg), do: state

  defp lay(state, guid, place) do
    spawn_def = %{
      creature_id: body(place.creature_id),
      position: Tuple.to_list(place.position),
      rotation: place.rotation,
      entity_type: 0,
      faction1: @friendly_to_all,
      faction2: @friendly_to_all,
      respawn_time_ms: 0,
      stat_overrides: [%{stat_id: 10, value: place.level}],
      only_for: guid,
      quest_corpse: true
    }

    case Creatures.spawn_dynamic(state.zone_creatures, spawn_def) do
      {{:ok, body}, zone_creatures} ->
        Process.send_after(self(), {:quest_corpse, {:gone, body}}, @body_life_ms)
        send(self(), {:introduce_creature, body})

        Logger.debug("[QuestCorpses] body #{spawn_def.creature_id} (#{body}) for #{guid}",
          zone_id: state.zone_id
        )

        %{state | zone_creatures: zone_creatures}

      {{:error, reason}, _} ->
        Logger.warning("[QuestCorpses] no body #{spawn_def.creature_id}: #{inspect(reason)}",
          zone_id: state.zone_id
        )

        state
    end
  end

  # Where and how the creature fell.
  defp place(%Entity{} = creature),
    do: Map.take(creature, [:creature_id, :position, :rotation, :level])

  defp step_open?(state, guid, creature_id) do
    with %{steps: steps} <- Map.get(@bodies, creature_id),
         %{quests: %QuestLog{} = log} <- Map.get(state.player_info, guid) do
      Enum.any?(steps, fn {quest, objective} ->
        index = index(quest, objective)
        is_integer(index) and QuestLog.objective_active?(log, quest, index)
      end)
    else
      _ -> false
    end
  end

  # The step's place in its quest, nil when the quest's data is not there or does not name it.
  defp index(quest, objective) do
    case Info.get(quest) do
      {:ok, info} -> Enum.find_index(info.objectives, &(&1.id == objective))
      _ -> nil
    end
  end
end
