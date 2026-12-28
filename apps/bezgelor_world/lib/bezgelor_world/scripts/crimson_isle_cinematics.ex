defmodule BezgelorWorld.Scripts.CrimsonIsleCinematics do
  @moduledoc """
  Crimson Isle's story (world 870): three steps play their cinematic to the player who does them.

    * "Powering Down" (5573) and "Seizing Power" (5575), the power regulators: the shield goes down
      (`BezgelorWorld.Cinematic.CrimsonIsleShieldGenerator`, GC007);
    * "Tactical Demolitions" (5604), the anti-aircraft guns: the Dominion fleet comes in
      (`BezgelorWorld.Cinematic.CrimsonIsleDominionInvasion`, GC008);
    * "Last Resistance" (5594), its step "Launch the Transport Ship" (objective 8366): the island goes down behind the ship
      (`BezgelorWorld.Cinematic.CrimsonIsleEldanAnnihilator`, GC009), and then the player lands in Deradune.

  Each of the first three quests ends in an objective the player is never shown (12870, 12871 and 15918: type 5, no
  text, no data), which stands for the cinematic on retail. Here a quest is achieved without it, and the
  cinematic plays when its quest goes from Accepted to Achieved: a quest completed or reset by other means does
  not replay it.

  The ship's step moves the player by itself (`BezgelorWorld.ObjectiveTeleports`). This script keeps them until
  the cinematic ends or they skip it, or `hold_ms/0` after it started if the client never reports it. Someone who
  logs out during it finds the Ship Controls still there: they take anyone to Deradune once the step is done.

  The world's own ship at the scene's place (33913) is an object a cinematic does not hide, and the scene flies a
  second one, so that player does not see the world's meanwhile.
  """
  use BezgelorWorld.Script, map: 870

  alias BezgelorWorld.Cinematic.{
    CrimsonIsleDominionInvasion,
    CrimsonIsleEldanAnnihilator,
    CrimsonIsleShieldGenerator
  }

  @accepted 1
  @achieved 2

  @launch 8366
  @ship 33_913
  # After the cinematic's own length, for a client that never reports its end (designed).
  @grace_ms 5_000

  @doc "The cinematic a quest plays when it is achieved."
  def cinematic(5573), do: CrimsonIsleShieldGenerator
  def cinematic(5575), do: CrimsonIsleShieldGenerator
  def cinematic(5604), do: CrimsonIsleDominionInvasion
  def cinematic(_quest_id), do: nil

  @doc "How long after the last cinematic starts the player leaves at the latest (ms)."
  def hold_ms, do: CrimsonIsleEldanAnnihilator.duration_ms() + @grace_ms

  @impl true
  def on_quest_state_change(%{guid: guid}, quest_id, @achieved, @accepted, _ctx) do
    case cinematic(quest_id) do
      nil -> :ok
      module -> [{:cinematic, guid, module}]
    end
  end

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  @impl true
  def on_objective_teleport(guid, @launch, ctx) do
    {[
       {:hide_from, guid, {:creature_id, @ship}},
       {:cinematic, guid, CrimsonIsleEldanAnnihilator},
       {:timer, {:launched, guid}, hold_ms(), guid}
     ], MapSet.put(leaving(ctx), guid)}
  end

  def on_objective_teleport(_guid, _objective_id, _ctx), do: :ok

  @impl true
  def on_cinematic_end(guid, CrimsonIsleEldanAnnihilator, ctx), do: launched(guid, ctx)
  def on_cinematic_end(_guid, _cinematic, _ctx), do: :ok

  @impl true
  def on_timer({:launched, guid}, guid, ctx), do: launched(guid, ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  # A player who goes another way meanwhile (logged out) is not sent on later.
  @impl true
  def on_remove_from_map(%{guid: guid}, ctx) do
    if MapSet.member?(leaving(ctx), guid),
      do: {[{:cancel_timer, {:launched, guid}}], MapSet.delete(leaving(ctx), guid)},
      else: :ok
  end

  # (a test command plays the cinematic too: that moves nobody)
  defp launched(guid, ctx) do
    if MapSet.member?(leaving(ctx), guid) do
      {[
         {:cancel_timer, {:launched, guid}},
         {:show_to, guid, {:creature_id, @ship}},
         {:objective_teleport, guid, @launch}
       ], MapSet.delete(leaving(ctx), guid)}
    else
      :ok
    end
  end

  defp leaving(ctx), do: state(ctx) || MapSet.new()
end
