defmodule BezgelorWorld.Scripts.Housing.SquirgRun do
  @moduledoc """
  Squirg Run (challenge 1136), the challenge of the Zombie Playground (plug 560): "Eliminate all of the squirg
  zombies using the correct elements as fast as you can!" The Shady Skull (Creature2 75266) stands in the playground
  by `BezgelorWorld.Housing.PlugChallenges`; this module is its script.

  What the client tables and the plug's cell say (docs/research/2026-12-19-housing-plug-challenges.md; no recording
  of it is known):

    * using the Shady Skull starts it; the client shows the skull only to a player who neither runs the challenge
      nor waits for its cooldown (its AnimState prerequisite);
    * the cell's four corners are the elemental stations: fire, water, lightning and acid, each with its light and
      its machine. A player takes the element's aura (Spell4 87320 to 87323): 30 s, 3 m about them, one at a time,
      with an effect worth all of a target's health;
    * four invisible units (75289 to 75292, "Zombie Playground Fire Visual" and so on) draw the look of the elements'
      auras, a globe in the element's colour: they mark the stations;
    * the zombies are weak to fire (75247), to water (75263), to lightning (75264) and to acid (75265), by their
      rows' descriptions;
    * a hazard (75246) blinds whoever is in its circle of 5 m and takes their element away (87325). The blindness has
      no end of its own: it lasts as long as the player is in the circle;
    * a spell takes everyone out of the arena to the residence's landing pad (87368, WorldLocation2 17419).

  Designed (docs/design/designed-values.md, "Housing plug challenges"): an element kills the zombies weak to it
  within its aura's range, and harms no other; the zombies are fought as any enemy besides. There are `zombies/0`
  of them, a quarter of each kind, first one of each and then in a random order, through the gates in the middle of the four sides
  (`gates/0`), at the pace of `first_ms/0` and `next_ms/0`, no more than `out_at_once/0` at a time. Where the
  hazards are (`hazards/0`), the clock, and that the way out is taken when a run has ended, won or lost.

  The tracker shows no count, so the run is counted here: one for all of them
  (`BezgelorWorld.Challenge` leaves their kills out).

  Logs `[SquirgRun]`.
  """
  use BezgelorWorld.Script, creature: [75_266], name: "ShadySkull"

  require Logger

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.Plot

  @challenge 1136
  @skull 75_266
  @hazard 75_246
  @hazard_aura 87_325
  @hint 759_913
  @landing 17_419

  # Element => its aura, the zombie weak to it, the unit whose globe marks its station and the station, on the floor of
  # the corner whose light and machine the cell draws for it.
  @elements %{
    fire: %{aura: 87_320, zombie: 75_247, globe: 75_289, station: {-7.3, 0.1, -23.3}},
    water: %{aura: 87_321, zombie: 75_263, globe: 75_290, station: {8.4, 0.1, -23.3}},
    lightning: %{aura: 87_322, zombie: 75_264, globe: 75_291, station: {8.7, 0.1, 24.4}},
    acid: %{aura: 87_323, zombie: 75_265, globe: 75_292, station: {-7.3, 0.1, 24.4}}
  }
  @auras for {_, %{aura: aura}} <- @elements, do: aura

  # Just inside the gates in the middle of the four sides.
  @gates [{0.0, 0.1, -26.5}, {0.5, 0.1, 27.5}, {11.5, 0.1, 0.5}, {-10.5, 0.1, 0.0}]

  # Along the arena, on one side and then the other: there is a way past each.
  @hazards [{-7.0, 0.1, -9.0}, {8.0, 0.1, 2.0}, {-6.5, 0.1, 12.0}]

  @doc "Challenge 1136."
  def challenge, do: @challenge

  @doc "The Shady Skull (Creature2 75266) and the hazard (75246)."
  def skull, do: @skull
  def hazard, do: @hazard

  @doc "The elements: `%{name => %{aura: spell4 id, zombie: creature2 id, station: offset}}`."
  def elements, do: @elements

  @doc "Every zombie's Creature2 id."
  def zombie_ids, do: for({_, %{zombie: id}} <- @elements, do: id) |> Enum.sort()

  @doc "Where the zombies come in, and where the hazards are (guesses in the metres)."
  def gates, do: @gates
  def hazards, do: @hazards

  @doc "How many zombies a run has (a guess)."
  def zombies, do: 20

  @doc "How long after the start one comes through each gate, and how long after it the next one comes (ms; guesses)."
  def first_ms, do: 3_000
  def next_ms, do: 4_000

  @doc "How many zombies are out at a time at most (a guess)."
  def out_at_once, do: 8

  @doc "How near a station a player takes its element, and how far an element reaches (m: the auras' 3 m)."
  def reach, do: 3.0

  @doc "How far a hazard reaches (m: the radius of its spell's circle, TelegraphDamage 16266)."
  def hazard_reach, do: 5.0

  @doc "How long after a run's end the players on the plot are taken out (ms; a guess)."
  def way_out_ms, do: 3_000

  @doc "How often the skull looks at its plot (ms)."
  def watch_ms, do: 250

  # -- hooks ----------------------------------------------------------------------------

  @impl true
  def on_load(_ctx), do: {Plot.bystander() ++ [{:timer, :watch, 0}], nil}

  @impl true
  def on_unload(ctx),
    do:
      sight(ctx, []) ++ for(tag <- [:zombie, :hazard, :station], do: {:despawn, {:spawned, tag}})

  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx) when kind in [:plain, :activate] do
    if Context.challenge(ctx, player, @challenge) == nil,
      do: [{:challenge, player, :start, @challenge}, {:timer, {:started, player}, 0}],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:watch, _data, ctx) do
    run = Context.state(ctx)
    runners = Plot.runners(ctx, @challenge, if(run, do: run.runners, else: []))
    {actions, run} = run(ctx, run, runners)
    run = if run, do: %{run | runners: Enum.map(runners, & &1.guid)}
    hazards = if run, do: @hazards, else: []
    {actions ++ sight(ctx, hazards) ++ [{:timer, :watch, watch_ms()}], run}
  end

  # Started (not on cooldown, on its plot).
  def on_timer({:started, player}, _data, ctx) do
    if Context.challenge(ctx, player, @challenge) != nil,
      do: [{:packet, player, ServerStoryPanelCustomShow.new(:urgent, @hint)}],
      else: :ok
  end

  # The way out, unless another run has begun.
  def on_timer(:way_out, _data, ctx) do
    with nil <- Context.state(ctx),
         {:ok, %{position: landing}} <- Teleport.world_location(@landing) do
      for p <- Context.players(ctx), p.alive?, Plot.on?(ctx, p), do: {:push, p.guid, landing}
    else
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- the run --------------------------------------------------------------------------

  # The state: nil with nobody running, else the zombies still `to_come` and when the `next` comes.
  defp run(_ctx, nil, []), do: {[], nil}
  defp run(ctx, _run, []), do: over(ctx)

  defp run(ctx, nil, _runners) do
    kinds = zombie_ids()
    others = kinds |> Stream.cycle() |> Enum.take(zombies() - length(kinds))
    to_come = Enum.shuffle(kinds) ++ Enum.shuffle(others)

    hazards =
      for offset <- @hazards do
        {:spawn, @hazard, Plot.place(ctx, offset), keep_height: true, tag: :hazard}
      end

    stations =
      for {_, %{globe: globe, station: offset}} <- @elements do
        {:spawn, globe, Plot.place(ctx, offset), keep_height: true, tag: :station}
      end

    {hazards ++
       stations ++
       [
         {:set_flags, {:spawned, :station},
          %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
         {:auto_attack, {:spawned, :station}, false},
         {:cast, {:spawned, :hazard}, @hazard_aura, :self,
          repeat_ms: 2 * watch_ms(), quiet_repeats: true}
       ], %{to_come: to_come, next: Context.now(ctx) + first_ms(), runners: []}}
  end

  defp run(ctx, run, runners) do
    out = Plot.alive(ctx, :zombie)

    if run.to_come == [] and out == [] do
      Logger.debug("[SquirgRun] every zombie is down on plot #{inspect(Plot.plot(ctx))}")
      {actions, nil} = over(ctx)
      {for(p <- runners, do: {:challenge, p.guid, {:advance, 1}, @challenge}) ++ actions, nil}
    else
      {come, run} = come(ctx, run, length(out))
      up = for p <- runners, p.alive?, do: {p, held(ctx, p)}

      {come ++
         kills(up, out) ++
         Enum.flat_map(up, &station(ctx, &1)) ++
         [{:engage, {:alive, {:spawned, :zombie}}, Enum.map(runners, & &1.guid)}], run}
    end
  end

  defp over(ctx) do
    Logger.debug("[SquirgRun] the run ends on plot #{inspect(Plot.plot(ctx))}")
    auras = for guid <- Context.state(ctx).runners, aura <- @auras, do: {:remove_aura, guid, aura}

    {auras ++
       [
         {:despawn, {:alive, {:spawned, :zombie}}},
         {:despawn, {:spawned, :hazard}},
         {:despawn, {:spawned, :station}},
         {:timer, :way_out, way_out_ms()}
       ], nil}
  end

  # The first four come together, one through each gate; the others one at a time.
  defp come(ctx, run, out) do
    if run.to_come != [] and Context.now(ctx) >= run.next and out < out_at_once() do
      first? = length(run.to_come) == zombies()
      gates = if first?, do: @gates, else: [Enum.random(@gates)]
      {now, later} = Enum.split(run.to_come, length(gates))

      {for {id, gate} <- Enum.zip(now, gates) do
         {:spawn, id, Plot.place(ctx, gate), keep_height: true, tag: :zombie, experience: false}
       end, %{run | to_come: later, next: Context.now(ctx) + next_ms()}}
    else
      {[], run}
    end
  end

  # The element a player holds, or nil.
  defp held(ctx, %{guid: guid}) do
    Enum.find_value(@elements, fn {name, %{aura: aura}} ->
      if Context.has_aura?(ctx, guid, aura), do: name
    end)
  end

  # A player who is out of the circles of `hazards` sees again. (The metre more: a circle takes who touches its edge.)
  defp sight(ctx, hazards) do
    for p <- Context.players(ctx),
        Context.has_aura?(ctx, p.guid, @hazard_aura),
        not Enum.any?(
          hazards,
          &(Context.distance(p.position, Plot.place(ctx, &1)) <= hazard_reach() + 1.0)
        ),
        do: {:remove_aura, p.guid, @hazard_aura}
  end

  # An element kills the zombies weak to it about the player who holds it.
  defp kills(up, out) do
    for {p, name} <- up,
        name != nil,
        zombie <- out,
        zombie.creature_id == @elements[name].zombie,
        Context.distance(p.position, zombie.position) <= reach(),
        do: {:hurt, zombie.guid, zombie.max_health, p.guid}
  end

  # A player at a hazard has no element; one at a station takes its element, in place of the one they hold.
  defp station(ctx, {p, held}) do
    near? = &(Context.distance(p.position, Plot.place(ctx, &1)) <= &2)
    drop = if held, do: [{:remove_aura, p.guid, @elements[held].aura}], else: []

    case Enum.find(@elements, fn {_, %{station: at}} -> near?.(at, reach()) end) do
      {name, _} when name == held -> []
      {_, %{aura: aura}} -> drop ++ [{:apply_aura, p.guid, aura}]
      nil -> if Enum.any?(@hazards, &near?.(&1, hazard_reach())), do: drop, else: []
    end
  end
end
