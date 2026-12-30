defmodule BezgelorWorld.Quest.QuestInvariantsTest do
  @moduledoc """
  Property tests of the quest log's invariants (docs/research/2026-10-12-quest-audit.md),
  over the client's real quests:

    * an objective's progress never goes below 0 or above its count (1000 for
      the dynamic, per-mille ones), whatever events arrive in whatever order;
    * a quest is Achieved exactly when every objective is complete;
    * a completed quest never becomes active again except through a new accept
      (repeatables), and turning in is idempotent: the second turn-in is refused
      and grants nothing;
    * an abandoned quest restarts from nothing;
    * the quest log never holds more than its limit (GameFormula 655, 40) of
      counted quests: contracts don't count.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}

  @exile 167
  @dominion 166
  @achieved 2
  @completed 3

  # Quests that start without a previous quest, with at least one objective,
  # have a quest giver and a receiver we know, and are not on the list of dailies that are not served.
  defp candidate_quests do
    :persistent_term.get({__MODULE__, :quests}, nil) ||
      (
        ids =
          for q <- BezgelorData.Store.list(:quests),
              q.id < 12_000,
              {:ok, info} <- [Info.get(q.id)],
              info.objectives != [],
              info.prerequisite_quests == [],
              # a rotating daily that cannot be finished here is not handed out (`:daily_not_served`)
              not BezgelorWorld.Quest.UnservedDailies.unserved?(q.id),
              # so is a story quest that is a dead end (`:quest_not_served`)
              not BezgelorWorld.Quest.UnservedDailies.unserved_story?(q.id),
              Relations.givers(q.id) != [],
              Relations.receivers(q.id) != [],
              # work orders nobody could finish are refused (Tradeskills.WorkOrders)
              BezgelorWorld.Tradeskills.WorkOrders.offered?(info),
              # a quest with a step that nothing counts is refused (Quest.UncountedSteps)
              BezgelorWorld.Quest.UncountedSteps.offered?(info),
              # a task that nobody would take back is refused (Quest.TaskHandIn)
              BezgelorWorld.Quest.TaskHandIn.offered?(info),
              # a holiday daily the day's rotation does not offer is refused before the log's
              # own rules run (Quest.HolidayDailies): not what these properties are about.
              not BezgelorWorld.Quest.HolidayDailies.rotation?(q.id),
              do: q.id

        :persistent_term.put({__MODULE__, :quests}, ids)
        ids
      )
  end

  defp ctx(info, overrides \\ %{}) do
    faction = if Info.field(info, :questPlayerFactionEnum) == 1, do: @dominion, else: @exile

    Map.merge(
      %{
        visible_creatures: MapSet.new(Relations.givers(info.id)),
        level: 50,
        race: Info.field(info, :preq_race),
        class: Info.field(info, :preq_class),
        faction: faction,
        meets_prerequisite: fn _ -> true end,
        # A live event's quest (a Winterfest daily) is refused with :event_closed while its event is
        # off, and the event is global state other tests switch (`LiveEvents.override/2`): these
        # properties are about the quest log's rules, so every event counts as on here. The refusal
        # itself is tested in live_events/winterfest_rotation_test.exs.
        live_event_on: fn _event -> true end,
        # The bags hold what a work order asks for (`QuestLog.complete/5`): the refusal without it is
        # tested in tradeskills/work_order_sets_test.exs.
        item_count: fn _item -> 1_000 end,
        item: nil,
        now: ~U[2026-10-12 12:00:00Z]
      },
      overrides
    )
  end

  defp receiver_ctx(info), do: ctx(info, %{visible_creatures: MapSet.new(Relations.receivers(info.id))})

  # -- generators ----------------------------------------------------------------------

  defp quest_id, do: StreamData.member_of(candidate_quests())

  # An event: progress for an objective type and data of the quest (or noise).
  defp operation(info) do
    own = for o <- info.objectives, do: {o.type, o.data}

    StreamData.one_of([
      StreamData.bind(StreamData.member_of(own), fn {type, data} ->
        StreamData.map(StreamData.integer(1..3_000), &{:progress, type, data, &1})
      end),
      StreamData.map(StreamData.integer(1..3), &{:progress, 2, 0, &1}),
      StreamData.map(StreamData.integer(0..4_000), &{:set, &1}),
      StreamData.constant(:complete),
      StreamData.constant(:complete),
      StreamData.constant(:abandon),
      StreamData.constant(:accept)
    ])
  end

  defp operations(info), do: StreamData.list_of(operation(info), min_length: 1, max_length: 40)

  # -- the model -----------------------------------------------------------------------

  defp step(log, _info, {:progress, type, data, n}) do
    {:ok, log, _events} = QuestLog.objective_update(log, type, data, n)
    {log, []}
  end

  defp step(log, _info, {:set, value}) do
    {:ok, log, _} = QuestLog.objective_set(log, fn _quest, _o -> true end, value)
    {log, []}
  end

  defp step(log, info, :complete) do
    case QuestLog.complete(log, info.id, 0, false, receiver_ctx(info)) do
      {:ok, log, events} -> {log, [events]}
      {:error, _} -> {log, []}
    end
  end

  defp step(log, info, :abandon) do
    case QuestLog.abandon(log, info.id) do
      {:ok, log, _} -> {log, []}
      {:error, _} -> {log, []}
    end
  end

  defp step(log, info, :accept) do
    case QuestLog.accept(log, info.id, ctx(info)) do
      {:ok, log, _} -> {log, [[:accepted]]}
      {:error, _} -> {log, []}
    end
  end

  defp quest(log, id), do: Map.get(log.quests, id)

  defp assert_invariants(log, info) do
    case quest(log, info.id) do
      %{state: state, objectives: values} = q when state in [1, @achieved] ->
        assert length(values) == length(info.objectives)

        for {o, v} <- Enum.zip(info.objectives, values) do
          assert v >= 0, "quest #{q.id} objective #{o.id} went to #{v}"
          assert v <= Info.max_progress(o), "quest #{q.id} objective #{o.id} reached #{v} of #{Info.max_progress(o)}"
        end

        all_done? = Enum.all?(Enum.zip(info.objectives, values), fn {o, v} -> v >= Info.max_progress(o) end)

        if state == @achieved,
          do: assert(all_done?, "quest #{q.id} Achieved with #{inspect(values)}"),
          else: refute(all_done?, "quest #{q.id} Accepted with every objective done #{inspect(values)}")

      _ ->
        :ok
    end
  end

  # -- properties ----------------------------------------------------------------------

  property "objective progress stays within 0..count and Achieved means every objective is done" do
    check all(
            id <- quest_id(),
            ops <- StreamData.bind(StreamData.constant(id), fn id -> operations(elem(Info.get(id), 1)) end),
            max_runs: 400
          ) do
      {:ok, info} = Info.get(id)
      {:ok, log, _} = QuestLog.accept(QuestLog.new(), id, ctx(info))
      assert_invariants(log, info)

      Enum.reduce(ops, log, fn op, log ->
        {log, _} = step(log, info, op)
        assert_invariants(log, info)
        log
      end)
    end
  end

  property "turning in is idempotent: each completion pays out once, and needs an accept before it" do
    check all(
            id <- quest_id(),
            ops <- StreamData.bind(StreamData.constant(id), fn id -> operations(elem(Info.get(id), 1)) end),
            max_runs: 400
          ) do
      {:ok, info} = Info.get(id)
      {:ok, log, _} = QuestLog.accept(QuestLog.new(), id, ctx(info))

      {_log, events} =
        Enum.reduce(ops, {log, [:accepted]}, fn op, {log, acc} ->
          {log, more} = step(log, info, op)
          {log, acc ++ List.flatten(more)}
        end)

      accepts = Enum.count(events, &(&1 == :accepted))
      completions = Enum.count(events, &match?({:complete, _}, &1))
      xp_grants = Enum.count(events, &match?({:xp, _, _}, &1))

      # A completion uses up the accept before it: never more completions than
      # accepts (a quest that can't be taken again, with no flag 0x20 and no repeat period,
      # can't be accepted again after completing), and the experience is granted once per
      # completion.
      assert completions <= accepts
      assert xp_grants <= completions
      if not Info.take_again?(info), do: assert(completions <= 1)
    end
  end

  defp achieve(log, _info) do
    {:ok, log, _} = QuestLog.objective_set(log, fn _q, _o -> true end, 100_000)
    log
  end

  property "a completed quest is refused a second turn-in and keeps its rewards from a second grant" do
    check all(id <- quest_id(), max_runs: 300) do
      {:ok, info} = Info.get(id)
      {:ok, log, _} = QuestLog.accept(QuestLog.new(), id, ctx(info))
      log = achieve(log, info)

      case QuestLog.complete(log, id, 0, false, receiver_ctx(info)) do
        {:ok, done, events} ->
          assert quest(done, id).state == @completed
          # The experience and the credits come once ...
          assert Enum.count(events, &match?({:xp, _, _}, &1)) <= 1
          assert Enum.count(events, &match?({:complete, _}, &1)) == 1
          # ... a second turn-in is refused ...
          assert {:error, _} = QuestLog.complete(done, id, 0, false, receiver_ctx(info))
          # ... and the objective machinery doesn't bring it back to life.
          {:ok, still, more} = QuestLog.objective_set(done, fn _q, _o -> true end, 0)
          assert quest(still, id).state == @completed
          assert more == []

        {:error, _reason} ->
          :ok
      end
    end
  end

  property "abandoning restarts a quest from nothing" do
    check all(
            id <- quest_id(),
            n <- StreamData.integer(1..2_000),
            max_runs: 300
          ) do
      {:ok, info} = Info.get(id)
      {:ok, log, _} = QuestLog.accept(QuestLog.new(), id, ctx(info))
      {:ok, log, _} = QuestLog.objective_set(log, fn _q, _o -> true end, n)

      case QuestLog.abandon(log, id) do
        {:ok, log, _} ->
          assert quest(log, id) == nil or quest(log, id).state not in [1, @achieved]

          case QuestLog.accept(log, id, ctx(info)) do
            # (As a first accept: a quest of optional objectives only is done on accept.)
            {:ok, log, _} ->
              {:ok, fresh, _} = QuestLog.accept(QuestLog.new(), id, ctx(info))
              assert quest(log, id).objectives == quest(fresh, id).objectives
            {:error, _} -> :ok
          end

        {:error, _} ->
          # Cannot be abandoned (flag 0x4000 / 0x8000): it stays as it was.
          assert quest(log, id).state in [1, @achieved]
      end
    end
  end

  property "the log never holds more than its limit of counted quests" do
    limit = QuestLog.max_active()

    check all(ids <- StreamData.list_of(quest_id(), min_length: limit - 2, max_length: limit + 12), max_runs: 40) do
      log =
        Enum.reduce(Enum.uniq(ids), QuestLog.new(), fn id, log ->
          {:ok, info} = Info.get(id)

          case QuestLog.accept(log, id, ctx(info)) do
            {:ok, log, _} -> log
            {:error, _} -> log
          end
        end)

      assert QuestLog.counted_active(log) <= limit
    end
  end

  test "the limit is a real limit: a 41st counted quest is refused" do
    limit = QuestLog.max_active()
    assert limit == 40

    ids = Enum.take(candidate_quests(), limit + 5)

    {log, refused} =
      Enum.reduce(ids, {QuestLog.new(), []}, fn id, {log, refused} ->
        {:ok, info} = Info.get(id)

        case QuestLog.accept(log, id, ctx(info)) do
          {:ok, log, _} -> {log, refused}
          {:error, reason} -> {log, [{id, reason} | refused]}
        end
      end)

    # (Some candidates are refused for other reasons: only the count matters.)
    assert QuestLog.counted_active(log) <= limit
    assert QuestLog.counted_active(log) == limit or refused != []
  end

  describe "exclusive alternatives (questIdExclusionPreq)" do
    # "From the Wreckage" (3479) and "Reporting for Duty" (3480) shut each other out.
    test "taking one refuses the other, while it is active or done" do
      {:ok, a} = Info.get(3479)
      {:ok, b} = Info.get(3480)
      {:ok, log, _} = QuestLog.accept(QuestLog.new(), 3480, ctx(b))

      assert {:error, :prerequisites} = QuestLog.accept(log, 3479, ctx(a))

      # Achieved and completed quests exclude as well ...
      {:ok, achieved, _} = QuestLog.objective_set(log, fn _q, _o -> true end, 100_000)
      assert {:error, :prerequisites} = QuestLog.accept(achieved, 3479, ctx(a))
      {:ok, done, _} = QuestLog.complete(achieved, 3480, 0, false, receiver_ctx(b))
      assert {:error, :prerequisites} = QuestLog.accept(done, 3479, ctx(a))

      # ... an abandoned one doesn't.
      {:ok, abandoned, _} = QuestLog.abandon(log, 3480)
      assert {:ok, _, _} = QuestLog.accept(abandoned, 3479, ctx(a))
    end

    test "one whose save could not be read keeps the other from being taken" do
      {:ok, a} = Info.get(3479)
      log = QuestLog.new([%{id: 3480, unread: "broken"}])

      refute QuestLog.meets_prerequisites?(log, a, ctx(a))
      assert {:error, :not_loaded} = QuestLog.accept(log, 3479, ctx(a))
      assert {:error, :not_loaded} = QuestLog.push(log, 3479, ctx(a))
    end
  end
end
