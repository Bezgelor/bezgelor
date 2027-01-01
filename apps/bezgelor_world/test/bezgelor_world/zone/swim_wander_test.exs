defmodule BezgelorWorld.Zone.SwimWanderTest do
  @moduledoc """
  Idle creatures that swim (Creature2 flag 0x200) move about in the water (`BezgelorWorld.Zone.CreatureWander`, #1291): one that
  was captured far over the bed keeps its depth. The client would take it down to the bed by up to 2 m, so it is sent at
  its own height. One whose ways are all in deep water does so in the client's Swim mode, for the models of fish have
  no other animations; in a fight, thrown, and dead it swims where the water is a metre deep and walks where it is not. On
  the captured creatures of Olyssia (22), in the zone's own ticks.
  """
  use ExUnit.Case, async: false

  import Bitwise

  alias BezgelorCore.{AI, Spline}
  alias BezgelorData.{Fish, Store, Terrain, Water}
  alias BezgelorProtocol.{CreatureMovement, CreatureView, PacketReader}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, CreatureWander}

  @moduletag timeout: 300_000
  @olyssia 22
  # The water's surfaces are in the terrain directory's `.bzw` files, one a map: Olyssia's lakes, and Algoroc's (51) for a route.
  @no_water (for world <- [@olyssia, 51],
                 file = "#{Terrain.map_name(world)}.bzw",
                 not File.regular?(Path.join(Terrain.dir(), file)),
                 do: file)
            |> then(&(&1 != [] and "no #{Enum.join(&1, ", ")} in the terrain directory (tools/terrain/extract_terrain.py)"))
  @levian_bay 1387
  @swimmer 0x200
  @player 7_702
  @step_ms 250
  # ServerEntityCommand's SetMode, SetState, and SetStateDefault; the modes; the states of who moves
  @set_mode 27
  @set_state 24
  @set_state_default 26
  @walk 0
  @swim 1
  @swimming 0x282
  @moving 0x002
  @moving_on_ground 0x102

  setup_all do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@olyssia))
    {:ok, cs: cs}
  end

  test "it swims level to its place and back, at its own height", %{cs: cs} do
    c = level(cs)

    assert ServerEntityCreate.walk_mode(c) ==
             if(ServerEntityCreate.swims?(c), do: :swim, else: :raised)

    assert [_home | [_ | _]] = c.spawn_def.raised

    {cs, there, now} = goes(cs, c, :out, 1_000_000)
    assert AI.distance(there, c.spawn_position) >= 2.5
    assert_in_delta elem(there, 1), elem(c.spawn_position, 1), 0.02

    {_cs, back, _now} = goes(cs, c, :back, now)
    assert back == c.spawn_position
  end

  describe "in deep water" do
    setup %{cs: cs} do
      c =
        cs
        |> Creatures.list()
        |> Enum.sort_by(& &1.spawn_position)
        |> Enum.find(
          &(match?(%{wander: %{swims: true}}, &1) and CreatureCombat.combatant?(&1) and
              not Fish.fish?(&1.entity.creature_id))
        )

      assert c, "nobody swims in deep water"
      guid = c.entity.guid
      CreatureViewers.add(guid, self())
      me = self()
      on_exit(fn -> CreatureViewers.remove_all(me) end)
      {:ok, c: c, guid: guid, home: c.spawn_position}
    end

    test "it is made swimming, sets out swimming, and rests swimming", %{cs: cs, c: c, guid: guid} do
      assert %{mode: @swim, initial_commands: :client_defaults} =
               ServerEntityCreate.from_creature(c)

      {cs, now} = set_out(cs, c)
      assert told(guid) == [{@swim, @swimming}]
      assert %{mode: @swim} = ServerEntityCreate.from_creature(cs.creatures[guid])

      # Who comes by meanwhile is told so too.
      assert for(
               {:server_entity_command, data} <- CreatureView.packets_for(cs.creatures[guid]),
               do: heads(data)
             ) == [{guid, {@swim, @swimming}}]

      # Turned to by a player, it stays where it is, in the water.
      _ = Creatures.hold_wander(cs, guid, System.monotonic_time(:millisecond))
      assert told(guid) == [{@swim, :default}]

      {cs, _now} = until(cs, now, guid, c.spawn_position, &(&1.ai.state == :idle))
      assert told(guid) == []
      assert %{mode: @swim} = ServerEntityCreate.from_creature(cs.creatures[guid])
    end

    @tag skip: @no_water
    test "its water is the lake's, and that of a fish out at sea the sea's", %{
      cs: cs,
      c: c,
      home: home
    } do
      assert is_float(c.spawn_def.swims) and c.spawn_def.swims > elem(home, 1) + 0.9

      # Coastal Hookjaw
      sea = for c <- Creatures.list(cs), c.entity.creature_id == 9608, do: c.spawn_def[:swims]
      assert sea != [] and Enum.uniq(sea) == [-1000.0]
    end

    @tag skip: @no_water
    test "attacked where it rests or on its way, it swims on", %{cs: cs, c: c, guid: guid} do
      rested = Creatures.enter_combat(cs, guid, @player, 1_000_000)
      assert told(guid) == []
      assert ServerEntityCreate.from_creature(rested.creatures[guid]).mode == @swim

      {cs, now} = set_out(cs, c)
      _ = told(guid)
      _ = Creatures.enter_combat(cs, guid, @player, now + 500)
      assert told(guid) == [{@swim, :default}]
    end

    @tag skip: @no_water
    test "killed in its water it lies as one that swims, and so begins a new life", %{
      cs: cs,
      guid: guid
    } do
      cs = kill(cs, guid)
      refute Enum.any?(told(guid), &match?({@walk, _}, &1))
      assert ServerEntityCreate.from_creature(cs.creatures[guid]).mode == @swim

      cs = Creatures.respawn(cs, guid)
      assert [{@swim, :default} | _] = told(guid)
      assert ServerEntityCreate.from_creature(cs.creatures[guid]).mode == @swim
    end
  end

  test "a fish out at sea swims about under the sea's surface", %{cs: cs} do
    # Coastal Hookjaw
    c =
      cs
      |> Creatures.list()
      |> Enum.find(&match?(%{entity: %{creature_id: 9608}, wander: %{swims: true}}, &1))

    assert c, "no Coastal Hookjaw swims about"
    guid = c.entity.guid
    CreatureViewers.add(guid, self())
    me = self()
    on_exit(fn -> CreatureViewers.remove_all(me) end)

    {cs, now} = set_out(cs, c)
    assert told(guid) == [{@swim, @swimming}]
    assert Enum.all?(cs.creatures[guid].ai.movement_path, &(elem(&1, 1) < Fish.sea_level() - 1.9))

    {cs, _now} = until(cs, now, guid, c.spawn_position, &(&1.ai.state == :idle))
    assert Enum.all?(told(guid), &match?({@swim, _}, &1))
    assert %{mode: @swim} = ServerEntityCreate.from_creature(cs.creatures[guid])
  end

  test "a fish of another world's sea has its surface, and swims" do
    # Levian Longsnout, in the sea off Levian Bay
    {_count, cs} = Creatures.load_spawns(Creatures.new(@levian_bay))
    fish = for c <- Creatures.list(cs), c.entity.creature_id == 50_812, do: c
    assert Enum.count(fish, &match?(%{wander: %{swims: true}}, &1)) > 100
    assert fish |> Enum.map(& &1.spawn_def[:swims]) |> Enum.uniq() == [-1000.0]
    assert Enum.all?(fish, &(ServerEntityCreate.from_creature(&1).mode == @swim))
  end

  describe "at the shore" do
    @describetag skip: @no_water
    setup %{cs: cs} do
      # The swimmer nearest to a shore, the last point in the water on the way there, and the first out of it, by the terrain.
      {_far, c, wet, dry, inland} =
        for(
          %{spawn_def: %{swims: surface}} = c when is_float(surface) <- Creatures.list(cs),
          CreatureCombat.combatant?(c),
          {far, wet, dry, inland} <- shores(c, surface),
          # (at a place of its own it swims whatever the terrain says: `ServerEntityCreate.idle_mode/2`)
          Enum.all?([c.spawn_position | c.spawn_def[:raised] || []], &(AI.distance(&1, dry) > 3.0)),
          do: {far, c, wet, dry, inland}
        )
        |> Enum.min_by(&elem(&1, 0))

      guid = c.entity.guid
      CreatureViewers.add(guid, self())
      me = self()
      on_exit(fn -> CreatureViewers.remove_all(me) end)
      {:ok, c: c, guid: guid, home: c.spawn_position, wet: wet, dry: dry, inland: inland}
    end

    test "a way that leaves the water is walked, one in it is swum", %{
      cs: cs,
      guid: guid,
      wet: wet,
      dry: dry
    } do
      c = Creatures.enter_combat(cs, guid, @player, 1_000_000).creatures[guid]
      _ = told(guid)
      CreatureCombat.script_move(c, wet, 5.0, 1_000_000)
      assert told(guid) == [{@swim, @swimming}]
      CreatureCombat.script_move(c, dry, 5.0, 1_000_000)
      assert [{@walk, state}] = told(guid)
      assert state in [@moving, @moving_on_ground]

      ashore = put_in(c.entity.position, dry)
      assert ServerEntityCreate.from_creature(ashore).mode == nil
      CreatureCombat.script_move(ashore, wet, 5.0, 1_000_000)
      assert [{@walk, _}] = told(guid)

      # The same on its way home: who sees it there first sees it as the others do.
      back = %{ashore | ai: AI.start_evade(ashore.ai)}
      assert ServerEntityCreate.from_creature(back).mode == nil
      back = put_in(back.entity.position, wet)
      assert ServerEntityCreate.from_creature(back).mode == @swim
    end

    test "it chases a player onto the beach on foot, and swims again on its way back",
         %{cs: cs, guid: guid, home: home, inland: inland} do
      now = 1_000_000
      cs = Creatures.enter_combat(cs, guid, @player, now)
      beach = %{@player => player(inland, false)}
      ashore = &(told_so_far?(guid, @walk) and Map.get(&1, :move) == nil)
      {cs, now} = until(cs, now, guid, home, ashore, beach)
      there = cs.creatures[guid]
      assert there.ai.state == :combat
      told = heard(guid)
      assert Enum.any?(told, &match?({@walk, state} when state != :default, &1)), inspect(told)
      assert ServerEntityCreate.from_creature(there).mode == nil

      # The player is gone: off the beach on foot, home, where it swims.
      {cs, _now} = until(cs, now, guid, home, &(&1.ai.state == :idle), %{})
      told = heard(guid)
      assert {@walk, _} = Enum.find(told, &(elem(&1, 1) != :default))
      assert {@swim, :default} = List.last(told)
      assert ServerEntityCreate.from_creature(cs.creatures[guid]).mode == @swim
    end

    test "thrown out of the water it is on foot, thrown back it swims", %{
      cs: cs,
      guid: guid,
      wet: wet,
      dry: dry
    } do
      for opts <- [[], [blend: false]] do
        out = Creatures.forced_move(cs, guid, dry, 1_000_000, opts)
        assert [{@walk, _}] = told(guid)
        Creatures.forced_move(out, guid, wet, 1_000_000, opts)
        assert [{@swim, _}] = told(guid)
      end
    end

    test "left on land with nobody to fight, it is on foot until it is home", %{
      cs: cs,
      guid: guid,
      home: home,
      wet: wet,
      dry: dry
    } do
      # Thrown there.
      out = Creatures.forced_move(cs, guid, dry, 1_000_000)
      assert out.creatures[guid].ai.state == :idle
      assert ServerEntityCreate.from_creature(out.creatures[guid]).mode == nil
      back = Creatures.forced_move(out, guid, wet, 1_000_000)
      assert ServerEntityCreate.from_creature(back.creatures[guid]).mode == @swim

      # A fight that began there ends there.
      _ = told(guid)
      fought = Creatures.enter_combat(out, guid, @player, 1_000_000)
      {cs, _now} = until(fought, 1_000_000, guid, home, &(&1.ai.state == :idle), %{})
      assert cs.creatures[guid].entity.position == dry
      assert {@walk, :default} = List.last(told(guid))
      assert ServerEntityCreate.from_creature(cs.creatures[guid]).mode == nil

      # Its foes are friends all at once.
      cs = Creatures.enter_combat(out, guid, @player, 1_000_000)
      calm = CreatureCombat.stand_down(cs.creatures[guid], 1_000_000)
      assert calm.ai.state == :idle
      assert ServerEntityCreate.from_creature(calm).mode == nil
    end

    test "on its way home from the land it is on foot: to who comes by, attacked, and stunned", %{
      cs: cs,
      guid: guid,
      home: home,
      inland: inland
    } do
      now = 1_000_000

      # Its way begins ashore. It is told the mode of a way as it sets out, for all of it.
      cs =
        Creatures.update(cs, guid, fn c ->
          %{
            c
            | ai: AI.start_wander(c.ai, [inland, home], 30_000, now),
              entity: %{c.entity | position: inland}
          }
        end)

      there = cs.creatures[guid]
      assert ServerEntityCreate.from_creature(there).mode == nil

      assert [{^guid, {@walk, state}}] =
               for(
                 {:server_entity_command, data} <- CreatureView.packets_for(there),
                 do: heads(data)
               )

      assert state in [@moving, @moving_on_ground]

      fights = Creatures.enter_combat(cs, guid, @player, now + @step_ms)
      assert told(guid) == [{@walk, :default}]
      assert ServerEntityCreate.from_creature(fights.creatures[guid]).mode == nil

      cs = Creatures.apply_aura(cs, guid, stun(guid, now), now)
      {cs, _now} = until(cs, now, guid, home, &(&1.ai.state == :idle))
      assert told(guid) == [{@walk, :default}]
      assert AI.distance(cs.creatures[guid].entity.position, inland) < 2.0
      assert ServerEntityCreate.from_creature(cs.creatures[guid]).mode == nil
    end

    test "dead at the edge it lies as the water there has it", %{
      cs: cs,
      guid: guid,
      wet: wet,
      dry: dry
    } do
      for {point, mode} <- [{wet, @swim}, {dry, nil}] do
        cs = cs |> Creatures.forced_move(guid, point, 1_000_000) |> kill(guid)
        assert {told_mode, _} = List.last(told(guid))
        assert told_mode == (mode || @walk)
        assert ServerEntityCreate.from_creature(cs.creatures[guid]).mode == mode
      end
    end
  end

  test "a fish with a route swims along it, and who comes by is told so", %{cs: cs} do
    routed =
      for c <- Creatures.list(cs), Fish.fish?(c.entity.creature_id), c.ai.patrol_enabled, do: c

    assert length(routed) == 2
    me = self()
    on_exit(fn -> CreatureViewers.remove_all(me) end)

    for %{entity: %{guid: guid, position: at}} = c <- routed do
      CreatureViewers.add(guid, self())
      assert ServerEntityCreate.from_creature(c).mode == @swim
      {cs, _now} = until(cs, 1_000_000, guid, at, &(&1.ai.state == :patrol))
      assert told(guid) == [{@swim, @swimming}]
      there = cs.creatures[guid]
      assert ServerEntityCreate.from_creature(there).mode == @swim

      assert for(
               {:server_entity_command, data} <- CreatureView.packets_for(there),
               do: heads(data)
             ) ==
               [{guid, {@swim, @swimming}}]
    end
  end

  @tag skip: @no_water
  test "every route of a fish stays under water" do
    routed =
      for zone <- Store.get_all_spawn_zones(),
          spawn <- zone.creature_spawns,
          Fish.fish?(spawn.creature_id),
          path = spawn[:patrol_path_id],
          is_integer(path) and path > 0,
          do: {zone.world_id, path, spawn}

    assert length(routed) == 34

    # (One whose route has its way points in its spawn walks straight from one to the next; `Zone.Creatures.patrol_opts/4`.)
    {straight, curved} =
      Enum.split_with(routed, fn {_, _, spawn} -> is_list(spawn[:patrol_waypoints]) end)

    for {world, path, %{patrol_waypoints: points} = spawn} <- straight,
        # (one that goes round walks from the last to the first, too)
        round = if(spawn[:patrol_mode] in [:cyclic, :cyclic_reverse], do: Enum.take(points, 1), else: :discard),
        [%{position: {ax, ay, az}}, %{position: {bx, by, bz}}] <- Enum.chunk_every(points, 2, 1, round),
        i <- 0..20 do
      t = i / 20
      under_water!(world, path, {ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t})
    end

    for {world, path, spawn} <- curved do
      {:ok, %{nodes: nodes, spline_type: type}} = Store.get_spline(path)

      nodes =
        for n <- nodes,
            do: %{position: {n.position0, n.position1, n.position2}, delay: 0.0, frame_time: 0.0}

      {:ok, spline} = Spline.new(path, nodes, type || 1, spawn[:patrol_mode] || 0, 5.0)

      for i <- 0..400 do
        under_water!(world, path, Spline.position_at(spline, spline.cycle_ms * i / 400))
      end
    end
  end

  defp under_water!(world, path, {_, y, _} = at) do
    assert y < Fish.sea_level() or
             match?({:ok, depth} when depth > 1.0, Water.depth(world, at)),
           "route #{path} of world #{world} at #{inspect(at)}"
  end

  test "a fish that stands still swims where it is", %{cs: cs} do
    fish =
      for c <- Creatures.list(cs),
          Fish.fish?(c.entity.creature_id),
          c.ai.state == :idle,
          not c.ai.patrol_enabled,
          not Map.has_key?(c, :wander),
          do: c

    assert fish != []

    for c <- fish do
      packet = ServerEntityCreate.from_creature(c)
      assert packet.mode == @swim
      assert packet.position == c.entity.position
    end
  end

  test "one that wades, or walks on a deck, does not swim, unless it is a fish", %{cs: cs} do
    others =
      for %{wander: %{raised: true, swims: false}} = c <- Creatures.list(cs),
          not Fish.fish?(c.entity.creature_id),
          do: {ServerEntityCreate.movement_mode(c), ServerEntityCreate.from_creature(c)}

    # (some hover by their Creature2 row)
    walk = for {0, packet} <- others, do: packet
    assert walk != []

    assert for(
             p <- walk,
             p.mode != nil or p.initial_commands != :explicit,
             do: {p.creature_id, p.mode}
           ) == []

    refute Enum.any?(others, fn {_, packet} -> packet.mode == @swim end)
    assert for({mode, p} <- others, mode != 0, p.mode != mode, do: {p.creature_id, p.mode}) == []

    for mode <- [0, 2, :raised], do: assert(CreatureMovement.mode_commands(mode) == [])
  end

  # It sets out from home on its first way.
  defp set_out(cs, %{entity: %{guid: guid}, spawn_position: home}) do
    now = 1_000_000
    cs = Creatures.update(cs, guid, &%{&1 | wander_at: now})
    until(cs, now, guid, home, &(&1.ai.state == :wandering))
  end

  # The last point in the water and the first out of it from its home, in the directions that have both within 25 m, and one 12 m
  # farther up: `[{metres, wet, dry, inland}]`. The heights are the terrain's, or its own where that is lower.
  defp shores(%{spawn_position: {x, y, z}}, surface) do
    for turn <- 0..15,
        {dx, dz} = {:math.cos(turn * :math.pi() / 8), :math.sin(turn * :math.pi() / 8)},
        points =
          for(
            r <- 1..37,
            ground = Terrain.height_at(@olyssia, x + r * dx, z + r * dz),
            is_float(ground),
            do: {r, {x + r * dx, max(ground, y), z + r * dz}, surface - ground >= 1.0}
          ),
        {[_ | _] = wet, [{r, dry, false} | up]} when r <= 25 <- [
          Enum.split_while(points, &elem(&1, 2))
        ],
        {_, inland, false} <- [Enum.at(up, 11)],
        do: {r, wet |> List.last() |> elem(1), dry, inland}
  end

  defp stun(guid, now) do
    %{
      effect_unique_id: 1,
      effect_id: 1,
      spell4_id: 58_591,
      type: 17,
      cc_state: 0,
      caster_guid: @player,
      target_guid: guid,
      cast_id: 1,
      duration: 10_000,
      applied_at: now,
      expires_at: now + 10_000
    }
  end

  defp kill(cs, guid) do
    {_result, cs} = Creatures.damage(cs, guid, 0, 100_000_000, 1_000_000)
    :ok = Creatures.cancel_timers(cs)
    assert cs.creatures[guid].ai.state == :dead
    cs
  end

  # `told/1`, kept until `heard/1` asks for all of it.
  defp told_so_far?(guid, mode) do
    Process.put(:heard, Process.get(:heard, []) ++ told(guid))
    Enum.any?(Process.get(:heard), &match?({^mode, _}, &1))
  end

  defp heard(guid) do
    _ = told_so_far?(guid, nil)
    Process.delete(:heard)
  end

  # `{mode, state}` of each ServerEntityCommand `guid` was sent since the last call that begins with them: the mode nil when it
  # says none, the state `:default` for SetStateDefault. Turns are left out.
  defp told(guid) do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_command, data}} ->
        case heads(data) do
          {^guid, {_mode, _state} = head} -> [head | told(guid)]
          _ -> told(guid)
        end

      {:"$gen_cast", _other} ->
        told(guid)
    after
      0 -> []
    end
  end

  defp heads(data) do
    {:ok, unit, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, _time, r} = PacketReader.read_bits(r, 32)
    {:ok, _flags_and_count, r} = PacketReader.read_bits(r, 7)
    {:ok, id, r} = PacketReader.read_bits(r, 5)

    {mode, id, r} =
      if id == @set_mode do
        {:ok, mode, r} = PacketReader.read_bits(r, 32)
        {:ok, id, r} = PacketReader.read_bits(r, 5)
        {mode, id, r}
      else
        {nil, id, r}
      end

    case id do
      @set_state ->
        {:ok, state, _r} = PacketReader.read_bits(r, 32)
        {unit, {mode, state}}

      @set_state_default ->
        {unit, {mode, :default}}

      _turn ->
        {unit, nil}
    end
  end

  # A swimmer whose walks are all level: it was captured clear of the bed.
  defp level(cs) do
    c =
      cs
      |> Creatures.list()
      |> Enum.find(fn c ->
        match?(%{wander: %{raised: true}}, c) and swims?(c.entity.creature_id) and
          Enum.all?(legs(c), &(abs(dy(c, &1)) < 0.02))
      end)

    assert c, "nobody swims about"
    put_in(c.wander.legs, [hd(legs(c))])
  end

  defp swims?(creature_id) do
    {:ok, row} = Store.get_creature_full(creature_id)
    (row.flags &&& @swimmer) != 0
  end

  defp legs(%{wander: %{legs: legs}}), do: Enum.filter(legs, &match?({0, _, _}, &1))

  defp dy(%{wander: walks, spawn_position: {_, y, _} = home}, {_, to, _}),
    do: elem(CreatureWander.place(walks, home, to), 1) - y

  # It takes its one leg, all the way in the air: {creatures, where it stops, now}.
  defp goes(cs, %{entity: %{guid: guid}, spawn_position: home} = c, which, now) do
    cs = Creatures.update(cs, guid, &%{&1 | wander: c.wander, wander_at: now})
    {cs, now} = until(cs, now, guid, home, &(&1.ai.state == :wandering))
    path = cs.creatures[guid].ai.movement_path
    [{0, to, _}] = c.wander.legs
    place = CreatureWander.place(c.wander, home, to)
    assert List.first(path) == if(which == :out, do: home, else: place)

    {cs, now} = until(cs, now, guid, home, &(&1.ai.state == :idle))
    assert cs.creatures[guid].entity.position == List.last(path)
    assert List.last(path) == if(which == :out, do: place, else: home)
    {cs, List.last(path), now}
  end

  defp player(position, stealthed?) do
    %{
      position: position,
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 50,
      connection: nil,
      stealthed?: stealthed?
    }
  end

  # Ticks with a player beside its home whom it does not notice, or with `players`.
  defp until(cs, now, guid, home, test, players \\ nil) do
    player = player(home, true)

    Enum.reduce_while(1..400, {cs, now}, fn _n, {cs, now} ->
      now = now + @step_ms

      {cs, _casts} =
        Creatures.tick(cs, players || %{@player => player}, now, idle: true, seed: true)

      if test.(cs.creatures[guid]), do: {:halt, {:ok, cs, now}}, else: {:cont, {cs, now}}
    end)
    |> case do
      {:ok, cs, now} -> {cs, now}
      _ -> flunk("creature #{guid} did not get there")
    end
  end
end
