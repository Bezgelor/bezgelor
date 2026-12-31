defmodule BezgelorWorld.Spell.ThrownOnItsWayTest do
  @moduledoc """
  A creature thrown up (Tremor's knock-up 79649: 0.1 m away, 2 m up, 500 ms) while it walks, patrols, chases or is already
  in the air sets off from where the client shows it and comes down where the zone has it. One on a wander or a patrol was
  thrown from the end of that way: it was shown there at once and flew back to where it had been (player report).

  Where the client shows it is worked out from the packets it gets (`BezgelorWorld.Test.ShownMovement`).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.{AI, EntityClock, Spline}
  alias BezgelorWorld.Test.ShownMovement, as: Shown
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @knock_up 79_649
  # "[TEST] Generic 20 meter Pull", what Grapple pulls with: to 1.5 m before the caster, no arc, no damage.
  @pull 36_297
  # Tremor with the first tier, and with the one of the report.
  @tremors [36_227, 49_922]
  @player_id 1
  # Up the arc a unit goes 16 m/s at the most, and a chase adds its own: well under 0.1 m a millisecond.
  @jump 0.1

  setup do
    {zone, world_id} = start_zone()

    player =
      enter_player(zone, @player_id,
        class: 1,
        level: 50,
        position: @pos,
        health: 1_000_000,
        luck: false
      )

    Instance.change_vital(zone, player, 6, 1_000)
    {:ok, zone: zone, world_id: world_id, player: player}
  end

  test "a wandering creature is thrown from where it has walked to, and its walk is over", ctx do
    {foe, from} = foe(ctx, 4.0)
    wander(ctx, foe, from)
    Process.sleep(700)
    cast(ctx.zone, ctx.player, {:spell4, @knock_up}, foe)
    messages = messages(foe, &(flights(&1) != []))

    thrown_from_where_it_is_shown(messages, from)
    c = creature(ctx.zone, foe)
    assert c.ai.state == :idle, "it went on along the walk it was thrown off"
    ends_at(messages, from, c.entity.position)
  end

  # (Its damage stops a creature that fights back before the throw. One that never does walks on: the report's.)
  for spell <- @tremors do
    test "Tremor #{spell} throws a patrol that never fights from where it has walked to", ctx do
      {foe, {x, y, z} = from} = foe(ctx, 4.0)

      :ok =
        Instance.update_creature(
          ctx.zone,
          foe,
          &Map.put(&1, :script_flags, %{passive: true, never_fights: true})
        )

      waypoints = for p <- [[x, y, z], [x, y, z - 16.0]], do: %{position: p, pause_ms: 0}

      patrol(
        ctx,
        foe,
        AI.new(from, patrol_waypoints: waypoints, patrol_speed: 3.0, patrol_mode: :back_and_forth)
      )

      eventually(fn -> creature(ctx.zone, foe).ai.movement_start_time end)
      Process.sleep(300)
      cast(ctx.zone, ctx.player, {:spell4, unquote(spell)}, foe)
      messages = messages(foe, &goes_on?(&1, from))

      {thrown_at, landing} = thrown_from_where_it_is_shown(messages, from)

      assert goes_on(messages, landing, {x, y, z - 16.0}, [from, {x, y, z - 16.0}]) > thrown_at
    end
  end

  test "a creature on its patrol goes on with it from where it lands", ctx do
    {foe, from} = foe(ctx, 4.0)
    to = ahead(@pos, 1.2, 12.0)

    # (it stops at each waypoint, so its leg ends at the far one: a patrol that turned back would go to the near one)
    patrol(ctx, foe, back_and_forth(from, to, 500))

    eventually(fn -> creature(ctx.zone, foe).ai.movement_start_time end)
    Process.sleep(700)
    cast(ctx.zone, ctx.player, {:spell4, @knock_up}, foe)
    messages = messages(foe, &goes_on?(&1, from))

    {_, landing} = thrown_from_where_it_is_shown(messages, from)

    goes_on(messages, landing, to, [from, to])
  end

  test "a pull without an arc ends the leg too: the patrol goes on from where it was pulled to",
       ctx do
    {foe, from} = foe(ctx, 6.0)
    to = ahead(@pos, 0.0, 20.0)

    # (it stops at each waypoint, so its leg ends at the far one: a patrol that turned back would go to the near one)
    patrol(ctx, foe, back_and_forth(from, to, 500))
    eventually(fn -> creature(ctx.zone, foe).ai.movement_start_time end)
    Process.sleep(700)
    cast(ctx.zone, ctx.player, {:spell4, @pull}, foe)
    messages = messages(foe, &goes_on?(&1, from))

    pulled_to = pulled_to(messages, from)
    nowhere_jumps(messages, from)
    goes_on(messages, pulled_to, to, [from, to])
  end

  test "a patrol thrown while it stands at a waypoint stands out its pause, then goes on to the next",
       ctx do
    {foe, from} = foe(ctx, 4.0)
    to = ahead(@pos, 0.0, 5.0)
    patrol(ctx, foe, back_and_forth(from, to, 4_000))
    eventually(fn -> creature(ctx.zone, foe).ai.patrol_pause_until end)
    Process.sleep(200)
    pause_ends = EntityClock.now() + creature(ctx.zone, foe).ai.patrol_pause_until - now()
    cast(ctx.zone, ctx.player, {:spell4, @knock_up}, foe)
    messages = messages(foe, &goes_on?(&1, from))

    {thrown_at, landing} = thrown_from_where_it_is_shown(messages, from)
    walk_at = goes_on(messages, landing, from, [from, to])

    assert thrown_at < pause_ends
    assert walk_at > pause_ends - 50, "it cut its pause #{pause_ends - walk_at} ms short"
  end

  test "a creature on a table spline goes back to it without a jump", ctx do
    {foe, {x, y, z} = from} = foe(ctx, 4.0)

    nodes =
      for d <- [0.0, 0.0, 30.0, 30.0], do: %{position: {x + d, y, z}, delay: 0.0, frame_time: 0.0}

    {:ok, spline} = Spline.new(42, nodes, 0, 0, 2.0)
    patrol(ctx, foe, AI.new(from, patrol_spline: spline))
    eventually(fn -> creature(ctx.zone, foe).ai.movement_start_time end)
    Process.sleep(700)
    cast(ctx.zone, ctx.player, {:spell4, @knock_up}, foe)
    messages = messages(foe, &goes_on?(&1, from))

    thrown_from_where_it_is_shown(messages, from, spline)
    assert [_, _] = for({_, cs} <- messages, %{type: :spline} <- cs, do: :launched)
    c = creature(ctx.zone, foe)
    assert c.ai.state == :patrol
  end

  test "a creature that a script has stand on its table spline goes back to it without a jump",
       ctx do
    {foe, {x, y, z} = from} = foe(ctx, 6.0)

    nodes =
      for d <- [0.0, 0.0, 30.0, 30.0], do: %{position: {x + d, y, z}, delay: 0.0, frame_time: 0.0}

    {:ok, spline} = Spline.new(42, nodes, 0, 0, 2.0)
    patrol(ctx, foe, AI.new(from, patrol_spline: spline))
    eventually(fn -> creature(ctx.zone, foe).ai.movement_start_time end)
    Process.sleep(500)

    :ok =
      Instance.update_creature(
        ctx.zone,
        foe,
        &CreatureCombat.script_pause_patrol(&1, now(), 4_000)
      )

    assert creature(ctx.zone, foe).ai.state == :idle
    cast(ctx.zone, ctx.player, {:spell4, @pull}, foe)
    messages = messages(foe, &goes_on?(&1, from))

    pulled_to = pulled_to(messages, from)
    assert [_, back_at] = for({at, cs} <- messages, %{type: :spline} <- cs, do: at)
    [{_, there}] = Shown.shown(messages, from, [back_at - 1], spline)

    assert Shown.distance(there, pulled_to) < 0.01,
           "it was not where it was pulled to as it set out again"

    nowhere_jumps(messages, from, spline)
  end

  test "a chasing creature is thrown from where it has run to, and runs on from where it lands",
       ctx do
    {foe, from} = foe(ctx, 25.0)
    Instance.creature_enter_combat(ctx.zone, foe, ctx.player)
    eventually(fn -> creature(ctx.zone, foe)[:move] end)
    Process.sleep(500)
    cast(ctx.zone, ctx.player, {:spell4, @knock_up}, foe)
    messages = messages(foe, &goes_on?(&1, from))

    {thrown_at, landing} = thrown_from_where_it_is_shown(messages, from)
    assert [run | _] = for({at, cs} <- messages, at > thrown_at, %{type: :path} = c <- cs, do: c)

    assert Shown.distance(hd(run.points), landing) < 0.01,
           "it runs on from #{inspect(hd(run.points))}"
  end

  test "a creature thrown again in the air goes on from there", ctx do
    {foe, from} = foe(ctx, 4.0)
    cast(ctx.zone, ctx.player, {:spell4, @knock_up}, foe)
    Process.sleep(200)
    cast(ctx.zone, ctx.player, {:spell4, @knock_up}, foe, 2)
    messages = messages(foe, &(length(flights(&1)) == 2))

    assert [_, _] = flights(messages)
    thrown_from_where_it_is_shown(messages, from)
    ends_at(messages, from, creature(ctx.zone, foe).entity.position)
  end

  # Every flight starts where the unit is shown as it comes, and the unit is nowhere shown to jump. `{when, landing}` of the last.
  defp thrown_from_where_it_is_shown(messages, from, spline \\ nil) do
    flights = flights(messages)
    assert flights != [], "it was not thrown"

    for {at, keys} <- flights do
      [{_, before}] =
        Shown.shown(Enum.filter(messages, fn {t, _} -> t < at end), from, [at], spline)

      {_, start} = hd(keys)

      # (a few ms go by between the zone's clock and the packet's)
      assert Shown.distance(start, before) < 0.3,
             "shown at #{inspect(before)}, thrown from #{inspect(start)}: #{Float.round(Shown.distance(start, before), 1)} m off"
    end

    nowhere_jumps(messages, from, spline)

    {at, keys} = List.last(flights)
    {at, keys |> List.last() |> elem(1)}
  end

  defp nowhere_jumps(messages, from, spline \\ nil) do
    {first, _} = hd(messages)
    {last, _} = List.last(messages)

    step =
      messages
      |> Shown.shown(from, Enum.to_list(first..(last + 600)), spline)
      |> Shown.widest_step()

    assert step < @jump, "it is shown to jump #{Float.round(step, 2)} m"
  end

  # Where a pull slides it to: the last place it is sent, a good way from where it stood.
  defp pulled_to(messages, from) do
    assert flights(messages) == []

    {_, place} =
      List.last(
        for {at, cs} <- messages, %{type: :position, position: place} <- cs, do: {at, place}
      )

    assert Shown.distance(place, from) > 2.0, "it was not pulled"
    place
  end

  # Its last walk sets off from `landing`, and the first of its `waypoints` on it is `next`. When that is.
  defp goes_on(messages, landing, next, waypoints) do
    walks = for {at, cs} <- messages, %{type: :path} = walk <- cs, do: {at, walk}
    assert walks != [], "it does not go on"
    {at, %{points: [start | points]}} = List.last(walks)

    assert Shown.distance(start, landing) < 0.01,
           "its walk goes on from #{inspect(start)}, not #{inspect(landing)}"

    first = Enum.find(points, fn p -> Enum.any?(waypoints, &(Shown.distance(&1, p) < 0.01)) end)

    assert first && Shown.distance(first, next) < 0.01,
           "it goes on to #{inspect(first)}, not to #{inspect(next)}"

    at
  end

  defp back_and_forth(from, to, pause_ms) do
    waypoints = for p <- [from, to], do: %{position: Tuple.to_list(p), pause_ms: pause_ms}
    AI.new(from, patrol_waypoints: waypoints, patrol_speed: 2.0, patrol_mode: :back_and_forth)
  end

  defp ends_at(messages, from, position) do
    {last, _} = List.last(messages)
    [{_, shown}] = Shown.shown(messages, from, [last + 1_000])

    assert Shown.distance(shown, position) < 0.01,
           "shown at #{inspect(shown)}, the zone has it at #{inspect(position)}"
  end

  defp flights(messages),
    do: for({at, cs} <- messages, %{type: :keys, keys: keys} <- cs, do: {at, keys})

  # What the client gets of the foe until `done?` holds for it, and for 1.5 s after. (The zone's first cast of a spell
  # reads its data and may take seconds on a busy machine, so no time is set for it.)
  defp messages(foe, done?, seen \\ [], until \\ nil) do
    until = until || now() + 20_000
    seen = seen ++ (100 |> collect(@player_id) |> Shown.messages(foe))

    if done?.(seen) or now() > until,
      do: seen ++ (1_500 |> collect(@player_id) |> Shown.messages(foe)),
      else: messages(foe, done?, seen, until)
  end

  # Has it set out again since it was thrown, or slid a good way from `from`?
  defp goes_on?(messages, from) do
    moved =
      Enum.find(messages, fn {_, cs} -> Enum.any?(cs, &(&1.type == :keys or slid?(&1, from))) end)

    moved != nil and
      Enum.any?(messages, fn {at, cs} ->
        at > elem(moved, 0) and Enum.any?(cs, &(&1.type in [:path, :spline]))
      end)
  end

  defp slid?(command, from),
    do: command.type == :position and Shown.distance(command.position, from) > 2.0

  # A foe `metres` ahead of the Warrior that stands still by itself.
  defp foe(ctx, metres) do
    from = ahead(@pos, 0.0, metres)

    foe =
      spawn_creature(ctx.world_id, from, level: 50, health: 50_000_000, luck: false, faction: 281)

    view(foe, zone_state(ctx.zone).player_info[ctx.player].connection)
    flush_sent()
    {foe, from}
  end

  # A stroll of 14 m under way, as the AI's own tick starts one (its next would be a minute after it).
  defp wander(ctx, foe, from) do
    to = ahead(@pos, 1.2, 14.0)
    conn = zone_state(ctx.zone).player_info[ctx.player].connection

    :ok =
      Instance.update_creature(ctx.zone, foe, fn c ->
        ai = %{
          c.ai
          | state: :wandering,
            wander_enabled: true,
            wander_speed: 2.0,
            wander_cooldown: 60_000,
            last_wander_time: now(),
            movement_path: [from, to],
            movement_start_time: now(),
            movement_duration: round(Shown.distance(from, to) / 2.0 * 1000)
        }

        walk = BezgelorProtocol.CreatureMovement.path_commands([from, to], 2.0)

        BezgelorProtocol.Connection.send_packet(
          conn,
          :server_entity_command,
          BezgelorProtocol.CreatureMovement.encode(foe, walk)
        )

        %{c | ai: ai, entity: %{c.entity | position: to}}
      end)
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp patrol(ctx, foe, ai), do: :ok = Instance.update_creature(ctx.zone, foe, &%{&1 | ai: ai})
end
