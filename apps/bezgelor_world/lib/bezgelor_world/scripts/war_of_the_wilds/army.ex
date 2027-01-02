defmodule BezgelorWorld.Scripts.WarOfTheWilds.Army do
  @moduledoc """
  The two armies of War of the Wilds as pure functions: who hits whom each tick, where a unit stands, and how a Moodie squad is made up.

  The creature AI fights players, not other creatures, so the fight between the Skeech and the Moodies is scripted (designed: the `army` block of
  `war-of-the-wilds.json`, labelled guess): every two seconds the map script calls `exchange/2` with the units it reads from the zone and carries out the
  answer as `{:hurt, ...}` actions. A unit hits the nearest enemy unit in its range (a structure, such as a Giant Totem, counts as a unit with a radius).

  A unit is `%{guid, side: :skeech | :moodie, pos, dps, range}`, optionally with a `radius` (the reach to a structure is measured from its edge).
  """

  @doc "Planar distance between two positions."
  def dist({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))

  @doc """
  The damage each unit takes in one tick: `%{guid => damage}`. `units` are all the units of both sides; `opts`: `tick_ms`, `scale` (a map `side => factor` on the
  damage that side deals).
  """
  def exchange(units, opts) do
    tick = (opts[:tick_ms] || 2000) / 1000
    scale = opts[:scale] || %{}
    {skeech, moodie} = Enum.split_with(units, &(&1.side == :skeech))

    Map.merge(hits(skeech, moodie, tick, scale[:skeech] || 1.0), hits(moodie, skeech, tick, scale[:moodie] || 1.0), fn _g, a, b -> a + b end)
  end

  defp hits(attackers, targets, tick, scale) do
    for a <- attackers, a.dps > 0, t = nearest(targets, a.pos, a.range), t != nil, reduce: %{} do
      acc ->
        dmg = round(a.dps * tick * scale)
        Map.update(acc, t.guid, dmg, &(&1 + dmg))
    end
  end

  @doc "The nearest of `candidates` within `range` of `pos` (nil when none)."
  def nearest(candidates, pos, range) do
    candidates
    |> Enum.map(fn c -> {dist(pos, c.pos) - Map.get(c, :radius, 0.0), c} end)
    |> Enum.filter(fn {d, _} -> d <= range end)
    |> Enum.min_by(&elem(&1, 0), fn -> nil end)
    |> case do
      nil -> nil
      {_d, c} -> c
    end
  end

  @doc "Is any of `units` of `side` within `range` of `pos`?"
  def any_near?(units, side, pos, range), do: Enum.any?(units, &(&1.side == side and dist(&1.pos, pos) <= range))

  @doc "A place on a ring round `center`, the same for a guid every time (so a squad spreads out instead of stacking)."
  def spot({cx, cy, cz}, guid, radius) do
    a = :erlang.phash2(guid, 360) * :math.pi() / 180
    r = radius * (0.5 + :erlang.phash2({guid, :r}, 50) / 100)
    {cx + r * :math.cos(a), cy, cz + r * :math.sin(a)}
  end

  @doc "The point `distance` from `from` toward `to`."
  def toward({fx, fy, fz}, {tx, _ty, tz}, distance) do
    d = max(dist({fx, fy, fz}, {tx, 0, tz}), 0.001)
    {fx + (tx - fx) / d * distance, fy, fz + (tz - fz) / d * distance}
  end

  # Nearer than this a unit goes straight there (its place in a ring, a step aside).
  @at_hand 12.0

  @doc """
  The network of ways the armies can walk, made ready for `way/3`: `roads` is `adventure.places.roads` (`tools/research/wotw_routes.py`), `points` and `lines` of
  point numbers. Built once and kept by the caller: building it for every order would hold up the zone.
  """
  def network(%{"points" => points, "lines" => lines} = roads) do
    at =
      points |> Enum.with_index() |> Map.new(fn {[x, y, z], i} -> {i, {x / 1, y / 1, z / 1}} end)

    legs =
      for line <- lines,
          {a, b} <- Enum.zip(line, tl(line)),
          do: {a, b, at[a], at[b], length3(at[a], at[b])}

    next =
      Enum.reduce(legs, %{}, fn {a, b, _, _, l}, acc ->
        acc |> Map.update(a, [{b, l}], &[{b, l} | &1]) |> Map.update(b, [{a, l}], &[{a, l} | &1])
      end)

    %{id: :erlang.phash2(roads), legs: legs, at: at, next: next}
  end

  def network(_), do: %{id: 0, legs: [], at: %{}, next: %{}}

  @doc """
  The way on foot from `from` to `to`: the points after `from`, the last of them `to`. A unit takes the nearest point of the `network/1`, the shortest way along
  it and leaves it beside `to`.
  """
  def way(%{legs: legs} = network, from, to) do
    if legs == [] or dist(from, to) <= @at_hand do
      [to]
    else
      {_, on, a, b} = join(legs, from)
      {_, off, c, d} = join(legs, to)
      # (both on one leg: straight along it)
      road =
        if {elem(a, 0), elem(b, 0)} == {elem(c, 0), elem(d, 0)},
          do: [],
          else: along(network, [a, b], [c, d])

      [on | road ++ [off, to]]
      |> Enum.reduce([from], fn p, [last | _] = acc ->
        if length3(last, p) < 0.5, do: acc, else: [p | acc]
      end)
      |> Enum.reverse()
      |> tl()
      |> then(&if(List.last(&1) == to, do: &1, else: &1 ++ [to]))
    end
  end

  @doc "The first `metres` of a way that begins at `from`: a unit is sent on before it has walked them."
  def ahead([p | rest], from, metres) do
    d = length3(from, p)

    cond do
      rest == [] and d <= metres -> [p]
      d >= metres -> [between(from, p, metres / max(d, 0.001))]
      true -> [p | ahead(rest, p, metres - d)]
    end
  end

  # The point of the network nearest to `p`, and the two ends of its leg with the way from it to each.
  defp join(legs, p) do
    legs
    |> Enum.map(fn {a, b, pa, pb, length} ->
      t = nearest_part(p, pa, pb)
      on = between(pa, pb, t)
      {length3(p, on), on, {a, t * length}, {b, (1 - t) * length}}
    end)
    |> Enum.min_by(&elem(&1, 0))
  end

  # The points of the network on the shortest way from one leg to another: `ends` and `outs` are the ends of the two, each with the way to it.
  defp along(network, ends, outs) do
    ways =
      for {to, off} <- outs,
          towards = towards(network, to),
          {from, on} <- ends,
          {metres, _} <- List.wrap(towards[from]),
          do: {on + metres + off, from, towards}

    case Enum.min_by(ways, &elem(&1, 0), fn -> nil end) do
      nil -> []
      {_, from, towards} -> from |> follow(towards) |> Enum.map(&network.at[&1])
    end
  end

  defp follow(nil, _towards), do: []
  defp follow(n, towards), do: [n | follow(elem(towards[n], 1), towards)]

  @doc """
  From every point of the network the shortest way (Dijkstra) to point `to`: `%{point => {metres, next point}}`. Worked out at the first order that goes there and
  kept for all zones: the armies go to few places, but are sent on again and again from wherever they are.
  """
  def towards(%{id: id, next: next}, to) do
    key = {__MODULE__, :towards, id, to}

    case :persistent_term.get(key, nil) do
      nil ->
        ways = walk(:gb_sets.singleton({0.0, to, nil}), next, %{})
        :persistent_term.put(key, ways)
        ways

      ways ->
        ways
    end
  end

  defp walk(open, next, done) do
    if :gb_sets.is_empty(open) do
      done
    else
      {{d, n, from}, open} = :gb_sets.take_smallest(open)

      if Map.has_key?(done, n) do
        walk(open, next, done)
      else
        open =
          for {m, l} <- Map.get(next, n, []),
              not Map.has_key?(done, m),
              reduce: open,
              do: (acc -> :gb_sets.add_element({d + l, m, n}, acc))

        walk(open, next, Map.put(done, n, {d, from}))
      end
    end
  end

  defp nearest_part({x, y, z}, {ax, ay, az}, {bx, by, bz}) do
    {dx, dy, dz} = {bx - ax, by - ay, bz - az}
    t = ((x - ax) * dx + (y - ay) * dy + (z - az) * dz) / max(dx * dx + dy * dy + dz * dz, 0.001)
    t |> max(0.0) |> min(1.0)
  end

  defp between({ax, ay, az}, {bx, by, bz}, t),
    do: {ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t}

  defp length3({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))

  @doc """
  What a Moodie squad is made of: `n` keys of the army table (`adventure.units`). `held` is the Moodie control points, `upgrades` the Moodie shrine lines
  (`line => 0..2`): tier-2 units from four points held, a tier-3 unit of each upgraded line from eight.
  """
  def moodie_squad(held, upgrades, n) do
    cycle = ~w(moodie_warrior moodie_shaman moodie_hunter)
    tier2 = Enum.drop(cycle, rem(held, 3)) ++ Enum.take(cycle, rem(held, 3))
    extras = if(held >= 4, do: [hd(tier2)], else: []) ++ if(held >= 8, do: Enum.take(tier3(upgrades), 1), else: [])
    Enum.take(extras ++ List.duplicate("moodie_basic", n), n)
  end

  defp tier3(upgrades) do
    for {line, key1, key2} <- [{"battle", "moodie_tribeguard", "moodie_tribeguard"}, {"magic", "moodie_frost_shaman", "moodie_blood_shaman"}, {"hunt", "moodie_packmaster", "moodie_packmaster"}],
        v = Map.get(upgrades, line, 0),
        v > 0,
        do: if(v == 2, do: key2, else: key1)
  end
end
