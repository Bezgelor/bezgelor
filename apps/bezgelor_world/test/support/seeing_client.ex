defmodule BezgelorWorld.SeeingClient do
  @moduledoc """
  A connection for `BezgelorWorld.CombatCase` players that keeps the units its client has, as the client would: a unit
  from its ServerEntityCreate to its ServerEntityDestroy. It answers the zone's messages about its creature view with the
  real connection's own code (`BezgelorProtocol.Connection`, `BezgelorProtocol.CreatureView`), without a socket.

  It reports each packet to the test as `{:sent, id, opcode, data}`, as `CombatCase.connection/2` does.
  """

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.{Connection, CreatureView}

  @view_messages [
    :forget_creature,
    :hide_creature,
    :hide_creature_later,
    :unhide_creature,
    :remember_creature
  ]

  @doc "The connection of player `id`, who will enter `zone` at `position` (`look/1` once it has)."
  def start({world_id, instance}, id, position) do
    test = self()

    session = %{
      world_id: world_id,
      instance_id: instance,
      entity_guid: EntityId.player(id),
      entity: %{position: position}
    }

    spawn_link(fn ->
      loop(%{
        id: id,
        test: test,
        units: %{},
        twice: [],
        creates: %{},
        state: %{session_data: session}
      })
    end)
  end

  @doc "The first look round, as on entering the world."
  def look(conn), do: ask(conn, :look)

  @doc "The guids of the units the client has now."
  def units(conn), do: conn |> ask(:units) |> MapSet.new()

  @doc "Whether the client has unit `guid`."
  def has?(conn, guid), do: guid in units(conn)

  @doc "The units created while the client had them already: none, ever."
  def created_twice(conn), do: ask(conn, :twice)

  @doc "The last ServerEntityCreate of unit `guid`, as bytes."
  def create_of(conn, guid), do: conn |> ask(:creates) |> Map.get(guid)

  @doc "Move the player: the zone is told, and the client's view is looked at."
  def step(conn, position), do: ask(conn, {:step, position})

  defp ask(conn, what) do
    ref = make_ref()
    send(conn, {:ask, self(), ref, what})

    receive do
      {^ref, answer} -> answer
    after
      5_000 -> raise "no answer from the client (#{inspect(what)})"
    end
  end

  defp loop(c) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} ->
        send(c.test, {:sent, c.id, opcode, data})
        loop(packet(c, opcode, data))

      {:ask, from, ref, what} ->
        {answer, c} = answer(c, what)
        send(from, {ref, answer})
        loop(c)

      :sync_creature_view = message ->
        loop(real(c, message))

      {kind, _guid} = message when kind in @view_messages ->
        loop(real(c, message))

      _ ->
        loop(c)
    end
  end

  defp real(c, message) do
    {:noreply, state} = Connection.handle_info(message, c.state)
    %{c | state: state}
  end

  defp answer(c, :look) do
    %{world_id: world, instance_id: instance, entity: %{position: position}} =
      c.state.session_data

    [{zone, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {world, instance})
    {packets, session} = CreatureView.enter_world(c.state.session_data, zone, position)
    for {opcode, data} <- packets, do: Connection.send_packet(self(), opcode, data)
    {:ok, %{c | state: %{c.state | session_data: session}}}
  end

  defp answer(c, {:step, position}) do
    %{world_id: world, instance_id: instance, entity_guid: guid} = c.state.session_data
    BezgelorWorld.Zone.Instance.player_moved({world, instance}, guid, position, {0.0, 0.0, 0.0})

    {:ok,
     %{
       c
       | state:
           c.state
           |> put_in([:session_data, :entity, :position], position)
           |> CreatureView.maybe_sync()
     }}
  end

  defp answer(c, :units), do: {Map.keys(c.units), c}
  defp answer(c, :twice), do: {c.twice, c}
  defp answer(c, :creates), do: {c.creates, c}

  defp packet(c, :server_entity_create, <<guid::little-32, _::binary>> = data) do
    c = if Map.has_key?(c.units, guid), do: %{c | twice: [guid | c.twice]}, else: c
    %{c | units: Map.put(c.units, guid, true), creates: Map.put(c.creates, guid, data)}
  end

  defp packet(c, :server_entity_destroy, <<guid::little-32, _::binary>>),
    do: %{c | units: Map.delete(c.units, guid)}

  defp packet(c, _opcode, _data), do: c
end
