defmodule BezgelorWorld.Quest.UnservedDailiesTest do
  @moduledoc """
  A rotating daily that cannot be finished here is not handed out; one already in the log is left alone
  (`BezgelorWorld.Quest.UnservedDailies`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Paths, Store}
  alias BezgelorWorld.{DesignedSpawns, Faction, Why, WhyFixtures}

  alias BezgelorWorld.Quest.{
    Communicator,
    ContentSteps,
    Info,
    ObjectiveRules,
    QuestLog,
    Relations,
    UncountedSteps,
    UnservedDailies
  }

  alias BezgelorWorld.Zone.{Creatures, PlayerQuests}

  # "Adventure: Veteran War of the Wilds" (Exile), and "Dungeon: Prime Stormtalon's Lair", which can be finished.
  @unserved 9865
  @served 9843

  defp ctx(quest_id) do
    %{
      visible_creatures: MapSet.new(Relations.givers(quest_id)),
      level: 50,
      race: 1,
      class: 1,
      faction: 167,
      meets_prerequisite: fn _ -> true end,
      item: nil,
      now: ~U[2026-12-20 12:00:00Z]
    }
  end

  test "a new one is refused, a daily that can be finished is taken" do
    assert {:error, :daily_not_served} =
             QuestLog.accept(QuestLog.new(), @unserved, ctx(@unserved))

    assert {:ok, log, _} = QuestLog.accept(QuestLog.new(), @served, ctx(@served))
    assert QuestLog.quest_state(log, @served) == QuestLog.state(:accepted)
  end

  test "one the player already has stays in the log, as it is" do
    held = %{id: @unserved, state: 1, flags: 2, objectives: [0], reset: nil}
    log = QuestLog.new([held])

    assert %{state: 1, objectives: [0]} = log.quests[@unserved]
    assert {:error, :already_in_progress} = QuestLog.accept(log, @unserved, ctx(@unserved))
    assert %{active: [%{quest_id: @unserved}]} = QuestLog.init_packet(log)
  end

  test "Following the Elder Voices (GitHub #3182) is not offered once the two quests before it are done" do
    assert UnservedDailies.unserved_story?(5119)
    {:ok, info} = Info.get(5119)
    assert Enum.sort(info.prerequisite_quests) == [5117, 5118]
  end

  test "a story quest that is a dead end is refused, and stays with who has it" do
    for {id, {_reason, step}} <- UnservedDailies.stories() do
      {:ok, info} = Info.get(id)
      assert Enum.any?(info.objectives, &(&1.id == step)), "quest #{id}"
      refute UnservedDailies.unserved?(id)

      done = for p <- info.prerequisite_quests, do: held(p, 3)
      assert {:error, :quest_not_served} = QuestLog.accept(QuestLog.new(done), id, ctx(id))

      log = QuestLog.new([held(id, 1) | done])
      assert {:error, :already_in_progress} = QuestLog.accept(log, id, ctx(id))
      assert QuestLog.quest_state(log, id) == QuestLog.state(:accepted)
    end
  end

  defp held(id, state), do: %{id: id, state: state, flags: 2, objectives: [], reset: nil}

  test "/c why gives the reason for each of them, as the accept does" do
    for {id, _} <- Map.merge(UnservedDailies.all(), UnservedDailies.stories()) do
      {:ok, info} = Info.get(id)
      done = for p <- info.prerequisite_quests, do: held(p, 3)
      snap = WhyFixtures.snap(%{level: 50, log: QuestLog.new(done)})

      assert {:ok, reasons} = Why.Quest.blockers(id, snap)
      assert Why.Quest.blocked?(reasons), "quest #{id}"

      assert Enum.any?(reasons, &(&1.text =~ "it cannot be completed on this server")),
             "quest #{id}"

      {lines, _meta} = Why.explain_quest(id, snap)
      refute Enum.any?(lines, &(&1 =~ "Nothing stops you")), "quest #{id}"
    end

    # Who has one is not told that it is in the way.
    log = QuestLog.new([held(@unserved, 1)])

    assert {:ok, [%{tag: :state}]} =
             Why.Quest.blockers(@unserved, WhyFixtures.snap(%{level: 50, log: log}))
  end

  describe "the calls that deliver one" do
    test "none is the server's to ring: the client starts them by itself" do
      for {id, _} <- Map.merge(UnservedDailies.all(), UnservedDailies.stories()),
          call <- Communicator.delivering(id),
          do: assert(Communicator.call_zone(call) == nil, "call #{call.id} for quest #{id}")
    end

    # Refused by `Quest.UncountedSteps`: its Soulfrost Phantasm (71284) stands nowhere in Arcterra.
    test "7872 for Priming the Pillar: the answer is refused, and the player is told in chat and by /c why" do
      {quest, before} = {10_413, 10_412}
      assert [%{id: 7872} = call] = Communicator.delivering(quest)
      assert Communicator.call_zone(call) == nil

      info = %{
        # (far above any database character's id: the call saves the quest's state under it)
        character: %{id: 7_000_413, level: 50, race: 1, class: 1, faction_id: 167},
        quests: QuestLog.new([held(before, 3)])
      }

      # The client shows the call and says so: the quest is Mentioned, a missed call in its log.
      {info, _} = PlayerQuests.communicator_action(info, quest, true)

      {info, out} =
        PlayerQuests.accept(info, quest, PlayerQuests.no_item(), %{visible_creatures: []})

      refute QuestLog.quest_state(info.quests, quest) in [1, 2]
      assert [{:player, :server_chat, _}] = out

      snap = WhyFixtures.snap(%{level: 50, log: info.quests})
      assert {:ok, [%{text: "it is not offered yet" <> _}]} = Why.Quest.blockers(quest, snap)

      assert Why.QuestRefusal.text(:accept, :step_not_counted, quest, snap) ==
               "This quest is not offered yet: one of its steps cannot be done on this server."
    end

    # GitHub #2436. Its portal leads to a world we have not built (`:no_way_in`).
    for {quest, before, call, faction} <- [{9088, 9086, 5427, 167}, {9090, 9089, 5428, 166}] do
      test "#{call} for The Lone Guardian (#{quest}): refused for that one reason, and it rings again" do
        {quest, before, call} = {unquote(quest), unquote(before), unquote(call)}
        assert [%{id: ^call} = row] = Communicator.delivering(quest)
        # The client's to ring, not the server's.
        assert Bitwise.band(Map.get(row, :flags) || 0, 1) == 0

        character = %{
          id: 7_000_000 + quest,
          level: 45,
          race: 1,
          class: 1,
          faction_id: unquote(faction)
        }

        info = %{character: character, quests: QuestLog.new([held(before, 3)])}

        rings? = fn log, level ->
          Communicator.offers?(quest, %{
            level: level,
            race: 1,
            class: 1,
            faction: unquote(faction),
            log: log
          })
        end

        assert rings?.(info.quests, 45)
        refute rings?.(info.quests, 44)
        refute rings?.(QuestLog.new(), 45)

        {info, _} = PlayerQuests.communicator_action(info, quest, true)

        {info, out} =
          PlayerQuests.accept(info, quest, PlayerQuests.no_item(), %{visible_creatures: []})

        refute QuestLog.quest_state(info.quests, quest) in [1, 2]
        assert [{:player, :server_chat, _}] = out

        # Nothing else stands in the way, and the call is there for them still: whoever has done the chapter before gets
        # the quest by the call as soon as it is off the list.
        snap =
          WhyFixtures.snap(%{
            level: 45,
            character: %{faction_id: unquote(faction)},
            log: info.quests
          })

        assert {:ok, [%{text: "it is not offered yet" <> _}]} = Why.Quest.blockers(quest, snap)
        assert rings?.(info.quests, 45)
      end
    end

    test "7632 for Clues in the Ice: who answers has the quest" do
      {quest, before} = {10_029, 10_425}
      assert [%{id: 7632}] = Communicator.delivering(quest)

      info = %{
        character: %{id: 7_000_029, level: 50, race: 1, class: 1, faction_id: 167},
        quests: QuestLog.new([held(before, 3)])
      }

      {info, _} = PlayerQuests.communicator_action(info, quest, true)

      {info, _out} =
        PlayerQuests.accept(info, quest, PlayerQuests.no_item(), %{visible_creatures: []})

      assert QuestLog.quest_state(info.quests, quest) == QuestLog.state(:accepted)
    end
  end

  # "[DAILY] If It's Not One Threat, It's Another [GROUP 2+]": Rimetusk 70455, the one unit of Arcterra that
  # counts for both sides' quests, is level 50 and hostile to both (test/quest/arcterra_challenge_units_test.exs).
  # {quest, its step, the creature that gives and receives it, race, faction}
  @rimetusk 70_455
  @arcterra 3335
  @threats [{10_057, 19_159, 70_762, 1, 167}, {10_058, 19_160, 71_030, 5, 166}]

  describe "[DAILY] If It's Not One Threat, It's Another" do
    test "the one Rimetusk stands in Arcterra: alone, level 50, back in 50 s, hostile to both sides" do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(@arcterra)
      standing = Enum.filter(defs, &(&1.creature_id == @rimetusk))
      assert [spawn] = standing, "#{length(standing)} Rimetusk spawns in Arcterra"

      assert spawn.world_id == @arcterra and spawn.entity_type == 0
      assert spawn.respawn_time_ms == 50_000
      refute spawn.stand_in
      assert %{value: 50.0} = Enum.find(spawn.stat_overrides, &(&1.stat_id == 10))

      for player <- [167, 166],
          do: assert(Faction.disposition(spawn.faction1, player) == :hostile)
    end

    test "both sides' quests ask for three kills of that unit, and nothing else" do
      placed = standing_creatures()

      for {quest, step_id, contact, race, faction} <- @threats do
        assert @rimetusk in placed, "quest #{quest}"

        assert {:ok, info} = Info.get(quest)
        assert [step] = info.objectives, "quest #{quest}"
        assert %{id: ^step_id, type: 8, data: 13_026, count: 3, flags: 512} = step
        refute Info.dynamic?(step), "quest #{quest}"

        assert Info.communicator_received?(info), "quest #{quest}"

        assert contact in Relations.givers(quest), "quest #{quest}: giver"
        assert contact in Relations.receivers(quest), "quest #{quest}: receiver"

        # The group of groups 13026 -> 13024 -> the creatures, Rimetusk among them.
        assert 13_024 in Relations.target_groups(@rimetusk), "quest #{quest}"
        assert 13_026 in Relations.target_groups(@rimetusk), "quest #{quest}"

        assert ObjectiveRules.matches?(
                 step,
                 {:kill, @rimetusk},
                 Relations.target_groups(@rimetusk)
               ),
               "quest #{quest}"

        assert UncountedSteps.uncounted(info) == [] and UncountedSteps.unplaced(info) == [],
               "quest #{quest}"

        assert {:ok, log, _} =
                 QuestLog.accept(QuestLog.new(), quest, ctx_for(quest, race, faction))

        assert QuestLog.quest_state(log, quest) == QuestLog.state(:accepted), "quest #{quest}"
      end
    end

    test "an unrelated kill leaves it at nothing, and three of the unit count one, two, three" do
      # (Creature2 2 stands in no group at all.)
      assert Relations.target_groups(2) == []

      for {quest, _step, _contact, race, faction} <- @threats do
        {:ok, log, _} = QuestLog.accept(QuestLog.new(), quest, ctx_for(quest, race, faction))

        assert [%{objectives: [0], state: 1}] = log |> kill(2) |> QuestLog.active(),
               "quest #{quest}"

        one = kill(log, @rimetusk)
        assert [%{objectives: [1], state: 1}] = QuestLog.active(one), "quest #{quest}: kill 1"

        two = kill(one, @rimetusk)
        assert [%{objectives: [2], state: 1}] = QuestLog.active(two), "quest #{quest}: kill 2"

        # The third kill achieves it; nothing hands it in behind the player's back.
        three = kill(two, @rimetusk)
        assert [%{objectives: [3], state: 2}] = QuestLog.active(three), "quest #{quest}: kill 3"
      end
    end

    test "it is handed in by communicator with nobody in view, and can be taken again after the reset" do
      now = ~U[2026-12-23 12:00:00Z]

      for {quest, _step, _contact, race, faction} <- @threats do
        accept_ctx = ctx_for(quest, race, faction)

        assert accept_ctx.visible_creatures |> MapSet.to_list() |> Enum.sort() == [
                 contact_id(quest)
               ]

        {:ok, log, _} = QuestLog.accept(QuestLog.new(), quest, accept_ctx)

        log = Enum.reduce(1..3, log, fn _, log -> kill(log, @rimetusk) end)

        assert QuestLog.quest_state(log, quest) == QuestLog.state(:achieved), "quest #{quest}"

        # No receiver is in view: the plain hand-in is refused, the communicator one is not.
        assert {:error, :no_quest_receiver} =
                 QuestLog.complete(log, quest, 0, false, unseen(accept_ctx))

        assert {:ok, done, _} = QuestLog.complete(log, quest, 0, true, unseen(accept_ctx))
        assert %{state: 3, reset: %DateTime{} = reset} = done.quests[quest]
        assert DateTime.compare(reset, now) == :gt

        # Tomorrow it is on offer again; before the reset it is not.
        assert {:error, :not_reset} = QuestLog.accept(done, quest, accept_ctx)

        assert {:ok, again, _} =
                 QuestLog.accept(done, quest, %{
                   accept_ctx
                   | now: DateTime.add(reset, 60, :second)
                 })

        assert QuestLog.quest_state(again, quest) == QuestLog.state(:accepted), "quest #{quest}"
      end
    end
  end

  defp contact_id(10_057), do: 70_762
  defp contact_id(10_058), do: 71_030

  defp ctx_for(quest, race, faction) do
    %{
      visible_creatures: MapSet.new([contact_id(quest)]),
      level: 50,
      race: race,
      class: 1,
      faction: faction,
      meets_prerequisite: fn _ -> true end,
      item: nil,
      now: ~U[2026-12-23 12:00:00Z]
    }
  end

  defp unseen(ctx), do: %{ctx | visible_creatures: MapSet.new()}

  # A kill of `creature_id` as `Zone.PlayerQuests` does it, as the log it leaves.
  defp kill(log, creature_id) do
    {info, _out} =
      PlayerQuests.creature_killed(
        %{character: %{id: nil, level: 50}, quests: log, guid: 1},
        creature_id
      )

    info.quests
  end

  test "each is a quest of a rotating group, with a step of its own" do
    assert map_size(UnservedDailies.all()) > 0

    for {id, {_reason, step}} <- UnservedDailies.all() do
      {:ok, quest} = Store.get(:quests, id)
      assert quest.periodicQuestGroupId > 0, "quest #{id}"
      {:ok, info} = Info.get(id)
      assert step == nil or Enum.any?(info.objectives, &(&1.id == step)), "quest #{id}"
    end
  end

  # The ten "Adventure: Veteran ..." dailies: the end of the adventure does their step now
  # (`ContentSteps.veteran_adventure_steps/0`), so a holder can finish. They are still not handed out: whether to
  # offer them again is a decision of its own. Take them out of the list and out of here together.
  @finishable [9865, 9866, 9867, 9868, 9869, 9870, 9871, 9872, 10_011, 10_012]

  test "the veteran adventures on the list can be finished by who holds them" do
    counted = ContentSteps.veteran_adventure_steps() |> Map.values() |> List.flatten()

    for id <- @finishable do
      assert {:uncounted, step} = UnservedDailies.all()[id], "quest #{id}"
      assert step in counted, "quest #{id}"
    end
  end

  # These fail when a quest can be finished after all: take it out of the list.
  describe "each is still on the list for a reason" do
    test "the step is counted by nothing: no event, no place, no emote, no code that names it" do
      counted =
        Map.merge(
          ObjectiveRules.event_success_objectives(),
          ObjectiveRules.prime_event_success_objectives()
        )

      by_name = ContentSteps.veteran_adventure_steps() |> Map.values() |> List.flatten()
      code = code_without_the_list()

      for {id, {:uncounted, step}} <- UnservedDailies.all(), id not in @finishable do
        refute step in by_name, served(id)
        {:ok, info} = Info.get(id)
        objective = Enum.find(info.objectives, &(&1.id == step))

        refute Map.has_key?(counted, step), served(id)
        refute ObjectiveRules.location_objective?(objective), served(id)
        assert Enum.empty?(ObjectiveRules.emote_ids(objective)), served(id)
        refute code =~ ~r/(?<![\d_])(#{step}|#{underscored(step)})(?![\d_])/, served(id)
      end
    end

    test "the units of the step stand in no world and no instance" do
      standing = standing_creatures()
      assert MapSet.size(standing) > 1000

      for {id, {:no_units, step}} <- Map.merge(UnservedDailies.all(), UnservedDailies.stories()) do
        {:ok, info} = Info.get(id)
        units = info.objectives |> Enum.find(&(&1.id == step)) |> units()
        assert Enum.filter(units, &(&1 in standing)) == [], served(id)
      end
    end

    test "the units of the step have no activate spell" do
      # (a unit that has one, the teleportation panel of the Elder Vault)
      assert activate_spells(26_670) == [35_764]

      for {id, {:no_use, step}} <- Map.merge(UnservedDailies.all(), UnservedDailies.stories()) do
        {:ok, info} = Info.get(id)
        objective = Enum.find(info.objectives, &(&1.id == step))
        named = Enum.reject(units(objective), &(&1 in [0, nil]))
        assert named != [], "quest #{id}"
        refute ObjectiveRules.location_objective?(objective), served(id)

        for unit <- named, do: assert(activate_spells(unit) == [], served(id))
      end
    end

    test "the step's portal leads nowhere we know" do
      teleports =
        :code.priv_dir(:bezgelor_data)
        |> Path.join("data/objective_teleports.json")
        |> File.read!()
        |> Jason.decode!()
        |> Map.fetch!("teleports")

      for {id, {:no_way_in, step}} <- UnservedDailies.stories() do
        assert [%{"to" => nil}] = Enum.filter(teleports, &(&1["objective"] == step)), served(id)
      end
    end

    test "no receiver stands, and there is no hand-in by communicator" do
      standing = standing_creatures()

      for {id, {:no_receiver, nil}} <- UnservedDailies.all() do
        {:ok, info} = Info.get(id)
        assert Enum.filter(Relations.receivers(id), &(&1 in standing)) == [], served(id)
        refute Info.communicator_received?(info) or Info.call_turn_in?(info), served(id)
      end
    end
  end

  defp activate_spells(unit) do
    {:ok, row} = Store.get_creature_full(unit)

    for key <- [
          :spell4IdActivate00,
          :spell4IdActivate01,
          :spell4IdActivate02,
          :spell4IdActivate03
        ],
        spell = Map.get(row, key, 0),
        spell not in [0, nil],
        do: spell
  end

  defp served(id), do: "quest #{id} can be finished now: take it out of Quest.UnservedDailies"

  # Steps of types 2, 5 and 12 name a creature, those of 8, 14 and 18 a TargetGroup; any may have a TargetGroup too.
  defp units(%{type: type, data: data, target_group: group}) do
    named = if type in [2, 5, 12], do: [data], else: []
    grouped = if type in [8, 14, 18], do: Paths.target_group_creatures(data), else: []
    named ++ grouped ++ Paths.target_group_creatures(group)
  end

  # Every creature the server puts somewhere: the open worlds, and the instances' definitions.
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

    MapSet.new(open ++ instances)
  end

  defp creature_ids(%{} = by_side), do: Map.values(by_side)
  defp creature_ids(id), do: List.wrap(id)

  # Without the list itself, and without `@collecting` of `Imbuements`, whose numbers are quest ids: quest 9543 there
  # shares its number with step 9543 of quest 6252.
  @quest_ids ~r/^  @collecting \[.*?^  \]/ms

  defp code_without_the_list do
    [__DIR__, "../../lib/**/*.ex"]
    |> Path.join()
    |> Path.expand()
    |> Path.wildcard()
    |> Enum.reject(&String.ends_with?(&1, "/unserved_dailies.ex"))
    |> Enum.map_join("\n", &(&1 |> File.read!() |> String.replace(@quest_ids, "")))
  end

  defp underscored(n), do: "#{div(n, 1000)}_#{String.pad_leading("#{rem(n, 1000)}", 3, "0")}"
end
