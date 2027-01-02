defmodule BezgelorWorld.Zone.SwatToolsTest do
  @moduledoc """
  A Soldier SWAT mission counts what its tool hits (`BezgelorWorld.Path.SwatTools`), in a real zone with every packet
  checked by the client oracle: "SWAT: Emberwood Extinguisher" (1711, Celestion; GitHub #4909), whose tool kills nothing,
  "SWAT: Deep Water Devolver" (1333, Whitevale), whose targets are killed after they counted, and "SWAT: Fire in the Hole"
  (1028, Algoroc), whose grenade a target may deflect.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3, view: 2]

  alias BezgelorData.{Paths, Store}
  alias BezgelorWorld.Path.{MemoryStore, SwatTools}
  alias BezgelorWorld.Scripts.EmberwoodExtinguisher

  # The world's own places of two Frenzied Ashthorns are further apart than the cone: ours are on flat numbers.
  @at {4157.0, -744.0, -5536.0}

  @celestion 248
  @extinguisher_mission 1711
  @beacon 31_049
  @extinguisher 34_673
  @doused 34_716
  @ashthorn 30_416
  @scorched_ashthorn 30_417
  @tangleroot 30_437

  @whitevale 137
  @grenade_mission 1028
  @grenade 28_564
  @grenade_beacon 23_911
  @burrow 20_627
  @grimvault 2228
  @stimpack_mission 3256
  @stimpack_beacon 56_749
  @stimpack 63_262
  @destabilizer_mission 896
  @destabilizer_beacon 23_200
  @destabilizer 29_949
  @frostformer 22_540
  @wilderrun 1402
  @overload_mission 2306
  @overload_beacon 39_493
  @overload 41_663
  @overloaded 38_405
  @devolver_mission 1333
  @devolver_beacon 26_592
  @devolver 32_053
  @leviathan 26_041

  # The creatures the two calmed spells turn a plant into.
  @calmed_ashthorn 13_763
  @calmed_tangleroot 12_656

  @soldier 0

  setup do
    id = 4_909_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp start(id, world_zone_id, level, faction \\ 167) do
    zone =
      start_zone(
        world_id: 949_000 + System.unique_integer([:positive]),
        scripts: [{:spell, [@doused], EmberwoodExtinguisher, nil}]
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: @at,
        character: [
          active_path: @soldier,
          world_zone_id: world_zone_id,
          level: level,
          faction_id: faction
        ]
      )

    _ = collect_packets(300)
    {zone, guid}
  end

  # `metres` in front of the player, who looks along -z
  defp ahead(metres, aside \\ 0.0) do
    {x, y, z} = @at
    {x + aside, y, z - metres}
  end

  defp plant({world_id, _}, creature_id, at),
    do:
      spawn_creature(world_id, at, creature_id: creature_id, faction: 502, level: 6, health: 569)

  defp use_beacon({world_id, _} = zone, guid, beacon) do
    unit =
      spawn_creature(world_id, ahead(-2.0), creature_id: beacon, faction: 171, entity_type: 10)

    Instance.activate_unit(zone, guid, unit, :plain)
  end

  defp spray(zone, guid, target, spell \\ @extinguisher),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: spell,
        target_id: target,
        client_cast_id: 7
      })

  defp count(id, mission) do
    case MemoryStore.dump(id) do
      %{missions: %{^mission => %{objective_flags: n}}} -> n
      _ -> 0
    end
  end

  defp started?(id, mission),
    do: match?(%{missions: %{^mission => %{state_flags: 1}}}, MemoryStore.dump(id))

  # (property 101: the chance to deflect)
  defp deflect(zone, unit, chance),
    do: :ok = Instance.update_creature(zone, unit, &put_in(&1.entity.properties[101], chance))

  defp health(zone, unit), do: Instance.get_creature(zone, unit).entity.health

  describe "SWAT: Emberwood Extinguisher (1711)" do
    test "each burning plant in the water counts once, unhurt, and leaves calmed", %{id: id} do
      {zone, guid} = start(id, @celestion, 20)
      use_beacon(zone, guid, @beacon)
      assert eventually(fn -> started?(id, @extinguisher_mission) end, 10_000)

      near = plant(zone, @ashthorn, ahead(5.0))
      beside = plant(zone, @tangleroot, ahead(8.0, 1.5))
      scorched = plant(zone, @scorched_ashthorn, ahead(6.0, -1.0))
      behind = plant(zone, @scorched_ashthorn, ahead(-6.0))
      view(near, connection())

      spray(zone, guid, near)

      assert eventually(fn -> count(id, @extinguisher_mission) == 3 end, 10_000)
      assert health(zone, near) == 569
      assert health(zone, scorched) == 569
      assert health(zone, beside) == 569

      # The client is told of the calmed look and the faction (Spell4 85541); 4 s later the plant is gone.
      await_packet(:server_entity_visual_update, 3_000)
      await_packet(:server_entity_faction, 3_000)
      assert calmed?(zone, near, @calmed_ashthorn)
      assert calmed?(zone, scorched, @calmed_ashthorn)
      assert calmed?(zone, beside, @calmed_tangleroot)
      Process.sleep(2_000)
      refute gone?(zone, near)
      assert eventually(fn -> gone?(zone, near) and gone?(zone, beside) end, 3_500)

      # The whole 8 s of water: the same plants count no second time, and the one behind never.
      Process.sleep(4_000)
      assert count(id, @extinguisher_mission) == 3
      refute gone?(zone, behind)
    end

    test "a plant that came back burns again and counts again", %{id: id} do
      {{world_id, 1} = zone, guid} = start(id, @celestion, 20)
      use_beacon(zone, guid, @beacon)
      assert eventually(fn -> started?(id, @extinguisher_mission) end, 10_000)
      near = plant(zone, @ashthorn, ahead(5.0))
      spray(zone, guid, near)
      assert eventually(fn -> count(id, @extinguisher_mission) == 1 end, 10_000)
      assert eventually(fn -> gone?(zone, near) end, 10_000)

      # Its respawn time is over, and so is the first use (8 s of water).
      Process.sleep(4_000)
      send(GenServer.whereis(Instance.via_tuple(world_id, 1)), {:respawn_creature, near})
      assert eventually(fn -> not gone?(zone, near) end, 5_000)
      refute calmed?(zone, near)

      assert eventually(
               fn -> Instance.get_creature(zone, near).spawn_def.faction2 == 502 end,
               5_000
             )

      spray(zone, guid, near)
      assert eventually(fn -> count(id, @extinguisher_mission) == 2 end, 10_000)
    end

    test "a plant that fights the Soldier lets go of them and is calmed at its place", %{id: id} do
      {zone, guid} = start(id, @celestion, 20)
      use_beacon(zone, guid, @beacon)
      assert eventually(fn -> started?(id, @extinguisher_mission) end, 10_000)
      near = plant(zone, @ashthorn, ahead(9.0))
      Instance.damage_creature(zone, near, guid, 10)
      # (it has run up to the Soldier)
      Process.sleep(1_500)
      spray(zone, guid, near)
      assert eventually(fn -> count(id, @extinguisher_mission) == 1 end, 10_000)
      assert eventually(fn -> calmed?(zone, near) end, 15_000)
      {x, _, z} = Instance.get_creature(zone, near).entity.position
      {home_x, _, home_z} = ahead(9.0)
      assert_in_delta x, home_x, 1.0
      assert_in_delta z, home_z, 1.0
      assert eventually(fn -> gone?(zone, near) end, 5_500)
    end

    test "a plant somebody else fights counts and is left to them", %{id: id} do
      {zone, guid} = start(id, @celestion, 20)
      use_beacon(zone, guid, @beacon)
      assert eventually(fn -> started?(id, @extinguisher_mission) end, 10_000)
      other = enter(zone, connection(), id: id + 1, position: ahead(7.0), character: [level: 20])
      near = plant(zone, @ashthorn, ahead(5.0))
      Instance.damage_creature(zone, near, other, 10)
      spray(zone, guid, near)
      assert eventually(fn -> count(id, @extinguisher_mission) == 1 end, 10_000)
      Process.sleep(6_000)
      refute gone?(zone, near)
      refute calmed?(zone, near)
      assert health(zone, near) == 559
    end

    test "before the beacon there is no extinguisher and nothing counts", %{id: id} do
      {zone, guid} = start(id, @celestion, 20)
      near = plant(zone, @ashthorn, ahead(5.0))
      spray(zone, guid, near)
      Process.sleep(2_500)
      assert count(id, @extinguisher_mission) == 0
      refute calmed?(zone, near)
      refute gone?(zone, near)
    end

    test "the sixth plant completes it", %{id: id} do
      {zone, guid} = start(id, @celestion, 20)
      use_beacon(zone, guid, @beacon)
      assert eventually(fn -> started?(id, @extinguisher_mission) end, 10_000)
      for n <- 1..6, do: plant(zone, @ashthorn, ahead(4.0 + n, 0.0))
      spray(zone, guid, 0)

      assert eventually(
               fn -> MemoryStore.dump(id).missions[@extinguisher_mission].completed end,
               10_000
             )

      assert count(id, @extinguisher_mission) == 6
    end
  end

  # Its damage may deflect; its stun and its Fluff row never do.
  test "SWAT: Fire in the Hole (1028): a grenade the burrow deflects counts nothing, the next one counts and closes it",
       %{id: id} do
    {zone, guid} = start(id, 13, 12)
    {world_id, _} = zone
    use_beacon(zone, guid, @grenade_beacon)
    assert eventually(fn -> started?(id, @grenade_mission) end, 10_000)

    burrow =
      spawn_creature(world_id, ahead(8.0),
        creature_id: @burrow,
        faction: 219,
        level: 12,
        health: 4_953
      )

    deflect(zone, burrow, 10.0)
    _ = collect_packets(300)
    spray(zone, guid, burrow, @grenade)
    # (the client lets no second one at it before the first is over, 15 s)
    packets = collect_packets_for(17_000)
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
    assert health(zone, burrow) == 4_953
    assert count(id, @grenade_mission) == 0

    deflect(zone, burrow, 0.0)
    spray(zone, guid, burrow, @grenade)
    assert eventually(fn -> count(id, @grenade_mission) == 1 end, 30_000)
    # It counted as it landed, not as it was thrown.
    assert health(zone, burrow) == 0
    Process.sleep(500)
    assert count(id, @grenade_mission) == 1
  end

  # (that it waits for its missile: `BezgelorWorld.Spell.SwatToolTest`)
  test "SWAT: Destabilization (896): a tool without damage counts", %{id: id} do
    {zone, guid} = start(id, @whitevale, 27, 166)
    {world_id, _} = zone
    use_beacon(zone, guid, @destabilizer_beacon)
    assert eventually(fn -> started?(id, @destabilizer_mission) end, 10_000)

    foe =
      spawn_creature(world_id, ahead(20.0), creature_id: @frostformer, level: 27, health: 50_000)

    _ = collect_packets(300)
    spray(zone, guid, foe, @destabilizer)
    assert eventually(fn -> count(id, @destabilizer_mission) == 1 end, 10_000)
  end

  for {name, mission, zone_id, beacon, tool, target} <- [
        {"the spiders of Auroria", 1091, 36, 13_375, 30_898, 24_125},
        {"Deradune", 1369, 483, 26_828, 32_176, 12_347}
      ] do
    test "the flamethrower of #{name} (#{mission}) burns a target in its flames and counts it", %{
      id: id
    } do
      {zone, guid} = start(id, unquote(zone_id), 20, 166)
      {world_id, _} = zone
      use_beacon(zone, guid, unquote(beacon))
      assert eventually(fn -> started?(id, unquote(mission)) end, 10_000)

      foe =
        spawn_creature(world_id, ahead(4.0),
          creature_id: unquote(target),
          level: 20,
          health: 500_000
        )

      spray(zone, guid, foe, unquote(tool))
      assert eventually(fn -> count(id, unquote(mission)) == 1 end, 10_000)
      assert eventually(fn -> health(zone, foe) < 500_000 end, 5_000)
      Process.sleep(2_000)
      assert count(id, unquote(mission)) == 1
    end
  end

  # Its two FactionSet rows turn nobody here (`Zone.CreatureFactions`); the overload counts all the same.
  test "SWAT: Denial of Service (2306): the overload counts its target", %{id: id} do
    {zone, guid} = start(id, @wilderrun, 35, 166)
    {world_id, _} = zone
    use_beacon(zone, guid, @overload_beacon)
    assert eventually(fn -> started?(id, @overload_mission) end, 10_000)

    foe =
      spawn_creature(world_id, ahead(8.0), creature_id: @overloaded, level: 35, health: 50_000)

    spray(zone, guid, foe, @overload)
    assert eventually(fn -> count(id, @overload_mission) == 1 end, 10_000)
    assert health(zone, foe) > 0
  end

  test "SWAT: Stimulus Pack-Age! (3256) names no target: a use of the stimpack counts one", %{
    id: id
  } do
    {zone, guid} = start(id, @grimvault, 50)
    use_beacon(zone, guid, @stimpack_beacon)
    assert eventually(fn -> started?(id, @stimpack_mission) end, 10_000)
    # (Spell4Casting: for a Soldier at half health or less, Prerequisite 20514)
    :sys.replace_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), 1)), fn state ->
      update_in(state.entities[guid], &%{&1 | health: div(&1.max_health, 4)})
    end)

    spray(zone, guid, 0, @stimpack)
    assert eventually(fn -> count(id, @stimpack_mission) == 1 end, 10_000)
    Process.sleep(1_000)
    assert count(id, @stimpack_mission) == 1
  end

  test "SWAT: Deep Water Devolver (1333): the hit counts, the death after it does not", %{id: id} do
    {zone, guid} = start(id, @whitevale, 27)
    {world_id, _} = zone
    use_beacon(zone, guid, @devolver_beacon)
    assert eventually(fn -> started?(id, @devolver_mission) end, 10_000)

    foe =
      spawn_creature(world_id, ahead(8.0),
        creature_id: @leviathan,
        faction: 166,
        level: 27,
        health: 50_000
      )

    spray(zone, guid, foe, @devolver)
    assert eventually(fn -> count(id, @devolver_mission) == 1 end, 10_000)
    assert health(zone, foe) > 0

    Instance.damage_creature(zone, foe, guid, 1_000_000)
    assert eventually(fn -> health(zone, foe) == 0 end, 5_000)
    Process.sleep(500)
    assert count(id, @devolver_mission) == 1

    # One killed without the tool still counts.
    other =
      spawn_creature(world_id, ahead(9.0),
        creature_id: @leviathan,
        faction: 166,
        level: 27,
        health: 100
      )

    Instance.damage_creature(zone, other, guid, 1_000_000)
    assert eventually(fn -> count(id, @devolver_mission) == 2 end, 5_000)
  end

  describe "which spells count" do
    test "the extinguisher counts by the spell its cone casts" do
      assert @extinguisher_mission in SwatTools.missions(@doused)
      proxies = Store.get_spell4_effects(@extinguisher)
      assert proxies != [] and not Enum.any?(proxies, &SwatTools.lands?/1)
    end

    test "the extinguisher's cone is for the mission's plants" do
      {:ok, spell} = Store.get(:spells, @extinguisher)
      assert {:group, [], creatures} = BezgelorWorld.Spell.AoeTargets.disposition(spell)
      assert Enum.sort(creatures) == [@ashthorn, @scorched_ashthorn, @tangleroot]
    end

    test "every SWAT tool has a spell that takes effect on a target, but for the ones named" do
      # 1521's only summons a decoy. 3256 is for the Soldier alone. 2424: see `SwatTools`.
      without =
        for %{pathMissionTypeEnum: 7, id: id} <- Store.list(:path_missions),
            %{spell: tool} when is_integer(tool) <- [Paths.soldier_mission(id)],
            spells = BezgelorWorld.Spell.EffectCoverage.closure([tool]),
            not Enum.any?(spells, fn s -> id in SwatTools.missions(s) and hits?(s) end),
            do: id

      assert Enum.sort(without) == [1521, 2424, 3256]
      # Orbital Strike (GitHub #4332): the tool signals its own caster, and the server casts the strike, 44881, for it.
      for mission <- [1110, 1121], do: assert(mission in SwatTools.missions(44_881))
    end

    test "a mission whose tool has effect 119 is not counted here" do
      assert SwatTools.missions(42_373) == []
    end

    test "the Fluff spell that comes with a tool's damage does not count beside it" do
      assert 3157 in SwatTools.missions(56_603)
      assert SwatTools.missions(58_413) == []
    end
  end

  defp hits?(spell) do
    spell
    |> Store.get_spell4_effects()
    |> Enum.any?(&(SwatTools.lands?(&1) and Bitwise.band(&1.targetFlags, 6) != 0))
  end

  # As the client sees it: the display of the row's creature, and friendly to all (faction 219).
  defp calmed?(zone, unit) do
    case Instance.get_creature(zone, unit) do
      %{auras: auras, spawn_def: %{faction2: faction}} ->
        faction == 219 and Enum.any?(Map.values(auras), &is_integer(&1[:look]))

      _ ->
        false
    end
  end

  # ... and it looks like this creature.
  defp calmed?(zone, unit, like) do
    {:ok, %{creature2DisplayGroupId: group}} = Store.get_creature_full(like)
    display = Store.display_info_for_group(group)
    %{auras: auras} = Instance.get_creature(zone, unit)
    calmed?(zone, unit) and Enum.any?(Map.values(auras), &(&1[:look] == display))
  end

  defp gone?(zone, unit) do
    case Instance.get_creature(zone, unit) do
      nil -> true
      creature -> Map.get(creature, :despawned, false)
    end
  end
end
