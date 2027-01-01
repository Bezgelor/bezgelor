defmodule BezgelorWorld.Scripts.Housing.PriceOfCleanEnergy do
  @moduledoc """
  The Price of Clean Energy (challenge 1114), the challenge of the Power Generator (plug 187): bring temporal waste
  to an intake, in a suit (text 629818). Its Controls (Creature2 67783) stand on the plot by
  `BezgelorWorld.Housing.PlugChallenges`; this module is their script. Research:
  docs/research/2026-12-24-housing-scenery-plugs.md; no recording of it is known.

  What the client tables say:

    * the Controls ask whether to flush the disposal (76490, text 629950), and a yes starts it, with the line 630074;
    * a Quantum-Custodial Suit (67784) and its Charger (67785) each put the suit on (76478) for a minute: its bar has a Jet
      Boost and a button to take it off;
    * a player in the suit who touches a Chronal Creepoid (67795) takes one stack of Temporal Waste (76570), a Spatial
      Sleazoid (67794) one to three, within the 3 m of their circles, and five is the most one can carry; the wasteoid is
      gone. Without a suit the touch takes 66% of the player's health;
    * in the Temporal Waste Intake (67786) the waste is taken off, and each stack counts one; the goals are 30, 40 and 50;
    * the waste is lost with the suit, and the suit goes with the challenge. It works fully only inside the
      Containment Field (68078, 19.7 m about its middle; text 629900);
    * the four forks and the Big Fork (67788 to 67792) change their look at 30, 35, 40, 45 and 50, which the client does by
      itself. The plug's cell has five props of their model.

  Designed (docs/design/designed-values.md, "Housing plug challenges"): every place but the forks', how many wasteoids there
  are (`creepoids/0`, `sleazoids/0`), that a new one comes elsewhere `return_ms/0` after one was taken, that one is left
  alone by a player who carries five, and that the suit comes off beyond `field_reach/0`.

  A use of the units is not what counts, so `BezgelorWorld.Challenge` leaves them out and the run is counted here.

  Logs `[CleanEnergy]`.
  """
  use BezgelorWorld.Script, creature: [67_783], name: "TemporalWasteDisposalControls"

  require Logger

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.Plot

  @challenge 1114
  @controls 67_783
  @suit_unit 67_784
  @charger 67_785
  @intake 67_786
  @field 68_078
  @sleazoid 67_794
  @creepoid 67_795

  @suit 76_478
  # The look of the suit that waits for its player.
  @hologram 76_579
  @waste 76_570
  @gone 77_014
  @circles %{@creepoid => 76_571, @sleazoid => 76_980}

  @hint 630_074
  # One line for each number of stacks: 632709 for one, up to 632713 for five.
  @delivered 632_708

  @intake_at {0.9, 9.5, -0.4}

  # What stands on the plot while somebody runs it: the suit on the ground by the Controls, the charger on the roof by
  # the coil (its model's origin is its middle), the intake over the hologram in the middle of the roof, the field about
  # it all, and the forks on the cell's own props.
  @fixtures [
    {@suit_unit, {13.2, 0.1, -1.0}},
    {@charger, {8.0, 11.8, 3.0}},
    {@intake, @intake_at},
    {@field, {0.0, 14.0, 0.0}},
    {67_788, {6.1, 9.1, -6.8}},
    {67_789, {-4.2, 9.1, -6.8}},
    {67_790, {6.1, 9.1, 6.0}},
    {67_791, {-4.2, 9.1, 6.0}},
    {67_792, {-11.7, 0.6, -0.4}}
  ]

  # Where the wasteoids are: on the roof, and on the ground about the generator.
  @spots [
    {0.0, 9.7, -10.5},
    {3.5, 9.7, -10.5},
    {-3.5, 9.7, -10.5},
    {0.0, 9.7, 8.5},
    {3.5, 9.7, 8.5},
    {-3.5, 9.7, 8.5},
    {0.9, 9.7, -6.5},
    {-5.0, 9.9, 2.5},
    {-5.0, 9.9, -3.0},
    {8.0, 10.5, -3.5},
    {13.0, 0.1, -12.0},
    {13.0, 0.1, -7.0},
    {-12.0, 0.1, -12.0},
    {-12.0, 0.1, -7.0},
    {-12.0, 0.1, 7.0},
    {-12.0, 0.1, 12.0},
    {-6.0, 0.1, 14.6},
    {0.0, 0.1, 14.6},
    {6.0, 0.1, 14.6}
  ]
  @indexed @spots |> Enum.with_index() |> Map.new(fn {offset, i} -> {i, offset} end)

  @doc "Challenge 1114."
  def challenge, do: @challenge

  @doc "The Controls (Creature2 67783), the suit that waits by them (67784) and its charger (67785)."
  def controls, do: @controls
  def suit_unit, do: @suit_unit
  def charger, do: @charger

  @doc "The wasteoids' Creature2 ids, with the stacks of waste each gives."
  def wasteoids, do: %{@creepoid => 1, @sleazoid => 3}

  @doc "The suit's and the waste's Spell4 ids."
  def suit, do: @suit
  def waste, do: @waste

  @doc "What stands on the plot during a run, `[{creature2 id, offset}]`."
  def fixtures, do: @fixtures

  @doc "Where the wasteoids are, and where the intake is (guesses in the metres)."
  def spots, do: @spots
  def intake, do: @intake_at

  @doc "How many Chronal Creepoids and Spatial Sleazoids there are at a time (guesses)."
  def creepoids, do: 10
  def sleazoids, do: 4

  @doc "How long after one is taken the next one comes (ms; a guess)."
  def return_ms, do: 5_000

  @doc "The most stacks a player carries (the spell's own)."
  def most, do: 5

  @doc "How far a wasteoid reaches (m: the radius of its aura's circle)."
  def reach, do: 3.0

  @doc "How near the intake's axis a player is in it (m: its display's hit radius)."
  def intake_reach, do: 5.0

  @doc "How far from the cell's centre the suit stays on (m): the field, and the plot's corners beyond it (a guess)."
  def field_reach, do: 23.0

  @doc "The share of their health a player without a suit loses to a wasteoid (the effect row's)."
  def harm, do: 0.66

  @doc "How often the Controls look at their plot (ms)."
  def watch_ms, do: 250

  # -- hooks ----------------------------------------------------------------------------

  @impl true
  def on_load(_ctx), do: {Plot.bystander() ++ [{:timer, :watch, 0}], nil}

  @impl true
  def on_unload(ctx) do
    runners = if run = Context.state(ctx), do: run.runners, else: []
    Enum.flat_map(runners, &strip(ctx, &1)) ++ clear()
  end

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
    {actions ++ [{:timer, :watch, watch_ms()}], run}
  end

  # Started (not on cooldown, on its plot).
  def on_timer({:started, player}, _data, ctx) do
    if Context.challenge(ctx, player, @challenge) != nil,
      do: [{:packet, player, ServerStoryPanelCustomShow.new(:urgent, @hint)}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- the run --------------------------------------------------------------------------

  # The state: nil with nobody running, else the `runners`, the wasteoids that are `out` (spot => Creature2 id) and those
  # `due` (`{when, Creature2 id}`).
  defp run(_ctx, nil, []), do: {[], nil}

  defp run(ctx, run, []) do
    Logger.debug("[CleanEnergy] the run ends on plot #{inspect(Plot.plot(ctx))}")
    {Enum.flat_map(run.runners, &strip(ctx, &1)) ++ clear(), nil}
  end

  defp run(ctx, nil, runners) do
    now = Context.now(ctx)
    ids = List.duplicate(@creepoid, creepoids()) ++ List.duplicate(@sleazoid, sleazoids())

    stand =
      for {id, offset} <- @fixtures,
          do: {:spawn, id, Plot.place(ctx, offset), keep_height: true, tag: :fixture}

    {stand ++
       bystanders({:spawned, :fixture}) ++
       [{:apply_aura, {:creature_id, @suit_unit}, @hologram}],
     %{runners: guids(runners), out: %{}, due: Enum.map(ids, &{now, &1})}}
  end

  defp run(ctx, run, runners) do
    left =
      for guid <- run.runners, guid not in guids(runners), action <- strip(ctx, guid), do: action

    {come, run} = come(ctx, run)

    {touched, run} =
      runners |> Enum.filter(& &1.alive?) |> Enum.flat_map_reduce(run, &runner(ctx, &1, &2))

    {left ++ come ++ touched, %{run | runners: guids(runners)}}
  end

  defp guids(players), do: Enum.map(players, & &1.guid)

  # The wasteoids that are due come to free spots, away from the players if there are such.
  defp come(ctx, run) do
    {now, later} = Enum.split_with(run.due, fn {at, _} -> at <= Context.now(ctx) end)
    free = @indexed |> Map.drop(Map.keys(run.out)) |> Enum.shuffle()
    players = Context.players(ctx)

    {near, far} =
      Enum.split_with(free, fn {_, offset} ->
        at = Plot.place(ctx, offset)
        Enum.any?(players, &(Context.distance(&1.position, at) <= 2 * reach()))
      end)

    Enum.zip(now, far ++ near)
    |> Enum.flat_map_reduce(%{run | due: later}, fn {{_, id}, {spot, offset}}, run ->
      unit = {:alive, {:spawned, {:waste, spot}}}

      {[
         {:spawn, id, Plot.place(ctx, offset),
          keep_height: true, tag: {:waste, spot}, experience: false}
       ] ++
         bystanders(unit) ++
         [{:cast, unit, @circles[id], :self, visual_only: true, keep_aura_open: true}],
       put_in(run.out[spot], id)}
    end)
  end

  defp bystanders(units) do
    [
      {:set_flags, units,
       %{
         passive: true,
         stationary: true,
         invulnerable: true,
         no_loot: true,
         no_experience: true
       }},
      {:auto_attack, units, false}
    ]
  end

  # What the plot does to one player who runs it: `{actions, run}`.
  defp runner(ctx, p, run) do
    suited? = Context.has_aura?(ctx, p.guid, @suit)
    {x, y, z} = Plot.offset(ctx, p.position)
    carried = Context.stacks(ctx, p.guid, @waste)

    cond do
      not suited? and carried > 0 -> {[{:remove_aura, p.guid, @waste}], run}
      suited? and :math.sqrt(x * x + z * z) > field_reach() -> {strip(ctx, p.guid), run}
      not suited? -> burn(ctx, p, run)
      carried > 0 and in_intake?({x, y, z}) -> {deliver(ctx, p, carried), run}
      true -> collect(ctx, p, carried, run)
    end
  end

  # (on the roof under the intake, or in it: its model is drawn 3 to 13 m over its origin)
  defp in_intake?({x, y, z}) do
    {ix, iy, iz} = @intake_at

    :math.sqrt((x - ix) ** 2 + (z - iz) ** 2) <= intake_reach() and y >= iy - 1.0 and
      y <= iy + 14.0
  end

  defp deliver(ctx, p, carried) do
    Logger.debug("[CleanEnergy] #{p.guid} brings #{carried} on plot #{inspect(Plot.plot(ctx))}")

    [
      {:remove_aura, p.guid, @waste},
      {:challenge, p.guid, {:advance, carried}, @challenge},
      {:packet, p.guid,
       ServerStoryPanelCustomShow.new(:default, @delivered + min(carried, most()))}
    ]
  end

  defp collect(ctx, p, carried, run) do
    {actions, {_, run}} =
      Enum.flat_map_reduce(touched(ctx, p, run), {carried, run}, fn {spot, id}, {carried, run} ->
        case min(wasteoids()[id], most() - carried) do
          0 ->
            {[], {carried, run}}

          stacks ->
            {List.duplicate({:apply_aura, p.guid, @waste}, stacks) ++ gone(spot),
             {carried + stacks, taken(ctx, run, spot)}}
        end
      end)

    {actions, run}
  end

  # A player without a suit is burnt by one wasteoid at a time.
  defp burn(ctx, p, run) do
    case touched(ctx, p, run) do
      [] ->
        {[], run}

      [{spot, _id} | _] ->
        {[{:hurt, p.guid, round(p.max_health * harm()), nil} | gone(spot)], taken(ctx, run, spot)}
    end
  end

  defp touched(ctx, p, run) do
    for {spot, id} <- run.out,
        Context.distance(p.position, Plot.place(ctx, @indexed[spot])) <= reach(),
        do: {spot, id}
  end

  defp taken(ctx, run, spot) do
    {id, out} = Map.pop!(run.out, spot)
    %{run | out: out, due: [{Context.now(ctx) + return_ms(), id} | run.due]}
  end

  defp gone(spot) do
    unit = {:alive, {:spawned, {:waste, spot}}}

    [
      {:cast, unit, @gone, :self, visual_only: true},
      {:set_flags, unit, %{invulnerable: false}},
      {:kill, unit}
    ]
  end

  # The suit, and the waste that goes with it.
  defp strip(ctx, guid) do
    for spell <- [@waste, @suit],
        Context.has_aura?(ctx, guid, spell),
        do: {:remove_aura, guid, spell}
  end

  defp clear do
    [
      {:despawn, {:spawned, :fixture}}
      | for(spot <- Map.keys(@indexed), do: {:despawn, {:spawned, {:waste, spot}}})
    ]
  end
end

defmodule BezgelorWorld.Scripts.Housing.PriceOfCleanEnergy.Suit do
  @moduledoc """
  The Quantum-Custodial Suit (Creature2 67784) and its Charger (67785) of The Price of Clean Energy
  (`BezgelorWorld.Scripts.Housing.PriceOfCleanEnergy`). Their use puts the suit on (their activate spell, 76478); this
  says so with the client's lines for it.
  """
  use BezgelorWorld.Script, creature: [67_784, 67_785], name: "QuantumCustodialSuit"

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow

  @equipped %{67_784 => 630_076, 67_785 => 630_749}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: id}, kind, _ctx)
      when kind in [:plain, :activate],
      do: [{:packet, player, ServerStoryPanelCustomShow.new(:default, @equipped[id])}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
