defmodule BezgelorWorld.Scripts.Winterfest.FerrisSlanks do
  @moduledoc """
  The slanks of the Ferris Wheel Heights (SuperMall, public event 679, world 3094): they wander, and a
  destroyed nest lets its Nest Slanks out.

  Retail (the recordings of the Ferris Wheel Heights, `winterfest-stations-recordings.md`): the Festive
  Slanks "run about the streets and hedges outside, never attack"; a nest is destroyed by pressing it
  ("Destroying Nest", about 2 s, a burst of confetti) and "then Nest Slanks run out and can be caught".

  * **The station opens** (the gather step 4567 becomes active): each Festive Slank (68121) and the unique
    Mall Slank (68123) starts walking a small circuit round the place it stands, every one its own
    (`Actions` `{:patrol, ..., ground: true}`, the creatures' own patrol, on the terrain under each point). A
    nest a previous run destroyed is put back where the instance placed it, so is a slank a net took out of the
    world, and the Nest Slanks left over from the last run are removed, so a second run starts as the first did.
  * **A nest is destroyed** (`on_activate`, the press of a nest, creature 68124, 68140 or 68141, whose own
    activate spell 83573 despawns it): `@per_nest` Nest Slanks (72562) appear at the nest and run out along
    a circuit of their own, which they keep walking. No Nest Slank stands in the instance before that. The
    client's rows name no count (the spell's effects are a use, SetBusy, DespawnUnit and a RavelSignal), so
    the count is ours (docs/design/designed-values.md).
  * **A slank is caught** (`BezgelorWorld.Scripts.Winterfest.FerrisNet`): the client's net, Spell4 77192, lands
    on it. Its Disable (CCState 12, until removed) holds it where it was caught, as retail's "lies in a yellow
    net, shows Disable" (the creatures' patrol stands still under such a crowd control). 5.5 s after the catch
    the slank is gone (retail, recording B).
  * **The nests' time is over** (4488 won or lost) **and the captures are still open**: the Festive Slanks and the
    Mall Slank that are gone, killed or caught, come back every 30 s where the instance placed them, and walk again,
    until the capture step ends (designed). A weapon kills a slank and a killed one counts for nothing, so a
    group could otherwise be left with fewer slanks than the step needs, and a run that cannot be finished. Neither
    a nest nor a Nest Slank comes back, and while the nests' time runs nothing does.
  * **The station ends** (the capture step succeeds, or the run finishes): the nets come off, every slank
    stands where it is again, and the Nest Slanks are removed.

  A slank counts once for the capture step (`once_per_unit` in event 679's `abilities`: ours, retail shows
  only that a netted slank counts, 5% of the bar), so the step needs 20 different slanks: the 24 Festive Slanks
  placed from the start carry it alone, and the Nest Slanks (two for each of the 14 nests) are the spare. A nest
  whose slanks wander off or are never caught costs nothing.

  The circuits keep clear of the units the instance document places (shoppers, clerks, nests, markers: 2.5 m
  from every leg after the first), and walk on the terrain. The client map's own props (hedges, planters, the
  wheel's frame) are not in the terrain file, and the terrain has bumps up to 2.5 m high in
  places (docs: `ag/out/mall-ground.md` of the writer, `docs/design/designed-values.md`).
  """
  use BezgelorWorld.Script, map: 3094

  alias BezgelorData.Instances
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.PublicEvents

  @event 679
  @mall 3094
  @gather 4567
  @captures 4566
  # The nests' optional objective, with its own time limit (140 s).
  @nest_goal 4488

  @festive 68_121
  @mall_slank 68_123
  @nest_slank 72_562
  @nests [68_124, 68_140, 68_141]
  # The client's net (Spell4 77192 "Festive Slank PO4478 - Proxy": SetBusy, Disable until removed).
  @net 77_192

  # How often the slanks that are gone come back once the nests' time is over (our choice).
  @refill_ms 30_000
  # Nest Slanks a nest lets out (our choice).
  @per_nest 2
  # The walking pace of a wandering slank and of one that has just run out of its nest (m/s; ours).
  @wander_speed 3.0
  @run_speed 5.0
  # How far a circuit's points lie from the slank's home, in metres (ours).
  @wander_radius 9.0
  @pause_ms 1_500
  # A circuit keeps this far from every placed unit that is none of the slanks (metres; ours).
  @clearance 2.0
  # The sizes of the circuits tried, as shares of the radius, when one runs through a placed unit: each
  # twice, with other angles, the smaller the later.
  @scales [1.0, 1.0, 0.8, 0.8, 0.6, 0.6, 0.45, 0.45, 0.3, 0.3]
  # A Nest Slank runs out of its nest: every point of its circuit is at least this far from the nest (ours), so
  # it never paces beside it, and many draws are made before a smaller circuit is tried.
  @nest_run 4.0
  @nest_scales List.duplicate(1.0, 40) ++ List.duplicate(0.8, 40) ++ List.duplicate(0.65, 40)

  @impl true
  def on_load(_ctx), do: {[], %{released: MapSet.new()}}

  @impl true
  def on_public_event_objective(@event, @gather, :active, _count, ctx),
    do: restock(ctx) ++ wander(ctx)

  # A step advanced by a game master past the gather opens the captures without it: the slanks wander then.
  def on_public_event_objective(@event, @captures, :active, _count, ctx), do: wander(ctx)

  def on_public_event_objective(@event, @captures, status, _count, ctx)
      when status in [:succeeded, :failed],
      do: stand_down(ctx)

  def on_public_event_objective(@event, @nest_goal, status, _count, ctx)
      when status in [:succeeded, :failed],
      do: if(refilling?(ctx), do: [{:timer, :refill, @refill_ms}], else: :ok)

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, _result, ctx), do: stand_down(ctx)
  def on_public_event_finish(_event, _result, _ctx), do: :ok

  @impl true
  def on_timer(:refill, _data, ctx) do
    if refilling?(ctx),
      do: put_back([@festive, @mall_slank], ctx) ++ [{:timer, :refill, @refill_ms}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The nests are all destroyed or their time has run out, and the captures are not done.
  defp refilling?(ctx),
    do: status(ctx, @nest_goal) in [:succeeded, :failed] and status(ctx, @captures) == :active

  defp status(ctx, objective) do
    case PublicEvents.get(ctx.z).events[@event] do
      %{objectives: %{^objective => %{status: status}}} -> status
      _ -> nil
    end
  end

  # A nest was pressed: its slanks come out of it (once for each nest).
  @impl true
  def on_activate(_player, %{creature_id: id, guid: guid, position: at}, kind, ctx)
      when id in @nests and kind in [:activate, :plain] do
    s = Context.state(ctx)

    if MapSet.member?(s.released, guid) do
      :ok
    else
      {release(guid, at, props()), %{s | released: MapSet.put(s.released, guid)}}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @doc "The Creature2 id of the Nest Slank a destroyed nest lets out."
  def released, do: @nest_slank

  @doc "How many Nest Slanks a destroyed nest lets out."
  def per_nest, do: @per_nest

  @doc "The Creature2 ids of the nests that let slanks out."
  def nests, do: @nests

  # -- the nests ------------------------------------------------------------------------

  defp release(nest_guid, at, props) do
    {x, y, z} = at

    for i <- 1..@per_nest//1 do
      tag = {:nest_slank, nest_guid, i}

      [
        {:spawn, @nest_slank, {x, y, z}, tag: tag, keep_height: true, yaw: yaw({nest_guid, i})},
        {:patrol, {:spawned, tag},
         circuit(at, nest_seed(at, i), 1.4 * @wander_radius, props, @nest_scales, @nest_run),
         speed: @run_speed, pause_ms: @pause_ms, ground: true}
      ]
    end
    |> List.flatten()
  end

  # The nests the instance places and a destroyed one took out of the world come back, the Festive and Mall
  # Slanks a net took out come back too (each walks its circuit), and the Nest Slanks of the run before are gone.
  defp restock(ctx),
    do: [
      {:despawn, {:creature_id, @nest_slank}} | put_back(@nests ++ [@festive, @mall_slank], ctx)
    ]

  # The placed units of `ids` with no living unit of their own, each put back at its place.
  defp put_back(ids, ctx) do
    props = props()

    standing =
      for id <- ids, c <- Context.creatures(ctx, id), do: {id, c.spawn_position || c.position}

    missing =
      for spawn <- Instances.spawns(Instances.for_world(@mall), :normal),
          spawn.creature_id in ids,
          not Enum.any?(standing, fn {id, at} ->
            id == spawn.creature_id and Context.distance(at, spawn.position) < 0.5
          end),
          do: spawn

    Enum.flat_map(missing, &place(&1, props))
  end

  defp place(%{creature_id: id, position: at} = spawn, props) do
    # (a tag of its own each time: the corpse of the unit put back here before may still lie in the zone)
    tag = {:restocked, id, at, make_ref()}

    placed =
      {:spawn, id, at,
       tag: tag,
       yaw: spawn.yaw,
       level: spawn.level,
       faction: spawn.faction1,
       entity_type: spawn.entity_type,
       display_info: spawn.display_info,
       outfit_info: spawn.outfit_info}

    if id in @nests do
      [placed]
    else
      # (no loot: a group that never finishes the captures would otherwise be given 25 kills every 30 s)
      [
        placed,
        {:set_flags, {:spawned, tag}, %{no_loot: true}},
        {:patrol, {:spawned, tag}, circuit(at, home_seed(at), @wander_radius, props),
         speed: @wander_speed, pause_ms: @pause_ms, ground: true}
      ]
    end
  end

  # -- the wandering --------------------------------------------------------------------

  defp wander(ctx) do
    props = props()

    for id <- [@festive, @mall_slank],
        c <- Context.creatures(ctx, id),
        home = c.spawn_position || c.position,
        do:
          {:patrol, c.guid, circuit(home, home_seed(home), @wander_radius, props),
           speed: @wander_speed, pause_ms: @pause_ms, ground: true}
  end

  # The station is over: no slank walks on, and the Nest Slanks go.
  defp stand_down(ctx) do
    stops =
      for id <- [@festive, @mall_slank],
          c <- Context.creatures(ctx, id),
          # (a one-point patrol is no patrol: the slank stands where it halted)
          do: {:patrol, c.guid, [c.position], speed: @wander_speed}

    # (the nets come off first: a slank under Disable does not walk)
    nets = for id <- [@festive, @mall_slank], do: {:remove_aura, {:creature_id, id}, @net, :any}
    [{:cancel_timer, :refill}, {:despawn, {:creature_id, @nest_slank}} | nets ++ stops]
  end

  # The placed units that are no slank, as `{x, z}`: what a circuit keeps clear of.
  defp props do
    for spawn <- Instances.spawns(Instances.for_world(@mall), :normal),
        spawn.creature_id not in [@festive, @mall_slank, @nest_slank],
        {x, _y, z} = spawn.position,
        do: {x, z}
  end

  # Four points round `home`, at a spread of angles and distances that is the same for the same `seed`
  # and differs between slanks, so no two walk the same circuit. A circuit whose legs (the ring of its four
  # points; the way in from `home` is not counted) pass within @clearance of a placed unit is drawn again, with
  # other angles and then smaller (@scales); if none is clear the first stands (a few homes stand among
  # placed units). A unit within @clearance of `home` itself is the slank's neighbour, not an obstacle.
  defp circuit({hx, _, hz} = home, seed, radius, props, scales \\ @scales, minimum \\ 0.0) do
    first = ring(home, seed, radius)
    # (only the units a circuit can reach: it lies within 1.5 radii of home)
    props =
      for {x, z} = prop <- props,
          distance = :math.sqrt(:math.pow(x - hx, 2) + :math.pow(z - hz, 2)),
          distance > @clearance and distance < 2 * radius + @clearance,
          do: prop

    scales
    |> Enum.with_index()
    |> Enum.find_value(fn {scale, attempt} ->
      points = if attempt == 0, do: first, else: ring(home, {seed, attempt}, scale * radius)
      if far_enough?(points, home, minimum) and clear?(points, props), do: points
    end) || first
  end

  defp ring({x, y, z}, seed, radius) do
    start = :erlang.phash2({seed, :start}, 628) / 100

    for k <- 0..3 do
      angle = start + k * 1.57 + :erlang.phash2({seed, k, :angle}, 60) / 100
      distance = radius * (0.5 + :erlang.phash2({seed, k, :distance}, 50) / 100)
      {x + distance * :math.cos(angle), y, z + distance * :math.sin(angle)}
    end
  end

  defp far_enough?(points, {hx, _, hz}, minimum),
    do:
      Enum.all?(points, fn {x, _, z} ->
        :math.sqrt(:math.pow(x - hx, 2) + :math.pow(z - hz, 2)) >= minimum
      end)

  defp clear?(points, props) do
    legs = Enum.zip(points, tl(points) ++ [hd(points)])

    Enum.all?(props, fn prop ->
      Enum.all?(legs, fn {{ax, _, az}, {bx, _, bz}} ->
        segment_distance(prop, {ax, az}, {bx, bz}) > @clearance
      end)
    end)
  end

  # The distance from point `p` to the segment `a`-`b` (all `{x, z}`).
  defp segment_distance({px, pz}, {ax, az}, {bx, bz}) do
    dx = bx - ax
    dz = bz - az
    len2 = dx * dx + dz * dz
    t = if len2 == 0, do: 0.0, else: max(0.0, min(1.0, ((px - ax) * dx + (pz - az) * dz) / len2))
    :math.sqrt(:math.pow(px - (ax + t * dx), 2) + :math.pow(pz - (az + t * dz), 2))
  end

  # (a slank's circuit is the place's, not the run's: the same each time the station opens)
  defp nest_seed({x, _, z}, i), do: {:nest, round(x * 10), round(z * 10), i}

  defp home_seed({x, _, z}), do: {:home, round(x * 10), round(z * 10)}

  defp yaw(seed), do: :erlang.phash2({seed, :yaw}, 628) / 100 - 3.14
end
