defmodule BezgelorWorld.Zone.CreatureWanderTest do
  @moduledoc """
  Idle creatures walk about by kind (#1291, `BezgelorWorld.Zone.CreatureWander`), on the captured creatures of the
  Northern Wilds (426), the Crimson Isle (870) and Alizar (51), ticked on a simulated clock (`seed: true`: the
  tick's time is the AI's clock), so minutes pass in a moment.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{AI, Movement}
  alias BezgelorData.{AmbientEmotes, IdleWander, Store}
  alias BezgelorWorld.{CreatureViewers, DesignedSpawns, EveryCreatureTick}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, CreatureWander}

  @moduletag timeout: 300_000

  @wilds 426
  @isle 870
  @alizar 51
  @step_ms 250
  @player 7_701
  @sight 200.0
  # How near a player a creature must be for a walk of it to start (designed-values.md, #1291).
  @walk_range 100.0

  setup_all do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@wilds))
    {:ok, wilds: cs}
  end

  # A player nobody attacks (stealthed), so what the creatures do is their own business.
  defp player({x, y, z}, extra \\ %{}) do
    Map.merge(
      %{
        position: {x, y, z},
        hit_radius: 1.0,
        faction: 166,
        alive?: true,
        level: 3,
        connection: nil,
        stealthed?: true
      },
      extra
    )
  end

  defp wanderers(cs), do: cs |> Creatures.list() |> Enum.filter(&Map.has_key?(&1, :wander))

  defp flat({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  # A walker of the busiest place (or round it) with a leg of 5 m or more from home: one whose walk shows.
  defp due_walker(cs) do
    home = busiest(cs)

    walker =
      cs
      |> wanderers()
      |> Enum.filter(&(flat(&1.spawn_position, home) <= 150.0))
      |> Enum.find(fn %{spawn_position: spawn, wander: walks} ->
        Enum.any?(walks.legs, fn
          {0, to, _bends} -> flat(CreatureWander.place(walks, spawn, to), spawn) >= 5.0
          _leg -> false
        end)
      end)

    assert walker, "no walker with a 5 m leg from its home near the busiest place"
    walker
  end

  # Its next walk is due at `now`.
  defp due_at(cs, guid, now), do: Creatures.update(cs, guid, &Map.put(&1, :wander_at, now))

  # A spot `metres` along x from `home`, on the side that keeps the creature's cell of the index in reach of the
  # tick's cell prefilter (100 m plus the widest circle): what the test is about is the distance itself.
  defp off({x, y, z}, metres) do
    if x - floor(x / 100.0) * 100.0 >= 50.0, do: {x - metres, y, z}, else: {x + metres, y, z}
  end

  # The home with the most wanderers within `sight`.
  defp busiest(cs, sight \\ @sight) do
    homes = Enum.map(wanderers(cs), & &1.spawn_position)
    Enum.max_by(homes, fn home -> Enum.count(homes, &(flat(&1, home) <= sight)) end)
  end

  # Is every place this creature walks to, and its home, within the walk range of `spot`?
  defp whole_walks_in?(%{spawn_position: home, wander: walks}, spot) do
    flat(home, spot) <= @walk_range and
      Enum.all?(
        1..div(tuple_size(walks.places), 3)//1,
        &(flat(CreatureWander.place(walks, home, &1), spot) <= @walk_range)
      )
  end

  # `seconds` of ticks from `now`; `fun` sees the creatures after every tick: `fun.(cs, now, acc)`. `tick`: the zone's,
  # or the reference that looks at every creature.
  defp run(cs, players, now, seconds, acc, fun, tick \\ &Creatures.tick/4) do
    Enum.reduce(1..(seconds * 4), {cs, now, acc}, fn n, {cs, now, acc} ->
      now = now + @step_ms

      {cs, _casts} = tick.(cs, players, now, idle: rem(n, 4) == 0, seed: true)
      {cs, now, fun.(cs, now, acc)}
    end)
  end

  defp run(cs, players, now, seconds) do
    {cs, now, _} = run(cs, players, now, seconds, nil, fn _, _, _ -> nil end)
    {cs, now}
  end

  # Ticks until `test.(creature)` is true of creature `guid`, for at most `seconds`.
  defp until(cs, players, now, guid, seconds, test) do
    Enum.reduce_while(1..(seconds * 4), {cs, now}, fn n, {cs, now} ->
      now = now + @step_ms
      {cs, _casts} = Creatures.tick(cs, players, now, idle: rem(n, 4) == 0, seed: true)
      if test.(cs.creatures[guid]), do: {:halt, {:ok, cs, now}}, else: {:cont, {cs, now}}
    end)
    |> case do
      {:ok, cs, now} -> {cs, now}
      _ -> flunk("creature #{guid} did not get there in #{seconds} s")
    end
  end

  # A walker of the busy place, half a second into a walk of at least a second and a half.
  defp walking(cs) do
    home = busiest(cs)
    players = %{@player => player(home)}
    now = 1_000_000

    guid =
      cs |> wanderers() |> Enum.min_by(&flat(&1.spawn_position, home)) |> then(& &1.entity.guid)

    long? = &(&1.ai.state == :wandering and &1.ai.movement_duration >= 1_500)
    {cs, now} = until(cs, players, now, guid, 600, long?)
    now = now + 500
    {cs, _casts} = Creatures.tick(cs, players, now, idle: false, seed: true)
    assert cs.creatures[guid].ai.state == :wandering
    {cs, players, now, guid}
  end

  # The movement packets this process was sent as a viewer of `guid` so far.
  defp commands(guid) do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_command, data}} ->
        case SpellPacketDecode.entity_command(data) do
          %{guid: ^guid} = command -> [command | commands(guid)]
          _other -> commands(guid)
        end

      {:"$gen_cast", _other} ->
        commands(guid)
    after
      0 -> []
    end
  end

  defp stun(cs, guid, until), do: control(cs, guid, until, %{cc_state: 0})

  # Under the crowd control `extra` names, until `until`.
  defp control(cs, guid, until, extra) do
    aura = %{
      effect_unique_id: 1,
      effect_id: 1,
      spell4_id: 58_591,
      type: 17,
      caster_guid: guid,
      cast_id: 1,
      duration: 5_000,
      applied_at: until - 5_000,
      expires_at: until
    }

    Creatures.update(cs, guid, &Map.put(&1, :auras, %{1 => Map.merge(aura, extra)}))
  end

  test "creatures round a player walk, stay on their walks and in their circle, and come back home",
       %{
         wilds: cs
       } do
    # Those whose home and places are all in the walk range of the player: one that steps out of it stays there, as it should.
    all = wanderers(cs)

    {home, near} =
      all
      |> Enum.map(fn %{spawn_position: home} ->
        {home, for(c <- all, whole_walks_in?(c, home), do: c.entity.guid)}
      end)
      |> Enum.max_by(fn {_home, near} -> length(near) end)

    assert length(near) > 20

    # Per creature: how often it stood elsewhere, and how often at home again after that.
    {_cs, _now, seen} =
      run(cs, %{@player => player(home)}, 1_000_000, 900, %{}, fn cs, now, seen ->
        Enum.reduce(near, seen, fn guid, seen ->
          c = cs.creatures[guid]
          at = CreatureCombat.current_position(c, now)
          assert flat(at, c.spawn_position) <= c.wander.radius + 0.1
          assert abs(elem(at, 1) - elem(c.spawn_position, 1)) <= 5.0

          case {c.ai.state, AI.distance(at, c.spawn_position) < 0.5, Map.get(seen, guid)} do
            {:idle, false, nil} -> Map.put(seen, guid, :away)
            {:idle, true, :away} -> Map.put(seen, guid, :back)
            _ -> seen
          end
        end)
      end)

    assert map_size(seen) == length(near)

    # A quarter of an hour is some 40 stops: nearly every one has been home again (one in ten walks at the least).
    assert Enum.count(seen, fn {_guid, how} -> how == :back end) > 0.8 * length(near)
  end

  test "a walk is one leg at the model's walk speed, sent once", %{wilds: cs} do
    {cs, _players, _now, guid} = walking(cs)
    %{ai: ai, entity: entity, wander: walks} = c = cs.creatures[guid]
    {:ok, %{model_info_id: model}} = Store.get(:creatures, entity.creature_id)

    assert ai.wander_speed == (walks.speed || Store.get_model_walk_speed(model))
    assert ai.movement_duration == Movement.path_duration(ai.movement_path, ai.wander_speed)
    assert entity.position == List.last(ai.movement_path)

    places =
      for i <- 0..div(tuple_size(walks.places), 3),
          do: CreatureWander.place(walks, c.spawn_position, i)

    assert Enum.any?(places, &(AI.distance(&1, entity.position) < 0.01))
  end

  test "no creature walks, and nothing is changed, with no player near", %{wilds: cs} do
    {far, _} = run(cs, %{@player => player({90_000.0, 0.0, 90_000.0})}, 1_000_000, 120)
    {empty, _} = run(cs, %{}, 1_000_000, 120)

    for after_ticks <- [far, empty], c <- wanderers(cs) do
      assert after_ticks.creatures[c.entity.guid] == c
    end
  end

  test "through the tick: a walker's turn with its only player 120 m off is no walk; at 90 m it walks",
       %{
         wilds: cs
       } do
    %{entity: %{guid: guid}, spawn_position: home} = due_walker(cs)
    now = 1_000_000
    assert Enum.count(wanderers(cs), &(flat(&1.spawn_position, home) <= 200.0)) > 20
    due = due_at(cs, guid, now)

    # Its only player 120 m off: 30 s of ticks and it never sets out (it goes on waiting).
    far = %{@player => player(off(home, 120.0))}

    {after_far, _now, walked} = run(due, far, now, 30, 0, &count_walks(&1, guid, &2, &3))

    assert walked == 0

    assert {:idle, true} =
             {after_far.creatures[guid].ai.state,
              after_far.creatures[guid].entity.position == home}

    # The same walker with a player 90 m off, from the same starting place, takes its walks.
    near = %{@player => player(off(home, 90.0))}

    {after_near, _now, walked} = run(due, near, now, 120, 0, &count_walks(&1, guid, &2, &3))

    assert walked > 0
    assert after_near.creatures[guid].ai.state in [:idle, :wandering]

    # The accessor after the ticks: a change to the range shows in what a walker does before it shows here.
    assert CreatureWander.walk_range() == @walk_range
  end

  # How many walks of `guid` began by `now`, on top of `count`.
  defp count_walks(cs, guid, now, count) do
    case cs.creatures[guid] do
      %{ai: %{state: :wandering, movement_start_time: start}} when start == now -> count + 1
      _ -> count
    end
  end

  test "step/7 waits for a walker whose only player is beyond the walk range", %{wilds: cs} do
    %{entity: %{guid: guid}, spawn_position: home} = due_walker(cs)
    now = 1_000_000
    c = due_at(cs, guid, now).creatures[guid]
    player = player(off(home, 120.0))

    assert {:wait, %{wander_at: at, entity: %{position: ^home}, ai: %{state: :idle}}} =
             CreatureWander.step(c, true, [player.position], @walk_range, CreatureWander.no_starts(), now)

    assert at > now

    # A player within the range, and it sets out.
    near = player(off(home, 90.0))

    assert {:walk, [^home | _], %{ai: %{state: :wandering}}, _starts} =
             CreatureWander.step(c, true, [near.position], @walk_range, CreatureWander.no_starts(), now)
  end

  test "a walk under way when the player leaves the 100 m finishes its leg, then stands", %{
    wilds: cs
  } do
    {cs, _players, now, guid} = walking(cs)
    %{ai: ai0, spawn_position: home} = cs.creatures[guid]
    leg_end = List.last(ai0.movement_path)

    # The player goes 150 m off while it walks: it finishes this leg, goes no further.
    far = %{@player => player(off(home, 150.0))}
    {cs, now} = until(cs, far, now, guid, 30, &(&1.ai.state == :idle))
    assert flat(cs.creatures[guid].entity.position, leg_end) < 0.5

    {final, _now, _} =
      run(cs, far, now, 60, nil, fn cs, _now, _ ->
        refute cs.creatures[guid].ai.state == :wandering, "it set out with no player within 100 m"
      end)

    assert final.creatures[guid].ai.state == :idle
    assert flat(final.creatures[guid].entity.position, leg_end) < 0.5
  end

  test "a soldier, a quest giver and everything else without walks stand where they were captured",
       %{
         wilds: cs
       } do
    standing =
      for c <- Creatures.list(cs),
          not Map.has_key?(c, :wander),
          not c.ai.patrol_enabled,
          not c.ai.wander_enabled,
          not Map.has_key?(c, :rest),
          do: c

    # Soldier Benzaga and Commander Durek, with a player beside each and one in the busy place.
    soldier = Enum.find(standing, &(&1.entity.creature_id == 71_089))
    giver = Enum.find(standing, &(&1.entity.creature_id == 11_061))
    assert quest_giver?(giver)

    players =
      for {position, i} <-
            Enum.with_index([soldier.spawn_position, giver.spawn_position, busiest(cs)]),
          into: %{},
          do: {@player + i, player(position)}

    {later, _} = run(cs, players, 1_000_000, 180)

    for c <- standing do
      assert later.creatures[c.entity.guid].entity.position == c.entity.position, c.entity.name
    end

    refute Enum.any?(wanderers(cs), &quest_giver?/1)
  end

  defp quest_giver?(%{entity: %{creature_id: id}}) do
    case Store.get_creature_full(id) do
      {:ok, row} -> (row[:questIdGiven00] || 0) > 0 or (row[:questIdReceive00] || 0) > 0
      _ -> false
    end
  end

  test "a fight ends the walk; afterwards the creature takes up its walks and comes home", %{
    wilds: cs
  } do
    {cs, players, now, guid} = walking(cs)
    CreatureViewers.add(guid, self())
    on_exit(fn -> CreatureViewers.remove_all(self()) end)

    at = CreatureCombat.current_position(cs.creatures[guid], now)
    cs = Creatures.enter_combat(cs, guid, @player, now)
    assert cs.creatures[guid].ai.state == :combat
    assert AI.distance(cs.creatures[guid].entity.position, at) < 0.01
    assert [_stop | _] = commands(guid)

    # It takes no walk in the fight.
    beside = %{@player => player(at, %{stealthed?: false})}

    {cs, now, _} =
      run(cs, beside, now, 5, nil, fn cs, _now, _ ->
        refute cs.creatures[guid].ai.state == :wandering
      end)

    # The player gets away: it goes back to where the fight began, and on with its walks.
    {cs, now} = until(cs, %{}, now, guid, 120, &(&1.ai.state == :idle))
    assert AI.distance(cs.creatures[guid].entity.position, at) < 0.6
    {cs, now} = until(cs, players, now, guid, 120, &(&1.ai.state == :wandering))
    home = cs.creatures[guid].spawn_position

    {_cs, _now} =
      until(
        cs,
        players,
        now,
        guid,
        1_800,
        &(&1.ai.state == :idle and AI.distance(&1.entity.position, home) < 0.5)
      )
  end

  # A creature that starts a fight with a player 11 m from it and not at 13.5 m, with a place 4 m or more away.
  defp hostile_walker(cs) do
    Enum.find(wanderers(cs), fn %{spawn_position: {x, y, z} = home, wander: walks} = c ->
      seen = &CreatureCombat.aggro_target(c, visitor({x + &1, y, z}), home)
      last = div(tuple_size(walks.places), 3)

      seen.(11.0) == @player and seen.(13.5) == nil and
        Enum.any?(1..last, &(flat(CreatureWander.place(walks, home, &1), home) >= 4.0))
    end)
  end

  defp visitor(position), do: %{@player => player(position, %{stealthed?: false, level: 1})}

  test "a walking creature notices a player 12 m from where it is, not from its home" do
    # The Crimson Isle, where the Scarhide walk about.
    {_count, cs} = Creatures.load_spawns(Creatures.new(@isle))
    %{entity: %{guid: guid}, spawn_position: home} = hostile_walker(cs)
    hidden = %{@player => player(home)}

    off? = fn c ->
      c.ai.state == :wandering and hd(c.ai.movement_path) == home and
        flat(List.last(c.ai.movement_path), home) >= 4.0
    end

    {cs, now} = until(cs, hidden, 1_000_000, guid, 3_600, off?)
    now = now + round(cs.creatures[guid].ai.movement_duration * 0.6)
    {cs, _casts} = Creatures.tick(cs, hidden, now, idle: false, seed: true)
    c = cs.creatures[guid]
    assert c.ai.state == :wandering
    {ax, ay, az} = at = CreatureCombat.current_position(c, now)
    away = flat(at, home)
    assert away > 2.0

    # Players straight on from it, as seen from home: one it doesn't notice, one it does, who is out of its reach
    # at home.
    {hx, _, hz} = home
    beyond = &{ax + (ax - hx) / away * &1, ay, az + (az - hz) / away * &1}
    {far, _casts} = Creatures.tick(cs, visitor(beyond.(13.5)), now, idle: true, seed: true)
    assert far.creatures[guid].ai.state == :wandering

    assert CreatureCombat.aggro_target(c, visitor(beyond.(11.0)), home) == nil
    {near, _casts} = Creatures.tick(cs, visitor(beyond.(11.0)), now, idle: true, seed: true)
    c = near.creatures[guid]
    assert c.ai.state == :combat
    # The fight begins where it had got to.
    assert flat(c.entity.position, at) < 0.6
    assert c.spawn_position == home
  end

  test "a creature a player turns to stops where it is and stands for a while", %{wilds: cs} do
    {cs, players, now, guid} = walking(cs)
    CreatureViewers.add(guid, self())
    on_exit(fn -> CreatureViewers.remove_all(self()) end)

    at = CreatureCombat.current_position(cs.creatures[guid], now)
    cs = Creatures.hold_wander(cs, guid, now)
    assert %{ai: %{state: :idle}, entity: %{position: ^at}} = cs.creatures[guid]
    assert [_stop] = commands(guid)

    {cs, now} = run(cs, players, now, div(CreatureWander.hold_ms(), 1000) - 1)
    assert cs.creatures[guid].entity.position == at
    assert commands(guid) == []

    # From the middle of its way it goes on along it.
    {cs, _now} = until(cs, players, now, guid, 120, &(&1.ai.state == :wandering))
    c = cs.creatures[guid]
    assert flat(c.entity.position, c.spawn_position) <= c.wander.radius + 0.1

    # Nothing else is touched by a click.
    other = Enum.find(Creatures.list(cs), &(not Map.has_key?(&1, :wander)))
    assert Creatures.hold_wander(cs, other.entity.guid, now) === cs
    assert Creatures.hold_wander(cs, nil, now) === cs

    # Nor is one that is hardly ever at rest.
    restless = put_in(cs.creatures[guid].wander[:restless], true)
    assert Creatures.hold_wander(restless, guid, now) === restless
  end

  test "crowd control stops the walk and no other begins until it ends", %{wilds: cs} do
    {cs, players, now, guid} = walking(cs)
    cs = stun(cs, guid, now + 60_000)
    {cs, now} = run(cs, players, now, 1)
    at = cs.creatures[guid].entity.position
    assert cs.creatures[guid].ai.state == :idle

    {cs, now} = run(cs, players, now, 55)
    assert cs.creatures[guid].entity.position == at

    until(cs, players, now, guid, 120, &(&1.ai.state == :wandering))
  end

  test "a root and a tether stop the walk where it is; a snare does not", %{wilds: cs} do
    {cs, players, now, guid} = walking(cs)
    walker = cs.creatures[guid]
    at = CreatureCombat.current_position(walker, now)
    goal = walker.entity.position
    assert flat(at, goal) > 0.5
    tether = %{anchor_id: 1, anchor_position: at, length: 3.0}

    for held <- [%{cc_state: 2}, %{cc_state: 20, tether: tether}] do
      held_cs = control(cs, guid, now + 60_000, held)
      {held_cs, _now} = run(held_cs, players, now, 55)
      assert %{ai: %{state: :idle}, entity: %{position: position}} = held_cs.creatures[guid]
      # (its next tick is 250 ms on)
      assert flat(position, at) <= 1.0, "held by #{inspect(held.cc_state)}, it went #{flat(position, at)} m on"
      assert flat(position, goal) > 0.1
    end

    {cs, now} = cs |> control(guid, now + 60_000, %{cc_state: 21}) |> run(players, now, 1)
    assert cs.creatures[guid].ai.state == :wandering or cs.creatures[guid].entity.position == goal
    {cs, _now} = until(cs, players, now, guid, 60, &(&1.ai.state == :idle))
    assert cs.creatures[guid].entity.position == goal
  end

  # The emotes this process was sent as a viewer so far.
  defp emotes do
    receive do
      {:"$gen_cast", {:send_packet, :server_emote, _data}} -> 1 + emotes()
    after
      0 -> 0
    end
  end

  test "a creature on a walk plays no emote; one that came due is played when it stands", %{
    wilds: cs
  } do
    %{entity: %{guid: guid}, spawn_position: home} =
      Enum.find(wanderers(cs), fn c ->
        entry = AmbientEmotes.get(c.entity.creature_id)
        entry && not Map.has_key?(entry, :within)
      end)

    CreatureViewers.add(guid, self())
    on_exit(fn -> CreatureViewers.remove_all(self()) end)
    players = %{@player => player(home)}
    {cs, now} = until(cs, players, 1_000_000, guid, 600, &(&1.ai.state == :wandering))
    emotes()

    cs = Creatures.update(cs, guid, &Map.put(&1, :next_emote_at, now))
    ends? = &(&1.ai.state != :wandering or emotes() > 0)
    {cs, now} = until(cs, players, now, guid, 60, ends?)
    assert cs.creatures[guid].ai.state == :idle, "it emoted on its way"

    run(cs, players, now, 2)
    assert emotes() == 1
  end

  test "a creature a script, a use or a tag has hold of does not walk", %{wilds: cs} do
    home = busiest(cs)

    [a, b, c | _] =
      cs
      |> wanderers()
      |> Enum.sort_by(&flat(&1.spawn_position, home))
      |> Enum.map(& &1.entity.guid)

    cs =
      cs
      |> Creatures.update(a, &Map.put(&1, :script_flags, %{passive: true}))
      |> Creatures.set_busy(b, true, @player)
      |> Creatures.update(c, &Map.put(&1, :tag, {@player, 0}))

    {later, _} = run(cs, %{@player => player(home)}, 1_000_000, 120)

    for guid <- [a, b, c],
        do: assert(later.creatures[guid].entity.position == cs.creatures[guid].entity.position)
  end

  test "a creature comes back to life at its captured place, facing as captured", %{wilds: cs} do
    {cs, _players, now, guid} = walking(cs)
    before = cs.creatures[guid]
    fell = CreatureCombat.current_position(before, now)
    {_result, cs} = Creatures.damage(cs, guid, 0, 100_000_000, now)
    :ok = Creatures.cancel_timers(cs)
    # Killed on its way it lies where it fell, not at the end of the walk.
    assert cs.creatures[guid].ai.state == :dead
    assert AI.distance(cs.creatures[guid].entity.position, fell) < 0.6
    cs = Creatures.respawn(cs, guid)
    c = cs.creatures[guid]

    assert c.spawn_position == before.spawn_position
    assert c.entity.position == c.spawn_position
    assert c.entity.rotation == Creatures.spawn_rotation(c.spawn_def[:rotation])
    assert Creatures.index_consistent?(cs)
  end

  test "one at a post turns to its captured facing when it is back there, and nowhere else", %{
    wilds: cs
  } do
    %{entity: %{guid: guid}, spawn_position: home, spawn_def: spawn_def} = due_walker(cs)
    players = %{@player => player(home)}
    facing = Creatures.spawn_rotation(spawn_def[:rotation])
    CreatureViewers.add(guid, self())
    on_exit(fn -> CreatureViewers.remove_all(self()) end)

    stands? = &(&1.ai.state == :idle and &1.entity.position != home)
    back? = &(&1.ai.state == :idle and &1.entity.position == home)
    turns = fn -> for %{commands: [{:set_rotation, yaw}]} <- commands(guid), do: yaw end

    for post <- [true, false] do
      cs = Creatures.update(cs, guid, &Map.put(&1, :wander, %{&1.wander | post: post, home: 1.0}))
      {cs, now} = until(cs, players, 1_000_000, guid, 600, stands?)
      refute cs.creatures[guid].entity.rotation == facing
      assert turns.() == []
      {cs, _now} = until(cs, players, now, guid, 600, back?)
      assert cs.creatures[guid].entity.rotation == facing == post
      assert length(turns.()) == if(post, do: 1, else: 0)
    end
  end

  test "a unit walks round the place it appears at; one a script spawns there does not walk", %{
    wilds: cs
  } do
    {_id, [a, b | _]} =
      cs
      |> wanderers()
      |> Enum.group_by(& &1.entity.creature_id)
      |> Enum.max_by(fn {_id, all} -> length(all) end)

    {x, y, z} = b.spawn_position
    spawn_def = %{a.spawn_def | position: [x, y, z]}
    {1, moved} = Creatures.load_spawns(Creatures.new(@wilds), spawns: [spawn_def])
    [c] = Creatures.list(moved)
    assert c.spawn_position == b.spawn_position
    assert c.wander == b.wander
    refute c.wander == a.wander

    {{:ok, guid}, scripted} = Creatures.spawn_dynamic(Creatures.new(@wilds), spawn_def)
    refute Map.has_key?(scripted.creatures[guid], :wander)
    assert scripted.wanderers == %{}
  end

  test "the tick walks the same creatures as one over all, and its index is a rebuild's", %{
    wilds: cs
  } do
    players = %{@player => player(busiest(cs))}
    none = fn _, _, _ -> nil end
    {walk, _, _} = run(cs, players, 1_000_000, 120, nil, none, &EveryCreatureTick.tick/4)
    {cull, _, _} = run(cs, players, 1_000_000, 120, nil, none)

    walked = Enum.count(wanderers(walk), &(&1.entity.position != &1.spawn_position))
    assert walked > 10

    # (What a creature keeps of its look at the players depends on which are looked at, not on what it does.)
    same = &Map.take(&1, [:entity, :ai, :wander_at])
    for c <- wanderers(walk), do: assert(same.(cull.creatures[c.entity.guid]) == same.(c))
    assert Creatures.index_consistent?(walk)
    assert Creatures.index_consistent?(cull)

    gone = Creatures.remove(cull, hd(wanderers(cull)).entity.guid)
    assert Creatures.index_consistent?(gone)
  end

  test "in Alizar's busiest place a player gets at most 11 walks a second within 100 m, and neighbours never start together" do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@alizar))

    # Only a walker with a player within 100 m starts, so the busiest place for walks is the home with the most
    # walkers within 100 m; the sight radius stays 200 m everywhere else.
    home = busiest(cs, @walk_range)
    walk_range = @walk_range
    near = Enum.count(wanderers(cs), &(flat(&1.spawn_position, home) <= walk_range))
    guids = MapSet.new(wanderers(cs), & &1.entity.guid)
    seconds = 300

    {_cs, _now, starts} =
      run(cs, %{@player => player(home)}, 1_000_000, seconds, [], fn cs, now, starts ->
        begun =
          for guid <- guids,
              %{ai: %{state: :wandering, movement_start_time: ^now, movement_path: [from | _]}} <-
                [cs.creatures[guid]],
              do: from

        # No walk begins further from the player than the walk range; within it, at most 11 in the second.
        assert Enum.all?(begun, &(flat(&1, home) <= walk_range))

        assert Enum.count(begun, &(flat(&1, home) <= walk_range)) <=
                 CreatureWander.starts_in_sight()

        for a <- begun, b <- begun, a != b, do: assert(flat(a, b) > CreatureWander.apart())
        [length(begun) | starts]
      end)

    # Each walk is one packet to each player who sees it.
    rate = Enum.sum(starts) / seconds

    IO.puts(
      "\n  Alizar's busiest place: #{MapSet.size(guids)} walkers, #{near} within 100 m, " <>
        "#{Float.round(rate, 2)} walks a second"
    )

    assert rate > 0.5
    assert rate <= 11.0
  end

  test "a tick looks only at the walkers whose time has come, near the players", %{wilds: cs} do
    home = busiest(cs)
    {cs, now} = run(cs, %{@player => player(home)}, 1_000_000, 60)
    all = length(wanderers(cs))
    near = Enum.count(wanderers(cs), &(flat(&1.spawn_position, home) <= 500.0))

    assert length(CreatureWander.due(cs.wanderers, [home], @sight, now)) <= near / 2
    assert CreatureWander.due(cs.wanderers, [], @sight, now) == []
    assert CreatureWander.due(cs.wanderers, [{90_000.0, 0.0, 90_000.0}], @sight, now) == []
    assert cs.wanderers |> Map.values() |> Enum.map(&map_size/1) |> Enum.sum() == all
  end

  test "a creature stands 5 to 15 s between two walks, one at a post 8 to 25 s, a small animal 3 to 8 s",
       %{wilds: cs} do
    walker = hd(wanderers(cs))
    now = 1_000_000

    # With nobody near, a creature whose time has come draws its next time from its own pause.
    next = fn walks, rand, late ->
      c = %{walker | wander: Map.merge(walker.wander, walks), wander_at: now - late}

      {:wait, c} =
        CreatureWander.step(c, true, [], @walk_range, CreatureWander.no_starts(), now, fn ->
          rand
        end)

      c.wander_at - now
    end

    for {walks, least, most} <- [
          {%{post: false, quick: false}, 5_000, 15_000},
          {%{post: true, quick: false}, 8_000, 25_000},
          {%{post: false, quick: true}, 3_000, 8_000},
          {%{post: false, quick: false, restless: true}, 0, 1_000}
        ] do
      assert {next.(walks, 0.0, 0), next.(walks, 1.0, 0)} == {least, most}

      # A time that came up to 25 s ago, the longest pause of all, still counts; one from before that was drawn
      # for a player who has left, and the creature starts at a random point of its pause.
      assert {next.(walks, 0.0, 25_000), next.(walks, 1.0, 25_000)} == {least, most}
      assert {next.(walks, 0.0, 25_001), next.(walks, 1.0, 25_001)} == {0, most}
    end
  end

  test "a creature we placed walks when the data has walks for it, and stands without them" do
    walks = &IdleWander.get(@alizar, &1.creature_id, List.to_tuple(&1.position))
    {[placed | _], [_ | _]} = @alizar |> DesignedSpawns.for_world() |> Enum.split_with(walks)
    assert placed.designed

    load = fn spawn_def ->
      {1, cs} = Creatures.load_spawns(Creatures.new(@alizar), spawns: [spawn_def])
      cs |> Creatures.list() |> hd()
    end

    walker = load.(placed)
    assert walker.wander == walks.(placed)
    [x, y, z] = placed.position
    refute Map.has_key?(load.(%{placed | position: [x + 1.0, y, z]}), :wander)

    # A vendor stands, placed by us or not. (The load marks one by its goods, whatever the definition says.)
    bare = Map.drop(walker, [:wander, :wander_at])
    assert CreatureWander.spawned(bare).wander == walker.wander
    vendor = %{bare | spawn_def: Map.put(bare.spawn_def, :vendor, true)}
    refute Map.has_key?(CreatureWander.spawned(vendor), :wander)
  end

  describe "way/4" do
    # Home, a place 5 m east and one 5 m north; a leg to each, with a bend on the first, and one between them.
    @walks %{
      kind: "test",
      home: 0.0,
      radius: 5.0,
      places: {500, 20, 0, 0, 0, 500},
      legs: [{0, 1, {250, 50, 0}}, {0, 2, {}}, {1, 2, {}}]
    }
    @home {100.0, 10.0, 100.0}

    test "from home to a place, over the leg's bends" do
      assert CreatureWander.way(@walks, @home, @home, fn -> 0.0 end) == [
               {102.5, 10.5, 100.0},
               {105.0, 10.2, 100.0}
             ]

      assert CreatureWander.way(@walks, @home, @home, fn -> 0.99 end) == [{100.0, 10.0, 105.0}]
    end

    test "from a place home as often as the kind is seen there, else on to the next" do
      at = {105.0, 10.2, 100.0}
      back = [{102.5, 10.5, 100.0}, @home]
      assert CreatureWander.way(@walks, @home, at, fn -> 0.05 end) == back
      assert CreatureWander.way(@walks, @home, at, fn -> 0.5 end) == [{100.0, 10.0, 105.0}]
      # A third of its stops at home: every second walk from elsewhere leads there.
      assert CreatureWander.way(%{@walks | home: 1 / 3}, @home, at, fn -> 0.49 end) == back
      assert CreatureWander.way(%{@walks | home: 1.0}, @home, at, fn -> 0.99 end) == back
    end

    test "from the middle of a leg on to an end of it, and from off its walks nowhere" do
      at = {101.25, 10.25, 100.0}
      assert CreatureWander.way(@walks, @home, at, fn -> 0.05 end) == [@home]

      assert CreatureWander.way(@walks, @home, at, fn -> 0.5 end) == [
               {102.5, 10.5, 100.0},
               {105.0, 10.2, 100.0}
             ]

      assert CreatureWander.way(@walks, @home, {96.0, 10.0, 96.0}, fn -> 0.5 end) == nil
    end

    test "one that walks a street goes back to the nearest point of it from off its walks" do
      street = Map.put(@walks, :street, true)
      assert [{x, y, z}] = CreatureWander.way(street, @home, {101.25, 10.0, 96.0}, fn -> 0.5 end)
      assert_in_delta x, 101.25, 0.2
      assert_in_delta y, 10.25, 0.2
      assert z == 100.0
      # On its walks it goes as all others do.
      assert CreatureWander.way(street, @home, @home, fn -> 0.0 end) ==
               CreatureWander.way(@walks, @home, @home, fn -> 0.0 end)
    end
  end

  test "one whose row names no model walks at the speed of its look, at a post as slowly as all there" do
    # (Everstar Grove: nobody in the Northern Wilds is one)
    {_count, cs} = Creatures.load_spawns(Creatures.new(990))
    looked = for %{wander: %{speed: speed}} = c <- wanderers(cs), speed != nil, do: c
    assert looked != []

    for %{wander: walks, ai: ai} <- looked do
      own = if walks.post, do: min(walks.speed, CreatureWander.post_speed()), else: walks.speed
      assert ai.wander_speed == own
    end

    assert Enum.any?(looked, &(&1.ai.wander_speed == 3.0))
  end

  test "creatures the data has no walks for get none" do
    assert IdleWander.get(@wilds, 1, {0.0, 0.0, 0.0}) == nil
    assert IdleWander.get(999_999, 1, {0.0, 0.0, 0.0}) == nil
  end
end
