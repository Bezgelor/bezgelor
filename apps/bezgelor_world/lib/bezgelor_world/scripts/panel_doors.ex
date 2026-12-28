defmodule BezgelorWorld.Scripts.PanelDoors do
  @moduledoc """
  Doors of the open world that a panel, a switch or a hidden object beside them opens, and nothing more: no quest,
  no code, no puzzle. GitHub #2791 (player report 3343: hacking the Door Control Panel of the crashed ship in
  Wilderrun does nothing).

  Each door is in the captured data as a door object (entity type 4) on a map prop, with its switches 8 to 21 m
  from it, one on each side where two were captured. The zone left the doors unspawned, so the client kept the
  map's shut prop and the switches had nothing to open. `Zone.Creatures` now spawns these doors shut
  (`@scripted_doors`), and this script opens the door nearest a switch (within `reach/0`) when the switch is used,
  by either activation packet.

  Which switch opens which door is read from the unit descriptions, which name the same place for both
  (`doors/0`); for Grimvault's Iris Doors, whose panels are described as a global Explorer panel, from their places:
  every one of the six doors has its own two panels, 9 to 10 m from it. Switches with the Explorer prerequisite
  (2967) are drawn usable by the client for Explorers only.

  Designed (docs/design/designed-values.md, "Doors opened by a panel beside them"): how long a door stays open
  (`open_ms/0`, 60 s, renewed by every use), as the Botcave Door's. Logs `[PanelDoor]`.
  """
  use BezgelorWorld.Script, map: [22, 51, 1061]

  require Logger

  alias BezgelorWorld.Script.Context

  # {world, door, its switches}
  @doors [
    # Wilderrun: the crashed ship in Torine Hunting Grounds ("Crashed Ship - Door Panel").
    {22, 30_039, [30_041]},
    # Wilderrun: Ancient Cave Door, Ancient Staffs (Explorer mission 2338).
    {22, 39_765, [39_772, 58_780]},
    # Ellevar: Forgotten Door, Pell Antenna outside and Forgotten Control Panel inside (mission 1688).
    {22, 31_244, [46_864, 32_350]},
    # Celestion: Cave Door, the switch on the surface and the Door Switch inside (mission 1759,
    # PathExplorerDoorEntrance 77 names the one on the surface).
    {51, 31_746, [31_744, 31_745]},
    # Galeras: Eldan Door, two Eldan Control Panels ("Explorer Shortcut").
    {51, 16_927, [21_769]},
    # Galeras: Cave Door, Cave Entrance and Cave Exit (mission 704).
    {51, 28_556, [28_549, 28_555]},
    # Malgrave: Cave Door, Suspicious Rock outside and Door Control inside (mission 2104).
    {1061, 36_981, [37_637, 43_369]},
    # Grimvault: six Iris Doors, two Eldan Control Panels each.
    {1061, 65_769, [65_772]}
  ]
  @door_of for {world, door, switches} <- @doors,
               switch <- switches,
               into: %{},
               do: {{world, switch}, door}

  @open_ms 60_000
  @reach 25.0

  @doc "The doors and what opens them: `[{world_id, door creature, [switch creature]}]`."
  def doors, do: @doors

  @doc "How long a door stays open after a switch is used (ms)."
  def open_ms, do: @open_ms

  @doc "How far from a switch its door may stand (m)."
  def reach, do: @reach

  @impl true
  def on_load(_ctx), do: {[], %{uses: %{}}}

  @impl true
  def on_activate(player, %{creature_id: switch, position: at}, kind, ctx) when kind != :scan do
    {world, _instance} = Context.zone(ctx)

    with door_id when door_id != nil <- @door_of[{world, switch}],
         door when door != nil <- nearest_door(ctx, door_id, at) do
      s = Context.state(ctx)
      uses = Map.get(s.uses, door, 0) + 1

      Logger.info(
        "[PanelDoor] #{Map.get(player, :name)} opens door #{door_id} (#{door}) with #{switch}"
      )

      {[{:door, door, :open}, {:timer, {:close, door}, @open_ms, uses}],
       %{s | uses: Map.put(s.uses, door, uses)}}
    else
      nil -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Only the latest use of a door's switches shuts it.
  @impl true
  def on_timer({:close, door}, uses, ctx) do
    if Map.get(Context.state(ctx).uses, door) == uses,
      do: [{:door, door, :close}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp nearest_door(ctx, door_id, at) do
    ctx
    |> Context.creatures(door_id)
    |> Enum.map(&{Context.distance(&1.position, at), &1.guid})
    |> Enum.filter(fn {distance, _guid} -> distance <= @reach end)
    |> Enum.min(fn -> {nil, nil} end)
    |> elem(1)
  end
end
