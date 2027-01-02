defmodule BezgelorWorld.Zone.SoldierToolsTest do
  @moduledoc """
  Six tools of the Soldiers' SWAT missions, pressed from the path tracker in a real zone (GitHub #4332, #3864): the
  Orbital Strike (1110 and 1121, Whitevale), the lightning staff (1723, Celestion), the Field Zapper 2000 (1188,
  Deradune), the Electro-Crowd Control 7000 (1720, Ellevar), the fire extinguisher (1711, Celestion) and the stimpack
  (3256, Grimvault). Every packet is checked by the client oracle (ScriptCase).
  """
  use BezgelorWorld.ScriptCase

  import BezgelorWorld.CombatCase, only: [ahead: 3, spawn_creature: 3]

  alias BezgelorWorld.Path.MemoryStore

  @moduletag :path_missions
  @moduletag timeout: 180_000

  @exile 167
  @dominion 166
  @here {1000.0, 10.0, 1000.0}
  @far_off {1040.0, 10.0, 1000.0}
  @health 100_000

  # A Soldier with `mission` started: its tool is on their path tracker.
  defp soldier(zone, id, mission, zone_id, faction) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_mission(id, %{
      mission_id: mission,
      completed: false,
      objective_flags: 0,
      state_flags: 1
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: @here,
        character: [active_path: 0, world_zone_id: zone_id, faction_id: faction, level: 20]
      )

    health(zone, guid, 1_000_000, 1_000_000)
    collect_packets(300)
    guid
  end

  defp health(zone, guid, health, max),
    do: :ok = Instance.update_entity(zone, guid, &%{&1 | health: health, max_health: max})

  # A unit that stands where it is put and does not fight, unless `fights` says so.
  defp foe({world, _} = zone, creature_id, faction, position, fights \\ false) do
    guid =
      spawn_creature(world, position,
        creature_id: creature_id,
        faction: faction,
        level: 10,
        health: @health
      )

    unless fights,
      do: :ok = Instance.update_creature(zone, guid, &Map.put(&1, :auto_attack, false))

    guid
  end

  defp press(zone, guid, spell, target \\ 0),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: spell,
        target_id: target,
        client_cast_id: System.unique_integer([:positive])
      })

  defp left(zone, guid), do: Instance.get_creature(zone, guid).entity.health
  defp hurt?(zone, guid), do: left(zone, guid) < @health
  defp count(id, mission), do: MemoryStore.dump(id).missions[mission].objective_flags

  defp go_to(zone, guid, position),
    do: Instance.player_moved(zone, guid, position, {0.0, 0.0, 0.0})

  # Dash Forward (25295) stops the dasher's own casts when it executes.
  defp dash(zone, guid) do
    Instance.change_vital(zone, guid, BezgelorWorld.Spell.Vital.dash(), 200)
    Instance.mobility(zone, guid, {:dash, 1})
    collect_packets_for(500)
  end

  defp ready_again({world_id, instance_id}, guid) do
    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      update_in(
        state.player_info[guid].caster,
        &%{&1 | cooldowns: %{}, shared_cooldowns: %{}, global_cooldowns: %{}}
      )
    end)
  end

  # The Go of `spell`: it went off.
  defp await_go(spell) do
    receive do
      {:sent, :server_spell_go, _, verdict} -> assert verdict == :ok
    after
      8_000 -> flunk("#{spell} never went off")
    end
  end

  # SWAT: Air Superiority. Outbreak Fen is WorldZone 1965; a Squirg Zombie is one of its targets.
  for {mission, faction} <- [{1110, @exile}, {1121, @dominion}] do
    test "the Orbital Strike (#{mission}) comes down where the locator was put, 5 s on" do
      zone = start_zone()
      guid = soldier(zone, 9_245_000 + unquote(mission), unquote(mission), 1965, unquote(faction))
      {x, y, z} = @here
      near = foe(zone, 24_039, 874, {x + 6.0, y, z})
      outside = foe(zone, 24_039, 874, {x + 16.0, y, z})
      {x, y, z} = @far_off
      beside = foe(zone, 24_039, 874, {x + 3.0, y, z})

      press(zone, guid, 39_095)
      await_go(39_095)
      went = System.monotonic_time(:millisecond)
      go_to(zone, guid, @far_off)
      dash(zone, guid)
      assert eventually(fn -> hurt?(zone, near) end, 10_000), "the strike hit nobody"
      assert System.monotonic_time(:millisecond) - went > 3_000, "it came at once"
      collect_packets_for(1_000)
      refute hurt?(zone, outside), "more than 10 m from the locator"
      refute hurt?(zone, beside), "it came down where the Soldier had gone"
    end
  end

  test "the lightning staff (1723) shields the Soldier with a unit selected and with none, and strikes who hits them" do
    for {id, selected?} <- [{9_245_001, true}, {9_245_002, false}] do
      zone = start_zone()
      guid = soldier(zone, id, 1723, 248, @exile)
      {x, y, z} = @here
      draken = foe(zone, 30_333, 1249, {x + 3.0, y, z}, true)

      press(zone, guid, 51_752, if(selected?, do: draken, else: 0))
      await_go(51_752)
      refute left(zone, draken) < @health - 1_000
      # (it hits back)
      damage(zone, draken, guid, 10)

      assert eventually(fn -> left(zone, draken) < @health - 5_000 end, 10_000),
             "selected: #{selected?}, left: #{left(zone, draken)}"
    end
  end

  test "the Field Zapper 2000 (1188) stays where it was set down, with nobody selected" do
    zone = start_zone()
    guid = soldier(zone, 9_245_003, 1188, 483, @dominion)
    {x, y, z} = @here
    # (one of the mission's terminites loses 45 % at a pulse, another unit 5 %)
    terminite = foe(zone, 24_857, 1409, {x + 5.0, y, z})
    # (hostile to the Dominion, as the draken of the other tests are not)
    other = foe(zone, 30_541, 340, {x, y, z + 5.0})
    {x, y, z} = @far_off
    beside = foe(zone, 24_857, 1409, {x + 3.0, y, z})

    press(zone, guid, 39_140)
    assert eventually(fn -> hurt?(zone, other) and hurt?(zone, terminite) end, 8_000)
    assert left(zone, terminite) < left(zone, other)
    assert [_] = creatures_of(zone, 25_319, @here, 1.0), "the device stands there"

    go_to(zone, guid, @far_off)
    dash(zone, guid)
    before = left(zone, other)

    assert eventually(fn -> left(zone, other) < before end, 4_000),
           "it stopped as the Soldier left with a dash"

    collect_packets_for(2_500)
    refute hurt?(zone, beside), "it went along with the Soldier"

    # 20 s, and the device is gone with it.
    assert eventually(fn -> creatures_of(zone, 25_319, @here, 1.0) == [] end, 30_000)
    after_it = left(zone, other)
    collect_packets_for(2_500)
    assert left(zone, other) == after_it
    refute hurt?(zone, beside)
  end

  test "the Electro-Crowd Control 7000 (1720) hits its target and the three nearest to it" do
    zone = start_zone()
    guid = soldier(zone, 9_245_004, 1720, 37, @dominion)
    {x, y, z} = @here

    # (its count is 3, and of the units beside the one it is cast at: `AoeTargets.counts_others?/1`)
    [target, one, two, three, fourth] =
      for m <- [10.0, 11.5, 13.0, 14.5, 16.0], do: foe(zone, 30_541, 340, {x + m, y, z})

    press(zone, guid, 34_695, target)

    assert eventually(fn -> Enum.all?([target, one, two, three], &hurt?(zone, &1)) end, 8_000),
           inspect(for guid <- [target, one, two, three, fourth], do: left(zone, guid))

    collect_packets_for(1_000)
    refute hurt?(zone, fourth), "a fourth beside its target"
  end

  test "the fire extinguisher (1711) puts burning plants out: each counts once and goes; no other unit does" do
    scripts =
      for {module, args} <- BezgelorWorld.Script.Registry.lookup(:spell, 34_716),
          do: {:spell, [34_716], module, args}

    assert [_] = scripts
    zone = start_zone(scripts: scripts)
    id = 9_245_005
    guid = soldier(zone, id, 1711, 248, @exile)
    ashthorn = foe(zone, 30_416, 502, ahead(@here, 0.0, 5.0))
    tangleroot = foe(zone, 30_437, 498, ahead(@here, 0.0, 9.0))
    draken = foe(zone, 30_333, 1249, ahead(@here, 0.0, 7.0))
    behind = foe(zone, 30_417, 502, ahead(@here, :math.pi(), 5.0))

    press(zone, guid, 34_673)
    assert eventually(fn -> count(id, 1711) == 2 end, 6_000), "counted: #{count(id, 1711)}"
    # (calmed: friendly to all, so nobody attacks it any more)
    assert eventually(fn -> Instance.get_creature(zone, ashthorn).spawn_def.faction2 == 219 end, 2_000)

    # They go 4 s later, while the foam still sprays. (Nobody is counted twice.)
    gone? = fn guid ->
      match?(nil, Instance.get_creature(zone, guid)) or
        Instance.get_creature(zone, guid).ai.state == :dead or
        guid not in Enum.map(Instance.creatures_in_range(zone, @here, 50.0), & &1.entity.guid)
    end

    assert eventually(fn -> gone?.(ashthorn) and gone?.(tangleroot) end, 5_000)
    collect_packets_for(4_000)
    assert count(id, 1711) == 2
    # (whoever comes back burns and fights as before)
    for guid <- [ashthorn, tangleroot],
        do: refute(Map.has_key?(Instance.get_creature(zone, guid) || %{}, :script_flags))

    refute hurt?(zone, draken)
    refute gone?.(behind)
    assert script_errors(zone) == []
  end

  test "the stimpack (3256) counts each use, and a refused one not" do
    zone = start_zone()
    id = 9_245_006
    guid = soldier(zone, id, 3256, 2228, @exile)

    # (only below half health)
    press(zone, guid, 63_262)
    collect_packets_for(2_500)
    assert count(id, 3256) == 0

    for n <- 1..2 do
      health(zone, guid, 400_000, 1_000_000)
      ready_again(zone, guid)
      press(zone, guid, 63_262)
      assert eventually(fn -> count(id, 3256) == n end, 5_000)
      collect_packets_for(1_000)
      assert count(id, 3256) == n
    end
  end
end
