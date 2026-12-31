defmodule BezgelorWorld.Scripts.Skullcano.Mordechai do
  @moduledoc """
  Mordechai Redmoon (objective 324; Creature2 24489 / 24895): the encounter block in
  `skullcano.json` (three laser phases and three boss phases, the boss rotation)
  plus the Terraformer. Research: `docs/dungeons/skullcano.md`,
  `docs/research/2026-10-12-skullcano.md`.

    * **The lasers** (`laser_start` / `laser_stop`, sent by the laser phases'
      `on_enter`): the client has no rotating telegraph, so each beam is a Molten
      Torrent (Spell4 39391 on both difficulties: TelegraphDamage 1722, a 7 m x 175 m cross, 4 s cast,
      then the channel, its proxy 39394 the heavy hit) cast by an invisible unit that stands on the Terraformer and faces
      the next angle; a new one every step (2.0 s, 1.6 s, 1.2 s over the three phases: "faster
      each time"), turning 22.5 degrees each and alternating the direction per phase,
      each gone 5.5 s after it appears. The unit has the boss's damage scale. The lava pit in the
      middle (6 m round the Terraformer) kills whoever stands in it while the lasers run.
    * **Evasive Maneuver** (`laser_start` / `laser_stop`): "Mordechai leaves the room for the Laser Phase [...] After a
      time, the beams will fade out and Mordechai will appear again" (the wiki). His platform is in no table, so he
      jumps up where he stands (52855, the visual only), is out of every player's sight and untargetable 1 s later, and
      when the lasers end comes down 3 m beside a living player picked at random (52955; "Jump to Player"), looking at
      them, and fights from there (guess: where and beside whom). No landing damage: the client's Targeted AOE (52881)
      is a forced move only.
    * **The turrets**: where a Turret Grenade lands (Spell4 39492 -> 39493, "Damage/Summon Proxy") a Redmoon
      Chaingun (Creature2 26236 normal / 26238 veteran, tagged e324, RangedDPS; `Scripts.Skullcano.Chaingun`)
      stays and fires Blast (39564, "e324 - Mordechai - Turret - Auto-Attack") at the nearest player in range;
      it can be killed, stays when he leaves for the lasers (a 2015 veteran run: one is still there 5 s after he
      left, https://www.youtube.com/watch?v=Q9fNxG9IK1Q, 20:48 to 20:53) and is destroyed by the first big beam
      that reaches it ("Mordechai throws out a turret to the
      targeted zone. Mordechai's cast can be interrupted, but the turrets cannot be once they are placed. These
      turrets' energy orb bullets do damage", https://wildstaronline-archive.fandom.com/wiki/Skullcano; the
      name above it in that run says "Redmoon Chaingun"; its range and rate are a guess).
    * **The small lasers** (veteran): from the first boss phase to the end of the fight the
      Terraformer also turns thin beams, Molten Torrent tier 2 (Spell4 63328: TelegraphDamage 2193, a
      2.8 m x 175 m cross, its param01 5.75 against the big beam's 30; its proxy 63367 "Slag" snares and burns
      for 6 s, texts 553584 / 553604), the same way: a new one every 2 s, turning 22.5 degrees,
      each gone 5.5 s after it appears. When a laser phase starts they stop for the big beams' 4 s cast, then
      turn the other way from them ("Small Laser Beams (Veteran): During the Boss Phase, Mordechai will start
      up Small Laser Beams that rotate around the room ... they will stop spinning when the Large Laser Beams
      spawn, but as soon as the Large Laser Beams start moving the Small Laser Beams will start moving again
      in the opposite direction", https://wildstaronline-archive.fandom.com/wiki/Skullcano). The cadence is a
      guess; jumping over them (the client's height) is not modelled.
    * **The overcharge** (the "Overcharge" ability, a text and 6 s later): whoever faces the
      Terraformer (within 80 degrees of looking at it) is blinded (Seared Eyes 63397, Blind
      and Vulnerability 5 s) and loses challenge 944 "Like Starin' at the Sun"; if Mordechai
      faces it he is blinded and stands still 5 s (Seared Eyes on himself: the Moment of
      Opportunity). An overload that did not blind him loses 944 as well. Everyone takes a
      tenth of their health from the blast (Combustion 39501's own 1.65 coefficient is much
      more: designed, a flat tenth). The facing is the entity's yaw against the angle to the
      Terraformer, the client's yaw convention is assumed (open question for the client).

  Signals to the map: `boss_engaged` / `boss_reset` / `boss_down`, `blinded`, `overload_missed`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorCore.Telegraph

  @hazard 56_572
  @chaingun %{"normal" => 26_236, "veteran" => 26_238}
  # the grenade's 1 s cast and 1.5 s channel, then the turret stands
  @turret_land_ms 2_500
  @turret_tags 8
  @hostile 691
  @torrent 39_391
  @small_torrent 63_328
  @small_step_ms 2_000
  @small_pause_ms 4_000
  @small_tags 8
  @beam_ms 5_500
  # a big beam is there after its spell's 4 s cast; its cross on the ground (TelegraphDamage 1722)
  @beam_cast_ms 4_000
  @beam_cross %{damageShapeEnum: 3, param00: 7.0, param01: 30.0, param02: 175.0}
  @beam_turn :math.pi() / 8
  @pit_radius 6.0
  @warning_ms 6_000
  @facing_limit :math.pi() * 80 / 180
  @seared_eyes 63_397
  @stand_ms 5_000
  @blast_share 0.10
  @warn_text 323_047
  @boom_text 323_156

  @doc "The Terraformer's place: the arena centre (`skullcano.json` spawn `sk-terraformer`)."
  def terraformer_position do
    case BezgelorData.Instances.for_world(1263) do
      %{"spawns" => spawns} ->
        Enum.find_value(spawns, fn
          %{"id" => "sk-terraformer", "position" => [x, y, z]} -> {x / 1, y / 1, z / 1}
          _ -> nil
        end)

      _ ->
        nil
    end
  end

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{laser: nil, beams: 0, overcharge: false, direction: 1, lasers_done: 0, small: nil, firing: nil})}
    end)
  end

  @impl true
  def on_signal("laser_start", data, ctx) do
    s = state(ctx)
    ms = data["ms"] || 20_000
    step = data["step"] || 2_000
    dir = if rem(s.lasers_done, 2) == 0, do: 1, else: -1
    Logger.info("[Script] Mordechai: laser phase #{s.lasers_done + 1} (#{ms} ms, a beam every #{step} ms)", zone_id: ctx.world_id)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Mordechai Redmoon", mechanic: "laser_phase", outcome: "#{s.lasers_done + 1}"})

    # he leaves (Evasive Maneuver): no swings while the lasers run (a hold would stop his casts as well), the jump up, then
    # out of sight; his turrets stay (the big beams destroy them)
    # (veteran: the small beams wait for the big beams' cast, then turn the other way)
    {small_actions, small} =
      case s.small do
        %{} = small -> {[{:cancel_timer, :small_beam}, {:timer, :small_beam, @small_pause_ms}], %{small | dir: -dir}}
        nil -> {[], nil}
      end

    {[{:auto_attack, :self, false}, {:timer, :beam, 600}, {:timer, :laser_over, ms}] ++ jump_up() ++ small_actions,
     %{s | laser: %{ends: now(ctx) + ms, step: step, angle: 0.0}, direction: dir, lasers_done: s.lasers_done + 1, small: small, firing: s.lasers_done + 1}}
  end

  def on_signal("laser_stop", _data, ctx) do
    s = state(ctx)

    # veteran: the first boss phase starts the small beams, which run to the end of the fight
    {small_actions, small} =
      if veteran?(ctx) and s.small == nil,
        do: {[{:timer, :small_beam, 600}], %{angle: 0.0, dir: 1, n: 0}},
        else: {[], s.small}

    {[{:auto_attack, :self, args(ctx).auto_attack} | laser_off()] ++ jump_down(ctx) ++ small_actions, %{s | laser: nil, small: small, firing: nil}}
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_timer(:beam, _data, ctx) do
    s = state(ctx)

    case {s.laser, terraformer_position()} do
      {%{ends: ends, step: step, angle: angle} = laser, {_, _, _} = center} ->
        if now(ctx) >= ends do
          :ok
        else
          tag = :"beam_#{s.beams}"

          actions =
            beam_unit(ctx, tag, center, angle) ++
              [
                {:cast, {:spawned, tag}, @torrent, {:spawned, tag}},
                {:timer, {:beam_gone, tag}, @beam_ms},
                {:timer, {:beam_on, s.lasers_done, angle}, @beam_cast_ms},
                {:timer, :beam, step}
              ] ++ pit(ctx, center)

          {actions, %{s | laser: %{laser | angle: angle + s.direction * @beam_turn}, beams: s.beams + 1}}
        end

      _ ->
        :ok
    end
  end

  # Veteran: the next small beam (a ring of tags: each lives 5.5 s, a new one every 2 s).
  def on_timer(:small_beam, _data, ctx) do
    s = state(ctx)

    case {s.small, terraformer_position()} do
      {%{angle: angle, dir: dir, n: n} = small, {_, _, _} = center} ->
        tag = :"small_beam_#{rem(n, @small_tags)}"

        actions =
          [{:despawn, {:spawned, tag}}] ++
            beam_unit(ctx, tag, center, angle) ++
            [{:cast, {:spawned, tag}, @small_torrent, {:spawned, tag}}, {:timer, {:beam_gone, tag}, @beam_ms}, {:timer, :small_beam, @small_step_ms}]

        {actions, %{s | small: %{small | angle: angle + dir * @beam_turn, n: n + 1}}}

      _ ->
        :ok
    end
  end

  def on_timer({:beam_gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  # A big beam destroys the turrets in its cross: Molten Torrent 39391 has a damage row for the Chaingun alone
  # (Spell4Effects 159649, prerequisite 13853: Creature2 26236 or 26238), parameter 7 at 2.0; the small beams' 63328
  # has none. A creature's spell hits its foes only here, and the turret is on his side: the script applies the row.
  def on_timer({:beam_on, phase, angle}, _data, ctx) do
    with ^phase <- state(ctx).firing, {_, _, _} = center <- terraformer_position() do
      cross = Telegraph.new(@beam_cross, center, angle)

      for {_, id} <- @chaingun, c <- Context.creatures(ctx, id), Telegraph.inside?(cross, c.position, 1.0), do: {:kill, c.guid}
    else
      _ -> :ok
    end
  end

  def on_timer(:laser_over, _data, ctx), do: {[{:cancel_timer, :beam}], %{state(ctx) | laser: nil}}

  # out of sight while the lasers run: no player sees him or can take him as a target, and he keeps his fight
  def on_timer(:vanish, _data, ctx) do
    {[{:set_flags, :self, %{untargetable: true, vanished: true}}] ++ for(p <- Context.players(ctx), do: {:hide_from, p.guid, :self}), state(ctx)}
  end

  # The overcharge: the ability only warns, the timer decides.
  def on_timer({:ability, index} = name, data, ctx) do
    ability = Enum.at(args(ctx).abilities, index)
    result = super(name, data, ctx)

    cond do
      ability && ability.name == "Turret Grenade" ->
        landings = for {:spawn, @hazard, position, _opts} <- result_actions(result), do: {:timer, {:turret, position}, @turret_land_ms}
        Encounter.chain(result, ctx, fn _ctx -> landings end)

      true ->
        overcharge_warning(ability, result, ctx)
    end
  end

  def on_timer({:turret, position}, _data, ctx) do
    s = state(ctx)
    n = Map.get(s, :turrets, 0)
    tag = :"turret_#{rem(n, @turret_tags)}"
    level = if veteran?(ctx), do: 50, else: 35
    difficulty = if veteran?(ctx), do: "veteran", else: "normal"

    {[
       {:despawn, {:spawned, tag}},
       {:spawn, @chaingun[difficulty], position, %{tag: tag, level: level, faction: @hostile}}
     ], Map.put(s, :turrets, n + 1)}
  end

  def on_timer(:overcharge, _data, ctx) do
    s = state(ctx)
    laser = s.laser

    case {owner(ctx), terraformer_position()} do
      {%{alive?: true} = boss, {_, _, _} = center} when is_nil(laser) ->
        {actions, outcome} = overload(ctx, boss, center)
        Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Mordechai Redmoon", mechanic: "overcharge", outcome: outcome})
        {[{:yell, :self, {:text_id, @boom_text}} | actions], %{s | overcharge: false}}

      _ ->
        {[], %{s | overcharge: false}}
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # Who faces the Terraformer when it goes off.
  defp overload(ctx, boss, center) do
    players = Enum.filter(Context.players(ctx), & &1.alive?)
    blinded = Enum.filter(players, &facing?(&1, center))
    boss_blind? = facing?(boss, center)

    hurt = for p <- players, p.max_health, do: {:hurt, p.guid, max(trunc(p.max_health * @blast_share), 1), ctx.owner}
    blind = for p <- blinded, do: {:apply_aura, p.guid, @seared_eyes}

    boss_actions =
      if boss_blind?,
        do: [{:cast, :self, @seared_eyes, :self}, {:hold, :self, @stand_ms}],
        else: [{:signal, :map, "overload_missed", %{"boss" => "mordechai"}}]

    signals = if blinded == [], do: [], else: [{:signal, :map, "blinded", %{"players" => Enum.map(blinded, & &1.guid)}}]

    Logger.info("[Script] Mordechai's overcharge: #{length(blinded)} player(s) blinded, he #{if boss_blind?, do: "is", else: "is not"} blinded", zone_id: ctx.world_id)
    {hurt ++ blind ++ boss_actions ++ signals, "players_blinded_#{length(blinded)}_boss_#{boss_blind?}"}
  end

  # Whether a unit faces `point` (its yaw within 80 degrees of the direction to it).
  defp facing?(%{position: position, rotation: {yaw, _, _}}, point) when is_number(yaw) do
    want = Telegraph.angle_to(position, point)
    diff = abs(yaw - want)
    diff = if diff > :math.pi(), do: 2 * :math.pi() - diff, else: diff
    diff <= @facing_limit
  end

  defp facing?(_unit, _point), do: false

  # The lava pit: whoever stands in the middle while the lasers run.
  defp pit(ctx, center) do
    for p <- Context.players_in_range(ctx, center, @pit_radius), p.alive?, do: {:hurt, p.guid, 100_000_000, ctx.owner}
  end

  defp overcharge_warning(ability, result, ctx) do
    if ability && ability.name == "Overcharge" && not state(ctx).overcharge do
      Encounter.chain(result, ctx, fn ctx ->
        {[{:yell, :self, {:text_id, @warn_text}}, {:timer, :overcharge, @warning_ms}], %{state(ctx) | overcharge: true}}
      end)
    else
      result
    end
  end

  defp result_actions({actions, _state}) when is_list(actions), do: actions
  defp result_actions(actions) when is_list(actions), do: actions
  defp result_actions(_), do: []

  defp turrets_off, do: for(k <- 0..(@turret_tags - 1), do: {:despawn, {:spawned, :"turret_#{k}"}})

  # Evasive Maneuver (Spell4 39531 / 52855 / 52955, "Jump to Player", "Jump Up to Location", "Jump Down to Location"):
  # "Mordechai leaves the room for the Laser Phase [...] After a time, the beams will fade out and Mordechai will appear
  # again" (https://wildstaronline-archive.fandom.com/wiki/Skullcano). Where he goes is in no table, so he jumps up where
  # he stands (the cast's visual) and is hidden; when the lasers end he comes down beside a living player (the "Jump to
  # Player"), at random (guess), and fights again from there. No landing damage: the client's Targeted AOE (52881) is a
  # forced move only.
  @jump_up 52_855
  @jump_down 52_955
  @vanish_ms 1_000
  @land_offset 3.0

  defp jump_up, do: [{:cast, :self, @jump_up, :self, visual_only: true}, {:timer, :vanish, @vanish_ms}]

  defp jump_down(ctx) do
    show = [{:cancel_timer, :vanish}, {:set_flags, :self, %{untargetable: false, vanished: false}}]
    players = Context.players(ctx)

    land =
      case players |> Enum.filter(& &1.alive?) |> Enum.shuffle() do
        [%{position: {x, y, z} = at} | _] ->
          [{:pose, :self, [{0, {x + @land_offset, y, z}, at}]}, {:settle, :self}, {:cast, :self, @jump_down, :self, visual_only: true}]

        _ ->
          []
      end

    show ++ land ++ for(p <- players, do: {:show_to, p.guid, :self})
  end

  @doc "Where he lands beside a player when the lasers end (metres along x; for the tests)."
  def land_offset, do: @land_offset

  defp laser_off, do: [{:cancel_timer, :beam}, {:cancel_timer, :laser_over}] ++ for(k <- 0..40, do: {:despawn, {:spawned, :"beam_#{k}"}})

  defp small_off, do: [{:cancel_timer, :small_beam}] ++ for(k <- 0..(@small_tags - 1), do: {:despawn, {:spawned, :"small_beam_#{k}"}})

  # The fight's difficulty: the spec's (the veteran creature's block), else the instance's.
  defp veteran?(ctx), do: (Map.get(args(ctx), :difficulty) || Encounter.difficulty(ctx)) == "veteran"

  # An invisible caster on the Terraformer facing `angle`, at the boss's level and damage scale.
  defp beam_unit(ctx, tag, center, angle) do
    level = if Encounter.difficulty(ctx) == "veteran", do: 50, else: 35

    scale =
      case args(ctx).tuning[Encounter.difficulty(ctx)] do
        %{damage_scale: x} when is_number(x) -> [{:set_damage_scale, {:spawned, tag}, x}]
        _ -> []
      end

    [
      {:spawn, @hazard, center, %{tag: tag, yaw: angle, level: level, faction: @hostile}},
      {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, {:spawned, tag}, false}
    ] ++ scale
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx -> {laser_off() ++ small_off() ++ turrets_off() ++ reappear(ctx), reset(state(ctx))} end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx -> {laser_off() ++ small_off() ++ turrets_off() ++ reappear(ctx), reset(state(ctx))} end)
  end

  defp reappear(ctx),
    do: [{:cancel_timer, :vanish}, {:set_flags, :self, %{untargetable: false, vanished: false}}] ++ for(p <- Context.players(ctx), do: {:show_to, p.guid, :self})

  defp reset(s), do: %{s | laser: nil, beams: 0, overcharge: false, direction: 1, lasers_done: 0, small: nil, firing: nil}
end

defmodule BezgelorWorld.Scripts.Skullcano.Chaingun do
  @moduledoc """
  A Redmoon Chaingun (Creature2 26236 / 26238), the turret a Turret Grenade leaves: it stands where it landed and
  shoots at the nearest living player within 30 m (range a guess); it can be killed.

    * normal (26236): Blast (Spell4 39564, "e324 - Mordechai - Turret - Auto-Attack") every 2 s (rate a guess);
    * veteran (26238): a Plasma Ball (Spell4 63357, "e324 - Mordechai - Plasma Ball - Base", a 2 s cast that
      summons Creature2 56890 "Plasma Ball - Veteran") every 4 s (rate a guess): the ball leaves the turret in a
      straight line through where the player stood and goes 40 m at 8 m/s (`Scripts.Skullcano.PlasmaBall`). "These
      turrets' energy orb bullets do damage and a knockback [...] The energy orbs always travel in a straight line
      once a turret shoots them" (https://wildstaronline-archive.fandom.com/wiki/Skullcano): Blast has no knockback,
      the Plasma Ball's blast (63359) has; the ball's creature is veteran, so normal turrets keep Blast (guess).
  """
  use BezgelorWorld.Script, creature: [26_236, 26_238]

  alias BezgelorWorld.Script.Context

  @blast 39_564
  @plasma_ball 63_357
  @ball 56_890
  @veteran 26_238
  @range 30.0
  @every_ms 2_000
  @ball_every_ms 4_000
  @ball_cast_ms 2_000
  @ball_reach 40.0
  @ball_speed 8.0
  @ball_tags 6
  @hostile 691

  @doc "How far a Plasma Ball goes and how fast (metres, metres a second)."
  def ball_path, do: {@ball_reach, @ball_speed}

  @impl true
  def on_load(ctx) do
    {[{:set_flags, :self, %{stationary: true}}, {:auto_attack, :self, false}, {:timer, :fire, @every_ms}],
     %{veteran: veteran?(ctx), balls: 0}}
  end

  @impl true
  def on_timer(:fire, _data, ctx) do
    s = ctx.state || %{}

    case Context.owner(ctx) do
      %{position: at, alive?: true} ->
        target =
          ctx
          |> Context.players_in_range(at, @range)
          |> Enum.filter(& &1.alive?)
          |> Enum.min_by(&Context.distance(&1.position, at), fn -> nil end)

        cond do
          target == nil -> [{:timer, :fire, @every_ms}]
          s[:veteran] -> [{:cast, :self, @plasma_ball, target.guid, visual_only: true}, {:timer, {:ball, target.position}, @ball_cast_ms}, {:timer, :fire, @ball_every_ms}]
          true -> [{:cast, :self, @blast, target.guid}, {:timer, :fire, @every_ms}]
        end

      _ ->
        :ok
    end
  end

  # the cast is over: the ball leaves the turret towards where the player stood and keeps going
  def on_timer({:ball, aim}, _data, ctx) do
    s = ctx.state || %{}

    case Context.owner(ctx) do
      %{position: {x, y, z} = at, alive?: true, level: level} ->
        {ax, _ay, az} = aim
        {dx, dz} = {ax - x, az - z}
        len = :math.sqrt(dx * dx + dz * dz)
        {ux, uz} = if len > 0.01, do: {dx / len, dz / len}, else: {0.0, 1.0}
        n = Map.get(s, :balls, 0)
        tag = :"plasma_ball_#{rem(n, @ball_tags)}"

        {[
           {:despawn, {:spawned, tag}},
           {:spawn, @ball, at, %{tag: tag, level: level || 50, faction: @hostile}},
           {:move_to, {:spawned, tag}, {x + ux * @ball_reach, y, z + uz * @ball_reach}, @ball_speed}
         ], Map.put(s, :balls, n + 1)}

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp veteran?(ctx), do: match?(%{creature_id: @veteran}, Context.owner(ctx))
end

defmodule BezgelorWorld.Scripts.Skullcano.PlasmaBall do
  @moduledoc """
  A Plasma Ball (Creature2 56890, "e324 - Mordechai Redmoon - Plasma Ball - Veteran") a veteran Redmoon Chaingun
  shoots (`Scripts.Skullcano.Chaingun`, which moves it): it cannot be hit and fights nobody; the first living player
  within 3 m (the radius of its aura 63358 and blast 63359) sets it off: it casts Plasma Ball's blast (Spell4 63359,
  "AE Proxy": tech damage and a knockback, a 3 m circle) and is gone. Unspent, it goes after 6 s (the 40 m at
  8 m/s and a little more, a guess).
  """
  use BezgelorWorld.Script, creature: [56_890]

  alias BezgelorWorld.Script.Context

  @blast 63_359
  @radius 3.0
  @tick_ms 200
  @life_ms 6_000

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self, %{passive: true, invulnerable: true, untargetable: true, never_fights: true}},
       {:auto_attack, :self, false},
       {:timer, :tick, @tick_ms},
       {:timer, :gone, @life_ms}
     ], %{}}
  end

  @impl true
  def on_timer(:tick, _data, ctx) do
    case Context.owner(ctx) do
      %{position: at} ->
        if Enum.any?(Context.players_in_range(ctx, at, @radius), & &1.alive?),
          do: [{:cast, :self, @blast, :self}, {:cancel_timer, :gone}, {:despawn, :self}],
          else: [{:timer, :tick, @tick_ms}]

      _ ->
        :ok
    end
  end

  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok
end
