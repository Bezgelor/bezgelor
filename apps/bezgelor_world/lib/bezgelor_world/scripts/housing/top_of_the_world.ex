defmodule BezgelorWorld.Scripts.Housing.TopOfTheWorld do
  @moduledoc """
  Top of the World (challenge 753), the challenge of Shardspire Canyon (plug 353): reach the top of
  the canyon's rocks in 1:20, with no count. Its Plushie and Vind Plushie stand on the plot by
  `BezgelorWorld.Housing.PlugChallenges`; this module is the script of both.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: recordings, and the client
  tables):

    * using the Plushie (Creature2 42406) at the foot of the rocks starts it;
    * the player jumps up the rocks and the floating loftite, higher and slower than anywhere else;
    * using the Vind Plushie (42407) at the summit completes it; the clock running out fails it. The
      client offers the Plushie only to a player who does not run the challenge and the Vind Plushie
      only to one who does (their AnimState prerequisites, 16648 and 16649);
    * the plug's Altered Gravity (Spell4 42775: jump height 8 m, gravity, no falling damage).

  Designed (docs/design/designed-values.md, "Housing plug challenges"): Altered Gravity is on every
  player on the plot, whether they run the challenge or not (as the Weather Control Station's boost
  is), looked at every `watch_ms/0`; it goes when they leave it. The plug's six Loftite Platform
  units are not placed: no source says where they stood or what they did.

  Logs `[TopOfTheWorld]`.
  """
  use BezgelorWorld.Script, creature: [42_406, 42_407], name: "ShardspirePlushie"

  require Logger

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.Plot

  @challenge 753
  @plushie 42_406
  @vind_plushie 42_407
  @gravity 42_775

  @doc "Challenge 753."
  def challenge, do: @challenge

  @doc "The Plushie at the foot of the rocks (Creature2 42406), which starts the challenge."
  def plushie, do: @plushie

  @doc "The Vind Plushie at the summit (Creature2 42407), which completes it."
  def vind_plushie, do: @vind_plushie

  @doc "Spell4 42775, Altered Gravity."
  def gravity, do: @gravity

  @doc "How often the Plushie looks at who is on its plot (ms)."
  def watch_ms, do: 500

  @impl true
  def on_load(ctx) do
    watch = if own_id(ctx) == @plushie, do: [{:timer, :watch, 0}], else: []

    {[
       {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
       {:auto_attack, :self, false} | watch
     ], %{light: MapSet.new()}}
  end

  @impl true
  def on_unload(ctx), do: Plot.aura_off(ctx, @challenge, @gravity, Context.state(ctx).light)

  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx) when kind in [:plain, :activate] do
    running? = Context.challenge(ctx, player, @challenge) != nil

    case own_id(ctx) do
      @plushie when not running? ->
        Logger.debug("[TopOfTheWorld] #{player} starts the climb")
        [{:challenge, player, :start, @challenge}]

      @vind_plushie when running? ->
        Logger.debug("[TopOfTheWorld] #{player} reached the summit")
        [{:challenge, player, {:advance, 1}, @challenge}]

      _ ->
        :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    {gravity, here} = Plot.aura_here(ctx, @challenge, @gravity, s.light)
    {gravity ++ [{:timer, :watch, watch_ms()}], %{s | light: here}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp own_id(ctx), do: with(%{creature_id: id} <- Context.owner(ctx), do: id)
end
