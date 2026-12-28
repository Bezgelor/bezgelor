defmodule BezgelorWorld.Quest.ObjectiveStandInsTest do
  @moduledoc """
  The designed stand-ins for three ActivateEntity (type 5) objectives the server could never complete, one per
  class of the audit in docs/design/quest-objective-coverage.md (`tools/research/type5_objectives.py`). They are
  our design choice, not retail evidence (docs/design/designed-values.md, Quests):

    * `sole_step`: "Look to the sky" (They're Back! 3766, objective 4855) is done when the quest is accepted
      (bez-8fzv);
    * `follow_up`: "The cure worked!" (The New Plague 5618, objective 13062) completes with the step before it
      (bez-83i0);
    * `store`: "Purchase \"Title: Smart Shopper\" ... and redeem it to your character inventory" (Learning to
      Shop 10510, objective 21267) completes when the item is taken from the account inventory into the
      character (bez-5n9o).

  Each runs through the real quest code (accept, the event, turn-in) and the quest after it can be taken.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorDb.AccountItems
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.{ServerQuestObjectiveUpdate, ServerQuestStateChange}
  alias BezgelorWorld.Account.Items
  alias BezgelorWorld.Quest.{Communicator, Info, MemoryStore, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @exile 167
  @dominion 166
  @completed 3

  # Learning to Shop: the store item the text names (Item2 86245 "Title: Smart Shopper", AccountItem 875).
  @smart_shopper 86_245
  @smart_shopper_account_item 875

  defp ctx(overrides) do
    Map.merge(
      %{
        visible_creatures: MapSet.new(),
        level: 15,
        race: 1,
        class: 1,
        faction: @exile,
        meets_prerequisite: fn _ -> true end,
        item: nil,
        now: ~U[2026-10-23 12:00:00Z]
      },
      overrides
    )
  end

  defp completed(ids),
    do: Enum.map(ids, &%{id: &1, state: @completed, flags: 0, objectives: [], reset: nil})

  defp objective(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    Enum.find(info.objectives, &(&1.id == objective_id))
  end

  defp sent(events), do: for({:send, packet} <- events, do: packet)

  # Turn in at a receiver the player sees, or from the communicator when the quest allows it.
  defp turn_in(log, quest_id, ctx) do
    {:ok, info} = Info.get(quest_id)

    case Relations.receivers(quest_id) do
      [_ | _] = receivers ->
        QuestLog.complete(log, quest_id, 0, false, %{
          ctx
          | visible_creatures: MapSet.new(receivers)
        })

      [] ->
        assert Info.communicator_received?(info)
        QuestLog.complete(log, quest_id, 0, true, ctx)
    end
  end

  # Accept from a giver the player sees, or from the communicator call that offers it.
  defp accept(log, quest_id, ctx) do
    case Relations.givers(quest_id) do
      [_ | _] = givers ->
        QuestLog.accept(log, quest_id, %{ctx | visible_creatures: MapSet.new(givers)})

      [] ->
        assert Communicator.delivered?(quest_id)
        QuestLog.accept(log, quest_id, Map.put(ctx, :communicator_offers?, &(&1 == quest_id)))
    end
  end

  defp quest_info(quests, level),
    do: %{character: %{id: nil, level: level}, guid: 1, quests: QuestLog.new(quests)}

  defp updates(out) do
    for {:player, :server_quest_objective_update, data} <- out do
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, index, _} = PacketReader.read_uint32(r)
      {quest_id, index}
    end
  end

  defp states(out) do
    for {:player, :server_quest_state_change, data} <- out do
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, state, _} = PacketReader.read_uint32(r)
      {quest_id, state}
    end
  end

  defp quest_id(row), do: Map.get(row, :id) || Map.get(row, :ID)

  defp progress(info, quest_id),
    do: info.quests |> QuestLog.active() |> Enum.find(&(&1.id == quest_id))

  # Every objective of the quests of levels 1 to 15 (the audit's scope) for which `fun` holds.
  defp levelling_objectives(fun) do
    for q <- Store.list(:quests),
        Map.get(q, :conLevel, 0) in 1..15,
        {:ok, info} <- [Info.get(quest_id(q))],
        o <- info.objectives,
        fun.(o),
        do: o.id
  end

  describe "sole_step: They're Back! (3766) is done when accepted (bez-8fzv)" do
    test "4855 is the quest's only objective, visible, with nothing to use" do
      {:ok, info} = Info.get(3766)

      assert [%{id: 4855, type: 5, data: 0, target_group: 0, locations: [], flags: 0x10}] =
               info.objectives

      o = hd(info.objectives)
      assert ObjectiveRules.sole_step_stand_in?(o)
      assert Info.undriven?(o)
    end

    test "only the audited row: the class's other rows (a puzzle, a taxi, a watch party) are not done on accept" do
      assert levelling_objectives(&ObjectiveRules.sole_step_stand_in?/1) == [4855]

      for {quest_id, objective_id} <- [{3156, 4105}, {7543, 13_671}, {10_638, 21_527}] do
        o = objective(quest_id, objective_id)
        assert o.type == 5 and o.data == 0 and o.target_group == 0 and o.locations == []
        refute Info.undriven?(o), "#{objective_id}"
      end
    end

    test "accepting it achieves it; turned in, Finish Him! (3770) can be taken" do
      ctx = ctx(%{level: 8, faction: @exile})
      log = QuestLog.new(completed([3780, 3765]))

      {:ok, log, events} = accept(log, 3766, ctx)
      packets = sent(events)

      assert %ServerQuestObjectiveUpdate{quest_id: 3766, objective_index: 0, completed: 1} in packets

      assert %ServerQuestStateChange{quest_id: 3766, state: 2} in packets
      assert QuestLog.quest_state(log, 3766) == QuestLog.state(:achieved)

      # Without it, 3770 is refused; after the turn-in it is accepted.
      assert {:error, :prerequisites} = accept(log, 3770, ctx)
      {:ok, log, _} = turn_in(log, 3766, ctx)
      assert QuestLog.quest_state(log, 3766) == @completed
      assert {:ok, log, _} = accept(log, 3770, ctx)
      assert QuestLog.quest_state(log, 3770) == QuestLog.state(:accepted)
    end

    test "a player who already holds it unfinished gets it on the next quest update" do
      info = quest_info([%{id: 3766, state: 1, flags: 0, objectives: [0], reset: nil}], 8)
      # Any objective update runs over every active quest (here a kill nothing of 3766 asks for).
      {info, out} = PlayerQuests.objective(info, 2, 1, 1)
      assert {3766, 0} in updates(out)
      assert {3766, 2} in states(out)
      assert progress(info, 3766).state == QuestLog.state(:achieved)
    end
  end

  describe "follow_up: The New Plague (5618) completes \"The cure worked!\" with the cure (bez-83i0)" do
    # Objectives: 8403 collect 7, 8404 make the cure, 8405 cure 3 prisoners (I.V. units, TargetGroup 1154 =
    # creature 13276), 13062 "The cure worked!" (sequential), 13060 hidden and optional.
    @iv_unit 13_276

    test "13062 is a visible sequential step after another required one, with nothing to use" do
      o = objective(5618, 13_062)
      assert o.type == 5 and o.data == 0 and o.target_group == 0 and o.locations == []
      assert Info.sequential?(o) and not Info.hidden?(o) and not Info.optional?(o)
      assert ObjectiveRules.follow_up_stand_in?(o)
    end

    test "only the audited rows, of every quest: Frontal Siege, Combat Training and the holiday rows are not" do
      every =
        for q <- Store.list(:quests),
            {:ok, info} <- [Info.get(quest_id(q))],
            o <- info.objectives,
            ObjectiveRules.follow_up_stand_in?(o),
            do: o.id

      assert Enum.sort(every) == [6459, 13_062, 21_182, 21_183]
      refute ObjectiveRules.follow_up_stand_in?(objective(3132, 4100))
      refute ObjectiveRules.follow_up_stand_in?(objective(9829, 18_799))
    end

    test "the third prisoner cured completes it and the quest; before that it waits" do
      info =
        quest_info([%{id: 5618, state: 1, flags: 0, objectives: [7, 1, 1, 0, 0], reset: nil}], 15)

      {info, out} = PlayerQuests.activated(info, @iv_unit)
      assert {5618, 2} in updates(out)
      refute {5618, 3} in updates(out)
      assert progress(info, 5618).objectives == [7, 1, 2, 0, 0]

      {info, out} = PlayerQuests.activated(info, @iv_unit)
      assert {5618, 2} in updates(out)
      assert {5618, 3} in updates(out)
      assert {5618, 2} in states(out)
      quest = progress(info, 5618)
      assert quest.state == QuestLog.state(:achieved)
      assert Enum.at(quest.objectives, 3) == 1
    end

    test "turned in, Taking Ehlsa Alive (5620) can be taken" do
      ctx = ctx(%{level: 15, faction: @dominion})

      info =
        quest_info(
          completed([5616]) ++
            [%{id: 5618, state: 1, flags: 0, objectives: [7, 1, 2, 0, 0], reset: nil}],
          15
        )

      {info, _} = PlayerQuests.activated(info, @iv_unit)
      log = info.quests
      assert QuestLog.quest_state(log, 5618) == QuestLog.state(:achieved)

      assert {:error, :prerequisites} = accept(log, 5620, ctx)
      {:ok, log, _} = turn_in(log, 5618, ctx)
      assert {:ok, log, _} = accept(log, 5620, ctx)
      assert QuestLog.quest_state(log, 5620) == QuestLog.state(:accepted)
    end
  end

  describe "hidden follow-up: Capture the Mercenary (5607) completes its hidden step with the fight" do
    # Objectives: 8294 fight the mercenary (ActivateEntity, TargetGroup 3254 = creature 9794), 8295 hidden and
    # sequential, ActivateEntity with `data` 30705: the Spell4 of retail's script, which no player casts; a
    # Creature2 30705 exists too, an unrelated effect unit. Production report 778.
    @mercenary 9_794
    @script_spell 30_705

    test "8295 is a hidden, required, sequential ActivateEntity with data and no TargetGroup" do
      o = objective(5607, 8295)
      assert o.type == 5 and o.data == @script_spell and o.target_group == 0
      assert {:ok, _} = Store.get(:spells, @script_spell)
      assert Info.sequential?(o) and Info.hidden?(o) and not Info.optional?(o)
      refute Info.undriven?(o)
      assert ObjectiveRules.hidden_follow_up?(o)
      refute ObjectiveRules.hidden_follow_up?(objective(5607, 8294))
    end

    test "the shape holds one row of every quest" do
      every =
        for q <- Store.list(:quests),
            {:ok, info} <- [Info.get(quest_id(q))],
            o <- info.objectives,
            ObjectiveRules.hidden_follow_up?(o),
            do: o.id

      assert every == [8295]
    end

    test "a kill of the Creature2 of the same number does not count it, as for any ActivateEntity's own unit" do
      refute ObjectiveRules.matches?(objective(5607, 8295), {:kill, @script_spell}, [])
    end

    test "no designed spawn stands for it in Deradune (world 22)" do
      refute @script_spell in BezgelorWorld.DesignedSpawns.creature_ids(22)
    end

    test "defeating the mercenary completes both steps and achieves the quest" do
      info = quest_info([%{id: 5607, state: 1, flags: 2, objectives: [0, 0], reset: nil}], 8)

      {info, out} = PlayerQuests.creature_killed(info, @mercenary)
      assert {5607, 0} in updates(out)
      assert {5607, 1} in updates(out)
      assert {5607, 2} in states(out)
      quest = progress(info, 5607)
      assert quest.state == QuestLog.state(:achieved)
      assert quest.objectives == [1, 1]
    end

    test "a player who already holds it with the fight done gets it on the next quest update" do
      info = quest_info([%{id: 5607, state: 1, flags: 2, objectives: [1, 0], reset: nil}], 9)
      # Any objective update runs over every active quest (here a kill nothing of 5607 asks for).
      {info, out} = PlayerQuests.objective(info, 2, 1, 1)
      assert {5607, 1} in updates(out)
      assert {5607, 2} in states(out)
      assert progress(info, 5607).state == QuestLog.state(:achieved)
    end

    test "before the fight the hidden step waits" do
      info = quest_info([%{id: 5607, state: 1, flags: 2, objectives: [0, 0], reset: nil}], 8)
      {info, out} = PlayerQuests.objective(info, 2, 1, 1)
      refute {5607, 1} in updates(out)
      assert progress(info, 5607).objectives == [0, 0]
    end

    test "turned in, the next quest of the chain (3163) can be taken" do
      ctx = ctx(%{level: 8, faction: @dominion})

      info =
        quest_info(
          completed([5606]) ++ [%{id: 5607, state: 1, flags: 2, objectives: [0, 0], reset: nil}],
          8
        )

      {info, _} = PlayerQuests.creature_killed(info, @mercenary)
      log = info.quests
      assert QuestLog.quest_state(log, 5607) == QuestLog.state(:achieved)

      assert {:error, _} = accept(log, 3163, ctx)
      {:ok, log, _} = turn_in(log, 5607, ctx)
      assert QuestLog.quest_state(log, 5607) == @completed
      assert {:ok, log, _} = accept(log, 3163, ctx)
      assert QuestLog.quest_state(log, 3163) == QuestLog.state(:accepted)
    end
  end

  describe "store: Learning to Shop (10510) completes when the Smart Shopper title is redeemed (bez-5n9o)" do
    test "the text names the item; AccountItem 875 grants it" do
      o = objective(10_510, 21_267)
      assert ObjectiveRules.store_item_names(o) == ["Title: Smart Shopper"]
      assert ObjectiveRules.store_stand_in?(o)

      assert {:ok, %{item2Id: @smart_shopper}} =
               Store.get_account_item(@smart_shopper_account_item)

      assert ObjectiveRules.redeem_matches?(o, @smart_shopper)
      # another item, and an objective that names no store item
      %{item2Id: other} = elem(Store.get_account_item(27), 1)
      refute ObjectiveRules.redeem_matches?(o, other)
      refute ObjectiveRules.redeem_matches?(objective(3766, 4855), @smart_shopper)
    end

    test "the rule reads the text: of every level, 21267 is the store row with nothing to use" do
      every =
        for q <- Store.list(:quests),
            {:ok, info} <- [Info.get(quest_id(q))],
            o <- info.objectives,
            ObjectiveRules.redeem_matches?(o, @smart_shopper),
            do: o.id

      assert every == [21_267]

      # the optional rows of Lots in Store! (10540, 10541) with the same text are done at their marker
      assert ObjectiveRules.store_item_names(objective(10_540, 21_371)) == [
               "Title: Smart Shopper"
             ]

      assert ObjectiveRules.location_objective?(objective(10_540, 21_371))
      refute ObjectiveRules.store_stand_in?(objective(10_540, 21_371))
    end

    test "accepted, then the item redeemed: achieved and turned in; nothing follows it" do
      # A task (type 11), offered by the client's own list; its prerequisite 43306 is the client's to check.
      ctx = ctx(%{level: 3})
      {:ok, log, _} = QuestLog.accept(QuestLog.new(), 10_510, ctx)
      assert QuestLog.quest_state(log, 10_510) == QuestLog.state(:accepted)

      info = %{character: %{id: nil, level: 3}, guid: 1, quests: log}
      assert {_info, []} = PlayerQuests.redeemed(info, 27)

      {info, out} = PlayerQuests.redeemed(info, @smart_shopper)
      assert {10_510, 0} in updates(out)
      assert {10_510, 2} in states(out)

      {:ok, log, _} = turn_in(info.quests, 10_510, ctx)
      assert QuestLog.quest_state(log, 10_510) == @completed

      assert [] =
               for(
                 q <- Store.list(:quests),
                 {:ok, i} <- [Info.get(quest_id(q))],
                 10_510 in i.prerequisite_quests,
                 do: i.id
               )
    end

    test "taking the item from the account inventory reports it for the quest" do
      {account, character} = account_with_character()
      ctx = %{account_id: account.id, character_id: character.id, character: character}
      {:ok, row} = AccountItems.add(account.id, @smart_shopper_account_item)

      {_packets, effects} = Items.take(ctx, row.id)
      assert {:redeemed, @smart_shopper} in effects
    end

    test "the zone credits the quest of the player who redeemed it" do
      character_id = 4848
      instance_id = 900 + rem(System.unique_integer([:positive]), 90_000)
      {:ok, _} = InstanceSupervisor.start_instance(22, instance_id, %{id: 22, name: "Test"})
      MemoryStore.reset(character_id)

      on_exit(fn ->
        InstanceSupervisor.stop_instance(22, instance_id)
        MemoryStore.reset(character_id)
      end)

      zone = {22, instance_id}

      MemoryStore.save_quest(character_id, %{
        id: 10_510,
        state: 1,
        flags: 2,
        objectives: [0],
        reset: nil
      })

      guid = enter(zone, character_id)

      %{item2Id: other} = elem(Store.get_account_item(27), 1)
      Instance.account_item_taken(zone, guid, other)
      refute_receive {:sent, :server_quest_objective_update, _}, 200

      Instance.account_item_taken(zone, guid, @smart_shopper)
      assert_receive {:sent, :server_quest_objective_update, data}, 1_000
      {:ok, 10_510, _} = PacketReader.read_bits(PacketReader.new(data), 15)
    end
  end

  defp enter(zone, character_id) do
    test = self()

    connection =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    player = %Entity{
      guid: EntityId.player(character_id),
      type: :player,
      name: "Tester",
      level: 3,
      position: {-2581.31, -793.308, -3556.056},
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: character_id,
      class: 1,
      race: 1,
      level: 3,
      total_xp: 1_000,
      faction_id: @exile
    }

    :ok = Instance.enter(zone, player, character, connection)
    EntityId.player(character_id)
  end

  describe "follow_up: the scenes after a step of Secure Landing and Forging Ahead" do
    # Each is a visible sequential step with nothing to use, the scene retail played once the step before it was
    # done: our design, not retail evidence (docs/design/designed-values.md, Quests).
    test "the audited rows have the follow_up shape" do
      for {quest, objective} <- [{4676, 6459}, {10_425, 21_183}, {10_431, 21_182}] do
        o = objective(quest, objective)
        assert ObjectiveRules.follow_up_stand_in?(o), "#{quest} #{objective}"
        assert Info.sequential?(o) and not Info.hidden?(o) and not Info.optional?(o)
      end
    end

    test "Secure Landing: reaching a safe spot in Stormwing Fortress is followed by Sergeant Kara's arrival" do
      # 6438 the three flares, 6443 "Move to a safe spot" (its marker WorldLocation2 12642), 6459 the arrival.
      info = quest_info([%{id: 4676, state: 1, flags: 0, objectives: [3, 0, 0], reset: nil}], 21)
      {info, out} = PlayerQuests.moved(info, 51, {6531.6, -785.7, -2631.4})
      assert {4676, 1} in updates(out)
      assert {4676, 2} in updates(out)
      assert progress(info, 4676).state == QuestLog.state(:achieved)
    end

    test "Mutually Assured Destruction: decrypting the Terraformer's data leaves the escape to its script" do
      # 13414 the jetpack (done), 8545 decrypt (SucceedCSI on 24943), 13692 escape
      # (`BezgelorWorld.Scripts.MutuallyAssuredDestruction`).
      info = quest_info([%{id: 5727, state: 1, flags: 0, objectives: [1, 0, 0], reset: nil}], 25)
      {info, out} = PlayerQuests.activated(info, 24_943)
      assert {5727, 1} in updates(out)
      refute {5727, 2} in updates(out)
      assert progress(info, 5727).state == QuestLog.state(:accepted)
    end

    test "Forging Ahead: accessing the Thought Forge is followed by its activation" do
      # 21113 access the Thought Forge (TargetGroup 12975 = 70834), 21183 behold its activation.
      info = quest_info([%{id: 10_425, state: 1, flags: 0, objectives: [0, 0], reset: nil}], 50)
      {info, out} = PlayerQuests.activated(info, 70_834)
      assert {10_425, 0} in updates(out)
      assert {10_425, 1} in updates(out)
      assert progress(info, 10_425).state == QuestLog.state(:achieved)
    end
  end
end
