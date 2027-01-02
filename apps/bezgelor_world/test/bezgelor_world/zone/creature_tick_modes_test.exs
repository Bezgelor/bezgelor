defmodule BezgelorWorld.Zone.CreatureTickModesTest do
  @moduledoc """
  The creature tick (`Zone.Creatures.tick/4`), which looks only at the creatures that can act, gives exactly the
  creatures and casts the full walk (`BezgelorWorld.EveryCreatureTick`, which goes through the creature map and asks
  none of the tick's lists) gives.

  The simulation runs both side by side over a simulated period of players who walk, stop and jump to camps; camps
  that wake, fight, evade, wander and patrol; idle creatures that walk about; scripted units; hazards; sparring pairs; ambient emotes;
  and creatures killed and respawned on the way. After every tick it compares the whole creature map (`==`: positions,
  AI state, legs, timers, threat, auras), the casts (sorted: the order the creatures are met in differs), and the
  set of players in a fight (`engaged/1`). Every 40 ticks it also checks that the indexes are what a rebuild gives
  and that each creature is filed under the cell it stands in.

  The AI reads the clock and the random stream. The tick's `seed: true` option gives each creature's turn the
  tick's clock and its own random stream, so the order does not matter.

  Run: `mix test test/bezgelor_world/zone/creature_tick_modes_test.exs` (about a simulated 5 minutes). The longer run
  (`TICK_SIM_SECONDS`, default 3600) is tagged `:slow`: `mix test ... --include slow`. Everything else here, the
  deliberate breaks too, is in the default run.

  Not covered by the simulation: pets and summons (`Zone.Pets`), one-way paths that despawn a creature at their end
  (`put_moved/2`), and the boss scripts of instance zones. Those run through their own tests.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.AI
  alias BezgelorWorld.EveryCreatureTick
  alias BezgelorWorld.Zone.{CreatureActivity, CreatureCombat, Creatures, Hazards}

  @world 1
  @snowstalker 11441
  @step_ms 250

  # Two places 8 and 9 m from home and the legs between them (Zone.CreatureWander).
  @walks %{
    kind: "test",
    home: 0.3,
    evidence: :name,
    radius: 9.0,
    places: {800, 0, 0, 0, 0, 900},
    legs: [{0, 1, {}}, {0, 2, {}}, {1, 2, {}}]
  }

  defp player(position, extra \\ %{}) do
    Map.merge(
      %{position: position, hit_radius: 1.0, faction: 166, alive?: true, level: 3, connection: nil, stealthed?: false},
      extra
    )
  end

  # `camps` creatures in clusters of 5 around a centre, with patrollers, wanderers, walkers, scripted units, hazards,
  # sparring pairs and ambient emoters among them; the rest stand.
  defp build(camps, rs) do
    # three recorded ones and three people with gestures of our choice (`within`)
    {ours, recorded} = BezgelorData.AmbientEmotes.all() |> Enum.sort() |> Enum.split_with(&match?({_, %{within: _}}, &1))
    emote_ids = for {id, _} <- Enum.take(recorded, 3) ++ Enum.take(ours, 3), do: id
    hazard_ids = Hazards.all() |> Map.keys() |> Enum.sort()

    Enum.reduce(1..camps, {Creatures.new(@world), rs, []}, fn i, {cs, rs, centres} ->
      {x, rs} = :rand.uniform_s(rs)
      {z, rs} = :rand.uniform_s(rs)
      {kind, rs} = :rand.uniform_s(rs)
      centre = {x * 3000.0, 0.0, z * 3000.0}

      {cs, rs, _} =
        Enum.reduce(1..5, {cs, rs, centre}, fn j, {cs, rs, {cx, _, cz} = c} ->
          {dx, rs} = :rand.uniform_s(rs)
          {dz, rs} = :rand.uniform_s(rs)
          pos = {cx + dx * 14.0, 0.0, cz + dz * 14.0}
          {{:ok, guid}, cs} = Creatures.spawn(cs, rem(i + j, 3) + 1, pos)

          cs =
            Creatures.update(cs, guid, fn cr ->
              cr =
                if kind < 0.5 do
                  cr
                  |> put_in([Access.key(:entity), Access.key(:creature_id)], @snowstalker)
                  |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0})
                else
                  cr
                end

              cond do
                # patrollers
                rem(i, 7) == 0 and j == 1 ->
                  {px, py, pz} = pos

                  wp = [
                    %{position: pos, pause_ms: 500},
                    %{position: {px + 30.0, py, pz}, pause_ms: 800},
                    %{position: {px + 30.0, py, pz + 25.0}, pause_ms: 0}
                  ]

                  %{cr | ai: AI.new(pos, patrol_waypoints: wp, patrol_speed: 4.0)}

                # wanderers with a short cooldown (the default is 5 s, so they move often)
                rem(i, 5) == 0 ->
                  %{cr | ai: AI.new(pos, wander_range: 25.0, wander_cooldown: 3000)}

                # a scripted unit: its script's business, `script_flags` set
                rem(i, 31) == 0 and j == 2 ->
                  Map.put(cr, :script_flags, %{passive: true})

                # a hazard (Zone.Hazards): casts at a player in reach
                rem(i, 23) == 0 and j == 4 and hazard_ids != [] ->
                  id = Enum.at(hazard_ids, rem(i, length(hazard_ids)))
                  cr = put_in(cr, [Access.key(:entity), Access.key(:creature_id)], id)
                  %{cr | ai: %{cr.ai | wander_enabled: false}}

                # ambient emotes: a creature with an entry in the emote table (spawned as that Creature2)
                rem(i, 9) == 0 and j == 3 and emote_ids != [] ->
                  id = Enum.at(emote_ids, rem(i, length(emote_ids)))
                  cr = put_in(cr, [Access.key(:entity), Access.key(:creature_id)], id)
                  %{cr | ai: %{cr.ai | wander_enabled: false}}

                # idle creatures that walk about (Zone.CreatureWander)
                rem(i, 4) == 1 and j >= 4 ->
                  Map.merge(cr, %{
                    ai: %{cr.ai | wander_enabled: false},
                    spawn_position: pos,
                    wander: @walks,
                    wander_at: nil
                  })

                # most creatures stand: no wandering (the spawn default is off)
                true ->
                  %{cr | ai: %{cr.ai | wander_enabled: false}}
              end
            end)

          # A sparring pair: the second member of each pair is staged on the first (Zone.Sparring).
          partner = guid - 1

          cs =
            # (A sparring creature must have an attack its model can play: the snowstalker has one.)
            if rem(i, 13) == 0 and j == 5 and Map.has_key?(cs.creatures, partner),
              do:
                Creatures.update(cs, guid, fn c ->
                  c
                  |> put_in([Access.key(:entity), Access.key(:creature_id)], @snowstalker)
                  |> Map.put(:spar_partner, partner)
                end),
              else: cs

          {cs, rs, c}
        end)

      {cs, rs, [centre | centres]}
    end)
    |> then(fn {cs, rs, centres} -> {cs, rs, Enum.reverse(centres)} end)
  end

  # A player walks, stops and now and then jumps to a camp.
  defp move_players(players, camps, rs, n) do
    Enum.reduce(Map.keys(players), {players, rs}, fn id, {players, rs} ->
      %{position: {x, y, z}} = players[id]
      {a, rs} = :rand.uniform_s(rs)
      {r, rs} = :rand.uniform_s(rs)
      {pick, rs} = :rand.uniform_s(rs)
      angle = a * 2 * :math.pi()

      pos =
        cond do
          rem(n, 1200) == id * 100 ->
            Enum.at(camps, min(trunc(pick * length(camps)), length(camps) - 1))

          r < 0.15 ->
            {x, y, z}

          true ->
            {x + :math.cos(angle) * 1.5, y, z + :math.sin(angle) * 1.5}
        end

      {Map.put(players, id, player(pos)), rs}
    end)
  end

  # Every creature is filed under the cell its stored position is in (or cannot be bounded): what the cull relies on.
  defp assert_filed(cs) do
    for {guid, c} <- cs.creatures do
      {px, _, pz} = c.entity.position
      cell = {floor(px / 40.0), floor(pz / 40.0)}

      case Map.get(cs.grid_cells, guid) do
        :mobile -> :ok
        cells -> assert cell in cells, "creature #{guid} at #{inspect(c.entity.position)} is not filed under #{inspect(cell)}"
      end
    end
  end

  # `spar_cast` carries a cast id from System.unique_integer (unique per call, so never equal between two ticks);
  # it is a label, not game state, and is compared without it.
  defp normalise(creatures) do
    Map.new(creatures, fn {g, c} ->
      case c do
        %{spar_cast: {_id, pids}} -> {g, %{c | spar_cast: {0, pids}}}
        _ -> {g, c}
      end
    end)
  end

  # Eight players, each at a camp of its own.
  defp eight_camps(camps),
    do: for(id <- 0..7, into: %{}, do: {id, player(Enum.at(camps, id * 30))})

  # Forty players: twenty within some 40 m of one camp, the others at camps of their own.
  defp a_crowd_and_others(camps) do
    {x, y, z} = hd(camps)

    for id <- 0..39, into: %{} do
      if id < 20,
        do: {id, player({x + rem(id, 5) * 8.0, y, z + div(id, 5) * 10.0})},
        else: {id, player(Enum.at(camps, id * 7))}
    end
  end

  # The walk's set and the culled set, side by side. `mutate` (tests only) changes the culled set before a tick, and
  # its indexes are made anew after it, so only the comparison can notice; `near_margin` changes its prefilter.
  # Raises (ExUnit.AssertionError) at the first tick they differ; `only:` says which creatures may (a deliberate
  # break's own: `fun.(creature, players, now)`), any other is a failure of another kind.
  defp simulate(seconds, opts \\ []) do
    steps = div(seconds * 1000, @step_ms)
    mutate = Keyword.get(opts, :mutate)
    own? = Keyword.get(opts, :only, fn _c, _players, _now -> true end)
    near_margin = Keyword.get(opts, :near_margin, 4.0)
    rs = :rand.seed_s(:exsss, {11, 22, 33})
    {cs0, rs, camps} = build(300, rs)
    assert Creatures.index_consistent?(cs0)
    assert map_size(cs0.creatures) == 1500

    players = Keyword.get(opts, :players, &eight_camps/1).(camps)
    base = System.monotonic_time(:millisecond)

    init = %{walk: cs0, cull: cs0}
    zero = %{fights: 0, evades: 0, moved: 0, walks: 0, casts: 0, sparring: 0, scripted: 0, hazards: 0, emotes: 0}

    {final, stats, _, _, _} =
      Enum.reduce(1..steps, {init, zero, players, rs, %{}}, fn n, {sts, stats, players, rs, revive} ->
        now = base + n * @step_ms
        {players, rs} = move_players(players, camps, rs, n)
        idle? = rem(n, 4) == 0

        # The same outside event in every set: now and then something is killed, and comes back 30 s later.
        {sts, revive} =
          if rem(n, 240) == 0 do
            guid = sts.walk.creatures |> Map.keys() |> Enum.sort() |> Enum.at(rem(n * 7919, 1500))

            {sts, killed?} =
              outside(sts, guid, fn cs -> cs |> Creatures.damage(guid, 0, 100_000_000, now) |> elem(1) end)

            {sts, if(killed?, do: Map.put(revive, n + 120, guid), else: revive)}
          else
            {sts, revive}
          end

        {sts, revive} =
          case Map.pop(revive, n) do
            {nil, revive} -> {sts, revive}
            {guid, revive} -> {elem(outside(sts, guid, &Creatures.respawn(&1, guid)), 0), revive}
          end

        walk_r = EveryCreatureTick.tick(sts.walk, players, now, idle: idle?, seed: true)
        cull_sts = if mutate, do: mutate.(sts.cull), else: sts.cull

        cull_r =
          Creatures.tick(cull_sts, players, now,
            idle: idle?,
            seed: true,
            near_margin: near_margin
          )

        {walk, walk_casts} = walk_r
        {cull, cull_casts} = cull_r
        walk_casts = Enum.sort(walk_casts)
        cull_casts = Enum.sort(cull_casts)

        walk_norm = normalise(walk.creatures)
        cull_norm = normalise(cull.creatures)

        unless cull_norm == walk_norm and cull_casts == walk_casts do
          differing = for {g, c} <- walk_norm, Map.fetch!(cull_norm, g) != c, do: g

          stray = for g <- differing, not own?.(walk_norm[g], players, now), do: g

          assert stray == [],
                 "creatures the break does not touch differ at tick #{n}: #{inspect(Enum.take(stray, 5))}"

          flunk(
            "the culled tick differs from the walk at tick #{n} (idle #{idle?}): creatures #{inspect(Enum.take(differing, 5))}, " <>
              "casts equal #{cull_casts == walk_casts}"
          )
        end

        cull = if mutate, do: Creatures.reindex(cull), else: cull

        assert Creatures.engaged(cull) == Creatures.engaged_walk(walk), "engaged differs at tick #{n}"

        # Void Slip asks the fighters only (`Creatures.forget/2`): nobody else has a threat list.
        listed = for {g, c} <- cull.creatures, c.ai.threat_table != %{}, do: {g, c.ai}

        for {g, ai} <- listed, not Map.has_key?(cull.active, g) do
          flunk("creature #{g} (#{ai.state}) has a threat list and is no fighter at tick #{n}")
        end

        units = for {_, ai} <- listed, {unit, _} <- ai.threat_table, uniq: true, do: unit

        for unit <- units do
          assert_forgotten(cull, unit, "at tick #{n}")
        end

        # The input of this tick, before it: its indexes are what a rebuild gives (checked every tick: the
        # divergence first shows at a tick the periodic check skips).
        assert Creatures.index_consistent?(sts.cull), "the culled set's input index differs from a rebuild at tick #{n}"

        if rem(n, 40) == 0 do
          assert Creatures.index_consistent?(cull), "the culled set's index differs from a rebuild at tick #{n}"
          assert_filed(cull)
        end

        states = Map.values(walk.creatures)

        stats = %{
          stats
          | fights: stats.fights + Enum.count(states, &(&1.ai.state == :combat)),
            evades: stats.evades + Enum.count(states, &(&1.ai.state == :evade)),
            moved: stats.moved + Enum.count(states, &(&1.ai.state in [:wandering, :patrol])),
            walks: stats.walks + Enum.count(states, &(Map.has_key?(&1, :wander) and &1.ai.state == :wandering)),
            casts: stats.casts + length(walk_casts),
            sparring: stats.sparring + Enum.count(states, &Map.has_key?(&1, :spar_partner)),
            scripted: stats.scripted + Enum.count(states, &Map.has_key?(&1, :script_flags)),
            hazards: stats.hazards + Enum.count(states, &Hazards.hazard?/1),
            emotes: stats.emotes + Enum.count(states, &(BezgelorData.AmbientEmotes.get(&1.entity.creature_id) != nil))
        }

        {%{walk: walk, cull: cull}, stats, players, rs, revive}
      end)

    IO.puts("\n  simulated #{seconds} s, #{steps} ticks: #{inspect(stats)}")
    assert normalise(final.cull.creatures) == normalise(final.walk.creatures)

    # The simulation exercised the paths the cull must not break.
    for {key, what} <- [fights: "fights", evades: "evades", moved: "moving creatures", walks: "walks of idle creatures", casts: "casts", sparring: "sparring pairs", scripted: "scripted units", hazards: "hazards", emotes: "ambient emoters"] do
      assert Map.fetch!(stats, key) > 0, "the simulation had no #{what}"
    end

    stats
  end

  # Does the same change to both sets, the walk's result copied to the culled set: an outside event (a kill, a
  # respawn) as the zone process makes it.
  defp outside(sts, guid, fun) do
    walk = fun.(sts.walk)
    state = Map.fetch!(walk.creatures, guid)
    cull = Creatures.update(sts.cull, guid, fn _ -> state end)
    {%{walk: walk, cull: cull}, state.ai.state == :dead}
  end

  @tag timeout: 600_000
  test "the culled tick equals the full walk over a simulated period" do
    simulate(String.to_integer(System.get_env("TICK_SIM_SECONDS", "300")))
  end

  # Each creature looks only at the players near it: with a crowd round some of them and one or none round the others.
  @tag timeout: 600_000
  test "the culled tick equals the full walk with a crowd at one camp and players alone at others" do
    simulate(120, players: &a_crowd_and_others/1)
  end

  @tag :slow
  @tag timeout: 1_800_000
  test "the culled tick equals the full walk over a simulated hour (slow)" do
    simulate(String.to_integer(System.get_env("TICK_SIM_SECONDS", "3600")))
  end

  # Dropping `unit` from the fighters' threat lists leaves every creature as dropping it from everyone's does
  # (a set without the fighters' index is walked), and nobody keeps it.
  defp assert_forgotten(cs, unit, at) do
    forgotten = Creatures.forget(cs, unit)
    walked = Creatures.forget(%{cs | active: nil, autonomous: nil}, unit)
    assert forgotten.creatures == walked.creatures, "dropping #{unit} differs from a walk #{at}"
    on_list? = fn {_, c} -> Map.has_key?(c.ai.threat_table, unit) end
    refute Enum.any?(forgotten.creatures, on_list?), "#{unit} is still on a list #{at}"
    forgotten
  end

  # One creature standing, one player at `distance` metres along x.
  defp one_pair(distance, player_extra \\ %{}) do
    cs = Creatures.new(@world)
    {{:ok, guid}, cs} = Creatures.spawn(cs, 1, {3000.0, 0.0, 3000.0})

    cs =
      Creatures.update(cs, guid, fn c ->
        %{c | ai: %{c.ai | wander_enabled: false, patrol_enabled: false}}
      end)

    players = %{1 => player({3000.0 + distance, 0.0, 3000.0}, player_extra)}
    {cs, players, guid}
  end

  # The walk and the culled tick must agree on the creature and the casts. The sweep covers the prefilter edge
  # (notice 12 m, reach 15 m, hit radii, the 2 m of `aggro_candidates/4` and the 4 m margin) and the awake-cell
  # edge of the activity range.
  describe "the aggro reach and the view range edges" do
    test "aggro gives the walk's answer from 8 m to 30 m, either side of the prefilter edge" do
      for step <- 0..44 do
        distance = 8.0 + step * 0.5
        {cs, players, _guid} = one_pair(distance)
        t = System.monotonic_time(:millisecond)

        walk = EveryCreatureTick.tick(cs, players, t, idle: true, seed: true)
        cull = Creatures.tick(cs, players, t, idle: true, seed: true)
        assert elem(walk, 0).creatures == elem(cull, 0).creatures, "differs at #{distance} m"
        assert elem(walk, 1) == elem(cull, 1), "casts differ at #{distance} m"
      end
    end

    test "the creatures that notice a player do so in the walk and in the culled tick alike" do
      # Within the 12 m notice range (`CreatureCombat`) some creatures notice; the walk decides which, and the
      # culled tick must decide the same.
      results =
        for distance <- [4.0, 6.0, 8.0, 10.0] do
          {cs, players, guid} = one_pair(distance)
          t = System.monotonic_time(:millisecond)
          {walk, _} = EveryCreatureTick.tick(cs, players, t, idle: true, seed: true)
          {cull, _} = Creatures.tick(cs, players, t, idle: true, seed: true)
          assert walk.creatures == cull.creatures
          walk.creatures[guid].ai.state
        end

      assert Enum.all?(results, &(&1 in [:idle, :combat]))
    end

    test "a scripted unit with a wider reach notices a player the prefilter leaves out" do
      states =
        # On both sides: the creature stands on the edge of its grid cell (40 m), so on one of them the
        # player's box reaches it up to 60 m away, whatever its script says.
        for distance <- [20.0, -20.0, 45.0, -45.0, 55.0, -55.0, 75.0, -75.0] do
          # (of the creature's own level: a player above it is noticed from nearer, `CreatureCombat.level_factor/2`)
          {cs, players, guid} = one_pair(distance, %{level: 1})

          cs =
            Creatures.update(cs, guid, fn c ->
              c
              |> put_in([Access.key(:entity), Access.key(:creature_id)], @snowstalker)
              |> Map.merge(%{
                spawn_def: %{faction1: 171, faction2: 171, entity_type: 0},
                script_flags: %{aggro_range: 60.0}
              })
            end)

          t = System.monotonic_time(:millisecond)
          {walk, _} = EveryCreatureTick.tick(cs, players, t, idle: true, seed: true)
          {cull, _} = Creatures.tick(cs, players, t, idle: true, seed: true)
          assert walk.creatures == cull.creatures, "differs at #{distance} m"
          walk.creatures[guid].ai.state
        end

      assert states == List.duplicate(:combat, 6) ++ [:idle, :idle]
    end

    test "a player just outside the activity range is treated as the walk treats it" do
      range = CreatureActivity.default_range()

      for offset <- [range - 1.0, range, range + 1.0, range + 40.0] do
        {cs, players, _guid} = one_pair(offset)
        t = System.monotonic_time(:millisecond)
        walk = EveryCreatureTick.tick(cs, players, t, idle: true, seed: true)
        cull = Creatures.tick(cs, players, t, idle: true, seed: true)
        assert elem(walk, 0).creatures == elem(cull, 0).creatures, "differs at offset #{offset}"
      end
    end
  end

  # One on its way is filed under every cell of its leg, and has to see the players of all of them.
  test "a patroller notices a player at the far end of a leg over three cells, in the walk and in the culled tick alike" do
    for {from, to} <- [{3010.0, 3090.0}, {3090.0, 3010.0}] do
      {cs, _players, guid} = one_pair(0.0)

      cs =
        Creatures.update(cs, guid, fn c ->
          waypoints = for x <- [from, to], do: %{position: {x, 0.0, 3000.0}, pause_ms: 0}

          Map.merge(c, %{
            entity: %{c.entity | position: {from, 0.0, 3000.0}, creature_id: @snowstalker},
            spawn_def: %{faction1: 171, faction2: 171, entity_type: 0},
            ai: AI.new({from, 0.0, 3000.0}, patrol_waypoints: waypoints, patrol_speed: 4.0)
          })
        end)

      players = %{1 => player({to, 0.0, 3000.0}, %{level: 1})}
      base = System.monotonic_time(:millisecond)

      {walk, _cull, cells} =
        Enum.reduce(1..100, {cs, cs, 0}, fn n, {walk, cull, cells} ->
          opts = [idle: rem(n, 4) == 0, seed: true]
          {walk, walk_casts} = EveryCreatureTick.tick(walk, players, base + n * @step_ms, opts)
          {cull, cull_casts} = Creatures.tick(cull, players, base + n * @step_ms, opts)
          assert cull.creatures == walk.creatures, "from #{from}: the patroller differs at tick #{n}"
          assert cull_casts == walk_casts, "from #{from}: the casts differ at tick #{n}"
          {walk, cull, max(cells, length(cull.grid_cells[guid]))}
        end)

      assert cells >= 3
      assert walk.creatures[guid].ai.state == :combat, "from #{from}: it never noticed the player"
    end
  end

  # The players a creature looks at are found by the cells it is filed under; one on a way with bends is filed in
  # every cell its way goes through (three here, 100 m), one on a curved path under no cell.
  test "a creature on a way with bends or on a curved path notices the player beside it, as the walk does" do
    now = System.monotonic_time(:millisecond)
    {cs, _players, guid} = one_pair(0.0)
    foe = %{spawn_def: %{faction1: 171, faction2: 171, entity_type: 0}}

    # Two players: one brings the creature into the look round, the other stands beside it, 100 m from the way's ends.
    way = [{3000.0, 0.0, 3000.0}, {3000.0, 0.0, 3100.0}, {3010.0, 0.0, 3100.0}, {3010.0, 0.0, 3000.0}]

    bent = fn c ->
      Map.merge(c, foe)
      |> Map.put(:move, %{
        from: hd(way),
        to: List.last(way),
        aim: List.last(way),
        points: way,
        started_at: now - 10_000,
        arrives_at: now + 10_000
      })
    end

    nodes = for x <- [2900.0, 3000.0, 3100.0, 3200.0], do: %{position: {x, 0.0, 3100.0}, delay: 0.0, frame_time: 0.0}
    {:ok, spline} = BezgelorCore.Spline.new(1, nodes, 1, 0, 1.0)

    curved = fn c ->
      ai = AI.new({3000.0, 0.0, 3100.0}, patrol_spline: spline, patrol_spline_elapsed: 0.0)
      ai = %{ai | state: :patrol, movement_start_time: now - 1_000}
      Map.merge(c, foe) |> Map.merge(%{ai: ai, entity: %{c.entity | position: {3000.0, 0.0, 3100.0}}})
    end

    players = %{
      1 => player({3005.0, 0.0, 3000.0}, %{level: 1}),
      2 => player({3003.0, 0.0, 3102.0}, %{level: 1})
    }

    for {name, change, filed} <- [{"bent", bent, 3}, {"curved", curved, :mobile}] do
      cs = Creatures.update(cs, guid, &change.(%{&1 | entity: %{&1.entity | creature_id: @snowstalker}}))
      assert if(filed == :mobile, do: cs.grid_cells[guid] == :mobile, else: length(cs.grid_cells[guid]) == filed)

      {_walk, cull} =
        Enum.reduce(1..8, {cs, cs}, fn n, {walk, cull} ->
          opts = [idle: rem(n, 4) == 0, seed: true]
          {walk, _} = EveryCreatureTick.tick(walk, players, now + n, opts)
          {cull, _} = Creatures.tick(cull, players, now + n, opts)
          assert cull.creatures == walk.creatures, "#{name}: the creature differs at tick #{n}"
          {walk, cull}
        end)

      assert Map.keys(cull.creatures[guid].ai.threat_table) == [2], "#{name}: it never noticed the player beside it"
    end
  end

  # Patrollers 70 m apart in a row across the zero of both axes, one player: near ones walk, far ones stand.
  defp a_row do
    for x <- -600..600//50, reduce: Creatures.new(@world) do
      cs ->
        from = {x + 7.0, 0.0, 7.0 - x}
        {{:ok, guid}, cs} = Creatures.spawn(cs, 1, from)

        Creatures.update(cs, guid, fn c ->
          waypoints = for d <- [0.0, 20.0], do: %{position: {x + 7.0 + d, 0.0, 7.0 - x}, pause_ms: 0}
          %{c | ai: AI.new(from, patrol_waypoints: waypoints, patrol_speed: 4.0)}
        end)
    end
  end

  defp side_by_side(walk, cull, players, base, ticks, extra) do
    Enum.reduce(ticks, {walk, cull}, fn n, {walk, cull} ->
      opts = [idle: rem(n, 4) == 0, seed: true] ++ extra
      {walk, _} = EveryCreatureTick.tick(walk, players, base + n * @step_ms, opts)
      {cull, _} = Creatures.tick(cull, players, base + n * @step_ms, opts)
      assert cull.creatures == walk.creatures, "the row differs at tick #{n} (#{inspect(extra)}, #{inspect(players[1].position)})"
      {walk, cull}
    end)
  end

  test "who is far from every player is left alone alike on both sides of zero, with any activity range" do
    base = System.monotonic_time(:millisecond)
    cs = a_row()

    for at <- [{-250.0, 0.0, 250.0}, {-30.0, 0.0, 30.0}, {250.0, 0.0, -250.0}],
        extra <- [[], [activity_range: 80.0], [activity_range: 350.0]] do
      {_walk, cull} = side_by_side(cs, cs, %{1 => player(at)}, base, 1..40, extra)
      walked = Enum.count(cull.creatures, fn {guid, c} -> c != cs.creatures[guid] end)
      assert walked > 0 and walked < map_size(cs.creatures)
    end
  end

  test "after a gap in the ticks the creatures are filed anew (a zone that ran older code in between)" do
    base = System.monotonic_time(:millisecond)
    players = %{1 => player({-30.0, 0.0, 30.0})}
    row = a_row()
    {walk, cull} = side_by_side(row, row, players, base, 1..40, [])

    # The older code kept the other lists and left these two as they were: here, filed nowhere near.
    stale = %{cull | awake_cells: Map.new(cull.awake_cells, fn {{x, z}, l} -> {{x + 70, z}, l} end)}
    refute Creatures.index_consistent?(stale)

    {_walk, cull} = side_by_side(walk, stale, players, base + 60_000, 1..40, [])
    assert Creatures.index_consistent?(cull)
  end

  # A hazard is looked at every tick (Zone.Hazards): a player crosses one in less than the idle tick's second.
  test "a hazard casts at a player on it between two idle ticks, in the walk and in the culled tick alike" do
    casting =
      for {id, _} <- Hazards.all() do
        {cs, players, guid} = one_pair(0.2)
        cs = Creatures.update(cs, guid, &put_in(&1, [Access.key(:entity), Access.key(:creature_id)], id))
        t = System.monotonic_time(:millisecond)
        {walk, walk_casts} = EveryCreatureTick.tick(cs, players, t, idle: false, seed: true)
        {cull, cull_casts} = Creatures.tick(cs, players, t, idle: false, seed: true)
        assert cull_casts == walk_casts, "the casts of hazard #{id} differ"
        assert cull.creatures == walk.creatures, "hazard #{id} differs"
        if walk_casts != [], do: id
      end

    # Those that cast at a Dominion player (166) who steps on them: one that holds its spell on waits for a viewer, a mine for its foe.
    expected = for {id, h} <- Hazards.all(), not is_map_key(h, :hold_ms), Map.get(h, :foe, 166) == 166, do: id
    assert casting |> Enum.reject(&is_nil/1) |> Enum.sort() == Enum.sort(expected)
  end

  describe "the threat lists (Void Slip, a threat transfer)" do
    # A fighter with players 1 and 2 on its list, one with player 2 only, one on its way home that still
    # lists player 1, and one that stands.
    defp four do
      now = System.monotonic_time(:millisecond)

      {cs, [both, other, home, idle]} =
        Enum.reduce(0..3, {Creatures.new(@world), []}, fn n, {cs, guids} ->
          {{:ok, guid}, cs} = Creatures.spawn(cs, 1, {3000.0 + n * 50.0, 0.0, 3000.0})
          {cs, guids ++ [guid]}
        end)

      cs =
        for {guid, player} <- [{both, 1}, {both, 2}, {other, 2}, {home, 1}], reduce: cs do
          cs -> Creatures.damage(cs, guid, player, 1, now) |> elem(1)
        end

      cs = Creatures.update(cs, home, &%{&1 | ai: AI.start_evade(&1.ai)})
      {cs, %{both: both, other: other, home: home, idle: idle}}
    end

    defp listed(cs, guid), do: cs.creatures[guid].ai.threat_table |> Map.keys() |> Enum.sort()

    test "a player is dropped from every list, a fighter's and that of one on its way home" do
      {cs, at} = four()
      assert {listed(cs, at.both), listed(cs, at.other)} == {[1, 2], [2]}
      assert {listed(cs, at.home), listed(cs, at.idle)} == {[1], []}

      forgotten = assert_forgotten(cs, 1, "with four creatures")
      assert {listed(forgotten, at.both), listed(forgotten, at.other)} == {[2], [2]}
      assert {listed(forgotten, at.home), listed(forgotten, at.idle)} == {[], []}
      assert Creatures.index_consistent?(forgotten)

      # Nobody lists player 3: nothing changes.
      assert Creatures.forget(cs, 3) == cs
    end

    test "a threat transfer reaches a creature that fights, not one that stands or was killed by the hit" do
      {cs, at} = four()
      now = System.monotonic_time(:millisecond)
      threat = cs.creatures[at.other].ai.threat_table[2]

      cs = Creatures.transfer_threat(cs, at.other, 3, 25, now)
      cs = Creatures.transfer_threat(cs, at.other, 2, 25, now)
      assert cs.creatures[at.other].ai.threat_table == %{2 => threat + 25, 3 => 25}

      {{:ok, :killed, _}, cs} = Creatures.damage(cs, at.both, 1, 100_000_000, now)

      for guid <- [at.both, at.idle] do
        assert Creatures.transfer_threat(cs, guid, 3, 25, now) == cs
        assert listed(cs, guid) == []
      end
    end
  end

  describe "the indexes" do
    test "a creature written without the index is found by the check, and the tick differs from the walk" do
      cs = Creatures.new(@world)
      {{:ok, guid}, cs} = Creatures.spawn(cs, 1, {3000.0, 0.0, 3000.0})
      cs = Creatures.update(cs, guid, fn c -> %{c | ai: %{c.ai | wander_enabled: false}} end)
      # Far from the player, so that only the index (not the grid's near check) could bring it into the tick.
      players = %{1 => player({3500.0, 0.0, 3000.0})}
      assert cs.active[guid] == nil

      # The write bypasses put/2: the creature is a fighter in the map but not in the index.
      c = cs.creatures[guid]
      fighting = %{c | ai: %{c.ai | state: :combat, threat_table: %{1 => 10}}}
      bad = %{cs | creatures: Map.put(cs.creatures, guid, fighting)}

      refute Creatures.index_consistent?(bad)
      {walk, _} = EveryCreatureTick.tick(bad, players, 0, idle: false, seed: true)
      {cull, _} = Creatures.tick(bad, players, 0, idle: false, seed: true)
      refute walk.creatures == cull.creatures
    end

    test "an index entry left after a drop is found by the check, and the tick still runs" do
      cs = Creatures.new(@world)
      {{:ok, guid}, cs} = Creatures.spawn(cs, 1, {3000.0, 0.0, 3000.0})

      # A drop that forgets the indexes: the creature is gone from the map, its entries are not.
      bad = %{cs | creatures: Map.delete(cs.creatures, guid)}
      refute Creatures.index_consistent?(bad)

      {ok, _} =
        Creatures.tick(bad, %{1 => player({3010.0, 0.0, 3000.0})}, 0, idle: true, seed: true)

      assert ok.creatures == %{}
    end

    test "a struct without the indexes (a hot-loaded zone) is rebuilt on its first tick" do
      cs = Creatures.new(@world)
      {{:ok, guid}, cs} = Creatures.spawn(cs, 1, {3000.0, 0.0, 3000.0})

      # The keys themselves are missing, as in a struct built before they existed: all of them, or the newest.
      for keys <- [[:active, :autonomous, :awake_cells, :awake_cell], [:awake_cells, :awake_cell]] do
        old = Map.drop(cs, keys)
        refute Map.has_key?(old, :awake_cells)
        # A creature changed before the first tick (a hit) does not mind.
        old = Creatures.update(old, guid, & &1)

        {after_tick, _} = Creatures.tick(old, %{}, 0, idle: true)
        assert after_tick.active == %{}
        assert is_map(after_tick.awake_cells)
        assert Creatures.index_consistent?(after_tick)
        assert Map.has_key?(after_tick.creatures, guid)
      end
    end

    test "a set made by hand, with no grid, is indexed on its first tick, and its creatures act" do
      {cs, players, guid} = one_pair(4.0)
      bare = %Creatures{world_id: @world, creatures: cs.creatures}
      t = System.monotonic_time(:millisecond)

      {after_tick, casts} = Creatures.tick(bare, players, t, idle: true, seed: true)
      assert Creatures.index_consistent?(after_tick) and is_map(after_tick.grid)

      assert {%{creatures: creatures}, ^casts} =
               Creatures.tick(cs, players, t, idle: true, seed: true)

      assert after_tick.creatures == creatures
      assert Map.has_key?(creatures, guid)
    end
  end

  describe "the comparison catches a cull that is wrong (mutation checks)" do
    # Each breaks one rule of the cull on purpose. The comparison itself has to notice, within two simulated minutes
    # (the first look round, a second in, should do), and only by the creatures that rule is about.
    @describetag timeout: 300_000

    test "the near prefilter too small (a 16 m shorter margin)" do
      # What a player's look round finds: a creature within 15 m, the player's hit radius and 2 m.
      seen? = fn c, players, now ->
        {x, _, z} = CreatureCombat.current_position(c, now)

        Enum.any?(players, fn {_, %{position: {px, _, pz}}} ->
          :math.sqrt((px - x) ** 2 + (pz - z) ** 2) <= 18.0
        end)
      end

      assert_noticed(near_margin: -16.0, only: seen?)
    end

    test "the ambient emote creatures left out of the autonomous index" do
      assert_noticed(
        mutate: &without(&1, fn c -> emoter?(c) end),
        only: fn c, _, _ -> emoter?(c) end
      )
    end

    test "the patrollers left out of the autonomous index" do
      assert_noticed(
        mutate: &without(&1, fn c -> patroller?(c) end),
        only: fn c, _, _ -> patroller?(c) end
      )
    end

    test "those under way left out between two idle ticks" do
      assert_noticed(
        mutate: fn cs ->
          %{
            cs
            | awake_cells:
                Map.new(cs.awake_cells, fn {cell, l} ->
                  {cell, Map.new(l, &{elem(&1, 0), false})}
                end)
          }
        end,
        only: fn c, _, _ ->
          c.ai.patrol_enabled or c.ai.wander_enabled or Map.has_key?(c, :wander) or
            Hazards.hazard?(c)
        end
      )
    end

    test "the autonomous creatures filed under another cell than the one they are in" do
      assert_noticed(
        mutate: fn cs ->
          %{cs | awake_cells: Map.new(cs.awake_cells, fn {{x, z}, l} -> {{x + 7, z}, l} end)}
        end,
        only: fn c, _, _ -> Creatures.autonomous?(c) or c.ai.state in [:combat, :evade] end
      )
    end
  end

  defp assert_noticed(broken),
    do:
      assert_raise(ExUnit.AssertionError, ~r/the culled tick differs from the walk/, fn ->
        simulate(120, broken)
      end)

  # The set with the creatures `out?` names missing from the autonomous index and from its cells.
  defp without(cs, out?) do
    left = fn members -> Map.reject(members, fn {g, _} -> out?.(cs.creatures[g]) end) end

    %{
      cs
      | autonomous: left.(cs.autonomous),
        awake_cells: Map.new(cs.awake_cells, fn {cell, l} -> {cell, left.(l)} end)
    }
  end

  defp emoter?(c), do: BezgelorData.AmbientEmotes.get(c.entity.creature_id) != nil
  defp patroller?(c), do: c.ai.patrol_enabled == true
end
