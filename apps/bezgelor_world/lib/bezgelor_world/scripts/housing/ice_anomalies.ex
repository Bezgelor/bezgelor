defmodule BezgelorWorld.Scripts.Housing.IceAnomalies do
  @moduledoc """
  Ice Anomalies (challenge 747), the challenge of the Ice Pond (plug 366): "Chase the Ice
  Anomalies away before time runs out", 10 in 1:00. Its scanner stands on the plot by
  `BezgelorWorld.Housing.PlugChallenges` and `Zone.HousingPlugs`; this module is the Anomaly
  Scanner's script (Creature2 42370), `BezgelorWorld.Scripts.Housing.IceAnomaly` the Ice
  Anomaly's (42327).

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md, a recording, and the
  client tables):

    * using the scanner ("Scanning", Spell4 42773 "Activate Ice Anomaly Detector", 2 s) starts the
      challenge;
    * an Ice Anomaly, a small white light (its model the effect Snow_Magic_BLU, drawn at its unit
      at modelScale 1.2), floats low over the ice; the player runs into it and it is gone, which
      counts one, and a white burst of snow plays around the player; the next one is elsewhere on
      the ice; one at a time is seen;
    * an Ice Anomaly is seen only by a player who runs the challenge (its visibility prerequisite,
      16623: challenge 747 active);
    * a player a few metres off the ice, still on the plot, is warned to return to the pond (the
      challenge's area, `PlugChallenges.area/2`);
    * the client names a spell for the pond: Slippery Ice (42748, "1966 - 1x2 Housing Plug - Ice
      Pond - Slippery Ice Effect", "The ice is slippery!": FrictionMax 0.1).

  Designed (docs/design/designed-values.md, "Housing plug challenges"):

    * an anomaly is spawned for a player who runs the challenge, at one of the spots of the ice
      (`spots/1`: the centres of `PlugChallenges.ice/0`, `light_height/0` m over the plot's
      ground), the first when the challenge starts and each next one when one is taken, at
      least `hop_m/0` m from the last (`next_spot/3`); it is shown to that player alone and counts
      for that player alone, who takes it within `IceAnomaly`'s range; it goes when that player no
      longer runs the challenge;
    * taken, it plays `burst/0`'s snow burst on its taker (a guess, see `burst/0`);
    * a living player on the ice (`PlugChallenges.on_ice?/2`) has Slippery Ice, checked every
      `watch_ms/0`; it goes when the player leaves the ice.

  Logs `[Anomalies]`.
  """
  use BezgelorWorld.Script, creature: [42_370], name: "AnomalyScanner"

  require Logger

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context

  @challenge 747
  @anomaly 42_327
  @slippery 42_748

  @doc "Challenge 747, Ice Anomalies."
  def challenge, do: @challenge

  @doc "The Ice Anomaly's Creature2 id (42327)."
  def anomaly, do: @anomaly

  @doc "Spell4 42748, Slippery Ice (FrictionMax 0.1)."
  def slippery, do: @slippery

  @doc """
  The snow burst a player who takes an anomaly sees on themself: the visual of Spell4 41451 "Ice
  Anomaly Blast" (Halon Ring), a burst of snow (Burrow_Dig_SNW) on its target for 2.5 s. Guess: the
  recording shows a white burst of snow around the player; no row of the Ice Pond names one.
  """
  def burst, do: 41_451

  @doc "How high over the plot's ground an anomaly floats (m): its light is drawn at its unit."
  def light_height, do: 1.2

  @doc "How close a player comes to an anomaly's light to take it (m, three dimensions)."
  def anomaly_range, do: 2.5

  @doc "How far from the last one the next anomaly appears, at least (m)."
  def hop_m, do: 8.0

  @doc "How often the scanner looks at who is on the ice and who runs the challenge (ms)."
  def watch_ms, do: 500

  @doc "Where anomalies appear on a plot's Ice Pond: the ice's spots, `light_height/0` m up."
  @spec spots(map()) :: [{float(), float(), float()}]
  def spots(area) do
    for {dx, dz, _r} <- PlugChallenges.ice(),
        do: PlugChallenges.place({dx, light_height(), dz}, area)
  end

  @doc """
  The index in `spots` of the next anomaly after the one at index `last` (nil for the first): one
  at least `hop_m/0` m from it, picked by `pick` (`Enum.random/1`).
  """
  @spec next_spot([tuple()], non_neg_integer() | nil, ([non_neg_integer()] -> non_neg_integer())) ::
          non_neg_integer()
  def next_spot(spots, last, pick \\ &Enum.random/1)

  def next_spot(spots, nil, pick), do: pick.(Enum.to_list(0..(length(spots) - 1)))

  def next_spot(spots, last, pick) do
    {lx, _, lz} = Enum.at(spots, last)

    far =
      for {{x, _, z}, i} <- Enum.with_index(spots),
          (x - lx) ** 2 + (z - lz) ** 2 >= hop_m() ** 2,
          do: i

    pick.(if far == [], do: Enum.to_list(0..(length(spots) - 1)) -- [last], else: far)
  end

  @impl true
  def on_load(_ctx),
    do: {[{:timer, :watch, watch_ms()}], %{slipping: MapSet.new(), chasing: MapSet.new()}}

  @impl true
  def on_unload(ctx),
    do: for(guid <- Context.state(ctx).slipping, do: {:remove_aura, guid, @slippery})

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    if Context.challenge(ctx, player, @challenge) == nil do
      Logger.debug("[Anomalies] #{player} scanned the Ice Pond on plot #{inspect(plot(ctx))}")
      [{:challenge, player, :start, @challenge}, {:timer, {:started, player}, 0}]
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:started, player}, _data, ctx) do
    if Context.challenge(ctx, player, @challenge) != nil and anomalies(ctx, player) == [],
      do: spawn_anomaly(ctx, player, nil),
      else: :ok
  end

  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    area = area(ctx)

    on_ice =
      for p <- Context.players(ctx),
          p.alive?,
          PlugChallenges.on_ice?(area, p.position),
          into: MapSet.new(),
          do: p.guid

    off = for guid <- MapSet.difference(s.slipping, on_ice), do: {:remove_aura, guid, @slippery}
    on = for guid <- MapSet.difference(on_ice, s.slipping), do: {:apply_aura, guid, @slippery}

    # The anomaly of a player who no longer runs the challenge (it completed, failed or ran out).
    over = for player <- s.chasing, Context.challenge(ctx, player, @challenge) == nil, do: player
    gone = for player <- over, do: {:despawn, {:spawned, {:anomaly, player}}}

    {off ++ on ++ gone ++ [{:timer, :watch, watch_ms()}],
     %{s | slipping: on_ice, chasing: MapSet.difference(s.chasing, MapSet.new(over))}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Started without the scanner (the client's Start or Retry, a share): as its use does.
  @impl true
  def on_signal(:challenge_started, %{player: player, challenge: @challenge}, _ctx),
    do: [{:timer, {:started, player}, 0}]

  def on_signal(:anomaly_taken, %{player: player, spot: spot}, ctx) do
    if Context.challenge(ctx, player, @challenge) != nil,
      do: spawn_anomaly(ctx, player, spot),
      else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp spawn_anomaly(ctx, player, last) do
    with %{} = area <- area(ctx),
         [_ | _] = spots <- spots(area) do
      i = next_spot(spots, last)

      data =
        Map.merge(Context.spawn_data(ctx) || %{}, %{runner: player, scanner: ctx.owner, spot: i})

      s = Context.state(ctx)

      {[
         {:spawn, @anomaly, Enum.at(spots, i),
          keep_height: true, only_for: player, tag: {:anomaly, player}, script_data: data}
       ], %{s | chasing: MapSet.put(s.chasing, player)}}
    else
      _ -> :ok
    end
  end

  defp anomalies(ctx, player),
    do:
      for(
        guid <- Context.spawned(ctx, {:anomaly, player}),
        Context.creature(ctx, guid) != nil,
        do: guid
      )

  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]
  defp plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end

defmodule BezgelorWorld.Scripts.Housing.IceAnomaly do
  @moduledoc """
  An Ice Anomaly (Creature2 42327) over the Ice Pond, spawned by the Anomaly Scanner for a player
  who runs Ice Anomalies (`script_data.runner`): when that player comes within
  `IceAnomalies.anomaly_range/0` m of its light (on the way through too), it counts one, its snow
  burst plays on the player (`IceAnomalies.burst/0`), the scanner is told (the next one appears)
  and it is gone (`BezgelorWorld.Scripts.Housing.IceAnomalies`).
  """
  # (range: IceAnomalies.anomaly_range/0)
  use BezgelorWorld.Script, creature: [42_327], range: 2.5, sweep: true, name: "IceAnomaly"

  require Logger

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.IceAnomalies

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self,
        %{passive: true, stationary: true, untargetable: true, invulnerable: true}},
       {:auto_attack, :self, false}
     ], %{taken: false}}
  end

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    s = Context.state(ctx)
    data = Context.spawn_data(ctx) || %{}
    challenge = IceAnomalies.challenge()

    if not s.taken and player == data[:runner] and Map.get(p, :alive?, true) and
         Context.challenge(ctx, player, challenge) != nil do
      Logger.debug(
        "[Anomalies] #{player} chased the anomaly at spot #{inspect(data[:spot])} away"
      )

      {[
         {:challenge, player, {:advance, 1}, challenge},
         {:visual, player, IceAnomalies.burst(), as_target: true},
         {:signal, {:creature, data[:scanner]}, :anomaly_taken,
          %{player: player, spot: data[:spot]}},
         {:despawn, :self}
       ], %{s | taken: true}}
    else
      :ok
    end
  end
end
