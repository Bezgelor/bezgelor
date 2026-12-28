defmodule BezgelorWorld.Scripts.Housing.SuperBrawl do
  @moduledoc """
  Super Brawl! (challenge 1132), the challenge of the Boxing Gym (plug 521): twelve rounds in the ring, the last
  against Golrath the Unforgettable or Gorganus Rex, whose defeat completes it. P.A.P.P.I. (Creature2 65096)
  stands by the ring by `BezgelorWorld.Housing.PlugChallenges`; this module is its script.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: two whole runs recorded on the test
  server, a tour of the gym, and the client tables):

    * the clock starts at 15:00, and the first round when a player is in the ring;
    * a round's opponents arrive in a beam of green light in the half of the ring away from its entrance, each
      with a pose of its own (the client plays both, the rows' OnBirth action sets), and attack;
    * the next round comes 3 to 6 s after the last of them falls. P.A.P.P.I. announces it in a communicator box,
      and has a word of praise now and then for a knock-out;
    * who fights in which round (`card/0`): the two runs agree on seven of the twelve and differ in the others;
    * the opponents are at one level, whoever the player is;
    * a Health Powerup lies in the ring, and the ring's edge throws whoever touches the ropes back
      (`BezgelorWorld.Scripts.Housing.BoxingRopes`).

  The recorded runs are the public event the gym had before the challenge. Designed (docs/design/designed-values.md,
  "Housing plug challenges"): that the challenge plays the event's rounds, the places (`spots/0`,
  `health_spot/0`), the rounds of the three opponents neither run shows, when a used Health Powerup is back
  (`health_ms/0`), that a round waits until a living player of the challenge is in the ring, and that the opponents
  give no loot and no experience: the challenge's reward is what counts.

  Logs `[Brawl]`.
  """
  use BezgelorWorld.Script, creature: [65_096], name: "BoxingGymPappi"

  require Logger

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.Plot

  @challenge 1132
  @pappi 65_096
  @health 65_756
  @center_ring 65_165
  @hostile 218

  @freebot 65_140
  @mindquaker 65_144
  @golrath 65_149
  @crucifex 65_150
  @razorella 65_151
  @jabbit_punch 65_152
  @hope 65_153
  @mercy 65_154
  @murghderer 65_156
  @badpaddles 65_157
  @heartbreaker 65_158
  @spinesnapper 65_159
  @elda 65_160
  @rudo 65_162
  @gorganus 65_163

  # The levels: the least of each row (the recordings: every opponent at the same level, 20 in the client of the
  # time, against players who were well above it).
  @levels %{
    @mercy => 31,
    @murghderer => 31,
    @elda => 31,
    @rudo => 31,
    @golrath => 32,
    @gorganus => 32
  }

  # Round => who may fight in it. The Mindquaker's in the first, Freebot SMASH!'s and Murghderer's, whom neither
  # recording shows, and Broxx Spinesnapper's are where an opponent of the same kind fights.
  @card [
    [[@badpaddles], [@mindquaker], [@spinesnapper]],
    [[@jabbit_punch], [@crucifex], [@freebot]],
    [[@razorella]],
    [[@mercy], [@elda, @rudo], [@murghderer]],
    [[@jabbit_punch]],
    [[@hope]],
    [[@heartbreaker, @jabbit_punch]],
    [[@razorella, @crucifex], [@jabbit_punch, @crucifex]],
    [[@razorella, @badpaddles]],
    [[@mercy, @heartbreaker], [@mercy, @badpaddles]],
    [[@razorella, @elda, @rudo]],
    [[@golrath], [@gorganus]]
  ]

  # P.A.P.P.I.'s announcements, a round each.
  @announced [
    624_287,
    625_464,
    625_515,
    625_516,
    625_517,
    625_518,
    625_519,
    625_520,
    625_521,
    625_522,
    625_523,
    625_526
  ]
  @welcome 624_275
  @won 625_525
  @praise [625_505, 625_506, 625_507, 625_508, 625_509]
  @beaten [
    625_489,
    625_491,
    625_492,
    625_493,
    625_494,
    625_495,
    625_496,
    625_497,
    625_498,
    625_503
  ]

  # The ring's floor, 1.3 m up at its edges and 1.5 m in its middle, as offsets from the cell's centre and ground.
  @ring %{x: {-10.5, 11.5}, z: {-26.5, 10.5}, y: 1.0}
  @spots [{0.5, 1.5, -16.0}, {-3.0, 1.5, -15.0}, {4.0, 1.5, -15.0}]
  @health_spot {0.5, 1.4, -19.0}
  # The Center Ring, in the middle of the ring: the telegraphs of Off the Ropes, placed from it, lie along the ring's
  # sides and its far end, and reach some 5 m in from the ropes.
  @center {0.5, 1.5, -8.0}

  @doc "Challenge 1132."
  def challenge, do: @challenge

  @doc "P.A.P.P.I. (Creature2 65096)."
  def pappi, do: @pappi

  @doc "The Health Powerup (Creature2 65756) and the Center Ring (65165)."
  def health, do: @health
  def center_ring, do: @center_ring

  @doc "The twelve rounds: for each, the opponents who may fight in it, `[[creature2 id]]`."
  def card, do: @card

  @doc "Every opponent."
  def opponents, do: @card |> List.flatten() |> Enum.uniq() |> Enum.sort()

  @doc "An opponent's level."
  def level(id), do: Map.get(@levels, id, 30)

  @doc "Where a round's opponents arrive (a guess in the metres: the recordings show the half away from the entrance)."
  def spots, do: @spots

  @doc "Where the Health Powerup lies (a guess in the metres: a recording shows it at the far end), clear of the ropes."
  def health_spot, do: @health_spot

  @doc """
  Where the powerup's letters are: their model is centred on its origin, and in the recording they float over the head
  of a player who walks under them.
  """
  def health_sign do
    {x, y, z} = @health_spot
    {x, y + 2.0, z}
  end

  @doc "Where the Center Ring stands."
  def center, do: @center

  @doc "P.A.P.P.I.'s announcement of round `n` (from 1), a LocalizedText id."
  def announcement(n), do: Enum.at(@announced, n - 1)

  @doc "P.A.P.P.I.'s words for a player who starts, and for one who has won."
  def welcome, do: @welcome
  def won, do: @won

  @doc "How long after the last knock-out the next round comes (ms; the recordings: 3 to 6 s)."
  def pause_ms, do: 4_000

  @doc "How long after it was used a Health Powerup lies there again (ms; a guess)."
  def health_ms, do: 30_000

  @doc "One knock-out in how many P.A.P.P.I. has a word for (a guess: the recordings have it now and then)."
  def praise_one_in, do: 3

  @doc "How often P.A.P.P.I. looks at the ring (ms)."
  def watch_ms, do: 500

  @doc "Is an offset from the cell's centre and ground in the ring?"
  def in_ring?({x, y, z}) do
    {x0, x1} = @ring.x
    {z0, z1} = @ring.z
    x >= x0 and x <= x1 and z >= z0 and z <= z1 and y >= @ring.y
  end

  # -- hooks ----------------------------------------------------------------------------

  @impl true
  def on_load(_ctx), do: {Plot.bystander() ++ [{:timer, :watch, 0}], nil}

  @impl true
  def on_unload(_ctx), do: [{:despawn, {:spawned, :boxer}} | clear()]

  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx) when kind in [:plain, :activate] do
    if Context.challenge(ctx, player, @challenge) == nil,
      do: [{:challenge, player, :start, @challenge}, {:timer, {:started, player}, 0}],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # A Health Powerup was used (`HealthPowerup`).
  @impl true
  def on_signal(:healed, %{unit: unit, plot: plot}, ctx) do
    run = Context.state(ctx)

    if run != nil and plot == Plot.plot(ctx) and unit in Context.spawned(ctx, :health),
      do: {[{:despawn, unit}], %{run | health: Context.now(ctx) + health_ms()}},
      else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer(:watch, _data, ctx) do
    run = Context.state(ctx)
    runners = Plot.runners(ctx, @challenge, if(run, do: run.runners, else: []))
    {actions, run} = brawl(ctx, run, runners)
    run = if run, do: %{run | runners: Enum.map(runners, & &1.guid)}
    {actions ++ [{:timer, :watch, watch_ms()}], run}
  end

  # Started (not on cooldown, on its plot).
  def on_timer({:started, player}, _data, ctx) do
    if Context.challenge(ctx, player, @challenge) != nil, do: [says(player, @welcome)], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- the brawl ------------------------------------------------------------------------

  # The state: nil with nobody running, else the rounds `beaten`, the `card` of this run, whether a round is
  # `out?`, the time the next one comes `at`, when a Health Powerup comes (`health`; nil while one lies there),
  # and the runners who are `down`.
  defp brawl(_ctx, nil, []), do: {[], nil}

  defp brawl(ctx, nil, _runners) do
    now = Context.now(ctx)

    ring =
      {:spawn, @center_ring, Plot.place(ctx, @center),
       keep_height: true, tag: :ring, script_data: Plot.data(ctx)}

    {[ring],
     %{
       beaten: 0,
       card: Enum.map(@card, &Enum.random/1),
       out?: false,
       at: now,
       health: now,
       down: [],
       runners: []
     }}
  end

  defp brawl(ctx, %{out?: true} = run, runners) do
    cond do
      Plot.alive(ctx, :boxer) == [] -> round_over(ctx, run, runners)
      runners == [] -> over(ctx)
      true -> ringside(ctx, run, runners)
    end
  end

  defp brawl(ctx, _run, []), do: over(ctx)

  defp brawl(ctx, run, runners) do
    {actions, run} = ringside(ctx, run, runners)

    if Context.now(ctx) >= run.at and Enum.any?(runners, &(&1.alive? and in_ring?(ctx, &1))) do
      {actions ++ arrive(ctx, run, runners), %{run | out?: true}}
    else
      {actions, run}
    end
  end

  defp in_ring?(ctx, %{position: position}), do: in_ring?(Plot.offset(ctx, position))

  defp over(ctx) do
    Logger.debug("[Brawl] the brawl ends on plot #{inspect(Plot.plot(ctx))}")
    {[{:despawn, {:alive, {:spawned, :boxer}}} | clear()], nil}
  end

  defp clear, do: [{:despawn, {:spawned, :health}}, {:despawn, {:spawned, :ring}}]

  # The last opponent of a round is down. The final one's defeat has completed the challenge of whoever fought
  # them; it does for the others who run it here.
  defp round_over(ctx, run, runners) do
    beaten = run.beaten + 1
    Logger.debug("[Brawl] round #{beaten} is won on plot #{inspect(Plot.plot(ctx))}")

    if beaten == length(@card) do
      won = for guid <- run.runners, do: says(guid, @won)
      {over, nil} = over(ctx)
      {for(p <- runners, do: {:challenge, p.guid, {:advance, 1}, @challenge}) ++ won ++ over, nil}
    else
      praise =
        if :rand.uniform(praise_one_in()) == 1,
          do: for(p <- runners, do: says(p.guid, Enum.random(@praise))),
          else: []

      {praise, %{run | beaten: beaten, out?: false, at: Context.now(ctx) + pause_ms()}}
    end
  end

  defp arrive(ctx, run, runners) do
    announced = for p <- runners, do: says(p.guid, announcement(run.beaten + 1))

    for {id, spot} <- Enum.zip(Enum.at(run.card, run.beaten), @spots) do
      {:spawn, id, Plot.place(ctx, spot),
       keep_height: true,
       level: level(id),
       faction: @hostile,
       aggro: true,
       birth: true,
       experience: false,
       yaw: :math.pi(),
       tag: :boxer}
    end ++ announced
  end

  # The Health Powerup, and P.A.P.P.I.'s word for a player who has just been beaten.
  defp ringside(ctx, run, runners) do
    {lay, run} =
      if run.health != nil and Context.now(ctx) >= run.health,
        do:
          {[
             {:spawn, @health, Plot.place(ctx, health_sign()),
              keep_height: true, tag: :health, script_data: Plot.data(ctx)}
           ], %{run | health: nil}},
        else: {[], run}

    down = for p <- runners, not p.alive?, do: p.guid

    {lay ++ for(guid <- down -- run.down, do: says(guid, Enum.random(@beaten))),
     %{run | down: down}}
  end

  defp says(player, text), do: {:talking_head, player, {:text, text, @pappi}}
end

defmodule BezgelorWorld.Scripts.Housing.HealthPowerup do
  @moduledoc """
  The Boxing Gym's Health Powerup (Creature2 65756): a hurt player who walks into it gets Replenish Health (Spell4
  75204: 35% of their most health), and it is gone until P.A.P.P.I. lays another
  (`BezgelorWorld.Scripts.Housing.SuperBrawl`). Designed: how near a player comes to it.
  """
  # (range_height: down from its letters to who walks under them, SuperBrawl.health_sign/0)
  use BezgelorWorld.Script,
    creature: [65_756],
    range: 1.5,
    range_height: -1.5,
    sweep: true,
    name: "HealthPowerup"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.{Plot, SuperBrawl}

  @replenish 75_204

  @doc "Spell4 75204, Replenish Health."
  def replenish, do: @replenish

  @impl true
  def on_load(_ctx), do: {Plot.bystander(%{untargetable: true}), %{used?: false}}

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    if p.alive? and p.health < p.max_health and not Context.state(ctx).used? do
      {[
         # (the player's own cast: the powerup is gone at once)
         {:apply_aura, player, @replenish},
         {:signal, {:creature_id, SuperBrawl.pappi()}, :healed,
          %{unit: Context.owner(ctx).guid, plot: Plot.plot(ctx)}}
       ], %{used?: true}}
    else
      :ok
    end
  end
end

defmodule BezgelorWorld.Scripts.Housing.BoxingRopes do
  @moduledoc """
  The Boxing Gym's Center Ring (Creature2 65165), invisible in the middle of the ring while a Super Brawl! runs
  (`BezgelorWorld.Scripts.Housing.SuperBrawl`): it holds Off the Ropes (Spell4 75272), whose three rectangles lie
  along the sides and the far end of the ring, and which looks every half second (its channelPulseTime) at who is in
  them. The rectangles reach past the ring's entrance, so only who stands as high as the ring's floor counts. A
  player is pulled back in; an opponent is thrown back, takes half as much damage again for 4 s (75282), and cannot be
  thrown again for 15 s, as the spell's text says: this script leaves them out of the cast until then.
  """
  use BezgelorWorld.Script, creature: [65_165], name: "BoxingRopes"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.{Plot, SuperBrawl}

  @ropes 75_272
  @open 75_282

  @doc "Spell4 75272, Off the Ropes, and 75282, which leaves an opponent open to more damage."
  def ropes, do: @ropes
  def open, do: @open

  @doc "How often the ropes look at who touches them (ms: the spell's channelPulseTime)."
  def pulse_ms, do: 500

  @doc "How long after a throw an opponent stands still, open to more damage (ms: the throw's 500 ms and the 4 s of Spell4 75282)."
  def open_ms, do: 4_600

  @doc "How long an opponent is not thrown again (ms: the text and the duration of Spell4 75274)."
  def spared_ms, do: 15_000

  @impl true
  def on_load(_ctx), do: {Plot.bystander(%{untargetable: true}) ++ [hold([])], []}

  @impl true
  def on_spell_hit(@ropes, hit, ctx) do
    spared = Context.state(ctx)

    thrown =
      for guid <- hit,
          guid not in spared,
          %{creature_id: id} <- [Context.creature(ctx, guid)],
          id in SuperBrawl.opponents(),
          do: guid

    if thrown == [] do
      :ok
    else
      again = for guid <- thrown, do: {:timer, {:again, guid}, spared_ms() - open_ms()}
      {[{:timer, :hold, open_ms()} | again], thrown ++ spared}
    end
  end

  def on_spell_hit(_spell, _hit, _ctx), do: :ok

  # The cast held on is stopped and held again without those who are spared. Not before the last one thrown can move
  # again: to stop it would take the damage they are open to from them.
  @impl true
  def on_timer(:hold, _data, ctx), do: [{:stop_casting, :self}, hold(Context.state(ctx))]

  def on_timer({:again, guid}, _data, ctx),
    do: {[{:timer, :hold, open_ms()}], List.delete(Context.state(ctx), guid)}

  def on_timer(_name, _data, _ctx), do: :ok

  defp hold(spared),
    do:
      {:cast, :self, @ropes, :self,
       repeat_ms: pulse_ms(), quiet_repeats: true, spared: spared, max_height: 1.0}
end
