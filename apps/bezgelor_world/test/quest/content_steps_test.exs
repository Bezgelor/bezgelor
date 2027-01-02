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
  alias BezgelorWorld.Matching.Data, as: Finder
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.{ContentSteps, Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry

  @character 7734

  @expedition %{kind: :expedition, difficulty: 0, prime_level: 0}
  @prime_expedition %{kind: :expedition, difficulty: 1, prime_level: 0}
  @dungeon %{kind: :dungeon, difficulty: 0, prime_level: 0}
  @prime_dungeon %{kind: :dungeon, difficulty: 1, prime_level: 0}
  @adventure %{kind: :adventure, difficulty: 0, prime_level: 0}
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
      normal = ContentSteps.completed_by(146, %{@veteran_adventure | difficulty: 0}, 1323, 3)
      for id <- [21_202, 21_203, 18_923], do: refute(id in normal)
      assert 21_202 in ContentSteps.completed_by(146, @veteran_adventure, 1323, 0)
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

        for instance <- [%{@veteran_adventure | difficulty: 0}, nil] do
          done = ContentSteps.completed_by(event, instance, 0, 3)
          refute Enum.any?(done, &(&1 in all))
        end
      end
    end

    test "the imbuement steps that name an adventure are not counted" do
      tables = [ContentSteps.veteran_adventure_steps(), ContentSteps.sim_core_steps()]
      steps = Enum.flat_map(tables, fn table -> table |> Map.values() |> List.flatten() end)

      # "Complete the War of the Wilds adventure on Veteran difficulty" (9332), "... with a Gold or Silver medal" (9330).
      for id <- [17_814, 17_816, 17_818, 17_820, 17_810, 17_812], do: refute(id in steps)
    end
  end

  # {event, the adventure, its Sim Core quest and step}
  @sim_cores [
    {419, "Hycrest Insurrection", 9151, 16_522},
    {158, "War of the Wilds", 9745, 18_664},
    {173, "Siege of Tempest Refuge", 9746, 18_665},
    {174, "Siege of Tempest Refuge", 9746, 18_665},
    {53, "Malgrave Trail", 9749, 18_675},
    {673, "Bay of Betrayal", 9957, 18_998}
  ]

  describe "the Sim Core quests that ask for an adventure" do
    test "each is done by its own adventure's event, on both difficulties, and by no other" do
      assert ContentSteps.sim_core_steps() ==
               Map.new(@sim_cores, fn {event, _, _, step} -> {event, [step]} end)

      all = Enum.map(@sim_cores, &elem(&1, 3))

      for {event, name, quest, step} <- @sim_cores, difficulty <- [0, 1] do
        done =
          ContentSteps.completed_by(event, %{@veteran_adventure | difficulty: difficulty}, 0, 0)

        assert Enum.filter(done, &(&1 in all)) == [step], "#{name}, difficulty #{difficulty}"

        assert {:ok, %{objectives: [%{id: ^step}]}} = Info.get(quest)
        {:ok, row} = Store.get_quest_objective(step)
        {:ok, text} = BezgelorData.get_text(row.localizedTextIdFull)
        assert text =~ name
      end
    end

    test "the way to the Sim Core is no place that does the step, and stays on the map" do
      for {_event, name, quest, _step} <- @sim_cores do
        {:ok, %{objectives: [objective]}} = Info.get(quest)
        refute ObjectiveRules.location_objective?(objective), name
        assert objective.locations != [], name
      end
    end

    test "Riot in the Void has no instance here: its step stays a place" do
      {:ok, %{objectives: [objective]}} = Info.get(9150)
      assert ObjectiveRules.location_objective?(objective)
      refute ContentSteps.step?(objective.id)
    end

    test "Crimelords of Whitevale is not in the group finder: its Sim Core step is a place, its veteran dailies count by the win" do
      {:ok, %{objectives: [objective]}} = Info.get(9748)
      assert ObjectiveRules.location_objective?(objective)
      done = ContentSteps.completed_by(146, @veteran_adventure, 1323, 3)
      refute 18_674 in done or ContentSteps.step?(18_674)
      for id <- [18_845, 18_846], do: assert(id in done and ContentSteps.step?(id))
    end

    # (that each of them can be won is what the tests of the adventures play)
    test "an adventure a quest asks to win can be entered, and has its script and the event that ends it" do
      # (a veteran one may also have its way in outside the finder: Crimelords of Whitevale)
      for {table, open?} <- [
            {ContentSteps.sim_core_steps(), &Finder.available?/1},
            {ContentSteps.veteran_adventure_steps(), &Finder.runs?/1}
          ],
          {event, steps} <- table do
        {:ok, %{worldId: world}} = Store.get(:public_events, event)
        maps = Enum.filter(Finder.maps_for_match_type(2), &(&1.world_id == world))
        assert Enum.any?(maps, open?), "#{inspect(steps)}: nobody can be sent to world #{world}"
        assert Definitions.get(event), "#{inspect(steps)}: event #{event} has no definition"

        assert Registry.lookup(:map, world) != [],
               "#{inspect(steps)}: world #{world} has no script"
      end
    end

    test "an adventure that is not open asks for no win: its step is a place again" do
      open? = fn map -> map.world_id != 1181 and Finder.available?(map) end
      table = ContentSteps.sim_core_steps(Store.list(:quests), open?)
      assert table == Map.delete(ContentSteps.sim_core_steps(), 53)

      key = {ContentSteps, :sim_core_steps}
      before = :persistent_term.get(key)
      on_exit(fn -> :persistent_term.put(key, before) end)
      :persistent_term.put(key, table)

      {:ok, %{objectives: [malgrave]}} = Info.get(9749)
      assert ObjectiveRules.location_objective?(malgrave)
      refute ContentSteps.step?(malgrave.id)
      {:ok, %{objectives: [hycrest]}} = Info.get(9151)
      refute ObjectiveRules.location_objective?(hycrest)
    end

    test "coming out at the East Gate does not do Troubleshoot Sim Core H-01" do
      MemoryStore.reset(@character)
      on_exit(fn -> MemoryStore.reset(@character) end)
      hold(9151, 16_522)

      {:ok, %{objectives: [%{locations: [marker | _]}]}} = Info.get(9151)
      {:ok, gate} = BezgelorProtocol.Teleport.world_location(marker)
      {x, y, z} = gate.position

      zone =
        start_zone(
          world_id: gate.world_id,
          instance_id: 800_000 + System.unique_integer([:positive])
        )

      guid = enter(zone, connection(), position: {x + 200.0, y, z}, id: @character)
      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
      refute Enum.any?(progress_sent(), &(elem(&1, 0) == 9151))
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
          {9868, 18_844, 173, "Veteran Siege of Tempest Refuge", @veteran_adventure},
          {9151, 16_522, 419, "Hycrest Insurrection", @adventure},
          {9151, 16_522, 419, "Hycrest Insurrection on veteran difficulty", @veteran_adventure},
          {9749, 18_675, 53, "The Malgrave Trail", @adventure}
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

      test "#{name} (#{quest}): coming back into the run does not do it, its success after that does" do
        index = hold(unquote(quest), unquote(step))
        zone = start_event(unquote(event), @instance)
        assert {:ok, _} = Instance.leave(zone, EntityId.player(@character))
        enter(zone, connection(), position: {1.0, 0.0, 1.0}, id: @character)
        refute Enum.any?(progress_sent(), &(elem(&1, 0) == unquote(quest)))

        assert :ok = activity(zone, {:stop, unquote(event), :success})

        assert Enum.filter(progress_sent(), &(elem(&1, 0) == unquote(quest))) == [
                 {unquote(quest), index, 1}
               ]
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
