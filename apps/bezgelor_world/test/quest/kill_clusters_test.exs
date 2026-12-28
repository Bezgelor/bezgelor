defmodule BezgelorWorld.Quest.KillClustersTest do
  @moduledoc """
  Kill cluster steps (QuestObjectiveType 15): done with the last unit of the cluster, which comes back as one
  (`BezgelorWorld.Quest.KillClusters`, `BezgelorWorld.Zone.KillClusters`; GitHub #3322). In a recording of "Kill the
  Double Agent" (5080) the step stays open as Agent Zero falls and is done as Agent Lazilo does 1.7 s later.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Foes, Info, KillClusters, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone
  alias BezgelorWorld.Zone.{Creatures, PlayerQuests}

  @lazilo 20_305
  @zero 20_306

  # quest => {index of its cluster step, the units of the cluster, the world they stand in}
  @clusters %{
    # Defeat both the Damaged Eldan Augmentor and Professor Digstone
    4851 => {1, [19_333, 23_420], 51},
    # Kill Inventor Migo and Inventor Mogi
    4961 => {1, [17_532, 20_230], 51},
    5080 => {1, [@lazilo, @zero], 51},
    # Kill First Mate Darugna and Blackbeak
    5578 => {3, [24_100, 24_106], 51},
    # Kill the (three) Ulgar Brewsisters
    7908 => {0, [38_117, 38_125, 40_502], 22},
    # Kill Gorash and Borash
    8181 => {0, [41_565, 41_572], 51}
  }

  defp objective(quest, index) do
    {:ok, info} = Info.get(quest)
    Enum.at(info.objectives, index)
  end

  defp info(quest, index) do
    {:ok, %{objectives: all}} = Info.get(quest)
    done = for {_o, i} <- Enum.with_index(all), do: if(i < index, do: 1, else: 0)

    %{
      character: %{id: 0, faction_id: 167, level: 50},
      quests: QuestLog.new([%{id: quest, state: 1, flags: 2, objectives: done, reset: nil}])
    }
  end

  defp progress(%{quests: log}, quest, index), do: Enum.at(log.quests[quest].objectives, index)

  test "the units of every titled quest's cluster of more than one" do
    for {quest, {index, units, _world}} <- @clusters do
      o = objective(quest, index)
      assert KillClusters.step?(o), "#{quest}"
      assert Enum.sort(KillClusters.units(o)) == units, "#{quest}"
      for unit <- units, do: assert(Enum.sort(KillClusters.mates(unit)) == units -- [unit])
    end
  end

  test "8908: Lord Venator alone, whom the text names, not the thugs of the group" do
    o = Enum.find(elem(Info.get(5922), 1).objectives, &(&1.id == 8908))
    assert KillClusters.units(o) == [26_124]
    assert KillClusters.mates(26_124) == []
    refute ObjectiveRules.matches?(o, {:kill, 33_577}, Relations.target_groups(33_577))
  end

  test "`data` is no creature: a Creature2 of its number does not count" do
    # 7396: 17173 is a Thundercall Channeler; 15167: 42286 is a Blue Holovind of the Darkspur Casino
    for {quest, index, creature} <- [{4961, 1, 17_173}, {8181, 0, 42_286}] do
      o = objective(quest, index)
      assert o.data == creature
      refute ObjectiveRules.matches?(o, {:kill, creature}, Relations.target_groups(creature))
    end
  end

  test "every unit of a cluster is in the world, with a respawn: the step can be done" do
    defs =
      Map.new([22, 51], fn world ->
        {:ok, defs, _} = Creatures.world_spawn_defs(world)
        {world, defs}
      end)

    for {quest, {_, units, world}} <- @clusters, unit <- units do
      found = Enum.filter(defs[world], &(&1.creature_id == unit))
      assert found != [], "#{quest}: #{unit} is not in world #{world}"
      assert Enum.all?(found, &((&1[:respawn_time_ms] || 0) > 0)), "#{quest}: #{unit}"
    end

    # the units their cluster numbers had put there
    refute Enum.any?(defs[51], &(&1.creature_id == 42_286))
    refute Enum.any?(defs[51], &(&1.creature_id == 17_173 and &1[:quest_id] == 4961))
  end

  test "a kill counts when none of the others lives" do
    for {quest, {index, [first | others] = units, _}} <- @clusters do
      info = info(quest, index)
      {same, _} = PlayerQuests.creature_killed(info, first, nil, others)
      assert progress(same, quest, index) == 0, "#{quest}"

      last = List.last(units)
      {done, _} = PlayerQuests.creature_killed(info, last, nil, [])
      assert progress(done, quest, index) == 1, "#{quest}"
    end
  end

  test "a kill of a creature in no cluster is not touched" do
    assert KillClusters.mates(13_526) == []
    refute KillClusters.unfinished?(objective(3834, 2), 13_526, [13_527])
  end

  test "Quest.Foes reads the cluster's units as the step's targets" do
    assert Enum.sort(Foes.targets(objective(5080, 1))) == [@lazilo, @zero]
  end

  describe "in a zone" do
    setup do
      {:ok, defs, _} = Creatures.world_spawn_defs(51)
      two = Enum.filter(defs, &(&1.creature_id in [@lazilo, @zero]))
      {2, cs} = Creatures.load_spawns(Creatures.new(51), spawns: two)
      guids = Map.new(cs.creatures, fn {guid, c} -> {c.entity.creature_id, guid} end)
      {:ok, state: %{zone_creatures: cs}, lazilo: guids[@lazilo], zero: guids[@zero]}
    end

    defp kill(state, guid) do
      hp = state.zone_creatures.creatures[guid].entity.max_health

      {{:ok, :killed, _}, cs} =
        Creatures.damage(
          state.zone_creatures,
          guid,
          1,
          10 * hp,
          System.monotonic_time(:millisecond)
        )

      %{state | zone_creatures: cs}
    end

    defp put_ai(state, guid, change),
      do: %{
        state
        | zone_creatures:
            Creatures.update(state.zone_creatures, guid, &%{&1 | ai: Map.merge(&1.ai, change)})
      }

    defp left(state, guid),
      do: Process.read_timer(state.zone_creatures.creatures[guid].respawn_timer)

    test "who of the cluster still stands", c do
      assert Zone.KillClusters.standing(c.state, c.zero, @zero) == [@lazilo]
      state = kill(c.state, c.lazilo)
      assert Zone.KillClusters.standing(state, c.zero, @zero) == []
    end

    # The unit's own timer, with `ms` left.
    defp due_in(state, guid, ms) do
      timer = Process.send_after(self(), :due, ms)

      %{
        state
        | zone_creatures:
            Creatures.update(state.zone_creatures, guid, &%{&1 | respawn_timer: timer})
      }
    end

    test "both come back 40 s after the last death", c do
      state = kill(c.state, c.zero)
      assert_in_delta left(state, c.zero), 40_000, 2_000
      state = state |> kill(c.lazilo) |> due_in(c.zero, 0)

      # Zero's timer runs out first: he waits for Lazilo's.
      state = Zone.KillClusters.hold_respawn(state, c.zero)
      assert_in_delta left(state, c.zero), left(state, c.lazilo), 50

      # Lazilo's runs out: Zero's has, or has at most a moment left, and holds him no longer.
      for ms <- [0, 30] do
        assert Zone.KillClusters.hold_respawn(due_in(state, c.zero, ms), c.lazilo) == nil
      end
    end

    test "a unit whose fight is over, on its way home, holds nobody; nor does one without a respawn",
         c do
      state = kill(c.state, c.zero)

      assert Zone.KillClusters.hold_respawn(put_ai(state, c.lazilo, %{state: :evade}), c.zero) ==
               nil

      state = kill(state, c.lazilo)

      gone = %{
        state
        | zone_creatures:
            Creatures.update(state.zone_creatures, c.lazilo, &%{&1 | respawn_timer: nil})
      }

      assert Zone.KillClusters.hold_respawn(gone, c.zero) == nil
    end

    test "a unit comes back turned as it was placed, whatever a script or its last fight turned it to",
         c do
      placed = c.state.zone_creatures.creatures[c.zero].entity.rotation

      turned =
        Creatures.update(
          c.state.zone_creatures,
          c.zero,
          &put_in(&1.entity.rotation, {2.5, 0.2, 0.0})
        )

      state = kill(%{c.state | zone_creatures: turned}, c.zero)
      back = Creatures.respawn(state.zone_creatures, c.zero).creatures[c.zero]
      assert back.entity.rotation == placed
    end

    test "one waits while the other fights, and comes back alone when nobody finished the fight",
         c do
      state = c.state |> kill(c.zero) |> put_ai(c.lazilo, %{state: :combat})
      held = Zone.KillClusters.hold_respawn(state, c.zero)
      assert left(held, c.zero) in 1..1_000

      assert Zone.KillClusters.hold_respawn(put_ai(state, c.lazilo, %{state: :idle}), c.zero) ==
               nil
    end
  end
end
