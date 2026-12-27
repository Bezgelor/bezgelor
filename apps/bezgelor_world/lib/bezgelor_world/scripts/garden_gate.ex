defmodule BezgelorWorld.Scripts.GardenGate do
  @moduledoc """
  The Garden Gate of Thayd's Arborian Gardens opens for a player who comes near. Player report 3967: it does not open,
  and it should for whoever comes up to it.

  The gate is in the captured data as a door (entity type 4, Creature2 47494 "Garden Gate - Thayd - Aborian
  Gardens - DWS") on the map prop 2966615. `Zone.Creatures` spawns it shut (`@scripted_doors`), and this script opens
  it (`{:door, :self, :open}`, StandState State1).

  Its Creature2 row has an activate spell (4534 "Generic Spell - Opening Door - Activate"), but no player is ever
  offered it: the row's `prerequisiteIdAnimState` is 4106, a level less than 1. While that does not hold, the client
  gives the unit no activation (0x14046c4d0, 0x140479560), and as its `uiFlags` have 0x80 the mouse does not pick it
  either (0x14046c6a0). Coming near is the only way in. A use of the gate that does arrive opens it all the same.

  Designed (docs/design/designed-values.md, "Garden Gate"): the distance, 10 m on both sides, and that it shuts 10 s
  after the last player has left. The gate looks once a second who is there, and shuts only after
  ten looks in a row with nobody: so it needs no word of a player who logs out or is taken elsewhere, and never
  shuts on one who stands there, alive or dead. Logs `[GardenGate]`.
  """
  use BezgelorWorld.Script, creature: [47_494], range: 10.0

  require Logger

  alias BezgelorWorld.Script.Context

  @range 10.0
  @look_ms 1_000
  @empty_looks 10

  @doc "How long the gate stays open after the last player has left (ms)."
  def shut_after_ms, do: @look_ms * @empty_looks

  # The state is `:shut`, or how many looks in a row found nobody at the open gate.
  @impl true
  def on_load(_ctx), do: {[], :shut}

  @impl true
  def on_enter_range(player, ctx), do: open(player, ctx)

  @impl true
  def on_activate(player, _unit, :activate, ctx), do: open(player, ctx)
  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:look, _data, ctx) do
    case Context.state(ctx) do
      looks when is_integer(looks) ->
        cond do
          somebody_near?(ctx) -> {[look()], 0}
          looks + 1 >= @empty_looks -> {[{:door, :self, :close}], :shut}
          true -> {[look()], looks + 1}
        end

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp open(player, ctx) do
    case Context.state(ctx) do
      looks when is_integer(looks) ->
        {[], 0}

      _ ->
        Logger.info("[GardenGate] the Garden Gate opens for #{Map.get(player, :name)}")
        {[{:door, :self, :open}, look()], 0}
    end
  end

  defp look, do: {:timer, :look, @look_ms}

  # (`Context.players_in_range/3` leaves out the dead, and the gate must not shut on a body either.)
  defp somebody_near?(ctx) do
    case Context.owner(ctx) do
      %{position: at} ->
        Enum.any?(Context.players(ctx), &(Context.distance(&1.position, at) <= @range))

      _ ->
        false
    end
  end
end
