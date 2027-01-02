defmodule BezgelorWorld.Quest.ScanSteps do
  @moduledoc """
  Quest steps done by scanning units with a Scientist's scanbot, read from the client's tables.

  "Power up the Progenitor Archive Terminal by scanning the Eldan Pylons" (High Readings of Primal Logic
  9274 and 9750, QuestObjective 17738 and 18680) is an Unknown10 (10) checklist with no `data` and no
  TargetGroup, so the objective names no unit (#1205). Two client tables do:

    * **the scan**: PathScientistCreatureInfo 786 has `prerequisiteIdRawScan` 35349: objective 2 of 9274 or
      9750 is active (type 43) and the unit's own checklist bit in it is clear (type 94, NotEqual). The client
      offers a raw scan of a unit that carries the info while that holds (WildStar64.exe 0x140574b70);
    * **the units**: the Eldan Pylon 63094 plays its powered-up sequence under `prerequisiteIdPriority00`
      36546, which reads the same bit (type 94, quest 9274 or 9750, value 2). Its four captured spawns carry
      QuestChecklistIdx 0 to 3 and stand on the step's four markers.

  So a step `{quest, objective index}` is done by scans when a scan info's raw-scan prerequisite asks for
  the unit's clear bit in it, and its units are the creatures whose own look (`prerequisiteIdPriority00` to
  `04`) or interaction (`prerequisiteIdAnimState`) reads that bit. The client data has five such infos:
  786 (9274, 9750: the pylons), 791 (9288, 9841: the Power Conduits 63397), 406 (7039: the Grimvoid Terminals
  33441), 409 (7040: the Augmented Conifers) and 416 (7086, 7092: the Iridescent Crystals 34077, 21 of them in
  the Northern Wastes, world 1658). The units of 406 and 409 have no spawns.

  The scan itself is `BezgelorWorld.Zone.PathHooks`, the credit `BezgelorWorld.Zone.PlayerQuests.scanned/4`.

  **A scan with a bar.** "Scan Eldan Maintenance Construct Bays" (Station Optimization 9396, QuestObjective 18039) is a
  SucceedCSI (12) step that names its unit, the bay 58829. The bay has an activate spell with a bar (Spell4 70263,
  ClientSideInteraction 59), but its `prerequisiteIdAnimState` 6232, a level less than 1, holds for nobody, so the client offers
  nobody its use. It offers the scan: PathScientistCreatureInfo 771 has `prerequisiteIdRawScan` 28895, quest 9396 is accepted
  (type 6). A recording of the live game shows the two together: the scanbot flies to the bay, and as its beam starts the
  spell's bar opens for the player (https://www.youtube.com/watch?v=27IZASXYfq4&t=5150). So a scan info whose raw-scan
  prerequisite asks for a taken quest belongs to the units that the quest's SucceedCSI steps name, when their activate
  spell has a bar (`bar/1`). The bar's spell counts the unit, not the end of the scan, and a unit counted once is not
  offered again (`Zone.PathHooks`). The client data has this one.
  """

  alias BezgelorData.Paths, as: PathData
  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.ClientSideInteractions

  @type step :: {quest_id :: non_neg_integer(), index :: non_neg_integer()}

  # Prerequisite types: another prerequisite, the unit's own checklist bit; comparison NotEqual.
  @prerequisite 11
  @checklist_bit 94
  @not_equal 2
  @max_depth 4
  # Prerequisite type QuestState, comparison Equal, value Accepted; QuestObjective type SucceedCSI.
  @quest_state 6
  @equal 1
  @accepted 1
  @succeed_csi 12

  @unit_fields [
    :prerequisiteIdAnimState,
    :prerequisiteIdPriority00,
    :prerequisiteIdPriority01,
    :prerequisiteIdPriority02,
    :prerequisiteIdPriority03,
    :prerequisiteIdPriority04
  ]

  @doc "Every scanned unit: creature id => `[{step, PathScientistCreatureInfo id}]`, built once."
  @spec all() :: %{non_neg_integer() => [{step(), non_neg_integer()}]}
  def all, do: index().units

  @doc """
  The activate spell whose bar a scan of `creature_id` opens, or nil. The step of such a unit is counted by that spell,
  not by the scan.
  """
  @spec bar(non_neg_integer()) :: non_neg_integer() | nil
  def bar(creature_id), do: Map.get(index().bars, creature_id)

  defp index do
    case :persistent_term.get({__MODULE__, :index}, nil) do
      nil ->
        creatures = Store.list(:creatures_full)
        barred = barred()

        index = %{
          units:
            Map.merge(
              build(creatures),
              Map.new(barred, fn {id, {_spell, steps}} -> {id, steps} end)
            ),
          bars: Map.new(barred, fn {id, {spell, _steps}} -> {id, spell} end)
        }

        # Static data not loaded yet (a test without the Store): don't cache.
        if creatures != [], do: :persistent_term.put({__MODULE__, :index}, index)
        index

      index ->
        index
    end
  end

  @doc "Is `creature_id` a unit some quest step scans?"
  @spec unit?(non_neg_integer()) :: boolean()
  def unit?(creature_id), do: Map.has_key?(all(), creature_id)

  @doc "Does a scan of `creature_id` count for objective `objective_id` of quest `quest_id`?"
  @spec counts?(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: boolean()
  def counts?(quest_id, objective_id, creature_id) do
    bar(creature_id) == nil and
      Enum.any?(Map.get(all(), creature_id, []), fn {{quest, index}, _info} ->
        quest == quest_id and match?(%{id: ^objective_id}, objective(quest, index))
      end)
  end

  @doc "The creatures the quest log's open steps scan."
  @spec open_creatures(QuestLog.t() | nil) :: [non_neg_integer()]
  def open_creatures(%QuestLog{quests: quests} = log) when map_size(quests) > 0 do
    for {creature, steps} <- all(),
        Enum.any?(steps, fn {{quest_id, index}, _info} ->
          QuestLog.objective_active?(log, quest_id, index)
        end),
        do: creature
  end

  def open_creatures(_log), do: []

  @doc """
  The PathScientistCreatureInfo id a unit carries for the player whose quest log is `log`, or nil: the
  client's raw-scan prerequisite of it, the step active and the unit's bit `checklist_bit` clear.
  """
  @spec open_info(QuestLog.t() | nil, non_neg_integer(), non_neg_integer() | nil) ::
          non_neg_integer() | nil
  def open_info(%QuestLog{} = log, creature_id, checklist_bit) do
    Enum.find_value(Map.get(all(), creature_id, []), fn {{quest_id, index}, info} ->
      if QuestLog.objective_active?(log, quest_id, index) and
           not QuestLog.checklist_bit?(
             log.quests[quest_id],
             objective(quest_id, index),
             index,
             checklist_bit
           ),
         do: info
    end)
  end

  def open_info(_log, _creature_id, _checklist_bit), do: nil

  defp objective(quest_id, index) do
    case Info.get(quest_id) do
      {:ok, info} -> Enum.at(info.objectives, index)
      _ -> nil
    end
  end

  defp build(creatures) do
    infos =
      for row <- PathData.rows(:scientist_creature_info),
          {@not_equal, step} <- bits(Map.get(row, :prerequisiteIdRawScan), @max_depth),
          into: %{},
          do: {step, row.id}

    units =
      for creature <- creatures,
          id = Map.get(creature, :ID) || Map.get(creature, :id),
          field <- @unit_fields,
          {_comparison, step} <- bits(Map.get(creature, field), @max_depth),
          info = infos[step],
          uniq: true,
          do: {id, {step, info}}

    Enum.group_by(units, &elem(&1, 0), &elem(&1, 1))
  end

  # The units scanned with a bar: creature id => `{its spell, [{step, PathScientistCreatureInfo id}]}`.
  defp barred do
    steps =
      for row <- PathData.rows(:scientist_creature_info),
          quest <- taken_quests(Map.get(row, :prerequisiteIdRawScan)),
          {:ok, info} <- [Info.get(quest)],
          {%{type: @succeed_csi, data: creature_id}, index} <- Enum.with_index(info.objectives),
          {:ok, creature} <- [Store.get_creature_full(creature_id)],
          spell = ClientSideInteractions.creature_spell(creature),
          uniq: true,
          do: {{creature_id, spell}, {{quest, index}, row.id}}

    steps
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {{creature_id, spell}, steps} -> {creature_id, {spell, steps}} end)
  end

  # The quests a prerequisite asks to have been accepted.
  defp taken_quests(id) when is_integer(id) and id > 0 do
    case Store.get_prerequisite(id) do
      {:ok, row} ->
        for i <- 0..2,
            Map.get(row, :"prerequisiteTypeId#{i}") == @quest_state,
            Map.get(row, :"prerequisiteComparisonId#{i}") == @equal,
            Map.get(row, :"value#{i}") == @accepted,
            do: Map.get(row, :"objectId#{i}")

      _ ->
        []
    end
  end

  defp taken_quests(_id), do: []

  @doc """
  The checklist bits of its own unit that prerequisite `id` reads, through the prerequisites it refers to:
  `{comparison, step}`, comparison 1 (Equal) for a bit that is set and 2 (NotEqual) for one that is clear.
  """
  @spec checklist_bits(term()) :: [{non_neg_integer(), step()}]
  def checklist_bits(id), do: bits(id, @max_depth)

  defp bits(id, depth) when is_integer(id) and id > 0 and depth > 0 do
    case Store.get_prerequisite(id) do
      {:ok, row} ->
        Enum.flat_map(0..2, fn i ->
          object = Map.get(row, :"objectId#{i}")

          case Map.get(row, :"prerequisiteTypeId#{i}") do
            @checklist_bit ->
              [
                {Map.get(row, :"prerequisiteComparisonId#{i}"),
                 {object, Map.get(row, :"value#{i}")}}
              ]

            @prerequisite ->
              bits(object, depth - 1)

            _ ->
              []
          end
        end)

      _ ->
        []
    end
  end

  defp bits(_id, _depth), do: []
end
