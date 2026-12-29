defmodule BezgelorWorld.Scripts.Winterfest.Gathers do
  @moduledoc """
  The SuperMall's gathers ("Everyone gather ...", the first step of every station, the greeter's and the
  showroom's) do not wait for a shopper who never comes. A gather asks for every member of the run in its
  area, so one who went idle elsewhere in the mall would hold the run for all the others. Once somebody
  has stood at the marker for `patience_s/0` seconds without a break, the gather is done and the run goes on;
  the one who was missing stays a member and can catch up.
  """
  use BezgelorWorld.Script, map: 3094

  alias BezgelorWorld.Zone.PublicEvents

  @event 679
  @tick_ms 1_000
  # Designed (`docs/design/designed-values.md`): longer than the walk from one station to the next.
  @patience_s 60

  @doc "How long (seconds) the shoppers at a gather's marker wait for the others."
  def patience_s, do: @patience_s

  @impl true
  def on_public_event_objective(@event, id, :active, _count, ctx) do
    if gather(ctx, id), do: look_again(id, 0), else: :ok
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # `waited`: the seconds somebody has stood at the marker.
  @impl true
  def on_timer({:gather, id}, waited, ctx) do
    case gather(ctx, id) do
      %{status: :active, count: 0} -> look_again(id, 0)
      %{status: :active} when waited + 1 < @patience_s -> look_again(id, waited + 1)
      %{status: :active} -> [{:public_event, :succeed, @event, id}]
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp look_again(id, waited), do: [{:timer, {:gather, id}, @tick_ms, waited}]

  # The objective when it is a gather of the running event, else nil.
  defp gather(ctx, id) do
    case PublicEvents.get(ctx.z).events[@event] do
      %{objectives: %{^id => %{def: %{type: :participants_in_trigger_volume}} = o}} -> o
      _ -> nil
    end
  end
end
