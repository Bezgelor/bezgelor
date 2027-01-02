defmodule BezgelorWorld.Scripts.OutpostM13Shards do
  @moduledoc """
  Outpost M-13's cargo hold: the Novaburn Marauders steal the Accelerite
  Shards (objective 253 "Kill Novaburn Marauders aboard the Steady Traveler",
  12 kills, and the optional 252 "Defend the Accelerite Shards").

  What retail did (screenshots and a community tester's account of the
  footage): the shards lie in the hold when the group comes down; marauders
  appear at the hold's exits, walk to a shard, take it (it is then carried over
  the thief's head), and run for an exit, where they vanish with it. Killing a
  thief drops its shard where it fell. When the twelfth marauder dies, Rorgh
  comes in through the lower exit (the event's phase 7, its spawn).

  What the client tables give (derived): the shard is Creature2 23451
  "Accelerite Fragment - W1319 - Quest Object" (TargetGroup 2447); the theft is
  Spell4 30191 "Stealing Accelerite - W1319 - Quest Spell" (2 s cast, 5 m; it
  slows the thief to 0.6 of its pace and sends a ravel signal to the shard and
  one to the thief, the carry look); objective 253 counts 12. The number of
  shards is not in the tables (footage shows 17 and 15). Where the shards lie
  is the instance document's phase 1 spawns; the exits are positions measured
  in the client (designed).

  The waves follow retail footage (https://youtu.be/UXxj9Q5NgyA?t=115, timed
  by a community tester): two thieves at each of the west and east exits when
  the hold opens; then two at a time, 1 to 5 s apart, alternately on one side
  and the other (east first), the pairs 6 to 12 s apart (20, 31, 40, 46, 58 and
  67 s in the footage). Only Rorgh comes in at the lower exit. When the twelfth
  marauder is dead the others go (a thief carrying a shard leaves it on the
  floor) and Rorgh walks up into the hold.

  Designed (guess): the first pair after 16 to 24 s, the gaps drawn at random in
  the footage's range, at most 8 thieves about; a thief is passive on its way
  (it only fights back);
  when no shard is left on the floor the newcomers attack the group instead,
  so the twelve kills can always be made. A thief that gives up a fight (the group is out of its reach, out of
  sight or dead) runs home to its exit first, as every creature does, and goes for a shard again from there; with
  none left it attacks the group. The shards cannot be hurt. The
  optional objective fails when the last shard has left the hold (the tracker
  counted the shards down, "[17 remaining]").
  """
  use BezgelorWorld.Script, map: 1319

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Expedition

  @event 108
  @kill_objective 253
  @defend_objective 252
  @rorgh_objective 254
  @shard 23_451
  @steal 30_191
  @corsair 23_453
  @plunderer 23_454
  @thieves [@corsair, @plunderer]
  @world 1319

  # Where the marauders come in (west and east) and where a thief with a shard
  # vanishes (those and the lower exit, Rorgh's door): measured in the client.
  @west {9686.97, -932.62, 5104.11}
  @east {9848.92, -939.89, 5108.34}
  @south {9781.80, -945.25, 5186.51}
  @entries [@west, @east]
  @exits [@west, @east, @south]

  # The ways between each exit and the hold's floor, exit first: the exits lie higher or lower than the
  # floor (west 10 m up, east 3 m up, the lower exit 2.5 m down) and a straight walk would cross the air.
  # The bends are where the retail captures saw the marauders and Rorgh change height (Jabbithole
  # sightings of Creature2 23453/23454/23455 in world 1319, rounded to the metre): west along z 5107
  # (-938 at x 9721, -939 to x 9735, the floor -942 from x 9740), east along z 5107 (-939 from x 9828,
  # the floor from x 9817), the lower corridor at x 9782-9786 (-945 to z 5138, a ramp to -942 at z 5128).
  # The last bend west and east, where the way from the exit meets the hold's floor, is measured in the
  # client (9740.45 -942.50 5107.70 and 9823.77 -942.54 5108.66).
  @routes %{
    @west => [@west, {9721.0, -938.0, 5109.0}, {9734.0, -939.0, 5107.0}, {9740.45, -942.5, 5107.7}],
    @east => [@east, {9829.0, -939.0, 5107.5}, {9823.77, -942.54, 5108.66}],
    @south => [@south, {9783.0, -945.0, 5160.0}, {9785.0, -945.0, 5139.0}, {9783.0, -942.0, 5127.0}]
  }
  # A route point counts as reached within this, and a unit within @on_route of one is on that route.
  @leg_reach 2.0
  @on_route 8.0

  @doc "The way from each exit down (or up) to the hold's floor, exit first."
  def routes, do: @routes

  @tick_ms 500
  @max_thieves 8
  # (footage: the first pair at 20 s, then a pair every 6 to 12 s, its two 1 to 5 s apart)
  @first_pair_ms {16_000, 24_000}
  @pair_ms {6_000, 12_000}
  @second_ms {1_000, 5_000}
  # Where Rorgh walks to once he is in: the middle of the hold (WorldLocation2 23113, objective 253's anchor).
  @hold {9782.11, -939.79, 5106.71}
  # The hold with its exits (the west one is 95 m from the middle); the bridge is farther off.
  @hold_reach 110.0
  @rorgh 23_455
  @rorgh_speed 5.0
  @run_speed 7.0
  # Spell4 30191's UnitPropertyModifier: the thief carries at 0.6 of its pace.
  @carry_speed @run_speed * 0.6
  @steal_reach 3.0
  @exit_reach 2.5
  @steal_ms 2_100
  # A creature that fights, or runs home after a fight, goes its own way: no order of this script holds it.
  @own_way [:combat, :evade]

  @doc "The exits a thief runs for (west, east, lower)."
  def exits, do: @exits

  @doc "Where marauders come in."
  def entries, do: @entries

  @doc "How many shards the hold holds: the instance document's (17)."
  def shard_total do
    doc = BezgelorData.Instances.for_world(1319)
    doc |> BezgelorData.Instances.spawns(:normal) |> Enum.count(&(&1.creature_id == @shard))
  end

  # The tracker's "[n remaining]" of the optional objective is its count: the shards not yet lost
  # (retail: "[17 remaining]" when the hold opens). Set when it opens, and after each loss.
  defp remaining(s), do: {:public_event, :set, @event, {@defend_objective, max(shard_total() - s.lost, 0)}}

  @impl true
  def on_load(_ctx), do: {[], initial()}

  defp initial, do: %{active: false, thieves: %{}, lost: 0, failed: false, next_kind: 0}

  @impl true
  def on_public_event_objective(@event, @kill_objective, :active, _count, ctx) do
    s = current(ctx)

    if s.active do
      :ok
    else
      # Two at each side when the hold opens, then the pairs (east first).
      s = %{s | active: true}
      # (The shards are spawned in this same moment, with phase 1: none is there yet to see, but the opening four
      # come for them, not for the group. Sent at the group, they ran straight at it, through the walls.)
      {opening, s} =
        Enum.reduce([@west, @west, @east, @east], {[], s}, fn at, {acc, s} -> spawn_thief(at, ctx, s, acc, :opening) end)
      # The optional "Defend the Accelerite Shards" opens with the hold (retail tracker: beside 253).
      {opening ++
         [{:public_event, :activate, @event, @defend_objective}, remaining(s)] ++
         [{:timer, {:wave, @east}, between(@first_pair_ms)}, {:timer, :tick, @tick_ms}] ++ guard_shards(), s}
    end
  end

  # The twelfth kill: the others go (a carried shard stays in the hold), Rorgh walks up.
  def on_public_event_objective(@event, @kill_objective, :succeeded, _count, ctx) do
    s = current(ctx)
    live = live_thieves(ctx)
    drops =
      for {guid, %{state: :carrying}} <- s.thieves, Map.has_key?(live, guid),
          do: {:spawn, @shard, live[guid].position, %{tag: :dropped, keep_height: true}}

    stop = for at <- @entries, name <- [:wave, :second], do: {:cancel_timer, {name, at}}

    {stop ++ [{:despawn, {:spawned, :thieves}}] ++
       drops ++ [{:timer, :guard, 100}, {:timer, :rorgh, 1_000}], %{s | active: false, thieves: %{}}}
  end

  # Rorgh down: the hold is safe, the shards that are left are the result. The optional objective is
  # done with its count as it stands (the tracker drops it; a community tester on retail), unless it failed.
  def on_public_event_objective(@event, @rorgh_objective, :succeeded, _count, ctx) do
    if current(ctx).failed, do: :ok, else: [{:public_event, :succeed, @event, @defend_objective}]
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  # A pair's first thief; its second follows 1 to 5 s later, the next pair comes in on the other side.
  def on_timer({:wave, at}, _data, ctx) do
    s = current(ctx)

    if s.active do
      {spawn, s} = spawn_thief(at, ctx, s, [])
      other = if at == @east, do: @west, else: @east
      {spawn ++ [{:timer, {:second, at}, between(@second_ms)}, {:timer, {:wave, other}, between(@pair_ms)}] ++ guard_shards(), s}
    else
      :ok
    end
  end

  def on_timer({:second, at}, _data, ctx) do
    s = current(ctx)
    if s.active, do: spawn_thief(at, ctx, s, []), else: :ok
  end

  # Rorgh came in at the lower exit (the event's phase 7): up the lower corridor and its ramp into the hold.
  def on_timer(:rorgh, _data, _ctx) do
    legs = tl(@routes[@south]) ++ [@hold]
    [{:move_to, {:creature_id, @rorgh}, hd(legs), @rorgh_speed}, {:timer, :rorgh_walk, @tick_ms, legs}]
  end

  def on_timer(:rorgh_walk, legs, ctx) do
    case Context.creatures(ctx, @rorgh) do
      [%{in_combat?: false} = rorgh | _] ->
        case next_leg(rorgh.position, legs) do
          {:next, rest} -> [{:move_to, {:creature_id, @rorgh}, hd(rest), @rorgh_speed}, {:timer, :rorgh_walk, @tick_ms, rest}]
          :same -> if Context.distance(rorgh.position, List.last(legs)) <= @leg_reach, do: :ok, else: [{:timer, :rorgh_walk, @tick_ms, legs}]
        end

      # (in a fight, or dead: his own AI has him)
      _ ->
        :ok
    end
  end

  def on_timer(:tick, _data, ctx) do
    s = current(ctx)
    live = live_thieves(ctx)

    # Thieves this script spawned that it has not sent anywhere yet.
    {actions, s} =
      Enum.reduce(live, {[], s}, fn {guid, view}, {acc, s} ->
        case s.thieves[guid] do
          nil -> send_for_shard(guid, view, s, ctx, acc)
          t -> step(guid, view, t, s, ctx, acc)
        end
      end)

    # Thieves that are gone without dying here (despawned) leave the books.
    s = %{s | thieves: Map.take(s.thieves, Map.keys(live) ++ carrying_guids(s))}
    keep = if s.active or map_size(live) > 0, do: [{:timer, :tick, @tick_ms}], else: []
    {actions ++ keep, s}
  end

  # The theft's cast ran its course: the shard is the thief's.
  def on_timer({:stolen, guid}, _shard, ctx) do
    s = current(ctx)

    case stolen(guid, s, []) do
      {[], _s} -> :ok
      done -> done
    end
  end

  def on_timer(:guard, _data, _ctx), do: guard_shards()


  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :creature, guid: guid} = unit, _killer, ctx) do
    s = current(ctx)

    case s.thieves[guid] do
      %{state: :carrying} ->
        # The shard falls where its thief died.
        {[{:spawn, @shard, unit.position, %{tag: :dropped, keep_height: true}}, {:timer, :guard, 100}], %{s | thieves: Map.delete(s.thieves, guid)}}

      %{} ->
        {[], %{s | thieves: Map.delete(s.thieves, guid)}}

      nil ->
        :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # -- the steps -------------------------------------------------------------------------

  # One marauder at an exit (Corsair and Plunderer by turns), unless 8 are about already.
  defp spawn_thief(at, ctx, s, acc, moment \\ :wave) do
    if map_size(live_thieves(ctx)) + pending(acc) < @max_thieves do
      kind = Enum.at(@thieves, rem(s.next_kind, 2))

      opts = %{
        tag: :thieves,
        level: Expedition.creature_level(@world, ctx),
        faction: faction(kind)
      }

      # Nothing left to steal: it comes for the group (not at the opening, before the shards are in).
      opts = if moment != :opening and free_shards(ctx, s) == [], do: Map.put(opts, :aggro, true), else: opts
      {acc ++ [{:spawn, kind, at, opts}], %{s | next_kind: s.next_kind + 1}}
    else
      {acc, s}
    end
  end

  defp pending(acc), do: Enum.count(acc, &match?({:spawn, _, _, _}, &1))

  defp between({lo, hi}), do: lo + :rand.uniform(hi - lo + 1) - 1

  # In a fight, or on the run home after one: its own AI moves it, and an order given now would be lost.
  defp send_for_shard(guid, %{ai_state: state}, s, _ctx, acc) when state in @own_way,
    do: {acc, %{s | thieves: Map.put(s.thieves, guid, %{state: :fighting, shard: nil, exit: nil, at: nil, legs: []})}}

  defp send_for_shard(guid, view, s, ctx, acc) do
    case nearest_free(view.position, free_shards(ctx, s)) do
      # Nothing to steal: it goes for the group (`:engage` leaves out who is stealthed).
      nil ->
        {acc ++ engage(guid, ctx), s}

      {shard, pos} ->
        legs = inward(view.position) ++ [pos]
        thief = %{state: :to_shard, shard: shard, shard_pos: pos, exit: nil, at: view.position, legs: legs}

        {acc ++ [{:set_flags, guid, %{passive: true}}, {:move_to, guid, hd(legs), @run_speed}],
         %{s | thieves: Map.put(s.thieves, guid, thief)}}
    end
  end

  defp step(guid, view, %{state: :to_shard} = t, s, ctx, acc) do
    cond do
      view.ai_state in @own_way ->
        # Attacked on its way: it fights (the creature's own AI); the shard is free again.
        {acc, %{s | thieves: Map.put(s.thieves, guid, %{t | state: :fighting, shard: nil})}}

      not shard_there?(ctx, t.shard) ->
        # Someone else took it: look for another.
        send_for_shard(guid, view, %{s | thieves: Map.delete(s.thieves, guid)}, ctx, acc)

      Context.distance(view.position, t.shard_pos) <= @steal_reach ->
        # The theft ends after the cast bar: by its own timer, or by the tick that finds it overdue.
        {acc ++ [{:timer, {:stolen, guid}, @steal_ms, t.shard}, {:cast, guid, @steal, t.shard}],
         %{s | thieves: Map.put(s.thieves, guid, Map.merge(t, %{state: :stealing, at: view.position, until: Context.now(ctx) + @steal_ms}))}}

      true ->
        # A bend of its way reached: on to the next.
        case next_leg(view.position, t.legs) do
          {:next, legs} -> {acc ++ [{:move_to, guid, hd(legs), @run_speed}], %{s | thieves: Map.put(s.thieves, guid, %{t | legs: legs})}}
          :same -> keep_going(guid, view, t, s, acc)
        end
    end
  end

  defp step(guid, view, %{state: :carrying} = t, s, ctx, acc) do
    cond do
      Context.distance(view.position, t.exit) <= @exit_reach ->
        thieves = Map.delete(s.thieves, guid)
        # The last shard gone (none on the floor, no other thief carrying one): the optional objective fails.
        all_gone? = Context.creatures(ctx, @shard) == [] and carrying_guids(%{s | thieves: thieves}) == []
        fail = if all_gone? and not s.failed, do: [{:public_event, :fail, @event, @defend_objective}], else: []

        s = %{s | thieves: thieves, lost: s.lost + 1, failed: s.failed or fail != []}
        {acc ++ [{:despawn, guid}, remaining(s)] ++ fail, s}

      view.in_combat? ->
        {acc, s}

      true ->
        # On along its way out (a bend reached: the next one; out of a fight or stopped: again).
        legs =
          case next_leg(view.position, t.legs) do
            {:next, legs} -> legs
            :same -> t.legs
          end

        {acc ++ [{:move_to, guid, hd(legs), @carry_speed}], %{s | thieves: Map.put(s.thieves, guid, %{t | legs: legs})}}
    end
  end

  defp step(guid, view, %{state: :fighting}, s, ctx, acc) do
    if view.ai_state in @own_way,
      do: {acc, s},
      else: send_for_shard(guid, view, %{s | thieves: Map.delete(s.thieves, guid)}, ctx, acc)
  end

  # The cast bar is over and its timer has not ended the theft (a tick can come first): the tick does.
  defp step(guid, _view, %{state: :stealing, until: until}, s, ctx, acc) when is_integer(until) do
    if Context.now(ctx) >= until, do: stolen(guid, s, acc), else: {acc, s}
  end

  defp step(_guid, _view, _t, s, _ctx, acc), do: {acc, s}

  # A thief that stands where it stood at the last tick has lost its order (a root, a knockback): it gets it again.
  defp keep_going(guid, %{position: at}, %{at: at, legs: legs}, s, acc),
    do: {acc ++ [{:move_to, guid, hd(legs), @run_speed}], s}

  defp keep_going(guid, %{position: at}, t, s, acc),
    do: {acc, %{s | thieves: Map.put(s.thieves, guid, %{t | at: at})}}

  defp engage(guid, ctx) do
    case Context.players_in_range(ctx, @hold, @hold_reach) do
      [] -> []
      players -> [{:engage, guid, Enum.map(players, & &1.guid)}]
    end
  end

  # The shard is the thief's: it leaves the floor and the thief runs for the nearest exit with it.
  defp stolen(guid, s, acc) do
    case s.thieves[guid] do
      %{state: :stealing} = t ->
        {exit, legs} = way_out(t.at || @west)
        thief = Map.merge(t, %{state: :carrying, exit: exit, legs: legs, until: nil})

        {acc ++ [{:despawn, t.shard}, {:set_flags, guid, %{passive: true}}, {:move_to, guid, hd(legs), @carry_speed}],
         %{s | thieves: Map.put(s.thieves, guid, thief)}}

      _ ->
        {acc, s}
    end
  end

  # -- queries ---------------------------------------------------------------------------

  defp current(ctx), do: Context.state(ctx) || initial()

  defp live_thieves(ctx) do
    mine = MapSet.new(Context.spawned(ctx, :thieves))

    for cid <- @thieves, c <- Context.creatures(ctx, cid), c.guid in mine, c.alive?, into: %{}, do: {c.guid, c}
  end

  defp carrying_guids(s), do: for({g, %{state: :carrying}} <- s.thieves, do: g)

  # Shards on the floor that no thief is after.
  defp free_shards(ctx, s) do
    claimed = for {_, %{shard: shard}} <- s.thieves, shard != nil, into: MapSet.new(), do: shard
    for c <- Context.creatures(ctx, @shard), c.guid not in claimed, do: {c.guid, c.position}
  end

  defp shard_there?(ctx, guid), do: Enum.any?(Context.creatures(ctx, @shard), &(&1.guid == guid))

  defp nearest_free(_from, []), do: nil
  defp nearest_free(from, shards), do: Enum.min_by(shards, fn {_, pos} -> Context.distance(from, pos) end)

  # The rest of a way once its first point is reached (`:same` until then, and at its last point).
  defp next_leg(pos, [point | [_ | _] = rest]) do
    if Context.distance(pos, point) <= @leg_reach, do: {:next, rest}, else: :same
  end

  defp next_leg(_pos, _legs), do: :same

  # From where a unit stands to the hold's floor: the rest of the route it is on (none on the floor).
  defp inward(from) do
    Enum.find_value(@routes, [], fn {_exit, route} ->
      case closest_on(route, from) do
        {i, d} when d <= @on_route -> Enum.drop(route, i + 1)
        _ -> nil
      end
    end)
  end

  # From the floor (or a route) to the nearest exit: the exit and the way there, its route backwards.
  defp way_out(from) do
    {exit, route} = Enum.min_by(@routes, fn {_exit, route} -> Context.distance(from, List.last(route)) end)

    legs =
      case closest_on(route, from) do
        {i, d} when d <= @on_route -> route |> Enum.take(i) |> Enum.reverse()
        _ -> Enum.reverse(route)
      end

    {exit, if(legs == [], do: [exit], else: legs)}
  end

  defp closest_on(route, from) do
    route |> Enum.with_index() |> Enum.map(fn {p, i} -> {i, Context.distance(from, p)} end) |> Enum.min_by(&elem(&1, 1))
  end

  # The shards are quest objects: only a thief's theft takes them, no blow.
  defp guard_shards, do: [{:set_flags, {:creature_id, @shard}, %{invulnerable: true}}]

  defp faction(@corsair), do: 448
  defp faction(@plunderer), do: 395
end
