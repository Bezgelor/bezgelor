defmodule BezgelorWorld.Zone.PlayerViews do
  @moduledoc """
  Which players of a zone instance have which other players, and the switch for it.

  Players used to be created for each other zone-wide: every packet about one player (its movement, its
  spells, its health) went to every player in the zone, P x P packets a second. With a view range set, a player
  is created for another that comes within `view` metres and destroyed for it beyond `forget` metres (a margin
  past `view`, so a pair at the edge does not flicker), and what is about one player goes to the players who
  have it: the same shape as the creature view (`BezgelorProtocol.CreatureView`, 200 m and 220 m).

    * **On** (`config :bezgelor_world, :player_view, range: 200.0`, the default from 1.2.1; env
      `PLAYER_VIEW_RANGE`): the view range in metres. `forget:` (env `PLAYER_FORGET_RANGE`) is the distance
      at which a seen player is let go; it is `range + 20` unless set, and never under `range`.
    * **Off** (`range: 0.0`, or no `:player_view` config at all): the whole zone, as 1.2.0 did.

  The links are kept in the zone's state (`state.player_views`, guid => the guids it has), always in pairs:
  a has b when b has a. The zone brings them up to date once a second and when a
  player enters or leaves, so a teleport or a taxi flight is caught without a hook of its own. This module
  holds the settings and the pure parts; the zone (`Zone.Instance`) sends the packets.
  """

  @type guid :: non_neg_integer()
  @type position :: {number(), number(), number()}
  @type views :: %{guid() => MapSet.t(guid())}

  @doc """
  The ranges, `%{view: m, forget: m}`, or nil when the view range is off. Read from the config on each call
  (it is a few map reads), so a test or the console can change it.
  """
  @spec settings() :: %{view: float(), forget: float()} | nil
  def settings do
    config = Application.get_env(:bezgelor_world, :player_view, [])

    case Keyword.get(config, :range, 0.0) do
      view when is_number(view) and view > 0 ->
        forget = Keyword.get(config, :forget)
        forget = if is_number(forget), do: forget, else: view + 20.0
        %{view: view / 1, forget: max(forget, view) / 1}

      _ ->
        nil
    end
  end

  @doc """
  Build a reusable planner for one zone refresh. Only nearby cells can supply new
  links. Old links still use the complete snapshot, including after a teleport.
  """
  @spec planner(%{guid() => position()}, number(), number()) ::
          (guid(), MapSet.t(guid()) -> {[guid()], [guid()]})
  def planner(positions, view, forget) do
    # For small, flat maps the direct scan avoids the cost of building and querying cells.
    if map_size(positions) <= 32 or view <= 0 do
      &plan(positions, &1, &2, view, forget)
    else
      # A cell wider than the range keeps a point on the inclusive boundary
      # in the same or an adjacent cell even with floating point rounding.
      width = ceil(view) + 1
      cells = Enum.group_by(positions, fn {_, at} -> cell(at, width) end)
      &changes(positions, &1, &2, view, forget, {cells, width})
    end
  end

  defp cell({x, _, z}, width), do: {floor(x / width), floor(z / width)}

  defp candidates({cells, width}, here, _positions) do
    {x, z} = cell(here, width)

    for dx <- -1..1, dz <- -1..1, players = cells[{x + dx, z + dz}], do: players
  end

  defp candidates(nil, _here, positions), do: [positions]

  @doc """
  What changes for `subject`: `{entering, leaving}`, the guids of the players that come into its view (within
  `view`, not seen yet) and those that go out of it (seen, beyond `forget` or gone from the zone).
  `positions` is guid => position for every player of the zone, `seen` the guids `subject` has now.
  """
  @spec plan(%{guid() => position()}, guid(), MapSet.t(guid()), number(), number()) ::
          {[guid()], [guid()]}
  def plan(positions, subject, seen, view, forget) do
    changes(positions, subject, seen, view, forget, nil)
  end

  defp changes(positions, subject, seen, view, forget, index) do
    case Map.fetch(positions, subject) do
      {:ok, here} ->
        entering =
          for players <- candidates(index, here, positions),
              {guid, there} <- players,
              guid != subject,
              not MapSet.member?(seen, guid),
              distance(here, there) <= view,
              do: guid

        leaving = for guid <- seen, out_of_view?(positions, here, guid, forget), do: guid

        {Enum.sort(entering), Enum.sort(leaving)}

      :error ->
        {[], seen |> MapSet.to_list() |> Enum.sort()}
    end
  end

  defp out_of_view?(positions, here, guid, forget) do
    case Map.fetch(positions, guid) do
      {:ok, there} -> distance(here, there) > forget
      :error -> true
    end
  end

  @doc "The guids `guid` has (the players that see it are the same ones: links come in pairs)."
  @spec seen(views(), guid()) :: MapSet.t(guid())
  def seen(views, guid), do: Map.get(views, guid, MapSet.new())

  @doc "Link a pair: each has the other."
  @spec link(views(), guid(), guid()) :: views()
  def link(views, a, b) do
    views
    |> Map.update(a, MapSet.new([b]), &MapSet.put(&1, b))
    |> Map.update(b, MapSet.new([a]), &MapSet.put(&1, a))
  end

  @doc "Unlink a pair."
  @spec unlink(views(), guid(), guid()) :: views()
  def unlink(views, a, b), do: views |> drop_one(a, b) |> drop_one(b, a)

  @doc "A player is gone: every link of it goes. Returns the views and the guids that had it."
  @spec drop(views(), guid()) :: {views(), [guid()]}
  def drop(views, guid) do
    others = seen(views, guid)
    views = Enum.reduce(others, Map.delete(views, guid), &drop_one(&2, &1, guid))
    {views, MapSet.to_list(others)}
  end

  defp drop_one(views, from, guid) do
    case Map.get(views, from) do
      nil ->
        views

      set ->
        set = MapSet.delete(set, guid)
        if MapSet.size(set) == 0, do: Map.delete(views, from), else: Map.put(views, from, set)
    end
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}) do
    dx = x1 - x2
    dy = y1 - y2
    dz = z1 - z2
    :math.sqrt(dx * dx + dy * dy + dz * dz)
  end
end
