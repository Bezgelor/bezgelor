defmodule BezgelorWorld.Quest.HeartbreakerTest do
  @moduledoc """
  "Heartbreaker" (Quest2 7770, Wilderrun, both factions; GitHub #1400), on the world's own spawns: the Heart of Air (18078)
  comes from a jump into the Primal Air Anomaly (59392), not from its kill, as a recording of the live game shows it
  (https://www.youtube.com/watch?v=8EfoXXA_Xxg&t=584, 9:44 to 10:02). The hidden step 18079 follows, and the anomaly, whose
  visibility prerequisite 29124 is that this step is open, goes from that player's view.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The first load of world 22 on a loaded machine (`load_timeout`).
  @moduletag timeout: 300_000

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 7770
  @accepted 1
  @achieved 2
  @hidden_step 18_079
  @anomaly 59_392
  @anomaly_at {2793.068, -787.1232, -4991.037}
  @pyrolos 38_387
  @sklor 38_384
  @exile 167
  @dominion 166

  # On the client's map: the ground under the anomaly, the end of the bone finger that reaches up to it, and the top of a
  # player's jump from there (UnitProperty2 JumpHeight, 2.5 m).
  @ground {2793.0, -798.88, -4991.0}
  @finger {2793.11, -791.68, -4990.6}
  @jump {2793.11, -789.18, -4990.6}

  setup do
    zone =
      start_zone(
        world_id: 22,
        instance_id: 814_000 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts: nil
      )

    {:ok, zone: zone}
  end

  describe "the Heart of Air" do
    test "comes with the jump into the anomaly, not with standing under it", %{zone: zone} do
      for faction <- [@exile, @dominion] do
        id = player([0, 0, 0, 0])
        guid = come(zone, id, @ground, faction)

        step(zone, guid, @finger)
        assert hearts(id) == [0, 0, 0, 0], "a player on the finger has not touched the anomaly"

        step(zone, guid, @jump)

        assert eventually(fn -> match?([0, 0, 1, _], hearts(id)) end, 5_000),
               "the jump took no heart: #{inspect(hearts(id))}"

        step(zone, guid, @finger)
      end

      assert script_errors(zone) == []
    end

    test "counts for a player who flies through between two position updates", %{zone: zone} do
      id = player([0, 0, 0, 0])
      {x, y, z} = @anomaly_at
      guid = come(zone, id, {x - 7.0, y, z})
      step(zone, guid, {x + 7.0, y, z})

      assert eventually(fn -> match?([0, 0, 1, _], hearts(id)) end, 5_000)
    end

    test "is one player's: the anomaly bursts, then leaves that player's view alone", %{
      zone: zone
    } do
      [one, other] = for _ <- 1..2, do: player([0, 0, 0, 0])
      guid = come(zone, one, @finger)
      other_guid = come(zone, other, @finger)
      anomaly = anomaly(zone)
      refute anomaly in unseen(zone, guid)

      step(zone, guid, @jump)
      assert eventually(fn -> match?([0, 0, 1, _], hearts(one)) end, 5_000)
      step(zone, guid, @finger)

      # The client plays the burst while the heart is in and the hidden step open (prerequisite 29123 before 29124).
      assert eventually(fn -> hearts(one) == [0, 0, 1, 1] end, 5_000)
      log = Instance.scripts(zone, :log)
      [heart] = for %{action: {:advance_objective, ^guid, 18_078, 1}, at: at} <- log, do: at
      [gone] = for %{action: {:advance_objective, ^guid, @hidden_step, 1}, at: at} <- log, do: at
      assert {:timer, {:burst, guid}, 1_000} in Enum.map(log, & &1.action)
      assert gone - heart >= 950, "the anomaly goes #{gone - heart} ms after the heart"
      assert eventually(fn -> anomaly in unseen(zone, guid) end, 5_000)

      refute anomaly in unseen(zone, other_guid)
      assert hearts(other) == [0, 0, 0, 0]
      step(zone, other_guid, @jump)
      assert eventually(fn -> hearts(other) == [0, 0, 1, 1] end, 5_000)
      assert script_errors(zone) == []
    end

    test "is not a dead player's, nor one's without the quest", %{zone: zone} do
      dead = player([0, 0, 0, 0])
      guid = come(zone, dead, @finger)
      health(zone, guid, 0)
      step(zone, guid, @jump)

      stranger = 88_000 + System.unique_integer([:positive])
      MemoryStore.reset(stranger)
      stranger_guid = come(zone, stranger, @finger)
      step(zone, stranger_guid, @jump)

      # One who comes after both and has the heart: the zone has looked at them by then.
      last = player([0, 0, 0, 0])
      last_guid = come(zone, last, @finger)
      step(zone, last_guid, @jump)
      assert eventually(fn -> hearts(last) == [0, 0, 1, 1] end, 5_000)

      assert hearts(dead) == [0, 0, 0, 0]
      assert hearts(stranger) == nil
      assert advances(zone, guid) == [] and advances(zone, stranger_guid) == []
      assert script_errors(zone) == []
    end
  end

  describe "the anomaly's kill" do
    test "counts nothing and leaves nothing, and no player can hurt it", %{zone: zone} do
      refute Faction.kill_target?(@anomaly)

      for faction <- [@exile, @dominion] do
        one = %{type: :player, faction: faction, reputation: %{}}
        it = %{type: :creature, faction: 219, creature_id: @anomaly, vendor?: false}
        refute Faction.units_hostile?(one, it)
      end

      info = %{
        character: %{id: nil, level: 41},
        guid: 1,
        quests: QuestLog.new([%{id: @quest, state: @accepted, objectives: [0, 0, 0, 0]}])
      }

      assert PlayerQuests.kill_drops(info, @anomaly, nil) == []

      # The two bosses are killed, and leave their hearts to pick up (the recording: 15:20 to 15:22, 29:35 to 29:37).
      for boss <- [@pyrolos, @sklor] do
        assert Faction.kill_target?(boss)
        assert [{_heart, 1}] = PlayerQuests.kill_drops(info, boss, nil)
      end

      id = player([0, 0, 0, 0])
      guid = come(zone, id, @ground)
      assert {:ok, :killed, _} = damage(zone, anomaly(zone), guid, 10_000_000)
      _ = Instance.info(zone)
      assert hearts(id) == [0, 0, 0, 0]
    end
  end

  describe "a quest under way" do
    test "with the other two hearts in, the third ends it", %{zone: zone} do
      id = player([1, 1, 0, 0])
      guid = come(zone, id, @finger)
      step(zone, guid, @jump)
      assert eventually(fn -> match?(%{state: @achieved}, quest(id)) end, 5_000)
      assert hearts(id) == [1, 1, 1, 1]
    end

    test "with the Heart of Air from a kill goes on: the hidden step is made up for", %{
      zone: zone
    } do
      # Saved while the hidden step still waited for the last heart.
      some = player([0, 0, 1, 0])
      come(zone, some, @ground)
      assert eventually(fn -> hearts(some) == [0, 0, 1, 1] end, 5_000)

      two = player([1, 0, 1, 0])
      come(zone, two, @ground)
      assert eventually(fn -> hearts(two) == [1, 0, 1, 1] end, 5_000)
      assert %{state: @accepted} = quest(two)
      assert script_errors(zone) == []
    end

    test "achieved stays achieved", %{zone: zone} do
      id = player([1, 1, 1, 1], @achieved)
      guid = come(zone, id, @finger)
      assert anomaly(zone) in unseen(zone, guid)
      step(zone, guid, @jump)
      _ = Instance.info(zone)
      assert %{state: @achieved, objectives: [1, 1, 1, 1]} = quest(id)
      assert advances(zone, guid) == []
    end

    test "who leaves between the heart and the hidden step has it on coming back", %{zone: zone} do
      # (its timer is held, so that a slow machine does not do the hidden step before the player has left)
      %{id: script} = script(zone, "Heartbreaker")
      hold_timers(zone, script)
      id = player([1, 0, 0, 0])
      guid = come(zone, id, @finger)
      step(zone, guid, @jump)
      assert eventually(fn -> hearts(id) == [1, 0, 1, 0] end, 5_000)
      Instance.leave(zone, guid)
      _ = Instance.info(zone)
      release_timers(zone, script)
      assert hearts(id) == [1, 0, 1, 0]

      come(zone, id, @ground)
      assert eventually(fn -> hearts(id) == [1, 0, 1, 1] end, 5_000)
      assert script_errors(zone) == []
    end

    test "the hidden step does not wait for the other hearts" do
      {:ok, info} = Info.get(@quest)

      assert [%{id: 14_350}, %{id: 18_074}, %{id: 18_078}, %{id: @hidden_step} = hidden] =
               info.objectives

      assert Info.hidden?(hidden)
      refute Info.undriven?(hidden)
    end
  end

  defp player(objectives, state \\ @accepted) do
    id = 87_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    id
  end

  defp come(zone, id, position, faction \\ @exile),
    do:
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 41, faction_id: faction],
        health: 9_000
      )

  defp step(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
  end

  defp anomaly(zone) do
    [%{entity: %{guid: guid}}] = creatures_of(zone, @anomaly, @anomaly_at, 1.0)
    guid
  end

  # The steps the scripts did for a player.
  defp advances(zone, guid),
    do: for({_script, {:advance_objective, ^guid, step, 1}} <- actions(zone), do: step)

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])
  defp hearts(id), do: (quest(id) || %{})[:objectives]

  defp health({world_id, instance_id}, guid, health) do
    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      put_in(state.entities[guid].health, health)
    end)
  end

  # The units kept from a player by their quest log.
  defp unseen({world_id, instance_id}, guid) do
    state = :sys.get_state(Instance.via_tuple(world_id, instance_id))
    Map.get(state.player_info[guid], :gated_units) || MapSet.new()
  end
end
