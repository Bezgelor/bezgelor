defmodule BezgelorWorld.Scripts.Housing.IceShapersPrize do
  @moduledoc """
  Ice-Shaper's Prize (challenge 1135), the challenge of Ice-Shaper's Lair (plug 551): "Collect Ice-Shaper's prized
  snow formations by jumping through them before time runs out!", 15 of them. Ice-Shaper (Creature2 73005) and his
  cyclones (73006) stand in the lair by `BezgelorWorld.Housing.PlugChallenges`; this module is Ice-Shaper's script,
  `BezgelorWorld.Scripts.Housing.IceShapersSquall` the cyclones' and `BezgelorWorld.Scripts.Housing.SnowFormation`
  the snow's (73007).

  What the client tables say (docs/research/2026-12-19-housing-plug-challenges.md; no recording of it is known):

    * the plug's text: Ice-Shaper "challenges you to ascend to the pinnacle of his icy lair by riding frozen
      cyclones";
    * his spell Summon Snow (Spell4 83904, a 1.5 s cast) takes two of the lair's snow positions at random;
    * a snow formation melts (83920): after half a second it shrinks for 7 s, to a fifth of its size;
    * a cyclone throws a player (Snow Blast, 83902): 20 to 35 m away from it, up an arc of 55 m, and for 5 s a fall
      does no harm. The lair's three pinnacles are 22, 37 and 46 m high;
    * the challenge has no flag for a start of its own, as Rider on the Storm, Stomping Grounds and the others that
      start with the first thing that counts, and the client offers no use of Ice-Shaper.

  Designed (docs/design/designed-values.md, "Housing plug challenges"): so the first snow formation a player gets
  starts it; Ice-Shaper summons snow for as long as a living player is on the plot, every `summon_ms/0`; the snow
  positions (`positions/0`), the cyclones' places, one before each pinnacle, and the clock.

  Logs `[IceShaper]`.
  """
  use BezgelorWorld.Script, creature: [73_005], name: "IceShaper"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.Plot

  @challenge 1135
  @ice_shaper 73_005
  @squall 73_006
  @formation 73_007
  @summon 83_904
  @melt 83_920
  @blast 83_902
  @greeting 741_996

  # The snow positions, as offsets from the cell's centre and ground: on the open ground, on ledges of the
  # pinnacles, on the tops of the three and on the bridge between the two higher ones. Each is a place to stand on
  # with the sky or a high roof above it, by the cell's collision meshes.
  @positions [
    {6.0, 0.0, 10.0},
    {-6.0, 0.0, 1.0},
    {-8.0, 0.0, 8.0},
    {11.0, 0.0, 7.0},
    {-8.0, 0.0, -2.0},
    {13.0, 0.0, 1.0},
    {-6.0, 0.0, -6.5},
    {3.0, 0.0, -3.0},
    {5.2, 17.5, -13.2},
    {-5.8, 13.9, -15.2},
    {-2.2, 22.2, -14.2},
    {7.8, 28.0, -13.2},
    {-5.2, 17.7, 20.2},
    {5.2, 23.0, 18.2},
    {7.0, 22.4, 23.0},
    {-5.8, 36.6, 15.2},
    {-10.0, 36.6, 13.0},
    {-8.0, 36.5, 20.0},
    {-3.2, 42.2, -1.8},
    {-0.8, 46.0, -15.2},
    {5.0, 46.1, -12.0},
    {-6.0, 45.7, -12.0},
    {5.0, 45.9, -19.0},
    {-5.0, 45.7, -20.0}
  ]

  @doc "Challenge 1135."
  def challenge, do: @challenge

  @doc "Ice-Shaper (Creature2 73005), his cyclone (73006) and a snow formation (73007)."
  def ice_shaper, do: @ice_shaper
  def squall, do: @squall
  def formation, do: @formation

  @doc "Spell4 83904 Summon Snow, 83920 Snow Melt and 83902 Snow Blast."
  def summon, do: @summon
  def melt, do: @melt
  def blast, do: @blast

  @doc "Where snow may form, as offsets from the cell's centre and ground (a guess)."
  def positions, do: @positions

  @doc "How long Summon Snow takes (ms: its row's cast time), and how many formations it brings."
  def summon_cast_ms, do: 1_500
  def summoned, do: 2

  @doc "How often Ice-Shaper summons snow (ms; a guess)."
  def summon_ms, do: 4_000

  @doc "How long a snow formation lasts (ms: Snow Melt's delay and duration)."
  def melt_ms, do: 7_500

  @impl true
  def on_load(_ctx), do: Plot.bystander() ++ [{:timer, :summon, summon_ms()}]

  @impl true
  def on_unload(_ctx), do: [{:despawn, {:spawned, :snow}}]

  @impl true
  def on_timer(:summon, _data, ctx) do
    again = {:timer, :summon, summon_ms()}

    if Enum.any?(Context.players(ctx), &(&1.alive? and Plot.on?(ctx, &1))),
      do: [
        {:cast, :self, @summon, :self, visual_only: true},
        {:timer, :snow, summon_cast_ms()},
        again
      ],
      else: [again]
  end

  def on_timer(:snow, _data, ctx) do
    taken = for u <- Plot.alive(ctx, :snow), do: u.position

    free =
      for offset <- @positions,
          at = Plot.place(ctx, offset),
          Enum.all?(taken, &(Context.distance(&1, at) > 1.0)),
          do: at

    for at <- Enum.take_random(free, summoned()) do
      {:spawn, @formation, at, keep_height: true, tag: :snow, script_data: Plot.data(ctx)}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # A player's first snow formation started the challenge (`SnowFormation`).
  @impl true
  def on_signal(:started, %{plot: plot}, ctx) do
    if plot == Plot.plot(ctx), do: [{:say, :self, {:line, @greeting}}], else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.Housing.IceShapersSquall do
  @moduledoc """
  A frozen cyclone of Ice-Shaper's Lair (Creature2 73006, drawn 4 m in radius): it casts Snow Blast at a living
  player who gets into it, which throws them away from it, high enough for the pinnacle behind them
  (`BezgelorWorld.Scripts.Housing.IceShapersPrize`). The player's own client flies the throw
  (`BezgelorWorld.Spell.SupportEffects`). It throws whether or not the player runs the challenge, as the
  Whirlwind's funnel does (designed).
  """
  use BezgelorWorld.Script, creature: [73_006], range: 3.0, sweep: true, name: "IceShapersSquall"

  require Logger

  alias BezgelorWorld.Scripts.Housing.{IceShapersPrize, Plot}

  @impl true
  def on_load(_ctx), do: Plot.bystander(%{untargetable: true})

  @impl true
  def on_enter_range(%{guid: player, alive?: true}, _ctx) do
    Logger.debug("[IceShaper] a cyclone throws #{player}")
    [{:apply_aura, player, IceShapersPrize.blast(), :self}]
  end

  def on_enter_range(_player, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.Housing.SnowFormation do
  @moduledoc """
  A snow formation of Ice-Shaper's Lair (Creature2 73007, a snowball 2 m in radius): it melts and is gone after
  `IceShapersPrize.melt_ms/0`; a player who jumps through it before gets it, which counts one for Ice-Shaper's
  Prize, and the first one starts it (`BezgelorWorld.Scripts.Housing.IceShapersPrize`).
  """
  use BezgelorWorld.Script,
    creature: [73_007],
    range: 2.5,
    range_height: 1.0,
    sweep: true,
    name: "SnowFormation"

  require Logger

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.{IceShapersPrize, Plot}

  @impl true
  def on_load(_ctx) do
    {Plot.bystander(%{untargetable: true}) ++
       [
         {:apply_aura, :self, IceShapersPrize.melt()},
         {:timer, :melted, IceShapersPrize.melt_ms()}
       ], %{taken?: false}}
  end

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    challenge = IceShapersPrize.challenge()

    cond do
      not p.alive? or Context.state(ctx).taken? ->
        :ok

      Context.challenge(ctx, player, challenge) != nil ->
        Logger.debug("[IceShaper] #{player} gets a snow formation")
        {[{:challenge, player, {:advance, 1}, challenge}, {:despawn, :self}], %{taken?: true}}

      # The first one starts the challenge where it may start (its plot, off cooldown) and counts; the snow is gone
      # only if the challenge now runs.
      true ->
        [
          {:challenge, player, :start, challenge},
          {:challenge, player, {:advance, 1}, challenge},
          {:timer, {:started, player}, 0}
        ]
    end
  end

  @impl true
  def on_timer(:melted, _data, _ctx), do: [{:despawn, :self}]

  def on_timer({:started, player}, _data, ctx) do
    if Context.challenge(ctx, player, IceShapersPrize.challenge()) != nil and
         not Context.state(ctx).taken? do
      Logger.debug("[IceShaper] #{player} starts Ice-Shaper's Prize")

      {[
         {:signal, {:creature_id, IceShapersPrize.ice_shaper()}, :started,
          %{plot: Plot.plot(ctx)}},
         {:despawn, :self}
       ], %{taken?: true}}
    else
      :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
