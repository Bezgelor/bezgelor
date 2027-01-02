defmodule BezgelorWorld.Zone.CreatureWander do
  @moduledoc """
  Idle creatures that walk about (issue #1291): the animals and other kinds an archive of the retail game shows
  away from one spot take a short walk now and then, in a circle round the spot they were captured at, or the one we
  placed them at. Vendors stand, and so does everything on a patrol or at rest.

  Which creatures, how wide a circle and the walks themselves are data (`BezgelorData.IdleWander`), made with the
  client's floors, walls, props and water: a creature walks only a leg that is in it, and every place has a leg
  back home. A creature that has an entry has `:wander` (the entry) and `:wander_at` (when it may walk next, nil
  until a player first comes near). `Zone.Creatures` files them by the cell of their home (`file/3`), so a tick
  reads the times of the creatures round the players and nothing else, and a zone without players reads nothing.

  The pace is ours (docs/design/designed-values.md): it stands 5 to 15 s, walks one leg at its model's walk speed
  and stands again. How often a walk leads home is drawn so that it stands there for the share of its stops that
  the archive shows its kind at home. A walk starts only while a player is within 100 m of the creature: a walk of a
  few metres 150 m off is hardly seen, and each one costs a path and a packet to everyone who has the creature in
  view. At most 11 walks start in a second within 100 m of any one player, and no two within 30 m of each other in
  one tick; one that has to wait goes the next second, the longest waiting first.

  It walks only while it is idle and nobody has a use for it: not in a fight or evading, under crowd control,
  scripted, busy, casting, sparring, dead, playing an emote or tapped. One that was moved off its walks (a
  push) stands until it is back on them. A player who targets, talks to, uses or casts on it stops it for 10 s (`hold/2`).

  One at a post (a guard, a soldier: `post` in its entry) paces: its circle is short, it stands 8 to 25 s, walks no faster
  than 2 m a second, and back at its post it turns to where it was captured looking (`at_post?/1`).

  A small animal (a jabbit, a butterfly, a squirg: `quick` in its entry) scurries: it stands 3 to 8 s and goes at 2.5 m a second,
  or as fast as its model walks if that is more. The limits on the starts hold for it as for all others.

  One that is hardly ever at rest (a Suspicious Bush: `restless` in its entry) draws a pause of a second at the most, and a player who
  targets it does not stop it, as the retail recordings show (`BezgelorWorld.Scripts.SuspiciousBushes`).

  One that flies (a butterfly: `fly` in its entry) is made in hover mode, for in Walk the client takes a unit down to the
  ground it is above. Its walks lie in the air: one that was captured high up comes down on them.

  One that stands on a prop of the map (`raised`) walks there and is drawn at the height the server has it: the client would take it
  down to the terrain under the prop, by up to 2 m. In a fight it keeps its height while it is on the prop, and is on the ground
  like any other creature where it is not (`ServerEntityCreate.walk_mode/2`).

  A few people walk a whole street (`street` in the entry): one leg of up to 150 m, a stop at its end, and back. A player within
  100 m of either end is enough for a walk of theirs to start, wherever they stand: else a street would lose its walker to the end
  nobody is at. So they are filed by the cells of all their places, not that of their home alone. One that was moved off its street
  goes straight back to the nearest point of it, as one goes back after a fight: it would stand far from home for good. All else is
  as for the others.
  """

  alias BezgelorCore.{AI, Movement}
  alias BezgelorData.{Fish, IdleWander, Water}
  alias BezgelorWorld.Zone.{CreatureCombat, CreatureRest}

  # How long it stands between two walks, in ms.
  @pause {5_000, 15_000}
  # The same for one at a post.
  @post_pause {8_000, 25_000}
  # The longest pause of any kind: one whose time came longer ago than this had nobody near it.
  @longest_pause 25_000
  # How long a small animal stands, and the least pace of one, in m a second.
  @quick_pause {3_000, 8_000}
  @quick_speed 2.5
  # The same for one that is hardly ever at rest (the zone looks once a second).
  @restless_pause {0, 1_000}
  # How long it stands after a player turned to it.
  @hold_ms 10_000
  # The most walks that start in one idle tick (a second) within 100 m of one player.
  @starts_in_sight 11
  # How near a player a creature must be for a walk of it to start (a walk still goes to everyone who sees it).
  @walk_range 100.0
  # No two walks start in one tick nearer to each other than this.
  @apart 30.0
  # The least chance that a walk from another place leads home: every creature comes back.
  @home_least 0.1
  # It stands at a place, or on a leg, when it is this near to it.
  @near 0.5
  # The most one at a post walks, in m a second (the model's walk speed of the peoples is 3).
  @post_speed 2.0
  # The client's movement mode of what flies (`ServerEntityCreate.movement_mode/1`).
  @mode_hover 2
  # The edge of a cell of the index, and how far from its home a creature can be (choose.py's widest circle; who walks a street is
  # filed at each of its places).
  @cell 100.0
  @widest 12.0

  @type cell :: {integer(), integer()}
  @type index :: %{cell() => %{non_neg_integer() => integer() | nil}}
  @typedoc "The players a creature may have within the walk range, by the cell it is filed in (`near/2`)."
  @type near :: %{cell() => [{number(), number(), number()}]}
  @typedoc "The walks begun in this tick: how many near each player, and where, by squares of 30 m."
  @opaque starts :: %{count: %{tuple() => pos_integer()}, places: %{cell() => [tuple()]}}

  @doc """
  The most walks that start in a second within `walk_range/0` of one player (the limit was counted in sight before
  the walks became near ones, and its name is kept).
  """
  def starts_in_sight, do: @starts_in_sight

  @doc """
  How near a player a creature must be for a walk of it to start, in metres. A walk that has begun finishes its leg
  wherever the players go; the packets of a walk still go to all who have the creature in view.
  """
  def walk_range, do: @walk_range

  @doc "How long a creature stands between two walks, `{least, most}` in ms."
  def pause_ms, do: @pause

  @doc "How long one at a post stands between two walks, `{least, most}` in ms."
  def post_pause_ms, do: @post_pause

  @doc "How long a small animal stands between two walks, `{least, most}` in ms."
  def quick_pause_ms, do: @quick_pause

  @doc "The slowest a small animal goes, in metres a second."
  def quick_speed, do: @quick_speed

  @doc "How long a creature a player turned to stands."
  def hold_ms, do: @hold_ms

  @doc "The fastest one at a post walks, in metres a second."
  def post_speed, do: @post_speed

  @doc "The distance two creatures that start in one tick keep."
  def apart, do: @apart

  @doc """
  A creature just built from its spawn definition, with the walks round the place it stands at when the data has
  any there. `Zone.Creatures` calls it in the one function that builds units, so one that comes back at another
  place walks round that one. One that comes back where it was keeps its walks.

  Here it is settled too, once, whether it swims, and how high the water over its home is (`swims` in its spawn definition,
  `ServerEntityCreate.walk_mode/2`): one whose home and walks are all well under water does, and a fish
  (`BezgelorData.Fish`) wherever it is, also one that stands still or has a route, for it cannot walk.
  """
  @spec spawned(map()) :: map()
  def spawned(%{spawn_def: _, ai: %AI{}, entity: _} = c), do: c |> with_walks() |> swimmer()
  def spawned(c), do: c

  defp swimmer(%{spawn_def: spawn_def, entity: entity} = c) do
    fish? = Fish.fish?(entity.creature_id) and (spawn_def[:entity_type] || 0) == 0

    if fish? or spawn_def[:swims] == true,
      do: %{c | spawn_def: Map.put(spawn_def, :swims, surface(c, fish?))},
      else: c
  end

  # The height of the water over its home: the map's, or for a fish in none of that the open sea's. `true` where it is not known.
  defp surface(%{spawn_position: {_, y, _} = home} = c, fish?) do
    case Water.depth(c.world_id, home) do
      {:ok, depth} when depth > 0 -> y + depth
      _ -> if fish? and y < Fish.sea_level(), do: Fish.sea_level(), else: true
    end
  end

  defp with_walks(%{spawn_def: spawn_def, ai: ai, entity: entity} = c) do
    with true <- (spawn_def[:entity_type] || 0) == 0,
         false <- spawn_def[:vendor] == true,
         false <- ai.patrol_enabled or ai.wander_enabled or CreatureRest.rests?(c),
         %{} = walks <- IdleWander.get(c.world_id, entity.creature_id, c.spawn_position) do
      Map.merge(c, %{
        wander: walks,
        wander_at: nil,
        ai: pace(ai, walks),
        spawn_def: flight(spawn_def, walks, c.spawn_position)
      })
    else
      _ -> c
    end
  end

  # (one whose row names no model: `BezgelorData.IdleWander`)
  defp pace(ai, %{speed: speed} = walks) when is_number(speed),
    do: pace(%{ai | wander_speed: speed}, %{walks | speed: nil})

  defp pace(ai, %{post: true}), do: %{ai | wander_speed: min(ai.wander_speed, @post_speed)}
  defp pace(ai, %{quick: true}), do: %{ai | wander_speed: max(ai.wander_speed, @quick_speed)}
  defp pace(ai, _walks), do: ai

  defp flight(spawn_def, %{fly: true}, _home), do: Map.put_new(spawn_def, :mode, @mode_hover)

  # (`ServerEntityCreate.walk_mode/2`)
  defp flight(spawn_def, %{raised: true, places: places} = walks, home),
    do:
      spawn_def
      |> Map.put(:raised, for(i <- 0..div(tuple_size(places), 3), do: place(walks, home, i)))
      |> Map.put(:swims, Map.get(walks, :swims, false))

  defp flight(spawn_def, _walks, _home), do: spawn_def

  @doc "Does this creature, whose walk is over, stand at its post, where it turns to its captured facing?"
  @spec at_post?(map()) :: boolean()
  def at_post?(%{wander: %{post: true}, spawn_position: home, entity: %{position: position}}),
    do: AI.distance(home, position) <= @near

  def at_post?(_c), do: false

  @doc "The index with creature `new` filed as it is now, and as it was (`old`, or nil) no longer."
  @spec file(index(), map() | nil, map() | nil) :: index()
  def file(index, old, new) do
    case {entry(old), entry(new)} do
      {same, same} -> index
      {old, new} -> index |> unfile(old, new) |> add(new)
    end
  end

  defp entry(%{wander: _, wander_at: at} = c), do: {cells(c), c.entity.guid, at}
  defp entry(_c), do: nil

  # The cells it is filed in: that of its home, or of every end of its street.
  defp cells(%{wander: %{street: true}} = c), do: c |> ends() |> Enum.map(&cell/1) |> Enum.uniq()
  defp cells(%{spawn_position: home}), do: [cell(home)]

  # Home and all places.
  defp ends(%{wander: walks, spawn_position: home}),
    do: for(i <- 0..div(tuple_size(walks.places), 3), do: place(walks, home, i))

  defp unfile(index, nil, _new), do: index
  defp unfile(index, {cells, guid, _}, {cells, guid, _}), do: index

  defp unfile(index, {cells, guid, _}, _new) do
    Enum.reduce(cells, index, fn cell, index ->
      case Map.get(index, cell) do
        nil -> index
        units when map_size(units) == 1 and is_map_key(units, guid) -> Map.delete(index, cell)
        units -> Map.put(index, cell, Map.delete(units, guid))
      end
    end)
  end

  defp add(index, nil), do: index

  defp add(index, {cells, guid, at}),
    do:
      Enum.reduce(cells, index, fn cell, index ->
        Map.update(index, cell, %{guid => at}, &Map.put(&1, guid, at))
      end)

  defp cell({x, _y, z}), do: {floor(x / @cell), floor(z / @cell)}

  @doc """
  The players near each cell of the index: a creature whose home is in the cell can stand within `range` of them and
  of no others. Worked out once a tick, so that no creature is measured against every player of the zone.
  """
  @spec near([{number(), number(), number()}], number()) :: near()
  def near(players, range) do
    reach = range + @widest

    # (two players on one spot count as one: the walks near a player are counted by position)
    for {x, _y, z} = player <- Enum.uniq(players),
        cx <- floor((x - reach) / @cell)..floor((x + reach) / @cell),
        cz <- floor((z - reach) / @cell)..floor((z + reach) / @cell),
        reduce: %{},
        do: (near -> Map.update(near, {cx, cz}, [player], &[player | &1]))
  end

  @doc "The players of `near/2` for this creature."
  @spec near_home(near(), map()) :: [{number(), number(), number()}]
  def near_home(near, c) do
    case cells(c) do
      [cell] -> Map.get(near, cell, [])
      cells -> cells |> Enum.flat_map(&Map.get(near, &1, [])) |> Enum.uniq()
    end
  end

  @doc "No walk has begun in this tick yet."
  @spec no_starts() :: starts()
  def no_starts, do: %{count: %{}, places: %{}}

  @doc """
  The creatures whose time has come, `{time, guid}`, the longest waiting first: of those whose home is within
  `range` of a player (by cell). `range` is `walk_range/0` at the most (`Zone.Creatures.wander/3`).
  """
  @spec due(index(), [{number(), number(), number()}], number(), integer()) ::
          [{integer() | nil, non_neg_integer()}]
  def due(index, _players, _range, _now) when map_size(index) == 0, do: []
  def due(index, players, range, now), do: due(index, near(players, range), now)

  @doc "`due/4` with the players of `near/2` when they are worked out already."
  @spec due(index(), near(), integer()) :: [{integer() | nil, non_neg_integer()}]
  def due(index, near, now) do
    due =
      for {cell, _players} <- near,
          {guid, at} <- Map.get(index, cell, %{}),
          at == nil or at <= now,
          do: {at, guid}

    # (who walks a street is in several cells, and has one turn)
    due |> Enum.sort() |> Enum.dedup()
  end

  @doc """
  One due creature's turn: `{:walk, path, creature, starts}` (the zone sends the path and moves the entity to its
  end), `{:wait, creature}` (its next time is drawn) or `:stay` (asked again next second). `may?`: it is not
  scripted, busy, under incapacitating crowd control or a quest scene's. `players` are those that may be near it
  (`near_home/2`), `starts` the walks of this tick so far (`no_starts/0`).
  """
  @spec step(map(), boolean(), [tuple()], number(), starts(), integer(), (-> float())) ::
          {:walk, [tuple()], map(), starts()} | {:wait, map()} | :stay
  def step(
        %{wander: walks, wander_at: at} = c,
        may?,
        players,
        walk_range,
        starts,
        now,
        rand \\ &:rand.uniform/0
      ) do
    position = c.entity.position

    cond do
      # Nobody has been near for a while (or ever): not all of them at once.
      at == nil or now - at > @longest_pause ->
        {:wait, %{c | wander_at: now + round(rand.() * elem(rest(walks), 1))}}

      not may? or not free?(c, now) ->
        :stay

      true ->
        spots = if walks[:street], do: [position | ends(c)], else: [position]

        case Enum.filter(players, fn p -> Enum.any?(spots, &within?(p, &1, walk_range)) end) do
          [] ->
            {:wait, pause(c, now, rand)}

          nearby ->
            if room?(nearby, position, starts),
              do: walk(c, walks, nearby, starts, now, rand),
              else: :stay
        end
    end
  end

  @doc "A player turned to it: no walk for a while."
  @spec hold(map(), integer()) :: map()
  def hold(%{wander_at: at} = c, now), do: %{c | wander_at: max(at || now, now + @hold_ms)}

  defp pause(c, from, rand) do
    {least, most} = rest(c.wander)
    %{c | wander_at: from + least + round(rand.() * (most - least))}
  end

  # How long this one stands between two walks.
  defp rest(%{restless: true}), do: @restless_pause
  defp rest(%{quick: true}), do: @quick_pause
  defp rest(%{post: true}), do: @post_pause
  defp rest(_walks), do: @pause

  defp free?(%{ai: %AI{state: :idle, patrol_enabled: false}} = c, now) do
    Enum.all?([:move, :tag, :spar_partner, :emote_ends_at], &(Map.get(c, &1) == nil)) and
      not over?(c, :casting_until, now) and not over?(c, :stand_until, now) and
      MapSet.size(CreatureCombat.cc_states(c, now)) == 0
  end

  defp free?(_c, _now), do: false

  # Is the time under `key` still to come?
  defp over?(c, key, now) do
    case Map.get(c, key) do
      until when is_integer(until) -> until > now
      _ -> false
    end
  end

  # A walk starts only with no walk of this tick within 30 m of it, and no player of those within the walk range
  # already at 11 walks of this tick.
  defp room?(nearby, position, starts) do
    Enum.all?(nearby, &(Map.get(starts.count, &1, 0) < @starts_in_sight)) and
      not started_beside?(starts.places, position)
  end

  defp started_beside?(places, position) do
    {cx, cz} = square(position)

    Enum.any?((cx - 1)..(cx + 1), fn x ->
      Enum.any?((cz - 1)..(cz + 1), fn z ->
        places |> Map.get({x, z}, []) |> Enum.any?(&within?(&1, position, @apart))
      end)
    end)
  end

  # A walk begins at `position`, near `nearby`.
  defp started(starts, nearby, position) do
    %{
      count: Enum.reduce(nearby, starts.count, &Map.update(&2, &1, 1, fn n -> n + 1 end)),
      places: Map.update(starts.places, square(position), [position], &[position | &1])
    }
  end

  defp square({x, _y, z}), do: {floor(x / @apart), floor(z / @apart)}

  defp within?({ax, _ay, az}, {bx, _by, bz}, range),
    do: (ax - bx) ** 2 + (az - bz) ** 2 <= range * range

  defp walk(%{ai: ai} = c, walks, nearby, starts, now, rand) do
    position = c.entity.position

    case way(walks, c.spawn_position, position, rand) do
      nil ->
        {:wait, pause(c, now, rand)}

      points ->
        path = [position | points]
        duration = Movement.path_duration(path, ai.wander_speed)
        c = pause(%{c | ai: AI.start_wander(ai, path, duration, now)}, now + duration, rand)
        {:walk, path, c, started(starts, nearby, position)}
    end
  end

  @doc """
  The next walk of a creature that stands at `position`: the points after it, or nil when it stands on none of
  its walks (`home` is its spawn). From home it goes to one of the other places; from another place home, as
  often as makes its share of stops at home the kind's, or on to a place next to it. One that was stopped on a
  leg goes on to an end of it. One off its walks stays, or goes back to its street when it walks one.
  """
  @spec way(IdleWander.entry(), tuple(), tuple(), (-> float())) :: [tuple()] | nil
  def way(walks, home, position, rand \\ &:rand.uniform/0) do
    at =
      Enum.find(
        0..div(tuple_size(walks.places), 3),
        &(AI.distance(place(walks, home, &1), position) <= @near)
      )

    ways = if at, do: from_place(walks, home, at), else: from_leg(walks, home, position)

    case Enum.split_with(ways, fn {to, _points} -> to == 0 end) do
      {[], []} ->
        if walks[:street], do: [back_on(walks, home, position)]

      {back, []} ->
        pick(back, rand)

      {[], on} ->
        pick(on, rand)

      {back, on} ->
        if rand.() < home_chance(walks.home), do: pick(back, rand), else: pick(on, rand)
    end
  end

  # A stop at home is always followed by one elsewhere. With the chance h of going home from elsewhere, a share
  # of h / (1 + h) of the stops are at home; for the share s that is h = s / (1 - s).
  defp home_chance(share) when share >= 0.5, do: 1.0
  defp home_chance(share), do: max(share / (1 - share), @home_least)

  defp pick(ways, rand),
    do: ways |> Enum.at(min(trunc(rand.() * length(ways)), length(ways) - 1)) |> elem(1)

  defp from_place(walks, home, at) do
    Enum.flat_map(walks.legs, fn
      {^at, to, _bends} = leg -> [{to, walks |> line(home, leg) |> tl()}]
      {from, ^at, _bends} = leg -> [{from, walks |> line(home, leg) |> Enum.reverse() |> tl()}]
      _leg -> []
    end)
  end

  # On the way of a leg: what is left of it to either end.
  defp from_leg(walks, home, position) do
    Enum.find_value(walks.legs, [], fn {from, to, _bends} = leg ->
      line = line(walks, home, leg)

      case line
           |> Enum.zip(tl(line))
           |> Enum.find_index(fn {a, b} -> beside?(position, a, b) end) do
        nil -> nil
        i -> [{from, line |> Enum.take(i + 1) |> Enum.reverse()}, {to, Enum.drop(line, i + 1)}]
      end
    end)
  end

  defp beside?(p, a, b), do: AI.distance(p, nearest(p, a, b)) <= @near

  # The point of the line from a to b that is nearest to p.
  defp nearest({px, py, pz}, {ax, ay, az}, {bx, by, bz}) do
    {dx, dy, dz} = {bx - ax, by - ay, bz - az}
    square = dx * dx + dy * dy + dz * dz
    t = if square > 0, do: ((px - ax) * dx + (py - ay) * dy + (pz - az) * dz) / square, else: 0.0
    t = t |> max(0.0) |> min(1.0)
    {ax + t * dx, ay + t * dy, az + t * dz}
  end

  # The point of its walks that is nearest to `position`.
  defp back_on(walks, home, position) do
    walks.legs
    |> Enum.flat_map(fn leg ->
      line = line(walks, home, leg)
      Enum.zip_with(line, tl(line), &nearest(position, &1, &2))
    end)
    |> Enum.min_by(&AI.distance(position, &1))
  end

  # A leg from end to end.
  defp line(walks, home, {from, to, bends}) do
    between = for i <- 0..(div(tuple_size(bends), 3) - 1)//1, do: point(bends, i, home)
    [place(walks, home, from)] ++ between ++ [place(walks, home, to)]
  end

  @doc "A place of an entry: 0 is home."
  @spec place(IdleWander.entry(), tuple(), non_neg_integer()) :: tuple()
  def place(_walks, home, 0), do: home
  def place(walks, home, i), do: point(walks.places, i - 1, home)

  defp point(cm, i, {x, y, z}) do
    {x + elem(cm, 3 * i) / 100, y + elem(cm, 3 * i + 1) / 100, z + elem(cm, 3 * i + 2) / 100}
  end
end
