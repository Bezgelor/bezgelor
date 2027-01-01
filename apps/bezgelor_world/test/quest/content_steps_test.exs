defmodule BezgelorWorld.Quest.ContentStepsTest do
  @moduledoc """
  Report 2734: "Experience Expeditions" (10493 Exile, 10494 Dominion) asks to "Use the Content Finder to complete a
  Prime Expedition" and stayed at 0/1 after one. Its step (21220, 21219) is an ActivateEntity with no `data`, no
  TargetGroup and no marker: nothing in the row says what does it, only its text. The same goes for every step that
  asks for a kind of content ("Complete Dungeons anywhere across Nexus", "Complete a Veteran Adventure").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.EntityId
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.{ContentSteps, Info, MemoryStore}

  @character 7734

  @expedition %{kind: :expedition, difficulty: 0, prime_level: 0}
  @prime_expedition %{kind: :expedition, difficulty: 1, prime_level: 0}
  @dungeon %{kind: :dungeon, difficulty: 0, prime_level: 0}
  @prime_dungeon %{kind: :dungeon, difficulty: 1, prime_level: 0}
  @veteran_adventure %{kind: :adventure, difficulty: 1, prime_level: 0}

  # {quest, its step, words of the step's text}
  @steps [
    {10_504, 21_216, "Complete Expeditions anywhere"},
    {10_537, 21_368, "Complete Expeditions anywhere"},
    {10_632, 21_521, "Complete an Expedition"},
    {10_633, 21_522, "Complete an Expedition"},
    {10_493, 21_220, "complete a Prime Expedition"},
    {10_494, 21_219, "complete a Prime Expedition"},
    {10_642, 21_535, "Complete a Prime Expedition"},
    {10_643, 21_536, "Complete a Prime Expedition"},
    {9894, 18_890, "Complete a Prime Expedition or World Story"},
    {10_506, 21_218, "Complete Dungeons anywhere"},
    {10_539, 21_370, "Complete Dungeons anywhere"},
    {10_501, 21_227, "on Prime Difficulty"},
    {10_500, 21_228, "on Prime Difficulty"},
    {9929, 18_948, "Complete a Prime Dungeon with at least a Bronze Medal"},
    {10_495, 21_202, "complete a Veteran Adventure"},
    {10_497, 21_203, "complete a Veteran Adventure"},
    {9910, 18_923, "Complete a Veteran Adventure"}
  ]

  describe "the client's rows" do
    test "each listed step says in its text what it is listed for, and names no unit group" do
      for {quest, id, words} <- @steps do
        {:ok, row} = Store.get_quest_objective(id)
        assert row.type == 5
        assert (Map.get(row, :targetGroupIdRewardPane) || 0) == 0
        {:ok, text} = BezgelorData.get_text(row.localizedTextIdFull)
        assert text =~ words, "#{id}: #{text}"

        {:ok, info} = Info.get(quest)
        assert Enum.any?(info.objectives, &(&1.id == id)), "#{id} is not a step of #{quest}"
      end
    end

    test "the list is the whole of what a finish can do" do
      finishes =
        for kind <- [:expedition, :dungeon, :adventure],
            veteran? <- [false, true],
            world <- [382, 1],
            medal <- [0, 3],
            do: %{kind: kind, veteran?: veteran?, world_id: world, medal: medal}

      assert finishes |> Enum.flat_map(&ContentSteps.steps/1) |> Enum.uniq() |> Enum.sort() ==
               @steps |> Enum.map(&elem(&1, 1)) |> Enum.sort()
    end
  end

  describe "which content a public event ends" do
    test "every expedition, dungeon and adventure the server runs" do
      for id <- [95, 108, 214, 390, 446, 447, 680, 781],
          do: assert(ContentSteps.content_kind(id, @expedition) == :expedition)

      for id <- [145, 148, 161, 166, 594, 667],
          do: assert(ContentSteps.content_kind(id, @dungeon) == :dungeon)

      for id <- [53, 146, 158, 173, 174, 419, 673],
          do: assert(ContentSteps.content_kind(id, @veteran_adventure) == :adventure)
    end

    test "the holiday expeditions" do
      for id <- [597, 679], do: assert(ContentSteps.content_kind(id, nil) == :holiday_expedition)
    end

    test "not a raid, whose event is of the dungeons' type, nor the first half of Rage Logic, nor a side event" do
      # Genetic Archives 159, Datascape 157.
      for id <- [157, 159],
          do: assert(ContentSteps.content_kind(id, %{kind: :raid, difficulty: 0}) == nil)

      assert ContentSteps.content_kind(213, @expedition) == nil
      # Spiritual Revival (Sanctuary of the Swordmaiden), Gorgefly Swarm (The Malgrave Trail).
      assert ContentSteps.content_kind(202, @dungeon) == nil
      assert ContentSteps.content_kind(28, @veteran_adventure) == nil
    end
  end

  describe "difficulty, place and medal" do
    test "a normal expedition does the steps for any expedition, not the Prime ones" do
      assert Enum.sort(ContentSteps.completed_by(680, @expedition, 3180, 1)) == [
               21_216,
               21_368,
               21_521,
               21_522
             ]

      prime = ContentSteps.completed_by(680, @prime_expedition, 3180, 1)
      assert 21_216 in prime and 21_219 in prime and 21_220 in prime
    end

    test "a SuperMall or Quiet Downs run counts as any expedition, never as a Prime one" do
      for {event, world} <- [{679, 3094}, {597, 3044}],
          instance <- [@expedition, @prime_expedition, nil] do
        assert Enum.sort(ContentSteps.completed_by(event, instance, world, 3)) == [
                 21_216,
                 21_368,
                 21_521,
                 21_522
               ]
      end
    end

    test "the key's dungeon is one of the four it names" do
      for {event, world} <- [{145, 382}, {161, 1336}, {148, 1263}, {166, 1271}] do
        assert 21_227 in ContentSteps.completed_by(event, @prime_dungeon, world, 0)
        refute 21_227 in ContentSteps.completed_by(event, @dungeon, world, 0)
      end

      refute 21_227 in ContentSteps.completed_by(667, @prime_dungeon, 3173, 3)
    end

    test "Dungeon Delver needs a medal" do
      refute 18_948 in ContentSteps.completed_by(145, @prime_dungeon, 382, 0)
      assert 18_948 in ContentSteps.completed_by(145, @prime_dungeon, 382, 1)
    end

    test "an adventure counts on veteran only" do
      assert ContentSteps.completed_by(146, %{@veteran_adventure | difficulty: 0}, 1323, 3) == []
      assert 21_202 in ContentSteps.completed_by(146, @veteran_adventure, 1323, 0)
    end
  end

  describe "The Bronze Age (9558): a medal in each of four Prime dungeons" do
    # The dungeon's event, its world and its bit: the order in which the step names them.
    @round [{145, 382, 0}, {161, 1336, 1}, {148, 1263, 2}, {166, 1271, 3}]

    test "the client's step is a checklist of four whose text names them" do
      {:ok, %{objectives: [step]}} = Info.get(9558)
      assert step.id == 18_251 and step.count == 4 and Info.checklist?(step)
      {:ok, row} = Store.get_quest_objective(18_251)
      {:ok, text} = BezgelorData.get_text(row.localizedTextIdFull)

      for name <- [
            "Bronze medal or higher on Prime difficulty",
            "Stormtalon's Lair",
            "Ruins of Kel Voreth",
            "Skullcano",
            "Sanctuary of the Swordmaiden"
          ],
          do: assert(text =~ name, "#{name}: #{text}")
    end

    test "each of the four marks its own entry, for any medal" do
      for {event, world, bit} <- @round, medal <- 1..3 do
        assert ContentSteps.marked_by(event, @prime_dungeon, world, medal) == [{18_251, bit}]
      end
    end

    test "no medal, a normal run, another dungeon and another event of the dungeon mark none" do
      for {event, world, _bit} <- @round do
        assert ContentSteps.marked_by(event, @prime_dungeon, world, 0) == []
        assert ContentSteps.marked_by(event, @dungeon, world, 3) == []
        assert ContentSteps.marked_by(event, nil, world, 3) == []
      end

      assert ContentSteps.marked_by(667, @prime_dungeon, 3173, 3) == []
      # Spiritual Revival, in the Sanctuary of the Swordmaiden.
      assert ContentSteps.marked_by(202, @prime_dungeon, 1271, 3) == []
    end

    test "it is a step that the end of some content does" do
      assert ContentSteps.step?(18_251)
    end
  end

  # {event, the adventure, its daily quests (Exile, Dominion) and their steps}
  @adventures [
    {158, "War of the Wilds", [{9865, 18_839}, {9866, 18_840}]},
    {173, "Siege of Tempest Refuge", [{9867, 18_843}, {9868, 18_844}]},
    {174, "Siege of Tempest Refuge", [{9867, 18_843}, {9868, 18_844}]},
    {146, "Crimelords of Whitevale", [{9869, 18_845}, {9870, 18_846}]},
    {53, "Malgrave Trail", [{9871, 18_847}, {9872, 18_848}]},
    {673, "Bay of Betrayal", [{10_011, 19_089}, {10_012, 19_090}]}
  ]

  describe "the steps that ask for one adventure by name on veteran difficulty" do
    test "the table is these ten steps, each by its own adventure's event" do
      table =
        Map.new(ContentSteps.veteran_adventure_steps(), fn {event, ids} ->
          {event, Enum.sort(ids)}
        end)

      assert table ==
               Map.new(@adventures, fn {event, _, quests} ->
                 {event, Enum.map(quests, &elem(&1, 1))}
               end)

      for {_event, name, quests} <- @adventures, {quest, step} <- quests do
        {:ok, info} = Info.get(quest)
        assert [%{id: ^step}] = info.objectives
        {:ok, row} = Store.get_quest_objective(step)
        {:ok, text} = BezgelorData.get_text(row.localizedTextIdFull)
        assert text =~ name and text =~ "on Veteran difficulty"
      end
    end

    test "a veteran run does its own two and no other adventure's; a normal run does none" do
      all = for {_, _, quests} <- @adventures, {_, step} <- quests, uniq: true, do: step

      for {event, _, quests} <- @adventures do
        done = ContentSteps.completed_by(event, @veteran_adventure, 0, 0)
        assert Enum.sort(Enum.filter(done, &(&1 in all))) == Enum.map(quests, &elem(&1, 1))
        assert ContentSteps.completed_by(event, %{@veteran_adventure | difficulty: 0}, 0, 3) == []
        assert ContentSteps.completed_by(event, nil, 0, 3) == []
      end
    end

    test "the Sim Core quests stay places, and the imbuement steps that name an adventure are not counted" do
      steps = ContentSteps.veteran_adventure_steps() |> Map.values() |> List.flatten()

      for quest <- [9745, 9746, 9748, 9749, 9957, 9150, 9151] do
        {:ok, info} = Info.get(quest)
        assert [objective] = info.objectives
        assert objective.locations != [], "#{quest}"
        refute objective.id in steps
      end

      # "Complete the War of the Wilds adventure on Veteran difficulty" (9332), "... with a Gold or Silver medal" (9330).
      for id <- [17_814, 17_816, 17_818, 17_820, 17_810, 17_812], do: refute(id in steps)
    end
  end

  describe "the end of a named expedition or adventure in a zone" do
    setup do
      MemoryStore.reset(@character)
      on_exit(fn -> MemoryStore.reset(@character) end)
      :ok
    end

    for {quest, step, event, name, instance} <- [
          {10_114, 19_332, 781, "Evil from the Ether", @expedition},
          {6837, 12_547, 214, "Rage Logic", @expedition},
          {10_012, 19_090, 673, "Veteran Bay of Betrayal", @veteran_adventure},
          {9868, 18_844, 173, "Veteran Siege of Tempest Refuge", @veteran_adventure}
        ] do
      @instance instance
      test "#{name} (#{quest}): the success does the step once" do
        index = hold(unquote(quest), unquote(step))
        finish_event(unquote(event), @instance)

        assert Enum.filter(progress_sent(), &(elem(&1, 0) == unquote(quest))) == [
                 {unquote(quest), index, 1}
               ]
      end

      test "#{name} (#{quest}): a failure, a reset and a member who left do not" do
        hold(unquote(quest), unquote(step))
        finish_event(unquote(event), @instance, :failure)
        refute Enum.any?(progress_sent(), &(elem(&1, 0) == unquote(quest)))

        zone = start_event(unquote(event), @instance)
        assert :ok = activity(zone, {:stop, unquote(event), :reset})
        refute Enum.any?(progress_sent(), &(elem(&1, 0) == unquote(quest)))

        zone = start_event(unquote(event), @instance)
        assert {:ok, _} = Instance.leave(zone, EntityId.player(@character))
        assert :ok = activity(zone, {:stop, unquote(event), :success})
        refute Enum.any?(progress_sent(), &(elem(&1, 0) == unquote(quest)))
      end
    end

    test "Rage Logic's vehicle choice (213) alone does not do 6837" do
      hold(6837, 12_547)
      finish_event(213, @expedition)
      refute Enum.any?(progress_sent(), &(elem(&1, 0) == 6837))
    end

    test "a normal run of the Siege does not do its veteran daily" do
      hold(9868, 18_844)
      finish_event(173, %{@veteran_adventure | difficulty: 0})
      refute Enum.any?(progress_sent(), &(elem(&1, 0) == 9868))
    end
  end

  describe "report 2734: the expedition's event in a zone" do
    setup do
      MemoryStore.reset(@character)
      on_exit(fn -> MemoryStore.reset(@character) end)
      :ok
    end

    test "finishing it on Prime does the step of Experience Expeditions" do
      index = hold(10_493, 21_220)
      finish_event(680, @prime_expedition)
      assert {10_493, index, 1} in progress_sent()
    end

    test "finishing it on normal difficulty does not" do
      hold(10_493, 21_220)
      finish_event(680, @expedition)
      refute Enum.any?(progress_sent(), &(elem(&1, 0) == 10_493))
    end

    test "a failed run does not" do
      hold(10_493, 21_220)
      finish_event(680, @prime_expedition, :failure)
      refute Enum.any?(progress_sent(), &(elem(&1, 0) == 10_493))
    end

    for {name, difficulty} <- [normal: 0, veteran: 1] do
      test "a SuperMall run on #{name} difficulty does not, and does Lend a Hand's" do
        hold(10_493, 21_220)
        index = hold(10_504, 21_216)
        finish_event(679, %{kind: :expedition, difficulty: unquote(difficulty), prime_level: 0})
        sent = progress_sent()
        refute Enum.any?(sent, &(elem(&1, 0) == 10_493))
        assert {10_504, index, 1} in sent
      end
    end

    test "a run that is reset does not" do
      hold(10_493, 21_220)
      zone = start_event(680, @prime_expedition)
      assert :ok = activity(zone, {:stop, 680, :reset})
      refute Enum.any?(progress_sent(), &(elem(&1, 0) == 10_493))
    end

    test "a player who left before the end gets nothing from it" do
      hold(10_493, 21_220)
      zone = start_event(680, @prime_expedition)
      assert {:ok, _} = Instance.leave(zone, EntityId.player(@character))
      assert :ok = activity(zone, {:stop, 680, :success})
      refute Enum.any?(progress_sent(), &(elem(&1, 0) == 10_493))
    end

    test "Lend a Hand counts a normal run once" do
      index = hold(10_504, 21_216)
      finish_event(680, @expedition)
      assert Enum.filter(progress_sent(), &(elem(&1, 0) == 10_504)) == [{10_504, index, 1}]
    end
  end

  # The character holds `quest_id` with the steps before `objective_id` done. Returns the step's index.
  defp hold(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    index = Enum.find_index(info.objectives, &(&1.id == objective_id))

    progress =
      info.objectives
      |> Enum.with_index()
      |> Enum.map(fn {o, i} -> if i < index, do: o.count, else: 0 end)

    MemoryStore.save_quest(@character, %{
      id: quest_id,
      state: 1,
      flags: 0,
      objectives: progress,
      reset: nil
    })

    index
  end

  defp finish_event(event_id, instance, result \\ :success) do
    zone = start_event(event_id, instance)
    assert :ok = activity(zone, {:stop, event_id, result})
    await_packet(:server_public_event_end)
  end

  # A zone with the event running and the character in it.
  defp start_event(event_id, instance) do
    event = %{
      "id" => event_id,
      "start" => %{"kind" => "script"},
      "anchor" => [0.0, 0.0, 0.0],
      "radius" => 40
    }

    zone =
      start_zone(
        public_events: Map.values(Definitions.parse(%{"events" => [event]})),
        instance: instance
      )

    enter(zone, connection(), position: {1.0, 0.0, 1.0}, id: @character)
    assert :ok = activity(zone, {:start, event_id, :gm})
    await_packet(:server_public_event_start, 3_000)
    zone
  end

  # The ServerQuestObjectiveUpdate packets sent in the next moment: {quest, index, progress}.
  defp progress_sent(acc \\ []) do
    receive do
      {:sent, :server_quest_objective_update, data, _} ->
        {:ok, quest, r} = PacketReader.read_bits(PacketReader.new(data), 15)
        {:ok, index, r} = PacketReader.read_uint32(r)
        {:ok, progress, _} = PacketReader.read_uint32(r)
        progress_sent([{quest, index, progress} | acc])
    after
      1_500 -> Enum.reverse(acc)
    end
  end
end
