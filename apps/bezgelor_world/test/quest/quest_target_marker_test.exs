defmodule BezgelorWorld.Quest.QuestTargetMarkerTest do
  @moduledoc """
  Report 33 (bez-kzg): the Mystwing Boomers (29976) of Nature's Uprising (6296) kept
  their quest marker though "Kill ... Mystwing Boomers" (9658) was done and the quest
  achieved.

  The server never names quest targets: the client marks a unit from its own tables
  (Creature2, TargetGroup, QuestObjective) and skips the objectives its quest record's
  completion mask says are done (0x1405510d0: bit 0x04 << index; the unit reward info
  0x140655100). The mask comes from two messages only: ServerQuestInit, whose Flags the
  client stores as the mask verbatim (0x1405fb350), and ServerQuestObjectiveUpdate, from
  whose progress it derives an objective's bit (0x1406115a0). So a done objective's
  targets lose their marker when

    * the objective completes in the session: every change of an objective's progress
      goes out as a ServerQuestObjectiveUpdate (`QuestLog.quest_objective_update/6`,
      which every progress path uses), and
    * the player logs in, changes world or reloads: ServerQuestInit carries the
      ObjectiveNComplete bit of every done objective (`QuestLog.init_packet/2`, 9d78bc82).

  These tests hold both for the report's quest and for every objective of every quest.
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerQuestObjectiveUpdate
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}

  @natures_uprising 6296
  @accepted 1
  @achieved 2

  # A step that is done only after a later one, and that later one: "The Sunken Temple" (6794) powers its generator when
  # the circuit is whole (`BezgelorWorld.Quest.TempleCircuit`). A log with the generator done and the circuit open is one
  # from before the circuit was counted, which the server mends as it reads it. The same for a hidden step that counts
  # together with a visible one before it (`ObjectiveRules.counted_with/1`): "Strange Skeech" (7720) and "The Prime Skeech"
  # (7721), the five Skeech Remains, and "Predators and Prey" (6620), the four cages. So is
  # a log of "The Black Hoods" (5070) with both agents found (7452) and the talk with Agent Zero (7465) open
  # (`BezgelorWorld.Scripts.BlackHoods.mend/2`).
  @done_after %{
    11_491 => 11_509,
    14_074 => 14_170,
    14_075 => 14_169,
    10_292 => 10_516,
    7_452 => 7_465
  }

  defp init_flags(log) do
    [%{flags: flags}] = QuestLog.init_packet(log).active
    flags
  end

  # Is objective `o` done as the client reads `wire` (its progress on the wire)?
  # A checklist's progress is a 32-bit mask: a count above 32 (two hidden, optional counters,
  # 7207 "count" 500 and 7355 "count" 99) can't be shown done by an update; all 32 bits is
  # the most the client counts, and ServerQuestInit's bit says it is done.
  defp client_done?(o, wire) do
    cond do
      Info.checklist?(o) and o.count > 32 -> wire == 0xFFFF_FFFF
      Info.checklist?(o) -> popcount(wire) >= o.count
      true -> wire >= Info.max_progress(o)
    end
  end

  defp popcount(0), do: 0
  defp popcount(n), do: (n &&& 1) + popcount(n >>> 1)

  test "report 33: Nature's Uprising as the player had it, after a relog: every objective's bit is set" do
    {:ok, info} = Info.get(@natures_uprising)
    assert [9658, 9659, 16132] = Enum.map(info.objectives, & &1.id)

    log =
      QuestLog.new([
        %{id: @natures_uprising, state: @achieved, flags: 2, objectives: [1000, 4, 1]}
      ])

    flags = init_flags(log)

    # 0x04 the kill (Mystwing Boomers and Lopp), 0x08 the rescues, 0x10 the hidden step.
    assert (flags &&& 0x04) != 0, "the kill objective's targets would keep their marker"
    assert (flags &&& 0x08) != 0
    assert (flags &&& 0x10) != 0
  end

  test "report 33: in the session, the kill that finishes 9658 tells the client it is done" do
    log =
      QuestLog.new([
        %{id: @natures_uprising, state: @accepted, flags: 2, objectives: [857, 4, 0]}
      ])

    {:ok, log, events} = QuestLog.objective_set(log, fn _q, o -> o.id == 9658 end, 1000)

    assert {:send,
            %ServerQuestObjectiveUpdate{
              quest_id: @natures_uprising,
              objective_index: 0,
              completed: 1000
            }} in events

    assert (init_flags(log) &&& 0x04) != 0
  end

  test "every objective of every quest: completing it sends its update, and ServerQuestInit carries its bit" do
    failures =
      for quest <- Store.list(:quests),
          {:ok, info} <- [Info.get(quest.id)],
          info.objectives != [],
          {o, i} <- Enum.with_index(info.objectives),
          i < 6,
          failure = check(info, o, i),
          failure != nil,
          do: failure

    checked =
      Store.list(:quests)
      |> Enum.map(&Info.get(&1.id))
      |> Enum.count(&match?({:ok, %{objectives: [_ | _]}}, &1))

    assert checked > 1_000, "the quest tables are not loaded"
    assert failures == [], "#{length(failures)} objectives: #{inspect(Enum.take(failures, 10))}"
  end

  # Every earlier objective done (a sequential one waits for them), this one at zero: set it
  # to its maximum as any progress path does, then read the update and a fresh init. The steps that
  # stand for this one (The Emissary's three agents) stay at zero too: one of them done, so is this one. So does the step
  # whose act does this hidden one (the converter of If It Ain't Broke, Break It). A step that is done only after a later
  # one (`@done_after`) stays at zero while that one is open, and is done with it.
  defp check(info, o, i) do
    alternatives = [ObjectiveRules.done_with(o.id) | ObjectiveRules.alternatives(o.id)]

    earlier = info.objectives |> Enum.take(i) |> Enum.reject(&(@done_after[&1.id] == o.id))
    done = MapSet.new(Enum.flat_map(earlier, &[&1.id, @done_after[&1.id]]))

    progress =
      for other <- info.objectives,
          do:
            if(other.id in done and other.id != o.id and other.id not in alternatives,
              do: Info.max_progress(other),
              else: 0
            )

    log = QuestLog.new([%{id: info.id, state: @accepted, flags: 0, objectives: progress}])

    {:ok, log, events} =
      QuestLog.objective_set(log, fn _q, x -> x.id == o.id end, Info.max_progress(o))

    update =
      Enum.find_value(events, fn
        {:send, %ServerQuestObjectiveUpdate{objective_index: ^i, completed: wire}} -> wire
        _ -> nil
      end)

    cond do
      # A count of 0 (QuestObjective count 0: 45 rows) is done from the start: nothing to send.
      Info.max_progress(o) == 0 ->
        if (init_flags(log) &&& 0x04 <<< i) == 0, do: {info.id, o.id, o.type, :init_bit_clear}

      update == nil ->
        {info.id, o.id, o.type, :no_update}

      not client_done?(o, update) ->
        {info.id, o.id, o.type, {:update_not_done, update}}

      (init_flags(log) &&& 0x04 <<< i) == 0 ->
        {info.id, o.id, o.type, :init_bit_clear}

      true ->
        nil
    end
  end
end
