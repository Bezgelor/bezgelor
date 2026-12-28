defmodule BezgelorWorld.Quest.TaskHandInTest do
  @moduledoc """
  A task that nobody would take back is not handed out; one already in the log is left alone
  (`BezgelorWorld.Quest.TaskHandIn`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.BugReport.Context
  alias BezgelorWorld.{DesignedSpawns, Imbuements, LiveEvents, Why, WhyFixtures}
  alias BezgelorWorld.Quest.{Info, QuestLog, Relations, TaskHandIn, UnservedDailies}
  alias BezgelorWorld.Why.{Objective, Quest, QuestRefusal}
  alias BezgelorWorld.Zone.Creatures

  # The six Winterfest tasks: "Jingle Sells" (9752, 9753), "Limited Time Only" (9754, 9755) and
  # "Many Happy Returns" (9756, 9757).
  @winterfest [9752, 9753, 9754, 9755, 9756, 9757]
  @jingle_sells 9752

  # "The Dominion Legions": a task without a receiver that may be completed without an accept (flag 0x1).
  @auto_complete 8928

  defp ctx(quest_id) do
    {:ok, info} = Info.get(quest_id)
    dominion? = Info.field(info, :questPlayerFactionEnum) == 1

    %{
      visible_creatures: MapSet.new(),
      level: 50,
      race: 1,
      class: 1,
      faction: if(dominion?, do: 166, else: 167),
      meets_prerequisite: fn _ -> true end,
      live_event_on: fn _ -> true end,
      item: nil,
      now: ~U[2026-12-22 12:00:00Z]
    }
  end

  test "the six Winterfest tasks are refused" do
    for id <- @winterfest do
      assert {:error, :no_hand_in} = QuestLog.accept(QuestLog.new(), id, ctx(id)), "quest #{id}"
    end
  end

  test "the player is told why, on the refusal and by /c why" do
    text = QuestRefusal.text(:accept, :no_hand_in, @jingle_sells, %{})

    assert text ==
             "This quest is not offered yet: there is nobody on this server to hand it in to."

    assert QuestRefusal.text(:complete, :no_hand_in, @jingle_sells, %{}) == text

    assert {:ok, reasons} = Quest.blockers(@jingle_sells, WhyFixtures.snap(%{level: 50}))
    assert Enum.any?(reasons, &(&1.text =~ "nobody on this server to hand it in to"))
  end

  test "one the player already has stays in the log and can be abandoned" do
    held = %{id: @jingle_sells, state: 1, flags: 2, objectives: [0], reset: nil}
    log = QuestLog.new([held])

    assert {:error, :already_in_progress} =
             QuestLog.accept(log, @jingle_sells, ctx(@jingle_sells))

    assert %{active: [%{quest_id: @jingle_sells}]} = QuestLog.init_packet(log)

    assert {:ok, log, _} = QuestLog.abandon(log, @jingle_sells)
    refute QuestLog.quest_state(log, @jingle_sells) in [1, 2]
  end

  describe "a finished one from before the rule" do
    test "/c why and a refused hand-in say that nobody takes it, and send the player to nobody" do
      # A task without any receiver, one whose receiver stands nowhere, a rotating daily without one.
      daily = Enum.find(UnservedDailies.all(), &match?({_, {:no_receiver, nil}}, &1)) |> elem(0)
      absent = TaskHandIn.absent() |> Map.keys() |> Enum.min()

      for id <- [@jingle_sells, absent, daily] do
        snap = finished(id)
        assert {:ok, :nobody} = Quest.hand_in(id, snap), "quest #{id}"

        assert {[line], %{answer: :blocked}} = Why.explain_quest(id, snap)
        assert line =~ "there is nobody on this server to hand it in to. You can abandon it."

        assert {:ok, %{answer: :blocked, quest_lines: [line]}} = Objective.explain(id, nil, snap)
        assert line =~ "there is nobody on this server to hand it in to. You can abandon it."

        for reason <- [:no_quest_receiver, :no_communicator] do
          assert QuestRefusal.text(:complete, reason, id, snap) ==
                   "There is nobody on this server to hand this quest in to. You can abandon it."
        end

        # What the text promises.
        assert {:ok, _log, _} = QuestLog.abandon(snap.log, id)
      end
    end

    test "somebody who takes it after all, in view, is named as before" do
      {id, receiver} = Enum.min(TaskHandIn.absent())
      snap = %{finished(id) | visible: [receiver]}
      assert {:ok, {:ready, _names}} = Quest.hand_in(id, snap)
    end

    test "one that is handed in from the communicator is not sent to a person" do
      info =
        Enum.find(infos(), fn info ->
          Info.communicator_received?(info) and Relations.receivers(info.id) == [] and
            not Info.auto_complete?(info) and Context.quest_title(info.id) != nil and
            not UnservedDailies.unserved?(info.id)
        end)

      snap = finished(info.id)
      assert {:ok, :communicator} = Quest.hand_in(info.id, snap)
      assert {[line | _], %{answer: :nothing_wrong}} = Why.explain_quest(info.id, snap)
      assert line =~ "Hand it in from your communicator."

      assert QuestRefusal.text(:complete, :no_quest_receiver, info.id, snap) ==
               "This quest is handed in from your communicator."
    end

    test "no finished quest names a receiver it does not have" do
      for info <- infos() do
        {lines, _meta} = Why.explain_quest(info.id, finished(info.id))
        refute Enum.any?(lines, &(&1 =~ "to ,")), "quest #{info.id}: #{inspect(lines)}"
      end
    end
  end

  defp finished(id) do
    {:ok, info} = Info.get(id)
    held = %{id: id, state: 2, flags: 2, objectives: full(info), reset: nil}
    WhyFixtures.snap(%{level: 50, log: QuestLog.new([held])})
  end

  test "one the player failed can be started again" do
    failed = %{id: @jingle_sells, state: 4, flags: 0, objectives: [0], reset: nil}

    assert {:ok, log, _} =
             QuestLog.accept(QuestLog.new([failed]), @jingle_sells, ctx(@jingle_sells))

    assert QuestLog.quest_state(log, @jingle_sells) == QuestLog.state(:accepted)

    # and /c why does not name the hand-in as a reason against it.
    snap = WhyFixtures.snap(%{level: 50, log: QuestLog.new([failed])})
    assert {:ok, reasons} = Quest.blockers(@jingle_sells, snap)
    refute Enum.any?(reasons, &(&1.text =~ "nobody on this server"))
  end

  describe "what the rule leaves alone" do
    test "a task with the auto-complete flag is taken" do
      assert Relations.receivers(@auto_complete) == []

      assert {:ok, _log, _} =
               QuestLog.accept(QuestLog.new(), @auto_complete, ctx(@auto_complete))
    end

    test "every refused task has no receiver, no call that takes or brings it, and is not finished by the server" do
      refused = for info <- infos(), not TaskHandIn.offered?(info), do: info
      assert length(refused) > length(@winterfest)
      everybody = MapSet.new(1..100_000)

      for info <- refused, not is_map_key(TaskHandIn.absent(), info.id) do
        assert Info.field(info, :type) == 11, "quest #{info.id}"
        assert Relations.receivers(info.id) == [], "quest #{info.id}"

        refute Info.auto_complete?(info) or Imbuements.quest?(info.id) or
                 Info.communicator_received?(info) or Info.call_turn_in?(info) or
                 QuestLog.call_quest?(info.id) or Info.unreceived?(info),
               "quest #{info.id}"

        # Nothing but the server itself could complete it, and the server completes only the tutorial's quests,
        # imbuements and the ones `Info.unreceived?/1` names.
        done = %{id: info.id, state: 2, flags: 0, objectives: full(info), reset: nil}
        log = QuestLog.new([done])
        ctx = %{ctx(info.id) | visible_creatures: everybody}

        assert {:error, :no_quest_receiver} = QuestLog.complete(log, info.id, 0, false, ctx)
        assert {:error, :no_communicator} = QuestLog.complete(log, info.id, 0, true, ctx)
      end
    end

    test "a quest that is not a task, or has a receiver, is not this rule's to refuse" do
      for info <- infos(),
          Info.field(info, :type) != 11 or Relations.receivers(info.id) != [],
          not is_map_key(TaskHandIn.absent(), info.id) do
        assert TaskHandIn.offered?(info), "quest #{info.id}"
      end
    end
  end

  # Fails when a receiver stands after all: take its quest out of the list.
  test "the receivers on the list stand in no world, no instance and no live event" do
    standing = standing_creatures()
    assert MapSet.size(standing) > 1000

    for {id, receiver} <- TaskHandIn.absent() do
      {:ok, info} = Info.get(id)
      assert Relations.receivers(id) == [receiver], "quest #{id}"
      refute Info.auto_complete?(info) or Info.communicator_received?(info), "quest #{id}"
      refute Info.call_turn_in?(info), "quest #{id}"

      refute receiver in standing,
             "quest #{id} can be handed in now: take it out of Quest.TaskHandIn"
    end
  end

  defp infos do
    for q <- Store.list(:quests), {:ok, info} <- [Info.get(q.id)], do: info
  end

  defp full(info), do: Enum.map(info.objectives, &Info.max_progress/1)

  # Every creature the server puts somewhere: the open worlds, the instances' definitions and the live events'.
  defp standing_creatures do
    worlds =
      Enum.map(Store.get_all_spawn_zones(), & &1.world_id) ++ Map.keys(DesignedSpawns.all())

    open =
      for world <- Enum.uniq(worlds),
          {:ok, defs, _} <- [Creatures.world_spawn_defs(world)],
          spawn <- defs,
          do: spawn.creature_id

    instances =
      for file <- Path.wildcard(Application.app_dir(:bezgelor_data, "priv/data/instances/*.json")),
          spawn <- file |> File.read!() |> Jason.decode!() |> Map.get("spawns") |> List.wrap(),
          id <- creature_ids(spawn["creature_id"]),
          do: id

    events =
      for %{id: event} <- LiveEvents.definitions(),
          spawn <- LiveEvents.event_spawn_defs(event),
          do: spawn.creature_id

    MapSet.new(open ++ instances ++ events)
  end

  defp creature_ids(%{} = by_side), do: Map.values(by_side)
  defp creature_ids(id), do: List.wrap(id)
end
