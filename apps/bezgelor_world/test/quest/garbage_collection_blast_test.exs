defmodule BezgelorWorld.Quest.GarbageCollectionBlastTest do
  @moduledoc """
  "Garbage Collection" (8059 Exile, objective 14584; 7669 Dominion, 14394; Southern Grimvault, GitHub #3661): a kill
  counts nothing, the killed Cankertail's body becomes one to rig, and a rigged body blows up
  (`BezgelorWorld.Scripts.RiggedCankertails`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, Relations}
  alias BezgelorWorld.Scripts.RiggedCankertails

  @isigrol 1061
  @live 37_965
  @found 39_197
  @killed 39_225
  @planting 41_350
  @blast 41_355
  # A captured body and a captured live one, both in the Fractured Fields.
  @found_at {708.5, -927.7, 92.7}
  @live_at {639.2, -903.2, 195.4}

  defp counts?(quest_id, kind, unit, step \\ 0) do
    {:ok, info} = Info.get(quest_id)
    ObjectiveRules.matches?(Enum.at(info.objectives, step), {kind, unit}, Relations.target_groups(unit))
  end

  test "the charge counts, a kill does not" do
    for quest <- [8059, 7669] do
      for unit <- [@found, @killed], do: assert(counts?(quest, :activate, unit), "#{quest}: use of #{unit}")
      for unit <- [@live, @found, @killed], do: refute(counts?(quest, :kill, unit), "#{quest}: kill of #{unit}")
    end
  end

  test "Set Them Free: the chains count, their slavers' deaths do not" do
    assert counts?(5324, :activate, 22_381)

    # Their deaths still give the key (the hidden second step), without which the client offers no chain.
    for unit <- [14_598, 14_600, 48_838, 61_713, 22_355, 22_356] do
      refute counts?(5324, :kill, unit)
      assert counts?(5324, :kill, unit, 1)
    end
  end

  # (17643, "Take the Protostar Tram" 9160: its `data` is also the number of a creature that has nothing to do with it.)
  test "four steps of the client's tables have units to use beside others that nothing uses" do
    steps =
      for row <- BezgelorData.Store.list(:quest_objectives),
          id = Map.get(row, :ID) || Map.get(row, :id),
          ObjectiveRules.done_by_use?(id),
          do: id

    assert Enum.sort(steps) == [7829, 14_394, 14_584, 17_643]
    refute ObjectiveRules.done_by_use?(nil)
    # Rescue Exile Prisoners, all of whose units are used, keeps the general rule.
    assert counts?(3668, :kill, 14_124, 1)
  end

  test "neither side can attack a body" do
    for unit <- [@found, @killed] do
      refute BezgelorWorld.Faction.kill_target?(unit)
    end
  end

  test "the script runs in Isigrol" do
    assert {RiggedCankertails, nil} in BezgelorWorld.Script.Registry.lookup(:map, @isigrol)
  end

  describe "in the Fractured Fields" do
    setup do
      id = 80_590 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      MemoryStore.save_quest(id, %{id: 8059, state: 1, flags: 2, objectives: [0], reset: nil})

      zone =
        start_zone(
          world_id: @isigrol,
          instance_id: 366_100 + System.unique_integer([:positive]),
          load_timeout: 240_000,
          scripts: [{:map, @isigrol, RiggedCankertails, nil}]
        )

      {:ok, id: id, zone: zone}
    end

    defp planter(zone, id, {x, y, z}) do
      conn = connection()

      guid =
        enter(zone, conn,
          id: id,
          position: {x + 1.5, y, z},
          character: [level: 46],
          luck: false
        )

      {guid, conn}
    end

    defp progress(id), do: MemoryStore.dump(id).quests[8059].objectives |> hd()

    defp there(zone, creature, at, range \\ 3.0),
      do: for(c <- creatures_of(zone, creature, at, range), c.ai.state != :dead, do: c)

    # Hold the key until the bar is full.
    defp plant(zone, player, body) do
      Instance.activate_unit(zone, player, body, :cast, 1)
      cast = planting()
      Instance.client_side_interaction(zone, player, cast, 3)
      Instance.client_side_interaction(zone, player, cast, 1)
    end

    defp planting do
      <<cast::little-32, _::binary>> = await_spell_start([@planting], 5_000)
      cast
    end

    test "a found body takes a charge, blows up 2.5 s later and is gone", %{id: id, zone: zone} do
      [body | _] = there(zone, @found, @found_at)
      %{guid: guid, position: at} = body.entity
      {player, conn} = planter(zone, id, at)
      BezgelorWorld.CreatureViewers.add(guid, conn)
      before = health(zone, player)

      plant(zone, player, guid)
      await_spell_start([@blast])
      assert [_] = there(zone, 44_309, at)
      for visual <- [19_168, 19_410], do: assert_action(zone, {:visual_effect, ^guid, ^visual, _})
      # The circle first, the blast at its end.
      assert health(zone, player) == before
      assert there(zone, @found, at) != []
      assert eventually(fn -> progress(id) == 1 end, 2_000)
      assert eventually(fn -> health(zone, player) < before end, 4_000), "the blast hit nobody"
      assert_action(zone, {:visual_effect, {:spawned, {:pieces, ^guid}}, 19_169, _})
      assert eventually(fn -> not Enum.any?(there(zone, @found, at), &(&1.entity.guid == guid)) end, 4_000)
      assert eventually(fn -> there(zone, 44_309, at) == [] end, 4_000), "the carrier of the pieces stayed"
      assert script_errors(zone) == []
    end

    test "a killed one counts nothing; its body is one to rig, and that counts", %{id: id, zone: zone} do
      [live | _] = there(zone, @live, @live_at, 40.0)
      %{guid: guid} = live.entity
      {player, conn} = planter(zone, id, live.entity.position)
      BezgelorWorld.CreatureViewers.add(guid, conn)
      {spawn_yaw, _, _} = live.entity.rotation
      # It turns to who fights it, and dies so.
      {:ok, _, _} = damage(zone, guid, player, 1)
      assert eventually(fn -> match?(%{target_seen: {^player, _, _, _}}, Instance.get_creature(zone, guid)) end, 5_000)
      {:ok, :killed, _} = damage(zone, guid, player, 100_000_000)
      %{entity: %{position: at, level: level}} = Instance.get_creature(zone, guid)
      {:ok, %{position: from}} = Instance.get_entity(zone, player)
      yaw = BezgelorCore.Telegraph.angle_to(at, from)
      assert abs(yaw - spawn_yaw) > 0.1

      assert there(zone, @killed, at) == []
      assert [body] = eventually(fn -> with [] <- there(zone, @killed, at), do: nil end, 3_000)
      assert body.entity.level == level
      assert_in_delta elem(body.entity.rotation, 0), yaw, 0.01
      assert_action(zone, {:timer, {:body, ^guid}, 60_000})
      assert progress(id) == 0
      # The dead one's own body has gone, not its return.
      refute Enum.any?(creatures_of(zone, @live, at, 3.0), &(&1.entity.guid == guid))
      assert %{respawn_timer: timer} = Instance.get_creature(zone, guid)
      assert is_reference(timer)

      plant(zone, player, body.entity.guid)
      assert eventually(fn -> progress(id) == 1 end, 3_000)
      assert eventually(fn -> there(zone, @killed, at) == [] end, 6_000)
      assert script_errors(zone) == []
    end

    test "a killed one's body that nobody uses goes, but not under a player's hands", %{id: id, zone: zone} do
      [live | _] = there(zone, @live, @live_at, 40.0)
      %{guid: guid, position: at} = live.entity
      {player, _conn} = planter(zone, id, at)
      {:ok, :killed, _} = damage(zone, guid, player, 100_000_000)
      assert [body] = eventually(fn -> with [] <- there(zone, @killed, at, 6.0), do: nil end, 3_000)

      Instance.activate_unit(zone, player, body.entity.guid, :cast, 1)
      cast = planting()
      Instance.client_side_interaction(zone, player, cast, 3)
      trigger(zone, "RiggedCankertails", :on_timer, [{:body, guid}, nil])
      assert [_] = there(zone, @killed, at, 6.0)

      Instance.client_side_interaction(zone, player, cast, 2)

      assert eventually(
               fn ->
                 trigger(zone, "RiggedCankertails", :on_timer, [{:body, guid}, nil])
                 there(zone, @killed, at, 6.0) == []
               end,
               3_000
             )

      assert progress(id) == 0
    end

    test "a body in use outlasts the next death of the same Cankertail", %{id: id, zone: zone} do
      [live | _] = there(zone, @live, @live_at, 40.0)
      %{guid: guid, position: at} = live.entity
      {player, _conn} = planter(zone, id, at)
      {:ok, :killed, _} = damage(zone, guid, player, 100_000_000)
      assert [%{entity: %{guid: first}}] = eventually(fn -> with [] <- there(zone, @killed, at, 6.0), do: nil end, 3_000)
      Instance.activate_unit(zone, player, first, :cast, 1)
      Instance.client_side_interaction(zone, player, planting(), 3)

      {world, instance} = zone
      send(GenServer.whereis(Instance.via_tuple(world, instance)), {:respawn_creature, guid})
      assert eventually(fn -> match?(%{ai: %{state: s}} when s != :dead, Instance.get_creature(zone, guid)) end, 3_000)
      {:ok, :killed, _} = damage(zone, guid, player, 100_000_000)
      assert eventually(fn -> length(there(zone, @killed, at, 8.0)) == 2 end, 3_000)
      assert first in Enum.map(there(zone, @killed, at, 8.0), & &1.entity.guid)
    end

    test "two players rig one body: both have it, and it blows up once", %{id: id, zone: zone} do
      other = id + 1_000_000
      MemoryStore.reset(other)
      on_exit(fn -> MemoryStore.reset(other) end)
      MemoryStore.save_quest(other, %{id: 8059, state: 1, flags: 2, objectives: [0], reset: nil})

      [body | _] = there(zone, @found, @found_at)
      %{guid: guid, position: at} = body.entity
      {one, conn} = planter(zone, id, at)
      BezgelorWorld.CreatureViewers.add(guid, conn)
      Instance.activate_unit(zone, one, guid, :cast, 1)
      first = planting()
      Instance.client_side_interaction(zone, one, first, 3)
      {two, _} = planter(zone, other, at)
      Instance.activate_unit(zone, two, guid, :cast, 1)
      second = planting()
      Instance.client_side_interaction(zone, two, second, 3)

      Instance.client_side_interaction(zone, one, first, 1)
      assert eventually(fn -> progress(id) == 1 end, 3_000)
      Instance.client_side_interaction(zone, two, second, 1)
      assert eventually(fn -> MemoryStore.dump(other).quests[8059].objectives == [1] end, 3_000)
      assert eventually(fn -> not Enum.any?(there(zone, @found, at), &(&1.entity.guid == guid)) end, 6_000)
      assert [_] = for({_, {:cast, ^guid, @blast, ^guid, _}} <- actions(zone), do: guid)
    end

    defp health(zone, guid) do
      {:ok, entity} = Instance.get_entity(zone, guid)
      entity.health
    end
  end
end
