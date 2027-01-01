defmodule BezgelorWorld.Matching.Matcher do
  @moduledoc """
  Building teams out of queued requests, pure.

  NexusForever's matcher keeps incomplete "queue groups" that requests join
  one by one (`MatchingQueueMatcher`: "currently we just match with the first
  matching queue group with valid criteria"; its TODOs name MMR and the
  ignore list). Here a team is built on demand from the queue, oldest request
  first:

    1. take the oldest request (the *anchor*) that can start something;
    2. for each map the anchor asked for (in its order; a random queue shuffles
       its pool), add the other requests that also asked for the map, oldest
       first, while they fit the team size and are compatible;
    3. a full team starts; a short one starts when the anchor has waited
       `fill_timeout` and the team has at least the content's minimum size;
       an anchor that asked not to find others ("solo match") starts alone at
       once.

  A request is compatible with a team when

    * it is of the same faction (`single_faction?`),
    * nobody in it ignores, or is ignored by, anybody in the team
      (the **ignore list**; NexusForever TODO),
    * no server module keeps any two of them apart (`may_team?`),
    * the combined roles can still be filled (one tank, one healer, three
      damage dealers) when the match type enforces roles,
    * and the **rating hook** accepts it: `opts.rating_ok?.(team_entries,
      entry)`; the default accepts everyone. PvE has no rating; PvP queues
      plug a matchmaking-rating spread in here.

  A battleground is two teams, one per faction (`try_pvp`); an arena is two teams
  of whole requests, each of one faction (`try_arena`: the Slaughterdome).

  A request is a map: `id, match_type, faction, map_ids, members:
  [%{cid, roles}], queued_at, solo_match?`.
  """

  alias BezgelorWorld.Matching.{Roles, Rules}

  @type entry :: map()
  @type opts :: %{
          required(:now) => integer(),
          required(:map) => (non_neg_integer() -> map() | nil),
          optional(:ignores?) => (non_neg_integer(), non_neg_integer() -> boolean()),
          optional(:may_team?) => (map(), map() -> boolean()),
          optional(:rating_ok?) => ([entry()], entry() -> boolean()),
          optional(:fill_timeout) => non_neg_integer() | nil,
          optional(:single_faction?) => (non_neg_integer() -> boolean()),
          optional(:shuffle) => ([term()] -> [term()])
        }

  @doc """
  Find the next team: `{:ok, map_info, [entry], :full | :short | :solo}` or
  `:none`. `entries` are the waiting requests (not in a role check or a
  proposal).
  """
  @spec find([entry()], opts()) :: {:ok, map(), [entry()], :full | :short | :solo} | :none
  def find(entries, opts) do
    sorted = Enum.sort_by(entries, &{&1.queued_at, &1.id})

    Enum.find_value(sorted, :none, fn anchor ->
      case try_anchor(anchor, sorted, opts) do
        nil -> nil
        found -> found
      end
    end)
  end

  # A battleground is two teams, one per faction: handled apart.
  defp try_anchor(anchor, sorted, opts) do
    maps = map_order(anchor, opts)

    cond do
      maps != [] and Rules.arena?(hd(maps).match_type) -> try_arena(anchor, sorted, maps, opts)
      maps != [] and Rules.pvp?(hd(maps).match_type) -> try_pvp(anchor, sorted, maps, opts)
      true -> try_pve(anchor, sorted, opts)
    end
  end

  defp try_pve(%{solo_match?: true} = anchor, _sorted, opts) do
    Enum.find_value(map_order(anchor, opts), fn map ->
      if fits?(map, anchor.members), do: {:ok, map, [anchor], :solo}
    end)
  end

  defp try_pve(anchor, sorted, opts) do
    others = Enum.reject(sorted, &(&1.id == anchor.id or &1[:solo_match?] == true))

    Enum.find_value(map_order(anchor, opts), fn map ->
      if fits?(map, anchor.members) do
        {team, size} = build(map, anchor, others, opts)

        cond do
          size == map.team_size -> {:ok, map, team, :full}
          short_ok?(map, anchor, size, opts) -> {:ok, map, team, :short}
          true -> nil
        end
      end
    end)
  end

  # -- battlegrounds -----------------------------------------------------------------------------

  # Two teams: every request goes to the side of its faction (Dominion Red,
  # Exile Blue; Pvp.Rules), each side filled oldest first up to the team size
  # (the anchor first on its side). A match with both sides full starts; after
  # the PvP fill timeout one with at least `Pvp.Rules.min_per_side/0` on each
  # side starts, the larger side trimmed (newest requests first) to the
  # smaller. A "solo match" request means nothing here.
  defp try_pvp(anchor, sorted, maps, opts) do
    Enum.find_value(maps, fn map ->
      if fits?(map, anchor.members) do
        candidates = Enum.filter(sorted, &(map.id in &1.map_ids))
        anchor_side = pvp_side(anchor)

        {red, red_n} = pvp_fill(map, side(candidates, 0, anchor, anchor_side), opts)
        {blue, blue_n} = pvp_fill(map, side(candidates, 1, anchor, anchor_side), opts)

        timeout = BezgelorWorld.Pvp.Rules.fill_timeout_ms()
        minimum = min(BezgelorWorld.Pvp.Rules.min_per_side(), map.team_size)

        cond do
          red_n == map.team_size and blue_n == map.team_size ->
            {:ok, map, red ++ blue, :full}

          opts.now - anchor.queued_at >= timeout and red_n >= minimum and blue_n >= minimum ->
            n = min(red_n, blue_n)
            {:ok, map, trim(red, red_n, n) ++ trim(blue, blue_n, n), :short}

          true ->
            nil
        end
      end
    end)
  end

  # -- arenas ------------------------------------------------------------------------------------

  # Two teams of whole requests (a solo player or a group), not one per faction: the
  # client lets a solo player queue for an open arena (MatchMaker.lua) and the teams of a
  # match may be of either faction. The anchor builds the first team (the oldest requests
  # that fit, of one faction: `single_faction?`), the oldest remaining request seeds the
  # second. Both full: a match. After the fill timeout both teams with at least
  # `Pvp.Rules.arena_min_per_side/1` start, the larger trimmed to the smaller. The entries
  # come back marked with their side (`:arena_team`, 0 or 1).
  defp try_arena(anchor, sorted, maps, opts) do
    Enum.find_value(maps, fn map ->
      if fits?(map, anchor.members) do
        candidates = Enum.filter(sorted, &(map.id in &1.map_ids))
        others = Enum.reject(candidates, &(&1.id == anchor.id))
        {first, first_n} = build(map, anchor, others, opts)

        remaining = Enum.reject(candidates, fn e -> Enum.any?(first, &(&1.id == e.id)) end)
        {second, second_n} = arena_second(map, remaining, opts)

        timeout = BezgelorWorld.Pvp.Rules.fill_timeout_ms()
        minimum = BezgelorWorld.Pvp.Rules.arena_min_per_side(map.team_size)

        cond do
          first_n == map.team_size and second_n == map.team_size ->
            {:ok, map, mark(first, 0) ++ mark(second, 1), :full}

          opts.now - anchor.queued_at >= timeout ->
            # Short: the requests are shared out between the sides first (two solo players of one
            # faction both fit the first team: one goes over), then the larger side is trimmed.
            {first, first_n, second, second_n} = balance(map, first, first_n, second, second_n, opts)

            if first_n >= minimum and second_n >= minimum do
              n = min(first_n, second_n)
              {:ok, map, mark(trim(first, first_n, n), 0) ++ mark(trim(second, second_n, n), 1), :short}
            end

          true ->
            nil
        end
      end
    end)
  end

  # Move the newest request of the first side to the second while that evens the sides out and the
  # second side (one faction) takes it.
  defp balance(map, first, first_n, second, second_n, opts) do
    with [_, _ | _] <- first,
         last = List.last(first),
         size = length(last.members),
         true <- abs(first_n - second_n - 2 * size) < abs(first_n - second_n),
         true <- second_n + size <= map.team_size,
         true <- second == [] or compatible?(map, second, last, opts) do
      balance(map, Enum.drop(first, -1), first_n - size, second ++ [last], second_n + size, opts)
    else
      _ -> {first, first_n, second, second_n}
    end
  end

  defp arena_second(_map, [], _opts), do: {[], 0}
  defp arena_second(map, [seed | rest], opts), do: if(fits?(map, seed.members), do: build(map, seed, rest, opts), else: {[], 0})

  defp mark(team, side), do: Enum.map(team, &Map.put(&1, :arena_team, side))

  defp pvp_side(entry), do: BezgelorWorld.Pvp.Rules.faction_team_for_player(entry.faction)

  # The candidates of one side, the anchor first when it is on that side.
  defp side(candidates, team, anchor, anchor_side) do
    mine = Enum.filter(candidates, &(pvp_side(&1) == team))
    if team == anchor_side, do: [anchor | Enum.reject(mine, &(&1.id == anchor.id))], else: mine
  end

  defp pvp_fill(_map, [], _opts), do: {[], 0}
  defp pvp_fill(map, [first | rest], opts), do: build(map, first, rest, opts)

  # Drop the newest entries while the side stays at least `n` players.
  defp trim(team, size, n) when size > n do
    case List.last(team) do
      nil ->
        team

      last ->
        left = size - length(last.members)
        if left >= n and length(team) > 1, do: trim(Enum.drop(team, -1), left, n), else: team
    end
  end

  defp trim(team, _size, _n), do: team

  defp map_order(anchor, opts) do
    maps = for id <- anchor.map_ids, m = opts.map.(id), do: m
    shuffle = Map.get(opts, :shuffle, & &1)
    if anchor[:random?], do: shuffle.(maps), else: maps
  end

  # The anchor alone must fit the map.
  defp fits?(map, members), do: length(members) <= map.team_size

  defp build(map, anchor, others, opts) do
    Enum.reduce(others, {[anchor], length(anchor.members)}, fn e, {team, size} ->
      cond do
        size >= map.team_size -> {team, size}
        map.id not in e.map_ids -> {team, size}
        size + length(e.members) > map.team_size -> {team, size}
        not compatible?(map, team, e, opts) -> {team, size}
        true -> {team ++ [e], size + length(e.members)}
      end
    end)
  end

  defp short_ok?(map, anchor, size, opts) do
    timeout = Map.get(opts, :fill_timeout, Rules.fill_timeout_ms())

    is_integer(timeout) and opts.now - anchor.queued_at >= timeout and
      size >= Rules.min_team_size(map.match_type, map.team_size)
  end

  @doc "May request `e` join `team` (a list of entries) for `map`?"
  @spec compatible?(map(), [entry()], entry(), opts()) :: boolean()
  def compatible?(map, team, e, opts) do
    members = Enum.flat_map(team, & &1.members) ++ e.members

    same_faction?(team, e, map, opts) and not ignoring?(Enum.flat_map(team, & &1.members), e.members, opts) and
      teamable?(Enum.flat_map(team, & &1.members), e.members, opts) and
      roles_ok?(map, members) and rating_ok?(team, e, opts)
  end

  defp same_faction?(team, e, map, opts) do
    single? = Map.get(opts, :single_faction?, &Rules.single_faction?/1)
    not single?.(map.match_type) or Enum.all?(team, &(&1.faction == e.faction))
  end

  defp ignoring?(team_members, new_members, opts) do
    ignores? = Map.get(opts, :ignores?, fn _, _ -> false end)

    Enum.any?(team_members, fn a ->
      Enum.any?(new_members, fn b -> ignores?.(a.cid, b.cid) or ignores?.(b.cid, a.cid) end)
    end)
  end

  defp teamable?(team_members, new_members, opts) do
    may_team? = Map.get(opts, :may_team?, fn _, _ -> true end)
    Enum.all?(team_members, fn a -> Enum.all?(new_members, &may_team?.(a, &1)) end)
  end

  @doc "Can these members fill a team of the map (roles)? Always true where roles are not enforced."
  @spec roles_ok?(map(), [map()]) :: boolean()
  def roles_ok?(map, members) do
    not Rules.composition_enforced?(map.match_type) or
      Roles.feasible?(for m <- members, do: {m.cid, m.roles})
  end

  defp rating_ok?(team, e, opts) do
    case Map.get(opts, :rating_ok?) do
      nil -> true
      fun -> fun.(team, e)
    end
  end
end
