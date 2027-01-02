defmodule BezgelorWorld.Scripts.RavenousRescue do
  @moduledoc """
  A Ravenous Rescue (public event 221, Thayd's District Falls in Celestion): "The ravenous will approach from three
  gates. Fortify the gates to slow their onslaught. Keep at least 5 citizens alive to claim victory."

  The event's entry in `public_event_definitions.json` places its units; this script moves them:

    * Mayor Hamhorn asks for the few Ravenous that are inside already when the event starts: the nine the captures have
      in the streets (`creature_spawns.json`). Their kills count (the definition's `credit`), and they stay where they
      stand, for they are the zone's units and not the event's;
    * when the citizens' ten minutes open (phase 1, with objective 815) a wave comes through a gate each
      `wave_ms/0`, North, Central and South in turn, `waves/0` of them (a phase each: the definition's
      `phase_spawns`), and the event's players are told which gate it is;
    * three waves open the optional objective of a named Ravenous (`bosses/0`), who comes with them and holds the gate:
      those are fights for a group, so they never go for the citizens and cannot lose the event for one player;
    * a Ravenous of a wave that fights nobody walks its gate's street to the nearest citizen still alive, and one beside a
      citizen wounds them (`share/0` of their health a second). A creature's own AI fights players only
      (`Zone.CreatureCombat`), so the script deals those hits, as `Scripts.Escorts` does for a protect escort. A citizen
      who dies of them was killed by nobody, and the event has lost them all the same (`PublicEvent.unit_lost/3`).

  The event is lost when fewer than five of the eight citizens are left (`PublicEvent`, objective 811), and won when
  objective 815's time runs out before that. The gates themselves (814 "Fortify the gates" and the three optional gate
  objectives 1524-1526) are not built, though the captures have their controls: the definition says why it omits them.
  Designed values: docs/design/designed-values.md, "Public events".
  """
  use BezgelorWorld.Script, public_event: 221

  alias BezgelorProtocol.Packets.World.ServerStoryTextUnit
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.PublicEvents

  @event 221
  @citizens 811
  @bosses %{4 => 1697, 6 => 1698, 8 => 1699}

  @hamhorn 34_110
  # "There's a few Ravenous Mordesh headed towards the gate. Clean 'em out for me will ya?"
  @hamhorn_line 305_071
  # "Ravenous Mordesh have broken through the North / Central / South Gate into District Falls!"
  @gate_lines %{north: 348_857, central: 348_858, south: 348_860}
  @gates [:north, :central, :south]

  @waves 9
  @wave_ms 60_000
  @tick_ms 1_000

  # What one Ravenous beside a citizen takes of the citizen's health each second, and the most all of them take.
  @share 0.02
  @share_cap 0.10
  # Within this of a citizen a Ravenous reaches them (the attack spells' own range is 5 m).
  @reach 5.0
  # How far from the middle of the citizens' place a Ravenous stops.
  @stand_off 2.0
  # A swing at a citizen is shown every so many ticks.
  @swing_ticks 2

  # The swings of the event's creatures, for the hits the script deals: claws, and fists for the Brute (32845).
  @claws 2_605
  @fists 5_649
  @brute 32_845

  # Where the citizens stand and the streets between the gates and there: points on open ground, each leg clear of the
  # walls. `@stops` are the four places in the square; `@links` says which points a leg joins.
  @points %{
    north: {3496.0, -839.1, -2208.0},
    north_east: {3512.0, -839.1, -2226.0},
    south_east: {3512.0, -839.1, -2252.0},
    south: {3496.0, -839.1, -2270.0},
    n1: {3610.0, -844.2, -2180.0},
    n2: {3600.0, -844.2, -2176.0},
    n3: {3526.0, -844.2, -2202.0},
    n4: {3518.0, -839.3, -2208.0},
    c1: {3626.0, -844.2, -2234.0},
    c2: {3592.0, -844.2, -2220.0},
    c3: {3536.0, -844.2, -2226.0},
    c4: {3526.0, -839.6, -2226.0},
    s1: {3618.0, -844.2, -2276.0},
    s2: {3590.0, -844.2, -2270.0},
    s3: {3528.0, -844.2, -2274.0},
    s4: {3516.0, -839.6, -2274.0},
    s5: {3514.0, -839.3, -2272.0}
  }
  @stops [:north, :north_east, :south_east, :south]
  @links [
    [:n1, :n2, :n3, :n4, :north],
    [:c1, :c2, :c3, :c4, :north_east],
    [:s1, :s2, :s3, :s4, :s5, :south],
    [:north, :north_east, :south_east, :south]
  ]

  @doc "How many waves come."
  def waves, do: @waves

  @doc "The time between two waves (ms)."
  def wave_ms, do: @wave_ms

  @doc "The optional objective each wave opens (`%{wave => objective id}`)."
  def bosses, do: @bosses

  @doc "The share of a citizen's health one Ravenous beside them takes each second."
  def share, do: @share

  @doc "The gate wave `n` comes through."
  def gate(n), do: Enum.at(@gates, rem(n - 1, length(@gates)))

  @impl true
  def on_load(_ctx) do
    {[{:say, {:creature_id, @hamhorn}, {:text_id, @hamhorn_line}}, {:timer, :tick, @tick_ms}],
     %{ticks: 0, stood: %{}}}
  end

  @impl true
  def on_public_event_phase(n, ctx) when n in 1..@waves do
    line = %ServerStoryTextUnit{text_id: @gate_lines[gate(n)], unit_id: 0, text_bubble: false}

    boss =
      case @bosses[n] do
        nil -> []
        objective -> [{:public_event, :activate, @event, objective}]
      end

    next = if n < @waves, do: [{:timer, :wave, @wave_ms, n + 1}], else: []

    for(guid <- members(ctx), do: {:packet, guid, line}) ++ boss ++ next
  end

  def on_public_event_phase(_phase, _ctx), do: :ok

  @impl true
  def on_timer(:wave, n, _ctx) when is_integer(n), do: [{:public_event, :phase, @event, n}]

  def on_timer(:tick, _data, ctx) do
    s = Context.state(ctx)
    {citizens, ravenous} = units(ctx)
    at_citizen = beside(ravenous, citizens)

    walks =
      for %{guid: guid, position: position} <- ravenous,
          not Map.has_key?(at_citizen, guid),
          stood_still?(s.stood[guid], position),
          [_ | _] = way <- [way(position, citizens, guid)],
          do: {:move_path, guid, way, nil}

    swings = if rem(s.ticks, @swing_ticks) == 0, do: swings(ravenous, at_citizen), else: []
    stood = Map.new(ravenous, &{&1.guid, &1.position})

    {walks ++ swings ++ wounds(citizens, at_citizen) ++ [{:timer, :tick, @tick_ms}],
     %{s | ticks: s.ticks + 1, stood: stood}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- who is there -----------------------------------------------------------------------------

  defp event(ctx), do: PublicEvents.get(ctx.z).events[@event]

  defp members(ctx) do
    case event(ctx) do
      %{members: members} -> Map.keys(members)
      _ -> []
    end
  end

  # The event's citizens still alive, and the Ravenous of its waves that are alive and fight nobody (they are the
  # event's, of no objective: a named Ravenous has its own and holds its gate).
  defp units(ctx) do
    units = if event = event(ctx), do: event.units, else: %{}

    views =
      for {guid, unit} <- Enum.sort(units),
          %{alive?: true} = view <- [Context.creature(ctx, guid)],
          do: {unit.objective, view}

    {for({@citizens, view} <- views, do: view),
     for({nil, %{ai_state: :idle} = view} <- views, do: view)}
  end

  # Which citizen each Ravenous has beside it (`%{ravenous => citizen}`): the nearest within `@reach`.
  defp beside(ravenous, citizens) do
    for r <- ravenous,
        c = nearest(citizens, r.position),
        Context.distance(c.position, r.position) <= @reach,
        into: %{},
        do: {r.guid, c.guid}
  end

  defp nearest([], _position), do: nil
  defp nearest(views, position), do: Enum.min_by(views, &Context.distance(&1.position, position))

  # One that stands where it stood a second ago (or is new) has no walk under way.
  defp stood_still?(nil, _position), do: true
  defp stood_still?(before, position), do: Context.distance(before, position) < 0.2

  # -- the hits on the citizens -----------------------------------------------------------------

  defp swings(ravenous, at_citizen) do
    for %{guid: guid, creature_id: creature_id} <- ravenous, citizen = at_citizen[guid] do
      {:cast, guid, if(creature_id == @brute, do: @fists, else: @claws), citizen,
       visual_only: true, visual_target: true}
    end
  end

  defp wounds(citizens, at_citizen) do
    hits = at_citizen |> Map.values() |> Enum.frequencies()

    for %{guid: guid, health: health, max_health: max} <- citizens, n = hits[guid] do
      {:set_health, guid, max(health - max(round(max * min(n * @share, @share_cap)), 1), 0)}
    end
  end

  # -- the way to the citizens ------------------------------------------------------------------

  @doc """
  The points a Ravenous at `position` walks to the nearest place that still has one of `citizens` (`[%{position: ...}]`),
  or `[]` when there is none. It ends `@stand_off` m from the middle of that place, on a side of its own (`seed`).
  """
  def way(_position, [], _seed), do: []

  def way(position, citizens, seed) do
    held = MapSet.new(citizens, fn c -> Enum.min_by(@stops, &flat(@points[&1], c.position)) end)
    {start, _point} = Enum.min_by(@points, fn {_name, point} -> flat(point, position) end)
    path = search([[start]], MapSet.new([start]), held)
    {x, y, z} = @points[List.last(path)]
    angle = 2 * :math.pi() * rem(seed, 8) / 8

    ahead(position, path) ++
      [{x + @stand_off * :math.cos(angle), y, z + @stand_off * :math.sin(angle)}]
  end

  # The first point is behind one that is already on its way to the second.
  defp ahead(_position, [_stop]), do: []

  defp ahead(position, [first, second | _] = path) do
    path =
      if flat(position, @points[second]) <= flat(@points[first], @points[second]),
        do: tl(path),
        else: path

    path |> Enum.drop(-1) |> Enum.map(&@points[&1])
  end

  # The fewest legs from the start to a place that has a citizen (the points are few, and all are joined).
  defp search([[at | _] = path | rest], seen, held) do
    if MapSet.member?(held, at) do
      Enum.reverse(path)
    else
      next = Enum.reject(joined(at), &MapSet.member?(seen, &1))
      search(rest ++ Enum.map(next, &[&1 | path]), MapSet.union(seen, MapSet.new(next)), held)
    end
  end

  defp joined(at) do
    for line <- @links,
        [a, b] <- Enum.chunk_every(line, 2, 1, :discard),
        at in [a, b],
        do: if(a == at, do: b, else: a)
  end

  defp flat({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))
end
