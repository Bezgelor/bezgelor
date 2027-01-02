defmodule BezgelorWorld.Quest.ComingDownHardTest do
  @moduledoc """
  "Coming Down Hard" (5390, Dominion, Whitevale; #1385, reports 454, 2415, 3420): the Experimental Jetpack (Creature2
  45090) carries the player to the roof of the middle watchtower and does "Access the Watchtowers" (8079), which gives
  the rocket launcher (Spell4 44248) for "Launch Rockets" (7977). Neither did anything before.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Scripts.ComingDownHard

  @quest 5390
  @jetpack 45_090
  @launcher 44_248
  @launch_rockets 7_977
  @falling_jetpack 44_242
  @deadly 37_545
  @yard {1243.9, -945.9, 194.5}
  @jetpack_at {1243.9, -945.9, 192.5}
  @roof {1216.0, -858.6, 234.3}
  @inmates_at {1163.0, -946.4, 179.1}
  # The captured Watchtower units of the middle tower: on the roof, and on the floor below it.
  @watchtower 47_286
  @watchtower_at {1215.786, -859.8022, 233.721}
  @lower_floor {1215.768, -905.4, 233.626}

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        scripts: [
          {:map, :all, ComingDownHard, nil},
          {:spell, [@launcher], ComingDownHard.Rocket, nil}
        ]
      )

    {:ok, id: id, zone: zone}
  end

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 0, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  defp enter_on(c, progress, position) do
    MemoryStore.save_quest(c.id, %{
      id: @quest,
      state: 1,
      flags: 0,
      objectives: progress,
      reset: nil
    })

    guid =
      enter(c.zone, connection(),
        id: c.id,
        position: position,
        character: [level: 24, faction_id: 166, class: 1],
        health: 100_000
      )

    collect_packets(200)
    guid
  end

  defp use_jetpack(c, guid) do
    {world_id, 1} = c.zone
    jetpack = spawn_creature(world_id, @jetpack_at, creature_id: @jetpack, faction: 219)
    Instance.activate_unit(c.zone, guid, jetpack, :cast, 1)
  end

  defp position(zone, guid), do: :sys.get_state(pid(zone)).entities[guid].position

  defp pid({w, i}), do: GenServer.whereis(Instance.via_tuple(w, i))

  defp health(zone, guid), do: Instance.get_creature(zone, guid).entity.health

  defp auras(zone, guid),
    do: ((Instance.spell_state(zone, guid) || %{})[:auras] || []) |> Enum.map(& &1.spell4_id)

  test "the jetpack carries the player to the roof and does the step", c do
    guid = enter_on(c, [1, 0, 0], @yard)
    use_jetpack(c, guid)

    assert eventually(fn -> progress(c.id) == [1, 1, 0] end, 12_000), inspect(progress(c.id))
    {x, y, z} = position(c.zone, guid)
    {rx, ry, rz} = @roof
    assert abs(x - rx) < 2.0 and abs(y - ry) < 2.0 and abs(z - rz) < 2.0
    assert script_errors(c.zone) == []
  end

  test "it does nothing before the guard has been spoken to", c do
    guid = enter_on(c, [0, 0, 0], @yard)
    use_jetpack(c, guid)
    Process.sleep(7_000)
    assert progress(c.id) == [0, 0, 0]
    {_x, y, _z} = position(c.zone, guid)
    assert y < -940.0
  end

  test "who leaves the roof falls without harm", c do
    guid = enter_on(c, [1, 1, 0], @roof)
    Process.sleep(1_500)
    refute @falling_jetpack in auras(c.zone, guid)

    fall(c, guid, {1238.5, -862.0, 234.3}, 45)

    assert @falling_jetpack in auras(c.zone, guid),
           "44242 takes the falling damage away for as long as the player falls"

    assert script_errors(c.zone) == []
  end

  defp put_at(c, guid, position),
    do: :ok = Instance.update_entity(c.zone, guid, &%{&1 | position: position})

  # A fall as the client reports it: a step every 100 ms, `depth` metres in all, over 1.5 s. The aura (44242) lasts
  # while its holder moves (Spell4Aura prerequisiteIdTargetPersistence 9185).
  defp fall(c, guid, {x, y, z}, depth) do
    for step <- 1..15 do
      Instance.player_moved(c.zone, guid, {x, y - depth * step / 15, z}, nil)
      Process.sleep(100)
    end
  end

  test "each further fall of the way down is without harm, until the player is on the ground",
       c do
    guid = enter_on(c, [1, 1, 0], @roof)
    falling? = fn -> @falling_jetpack in auras(c.zone, guid) end

    # Off the roof, onto the floor 46 m below it. Standing there does not renew the aura.
    {x, y, z} = @lower_floor
    fall(c, guid, {x, y + 45, z}, 45)
    assert falling?.()
    assert eventually(fn -> not falling?.() end, 8_000)
    Process.sleep(1_500)
    refute falling?.()

    # On down from there.
    fall(c, guid, @lower_floor, 15)
    assert falling?.()

    # On the ground it is over: walking down to the yard gives nothing more.
    put_at(c, guid, {x, -927.0, z})
    assert eventually(fn -> not falling?.() end, 8_000)
    put_at(c, guid, @yard)
    Process.sleep(1_500)
    refute falling?.()
    assert script_errors(c.zone) == []
  end

  test "who comes back into the world on the lower floor still falls without harm", c do
    guid = enter_on(c, [1, 1, 0], @lower_floor)
    Process.sleep(1_000)
    refute @falling_jetpack in auras(c.zone, guid)
    fall(c, guid, @lower_floor, 15)
    assert @falling_jetpack in auras(c.zone, guid)
    assert script_errors(c.zone) == []
  end

  test "the launcher comes with the watchtower, and killing counts without it" do
    refute {@launcher, @launch_rockets} in Abilities.wanted(log([1, 0, 0]))
    refute {@launcher, @launch_rockets} in Abilities.wanted(log([1, 0, 9]))
    assert {@launcher, @launch_rockets} in Abilities.wanted(log([1, 1, 9]))
    refute {@launcher, @launch_rockets} in Abilities.wanted(log([1, 1, 15]))

    {:ok, info} = BezgelorWorld.Quest.Info.get(@quest)
    step = Enum.find(info.objectives, &(&1.id == @launch_rockets))
    assert ObjectiveRules.matches?(step, {:kill, @deadly}, [6203])
  end

  defp fire(c, guid) do
    Instance.cast_objective_ability(c.zone, guid, %{
      spell4_id: @launcher,
      target_id: 0,
      client_cast_id: 9,
      ground_position: @inmates_at
    })
  end

  test "the launcher is refused away from the tower", c do
    {world_id, 1} = c.zone
    opts = [creature_id: @deadly, faction: 171, health: 20_000, level: 24]
    inmate = spawn_creature(world_id, @inmates_at, opts)
    spawn_creature(world_id, @watchtower_at, creature_id: @watchtower, faction: 219)

    guid = enter_on(c, [1, 1, 0], @yard)
    fire(c, guid)
    # (2 s of cast, 2 s of flight, and the 5 s cooldown of a cast that was let through)
    Process.sleep(9_000)
    assert progress(c.id) == [1, 1, 0]
    assert health(c.zone, inmate) == 20_000

    # The same player on the roof.
    put_at(c, guid, @roof)
    fire(c, guid)
    assert eventually(fn -> progress(c.id) == [1, 1, 1] end, 10_000), inspect(progress(c.id))
    assert script_errors(c.zone) == []
  end

  # An extracted Spell4Casting without the caster's prerequisite, as exports before that column are (`with?` false),
  # or with it, for this one spell.
  defp casting_row(with?) do
    table = :bezgelor_data_spell4_casting
    before = :ets.lookup(table, @launcher)

    row =
      @launcher
      |> BezgelorData.Store.get_spell4_casting()
      |> Map.delete(:prerequisiteIdCasterCast)

    :ets.insert(
      table,
      {@launcher, if(with?, do: Map.put(row, :prerequisiteIdCasterCast, 18_125), else: row)}
    )

    on_exit(fn ->
      :ets.delete(table, @launcher)
      :ets.insert(table, before)
    end)
  end

  # Prerequisite 18125: a Watchtower within 25 m of the caster. The player is told, with the client's own result.
  for with? <- [true, false] do
    test "a shot away from the tower is refused with a message (prerequisite in the table: #{with?})",
         c do
      casting_row(unquote(with?))
      {world_id, 1} = c.zone
      spawn_creature(world_id, @watchtower_at, creature_id: @watchtower, faction: 219)

      results = fn ->
        for {:server_spell_cast_result, payload} <- collect_packets_for(1_000),
            do: BezgelorWorld.AmpWire.cast_result(payload)
      end

      guid = enter_on(c, [1, 1, 0], @yard)
      fire(c, guid)
      # PrereqCasterCast
      assert {9, @launcher, 0x97} in results.()

      put_at(c, guid, @roof)
      fire(c, guid)
      refute Enum.any?(results.(), &match?({_, @launcher, 0x97}, &1))
      assert script_errors(c.zone) == []
    end
  end

  test "a rocket fells the inmates in its circle, two seconds after the shot, and each counts",
       c do
    {world_id, 1} = c.zone
    {x, y, z} = @inmates_at
    opts = [creature_id: @deadly, faction: 171, health: 20_000, level: 24]
    near = for d <- [0.0, 4.0], do: spawn_creature(world_id, {x + d, y, z}, opts)
    far = spawn_creature(world_id, {x + 40.0, y, z}, opts)
    spawn_creature(world_id, @watchtower_at, creature_id: @watchtower, faction: 219)

    guid = enter_on(c, [1, 1, 0], @roof)

    fire(c, guid)

    assert eventually(fn -> progress(c.id) == [1, 1, 2] end, 10_000), inspect(progress(c.id))
    for unit <- near, do: assert(health(c.zone, unit) == 0)
    assert health(c.zone, far) == 20_000

    # The spell runs in three phases: one shot, one rocket.
    Process.sleep(3_000)
    assert progress(c.id) == [1, 1, 2]
    assert script_errors(c.zone) == []
  end
end
