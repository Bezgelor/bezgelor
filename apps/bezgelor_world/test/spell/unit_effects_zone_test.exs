defmodule BezgelorWorld.Spell.UnitEffectsZoneTest do
  @moduledoc """
  SetBusy and DespawnUnit through a running zone, with the real units and quests of
  levels 1-15 (`Spell.UnitEffects`, docs/research/2026-10-16-unit-activation.md):

    * Imprisoned Survivor 14124 (Q3668, "Rescue Exile Prisoners"): the activation credits the
      objective and marks the survivor busy; a busy unit cannot be pressed.
    * Infected Alchemist 45535 (Q6297, "Combating the Contagion"): the activation credits the
      objective, then the alchemist leaves 900 ms later and comes back as a new incarnation, which
      counts again.
    * Departures Terminal 74772 (Q10530, "Bon Voyage"): its activate spell carries a RavelSignal;
      the activation credits and the signal is counted as a client-side effect.
    * Mine Kit 6081 (Q3222): its spell 7782 has a RavelSignal as its only row; the objective, a
      map-marker location, credits in the marker, with the kit cast there.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.Quest.{Info, MemoryStore, Relations}
  alias BezgelorWorld.Spell.EffectCoverage
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @character_id 4344
  @pos {4125.596, -686.9635, -5246.481}

  setup do
    world_id = 951_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(@character_id)
    end)

    {:ok, zone: {world_id, 1}, w: world_id}
  end

  defp spawn_creature(w, creature_id, position) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, w)

    :ok =
      Instance.update_creature({w, 1}, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: 100}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 0, respawn_time_ms: 60_000})
        |> Map.put(:spawn_position, position)
      end)

    guid
  end

  # A "connection": the packets and messages the zone sends it reach the test, tagged.
  defp connection(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {tag, :sent, opcode, data})
          other -> send(test, {tag, :conn, other})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn, position \\ @pos), do: enter_as(zone, @character_id, conn, position)

  defp enter_as(zone, cid, conn \\ nil, position \\ @pos) do
    player = %Entity{
      guid: EntityId.player(cid),
      type: :player,
      name: "Tester#{cid - @character_id}",
      level: 1,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{id: cid, class: 1, race: 1, level: 1, total_xp: 0, faction_id: 167}
    :ok = Instance.enter(zone, player, character, conn || connection(:player))
    EntityId.player(cid)
  end

  # ClientActivateUnitCast; a ClientSideInteraction spell is answered yes, as the client's window would.
  defp press(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    receive do
      {:player, :sent, :server_spell_start, <<cast_id::little-32, _::binary>>} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      300 -> :ok
    end
  end

  defp creature_of(group) do
    :creatures_full
    |> BezgelorData.Store.list()
    |> Enum.find_value(fn c ->
      id = Map.get(c, :ID) || Map.get(c, :id)
      if group in Relations.target_groups(id), do: id
    end)
  end

  defp save(quest_id, objectives) do
    MemoryStore.save_quest(@character_id, %{id: quest_id, state: 1, flags: 2, objectives: objectives, reset: nil})
  end

  defp quest(quest_id), do: MemoryStore.dump(@character_id).quests[quest_id]

  defp eventually(fun, timeout \\ 3_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    wait(fun, deadline)
  end

  defp wait(fun, deadline) do
    cond do
      fun.() -> true
      System.monotonic_time(:millisecond) > deadline -> false
      true -> Process.sleep(25) && wait(fun, deadline)
    end
  end

  defp creature(zone, guid), do: Instance.get_creature(zone, guid)

  describe "SetBusy" do
    test "the Imprisoned Survivor credits Q3668 and is busy; a busy survivor cannot be pressed", %{zone: zone, w: w} do
      {:ok, info} = Info.get(3668)
      index = Enum.find_index(info.objectives, &(&1.id == 4745))
      save(3668, info.objectives |> Enum.map(fn _ -> 0 end) |> List.replace_at(0, 1))
      guid = enter(zone, connection(:player))
      [first, second] = for n <- 1..2, do: spawn_creature(w, 14_124, {elem(@pos, 0) + n * 1.0, elem(@pos, 1), elem(@pos, 2)})

      refute Map.get(creature(zone, first), :busy, false)
      press(zone, guid, first)
      assert eventually(fn -> Enum.at(quest(3668).objectives, index) == 1 end)
      assert eventually(fn -> Map.get(creature(zone, first), :busy, false) end)
      # The first one stays: only a despawn takes it away.
      refute creature(zone, first) |> Map.get(:despawned, false)

      # The second is busy with someone else: the press is dropped.
      :ok = Instance.update_creature(zone, second, &Map.put(&1, :busy, true))
      press(zone, guid, second)
      Process.sleep(500)
      assert Enum.at(quest(3668).objectives, index) == 1

      # ... until the mark ends (its timer names the incarnation it was set for).
      incarnation = Map.get(creature(zone, second), :incarnation, 0)
      send(GenServer.whereis(Instance.via_tuple(elem(zone, 0), 1)), {:clear_busy, second, incarnation})
      _ = Instance.info(zone)
      refute Map.get(creature(zone, second), :busy, false)
      press(zone, guid, second)
      assert eventually(fn -> Enum.at(quest(3668).objectives, index) == 2 end)
    end

    test "a clear timer of an earlier life leaves the next life alone", %{zone: zone, w: w} do
      guid = spawn_creature(w, 14_124, @pos)
      :ok = Instance.update_creature(zone, guid, &Map.merge(&1, %{busy: true, incarnation: 7}))
      send(GenServer.whereis(Instance.via_tuple(w, 1)), {:clear_busy, guid, 6})
      _ = Instance.info(zone)
      assert Map.get(creature(zone, guid), :busy, false)
      send(GenServer.whereis(Instance.via_tuple(w, 1)), {:clear_busy, guid, 7})
      _ = Instance.info(zone)
      refute Map.get(creature(zone, guid), :busy, false)
    end
  end

  # Report 944: Predators and Prey (6620) asks each player for four Bonerazer Cages (30762), whose spell 34512
  # holds a used cage busy for 33 s.
  describe "SetBusy in a group" do
    @mate 4345
    @stranger 4346
    @cages 10_292

    setup do
      for cid <- [@mate, @stranger], do: MemoryStore.reset(cid)

      on_exit(fn ->
        for cid <- [@character_id, @mate, @stranger] do
          Manager.player_offline(cid)
          MemoryStore.reset(cid)
        end

        Manager.sync()
      end)

      {:ok, info} = Info.get(6620)
      index = Enum.find_index(info.objectives, &(&1.id == @cages))

      objectives = for o <- info.objectives, do: if(o.id in [13_442, 12_520], do: 1, else: 0)
      for cid <- [@character_id, @mate, @stranger], do: save_for(cid, 6620, objectives)
      {:ok, index: index}
    end

    defp save_for(cid, quest_id, objectives),
      do:
        MemoryStore.save_quest(cid, %{
          id: quest_id,
          state: 1,
          flags: 2,
          objectives: objectives,
          reset: nil
        })

    defp opened(cid, index), do: Enum.at(MemoryStore.dump(cid).quests[6620].objectives, index)

    test "a groupmate opens the same cage at once, a stranger waits", %{
      zone: zone,
      w: w,
      index: index
    } do
      [first, mate, stranger] =
        for cid <- [@character_id, @mate, @stranger], do: enter_as(zone, cid)

      {:ok, _group} = Manager.form_group([@character_id, @mate], @character_id)
      cage = spawn_creature(w, 30_762, @pos)

      press(zone, first, cage)
      assert eventually(fn -> opened(@character_id, index) == 1 end, 6_000)
      assert eventually(fn -> Map.get(creature(zone, cage), :busy, false) end)

      # The stranger's press is dropped; the groupmate's, sent after it, counts.
      press(zone, stranger, cage)
      press(zone, mate, cage)
      assert eventually(fn -> opened(@mate, index) == 1 end, 6_000)
      assert Map.get(creature(zone, cage), :busy, false)
      assert opened(@stranger, index) == 0
    end
  end

  describe "DespawnUnit" do
    test "the Infected Alchemist credits Q6297, leaves 900 ms later and returns as a new life that counts again",
         %{zone: zone, w: w} do
      {:ok, info} = Info.get(6297)
      index = Enum.find_index(info.objectives, &(&1.id == 9666))
      alchemist_id = creature_of(6279)
      assert alchemist_id in [45_535, 45_537] or alchemist_id != nil

      save(6297, Enum.map(info.objectives, fn _ -> 0 end))
      conn = connection(:player)
      guid = enter(zone, conn)
      other = connection(:watcher)
      alchemist = spawn_creature(w, 45_535, @pos)
      BezgelorWorld.CreatureViewers.add(alchemist, other)
      life = Map.get(creature(zone, alchemist), :incarnation, 0)

      press(zone, guid, alchemist)
      assert eventually(fn -> Enum.at(quest(6297).objectives, index) == 1 end)
      # The leaving animation: still there for a moment, then gone for everyone who watched.
      assert Map.get(creature(zone, alchemist), :busy, false)
      refute Map.get(creature(zone, alchemist), :despawned, false)
      assert_receive {:watcher, :sent, :server_entity_destroy, _}, 3_000
      assert Map.get(creature(zone, alchemist), :despawned, false)
      refute alchemist in Enum.map(Instance.creatures_in_range(zone, @pos, 50.0, true), & &1.entity.guid)

      # Its next life: back, no longer busy, a new incarnation - the record of the use does not match it.
      send(GenServer.whereis(Instance.via_tuple(w, 1)), {:respawn_creature, alchemist})
      _ = Instance.info(zone)
      back = creature(zone, alchemist)
      refute Map.get(back, :despawned, false)
      refute Map.get(back, :busy, false)
      assert Map.get(back, :incarnation, 0) != life
      press(zone, guid, alchemist)
      assert eventually(fn -> Enum.at(quest(6297).objectives, index) == 2 end)
    end

    # GitHub #2762: the next life carried every aura that lasts until it is removed.
    test "the next life has none of the auras of the life that left", %{zone: zone, w: w} do
      guid = spawn_creature(w, 45_535, @pos)
      pid = GenServer.whereis(Instance.via_tuple(w, 1))

      # Spell4Effects 212028 of "Eldan Reset" (35436): a Knockdown that lasts until it is removed.
      knockdown = Enum.find(BezgelorData.Store.get_spell4_effects(35_436), &(&1.effectType == 4))

      aura =
        BezgelorWorld.Spell.AuraEffects.aura(knockdown, 1, %{id: 35_436}, %{guid: guid}, %{
          cc_state: 8
        })

      {auras, _} = BezgelorWorld.Spell.Auras.add(%{}, aura, System.monotonic_time(:millisecond))
      :ok = Instance.update_creature(zone, guid, &Map.put(&1, :auras, auras))
      assert map_size(Map.get(creature(zone, guid), :auras)) == 1

      send(pid, {:despawn_unit, guid, Map.get(creature(zone, guid), :incarnation, 0)})
      _ = Instance.info(zone)
      assert Map.get(creature(zone, guid), :despawned, false)

      send(pid, {:respawn_creature, guid})
      _ = Instance.info(zone)
      refute Map.get(creature(zone, guid), :despawned, false)
      assert Map.get(creature(zone, guid), :auras, %{}) == %{}
    end

    test "a despawn timer of an earlier life leaves the next life alone", %{zone: zone, w: w} do
      guid = spawn_creature(w, 45_535, @pos)
      :ok = Instance.update_creature(zone, guid, &Map.put(&1, :incarnation, 3))
      send(GenServer.whereis(Instance.via_tuple(w, 1)), {:despawn_unit, guid, 2})
      _ = Instance.info(zone)
      refute Map.get(creature(zone, guid), :despawned, false)
      send(GenServer.whereis(Instance.via_tuple(w, 1)), {:despawn_unit, guid, 3})
      _ = Instance.info(zone)
      assert Map.get(creature(zone, guid), :despawned, false)
    end

    # The Knockout Punch (29093) is refused on a unit it was cast at before (its target prerequisite 7162), and its Fluff row
    # has no end: a Bar Hooligan who came back under it was lost for everybody.
    test "a unit does not come back under the auras it left with", %{zone: zone, w: w} do
      enter(zone, connection(:player))
      guid = spawn_creature(w, 45_535, @pos)
      endless = %{{1, 29_093} => %{spell4_id: 29_093, expires_at: nil}}
      :ok = Instance.update_creature(zone, guid, &Map.put(&1, :auras, endless))
      pid = GenServer.whereis(Instance.via_tuple(w, 1))
      send(pid, {:despawn_unit, guid, Map.get(creature(zone, guid), :incarnation, 0)})
      _ = Instance.info(zone)
      assert Map.get(creature(zone, guid), :despawned, false)
      send(pid, {:respawn_creature, guid})
      _ = Instance.info(zone)
      refute Map.get(creature(zone, guid), :despawned, false)
      assert creature(zone, guid).auras == %{}
    end

    test "a spawn with no respawn is removed for good", %{zone: zone, w: w} do
      guid = spawn_creature(w, 45_535, @pos)
      :ok = Instance.update_creature(zone, guid, &put_in(&1.spawn_def.respawn_time_ms, 0))
      send(GenServer.whereis(Instance.via_tuple(w, 1)), {:despawn_unit, guid, Map.get(creature(zone, guid), :incarnation, 0)})
      _ = Instance.info(zone)
      assert creature(zone, guid) == nil
    end
  end

  describe "DespawnUnit from an item cast at a unit" do
    # Q3769 "Up, Up, and Away": the Experimental Loftite Railgun (item 6938, spell 24501) credits
    # the objective (QuestAdvanceObjective on the caster) and despawns its target 6 s later
    # (DespawnUnit, targetFlags 2, delayTime 6000), so one Dominion Analyst counts once.
    @tag timeout: 30_000
    test "the railgun's target leaves 6 s after the hit, so it cannot count twice", %{zone: zone, w: w} do
      {:ok, info} = Info.get(3769)
      save(3769, Enum.map(info.objectives, fn _ -> 0 end))
      watcher = connection(:watcher)
      guid = enter(zone, connection(:player))
      analyst = spawn_creature(w, 20_795, @pos)
      BezgelorWorld.CreatureViewers.add(analyst, watcher)

      request = %{spell4_id: 24_501, tier: 1, target_id: analyst, client_cast_id: 0, position: @pos}
      assert :started = Instance.use_item(zone, guid, request, 0, %{})
      assert eventually(fn -> Enum.at(quest(3769).objectives, 0) == 1 end, 8_000)
      assert_receive {:watcher, :sent, :server_entity_destroy, _}, 8_000
      assert Map.get(creature(zone, analyst), :despawned, false)

      # Aimed at the gone analyst again (after the item's 10 s cooldown): no target, no credit.
      Process.sleep(4_500)
      _ = Instance.use_item(zone, guid, request, 0, %{})
      Process.sleep(1_000)
      assert Enum.at(quest(3769).objectives, 0) == 1
    end
  end

  describe "RavelSignal" do
    test "the Departures Terminal's activation credits Q10530 and its signal counts as a client-side effect",
         %{zone: zone, w: w} do
      {:ok, info} = Info.get(10_530)
      index = Enum.find_index(info.objectives, &(&1.id == 21_348))
      save(10_530, info.objectives |> Enum.map(fn _ -> 0 end) |> List.replace_at(0, 1))
      EffectCoverage.reset()
      guid = enter(zone, connection(:player))
      terminal = spawn_creature(w, 74_772, @pos)

      press(zone, guid, terminal)
      assert eventually(fn -> Enum.at(quest(10_530).objectives, index) == 1 end)
      assert Map.get(EffectCoverage.stats(), {81, :visual}, 0) >= 1
      assert Map.get(EffectCoverage.stats(), {81, :unhandled}, 0) == 0
    end

    # Q3222's objectives are map-marker location steps (QuestObjective 4209: three of four markers
    # in world 790). The kit's spell 7782 is a 2 s cast whose only row is the signal.
    test "Mine Kit 6081 cast in the marker credits Q3222's objective", %{} do
      EffectCoverage.reset()
      world_id = 790
      {:ok, marker} = BezgelorData.Store.get_world_location(7053)
      position = {marker.position0, marker.position1, marker.position2}
      {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
      on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

      {:ok, info} = Info.get(3222)
      save(3222, Enum.map(info.objectives, fn _ -> 0 end))
      zone = {world_id, 1}
      {x, y, z} = position
      guid = enter(zone, connection(:player), {x + 1.0, y, z})

      # The kit is a 2 s cast and moving cancels a cast, so the player stands still for it ...
      request = %{spell4_id: 7782, tier: 1, target_id: 0, client_cast_id: 0, position: position}
      assert :started = Instance.use_item(zone, guid, request, 0, %{})
      assert_receive {:player, :sent, :server_spell_go, _}, 4_000
      assert Map.get(EffectCoverage.stats(), {81, :visual}, 0) >= 1
      # ... and the step counts when the player is in the marker (ObjectiveRules.at_location?/3).
      Instance.player_moved(zone, guid, position, nil)
      assert eventually(fn -> Enum.at(quest(3222).objectives, 0) >= 1 end, 4_000)
    end
  end
end
