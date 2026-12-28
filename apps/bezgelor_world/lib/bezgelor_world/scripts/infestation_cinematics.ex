defmodule BezgelorWorld.Scripts.InfestationCinematics do
  @moduledoc """
  Infestation's two cinematics (world 1232; reconstructed, see their modules): each player who begins the mission aboard the Blue
  Sparrow sees `Cinematic.InfestationArrival` once, and when the mission is done "Return to Nexus" (Creature2 22806) shows
  `Cinematic.InfestationDeparture` before it takes its player home (retail: https://www.youtube.com/watch?v=iTLWx8Evla8&t=5s and
  &t=1246s). A player who gives up earlier leaves at once (guess: the departure tells of a mission that is over).
  """
  use BezgelorWorld.Script, map: 1232

  alias BezgelorWorld.Cinematic.{InfestationArrival, InfestationDeparture}
  alias BezgelorWorld.Script.Context

  @event 95
  # WorldLocation2 49654, the instance's entrance
  @entrance {0.03, -499.92, 11.48}
  @entrance_radius 10.0
  # A client that never reports the end of the departure: its player leaves this long after it.
  @grace_ms 5_000

  @impl true
  def on_add_to_map(%{type: :player, guid: guid, position: position}, ctx) do
    s = current(ctx)

    # (once: a player who comes back to the entrance, after a death or a reconnect, has seen it)
    if MapSet.member?(s.arrived, guid) or
         Context.distance(position, @entrance) > @entrance_radius,
       do: :ok,
       else:
         {[{:cinematic, guid, InfestationArrival}], %{s | arrived: MapSet.put(s.arrived, guid)}}
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, :success, ctx), do: {[], %{current(ctx) | done: true}}
  def on_public_event_finish(_event, _result, _ctx), do: :ok

  @impl true
  def on_exit_portal(player, _creature_id, ctx) do
    s = current(ctx)

    cond do
      not s.done ->
        :ok

      # (a second click under way changes nothing; an action all the same, or the portal would take them out)
      MapSet.member?(s.leaving, player) ->
        [{:log, :info, "player #{player} is already leaving"}]

      true ->
        {[
           {:cinematic, player, InfestationDeparture},
           {:timer, {:departed, player}, InfestationDeparture.duration_ms() + @grace_ms}
         ], %{s | leaving: MapSet.put(s.leaving, player)}}
    end
  end

  @impl true
  def on_cinematic_end(player, InfestationDeparture, ctx),
    do: stop_leaving(player, ctx, [{:leave_instance, player}])

  def on_cinematic_end(_player, _cinematic, _ctx), do: :ok

  @impl true
  def on_timer({:departed, player}, _data, ctx),
    do: stop_leaving(player, ctx, [{:leave_instance, player}])

  def on_timer(_name, _data, _ctx), do: :ok

  # (left another way: nothing takes them out later)
  @impl true
  def on_remove_from_map(%{guid: player}, ctx), do: stop_leaving(player, ctx, [])
  def on_remove_from_map(_entity, _ctx), do: :ok

  defp stop_leaving(player, ctx, actions) do
    s = current(ctx)

    if MapSet.member?(s.leaving, player),
      do:
        {[{:cancel_timer, {:departed, player}} | actions],
         %{s | leaving: MapSet.delete(s.leaving, player)}},
      else: :ok
  end

  defp current(ctx),
    do: Context.state(ctx) || %{arrived: MapSet.new(), leaving: MapSet.new(), done: false}
end
