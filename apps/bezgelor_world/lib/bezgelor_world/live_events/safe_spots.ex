defmodule BezgelorWorld.LiveEvents.SafeSpots do
  @moduledoc """
  Where a player goes who would stand inside a live event's decoration (docs/design/live-events.md, "The
  city plugs"). A plug (`BezgelorWorld.LiveEvents.Plugs`) puts solid things, snow beds above all, where the
  plain city has walkable floor, and with flag 1 other ground; and it walls in places that stay free
  themselves. Who logged out on such a place, or stands there when the event begins, would be shut in.

  `designed_live_event_safe_spots.json` lists those places per socket, with the nearest free place for each:

      "1968": {"flags": 62, "targets": [[x, y, z]], "places": [[iz, ix0, ix1, y_lo, y_hi, target]]}

  A place is a run of cells of `cell` metres along x (`ix0..ix1`, in the row `iz` of cells) between two
  heights; `target` is an index into `targets`. The list alone decides: whoever is on a listed place is
  moved, whatever is there, and a place that is not listed moves nobody. A list counts
  only while its socket's plug is there with the flags the list was worked out for.

  - A login, and a teleport or the way out of an instance into the city: `arrival/1`
    (`BezgelorWorld.Instances`). A GM's teleport goes where it says.
  - Standing there when the plugs come up: `find/2` (`BezgelorWorld.Zone.LiveEventPlugs`).

  `designed_live_event_after_spots.json`, a list of the same form with its own size of cells, is the other way round:
  the places of the decoration that are none in the plain city, on the plug's own ground, on a prop of its, or
  inside a prop of the city that the plug hides, each with the nearest place on the city's floor. It counts while its
  plug is **not** there, so it needs nothing remembered: who logged out up there comes in on the city's floor
  after the event, also after a restart (`arrival/1`), and who stands there as the plug goes is taken there
  (`BezgelorWorld.Zone.LiveEventPlugs`). In the plain city there is hardly anywhere to stand on one of its places: 5 m2
  of the main walk, at edges; the one near (-3547, -860, -1086) leads 28 m across and 21 m down. Each socket of it names
  the plug it was made for (`plug_id`), and counts for that plug with those flags alone (`misfits/2`).
  """

  require Logger

  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.LiveEvents.Plugs

  @type position :: {number(), number(), number()}
  @type spots :: %{
          cell: number(),
          sockets: %{
            pos_integer() => %{
              flags: 1..63,
              plug_id: pos_integer() | nil,
              places: %{integer() => [{integer(), integer(), number(), number(), position()}]}
            }
          }
        }

  # A run of cells in the file is a stretch of one district; a longer one is a wrong number.
  @longest_run 1_000

  @doc """
  The decoded file, by socket and row of cells: its runs, `{ix0, ix1, low, high, spot}`. What is wrong in it is left out, and the log says so, a line for each:
  a place, a socket, or the whole list where its cells have no size. The rest counts.
  """
  @spec parse(term()) :: spots()
  def parse(json) when json == %{}, do: %{cell: 2, sockets: %{}}

  def parse(%{"cell" => cell, "sockets" => %{} = sockets}) when is_number(cell) and cell > 0 do
    whole =
      for {id, entry} <- sockets, {socket, spots} <- List.wrap(socket(id, entry)), into: %{} do
        {socket, spots}
      end

    %{cell: cell, sockets: whole}
  end

  def parse(_json) do
    refuse("the list has no size of its cells, or no sockets: nobody is moved")
    %{cell: 2, sockets: %{}}
  end

  defp socket(id, %{"flags" => flags, "targets" => targets, "places" => places} = entry)
       when flags in 1..63 and is_list(targets) and is_list(places) do
    case Integer.parse(id) do
      {socket, ""} ->
        targets = List.to_tuple(targets)

        runs = Enum.flat_map(places, &run(id, &1, targets))
        places = Enum.group_by(runs, &elem(&1, 0), &elem(&1, 1))
        {socket, %{flags: flags, plug_id: entry["plug_id"], places: places}}

      _ ->
        refuse("socket #{inspect(id)} is no number: left out")
    end
  end

  defp socket(id, _entry),
    do: refuse("socket #{id} needs flags from 1 to 63, targets and places: left out")

  defp run(id, place, targets) do
    with [iz, ix0, ix1, low, high, target]
         when is_integer(iz) and is_integer(ix0) and is_integer(ix1) and
                (ix1 - ix0) in 0..@longest_run and
                is_number(low) and is_number(high) and low < high and
                is_integer(target) and target >= 0 and target < tuple_size(targets) <- place,
         [x, y, z] when is_number(x) and is_number(y) and is_number(z) <- elem(targets, target) do
      [{iz, {ix0, ix1, low, high, {x, y, z}}}]
    else
      _ ->
        refuse(
          "socket #{id}: the place #{inspect(place, limit: 10, width: :infinity)} is not [iz, ix0, ix1, low, high, target] " <>
            "with a whole target: left out"
        )

        []
    end
  end

  defp refuse(why) do
    Logger.error("[LiveEvent] safe spots: #{why}")
    nil
  end

  @doc "The free place for a player at `position` once the plugs `rows` are there; nil where it can stay."
  @spec find([Plugs.row()], position()) :: position() | nil
  def find(rows, position), do: listed(LiveEvents.safe_spots(), rows, position)

  @doc "The place on the city's floor for a player at `position` where the plugs `rows` are not there; nil where it can stay."
  @spec after_plugs([Plugs.row()], position()) :: position() | nil
  def after_plugs(rows, position), do: listed(LiveEvents.after_spots(), rows, position)

  defp listed(_spots, [], _position), do: nil

  defp listed(%{cell: size, sockets: sockets}, rows, {x, y, z}) do
    {ix, iz} = {floor(x / size), floor(z / size)}

    Enum.find_value(rows, fn row ->
      with %{places: %{^iz => runs}} = entry <- sockets[row.socket_id],
           true <- made_for?(entry, row) do
        Enum.find_value(runs, fn {ix0, ix1, low, high, spot} ->
          if ix >= ix0 and ix <= ix1 and y >= low and y <= high, do: spot
        end)
      else
        _ -> nil
      end
    end)
  end

  defp made_for?(%{flags: flags, plug_id: plug}, row),
    do: flags == row.flags and plug in [nil, row.plug_id]

  @doc """
  What of the places the plugs leave behind (`spots`) does not fit the plugs `rows`, in words, one for each socket: a plug
  without its places, or places of a plug that is not there. Neither moves anybody.
  """
  @spec misfits(spots(), [Plugs.row()]) :: [String.t()]
  def misfits(%{sockets: sockets}, rows) do
    without =
      for row <- rows,
          entry = sockets[row.socket_id] || %{flags: nil, plug_id: nil},
          not made_for?(entry, row) do
        "socket #{row.socket_id} has plug #{row.plug_id} with flags #{row.flags}, and the places after a plug are for " <>
          "plug #{inspect(entry.plug_id)} with flags #{inspect(entry.flags)}: who is on it as it goes is left there"
      end

    named = MapSet.new(rows, & &1.socket_id)

    without ++
      for {socket, _} <- sockets, socket not in named do
        "socket #{socket} has places after a plug, and no plug: nobody is moved off them"
      end
  end

  @doc """
  The `location` of somebody arriving in an open world: off a place its live events' plugs take up, and off one that
  only a plug makes while that plug is not there.
  """
  @spec arrival(map()) :: map()
  def arrival(%{source: :gm} = location), do: location

  def arrival(%{world_id: world_id, position: {_, _, _} = position} = location) do
    if (Map.get(location, :instance_id) || 1) == 1 do
      spot =
        find(LiveEvents.plugs(world_id), position) ||
          after_plugs(LiveEvents.plugs_down(world_id), position)

      if spot, do: %{location | position: spot}, else: location
    else
      location
    end
  end

  def arrival(location), do: location
end
