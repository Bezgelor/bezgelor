defmodule BezgelorWorld.Scripts.Housing.WhenCubigsFly do
  @moduledoc """
  When Cubigs Fly (challenge 990), the challenge of the Cubig Feeder (plug 141): "Use the Bigpig to
  bounce onto as many Flying Cubigs as possible", 25 in 1:40. Its units stand on the plot by
  `BezgelorWorld.Housing.PlugChallenges` and `Zone.HousingPlugs`; this module is the Cubig
  Feeder's script (Creature2 45419), `BezgelorWorld.Scripts.Housing.Bigpig` the Bigpig's (45439)
  and `BezgelorWorld.Scripts.Housing.FlyingCubig` the Flying and Golden Cubigs' (47901, 50295).

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md, a recording and a
  player's description, and the client tables):

    * the feeder's use is a timing window of the client's (Spell4 44459 "Cubig Feeder
      Activation", ClientSideInteraction 806: "Click the key at the precise times", six presses);
      the challenge starts when it succeeds, and "a large bouncing Bigpig will spawn on the ground"
      (its spawn point is the invisible Bigpig Spawnpoint, 47863);
    * "Touching the Bigpig will launch the player up into the air above, where there are many
      floating, spinning Cubigs. Touching each of these will cause the player to launch further
      into the air. There are four tiers of Cubigs, with a Golden Cubig at the top. Touching each
      floating Cubig will reward 1 point towards the Challenge completion, while the Golden Cubig
      at the top will reward 3 points." The recording counts steps of +3 four times in a minute;
    * the client has both launches: Cubig Bounce (44465) and Flying Cubig Bounce (46285), the
      same rows: a kind 11 ForcedMove of a 33 m arc, which the player's own client jumps,
      GravityMultiplier 0.8, MoveSpeedMultiplier 2.0 and SlowFallMultiplier 0.2 for 3 s, and Safe
      Fall (41888, no falling damage for 32 s) by proxy. Under the lower gravity the launch rises
      `bounce_apex/0` m.

  Designed (docs/design/designed-values.md, "Housing plug challenges"):

    * the Bigpig lies at its spawn point while a player on the plot runs the challenge, and goes
      when none does (checked every `watch_ms/0`);
    * the Bigpig casts Cubig Bounce on a living player who touches it, running the challenge or
      not; a Flying Cubig touched by a player who runs it counts `points/1` and casts Flying Cubig
      Bounce on the player, and is then out of that player's sight (`hide_ms/0` after the take)
      for `taken_ms/0` (other players still see and take it). The client's Flying Cubig Death
      (46286: the Cubig hurts itself and despawns itself 100 ms after its cast) is not cast: a
      Cubig taken by one player stays for the others.

  Logs `[Cubigs]`.
  """
  use BezgelorWorld.Script, creature: [45_419], name: "CubigFeeder"

  require Logger

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.Plot

  @challenge 990
  @bigpig 45_439
  @spawnpoint 47_863
  @flying_cubig 47_901
  @golden_cubig 50_295

  @doc "Challenge 990, When Cubigs Fly."
  def challenge, do: @challenge

  @doc "The Bigpig's Creature2 id (45439)."
  def bigpig, do: @bigpig

  @doc "The Bigpig Spawnpoint's Creature2 id (47863)."
  def spawnpoint, do: @spawnpoint

  @doc "The Flying Cubig's Creature2 id (47901)."
  def flying_cubig, do: @flying_cubig

  @doc "The Golden Cubig's Creature2 id (50295)."
  def golden_cubig, do: @golden_cubig

  @doc "Spell4 44465, Cubig Bounce: the Bigpig's launch."
  def bounce, do: 44_465

  @doc "Spell4 46285, Flying Cubig Bounce: a Flying Cubig's launch (the same rows as 44465)."
  def cubig_bounce, do: 46_285

  @doc "How high a bounce throws a player (m): its 33 m arc under GravityMultiplier 0.8."
  def bounce_apex, do: 41.25

  @doc "The points a Cubig counts: 1 for a Flying Cubig, 3 for the Golden Cubig."
  @spec points(non_neg_integer()) :: pos_integer()
  def points(@golden_cubig), do: 3
  def points(_creature_id), do: 1

  @doc "How long a Cubig a player took is out of that player's sight (ms)."
  def taken_ms, do: 10_000

  @doc """
  How long after its take a Cubig leaves its taker's sight (ms): its bounce, cast by the Cubig,
  reaches the player first. The client's Flying Cubig Death (46286) despawns its Cubig 100 ms
  after its cast (its DespawnUnit row's delayTime).
  """
  def hide_ms, do: 100

  @doc "How close a player comes to a Cubig's body to take it (m, three dimensions)."
  def cubig_range, do: 2.5

  @doc "How far above its unit a Cubig's body is drawn (m): the middle of its model's header bounds."
  def cubig_height, do: 1.1

  @doc "How close a player comes to the Bigpig's body to bounce off it (m, three dimensions)."
  def bigpig_range, do: 4.0

  @doc "How far above its unit the Bigpig's body is drawn (m): a Cubig's 1.1 m at modelScale 2.0."
  def bigpig_height, do: 2.2

  @doc "How often the feeder looks for players who run the challenge on its plot (ms)."
  def watch_ms, do: 1_000

  @impl true
  def on_load(_ctx), do: {[{:timer, :watch, watch_ms()}], %{runners: []}}

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    if Context.challenge(ctx, player, @challenge) == nil do
      Logger.debug("[Cubigs] #{player} fed the Cubigs on plot #{inspect(plot(ctx))}")
      [{:challenge, player, :start, @challenge}, {:timer, {:started, player}, 0}]
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Started without this unit (the client's Start or Retry, a share): as its use does.
  @impl true
  def on_signal(:challenge_started, %{player: player, challenge: @challenge}, _ctx),
    do: [{:timer, {:started, player}, 0}]

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({:started, player}, _data, ctx) do
    s = Context.state(ctx)

    with %{} <- Context.challenge(ctx, player, @challenge),
         [] <- bigpigs(ctx),
         {_, _, _} = at <- spawn_spot(ctx) do
      Logger.debug("[Cubigs] the Bigpig comes on plot #{inspect(plot(ctx))}")

      {[
         {:spawn, @bigpig, at,
          keep_height: true, tag: :bigpig, script_data: Context.spawn_data(ctx)}
       ], %{s | runners: [player | s.runners]}}
    else
      _ -> :ok
    end
  end

  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    runners = for p <- Plot.runners(ctx, @challenge, s.runners), do: p.guid

    gone =
      if bigpigs(ctx) != [] and runners == [] do
        Logger.debug("[Cubigs] the Bigpig goes from plot #{inspect(plot(ctx))}")
        [{:despawn, {:spawned, :bigpig}}]
      else
        []
      end

    {gone ++ [{:timer, :watch, watch_ms()}], %{s | runners: runners}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp bigpigs(ctx),
    do: for(guid <- Context.spawned(ctx, :bigpig), Context.creature(ctx, guid) != nil, do: guid)

  # The Bigpig Spawnpoint of the feeder's plot.
  defp spawn_spot(ctx) do
    area = area(ctx)

    Enum.find_value(Context.creatures(ctx, @spawnpoint), fn
      %{position: {_, _, _} = at} -> if PlugChallenges.inside?(area, at), do: at
      _ -> nil
    end)
  end

  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]
  defp plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end

defmodule BezgelorWorld.Scripts.Housing.Bigpig do
  @moduledoc """
  The Cubig Feeder's Bigpig (Creature2 45439), brought by the feeder while its challenge runs: a
  living player who touches its body (`WhenCubigsFly.bigpig_range/0` m about the point
  `WhenCubigsFly.bigpig_height/0` m above the unit, on the way through too) is cast Cubig Bounce
  (`WhenCubigsFly.bounce/0`), whose launch the player's own client jumps
  (`BezgelorWorld.Scripts.Housing.WhenCubigsFly`).
  """
  # (range, range_height: WhenCubigsFly.bigpig_range/0 and bigpig_height/0)
  use BezgelorWorld.Script,
    creature: [45_439],
    range: 4.0,
    range_height: 2.2,
    sweep: true,
    name: "Bigpig"

  require Logger

  alias BezgelorWorld.Scripts.Housing.WhenCubigsFly

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self,
        %{passive: true, stationary: true, untargetable: true, invulnerable: true}},
       {:auto_attack, :self, false}
     ], %{}}
  end

  @impl true
  def on_enter_range(%{guid: player} = p, _ctx) do
    if Map.get(p, :alive?, true) do
      Logger.debug("[Cubigs] the Bigpig bounces #{player}")
      [{:apply_aura, player, WhenCubigsFly.bounce(), :self}]
    else
      :ok
    end
  end
end

defmodule BezgelorWorld.Scripts.Housing.FlyingCubig do
  @moduledoc """
  A Flying Cubig (Creature2 47901) or the Golden Cubig (50295) over the Cubig Feeder: a player who
  runs When Cubigs Fly and touches its body (`WhenCubigsFly.cubig_range/0` m about the point
  `WhenCubigsFly.cubig_height/0` m above the unit, on the way through too) takes it: it counts
  `WhenCubigsFly.points/1`, casts Flying Cubig Bounce on the player
  (`WhenCubigsFly.cubig_bounce/0`) and, `WhenCubigsFly.hide_ms/0` later, is out of that player's
  sight until `WhenCubigsFly.taken_ms/0` after the take
  (`BezgelorWorld.Scripts.Housing.WhenCubigsFly`).
  """
  # (range, range_height: WhenCubigsFly.cubig_range/0 and cubig_height/0)
  use BezgelorWorld.Script,
    creature: [47_901, 50_295],
    range: 2.5,
    range_height: 1.1,
    sweep: true,
    name: "FlyingCubig"

  require Logger

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.WhenCubigsFly

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self,
        %{passive: true, stationary: true, untargetable: true, invulnerable: true}},
       {:auto_attack, :self, false}
     ], %{taken: MapSet.new()}}
  end

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    s = Context.state(ctx)
    challenge = WhenCubigsFly.challenge()

    if Map.get(p, :alive?, true) and not MapSet.member?(s.taken, player) and
         Context.challenge(ctx, player, challenge) != nil do
      points = WhenCubigsFly.points(creature_id(ctx))
      Logger.debug("[Cubigs] #{player} took Cubig #{ctx.owner} (#{points})")

      {[
         {:challenge, player, {:advance, points}, challenge},
         {:apply_aura, player, WhenCubigsFly.cubig_bounce(), :self},
         {:timer, {:hide, player}, WhenCubigsFly.hide_ms()},
         {:timer, {:back, player}, WhenCubigsFly.taken_ms()}
       ], %{s | taken: MapSet.put(s.taken, player)}}
    else
      :ok
    end
  end

  @impl true
  def on_timer({:hide, player}, _data, _ctx), do: [{:hide_from, player, :self}]

  def on_timer({:back, player}, _data, ctx) do
    s = Context.state(ctx)
    {[{:show_to, player, :self}], %{s | taken: MapSet.delete(s.taken, player)}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp creature_id(ctx) do
    case Context.owner(ctx) do
      %{creature_id: id} -> id
      _ -> WhenCubigsFly.flying_cubig()
    end
  end
end
