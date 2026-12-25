defmodule BezgelorWorld.Scripts.Housing.ClimbingThePyre do
  @moduledoc """
  Climbing the Pyre (challenge 1116), the challenge of the Shade's Pyre (plug 527): "Climb the Shade's Pyre", with no
  count. Two invisible units stand on the pyre by `BezgelorWorld.Housing.PlugChallenges`, one where the climb
  starts (Creature2 49644) and one at the top (50186); this module is the script of both.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: a player's account of the test server, and
  the client tables): the climb is a jumping course that starts at the pyre's base; the client has no unit that
  starts it and none to use at the top.

  Designed (docs/design/designed-values.md, "Housing plug challenges"): a player who gets onto the pyre's first big
  ledge starts the challenge, and one who gets to the skeleton at its top completes it; the units are the client's
  Invisible Spawn Points of another housing event, which nothing else uses; the pyre's fires do no harm. The clock
  is the 5:00 of a challenge whose time no source gives.

  Logs `[Pyre]`.
  """
  use BezgelorWorld.Script,
    creature: [49_644, 50_186],
    range: 3.0,
    sweep: true,
    name: "ShadesPyre"

  require Logger

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.Plot

  @challenge 1116
  @base 49_644
  @top 50_186

  @doc "Challenge 1116."
  def challenge, do: @challenge

  @doc "The unit at the start of the climb (Creature2 49644) and the one at the top (50186)."
  def base, do: @base
  def top, do: @top

  @impl true
  def on_load(_ctx), do: Plot.bystander(%{untargetable: true})

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    running? = Context.challenge(ctx, player, @challenge) != nil

    case Context.owner(ctx).creature_id do
      @base when p.alive? and not running? ->
        Logger.debug("[Pyre] #{player} starts the climb")
        [{:challenge, player, :start, @challenge}]

      @top when p.alive? and running? ->
        Logger.debug("[Pyre] #{player} is at the top")
        [{:challenge, player, {:advance, 1}, @challenge}]

      _ ->
        :ok
    end
  end
end
