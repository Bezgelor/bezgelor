defmodule BezgelorWorld.Spell.ThrownOnItsWayTest do
  @moduledoc """
  A creature thrown up (Tremor's knock-up 79649: 0.1 m away, 2 m up, 500 ms) while it walks, patrols, chases or is already
  in the air sets off from where the client shows it and comes down where the zone has it. One on a wander or a patrol was
  thrown from the end of that way: it was shown there at once and flew back to where it had been (player report).

  Where the client shows it is worked out from the packets it gets (`BezgelorWorld.Test.ShownMovement`).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.{AI, Spline}
  alias BezgelorWorld.Test.ShownMovement, as: Shown
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @knock_up 79_649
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
    messages = messages(foe, 1_500)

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
      messages = messages(foe, 2_000)

      {thrown_at, landing} = thrown_from_where_it_is_shown(messages, from)

      assert [walk | _] =
               for({at, cs} <- messages, at > thrown_at, %{type: :path} = c <- cs, do: c)

      assert Shown.distance(hd(walk.points), landing) < 0.01
    end
  end

  test "a creature on its patrol goes on with it from where it lands", ctx do
    {foe, from} = foe(ctx, 4.0)
    to = ahead(@pos, 1.2, 12.0)
    waypoints = for p <- [from, to], do: %{position: Tuple.to_list(p), pause_ms: 0}

    patrol(
      ctx,
      foe,
      AI.new(from, patrol_waypoints: waypoints, patrol_speed: 2.0, patrol_mode: :back_and_forth)
    )

    eventually(fn -> creature(ctx.zone, foe).ai.movement_start_time end)
    Process.sleep(700)
    cast(ctx.zone, ctx.player, {:spell4, @knock_up}, foe)
    messages = messages(foe, 2_000)

    {_, landing} = thrown_from_where_it_is_shown(messages, from)

    assert {_, [walk]} =
             List.last(
               for {at, cs} <- messages,
                   p = Enum.filter(cs, &(&1.type == :path)),
                   p != [],
                   do: {at, p}
             )

    assert Shown.distance(hd(walk.points), landing) < 0.01,
           "its walk goes on from #{inspect(hd(walk.points))}"

    # (one path for the whole round: the waypoint it was on its way to comes first)
    assert Enum.any?(tl(walk.points), &(Shown.distance(&1, to) < 0.01)),
           "it does not go on to the waypoint it was walking to"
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
    messages = messages(foe, 2_000)

    thrown_from_where_it_is_shown(messages, from, spline)
    assert [_, _] = for({_, cs} <- messages, %{type: :spline} <- cs, do: :launched)
    c = creature(ctx.zone, foe)
    assert c.ai.state == :patrol
  end

  test "a chasing creature is thrown from where it has run to, and runs on from where it lands",
       ctx do
    {foe, from} = foe(ctx, 25.0)
    Instance.creature_enter_combat(ctx.zone, foe, ctx.player)
    eventually(fn -> creature(ctx.zone, foe)[:move] end)
    Process.sleep(500)
    cast(ctx.zone, ctx.player, {:spell4, @knock_up}, foe)
    messages = messages(foe, 1_500)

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
    messages = messages(foe, 1_500)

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

    {first, _} = hd(messages)
    {last, _} = List.last(messages)

    step =
      messages
      |> Shown.shown(from, Enum.to_list(first..(last + 600)), spline)
      |> Shown.widest_step()

    assert step < @jump, "it is shown to jump #{Float.round(step, 2)} m"

    {at, keys} = List.last(flights)
    {at, keys |> List.last() |> elem(1)}
  end

  defp ends_at(messages, from, position) do
    {last, _} = List.last(messages)
    [{_, shown}] = Shown.shown(messages, from, [last + 1_000])

    assert Shown.distance(shown, position) < 0.01,
           "shown at #{inspect(shown)}, the zone has it at #{inspect(position)}"
  end

  defp flights(messages),
    do: for({at, cs} <- messages, %{type: :keys, keys: keys} <- cs, do: {at, keys})

  defp messages(foe, ms), do: ms |> collect(@player_id) |> Shown.messages(foe)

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
