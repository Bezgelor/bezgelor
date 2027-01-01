defmodule BezgelorWorld.ClientGate do
  @moduledoc """
  Would the client offer the player the use of a unit?

  `Instance.activate_unit/4` in a test presses a unit whatever the client thinks of it, so a step that passes that way
  may still be one no player can do. Ask here before the press:

      assert_offered(zone, guid, unit)
      Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)

  What the client reads (WildStar64.exe), all of it Creature2:

    * 0x14046c4d0 sets the unit's state. A unit tied to a quest step (`questAnimStateId`, `questAnimObjectiveIndex`) is
      open only while the quest is accepted (0x1405a8b30) and that objective can be worked on: unfinished, not waiting for
      a step before it (0x140550c00), and in a checklist objective the unit's own bit still clear (0x140611680). Index -1
      (161 units) is the quest as a whole. `prerequisiteIdAnimState`, where there is one, is asked after that and has to
      be met too: a closed step returns first (0x14046c501 to 0x14046c51a). 109 units have both.
    * 0x140479560, which builds what can be done with the unit, returns before it adds anything for a closed one: no
      click, no F, only targeting.
    * 0x14046c580 casts the first activate spell whose `prerequisiteIdActivateSpell00..03` the player meets; with none
      there is nothing to cast.

  The player is read as the zone has it (`Instance.command_snapshot/4`): quest log, auras, the public events it is in,
  the zone its client last named. A unit the server hides from the player is not offered either.

  Not read, so `:offered` may still be wrong for these:

    * distance, line of sight, and the mouse pick's own flag (`uiFlags` 0x80 makes the pick skip a closed unit).
    * `uiFlags` 0x4000 (4,220 units): 0x140479560 adds nothing at all for the unit (0x1404796f9). `activationFlags` 0x800
      (136 units): it leaves out the activate spell (0x140479d50) and the use by `prerequisiteIdAnimState` (0x140479dc4).
    * an objective with flag 1 and not flag 2 (196 objectives). It waits until each step before it is done or can be worked
      on (0x140553840). `QuestLog.can_update?/4` knows flag 2 only and takes it as open from the start; 39 steps with a
      unit of their own are among those the client holds back at first.
    * the head of 0x1405a8b30, which closes the units of a quest without flag 0x40000 while bit 1 of a client state
      (+0x6c50, not identified) is set.
  """

  import ExUnit.Assertions

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.Instance

  @accepted 1
  # questAnimObjectiveIndex -1: no step, the quest
  @whole_quest 0xFFFFFFFF

  @type answer :: :offered | {:closed, String.t()} | {:unknown, String.t()}

  @doc """
  What the client says of `unit` (as `Instance.creatures/1` gives it) to the player `guid` of `zone`. `:unknown`: the
  server's evaluator cannot decide one of the conditions.
  """
  @spec offer(tuple(), non_neg_integer(), map()) :: answer()
  def offer(zone, guid, %{entity: entity} = unit) do
    {:ok, %{unit: player}} = Instance.command_snapshot(zone, guid)

    if MapSet.member?(Instance.hidden_units(zone, guid), entity.guid),
      do: {:closed, "the server hides it from the player"},
      else:
        read(
          entity.creature_id,
          player,
          get_in(unit, [Access.key(:spawn_def), :quest_checklist_idx])
        )
  end

  @doc """
  The same for a Creature2 id and a player as a spell unit; `checklist_idx` is the unit's bit in a checklist objective
  (0 where the spawn gives none, as ServerEntityCreate sends it).
  """
  @spec read(non_neg_integer(), map(), non_neg_integer() | nil) :: answer()
  def read(creature_id, player, checklist_idx \\ nil) do
    {:ok, creature} = Store.get_creature_full(creature_id)

    player =
      player
      |> Map.put(:checklist_idx, checklist_idx || 0)
      |> Map.update(:quests, QuestLog.new(), &(&1 || QuestLog.new()))

    with :offered <- state(creature, player), do: activate_spell(creature, player)
  end

  @doc "The client offers the player the use of `unit`."
  def assert_offered(zone, guid, unit) do
    answer = offer(zone, guid, unit)

    assert answer == :offered,
           "the client offers no use of #{unit.entity.creature_id}: #{inspect(answer)}"
  end

  @doc "The client does not offer the player the use of `unit`."
  def refute_offered(zone, guid, unit) do
    answer = offer(zone, guid, unit)

    assert match?({:closed, _}, answer),
           "the client offers the use of #{unit.entity.creature_id}: #{inspect(answer)}"
  end

  # Both have to hold; the quest step is asked first.
  defp state(creature, player) do
    with :offered <-
           quest_step(
             field(creature, :questAnimStateId),
             field(creature, :questAnimObjectiveIndex),
             player
           ) do
      case field(creature, :prerequisiteIdAnimState) do
        0 -> :offered
        prerequisite -> decided(prerequisite, player, "prerequisiteIdAnimState")
      end
    end
  end

  defp quest_step(0, _index, _player), do: :offered

  defp quest_step(quest_id, @whole_quest, player) do
    if QuestLog.quest_state(player.quests, quest_id) == @accepted,
      do: :offered,
      else: {:closed, "quest #{quest_id} is not under way"}
  end

  defp quest_step(quest_id, index, %{quests: log, checklist_idx: bit}) do
    cond do
      not QuestLog.objective_active?(log, quest_id, index) ->
        {:closed, "objective #{index} of quest #{quest_id} is not open"}

      own_bit_set?(log.quests[quest_id], index, bit) ->
        {:closed, "objective #{index} of quest #{quest_id} has counted this unit (bit #{bit})"}

      true ->
        :offered
    end
  end

  # 0x1405a8c6d keeps the low five bits of the unit's index, so 255 ("none") reads bit 31.
  defp own_bit_set?(quest, index, bit) do
    {:ok, info} = Info.get(quest.id)
    QuestLog.checklist_bit?(quest, Enum.at(info.objectives, index), index, Bitwise.band(bit, 31))
  end

  # The first slot that is not closed; a unit without an activate spell is used with the plain key.
  defp activate_spell(creature, player) do
    slots =
      for i <- 0..3,
          field(creature, :"spell4IdActivate0#{i}") > 0,
          do: field(creature, :"prerequisiteIdActivateSpell0#{i}")

    answers = Enum.map(slots, &decided(&1, player, "prerequisiteIdActivateSpell"))

    if answers == [],
      do: :offered,
      else: Enum.find(answers, List.last(answers), &(not match?({:closed, _}, &1)))
  end

  defp decided(prerequisite, player, column) do
    case Prerequisite.decide(prerequisite, player) do
      true -> :offered
      false -> {:closed, why(prerequisite, player, column)}
      :unknown -> {:unknown, why(prerequisite, player, column)}
    end
  end

  # {type, comparison, objectId, value} of each condition and what it says.
  defp why(prerequisite, player, column),
    do: "#{column} #{prerequisite}: #{inspect(Prerequisite.trace(prerequisite, player))}"

  defp field(creature, key), do: Map.get(creature, key) || 0
end
