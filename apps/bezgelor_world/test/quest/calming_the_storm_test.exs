defmodule BezgelorWorld.Quest.CalmingTheStormTest do
  @moduledoc """
  "Calming the Storm" (Quest2 7771, Wilderrun, both factions; GitHub #1399, reports 676, 3743, 4381 and 4468):
  QuestObjective 18073, "Rescue cycloned Freebot Miners" (type 5 ActivateEntity, `data` 0, count 3, TargetGroup 8969 = the
  Freebot Miner 59261). The miner is Friendly To All and has no activate spell, so nothing freed him, his kill counted for
  the step and he could be fought.

  A recording of the retail quest (https://www.youtube.com/watch?v=8EfoXXA_Xxg&t=58, docs/design/designed-values.md, Quests)
  shows him freed by the player's coming near.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{CreatureRespawns, Store, Terrain}
  alias BezgelorWorld.{CreatureViewers, Faction}
  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Scripts.CalmingTheStorm

  @moduletag timeout: 400_000

  @wilderrun 22
  @quest 7771
  @step 18_073
  @miner 59_261
  @restabilization 69_663
  # The miner by the pond of the recording (creature_spawns.json, spawn 5148).
  @pond {2478.544, -773.7111, -4880.516}

  defp apart({x, _, z}, {a, _, c}), do: :math.sqrt((x - a) ** 2 + (z - c) ** 2)

  defp miners do
    {:ok, %{creature_spawns: captured}} = Store.get_creature_spawns(@wilderrun)
    for %{creature_id: @miner} = spawn <- captured, do: List.to_tuple(spawn.position)
  end

  describe "the miner" do
    test "is no unit to fight, and his kill counts nothing" do
      {:ok, row} = Store.get_quest_objective(@step)

      step = %{
        id: @step,
        type: row.type,
        data: row.data,
        target_group: row.targetGroupIdRewardPane
      }

      groups = BezgelorWorld.Quest.Relations.target_groups(@miner)
      assert step.target_group in groups
      refute ObjectiveRules.matches?(step, {:kill, @miner}, groups), "his kill does the step"

      refute Faction.kill_target?(@miner)

      for faction <- [166, 167] do
        player = %{type: :player, faction: faction, reputation: %{}}
        miner = %{type: :creature, faction: 219, creature_id: @miner}

        refute Faction.units_hostile?(player, miner),
               "a player of faction #{faction} can fight him"
      end
    end

    test "is thrown as the client's Restabilization (Spell4 69663) says" do
      # ForcedMove 175654 on its caster: 5 to 8 m, 1 s, an arc of 5 m.
      assert [row] = Store.get_spell4_effects(@restabilization)
      float = fn bits -> with <<f::float-32>> <- <<bits::32>>, do: f end

      assert CalmingTheStorm.throw_m() == {float.(row.dataBits01), float.(row.dataBits02)}
      assert CalmingTheStorm.throw_ms() == row.dataBits03
      assert CalmingTheStorm.throw_height() == float.(row.dataBits06)
    end

    @tag :terrain
    test "lands and runs on the ground, wherever he is held" do
      assert length(miners()) == 24

      for {_, y, _} = at <- miners(), _ <- 1..20 do
        %{landing: {lx, ly, lz} = landing, way: way} = CalmingTheStorm.way_out(@wilderrun, at)

        assert apart(at, landing) >= 5.0 and apart(at, landing) <= 8.0,
               "#{inspect(at)}: thrown #{apart(at, landing)} m"

        assert abs(ly - y) <= 3.0, "#{inspect(at)}: lands #{ly - y} m from his height"
        assert_in_delta ly, Terrain.height_at(@wilderrun, lx, lz), 0.01

        # Back past the place he was held, and on: it lies between his landing and the end of his way.
        for {x, y, z} <- way, do: assert_in_delta(y, Terrain.height_at(@wilderrun, x, z), 0.01)
        last = List.last(way)

        assert_in_delta apart(landing, at) + apart(at, last),
                        apart(landing, last),
                        0.01,
                        "#{inspect(at)}: does not run back past his place"
      end
    end
  end

  describe "in Wilderrun" do
    setup do
      # (`scripts: nil`: the scripts of a live zone)
      zone =
        start_zone(
          world_id: @wilderrun,
          instance_id: 870_000 + System.unique_integer([:positive]),
          scripts: nil,
          load_timeout: 300_000
        )

      [%{entity: %{guid: miner}}] = creatures_of(zone, @miner, @pond, 2.0)
      {:ok, zone: zone, miner: miner}
    end

    test "a player who comes near frees him: he is thrown out, speaks, runs off and comes back",
         %{zone: zone, miner: miner} do
      {id, guid} = come(zone, [0, 0], beside(12.0), sees: miner)
      Process.sleep(600)
      assert rescued(id) == 0, "freed from 12 m"

      Instance.player_moved(zone, guid, beside(4.0), nil)
      assert eventually(fn -> rescued(id) == 1 end, 3_000), "coming near did not free him"

      # The cyclone and its spin end, and he comes down 5 to 8 m off within a second.
      assert await_packet(:server_spell_visual_effect_remove_list, 3_000)
      thrown = fn -> apart(@pond, Instance.get_creature(zone, miner).entity.position) end
      eventually(fn -> thrown.() >= 4.99 end, 1_500)
      assert_action(zone, {:say, _, _})
      Process.sleep(300)
      assert thrown.() >= 4.99 and thrown.() <= 8.01, "thrown #{thrown.()} m"

      # (no second count of the same miner, however the player walks about him)
      Instance.player_moved(zone, guid, beside(20.0), nil)
      Process.sleep(400)
      Instance.player_moved(zone, guid, Instance.get_creature(zone, miner).entity.position, nil)
      Process.sleep(400)
      assert rescued(id) == 1

      assert_action(zone, {:move_path, _, _, _}, 9_000)

      assert eventually(
               fn -> creatures_of(zone, @miner, @pond, 40.0) |> alive(miner) == [] end,
               5_000
             )

      assert script_errors(zone) == []

      # Nobody frees him where he went out of sight. (Two metres short of it: his way can end beside another miner, whom the
      # player would free there.)
      gone = Instance.get_creature(zone, miner).entity.position
      Instance.player_moved(zone, guid, toward_pond(gone, 2.0), nil)
      Process.sleep(700)
      assert rescued(id) == 1, "freed while he is away"

      # His next life, in his place, is one to free again, by a player who has waited there too.
      Instance.player_moved(zone, guid, beside(4.0), nil)
      Process.sleep(400)
      send(pid(zone), {:respawn_creature, miner})
      assert eventually(fn -> rescued(id) == 2 end, 3_000), "his next life is not freed"
    end

    test "who takes the quest beside him frees him, without a step", %{zone: zone} do
      {id, guid} = come(zone, nil, beside(3.0))
      Process.sleep(600)
      assert {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})

      assert eventually(fn -> rescued(id) == 1 end, 3_000),
             "the quest was taken beside him, and he stays in his cyclone"
    end

    test "a dead player does not free him, and does once alive again", %{zone: zone} do
      {id, guid} = come(zone, [0, 0], beside(12.0))
      :ok = Instance.update_entity(zone, guid, &%{&1 | health: 0})
      Instance.player_moved(zone, guid, beside(3.0), nil)
      Process.sleep(1_000)
      assert rescued(id) == 0, "freed by a dead player"

      :ok = Instance.update_entity(zone, guid, &%{&1 | health: &1.max_health})
      assert eventually(fn -> rescued(id) == 1 end, 3_000)
    end

    test "a second player who comes up before he runs off counts too, a later one does not", %{
      zone: zone
    } do
      {first, _} = come(zone, [0, 0], beside(4.0))
      assert eventually(fn -> rescued(first) == 1 end, 3_000)

      [thrown] = actions(zone) |> Enum.filter(&match?({_, {:pose, _, _, _}}, &1))
      {_, {:pose, _, samples, _}} = thrown
      {_, landing, _} = List.last(samples)

      {second, _} = come(zone, [0, 2], landing)

      assert eventually(fn -> rescued(second) == 3 end, 3_000),
             "who comes up to a freed miner gets nothing"

      assert rescued(first) == 1

      assert_action(zone, {:move_path, _, _, _}, 9_000)
      {late, _} = come(zone, [0, 0], landing)
      Process.sleep(600)
      assert rescued(late) == 0

      # One scene for both.
      assert [_] = actions(zone) |> Enum.filter(&match?({_, {:pose, _, _, _}}, &1))
      assert [_] = actions(zone) |> Enum.filter(&match?({_, {:say, _, _}}, &1))
    end

    test "nobody else frees him: no quest, the step done, the quest handed in", %{
      zone: zone,
      miner: miner
    } do
      come(zone, nil, beside(3.0))
      {done, _} = come(zone, [0, 3], beside(3.0))
      come(zone, [0, 0], beside(3.0), state: 3)
      Process.sleep(1_000)

      assert rescued(done) == 3

      assert Instance.get_creature(zone, miner).entity.position ==
               hd(for m <- miners(), apart(m, @pond) < 1.0, do: m)

      refute Enum.any?(actions(zone), &match?({_, {:pose, _, _, _}}, &1))
    end
  end

  test "his place is taken again half a minute after he has gone" do
    # (the recording: not yet at 21 s after a release, again at 46 s; he goes at 8.8 s)
    assert CreatureRespawns.get(@miner) == 30_000
  end

  defp pid({world_id, instance_id}),
    do: world_id |> Instance.via_tuple(instance_id) |> GenServer.whereis()

  defp alive(creatures, guid),
    do:
      Enum.filter(
        creatures,
        &(&1.entity.guid == guid and &1.ai.state != :dead and not Map.get(&1, :despawned, false))
      )

  # `metres` from the miner of the pond, on its level ground.
  defp beside(metres) do
    {x, y, z} = @pond
    {x - metres, y, z}
  end

  defp toward_pond({x, y, z} = from, metres) do
    {px, _, pz} = @pond
    part = metres / apart(from, @pond)
    {x + (px - x) * part, y, z + (pz - z) * part}
  end

  defp come(zone, objectives, position, opts \\ []) do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    if objectives do
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: Keyword.get(opts, :state, 1),
        flags: 0,
        objectives: objectives,
        reset: nil
      })
    end

    client = connection()
    if miner = opts[:sees], do: CreatureViewers.add(miner, client)

    guid =
      enter(zone, client,
        id: id,
        position: position,
        character: [level: 40, faction_id: 166]
      )

    # (`enter` gives the player the character's own health, and the wildlife about the pond kills it now and then: a dead
    # player frees nobody)
    :ok =
      Instance.update_entity(zone, guid, &%{&1 | health: 50_000_000, max_health: 50_000_000})

    {id, guid}
  end

  defp rescued(id) do
    case (MemoryStore.dump(id)[:quests] || %{})[@quest] do
      %{objectives: [_, n | _]} -> n
      _ -> 0
    end
  end
end
