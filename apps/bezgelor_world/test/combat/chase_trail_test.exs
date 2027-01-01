defmodule BezgelorWorld.Combat.ChaseTrailTest do
  @moduledoc """
  A chase to a player on a deck (`BezgelorWorld.Zone.ChaseTrail`): the creature goes up the
  ramp the player went up, not through it and the deck, and home the same way.

  The place: a floor at height 0, a ramp up from {20, 0} to {20, 20} (x, z), 10 m high, and a deck at that
  height beyond z = 20 that also reaches over the floor. No terrain: a world the server has no map of.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase, except: [creature: 2, player: 2]

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Zone.{ChaseTrail, CreatureCombat}

  @player 10
  @other 11
  @world 999_999
  # Commander Kriton, a Prime for a group (Creature2Difficulty 12).
  @boss 17_404
  # Along the floor to the ramp, up, and back over the deck to above where they came from.
  @way [
    {4.0, 0.0, 0.0},
    {20.0, 0.0, 0.0},
    {20.0, 10.0, 20.0},
    {20.0, 10.0, 24.0},
    {0.0, 10.0, 24.0}
  ]

  # How far `position` is from the nearest place one can stand at.
  defp off({x, y, z}) do
    ramp = if z >= -0.5 and z <= 20.5, do: abs(x - 20.0) + abs(y - z / 2)
    deck = if z >= 19.5, do: abs(y - 10.0)
    Enum.min([abs(y), ramp, deck])
  end

  # Where one is on the way `points` after `metres`.
  defp along([a, b | rest], metres) do
    length = AI.distance(a, b)

    if metres > length and rest != [] do
      along([b | rest], metres - length)
    else
      t = min(metres / length, 1.0)
      {{ax, ay, az}, {bx, by, bz}} = {a, b}
      {ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t}
    end
  end

  defp creature(position, creature_id \\ 11_441, leash \\ 500.0) do
    c = %{
      entity: %Entity{
        guid: 1,
        type: :creature,
        creature_id: creature_id,
        level: 3,
        health: 100,
        max_health: 100,
        position: position
      },
      ai: AI.new(position, wander_enabled: false),
      spawn_def: %{faction1: 171, faction2: 171, entity_type: 0},
      spawn_position: position,
      world_id: @world,
      leash_range: leash,
      run_speed: 7.0
    }

    CreatureCombat.entered_combat(%{c | ai: AI.enter_combat(c.ai, @player)}, position)
  end

  defp player(position, steps) do
    %{
      position: position,
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 3,
      connection: nil,
      unseen: MapSet.new(),
      world_id: @world,
      steps: steps
    }
  end

  # The trail of a player at 8 m/s along `points`, seen every 250 ms, and where they are.
  defp walk(points, ms, trail \\ nil, start \\ 0) do
    Enum.reduce(0..div(ms, 250), {nil, trail}, fn n, {_, trail} ->
      at = along(points, n * 2.0)
      {at, ChaseTrail.step(trail, at, start + n * 250)}
    end)
  end

  # Tick `c` for `ms`; `players` of the milliseconds gone. Every 50 ms where it is, and the creature.
  defp follow(c, start, ms, players) do
    Enum.map_reduce(0..div(ms, 50), c, fn n, c ->
      now = start + n * 50

      c =
        if rem(n, 5) == 0, do: c |> CreatureCombat.tick(players.(n * 50), now) |> elem(0), else: c

      {CreatureCombat.current_position(c, now), c}
    end)
  end

  defp worst(seen), do: seen |> Enum.map(&off/1) |> Enum.max()

  test "it follows a player up the ramp, and goes home down it" do
    home = {0.0, 0.0, 0.0}

    {seen, c} =
      follow(creature(home), 1_000_000, 14_000, fn ms ->
        {at, trail} = walk(@way, ms)
        %{@player => player(at, trail.points)}
      end)

    assert worst(seen) < 1.0
    {x, y, z} = List.last(seen)
    assert_in_delta y, 10.0, 0.5
    assert AI.distance({x, y, z}, {0.0, 10.0, 24.0}) < 8.0, "it stands at #{inspect({x, y, z})}"

    {seen, c} = follow(c, 1_014_250, 20_000, fn _ -> %{} end)
    assert worst(seen) < 1.0
    assert c.ai.state == :idle
    assert c.entity.position == home
    refute Map.has_key?(c, :steps)
  end

  test "a player who was up there before the fight is reached by the ramp too" do
    {at, trail} = walk(@way, 20_000)

    {seen, _} =
      follow(creature({0.0, 0.0, 0.0}), 1_000_000, 14_000, fn _ ->
        %{@player => player(at, trail.points)}
      end)

    assert worst(seen) < 1.0
    assert {_, y, _} = List.last(seen)
    assert_in_delta y, 10.0, 0.5
  end

  test "with no steps that lead there it is the straight line, and it arrives" do
    {at, _} = walk(@way, 20_000)

    for steps <- [[], [at]] do
      {seen, _} =
        follow(creature({0.0, 0.0, 0.0}), 1_000_000, 6_000, fn _ ->
          %{@player => player(at, steps)}
        end)

      assert worst(seen) > 2.0
      assert AI.distance(List.last(seen), at) < 8.0
    end
  end

  test "on a slope it runs straight, not the long way by where the player crossed its height" do
    # 5 m up in 100; the player came by 41 m off and stands 12 m up the slope.
    {at, trail} = walk([{41.0, 0.0, 0.0}, {41.0, 0.6, 12.0}, {0.0, 0.6, 12.0}], 10_000)
    assert at == {0.0, 0.6, 12.0}

    {seen, _} =
      follow(creature({0.0, 0.0, 0.0}), 1_000_000, 3_000, fn _ ->
        %{@player => player(at, trail.points)}
      end)

    assert Enum.all?(seen, fn {x, _, _} -> abs(x) < 0.5 end)
    assert AI.distance(List.last(seen), at) < 8.0
  end

  test "a way up that leaves its leash it does not take: it comes the straight way, and stays in the fight" do
    {at, trail} = walk(@way, 20_000)
    # Under the deck: the ramp's foot is 28 m from there, the player 10 m.
    under = {0.0, 0.0, 20.0}
    players = fn _ -> %{@player => player(at, trail.points)} end

    {seen, c} = follow(creature(under, 11_441, 25.0), 1_000_000, 6_000, players)
    assert c.ai.state == :combat
    assert AI.distance(List.last(seen), at) < 8.0

    # With the leash long enough it goes by the ramp.
    {seen, c} = follow(creature(under), 1_000_000, 14_000, players)
    assert c.ai.state == :combat
    assert worst(seen) < 1.0
    assert AI.distance(List.last(seen), at) < 8.0
  end

  describe "on its way up to a player on the deck" do
    # Three seconds of it: at the foot of the ramp.
    defp under_way do
      {at, trail} = walk(@way, 20_000)
      players = fn _ -> %{@player => player(at, trail.points)} end
      {seen, c} = follow(creature({0.0, 0.0, 0.0}), 1_000_000, 3_000, players)
      assert {x, _, _} = List.last(seen)
      assert x > 12.0
      {c, trail, %{@player => player(at, trail.points)}}
    end

    defp stays_below(c, players) do
      {seen, _} = follow(c, 1_003_250, 6_000, fn _ -> players end)
      assert Enum.all?(seen, fn {_, y, _} -> y < 3.0 end)
      assert AI.distance(List.last(seen), {0.0, 0.0, 24.0}) < 8.0
    end

    test "it turns to the player who steps off the edge, though they are at the same place on the map" do
      {c, trail, _} = under_way()
      below = {0.0, 0.0, 24.0}
      trail = ChaseTrail.step(trail, below, 30_000)
      stays_below(c, %{@player => player(below, trail.points)})
    end

    test "it turns to one right below who draws it away" do
      {c, _, players} = under_way()
      c = put_in(c.ai.threat_table, %{@player => 10, @other => 1_000})
      stays_below(c, Map.put(players, @other, player({0.0, 0.0, 24.0}, [])))
    end

    test "it takes the short way to another target on a slope, not all of that one's round" do
      {c, _, players} = under_way()
      # They came 40 m round and stand about 15 m from it, 0.6 m higher.
      {at, trail} = walk([{55.0, 0.0, 0.0}, {55.0, 0.6, -14.5}, {15.0, 0.6, -14.5}], 10_000)
      assert at == {15.0, 0.6, -14.5}
      c = put_in(c.ai.threat_table, %{@player => 10, @other => 1_000})
      players = Map.put(players, @other, player(at, trail.points))

      {seen, _} = follow(c, 1_003_250, 4_000, fn _ -> players end)
      assert Enum.all?(seen, fn {x, _, _} -> x < 25.0 end)
      assert AI.distance(List.last(seen), at) < 8.0
    end

    test "it is drawn at the height of the way, not on the ground under it, and so it stands up there" do
      {c, _, players} = under_way()
      assert c.move.mode == :raised

      {_, c} = follow(c, 1_003_250, 11_000, fn _ -> players end)
      assert c.move == nil
      assert {:now, @player} = c.climb
    end

    test "it never stands still where a part of the way ends" do
      {at, trail} = walk(@way, 20_000)

      {seen, _} =
        follow(creature({0.0, 0.0, 0.0}), 1_000_000, 14_000, fn _ ->
          %{@player => player(at, trail.points)}
        end)

      moving = Enum.take_while(seen, &(AI.distance(&1, at) > 8.0))
      assert length(moving) > 100

      for {a, b} <- Enum.zip(moving, tl(moving)),
          do: assert(AI.distance(a, b) > 0.05, "it stands at #{inspect(a)}")
    end
  end

  test "a slow creature does not give up on a way that leads away from its target first" do
    {at, trail} = walk(@way, 20_000)
    players = fn _ -> %{@player => player(at, trail.points)} end

    # Right below the player, 31 m from the foot of the ramp: 15 s at this pace, and a creature that gets
    # nowhere gives up after 10.
    c = %{creature({0.0, 0.0, 24.0}) | run_speed: 2.0}
    {seen, c} = follow(c, 1_000_000, 42_000, players)
    assert c.ai.state == :combat
    assert worst(seen) < 1.0
    assert AI.distance(List.last(seen), at) < 8.0
  end

  test "a boss keeps the straight line" do
    {at, trail} = walk(@way, 20_000)
    players = %{@player => player(at, trail.points)}

    {c, _} = CreatureCombat.tick(creature({0.0, 0.0, 0.0}, @boss), players, 1_000_000)
    refute Map.has_key?(c.move || %{}, :points)
    {c, _} = CreatureCombat.tick(creature({0.0, 0.0, 0.0}), players, 1_000_000)
    assert Map.has_key?(c.move, :points)
  end

  test "on one floor it takes the short way, not the player's round" do
    round = [{6.0, 0.0, 0.0}, {30.0, 0.0, 0.0}, {30.0, 0.0, 30.0}, {0.0, 0.0, 30.0}]
    {at, trail} = walk(round, 20_000)
    assert at == {0.0, 0.0, 30.0}

    {seen, _} =
      follow(creature({0.0, 0.0, 0.0}), 1_000_000, 5_000, fn _ ->
        %{@player => player(at, trail.points)}
      end)

    assert Enum.all?(seen, fn {x, _, _} -> abs(x) < 0.5 end)
    assert {_, _, z} = List.last(seen)
    assert z > 20.0
  end

  describe "the steps kept" do
    test "about one every 2 m, the newest first, and no more than 48" do
      {at, trail} = walk([{0.0, 0.0, 0.0}, {400.0, 0.0, 0.0}], 50_000)
      assert at == {400.0, 0.0, 0.0}
      assert length(trail.points) == 48
      assert hd(trail.points) == at
    end

    test "standing still changes nothing; a teleport begins anew" do
      trail = ChaseTrail.step(nil, {0.0, 0.0, 0.0}, 0)
      assert ChaseTrail.step(trail, {0.0, 0.0, 0.0}, 250) == trail
      trail = ChaseTrail.step(trail, {2.0, 0.0, 0.0}, 500)
      assert length(trail.points) == 2
      assert ChaseTrail.step(trail, {90.0, 0.0, 0.0}, 750).points == [{90.0, 0.0, 0.0}]
    end

    test "of a player none since a place it comes by again, as of a creature" do
      round = [
        {0.0, 0.0, 0.0},
        {10.0, 0.0, 0.0},
        {10.0, 0.0, 10.0},
        {0.0, 0.0, 10.0},
        {0.0, 0.0, 0.0}
      ]

      {_, trail} = walk(round, 3_000)
      assert length(trail.points) > 10
      {_, trail} = walk(round, 5_000)
      assert trail.points == [{0.0, 0.0, 0.0}]
    end

    test "none in the air of a jump" do
      heights = [0.0, 0.0, 1.6, 2.4, 2.3, 1.4, 0.0, 0.0, 0.0]

      trail =
        heights
        |> Enum.with_index()
        |> Enum.reduce(nil, fn {y, n}, trail ->
          ChaseTrail.step(trail, {n * 2.0, y, 0.0}, n * 250)
        end)

      assert Enum.all?(trail.points, fn {_, y, _} -> y == 0.0 end)
      assert hd(trail.points) == {16.0, 0.0, 0.0}
    end

    test "a creature's own, without the rounds it made" do
      round = [
        {0.0, 0.0, 0.0},
        {10.0, 0.0, 0.0},
        {10.0, 0.0, 10.0},
        {0.0, 0.0, 10.0},
        {0.0, 0.0, 0.0}
      ]

      steps = Enum.reduce(0..20, [], &ChaseTrail.walked(&2, along(round, &1 * 2.0)))
      assert steps == [{0.0, 0.0, 0.0}]

      steps = Enum.reduce(0..200, [], &ChaseTrail.walked(&2, {&1 * 2.0, 0.0, 0.0}))
      assert length(steps) == 48
      assert List.last(steps) == {0.0, 0.0, 0.0}
    end
  end

  test "in a running zone the creature takes the ramp" do
    packet_log(false)
    {zone, world_id} = start_zone()
    guid = enter_player(zone, 1, position: hd(@way))
    creature = spawn_creature(world_id, {0.0, 0.0, 0.0}, health: 5_000)

    :ok =
      BezgelorWorld.Zone.Instance.update_creature(
        zone,
        creature,
        &Map.put(&1, :auto_attack, false)
      )

    :ok = BezgelorWorld.Zone.Instance.creature_enter_combat(zone, creature, guid)

    # 8 m/s, a step every 250 ms.
    seen =
      for n <- 1..32 do
        Process.sleep(250)
        move(zone, guid, along(@way, n * 2.0))
        c = creature(zone, creature)
        CreatureCombat.current_position(c, System.monotonic_time(:millisecond))
      end

    assert worst(seen) < 1.5

    eventually(fn ->
      c = creature(zone, creature)
      {_, y, _} = CreatureCombat.current_position(c, System.monotonic_time(:millisecond))
      y > 8.0
    end)
  end
end
