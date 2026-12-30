defmodule BezgelorWorld.Script.CreepingSpawnerTest do
  @moduledoc """
  GitHub #1420 (player report 895): the Creeping Spawners of the Creeping Abyss (Creature2 38054 and 58674, Southern
  Grimvault) spawned nothing. A spawner now casts Creeping Crawler Spawn (45121) when a player comes within 12 m, and
  its Creeping Crawler (46330), one at a time, attacks that player (`BezgelorWorld.Scripts.CreepingSpawner`). The
  spawner is the captured one the report was made at; nothing else stands within 60 m of it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.CreepingSpawner
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Test.SpellPacketDecode

  @moduletag timeout: 180_000

  @spawner 38_054
  @spawner_at {2827.533, -983.3788, -417.8535}
  @crawler 46_330
  @spell 45_121
  # What a player of level 46 has in quest gear, and one for the tests that stand there for long: a crawler
  # takes about three hundredths of a player's health each second.
  @health 26_000
  @sturdy 10_000_000
  @knockdown 8
  # The two that stand 11 m apart, and the next spawner (41.88 m from the first): within the 60 m crawlers go at,
  # outside the 15 m that makes a pair.
  @pair [{1971.713, -1052.201, -1058.203}, {1976.546, -1048.972, -1067.517}]
  @beyond_pair {2013.48, -1049.39, -1059.29}

  # Its spell could call three. One, so that a player of the quest's level can destroy it alone.
  test "one crawler of a spawner at a time" do
    assert CreepingSpawner.most() == 1
  end

  test "both spawners have the script" do
    for id <- [38_054, 58_674],
        do:
          assert(
            {CreepingSpawner, _} =
              List.keyfind(Registry.lookup(:creature, id), CreepingSpawner, 0)
          )
  end

  # (12 of the 59 spawners stand in caves, 65 m and more under the terrain; this one in the open.)
  test "a crawler comes out at the spell's distance on open ground, and beside a spawner in a cave" do
    {x, y, z} = @spawner_at
    in_a_cave = {x, y - 100.0, z}

    for yaw <- [0.0, 1.5, 3.0, 4.5] do
      assert_in_delta flat(CreepingSpawner.spot(1061, in_a_cave, yaw), in_a_cave), 4.0, 0.01

      {_, height, _} = spot = CreepingSpawner.spot(1061, @spawner_at, yaw)
      distance = flat(spot, @spawner_at)
      assert abs(distance - 4.0) < 0.01 or (distance > 14.9 and distance < 25.1)
      assert abs(height - y) <= 5.0
    end
  end

  describe "in the Creeping Abyss" do
    setup context do
      scripts =
        for {module, args} <- Registry.lookup(:creature, @spawner),
            do: {:creature, [@spawner], module, args}

      zone =
        start_zone(
          world_id: 1061,
          instance_id: 996_000 + System.unique_integer([:positive]),
          scripts: scripts
        )

      conn = connection()
      player = enter_at(zone, conn, 20.0, 9_201, Map.get(context, :health, @health))
      [%{entity: %{guid: spawner}}] = creatures_of(zone, @spawner, @spawner_at, 2.0)
      BezgelorWorld.CreatureViewers.add(spawner, conn)
      {:ok, zone: zone, player: player, spawner: spawner}
    end

    test "a player who comes near is attacked by its crawler, one who stays away is not",
         ctx do
      %{zone: zone, player: player} = ctx
      bar = full_bar(zone, player)
      far = enter_at(zone, connection(), 55.0, 9_202)
      far_bar = full_bar(zone, far)

      _ = collect_packets_for(2_000)
      assert crawlers(zone) == [], "it is set off from 20 m"
      assert health(zone, player) == bar, "the player was hurt before it came near"

      walk_to(zone, player, 8.0)
      await_spell_start(@spell, 3_000)

      # (the cast's own damage row is one the server cannot read: it takes no health before the crawler is out)
      assert health(zone, player) == bar, "the player was hurt before a crawler was out"

      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 5_000),
             "#{length(crawlers(zone))} crawlers"

      assert eventually(fn -> health(zone, player) < bar end, 20_000),
             "nobody hurt the player"

      aimed = crawlers(zone)
      assert length(aimed) == CreepingSpawner.most(), "#{length(aimed)} live crawlers to look at"
      assert Enum.all?(aimed, &(&1.ai.target_guid == player)), "a crawler is not on the player"

      _ = collect_packets_for(1_000)
      assert health(zone, player) > 0
      assert health(zone, far) == far_bar
      assert script_errors(zone) == []
    end

    # The spell's own rows: a quarter circle 10 to 25 m ahead of the spawner (TelegraphDamage 4287), a knockdown of
    # 1 s and a damage row whose parameter (type 6) the server cannot read.
    test "the cast knocks down who stands 15 m ahead, after showing the area; it takes no health and sets nothing on them",
         %{zone: zone, player: player, spawner: spawner} do
      [%{entity: %{guid: ^spawner, rotation: {yaw, _, _}}}] =
        creatures_of(zone, @spawner, @spawner_at, 2.0)

      {x, y, z} = @spawner_at
      ahead = {x - 15.0 * :math.sin(yaw), y, z - 15.0 * :math.cos(yaw)}
      aside = {x + 15.0 * :math.cos(yaw), y, z - 15.0 * :math.sin(yaw)}
      struck = enter_place(zone, connection(), ahead, 9_203)
      struck_bar = full_bar(zone, struck)
      missed = enter_place(zone, connection(), aside, 9_204)

      walk_to(zone, player, 8.0)
      start = @spell |> await_spell_start(3_000) |> SpellPacketDecode.start()
      begun = System.monotonic_time(:millisecond)
      assert Enum.any?(start.telegraphs, &(&1.telegraph_id == 4287)), "the area is not shown"
      refute down?(zone, struck), "down before the area was shown"

      assert eventually(fn -> down?(zone, struck) end, 5_000), "the cast does not strike"

      assert System.monotonic_time(:millisecond) - begun >= 1_500,
             "struck too soon to leave the area"

      assert health(zone, struck) == struck_bar, "the cast took health"
      refute down?(zone, missed)
      refute down?(zone, player)

      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 5_000)

      assert eventually(
               fn ->
                 aimed = crawlers(zone)
                 aimed != [] and Enum.all?(aimed, &(&1.ai.target_guid == player))
               end,
               3_000
             )

      assert script_errors(zone) == []
    end

    test "a player four levels above it is left alone, until they hit it", ctx do
      %{zone: zone, spawner: spawner} = ctx
      high = enter_at(zone, connection(), 8.0, 9_205, @health, 50)
      _ = collect_packets_for(3_000)
      assert crawlers(zone) == [], "it is set off by a player of level 50"

      damage(zone, spawner, high, 10)
      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 8_000)
      assert eventually(fn -> Enum.all?(crawlers(zone), &(&1.ai.target_guid == high)) end, 3_000)
      assert script_errors(zone) == []
    end

    test "it notices whom any creature of its level would", %{zone: zone, spawner: spawner} do
      near = enter_at(zone, connection(), 11.5, 9_206, @health, 50)
      state = zone_state(zone)
      with_level = fn level -> put_in(state.entities[near].level, level) end

      assert noticed(state, spawner) == nil
      assert noticed(with_level.(46), spawner) == near

      # (12 m for a player of its level; a higher one it notices on contact only: 11 m, both hit radii)
      assert noticed(with_level.(47), spawner) == nil
      assert noticed(with_level.(43), spawner) == near

      low = with_level.(46)
      stealth = %{1 => %{stealth: true, spell4_id: 38_784}}
      assert noticed(put_in(low.player_info[near][:auras], stealth), spawner) == nil
      assert noticed(put_in(low.player_info[near][:taxi], %{creature_id: 1}), spawner) == nil
      assert noticed(put_in(low.player_info[near][:ghost], %{guid: 1}), spawner) == nil
      assert noticed(put_in(low.entities[near].health, 0), spawner) == nil
    end

    test "its crawlers go for the player who set it off, and for that player's group only if it fights",
         ctx do
      %{zone: zone, player: player, spawner: spawner} = ctx
      mate = enter_at(zone, connection(), 9.0, 9_207)
      stranger = enter_at(zone, connection(), 7.0, 9_208)
      {:ok, _} = Groups.form_group([9_201, 9_207], 9_201)

      on_exit(fn ->
        for cid <- [9_201, 9_207], do: Groups.leave_group(cid, Groups.group_id(cid) || 0)
        Groups.sync()
      end)

      state = zone_state(zone)

      targets = fn fighting ->
        engaged(%{state | players_in_combat: MapSet.new(fighting)}, spawner, player)
      end

      assert targets.([]) == [player]
      assert targets.([stranger]) == [player]
      assert Enum.sort(targets.([mate, stranger])) == Enum.sort([player, mate])
    end

    @tag health: @sturdy
    test "a crawler it sent out counts for nothing when killed; one of the map counts", ctx do
      %{zone: zone, player: player} = ctx
      walk_to(zone, player, 8.0)
      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 10_000)
      _ = collect_packets_for(500)

      for c <- crawlers(zone), do: damage(zone, c.entity.guid, player, 10_000_000)
      refute :server_experience_gained in opcodes(1_500)

      [wild | _] = creatures_of(zone, @crawler, {661.5659, -930.5518, -330.7607}, 40.0)
      damage(zone, wild.entity.guid, player, 10_000_000)
      assert :server_experience_gained in opcodes(1_500)
      assert script_errors(zone) == []
    end

    @tag health: @sturdy
    test "of two spawners side by side one at a time has crawlers out", %{zone: zone} do
      [{x1, y1, z1}, {x2, y2, z2}] = @pair
      between = {(x1 + x2) / 2, (y1 + y2) / 2, (z1 + z2) / 2}
      player = enter_place(zone, connection(), between, 9_209, @sturdy)
      out = fn -> crawlers(zone, between) end

      assert eventually(fn -> length(out.()) == CreepingSpawner.most() end, 10_000)
      [first] = out.() |> Enum.map(& &1.spawn_def.add_of) |> Enum.uniq()

      # (each would have cast within 2 s of the other)
      for _ <- 1..12 do
        _ = collect_packets_for(500)

        assert Enum.map(out.(), & &1.spawn_def.add_of) ==
                 List.duplicate(first, CreepingSpawner.most())
      end

      for c <- out.(), do: damage(zone, c.entity.guid, player, 10_000_000)

      # The other's turn: the first one's next cast is not due yet.
      assert eventually(fn -> length(out.()) == CreepingSpawner.most() end, 8_000)
      assert [second] = out.() |> Enum.map(& &1.spawn_def.add_of) |> Enum.uniq()
      assert second != first
      assert script_errors(zone) == []
    end

    @tag health: @sturdy
    test "there is never more than one at a time", %{zone: zone, player: player} do
      walk_to(zone, player, 8.0)
      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 10_000)

      # (the next cast is due 21 s after the first: not while the first lives)
      for _ <- 1..44 do
        _ = collect_packets_for(500)
        assert length(crawlers(zone)) == CreepingSpawner.most()
      end

      assert script_errors(zone) == []
    end

    @tag health: @sturdy
    test "a crawler that was killed is replaced, and they go with their spawner", ctx do
      %{zone: zone, player: player, spawner: spawner} = ctx
      walk_to(zone, player, 8.0)
      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 10_000)

      [first | _] = crawlers(zone)
      damage(zone, first.entity.guid, player, 10_000_000)
      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() - 1 end, 2_000)

      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 25_000),
             "not replaced"

      damage(zone, spawner, player, 10_000_000)
      assert eventually(fn -> crawlers(zone) == [] end, 3_000)
      assert script_errors(zone) == []
    end

    @tag health: @sturdy
    test "the crawlers go when everybody has left", ctx do
      %{zone: zone, player: player} = ctx
      walk_to(zone, player, 8.0)
      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 10_000)

      walk_to(zone, player, 75.0)
      assert eventually(fn -> crawlers(zone) == [] end, 5_000)
      assert script_errors(zone) == []
    end

    # The two spawners of a pair take turns: each holds back while the other stands for a cast or has a crawler
    # out. The zone's clock is `System.monotonic_time/1`, which can be negative (it is in this checkout's test VM),
    # and a spawner that is not casting has no deadline at all (`casting_until` nil, or absent). These cases drive
    # the script's own cast-end hook on the placed spawners, with the clock chosen, so the same moment is asked at
    # a negative and a positive time.
    test "two adjacent idle spawners, with no cast deadline and a negative clock, send their crawler",
         %{zone: zone} do
      %{first: first, second: second, foe: foe} = pair_guids(zone)
      state = scene(zone_state(zone), keep: [first, second], deadlines: %{second => nil})

      actions =
        CreepingSpawner.on_cast_completed(
          @spell,
          [],
          context(state, first, watching(foe), -60_000)
        )

      assert brought(actions) == [:crawler],
             "the spawner sent nothing though its neighbour has no cast deadline (#{inspect(partner_deadline(state, second))}) " <>
               "and the clock is -60 000: #{inspect(actions)}"
    end

    test "an absent, expired, equal or future deadline at a negative and a positive clock",
         %{zone: zone} do
      %{first: first, second: second, foe: foe} = pair_guids(zone)

      for now <- [-60_000, 60_000],
          {what, offset, casting?} <- [
            {"absent", nil, false},
            {"expired", -1, false},
            {"equal to the clock", 0, false},
            {"to come", 1, true}
          ] do
        at = if offset, do: now + offset
        state = scene(zone_state(zone), keep: [first, second], deadlines: %{second => at})

        assert partner_deadline(state, second) == at,
               "the neighbour's deadline was not set to #{inspect(at)}"

        actions =
          CreepingSpawner.on_cast_completed(
            @spell,
            [],
            context(state, first, watching(foe), now)
          )

        assert (casting? and actions == :ok) or not casting?,
               "a neighbour whose cast deadline is #{what} (#{inspect(at)}) at now #{now} was not taken for a cast: " <>
                 "#{inspect(actions)}"

        assert (casting? and actions == :ok) or brought(actions) == [:crawler],
               "a neighbour whose cast deadline is #{what} (#{inspect(at)}) at now #{now} held the spawner back: " <>
                 "#{inspect(actions)}"
      end
    end

    test "a neighbour that is casting holds the spawner back, at either clock", %{zone: zone} do
      %{first: first, second: second, foe: foe} = pair_guids(zone)

      for now <- [-60_000, 60_000] do
        state =
          scene(zone_state(zone), keep: [first, second], deadlines: %{second => now + 2_000})

        actions =
          CreepingSpawner.on_cast_completed(
            @spell,
            [],
            context(state, first, watching(foe), now)
          )

        assert actions == :ok,
               "a neighbour casting until #{now + 2_000} at now #{now} did not hold it: #{inspect(actions)}"
      end
    end

    test "two spawners that both stand for a cast do not both send a crawler", %{zone: zone} do
      %{first: first, second: second, foe: foe} = pair_guids(zone)

      for now <- [-60_000, 60_000] do
        both =
          scene(zone_state(zone), keep: [first, second], deadlines: %{second => now + 2_000})

        assert CreepingSpawner.on_cast_completed(
                 @spell,
                 [],
                 context(both, first, watching(foe), now)
               ) == :ok,
               "the first of two spawners casting at once sent its crawler"

        both = scene(zone_state(zone), keep: [first, second], deadlines: %{first => now + 2_000})

        assert CreepingSpawner.on_cast_completed(
                 @spell,
                 [],
                 context(both, second, watching(foe), now)
               ) == :ok,
               "the second of two spawners casting at once sent its crawler"
      end
    end

    test "a live crawler of the neighbour holds the spawner back; once it is dead the spawner sends its own",
         %{zone: zone} do
      %{first: first, second: second, foe: foe} = pair_guids(zone)

      for now <- [-60_000, 60_000] do
        base = scene(zone_state(zone), keep: [first, second], deadlines: %{second => nil})

        live = scene(base, keep: [first, second], crawlers: [{second, hd(@pair), true}])

        assert CreepingSpawner.on_cast_completed(
                 @spell,
                 [],
                 context(live, first, watching(foe), now)
               ) == :ok,
               "the neighbour's live crawler did not hold it at now #{now}"

        dead = scene(base, keep: [first, second], crawlers: [{second, hd(@pair), false}])

        actions =
          CreepingSpawner.on_cast_completed(
            @spell,
            [],
            context(dead, first, watching(foe), now)
          )

        assert brought(actions) == [:crawler],
               "the spawner did not send its crawler once its neighbour's was dead, at now #{now}: #{inspect(actions)}"
      end
    end

    test "a spawner beyond the pair range does not hold the spawner back", %{zone: zone} do
      %{first: first, beyond: beyond, foe: foe} = pair_guids(zone)

      for now <- [-60_000, 60_000] do
        state =
          scene(zone_state(zone),
            keep: [first, beyond],
            deadlines: %{beyond => now + 2_000}
          )

        actions =
          CreepingSpawner.on_cast_completed(
            @spell,
            [],
            context(state, first, watching(foe), now)
          )

        assert brought(actions) == [:crawler],
               "a spawner 41.88 m away, casting at now #{now}, held it back: #{inspect(actions)}"
      end
    end
  end

  # The two spawners of the pair, and the next spawner within the 60 m crawlers go at but outside the 15 m of a
  # pair. `foe`: a player near them, so that the cast has someone to send a crawler at.
  defp pair_guids(zone) do
    [{ax, ay, az}, {bx, by, bz}] = @pair
    between = {(ax + bx) / 2, (ay + by) / 2, (az + bz) / 2}
    foe = enter_place(zone, connection(), between, 9_210, @sturdy)

    [%{entity: %{guid: first}}] = creatures_of(zone, @spawner, hd(@pair), 2.0)
    [%{entity: %{guid: second}}] = creatures_of(zone, @spawner, List.last(@pair), 2.0)
    [%{entity: %{guid: beyond}}] = creatures_of(zone, @spawner, @beyond_pair, 2.0)
    %{first: first, second: second, beyond: beyond, foe: foe}
  end

  defp enter_at(zone, conn, distance, id, health \\ @health, level \\ 46),
    do: enter_place(zone, conn, beside(distance), id, health, level)

  # `Instance.enter` recomputes a full bar from the character's properties (BaseHealth: 9 200 at level 46),
  # so a player enters at that bar whatever `health:` the fixture asks for. It is the bar every health
  # assertion here has to be about, not the fixture's input. Only a player of `@sturdy` health has that much
  # after it, to outlive a crawler for as long as a test looks.
  defp enter_place(zone, conn, position, id, health \\ @health, level \\ 46) do
    guid =
      enter(zone, conn,
        id: id,
        position: position,
        character: [faction_id: 166, level: level],
        health: health,
        luck: false
      )

    _ = full_bar(zone, guid)
    if health == @sturdy, do: sturdy(zone, guid)
    guid
  end

  defp sturdy(zone, guid),
    do: :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy, max_health: @sturdy})

  defp beside(distance) do
    {x, y, z} = @spawner_at
    {x + distance, y, z}
  end

  defp walk_to(zone, guid, distance),
    do: Instance.player_moved(zone, guid, beside(distance), {0.0, 0.0, 0.0})

  defp health(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity.health
  end

  # The bar a player enters with, asserted to be a full one, so that a later comparison has a bar of the
  # player's own to be about.
  defp full_bar(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)

    assert entity.health > 0, "the player entered with an empty bar"

    assert entity.health == entity.max_health,
           "the player entered at #{entity.health} of #{entity.max_health}"

    entity.health
  end

  defp zone_state({world, instance}),
    do: :sys.get_state(Instance.via_tuple(world, instance), 30_000)

  defp down?(zone, guid) do
    auras = zone_state(zone).player_info[guid][:auras] || %{}
    Enum.any?(auras, fn {_, aura} -> Map.get(aura, :cc_state) == @knockdown end)
  end

  defp opcodes(ms), do: for({opcode, _} <- collect_packets_for(ms), do: opcode)

  # What the script sees in a zone's state, with the clock chosen (the zone's own by default).
  defp context(state, spawner, script_state, now \\ nil) do
    key = {:creature, spawner, CreepingSpawner}

    Context.new(
      state,
      key,
      spawner,
      script_state,
      [],
      %{},
      now || System.monotonic_time(:millisecond)
    )
  end

  # A spawner that has noticed `foe` and has no cast due.
  defp watching(foe), do: %{watching: true, ready_at: nil, foe: foe, hit_by: nil}

  # A zone in which exactly the spawners `keep` stand, each with the cast deadline given (`nil`: none, the key
  # absent), and no crawler of theirs unless one is asked for: `crawlers: [{spawner, at, alive?}]`, a crawler of
  # that spawner's near `at`.
  defp scene(state, opts) do
    creatures = state.zone_creatures.creatures
    keep = Keyword.fetch!(opts, :keep)
    deadlines = Keyword.get(opts, :deadlines, %{})

    creatures =
      for guid <- keep, c = Map.get(creatures, guid), into: %{} do
        case Map.fetch(deadlines, guid) do
          {:ok, nil} -> {guid, Map.delete(c, :casting_until)}
          {:ok, at} -> {guid, Map.put(c, :casting_until, at)}
          :error -> {guid, c}
        end
      end

    creatures =
      Enum.reduce(Keyword.get(opts, :crawlers, []), creatures, fn {owner, at, alive?}, acc ->
        guid = Enum.max(Map.keys(creatures) ++ [0]) + 1 + map_size(acc)
        Map.put(acc, guid, sibling_crawler(owner, at, alive?))
      end)

    %{state | zone_creatures: %{state.zone_creatures | creatures: creatures}}
  end

  defp partner_deadline(state, partner),
    do: state.zone_creatures.creatures[partner][:casting_until]

  # A crawler of the spawner `owner` near `at`, alive or dead, as a spawner's own crawler is: its spawn def names
  # the spawner (`add_of`), and it stands still.
  defp sibling_crawler(owner, at, alive?) do
    template = %{
      id: @crawler,
      name: "Creeping Crawler",
      level: 46,
      max_health: 1,
      faction: :hostile,
      display_info: 0,
      ai_type: :aggressive
    }

    %{
      entity: %Entity{
        guid: 0,
        type: :creature,
        name: "Creeping Crawler",
        level: 46,
        position: at,
        rotation: {0.0, 0.0, 0.0},
        creature_id: @crawler,
        health: 1,
        max_health: 1
      },
      template: template,
      ai:
        AI.new(at, wander_enabled: false) |> Map.put(:state, if(alive?, do: :idle, else: :dead)),
      spawn_position: at,
      spawn_def: %{
        creature_id: @crawler,
        position: [elem(at, 0), elem(at, 1), elem(at, 2)],
        add_of: owner
      },
      incarnation: 1,
      respawn_timer: nil,
      world_id: 1061
    }
  end

  # The crawlers a cast that ran to its end brought (none when the script sent nothing).
  defp brought(actions),
    do: for({:spawn, @crawler, _at, _opts} <- List.wrap(actions), do: :crawler)

  defp noticed(state, spawner), do: state |> context(spawner, nil) |> Context.noticed()

  # Whom the crawlers of a cast that `foe` set off attack.
  defp engaged(state, spawner, foe) do
    script_state = %{watching: true, ready_at: nil, foe: foe, hit_by: nil}
    actions = CreepingSpawner.on_cast_completed(@spell, [], context(state, spawner, script_state))
    {:engage, _, foes} = List.last(actions)
    foes
  end

  defp crawlers(zone, position \\ @spawner_at) do
    zone
    |> creatures_of(@crawler, position, 100.0)
    |> Enum.filter(&(&1.ai.state != :dead))
  end

  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end
