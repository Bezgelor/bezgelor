defmodule BezgelorWorld.LiveEvents.Plugs do
  @moduledoc """
  The decoration a live event puts on a capital as **plugs** (docs/design/live-events.md, "The city
  plugs").

  The client keeps a capital's holiday decoration outside the city's map: each district's props, and
  the ground they stand on, are a rectangle of a separate map (`Eastern51Plugs`, `Western22Plugs`),
  and a rectangle is a World row of type 4. The city has a socket (a WorldSocket row) of the same
  size for each. A plug entity (ServerEntityCreate, entity type 15) names a socket and a plug's
  World; the client then lays the one over the other, and takes it away with the entity. It is what
  puts a housing plug on a plot (`BezgelorWorld.Zone.HousingHooks`).

  The rows are `designed_live_event_plugs.json`: one per socket, each with its own `flags`, which say
  what the client takes from the plug:

  | Bit | The client takes |
  |---|---|
  | 1 | the ground's height |
  | 2 | the ground's textures |
  | 8 | the zone bounds |
  | 16 | the props (and hides the city's own props marked for it) |

  A row may carry `units`: units of the event's own rows (`designed_live_event_spawns.json`) that the
  plug's props or ground get in the way of, each named by its creature and its place there, with the
  place it has while the plug is there (`to`) or `gone`. They belong to the plug: without its row the
  units stand where their own rows say (`place/2`).

  It may carry `world_units` too: units of the world itself, which stand there all year, each with the place it has in the
  world's data (`at`) and the one it has while the plug is there (`to`, with a `rotation` if it faces another way then).
  The city's floor and the plug's are not the same one (`stand/2`, `BezgelorWorld.Zone.LiveEventHooks`).

  A row that misses a value is an error, never a default: `parse/1` leaves it out and says so, and
  the data test refuses the file.

  This module is the rows, the packets and what the map entry sends; which player has which plugs
  while in the zone is `BezgelorWorld.Zone.LiveEventPlugs`.
  """

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityDestroy}
  alias BezgelorWorld.LiveEvents

  # Above every object the zones number from 1, below the housing plugs (0x0F00_0000).
  @guid_base 0x0E00_0000

  # A player this near a plug's rectangle gets the world's plugs. The client draws at most 1,024 m
  # (its lod.viewDistance option: 256 to 1,024, 640 at first), and the rest is time to load them.
  @near 1_536.0

  @type row :: %{
          world_id: pos_integer(),
          socket_id: pos_integer(),
          plug_id: pos_integer(),
          flags: 1..63,
          area: {number(), number(), number(), number()},
          units: [unit()],
          world_units: [world_unit()]
        }
  @type unit :: %{creature_id: pos_integer(), at: [number()], to: [number()] | :gone}
  @type world_unit :: %{
          creature_id: pos_integer(),
          at: [number()],
          to: [float()],
          rotation: [float()] | nil
        }
  @type packet :: {atom(), binary()}

  # -- the data -------------------------------------------------------------------------

  @doc """
  The rows of the decoded file, `{%{event id => %{world id => [row]}}, [what is wrong]}`. A row that
  is not whole is in the second part only.
  """
  @spec parse(map()) :: {%{String.t() => %{pos_integer() => [row()]}}, [String.t()]}
  def parse(json) do
    {rows, errors} =
      for {event, doc} <- json["events"] || %{}, entry <- doc["plugs"] || [], reduce: {[], []} do
        {rows, errors} ->
          case row(entry) do
            {:ok, row} -> {[{event, row} | rows], errors}
            {:error, why} -> {rows, ["#{event}: #{inspect(entry)}: #{why}" | errors]}
          end
      end

    rows = Enum.reverse(rows)

    twice =
      for {{event, socket}, [_, _ | _]} <- Enum.group_by(rows, fn {e, r} -> {e, r.socket_id} end),
          do: "#{event}: socket #{socket} is there twice"

    by_event =
      rows
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {event, rows} -> {event, Enum.group_by(rows, & &1.world_id)} end)

    {by_event, Enum.reverse(errors) ++ twice}
  end

  # The widths are ServerEntityCreate's: socket 14 bits, plug 15, flags 6.
  defp row(entry) do
    with {:ok, world_id} <- number(entry, "world_id", 0x7FFF),
         {:ok, socket_id} <- number(entry, "socket_id", 0x3FFF),
         {:ok, plug_id} <- number(entry, "plug_id", 0x7FFF),
         {:ok, flags} <- number(entry, "flags", 63),
         {:ok, area} <- area(entry["area"]),
         {:ok, units} <- units(entry["units"] || [], &unit/1),
         {:ok, world_units} <- units(entry["world_units"] || [], &world_unit/1) do
      {:ok,
       %{
         world_id: world_id,
         socket_id: socket_id,
         plug_id: plug_id,
         flags: flags,
         area: area,
         units: units,
         world_units: world_units
       }}
    end
  end

  defp number(entry, key, max) do
    case entry[key] do
      n when is_integer(n) and n >= 1 and n <= max -> {:ok, n}
      other -> {:error, "#{key} is #{inspect(other)}, not a number from 1 to #{max}"}
    end
  end

  defp area([x0, z0, x1, z1])
       when is_number(x0) and is_number(z0) and is_number(x1) and is_number(z1) and x0 < x1 and
              z0 < z1,
       do: {:ok, {x0, z0, x1, z1}}

  defp area(other), do: {:error, "area is #{inspect(other)}, not [x0, z0, x1, z1]"}

  defp units(entries, read) do
    units = Enum.map(entries, read)

    case Enum.find(units, &is_binary/1) do
      nil -> {:ok, units}
      why -> {:error, why}
    end
  end

  defp unit(%{"creature_id" => id, "at" => [_, _, _] = at} = entry) when is_integer(id) do
    case entry do
      %{"to" => [_, _, _] = to} when not is_map_key(entry, "gone") ->
        %{creature_id: id, at: at, to: to}

      %{"gone" => true} when not is_map_key(entry, "to") ->
        %{creature_id: id, at: at, to: :gone}

      _ ->
        "unit #{id} needs either `to` or `gone`"
    end
  end

  defp unit(entry), do: "unit #{inspect(entry)} needs a creature_id and its place, `at`"

  defp world_unit(%{"creature_id" => id, "at" => at, "to" => to} = entry) when is_integer(id) do
    rotation = entry["rotation"]

    if three?(at) and three?(to) and (rotation == nil or three?(rotation)),
      do: %{creature_id: id, at: at, to: floats(to), rotation: rotation && floats(rotation)},
      else: "world unit #{inspect(entry)} needs three numbers for each of its places"
  end

  defp world_unit(entry), do: "world unit #{inspect(entry)} needs a creature_id, `at` and `to`"

  defp three?([x, y, z]), do: is_number(x) and is_number(y) and is_number(z)
  defp three?(_), do: false

  defp floats(numbers), do: Enum.map(numbers, &(&1 * 1.0))

  # -- the units in the way ---------------------------------------------------------------

  # A unit is named by its creature and its place, to 5 cm as in designed_spawn_moves.json.
  @same_place 0.05

  @doc "The event's spawn definitions `defs` as they stand with the plugs `rows` there."
  @spec place([map()], [row()]) :: [map()]
  def place(defs, rows) do
    case Enum.flat_map(rows, & &1.units) do
      [] -> defs
      units -> Enum.flat_map(defs, &placed(&1, Enum.find(units, fn u -> unit?(u, &1) end)))
    end
  end

  defp placed(def, nil), do: [def]
  defp placed(_def, %{to: :gone}), do: []
  defp placed(def, %{to: to}), do: [%{def | position: to}]

  @doc "Is `unit` of a plug's row the spawn definition `def`?"
  @spec unit?(unit(), map()) :: boolean()
  def unit?(%{creature_id: id, at: at}, %{creature_id: id, position: position}) do
    at |> Enum.zip(position) |> Enum.all?(fn {a, b} -> abs(a - b) <= @same_place end)
  end

  def unit?(_unit, _def), do: false

  @doc """
  The spawn definition of a unit of the world as it stands with the `world_units` there: at its `to`, and with none that
  names it at its own place again, which it keeps as `:own_place` meanwhile.
  """
  @spec stand(map(), [world_unit()]) :: map()
  def stand(spawn_def, units) do
    own = spawn_def[:own_place] || Map.take(spawn_def, [:position, :rotation])
    bare = spawn_def |> Map.drop([:own_place, :rotation]) |> Map.merge(own)

    case Enum.find(units, &unit?(&1, bare)) do
      nil -> bare
      unit -> bare |> Map.merge(%{position: unit.to, own_place: own}) |> turn(unit.rotation)
    end
  end

  defp turn(spawn_def, nil), do: spawn_def
  defp turn(spawn_def, rotation), do: Map.put(spawn_def, :rotation, rotation)

  # -- who gets them --------------------------------------------------------------------

  @doc """
  The plugs a player who holds `held` should hold at `position` in a world with the plugs `rows`: all
  of them from the moment one is near. Who has them keeps them wherever it goes in that world, so
  nobody loses and loads them again on the way.
  """
  @spec wanted([row()], [row()], {number(), number(), number()}) :: [row()]
  def wanted([], _held, _position), do: []
  def wanted(rows, [_ | _], _position), do: rows

  def wanted(rows, [], position),
    do: if(Enum.any?(rows, &near?(&1, position)), do: rows, else: [])

  defp near?(%{area: {x0, z0, x1, z1}}, {x, _y, z}) do
    dx = max(max(x0 - x, x - x1), 0.0)
    dz = max(max(z0 - z, z - z1), 0.0)
    dx * dx + dz * dz <= @near * @near
  end

  @doc "Is `position` in the plug's rectangle, at whatever height?"
  @spec on?(row(), {number(), number(), number()}) :: boolean()
  def on?(%{area: {x0, z0, x1, z1}}, {x, _y, z}), do: x >= x0 and x <= x1 and z >= z0 and z <= z1

  @doc "The packets that take a client from `held` to `wanted`: what goes, then what comes."
  @spec change([row()], [row()]) :: [packet()]
  def change(held, wanted),
    do: Enum.map(held -- wanted, &destroy/1) ++ Enum.map(wanted -- held, &create/1)

  @doc """
  The plugs for a player added to a map at `spawn` (`BezgelorProtocol.MapEntry`), and the rows sent.
  They go with the map entry, as a residence's do, so the ground is there when the player is: the
  client drops every unit on ServerChangeWorld, and with it every plug, so nothing is held before.
  """
  @spec map_entry(map()) :: {[packet()], [row()]}
  def map_entry(%{world_id: world_id, position: position} = spawn) do
    if (Map.get(spawn, :instance_id) || 1) == 1 do
      rows = wanted(LiveEvents.plugs(world_id), [], position)
      {change([], rows), rows}
    else
      {[], []}
    end
  end

  # -- packets --------------------------------------------------------------------------

  @doc "The plug entity's unit id: one per socket, the same for every player."
  @spec guid(pos_integer()) :: pos_integer()
  def guid(socket_id), do: EntityId.build(:object, @guid_base + socket_id)

  defp create(row) do
    encode(%ServerEntityCreate{
      guid: guid(row.socket_id),
      entity_type: ServerEntityCreate.plug_type(),
      socket_id: row.socket_id,
      plug_id: row.plug_id,
      plug_flags: row.flags,
      faction1: 0,
      faction2: 0
    })
  end

  defp destroy(row), do: encode(%ServerEntityDestroy{guid: guid(row.socket_id)})

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    {module.opcode(), PacketWriter.to_binary(writer)}
  end
end
