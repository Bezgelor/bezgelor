defmodule BezgelorWorld.Scripts.RadiationSpills do
  @moduledoc """
  The Radiation Spills of Coldwater Gulch in Algoroc (Creature2 37094, ten captured places): a player who stands in
  one fills the radiation meter Hazard 95 "Radiation Spill" and is poisoned harder at each threshold (Light Radiation
  Poison, Radiation Poison and Deadly Radiation Poison, 46858 to 46860, "Environmental Hazard - Algoroc - Tract 1":
  2.5, 5 and 10 % of the maximum health a second). Out of it the meter empties and nothing hurts. Nothing in the server did this: the
  spills hurt no one (GitHub #1289).

  No table links the unit to the hazard. They have one name, and the unit's own ("Algoroc - Coldwater Gulch - Tract
  1 - Radiation Spill - Hazard") is that of the spells' zone and tract: derived. How far a spill reaches is ours
  (docs/design/designed-values.md, "Radiation Spills of Coldwater Gulch").

  The zone side of the meter is `BezgelorWorld.Hazard.Meter`.
  """
  use BezgelorWorld.Script, map: [51]

  alias BezgelorData.Store
  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Hazard.Meter
  alias BezgelorWorld.Script.Context

  @hazard 95
  @spill 37_094
  # How near the middle of a spill a player is in it (m, on the ground).
  @reach 3.0
  # A player on a ledge over a spill or in a tunnel under it is not in it.
  @height 3.0
  @pulse_ms 1_000

  @doc "How often the meters are stepped (ms): one second of the meter's rate."
  def pulse_ms, do: @pulse_ms

  @doc "Where the spills are, as captured."
  @spec places(non_neg_integer()) :: [{float(), float(), float()}]
  def places(world_id) do
    case Store.get_creature_spawns(world_id) do
      {:ok, %{creature_spawns: spawns}} ->
        for %{creature_id: @spill, position: position} <- spawns, do: position(position)

      _ ->
        []
    end
  end

  defp position({_, _, _} = p), do: p
  defp position([x, y, z]), do: {x, y, z}

  @impl true
  def on_load(ctx),
    do: {[{:timer, :pulse, @pulse_ms}], %{meters: %{}, places: places(ctx.world_id)}}

  @impl true
  def on_timer(:pulse, _data, ctx) do
    s = Context.state(ctx)

    case Hazard.entry(@hazard) do
      nil ->
        [{:timer, :pulse, @pulse_ms}]

      entry ->
        {meters, actions} =
          Meter.pulse(entry, s.meters, &in_spill?(s.places, &1.position), "Radiation Spill", ctx)

        {actions ++ [{:timer, :pulse, @pulse_ms}], %{s | meters: meters}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp in_spill?(places, {x, y, z}) do
    Enum.any?(places, fn {px, py, pz} ->
      abs(y - py) <= @height and (x - px) ** 2 + (z - pz) ** 2 <= @reach ** 2
    end)
  end
end
