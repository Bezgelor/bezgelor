defmodule BezgelorWorld.Quest.KillDropsTest do
  @moduledoc """
  A kill leaves a VirtualCollect step's item as loot, and the pickup is the progress ("Deep-Fry Everything" 7205,
  GitHub #2763; https://www.youtube.com/watch?v=8taEZG7Pl20&t=460). `BezgelorWorld.Quest.KillDrops`,
  `PlayerQuests.kill_drops/3`, `PlayerQuests.virtual_looted/4`, `Zone.Loot.virtual_killed/4`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.BotDice
  alias BezgelorWorld.Quest.{Info, KillDrops, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, Loot, PlayerQuests}

  @malgrave 1061
  @deep_fry 7205
  @legs 330
  @mandibles 331
  @crawler 34_804
  @spinner 61_799
  @burrower 34_808
  @venom_spitter 34_805
  # Seismic Disruption: its staves (13725), a step without a row in the data.
  @seismic 7431

  defp player(quests) do
    %{
      character: %{id: nil, level: 41},
      guid: 1,
      quests:
        QuestLog.new(
          for {id, objectives} <- quests, do: %{id: id, state: 1, objectives: objectives}
        )
    }
  end

  defp progress(info, quest_id, index),
    do: QuestLog.objective_progress(info.quests, quest_id, index)

  defp objective(quest_id, id) do
    {:ok, info} = Info.get(quest_id)
    Enum.find(info.objectives, &(&1.id == id))
  end

  describe "the amounts" do
    test "every row names a VirtualCollect step, and its creatures are the step's" do
      # (a row that cannot be used is left out with a log line)
      %{"objectives" => written} = KillDrops.path() |> File.read!() |> Jason.decode!()
      assert map_size(KillDrops.rows()) == map_size(written)

      for {id, row} <- KillDrops.rows() do
        assert {:ok, %{type: 32} = o} = BezgelorData.Store.get(:quest_objectives, id),
               "#{id} is not a type 32 step"

        assert row.amount != nil or row.creatures != %{} or row.used != %{} or
                 row.collected != %{}

        for {creature, {least, most}} <- Map.merge(row.used, row.collected) do
          assert least > 0 and most <= o.count
          groups = MapSet.new(BezgelorWorld.Quest.Relations.target_groups(creature))
          step = Map.put(o, :target_group, o.targetGroupIdRewardPane)
          assert BezgelorWorld.Quest.ObjectiveRules.matches?(step, {:activate, creature}, groups)
        end

        for {creature, {_, most}} <- row.creatures do
          assert most in 1..o.count
          groups = MapSet.new(BezgelorWorld.Quest.Relations.target_groups(creature))

          assert BezgelorWorld.Quest.ObjectiveRules.matches?(
                   Map.put(o, :target_group, o.targetGroupIdRewardPane),
                   {:kill, creature},
                   groups
                 ),
                 "#{creature} is no unit of #{id}"
        end
      end
    end

    test "a spider leaves one bag of legs, as many as its kind was seen to, whichever number is drawn" do
      legs = objective(@deep_fry, 13_245)
      assert KillDrops.bags(legs, @crawler, fn -> 0.0 end) == [5]
      assert KillDrops.bags(legs, @crawler, fn -> 0.999 end) == [6]
      assert KillDrops.bags(legs, @venom_spitter, fn -> 0.0 end) == [4]
      assert KillDrops.bags(legs, @spinner, fn -> 0.999 end) == [8]
    end

    test "a creature with an amount of its own has that, which can be nothing" do
      remnants = objective(6598, 12_932)
      assert KillDrops.bags(remnants, 61_511, fn -> 0.5 end) == [3]
      assert KillDrops.bags(remnants, 46_054, fn -> 0.0 end) == []
    end
  end

  describe "the general draw" do
    test "its mean grows with the count and with the creature's rank, and is never below one a kill" do
      assert KillDrops.mean(8, 0.3) == 1.0
      assert_in_delta KillDrops.mean(8, 1.0), 1.4, 1.0e-6
      assert_in_delta KillDrops.mean(8, 1.75), 1.66, 0.01
      assert_in_delta KillDrops.mean(50, 0.3), 3.25, 1.0e-6
      # A group's or a raid's rank counts as a Prime.
      assert KillDrops.mean(8, 40.0) == KillDrops.mean(8, 3.2)
      # A unit without a rank (an egg, a cactus).
      assert KillDrops.mean(12, 0.0) == 1.0

      for count <- 1..500,
          weight <- [0.0, 0.2, 0.3, 0.5, 1.0, 1.75, 3.2],
          do: assert(KillDrops.mean(count, weight) >= 1.0)
    end

    test "a kill leaves from none to several, and the mean of many is the mean" do
      :rand.seed(:exsss, {1, 2, 3})

      # A step without a row: Seismic Disruption's staves, count 12; a creature without a rank, so a mean of 1.
      staves = objective(@seismic, 13_725)
      drawn = for _ <- 1..4000, do: staves |> KillDrops.bags(35_000_000) |> Enum.sum()
      assert Enum.uniq(drawn) |> Enum.sort() == [0, 1, 2]
      assert_in_delta Enum.sum(drawn) / 4000, 1.0, 0.05
    end

    test "the rank of the creature decides the mean of a small step" do
      :rand.seed(:exsss, {1, 2, 3})
      staves = objective(@seismic, 13_725)
      # Red Shaleback Bull, a Superior: 1.4 * 1.75 ^ 0.3.
      assert_in_delta BezgelorWorld.Quest.KillCredit.weight(61_773), 1.75, 1.0e-6
      drawn = for _ <- 1..4000, do: staves |> KillDrops.bags(61_773) |> Enum.sum()
      assert_in_delta Enum.sum(drawn) / 4000, 1.66, 0.05
    end

    test "a step of five or fewer without a row leaves one at every kill" do
      fragments = objective(6579, 10_386)
      assert fragments.count == 5
      for r <- [0.0, 0.5, 0.999], do: assert(KillDrops.bags(fragments, 1, fn -> r end) == [1])
    end

    test "no kill leaves more than the step's count" do
      legs = objective(@deep_fry, 13_245)
      assert KillDrops.bags(%{legs | count: 3}, @crawler, fn -> 0.999 end) == [3]
    end
  end

  describe "the quest log" do
    test "the kill counts for nothing, the pickup for what the bag holds, and never past the count" do
      info = player([{@deep_fry, [0, 0]}])

      assert [{@legs, pieces}] = PlayerQuests.kill_drops(info, @crawler, nil)
      assert pieces in 4..8

      {info, _} = PlayerQuests.creature_killed(info, @crawler)
      assert progress(info, @deep_fry, 0) == 0

      {info, _} = PlayerQuests.virtual_looted(info, @legs, 7, :kill)
      assert progress(info, @deep_fry, 0) == 7

      {info, _} = PlayerQuests.virtual_looted(info, @legs, 100, :kill)
      assert progress(info, @deep_fry, 0) == 60
      assert PlayerQuests.kill_drops(info, @crawler, nil) == []
      # The other step still wants its own.
      assert [{@mandibles, 2}] = PlayerQuests.kill_drops(info, @burrower, nil)
    end

    test "a bot with a seed draws its bags from its own dice" do
      on_exit(fn -> BotDice.stop(900_003) end)
      info = %{player([{@deep_fry, [0, 0]}]) | guid: BezgelorCore.EntityId.player(900_003)}

      [first, again] =
        for _ <- 1..2 do
          BotDice.start(900_003, 42)
          for _ <- 1..40, do: PlayerQuests.kill_drops(info, @crawler, nil)
        end

      assert length(Enum.uniq(first)) > 1
      assert again == first
    end

    test "nobody without the quest gets a bag" do
      assert PlayerQuests.kill_drops(player([]), @crawler, nil) == []
    end

    test "a bag left over at achievement or hand-in gives no further progress" do
      for state <- [:achieved, :completed] do
        info = player([{@deep_fry, [60, 5]}])
        info = put_in(info.quests.quests[@deep_fry].state, QuestLog.state(state))
        assert PlayerQuests.kill_drops(info, @crawler, nil) == []
        {after_pickup, []} = PlayerQuests.virtual_looted(info, @legs, 5, :kill)
        assert after_pickup.quests == info.quests
      end
    end

    test "a unit whose item is loot of its use leaves nothing when it dies" do
      refute KillDrops.drops?(%{type: 32, id: 21_444})
      refute KillDrops.drops?(%{type: 8, id: 1})
      assert KillDrops.drops?(objective(@seismic, 13_725))
    end
  end

  describe "in the zone" do
    setup do
      id = 70_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      {:ok,
       id: id,
       zone:
         start_zone(
           world_id: @malgrave,
           instance_id: 800_000 + System.unique_integer([:positive])
         )}
    end

    defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @deep_fry])

    defp drops({world, instance}),
      do: Instance.loot_list(GenServer.whereis(Instance.via_tuple(world, instance))).drops

    defp bags(zone), do: Enum.filter(drops(zone), &(&1.drop.kind == :virtual))

    defp accept(id),
      do:
        MemoryStore.save_quest(id, %{
          id: @deep_fry,
          state: 1,
          flags: 0,
          objectives: [0, 0],
          reset: nil
        })

    # The ServerQuestObjectiveUpdate packets sent in the next moment: {quest, index, progress}.
    defp objective_updates(acc \\ []) do
      receive do
        {:sent, :server_quest_objective_update, data, _} ->
          {:ok, quest, r} = PacketReader.read_bits(PacketReader.new(data), 15)
          {:ok, index, r} = PacketReader.read_uint32(r)
          {:ok, progress, _} = PacketReader.read_uint32(r)
          objective_updates([{quest, index, progress} | acc])
      after
        1_500 -> Enum.reverse(acc)
      end
    end

    test "two spiders leave a bag each; the step stands still until they are taken", %{
      id: id,
      zone: zone
    } do
      MemoryStore.save_quest(id, %{
        id: @deep_fry,
        state: 1,
        flags: 0,
        objectives: [0, 0],
        reset: nil
      })

      # Two that stand near each other: beyond 100 m the pieces come without a bag.
      {at, [first, second | _]} =
        zone
        |> creatures_of(@crawler, {0.0, 0.0, 0.0}, 100_000.0)
        |> Enum.map(&{&1.entity.position, creatures_of(zone, @crawler, &1.entity.position, 50.0)})
        |> Enum.find(fn {_, near} -> length(near) >= 2 end)

      guid =
        enter(zone, connection(), id: id, position: at, character: [level: 44], health: 1_000_000)

      collect_packets(200)

      damage(zone, first.entity.guid, guid, 10_000_000)
      assert eventually(fn -> length(bags(zone)) == 1 end, 3_000)
      damage(zone, second.entity.guid, guid, 10_000_000)
      assert eventually(fn -> length(bags(zone)) == 2 end, 3_000)
      waiting = bags(zone)
      assert quest(id).objectives == [0, 0]

      assert Enum.all?(
               waiting,
               &(&1.members == [guid] and &1.drop.item_id == @legs and &1.drop.count in 4..8)
             )

      bag = Enum.find(waiting, &(&1.creature_id == @crawler))
      Instance.loot(zone, guid, {:loot_item, bag.id})

      assert eventually(fn -> hd(quest(id).objectives) == bag.drop.count end, 3_000),
             "the bag of #{bag.drop.count} gave #{inspect(quest(id))}"
    end

    # The player beside a spider, and the bags kills would have left there: no kill, so no other loot, which needs the
    # database, lies among them.
    defp beside_bags(id, zone, kills) do
      [spider | _] = creatures_of(zone, @crawler, {0.0, 0.0, 0.0}, 100_000.0)
      guid = enter(zone, connection(), id: id, position: spider.entity.position, health: 1_000_000)
      pid = GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
      place = fn bags, state -> Loot.virtual_killed(state, guid, spider.entity, bags) end
      :sys.replace_state(pid, fn state -> Enum.reduce(kills, state, place) end)
      assert length(bags(zone)) == length(List.flatten(kills))
      collect_packets(200)
      {guid, pid}
    end

    test "a vacuum takes both bags as one step forward: one update to the client, with all the legs", %{
      id: id,
      zone: zone
    } do
      accept(id)
      {guid, pid} = beside_bags(id, zone, [[{@legs, 5}], [{@legs, 6}]])

      Instance.loot(zone, guid, :vacuum)
      assert objective_updates() == [{@deep_fry, 0, 11}]
      assert bags(zone) == []
      assert quest(id).objectives == [11, 0]
      assert GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))) == pid
    end

    test "a vacuum that takes bags of several items moves the step of each", %{id: id, zone: zone} do
      # Quest 7888: five steps of one piece, each of an item of its own (450 to 454).
      MemoryStore.save_quest(id, %{id: 7888, state: 1, flags: 0, objectives: [0, 0, 0, 0, 0], reset: nil})
      {guid, pid} = beside_bags(id, zone, [for(item <- 450..454, do: {item, 1})])

      Instance.loot(zone, guid, :vacuum)
      assert Enum.sort(objective_updates()) == for(index <- 0..4, do: {7888, index, 1})
      assert bags(zone) == []
      assert GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))) == pid
    end

    # 60 legs are wanted: the two bags hold 11.
    for before <- [49, 55] do
      test "a vacuum of 11 pieces with #{before} of 60 done ends at 60 with one update", %{id: id, zone: zone} do
        done = unquote(before)
        MemoryStore.save_quest(id, %{id: @deep_fry, state: 1, flags: 0, objectives: [done, 0], reset: nil})
        {guid, _pid} = beside_bags(id, zone, [[{@legs, 5}], [{@legs, 6}]])

        Instance.loot(zone, guid, :vacuum)
        assert objective_updates() == [{@deep_fry, 0, 60}]
        assert bags(zone) == []
        assert quest(id).objectives == [60, 0]
      end
    end

    test "a vacuum moves each of two quests that want the same item, once and by all its pieces", %{
      id: id,
      zone: zone
    } do
      # Both quests named Xenophobia collect virtual item 1073.
      for quest <- [7896, 8040],
          do: MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 0, objectives: [0], reset: nil})

      {guid, _pid} = beside_bags(id, zone, [[{1073, 1}], [{1073, 1}], [{1073, 1}]])

      Instance.loot(zone, guid, :vacuum)
      assert Enum.sort(objective_updates()) == [{7896, 0, 3}, {8040, 0, 3}]
      assert bags(zone) == []
    end

    test "a pickup followed immediately by leaving the zone saves the pieces", %{id: id, zone: zone} do
      accept(id)
      [spider | _] = creatures_of(zone, @crawler, {0.0, 0.0, 0.0}, 100_000.0)
      guid = enter(zone, connection(), id: id, position: spider.entity.position, health: 1_000_000)
      damage(zone, spider.entity.guid, guid, 10_000_000)
      assert eventually(fn -> length(bags(zone)) == 1 end, 3_000)
      [bag] = bags(zone)
      pid = GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))

      # Queue both messages before the zone processes the pickup.
      :sys.suspend(pid)

      try do
        Instance.loot(zone, guid, {:loot_item, bag.id})
        Instance.remove_entity(zone, guid)
      after
        :sys.resume(pid)
      end

      assert bags(zone) == []
      assert quest(id).objectives == [bag.drop.count, 0]
    end

    test "a player with the kill's credit who stands too far away gets the pieces at once", %{
      id: id,
      zone: zone
    } do
      accept(id)
      [spider | _] = creatures_of(zone, @crawler, {0.0, 0.0, 0.0}, 100_000.0)
      {x, y, z} = spider.entity.position

      guid =
        enter(zone, connection(),
          id: id,
          position: {x + 150.0, y, z},
          character: [level: 44],
          health: 1_000_000
        )

      collect_packets(200)

      damage(zone, spider.entity.guid, guid, 10_000_000)
      assert eventually(fn -> hd(quest(id).objectives) in 4..8 end, 3_000), inspect(quest(id))
      assert bags(zone) == []
    end

    test "two players who fought a spider have a bag each, and a pickup moves its owner's step",
         %{id: id, zone: zone} do
      other_id = id + 1_000_000
      on_exit(fn -> MemoryStore.reset(other_id) end)
      for i <- [id, other_id], do: accept(i)
      [spider | _] = creatures_of(zone, @crawler, {0.0, 0.0, 0.0}, 100_000.0)
      at = spider.entity.position

      guid =
        enter(zone, connection(), id: id, position: at, character: [level: 44], health: 1_000_000)

      other =
        enter(zone, connection(),
          id: other_id,
          position: at,
          character: [level: 44],
          health: 1_000_000
        )

      collect_packets(200)

      damage(zone, spider.entity.guid, other, 1)
      damage(zone, spider.entity.guid, guid, 10_000_000)
      assert eventually(fn -> length(bags(zone)) == 2 end, 3_000)
      assert bags(zone) |> Enum.map(& &1.members) |> Enum.sort() == Enum.sort([[guid], [other]])

      mine = Enum.find(bags(zone), &(&1.members == [guid]))
      Instance.loot(zone, guid, {:loot_item, mine.id})
      assert eventually(fn -> hd(quest(id).objectives) == mine.drop.count end, 3_000)
      assert quest(other_id).objectives == [0, 0]
      assert [%{members: [^other]}] = bags(zone)
    end

    # Two places of the Reach, 90 m apart and 47 m in height.
    test "a player far below the kill gets the pieces at once, and other loot stays at the corpse",
         %{
           id: id,
           zone: zone
         } do
      other_id = id + 1_000_000
      on_exit(fn -> MemoryStore.reset(other_id) end)
      for i <- [id, other_id], do: accept(i)
      up = {1725.6, -916.2, 4316.5}
      assert [spider | _] = creatures_of(zone, 61_772, up, 3.0)

      guid =
        enter(zone, connection(), id: id, position: up, character: [level: 44], health: 1_000_000)

      below =
        enter(zone, connection(),
          id: other_id,
          position: {1658.9, -963.1, 4279.0},
          character: [level: 44],
          health: 1_000_000
        )

      collect_packets(200)
      damage(zone, spider.entity.guid, below, 1)
      damage(zone, spider.entity.guid, guid, 10_000_000)

      assert eventually(fn -> hd(quest(other_id).objectives) in 4..8 end, 3_000)
      assert [%{members: [^guid]}] = bags(zone)
      for drop <- drops(zone), do: assert_in_delta(elem(drop.position, 1), elem(up, 1), 2.0)
    end

    # A Corrupted Probe of "Techno-Phobia" (7897) hovers on an upper floor. On a server without the generated floors'
    # files (`BezgelorData.Floors`) it comes to rest on the terrain 56 m below.
    @tag :terrain
    test "a hovering unit killed on an upper floor: its bag and its other loot lie on the floor of the killer",
         %{id: id} do
      terrain_files(nil)
      floor = {2422.7, -950.3, -1295.8}
      {zone, guid, at} = probe_killed(id, floor, floor)

      assert bags(zone) != []
      for drop <- drops(zone), do: assert_in_delta(elem(drop.position, 1), elem(floor, 1), 2.0)
      assert progress_7897(at) == 0

      pieces = zone |> bags() |> Enum.map(& &1.drop.count) |> Enum.sum()
      # (the quest bags alone: a real item would go to the database, which a second zone of a test has not got)
      for bag <- bags(zone), do: Instance.loot(zone, guid, {:loot_item, bag.id})
      assert eventually(fn -> progress_7897(at) == pieces end, 3_000)
    end

    @tag :terrain
    test "killed from beyond the pickup range on that floor, it gives the quest pieces at once",
         %{id: id} do
      terrain_files(nil)
      {x, y, z} = floor = {2422.7, -950.3, -1295.8}
      {zone, _guid, at} = probe_killed(id, floor, {x + 45.0, y, z})

      assert bags(zone) == []
      assert progress_7897(at) > 0
    end

    @tag :terrain
    test "where the floors' file knows that floor, the probe and its bag lie on it, to be fetched as any other",
         %{id: id} do
      {x, y, z} = floor = {2422.7, -950.3, -1295.8}
      terrain_files({"NewCentral", {x, z}, [-950.25]})
      {zone, _guid, at} = probe_killed(id, floor, {x + 45.0, y, z})

      assert bags(zone) != []
      for drop <- drops(zone), do: assert_in_delta(elem(drop.position, 1), y, 0.5)
      assert progress_7897(at) == 0
    end

    # The machine's terrain files without its floors' files, and the floors given instead.
    defp terrain_files(floors) do
      dir =
        Path.join(System.tmp_dir!(), "bezgelor_kill_drops_#{System.unique_integer([:positive])}")

      previous = Application.get_env(:bezgelor_data, :terrain_dir)
      real = BezgelorData.Terrain.dir()
      File.mkdir_p!(dir)

      for file <- File.ls!(real), Path.extname(file) in ~w(.bzt .bzz .bzw),
          do: File.ln_s!(Path.join(real, file), Path.join(dir, file))

      with {map, at, heights} <- floors,
           do: BezgelorWorld.FloorsFixture.write(dir, map, at, heights)

      Application.put_env(:bezgelor_data, :terrain_dir, dir)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
          else: Application.delete_env(:bezgelor_data, :terrain_dir)

        File.rm_rf!(dir)
      end)
    end

    # Kills the probe at `floor` with the player at `from`, in a new zone each time until it leaves something (a draw can
    # be empty), a fixed number of times.
    defp probe_killed(id, floor, from) do
      Enum.find_value(1..12, fn n ->
        at = id + n
        MemoryStore.save_quest(at, %{id: 7897, state: 1, flags: 0, objectives: [0], reset: nil})
        on_exit(fn -> MemoryStore.reset(at) end)

        zone =
          start_zone(
            world_id: @malgrave,
            instance_id: 900_000 + System.unique_integer([:positive])
          )

        assert [probe | _] = creatures_of(zone, 38_582, floor, 3.0)

        # The probe patrols across a steep change in terrain on spline 15520. Keep the kill
        # over the same square, with and without the floor above it.
        :ok =
          Instance.update_creature(zone, probe.entity.guid, fn c ->
            ai = %{
              c.ai
              | state: :idle,
                patrol_enabled: false,
                patrol_spline: nil,
                wander_enabled: false,
                movement_path: [],
                movement_start_time: nil
            }

            %{c | ai: ai, entity: %{c.entity | position: c.spawn_position}}
            |> Map.delete(:move)
          end)

        guid =
          enter(zone, connection(),
            id: at,
            position: from,
            character: [level: 47],
            health: 1_000_000
          )

        collect_packets(200)
        damage(zone, probe.entity.guid, guid, 10_000_000)
        collect_packets(300)
        if bags(zone) != [] or progress_7897(at) > 0, do: {zone, guid, at}
      end) || flunk("twelve probes left nothing")
    end

    defp progress_7897(id),
      do: id |> MemoryStore.dump() |> get_in([:quests, 7897, :objectives]) |> hd()
  end
end
