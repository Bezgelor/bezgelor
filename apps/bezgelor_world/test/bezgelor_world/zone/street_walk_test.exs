defmodule BezgelorWorld.Zone.StreetWalkTest do
  @moduledoc """
  Somebody who walks a whole street (`street_walks.json`, `BezgelorWorld.Zone.CreatureWander`, #1291): the settler of Elderoot on
  the Everstar road (world 990), 146 m, ticked on a simulated clock as in `CreatureWanderTest`.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.AI
  alias BezgelorData.IdleWander
  alias BezgelorWorld.EveryCreatureTick
  alias BezgelorWorld.Zone.{CreatureActivity, CreatureCombat, Creatures, CreatureWander}

  @moduletag timeout: 300_000

  @world 990
  @settler 45_776
  @home {-572.716, -906.2954, -3301.925}
  @step_ms 250
  @start 1_000_000

  setup_all do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@world))

    guid = settler(cs)
    assert %{wander: %{street: true} = walks} = cs.creatures[guid]
    {:ok, cs: cs, guid: guid, far: CreatureWander.place(walks, @home, 1), walks: walks}
  end

  # Nobody attacks it (stealthed).
  defp at(position),
    do: %{
      7_701 => %{
        position: position,
        hit_radius: 1.0,
        faction: 166,
        alive?: true,
        level: 3,
        connection: nil,
        stealthed?: true
      }
    }

  defp run(cs, players, now, seconds, tick \\ &Creatures.tick/4) do
    Enum.reduce(1..(seconds * 4), {cs, now}, fn n, {cs, now} ->
      now = now + @step_ms
      {cs, _casts} = tick.(cs, players, now, idle: rem(n, 4) == 0, seed: true)
      {cs, now}
    end)
  end

  # Ticks until `test.(creature, now)`, or nil after `seconds`.
  defp until(cs, players, now, guid, seconds, test) do
    Enum.reduce_while(1..(seconds * 4), {cs, now}, fn n, {cs, now} ->
      now = now + @step_ms
      {cs, _casts} = Creatures.tick(cs, players, now, idle: rem(n, 4) == 0, seed: true)
      if test.(cs.creatures[guid], now), do: {:halt, {:there, cs, now}}, else: {:cont, {cs, now}}
    end)
    |> case do
      {:there, cs, now} -> {cs, now}
      _ -> nil
    end
  end

  defp stands_at?(c, place),
    do: c.ai.state == :idle and AI.distance(c.entity.position, place) < 0.05

  defp to(cs, players, now, guid, place, seconds) do
    assert {cs, now} =
             until(cs, players, now, guid, seconds, fn c, _now -> stands_at?(c, place) end),
           "it did not come to #{inspect(place)}"

    {cs, now}
  end

  # A player 90 m from the far end, on the side away from home.
  defp beyond({x, y, z}), do: {x + 85.0, y, z + 28.0}

  test "it walks the whole street in one go", %{cs: cs, guid: guid, far: far, walks: walks} do
    players = at(@home)
    walking? = fn c, _now -> c.ai.state == :wandering end
    assert {cs, now} = until(cs, players, @start, guid, 120, walking?)
    c = cs.creatures[guid]
    assert hd(c.ai.movement_path) == @home
    assert AI.distance(List.last(c.ai.movement_path), far) < 0.01
    assert c.ai.movement_duration / 1000 * c.ai.wander_speed > 140.0
    assert length(c.ai.movement_path) == 2 + div(tuple_size(elem(hd(walks.legs), 2)), 3)

    # Half way it is found where it is by then, by a player near there and by none at either end.
    {cs, now} = run(cs, players, now, div(c.ai.movement_duration, 2_000))
    here = CreatureCombat.current_position(cs.creatures[guid], now)
    assert AI.distance(here, @home) > 40.0 and AI.distance(here, far) > 40.0

    seen? = fn spot ->
      Enum.any?(Creatures.in_range(cs, spot, 20.0, false, now), &(&1.entity.guid == guid))
    end

    assert seen?.(here)
    refute seen?.(@home) or seen?.(far)

    {cs, _now} = to(cs, players, now, guid, far, 60)
    assert Creatures.index_consistent?(cs)
  end

  test "it turns back for a player at the far end who is nowhere near its home", %{
    cs: cs,
    guid: guid,
    far: far
  } do
    {cs, now} = to(cs, at(@home), @start, guid, far, 180)
    {x, _, z} = player = beyond(far)

    # (Its home is out of reach of the tick from there, by cell too.)
    {hx, _, hz} = @home

    assert floor((x - 112.0) / 100) > floor(hx / 100) or
             floor((z - 112.0) / 100) > floor(hz / 100)

    {cs, _now} = to(cs, at(player), now, guid, @home, 180)
    assert Creatures.index_consistent?(cs)
  end

  test "it comes back from the far end for a player at its home, over 100 m away", %{
    cs: cs,
    guid: guid,
    far: far
  } do
    {cs, now} = to(cs, at(@home), @start, guid, far, 180)
    {hx, hy, hz} = @home
    {x, _, z} = player = {hx - 85.0, hy, hz - 28.0}

    # (The far end is out of reach of the tick from there, by cell too.)
    {fx, _, fz} = far

    assert floor((x + 112.0) / 100) < floor(fx / 100) or
             floor((z + 112.0) / 100) < floor(fz / 100)

    {cs, _now} = to(cs, at(player), now, guid, @home, 180)
    assert Creatures.index_consistent?(cs)
  end

  test "it comes back again and again for a player so far behind its home that the far end is asleep",
       %{
         walks: walks
       } do
    {x, y, z} = @home
    # A straight street of 145 m, for a player at the other side of its home.
    long = %{walks | places: {-14_500, 0, 0}, legs: [{0, 1, {}}], radius: 145.0}
    {cs, guid} = with_streets(%{@world => %{{@settler, x, y, z} => long}})
    far = {x - 145.0, y, z}
    players = at({x + 98.0, y, z})
    refute CreatureActivity.awake?(CreatureActivity.awake_cells(players), far)

    Enum.reduce(1..3, {cs, @start}, fn _round, {cs, now} ->
      there? = fn c, now -> AI.distance(CreatureCombat.current_position(c, now), far) < 0.05 end
      assert {cs, now} = until(cs, players, now, guid, 300, there?)
      to(cs, players, now, guid, @home, 300)
    end)
  end

  test "it stays where it is for one over 100 m from both ends", %{cs: cs, guid: guid, far: far} do
    {cs, now} = to(cs, at(@home), @start, guid, far, 180)
    {hx, hy, hz} = @home
    {cs, _now} = run(cs, at({hx - 105.0, hy, hz - 20.0}), now, 120)
    assert stands_at?(cs.creatures[guid], far)
  end

  test "stopped on the way it stands there, then goes on to an end of the street", %{
    cs: cs,
    guid: guid,
    far: far
  } do
    on_the_way? = fn c, now ->
      c.ai.state == :wandering and
        AI.distance(CreatureCombat.current_position(c, now), @home) > 60.0
    end

    assert {cs, now} = until(cs, at(@home), @start, guid, 180, on_the_way?)
    cs = Creatures.hold_wander(cs, guid, now)
    c = cs.creatures[guid]
    stopped = c.entity.position
    assert c.ai.state == :idle
    assert AI.distance(stopped, @home) > 59.0 and AI.distance(stopped, far) > 20.0
    assert Creatures.index_consistent?(cs)

    {cs, now} = run(cs, at(stopped), now, 8)
    assert cs.creatures[guid].entity.position == stopped

    ended? = fn c, _now -> stands_at?(c, far) or stands_at?(c, @home) end
    assert {_cs, _now} = until(cs, at(stopped), now, guid, 180, ended?)
  end

  test "the tick walks the same people as one over all, seen from either end", %{
    cs: cs,
    guid: guid,
    far: far
  } do
    {away, now} = to(cs, at(@home), @start, guid, far, 180)
    same = &Map.take(&1, [:entity, :ai, :wander_at])

    # (From home both ends are in reach of the tick, and it has one turn all the same, its first one too.)
    for {cs, now, spot} <- [{away, now, beyond(far)}, {away, now, @home}, {cs, @start, @home}] do
      {every, _now} = run(cs, at(spot), now, 45, &EveryCreatureTick.tick/4)
      {cull, _now} = run(cs, at(spot), now, 45)

      for c <- Creatures.list(every),
          Map.has_key?(c, :wander),
          do: assert(same.(cull.creatures[c.entity.guid]) == same.(c))

      # It has set off (its position is the end of its walk).
      assert AI.distance(cull.creatures[guid].entity.position, cs.creatures[guid].entity.position) >
               100.0

      assert Creatures.index_consistent?(cull)
    end

    # One that is gone is in none of its cells.
    gone = Creatures.remove(away, guid)
    assert Creatures.index_consistent?(gone)
    refute Enum.any?(gone.wanderers, fn {_cell, units} -> is_map_key(units, guid) end)
  end

  # Whatever happens to it on the way, it walks its street again afterwards, to both ends.
  describe "it never stops for good:" do
    # On its way with more than 60 m behind it and more than 40 m to go.
    setup %{cs: cs, guid: guid, far: far} do
      half? = fn c, now ->
        at = CreatureCombat.current_position(c, now)
        c.ai.state == :wandering and AI.distance(at, @home) > 60.0 and AI.distance(at, far) > 40.0
      end

      assert {cs, now} = until(cs, at(@home), @start, guid, 180, half?)
      {:ok, cs: cs, now: now, here: CreatureCombat.current_position(cs.creatures[guid], now)}
    end

    # It comes to both ends, with a player at the middle of the street (within 100 m of either end).
    defp walks_on(cs, now, guid, here, far) do
      for place <- [@home, far], reduce: {cs, now} do
        {cs, now} -> to(cs, at(here), now, guid, place, 600)
      end

      :ok
    end

    test "stunned", %{cs: cs, now: now, guid: guid, here: here, far: far} do
      stun = %{
        effect_unique_id: 1,
        effect_id: 1,
        spell4_id: 58_591,
        type: 17,
        cc_state: 0,
        caster_guid: guid,
        cast_id: 1,
        duration: 5_000,
        applied_at: now,
        expires_at: now + 5_000
      }

      cs = Creatures.update(cs, guid, &Map.put(&1, :auras, %{1 => stun}))
      {cs, now} = run(cs, at(here), now, 4)
      refute cs.creatures[guid].ai.state == :wandering
      walks_on(cs, now, guid, here, far)
    end

    test "drawn into a fight and led away", %{
      cs: cs,
      now: now,
      guid: guid,
      here: {x, y, z} = here,
      far: far
    } do
      cs = Creatures.enter_combat(cs, guid, 7_701, now)
      assert cs.creatures[guid].ai.state == :combat
      foe = put_in(at({x + 20.0, y, z}), [7_701, :stealthed?], false)
      {cs, now} = run(cs, foe, now, 5)
      # The player is gone: it goes back to where the fight began.
      assert {cs, now} = until(cs, %{}, now, guid, 120, fn c, _now -> c.ai.state == :idle end)
      walks_on(cs, now, guid, here, far)
    end

    test "pushed off its street", %{cs: cs, now: now, guid: guid, here: here, far: far} do
      cs = Creatures.hold_wander(cs, guid, now)

      cs =
        Creatures.update(cs, guid, fn %{entity: %{position: {x, y, z}} = entity} = c ->
          %{c | entity: %{entity | position: {x - 6.0, y, z + 6.0}}}
        end)

      assert Creatures.index_consistent?(cs)
      walks_on(cs, now, guid, here, far)
    end

    test "killed", %{cs: cs, now: now, guid: guid, here: here, far: far} do
      {_result, cs} = Creatures.damage(cs, guid, 0, 100_000_000, now)
      :ok = Creatures.cancel_timers(cs)
      assert cs.creatures[guid].ai.state == :dead
      {cs, now} = run(cs, at(here), now, 60)
      cs = Creatures.respawn(cs, guid)
      assert cs.creatures[guid].entity.position == @home
      assert Creatures.index_consistent?(cs)
      # (It is home already.)
      walks_on(cs, now, guid, here, far)
    end

    test "left alone for an hour by everybody", %{
      cs: cs,
      now: now,
      guid: guid,
      here: here,
      far: far
    } do
      {cs, now} = run(cs, %{}, now, 60)
      now = now + 3_600_000
      walks_on(cs, now, guid, here, far)
    end
  end

  test "without the file it walks its circle, as before" do
    {cs, guid} = with_streets(%{})
    assert %{wander: walks} = cs.creatures[guid]
    refute Map.has_key?(walks, :street)
    assert walks.radius <= 12.0
  end

  # The creatures as they are loaded with these streets, and which one the settler is.
  defp with_streets(streets) do
    shipped = IdleWander.streets()
    on_exit(fn -> :persistent_term.put({IdleWander, :streets}, shipped) end)
    :persistent_term.put({IdleWander, :streets}, streets)
    {_count, cs} = Creatures.load_spawns(Creatures.new(@world))
    {cs, settler(cs)}
  end

  defp settler(cs) do
    Enum.find_value(Creatures.list(cs), fn c ->
      if c.entity.creature_id == @settler and AI.distance(c.spawn_position, @home) < 0.01,
        do: c.entity.guid
    end)
  end
end
