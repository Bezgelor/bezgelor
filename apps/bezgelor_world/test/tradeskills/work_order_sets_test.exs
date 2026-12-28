defmodule BezgelorWorld.Tradeskills.WorkOrderSetsTest do
  @moduledoc """
  The work orders of objective type 31 (GitHub 2995, 743): each draws a row from a set of six
  "Obtain (item) to be delivered to (place)" rows the client's tables hold
  (`BezgelorWorld.Tradeskills.WorkOrders`). The table that pairs orders and sets, checked against the
  static data, who can learn to craft what they ask for, and the rules of the quest log: the item that
  counts, what the hand-in takes, the row the client is told, and the next day.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Store, Tradeskills}
  alias BezgelorProtocol.Packets.World.{ServerQuestObjectiveUpdate, ServerQuestStateChange}
  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}
  alias BezgelorWorld.Tradeskills.WorkOrders
  alias BezgelorWorld.Why.QuestRefusal

  @tier_prerequisite 19
  @now ~U[2026-12-05 12:00:00Z]

  # The Weaponsmith's three daily orders of Thayd's board, tier 2 (Apprentice): the items each can name, in
  # the order Brand, Mortar, Chargers, Talons, Blasters, Neuroblade.
  @weaponsmith %{
    # Work Order: Weaponsmith Training. Apprentice's Training Brand, ... Training Neuroblade
    10_348 => {20_275, [81_404, 81_405, 81_406, 81_407, 81_408, 81_409]},
    # Work Order: Prototype Production. Apprentice's Prototype Brand, ... Prototype Neuroblade
    10_359 => {20_282, [81_410, 81_411, 81_412, 81_413, 81_414, 81_415]},
    # Work Order: Capstone Crafts. Apprentice's Capstone Brand, ... Capstone Neuroblade
    10_369 => {20_288, [81_416, 81_417, 81_418, 81_419, 81_420, 81_421]}
  }

  # The quests with a type 31 objective whose set the tables do not show.
  @refused [
    # Armorer, titanium weave: Titanium on My Mind, The Titanium Special, Providing Armor Afield,
    # Titanium Protoweaving, Proud Titanium, A Titanic Sheet, Titanium of War, In Titanium We Trust
    6216,
    6217,
    6218,
    6383,
    7236,
    7237,
    7238,
    7270,
    # Armorer, xenocite: Keeping the Prize in Xenocite, Full Plate Xenocite, Embrace Perfection
    6292,
    6293,
    6294,
    # Tailor: Canvas for Support, Catch as Catch Canvas, The Grand Canvas, Weaving In and Out of Focus,
    # Moxie Magnification, Reach for the Starloom
    7292,
    7293,
    7294,
    8426,
    8427,
    9224,
    # No trade: Graylight's Golden Rule, The Survivalist's Handbook (twice)
    6252,
    10_081,
    10_082
  ]

  # The Master orders (tier 6; Complex, Genetic and Datascape gear), six for each tradeskill and one of each
  # group for each faction. Only recipes teach their schematics, and nothing gives those.
  @master [
    # Armorer
    10_151,
    10_157,
    10_177,
    10_187,
    10_197,
    10_207,
    # Outfitter
    10_225,
    10_235,
    10_245,
    10_255,
    10_265,
    10_275,
    # Tailor
    10_289,
    10_302,
    10_312,
    10_322,
    10_332,
    10_344,
    # Weaponsmith
    10_354,
    10_364,
    10_374,
    10_384,
    10_394,
    10_404
  ]

  defp info!(id) do
    {:ok, info} = Info.get(id)
    info
  end

  defp set_infos do
    for q <- Store.list(:quests),
        {:ok, info} <- [Info.get(q.id)],
        Enum.any?(info.objectives, &(&1.type == 31)),
        do: info
  end

  defp rows(first),
    do: for(id <- first..(first + 5), {:ok, row} <- [Store.get_quest_objective(id)], do: row)

  defp ctx(id, extra \\ %{}) do
    Map.merge(
      %{
        visible_creatures: MapSet.new(Relations.givers(id) ++ Relations.receivers(id)),
        level: 50,
        race: 1,
        class: 1,
        faction: 167,
        meets_prerequisite: fn _ -> true end,
        item: nil,
        now: @now
      },
      extra
    )
  end

  defp accept!(id, now \\ @now) do
    {:ok, log, events} = QuestLog.accept(QuestLog.new(), id, ctx(id, %{now: now}))
    {log, events}
  end

  defp changes(events),
    do: for({:send, %ServerQuestStateChange{} = p} <- events, do: {p.state, p.quest_objective_id})

  defp takes(events),
    do: for({kind, item, n} <- events, kind in [:take_item, :hand_in_item], do: {item, n})

  # The order in the log with a row of our choice.
  defp name_row(log, id, row), do: put_in(log.quests[id].drawn, row)

  # What the bags hold.
  defp holding(held), do: %{item_count: &Map.get(held, &1, 0)}

  defp count(log, id, n) do
    {:ok, log, events} = QuestLog.objective_set(log, fn quest_id, _o -> quest_id == id end, n)
    {log, events}
  end

  # The schematics a row's own one is learned after: none when it comes with the tier; otherwise the one
  # that makes the item its achievement (type 35, craft N of an item) counts, and so on.
  defp learned_after(schematic_id, makers) do
    if Tradeskills.auto_learn?(Tradeskills.schematic(schematic_id)) do
      []
    else
      [reward] =
        for r <- Store.list(:tradeskill_achievement_rewards),
            %{schematics: taught} <- [Tradeskills.achievement_reward(r.achievementId)],
            schematic_id in taught,
            do: r

      {:ok, achievement} = Store.get(:achievements, reward.achievementId)
      assert %{achievementTypeId: 35, objectId: item} = achievement, "schematic #{schematic_id}"
      before = Map.fetch!(makers, item)
      [before | learned_after(before, makers)]
    end
  end

  describe "the sets" do
    test "are 240 runs of six rows no quest owns, each asking for 6 of what a schematic makes" do
      owned =
        for q <- Store.list(:quests),
            {:ok, info} <- [Info.get(q.id)],
            o <- info.objectives,
            into: MapSet.new(),
            do: o.id

      firsts = Map.values(WorkOrders.sets())
      assert length(firsts) == 240

      all = Enum.flat_map(firsts, &rows/1)
      assert length(all) == 1440
      assert all |> Enum.uniq_by(& &1.id) |> length() == 1440

      for row <- all do
        assert %{type: 38, count: 6} = row, "row #{row.id}"
        refute row.id in owned, "row #{row.id}"
        assert is_integer(Info.collect_item(row)), "row #{row.id}"
      end
    end

    test "each belongs to one order, of its tradeskill and tier" do
      orders =
        for info <- set_infos(),
            Enum.any?(info.objectives, &Map.has_key?(&1, :set_items)),
            do: info

      assert length(orders) == 240

      sets =
        for info <- orders do
          assert [%{type: 31, count: 6, data: set, set_items: items}] = info.objectives
          assert items |> Enum.uniq() |> length() == 6

          {:ok, %{prerequisiteTypeId0: @tier_prerequisite, objectId0: tier_id}} =
            Store.get(:prerequisites, Info.field(info, :prerequisiteId))

          %{tradeSkillId: trade, tier: tier} = Tradeskills.tier_row(tier_id)

          schematics =
            for row <- rows(WorkOrders.sets()[set]), do: Tradeskills.schematic(row.data)

          assert Enum.all?(schematics, &(&1.tradeSkillId == trade)), "order #{info.id}"

          # One row of the client's own is a tier off: 20484, the Journeyman's Training Chargers of the Artisan
          # order 10352.
          off = Enum.count(schematics, &(&1.tier != tier))
          assert off == if(info.id == 10_352, do: 1, else: 0), "order #{info.id}"
          {trade, set}
        end

      assert sets |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() == 240
      # Weaponsmith, Armorer, Outfitter, Tailor
      assert sets |> Enum.frequencies_by(&elem(&1, 0)) == %{1 => 60, 12 => 60, 14 => 60, 21 => 60}
    end

    test "the Weaponsmith's three orders can name these weapons, and only these" do
      for {id, {first, items}} <- @weaponsmith do
        assert [%{data: set} = objective] = info!(id).objectives
        assert WorkOrders.sets()[set] == first
        assert Info.collect_items(objective) == items
      end
    end

    test "five rows name one item in the tracker's text and ask for another; no order draws them" do
      misnamed =
        for {_set, first} <- WorkOrders.sets(),
            row <- rows(first),
            {:ok, text} = BezgelorData.get_text(row.localizedTextIdFull),
            [_, shown] = Regex.run(~r/\$m\(schematic=(\d+)\)/, text),
            String.to_integer(shown) != row.data,
            do: row.id

      assert Enum.sort(misnamed) == [19_735, 19_949, 20_134, 20_152, 20_484]

      for info <- set_infos(), WorkOrders.offered?(info), day <- 0..19 do
        row = WorkOrders.draw(info, QuestLog.daily_seed(DateTime.add(@now, day, :day)))
        refute row in misnamed, "order #{info.id}"
      end

      # 20484 is the third row of 10352's set
      seeds = for day <- 0..99, do: QuestLog.daily_seed(DateTime.add(@now, day, :day))
      drawn = seeds |> Enum.map(&WorkOrders.draw(info!(10_352), &1)) |> Enum.uniq() |> Enum.sort()
      assert drawn == [20_482, 20_483, 20_485, 20_486, 20_487]
    end

    test "the orders without a set are refused, and there are twenty" do
      refused =
        for info <- set_infos(), WorkOrders.refusal(info) == :work_order_unknown, do: info.id

      assert Enum.sort(refused) == Enum.sort(@refused)
    end
  end

  describe "who can craft what an order names" do
    test "every row of the first five tiers: with the tier, or after crafting the group before it" do
      by_offer = Enum.group_by(set_infos(), &WorkOrders.refusal/1)
      offered = for info <- by_offer[nil], do: hd(info.objectives)
      assert length(offered) == 216

      schematics =
        for o <- offered, row <- rows(WorkOrders.sets()[o.data]), uniq: true do
          assert WorkOrders.learnable?(row), "row #{row.id}"
          row.data
        end

      makers = Map.new(schematics, &{Tradeskills.schematic(&1).item2IdOutput, &1})

      # Training comes with the tier; Prototype after some Training pieces, Capstone after some Prototypes
      steps = schematics |> Enum.map(&length(learned_after(&1, makers))) |> Enum.frequencies()
      assert steps == %{0 => 120, 1 => 120, 2 => 120}

      # The same tradeskill and never a higher tier: who may take the order can get there
      for schematic <- schematics, before <- learned_after(schematic, makers) do
        %{tradeSkillId: trade, tier: tier} = Tradeskills.schematic(schematic)
        assert %{tradeSkillId: ^trade, tier: before_tier} = Tradeskills.schematic(before)
        assert before_tier <= tier
      end
    end

    test "no row of the 24 Master orders, which are refused and say why" do
      master =
        for info <- set_infos(), WorkOrders.refusal(info) == :work_order_unlearnable, do: info

      assert master |> Enum.map(& &1.id) |> Enum.sort() == Enum.sort(@master)

      for %{objectives: [o]} <- master, row <- rows(WorkOrders.sets()[o.data]) do
        refute WorkOrders.learnable?(row), "row #{row.id}"
        assert Tradeskills.schematic(row.data).tier == 6
      end

      id = hd(@master)
      assert {:error, :work_order_unlearnable} = QuestLog.accept(QuestLog.new(), id, ctx(id))
      assert QuestRefusal.text(:accept, :work_order_unlearnable, id, %{}) =~ "learn to craft"
    end
  end

  describe "the row the client is told" do
    test "is one of the set, the same all day, and changes with the days" do
      for {id, {first, _items}} <- @weaponsmith do
        info = info!(id)

        drawn =
          for day <- 0..59,
              do: WorkOrders.draw(info, QuestLog.daily_seed(DateTime.add(@now, day, :day)))

        assert Enum.sort(Enum.uniq(drawn)) == Enum.to_list(first..(first + 5)), "order #{id}"

        # The quest day runs from 10:00 UTC
        assert WorkOrders.draw(info, QuestLog.daily_seed(~U[2026-12-05 10:00:00Z])) ==
                 WorkOrders.draw(info, QuestLog.daily_seed(~U[2026-12-06 09:59:59Z]))
      end

      assert WorkOrders.draw(info!(6097), 1) == nil
    end

    test "goes with the accept, the achievement and the login list, and stays with the quest" do
      {log, events} = accept!(10_348)
      row = log.quests[10_348].drawn
      assert row in 20_275..20_280
      assert changes(events) == [{1, row}]

      # Taken again the same day after an abandon: the same row
      {:ok, abandoned, events} = QuestLog.abandon(log, 10_348)
      assert changes(events) == [{6, 0}]
      {:ok, again, _} = QuestLog.accept(abandoned, 10_348, ctx(10_348))
      assert again.quests[10_348].drawn == row

      # Another day's login names the row the order was taken with
      stored = %{id: 10_348, state: 1, flags: 2, objectives: [3], reset: nil, drawn: 20_279}

      assert [%{quest_objective_id: 20_279, objectives: [3]}] =
               QuestLog.init_packet(QuestLog.new([stored]), @now).active

      {_log, events} = count(log, 10_348, 6)
      assert changes(events) == [{2, row}]
    end

    test "an order taken before rows were drawn has its set's first; other quests have none" do
      stored = %{id: 10_348, state: 1, flags: 2, objectives: [0], reset: nil}
      assert QuestLog.new([stored]).quests[10_348].drawn == 20_275
      assert QuestLog.new([Map.put(stored, :drawn, 0)]).quests[10_348].drawn == 20_275
      assert QuestLog.new([Map.put(stored, :drawn, 20_282)]).quests[10_348].drawn == 20_275

      {log, events} = accept!(6097)
      refute Map.has_key?(log.quests[6097], :drawn)
      assert changes(events) == [{1, 0}]
      assert [%{quest_objective_id: 0}] = QuestLog.init_packet(log, @now).active
    end

    test "an order that was ready at the old count of 1 is Accepted again; a filled one stays ready" do
      stored = %{id: 10_348, state: 2, flags: 2, objectives: [1], reset: nil}
      assert %{state: 1, objectives: [1], drawn: 20_275} = QuestLog.new([stored]).quests[10_348]

      filled = %{stored | objectives: [6]}
      assert %{state: 2, objectives: [6]} = QuestLog.new([filled]).quests[10_348]
    end
  end

  describe "the item that counts" do
    test "is the one the row names, no other of the set" do
      [objective] = info!(10_348).objectives

      for {row, item} <- Enum.zip(20_275..20_280, 81_404..81_409),
          do: assert(WorkOrders.item(objective, %{drawn: row}) == item)

      # A CollectItem or ObtainSchematic objective counts its own item, whatever the quest
      [obtain | _] = info!(6097).objectives
      assert WorkOrders.item(obtain, %{}) == Info.collect_item(obtain)
      assert WorkOrders.item(obtain, nil) != nil
    end
  end

  describe "the hand-in" do
    test "needs six of the named item, takes six, and leaves the rest of the set" do
      {log, _} = accept!(10_348)
      # 20277 names the Chargers (81406)
      log = name_row(log, 10_348, 20_277)
      held = holding(%{81_404 => 9, 81_406 => 7, 81_409 => 9})

      {five, _} = count(log, 10_348, 5)
      assert QuestLog.quest_state(five, 10_348) == 1

      assert {:error, :not_achieved} =
               QuestLog.complete(five, 10_348, 0, false, ctx(10_348, held))

      {six, _} = count(five, 10_348, 9)
      assert six.quests[10_348].objectives == [6]
      assert {:ok, done, events} = QuestLog.complete(six, 10_348, 0, false, ctx(10_348, held))

      assert takes(events) == [{81_406, 6}]
      assert Enum.any?(events, &match?({:tradeskill_xp, 2, n} when n > 0, &1))
      assert Enum.any?(events, &match?({:currency, 4, n} when n > 0, &1))

      # Not again today, again after the reset
      assert {:error, :not_reset} = QuestLog.accept(done, 10_348, ctx(10_348))

      assert {:ok, _, _} =
               QuestLog.accept(done, 10_348, ctx(10_348, %{now: ~U[2026-12-06 10:00:01Z]}))
    end

    test "is refused when the items are gone; the order counts what is left and can be filled again" do
      {log, _} = accept!(10_348)
      log = name_row(log, 10_348, 20_277)
      {ready, _} = count(log, 10_348, 6)

      # Two of the named item left, plenty of another of the set
      left = holding(%{81_404 => 9, 81_406 => 2})

      assert {:error, :work_order_items} =
               QuestLog.complete(ready, 10_348, 0, false, ctx(10_348, left))

      assert {:ok, open, events} = QuestLog.recount_order(ready, 10_348, left.item_count)
      assert %{state: 1, objectives: [2], drawn: 20_277} = open.quests[10_348]

      assert [
               {:reopened,
                %ServerQuestStateChange{quest_id: 10_348, state: 1, quest_objective_id: 20_277}},
               {:send,
                %ServerQuestObjectiveUpdate{quest_id: 10_348, objective_index: 0, completed: 2}},
               {:save, %{state: 1, objectives: [2]}}
             ] = events

      text = QuestRefusal.text(:complete, :work_order_items, 10_348, %{log: open})
      assert text =~ "takes 6 of Apprentice's Training Chargers"
      assert text =~ "you have 2"

      {again, events} = count(open, 10_348, 6)
      assert changes(events) == [{2, 20_277}]
      full = ctx(10_348, holding(%{81_406 => 6}))
      assert {:ok, _, _} = QuestLog.complete(again, 10_348, 0, false, full)
    end

    test "nothing is recounted while the order is open, or while it has its items" do
      {log, _} = accept!(10_348)
      item = WorkOrders.item(hd(info!(10_348).objectives), log.quests[10_348])

      assert {:ok, ^log, []} = QuestLog.recount_order(log, 10_348, fn _ -> 0 end)
      {ready, _} = count(log, 10_348, 6)

      assert {:ok, ^ready, []} =
               QuestLog.recount_order(ready, 10_348, &if(&1 == item, do: 6, else: 0))
    end

    test "an abandoned order takes nothing" do
      {log, _} = accept!(10_348)
      {log, _} = count(log, 10_348, 4)
      {:ok, _log, events} = QuestLog.abandon(log, 10_348)
      assert takes(events) == []
    end
  end

  # Quest2 questIdExclusionPreq0: 10348 (Thayd) and 10349 (Thermock Hold) name each other; 10368 (Thermock
  # Hold) names itself, and 10369 (Thayd), the same Capstone order, names 10368.
  describe "one town a day" do
    @late ~U[2026-12-06 09:59:59Z]
    @tomorrow ~U[2026-12-06 10:00:01Z]
    @day_after ~U[2026-12-07 12:00:00Z]

    defp at(id, now), do: ctx(id, %{now: now, item_count: fn _item -> 6 end})

    defp hand_in!(log, id, now) do
      {:ok, log, _} = QuestLog.accept(log, id, at(id, now))
      {log, _} = count(log, id, 6)
      {:ok, log, _} = QuestLog.complete(log, id, 0, false, at(id, now))
      log
    end

    test "the same order of the other town is refused on the day of the hand-in and offered on the next" do
      for {done, other} <- [{10_348, 10_349}, {10_349, 10_348}, {10_368, 10_369}] do
        log = hand_in!(QuestLog.new(), done, @now)

        for now <- [@now, @late],
            do: assert({:error, :prerequisites} = QuestLog.accept(log, other, at(other, now)))

        assert {:ok, _, _} = QuestLog.accept(log, other, at(other, @tomorrow))
      end
    end

    test "an order that names itself can be taken again on another day, and so can the other town's" do
      first = hand_in!(QuestLog.new(), 10_368, @now)
      assert {:error, :not_reset} = QuestLog.accept(first, 10_368, at(10_368, @late))

      second = hand_in!(first, 10_368, @tomorrow)
      assert {:error, :prerequisites} = QuestLog.accept(second, 10_369, at(10_369, @tomorrow))

      third = hand_in!(second, 10_369, @day_after)
      assert QuestLog.quest_state(third, 10_369) == 3
    end

    test "an order still in the log shuts the other town's out, whatever the day" do
      {log, _} = accept!(10_348)
      assert {:error, :prerequisites} = QuestLog.accept(log, 10_349, at(10_349, @day_after))
      {ready, _} = count(log, 10_348, 6)
      assert {:error, :prerequisites} = QuestLog.accept(ready, 10_349, at(10_349, @day_after))
    end

    test "the login list has an order of today as completed, and leaves out one of an earlier day" do
      log = hand_in!(QuestLog.new(), 10_368, @now)

      assert QuestLog.init_packet(log, @late).completed ==
               [%{quest_id: 10_368, completed_today: true}]

      assert QuestLog.init_packet(log, @tomorrow).completed == []
    end

    test "other repeatable quests keep their exclusions and their place in the list" do
      # 4486 is daily, and 4485 names it
      assert Info.repeat_period(info!(4486)) == 1
      log = QuestLog.new([%{id: 4486, state: 3, reset: ~U[2026-12-06 10:00:00Z]}])

      assert QuestLog.shut_out_by(log, info!(4485), @day_after) == [4486]

      assert QuestLog.init_packet(log, @day_after).completed ==
               [%{quest_id: 4486, completed_today: false}]
    end
  end
end
