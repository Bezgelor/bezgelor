defmodule BezgelorWorld.Zone.LiveEventPlugs do
  @moduledoc """
  Which player of an open world has the live events' plugs (`BezgelorWorld.LiveEvents.Plugs`): the
  zone keeps, per player, the rows its client was sent (`player_info[:live_plugs]`) and sends only
  what changes.

  - `entered/2`: a player came in. Its map entry sent the plugs already (`character[:live_plugs]`);
    an event that began or ended while it was loading is made up for here.
  - `sync/1`: an event began or ended (`:live_events_changed`), and once a second, which is when a
    player who comes near on foot, on a mount or by taxi gets them.

  A zone's script can lay a plug of its own (`put/2`, a script's `{:plug, row}`), and take it away (`take/2`,
  `{:unplug, socket_id}`), in an instance too: the camp of a public event, built while the event runs (Pikefall
  Expedition), the buildings of `BezgelorWorld.Scripts.ModelSkyplot`. A plug put on a
  socket that has one takes its place, and a player who comes near later gets the one that lies there then.

  Who stands on a place the plug fills or walls in as it comes is taken to the nearest free place first
  (`BezgelorWorld.LiveEvents.SafeSpots`); one who is dead then, once it lives again there. Who stands on a listed
  place of a plug's own ground or props when it goes is taken to the city's floor the same way: a client can leave its
  player hanging in the air where the ground was. A fall meanwhile costs no health. Nobody else is moved.

  A script's plug has no such list. Its row can name the rectangle of its own floors, with nothing but bare ground
  below them (`floors`): who still stands there a second after it went, above that ground, is set down on it (`hanging/2`). Seen on a prop of Pikefall's camp: the
  client leaves the player in the air there. One who comes in up there later falls by itself.
  """

  require Logger

  alias BezgelorProtocol.Connection
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.LiveEvents.{Plugs, SafeSpots}
  alias BezgelorWorld.Zone.FallDamage

  # A move that was refused (another teleport was on its way) is asked for again after this.
  @again_ms 3_000

  # Who hangs where a script's plug went is set down after this, from more than a step above the ground (metres).
  @hang_ms 900
  @step 0.5

  @doc "Player `guid` came into the zone."
  @spec entered(map(), non_neg_integer()) :: map()
  def entered(%{instance_id: 1} = state, guid) do
    held = Map.get(state.player_info[guid].character, :live_plugs) || []
    state = hold(state, guid, held)
    settle(state, guid, groups(state))
  end

  # An instance has no live event's plugs (`Plugs.map_entry/1`), only its scripts'.
  def entered(%{script_plugs: _} = state, guid),
    do: state |> hold(guid, []) |> settle(guid, groups(state))

  def entered(state, _guid), do: state

  @doc "Every player of the zone as the events want it now."
  @spec sync(map()) :: map()
  def sync(%{instance_id: 1} = state), do: settle_all(state)
  def sync(%{script_plugs: _} = state), do: settle_all(state)
  def sync(state), do: state

  defp settle_all(state) do
    groups = groups(state)
    Enum.reduce(Map.keys(state.player_info), state, &settle(&2, &1, groups))
  end

  @doc "A script lays the plug `row` (`Plugs.row()` without units) on its socket, in place of one that lies there."
  @spec put(map(), map()) :: map()
  def put(state, %{socket_id: socket, plug_id: _, flags: _, area: {_, _, _, _}} = row) do
    row = Map.merge(row, %{world_id: state.zone_id, units: [], script: true})
    state |> Map.put(:script_plugs, Map.put(script_plugs(state), socket, row)) |> sync()
  end

  @doc "The script's plug on `socket_id` goes."
  @spec take(map(), pos_integer()) :: map()
  def take(state, socket_id),
    do: state |> Map.put(:script_plugs, Map.delete(script_plugs(state), socket_id)) |> sync()

  defp script_plugs(state), do: Map.get(state, :script_plugs) || %{}

  # The live events' plugs, and the scripts': each group comes when one of its own is near.
  defp groups(state) do
    live = if state.instance_id == 1, do: LiveEvents.plugs(state.zone_id), else: []
    {live, Map.values(script_plugs(state))}
  end

  defp wanted({live, script}, held, position) do
    {held_script, held_live} = Enum.split_with(held, &Map.has_key?(&1, :script))
    Plugs.wanted(live, held_live, position) ++ Plugs.wanted(script, held_script, position)
  end

  defp settle(state, guid, groups) do
    info = state.player_info[guid]
    held = Map.get(info, :live_plugs, [])

    wanted =
      case state.entities do
        %{^guid => %{position: position}} -> wanted(groups, held, position)
        _ -> held
      end

    if wanted == held do
      state |> make_way(guid, held) |> come_down(guid, held)
    else
      # Off the place before it fills.
      state = state |> stands_in_the_way(guid, wanted -- held) |> make_way(guid, wanted)

      for {opcode, payload} <- Plugs.change(held, wanted),
          do: Connection.send_packet(info.connection, opcode, payload)

      state |> ground_goes(guid, held -- wanted) |> hold(guid, wanted) |> come_down(guid, wanted)
    end
  end

  # A plug's own ground (flag 1) goes with it, from under who stands in its rectangle, and its props from under who stands
  # on one: up to 19 m of fall that no player chose. It costs nothing (`BezgelorWorld.Zone.FallDamage`). Anywhere else a
  # fall is the player's own. Who is on a place that only the plug makes, by the list, has a move due then
  # (`info[:off_the_ground]`: the row, and when it was last asked for); on a floor of the city nobody has. A taxi's rider
  # stands on nothing: it is set down on the city's floor.
  defp ground_goes(state, guid, going) do
    with nil <- state.player_info[guid][:taxi],
         %{^guid => %{position: position}} <- state.entities do
      case Enum.find(going, &SafeSpots.after_plugs([&1], position)) do
        nil ->
          script = Enum.find(going, &(Map.has_key?(&1, :script) and hanging(&1, position) != nil))

          cond do
            # Looked at again a second from now: who jumped, or walks off, comes down without help.
            script ->
              row = Map.put(script, :left_at, position)

              state
              |> FallDamage.exempt(guid)
              |> due(guid, :off_the_ground, {row, now() - @again_ms + @hang_ms})

            Enum.any?(going, &own_ground?(&1, position)) ->
              FallDamage.exempt(state, guid)

            true ->
              state
          end

        row ->
          state |> FallDamage.exempt(guid) |> due(guid, :off_the_ground, {row, nil})
      end
    else
      _ -> state
    end
  end

  defp own_ground?(row, position), do: rem(row.flags, 2) == 1 and Plugs.on?(row, position)

  # The ground of the world under a place on the floors of the script's plug `row` that is well above it, or nil (none known, none so far
  # down). A plug's lowest props are a step high.
  defp hanging(%{world_id: world, floors: floors}, {x, y, z} = position) do
    with true <- Plugs.on?(%{area: floors}, position),
         ground when is_number(ground) and y - ground > @step <-
           BezgelorData.Terrain.height_at(world, x, z) do
      {x, ground, z}
    else
      _ -> nil
    end
  end

  defp hanging(_row, _position), do: nil

  # That move, for as long as the player is on such a place: not once the plug is back, nor when it is elsewhere by
  # itself. The dead wait, as in `make_way/3`.
  defp come_down(state, guid, rows) do
    case state.player_info[guid] do
      %{off_the_ground: {row, asked_at}} = info ->
        case floor_under(state, guid, row, rows) do
          nil ->
            drop_due(state, guid, info, :off_the_ground)

          spot ->
            if free?(state, guid, info) and (asked_at == nil or now() - asked_at >= @again_ms),
              do:
                state
                |> move(guid, info, spot, "its plug's ground went")
                |> due(guid, :off_the_ground, {row, now()}),
              else: state
        end

      _nothing_due ->
        state
    end
  end

  # The city's floor for a player on a place of the plug `row`, while that plug is not among the `rows` it has.
  defp floor_under(state, guid, row, rows) do
    with %{^guid => %{position: position}} <- state.entities,
         false <- Enum.any?(rows, &(&1.socket_id == row.socket_id)) do
      case row do
        %{left_at: ^position} -> hanging(row, position)
        %{left_at: _} -> nil
        _ -> SafeSpots.after_plugs([row], position)
      end
    else
      _ -> nil
    end
  end

  # Looked at once, as the plugs `coming` come: who is on one of their places then has a move due
  # (`info[:off_the_plug]`: when it was last asked for).
  defp stands_in_the_way(state, guid, coming) do
    if spot(state, guid, coming), do: due(state, guid, :off_the_plug, nil), else: state
  end

  # The move, while the player still stands there. The dead and the riders of a taxi cannot be teleported
  # (`BezgelorProtocol.Teleport`): they are looked at again each second until they can, or are elsewhere.
  defp make_way(state, guid, rows) do
    info = state.player_info[guid]

    with %{off_the_plug: asked_at} <- info,
         {_, _, _} = spot <- spot(state, guid, rows) do
      if free?(state, guid, info) and (asked_at == nil or now() - asked_at >= @again_ms),
        do:
          state
          |> move(guid, info, spot, "a plug takes that place up")
          |> due(guid, :off_the_plug, now()),
        else: state
    else
      nil -> drop_due(state, guid, info, :off_the_plug)
      _nothing_due -> state
    end
  end

  # The full world change, also for the living: the way every login and every arrival from another map takes. The
  # in-place move (`BezgelorProtocol.Teleport.in_world?/2`) crashed the real client right after a wake
  # (`BezgelorWorld.Zone.DeathHooks`), and this one can go out right after a wake or a loading screen.
  defp move(state, guid, info, spot, why) do
    entity = state.entities[guid]
    Logger.info("[LiveEvent] #{guid} moved off #{inspect(entity.position)}: #{why}")

    location = %{
      world_id: state.zone_id,
      position: spot,
      rotation: entity.rotation,
      world_change: true
    }

    send(info.connection, {:teleport_to, location})
    state
  end

  defp spot(state, guid, rows) do
    case state.entities do
      %{^guid => %{position: position}} -> SafeSpots.find(rows, position)
      _ -> nil
    end
  end

  defp free?(state, guid, info),
    do: info[:ghost] == nil and info[:taxi] == nil and state.entities[guid].health != 0

  defp due(state, guid, move, at),
    do: put_in(state, [Access.key!(:player_info), guid, move], at)

  defp drop_due(state, guid, info, move),
    do: %{state | player_info: Map.put(state.player_info, guid, Map.delete(info, move))}

  defp now, do: System.monotonic_time(:millisecond)

  defp hold(state, guid, rows),
    do: put_in(state, [Access.key!(:player_info), guid, :live_plugs], rows)
end
