defmodule BezgelorWorld.Scripts.Housing.GroundingTheStorm do
  @moduledoc """
  Grounding the Storm (challenge 743), the challenge of the Weather Control Station (plug 349):
  "Survive while discharging electricity from the Electrostatic Container for the duration", 2:00
  with no count. Its units stand on the plot by `BezgelorWorld.Housing.PlugChallenges` and
  `Zone.HousingPlugs`, the container on the platform on top of the station; this module is the
  Electrostatic Container's script (Creature2 42307),
  `BezgelorWorld.Scripts.Housing.LightningStrike` the Lightning Strike units' (42365).

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md, a recording, and the client
  tables):

    * using the container ("Discharge Electrostatic Container", a rapid-tap interaction: Spell4
      42751 before the challenge runs, 42765 while it runs) starts it; the Datachron says "The
      container will overload upon receiving 6 consecutive lightning strikes";
    * lightning strikes the platform: Spell4 42764 "Lightning Strike" (a 3 s cast) and 42778 (its
      faster 2 s one), each a 3 m circle around its caster, a Lightning Strike unit (their cast
      group), that damages and knocks down the players in it for 2 s;
    * using the container again discharges it (42765 takes the container's "Charged" aura, 42763,
      away); on the sixth strike in a row the player is thrown off the platform and the challenge
      fails ("You failed to protect the Electrostatic Container!"); surviving to 0:00 completes it;
    * Weatherman Utility Boost (42750, "CH743", "Allows you to reach higher locations to repair
      systems at difficult to reach heights. Reduces falling damage": jump height 4 m, no falling
      damage) is the station's: the climb up its Code Transmitter goes in steps of 3.6 to 3.8 m,
      above the 2.5 m of a plain jump.

  Designed (docs/design/designed-values.md, "Housing plug challenges"):

    * a strike every `strike_ms/0` while a player on the plot runs the challenge, by a Lightning
      Strike unit of the plot picked at random; the first `first_strike_ms/0` after the start; the
      faster spell from `faster_after_ms/0` on;
    * the container counts the strikes since its last discharge; the `overload/0`th fails the
      challenge of every player on the plot who runs it and throws each `throw_m/0` m away from the
      container, onto the plot's ground (`{:push, ...}` with a flight: the server applies no
      ForcedMove to a player, so Electric Knockback, 45363, is played for its visual);
    * the challenge completes `survive_lead_ms/0` before its timer runs out: a General challenge
      with no count completes by its script (the 60 others with a first tier of 0 are races, which
      complete at their indicator);
    * a player on the plot has the Weatherman Utility Boost, checked every `watch_ms/0`; it goes
      when the player leaves the plot.

  Logs `[Storm]`.
  """
  use BezgelorWorld.Script, creature: [42_307], name: "ElectrostaticContainer"

  require Logger

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.Plot

  @challenge 743
  @strike_unit 42_365
  @strike 42_764
  @faster_strike 42_778
  @charged 42_763
  @knockback 45_363
  @boost 42_750
  @overload 6
  @faster_after 60_000

  @doc "Challenge 743, Grounding the Storm."
  def challenge, do: @challenge

  @doc "The Lightning Strike unit's Creature2 id (42365)."
  def strike_unit, do: @strike_unit

  @doc "Spell4 42750, Weatherman Utility Boost."
  def boost, do: @boost

  @doc "The strikes in a row that overload the container (its hint: 6)."
  def overload, do: @overload

  @doc "How often lightning strikes while the challenge runs (ms)."
  def strike_ms, do: 4_000

  @doc "When the first strike's cast begins after the start (ms)."
  def first_strike_ms, do: 1_000

  @doc "From when in a run the faster strike (Spell4 42778, 2 s) is cast (ms after its start)."
  def faster_after_ms, do: @faster_after

  @doc "How long before the timer runs out a survived challenge completes (ms)."
  def survive_lead_ms, do: 250

  @doc "How often the container looks at who is on its plot (ms)."
  def watch_ms, do: 1_000

  @doc "How far from the container an overload throws a player (m, along the ground)."
  def throw_m, do: 16.0

  @doc "The strike spell cast `ms` after the storm began, and its cast time."
  @spec strike_spell(non_neg_integer()) :: {pos_integer(), pos_integer()}
  def strike_spell(ms) when ms >= @faster_after, do: {@faster_strike, 2_000}
  def strike_spell(_ms), do: {@strike, 3_000}

  @doc """
  A strike lands on the container: `{:ok, strikes}` with the strikes in a row since the last
  discharge, or `:overload` on the `overload/0`th.
  """
  @spec struck(non_neg_integer()) :: {:ok, pos_integer()} | :overload
  def struck(strikes) when strikes + 1 >= @overload, do: :overload
  def struck(strikes), do: {:ok, strikes + 1}

  @doc """
  Where an overload throws a player standing at `at`: `throw_m/0` m from the container along the
  ground, away from it, kept on the plot's rectangle (1 m inside it) and on its ground.
  """
  @spec thrown_to({number(), number(), number()}, {number(), number(), number()}, map()) ::
          {float(), float(), float()}
  def thrown_to({cx, _cy, cz}, {px, _py, pz}, %{x_min: x0, z_min: z0, x_max: x1, z_max: z1, y: y}) do
    {dx, dz} = {px - cx, pz - cz}
    length = :math.sqrt(dx * dx + dz * dz)
    {ux, uz} = if length < 0.1, do: {1.0, 0.0}, else: {dx / length, dz / length}

    {clamp(cx + ux * throw_m(), x0 + 1.0, x1 - 1.0), y / 1,
     clamp(cz + uz * throw_m(), z0 + 1.0, z1 - 1.0)}
  end

  defp clamp(v, low, high), do: min(max(v, low), high) / 1

  @impl true
  def on_load(_ctx) do
    {[{:timer, :watch, watch_ms()}],
     %{strikes: 0, storm_from: nil, boosted: MapSet.new(), runners: [], next: nil}}
  end

  @impl true
  def on_unload(ctx), do: Plot.aura_off(ctx, @challenge, @boost, Context.state(ctx).boosted)

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    s = Context.state(ctx)

    if Context.challenge(ctx, player, @challenge) != nil do
      Logger.debug("[Storm] #{player} discharged the container after #{s.strikes} strikes")
      {[{:remove_aura, :self, @charged}], %{s | strikes: 0}}
    else
      [{:challenge, player, :start, @challenge}, {:timer, {:started, player}, 0}]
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
    s = %{s | runners: [player | s.runners]}

    case Context.challenge(ctx, player, @challenge) do
      %{ends_at: ends_at} ->
        survive = max(ends_at - System.system_time(:millisecond) - survive_lead_ms(), 0)

        Logger.debug(
          "[Storm] #{player} started Grounding the Storm on plot #{inspect(plot(ctx))}"
        )

        survived = {:timer, {:survived, player}, survive}

        if s.storm_from == nil,
          do:
            {[survived, {:timer, :storm, first_strike_ms()}],
             %{s | storm_from: now(), strikes: 0}},
          else: {[survived], s}

      nil ->
        :ok
    end
  end

  def on_timer({:survived, player}, _data, ctx) do
    if Context.challenge(ctx, player, @challenge) != nil,
      do: [{:challenge, player, {:advance, 1}, @challenge}],
      else: :ok
  end

  def on_timer(:storm, _data, ctx) do
    s = Context.state(ctx)
    runners = Plot.runners(ctx, @challenge, s.runners)
    s = %{s | runners: for(p <- runners, do: p.guid)}

    with [_ | _] <- runners,
         [_ | _] = units <- strike_units(ctx) do
      %{guid: unit} = Enum.random(units)
      {spell, cast_ms} = strike_spell(now() - (s.storm_from || now()))

      {[
         {:cast, unit, spell, unit},
         {:timer, :landed, cast_ms},
         {:timer, :storm, strike_ms()}
       ], s}
    else
      _ ->
        {[{:remove_aura, :self, @charged}], %{s | storm_from: nil, strikes: 0}}
    end
  end

  def on_timer(:landed, _data, ctx) do
    s = Context.state(ctx)

    case {Plot.runners(ctx, @challenge, s.runners), struck(s.strikes)} do
      {[], _} ->
        :ok

      {_runners, {:ok, n}} ->
        {[{:apply_aura, :self, @charged}], %{s | strikes: n}}

      {runners, :overload} ->
        Logger.debug("[Storm] the container overloaded on plot #{inspect(plot(ctx))}")

        near = Enum.filter(runners, &(&1.alive? and Plot.on?(ctx, &1)))

        {Enum.flat_map(near, &overloaded(&1, ctx)) ++ [{:remove_aura, :self, @charged}],
         %{s | strikes: 0}}
    end
  end

  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    {boosts, here} = Plot.aura_here(ctx, @challenge, @boost, s.boosted)
    {boosts ++ [{:timer, :watch, watch_ms()}], %{s | boosted: here}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # A player thrown off the platform by an overload: the challenge fails, Electric Knockback's
  # visual plays and the player flies onto the plot's ground away from the container.
  defp overloaded(%{guid: player, position: at}, ctx) do
    with %{position: {_, _, _} = container} <- Context.owner(ctx),
         %{} = area <- area(ctx) do
      [
        {:challenge, player, :fail, @challenge},
        {:visual, player, @knockback},
        {:push, player, thrown_to(container, at, area), flight: %{ms: 1_500, height: 6.0}}
      ]
    else
      _ -> [{:challenge, player, :fail, @challenge}]
    end
  end

  defp strike_units(ctx) do
    area = area(ctx)
    for u <- Context.creatures(ctx, @strike_unit), PlugChallenges.inside?(area, u.position), do: u
  end

  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]
  defp plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
  defp now, do: System.monotonic_time(:millisecond)
end

defmodule BezgelorWorld.Scripts.Housing.LightningStrike do
  @moduledoc """
  A Weather Control Station's Lightning Strike unit (Creature2 42365, invisible): it casts the
  lightning the Electrostatic Container's script asks for
  (`BezgelorWorld.Scripts.Housing.GroundingTheStorm`), and does nothing else.
  """
  use BezgelorWorld.Script, creature: [42_365], name: "LightningStrike"

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self,
        %{passive: true, stationary: true, untargetable: true, invulnerable: true}},
       {:auto_attack, :self, false}
     ], %{}}
  end
end
