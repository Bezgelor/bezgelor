defmodule BezgelorWorld.Scripts.RoanTipping do
  @moduledoc """
  The Sleeping Longhorn (Creature2 19937) of "Roan Tipping" (challenge 138, Gallow Fields, Algoroc), as a recording of
  the retail challenge shows it ([2018](https://www.youtube.com/watch?v=5VRInZDbvcs&t=2785), six shoves;
  docs/design/designed-values.md, Challenges). The shove itself and its count are the general rules'
  (`BezgelorWorld.Challenge`).

    * It stands and sleeps, friendly to everybody (faction 219, its own).
    * A shove tips it over 1.2 s later: it lies on its back for 2 s (a knockdown it casts on itself, 39590 "Generic
      Knockdown 2000 ms").
    * It gets up as the "Angry Longhorn" (28263 "C138 - Sleeping Roan - Name Change", text 344881), hostile, and attacks
      the player who shoved it, 3.4 s after the shove.
    * When it dies, or loses its fight and is home again, it is a Sleeping Longhorn once more.

  The name is the client's own, given by the cast alone: a player who comes later sees "Sleeping Longhorn", and one who
  saw it get up keeps "Angry Longhorn" until the unit is sent to them again (after its death, or out of sight).

  The times are read from the recording. The knockdown spell and the hostile faction (218) are our choice.
  """
  use BezgelorWorld.Script, creature: [19_937]

  alias BezgelorWorld.Script.Context

  @asleep 219
  @hostile 218
  @topple 39_590
  @angry 28_263

  @topple_ms 1_200
  @up_ms 3_400

  @doc "The spell that names it the Angry Longhorn."
  def angry_spell, do: @angry

  @doc "How long after the shove it is up and attacks (ms)."
  def up_ms, do: @up_ms

  @impl true
  def on_load(_ctx), do: {[], :asleep}

  @impl true
  def on_activate(%{guid: player}, %{guid: longhorn}, kind, ctx)
      when kind in [:activate, :plain] do
    # (it stays before the player who used it up: it has a fight to give them)
    keep = {:keep_used, player, longhorn}

    if Context.state(ctx) == :asleep,
      do: {[keep, {:timer, :topple, @topple_ms}, {:timer, :up, @up_ms, player}], :tipped},
      else: [keep]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:topple, _data, _ctx), do: [{:apply_aura, :self, @topple}]

  def on_timer(:up, player, ctx) do
    case Context.player(ctx, player) do
      %{alive?: true} ->
        {[
           {:apply_aura, :self, @angry},
           {:set_faction, :self, @hostile},
           {:engage, :self, player}
         ], :angry}

      # Whoever shoved it is gone or dead: it sleeps on.
      _ ->
        {[], :asleep}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_reset(_ctx), do: sleep()

  @impl true
  def on_death(_killer, _ctx), do: sleep()

  defp sleep,
    do: {[{:cancel_timers}, {:set_faction, :self, @asleep}], :asleep}
end
