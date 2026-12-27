defmodule BezgelorWorld.Scripts.StompedEggsTest do
  @moduledoc """
  "Decontamination Protocol: Sterilize" (Exile 6157, Dominion 6461), Farside, Derelict Silo E23: squash fifty Derelict
  Silo Eggs (Creature2 27378). The egg has no activate spell and no prompt, the client lets nobody click it (uiFlags
  0xA0). The quest's text has the player stomp on them, and the Squirg Eggs (24352) of "Walking on Eggshells" (5536,
  5723) likewise. Here a player walks over the eggs (`BezgelorWorld.Scripts.StompedEggs`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.StompedEggs

  @moduletag timeout: 300_000

  @farside 1421
  @silo_egg 27_378
  @whitevale 51
  @squirg_egg 24_352
  @exile 167
  @dominion 166

  defp xyz({x, y, z}), do: {x * 1.0, y * 1.0, z * 1.0}
  defp xyz([x, y, z]), do: {x * 1.0, y * 1.0, z * 1.0}

  defp apart({x, y, z}, {a, b, c}), do: :math.sqrt((x - a) ** 2 + (y - b) ** 2 + (z - c) ** 2)

  defp sighted_eggs do
    {:ok, spawns} = BezgelorData.Store.get_creature_spawns(@farside)
    for %{creature_id: @silo_egg, position: p} <- spawns.creature_spawns, do: xyz(p)
  end

  defp living(zone, creature_id, place),
    do:
      zone
      |> Instance.creatures_in_range(place, 2.0)
      |> Enum.filter(&(&1.entity.creature_id == creature_id))

  defp enter_with(quest_id, faction, zone, place, level \\ 33) do
    id = 72_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: quest_id, state: 1, flags: 0, objectives: [0], reset: nil})

    guid =
      enter(zone, connection(),
        id: id,
        position: place,
        health: 50_000_000,
        character: [level: level, faction_id: faction]
      )

    {id, guid}
  end

  defp squashed(id, quest_id) do
    case Enum.find(MemoryStore.load(id), &(&1.id == quest_id)) do
      %{objectives: [n | _]} -> n
      _ -> 0
    end
  end

  test "enough eggs for the fifty the quests ask for, each out of the next one's reach" do
    eggs = sighted_eggs()
    assert length(eggs) >= 50

    for a <- eggs, b <- eggs, a != b, do: assert(apart(a, b) > StompedEggs.stomp_range())
  end

  for {quest_id, faction, side} <- [{6157, @exile, "Exile"}, {6461, @dominion, "Dominion"}] do
    test "an #{side} who walks over the eggs of the silo finishes Sterilize (#{quest_id})" do
      quest_id = unquote(quest_id)

      zone =
        start_zone(
          world_id: @farside,
          instance_id: 860_000 + System.unique_integer([:positive]),
          load_timeout: 120_000,
          scripts: [{:creature, [@squirg_egg, @silo_egg], StompedEggs, nil}]
        )

      # From egg to egg, starting on the floor by the silo's pad.
      {id, guid} = enter_with(quest_id, unquote(faction), zone, {5579.9, -459.2, -12_050.0})

      for {egg, n} <- sighted_eggs() |> Enum.take(50) |> Enum.with_index(1) do
        assert length(living(zone, @silo_egg, egg)) == 1, "no egg at #{inspect(egg)}"
        Instance.player_moved(zone, guid, egg, nil)

        assert eventually(fn -> squashed(id, quest_id) >= n end, 5_000),
               "at #{inspect(egg)}: #{squashed(id, quest_id)} squashed, #{n} expected"
      end

      assert squashed(id, quest_id) == 50
      # QuestState 2: achieved, ready for the hand-in.
      assert %{state: 2} = Enum.find(MemoryStore.load(id), &(&1.id == quest_id))
      assert script_errors(zone) == []
    end
  end

  for {quest_id, faction, side} <- [{5536, @exile, "Exile"}, {5723, @dominion, "Dominion"}] do
    test "a step of an #{side} breaks a Squirg Egg, for the quest alone (#{quest_id})" do
      quest_id = unquote(quest_id)
      {:ok, spawns} = BezgelorData.Store.get_creature_spawns(@whitevale)

      egg =
        Enum.find_value(
          spawns.creature_spawns,
          &(&1.creature_id == @squirg_egg && xyz(&1.position))
        )

      zone =
        start_zone(
          world_id: @whitevale,
          instance_id: 860_000 + System.unique_integer([:positive]),
          load_timeout: 120_000,
          scripts: [{:creature, [@squirg_egg, @silo_egg], StompedEggs, nil}]
        )

      {x, y, z} = egg

      # (first 6 m over the egg, out of its range; of the egg's level, so that a fight with it would give experience)
      {id, guid} = enter_with(quest_id, unquote(faction), zone, {x, y + 6.0, z}, 29)
      whole = for c <- living(zone, @squirg_egg, egg), do: c.entity.guid
      assert whole != []
      assert squashed(id, quest_id) == 0

      Instance.player_moved(zone, guid, egg, nil)
      assert eventually(fn -> length(living(zone, @squirg_egg, egg)) < length(whole) end, 5_000)
      # (more than one egg may lie within the step)
      assert eventually(fn -> squashed(id, quest_id) >= 1 end, 5_000)

      # (a step is not a fight)
      refute Enum.any?(packets_so_far(zone, guid), fn {opcode, _} -> opcode == :server_experience_gained end)

      # The egg comes back as it was: a later kill in a fight gives what such a kill gives.
      broken = whole |> Enum.map(&Instance.get_creature(zone, &1)) |> Enum.filter(&(&1.entity.health == 0))
      assert broken != []
      for c <- broken, do: refute(Map.has_key?(c, :script_flags))
      assert script_errors(zone) == []
    end
  end

  test "a live zone runs the script on both kinds of egg" do
    for id <- [@silo_egg, @squirg_egg] do
      assert Enum.any?(Registry.lookup(:creature, id), &(elem(&1, 0) == StompedEggs))
    end
  end

  test "a dead player breaks nothing" do
    assert :ok = StompedEggs.on_enter_range(%{guid: 42, alive?: false}, nil)

    assert [
             {:set_flags, :self, %{no_loot: true, no_experience: true}},
             {:hurt, :self, _, 42},
             {:clear_flags, :self, [:no_loot, :no_experience]}
           ] =
             StompedEggs.on_enter_range(%{guid: 42, alive?: true}, nil)
  end

  test "the kill of an egg counts for both quests" do
    for quest_id <- [6157, 6461] do
      player = %{
        character: %{id: nil, level: 33},
        quests: QuestLog.new([%{id: quest_id, state: 1, objectives: [0]}]),
        guid: 1
      }

      {player, _out} = BezgelorWorld.Zone.PlayerQuests.creature_killed(player, @silo_egg)
      assert [%{objectives: [1]}] = QuestLog.active(player.quests)
    end
  end
end
