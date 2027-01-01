defmodule BezgelorWorld.LiveEvents do
  @moduledoc """
  Live events (holidays): which exist, and which are on (docs/design/live-events.md).

  An event is defined by `apps/bezgelor_data/priv/data/designed_live_events.json`: an id, the client's
  LiveEvent and PublicEvent rows, the worlds only it opens, its quest categories
  (`BezgelorWorld.Quest.LiveEventGivers`), the crowd that stands in the world all year but is there for the
  event (`crowd`), and its vendor and store tags (none read yet). Its
  open-world units are in `designed_live_event_spawns.json`, by event id, and the decoration the
  client itself holds in `designed_live_event_plugs.json` (`BezgelorWorld.LiveEvents.Plugs`).

  "Is event X on now?" is `active?/1`; everything of an event asks it. The answer has two layers:

    * the **scheduled** set: the events the configuration names (`config :bezgelor_world,
      :live_events`, `LIVE_EVENTS` in a release; none by default) and those the calendar of dates
      has on (`BezgelorWorld.LiveEvents.Calendar`, through `schedule/1`).
    * a **GM override** (`override/2`, `/c holiday <id> on|off|auto`): on or off whatever is
      scheduled, until the server restarts.

  A change takes effect at once: the open worlds put up or take down the event's units
  (`BezgelorWorld.Zone.LiveEventHooks`) and plugs (`BezgelorWorld.Zone.LiveEventPlugs`) and show or
  hide the standing givers of its quests and its crowd (`BezgelorWorld.Zone.VisibilityGates`), players are told
  (ServerPublicEventTriggerUiUpdates, which
  is also sent at login), and the instances of a closed event's worlds send their players back to
  where they came from.
  """

  require Logger

  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerPublicEventTriggerUiUpdates
  alias BezgelorWorld.{DesignedSpawns, Instances, WorldManager}
  alias BezgelorWorld.LiveEvents.{Plugs, SafeSpots}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @compile {:no_warn_undefined, [BezgelorProtocol.Connection]}

  @events_file "designed_live_events.json"
  @spawns_file "designed_live_event_spawns.json"
  @plugs_file "designed_live_event_plugs.json"
  @safe_spots_file "designed_live_event_safe_spots.json"
  @after_spots_file "designed_live_event_after_spots.json"

  @type id :: String.t()
  @type definition :: %{
          id: id(),
          name: String.t(),
          live_event_id: non_neg_integer(),
          public_event_ids: [non_neg_integer()],
          world_ids: [non_neg_integer()],
          vendor_tags: [String.t()],
          store_tags: [String.t()],
          quest_ids: [non_neg_integer()],
          quest_category_ids: [non_neg_integer()],
          crowd: [%{creature_ids: [non_neg_integer()], quest_ids: [non_neg_integer()]}]
        }
  @type override :: :on | :off | :auto

  # -- definitions ----------------------------------------------------------------------

  @doc "Every event the server knows."
  @spec definitions() :: [definition()]
  def definitions, do: data().events

  @doc "The event `id`, or nil."
  @spec get(id()) :: definition() | nil
  def get(id), do: Enum.find(definitions(), &(&1.id == id))

  # -- is it on -------------------------------------------------------------------------

  @doc "Is event `id` on now? False for an unknown id."
  @spec active?(id()) :: boolean()
  def active?(id) do
    case overrides()[id] do
      :on -> get(id) != nil
      :off -> false
      nil -> id in scheduled() and get(id) != nil
    end
  end

  @doc "The ids of the events that are on, in definition order."
  @spec active() :: [id()]
  def active, do: for(%{id: id} <- definitions(), active?(id), do: id)

  @doc """
  The PublicEvent ids of the events that are on: the ones every client is told
  (ServerPublicEventTriggerUiUpdates), and what a prerequisite of type PublicEvent (117) that names a
  live event asks for.
  """
  @spec public_event_ids() :: [non_neg_integer()]
  def public_event_ids,
    do: for(event <- definitions(), active?(event.id), id <- event.public_event_ids, do: id)

  @doc """
  Does one of our events carry the client's live event id `live_event_id`? Winterfest and the SuperMall
  both carry 14.
  """
  @spec known_live_event_id?(non_neg_integer()) :: boolean()
  def known_live_event_id?(live_event_id),
    do: Enum.any?(definitions(), &(&1.live_event_id == live_event_id))

  @doc """
  Is the client's live event `live_event_id` on now? It is on when an event of ours that carries that id is on.
  False for an id none of ours carries.
  """
  @spec live_event_active?(non_neg_integer()) :: boolean()
  def live_event_active?(live_event_id) do
    Enum.any?(definitions(), &(&1.live_event_id == live_event_id and active?(&1.id)))
  end

  @doc "The scheduled set: what the configuration names and what the calendar has on."
  @spec scheduled() :: [id()]
  def scheduled, do: Enum.uniq(env(:live_events) ++ env(:live_event_calendar_on))

  defp env(key), do: Application.get_env(:bezgelor_world, key, [])

  @doc "The GM overrides in force, `%{id => :on | :off}`."
  @spec overrides() :: %{id() => :on | :off}
  def overrides, do: Application.get_env(:bezgelor_world, :live_event_overrides, %{})

  @doc "May players be in `world_id`: false only for a world of events none of which is on."
  @spec world_open?(non_neg_integer()) :: boolean()
  def world_open?(world_id) do
    case Enum.filter(definitions(), &(world_id in &1.world_ids)) do
      [] -> true
      owners -> Enum.any?(owners, &active?(&1.id))
    end
  end

  # -- changes --------------------------------------------------------------------------

  @doc "Replace the calendar's part of the scheduled set (what it has on now)."
  @spec schedule([id()]) :: :ok
  def schedule(ids) when is_list(ids) do
    change(fn -> Application.put_env(:bezgelor_world, :live_event_calendar_on, ids) end)
  end

  @doc "Force event `id` on or off, or give it back to the schedule (`:auto`)."
  @spec override(id(), override()) :: :ok | {:error, :unknown_event}
  def override(id, mode) when mode in [:on, :off, :auto] do
    if get(id) do
      overrides =
        if mode == :auto,
          do: Map.delete(overrides(), id),
          else: Map.put(overrides(), id, mode)

      change(fn -> Application.put_env(:bezgelor_world, :live_event_overrides, overrides) end)
    else
      {:error, :unknown_event}
    end
  end

  defp change(fun) do
    before = active()
    fun.()
    now = active()

    for id <- now -- before, do: changed(get(id), true)
    for id <- before -- now, do: changed(get(id), false)
    :ok
  end

  defp changed(event, on?) do
    Logger.info("[LiveEvent] #{event.id} is now #{if on?, do: "on", else: "off"}")

    for session <- Map.values(WorldManager.list_sessions()) do
      send_updates(session.connection_pid, event, on?)
    end

    for {_world_id, _instance_id, pid} <- InstanceSupervisor.list_instances() do
      Instance.live_events_changed(pid)
    end

    unless on?, do: close(event)
  end

  # The instances of the event's worlds: everyone in them goes back where they came from.
  defp close(event) do
    for %{world_id: world_id, instance_id: instance_id} <- Instances.list(),
        world_id in event.world_ids,
        not world_open?(world_id) do
      Instances.force_reset({world_id, instance_id})
    end
  end

  # -- players --------------------------------------------------------------------------

  @doc "A character logged in: light the events that are on (ServerPublicEventTriggerUiUpdates)."
  @spec login(pid()) :: :ok
  def login(connection) when is_pid(connection) do
    for id <- active(), do: send_updates(connection, get(id), true)
    :ok
  end

  defp send_updates(connection, event, on?) when is_pid(connection) do
    for public_event_id <- event.public_event_ids do
      packet = %ServerPublicEventTriggerUiUpdates{event_id: public_event_id, start: on?}
      {:ok, writer} = ServerPublicEventTriggerUiUpdates.write(packet, PacketWriter.new())

      Connection.send_packet(
        connection,
        ServerPublicEventTriggerUiUpdates.opcode(),
        PacketWriter.to_binary(writer)
      )
    end
  end

  defp send_updates(_connection, _event, _on?), do: :ok

  # -- spawns ---------------------------------------------------------------------------

  @doc """
  The units of the events that are on in `world_id`, as spawn definitions
  (`BezgelorWorld.DesignedSpawns`), each marked `live_event: {event id, index}`; a unit in the way
  of a plug stands where the plug's row puts it, or not at all (`Plugs.place/2`).
  """
  @spec spawn_defs(non_neg_integer()) :: [map()]
  def spawn_defs(world_id), do: spawn_defs(world_id, active())

  @doc "Spawn definitions and plug placement for the same selection of live events."
  @spec spawn_defs(non_neg_integer(), [id()]) :: [map()]
  def spawn_defs(world_id, ids) do
    defs = for id <- ids, def <- get_in(data().spawns, [id, world_id]) || [], do: def
    Plugs.place(defs, plugs(world_id, ids))
  end

  @doc """
  Every spawn definition of event `id`, whether the event is on or not, flattened over its worlds
  (the units it puts up while it is on; `BezgelorWorld.Quest.LiveEventGivers`).
  """
  @spec event_spawn_defs(id()) :: [map()]
  def event_spawn_defs(id) do
    case Map.get(data().spawns, id) do
      nil -> []
      by_world -> for {_world_id, defs} <- by_world, definition <- defs, do: definition
    end
  end

  @doc """
  The plugs of the events that are on in `world_id` (`BezgelorWorld.LiveEvents.Plugs`), one per
  socket: where two events want the same one, the first in definition order has it.
  """
  @spec plugs(non_neg_integer()) :: [Plugs.row()]
  def plugs(world_id), do: plugs(world_id, active())

  defp plugs(world_id, ids) do
    rows = for id <- ids, row <- get_in(data().plugs, [id, world_id]) || [], do: row
    Enum.uniq_by(rows, & &1.socket_id)
  end

  @doc """
  The units of the world itself that the plugs of the events `ids` move in `world_id` (`world_units` of their rows,
  `Plugs.stand/2`).
  """
  @spec world_units(non_neg_integer(), [id()]) :: [Plugs.world_unit()]
  def world_units(world_id, ids),
    do: for(row <- plugs(world_id, ids), unit <- Map.get(row, :world_units, []), do: unit)

  @doc "The plugs any event has for `world_id` that are not there now: those of the sockets that `plugs/1` leaves bare."
  @spec plugs_down(non_neg_integer()) :: [Plugs.row()]
  def plugs_down(world_id) do
    case for {_id, worlds} <- data().plugs, row <- worlds[world_id] || [], do: row do
      [] ->
        []

      rows ->
        up = MapSet.new(plugs(world_id), & &1.socket_id)
        Enum.reject(rows, &(&1.socket_id in up))
    end
  end

  @doc "The places the plugs take up, and where who stands there goes (`BezgelorWorld.LiveEvents.SafeSpots`)."
  @spec safe_spots() :: SafeSpots.spots()
  def safe_spots, do: data().safe_spots

  @doc "The places that only the plugs make, and where who comes in or stands there without them goes."
  @spec after_spots() :: SafeSpots.spots()
  def after_spots, do: data().after_spots

  @doc "Say at boot what is on, and which scheduled ids no event has."
  @spec announce() :: :ok
  def announce do
    case scheduled() -- Enum.map(definitions(), & &1.id) do
      [] ->
        :ok

      unknown ->
        Logger.warning("[LiveEvent] LIVE_EVENTS names unknown events: #{inspect(unknown)}")
    end

    Logger.info("[LiveEvent] on: #{inspect(active())}")
  end

  # -- data -----------------------------------------------------------------------------

  defp data do
    case :persistent_term.get({__MODULE__, :data}, nil) do
      nil ->
        plugs = load_plugs()

        data = %{
          events: load_events(),
          spawns: load_spawns(),
          plugs: plugs,
          safe_spots: SafeSpots.parse(read(@safe_spots_file)),
          after_spots: load_after_spots(plugs)
        }

        :persistent_term.put({__MODULE__, :data}, data)
        data

      data ->
        data
    end
  end

  defp load_events do
    for e <- read(@events_file)["events"] || [] do
      %{
        id: e["id"],
        name: e["name"],
        live_event_id: e["live_event_id"],
        public_event_ids: e["public_event_ids"] || [],
        world_ids: e["world_ids"] || [],
        vendor_tags: e["vendor_tags"] || [],
        store_tags: e["store_tags"] || [],
        quest_ids: e["quest_ids"] || [],
        quest_category_ids: e["quest_category_ids"] || [],
        crowd: parse_crowd(e["id"], e["crowd"] || [])
      }
    end
  end

  @doc false
  # A row that is not right is left out, with a line in the log: its people then stand all year.
  def parse_crowd(event, rows) when is_list(rows) do
    Enum.flat_map(rows, fn row ->
      with %{"creature_ids" => [_ | _] = creatures, "quest_ids" => quests} when is_list(quests) <-
             row,
           true <- Enum.all?(creatures ++ quests, &is_integer/1) do
        [%{creature_ids: creatures, quest_ids: quests}]
      else
        _ ->
          Logger.error(
            "[LiveEvent] #{@events_file}: a crowd row of #{event} is not right, left out: #{inspect(row)}"
          )

          []
      end
    end)
  end

  def parse_crowd(event, rows) do
    Logger.error(
      "[LiveEvent] #{@events_file}: the crowd of #{event} is no list, left out: #{inspect(rows)}"
    )

    []
  end

  # %{event id => %{world id => [spawn definition]}}
  defp load_spawns do
    for {id, doc} <- read(@spawns_file)["events"] || %{}, into: %{} do
      indexed =
        doc
        |> DesignedSpawns.parse()
        |> Map.new(fn {world_id, defs} ->
          {world_id, Enum.with_index(defs, &Map.put(&1, :live_event, {id, &2}))}
        end)

      {id, indexed}
    end
  end

  # %{event id => %{world id => [plug row]}}
  defp load_plugs do
    {plugs, errors} = Plugs.parse(read(@plugs_file))
    for error <- errors, do: Logger.error("[LiveEvent] #{@plugs_file}: #{error}")
    plugs
  end

  # What does not fit the plugs moves nobody, and is said once.
  defp load_after_spots(plugs) do
    spots = SafeSpots.parse(read(@after_spots_file))
    rows = for {_id, worlds} <- plugs, {_world, rows} <- worlds, row <- rows, do: row

    for line <- SafeSpots.misfits(spots, rows),
        do: Logger.error("[LiveEvent] #{@after_spots_file}: #{line}")

    spots
  end

  defp read(file) do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> file)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      json
    else
      error ->
        Logger.warning("[LiveEvent] #{file} not read: #{inspect(error)}")
        %{}
    end
  end
end
