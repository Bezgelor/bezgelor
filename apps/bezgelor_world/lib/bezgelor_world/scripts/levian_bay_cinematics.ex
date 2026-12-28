defmodule BezgelorWorld.Scripts.LevianBayCinematics do
  @moduledoc """
  Levian Bay's story (world 1387): three steps play their cinematic to the player who does them.

    * "Enter the Station" (5868), its step "Activate the power console" (objective 9205): Star-Comm Station comes
      back to life (`BezgelorWorld.Cinematic.LevianBayStarCommStation`, GC030). The quest goes on with the teleporter;
    * "The Elder Cube" (8826), whose one step is to observe Artemis Zin as she unlocks it
      (`BezgelorWorld.Cinematic.LevianBayElderCube`, GC031). That step is done by standing at her side, where the
      quest is taken, so the cinematic follows the accept as on retail;
    * "A Daring Escape" (5866), its step at the Navigation Controls (objective 8999): the ship leaves the bay
      (`BezgelorWorld.Cinematic.LevianBayEscape`, GC032), and then the player lands in Ellevar.

  A quest completed or reset by other means does not replay the first; the second plays when its quest becomes
  Achieved from Accepted or from not being in the log (the accept can do both at once).

  The last step moves the player by itself (`BezgelorWorld.ObjectiveTeleports`). This script keeps them until the
  cinematic ends or they skip it, or `hold_ms/0` after it started if the client never reports it, as
  `BezgelorWorld.Scripts.CrimsonIsleCinematics` does.
  """
  use BezgelorWorld.Script, map: 1387

  alias BezgelorWorld.Cinematic.{LevianBayElderCube, LevianBayEscape, LevianBayStarCommStation}
  alias BezgelorWorld.Script.Context

  @accepted 1
  @achieved 2

  @enter_the_station 5868
  @console_index 0
  @elder_cube 8826
  @escape 8999
  # After the cinematic's own length, for a client that never reports its end (designed).
  @grace_ms 5_000

  @doc "How long after the last cinematic starts the player leaves at the latest (ms)."
  def hold_ms, do: LevianBayEscape.duration_ms() + @grace_ms

  @impl true
  def on_objective_update(%{guid: guid}, @enter_the_station, @console_index, progress, ctx)
      when progress >= 1 do
    if Context.quest_state(ctx, guid, @enter_the_station) == @accepted,
      do: [{:cinematic, guid, LevianBayStarCommStation}],
      else: :ok
  end

  def on_objective_update(_player, _quest_id, _index, _progress, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: guid}, @elder_cube, @achieved, old, _ctx)
      when old in [nil, @accepted],
      do: [{:cinematic, guid, LevianBayElderCube}]

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  @impl true
  def on_objective_teleport(guid, @escape, ctx) do
    {[
       {:cinematic, guid, LevianBayEscape},
       {:timer, {:escaped, guid}, hold_ms(), guid}
     ], MapSet.put(leaving(ctx), guid)}
  end

  def on_objective_teleport(_guid, _objective_id, _ctx), do: :ok

  @impl true
  def on_cinematic_end(guid, LevianBayEscape, ctx), do: escaped(guid, ctx)
  def on_cinematic_end(_guid, _cinematic, _ctx), do: :ok

  @impl true
  def on_timer({:escaped, guid}, guid, ctx), do: escaped(guid, ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  # A player who goes another way meanwhile (logged out) is not sent on later.
  @impl true
  def on_remove_from_map(%{guid: guid}, ctx) do
    if MapSet.member?(leaving(ctx), guid),
      do: {[{:cancel_timer, {:escaped, guid}}], MapSet.delete(leaving(ctx), guid)},
      else: :ok
  end

  # (a test command plays the cinematic too: that moves nobody)
  defp escaped(guid, ctx) do
    if MapSet.member?(leaving(ctx), guid) do
      {[{:cancel_timer, {:escaped, guid}}, {:objective_teleport, guid, @escape}],
       MapSet.delete(leaving(ctx), guid)}
    else
      :ok
    end
  end

  defp leaving(ctx), do: state(ctx) || MapSet.new()
end
