defmodule BezgelorWorld.Scripts.ProtostarWinterfestMapScript do
  @moduledoc """
  The Protostar Winterfest SuperMall (world 3094): the run of its stations, public event 679, and
  Phineas Rotostar's welcome.

  Arriving starts the event (`docs/design/live-events.md`); the definition's first step is the
  greeter, which gathers the group at its marker (`BezgelorWorld.Zone.PublicEvents`). Every arrival
  also plays `BezgelorWorld.Cinematic.ProtostarHolidayIntro`, the welcome, once.

  The run ends when its players leave: the last player out stops event 679 (quietly, so nobody is
  sent a failure), and the next arrival starts a fresh one.
  After a won run the next one starts with the next arrival; somebody who only comes back to the others inside is
  none.

  A shopper who only reloads this instance (the Holo-Crypt wake is a world change into the same one,
  `BezgelorWorld.Zone.DeathHooks`), logs out or loses the connection has not left: the run stays for
  them as long as the instance does, as in every other instance (an empty one unloads after
  `BezgelorWorld.Instances.Rules.empty_unload_ms/0`, and a relog comes back into it until then).
  """
  use BezgelorWorld.Script, map: 3094

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.PublicEvents

  @event 679
  # Papa Phineas, the Protostar Mall Announcer (creature 68307, the speaker the stations use), says the
  # closing line when the run completes (recordings D and F).
  @announcer 68_307
  @closing_line 638_728

  @impl true
  def on_add_to_map(%{type: :player, guid: guid}, ctx) do
    start =
      if running?(ctx) or back_among_others?(guid, ctx),
        do: [],
        else: [{:public_event, :start, @event}]

    {[{:cinematic, guid, BezgelorWorld.Cinematic.ProtostarHolidayIntro} | start],
     MapSet.delete(away(ctx), guid)}
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid} = player, ctx) do
    away = away(ctx)

    if player.same_instance? or player.logout? do
      {[], MapSet.put(away, guid)}
    else
      # Still somebody inside or on the way back, or nobody at all (a reset already took the event):
      # nothing to do.
      case Context.players(ctx) do
        [%{guid: ^guid}] ->
          if MapSet.size(away) == 0, do: [{:public_event, :stop, @event, :reset}], else: :ok

        _ ->
          :ok
      end
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, :success, _ctx),
    do: [{:talking_head, :players, {:text, @closing_line, @announcer}}]

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # The shoppers who are reloading this instance or lost their connection: expected back.
  defp away(ctx), do: Context.state(ctx) || MapSet.new()

  # Who comes back (a Holo-Crypt wake, a relog) to a run that ended meanwhile starts no new one while others are
  # inside: it would take the finished run's line, and with it the medal, out of their trackers.
  defp back_among_others?(guid, ctx),
    do: guid in away(ctx) and Enum.any?(Context.players(ctx), &(&1.guid != guid))

  defp running?(ctx) do
    Map.has_key?(PublicEvents.get(ctx.z).events, @event)
  end
end
