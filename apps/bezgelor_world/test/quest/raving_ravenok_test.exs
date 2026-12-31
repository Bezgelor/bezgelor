defmodule BezgelorWorld.Quest.RavingRavenokTest do
  @moduledoc """
  "Raving Ravenok" (Quest2 6597, Ellevar; GitHub #2260, #3847), whose two steps `BezgelorWorld.Scripts.RavingRavenok` runs as
  two recordings of the retail quest show them.

    * 12876: the thrown bait (Spell4 36683) puts the shore's own ravenok on a rope, 5 s later it follows and slows the player, and
      at Mistymurk Road each runs to its own place beside Dio and counts there. It was a private copy before, all of them
      counted at once and vanished, and nothing stood in the camp afterwards.
    * 12906: Goldy stood at the step's marker from the start and one press did the step. She comes out of the trees once the Veggie
      Bait lies on the Bait Rock, fights, and gives up.

  The shore is not quiet: hostile slimers and snoglugs walk about there (#1291) and notice a player at 12 m, and the
  client's own condition for the bait (Spell4Conditions 14) refuses it in combat. `setup` holds these two kinds at
  their places so that the other tests are about the catch alone; "in a fight the bait is refused" is about the fight.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.{ServerStoryPanelCustomShow, ServerUnitInUse}
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}
  alias BezgelorWorld.Scripts.RavingRavenok
  alias BezgelorWorld.Spell.{Auras, Caster}

  @quest 6597
  @catch_step 12_876
  @bait_spell 36_683
  @slowed 37_625
  @rope 80_454
  @ravenok 33_483
  # The hostile neighbors that walk about on the shore: Murkshore Snoglug and Mistymurk Slimer.
  @snoglug 46_054
  @slimer 61_511
  # CastResult: the caster's cast prerequisite (12422) is not met; the server asks it after the cooldown (0x0F).
  @prerequisite_caster 0x97
  # CastResult: the caster is in combat, which the bait's own condition (Spell4Conditions) does not allow.
  @in_combat 0x3B
  # The bait's 4 s cooldown starts when its 1 s cast goes off, inside `throw_bait/3`.
  @cooldown_ms 4_200
  @dominion 166
  @bait 32_499
  @tame 33_660
  @fluffy 33_552
  @coco 33_550
  @camp_goldy 33_549
  @goldy 33_665
  @rock 60_069
  @veggie 33_669
  @road_zone 4289
  @shore_zone 1749
  @rock_place {-2337.5, -746.4, -2975.3}
  # WorldLocation2 25805 "Mistymurk Shore" (110 m) and 25807 in the camp; no Escaped Ravenok spawns
  # within 80 m of the camp.
  @shore {-2501.0, -797.0, -3079.1}
  @camp {-2477.0, -763.8, -2944.1}

  defmodule Thrower do
    @moduledoc "Has a hostile ravenok that never swings cast one spell at a player."
    use BezgelorWorld.Script, map: :none

    @impl true
    def on_timer({:cast, unit, spell4_id, player}, _data, _ctx),
      do: [
        {:set_flags, unit, %{passive: true}},
        {:set_faction, unit, 1059},
        {:cast, unit, spell4_id, player}
      ]
  end

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, log_row([0, 0]))

    zone =
      start_zone(
        world_id: 22,
        instance_id: 866_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, :all, RavingRavenok, nil},
          {:map, :all, Thrower, nil},
          {:spell, [@bait_spell], RavingRavenok.Bait, nil},
          {:creature, [@goldy], RavingRavenok.Goldy, nil},
          {:creature, [@rock], RavingRavenok.Rock, 60.0}
        ]
      )

    # The hostile neighbors stay at their places here (see the moduledoc).
    later = System.monotonic_time(:millisecond) + 600_000

    for walker <- walkers(zone),
        do: Instance.update_creature(zone, walker.entity.guid, &Map.put(&1, :wander_at, later))

    guid =
      enter(zone, connection(),
        id: id,
        position: @shore,
        character: [level: 9, faction_id: @dominion, race: 5]
      )

    {:ok, id: id, zone: zone, guid: guid}
  end

  test "Throw Splorg Bait is the catch's ability on the tracker while it is open" do
    assert ZoneAbilities.spell_for(@catch_step) == @bait_spell
    assert ZoneAbilities.radius(@bait_spell) == 30.0
    assert {@bait_spell, @catch_step} in Abilities.wanted(QuestLog.new([log_row([3, 0])]))
    refute Abilities.allowed?(QuestLog.new([log_row([5, 0])]), @bait_spell)
  end

  test "killing an Escaped Ravenok does not catch it", %{id: id, zone: zone, guid: guid} do
    [ravenok | _] = wild(zone)
    damage(zone, ravenok.entity.guid, guid, 1_000_000)
    assert eventually(fn -> not alive?(zone, ravenok.entity.guid) end, 3_000)
    Process.sleep(500)
    assert objectives(id) == [0, 0]
  end

  test "a thrown bait puts the ravenok itself on a rope, and 5 s later it follows and slows", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    [a | _] = wild(zone)
    unit = a.entity.guid
    throw_bait(zone, guid, a)

    assert eventually(fn -> cast?(zone, @rope) end, 2_500), "the rope"

    assert eventually(fn -> creatures_of(zone, @bait, @shore, 250.0) != [] end, 2_500),
           "the bait lies there"

    assert slowed(zone, guid) == 0, "nothing slows while it eats"

    assert eventually(
             fn ->
               Enum.any?(creatures_of(zone, @bait, @shore, 250.0), &(&1.ai.state == :dead))
             end,
             3_000
           ),
           "the player's blow bursts it"

    assert faction(zone, unit) == 1053, "still wild"
    assert eventually(fn -> slowed(zone, guid) == 1 end, 5_000)
    assert faction(zone, unit) == 219

    assert eventually(fn -> creatures_of(zone, @bait, @shore, 250.0) == [] end, 1_000),
           "the bait is gone"

    {x, y, z} = a.entity.position
    to = {x + 20.0, y, z}
    Instance.player_moved(zone, guid, to, nil)
    assert eventually(fn -> distance(position(zone, unit), to) < 8.0 end, 8_000)
    assert objectives(id) == [0, 0], "the catch alone counts nothing"
  end

  # The server holds a cast open for a minute at most, and the client draws the rope only while it is.
  test "the rope is cast again while the ravenok is led, and not after that", %{
    zone: zone,
    guid: guid
  } do
    [a | _] = wild(zone)
    unit = a.entity.guid
    throw_bait(zone, guid, a)
    assert eventually(fn -> slowed(zone, guid) == 1 end, 8_000)
    assert [first] = ropes(zone, unit)
    assert Keyword.get(first, :hold_facing), "it eats: it goes on looking at its bait"
    assert Keyword.get(first, :hold_finish_ms) == 60_000

    trigger(zone, "RavingRavenok", :on_timer, [{:rope, unit}, guid])
    assert eventually(fn -> length(ropes(zone, unit)) == 2 end, 2_000)

    assert Enum.any?(ropes(zone, unit), &(Keyword.get(&1, :hold_facing) == false)),
           "led: it looks at the player"

    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> led(zone, guid) == [] end, 3_000)
    trigger(zone, "RavingRavenok", :on_timer, [{:rope, unit}, guid])
    _ = Instance.info(zone)
    assert length(ropes(zone, unit)) == 2
  end

  test "each runs to its own place at Mistymurk Road and counts there, and the slow ends at once",
       %{id: id, zone: zone, guid: guid} do
    [a, b | _] = wild(zone)
    throw_bait(zone, guid, a)
    Process.sleep(@cooldown_ms)
    throw_bait(zone, guid, b)
    assert eventually(fn -> slowed(zone, guid) == 2 end, 8_000), "a stack for each"

    lead(zone, guid, @camp)
    Instance.zone_entered(zone, guid, @road_zone)
    assert eventually(fn -> slowed(zone, guid) == 0 end, 1_000)
    assert objectives(id) == [0, 0]
    assert eventually(fn -> objectives(id) == [2, 0] end, 15_000), inspect(objectives(id))
    assert script_state(zone, "RavingRavenok").led == %{}
    refute alive?(zone, a.entity.guid)
    refute alive?(zone, b.entity.guid)
  end

  test "the camp fills up with the quest's progress", %{id: id, zone: zone} do
    seen = fn progress, state ->
      player = id + 1_000_000 + System.unique_integer([:positive])
      MemoryStore.reset(player)
      on_exit(fn -> MemoryStore.reset(player) end)
      MemoryStore.save_quest(player, %{log_row(progress) | state: state})

      guid =
        enter(zone, connection(),
          id: player,
          position: @camp,
          character: [level: 9, faction_id: @dominion, race: 5]
        )

      gated = state(zone).player_info[guid].gated_units

      for creature <- [@tame, @fluffy, @coco, @camp_goldy] do
        zone |> creatures_of(creature, @camp, 40.0) |> Enum.count(&(&1.entity.guid not in gated))
      end
    end

    assert seen.([0, 0], 1) == [0, 0, 0, 0]
    assert seen.([1, 0], 1) == [1, 0, 0, 0]
    assert seen.([3, 0], 1) == [3, 0, 0, 0]
    assert seen.([4, 0], 1) == [3, 1, 0, 0]
    assert seen.([5, 0], 1) == [3, 1, 1, 0]
    assert seen.([5, 1], 2) == [3, 1, 1, 1]
    assert seen.([5, 1], 3) == [3, 1, 1, 1]
  end

  test "another player's bait at a led ravenok only says that it is leashed", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    [a | _] = wild(zone)
    throw_bait(zone, guid, a)

    other = id + 1
    MemoryStore.reset(other)
    on_exit(fn -> MemoryStore.reset(other) end)
    MemoryStore.save_quest(other, log_row([0, 0]))

    second =
      enter(zone, connection(),
        id: other,
        position: @shore,
        character: [level: 9, faction_id: @dominion, race: 5]
      )

    Instance.set_target(zone, second, a.entity.guid)
    throw_bait(zone, second, a)

    assert_action(zone, {:packet, ^second, %ServerStoryPanelCustomShow{}})
    assert Map.keys(script_state(zone, "RavingRavenok").led) == [guid]
  end

  test "a sixth is not caught while five are led", %{zone: zone, guid: guid} do
    six = zone |> wild() |> Enum.take(6)
    assert length(six) == 6

    {five, [sixth]} = Enum.split(six, 5)

    for ravenok <- five do
      throw_bait(zone, guid, ravenok)
      assert caught?(zone, guid, ravenok)
      assert bait_ready?(zone, guid)
    end

    # The sixth, before the fifth follows and slows: the script counts those on a rope.
    throw_bait(zone, guid, sixth)
    assert eventually(fn -> slowed(zone, guid) == 5 end, 8_000)
    assert length(led(zone, guid)) == 5
    refute sixth.entity.guid in led(zone, guid)

    # And with the five stacks, not for the cooldown.
    assert bait_ready?(zone, guid)
    collect_packets_for(100)
    throw_bait(zone, guid, sixth)
    assert [@prerequisite_caster] = bait_results(collect_packets_for(200))
    assert length(led(zone, guid)) == 5
    assert slowed(zone, guid) == 5

    # The hostile neighbors were held all the while: none has walked, none has a walk due.
    soon = System.monotonic_time(:millisecond) + 300_000
    assert walkers(zone) != []

    assert [] =
             for(
               c <- walkers(zone),
               c.wander_at < soon or distance(c.entity.position, c.spawn_position) > 0.5,
               do: {c.entity.creature_id, c.spawn_position, c.entity.position}
             )
  end

  test "in a fight the bait is refused and nothing is lost; after it the same throw works", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    [a, _b, c | _] = wild(zone)
    throw_bait(zone, guid, a)
    assert caught?(zone, guid, a)
    assert eventually(fn -> slowed(zone, guid) == 1 end, 8_000)
    assert bait_ready?(zone, guid)

    # The slimer beside the third ravenok attacks; the player throws from there.
    slimer =
      zone
      |> creatures_of(@slimer, @shore, 200.0)
      |> Enum.min_by(&distance(&1.entity.position, c.entity.position))

    {x, y, z} = slimer.entity.position
    Instance.player_moved(zone, guid, {x - 3.0, y, z}, nil)
    assert eventually(fn -> fighting?(zone, guid) end, 5_000)

    collect_packets_for(100)
    cast_bait(zone, guid, c)
    assert [@in_combat] = bait_results(collect_packets_for(1_300))
    assert led(zone, guid) == [a.entity.guid]
    assert slowed(zone, guid) == 1
    assert objectives(id) == [0, 0]

    damage(zone, slimer.entity.guid, guid, 1_000_000)
    assert eventually(fn -> not fighting?(zone, guid) end, 10_000)
    cast_bait(zone, guid, c)
    assert caught?(zone, guid, c)
    assert eventually(fn -> slowed(zone, guid) == 2 end, 8_000)
    assert length(led(zone, guid)) == 2
  end

  for how <- [:abandons, :leaves] do
    test "a player who #{how} lets the ravenok go", %{zone: zone, guid: guid} do
      [a | _] = wild(zone)
      throw_bait(zone, guid, a)
      assert eventually(fn -> slowed(zone, guid) == 1 end, 8_000)

      if unquote(how) == :abandons do
        Instance.quest_abandon(zone, guid, @quest)
        assert eventually(fn -> slowed(zone, guid) == 0 end, 2_000)
      else
        Instance.leave(zone, guid)
      end

      assert eventually(fn -> script_state(zone, "RavingRavenok").led == %{} end, 3_000)
      refute alive?(zone, a.entity.guid)
    end
  end

  test "a ravenok its player runs away from is let go", %{zone: zone, guid: guid} do
    [a | _] = wild(zone)
    throw_bait(zone, guid, a)
    assert eventually(fn -> slowed(zone, guid) == 1 end, 8_000)
    {x, y, z} = a.entity.position
    Instance.player_moved(zone, guid, {x + 300.0, y, z}, nil)
    assert eventually(fn -> slowed(zone, guid) == 0 end, 3_000)
    assert script_state(zone, "RavingRavenok").led == %{}
  end

  test "how to throw is told once, within the step's circle", %{zone: zone, guid: guid} do
    {x, y, z} = @shore
    Instance.player_moved(zone, guid, {x - 130.0, y, z}, nil)
    Instance.zone_entered(zone, guid, @shore_zone)
    Process.sleep(1_500)
    assert panels(zone, guid) == 0, "outside the circle"

    Instance.player_moved(zone, guid, {x - 90.0, y, z}, nil)
    assert eventually(fn -> panels(zone, guid) == 1 end, 3_000)
    Instance.zone_entered(zone, guid, @road_zone)
    Instance.zone_entered(zone, guid, @shore_zone)
    Process.sleep(1_500)
    assert panels(zone, guid) == 1, "once"
  end

  for how <- [:returned, :let_go, :let_go_at_once] do
    test "one that is #{how} comes back on the shore as the wild ravenok it was", %{
      zone: zone,
      guid: guid
    } do
      [a | _] = wild(zone)
      unit = a.entity.guid
      own = faction(zone, unit)
      throw_bait(zone, guid, a)

      # (at once: as soon as the bait has landed, before it follows)
      assert eventually(fn -> led(zone, guid) == [unit] end, 4_000)

      if unquote(how) != :let_go_at_once,
        do: assert(eventually(fn -> slowed(zone, guid) == 1 end, 8_000))

      if unquote(how) == :returned do
        lead(zone, guid, @camp)
        Instance.zone_entered(zone, guid, @road_zone)
      else
        Instance.quest_abandon(zone, guid, @quest)
      end

      assert eventually(fn -> not alive?(zone, unit) end, 15_000)
      {world, instance} = zone
      send(GenServer.whereis(Instance.via_tuple(world, instance)), {:respawn_creature, unit})
      assert eventually(fn -> alive?(zone, unit) end, 3_000)
      assert faction(zone, unit) == own
      assert Map.get(creature(zone, unit), :script_flags) == nil

      health = creature(zone, unit).entity.health
      damage(zone, unit, guid, 100)
      assert creature(zone, unit).entity.health < health
    end
  end

  test "a throw without a target takes the nearest that nobody leads", %{zone: zone, guid: guid} do
    [a | rest] = wild(zone)
    throw_bait(zone, guid, a)
    assert eventually(fn -> slowed(zone, guid) == 1 end, 8_000)
    b = lead_beside_another(zone, guid, a, rest)

    throw_without_target(zone, guid)

    assert eventually(fn -> led(zone, guid) == [a.entity.guid, b.entity.guid] end, 4_000),
           inspect(led(zone, guid))

    assert panels(zone, guid) == 0
  end

  test "a throw without a target passes over one that another player leads", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    second = join(zone, id + 1)
    [a | rest] = wild(zone)
    throw_bait(zone, second, a)
    assert eventually(fn -> slowed(zone, second) == 1 end, 8_000)
    b = lead_beside_another(zone, second, a, rest)

    Instance.player_moved(zone, guid, state(zone).entities[second].position, nil)
    throw_without_target(zone, guid)

    assert eventually(fn -> led(zone, guid) == [b.entity.guid] end, 4_000),
           inspect(led(zone, guid))

    assert led(zone, second) == [a.entity.guid]
  end

  test "a throw aimed at the player's own led ravenok says that it is leashed", %{
    zone: zone,
    guid: guid
  } do
    [a | _] = wild(zone)
    throw_bait(zone, guid, a)
    Process.sleep(@cooldown_ms)
    Instance.set_target(zone, guid, a.entity.guid)
    throw_bait(zone, guid, a)
    assert eventually(fn -> panels(zone, guid) == 1 end, 3_000)
    assert led(zone, guid) == [a.entity.guid]
  end

  test "a ravenok's Gastrolith hurts who stands where it falls", %{id: id, zone: zone, guid: guid} do
    Instance.leave(zone, guid)
    MemoryStore.save_quest(id, log_row([0, 0]))
    # (who cannot deflect the one hit)
    guid =
      enter(zone, connection(),
        id: id,
        position: @shore,
        luck: false,
        character: [level: 9, faction_id: @dominion, race: 5]
      )

    [a | _] = wild(zone)
    {x, y, z} = a.entity.position
    Instance.player_moved(zone, guid, {x + 6.0, y, z}, nil)
    health = fn -> state(zone).entities[guid].health end
    before = health.()
    trigger(zone, "Thrower", :on_timer, [{:cast, a.entity.guid, 57_205, guid}, nil])
    assert eventually(fn -> health.() < before end, 5_000)
  end

  describe "Goldy" do
    setup %{id: id, zone: zone, guid: guid} do
      Instance.leave(zone, guid)
      MemoryStore.save_quest(id, log_row([5, 0]))

      guid =
        enter(zone, connection(),
          id: id,
          position: @rock_place,
          health: 100_000,
          character: [level: 9, faction_id: @dominion, race: 5]
        )

      {:ok, guid: guid}
    end

    test "does not stand there before the bait lies on the rock", %{zone: zone} do
      assert creatures_of(zone, @goldy, @rock_place, 200.0) == []
    end

    test "comes for the bait, fights, gives up instead of dying, and does the step", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      place_bait(zone, guid)
      assert eventually(fn -> creatures_of(zone, @veggie, @rock_place, 10.0) != [] end, 4_000)
      goldy = await_goldy(zone)
      assert eventually(fn -> creature(zone, goldy).ai.state == :combat end, 3_000)
      assert objectives(id) == [5, 0]

      damage(zone, goldy, guid, 1_000_000)
      assert eventually(fn -> objectives(id) == [5, 1] end, 3_000)
      assert eventually(fn -> faction(zone, goldy) == 219 end, 2_000)
      assert alive?(zone, goldy)

      assert eventually(fn -> distance(position(zone, goldy), @rock_place) > 40.0 end, 15_000),
             "she runs home"

      assert eventually(fn -> creatures_of(zone, @goldy, @camp, 400.0) == [] end, 25_000)
    end

    test "a second press brings no second Goldy", %{zone: zone, guid: guid} do
      place_bait(zone, guid)
      await_goldy(zone)
      place_bait(zone, guid)
      Process.sleep(4_500)
      assert length(creatures_of(zone, @goldy, @rock_place, 200.0)) == 1
    end

    test "leaves when the quest is abandoned, and the rock takes a bait again", %{
      zone: zone,
      guid: guid
    } do
      place_bait(zone, guid)
      await_goldy(zone)
      assert_action(zone, {:packet, ^guid, %ServerUnitInUse{in_use: true}})
      Instance.quest_abandon(zone, guid, @quest)
      assert eventually(fn -> creatures_of(zone, @goldy, @rock_place, 200.0) == [] end, 3_000)
      assert script_state(zone, "RavingRavenok").goldy == %{}
      [rock] = creatures_of(zone, @rock, @rock_place, 10.0)
      rock = rock.entity.guid
      assert_action(zone, {:packet, ^guid, %ServerUnitInUse{unit_id: ^rock, in_use: false}})
    end

    # The bait is on the rock from 0.5 s to 3.2 s after the cast, and gone at 8 s.
    for how <- [:abandons, :leaves] do
      test "no bait stays on the rock when its player #{how} before it runs off", %{
        zone: zone,
        guid: guid
      } do
        baits = fn -> creatures_of(zone, @veggie, @rock_place, 200.0) end
        place_bait(zone, guid)
        assert eventually(fn -> baits.() != [] end, 4_000)

        if unquote(how) == :abandons,
          do: Instance.quest_abandon(zone, guid, @quest),
          else: Instance.leave(zone, guid)

        assert eventually(fn -> baits.() == [] end, 2_000)
        Process.sleep(4_000)
        assert baits.() == [], "no later step brings it back"
        assert creatures_of(zone, @goldy, @rock_place, 200.0) == []
      end
    end

    test "leaves when she has beaten her player", %{id: id, zone: zone, guid: guid} do
      Instance.leave(zone, guid)
      MemoryStore.save_quest(id, log_row([5, 0]))

      weak = [
        id: id,
        position: @rock_place,
        health: 1,
        luck: false,
        character: [level: 9, faction_id: @dominion, race: 5]
      ]

      guid = enter(zone, connection(), weak)
      place_bait(zone, guid)
      await_goldy(zone)
      assert eventually(fn -> creatures_of(zone, @goldy, @rock_place, 200.0) == [] end, 20_000)
      assert eventually(fn -> script_state(zone, "RavingRavenok").goldy == %{} end, 2_000)
      assert objectives(id) == [5, 0]
    end

    test "a bait before the first step is done brings nobody", %{id: id, zone: zone, guid: guid} do
      Instance.leave(zone, guid)
      MemoryStore.save_quest(id, log_row([4, 0]))

      guid =
        enter(zone, connection(),
          id: id,
          position: @rock_place,
          character: [level: 9, faction_id: @dominion, race: 5]
        )

      place_bait(zone, guid)
      Process.sleep(4_500)
      assert creatures_of(zone, @goldy, @rock_place, 200.0) == []
    end
  end

  # The player `leader` stands by a wild ravenok, which it returns, and theirs has come nearer to them than that one.
  defp lead_beside_another(zone, leader, led, rest) do
    b = Enum.min_by(rest, &distance(&1.entity.position, led.entity.position))
    {x, y, z} = b.entity.position
    at = {x - 12.0, y, z}
    Instance.player_moved(zone, leader, at, nil)
    assert eventually(fn -> distance(position(zone, led.entity.guid), at) < 8.0 end, 12_000)
    b
  end

  defp throw_without_target(zone, guid) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @bait_spell,
      target_id: 0,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  defp led(zone, guid),
    do: for(bird <- script_state(zone, "RavingRavenok").led[guid] || [], do: bird.unit)

  # Another player with the quest just taken.
  defp join(zone, id) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, log_row([0, 0]))

    enter(zone, connection(),
      id: id,
      position: @shore,
      character: [level: 9, faction_id: @dominion, race: 5]
    )
  end

  defp panels(zone, guid),
    do:
      Enum.count(actions(zone), &match?({_, {:packet, ^guid, %ServerStoryPanelCustomShow{}}}, &1))

  # The use of the rock, with its 2 s cast.
  defp place_bait(zone, guid) do
    [rock] = creatures_of(zone, @rock, @rock_place, 10.0)
    Instance.activate_unit(zone, guid, rock.entity.guid)
  end

  defp await_goldy(zone) do
    assert eventually(fn -> creatures_of(zone, @goldy, @rock_place, 200.0) != [] end, 6_000)
    [%{entity: %{guid: goldy}}] = creatures_of(zone, @goldy, @rock_place, 200.0)
    goldy
  end

  # The player runs to `to` from where they stand, 9 m at a time.
  defp lead(zone, guid, {tx, ty, tz} = to) do
    {x, y, z} = from = state(zone).entities[guid].position
    steps = ceil(distance(from, to) / 9.0)

    for i <- 1..steps do
      k = i / steps

      Instance.player_moved(
        zone,
        guid,
        {x + (tx - x) * k, y + (ty - y) * k, z + (tz - z) * k},
        nil
      )

      Process.sleep(1_200)
    end
  end

  defp log_row(progress),
    do: %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  # The living Escaped Ravenok of the shore, nearest the shore's middle first.
  defp wild(zone) do
    zone
    |> creatures_of(@ravenok, @shore, 200.0)
    |> Enum.reject(&(&1.ai.state == :dead))
    |> Enum.sort_by(&distance(&1.entity.position, @shore))
  end

  defp creature(zone, guid), do: state(zone).zone_creatures.creatures[guid]

  defp alive?(zone, guid) do
    case creature(zone, guid) do
      %{ai: %{state: state}} = c -> state != :dead and not Map.get(c, :despawned, false)
      nil -> false
    end
  end

  defp faction(zone, guid), do: creature(zone, guid).entity.faction

  defp position(zone, guid) do
    BezgelorWorld.Zone.CreatureCombat.current_position(
      creature(zone, guid),
      System.monotonic_time(:millisecond)
    )
  end

  defp cast?(zone, spell4_id),
    do: Enum.any?(actions(zone), &match?({_, {:cast, _, ^spell4_id, _, _}}, &1))

  # The options of each cast of the rope by `unit`.
  defp ropes(zone, unit),
    do: for({_, {:cast, ^unit, @rope, _, opts}} <- actions(zone), do: opts)

  # The press at a ravenok from 3 m away, and its 1 s cast.
  defp throw_bait(zone, guid, ravenok) do
    {x, y, z} = ravenok.entity.position
    Instance.player_moved(zone, guid, {x - 3.0, y, z}, nil)
    cast_bait(zone, guid, ravenok)
    Process.sleep(1_300)
    _ = Instance.info(zone)
  end

  defp cast_bait(zone, guid, ravenok) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @bait_spell,
      target_id: ravenok.entity.guid,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  defp caught?(zone, guid, ravenok),
    do: eventually(fn -> ravenok.entity.guid in led(zone, guid) end, 4_000)

  defp fighting?(zone, guid), do: guid in state(zone).players_in_combat

  defp walkers(zone),
    do: Enum.flat_map([@snoglug, @slimer], &creatures_of(zone, &1, @shore, 500.0))

  # The CastResults the player got for the bait.
  defp bait_results(packets) do
    for {:server_spell_cast_result, data} <- packets,
        {:ok, _cast_id, r} = PacketReader.read_uint32(PacketReader.new(data)),
        {:ok, @bait_spell, r} <- [PacketReader.read_bits(r, 18)],
        {:ok, result, _r} = PacketReader.read_bits(r, 9),
        do: result
  end

  # The bait can be thrown again: its cooldown as the zone holds it, which starts late when the zone was late with
  # the press.
  defp bait_ready?(zone, guid) do
    eventually(
      fn ->
        now = System.monotonic_time(:millisecond)
        caster = state(zone).player_info[guid].caster
        not is_map_key(Caster.remaining_cooldowns(caster, now), @bait_spell)
      end,
      6_000
    )
  end

  defp slowed(zone, guid) do
    (Map.get(state(zone).player_info[guid], :auras) || %{})
    |> Auras.stack_counts()
    |> Map.get(@slowed, 0)
  end

  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
