defmodule BezgelorWorld.Scripts.OpeningDoors.Controls do
  @moduledoc false

  alias BezgelorData.Instances

  @terminals %{
    48_304 => 1740,
    48_303 => 1743,
    48_302 => 1742,
    48_305 => 1747,
    48_306 => 1777,
    48_307 => 1778,
    48_979 => 1750,
    48_980 => 1752
  }
  @decanters %{48_370 => 1748, 51_159 => 1802}
  @panels Map.take(@terminals, [48_305, 48_306, 48_307])
  # From the end of Pure Logic on the client gives the mainframe its own steady look (green, and red in the escape:
  # prerequisites 26203 and 20096). Until then it runs the change to red over and over (26209, AP_State0_State1).
  @mainframe 48_305
  # The steps after which a transfer panel's screen turns green: both sets of cores, the transfer's end.
  @transferred %{48_306 => [1748, 1802], 48_307 => [1749]}
  @logic_boss 1753
  @elemental Map.merge(@panels, @decanters)
  @monitor 65_355
  @red 4
  @green 5
  @earth_room 39_015

  def terminal(id), do: @terminals[id]
  def decanter(id), do: @decanters[id]

  # Check a press before its animation and again when the activation lands.
  # Only one decanter pack can be alive in this room, even for a group.
  def blocked?(runs, guid, id, unit) do
    case @elemental[id] do
      nil ->
        false

      objective ->
        not match?(%{objectives: %{^objective => %{status: :active}}}, runs[guid]) or
          (is_map_key(@decanters, id) and
             (get_in(runs, [:fights, @earth_room]) != nil or
                get_in(runs, [:spent, guid, objective]) == unit))
    end
  end

  # PRP_Floor_Pod_Prison_000's arms spread during AP_State1_State2 (3 s)
  # and fold back during AP_State2_State1. A pack is shared by the room.
  def open(pod), do: [{:stand_state, pod, 5}]
  def close(nil), do: []
  def close(pod), do: [{:stand_state, pod, 4}]

  def hide(guid, objective) do
    for {id, ^objective} <- @elemental, action <- spent_control(guid, id), do: action
  end

  # Spell4 47713 and 52413 use visual 23986 (State0 -> State1, red).
  # The Water/Air activation prerequisite still passes during the holdout.
  # Replace the panel for this player with the same display on a monitor
  # that has no activation spell. Keep its prop binding and pose on reload.
  defp spent_control(guid, id, look \\ @red) do
    hidden = {:hide_from, guid, {:creature_id, id}}

    with true <- is_map_key(@panels, id),
         panels = Instances.spawns(Instances.for_world(2173), :normal),
         %{} = panel <- Enum.find(panels, &(&1.creature_id == id)) do
      tag = monitor(guid, id)
      who = {:spawned, tag}

      [
        hidden,
        {:despawn, who},
        {:spawn, @monitor, panel.position,
         tag: tag,
         only_for: guid,
         entity_type: panel.entity_type,
         display_info: panel.display_info,
         active_prop_id: panel.active_prop_id,
         yaw: panel.yaw,
         faction: panel.faction1,
         stand_state: look},
        {:set_flags, who,
         %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
        {:auto_attack, who, false}
      ]
    else
      _ -> [hidden]
    end
  end

  defp monitor(guid, id), do: {:spent_monitor, guid, id}

  # A spent panel speaks from the monitor in its place.
  def voice(guid, id), do: {:spawned, monitor(guid, id)}

  # The transfer is over: the panel's screen turns green, and is so for a client that is sent it later.
  def transferred(guid, id), do: [{:keep_stand_state, voice(guid, id), @green}]

  # The consoles' screens (the display's StandStates, seen in the client): 4 red, 5 green. As the recordings show
  # them: all of Core Control's turn red with the Avatar, the Personnel Index Panel green once it has the player's
  # name.
  def looks(event) do
    if done?(event, 1740),
      do: [
        {48_304, @red},
        {48_303, @red},
        {48_302, if(done?(event, 1742), do: @green, else: @red)}
      ],
      else: []
  end

  # The mainframe itself again, in place of its red monitor.
  def wake_mainframe(guid) do
    [
      {:despawn, {:spawned, monitor(guid, @mainframe)}},
      {:show_to, guid, {:creature_id, @mainframe}}
    ]
  end

  defp spent_look(event, id) do
    steps = Map.get(@transferred, id, [])
    if steps != [] and Enum.all?(steps, &done?(event, &1)), do: @green, else: @red
  end

  defp done?(event, id), do: match?(%{status: :succeeded}, event.objectives[id])

  def stop(guid) do
    for {id, _} <- @panels, do: {:despawn, {:spawned, monitor(guid, id)}}
  end

  def restore(guid) do
    for {id, _} <- @elemental, do: {:show_to, guid, {:creature_id, id}}
  end

  # The connection's hidden set does not survive a teleport or a reconnect.
  def replay(guid, {:rescuing, event}, spent), do: replay(guid, event, spent)

  def replay(guid, event, spent) do
    Enum.flat_map(@elemental, fn {id, objective} ->
      cond do
        id == @mainframe and done?(event, @logic_boss) -> []
        done?(event, objective) -> spent_control(guid, id, spent_look(event, id))
        unit = spent[objective] -> [{:hide_from, guid, unit}]
        true -> []
      end
    end)
  end
end
