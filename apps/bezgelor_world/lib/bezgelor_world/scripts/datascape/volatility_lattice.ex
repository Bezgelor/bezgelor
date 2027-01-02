defmodule BezgelorWorld.Scripts.Datascape.VolatilityLattice do
  @moduledoc """
  The Volatility Lattice (Datascape "WDB" challenge room, objective 394): Avatus
  (WDB, Creature2 48213, can't be targeted) hunts the raid while it climbs to Exit
  Power 100. Research: `docs/raids/datascape.md` ("5. Volatility Lattice"). The room
  is won when Exit Power is 100 (Avatus is then removed, which saves the
  encounter), lost when the 576 s enrage (reference, RaidCore) strikes.

    * **Exit Power** (objective 1817; reference: 100 points to escape): one point
      every 4 s and four more for each Null and Void solved (designed: the
      source gives the goal, not the gain).
    * **The timetable** (reference, RaidCore and LUI BossMods): from the pull the first Data Devourer comes after 10 s and
      Null and Void after 45 s; then a Devourer every 15 s and Null and Void every 50 s. Each intermission begins them anew,
      with the beam: 44 s (beam), 53 s (Devourer) and 58 s (Null and Void) after the Secure Sector ports are announced, 58,
      68 and 75 s after the Vertical Locomotion ports are. The pull's first beam and its interval are the guess they were.
    * **Disintegration Sequence**: "Avatus sets his focus on X!" marks a random player for 15 s (Mark of Enmity, 47160;
      derived). The beam comes down where they stand (46725, a circle of 5 m, 3 s), burns whoever is in it every half second
      (46727) and goes after them, and every second it leaves ground behind that burns for 15 s more (69579; derived: the rows
      of 46727). That it goes at 5 m/s is designed: who keeps running gets away from it.
    * **Null and Void** (69485, cast 10 s, r150; reference: 10 s timeout, "turn off 4 pillars or wipe"): four Circuit Breakers (48439,
      63,543 health, derived) stand on a 22 m ring; each switched off (activated,
      or destroyed) counts; all four within 10 s and it passes, else the raid dies.
    * **Data Devour** (47012, cast 10 s): a Data
      Devourer (48771, 47,214 health, derived) runs from the room's edge to a floor
      cube and eats it (cast 10 s); one alive when the cast ends destroys the cube:
      "Malware Byter" (2522) is lost and anyone within 5 m of it falls.
    * **Format C:\\ and Obliterate** (47023, cast 15 s, at 40 and 80 % Exit Power: it kills who
      stays in its square of 60 x 60 m, and the floor goes on some 12 m beyond it on every side;
      46870, cast 5 s after each): three Logic Walls (48483) stand around; whoever
      stands in Obliterate's field when it lands and is not within 7 m of one is
      dead, and nobody else is touched (designed: "hide behind the Logic Wall"; the
      client's line of sight is not modelled). The field is the half of the room he
      looks at.
    * **Omega Laser** (47161, at 20 and 60 % Exit Power): the beam is the spell's.

  Script state for the simulator: `power`, `blocks_lost`, `breakers`, `phase`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Script.{Context, Encounter, PlaceHealth}

  @event 157
  @power_objective 1817
  @breaker 48_439
  @devourer 48_771
  @wall 48_483

  @null_and_void 69_485
  @devour 47_012
  @format 47_023
  @obliterate 46_870
  @omega 47_161

  @power_every 4_000
  @void_power 4
  # reference (RaidCore, LUI BossMods): the pull, and from one to the next
  @void_first 45_000
  @void_every 50_000
  @void_ms 10_200
  # The breaker's and the devourer's are the client's creature formula (derived).
  @breaker_health 63_543
  @devourer_first 10_000
  @devourer_every 15_000
  @devourer_walk 6_000
  @devour_ms 10_200
  @devourer_health 47_214
  @cubes 12
  @cube_radius 12.0
  @fall_radius 5.0
  @format_at [40, 80]
  @omega_at [20, 60]
  # reference (the same two): the first of each after an intermission is announced
  @after_secure [beam: 44_000, devourer: 53_000, void: 58_000]
  @after_jump [beam: 58_000, devourer: 68_000, void: 75_000]
  # Mark of Enmity, the beam, what it burns and the ground it leaves. Its unit is the room's unseen one.
  @mark 47_160
  @beam 46_725
  @burn 46_727
  @sector 69_579
  @beam_unit 48_556
  @beam_first 20_000
  @beam_every 44_000
  @marked_ms 15_000
  @aim_ms 3_000
  @chase_ms 500
  @sector_every 2
  # designed (m/s)
  @chase_speed 5.0
  @sector_ms 15_000
  # ChatChannelType Datachron.
  @datachron 23
  # (what he casts beside a cast under way neither turns him nor ends that)
  @beside [keep_rotation: true, keep_cast: true]
  @format_ms 15_200
  @obliterate_ms 5_200
  @wall_radius 7.0
  # Obliterate's field, 270 x 230 m before him (TelegraphDamage, the client's row).
  @obliterate_field 4_937

  @doc "The twelve floor cubes around the room's centre (guess: the room's geometry is not in the client data we read)."
  def cubes({cx, cy, cz}), do: for(k <- 0..(@cubes - 1), do: {cx + @cube_radius * :math.cos(2 * :math.pi() * k / @cubes), cy, cz + @cube_radius * :math.sin(2 * :math.pi() * k / @cubes)})

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      centre =
        case Context.owner(ctx) do
          %{position: p} -> p
          _ -> {0.0, 0.0, 0.0}
        end

      {[{:set_flags, :self, %{invulnerable: true, stationary: true}}],
       Map.merge(state(ctx), %{centre: centre, power: 0, marks: [], blocks_lost: 0, breakers_off: 0, voiding: false, devourers: 0, beams: 0, lost_cubes: [], hiding: false, done: false})}
    end)
  end

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn ctx ->
      {[{:timer, :power, @power_every}, {:timer, :void, @void_first}, {:timer, :devourer, @devourer_first}, {:timer, :beam, @beam_first}, {:public_event, :set, @event, {@power_objective, 0}}],
       %{state(ctx) | power: 0, marks: []}}
    end)
  end

  # -- Exit Power: the timer -----------------------------------------------------------------------

  @impl true
  def on_timer(:power, _data, ctx), do: raise_power(ctx, 1)

  # -- Null and Void ----------------------------------------------------------------------------------

  def on_timer(:void, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil or s.done ->
        :ok

      s.hiding ->
        [{:timer, :void, 5_000}]

      true ->
        {cx, cy, cz} = s.centre

        breakers =
          for k <- 0..3 do
            a = k * :math.pi() / 2
            {:spawn, @breaker, {cx + 22.0 * :math.cos(a), cy, cz + 22.0 * :math.sin(a)}, %{tag: :breaker, faction: 1209, level: 50}}
          end

        Logger.info("[Script] Volatility Lattice: Avatus prepares to delete all data!", zone_id: ctx.world_id)
        mechanic(ctx, "null_and_void", "started")

        {announce(ctx, "Avatus prepares to delete all data!") ++
           [{:cast, :self, @null_and_void, :self}] ++
           breakers ++ [{:timer, :breaker_flags, 300}, {:timer, :void_end, @void_ms}, {:timer, :void, @void_every}],
         %{s | voiding: true, breakers_off: 0}}
    end
  end

  def on_timer(:breaker_flags, _data, ctx),
    do: [{:set_flags, {:spawned, :breaker}, %{passive: true, stationary: true}}, {:auto_attack, {:spawned, :breaker}, false}, {:set_max_health, {:spawned, :breaker}, PlaceHealth.of(ctx, @breaker_health)}]

  def on_timer(:void_end, _data, ctx) do
    s = state(ctx)

    cond do
      not s.voiding ->
        :ok

      true ->
        Logger.info("[Script] Volatility Lattice: Null and Void was not stopped (#{s.breakers_off}/4)", zone_id: ctx.world_id)
        mechanic(ctx, "null_and_void", "failed")
        {[{:despawn, {:spawned, :breaker}}, {:hurt, :players, 100_000_000, nil}], %{s | voiding: false}}
    end
  end

  # -- Data Devourers ------------------------------------------------------------------------------------

  def on_timer(:devourer, _data, ctx) do
    s = state(ctx)

    if s.phase == nil or s.done do
      :ok
    else
      {cx, cy, cz} = s.centre
      n = s.devourers + 1
      tag = {:devourer, n}
      a = :rand.uniform() * 2 * :math.pi()
      cube = Enum.random(cubes(s.centre) -- s.lost_cubes)

      {[
         {:spawn, @devourer, {cx + 45.0 * :math.cos(a), cy, cz + 45.0 * :math.sin(a)}, %{tag: tag, faction: 1209, level: 50}},
         {:timer, {:devourer_setup, tag, cube}, 300},
         {:timer, {:devourer_eat, tag, cube}, @devourer_walk},
         {:timer, :devourer, @devourer_every}
       ], %{s | devourers: n}}
    end
  end

  def on_timer({:devourer_setup, tag, cube}, _data, ctx),
    do: [{:set_flags, {:spawned, tag}, %{passive: true}}, {:set_max_health, {:spawned, tag}, PlaceHealth.of(ctx, @devourer_health)}, {:move_to, {:spawned, tag}, cube, 7.0}]

  def on_timer({:devourer_eat, tag, cube}, _data, ctx) do
    if alive?(ctx, tag),
      do: [{:cast, {:spawned, tag}, @devour, {:spawned, tag}}, {:timer, {:devoured, tag, cube}, @devour_ms}],
      else: :ok
  end

  # The cast is over and the Devourer is alive: the cube is gone.
  def on_timer({:devoured, tag, cube}, _data, ctx) do
    s = state(ctx)

    if alive?(ctx, tag) and not s.done do
      Logger.info("[Script] Volatility Lattice: a Data Devourer destroyed a cube", zone_id: ctx.world_id)
      mechanic(ctx, "data_devour", "cube_destroyed")
      fallen = for p <- Context.players(ctx), p.alive?, Context.distance(p.position, cube) <= @fall_radius, do: {:hurt, p.guid, 100_000_000, nil}

      {[{:despawn, {:spawned, tag}}, {:signal, :map, :challenge_failed, %{objective: 2522, why: "a Data Devourer destroyed a cube"}}] ++ fallen,
       %{s | blocks_lost: s.blocks_lost + 1, lost_cubes: [cube | s.lost_cubes]}}
    else
      :ok
    end
  end

  # -- the beam --------------------------------------------------------------------------------------------

  def on_timer(:beam, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil or s.done ->
        :ok

      player = focus(ctx) ->
        n = s.beams + 1
        tag = {:beam, n}
        beam = {:spawned, tag}
        mechanic(ctx, "disintegration_sequence", "started")

        {announce(ctx, "Avatus sets his focus on #{player.name}!") ++
           [
             {:cast, :self, @mark, player.guid, @beside},
             {:spawn, @beam_unit, player.position,
              %{tag: tag, faction: 1209, level: 50, inherit_stats: true}},
             {:set_flags, beam,
              %{invulnerable: true, passive: true, never_fights: true, untargetable: true}},
             {:auto_attack, beam, false},
             {:cast, beam, @beam, beam, skip_proxies: [@burn]},
             {:timer, {:beam_burns, tag, player.guid}, @aim_ms},
             {:timer, {:beam_ends, tag}, @marked_ms},
             {:timer, :beam, @beam_every}
           ], %{s | beams: n}}

      true ->
        [{:timer, :beam, 5_000}]
    end
  end

  def on_timer({:beam_burns, tag, guid}, _data, ctx) do
    if Context.spawned(ctx, tag) == [],
      do: :ok,
      else: [
        {:cast, {:spawned, tag}, @burn, {:spawned, tag},
         field: true, follow_target: true, skip_proxies: [@sector]}
        | chase(ctx, tag, guid, 0)
      ]
  end

  def on_timer({:beam_chases, tag}, {guid, n}, ctx),
    do: if(Context.spawned(ctx, tag) == [], do: :ok, else: chase(ctx, tag, guid, n))

  # The ground it burned lies where the beam was as it was cast, so its unit stays until the last of that is out.
  def on_timer({:beam_ends, tag}, _data, _ctx) do
    beam = {:spawned, tag}

    [
      {:cancel_timer, {:beam_chases, tag}},
      {:stop_casting, beam},
      {:stop, beam},
      {:timer, {:beam_gone, tag}, @sector_ms + 1_000}
    ]
  end

  def on_timer({:beam_gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  # -- Format C:\ and Obliterate ----------------------------------------------------------------------------

  def on_timer(:format, _data, ctx) do
    s = state(ctx)

    if s.phase == nil or s.done do
      :ok
    else
      {cx, cy, cz} = s.centre

      walls =
        for k <- 0..2 do
          a = k * 2 * :math.pi() / 3 + 0.5
          {:spawn, @wall, {cx + 14.0 * :math.cos(a), cy, cz + 14.0 * :math.sin(a)}, %{tag: :wall, faction: 1209, level: 50}}
        end

      Logger.info("[Script] Volatility Lattice: Format C:\\", zone_id: ctx.world_id)
      mechanic(ctx, "format", "started")

      {announce(ctx, "The Secure Sector Enhancement Ports have been activated!") ++
         anew(@after_secure) ++
         [{:cast, :self, @format, :self}] ++ walls ++ [{:timer, :wall_flags, 300}, {:timer, :obliterate, @format_ms}], %{s | hiding: true}}
    end
  end

  def on_timer(:wall_flags, _data, _ctx),
    do: [{:set_flags, {:spawned, :wall}, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, {:spawned, :wall}, false}]

  # Its field covers all the room before him, and its pulses (35 % of a life every 250 ms) took also who hid at a wall there: the
  # client spares who is in the walls' Safe Zone (46910), which nothing gives yet. So the cast itself takes no player, and
  # `:obliterated` kills who is in the field then and not at a wall.
  def on_timer(:obliterate, _data, ctx) do
    if state(ctx).phase == nil, do: :ok, else: [{:cast, :self, @obliterate, :self, strikes: [@wall]}, {:timer, :obliterated, @obliterate_ms}]
  end

  def on_timer(:obliterated, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      walls = for w <- Context.spawned(ctx, :wall), c = Context.creature(ctx, w), c, do: c.position

      field = obliterate_field(ctx)

      exposed =
        for p <- Context.players(ctx), p.alive?, field != nil, Telegraph.inside?(field, p.position, 1.0),
            not Enum.any?(walls, &(Context.distance(p.position, &1) <= @wall_radius)),
            do: {:hurt, p.guid, 100_000_000, nil}

      mechanic(ctx, "obliterate", "#{length(exposed)}_exposed")
      {exposed ++ [{:despawn, {:spawned, :wall}}], %{s | hiding: false}}
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # As the client draws it: from where he stands, the way he looks (he holds that for the whole cast).
  defp obliterate_field(ctx) do
    with %{position: at, rotation: {yaw, _, _}} <- Context.owner(ctx),
         {:ok, row} <- BezgelorData.Store.get(:telegraph_damage, @obliterate_field) do
      Telegraph.new(row, at, yaw, caster_is_player: false)
    else
      _ -> nil
    end
  end

  defp focus(ctx) do
    case for p <- Context.reached(ctx, Context.players(ctx)), p.alive?, do: p do
      [] -> nil
      players -> Enum.random(players)
    end
  end

  # A step of the beam after the one it marks (who has fallen or left is followed no more), and every second the ground
  # it stands on.
  defp chase(ctx, tag, guid, n) do
    beam = {:spawned, tag}

    left =
      if rem(n, @sector_every) == 0,
        do: [{:cast, :self, @sector, beam, [{:field, true} | @beside]}],
        else: []

    after_them =
      case Context.player(ctx, guid) do
        %{alive?: true, position: to} -> [{:move_to, beam, to, @chase_speed}]
        _ -> []
      end

    left ++ after_them ++ [{:timer, {:beam_chases, tag}, @chase_ms, {guid, n + 1}}]
  end

  # As the Datachron says it, to everyone in the room.
  defp announce(ctx, text),
    do:
      for(
        p <- Context.players(ctx),
        do: {:packet, p.guid, %ServerChat{channel_type: @datachron, text: text, unit_id: 0}}
      )

  # -- switches -----------------------------------------------------------------------------------------------

  @impl true
  def on_signal(:breaker_off, _guid, ctx) do
    s = state(ctx)

    if s.voiding do
      off = s.breakers_off + 1

      if off >= 4 do
        Logger.info("[Script] Volatility Lattice: all four pillars are off, Null and Void passes", zone_id: ctx.world_id)
        mechanic(ctx, "null_and_void", "stopped")
        {acts, s} = pass_void(ctx, %{s | voiding: false, breakers_off: 0})
        {[{:cancel_timer, :void_end}, {:despawn, {:spawned, :breaker}}] ++ acts, s}
      else
        {[], %{s | breakers_off: off}}
      end
    else
      :ok
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  # -- Exit Power ------------------------------------------------------------------------------------

  defp raise_power(ctx, n) do
    s = state(ctx)

    if s.phase == nil or s.done do
      :ok
    else
      power = min(s.power + n, 100)
      due = for m <- @format_at ++ @omega_at, power >= m, m not in s.marks, do: m
      s = %{s | power: power, marks: s.marks ++ due}
      meter = [{:public_event, :set, @event, {@power_objective, power}}]

      if power >= 100 do
        escape(ctx, s, meter)
      else
        {meter ++ Enum.flat_map(due, &stage(&1, ctx)) ++ [{:timer, :power, @power_every}], s}
      end
    end
  end

  defp stage(m, _ctx) when m in @format_at, do: [{:timer, :format, 500}]

  defp stage(m, ctx) when m in @omega_at,
    do: announce(ctx, "The Vertical Locomotion Enhancement Ports have been activated!") ++ anew(@after_jump) ++ [{:cast, :self, @omega, :self}]

  # (each in place of the one under way)
  defp anew(times), do: for({name, ms} <- times, do: {:timer, name, ms})

  defp escape(ctx, s, meter) do
    Logger.info("[Script] Volatility Lattice: Exit Power 100, the raid escapes", zone_id: ctx.world_id)
    mechanic(ctx, "exit_power", "escaped")
    {meter ++ cleanup(s) ++ [{:set_flags, :self, %{invulnerable: false}}, {:kill, :self}], %{s | done: true}}
  end

  defp pass_void(ctx, s) do
    power = min(s.power + @void_power, 100)
    s = %{s | power: power}
    meter = [{:public_event, :set, @event, {@power_objective, power}}]
    if power >= 100, do: escape(ctx, s, meter), else: {meter, s}
  end

  # -- reset, death ----------------------------------------------------------------------------------------------

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      s = state(ctx)
      {cleanup(s) ++ [{:public_event, :set, @event, {@power_objective, 0}}, {:set_flags, :self, %{invulnerable: true}}],
       %{s | power: 0, marks: [], blocks_lost: 0, breakers_off: 0, voiding: false, devourers: 0, beams: 0, lost_cubes: [], hiding: false, done: false}}
    end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx -> {cleanup(state(ctx)), state(ctx)} end)
  end

  defp cleanup(s) do
    devourers = for n <- 1..max(s.devourers, 1), do: {:despawn, {:spawned, {:devourer, n}}}
    beams = for n <- 1..max(s.beams, 1), do: {:despawn, {:spawned, {:beam, n}}}
    devourers ++ beams ++ [{:despawn, {:spawned, :breaker}}, {:despawn, {:spawned, :wall}}]
  end

  defp alive?(ctx, tag), do: Enum.any?(Context.spawned(ctx, tag), &match?(%{alive?: true}, Context.creature(ctx, &1)))

  defp mechanic(ctx, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Volatility Lattice", mechanic: mechanic, outcome: outcome, world_id: ctx.world_id, instance_id: instance_id})
  end
end

defmodule BezgelorWorld.Scripts.Datascape.CircuitBreaker do
  @moduledoc """
  A Circuit Breaker of the Volatility Lattice (Creature2 48439, the pillar of Null
  and Void): activating it, or destroying it, switches it off
  (`BezgelorWorld.Scripts.Datascape.VolatilityLattice`).
  """
  use BezgelorWorld.Script, creature: [48_439]

  @avatus 48_213

  @impl true
  def on_activate(_player, _unit, kind, ctx) when kind in [:activate, :plain, :interact],
    do: [{:signal, {:creature_id, @avatus}, :breaker_off, ctx.owner}, {:despawn, :self}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_death(_killer, ctx), do: [{:signal, {:creature_id, @avatus}, :breaker_off, ctx.owner}]
end
