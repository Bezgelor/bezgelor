defmodule BezgelorWorld.Scripts.Housing.FerrisWheel do
  @moduledoc """
  The Ferris Wheel (HousingPlugItem 312, a 1x2 plot plug; GitHub #1020). A finished plug stands the wheel
  (Creature2 62394) and its twelve cars (41286) (`BezgelorWorld.Housing.Plugs.prop_units/2`); the cars go round by
  themselves (`BezgelorWorld.Zone.Platforms`). This script turns the wheel.
  Research: `docs/research/2026-12-23-housing-useful-plugs.md`.

  **From the client** (reference): the wheel's model has a still pose (AP_State0_Idle) and a turn (AP_State1_Idle,
  once round in 40 s) about the middle of the cars' path and the same way round.

  **Designed** (docs/design/designed-values.md, "Ferris Wheel"): that it always turns. The client starts the turn
  when it is told the state, from the still pose, and the twelve mounts look the same every twelfth of a turn. So
  the state is sent each time the zone's clock passes a twelfth of the turn, when the cars are at the mounts of the
  still pose: whoever has just come into view of the wheel sees it start in step with its cars.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context

  @wheel 62_394
  @turn_ms 40_000
  @mounts 12
  # StandState State1.
  @turning 4

  @doc "The milliseconds from `now` (the zone's clock) until the cars are next at the mounts of the still pose."
  @spec until_mounts_meet(integer()) :: pos_integer()
  def until_mounts_meet(now) do
    mount = Integer.floor_div(Integer.mod(now, @turn_ms) * @mounts, @turn_ms) + 1
    ceil(mount * @turn_ms / @mounts) - Integer.mod(now, @turn_ms)
  end

  @impl true
  def on_load(_ctx), do: [again()]

  @impl true
  def on_timer(:turn, _data, ctx),
    do:
      for(%{guid: wheel} <- Context.creatures(ctx, @wheel), do: {:stand_state, wheel, @turning}) ++
        [again()]

  def on_timer(_name, _data, _ctx), do: :ok

  defp again, do: {:timer, :turn, until_mounts_meet(System.monotonic_time(:millisecond))}
end
