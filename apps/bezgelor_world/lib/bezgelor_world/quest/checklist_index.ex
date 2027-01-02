defmodule BezgelorWorld.Quest.ChecklistIndex do
  @moduledoc """
  The QuestChecklistIdx of a world's spawns, where the spawn data has none to give.

  A checklist objective's progress is a bitmask with one bit per unit, the unit's
  QuestChecklistIdx (ServerEntityCreate); the client shows the unit as done when its bit
  is set (`BezgelorWorld.Quest.Info.checklist?/1`). Captured spawns carry their index:
  the 15 Eldan Data Cubes of one objective are 0 to 14, the 24 units of another 0 to 23.
  Some imported zones have no index column at all, so every spawn reads 0: the twelve
  Signal Flares (26016) of "Lighting the Way" (6780, objective 10601, count 5) in Levian
  Bay all share bit 0, and lighting one shows all twelve lit, done and unusable.

  The capture's index comes from its `QuestChecklistIdx` column; an INSERT block without the
  column is imported as 0 (`tools/spawn_importer/nexusforever_converter.py`): the three
  Primal Manifestations (73500) of "Jump through Primal Manifestations" (10520 objective
  21294, 10523 objective 21307, TargetGroup 14425) all read 0 in `creature_spawns.json`.
  A designed spawn has no index unless its entry gives one (`nil`, `BezgelorWorld.DesignedSpawns`).

  A path mission that counts one bit per activated unit (Explorer ActivateChecklist, a Soldier
  Demolition or Rescue with a mode: `Path.Missions.driver/1`) reads the same way, and counts
  as an objective here (`{:path, mission_id}`): the four Dead Explorers of "OPERATIONS: Rockridge
  Recovery" (3180) all read 0, so one used showed all four done. The mission sets the used unit's own
  bit (`Path.Missions.add_check/3`). So does a Scientist ScanChecklist (`{:scan, mission_id}`), whose units
  are its scan targets (`Path.Scientist.targets/1`): the client offers no scan of a unit whose bit is set
  (0x140573dc0). In worlds 22 and 1421 every unit reads 0, so the first scan of "Feralplain Security
  Checkpoints" (1153: 21 units, fifteen needed) would leave none to scan.

  `assign/1` gives such spawns distinct indices. For each checklist objective whose target
  units in the world number two or more:

    * all read 0 (or none): the spawns get 0, 1, 2, ... in spawn id order (the manifestations
      0, 1, 2; Levian Bay's flares 0 to 11);
    * some carry an index from the data: those keep it, and the spawns without one (a
      designed spawn) take the lowest bits that no other unit of any objective they serve
      holds. So does a captured 255, "none", of an activation mission: one of the five Warbot Guards (52579) of
      "DEMOLITION: Warbots Need Gigawatts" (3146, five needed) has it, and using that one first set the bit of
      another, which the client then drew done and offered no more.

  A public event objective that counts one bit per unit (types 4 and 18, `BezgelorWorld.PublicEvent.credit/6`) has the
  same need where the capture numbers none of its units: the 17 Voreth Cage Doors (31496) of the Assault on Kel
  Voreth's "Release Voreth prisoners" (objective 733, count 12) all read 0, so one opened cage counted for all of
  them, and the client drew all 17 open. They get a bit each. It counts as an objective here (`{:event, objective_id}`)
  only then: a unit without an index of its own (an instance document's, a script's) stays without
  (`event_unit/1`), and one numbered unit leaves the whole objective to the data.

  A spawn already numbered for another objective keeps its index; with no bit below 32 free a spawn
  gets 255, "none". A spawn only scan checklists count shares a bit instead (the client offers no
  checklist scan of a unit without one): "Heroes of the Osun" (1745) has more units (262) than bits.
  Captured units that share an index keep it: the data says so. Which unit had which bit in retail
  is not known; any distinct numbering behaves the same (one bit per unit, the count is the number
  of bits). A derived value (docs/design/designed-values.md, Quests).
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, Relations, TempleCircuit}

  # QuestObjectiveType: Unknown10, ActivateTargetGroupChecklist, TalkToTargetGroup.
  # (13, SpellSuccess2, names a spell, not units.)
  @unknown10 10
  @group_checklists [14, 18]
  @none 255
  # PathMission.pathMissionTypeEnum ScanChecklist.
  @scan_checklist 14

  @doc "The spawn definitions with distinct checklist indices where the data has none (see the moduledoc)."
  @spec assign([map()]) :: [map()]
  def assign(defs) when is_list(defs) do
    index = objective_keys()

    if map_size(index) == 0 do
      defs
    else
      indexed = Enum.with_index(defs)

      # objective id -> the positions (in `defs`) of the spawns it targets
      targets =
        Enum.reduce(indexed, %{}, fn {d, pos}, acc ->
          d
          |> creature_keys()
          |> Enum.flat_map(&Map.get(index, &1, []))
          |> Enum.uniq()
          |> Enum.reduce(acc, fn objective_id, acc ->
            Map.update(acc, objective_id, [pos], &[pos | &1])
          end)
        end)

      by_pos = Map.new(indexed, fn {d, pos} -> {pos, d} end)

      objectives =
        targets
        |> Enum.filter(fn {_objective_id, positions} -> length(positions) >= 2 end)
        |> Enum.sort_by(fn {objective_id, _} -> objective_id end)
        |> Enum.map(fn {objective_id, positions} ->
          {objective_id, Enum.sort_by(positions, &sort_key(by_pos[&1], &1))}
        end)
        |> Enum.reject(fn {objective_id, positions} ->
          match?({:event, _}, objective_id) and Enum.any?(positions, &(index_of(by_pos[&1]) != 0))
        end)

      # The positions no quest objective and no activation mission counts.
      scan_only =
        for {_objective_id, positions} <-
              Enum.reject(objectives, &match?({{:scan, _}, _}, &1)),
            reduce: MapSet.new(Map.keys(by_pos)) do
          acc -> MapSet.difference(acc, MapSet.new(positions))
        end

      # A datacube or journal object that only a scan counts keeps its index: a pickup unlocks the entry
      # of that bit (`Lore.Datacubes.pickup/4`), as The Song of Voreth (40012) does.
      keeps? = fn pos ->
        MapSet.member?(scan_only, pos) and
          BezgelorData.Lore.creature_datacube(by_pos[pos].creature_id) != nil
      end

      # The spawns to number: every unit of an objective that the data numbers not at all,
      # and the units without an index of the others.
      unnumbered =
        for {objective_id, positions} <- objectives, reduce: MapSet.new() do
          acc ->
            uncaptured? = Enum.all?(positions, &(index_of(by_pos[&1]) in [0, nil]))

            none? = &missing?(objective_id, index_of(by_pos[&1]))

            positions
            |> Enum.filter(&((uncaptured? or none?.(&1)) and not keeps?.(&1)))
            |> MapSet.new()
            |> MapSet.union(acc)
        end

      # position -> the positions that share an objective with it
      neighbours =
        for {_objective_id, positions} <- objectives, pos <- positions, reduce: %{} do
          acc -> Map.update(acc, pos, positions, &(&1 ++ positions))
        end

      assigned =
        Enum.reduce(objectives, %{}, fn {_objective_id, positions}, assigned ->
          positions
          |> Enum.filter(&MapSet.member?(unnumbered, &1))
          |> Enum.reduce(assigned, fn pos, assigned ->
            if Map.has_key?(assigned, pos),
              do: assigned,
              else:
                Map.put(
                  assigned,
                  pos,
                  free_index(neighbours[pos], pos, assigned, unnumbered, by_pos)
                  |> shared_index(pos, scan_only)
                )
          end)
        end)

      if assigned == %{},
        do: defs,
        else: indexed |> Enum.map(fn {d, pos} -> maybe_put(d, Map.get(assigned, pos)) end) |> light_parts()
    end
  end

  # The parts between the pieces of the Water Temple's circuit, which no objective counts, are lit with the piece before
  # them (`TempleCircuit.piece_of/1`).
  defp light_parts(defs) do
    if Enum.any?(defs, &TempleCircuit.piece_of/1) do
      units = ObjectiveRules.designed_use_units(TempleCircuit.objective())
      index = for %{creature_id: c} = d <- defs, c in units, into: %{}, do: {Map.get(d, :id) || 0, index_of(d)}
      Enum.map(defs, &maybe_put(&1, index[TempleCircuit.piece_of(&1)]))
    else
      defs
    end
  end

  @doc """
  A spawn with no index of its own (`nil`: an instance document's spawn, a script's, a designed
  one) whose Creature2 is a public event's unit gets 255, "none".

  The client asks a public event objective about such a unit by its index: the unit's
  `prerequisiteIdAnimState` holds a PublicEventObjectiveObject condition (Prerequisite type 119),
  which WildStar64.exe 0x1404a0650 answers with the objective's `(1 << QuestChecklistIdx) & Count`
  (0x5f6b70; Count as the objective's status sets it, 0x5f2510) for an index of 0 and up. The
  index comes from ServerEntityCreate sign-extended (0x457247), so 255 is -1 and asks nothing.
  Sent as 0, every such unit is bit 0: the Vents of Infestation (22493, prerequisite 7393:
  objective 228 "NotEqual" and Active) all read as closed as soon as the count is 1, and the
  client offered the other two no more (player report 1003). A plain count is no bitmask, so no
  numbering of the units would read right; the unit a player used goes from their view instead
  (`Zone.Instance`, `hide_spent_unit/3`).
  """
  @spec event_unit(map()) :: map()
  def event_unit(%{creature_id: creature_id} = spawn_def) when is_integer(creature_id) do
    if index_of(spawn_def) == nil and asks_event_objective?(creature_id),
      do: Map.put(spawn_def, :quest_checklist_idx, @none),
      else: spawn_def
  end

  def event_unit(spawn_def), do: spawn_def

  @doc """
  Does the client draw a unit of this spawn done, and offer it no more, once its entry of a public event's checklist is set?
  It has an entry of its own (0 to 31), and its Creature2 asks the objective about it (`event_unit/1`).
  """
  @spec drawn_done?(map()) :: boolean()
  def drawn_done?(%{creature_id: creature_id} = spawn_def) when is_integer(creature_id),
    do: index_of(spawn_def) in 0..31 and asks_event_objective?(creature_id)

  def drawn_done?(_spawn_def), do: false

  # PrerequisiteType 119 PublicEventObjectiveObject, compared NotEqual: "the objective has not
  # counted this unit".
  @event_objective_object 119
  @not_equal 2

  defp asks_event_objective?(creature_id) do
    with {:ok, creature} <- Store.get_creature_full(creature_id),
         id when is_integer(id) and id > 0 <- Map.get(creature, :prerequisiteIdAnimState),
         {:ok, row} <- Store.get_prerequisite(id) do
      Enum.any?(0..2, fn i ->
        Map.get(row, :"prerequisiteTypeId#{i}") == @event_objective_object and
          Map.get(row, :"prerequisiteComparisonId#{i}") == @not_equal
      end)
    else
      _ -> false
    end
  rescue
    # (the data store is not loaded)
    ArgumentError -> false
  end

  defp index_of(d), do: Map.get(d, :quest_checklist_idx)

  # A captured "none" on a unit that a path mission counts by its bit is no index either.
  defp missing?({:path, _mission}, index), do: index in [nil, @none]
  defp missing?(_objective_id, index), do: index == nil

  defp maybe_put(d, nil), do: d
  defp maybe_put(d, idx), do: Map.put(d, :quest_checklist_idx, idx)

  # The lowest bit no other unit of `pos`'s objectives holds: the data's index of a unit the
  # data numbers, the index given to one already numbered here.
  defp free_index(neighbours, pos, assigned, unnumbered, by_pos) do
    taken =
      neighbours
      |> Enum.reject(&(&1 == pos))
      |> Enum.map(fn other ->
        if MapSet.member?(unnumbered, other),
          do: Map.get(assigned, other),
          else: index_of(by_pos[other])
      end)
      |> Enum.filter(&(is_integer(&1) and &1 >= 0 and &1 < 32))
      |> Enum.reduce(0, &(&2 ||| 1 <<< &1))

    case free_bit(taken, 0) do
      32 -> @none
      bit -> bit
    end
  end

  defp shared_index(@none, pos, scan_only),
    do: if(MapSet.member?(scan_only, pos), do: rem(pos, 32), else: @none)

  defp shared_index(index, _pos, _scan_only), do: index

  defp free_bit(_taken, 32), do: 32

  defp free_bit(taken, bit),
    do: if((taken &&& 1 <<< bit) == 0, do: bit, else: free_bit(taken, bit + 1))

  defp sort_key(d, pos), do: {Map.get(d, :id) || 0, pos}

  defp creature_keys(%{creature_id: creature_id})
       when is_integer(creature_id) and creature_id > 0,
       do: [
         {:creature, creature_id} | Enum.map(Relations.target_groups(creature_id), &{:group, &1})
       ]

  defp creature_keys(_), do: []

  @doc false
  # {:creature, id} | {:group, id} -> the checklist objectives that name it, built once.
  def objective_keys do
    case :persistent_term.get({__MODULE__, :keys}, nil) do
      nil ->
        keys = build_keys()
        if map_size(keys) > 0, do: :persistent_term.put({__MODULE__, :keys}, keys)
        keys

      keys ->
        keys
    end
  end

  @doc "Drop the cached objective index (after reloading static data)."
  def reset, do: :persistent_term.erase({__MODULE__, :keys})

  defp build_keys do
    :quest_objectives
    |> Store.list()
    # `Info.checklist?/1` also holds for the PathSoldierActivate types 27 and 28 by their data.
    |> Enum.filter(&Info.checklist?(%{type: Map.get(&1, :type), data: Map.get(&1, :data, 0)}))
    |> Enum.reduce(%{}, fn o, acc ->
      o
      |> keys_of()
      |> Enum.reduce(acc, fn key, acc -> Map.update(acc, key, [o.id], &[o.id | &1]) end)
    end)
    |> add_path_missions()
    |> add_event_objectives()
  rescue
    _ -> %{}
  end

  # A path mission that counts one bit per activated unit (Explorer ActivateChecklist, a Soldier
  # Demolition / Rescue with a mode) has the same need as a checklist objective: the client reads
  # each unit's bit of the mission's progress. Its units are the target row's creature or
  # TargetGroup; the mission stands in for the objective as `{:path, mission_id}`. The four
  # designed Dead Explorers of "OPERATIONS: Rockridge Recovery" (3180) all read bit 0, so the
  # first one used showed all four done (player report 2099).
  defp add_path_missions(keys) do
    :path_missions
    |> Store.list()
    |> Enum.reduce(keys, fn row, acc ->
      with {:activate_checklist, target} <- BezgelorWorld.Path.Missions.driver(row) do
        creature = Map.get(target, :creature2Id, 0)
        group = Map.get(target, :targetGroupId, 0)

        [if(creature > 0, do: {:creature, creature}), if(group > 0, do: {:group, group})]
        |> Enum.reject(&is_nil/1)
        |> Enum.reduce(acc, fn key, acc ->
          Map.update(acc, key, [{:path, row.id}], &[{:path, row.id} | &1])
        end)
      else
        _ -> add_scan_checklist(acc, row)
      end
    end)
  rescue
    # path data that fails to read leaves the quest checklists numbered as before
    _ -> keys
  end

  # PublicEventObjectiveType ActivateTargetGroupChecklist and TalkToChecklist: their `objectId` is a TargetGroup.
  @event_checklists [4, 18]

  defp add_event_objectives(keys) do
    :public_event_objectives
    |> Store.list()
    |> Enum.reduce(keys, fn row, acc ->
      group = Map.get(row, :objectId, 0)

      if Map.get(row, :publicEventObjectiveTypeEnum, 0) in @event_checklists and group > 0,
        do: Map.update(acc, {:group, group}, [{:event, row.id}], &[{:event, row.id} | &1]),
        else: acc
    end)
  rescue
    # event data that fails to read leaves the quest checklists numbered as before
    _ -> keys
  end

  defp add_scan_checklist(keys, %{pathMissionTypeEnum: @scan_checklist} = row) do
    row
    |> BezgelorWorld.Path.Scientist.targets()
    |> Enum.reduce(keys, fn creature, acc ->
      key = {:scan, scan_group(row.id, creature)}
      Map.update(acc, {:creature, creature}, [key], &[key | &1])
    end)
  end

  defp add_scan_checklist(keys, _row), do: keys

  # The four Eldan Buttons all read zero. The name search also finds panels with
  # indices elsewhere in the world. Number the puzzle on its own, keeping all targets.
  defp scan_group(709, creature) when creature in 19_627..19_630, do: {709, :buttons}
  defp scan_group(mission, _creature), do: mission

  # What a checklist objective's units are (ObjectiveRules.matches?/3 for these types).
  defp keys_of(%{type: type, data: data}) when type in @group_checklists and data > 0,
    do: [{:group, data}]

  defp keys_of(%{type: @unknown10} = o) do
    data = Map.get(o, :data, 0)
    tg = Map.get(o, :targetGroupIdRewardPane, 0)

    cond do
      data > 0 ->
        [{:creature, data}, {:group, data}]

      tg > 0 ->
        [{:group, tg}]

      # (the units our rules give it: the forges of "Firebomb the Forges", 14311, and the circuit of "The Sunken
      # Temple", 11509)
      true ->
        o |> Map.get(:id) |> ObjectiveRules.designed_use_units() |> Enum.map(&{:creature, &1})
    end
  end

  # A soldier activate's `data` is its PathSoldierActivate row: its units are the TargetGroup's. The
  # four designed Cage Panels of "Caged Science" (5261, 7647) all read bit 0, so one opened showed all
  # four open (player report 1791).
  defp keys_of(%{type: type} = o) when type in [27, 28] do
    case Map.get(o, :targetGroupIdRewardPane, 0) do
      tg when is_integer(tg) and tg > 0 -> [{:group, tg}]
      _ -> []
    end
  end

  defp keys_of(_), do: []
end
