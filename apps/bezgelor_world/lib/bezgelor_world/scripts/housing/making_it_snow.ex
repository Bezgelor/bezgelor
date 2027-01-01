defmodule BezgelorWorld.Scripts.Housing.MakingItSnow do
  @moduledoc """
  Making It Snow (Protostar Style) (challenge 1119), the challenge of the Protostar Snowfield (plug
  529): "Build snowballs to maximum volume and explode them to increase the snowfall to a Protostar
  level of quality", 3 in 2:45. Its Ice Crystal Translocator and Detonator stand on the plot by
  `BezgelorWorld.Housing.PlugChallenges`; this module is the Detonator's script (Creature2 68837),
  which keeps the snow piles and the ball.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: a recording, and the client
  tables):

    * picking up the Protostar Ice Crystal Translocator (68906) starts it and gives the player the
      device (Spell4 77840, with a bar of two abilities); it is seen only by who is not running it;
    * Vacuum Snow (77845) takes a quarter of the health of up to 3 Snow Piles (68681) in front of the
      player each second; a pile vacuumed up gives a stack of Snow Storage (77849, 5 at most, 15 s);
    * Blow Snow (77846) uses one stack a second and inflates the Enhanced Snowfield (68827, the ball)
      in front of the player (77847: 1.334 times larger, 10 times at most, 60 s);
    * "At 10 stacks the Enhanced Snowfield may be detonated to create snowfall": the Detonator, by a
      fir, explodes it (77923), which counts one, and more snow falls after each (68968). It offers
      its use only while the ball is full (the recording, 1:08.5 and 1:08.8: the same view without and
      with the cog, as the ball takes its last breath of snow);
    * a pile shrinks as it is vacuumed up and is gone with the last of it (0:24).

  Every breath of snow and every quarter taken from a pile stays an application of its own
  (`BezgelorWorld.Spell.Auras`), by which the client draws the unit larger or smaller; the script keeps
  the size so far (`size/2`) for a client that is sent the unit later. Each breath leaves the ball 60 s
  after it was blown, so the ten of a full ball fall within a minute; a ball with none left is
  replaced by a new, small one.

  Designed (docs/design/designed-values.md, "Housing plug challenges"): the places and number of the
  piles (`piles/0`) and how soon one comes back (`pile_ms/0`); the ball's place (`ball_spot/0`) and how
  soon the next one lies there (`ball_ms/0`); the Detonator is shown in use to who
  runs the challenge until the ball is full (`ServerUnitInUse`, a guess at how its use was withheld); an
  explosion counts for who used the Detonator; the snowfall stays `linger_ms/0` after the last run; the
  Protostar Snowblowers' rounds (`rounds/0`). The piles are spawned
  hostile to players (faction 218: Vacuum Snow harms, so it takes only what its caster can fight), the
  ball with its own faction (219, friendly: Blow Snow takes friends, and Vacuum Snow leaves the ball
  alone); none of them fights, and they give no loot or experience.

  Logs `[Snowfield]`.
  """
  use BezgelorWorld.Script, creature: [68_837], name: "SnowfieldDetonator"

  require Logger

  alias BezgelorProtocol.Packets.World.ServerUnitInUse
  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context

  @challenge 1119
  @detonator 68_837
  @translocator 68_906
  @pile 68_681
  @ball 68_827
  @snowfall 68_968
  @snowblower 68_624
  @device 77_840
  @storage 77_849
  @inflate 77_847
  @vacuumed 77_914
  @explode 77_923
  @hostile 218

  # Four heaps of three, clear of the cell's rocks, trees and snowblower: offsets from its centre and
  # ground.
  @piles for {x, y, z} <- [
               {-9.5, -0.45, 1.5},
               {-0.5, -0.5, -9.5},
               {9.0, -0.4, 6.5},
               {10.5, -0.5, -11.0}
             ],
             {dx, dz} <- [{-1.1, 0.0}, {1.1, 0.0}, {0.0, 1.6}],
             do: {Float.round(x + dx, 2), y, Float.round(z + dz, 2)}

  @ball_spot {3.0, -0.1, 0.5}

  # The Snowblowers' rounds: three triangles.
  @rounds [
    [{-10.5, -0.5, -11.0}, {-3.0, -0.5, -12.0}, {-10.5, -0.5, -4.5}],
    [{12.0, -0.5, 10.5}, {4.0, -0.5, 12.5}, {5.5, -0.3, 6.0}],
    [{-12.5, -0.5, 5.0}, {-12.5, -0.5, -2.0}, {-6.0, -0.4, 3.0}]
  ]

  @doc "Challenge 1119."
  def challenge, do: @challenge

  @doc "The Detonator (Creature2 68837) and the Protostar Ice Crystal Translocator (68906)."
  def detonator, do: @detonator
  def translocator, do: @translocator

  @doc "The Snow Pile (68681), the ball (68827), the snowfall (68968) and the Snowblower (68624)."
  def pile, do: @pile
  def ball, do: @ball
  def snowfall, do: @snowfall
  def snowblower, do: @snowblower

  @doc "Spell4 77840: the Translocator a running player holds."
  def device, do: @device

  @doc "Spell4 77849, Snow Storage, and 77847, Inflate."
  def storage, do: @storage
  def inflate, do: @inflate

  @doc "Where the snow piles lie (offsets; a guess)."
  def piles, do: @piles

  @doc "Where the ball lies (an offset; a guess)."
  def ball_spot, do: @ball_spot

  @doc "The Snowblowers' rounds (offsets; a guess)."
  def rounds, do: @rounds

  @doc "The Inflate stacks of a full ball (the client's text: 10)."
  def full, do: 10

  @doc """
  The size of a unit with `stacks` of Inflate or Vacuumed, as the client draws it: the spells' own
  factor (Spell4Effects 18: 1.334 and 0.667) for each, and no more than ten times (the client's
  limit, 0x1405b9160).
  """
  def size(@inflate, stacks), do: min(:math.pow(1.334, stacks), 10.0)
  def size(@vacuumed, stacks), do: :math.pow(0.667, stacks)

  @doc "Spell4 77914, Vacuumed: a pile's quarter gone."
  def vacuumed, do: @vacuumed

  @doc "How long after a pile was vacuumed up another lies there (ms; a guess)."
  def pile_ms, do: 8_000

  @doc "How long the ball's explosion takes (ms), and how long after it the next ball lies there."
  def explode_ms, do: 1_000
  def ball_ms, do: 3_000

  @doc "How long the added snowfall stays after the last run (ms)."
  def linger_ms, do: 30_000

  @doc "How often the field looks at its piles and its runs (ms)."
  def watch_ms, do: 500

  # -- hooks ----------------------------------------------------------------------------

  @impl true
  def on_load(ctx) do
    if area(ctx) do
      {[
         {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
         {:auto_attack, :self, false},
         {:timer, :watch, watch_ms()}
       ] ++
         ball_actions(ctx) ++
         Enum.flat_map(0..(length(@piles) - 1), &pile_actions(ctx, &1)) ++
         Enum.flat_map(Enum.with_index(@rounds), &blower_actions(ctx, &1)),
       %{
         runners: MapSet.new(),
         refill: %{},
         exploding: false,
         snow: 0,
         idle_since: nil,
         blown: 0,
         vacuumed: %{}
       }}
    else
      {[], nil}
    end
  end

  @impl true
  def on_unload(ctx) do
    case Context.state(ctx) do
      %{runners: runners} ->
        for(i <- 0..(length(@piles) - 1), do: {:despawn, {:spawned, {:pile, i}}}) ++
          for(i <- 0..(length(@rounds) - 1), do: {:despawn, {:spawned, {:blower, i}}}) ++
          [{:despawn, {:spawned, :ball}}, {:despawn, {:spawned, :snowfall}}] ++
          Enum.flat_map(runners, &put_down/1)

      _ ->
        :ok
    end
  end

  # The Translocator was picked up (`IceCrystalTranslocator`).
  @impl true
  def on_signal(:picked_up, %{player: player, plot: plot}, ctx) do
    s = Context.state(ctx)

    if plot == plot(ctx),
      do:
        {in_use(ctx, [player], s.blown < full()),
         %{s | runners: MapSet.put(s.runners, player), idle_since: nil}},
      else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # Detonate: a full ball explodes, and counts one.
  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx) when kind in [:plain, :activate] do
    s = Context.state(ctx)

    with false <- s.exploding,
         true <- Context.challenge(ctx, player, @challenge) != nil,
         [ball | _] <- Context.spawned(ctx, :ball),
         true <- Context.stacks(ctx, ball, @inflate) >= full() do
      Logger.debug("[Snowfield] #{player} detonated the ball, plot #{inspect(plot(ctx))}")

      {[
         {:cast, ball, @explode, ball},
         {:challenge, player, {:advance, 1}, @challenge},
         {:timer, :exploded, explode_ms()}
       ] ++ in_use(ctx, s.runners, true), %{s | exploding: true, blown: 0}}
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # (no more than one snowfall for each of a run's three balls)
  @impl true
  def on_timer(:exploded, _data, ctx) do
    s = Context.state(ctx)

    snow =
      if s.snow < 3,
        do: [
          {:spawn, @snowfall, PlugChallenges.place(@ball_spot, area(ctx)),
           keep_height: true, tag: :snowfall},
          # (no spell takes it: it lies where the ball does, and would grow in the ball's place)
          {:set_flags, {:spawned, :snowfall}, Map.put(scenery(), :untargetable, true)}
        ],
        else: []

    {[{:despawn, {:spawned, :ball}}, {:timer, :ball, ball_ms()}] ++ snow,
     %{s | snow: min(s.snow + 1, 3)}}
  end

  def on_timer(:ball, _data, ctx),
    do: {ball_actions(ctx), %{Context.state(ctx) | exploding: false}}

  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    now = Context.now(ctx)
    ended = for p <- s.runners, Context.challenge(ctx, p, @challenge) == nil, do: p
    s = %{s | runners: MapSet.difference(s.runners, MapSet.new(ended))}
    {snow_actions, s} = melt(s, now)
    {pile_actions, s} = refill(ctx, s, now)
    {ball_actions, s} = weigh(ctx, s)
    {shrink_actions, s} = shrink(ctx, s)

    {Enum.flat_map(ended, &put_down/1) ++
       snow_actions ++
       pile_actions ++ ball_actions ++ shrink_actions ++ [{:timer, :watch, watch_ms()}], s}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp put_down(player), do: [{:remove_aura, player, @device}, {:remove_aura, player, @storage}]

  # The ball's size since the last look: full, it can be detonated; small again, it cannot.
  defp weigh(_ctx, %{exploding: true} = s), do: {[], s}

  defp weigh(ctx, s) do
    ball = ctx |> Context.spawned(:ball) |> List.first()
    blown = if ball, do: Context.stacks(ctx, ball, @inflate), else: 0

    if blown != s.blown,
      do:
        Logger.debug(
          "[Snowfield] the ball is at #{blown} of #{full()}, plot #{inspect(plot(ctx))}"
        )

    sizes =
      cond do
        blown == s.blown -> []
        # Its last breath is gone: a new one lies there, small for a client that came later too, which was
        # sent the size and none of the breaths to take off.
        blown == 0 -> [{:despawn, {:spawned, :ball}} | ball_actions(ctx)]
        true -> [{:keep_scale, ball, size(@inflate, blown)}]
      end

    use =
      if blown >= full() != s.blown >= full(),
        do: in_use(ctx, s.runners, blown < full()),
        else: []

    {sizes ++ use, %{s | blown: blown}}
  end

  # The piles' sizes since the last look.
  defp shrink(ctx, s) do
    now =
      for i <- 0..(length(@piles) - 1),
          pile <- Context.spawned(ctx, {:pile, i}),
          stacks = Context.stacks(ctx, pile, @vacuumed),
          stacks > 0,
          into: %{},
          do: {pile, stacks}

    {for(
       {pile, stacks} <- now,
       s.vacuumed[pile] != stacks,
       do: {:keep_scale, pile, size(@vacuumed, stacks)}
     ), %{s | vacuumed: now}}
  end

  defp in_use(ctx, players, in_use),
    do: for(p <- players, do: {:packet, p, %ServerUnitInUse{unit_id: ctx.owner, in_use: in_use}})

  defp melt(s, now) do
    cond do
      MapSet.size(s.runners) > 0 or s.snow == 0 -> {[], %{s | idle_since: nil}}
      s.idle_since == nil -> {[], %{s | idle_since: now}}
      now - s.idle_since < linger_ms() -> {[], s}
      true -> {[{:despawn, {:spawned, :snowfall}}], %{s | snow: 0, idle_since: nil}}
    end
  end

  defp refill(ctx, s, now) do
    Enum.reduce(0..(length(@piles) - 1), {[], s}, fn i, {actions, s} ->
      at = s.refill[i]

      cond do
        alive?(ctx, {:pile, i}) -> {actions, s}
        at == nil -> {actions, put_in(s.refill[i], now + pile_ms())}
        now < at -> {actions, s}
        true -> {actions ++ pile_actions(ctx, i), %{s | refill: Map.delete(s.refill, i)}}
      end
    end)
  end

  defp alive?(ctx, tag),
    do: Enum.any?(Context.spawned(ctx, tag), &match?(%{alive?: true}, Context.creature(ctx, &1)))

  defp pile_actions(ctx, i) do
    [
      {:despawn, {:spawned, {:pile, i}}},
      {:spawn, @pile, PlugChallenges.place(Enum.at(@piles, i), area(ctx)),
       keep_height: true, tag: {:pile, i}, faction: @hostile, yaw: i * 1.0},
      {:set_flags, {:spawned, {:pile, i}}, Map.delete(scenery(), :invulnerable)},
      {:auto_attack, {:spawned, {:pile, i}}, false}
    ]
  end

  defp ball_actions(ctx) do
    [
      {:spawn, @ball, PlugChallenges.place(@ball_spot, area(ctx)), keep_height: true, tag: :ball},
      {:set_flags, {:spawned, :ball}, scenery()},
      {:auto_attack, {:spawned, :ball}, false}
    ]
  end

  defp blower_actions(ctx, {round, i}) do
    points = Enum.map(round, &PlugChallenges.place(&1, area(ctx)))

    [
      {:spawn, @snowblower, hd(points), keep_height: true, tag: {:blower, i}},
      {:set_flags, {:spawned, {:blower, i}}, scenery() |> Map.delete(:stationary)},
      {:patrol, {:spawned, {:blower, i}}, points, speed: 1.5, pause_ms: 2_000}
    ]
  end

  defp scenery,
    do: %{
      passive: true,
      stationary: true,
      invulnerable: true,
      never_fights: true,
      no_loot: true,
      no_experience: true
    }

  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]

  @doc false
  def plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end

defmodule BezgelorWorld.Scripts.Housing.IceCrystalTranslocator do
  @moduledoc """
  The Protostar Snowfield's Ice Crystal Translocator (Creature2 68906): picking it up starts Making It
  Snow and gives the player the device (Spell4 77840, with its bar). It is out of the view of a player
  who runs the challenge (its visibility prerequisite 36516: 1119 not active) and back when the run is over.
  """
  use BezgelorWorld.Script, creature: [68_906], name: "IceCrystalTranslocator"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.MakingItSnow

  @impl true
  def on_load(_ctx),
    do: [
      {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, :self, false}
    ]

  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx) when kind in [:plain, :activate] do
    if Context.challenge(ctx, player, MakingItSnow.challenge()) == nil,
      do: [
        {:challenge, player, :start, MakingItSnow.challenge()},
        {:timer, {:held, player}, 0}
      ],
      else: [{:apply_aura, player, MakingItSnow.device()}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Started without this unit (the client's Start or Retry, a share): as its use does.
  @impl true
  def on_signal(:challenge_started, %{player: player, challenge: id}, _ctx),
    do: if(id == MakingItSnow.challenge(), do: [{:timer, {:held, player}, 0}], else: :ok)

  def on_signal(_name, _data, _ctx), do: :ok

  # Started (not on cooldown, on its plot): the device, and the field hears of it.
  @impl true
  def on_timer({:held, player}, _data, ctx) do
    if Context.challenge(ctx, player, MakingItSnow.challenge()) != nil,
      do: [
        {:apply_aura, player, MakingItSnow.device()},
        {:signal, {:creature_id, MakingItSnow.detonator()}, :picked_up,
         %{player: player, plot: MakingItSnow.plot(ctx)}},
        {:hide_from, player, :self},
        {:timer, {:back, player}, MakingItSnow.watch_ms()}
      ],
      else: :ok
  end

  def on_timer({:back, player}, _data, ctx) do
    if Context.challenge(ctx, player, MakingItSnow.challenge()) == nil,
      do: [{:show_to, player, :self}],
      else: [{:timer, {:back, player}, MakingItSnow.watch_ms()}]
  end

  def on_timer(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.Housing.SnowPile do
  @moduledoc """
  A Snow Pile of the Protostar Snowfield (Creature2 68681, `BezgelorWorld.Scripts.Housing.MakingItSnow`):
  vacuumed up, it gives the player who did it a stack of Snow Storage (Spell4 77849: "creating stacks of
  Snow Storage when a pile is completely vacuumed up"). It is gone at once: what shrank it (77914)
  ends with its death, so what was left of it would lie there at its full size.
  """
  use BezgelorWorld.Script, creature: [68_681], name: "SnowPile"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.MakingItSnow

  @impl true
  def on_death(killer, ctx) when is_integer(killer) do
    if Context.player(ctx, killer) != nil and
         Context.challenge(ctx, killer, MakingItSnow.challenge()) != nil,
       do: [{:apply_aura, killer, MakingItSnow.storage()}, {:despawn, :self}],
       else: [{:despawn, :self}]
  end

  def on_death(_killer, _ctx), do: [{:despawn, :self}]
end
