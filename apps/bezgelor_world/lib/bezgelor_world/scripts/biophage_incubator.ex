defmodule BezgelorWorld.Scripts.BiophageIncubator do
  @moduledoc """
  The Bio-Phage Incubators of Spineridge (Creature2 39513, "Biophage Incubator - C657"; 107 captured places in Southern
  Grimvault), and the Bio-Phage Illusions (39516) of the challenge "Incorruptible" (657: "Fight off the Bio-Phage
  Illusion while affected by the Bio-Phage", 5, 10 and 15).

  The incubators stood there and did nothing, and no illusion stood anywhere. The client has the rest: Spell4 41500
  "Biophage - C657" (off a mount, knocked down for two seconds) with the line "You have been infected with the
  bio-phage! Fight the corruption!", and the illusion, a crawler that is hostile to players.

  The challenge starts as a player walks into its circle (WorldLocation2 44542, 150 m) or from the log. While it runs, a
  player who comes within `range/0` of an incubator is infected by it, and one illusion rises beside them, seen by them
  alone. Felled, it counts for the challenge by the ordinary way.

  Designed (docs/design/designed-values.md, "Incorruptible"), no recording or page shows it: that coming near is
  what infects, how near, and `rest_ms/0`. An incubator leaves alone whoever does not run the challenge (68 of the 107 stand
  outside its circle), and who still has an illusion of their own near them, whatever it is doing: the incubators stand
  in clusters, and a player would not get up again. An illusion goes when the challenge ends. Logs `[Biophage]`.
  """
  use BezgelorWorld.Script, creature: [39_513], range: 6.0

  require Logger

  alias BezgelorWorld.Script.Context

  @challenge 657
  @biophage 41_500
  @illusion 39_516

  @look_ms 1_000
  # An illusion nobody fells is gone after this.
  @fades_ms 60_000
  # An illusion within this of its player is still at their heels, whoever or whatever it is fighting.
  @heels 40.0

  @doc "How near a player comes to be infected (m)."
  def range, do: 6.0

  @doc """
  How long an incubator rests before it infects a player who stays beside it again (ms). Leaving its range ends the rest.
  """
  def rest_ms, do: 15_000

  @impl true
  def on_enter_range(%{guid: player}, _ctx), do: [{:timer, {:near, player}, 0}]

  @impl true
  def on_exit_range(%{guid: player}, _ctx), do: [{:cancel_timer, {:near, player}}]

  @impl true
  def on_timer({:near, player}, _data, ctx) do
    view = Context.player(ctx, player)

    cond do
      view == nil ->
        :ok

      view.alive? and running?(ctx, player) and not beset?(ctx, view) ->
        Logger.debug("[Biophage] #{player} is infected by #{ctx.owner}")
        illusion = {:illusion, player}

        [
          {:despawn, {:spawned, illusion}},
          {:apply_aura, player, @biophage, :self},
          {:spawn, @illusion, {:around, player, 4.0},
           tag: illusion, only_for: player, ground: true, experience: false},
          {:engage, {:spawned, illusion}, [player]},
          {:timer, {:fades, player}, @look_ms, @fades_ms - @look_ms},
          {:timer, {:near, player}, rest_ms()}
        ]

      true ->
        [{:timer, {:near, player}, @look_ms}]
    end
  end

  # The player's illusion goes with the challenge, or when its time (`left`, ms) is up.
  def on_timer({:fades, player}, left, ctx) do
    if left > 0 and running?(ctx, player),
      do: [{:timer, {:fades, player}, @look_ms, left - @look_ms}],
      else: [{:despawn, {:spawned, {:illusion, player}}}]
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp running?(ctx, player), do: Context.challenge(ctx, player, @challenge) != nil

  defp beset?(ctx, %{guid: player, position: position}) do
    Context.has_aura?(ctx, player, @biophage) or
      Enum.any?(
        Context.creatures_in_range(ctx, position, @heels),
        &(&1.creature_id == @illusion and &1.only_for == player)
      )
  end
end
