defmodule BezgelorWorld.Scripts.Housing.GoldGrab do
  @moduledoc """
  Gold Grab (challenge 963), the challenge of the Prospector Plot (plug 283): "Grab the Gold Nuggets
  before time runs out", 25 nuggets in 2:15. Its units stand on the plot by
  `BezgelorWorld.Housing.PlugChallenges` and `Zone.HousingPlugs`; this module and the two below are
  their scripts.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md): a recording shows the player
  use the **Detonator** (Creature2 45594, "Detonating Mining Charges", 1.5 s), the challenge start
  at 2:15, red circles cover the plot and explode one after another, a **Gold Nugget** (45591) lies
  where a charge went off, and walking over one counts it. The client gives the explosions whole:
  Spell4 44600 "Spell Dynamite Explosions" is a 10 s channel pulsing every second, each pulse a
  ProxyRandomExclusive of one of five explosions per quarter (0, 300, 600 and 900 ms), each
  explosion (44623 and its nineteen siblings) a 3 m circle telegraphed for 2 s, then damage and a
  1.5 s knockdown. Its caster is the **Mine Spot** (45802), an invisible unit of the hostile faction
  218.

  Designed (docs/design/designed-values.md, "Housing plug challenges"): the Detonator starts the
  challenge for its user and wakes the plot's Mine Spots; a Mine Spot channels 44600 again every
  `channel_ms/0` while a player on its plot runs the challenge; an explosion leaves a nugget with
  chance `nugget_chance/0`, which lies `nugget_ms/0` and counts for the first player running the
  challenge to come within `nugget_range/0` m. Logs `[GoldGrab]`.
  """
  use BezgelorWorld.Script, creature: [45_594], name: "GoldGrabDetonator"

  require Logger

  alias BezgelorWorld.Script.Context

  @challenge 963
  @mine_spot 45_802

  @doc "Challenge 963, Gold Grab."
  def challenge, do: @challenge

  @doc "The Mine Spot's Creature2 id (45802)."
  def mine_spot, do: @mine_spot

  @doc "The Gold Nugget's Creature2 id (45591)."
  def nugget, do: 45_591

  @doc "Spell4 44600, the Mine Spot's channel of explosions."
  def blast, do: 44_600

  @doc "How often a Mine Spot channels its explosions again (ms): the channel's 10 s and a pause."
  def channel_ms, do: 10_500

  @doc "The chance that an explosion leaves a Gold Nugget."
  def nugget_chance, do: 0.1

  @doc "How long a Gold Nugget lies before it is gone (ms)."
  def nugget_ms, do: 15_000

  @doc "How close a player comes to pick a nugget up (m, three dimensions)."
  def nugget_range, do: 2.5

  @doc "The explosion spells 44600 picks from (its ProxyRandomExclusive rows)."
  def explosions do
    case :persistent_term.get({__MODULE__, :explosions}, nil) do
      nil ->
        spells =
          for row <- BezgelorData.Store.get_spell4_effects(blast()),
              Map.get(row, :effectType) == 0x60,
              i <- [0, 2, 4, 6, 8],
              spell = Map.get(row, :"dataBits0#{i}", 0) || 0,
              spell > 0,
              do: spell

        if spells != [], do: :persistent_term.put({__MODULE__, :explosions}, spells)
        spells

      spells ->
        spells
    end
  end

  @doc "The plot a challenge unit stands on (its `script_data`), or nil."
  def plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    Logger.debug("[GoldGrab] #{player} set off the charges on plot #{inspect(plot(ctx))}")

    [{:challenge, player, :start, @challenge} | blast_for(player, ctx)]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Started without the Detonator (the client's Start or Retry, a share): the charges go off as by its use.
  @impl true
  def on_signal(:challenge_started, %{player: player, challenge: @challenge}, ctx),
    do: blast_for(player, ctx)

  def on_signal(_name, _data, _ctx), do: :ok

  defp blast_for(player, ctx),
    do: [
      {:signal, {:creature_id, @mine_spot}, :gold_grab, %{plot: plot(ctx), player: player}}
    ]
end

defmodule BezgelorWorld.Scripts.Housing.GoldGrabMineSpot do
  @moduledoc """
  The Prospector Plot's Mine Spot (Creature2 45802): channels Spell4 44600 over the plot while a
  player on it runs Gold Grab, and leaves Gold Nuggets where its charges go off
  (`BezgelorWorld.Scripts.Housing.GoldGrab`).
  """
  use BezgelorWorld.Script, creature: [45_802], name: "GoldGrabMineSpot"

  require Logger

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.{GoldGrab, Plot}

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self,
        %{passive: true, stationary: true, untargetable: true, invulnerable: true}},
       {:auto_attack, :self, false}
     ], %{blasting: false, runners: []}}
  end

  @impl true
  def on_signal(:gold_grab, %{plot: plot, player: player}, ctx) do
    s = Context.state(ctx)

    if plot == GoldGrab.plot(ctx) do
      # The two Mine Spots of a plot do not pulse together.
      start = if s.blasting, do: [], else: [{:timer, :blast, :rand.uniform(1_000)}]
      {start, %{s | blasting: true, runners: [player | s.runners]}}
    else
      :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer(:blast, _data, ctx) do
    s = Context.state(ctx)

    case Plot.runners(ctx, GoldGrab.challenge(), s.runners) do
      [] ->
        {[], %{s | blasting: false, runners: []}}

      runners ->
        {[{:cast, :self, GoldGrab.blast(), :self}, {:timer, :blast, GoldGrab.channel_ms()}],
         %{s | runners: for(p <- runners, do: p.guid)}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_spell_hit(spell4_id, _hit, ctx) do
    with true <- spell4_id in GoldGrab.explosions(),
         true <- :rand.uniform() < GoldGrab.nugget_chance(),
         {_, _, _} = at <- explosion_at(spell4_id, ctx) do
      [
        {:spawn, GoldGrab.nugget(), at,
         keep_height: true, tag: :nugget, script_data: Context.spawn_data(ctx)}
      ]
    else
      _ -> :ok
    end
  end

  # Where the explosion went off: its telegraph placed at the Mine Spot (the cast's own placement).
  defp explosion_at(spell4_id, ctx) do
    with %{position: {_, _, _} = position} = owner <- Context.owner(ctx),
         [td | _] <- BezgelorData.Store.get_spell4_telegraphs(spell4_id) do
      Telegraph.new(td, position, yaw(owner)).position
    else
      _ -> nil
    end
  end

  defp yaw(%{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw
  defp yaw(_), do: 0.0
end

defmodule BezgelorWorld.Scripts.Housing.GoldNugget do
  @moduledoc """
  A Gold Nugget (Creature2 45591) left by a Prospector Plot charge: the first player running Gold
  Grab who comes within `GoldGrab.nugget_range/0` m picks it up (it counts one) and it is gone; it
  is gone anyway after `GoldGrab.nugget_ms/0` (`BezgelorWorld.Scripts.Housing.GoldGrab`).
  """
  use BezgelorWorld.Script, creature: [45_591], range: 2.5, name: "GoldNugget"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.GoldGrab

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
       {:timer, :gone, GoldGrab.nugget_ms()}
     ], %{taken: false}}
  end

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    s = Context.state(ctx)

    if not s.taken and Map.get(p, :alive?, true) and
         Context.challenge(ctx, player, GoldGrab.challenge()) != nil do
      {[{:challenge, player, {:advance, 1}, GoldGrab.challenge()}, {:despawn, :self}],
       %{s | taken: true}}
    else
      :ok
    end
  end

  @impl true
  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok
end
