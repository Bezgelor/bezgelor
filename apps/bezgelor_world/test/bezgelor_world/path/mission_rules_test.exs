defmodule BezgelorWorld.Path.MissionRulesTest do
  @moduledoc """
  The path mission rules (pure, real client tables): how each type is counted
  and how many it needs, and the per-path rules - holdout waves, explorer
  nodes and cartography, scientist scans and datacubes, settler costs,
  bundles, contribution, civil service and public safety.
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorData.Paths, as: PathData
  alias BezgelorWorld.Path.{Explorer, Holdout, Missions, Scientist, Settler}
  alias BezgelorWorld.Scripts.PathHoldout.Burrows

  defp row(id), do: PathData.mission(id)

  defp item_name(id) do
    with {:ok, item} <- BezgelorData.Store.get(:virtual_items, id),
         do: BezgelorData.Names.text(item.localizedTextIdName),
         else: (_ -> nil)
  end

  defp spell_name(id) do
    with {:ok, spell} <- BezgelorData.Store.get(:spells, id),
         {:ok, base} <- BezgelorData.Store.get_spell4_base(spell.base_spell_id),
         do: BezgelorData.Names.text(base.localizedTextIdName),
         else: (_ -> :unnamed)
  end

  describe "style and needed (client GetNumCompleted / GetNumNeeded)" do
    test "each starter type" do
      cases = [
        # {mission, style, needed}
        {156, :flag, 1},
        {35, :bits, 1},
        {819, :bits, 16},
        {1254, :flag, 1},
        {700, :bits, 3},
        {1977, :count, 4},
        {694, :flag, 1},
        {160, :count, 100},
        {1365, :bits, 6},
        {2136, :count, 15},
        {2138, :bits, 3},
        {3106, :flag, 1},
        {650, :count, 4},
        {191, :count, 85},
        {1980, :count, 10},
        {2121, :bits, 6},
        {2120, :bits, 1},
        {2123, :bits, 3},
        {716, :count, 5}
      ]

      for {id, style, needed} <- cases do
        assert {id, Missions.style(row(id)), Missions.needed_for(row(id))} == {id, style, needed}
      end
    end

    test "advance: counts cap at needed, bits past needed are ignored, flags complete" do
      hub = row(650)
      p = Missions.new(hub)
      p = Missions.advance(p, hub, {:add, 3})
      assert %{objective_flags: 3, completed: false} = p
      assert %{objective_flags: 4, completed: true} = Missions.advance(p, hub, {:add, 3})

      cache = row(2123)
      p = Missions.new(cache)
      p = Missions.advance(p, cache, {:bit, 2})
      p = Missions.advance(p, cache, {:bit, 7})
      assert p.objective_flags == 0b100 and not p.completed

      p =
        cache
        |> then(&Missions.advance(p, &1, {:bit, 0}))
        |> then(&Missions.advance(&1, cache, {:bit, 1}))

      assert p.completed

      holdout = row(156)
      assert %{completed: true} = Missions.advance(Missions.new(holdout), holdout, :complete)
      done = Missions.advance(Missions.new(holdout), holdout, :complete)
      assert Missions.advance(done, holdout, {:add, 1}) == done
    end

    test "GM complete fills what the client counts" do
      assert %{objective_flags: 0b111, completed: true} =
               Missions.complete(Missions.new(row(2123)), row(2123))

      assert %{objective_flags: 100, completed: true} =
               Missions.complete(Missions.new(row(160)), row(160))
    end
  end

  describe "Soldier holdouts" do
    test "an attacker with several points gets one of them, no two of a wave the same while there are enough" do
      points = [{1.0, 1.0}, {2.0, 2.0}, {3.0, 0.0, 3.0}]
      draws = for _ <- 1..200, do: Holdout.draw_points([{7, {:any, points}}, {8, {:any, points}}])
      for [{7, one}, {8, other}] <- draws, do: assert(one != other and one in points and other in points)
      assert draws |> Enum.map(fn [{_, one}, _] -> one end) |> Enum.uniq() |> length() == 3

      # (more attackers than points: shared, none left out)
      assert length(Holdout.draw_points(for _ <- 1..5, do: {7, {:any, Enum.take(points, 2)}})) == 5
      assert Holdout.draw_points([{1, nil}, {2, {1.0, 2.0}}]) == [{1, nil}, {2, {1.0, 2.0}}]
    end

    test "the Northern Wilds holdouts have beacons and waves; the last has the boss" do
      plan = PathData.holdout(156)
      assert plan.event == 2 and plan.type == 0
      assert PathData.holdout_for_beacon(hd(plan.beacons)) == 156
      assert Holdout.wave_count(plan) == 4
      assert Holdout.boss_wave?(plan, 3) and not Holdout.boss_wave?(plan, 0)
      assert 15_614 in Holdout.wave_creatures(plan, 3)
      assert length(Holdout.wave_creatures(plan, 0)) == 3

      assert Holdout.timed?(PathData.holdout(34))
      assert Holdout.defend?(PathData.holdout(33))
    end

    test "Northern Wilds 33 and 34 send 3-4 a wave, easy versions first, the boss only in the last (a level-3 player can finish them)" do
      # 33 (Defend, 4 waves): the Scratcher 36429 / 14054 and the Tracker 17547 / 36442 come easy, then hard;
      # Chillfang 17546 in wave 2, the Dagunlord 17545 only in the last. (Stacking every earlier wave sent 7.)
      m33 = PathData.holdout(33)
      assert Enum.map(0..3, &length(Holdout.wave_creatures(m33, &1))) == [3, 3, 4, 4]
      assert Enum.all?(0..1, fn w -> Enum.all?(Holdout.wave_creatures(m33, w), &(&1 in [36_429, 17_547])) end)
      assert Enum.sort(Holdout.wave_creatures(m33, 2)) == [14_054, 14_055, 17_546, 36_442]
      assert 17_545 in Holdout.wave_creatures(m33, 3) and Holdout.boss_wave?(m33, 3)
      refute Enum.any?(0..2, &(17_545 in Holdout.wave_creatures(m33, &1)))

      # 34 (Timed, 5 waves): Swordsman 14119 / 36507, Gunner 14120 / 36509, Seer 14118 / 36510; no boss.
      m34 = PathData.holdout(34)
      assert Enum.map(0..4, &length(Holdout.wave_creatures(m34, &1))) == [3, 3, 4, 4, 4]
      assert Enum.sort(Holdout.wave_creatures(m34, 0)) == [14_118, 14_119, 14_120]
      assert Enum.sort(Holdout.wave_creatures(m34, 2)) == [36_507, 36_509, 36_510, 47_683]
      # its elites (difficulty 4, no easier version) come last: Sharpshooter 17592, Brute 36512
      assert Enum.sort(Holdout.wave_creatures(m34, 4)) == [17_592, 36_510, 36_512, 47_683]

      # every holdout (all 97): no wave over 4 but a recorded one, the boss in the last wave only
      holdouts =
        Application.app_dir(:bezgelor_data, "priv/data/path_mission_targets.json")
        |> File.read!()
        |> Jason.decode!()
        |> Map.fetch!("holdouts")
        |> Map.keys()

      assert length(holdouts) == 97

      for {mission, plan} <- for(m <- holdouts, do: {m, PathData.holdout(String.to_integer(m))}) do
        assert plan, "holdout #{mission}"
        n = Holdout.wave_count(plan)
        # (1743's recording has five in its second wave; a wave of burrows names the kinds, one player has three of them)
        sent = if Burrows.dug?(plan), do: &Burrows.inside(plan, &1, 1), else: &Holdout.wave_creatures(plan, &1)
        most = if mission == "1743", do: 5, else: 4
        assert Enum.all?(0..(n - 1), &(length(sent.(&1)) <= most)), "holdout #{mission}"
        for boss <- plan.boss, w <- 0..(n - 2)//1, do: refute(boss in Holdout.wave_creatures(plan, w), "holdout #{mission}")
      end
    end

    test "each wave of a half starts where the last left off, so no kind that fits is skipped" do
      # 2512 (4 waves, 10 kinds, no boss): its second half has 8 slots and sends 8 different kinds; before, the
      # second wave restarted deep in the list and Creeping Peep 42623 and Creeping Crawler 42624 (both in its
      # waves) never came
      kinds = fn m, ws -> ws |> Enum.flat_map(&Holdout.wave_creatures(PathData.holdout(m), &1)) |> MapSet.new() end
      assert MapSet.size(kinds.(2512, 2..3)) == 8
      assert 42_623 in kinds.(2512, 0..3) and 42_624 in kinds.(2512, 0..3)
      assert 32_066 in kinds.(1766, 0..2), "Scarhide Sureshot"
      assert 37_530 in kinds.(663, 0..2), "Groundswell Burrow Demolitionist"
    end

    test "a kind whose versions are all difficulty 4 or more still comes, last, at its easiest" do
      kinds = fn m -> 0..(Holdout.wave_count(PathData.holdout(m)) - 1) |> Enum.flat_map(&Holdout.wave_creatures(PathData.holdout(m), &1)) end
      # Algoroc 256: Crowe Sharpshooter 37298 and Crowe Ex-Soldier 37299; 675: Dominion Captain 37572
      assert 37_298 in kinds.(256) and 37_299 in kinds.(256)
      assert 37_572 in kinds.(675)
      # they come in the last wave, not the first
      plan = PathData.holdout(256)
      assert 37_298 in Holdout.wave_creatures(plan, Holdout.wave_count(plan) - 1)
      refute 37_298 in Holdout.wave_creatures(plan, 0)
    end

    test "Algoroc 256: a Soldier already in the holdout who presses the beacon again gets its status (nothing answered)" do
      plan = PathData.holdout(256)
      running = %{plan: plan, participants: MapSet.new([7]), wave: 1, mode: :active, started_at: 0, next_wave_at: 30_000, done: false}
      ctx = BezgelorWorld.Script.Context.new(%{zone_id: 51, instance_id: 0}, {:path_holdout, 256}, nil, running, %{beacon: 99}, %{}, 10_000)

      assert [{:packet, 7, %BezgelorProtocol.Packets.World.ServerPathSoldierHoldoutStatus{path_soldier_event_id: 26, wave_index: 0}}] =
               BezgelorWorld.Scripts.PathHoldout.on_signal({:join, 7}, nil, ctx)

      assert BezgelorWorld.Scripts.PathHoldout.on_signal({:join, 7}, nil, %{ctx | state: %{running | done: true}}) == :ok
    end

    # GitHub #1823 (Death from Below, 663) and #1501 (Fire in the Sky): the client keeps the status's
    # `delay_time` as time already run (WildStar64.exe 0x1406163a0, 0x140682f40), so a timed holdout's
    # window showed maxEventTime less the time to the next wave, restarting at each wave, apart from
    # the real end. `wave_index` is the last released wave's number in its event's table (0x140616cf0).
    test "the status gives a timed holdout's time run since its start, so its window reaches zero at the end" do
      plan = PathData.holdout(663)
      assert Holdout.timed?(plan) and plan.max_event_time == 180_000

      # Wave 2 of 3 released at 40 s; the beacon pressed again at 45 s.
      running = %{plan: plan, participants: MapSet.new([7]), wave: 2, mode: :active, started_at: 0, wave_at: 40_000, next_wave_at: 75_000, done: false}
      ctx = BezgelorWorld.Script.Context.new(%{zone_id: 51, instance_id: 0}, {:path_holdout, 663}, nil, running, %{beacon: 99}, %{}, 45_000)

      assert [{:packet, 7, %BezgelorProtocol.Packets.World.ServerPathSoldierHoldoutStatus{} = status}] =
               BezgelorWorld.Scripts.PathHoldout.on_signal({:join, 7}, nil, ctx)

      assert {status.delay_time, status.wave_index} == {45_000, 1}
      # The client's window: maxEventTime - (delay_time + time since receipt) is 0 at 180 s.
      assert plan.max_event_time - (status.delay_time + (180_000 - 45_000)) == 0
    end

    test "the status gives another holdout's time run since its last wave" do
      plan = PathData.holdout(256)
      refute Holdout.timed?(plan)

      running = %{plan: plan, participants: MapSet.new([7]), wave: 1, mode: :active, started_at: 0, wave_at: 30_000, next_wave_at: 60_000, done: false}
      ctx = BezgelorWorld.Script.Context.new(%{zone_id: 51, instance_id: 0}, {:path_holdout, 256}, nil, running, %{beacon: 99}, %{}, 40_000)

      assert [{:packet, 7, %BezgelorProtocol.Packets.World.ServerPathSoldierHoldoutStatus{} = status}] =
               BezgelorWorld.Scripts.PathHoldout.on_signal({:join, 7}, nil, ctx)

      assert {status.delay_time, status.wave_index, status.start_time_offset} == {10_000, 0, 40_000}
    end

    # The client counts the different PathSoldierEventWave numbers up to the one it is sent (0x140616cf0): for an event
    # whose waves are numbered from 1, the place in the list left that count one wave behind.
    test "a wave is sent with the number its event's table gives it" do
      for mission <- [1336, 1536, 1604, 2279] do
        plan = PathData.holdout(mission)
        assert plan, "mission #{mission}"
        count = Holdout.wave_count(plan)
        assert Enum.map(1..count, &Holdout.wave_number(plan, &1)) == Enum.to_list(1..count), "mission #{mission}"
      end

      plan = PathData.holdout(256)
      count = Holdout.wave_count(plan)
      assert Enum.map(1..count, &Holdout.wave_number(plan, &1)) == Enum.to_list(0..(count - 1))
      assert Holdout.wave_number(plan, 0) == 0
    end

    test "the next wave comes 3 s after a clear, or when the wave clock runs out if that is sooner" do
      plan = PathData.holdout(256)
      refute Holdout.timed?(plan)

      for {cleared_at, pause} <- [{10_000, 3_000}, {29_000, 1_000}] do
        running = %{
          plan: plan,
          participants: MapSet.new([7]),
          killed: MapSet.new(),
          yielding: MapSet.new(),
          wave: 1,
          next_wave_at: 30_000,
          done: false
        }

        ctx =
          BezgelorWorld.Script.Context.new(
            %{zone_id: 51, instance_id: 0},
            {:path_holdout, 256},
            nil,
            running,
            %{beacon: 99},
            %{wave: [5]},
            cleared_at
          )

        assert {[{:timer, :wave, ^pause}], %{next_wave_at: next}} =
                 BezgelorWorld.Scripts.PathHoldout.on_unit_death(%{guid: 5}, nil, ctx)

        assert next == cleared_at + pause
      end
    end

    # ("Trial of Strength": who won in the last seconds lost by the clock, 10 s before the victory)
    test "the last attacker to give up stops the limit" do
      plan = BezgelorData.QuestHoldouts.get(9747)

      run = fn wave, yielding ->
        running = %{
          plan: plan,
          killed: MapSet.new(),
          yielding: MapSet.new(yielding),
          yields: length(yielding),
          coming: 0,
          wave: wave,
          done: false
        }

        ctx =
          BezgelorWorld.Script.Context.new(
            %{zone_id: 22, instance_id: 0},
            {:quest_holdout, 9747},
            nil,
            running,
            %{},
            %{wave: [5, 6]},
            1_000
          )

        {actions, _} = BezgelorWorld.Scripts.PathHoldout.on_unit_yield(%{guid: 5, creature_id: 28_301}, 7, ctx)
        {:cancel_timer, :time_up} in actions
      end

      assert run.(4, [6])
      refute run.(4, [])
      refute run.(3, [6])
    end

    # GitHub #3920: every wave of 3177 named the invisible "Grimwort - Base", the ground a Grimwort comes out of. The
    # holdout waited for its death, and the mission was lost when its four minutes ran out.
    test "no wave of any holdout has a unit the mission's players cannot kill" do
      wrong =
        for {mission, plan} <- all_holdouts(),
            faction <- players_of(mission),
            creature <- plan.waves |> Enum.flat_map(& &1.spawns) |> Enum.map(&elem(&1, 0)) |> Enum.uniq(),
            why = cannot_be_killed(creature, faction, plan),
            do: {mission, creature, why}

      assert wrong == []
    end

    test "who looks on as every player's friend is in no wave; one the live servers made a foe comes as that" do
      for {mission, creature} <- [{2079, 42_729}, {1336, 26_624}, {3077, 49_467}] do
        plan = PathData.holdout(mission)
        assert creature in plan.objects
        refute creature in plan.boss
        for %{spawns: spawns} <- plan.waves, do: refute(List.keymember?(spawns, creature, 0))
      end

      # (by the faction of its row, 219, the client would let nobody aim at it)
      assert %{boss: [23_638], factions: %{23_638 => 171}} = PathData.holdout(1009)
    end

    test "who a holdout defends is on the players' side, and no boss is" do
      for {mission, plan} <- all_holdouts(), creature <- plan.defend do
        assert BezgelorWorld.CreatureProperties.faction(creature) != 1084, "holdout #{mission} defends its foe #{creature}"
        refute creature in plan.boss or creature in plan.objects, "holdout #{mission}: #{creature}"
      end

      # They stood among the attackers, or their foes among them.
      assert PathData.holdout(683).defend == [22_321, 22_322, 22_323]
      assert PathData.holdout(1286).defend == [26_414, 26_414, 26_414]
      assert PathData.holdout(1635).defend == [29_563] and PathData.holdout(1638).defend == [29_564]

      for mission <- [2248, 2349] do
        assert %{boss: [43_403], defend: [_, _, _]} = PathData.holdout(mission)
      end
    end

    test "the thieves' and the burrows' holdouts have the client's points, spells and the recorded waves (#3920)" do
      waves = fn mission -> for %{spawns: spawns} <- PathData.holdout(mission).waves, do: Enum.sort(spawns) end
      assert waves.(1743) == [[{31_473, 1}, {31_475, 2}], [{31_473, 2}, {31_475, 3}], [{31_473, 1}, {31_473, 1}, {31_475, 2}]]

      for {mission, item, carry, ins, outs} <- [{1743, 31_462, 35_233, 5, 0}, {2079, 36_926, 40_019, 3, 3}] do
        plan = PathData.holdout(mission)
        assert Holdout.thieves?(plan)
        assert %{creature_id: ^item, carry: ^carry, places: [_, _, _], exits: exits, exit: nil} = plan.items
        assert length(exits) == outs
        assert Enum.any?(plan.items.thieves, &(&1 in for({c, _} <- hd(plan.waves).spawns, do: c)))

        for i <- 0..(Holdout.wave_count(plan) - 1), attackers = Holdout.attackers(plan, i) do
          for {_creature, {:any, points}} <- attackers, do: assert(length(points) == ins)
          drawn = for {_creature, point} <- Holdout.draw_points(attackers), do: point
          assert length(Enum.uniq(drawn)) == min(length(attackers), ins)
        end
      end

      # Their points are the client's rows, and the values those of the recordings.
      at = fn id -> {:ok, l} = BezgelorData.Store.get_world_location(id); {l.position0, l.position1, l.position2} end
      near? = fn {x, y, z}, id -> {a, b, c} = at.(id); Enum.max([abs(x - a), abs(y - b), abs(z - c)]) <= 0.01 end
      assert Enum.zip_with(PathData.holdout(2079).items.exits, 29_078..29_080, near?) == [true, true, true]
      assert Enum.zip_with(for(p <- PathData.holdout(1743).items.places, do: p.at), [24_768, 24_340, 24_769], near?) == [true, true, true]
      assert Enum.all?(Enum.zip_with(PathData.holdout(1572).burrows.places, 22_341..22_355, near?))
      assert Enum.map([1570, 1572], &Holdout.clear_pause_ms(PathData.holdout(&1))) == [1_600, 1_600]

      assert %{body_ms: 6_400, panel: %{text_id: 276_707, ms: 14_000}, beacon_goes?: true, stands: [_, _, _], waves: [_, _, %{late_ms: [0, 750, 750, 1_000]}]} =
               PathData.holdout(1743)

      assert %{burrows: %{hatch_ms: 10_000, creature_id: 30_053, cast: 29_362, flare_effect: 2_504}, beacon_goes?: false, body_ms: nil} = PathData.holdout(1572)

      # The other holdouts keep their waves: neither items nor burrows are known.
      others = for {mission, plan} <- all_holdouts(), Holdout.thieves?(plan) or Burrows.dug?(plan), do: mission
      assert Enum.sort(others) == [1570, 1572, 1743, 2079]
    end

    test "Burrowed Menace: burrows by the number of players, the boss alone in the last" do
      [exiles, dominion] = for mission <- [1570, 1572], do: PathData.holdout(mission)
      assert exiles.waves == dominion.waves
      count = fn plan, players -> for w <- 0..4, do: length(Burrows.inside(plan, w, players)) end
      # The two recordings: one player; and four, with 8 in the first wave and at least ten in the second (12 by the rule).
      assert count.(dominion, 1) == [2, 3, 3, 3, 1]
      assert Enum.take(count.(dominion, 4), 2) == [8, 12]
      assert Burrows.inside(dominion, 4, 4) == [44_497]
      # (never more than there are points)
      assert Enum.max(count.(dominion, 6)) == 15 and Enum.max(count.(exiles, 6)) == 10
      easy = [44_489, 44_491, 44_508, 44_509]
      for w <- 0..1, creature <- Burrows.inside(dominion, w, 5), do: assert(creature in easy)
    end

    test "attackers tagged in lower case, or by the second of two missions in one tag, come too" do
      sent = fn mission -> for %{spawns: spawns} <- PathData.holdout(mission).waves, {creature, _} <- spawns, do: creature end
      assert Enum.all?([22_324, 30_189, 37_579, 37_580, 37_585], &(&1 in sent.(683)))
      assert 37_283 in sent.(208) and 30_604 in sent.(893) and 36_937 in sent.(2079)
      assert 39_780 in sent.(2339) and 39_781 in sent.(2339)
      assert 13_498 in sent.(210) and 32_967 in sent.(1805)
    end

    test "Terrible Tremors and its twin send the same four waves, each from its own point, the Dracus last" do
      [exiles, dominion] = for mission <- [3177, 3224], do: PathData.holdout(mission)
      assert Enum.map(exiles.waves, & &1.spawns) == Enum.map(dominion.waves, & &1.spawns)
      assert exiles.boss == [53_386] and Holdout.boss_wave?(exiles, 3)

      for plan <- [exiles, dominion] do
        assert plan.grounds == %{unit: 53_547, mark: 57_841, mark_ms: 6_000}
        points = for w <- 0..3, do: Holdout.entrance(plan, w, plan.location.position)
        assert length(Enum.uniq(points)) == 4
      end
    end

    test "each of the client's points lies within the range the leash is built on" do
      for {mission, plan} <- all_holdouts(), %{one_of: points} <- plan.waves, {x, _, z} <- points do
        {px, _, pz} = plan.location.position
        away = :math.sqrt((x - px) ** 2 + (z - pz) ** 2) + Holdout.spawn_radius()
        assert away <= Holdout.spawn_range(), "holdout #{mission}: a point #{away} m from the beacon"
      end
    end

    test "only the holdouts nobody can play have a wave without an attacker" do
      # 2286 and 2287 (Halon Ring) have no beacon in the world, the others are the client's test maps.
      empty = for {mission, plan} <- all_holdouts(), Enum.any?(plan.waves, &(&1.spawns == [])), do: mission
      assert Enum.sort(empty) == [230, 231, 232, 435, 1274, 2286, 2287]
    end

    test "a Soldier's wave with no point comes in at a side of the beacon, each from another, on ground as high as it" do
      plan = PathData.holdout(256)
      place = {100.0, 5.0, 100.0}
      sides = for w <- 0..7, do: Holdout.entrance(plan, w, place)
      assert length(Enum.uniq(sides)) == 8
      for {x, _, z} <- sides, do: assert_in_delta(:math.sqrt((x - 100) ** 2 + (z - 100) ** 2), 20.0, 0.01)

      # A cliff east of the beacon: no wave comes in up there.
      cliff = fn x, _z -> if x > 100.5, do: 40.0, else: 5.0 end
      for w <- 0..7, {x, _, _} = Holdout.entrance(plan, w, place, 3, cliff), do: assert(x <= 97.0)
      # Nothing level anywhere: the wave's own side.
      assert Holdout.entrance(plan, 2, place, 3, fn _, _ -> 90.0 end) == Holdout.entrance(plan, 2, place)

      # 1606 (Wilderrun): no side is level. East is 9 m up in its middle and rises on, north 8 m and flat: an attacker is
      # only put on the ground within 10 m of the beacon's height, so the wave comes in where each of them has it.
      slope = fn x, z ->
        cond do
          z > 116.0 -> 13.0
          x > 116.0 -> 14.0 + (x - 120.0)
          true -> 40.0
        end
      end

      assert {x, _, z} = Holdout.entrance(plan, 0, place, 4, slope)
      assert {round(x), round(z)} == {100, 120}
    end

    test "the pause after a wave is the measured one where a recording shows it, else 3 s" do
      assert for(m <- [156, 1623, 1743, 3177], do: Holdout.clear_pause_ms(PathData.holdout(m))) == [4_500, 2_000, 2_600, 3_000]
    end

    test "before the first wave the window counts the whole event's time (no wave, as a quest's)" do
      plan = PathData.holdout(156)
      running = %{plan: plan, participants: MapSet.new([7]), wave: 0, mode: :initial_delay, started_at: 0, next_wave_at: 7_000, done: false}
      ctx = BezgelorWorld.Script.Context.new(%{zone_id: 51, instance_id: 0}, {:path_holdout, 156}, nil, running, %{beacon: 99}, %{}, 2_000)

      assert [{:packet, 7, %{wave_index: 0xFFFFFFFF, mode: 2}}] = BezgelorWorld.Scripts.PathHoldout.on_signal({:join, 7}, nil, ctx)
    end

    test "before the first wave of a Soldier's thieves the window has no clock: the whole delay is sent as run (1743)" do
      plan = PathData.holdout(1743)
      s = %{plan: plan, mission: 1743, participants: MapSet.new([7]), helpers: MapSet.new(), thefts: %{}, wave: 0, mode: :initial_delay, started_at: 0, next_wave_at: 7_500, done: false}
      ctx = BezgelorWorld.Script.Context.new(%{zone_id: 22, instance_id: 0}, {:path_holdout, 1743}, nil, s, %{beacon: 99}, %{}, 100)
      assert [{:packet, 7, %{delay_time: delay, mode: 2}}] = BezgelorWorld.Scripts.PathHoldout.on_signal({:join, 7}, nil, ctx)
      assert delay == Holdout.initial_delay_ms(plan)
    end

    test "waves appear on a ring around the holdout" do
      for {x, _y, z} <- Holdout.positions({100.0, 5.0, 100.0}, 1, 4) do
        assert_in_delta :math.sqrt((x - 100) * (x - 100) + (z - 100) * (z - 100)), 20.0, 0.01
      end
    end

    # Their creatures are tagged "m430", "m432", ... in lower case, which was not read
    # (reports 382, 482, 572 among others); 2513's are designed.
    test "the holdouts that had no creatures have attackers in every wave" do
      for mission <- [430, 432, 663, 666, 806, 2513] do
        plan = PathData.holdout(mission)

        for wave <- 0..(Holdout.wave_count(plan) - 1) do
          assert Holdout.wave_creatures(plan, wave) != [], "holdout #{mission} wave #{wave} is empty"
        end
      end

      assert 16_913 in Holdout.wave_creatures(PathData.holdout(432), 2)
      # Defend the XAS Fuel Supply defends its fuel tank, which never attacks.
      assert PathData.holdout(430).defend == [16_908]
      # Death from Below!'s drill is no foe.
      refute 22_414 in Holdout.wave_creatures(PathData.holdout(663), 0)
    end

    # The East Wall's only upper-case creature is the Exile militia beside the player; the
    # attackers are tagged "m662" (report 572).
    test "The East Wall sends the Dominion assault, not the militia" do
      plan = PathData.holdout(662)
      creatures = Enum.flat_map(0..2, &Holdout.wave_creatures(plan, &1))
      assert 19_223 in creatures
      refute 18_960 in creatures or 21_050 in creatures
    end

    test "every starter holdout has a plan" do
      for episode <- [8, 226, 40, 256, 13, 253, 233, 15],
          m <-
            PathData.episode_missions(episode, nil) ++
              PathData.episode_missions(episode, 167) ++ PathData.episode_missions(episode, 166),
          m.pathMissionTypeEnum == 0,
          uniq: true do
        plan = PathData.holdout(m.id)
        assert plan, "holdout #{m.id} has no plan"
        assert Holdout.wave_count(plan) > 0
      end
    end
  end

  describe "Soldier beacons and SWAT tools" do
    test "every non-holdout Soldier mission's beacon leads to it; SWAT 3181 has the EMP-athizer" do
      assert PathData.soldier_mission_for_beacon(53_559) == 3181
      assert %{type: 7, beacons: [53_559], spell: 58_012} = PathData.soldier_mission(3181)
      # A holdout beacon is not a "soldier mission" beacon (Scripts.PathHoldout has those).
      assert PathData.soldier_mission_for_beacon(12_508) == nil
      # Assassinate / Demolition / Rescue have beacons too.
      assert PathData.soldier_mission_for_beacon(18_988) == 669
    end

    test "start sets the started flag only; only SWAT missions have a tool" do
      progress = Missions.new(row(3181))
      refute Missions.started?(progress)
      started = Missions.advance(progress, row(3181), :start)
      assert Missions.started?(started)
      assert %{objective_flags: 0, completed: false} = started
      assert Missions.tool_spell(row(3181)) == 58_012
      assert Missions.tool_spell(row(716)) == 28_097
      # Demolition 665's tagged spell is the explosion, not a tool
      assert Missions.tool_spell(row(665)) == nil
    end

    test "the tool of a SWAT mission is the spell with the name of the mission's virtual item, where one of its spells has it" do
      # "SWAT: Eyes and Ears Everywhere" (2424, Illium, #2444): its item is the "WE-75 Mark II" (VirtualItem 933), and so
      # is 42385; 42373 "Spied Upon" is what counts, not what the Soldier throws.
      assert %{spell: 42_385, other_spells: [42_373], provenance: "derived"} =
               PathData.soldier_mission(2424)

      assert Missions.tool_spell(row(2424)) == 42_385

      named =
        for %{pathTypeEnum: 0, pathMissionTypeEnum: 7} = mission <-
              BezgelorData.Store.list(:path_missions),
            %{spell: tool, other_spells: others} when is_integer(tool) <- [
              PathData.soldier_mission(mission.id)
            ],
            item = item_name(PathData.target(mission).virtualItemIdDisplay),
            Enum.any?([tool | others], &(spell_name(&1) == item)),
            do: {mission.id, spell_name(tool), item}

      assert length(named) > 20

      for {mission, tool, item} <- named,
          do: assert(tool == item, "#{mission}: #{tool}, not #{item}")
    end

    test "a mission one of its own spells increments is counted by its tool, one without a target by its tool's uses, the rest by kills" do
      # Spell4 42373 has the client's effect 119 (PathMissionIncrement) for mission 2424. The only other row with it is
      # 47614 for 3085, which a proc of that mission's shield starts, not the tool as it lands: 3085 counts kills.
      assert {:tool, %{creature2Id: 41_146, count: 5}} = Missions.driver(row(2424))

      by_tool =
        for %{pathTypeEnum: 0, pathMissionTypeEnum: 7} = mission <-
              BezgelorData.Store.list(:path_missions),
            not match?({:kill, _}, Missions.driver(mission)),
            do: mission.id

      # (3256's row names neither a creature nor a group: it counts the uses of its stimpack)
      assert Enum.sort(by_tool) == [2424, 3256]
      assert {:use, %{count: 10}} = Missions.driver(row(3256))
      assert Missions.tool_spell(row(3256)) == 63_262

      # The tool holds the unit it lands on with one row, and the client lets it be aimed at that unit alone.
      assert [%{targetFlags: 2, durationTime: 60_000}] =
               for(
                 row <- BezgelorData.Store.get_spell4_effects(42_385),
                 row.effectType == 17,
                 do: row
               )

      assert BezgelorWorld.Spell.CastGroups.groups()[42_385] == 5282
      assert PathData.target_group_creatures(5282) == [41_146]
    end

    test "a beacon mission waits for its beacon; holdouts and other paths don't" do
      progress = Missions.new(row(3181))
      assert Missions.awaits_beacon?(row(3181), progress)
      refute Missions.awaits_beacon?(row(3181), Missions.advance(progress, row(3181), :start))
      refute Missions.awaits_beacon?(row(156), Missions.new(row(156)))
      refute Missions.awaits_beacon?(row(35), Missions.new(row(35)))
    end
  end

  describe "Explorer" do
    test "a vista's node, reached within its radius" do
      vista = row(35)
      assert [{0, %{position: {x, y, z}, radius: r}}] = Explorer.nodes(vista)
      assert Explorer.reached(vista, Missions.new(vista), {x + r + 5, y, z}) == [0]
      assert Explorer.reached(vista, Missions.new(vista), {x + r + 40, y, z}) == []
      done = %{Missions.new(vista) | objective_flags: 1}
      assert Explorer.reached(vista, done, {x, y, z}) == []
    end

    test "a node waits for the client's report, but for those the player may not get near enough to" do
      on_arrival = fn mission ->
        for {i, node} <- Explorer.nodes(row(mission)), Explorer.on_arrival?(node), do: i
      end

      # Everstar Grove, a vista on open ground of the Northern Wilds, the sixteen places of an area of Galeras, and
      # "Cutting Through the Fog" of Levian Bay.
      for mission <- [1528, 158, 846, 1264], do: assert(on_arrival.(mission) == [])

      # The two vistas of the Northern Wilds behind rocks that players fall through.
      for mission <- [35, 36], do: assert(on_arrival.(mission) == [0])

      # Two of the twelve places of an area; three vistas and a cache with a press within less than 1 unit.
      assert on_arrival.(1872) == [6, 7]
      for vista <- [812, 813, 1340], do: assert(on_arrival.(vista) == [0])

      assert [29_484] =
               for({i, node} <- Explorer.nodes(row(2123)), i in on_arrival.(2123), do: node.id)
    end

    test "every place that counts on arrival belongs to a mission" do
      places =
        for mission <- BezgelorData.Store.list(:path_missions),
            mission.pathMissionTypeEnum in Explorer.node_types(),
            {_, node} <- Explorer.nodes(mission),
            uniq: true,
            do: {node.id, Explorer.on_arrival?(node)}

      assert length(places) == 463
      assert Enum.count(places, fn {_, on_arrival} -> on_arrival end) == 46
    end

    test "cartography is the zone map its objectId names, and every such map but Halon Ring's has hex groups" do
      cartography =
        for m <- BezgelorData.Store.list(:path_missions),
            m.pathMissionTypeEnum == Explorer.explore_zone_type(),
            do: m

      assert length(cartography) == 20
      assert Explorer.map_zone(row(1254)) == 1

      for m <- cartography do
        assert Explorer.map_zone(m) == m.objectId
        assert %{} = BezgelorData.Lore.map_zone(m.objectId),
               "mission #{m.id}: no MapZone #{m.objectId}"
      end

      # Halon Ring (2414, MapZone 48) has none: the client's tracker reads 0% there, and entering its subzone completes it.
      no_groups =
        for m <- cartography, BezgelorData.Lore.hex_groups(Explorer.map_zone(m)) == %{}, do: m.id

      assert no_groups == [2414]
    end

    test "scavenger hunt clues and kinds" do
      hunt = row(700)
      clues = Explorer.clues(hunt)
      assert length(clues) == 3

      assert Enum.all?(clues, fn {_, clue} ->
               Explorer.clue_kind(clue) in [:activate, :kill, :dig]
             end)
    end

    # The client shows the dig button within the place's own radius, in three dimensions (WildStar64.exe 0x140571c60).
    test "a dig counts wherever the client offers the button" do
      sites =
        for m <- BezgelorData.Store.list(:path_missions),
            m.pathMissionTypeEnum == Explorer.hunt_type(),
            {_, clue} <- Explorer.clues(m),
            Explorer.clue_kind(clue) == :dig,
            {:ok, wl} <- [BezgelorData.Store.get(:world_locations, clue.worldLocation2IdMiniMap)],
            do: {clue.id, Explorer.dig_site(clue), {wl.position0, wl.position1, wl.position2}, wl.radius}

      assert length(sites) > 60

      for {id, site, {x, y, z}, r} <- sites do
        assert Explorer.at_dig?(site, {x + 0.98 * r, y, z}), "clue #{id}, #{r} units: beside the edge"
        assert Explorer.at_dig?(site, {x, y + 0.98 * r, z}), "clue #{id}, #{r} units: above"
        assert Explorer.at_dig?(site, {x, y, z - 0.98 * r}), "clue #{id}, #{r} units: beside the edge"

        out = site.radius + 11
        refute Explorer.at_dig?(site, {x + out, y, z}), "clue #{id}: outside"
        refute Explorer.at_dig?(site, {x, y - out, z}), "clue #{id}: far below"
      end
    end
  end

  describe "Scientist" do
    test "a scan is worth 20%, checklist kinds a bit each" do
      scan = row(160)
      assert Scientist.scan_step(scan, Missions.new(scan), 15_888) == {:add, 20}
      assert Scientist.scan_step(scan, Missions.new(scan), 1) == nil
      assert Scientist.scan_buff(scan) == 26_247

      checklist = row(1365)
      [target | _] = Scientist.targets(checklist)
      p = %{Missions.new(checklist) | objective_flags: 0b1}
      assert Scientist.scan_step(checklist, p, target) == {:bit, 1}
    end

    test "Moodie Mojo (1725) counts a Darkloam Totem scan, not a Moodie drum, mask or corpse" do
      mojo = row(1725)
      assert Scientist.scan_step(mojo, Missions.new(mojo), 31_161) == {:add, 20}

      for moodie <- [30_671, 30_808, 30_992, 31_017, 73_092, 73_093] do
        assert Scientist.scan_step(mojo, Missions.new(mojo), moodie) == nil, "creature #{moodie}"
      end
    end

    test "datacube discovery counts the zone's datacubes held by creatures" do
      cubes = Scientist.zone_datacubes(6)
      assert length(cubes) == 15
      {creature, cube} = Enum.find(PathData.datacube_creatures(), fn {_c, d} -> d in cubes end)
      assert Scientist.datacube_step(row(2136), creature, MapSet.new()) == {:count, 1, 15}
      # Read again it is counted once; the others count whenever they were read, and none of another zone does.
      assert Scientist.datacube_step(row(2136), creature, MapSet.new([cube])) == {:count, 1, 15}
      [one, two | _] = cubes -- [cube]

      assert Scientist.datacube_step(row(2136), creature, MapSet.new([one, two, 999_999])) ==
               {:count, 3, 15}
    end

    test "a count that is known as a whole: kept when it is less, finished when it is all" do
      new = Missions.new(row(2136))
      assert Missions.advance(new, row(2136), {:count, 0, 15}) == new
      three = Missions.advance(new, row(2136), {:count, 3, 15})
      assert %{objective_flags: 3, completed: false} = three
      assert Missions.started?(three)
      assert Missions.advance(three, row(2136), {:count, 2, 15}) == three

      assert %{objective_flags: 15, completed: true} =
               Missions.advance(three, row(2136), {:count, 15, 15})
    end

    # Whitevale (3103), Farside (2241) and the Southern Grimvault (2470) have datacubes of each faction. A ZoneCompletion
    # row says how many each has there: what the client's own count reads (0x1404a85e0). A datacube that stands nowhere
    # here is not asked for: one each of Whitevale's and the Grimvault's Dominion ones, and one of Blighthaven (3212).
    test "datacube discovery counts the datacubes of the player's own faction" do
      {exile, dominion} = {167, 166}

      for {id, all, exiles, dominions} <- [
            {3103, 30, 23, 23},
            {2241, 19, 15, 15},
            {2470, 8, 7, 6},
            {1936, 14, 14, 14},
            {3212, 6, 6, 6}
          ] do
        counts = for f <- [nil, exile, dominion], do: Missions.needed_for(row(id), f)
        assert {id, counts} == {id, [all, exiles, dominions]}
      end

      cubes = &MapSet.new(Scientist.zone_datacubes(row(3103).objectId, &1))
      [other | _] = MapSet.to_list(MapSet.difference(cubes.(dominion), cubes.(exile)))
      {creature, _} = Enum.find(PathData.datacube_creatures(), fn {_c, d} -> d == other end)
      assert Scientist.datacube_step(row(3103), creature, MapSet.new(), exile) == nil

      assert Scientist.datacube_step(row(3103), creature, MapSet.new(), dominion) ==
               {:count, 1, 23}
    end
  end

  describe "Settler" do
    test "Northern Wilds hub: costs in Salvaged Machine Parts, one bundle, more bundles" do
      group = PathData.row(:improvement_group, 11)
      hub = PathData.row(:settler_hub, 46)
      improvement = Settler.tier(group, 0)
      assert Settler.costs(hub, improvement) == [{14_400, 5}]
      assert Settler.contribution(group, 0) == 1
      assert PathData.resource_node(14_400) == 25_492

      first = Settler.built(nil, group, 0, 1_000, "Tester")
      assert %{bundles: 1, expires_at: 301_000, owners: ["Tester"]} = first
      second = Settler.built(first, group, 0, 2_000, "Other")
      assert second.bundles == 2 and second.expires_at == 601_000
      assert second.owners == ["Other", "Tester"]
      assert Settler.tier(group, 3) == nil
    end

    # The depot window's sum (WildStar64.exe 0x140684a40): the chosen tier and the lower ones above
    # the standing one. Items 14411, 14410, 14409: tiers of group 552 cost 8/6/0, 9/6/1, 10/6/2.
    test "a tier costs itself and every lower tier that does not stand" do
      group = PathData.row(:improvement_group, 552)
      hub = PathData.row(:settler_hub, group.pathSettlerHubId)

      for {tier, standing, cost} <- [
            {0, nil, [{14_411, 8}, {14_410, 6}]},
            {1, nil, [{14_411, 17}, {14_410, 12}, {14_409, 1}]},
            {2, nil, [{14_411, 27}, {14_410, 18}, {14_409, 3}]},
            {1, 0, [{14_411, 9}, {14_410, 6}, {14_409, 1}]},
            {2, 0, [{14_411, 19}, {14_410, 12}, {14_409, 3}]},
            {2, 1, [{14_411, 10}, {14_410, 6}, {14_409, 2}]},
            # The standing tier again, and a lower one: that tier alone.
            {2, 2, [{14_411, 10}, {14_410, 6}, {14_409, 2}]},
            {0, 2, [{14_411, 8}, {14_410, 6}]}
          ] do
        assert Settler.price(hub, group, tier, standing) == cost,
               "#{tier} over #{inspect(standing)}"
      end
    end

    # countRecontributionResource00-02 holds for every tier of the sum: 17/4/3 for 14/3/2 in group
    # 1361's first tier, and nothing at all for group 2215.
    test "the second price of a hub that is done is the client's other column, summed the same way" do
      price = fn group_id, tier, standing, set ->
        group = PathData.row(:improvement_group, group_id)
        hub = PathData.row(:settler_hub, group.pathSettlerHubId)
        for {_item, n} <- Settler.price(hub, group, tier, standing, set), do: n
      end

      assert price.(1361, 1, nil, :first) == [30, 7, 4]
      assert price.(1361, 1, nil, :again) == [33, 8, 5]
      assert price.(1361, 1, 0, :again) == [16, 4, 2]
      assert price.(2215, 1, nil, :first) == [46, 10, 2]
      assert price.(2215, 1, nil, :again) == []
    end

    # Issue #3080: the three bars of the Expansion mission's window. Tempest Refuge (hub 21): at most
    # 39 economy, 49 security, 49 quality of life, and a mission of 137.
    test "a contribution fills its own avenue up to the hub's maximum, and the mission by as much" do
      hub = PathData.row(:settler_hub, 21)
      mission = row(334)
      assert Settler.avenue_maxima(hub) == {39, 49, 49}

      p = Missions.new(mission)
      assert Settler.avenues(p, hub) == {0, 0, 0}

      p = Missions.advance(p, mission, {:contribute, 1, 22})
      assert Settler.avenues(p, hub) == {0, 22, 0}
      p = Missions.advance(p, mission, {:contribute, 0, 18})
      p = Missions.advance(p, mission, {:contribute, 2, 20})
      assert Settler.avenues(p, hub) == {18, 22, 20}
      assert p.objective_flags == 60

      # 21 of these 32 points fill the bar; the rest, and the whole of the next build, count for nothing.
      p = Missions.advance(p, mission, {:contribute, 0, 32})
      assert Settler.avenues(p, hub) == {39, 22, 20}
      assert p.objective_flags == 81
      p = Missions.advance(p, mission, {:contribute, 0, 32})
      assert Settler.avenues(p, hub) == {39, 22, 20}
      assert %{objective_flags: 81, completed: false} = p

      # A build that adds nothing says so; one that adds a part of its points does not.
      assert Settler.full_avenue_line(p, hub, 0, 18) =~ "Economy bar"
      assert Settler.full_avenue_line(p, hub, 1, 200) == nil

      # What the client reads of the state is still "started" and nothing else, and the rest fits a bigint.
      assert band(p.state_flags, 0xFFFF_FFFF) == 1
      assert p.state_flags < bsl(1, 62)

      # The mission is done with the last bar, not before.
      p = Missions.advance(p, mission, {:contribute, 1, 30})
      assert %{objective_flags: 108, completed: false} = p
      p = Missions.advance(p, mission, {:contribute, 2, 28})
      assert %{objective_flags: 136, completed: false} = p
      p = Missions.advance(p, mission, {:contribute, 2, 20})
      assert %{objective_flags: 137, completed: true} = p
      assert Settler.avenues(p, hub) == {39, 49, 49}
    end

    # A full bar stops counting, so a mission needs every bar: at each hub, what can be built at the depots
    # that stand in the world must fill them all, at the first tier (building one again counts too).
    test "every hub with a depot in the world: what can be built there does the mission" do
      placed = placed_creatures()

      {open, closed} =
        Enum.split_with(hubs_with_missions(), fn hub -> buildable(hub, placed) != [] end)

      # Arcterra (317 to 320), Halon Ring and the others: no depot of theirs is in the spawn data.
      assert closed |> Enum.map(& &1.id) |> Enum.sort() ==
               [104, 106, 180, 238, 239, 312, 317, 318, 319, 320]

      for hub <- open, [mission | _] = PathData.hub_missions(hub.id) do
        groups = buildable(hub, placed)

        done =
          Enum.reduce(1..10, Missions.new(mission), fn _, p ->
            Enum.reduce(groups, p, fn g, p ->
              step = {:contribute, g.settlerAvenueTypeEnum, Settler.contribution(g, 0)}
              Missions.advance(p, mission, step)
            end)
          end)

        assert done.completed, "hub #{hub.id}: #{done.objective_flags} of #{hub.missionCount}"
      end
    end

    # A hub's improvements whose depot stands in the world.
    defp buildable(hub, placed) do
      for g <- PathData.improvement_groups(hub.id),
          Settler.tier(g, 0),
          MapSet.member?(placed, g.creature2IdDepot),
          do: g
    end

    # Every creature the zones spawn, in the worlds that have hubs.
    defp placed_creatures do
      for world <- [22, 51, 426, 870, 990, 1061, 1387, 1421],
          {creature_id, spawns} <- BezgelorWorld.DayOne.Knowledge.spawns(world),
          Enum.any?(spawns, & &1.live),
          into: MapSet.new(),
          do: creature_id
    end

    # Its one improvement belongs to an avenue without a bar: it counts whole, so the mission is not stuck.
    test "hub 180 counts its only improvement, which has no bar" do
      hub = PathData.row(:settler_hub, 180)
      [mission | _] = PathData.hub_missions(180)
      assert Settler.avenue_maxima(hub) == {0, 0, 50}
      groups = PathData.improvement_groups(180)
      assert Enum.all?(groups, &(&1.settlerAvenueTypeEnum == 0))
      p = Missions.advance(Missions.new(mission), mission, {:contribute, 0, 5})
      assert p.objective_flags == 5
      assert Settler.avenues(p, hub) == {0, 0, 0}
    end

    test "progress saved before the avenues were kept starts them at 0; a done mission has them full" do
      hub = PathData.row(:settler_hub, 21)
      mission = row(334)
      old = %{Missions.new(mission) | objective_flags: 100, state_flags: 1}

      assert Settler.avenues(old, hub) == {0, 0, 0}
      p = Missions.advance(old, mission, {:contribute, 1, 22})
      assert Settler.avenues(p, hub) == {0, 22, 0}
      assert p.objective_flags == 122
      assert Settler.avenues(%{old | completed: true}, hub) == {39, 49, 49}
      assert Settler.avenues(Missions.complete(old, mission), hub) == {39, 49, 49}
    end

    test "every hub: a build of any tier adds to its avenue, no bar falls, and all are full when the mission is done" do
      for hub <- hubs_with_missions(),
          [mission | _] = PathData.hub_missions(hub.id),
          groups = PathData.improvement_groups(hub.id),
          groups != [] do
        builds =
          for g <- groups,
              tier <- 0..3,
              Settler.tier(g, tier),
              do: {g.settlerAvenueTypeEnum, Settler.contribution(g, tier)}

        Enum.reduce(builds, Missions.new(mission), fn {avenue, n}, p ->
          before = Settler.avenues(p, hub)
          next = Missions.advance(p, mission, {:contribute, avenue, n})
          now = Settler.avenues(next, hub)
          assert avenue in 0..2 and elem(now, avenue) <= elem(Settler.avenue_maxima(hub), avenue)

          for i <- 0..2,
              do: assert(elem(now, i) >= elem(before, i), "hub #{hub.id}: avenue #{i} fell")

          next
        end)

        done = Missions.complete(Missions.new(mission), mission)
        assert Settler.avenues(done, hub) == Settler.avenue_maxima(hub)
      end
    end

    # In 53 of the 68 hubs with a mission its count is the sum of the three maxima. Of the others 13 have
    # no maximum at all (the window draws no bar, only the count); 13 and 180 are odd rows.
    test "the hubs whose mission isn't the sum of their bars" do
      sums =
        for hub <- hubs_with_missions(),
            do: {hub.id, Tuple.sum(Settler.avenue_maxima(hub)), hub.missionCount}

      assert length(sums) == 68
      odd = for {id, sum, count} <- sums, sum != count, do: {id, sum}

      assert Enum.sort(for {id, 0} <- odd, do: id) ==
               [46, 47, 48, 102, 104, 106, 116, 128, 130, 153, 154, 155, 312]

      assert Enum.sort(for {id, sum} <- odd, sum > 0, do: {id, sum}) == [{13, 86}, {180, 50}]
    end

    defp hubs_with_missions,
      do:
        for(
          hub <- BezgelorData.Store.list(:path_settler_hubs),
          PathData.hub_missions(hub.id) != [],
          do: hub
        )

    test "civil service tasks at a depot, public safety quests" do
      mayor = row(2121)

      [{x, y, z} | _] =
        for t <- [17_638],
            {:ok, wl} <- [BezgelorData.Store.get(:world_locations, t)],
            do: {wl.position0, wl.position1, wl.position2}

      assert 0 in Settler.mayor_bits(mayor, {x, y, z})
      assert Settler.mayor_bits(mayor, {x + 100, y, z}) == []

      assert Settler.sheriff_bit(row(2120), 3889) == 0
      assert Settler.sheriff_bit(row(2120), 1) == nil
    end

    test "a hub spawns nodes for every resource item with a known resource creature" do
      hub = PathData.row(:settler_hub, 21)
      assert Settler.resource_items(hub) == [14_404, 14_403]
      assert Settler.node_items(hub) == [14_404, 14_403]
      assert is_integer(PathData.resource_node(14_404))
      assert is_integer(PathData.resource_node(14_403))
    end

    test "a hub without resource places rings its depots" do
      hub = PathData.row(:settler_hub, 116)
      places = Settler.node_places(hub, %{26_351 => [{0.0, 0.0, 0.0}]})
      assert length(places) == 6
      assert Enum.all?(places, fn {x, _, z} -> abs(:math.sqrt(x * x + z * z) - 35.0) < 0.01 end)
    end

    test "ring nodes stand on the terrain, not at the depot's height" do
      hub = PathData.row(:settler_hub, 116)
      depot = {0.0, -977.0, 0.0}
      # a slope: the ground rises 4 m east of the depot
      slope = fn x, _z -> -977.0 + x / 35.0 * 4.0 end
      places = Settler.node_places(hub, %{26_351 => [depot]}, slope)
      assert length(places) == 6
      assert Enum.all?(places, fn {x, y, _z} -> abs(y - slope.(x, 0)) < 1.0e-9 end)
      assert Enum.any?(places, fn {_x, y, _z} -> abs(y - -977.0) > 3.0 end)
    end

    test "a ring keeps the depot's height where the terrain is missing or far above it (a depot inside a structure)" do
      hub = PathData.row(:settler_hub, 128)
      depot = {0.0, -1326.0, 0.0}

      for height_fun <- [fn _, _ -> nil end, fn _, _ -> -1067.8 end] do
        places = Settler.node_places(hub, %{26_502 => [depot]}, height_fun)
        assert length(places) == 6
        assert Enum.all?(places, fn {_x, y, _z} -> y == -1326.0 end)
      end
    end

    test "a project's resources and depot" do
      assert %{depot: 35_818, count: 30, resources: [{0, [35_819], 39_524, 1}]} =
               Settler.project(row(1980))
    end
  end

  test "bits helper" do
    assert Missions.bit?(%{objective_flags: bsl(1, 3)}, 3)
    refute Missions.bit?(%{objective_flags: 0}, 0)
  end

  defp all_holdouts do
    for row <- BezgelorData.Store.list(:path_missions), plan = PathData.holdout(row.id), do: {row.id, plan}
  end

  # The faction of the players who can have the mission (pathMissionFactionEnum: 1 Exile, 2 Dominion, 0 both).
  defp players_of(mission) do
    case Enum.find(BezgelorData.Store.list(:path_missions), &(&1.id == mission)).pathMissionFactionEnum do
      1 -> [167]
      2 -> [166]
      _ -> [166, 167]
    end
  end

  defp cannot_be_killed(creature, faction, plan) do
    {:ok, row} = BezgelorData.Store.get_creature_full(creature)
    player = %{type: :player, faction: faction, reputation: %{}}
    own = plan.factions[creature] || BezgelorWorld.CreatureProperties.faction(creature)
    unit = %{type: :creature, faction: own, creature_id: creature}

    cond do
      row.creature2DifficultyId == 0 -> :no_difficulty
      row.creature2ArcheTypeId == 29 -> :an_object
      not BezgelorWorld.Faction.units_hostile?(player, unit) -> :friendly
      # (the client asks the relationship rows alone, not what a holdout sends)
      BezgelorWorld.Faction.at_peace?(faction, %{}, %{unit | creature_id: nil}) -> :friendly_in_the_client
      true -> nil
    end
  end
end
