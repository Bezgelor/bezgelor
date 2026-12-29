defmodule BezgelorWorld.Quest.RowsdowerAtStakeTest do
  @moduledoc """
  Rowsdower at Stake (Quest2 7000, Celestion, level 9): nobody had finished it. Every character
  that holds it in production is an Exile (Faction2 167), and its first step, "Round up some
  Rowsdowers" (QuestObjective 12751, ActivateTargetGroup on TargetGroup 4015, count 3), had no
  way to be done by one: the group's Rowsdower 32882 and the scan rowsdowers 33411 and 45892
  have no activate spell, and the quest's own Rowsdower 33385 (captured nowhere, and placed by no
  designed spawn) is pressable only under its prerequisiteIdAnimState 18, BaseFaction 166 Dominion.

  The quest's ability is Spell4 36312 "Q7000 - Rowsdower Roundup" ("Round up a rowsdower.", a
  2 s cast, 15 m): its Spell4Base's cast group is TargetGroup 4015 itself, and no table grants
  it. It is the objective's ability on the quest tracker (`tools/quest_zone_abilities.py`, third
  rule); its Activate effect uses the Rowsdower it is cast at. These tests play the quest as an
  Exile, from a log stuck at 0/3 as the production characters are.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}
  alias BezgelorWorld.Zone.CreatureCombat

  @quest 7000
  @round_up 12_751
  @roundup 36_312
  @rowsdower 32_882
  @hitching_post 33_075
  # The monster's step, its event (PathSoldierEvent 316, Defend: two waves) and who comes: Tanglemore Munchkins and a
  # Chomper. "Rowsdower Rounded Up", the aura each round-up stacks on the player.
  @monster_step 12_763
  # The quest's own Rowsdower, friendly to players: the three by the post the holdout defends
  @own_rowsdower 33_385
  # Chief Chugach, whose call comes between the waves
  @chugach 32_973
  @munchkin 33_069
  @chomper 33_070
  @rounded_up 46_151
  @success 9
  @fail_defence_death 2
  @exile 167
  # Rowsdowers 32882 in Tanglewood Grove (creature_spawns.json, world 51), by the map marker
  # 50240 of the round-up step: A and B are 6.8 m apart, C is 34 m from A.
  @rowsdower_a {2273.4, -900.4, -1661.5}
  @rowsdower_b {2272.0, -901.5, -1668.1}
  @rowsdower_c {2262.5, -906.8, -1693.5}
  # The Hitching Post 33075, at the marker 25408 of the last two steps.
  @post_at {2215.8, -878.2, -1486.9}
  # CastResult SpellPreRequisites.
  @prerequisites 0x11

  # The first start of world 51 in a run builds what its zones share and can take longer than the 10 s a test's setup
  # waits for its zone: start one here, with time to spare.
  setup_all do
    instance = 899_000 + System.unique_integer([:positive])
    zone = %{id: 51, name: "Warm-up", scripts: []}
    {:ok, pid} = BezgelorWorld.Zone.InstanceSupervisor.start_instance(51, instance, zone)
    _ = GenServer.call(pid, :info, 60_000)
    BezgelorWorld.Zone.InstanceSupervisor.stop_instance(51, instance)
    :ok
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  test "Rowsdower Roundup is the round-up step's ability while it is open" do
    assert ZoneAbilities.spell_for(@round_up) == @roundup
    assert ZoneAbilities.objectives_of(@roundup) == [@round_up]
    assert ZoneAbilities.radius(@roundup) == 15.0

    stuck = QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [0, 0, 0], reset: nil}])
    assert {@roundup, @round_up} in Abilities.wanted(stuck)

    # At world entry: "Use quest ability" on objective 12751 (reason 2).
    assert [{:server_quest_spell_shortcut, data}] = Abilities.entry_packets(stuck)
    {:ok, @roundup, r} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, 2, r} = PacketReader.read_bits(r, 3)
    {:ok, @round_up, _} = PacketReader.read_uint32(r)

    rounded_up =
      QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [3, 0, 0], reset: nil}])

    refute Abilities.allowed?(rounded_up, @roundup)
  end

  describe "an Exile holding the quest at 0/3 in Tanglewood Grove" do
    setup do
      id = 74_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [0, 0, 0],
        reset: nil
      })

      # The quest holdouts' map script as production binds it (the post starts the monster's holdout, and the rounded-up
      # Rowsdowers follow the player); world 51's other map scripts are left out, so the zone starts in time.
      scripts =
        for {BezgelorWorld.Scripts.QuestHoldouts = module, args} <-
              BezgelorWorld.Script.Registry.lookup(:map, 51),
            do: {:map, :all, module, args}

      zone =
        start_zone(
          world_id: 51,
          instance_id: 840_000 + System.unique_integer([:positive]),
          scripts: scripts
        )

      # The three the tests round up stay where they were captured: they walk about by themselves (#1291).
      later = System.monotonic_time(:millisecond) + 600_000

      for at <- [@rowsdower_a, @rowsdower_b, @rowsdower_c],
          do: Instance.update_creature(zone, rowsdower(zone, at), &Map.put(&1, :wander_at, later))

      {:ok, id: id, zone: zone}
    end

    test "rounds up three Rowsdowers, secures them to the post and kills the monster", %{
      id: id,
      zone: zone
    } do
      {x, y, z} = @rowsdower_b

      guid =
        enter(zone, connection(),
          id: id,
          position: {x - 3.0, y, z},
          character: [level: 9, faction_id: @exile, race: 1]
        )

      collect_packets(200)

      # Each cast at a Rowsdower (the client sends the targeted unit) rounds it up: one count, and a Rowsdower that
      # follows the player.
      for {at, count} <- [{@rowsdower_b, 1}, {@rowsdower_a, 2}, {@rowsdower_c, 3}] do
        {ux, uy, uz} = at
        Instance.player_moved(zone, guid, {ux - 3.0, uy, uz}, nil)
        cast_roundup(zone, guid, rowsdower(zone, at))
        assert objectives(id) == [count, 0, 0]

        # (the player's own: another player's followers are theirs)
        mine = fn ->
          for f <- followers(zone, {ux - 3.0, uy, uz}, 20.0),
              f.spawn_def[:only_for] == guid,
              do: f
        end

        assert eventually(fn -> length(mine.()) == count end, 8_000)
      end

      # Done: the ability leaves the tracker.
      log = QuestLog.new([MemoryStore.dump(id) |> get_in([:quests, @quest])])
      refute Abilities.allowed?(log, @roundup)

      # Each round-up stacks "Rowsdower Rounded Up" on the player (the ability's Proxy, Spell4 46151).
      assert @rounded_up in auras(zone, guid)

      # Secure the Rowsdowers to the post (ActivateEntity 12764: the Hitching Post's 1 s activation): it starts the
      # monster's step (12763, PathSoldierEvent 316) as a holdout, round three Rowsdowers to defend. Being at the post's
      # marker does not do it (report 1085).
      # They come along to the post (left far behind, each is put 3 m from the one it follows); at "Secure" the holdout's own
      # three, which everybody sees, come from where they stood and go to their places by the post. (At a fifth of the
      # time: 8 s between waves, longer than a kill takes on a loaded zone, so the clear brings the second wave.)
      scale_time(0.2)
      {px, py, pz} = @post_at
      Instance.player_moved(zone, guid, {px + 2.0, py, pz}, nil)
      assert eventually(fn -> length(followers(zone, @post_at)) == 3 end, 5_000)
      [post] = creatures_of(zone, @hitching_post, @post_at, 1.0)
      Instance.activate_unit(zone, guid, post.entity.guid, :cast, 21)
      assert eventually(fn -> Enum.at(objectives(id), 1) == 1 end, 3_000)
      Instance.player_moved(zone, guid, {px + 1.0, py, pz}, nil)

      places =
        for row_id <- [25_701, 25_702, 25_703] do
          {:ok, row} = BezgelorData.Store.get_world_location(row_id)
          {row.position0, row.position2}
        end

      assert eventually(
               fn ->
                 standing = followers(zone, @post_at)

                 length(standing) == 3 and Enum.all?(standing, &(&1.spawn_def[:only_for] == nil)) and
                   Enum.all?(places, fn {x, z} ->
                     Enum.any?(standing, fn f ->
                       {fx, _, fz} =
                         CreatureCombat.current_position(f, System.monotonic_time(:millisecond))

                       abs(fx - x) < 1.5 and abs(fz - z) < 1.5
                     end)
                   end)
               end,
               8_000
             )

      for {wave, expected} <- [{0, %{@munchkin => 4}}, {1, %{@chomper => 1, @munchkin => 2}}] do
        assert next_wave(5_000) == {316, wave}
        units = attackers(zone, expected |> Map.values() |> Enum.sum())
        assert Enum.frequencies_by(units, & &1.entity.creature_id) == expected
        assert Enum.at(objectives(id), 2) == 0
        assert length(creatures_of(zone, @own_rowsdower, @post_at, 15.0)) == 3
        kill(zone, units, guid)

        # (Chief Chugach's call on the Datachron as the first wave falls, 300876 with his portrait)
        if wave == 0, do: assert_action(zone, {:talking_head, [^guid], {:text, 300_876, @chugach}})
      end

      assert ending(5_000) == {316, @success}
      assert eventually(fn -> objectives(id) == [3, 1, 1] end, 3_000)
      # (the Rowsdowers it defended go with it)
      assert eventually(fn -> creatures_of(zone, @own_rowsdower, @post_at, 15.0) == [] end, 3_000)
      # (the recording: the Rowsdowers' aura goes at the victory)
      assert eventually(fn -> @rounded_up not in auras(zone, guid) end, 3_000)
    end

    test "the post starts nothing before the Rowsdowers are rounded up", %{id: id, zone: zone} do
      scale_time(0.05)

      guid =
        enter(zone, connection(),
          id: id,
          position: @post_at,
          character: [level: 9, faction_id: @exile, race: 1]
        )

      [post] = creatures_of(zone, @hitching_post, @post_at, 1.0)
      Instance.activate_unit(zone, guid, post.entity.guid, :cast, 21)
      Process.sleep(2_500)
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}
      assert objectives(id) == [0, 0, 0]
    end

    # (WorldLocation2 25701, 25702, 25703: 10 to 12.5 m from the post on its west side, and named by no other table)
    test "the three Rowsdowers to defend stand west of the post, no player can hurt them, and their deaths lose it",
         %{id: id, zone: zone} do
      scale_time(0.05)

      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [3, 0, 0],
        reset: nil
      })

      guid =
        enter(zone, connection(),
          id: id,
          position: @post_at,
          character: [level: 9, faction_id: @exile, race: 1]
        )

      [post] = creatures_of(zone, @hitching_post, @post_at, 1.0)
      Instance.activate_unit(zone, guid, post.entity.guid, :cast, 21)
      assert next_wave(5_000) == {316, 0}

      rowsdowers = creatures_of(zone, @own_rowsdower, @post_at, 15.0)

      for row_id <- [25_701, 25_702, 25_703] do
        {:ok, row} = BezgelorData.Store.get_world_location(row_id)

        assert Enum.any?(rowsdowers, fn %{spawn_position: {x, _, z}} ->
                 abs(x - row.position0) < 0.1 and abs(z - row.position2) < 0.1
               end)
      end

      for r <- rowsdowers do
        refute BezgelorWorld.Faction.units_hostile?(
                 %{type: :player, faction: @exile, reputation: %{}},
                 BezgelorWorld.Spell.Unit.from_creature(r)
               )
      end

      for r <- rowsdowers, do: damage(zone, r.entity.guid, r.entity.guid, 10_000_000)
      assert ending(5_000) == {316, @fail_defence_death}
      assert objectives(id) == [3, 1, 0]
    end

    # Retest r12 N6 (vm1, 2026-12-03): `/c why` on a Rowsdower told the Exile "Its people are at
    # peace with you, so you cannot attack it". That rule is about hurting it; the round-up is no
    # attack. The kinds of Rowsdower the step names (TargetGroup 4015) besides the wild 32882: the
    # quest's own 33385 (a follower, the Rowsdower one round-up gives) and the scan rowsdowers 33411
    # and 45892 (Rowsdower Friendly), each at peace with the Exile.
    # A wild one turns friendly when it is rounded up (the recording, Kirsti part 8, 5:12 to 5:18),
    # so a friendly one is rounded up already: the press at it is refused (target prerequisite
    # 12467, "That rowsdower has already been rounded up!") and counts nothing.
    test "a Rowsdower already friendly to the Exile counts as rounded up: the press at it is refused",
         %{
           id: id,
           zone: zone
         } do
      kinds = [
        {33_411, {2310.152, -902.6175, -1661.638}},
        {45_892, {2286.98, -906.3612, -1757.3}}
      ]

      {x, y, z} = @post_at

      guid =
        enter(zone, connection(),
          id: id,
          position: {x, y, z - 100.0},
          character: [level: 9, faction_id: @exile, race: 1]
        )

      collect_packets(200)

      # The quest's own 33385: the follower a round-up of the wild B gives.
      {bx, by, bz} = @rowsdower_b
      Instance.player_moved(zone, guid, {bx - 3.0, by, bz}, nil)
      cast_roundup(zone, guid, rowsdower(zone, @rowsdower_b))
      assert eventually(fn -> objectives(id) == [1, 0, 0] end, 10_000), inspect(objectives(id))

      own =
        eventually(
          fn ->
            case for(f <- followers(zone, {bx - 3.0, by, bz}, 10.0), f.spawn_def[:only_for] == guid, do: f) do
              [f] -> f
              _ -> nil
            end
          end,
          3_000
        )

      assert own
      kinds = [{33_385, own.entity.position} | kinds]

      for {{creature_id, at}, count} <- Enum.with_index(kinds, 1) do
        {ux, uy, uz} = at
        unit = if creature_id == 33_385, do: own, else: unit_of(zone, creature_id, at)
        spell_unit = BezgelorWorld.Spell.Unit.from_creature(unit)

        assert BezgelorWorld.Faction.at_peace?(@exile, %{}, %{
                 faction: spell_unit.faction,
                 creature_id: creature_id
               }),
               "creature #{creature_id} (faction #{spell_unit.faction}) is at peace with an Exile"

        refute BezgelorWorld.Faction.units_hostile?(
                 %{type: :player, faction: @exile, reputation: %{}},
                 spell_unit
               )

        Instance.player_moved(zone, guid, {ux - 3.0, uy, uz}, nil)
        collect_packets(100)
        press(zone, guid, unit.entity.guid, 8 + count)

        assert {8 + count, @roundup, @prerequisites} in cast_results(collect_packets(300)),
               "creature #{creature_id}"

        Process.sleep(2_300)
        assert objectives(id) == [1, 0, 0], "a cast at creature #{creature_id} counts nothing"
      end

      # (beside 45892, the nearest wild one 37 m away: with nothing targeted there is none to round up)
      collect_packets(100)
      press(zone, guid, 0, 20)
      assert {20, @roundup, @prerequisites} in cast_results(collect_packets(300))
    end

    test "a press with no Rowsdower targeted rounds up the nearest, which follows as one targeted does",
         %{zone: zone} do
      # (a Hijunga Trap 33024, friendly to all, 5 m from a wild Rowsdower: it is no Rowsdower)
      {x, y, z} = wild = {2219.833, -910.3253, -1722.486}
      trap = unit_of(zone, 33_024, {2214.711, -909.8847, -1723.036})

      for target <- [0, trap.entity.guid] do
        id = 75_000 + System.unique_integer([:positive])
        MemoryStore.reset(id)
        on_exit(fn -> MemoryStore.reset(id) end)
        quest = %{id: @quest, state: 1, flags: 2, objectives: [0, 0, 0], reset: nil}
        MemoryStore.save_quest(id, quest)

        guid =
          enter(zone, connection(),
            id: id,
            position: {x + 3.0, y, z},
            character: [level: 9, faction_id: @exile, race: 1]
          )

        cast_roundup(zone, guid, target)
        assert eventually(fn -> objectives(id) == [1, 0, 0] end, 2_000)

        mine = fn ->
          for f <- followers(zone, wild, 10.0), f.spawn_def[:only_for] == guid, do: f
        end

        assert eventually(fn -> length(mine.()) == 1 end, 3_000)
        assert eventually(fn -> @rounded_up in auras(zone, guid) end, 2_000)
      end
    end

    test "three followers keep apart behind a running player, and none runs into them", %{
      id: id,
      zone: zone
    } do
      {x, y, z} = @rowsdower_b

      guid =
        enter(zone, connection(),
          id: id,
          position: {x - 3.0, y, z},
          character: [level: 9, faction_id: @exile, race: 1]
        )

      for {ux, uy, uz} = at <- [@rowsdower_b, @rowsdower_a, @rowsdower_c] do
        Instance.player_moved(zone, guid, {ux - 3.0, uy, uz}, nil)
        cast_roundup(zone, guid, rowsdower(zone, at))
      end

      {cx, cy, cz} = @rowsdower_c

      # West, then south (a player faces {-sin yaw, -cos yaw}), each 34 m at 7 m/s.
      for {yaw, start, {dx, dz}} <- [
            {:math.pi() / 2, {cx - 3.0, cz}, {-1.0, 0.0}},
            {:math.pi(), {cx - 36.6, cz}, {0.0, 1.0}}
          ] do
        {sx, sz} = start
        end_at = {sx + 33.6 * dx, cy, sz + 33.6 * dz}

        for i <- 1..12 do
          at = {sx + i * 2.8 * dx, cy, sz + i * 2.8 * dz}
          Instance.player_moved(zone, guid, at, {yaw, 0.0, 0.0})
          Process.sleep(400)
        end

        mine = fn ->
          followers(zone, end_at, 30.0)
          |> Enum.filter(&(&1.spawn_def[:only_for] == guid))
          |> Enum.sort_by(& &1.entity.guid)
        end

        # (one follow look after the last move, then until none of them has a leg still under way)
        Process.sleep(600)

        assert eventually(
                 fn ->
                   now = System.monotonic_time(:millisecond)
                   Enum.all?(mine.(), &((Map.get(&1, :script_move_until) || 0) <= now))
                 end,
                 10_000
               )

        now = System.monotonic_time(:millisecond)
        assert [a, b, c] = for(f <- mine.(), do: CreatureCombat.current_position(f, now))

        for {p, q} <- [{a, b}, {b, c}, {a, c}], do: assert(distance(p, q) > 1.5)
        for p <- [a, b, c], do: assert(distance(p, end_at) > 2.0)

        # (a turn on the spot moves nobody)
        Instance.player_moved(zone, guid, end_at, {yaw + :math.pi(), 0.0, 0.0})
        Process.sleep(1_000)
        now = System.monotonic_time(:millisecond)

        for {f, p} <- Enum.zip(mine.(), [a, b, c]),
            do: assert(distance(CreatureCombat.current_position(f, now), p) < 0.1)
      end
    end

    test "another player's holdout: all see the Rowsdowers it defends, and who is elsewhere keeps their follower",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      other = id + 1_000_000
      MemoryStore.reset(other)
      on_exit(fn -> MemoryStore.reset(other) end)

      MemoryStore.save_quest(other, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [0, 0, 0],
        reset: nil
      })

      {x, y, z} = @rowsdower_b
      {px, py, pz} = @post_at

      guid =
        enter(zone, connection(),
          id: id,
          position: {x - 3.0, y, z},
          character: [level: 9, faction_id: @exile, race: 1]
        )

      cast_roundup(zone, guid, rowsdower(zone, @rowsdower_b))

      MemoryStore.save_quest(other, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [3, 0, 0],
        reset: nil
      })

      starter =
        enter(zone, connection(),
          id: other,
          position: {px + 2.0, py, pz},
          health: 100_000_000,
          character: [level: 9, faction_id: @exile, race: 1]
        )

      [post] = creatures_of(zone, @hitching_post, @post_at, 1.0)
      Instance.activate_unit(zone, starter, post.entity.guid, :cast, 21)
      assert next_wave(5_000) == {316, 0}
      assert [_, _, _] = defended = followers(zone, @post_at)
      assert Enum.all?(defended, &(&1.spawn_def[:only_for] == nil))

      away = {x - 23.0, y, z}
      Instance.player_moved(zone, guid, away, nil)

      near? = fn ->
        Enum.any?(followers(zone, away, 60.0), fn f ->
          f.spawn_def[:only_for] == guid and
            distance(
              CreatureCombat.current_position(f, System.monotonic_time(:millisecond)),
              away
            ) < 6.0
        end)
      end

      assert eventually(near?, 8_000)

      # The starter walks off: the run is lost, and the Rowsdowers it spawned go.
      Instance.player_moved(zone, starter, {px + 2.0, py, pz - 100.0}, nil)
      assert ending(6_000) == {316, 5}
      assert eventually(fn -> followers(zone, @post_at) == [] end, 3_000)
    end

    test "turning the quest in takes \"Rowsdower Rounded Up\" and the follower off", %{
      id: id,
      zone: zone
    } do
      {x, y, z} = @rowsdower_b
      at = {x - 3.0, y, z}

      guid =
        enter(zone, connection(),
          id: id,
          position: at,
          character: [level: 9, faction_id: @exile, race: 1]
        )

      cast_roundup(zone, guid, rowsdower(zone, @rowsdower_b))
      assert eventually(fn -> @rounded_up in auras(zone, guid) end, 10_000)
      assert eventually(fn -> length(followers(zone, at, 8.0)) == 1 end, 3_000)
      trigger(zone, "QuestHoldouts", :on_quest_state_change, [%{guid: guid}, @quest, 3, 2])
      assert eventually(fn -> @rounded_up not in auras(zone, guid) end, 3_000)
      assert eventually(fn -> followers(zone, at, 8.0) == [] end, 3_000)
    end

    # In the recording (5:31) the rounded-up Rowsdower in the target frame carries the player's "Rowsdower Rounded Up"
    # (46151).
    test "a rounded-up Rowsdower follows the player, for them alone, under 46151", %{
      id: id,
      zone: zone
    } do
      {x, y, z} = @rowsdower_b

      guid =
        enter(zone, connection(),
          id: id,
          position: {x - 3.0, y, z},
          character: [level: 9, faction_id: @exile, race: 1]
        )

      collect_packets(200)
      cast_roundup(zone, guid, rowsdower(zone, @rowsdower_b))
      assert eventually(fn -> length(followers(zone, @rowsdower_b)) == 1 end, 3_000)
      [follower] = followers(zone, @rowsdower_b)
      assert follower.spawn_def.only_for == guid

      assert eventually(
               fn ->
                 [f] = for c <- followers(zone, @rowsdower_b), c.entity.guid == follower.entity.guid, do: c
                 Enum.any?(Map.get(f, :auras, %{}), fn {_, aura} -> aura.spell4_id == @rounded_up end)
               end,
               3_000
             )

      away = {x - 23.0, y, z}
      Instance.player_moved(zone, guid, away, nil)

      assert eventually(
               fn ->
                 [f] =
                   for c <- followers(zone, away, 60.0),
                       c.entity.guid == follower.entity.guid,
                       do: c

                 distance(
                   CreatureCombat.current_position(f, System.monotonic_time(:millisecond)),
                   away
                 ) < 6.0
               end,
               8_000
             )
    end

    # A player taken into another player's run before the round-up has no victory after it.
    test "dropping the quest takes \"Rowsdower Rounded Up\" and the follower off", %{
      id: id,
      zone: zone
    } do
      {x, y, z} = @rowsdower_b

      guid =
        enter(zone, connection(),
          id: id,
          position: {x - 3.0, y, z},
          character: [level: 9, faction_id: @exile, race: 1]
        )

      collect_packets(200)
      cast_roundup(zone, guid, rowsdower(zone, @rowsdower_b))
      assert objectives(id) == [1, 0, 0]
      assert @rounded_up in auras(zone, guid)

      assert [follower] =
               eventually(
                 fn ->
                   with(
                     [_] = found <- followers(zone, {x - 3.0, y, z}, 8.0),
                     do: found,
                     else: (_ -> nil)
                   )
                 end,
                 3_000
               )

      here? = fn ->
        Enum.any?(
          followers(zone, {x - 3.0, y, z}, 60.0),
          &(&1.entity.guid == follower.entity.guid)
        )
      end

      Instance.quest_abandon(zone, guid, @quest)
      assert eventually(fn -> @rounded_up not in auras(zone, guid) end, 3_000)
      assert eventually(fn -> not here?.() end, 3_000)
    end

    test "a press with no Rowsdower within 15 m is refused and counts nothing", %{
      id: id,
      zone: zone
    } do
      {x, y, z} = @rowsdower_a

      guid =
        enter(zone, connection(),
          id: id,
          position: {x + 200.0, y, z},
          character: [level: 9, faction_id: @exile, race: 1]
        )

      collect_packets(200)
      press(zone, guid, 0, 7)
      assert {7, @roundup, @prerequisites} in cast_results(collect_packets(300))
      assert objectives(id) == [0, 0, 0]
    end

    test "one cast counts one Rowsdower, the one it was cast at, even with another nearer, and once",
         %{
           id: id,
           zone: zone
         } do
      # Stand by A (B is 6.8 m away) and cast at B.
      {x, y, z} = @rowsdower_a

      guid =
        enter(zone, connection(),
          id: id,
          position: {x + 1.0, y, z},
          character: [level: 9, faction_id: @exile, race: 1]
        )

      collect_packets(200)
      a = rowsdower(zone, @rowsdower_a)
      b = rowsdower(zone, @rowsdower_b)
      cast_roundup(zone, guid, b)
      assert objectives(id) == [1, 0, 0]

      # B is rounded up: a press at it is refused ("That rowsdower has already been rounded up!",
      # target prerequisite 12467) and no other Rowsdower is used for it; A, the nearer one,
      # still counts.
      collect_packets(100)
      press(zone, guid, b, 8)
      assert {8, @roundup, @prerequisites} in cast_results(collect_packets(300))
      Process.sleep(2_300)
      assert objectives(id) == [1, 0, 0]
      cast_roundup(zone, guid, a)
      assert objectives(id) == [2, 0, 0]
    end
  end

  test "the first wave comes at once, as the event's row says, and the second 7.8 s after the first is dead" do
    h = BezgelorData.QuestHoldouts.get(@monster_step)
    assert h.initial_spawn_time == 0
    # (scaled at least to 1 ms; a Soldier's 0 is the designed 10 s)
    assert BezgelorWorld.Path.Holdout.initial_delay_ms(h) == 1
    assert BezgelorWorld.Path.Holdout.initial_delay_ms(Map.delete(h, :quest_id)) == 10_000
    assert BezgelorWorld.Path.Holdout.clear_pause_ms(h) == 7_800
  end

  # The quest's own Rowsdowers near `at`: who follows a player, or stands where the holdout defends.
  defp followers(zone, at, range \\ 15.0), do: creatures_of(zone, @own_rowsdower, at, range)

  defp scale_time(scale) do
    Application.put_env(:bezgelor_world, :holdout_time_scale, scale)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
  end

  defp auras(zone, guid),
    do: for(a <- Instance.spell_state(zone, guid)[:auras] || [], do: a.spell4_id)

  # The living attackers at the post, once all `count` are there.
  defp attackers(zone, count) do
    alive = fn ->
      for id <- [@munchkin, @chomper],
          c <- creatures_of(zone, id, @post_at, 70.0),
          c.entity.health > 0,
          do: c
    end

    assert eventually(fn -> length(alive.()) == count end, 8_000),
           "#{length(alive.())} of #{count}"

    alive.()
  end

  defp kill(zone, units, guid),
    do: for(c <- units, do: damage(zone, c.entity.guid, guid, 10_000_000))

  defp next_wave(timeout) do
    r = PacketReader.new(await_packet(:server_path_soldier_hold_out_next_wave, timeout))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    {event, wave}
  end

  defp ending(timeout) do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_end, timeout))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end

  defp rowsdower(zone, at) do
    [unit | _] =
      zone
      |> creatures_of(@rowsdower, at, 2.0)
      |> Enum.sort_by(&distance(&1.entity.position, at))

    unit.entity.guid
  end

  defp unit_of(zone, creature_id, at) do
    [unit | _] =
      zone
      |> creatures_of(creature_id, at, 2.0)
      |> Enum.sort_by(&distance(&1.entity.position, at))

    unit
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by) + (az - bz) * (az - bz))

  defp press(zone, guid, target, client_cast_id) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @roundup,
      target_id: target,
      client_cast_id: client_cast_id
    })

    _ = Instance.info(zone)
  end

  # A press at `unit` and its 2 s cast.
  defp cast_roundup(zone, guid, unit) do
    press(zone, guid, unit, 7)
    Process.sleep(2_600)
    _ = Instance.info(zone)
  end

  defp cast_results(packets) do
    for {:server_spell_cast_result, data} <- packets do
      {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
      {:ok, result, _} = PacketReader.read_bits(r, 9)
      {cast_id, spell4_id, result}
    end
  end
end
