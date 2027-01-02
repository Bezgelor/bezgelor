defmodule BezgelorWorld.Quest.BringingBackTheBountyTest do
  @moduledoc """
  "Bringing Back the Bounty" (Farside; Exile Quest2 6182, Dominion 6472; GitHub #3907): "Escort Vicious Vlogg to Spigo"
  could only be done by killing Vlogg (Creature2 28108), who stood still beside his giver, nothing gave the player the
  Smack that makes him go on, and the quest's traps, ambushers and Destroyerbot stood about the way all the time.

  The client tables have the step: Spell4 32744 "Smack - Q6182 Q6472", the one button of ActionBarShortcutSet 263, and a
  way for each faction, Spline2 7817 and 8062, whose nodes carry the events 1 to 8. A recording of the retail servers
  (https://www.youtube.com/watch?v=BLIwDKDgPAk&t=266, Exile) shows what happens at each of them.

  The zone runs every script a live server has bound to it, on the zone's own spawns.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.EntityId
  alias BezgelorData.Store
  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.Quest.MemoryStore

  @farside 1421
  @exile_quest 6182
  @dominion_quest 6472
  @vlogg 28_108
  @hostile_vlogg 27_986
  @doubledealer 28_119
  @swindler 28_120
  @robot 28_494
  @mine 28_309
  @boss 28_483
  @boss_mine 28_493
  # The bar's slot (FloatingSpellBar).
  @slot 7

  # Where the ways' nodes of the events 1 to 7 lie, and their ends (Spline2Node, rounded).
  @exile %{
    quest: @exile_quest,
    before: 6181,
    faction: 167,
    race: 1,
    start: {3969.5, -746.7, -6087.2},
    stops: [
      {3983, -6072},
      {4001.6, -6055},
      {4040, -6032},
      {4112, -5997},
      {4150, -5977},
      {4194, -5945},
      {4205, -5954}
    ],
    finish: {4254.3, -735.4, -5967.5}
  }
  @dominion %{
    quest: @dominion_quest,
    before: 6518,
    faction: 166,
    race: 5,
    start: {3970.3, -747.2, -6090.1},
    stops: [
      {3988, -6084},
      {4015, -6076.5},
      {4053, -6055},
      {4085, -6084},
      {4108.6, -6090.6},
      {4123, -6096},
      {4133, -6104}
    ],
    finish: {4205.9, -733.8, -6158.8}
  }

  # What he says as each Smack that moves him sends him off, LocalizedText (the seventh does not move him).
  @smacked %{
    1 => 246_936,
    2 => 246_937,
    3 => 247_552,
    4 => 254_408,
    5 => 254_373,
    6 => 254_358,
    8 => 247_568
  }

  describe "the way to Spigo" do
    @tag timeout: 240_000
    test "each player's own Vlogg kneels at the seven stops and goes on when that player smacks him" do
      zone = zone()
      exile = join(zone, @exile, [0, 0, 0])
      dominion = join(zone, @dominion, [0, 0, 0])
      both = [exile, dominion]

      # He comes with the quest, and walks to the first stop by himself.
      for p <- both do
        assert eventually(fn -> vlogg(zone, p) end, 4_000), "no Vlogg for #{p.quest}"
        assert kneels_at(zone, p, 1, 12_000)
      end

      assert vlogg(zone, exile).entity.guid != vlogg(zone, dominion).entity.guid
      assert say?(zone, 246_023)

      # Another player's Smack does nothing to him.
      stand_by(zone, dominion, vlogg(zone, exile))
      press(zone, dominion, vlogg(zone, exile))
      Process.sleep(3_000)
      assert kneels_at(zone, exile, 1, 100)
      assert kneels_at(zone, dominion, 1, 100)

      # To the robots.
      smack(zone, both, 1)
      for p <- both, do: assert(kneels_at(zone, p, 2, 12_000), "stop 2 of #{p.quest}")
      assert eventually(fn -> length(near_stop(zone, exile, @robot, 2, 12.0)) == 4 end, 2_000)
      assert length(near_stop(zone, dominion, @robot, 2, 12.0)) == 4
      # (they are gone once they have poured their flames)
      assert eventually(fn -> creatures(zone, @robot) == [] end, 12_000)

      # To the three who wait for them, and who let the player be until he calls.
      waiting = foes(zone, exile, 3)
      assert length(waiting) == 3
      assert Enum.all?(waiting, &(&1.ai.state == :idle))

      smack(zone, both, 2)
      for p <- both, do: assert(kneels_at(zone, p, 3, 12_000), "stop 3 of #{p.quest}")
      assert say?(zone, 247_551)
      for p <- both, do: ambush(zone, p, 3)

      # To three more, who come as he gets there.
      for p <- both, do: assert(foes(zone, p, 4) == [])
      smack(zone, both, 3)
      for p <- both, do: assert(kneels_at(zone, p, 4, 16_000), "stop 4 of #{p.quest}")
      for p <- both, do: ambush(zone, p, 4)

      # To the mines, one after the other under the player's feet, who runs from each.
      smack(zone, both, 4)
      assert dodged(zone, both, 24_000) == %{exile.guid => 4, dominion.guid => 4}
      for p <- both, do: assert(kneels_at(zone, p, 5, 100), "stop 5 of #{p.quest}")
      assert eventually(fn -> creatures(zone, @mine) == [] end, 5_000)

      # Two stops with nothing at them.
      smack(zone, both, 5)
      for p <- both, do: assert(kneels_at(zone, p, 6, 14_000), "stop 6 of #{p.quest}")
      smack(zone, both, 6)
      for p <- both, do: assert(kneels_at(zone, p, 7, 8_000), "stop 7 of #{p.quest}")
      assert say?(zone, 247_564)
      for p <- both, do: assert(objectives(p) == [0, 0, 0])
      assert creatures(zone, @boss) == []

      # The seventh Smack does the first step and brings the Destroyerbot, amid mines.
      for p <- both do
        stand_by(zone, p, vlogg(zone, p))
        press(zone, p, vlogg(zone, p))
      end

      for p <- both do
        assert eventually(fn -> objectives(p) == [1, 0, 0] end, 5_000), inspect(objectives(p))
        assert eventually(fn -> boss(zone, p) end, 4_000), "no Destroyerbot for #{p.quest}"
        assert length(near_stop(zone, p, @boss_mine, 7, 25.0)) >= 5
      end

      # He goes nowhere while it stands.
      smack_in_vain(zone, exile, 7)

      for p <- both do
        kill(zone, p, boss(zone, p))
        assert eventually(fn -> objectives(p) == [1, 1, 0] end, 3_000), inspect(objectives(p))
      end

      # The last one sends him to Spigo.
      smack(zone, both, 8)

      for p <- both do
        assert eventually(fn -> objectives(p) == [1, 1, 1] end, 12_000), inspect(objectives(p))
        assert quest_state(p) == 2
        assert flat(vlogg(zone, p).entity.position, p.way.finish) < 3.0
      end

      assert script_errors(zone) == []
    end

    test "Spigo calls the player by name as the quest is taken, and Vlogg comes" do
      zone = zone()
      p = join(zone, @exile, :offered)
      collect_packets(300)
      Instance.quest_accept(zone, p.guid, p.quest)
      call = await_packet(:server_story_text_communicator)
      assert <<243_371::little-32, 0::32, 1::8, _player::binary>> = call
      assert eventually(fn -> vlogg(zone, p) end, 3_000)
      assert objectives(p) == [0, 0, 0]
    end

    test "the bar with the Smack is there while the quest is on, and hurting or killing Vlogg does nothing" do
      zone = zone()
      p = join(zone, @exile, [0, 0, 0])
      assert eventually(fn -> vlogg(zone, p) end, 4_000)
      stand_by(zone, p, vlogg(zone, p))
      assert eventually(fn -> shown_bar(zone, p) == 263 end, 3_000), inspect(shown_bar(zone, p))
      assert {6, 32_744} = Store.action_bar_shortcut(263, 0)

      for unit <- creatures(zone, @vlogg),
          do: damage(zone, unit.entity.guid, p.guid, 1_000_000_000)

      Process.sleep(500)
      assert objectives(p) == [0, 0, 0]
      assert vlogg(zone, p), "Vlogg was killed"

      Instance.quest_abandon(zone, p.guid, p.quest)
      assert eventually(fn -> creatures(zone, @vlogg) == [] end, 3_000)
      assert near(zone, @swindler, p.way.start, 150.0) == []
      assert eventually(fn -> shown_bar(zone, p) == nil end, 3_000)
    end
  end

  describe "who comes back" do
    test "with the first step done finds Vlogg at the last stop, and the Destroyerbot" do
      zone = zone()
      p = join(zone, @dominion, [1, 0, 0], stop(@dominion, 7))
      assert kneels_at(zone, p, 7, 5_000)
      assert boss = eventually(fn -> boss(zone, p) end, 5_000)
      refute match?(%{script_flags: %{no_loot: true}}, boss)

      # They go off, it loses them, and another player kills it: it comes again, as the step is still to be done.
      {x, y, z} = stop(@dominion, 7)
      move(zone, p, {x - 60.0, y, z - 60.0})

      assert eventually(fn -> match?(%{ai: %{state: :idle}}, boss(zone, p)) end, 30_000),
             inspect(boss(zone, p).ai.state)

      bystander = join(zone, %{@exile | quest: nil}, nil, stop(@dominion, 7))
      kill(zone, bystander, boss)
      Process.sleep(1_000)
      assert objectives(p) == [1, 0, 0]
      assert eventually(fn -> boss(zone, p) end, 20_000)
      assert boss(zone, p).entity.guid != boss.entity.guid
      # The one that comes again is there for the step alone.
      alone? = &match?(%{script_flags: %{no_loot: true, no_experience: true, own_abilities: true}}, &1)
      assert eventually(fn -> alone?.(boss(zone, p)) end, 2_000)
      assert objectives(p) == [1, 0, 0]

      # The same for who leaves the zone and comes back.
      Instance.remove_entity(zone, p.guid)
      assert eventually(fn -> creatures(zone, @boss) == [] end, 3_000)
      p = join(zone, @dominion, [1, 0, 0], stop(@dominion, 7), p.id)
      assert eventually(fn -> boss(zone, p) end, 10_000)
      assert eventually(fn -> alone?.(boss(zone, p)) end, 2_000)
    end

    test "in a group of two finds their own Destroyerbot gone once a member has killed one" do
      zone = zone()
      [a, b] = for _ <- 1..2, do: join(zone, @exile, [1, 0, 0], stop(@exile, 7))
      group([a.id, b.id])
      assert eventually(fn -> length(creatures(zone, @boss)) == 2 end, 8_000)
      kill(zone, a, boss(zone, a))

      for p <- [a, b] do
        assert eventually(fn -> objectives(p) == [1, 1, 0] end, 5_000), inspect(objectives(p))
        assert kneels_at(zone, p, 7, 3_000)
      end

      assert eventually(fn -> creatures(zone, @boss) == [] end, 3_000)
      assert script_errors(zone) == []
    end

    test "with the Destroyerbot dead has Vlogg run to Spigo" do
      zone = zone()
      p = join(zone, @exile, [1, 1, 0], @exile.finish)
      assert kneels_at(zone, p, 7, 5_000)
      assert creatures(zone, @boss) == []
      smack(zone, [p], 8)
      assert eventually(fn -> objectives(p) == [1, 1, 1] end, 12_000)
      assert eventually(fn -> quest_state(p) == 2 end, 1_000)
    end
  end

  test "nothing of the escort stands about the zone without a player on the quest" do
    zone = zone()
    way = fn c, reach -> Enum.any?(ways(), &(flat(&1, c.entity.position) <= reach)) end

    # (the archive's Swindlers in the two holds are attackers of "Element of Surprise", 6179 and 6471: they come with that fight)
    for id <- [@vlogg, @boss, @boss_mine, @robot, @swindler], do: assert(creatures(zone, id) == [], "#{id}")

    for id <- [@hostile_vlogg, @doubledealer, @mine],
        do: refute(Enum.any?(creatures(zone, id), &way.(&1, 60.0)), "#{id}")

    # The hostile Vlogg of 6180 and the mines of 6178 are where they were.
    assert length(near(zone, @hostile_vlogg, {3400.0, -730.0, -5928.0}, 60.0)) in 1..2
    assert length(near(zone, @mine, {3880.0, -735.0, -5490.0}, 250.0)) == 13
  end

  # -- helpers ------------------------------------------------------------------------------------------------------------

  defp zone do
    start_zone(
      world_id: @farside,
      instance_id: 907_000 + System.unique_integer([:positive]),
      scripts: nil,
      load_timeout: 60_000
    )
  end

  # A player with the quest at `progress`, one who has done the quest before it (`:offered`), or one without (nil).
  defp join(zone, way, progress, at \\ nil, id \\ nil) do
    id = id || 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    saved = %{id: way.quest, state: 1, flags: 2, objectives: progress, reset: nil}

    case progress do
      nil ->
        :ok

      :offered ->
        MemoryStore.save_quest(id, %{saved | id: way.before, state: 3, flags: 0, objectives: [1]})

      _ ->
        MemoryStore.save_quest(id, saved)
    end

    guid =
      enter(zone, connection(),
        id: id,
        position: at || way.start,
        health: 100_000_000,
        character: [level: 50, faction_id: way.faction, race: way.race]
      )

    %{id: id, guid: guid, quest: way.quest, way: way}
  end

  defp group([leader | _] = ids) do
    for id <- ids do
      Manager.player_online(id, %{
        name: "Bounty#{id}",
        faction: @exile.faction,
        race: @exile.race,
        class: 1,
        sex: 0,
        level: 50,
        path: 0,
        guid: EntityId.player(id),
        connection: self(),
        world_id: @farside,
        world_zone_id: 0,
        instance_id: 1,
        position: stop(@exile, 7),
        health: 600,
        health_max: 600
      })
    end

    Manager.form_group(ids, leader)
    Manager.sync()
    assert Enum.sort(Manager.members(leader)) == Enum.sort(ids)

    on_exit(fn ->
      for id <- ids, do: Manager.player_offline(id)
      Manager.request(:leave, [leader, Manager.group_id(leader) || 0, true])
      Manager.sync()
    end)
  end

  defp objectives(p), do: get_in(MemoryStore.dump(p.id), [:quests, p.quest, :objectives])
  defp quest_state(p), do: get_in(MemoryStore.dump(p.id), [:quests, p.quest, :state])

  defp stop(way, n) do
    {x, z} = Enum.at(way.stops, n - 1)
    {_, y, _} = way.finish
    {x / 1, y, z / 1}
  end

  # Points every few metres of both ways.
  defp ways do
    for way <- [@exile, @dominion],
        [a, b] <-
          Enum.chunk_every(
            [way.start | Enum.map(1..7, &stop(way, &1))] ++ [way.finish],
            2,
            1,
            :discard
          ),
        k <- 0..4 do
      {ax, y, az} = a
      {bx, _, bz} = b
      {ax + (bx - ax) * k / 5, y, az + (bz - az) * k / 5}
    end
  end

  # Every living unit of a creature by the two ways (they lie within 200 m of this point), and near a place.
  defp creatures(zone, id), do: near(zone, id, {4100.0, -740.0, -6030.0}, 260.0)

  defp near(zone, id, at, range) do
    for c <- creatures_of(zone, id, at, range + 30.0),
        c.ai.state != :dead,
        flat(c.entity.position, at) <= range,
        do: c
  end

  defp near_stop(zone, p, id, n, range), do: near(zone, id, stop(p.way, n), range)

  defp foes(zone, p, n),
    do: near_stop(zone, p, @swindler, n, 16.0) ++ near_stop(zone, p, @doubledealer, n, 16.0)

  defp boss(zone, p), do: List.first(near_stop(zone, p, @boss, 7, 40.0))
  defp position(p), do: Process.get({:position, p.guid})

  defp move(zone, p, at) do
    Process.put({:position, p.guid}, at)
    Instance.player_moved(zone, p.guid, at, nil)
  end

  # The Vlogg of one player.
  defp vlogg(zone, p),
    do: Enum.find(creatures(zone, @vlogg), &(get_in(&1, [:spawn_def, :only_for]) == p.guid))

  defp kneels_at(zone, p, n, timeout) do
    eventually(
      fn ->
        c = vlogg(zone, p)

        c != nil and match?({7, _emote}, c[:held_stand]) and
          flat(c.entity.position, stop(p.way, n)) < 4.0
      end,
      timeout
    )
  end

  defp shown_bar({world, instance}, p) do
    zone = :sys.get_state(Instance.via_tuple(world, instance), 30_000)

    case zone.player_info[p.guid][:step_bar] do
      %{shortcut_set: @slot, set: set} -> set
      _ -> nil
    end
  end

  defp say?(zone, text_id), do: eventually(fn -> said?(zone, text_id) end, 3_000)

  defp said?(zone, text_id),
    do: Enum.any?(actions(zone), &match?({_script, {:say, _who, {:text_id, ^text_id}}}, &1))

  defp stand_by(zone, p, unit) do
    {x, y, z} = unit.entity.position
    move(zone, p, {x + 1.0, y, z})
  end

  # The mines that came up at each player's feet within `ms`; the player leaves each at once.
  defp dodged(zone, players, ms, seen \\ MapSet.new()) do
    found =
      for p <- players,
          [mine | _] <- [near(zone, @mine, position(p), 3.0)],
          {p.guid, mine.entity.guid} not in seen do
        {x, y, z} = position(p)
        step = if rem(Enum.count(seen, &(elem(&1, 0) == p.guid)), 2) == 0, do: 15.0, else: -15.0
        move(zone, p, {x + step, y, z})
        {p.guid, mine.entity.guid}
      end

    seen = MapSet.union(seen, MapSet.new(found))

    if ms <= 0 or MapSet.size(seen) >= 4 * length(players) do
      Enum.frequencies_by(seen, &elem(&1, 0))
    else
      Process.sleep(100)
      dodged(zone, players, ms - 100, seen)
    end
  end

  # The button of the bar, with Vlogg as the client's target. The test does not wait for the Smack's 5 s cooldown.
  defp press({world, instance} = zone, p, unit) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[p.guid].caster, &%{&1 | cooldowns: %{}})
    end)

    pressed =
      Instance.bar_button(zone, p.guid, %{
        set: @slot,
        index: 0,
        target: unit.entity.guid,
        position: nil,
        client_cast_id: System.unique_integer([:positive])
      })

    assert pressed == :cast, "no Smack on the bar of #{p.quest}"
  end

  # The `nth` Smack of each player: he gets up and is off, and the player goes with him.
  defp smack(zone, players, nth) do
    for p <- players do
      stand_by(zone, p, vlogg(zone, p))
      press(zone, p, vlogg(zone, p))
    end

    for p <- players do
      assert eventually(fn -> not match?({7, _}, vlogg(zone, p)[:held_stand]) end, 4_000),
             "Smack #{nth} did not get Vlogg of #{p.quest} up"

      # (not to the robots: they burn whoever stands there)
      if nth in 2..6, do: move(zone, p, stop(p.way, nth + 1))
    end

    assert say?(zone, @smacked[nth]), "his line at Smack #{nth}"
  end

  defp smack_in_vain(zone, p, n) do
    stand_by(zone, p, vlogg(zone, p))
    press(zone, p, vlogg(zone, p))
    Process.sleep(3_500)
    assert kneels_at(zone, p, n, 100)
  end

  # Two Swindlers and a Doubledealer attack the player at stop `n`; the player kills them.
  defp ambush(zone, p, n) do
    assert eventually(
             fn ->
               foes = foes(zone, p, n)
               length(foes) == 3 and Enum.all?(foes, &(&1.ai.state == :combat)) and foes
             end,
             5_000
           ),
           "the ambush at stop #{n} of #{p.quest}: #{inspect(Enum.map(foes(zone, p, n), &{&1.entity.creature_id, &1.ai.state}))}"

    assert Enum.frequencies_by(foes(zone, p, n), & &1.entity.creature_id) == %{
             @swindler => 2,
             @doubledealer => 1
           }

    for foe <- foes(zone, p, n), do: kill(zone, p, foe)
  end

  defp kill(zone, p, unit), do: damage(zone, unit.entity.guid, p.guid, 1_000_000_000)

  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end
