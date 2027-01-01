defmodule BezgelorWorld.Scripts.CaptivePell do
  @moduledoc """
  The captive in the cage of "Pell Interrogation" (Quest2 5500, Galeras, XAS Forward Camp; GitHub #3443): Creature2
  16600, the Thundercall Wind-Runner (`designed_scenery.json`), seen by a player who has "Taken Away" (4508) achieved
  or completed (`BezgelorWorld.Zone.VisibilityGates`).

  It rants at whoever is near: one of three lines every 15 s, as a bubble without a chat line. In a recording of the
  retail quest (https://www.youtube.com/watch?v=zleXBuwP5eE&t=396) the first line comes as the player takes the quest,
  and the others 29.5, 89, 105, 121, 136 and 150 s after it, the last two after the hand-in. The cage is in the picture
  for 9 s before the quest is taken, without a line. So a player who takes the quest at the cage is answered at once,
  and the 15 s start over from there (`Taken`).
  """
  use BezgelorWorld.Script, creature: 16_600

  @every_ms 15_000
  # LocalizedText: a defiance, a boast about Veiled Canyon, a threat with Stormtalon.
  @lines [153_731, 153_732, 153_733]

  @doc "The LocalizedText ids of what it says."
  def lines, do: @lines

  @impl true
  def on_load(_ctx), do: [{:timer, :rant, @every_ms}]

  @impl true
  def on_timer(:rant, _data, _ctx), do: rant()
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_signal(:taken, _data, _ctx), do: rant()
  def on_signal(_name, _data, _ctx), do: :ok

  # (A timer of the same name takes the place of the running one.)
  defp rant, do: [{:say, :self, {:line, Enum.random(@lines)}}, {:timer, :rant, @every_ms}]

  defmodule Taken do
    @moduledoc """
    Tells the captive that a player beside the cage took "Pell Interrogation". The quest has no steps, so it goes into
    the log as achieved. It can be taken away from the cage too, from a group member who shares it: only a player within
    reach of the captive counts.
    """
    use BezgelorWorld.Script, quest: 5500

    alias BezgelorWorld.Script.Context

    @captive 16_600
    @achieved 2
    # Designed: a little more than the client's reach of a giver.
    @reach 10.0

    @impl true
    def on_quest_state_change(%{guid: player}, _quest, @achieved, nil, ctx) do
      with %{position: at} <- Context.player(ctx, player),
           true <-
             Enum.any?(Context.creatures_in_range(ctx, at, @reach), &(&1.creature_id == @captive)) do
        [{:signal, {:creature_id, @captive}, :taken, nil}]
      else
        _ -> :ok
      end
    end

    def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok
  end
end
