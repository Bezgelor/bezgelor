defmodule BezgelorWorld.Zone.ScriptPlugs do
  @moduledoc """
  The plugs a script has laid on the sockets of its map (`{:plug, socket_id, plug_id}`, `BezgelorWorld.Script.Actions`):
  a piece of another map, ground and props, that the client lays on a WorldSocket (`BezgelorWorld.LiveEvents.Plugs`).

  The zone keeps them (`state[:script_plugs]`, socket id => row): every player in it has the same, and one who enters
  is sent them.
  """

  alias BezgelorProtocol.Connection
  alias BezgelorWorld.LiveEvents.Plugs

  # All of the plug: its ground, textures, zone bounds and props, as a housing plug is sent.
  @flags 63

  @doc "Lay `plug_id` on a socket in place of what is there; nil takes it away."
  @spec put(map(), pos_integer(), pos_integer() | nil) :: map()
  def put(state, socket_id, plug_id) do
    rows = rows(state)
    held = List.wrap(rows[socket_id])
    wanted = if plug_id, do: [%{socket_id: socket_id, plug_id: plug_id, flags: @flags}], else: []

    for packet <- Plugs.change(held, wanted),
        {_guid, info} <- state.player_info,
        do: send_to(info.connection, packet)

    rows =
      case wanted do
        [row] -> Map.put(rows, socket_id, row)
        [] -> Map.delete(rows, socket_id)
      end

    Map.put(state, :script_plugs, rows)
  end

  @doc "Player `guid` came into the zone: it is sent the plugs that lie there."
  @spec entered(map(), non_neg_integer()) :: map()
  def entered(state, guid) do
    connection = state.player_info[guid].connection
    for packet <- Plugs.change([], Map.values(rows(state))), do: send_to(connection, packet)
    state
  end

  defp rows(state), do: Map.get(state, :script_plugs, %{})

  defp send_to(connection, {opcode, payload}),
    do: Connection.send_packet(connection, opcode, payload)
end
