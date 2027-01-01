defmodule BezgelorWorld.Scripts.Housing.EvasiveManeuvers do
  @moduledoc """
  Evasive Maneuvers (challenge 974), the challenge of the Protostar Hazard Training Course (plug
  375): "Get hit by fewer than 7 hazards to complete the training sequence". The Training Console
  (Creature2 47070) and the Protostar Grav Lift (46991) stand by the platform by
  `BezgelorWorld.Housing.PlugChallenges` and `Zone.HousingPlugs`; this module is the console's
  script, the director of the training sequence. `HazardCaster` is the script of the units that cast
  the hazards, `GravLift` the lift's.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: five recordings of 2014, the
  client tables):

    * the console's use ("Initializing Training Sequence", 2.5 s) begins the sequence; the Datachron
      says "Training Sequence initialized. Please proceed to the central platform to begin.", then
      the same 10 and 5 seconds before it begins; the grav lift throws the player up onto the
      platform; a force-field dome stands over the central pad until the start;
    * the challenge runs from the start (3:20), and the same script of hazards follows in every run,
      in the same order and on the same seconds: plasma circles under the player, a burning cross
      that turns, a half cross with plasma, a gas field over the octagon, lightning bars over the
      end squares' 3x3 cells (14 discharges, two seconds apart with three after every fifth, one bar
      per axis at first and two later), gas over the end squares, random circles, prism lasers, a
      random field, six orbs that spiral out and back, plasma every two seconds, a last random
      field; it ends 190 s after the start with "Complete!", and the players are taken down beside
      the console;
    * each hit is "You've been hit!" (on screen and in the Datachron) and one more on the counter; a
      bar's discharge over a cell where two bars cross hits twice.

  The hazards are the client's spells (Spell4 45614 to 48648, "Housing - 1x2 Proto Hazard"), cast by
  the hazard units of its tables: two Proto Hazard Center Casters (47041) on the pad (one for the
  crosses, the gas and the dome, one for the plasma that falls meanwhile), a Proto Hazard
  Side Caster (47073) at the inner edge of each end square facing out (the bars' telegraph rows are
  placed from there: three along, three across, 12 m long, up to 13.9 m ahead), Plasma Barrage
  Targets (46992) where the random circles fall and Prism Laser Targets (47029) for the lasers and
  the orbs. A hazard's hit is its RavelSignal 15625: every hazard spell has the row, in the phase
  that hurts (`on_ravel_signal`), so the counting follows the client's own phases. Wave 02 (46069)
  is the end squares' whole lightning phase: its 14 phases fall 2, 2, 2, 2 and 3 s apart, each a
  Proxy of one bar per axis or two (45790 and 45640, picked at random by the client's own rows),
  and each bar strikes 1.5 s after its telegraph, so the discharges come 48 to 76 s after the start,
  as in every recording.

  Designed (docs/design/designed-values.md, "Housing plug challenges"):

    * the timeline (`timeline/0`): the client's spells on the seconds the recordings show; the crosses
      turn `cross_turn/0` radians a second for the 6 s their ForcedMove row names (the caster turns,
      the telegraphs follow it, `turning: true`); the gas, the prism lasers and the orbs are checked
      by this script every `gas_tick_ms/0` and `prism_tick_ms/0` (their spells' rows do not say
      whom they hit on the server), one hit each time a player is in them, which hurts
      `hazard_share/0` of the player's health;
    * a player who stands on the platform when the sequence starts takes part; the 7th hit fails the
      challenge (`limit/0`), the run of a player still in it at 190 s completes; a player whose
      challenge has ended is taken down beside the console `down_ms/0` later;
    * the random fields' circles (`fields/0`), the prism lasers' moves and the orbs' spiral steps (the
      radii of the client's Knock Spiral Away and Towards rows, their last data read as degrees
      turned a step).

  Logs `[Evasive]`.
  """
  use BezgelorWorld.Script, creature: [47_070], name: "HazardTrainingConsole"

  require Logger

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.BossKit
  alias BezgelorWorld.Scripts.Housing.Plot

  @challenge 974
  @limit 7
  @datachron 23

  @center_caster 47_041
  @side_caster 47_073
  @plasma_target 46_992
  @prism_target 47_029

  @dome 45_777
  @plasma_x5 45_783
  @plasma_x5_slow 46_060
  @cross_ccw 45_614
  @cross_cw 45_755
  @half_cross 45_787
  @gas_center 45_800
  @gas_side 45_807
  @wave 46_069
  @impact 45_653
  @prism_warning 45_740
  @prism_impact 45_736

  # TelegraphDamage rows: Gas Field Center's 14 m circle, Gas Field Side's 8.25 m circle 7.5 m ahead of
  # its caster, Prism Laser Impact's 1.5 m circle.
  @gas_center_shape 4564
  @gas_side_shape 4571
  @prism_shape 4516

  @hit_signal 15_625
  # LocalizedText 626495, "You've been hit!".
  @hit_text 626_495

  # The Datachron's countdown (recordings: chat lines and the top of the screen; the client has no text
  # of them).
  @initialized "Training Sequence initialized. Please proceed to the central platform to begin."
  @ten "Training Sequence beginning in 10 seconds. Wait on the central platform to begin."
  @five "Training Sequence beginning in 5 seconds. Remain on the central platform."

  # Offsets from the cell's centre and ground (see `PlugChallenges`, world 1970): the pad, the inner
  # edges of the end squares (north at -z, south at +z) and their facings (out of the octagon), where
  # the grav lift lands a player, and where a player is taken down at the end (beside the console).
  @pad {-1.2, 12.9, -1.1}
  @north_edge {-1.25, 12.7, -13.6}
  @south_edge {-1.25, 12.7, 12.4}
  @north_yaw 0.0
  @south_yaw :math.pi()
  @landing {7.5, 12.7, -1.1}
  @ground {13.0, 0.0, 3.5}

  # The sequence, ms from the start (`timeline/0`).
  @timeline [
    {-15_000, {:say, @initialized}},
    {-15_000, {:cast, :center, @dome}},
    {-10_000, {:say, @ten}},
    {-5_000, {:say, @five}},
    {0, :begin},
    {2_000, {:cast, :plasma, @plasma_x5}},
    {9_000, {:cross, @cross_ccw, 1}},
    {16_500, {:cross, @cross_cw, -1}},
    {25_000, {:cross, @half_cross, 1}},
    {26_000, {:cast, :plasma, @plasma_x5}},
    {32_000, {:cross, @half_cross, 1}},
    {33_000, {:cast, :plasma, @plasma_x5}},
    {39_500, {:cast, :center, @gas_center}},
    {43_000, {:gas, :center, 31_000}},
    {46_500, {:cast, :sides, @wave}},
    {79_000, {:cast, :sides, @gas_side}},
    {83_000, {:gas, :sides, 34_000}},
    {85_500, {:field, :centre, 6}},
    {94_500, {:prism, 20_000}},
    {115_500, {:field, :dense, 10}},
    {129_000, {:orbs, 26_000}},
    {158_500, {:cast, :plasma, @plasma_x5_slow}},
    {168_500, {:cast, :plasma, @plasma_x5_slow}},
    {184_000, {:field, :dense, 5}},
    {190_000, :complete},
    {193_500, :down}
  ]

  # Random circle fields: circles a wave, one wave a second, within this many metres of the pad.
  @fields %{centre: {4, 9.0}, dense: {7, 10.5}}

  # The orbs' spiral (Knock Spiral Away 45741 and Towards 45747): the radius each step and the degrees
  # turned on the way, a step every 1.1 s (their phases).
  @spiral_out [{4.0, 80}, {4.5, 80}, {5.25, 80}, {6.25, 80}, {7.5, 80}, {8.5, 80}, {9.0, 80}]
  @spiral_in [{7.5, 60}, {6.25, 55}, {5.25, 50}, {4.5, 45}, {4.0, 40}]

  @doc "Challenge 974."
  def challenge, do: @challenge

  @doc "The hit that fails the challenge: the 7th (its tier's count; recordings of July 2014: the 6th)."
  def limit, do: @limit

  @doc "The sequence: `[{ms from the start, step}]`."
  def timeline, do: @timeline

  @doc "How long before the start the console's use is (ms): the countdown's first line."
  def lead_ms, do: 15_000

  @doc "How long after the start the sequence ends (ms; every recording: 190 s of the 200)."
  def end_ms, do: 190_000

  @doc "The hazard signal of the client's hazard spells (RavelSignal 15625)."
  def hit_signal, do: @hit_signal

  @doc "LocalizedText 626495, \"You've been hit!\"."
  def hit_text, do: @hit_text

  @doc "The Datachron's countdown lines."
  def countdown, do: [@initialized, @ten, @five]

  @doc "The hazard units: center caster, side caster, Plasma Barrage Target, Prism Laser Target."
  def casters, do: [@center_caster, @side_caster, @plasma_target, @prism_target]

  @doc "Offsets of the pad, the end squares' inner edges, the lift's landing and the way down."
  def pad, do: @pad
  def north_edge, do: @north_edge
  def south_edge, do: @south_edge
  def landing, do: @landing
  def ground, do: @ground

  @doc "The side casters' facings: north out of the octagon (-z), south (+z)."
  def north_yaw, do: @north_yaw
  def south_yaw, do: @south_yaw

  @doc "Radians a second the crosses turn (their ForcedMove row's dataBits08, 0.5)."
  def cross_turn, do: 0.5

  @doc "How long the crosses turn (ms: their ForcedMove row's 6000), from their first burning phase."
  def cross_turn_ms, do: 6_000

  @doc "When a cross starts burning after its cast (ms: its second phase)."
  def cross_fire_ms, do: 1_500

  @doc "How often a turning cross turns a step (ms: its phases)."
  def cross_step_ms, do: 500

  @doc "How often the gas hits whoever is in it (ms: Choking Gas, 45805, ticks every 998 ms)."
  def gas_tick_ms, do: 1_000

  @doc "How often the prism lasers and the orbs hit whoever is in them (ms: Prism Laser Impact's 500)."
  def prism_tick_ms, do: 500

  @doc """
  How hard the gas, a prism laser or an orb hurts: this share of the player's maximum health. The hazard
  spells' Damage rows are a share of the target's maximum health (parameter type 7, 0.1), and a bar's took
  about 2% of a level 20 player's health on the server (76 of 4,000).
  """
  def hazard_share, do: 0.02

  @doc "The random fields: `%{kind => {circles a wave, radius from the pad}}`, a wave a second."
  def fields, do: @fields

  @doc "How long a random circle's target stays (ms; Plasma Impact strikes 1.35 s after its cast)."
  def impact_ms, do: 2_500

  @doc "Prism lasers: how many, how far from the pad (m), and how far one moves a step (m, 1.1 s)."
  def prisms, do: 5
  def prism_radius, do: {3.0, 9.0}
  def prism_step, do: {5.0, 5.5}
  def prism_step_ms, do: 1_100

  @doc "How long the prism lasers' warning shows before they burn (ms: Prism Laser Warning's 2.4 s)."
  def prism_warning_ms, do: 2_400

  @doc "The orbs: how many, and their spiral `[{radius, degrees}]` out and back."
  def orbs, do: 6
  def spiral, do: @spiral_out ++ @spiral_in

  @doc "How long after a player's challenge ends they are taken down beside the console (ms)."
  def down_ms, do: 2_000

  @doc "How often the run checks who is still in it (ms)."
  def watch_ms, do: 1_000

  # -- hooks ----------------------------------------------------------------------------

  @impl true
  def on_load(ctx) do
    area = area(ctx)

    casters =
      if area do
        data = %{director: ctx.owner}

        [
          {:spawn, @center_caster, PlugChallenges.place(@pad, area),
           %{tag: :center, yaw: 0.0, keep_height: true, script_data: data}},
          {:spawn, @center_caster, PlugChallenges.place(@pad, area),
           %{tag: :plasma, yaw: 0.0, keep_height: true, script_data: data}},
          {:spawn, @side_caster, PlugChallenges.place(@north_edge, area),
           %{tag: :north, yaw: @north_yaw, keep_height: true, script_data: data}},
          {:spawn, @side_caster, PlugChallenges.place(@south_edge, area),
           %{tag: :south, yaw: @south_yaw, keep_height: true, script_data: data}}
        ]
      else
        []
      end

    {[{:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}}] ++ casters,
     %{run: nil, gas: [], prisms: [], orbs: nil, impacts: 0}}
  end

  @impl true
  def on_unload(ctx) do
    waves = (Context.state(ctx) || %{})[:impacts] || 0

    for tag <-
          [:center, :plasma, :north, :south, :prism, :orb] ++
            for(k <- max(waves - 4, 0)..waves//1, do: {:impact, k}),
        do: {:despawn, {:spawned, tag}}
  end

  # The console used: the sequence begins (its countdown first), unless one is under way.
  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    s = Context.state(ctx)

    if s.run != nil do
      Logger.debug("[Evasive] the console is used by #{player}: a sequence is under way")
      :ok
    else
      open(player, s, ctx)
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp open(player, s, ctx) do
    now = Context.now(ctx)
    t0 = now + lead_ms()

    Logger.info(
      "[Evasive] the training sequence begins for #{player}, its start in #{lead_ms()} ms"
    )

    timers =
      for {{at, _step}, i} <- Enum.with_index(@timeline),
          do: {:timer, {:step, i}, max(t0 + at - now, 0)}

    {timers, %{s | run: %{t0: t0, by: player, players: %{}, out: MapSet.new()}}}
  end

  @impl true
  def on_timer({:step, i}, _data, ctx) do
    s = Context.state(ctx)

    case {s.run, Enum.at(@timeline, i)} do
      {%{} = run, {_at, step}} -> step(step, run, s, ctx)
      _ -> :ok
    end
  end

  # A turning cross turns a step.
  def on_timer({:turn, dir}, left, _ctx) when left > 0 do
    step = cross_turn() * cross_step_ms() / 1000 * dir

    [{:turn, {:spawned, :center}, step, cross_step_ms()}] ++
      if left > 1, do: [{:timer, {:turn, dir}, cross_step_ms(), left - 1}], else: []
  end

  def on_timer(:gas, _data, ctx) do
    s = Context.state(ctx)
    now = Context.now(ctx)
    gas = Enum.filter(s.gas, &(&1.until > now))

    {hits, s} =
      Enum.reduce(gas, {[], %{s | gas: gas}}, fn g, {actions, s} ->
        {more, s} = struck(in_shapes(ctx, s, g.casters, g.shape), s, ctx)
        {actions ++ more, s}
      end)

    timer = if gas != [], do: [{:timer, :gas, gas_tick_ms()}], else: []
    {hits ++ timer, s}
  end

  # A wave of a random field: its circles fall.
  def on_timer({:field, kind, left}, _data, ctx) when left > 0 do
    s = Context.state(ctx)

    case {s.run, area(ctx)} do
      {%{}, %{} = area} ->
        {count, radius} = Map.fetch!(@fields, kind)
        {cx, cy, cz} = PlugChallenges.place(@pad, area)

        # The wave's circles share a tag, `{:impact, wave}`, and go together.
        tag = {:impact, s.impacts}

        actions =
          Enum.flat_map(1..count, fn _ ->
            {dx, dz} = random_in(radius)

            [
              {:spawn, @plasma_target, {cx + dx, cy - 0.2, cz + dz},
               %{tag: tag, keep_height: true, script_data: %{director: ctx.owner}}}
            ]
          end) ++
            [
              {:cast, {:spawned, tag}, @impact, {:spawned, tag}},
              {:timer, {:gone, tag}, impact_ms()}
            ]

        next = if left > 1, do: [{:timer, {:field, kind, left - 1}, 1_000}], else: []
        {actions ++ next, %{s | impacts: s.impacts + 1}}

      _ ->
        :ok
    end
  end

  def on_timer({:gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  # The prism lasers burn after their warning; they move a step every `prism_step_ms/0`.
  def on_timer(:prism_burn, _data, ctx) do
    for guid <- Context.spawned(ctx, :prism) do
      {:cast, guid, @prism_impact, guid, keep_aura_open: true}
    end ++ [{:timer, :prism_tick, prism_tick_ms()}]
  end

  def on_timer(:prism_move, until, ctx) do
    now = Context.now(ctx)

    case {area(ctx), now < until} do
      {%{} = area, true} ->
        {cx, _cy, cz} = PlugChallenges.place(@pad, area)

        moves =
          for guid <- Context.spawned(ctx, :prism),
              %{position: {x, y, z}} <- [Context.creature(ctx, guid)] do
            {nx, nz} = prism_next({x - cx, z - cz})
            to = {cx + nx, y, cz + nz}
            {:pose, guid, [{0, {x, y, z}, to}, {prism_step_ms() - 100, to, to}], :still}
          end

        moves ++ [{:timer, :prism_move, prism_step_ms(), until}]

      _ ->
        :ok
    end
  end

  def on_timer(:prism_tick, _data, ctx) do
    s = Context.state(ctx)
    guids = Context.spawned(ctx, :prism) ++ Context.spawned(ctx, :orb)

    if guids == [] do
      :ok
    else
      {hits, s} = struck(in_shapes(ctx, s, guids, @prism_shape), s, ctx)
      {hits ++ [{:timer, :prism_tick, prism_tick_ms()}], s}
    end
  end

  def on_timer(:prisms_gone, _data, _ctx),
    do: [{:despawn, {:spawned, :prism}}, {:cancel_timer, :prism_move}]

  def on_timer(:orbs_burn, _data, ctx) do
    for guid <- Context.spawned(ctx, :orb) do
      {:cast, guid, @prism_impact, guid, keep_aura_open: true}
    end ++ [{:timer, :prism_tick, prism_tick_ms()}]
  end

  def on_timer(:orbs_gone, _data, ctx),
    do: {[{:despawn, {:spawned, :orb}}], %{Context.state(ctx) | orbs: nil}}

  # The orbs' spiral: a step out or in every `prism_step_ms/0`, twice over.
  def on_timer({:orb_step, k}, _data, ctx) do
    s = Context.state(ctx)
    steps = spiral()

    case {area(ctx), s.orbs} do
      {%{} = area, %{angle: angle}} when k < 2 * length(steps) ->
        {radius, degrees} = Enum.at(steps, rem(k, length(steps)))
        angle = angle + degrees * :math.pi() / 180
        {cx, cy, cz} = PlugChallenges.place(@pad, area)

        moves =
          for {guid, j} <- Enum.with_index(Context.spawned(ctx, :orb)),
              %{position: from} <- [Context.creature(ctx, guid)] do
            a = angle + j * 2 * :math.pi() / orbs()
            to = {cx + radius * :math.cos(a), cy, cz + radius * :math.sin(a)}
            {:pose, guid, [{0, from, to}, {prism_step_ms() - 300, to, to}], :still}
          end

        {moves ++ [{:timer, {:orb_step, k + 1}, prism_step_ms()}], %{s | orbs: %{angle: angle}}}

      _ ->
        {[{:despawn, {:spawned, :orb}}], %{s | orbs: nil}}
    end
  end

  def on_timer(:watch, _data, ctx), do: watch(ctx)

  def on_timer({:down, player}, _data, ctx) do
    case {area(ctx), Context.player(ctx, player)} do
      {%{} = area, %{position: {_, _, _} = at}} ->
        if PlugChallenges.inside?(area, at),
          do: [{:push, player, PlugChallenges.place(@ground, area)}],
          else: :ok

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Started without the console (the client's Start or Retry, a share). A run begins with the training sequence, so one
  # begins for the player, as by the console; one that others are in takes nobody else, and the player's run ends.
  @impl true
  def on_signal(:challenge_started, %{player: player, challenge: @challenge}, ctx) do
    s = Context.state(ctx)

    cond do
      s.run == nil ->
        open(player, s, ctx)

      # (its countdown: the player is taken in at its start)
      s.run.players == %{} ->
        :ok

      Enum.any?(s.run.players, fn {p, _hits} ->
        p != player and Context.challenge(ctx, p, @challenge) != nil
      end) ->
        [{:challenge, player, :fail, @challenge}]

      true ->
        # (their own run, over since the last look)
        {ended, s} = stop(s, ctx)
        {timers, s} = open(player, s, ctx)
        {ended ++ timers, s}
    end
  end

  # A hazard's hits (`HazardCaster`): the players its RavelSignal 15625 reached.
  def on_signal(:ravel, %{signals: signals}, ctx) do
    s = Context.state(ctx)
    players = for {guid, @hit_signal} <- signals, do: guid
    hits(players, s, ctx)
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # -- the steps ------------------------------------------------------------------------

  defp step({:say, text}, _run, _s, ctx),
    do: for(p <- near(ctx), do: datachron(ctx, p.guid, text))

  defp step({:cast, :sides, spell}, _run, _s, _ctx),
    do: for(tag <- [:north, :south], do: {:cast, {:spawned, tag}, spell, {:spawned, tag}})

  defp step({:cast, tag, spell}, _run, _s, _ctx),
    do: [{:cast, {:spawned, tag}, spell, {:spawned, tag}}]

  # A cross: it is cast as it stands, and burns turning (its telegraphs placed again each phase).
  defp step({:cross, spell, dir}, _run, _s, _ctx) do
    steps = div(cross_turn_ms(), cross_step_ms())

    [
      {:cast, {:spawned, :center}, spell, {:spawned, :center}, turning: true},
      {:timer, {:turn, dir}, cross_fire_ms(), steps}
    ]
  end

  defp step(:begin, run, s, ctx) do
    case area(ctx) do
      %{} = area ->
        players =
          for p <- near(ctx), p.alive?, PlugChallenges.inside?(area, p.position), do: p.guid

        Logger.info("[Evasive] the training sequence starts: #{inspect(players)}")

        # (a run begun with the client's Start: its clock is ahead of the sequence)
        early =
          for p <- Context.players(ctx),
              Plot.on?(ctx, p),
              Context.challenge(ctx, p.guid, @challenge) != nil,
              do: {:challenge, p.guid, :fail, @challenge}

        if players == [] do
          {actions, s} = stop(s, ctx)
          {early ++ actions, s}
        else
          starts = for p <- players, do: {:challenge, p, :start, @challenge}
          run = %{run | players: Map.new(players, &{&1, 0})}
          {early ++ starts ++ [{:timer, :watch, watch_ms()}], %{s | run: run}}
        end

      _ ->
        stop(s, ctx)
    end
  end

  defp step({:gas, which, ms}, _run, s, ctx) do
    {casters, shape} =
      case which do
        :center -> {Context.spawned(ctx, :center), @gas_center_shape}
        :sides -> {Context.spawned(ctx, :north) ++ Context.spawned(ctx, :south), @gas_side_shape}
      end

    gas = s.gas ++ [%{casters: casters, shape: shape, until: Context.now(ctx) + ms}]
    timer = if s.gas == [], do: [{:timer, :gas, gas_tick_ms()}], else: []
    {timer, %{s | gas: gas}}
  end

  defp step({:field, kind, waves}, _run, _s, ctx),
    do: on_timer({:field, kind, waves}, nil, ctx)

  defp step({:prism, ms}, _run, _s, ctx) do
    case area(ctx) do
      %{} = area ->
        {cx, cy, cz} = PlugChallenges.place(@pad, area)

        spawns =
          for i <- 1..prisms() do
            {dx, dz} = random_ring(prism_radius())

            {:spawn, @prism_target, {cx + dx, cy - 0.2, cz + dz},
             %{tag: :prism, keep_height: true, script_data: %{director: ctx.owner, index: i}}}
          end

        until = Context.now(ctx) + ms

        spawns ++
          [
            {:cast, {:spawned, :prism}, @prism_warning, {:spawned, :prism}},
            {:timer, :prism_burn, prism_warning_ms()},
            {:timer, :prism_move, prism_warning_ms() + prism_step_ms(), until},
            {:timer, :prisms_gone, ms}
          ]

      _ ->
        :ok
    end
  end

  defp step({:orbs, ms}, _run, s, ctx) do
    case area(ctx) do
      %{} = area ->
        {cx, cy, cz} = PlugChallenges.place(@pad, area)
        {radius, _} = hd(spiral())

        spawns =
          for j <- 0..(orbs() - 1) do
            a = j * 2 * :math.pi() / orbs()

            {:spawn, @prism_target,
             {cx + radius * :math.cos(a), cy - 0.2, cz + radius * :math.sin(a)},
             %{tag: :orb, keep_height: true, script_data: %{director: ctx.owner, index: j}}}
          end

        burn = prism_warning_ms()

        {spawns ++
           [
             {:cast, {:spawned, :orb}, @prism_warning, {:spawned, :orb}},
             {:timer, :orbs_burn, burn},
             {:timer, {:orb_step, 0}, burn + prism_step_ms()},
             {:timer, :orbs_gone, ms}
           ], %{s | orbs: %{angle: 0.0}}}

      _ ->
        :ok
    end
  end

  defp step(:complete, run, s, ctx) do
    {actions, run} =
      Enum.reduce(run.players, {[], run}, fn {p, hits}, {actions, run} ->
        if MapSet.member?(run.out, p) or Context.challenge(ctx, p, @challenge) == nil do
          {actions, run}
        else
          {actions ++ [{:challenge, p, {:advance, max(@limit - hits, 1)}, @challenge}],
           %{run | out: MapSet.put(run.out, p)}}
        end
      end)

    Logger.info("[Evasive] the training sequence is over")
    {actions ++ [{:cancel_timer, :watch}], %{s | run: run}}
  end

  defp step(:down, run, s, _ctx) do
    downs = for {p, _} <- run.players, do: {:timer, {:down, p}, 0}
    {downs, %{s | run: nil, gas: []}}
  end

  # -- hits -----------------------------------------------------------------------------

  # Each player hit: one more on the counter and "You've been hit!"; the limit fails the challenge.
  defp hits(players, %{run: %{} = run} = s, ctx) do
    {actions, run} =
      Enum.reduce(players, {[], run}, fn p, {actions, run} ->
        hits = Map.get(run.players, p)

        cond do
          hits == nil or MapSet.member?(run.out, p) ->
            {actions, run}

          Context.challenge(ctx, p, @challenge) == nil ->
            {actions, run}

          hits + 1 >= @limit ->
            Logger.info("[Evasive] #{p} is hit #{hits + 1} times: the training fails")

            {actions ++
               hit_line(ctx, p) ++
               [{:challenge, p, :fail, @challenge}, {:timer, {:down, p}, down_ms()}],
             %{run | players: Map.put(run.players, p, hits + 1), out: MapSet.put(run.out, p)}}

          true ->
            {actions ++ hit_line(ctx, p) ++ [{:challenge, p, {:advance, 1}, @challenge}],
             %{run | players: Map.put(run.players, p, hits + 1)}}
        end
      end)

    {actions, %{s | run: run}}
  end

  defp hits(_players, s, _ctx), do: {[], s}

  # A hazard this script checks itself (the gas, the prism lasers, the orbs): the players in it are hit, and
  # hurt by a share of their health (`hazard_share/0`).
  defp struck(players, %{run: %{out: out}} = s, ctx) do
    case Enum.reject(players, &MapSet.member?(out, &1.guid)) do
      [] ->
        {[], s}

      players ->
        {actions, s} = hits(Enum.map(players, & &1.guid), s, ctx)

        hurts =
          for p <- players,
              do: {:hurt, p.guid, max(round((p.max_health || 0) * hazard_share()), 1), :self}

        {actions ++ hurts, s}
    end
  end

  defp struck(_players, s, _ctx), do: {[], s}

  defp hit_line(ctx, player) do
    case BezgelorData.get_text(@hit_text) do
      {:ok, text} -> [datachron(ctx, player, text)]
      :error -> []
    end
  end

  # Who stands in a shape placed on each of the units (their positions and facings now), of the players in the
  # run: their views.
  defp in_shapes(ctx, %{run: %{players: players}}, guids, shape) do
    shapes = BossKit.shapes(shape)

    for guid <- guids,
        %{position: {_, _, _} = at} = unit <- [Context.creature(ctx, guid)],
        p <- BossKit.players_inside(ctx, shapes, at, BossKit.yaw(unit)),
        Map.has_key?(players, p.guid),
        uniq: true,
        do: p
  end

  defp in_shapes(_ctx, _s, _guids, _shape), do: []

  # -- the run --------------------------------------------------------------------------

  # Who is still in the run: a player whose challenge ended (failed, left the platform, abandoned) is
  # out and taken down; with nobody left the sequence stops.
  defp watch(ctx) do
    s = Context.state(ctx)

    case s.run do
      %{players: players} = run when map_size(players) > 0 ->
        gone =
          for {p, _} <- players,
              not MapSet.member?(run.out, p),
              Context.challenge(ctx, p, @challenge) == nil,
              do: p

        run = %{run | out: Enum.reduce(gone, run.out, &MapSet.put(&2, &1))}
        downs = for p <- gone, do: {:timer, {:down, p}, down_ms()}

        if MapSet.size(run.out) >= map_size(players) do
          Logger.info("[Evasive] nobody is left in the training sequence: it stops")
          {more, s} = stop(%{s | run: run}, ctx)
          {downs ++ more, s}
        else
          {downs ++ [{:timer, :watch, watch_ms()}], %{s | run: run}}
        end

      _ ->
        :ok
    end
  end

  # The sequence stops: its steps are called off, the hazards go.
  defp stop(s, _ctx) do
    cancels = for i <- 0..(length(@timeline) - 1), do: {:cancel_timer, {:step, i}}

    {cancels ++
       [
         {:cancel_timer, :gas},
         {:cancel_timer, :prism_move},
         {:cancel_timer, :prism_tick},
         {:stop_casting, {:spawned, :center}},
         {:stop_casting, {:spawned, :plasma}},
         {:stop_casting, {:spawned, :north}},
         {:stop_casting, {:spawned, :south}},
         {:despawn, {:spawned, :prism}},
         {:despawn, {:spawned, :orb}}
       ], %{s | run: nil, gas: [], orbs: nil}}
  end

  # -- helpers --------------------------------------------------------------------------

  # The players about the platform (the plot's players: they hear the countdown).
  defp near(ctx) do
    case area(ctx) do
      %{} = area ->
        Context.players_in_range(ctx, PlugChallenges.place({0.0, 0.0, 0.0}, area), 45.0)

      _ ->
        []
    end
  end

  defp datachron(ctx, player, text),
    do:
      {:packet, player,
       %ServerChat{channel_type: @datachron, text: text, unit_id: ctx.owner || 0}}

  # A random point within `radius` of the centre (uniform over the disc): {dx, dz}.
  defp random_in(radius) do
    r = radius * :math.sqrt(:rand.uniform())
    a = :rand.uniform() * 2 * :math.pi()
    {r * :math.cos(a), r * :math.sin(a)}
  end

  defp random_ring({low, high}) do
    r = low + (high - low) * :rand.uniform()
    a = :rand.uniform() * 2 * :math.pi()
    {r * :math.cos(a), r * :math.sin(a)}
  end

  @doc """
  Where a prism laser at `{dx, dz}` from the pad goes next: `prism_step/0` metres off in a random
  direction (Knock Random's 5 to 5.5 m), kept within `prism_radius/0` of the pad (folded back in).
  """
  def prism_next({dx, dz}) do
    {low, high} = prism_step()
    {_, far} = prism_radius()
    d = low + (high - low) * :rand.uniform()
    a = :rand.uniform() * 2 * :math.pi()
    {nx, nz} = {dx + d * :math.cos(a), dz + d * :math.sin(a)}
    r = :math.sqrt(nx * nx + nz * nz)

    if r > far, do: {nx * (2 * far - r) / r, nz * (2 * far - r) / r}, else: {nx, nz}
  end

  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]
end

defmodule BezgelorWorld.Scripts.Housing.HazardCaster do
  @moduledoc """
  A hazard unit of the Protostar Hazard Training Course (Creature2 47041 Proto Hazard Center Caster,
  47073 Side Caster, 46992 Plasma Barrage Target, 47029 Prism Laser Target), spawned by
  `BezgelorWorld.Scripts.Housing.EvasiveManeuvers`: invisible, it never moves, fights or can be
  hurt; it casts the hazards the console's script tells it to, and hands their hits (its spells'
  RavelSignal rows) to that script.
  """
  use BezgelorWorld.Script, creature: [47_041, 47_073, 46_992, 47_029], name: "HazardCaster"

  alias BezgelorWorld.Script.Context

  @impl true
  def on_load(_ctx) do
    [
      {:set_flags, :self,
       %{
         passive: true,
         stationary: true,
         invulnerable: true,
         untargetable: true,
         fixed_facing: true
       }},
      {:auto_attack, :self, false}
    ]
  end

  @impl true
  def on_ravel_signal(spell4_id, signals, ctx) do
    case (Context.spawn_data(ctx) || %{})[:director] do
      director when is_integer(director) ->
        [{:signal, {:creature, director}, :ravel, %{spell4_id: spell4_id, signals: signals}}]

      _ ->
        :ok
    end
  end
end

defmodule BezgelorWorld.Scripts.Housing.GravLift do
  @moduledoc """
  The Protostar Grav Lift of the Protostar Hazard Training Course (Creature2 46991): a living player
  who steps on it is thrown up onto the Training Platform (recordings: the lift's column throws the
  player up and onto the platform in about a second). Designed: the flight's time and height
  (`flight/0`) and where it lands (`EvasiveManeuvers.landing/0`, the octagon's east side); the
  client's GravLift spell (45647, a kind 11 launch that the client flies on its own) is not cast, a
  flight the server puts the player on lands where the platform is.
  """
  use BezgelorWorld.Script, creature: [46_991], range: 1.5, name: "GravLift"

  require Logger

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.EvasiveManeuvers

  @doc "The flight up: its time (ms) and the height of its arc above the platform (m)."
  def flight, do: %{ms: 1_200, height: 3.0}

  @impl true
  def on_load(_ctx) do
    [
      {:set_flags, :self,
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:auto_attack, :self, false}
    ]
  end

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    case {(Context.spawn_data(ctx) || %{})[:area], Map.get(p, :alive?, true)} do
      {%{} = area, true} ->
        Logger.debug("[Evasive] the grav lift throws #{player} up")

        [
          {:push, player, PlugChallenges.place(EvasiveManeuvers.landing(), area),
           flight: flight()}
        ]

      _ ->
        :ok
    end
  end
end
