defmodule BezgelorWorld.Scripts.Housing.BlastedLandscape do
  @moduledoc """
  Blasted Landscape Onslaught! (challenges 985 and 987), the challenge of the Blasted Landscape (plug
  313): "Repel the Dominion invaders!" for Exiles, "Repel the Exile invaders!" for Dominion players, 6
  waves in 4:00. The Exile Beacon (Creature2 40309, 985) and the Dominion Beacon (40307, 987) stand on
  the plot by `BezgelorWorld.Housing.PlugChallenges`; this module is their script.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: a recording of each side, and
  the client tables):

    * a player sees and uses the beacon of their own faction (the rows' visibility prerequisites 18 and
      19), and the tracker appears at 0/6 with 4:00;
    * the first wave comes 8 s later, each next one 7 to 9 s after the last invader falls, and a wave
      counts one when all of it is dead;
    * the invaders arrive in beams of light about the player, at level 14 with level 50 players, and
      attack: a Commander or a Sergeant with one or two soldiers (`waves/1`), and in the sixth wave a
      Warbot of the player's own faction, in both recordings.

  Designed (docs/design/designed-values.md, "Housing plug challenges"): where the invaders arrive
  (`spots/0`; no source gives the places of the client's Invisible Spawn Points), the beam's spell
  (`beam/0`), which of the five Commander and Sergeant rows comes in which wave, and the spells they
  fight with (`creature_abilities.json`). A player who starts while another's waves run is counted from
  the next one on; the waves come round again until nobody on the plot runs the challenge.

  Logs `[Blasted]`.
  """
  use BezgelorWorld.Script, creature: [40_307, 40_309], name: "BlastedLandscapeBeacon"

  require Logger

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context

  @dominion 166
  @exile 167
  @dominion_beacon 40_307
  @exile_beacon 40_309

  @sides %{
    @dominion_beacon => %{
      challenge: 987,
      faction: @dominion,
      # An Exile Sergeant (five rows) with the Skybreaker, the Stonesinger, the Bloodletter, the Medic and
      # the Sunderer, the Fleshtearer and the Skybreaker; the Dominion Warbot.
      waves: [
        [40_325, 40_330],
        [48_732, 40_328],
        [48_733, 40_323],
        [48_734, 40_320, 40_327],
        [48_735, 40_324, 40_330],
        [40_345]
      ]
    },
    @exile_beacon => %{
      challenge: 985,
      faction: @exile,
      # A Dominion Commander (five rows) with the Sniper, the Sharpshooter, the Sniper, the Firecaller and
      # the Warrior, the Firecaller and the Thunderer; the Exile Warbot.
      waves: [
        [40_333, 40_331],
        [48_709, 40_336],
        [48_710, 40_331],
        [48_711, 40_342, 40_334],
        [48_712, 40_342, 40_335],
        [40_344]
      ]
    }
  }

  # Where a wave arrives, as offsets from the cell's centre and ground: on the open floor of the ruin,
  # south of the beacon, on the cell's terrain.
  @spots [{-4.0, -0.88, 4.0}, {3.0, -0.38, 4.0}, {0.0, -1.25, 8.0}]

  @doc "The challenge a beacon starts: 987 the Dominion's, 985 the Exiles'."
  def challenge(beacon), do: @sides[beacon].challenge

  @doc "The faction a beacon is for (166 Dominion, 167 Exile)."
  def faction(beacon), do: @sides[beacon].faction

  @doc "The six waves of a beacon's challenge: `[[creature2 id]]`."
  def waves(beacon), do: @sides[beacon].waves

  @doc "The beacons: the Dominion's (40307) and the Exiles' (40309)."
  def beacons, do: [@dominion_beacon, @exile_beacon]

  @doc "Every invader of a beacon's challenge."
  def invaders(beacon), do: beacon |> waves() |> List.flatten() |> Enum.uniq()

  @doc "Where the invaders of a wave arrive (a guess)."
  def spots, do: @spots

  @doc "The invaders' level (the recordings: 14, with level 50 players)."
  def level, do: 14

  @doc "How long after the start, and after a wave's end, the next wave comes (ms; the recordings: 8 s, and 7 to 9 s)."
  def pause_ms, do: 8_000

  @doc "Spell4 29569, the arrival's light an invader casts on itself (a guess: the recordings show blue beams)."
  def beam, do: 29_569

  @doc "How often a beacon looks at its plot (ms)."
  def watch_ms, do: 500

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
       {:auto_attack, :self, false},
       {:timer, :watch, 0}
     ], nil}
  end

  @impl true
  def on_unload(_ctx), do: [{:despawn, {:spawned, :invader}}]

  @impl true
  def on_activate(%{guid: player} = p, _unit, kind, ctx) when kind in [:plain, :activate] do
    beacon = own_id(ctx)

    if p.faction == faction(beacon) and Context.challenge(ctx, player, challenge(beacon)) == nil,
      do: [{:challenge, player, :start, challenge(beacon)}],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:watch, _data, ctx) do
    runners = runners(ctx)
    {actions, run} = onslaught(ctx, Context.state(ctx), runners)
    run = if run, do: Map.put(run, :runners, runners)
    {hide(ctx) ++ actions ++ [{:timer, :watch, watch_ms()}], run}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The beacon is not shown to the other faction's players (its row's visibility prerequisite).
  defp hide(ctx) do
    %{guid: beacon, creature_id: id} = Context.owner(ctx)

    for p <- Context.players(ctx),
        p.faction != faction(id),
        not Context.hidden_from?(ctx, p.guid, beacon),
        do: {:hide_from, p.guid, :self}
  end

  # The state: nil with nobody running, else the waves beaten, whether one is out, and when the next comes.
  defp onslaught(_ctx, nil, []), do: {[], nil}

  # (a corpse is left to decay)
  defp onslaught(ctx, _run, []) do
    Logger.debug("[Blasted] the onslaught ends on plot #{inspect(plot(ctx))}")
    {[{:despawn, {:alive, {:spawned, :invader}}}], nil}
  end

  defp onslaught(ctx, nil, _runners),
    do: {[], %{beaten: 0, out?: false, at: Context.now(ctx) + pause_ms()}}

  defp onslaught(ctx, %{out?: true} = run, runners) do
    if Enum.any?(
         Context.spawned(ctx, :invader),
         &match?(%{alive?: true}, Context.creature(ctx, &1))
       ) do
      {[], run}
    else
      Logger.debug("[Blasted] wave #{run.beaten + 1} is beaten on plot #{inspect(plot(ctx))}")

      {for(p <- runners, do: {:challenge, p, {:advance, 1}, challenge(own_id(ctx))}),
       %{run | beaten: run.beaten + 1, out?: false, at: Context.now(ctx) + pause_ms()}}
    end
  end

  defp onslaught(ctx, run, _runners) do
    if Context.now(ctx) < run.at,
      do: {[], run},
      else: {arrive(ctx, wave(own_id(ctx), run.beaten)), %{run | out?: true}}
  end

  defp wave(beacon, beaten) do
    waves = waves(beacon)
    Enum.at(waves, rem(beaten, length(waves)))
  end

  defp arrive(ctx, ids) do
    area = area(ctx)

    for {id, spot} <- Enum.zip(ids, @spots) do
      {:spawn, id, PlugChallenges.place(spot, area),
       keep_height: true, level: level(), aggro: true, tag: :invader}
    end ++ [{:cast, {:alive, {:spawned, :invader}}, beam(), :self}]
  end

  # Who runs the challenge here. One who steps off the plot is still in it for as long as the challenge gives them to
  # come back.
  defp runners(ctx) do
    id = challenge(own_id(ctx))
    known = (Context.state(ctx) || %{})[:runners] || []

    for p <- Context.players(ctx),
        p.guid in known or PlugChallenges.inside?(area(ctx), p.position),
        Context.challenge(ctx, p.guid, id) != nil,
        do: p.guid
  end

  defp own_id(ctx), do: Context.owner(ctx).creature_id
  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]
  defp plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end
