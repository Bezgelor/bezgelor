defmodule BezgelorWorld.Scripts.EverstarRadioactivePools do
  @moduledoc """
  The Radioactive Pools of the Everstar Grove (hazard 190, "Radioactive Pool"): a player who
  stands in the green radioactive waste round the Dawngrazer Rampage vista fills a radiation meter,
  which the client draws, and is poisoned harder at each threshold it reaches; out of the pools
  nothing hurts and the meter empties, and who steps back in goes on from where it stands.
  Nothing in the server did this: the pools hurt no one.

  Once a second (`pulse_ms/0`), each live player of the map in a pool (`BezgelorWorld.Hazard.Areas`)
  or with a meter is stepped (`BezgelorWorld.Hazard.Meter`): the meter the client draws, the poison
  of its threshold (Radiation Poison T1-T3, 50276, 50298, 50299) and, in a pool, the poison's damage.
  """
  use BezgelorWorld.Script, map: [990]

  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Hazard.{Areas, Meter}
  alias BezgelorWorld.Script.Context

  @hazard 190
  @pulse_ms 1_000

  @doc "How often the meters are stepped (ms): one second of the meter's rate."
  def pulse_ms, do: @pulse_ms

  @impl true
  def on_load(_ctx), do: {[{:timer, :pulse, @pulse_ms}], %{meters: %{}}}

  @impl true
  def on_timer(:pulse, _data, ctx) do
    s = Context.state(ctx)

    case Hazard.entry(@hazard) do
      nil ->
        [{:timer, :pulse, @pulse_ms}]

      entry ->
        exposed? = &(@hazard in Areas.at(ctx.world_id, &1.position))
        {meters, actions} = Meter.pulse(entry, s.meters, exposed?, "Radioactive Pool", ctx)

        {actions ++ [{:timer, :pulse, @pulse_ms}], %{s | meters: meters}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
