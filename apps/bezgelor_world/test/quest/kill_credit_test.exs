defmodule BezgelorWorld.Quest.KillCreditTest do
  @moduledoc """
  Tougher creatures advance a dynamic (per mille) kill objective more (`BezgelorWorld.Quest.KillCredit`).

  A kill is worth the creature's XpMultiplier / count, rounded up to a whole percent. Retail evidence, the tracker in
  recordings: "Mind the Mines, Scrap the Scrab" (5593, objective 8248, count 4), a Scrab Striker gives 25% and the fourth
  completes the step (https://www.youtube.com/watch?v=XWMzPIfFyZQ&t=45, https://www.youtube.com/watch?v=4UHJH34Y1OU&t=90,
  https://www.youtube.com/watch?v=uu4avnomefU&t=101); "Stasis, Interrupted" (objective 15907, count 8), 13% for a Megatech
  Battlebot (the same); "Fire and Brimstone" (5609, objective 8287, count 6), 5% for a Minion, 17% for a Challenger, 30%
  for a Superior (https://www.youtube.com/watch?v=XWMzPIfFyZQ&t=606).

  The second half checks every dynamic kill objective of the client data (about 500, all of whose
  targets are known creatures): no kill is worth 0 or more than the objective, no target needs more kills than
  count / XpMultiplier, and a Challenger never does a step by itself.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, KillCredit, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @mind_the_mines 5593
  # Crimson Isle: Challenger (1.0).
  @scrab_striker 24_054

  @down_stumpkins 4029
  @objective 5287
  # Algoroc, Grim Valley: Minion (XpMultiplier 0.3) and Grunt (0.5).
  @barktooth 20_931
  @trunksplitter 20_932

  @burn_it_down 4667
  # Galeras, Temple of Osiric: Challenger (1.0).
  @front_gunner 23_771
  # Northern Wilds: Challenger (1.0) and Minion (0.3).
  @scratcher 11_910
  @diviner 11_907
  # Algoroc (Emergency Extraction 4785): Superior (1.75).
  @devastator 17_693

  # QuestObjectiveTypes a kill advances and `Info.dynamic?/1` counts in per mille (a kill cluster, 15, too, but its
  # `data` names no unit and none of its rows that count more than one has any).
  @kill_types [2, 8, 16, 46]
  # Of those, the ones whose `data` is a creature (KillCreature, KillCreature2).
  @creature_types [2, 46]

  defp player(quest_id) do
    {:ok, info} = Info.get(quest_id)
    objectives = List.duplicate(0, length(info.objectives))

    %{
      character: %{id: nil, level: 11},
      guid: 1,
      quests: QuestLog.new([%{id: quest_id, state: 1, objectives: objectives}])
    }
  end

  defp kill_all(player, creatures) do
    Enum.map_reduce(creatures, player, fn creature, player ->
      {player, _out} = PlayerQuests.creature_killed(player, creature)
      quest = Enum.find(QuestLog.active(player.quests), &(&1.id == @down_stumpkins))
      {{hd(quest.objectives), quest.state}, player}
    end)
    |> elem(0)
  end

  # Kills `creatures` one after another on objective `objective_id` of `quest_id` (earlier steps done)
  # and returns the progress after each.
  defp kill_on(quest_id, objective_id, creatures) do
    {:ok, info} = Info.get(quest_id)
    index = Enum.find_index(info.objectives, &(&1.id == objective_id))

    start =
      info.objectives
      |> Enum.with_index()
      |> Enum.map(fn {o, i} -> if i < index, do: Info.max_progress(o), else: 0 end)

    creatures
    |> Enum.map_reduce(QuestLog.new([%{id: quest_id, state: 1, objectives: start}]), fn c, log ->
      {:ok, log, _events} =
        QuestLog.objective_update_matching(
          log,
          fn id, o -> id == quest_id and o.id == objective_id end,
          {:kill, c}
        )

      {QuestLog.objective_progress(log, quest_id, index), log}
    end)
    |> elem(0)
  end

  test "a creature's own XpMultiplier replaces its rank's" do
    # Dominion Ultrabot: a Superior with 0.4 of its own.
    assert_in_delta KillCredit.weight(12_526), 0.4, 1.0e-6
    # 0.4 / 5.
    assert KillCredit.permille(%{count: 5}, 12_526) == 80
    # Target Practice: 0 of its own, so a kill counts as 1/count.
    assert KillCredit.permille(%{count: 5}, 50_868) == nil
  end

  describe "Mind the Mines, Scrap the Scrab (retail recordings)" do
    test "the objective is a dynamic KillCreature step of count 4 for the Scrab Striker" do
      {:ok, info} = Info.get(@mind_the_mines)
      objective = Enum.find(info.objectives, &(&1.id == 8248))
      assert {objective.type, objective.data, objective.count} == {2, @scrab_striker, 4}
      assert Info.dynamic?(objective)
      assert_in_delta KillCredit.weight(@scrab_striker), 1.0, 1.0e-6
    end

    test "each Scrab Striker gives 25%, and the fourth completes the step" do
      strikers = List.duplicate(@scrab_striker, 4)
      assert kill_on(@mind_the_mines, 8248, strikers) == [250, 500, 750, 1000]
    end
  end

  # The steps of the same recordings whose count does not divide 100, and that mix ranks.
  describe "a whole percent, rounded up (retail recordings)" do
    test "Stasis, Interrupted (15907, count 8): 13% for each Challenger, eight kills" do
      assert read(List.duplicate(1.0, 8), 8) == [13, 26, 39, 52, 65, 78, 91, 100]
    end

    test "Fire and Brimstone (8287, count 6): Minion, three Challengers, Minion, Superior, Challenger" do
      {:ok, info} = Info.get(5609)
      assert %{count: 6} = objective = Enum.find(info.objectives, &(&1.id == 8287))
      assert Info.dynamic?(objective)

      assert read([0.3, 1.0, 1.0, 1.0, 0.3, 1.75, 1.0], 6) == [5, 22, 39, 56, 61, 91, 100]
    end

    # What the tracker reads after each kill of a creature of these weights.
    defp read(weights, count) do
      Enum.scan([0 | weights], fn weight, done ->
        min(done + div(KillCredit.weight_permille(weight, count), 10), 100)
      end)
      |> tl()
    end
  end

  describe "Burn It Down" do
    test "the objective is a dynamic KillTargetGroups step of count 6 that the Front Gunner advances" do
      {:ok, info} = Info.get(@burn_it_down)
      objective = Enum.find(info.objectives, &(&1.id == 7823))
      assert {objective.type, objective.count} == {8, 6}
      assert Info.dynamic?(objective)
      assert objective.data in Relations.target_groups(@front_gunner)
    end

    test "a Dominion Front Gunner is worth 17%, and six complete it" do
      assert_in_delta KillCredit.weight(@front_gunner), 1.0, 1.0e-6

      assert kill_on(@burn_it_down, 7823, List.duplicate(@front_gunner, 6)) ==
               [170, 340, 510, 680, 850, 1000]
    end
  end

  test "a creature without a rank (difficulty 0) counts as one of the count" do
    # The Shatterforce Outpost Settler Depot 23051, for the count of 12 of Purging the Truth(bound).
    assert KillCredit.weight(23_051) == 0.0
    assert kill_on(5397, 7941, [23_051]) == [83]
  end

  describe "Skywatch Must Hold" do
    test "a Stormwing Warrior is worth 5% and a Stormwing Eviscerator 9% of the count-6 objective" do
      {:ok, info} = Info.get(4733)
      objective = Enum.find(info.objectives, &(&1.id == 6538))
      assert {objective.type, objective.count} == {8, 6}
      assert Info.dynamic?(objective)

      # Stormwing Warrior 17361 (Minion, 0.3) and Stormwing Eviscerator 17359 (Grunt, 0.5).
      assert KillCredit.permille(objective, 17_361) == 50
      assert KillCredit.permille(objective, 17_359) == 90
    end
  end

  describe "Choppin' Down Stumpkins" do
    test "the objective is a dynamic KillTargetGroups step of count 5 that both creatures advance" do
      {:ok, info} = Info.get(@down_stumpkins)
      [objective] = info.objectives
      assert {objective.id, objective.type, objective.count} == {@objective, 8, 5}
      assert Info.dynamic?(objective)

      for creature <- [@barktooth, @trunksplitter],
          do:
            assert(
              10_249 in Relations.target_groups(creature) or
                1289 in Relations.target_groups(creature)
            )
    end

    test "a Barktooth is worth 6% and a Trunksplitter 10%" do
      {:ok, info} = Info.get(@down_stumpkins)
      [objective] = info.objectives

      assert_in_delta KillCredit.weight(@barktooth), 0.3, 1.0e-6
      assert_in_delta KillCredit.weight(@trunksplitter), 0.5, 1.0e-6
      assert KillCredit.permille(objective, @barktooth) == 60
      assert KillCredit.permille(objective, @trunksplitter) == 100
    end

    test "Barktooth and Trunksplitter add up, and the quest stays open until the step is full" do
      progress =
        kill_all(player(@down_stumpkins), [@barktooth, @trunksplitter, @barktooth, @trunksplitter])

      assert progress == [{60, 1}, {160, 1}, {220, 1}, {320, 1}]
    end

    test "seventeen Barktooths are needed, or ten Trunksplitters" do
      achieved = QuestLog.state(:achieved)

      for {creature, kills, before} <- [{@barktooth, 17, 960}, {@trunksplitter, 10, 900}] do
        progress = kill_all(player(@down_stumpkins), List.duplicate(creature, kills))
        assert Enum.take(progress, -2) == [{before, 1}, {1000, achieved}]
      end
    end
  end

  describe "kills needed by rank and count" do
    # Kills of one rank that complete a dynamic objective of the count in the first column, with the
    # XpMultipliers Fodder 0.2, Minion 0.3, Grunt 0.5, Challenger 1.0, Superior 1.75, Prime 3.2 and a
    # group boss's 25.0. The Challenger column is the count.
    @weights [0.2, 0.3, 0.5, 1.0, 1.75, 3.2, 25.0]
    @table %{
      3 => [15, 10, 6, 3, 2, 1, 1],
      4 => [20, 13, 8, 4, 3, 2, 1],
      5 => [25, 17, 10, 5, 3, 2, 1],
      6 => [25, 20, 12, 6, 4, 2, 1],
      8 => [34, 25, 15, 8, 5, 3, 1],
      10 => [50, 34, 20, 10, 6, 4, 1],
      12 => [50, 34, 20, 12, 7, 4, 1],
      20 => [100, 50, 34, 20, 12, 7, 1]
    }

    test "the weights are the creatures' XpMultipliers" do
      for {creature, want} <- [
            {@diviner, 0.3},
            {@trunksplitter, 0.5},
            {@scratcher, 1.0},
            {@devastator, 1.75}
          ],
          do: assert_in_delta(KillCredit.weight(creature), want, 1.0e-6)
    end

    for {count, kills} <- @table do
      test "count #{count}: #{inspect(kills)} kills for weights #{inspect(@weights)}" do
        got = Enum.map(@weights, &KillCredit.kills_needed(&1, unquote(count)))
        assert got == unquote(kills)
      end
    end

    test "a Challenger needs the count: never more, and at most the rounding fewer" do
      for count <- 2..20 do
        kills = KillCredit.kills_needed(1.0, count)
        assert kills == ceil(100 / ceil(100 / count)), "count #{count}: #{kills}"
        assert kills <= count
      end
    end
  end

  describe "every dynamic kill objective" do
    # {quest id, objective, [creature ids a kill of which advances it]} for every dynamic kill
    # objective: its `data` as a creature, or the creatures of its TargetGroup (groups of groups
    # included, `Relations.target_groups/1`).
    defp corpus do
      :persistent_term.get({__MODULE__, :corpus}, nil) ||
        (
          by_group =
            Store.list(:creatures)
            |> Enum.reduce(%{}, fn creature, acc ->
              id = Map.get(creature, :id)

              Enum.reduce(Relations.target_groups(id), acc, fn group, acc ->
                Map.update(acc, group, [id], &[id | &1])
              end)
            end)

          corpus =
            for q <- Store.list(:quests),
                {:ok, info} <- [Info.get(q.id)],
                objective <- info.objectives,
                objective.type in @kill_types,
                Info.dynamic?(objective),
                targets =
                  Enum.uniq(
                    Map.get(by_group, objective.data, []) ++
                      if(
                        objective.type in @creature_types and
                          match?({:ok, _}, Store.get(:creatures, objective.data)),
                        do: [objective.data],
                        else: []
                      )
                  ),
                targets != [],
                do: {info.id, objective, targets}

          :persistent_term.put({__MODULE__, :corpus}, corpus)
          corpus
        )
    end

    defp weighted(corpus) do
      for {quest_id, objective, targets} <- corpus,
          creature <- targets,
          permille = KillCredit.permille(objective, creature),
          permille != nil,
          do: {quest_id, objective, creature, permille}
    end

    test "there are well over 100 of them, and most of their targets have a difficulty weight" do
      corpus = corpus()
      assert length(corpus) > 100, "dynamic kill objectives with targets: #{length(corpus)}"

      objectives_weighted =
        weighted(corpus) |> Enum.uniq_by(fn {_q, o, _c, _p} -> o.id end) |> length()

      assert objectives_weighted > 100,
             "objectives with a weighted target: #{objectives_weighted}"
    end

    test "every kill is worth between a whole percent and the whole objective" do
      bad =
        for {q, o, c, p} <- weighted(corpus()),
            p not in 10..1000 or rem(p, 10) != 0,
            do: {q, o.id, c, p}

      assert bad == []
    end

    test "no target needs more kills than the objective's count / XpMultiplier" do
      too_many =
        for {q, o, c, p} <- weighted(corpus()),
            kills = div(1000 + p - 1, p),
            kills > Float.ceil(o.count / KillCredit.weight(c) - 1.0e-6),
            do: {q, o.id, o.count, c, kills}

      assert too_many == []
    end

    # (Spy Hunter's saboteur, 7306, has the half of a recording.)
    test "a Challenger, or anything weaker, does no more than its share of the count" do
      too_much =
        for {q, o, c, p} <- weighted(corpus()),
            o.id != 7306,
            KillCredit.weight(c) < 1.0 + 1.0e-6,
            p >= 1000 / o.count + 10,
            do: {q, o.id, o.count, c, p}

      assert too_much == []
    end

    test "killing any one target over and over completes the objective and never passes 1000" do
      for {quest_id, objective, creature, permille} <-
            weighted(corpus())
            |> Enum.uniq_by(fn {_q, o, c, _p} -> {o.id, KillCredit.weight(c)} end) do
        {:ok, info} = Info.get(quest_id)
        index = Enum.find_index(info.objectives, &(&1.id == objective.id))
        # Earlier steps done, so a sequential objective can move.
        start =
          info.objectives
          |> Enum.with_index()
          |> Enum.map(fn {o, i} -> if i < index, do: Info.max_progress(o), else: 0 end)

        log = QuestLog.new([%{id: quest_id, state: 1, objectives: start}])
        kills = div(1000 + permille - 1, permille)

        log =
          Enum.reduce(1..kills, log, fn _, log ->
            {:ok, log, _events} =
              QuestLog.objective_update_matching(
                log,
                fn id, o -> id == quest_id and o.id == objective.id end,
                {:kill, creature}
              )

            log
          end)

        progress = QuestLog.objective_progress(log, quest_id, index)

        assert progress == 1000,
               "quest #{quest_id} objective #{objective.id}: #{kills} kills of #{creature} (#{permille} per mille) give #{progress}"
      end
    end
  end
end
