defmodule BezgelorWorld.Scripts.ProtogamesAcademy.Wrathbone do
  @moduledoc """
  Wrathbone (objective 4346; Creature2 67944 / 71226): the encounter block in `protogames-academy.json`
  (health, phases, the abilities on timers) plus what data cannot say. Research:
  `docs/dungeons/protogames-academy.md`, `docs/research/2026-10-12-protogames-academy.md`.

    * **Ground and Pound** (a 30 s channel; veteran 15 s): the module opens its interrupt armor (2, veteran 5; Spell4
      81837) for the channel only; an interrupt that gets through stops it. Each slam hurts the whole party.
    * **Flame Breath** is cast at the tank and follows them (the ability's `tracks_target`: he keeps turning to them
      and the cones are placed where they stand when it goes off).
    * **Magma Rock** (`magma_rock`): his own 5 s cast (76999) at a random player; he stands through it, and the client
      draws its circle on the player and moves it with them (TelegraphDamage 14202, `targetTypeFlags` 2). When the circle
      ends (`follow_ms`) it stops where the player is: a unit goes there (`spot`, the Rock 68086, no model) and his throw
      (77000) begins as his cast's proxy, aimed at it (not at the player: `skip_proxies`). Its circle marks the spot, and
      at its second phase, as his cast ends, the client throws the rock from his hand. When it gets there (`land_ms/3`)
      the unit casts the landing (77003, within 5 m) and eight Magma Shards (68095, `Scripts.ProtogamesAcademy.Shrapnel`)
      fly straight out from the spot, 45 degrees apart. Challenge 4487 (Shard Shirker) is lost by a hit of 77003 or 77006 (the map script).
    * **Transitions** (`transitions`; 66%: Meteor Storm, 33%: Elemental Swarm). A step his health reaches (these and
      Inevitable Destruction) waits until he is not casting, channelling or held, then begins on his next swing. Each: his channel stops, he is
      shielded (invulnerable), Phineas says his line and the warning shows (`lines`, `texts`), he leaps to his Leap
      Target (Creature2 68009, at his spawn point; Leap 76806, 1 s, a pose along an arc) and turns to the middle of
      the room (`room.landing`, where he lands after; `room.center` without one), then casts the transition holding that facing.
      Meteor Storm (76975, 30 s): a meteor (Meteor Unit 68025 casting Meteor Strike 76820) falls on a random point of
      the room every `meteors.every_ms` from `first_ms` to `last_ms` (0.5 s to 28 s). Nobody is disarmed.
      Elemental Swarm (76982, 33 s): Flamelings appear around him (`swarm`) and take a stack of Instability (76777)
      every 3 s from 6 s in; 6 s before the end the warning says they are about to detonate; when the last is killed
      the cast ends early; any alive when it completes detonate (`Scripts.ProtogamesAcademy.Flameling`).
      When the cast ends the shield goes, the next phase begins and he leaps to the middle of the room (after the last
      Flameling, `swarm.cleared_ms` later). If his health is already past 33% when Meteor Storm would begin (pushed
      through it while he waited, or in one hit), Elemental Swarm begins instead and the storm is skipped.
    * **Inevitable Destruction** (`destruction`): one 18 s cast at `health_below`, after both transitions. Phineas
      says his line and the warning shows. Rings of Summoned Bombs (68079) appear from the room's edge inward, one
      ring every `ring_ms` from `first_ring_ms` in; he takes Growing Weary (83872, more damage taken) every 1.5 s from 6 s in; nothing hurts
      until the cast completes. Then every bomb detonates at once, each casting Burn Down (Detonate - AOE) 76994 at every
      player in range (1.1% of their maximum health each), and `kill_ms` later every living player dies, nothing saving
      them. A hard enrage: the group must kill him first.

  On a wipe (his evade) every unit the module made goes.

  Signals to the map script: `boss_engaged` / `boss_reset` / `boss_down` (the JSON's).
  """
  use BezgelorWorld.Script.Encounter

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.{Context, Encounter}

  @gp [76_742, 82_381]
  @shield 76_815
  # (Ground and Pound's hand glows, 77040 right / 77041 left, proxied on each slam; the left has no duration)
  @hands [77_040, 77_041]
  @flamelings [67_977, 71_229]
  @hazard_faction 691
  @slack_ms 100
  # (a step owed looks again this often while he is busy; the swing it replaces is held this little past its time, so the
  # creature tick cannot swing first: as Iruki's)
  @await_ms 200
  @swing_slack_ms 150

  @impl true
  def on_load(ctx), do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], Map.merge(state(ctx), fresh())} end)

  # (`step`: the transition or the enrage under way; `done`: the transitions over; `rocks`: the Magma Rocks thrown in
  # this fight, each with its own units and timers)
  defp fresh, do: %{gp: false, step: nil, done: 0, doom: false, rocks: 0, flying: [], swing_at: nil}

  @impl true
  def on_damaged(attacker, amount, ctx), do: Encounter.chain(super(attacker, amount, ctx), ctx, &next_step/1)

  # An ability due while a step waits for him waits too: the step goes first, as soon as he is free (a tester,
  # 2026-12-11: pushed to 6.6% in his Moment of Opportunity, he breathed fire as it ended, swung, and only then began
  # Inevitable Destruction). The step's phase then decides whether the ability comes back.
  @impl true
  def on_timer({kind, index}, _data, %{state: %{step: {waiting, _}}}) when kind in [:ability, :ability_beat] and waiting in [:due, :starting],
    do: [{:timer, {:ability, index}, @await_ms}]

  # (`abilities_on_swing`: his abilities go off on his swing's beat, in its place)
  def on_timer({kind, index} = name, data, ctx) when kind in [:ability, :ability_beat] do
    ability = Enum.at(args(ctx).abilities, index)
    result = super(name, data, ctx)

    case ability && ability.name do
      "Ground and Pound" -> ground_and_pound(ctx, result)
      "Magma Rock" -> magma_rock(ctx, result)
      _ -> result
    end
  end

  def on_timer(:gp_end, _data, ctx), do: {[{:set_interrupt_armor, :self, -1}] ++ hands_off(), %{state(ctx) | gp: false}}
  def on_timer({:step_await, kind}, _data, ctx), do: await_step(ctx, kind)
  def on_timer({:step_begin, kind}, _data, ctx), do: step_begin(ctx, kind)
  def on_timer({:transition, kind}, _data, ctx), do: transition_cast(ctx, kind)
  def on_timer({:transition_end, kind}, _data, ctx), do: transition_end(ctx, kind)
  def on_timer(:swarm_cleared, _data, ctx), do: Encounter.chain([{:stop_casting, :self}], ctx, &transition_end(&1, :swarm))
  def on_timer(:landed, _data, ctx), do: landed(ctx)
  def on_timer({:meteor, n}, _data, ctx), do: meteor(ctx, n)
  def on_timer({:meteor_gone, slot}, _data, _ctx), do: [{:despawn, {:spawned, {:meteor, slot}}}]
  def on_timer({:instability, k}, _data, ctx), do: instability(ctx, k)
  def on_timer(:swarm_warning, _data, ctx),
    do: if(state(ctx).step == :swarm and live_flamelings(ctx) != [], do: panel(cfg(ctx, "texts")["swarm_detonate"]), else: :ok)
  def on_timer({:weary, _k}, _data, ctx), do: if(state(ctx).step == :doom, do: [weary(ctx)], else: :ok)
  def on_timer({:rock_lock, n}, player, ctx), do: rock_lock(ctx, n, player)
  def on_timer({:rock_land, n}, at, ctx), do: rock_land(ctx, n, at)
  def on_timer({:rock_gone, n}, _data, _ctx), do: [{:despawn, {:spawned, {:rock_spot, n}}}]
  def on_timer({:ring, k}, _data, ctx), do: ring(ctx, k)
  def on_timer(:doom, _data, ctx), do: doom(ctx)
  def on_timer(:doom_kill, _data, ctx), do: doom_kill(ctx)
  def on_timer(:fireballs_gone, _data, _ctx), do: [{:despawn, {:spawned, "fireballs"}}]
  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_signal(:phase, id, ctx), do: super(:phase, id, ctx)
  def on_signal(name, data, ctx) when is_binary(name), do: on_signal(String.to_atom(name), data, ctx)

  # A Flameling died: with the last one the swarm is over; `swarm.cleared_ms` later his cast and his shield end and he
  # leaps (a tester, 2026-12-11: at once was a couple of seconds early).
  def on_signal(:flameling_down, %{guid: guid}, ctx) do
    if state(ctx).step == :swarm and live_flamelings(ctx, guid) == [] do
      mechanic(ctx, "elemental_swarm", "cleared")
      [{:cancel_timer, {:transition_end, :swarm}}, {:timer, :swarm_cleared, max(cfg(ctx, "swarm")["cleared_ms"] || 0, 1)}]
    else
      :ok
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    Encounter.chain(super(spell4_ids, ctx), ctx, fn ctx ->
      if state(ctx).gp and Enum.any?(spell4_ids, &(&1 in @gp)) do
        mechanic(ctx, "ground_and_pound", "interrupted")
        {[{:cancel_timer, :gp_end}, {:set_interrupt_armor, :self, -1}] ++ hands_off(), %{state(ctx) | gp: false}}
      else
        :ok
      end
    end)
  end

  @impl true
  def on_evade(ctx), do: Encounter.chain(super(ctx), ctx, &reset/1)

  @impl true
  def on_death(killer, ctx), do: Encounter.chain(super(killer, ctx), ctx, &reset/1)

  # Everything the module made goes (the JSON's `on_reset` / `on_death` take the tags it shares).
  defp reset(ctx) do
    s = state(ctx)

    {Enum.flat_map(1..max(s.rocks, 1)//1, &rock_gone/1) ++
       [{:cancel_timer, :landed}, {:cancel_timer, :swarm_cleared}, {:cancel_timer, :doom_kill}, {:despawn, {:spawned, :leap_target}}] ++
       for(k <- [:storm, :swarm, :doom], t <- [:step_await, :step_begin], do: {:cancel_timer, {t, k}}) ++
       for(slot <- 0..(cfg(ctx, "meteors")["slots"] - 1)//1, do: {:despawn, {:spawned, {:meteor, slot}}}) ++
       [{:despawn, {:spawned, "fireballs"}}, {:despawn, {:spawned, "shards"}}, {:despawn, {:spawned, "flamelings"}}], Map.merge(s, fresh())}
  end

  # -- Ground and Pound ---------------------------------------------------------------------------

  defp ground_and_pound(ctx, result) do
    if Enum.any?(actions_of(result), &(match?({:cast, :self, id, _} when id in @gp, &1) or match?({:cast, :self, id, _, _} when id in @gp, &1))) do
      gp = cfg(ctx, "ground_and_pound")
      Encounter.chain(result, ctx, fn ctx -> {[{:set_interrupt_armor, :self, gp["armor"]}, {:timer, :gp_end, gp["channel_ms"] + 300}], %{state(ctx) | gp: true}} end)
    else
      result
    end
  end

  # (his channel stops: a transition or the enrage begins)
  defp gp_off(ctx) do
    s = state(ctx)
    actions = [{:stop_casting, :self}] ++ if(s.gp, do: [{:cancel_timer, :gp_end}, {:set_interrupt_armor, :self, -1}] ++ hands_off(), else: [])
    {actions, %{s | gp: false}}
  end

  # The hand glows end with the channel (the left one lasts until removed, and the channel's Finish waits for it).
  defp hands_off, do: for(id <- @hands, do: {:remove_aura, :self, id})

  # -- the steps of his health --------------------------------------------------------------------

  # What his health owes, one at a time: Meteor Storm, then Elemental Swarm, then Inevitable Destruction.
  defp next_step(ctx) do
    s = state(ctx)
    t = cfg(ctx, "transitions")

    case {s.phase, s.step, Context.owner(ctx)} do
      {phase, nil, %{health_pct: pct, alive?: true}} when phase != nil ->
        cond do
          s.done == 0 and pct <= t["storm"]["health_below"] -> await_step(ctx, :storm)
          s.done == 1 and pct <= t["swarm"]["health_below"] -> await_step(ctx, :swarm)
          s.done == 2 and not s.doom and pct <= cfg(ctx, "destruction")["health_below"] -> await_step(ctx, :doom)
          true -> :ok
        end

      _ ->
        :ok
    end
  end

  # A step owed waits for him to finish what he is doing (a cast: Ground and Pound, Magma Rock, Flame Breath; his Moment
  # of Opportunity), then begins on his auto-attack's beat, in place of the swing due next, as Iruki's sets do (a tester,
  # 2026-12-10). `step` is `{:due, kind}` while it waits and `{:starting, kind}` until that swing.
  defp await_step(ctx, kind) do
    s = state(ctx)

    case s.step do
      step when step in [nil, {:due, kind}] ->
        # (while it waits his swing is held, and the step takes the swing that came due meanwhile: a tester, 2026-12-11,
        # pushed past 66% during Flame Breath, saw one more swing before he perched)
        swing_at = s.swing_at || next_swing_at(ctx)

        if free?(ctx) do
          due = max((swing_at || Context.now(ctx)) - Context.now(ctx), 0)
          {[{:hold, :self, due + @swing_slack_ms}, {:timer, {:step_begin, kind}, due}], %{s | step: {:starting, kind}, swing_at: nil}}
        else
          {[{:hold_swing, :self, @await_ms + @swing_slack_ms}, {:timer, {:step_await, kind}, @await_ms}], %{s | step: {:due, kind}, swing_at: swing_at}}
        end

      _ ->
        :ok
    end
  end

  # (held since it was set, a Moment of Opportunity among them: it waits again. A Grapple's hit took him past 33% before
  # its interrupt's Vulnerability landed, and he went into Elemental Swarm with no Moment of Opportunity, a tester,
  # 2026-12-11. Only crowd control: his own `hold` for the swing keeps him casting until now.)
  defp step_begin(ctx, kind) do
    s = state(ctx)

    cond do
      s.step != {:starting, kind} -> :ok
      held?(ctx) -> {[{:timer, {:step_await, kind}, @await_ms}], %{s | step: {:due, kind}}}
      kind == :doom -> destruction(ctx)
      true -> transition(ctx, deepest(ctx, kind))
    end
  end

  # Meteor Storm owed, but his health already past Elemental Swarm's step when it begins (pushed through it while he
  # waited, in a Moment of Opportunity, or in one hit): the swarm, and the storm is skipped (a tester, 2026-12-11: the
  # damage is rewarded).
  defp deepest(ctx, :storm) do
    case Context.owner(ctx) do
      %{health_pct: pct} when is_number(pct) -> if pct <= kind_cfg(ctx, :swarm)["health_below"], do: :swarm, else: :storm
      _ -> :storm
    end
  end

  defp deepest(_ctx, kind), do: kind

  # Not casting, not channelling, not held (his Moment of Opportunity, any crowd control), and his last ability played
  # out: Flame Breath's cones go on past its cast bar (`Encounter.playing?/1`; a tester, 2026-12-10: the leap cut them),
  # and a Magma Rock thrown has landed (a tester, 2026-12-11: Inevitable Destruction began as the rock was thrown).
  defp free?(ctx) do
    case ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      %{} = c ->
        now = Context.now(ctx)
        casting? = is_integer(Map.get(c, :casting_until)) and c.casting_until > now
        not state(ctx).gp and state(ctx).flying == [] and not casting? and not Encounter.playing?(ctx) and
          not BezgelorWorld.Zone.CreatureCombat.incapacitated?(c, now)

      _ ->
        false
    end
  end

  defp held?(ctx) do
    case ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      %{} = c -> BezgelorWorld.Zone.CreatureCombat.incapacitated?(c, Context.now(ctx))
      _ -> false
    end
  end

  # When his next auto-attack is due (the creature's `next_attack_at`), or nil.
  defp next_swing_at(ctx) do
    case ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      %{} = c -> Map.get(c, :next_attack_at)
      _ -> nil
    end
  end

  defp kind_cfg(ctx, kind), do: cfg(ctx, "transitions")[Atom.to_string(kind)]

  # The transition begins: his phase (its abilities: Meteor Strike for the storm), the shield, Phineas's line and the
  # warning, and the leap home.
  defp transition(ctx, kind) do
    t = cfg(ctx, "transitions")
    name = Atom.to_string(kind)
    mechanic(ctx, kind_name(kind), "begin")

    Encounter.chain(Encounter.on_signal(:phase, kind_cfg(ctx, kind)["phase"], ctx), ctx, fn ctx ->
      Encounter.chain(gp_off(ctx), ctx, fn ctx ->
        told = say(ctx, cfg(ctx, "lines")[name]) ++ panel(cfg(ctx, "texts")[name])

        {[{:set_flags, :self, %{invulnerable: true}}] ++ told ++ leap_home(ctx, t) ++ [{:timer, {:transition, kind}, leap_total(t) + @slack_ms}],
         %{state(ctx) | step: kind}}
      end)
    end)
  end

  # At each transition he leaps to his Leap Target (Creature2 68009 "Room 3 - Boss - Leap Target"), which stands at
  # `leap_target.at` (his spawn point when unset: a tester, 2026-12-10), and ends it facing the room's middle: Leap 76806
  # (a 1 s cast at the unit; its ForcedMove is kind 9, "to the primary target") while the script carries him along an
  # arc. The unit goes when the transition's cast begins.
  defp leap_home(ctx, t) do
    lt = t["leap_target"] || %{}

    case Context.owner(ctx) do
      %{position: {_, _, _} = from, spawn_position: {_, _, _} = home} ->
        to =
          case lt["at"] do
            [x, y, z] -> {x / 1, y / 1, z / 1}
            _ -> home
          end

        unit =
          if lt["creature"],
            do: [
              {:spawn, lt["creature"], to, [tag: :leap_target, count: 1, faction: @hazard_faction] ++ level(ctx)},
              {:set_flags, {:spawned, :leap_target}, %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
              {:auto_attack, {:spawned, :leap_target}, false},
              {:cast, :self, t["leap_spell"], {:spawned, :leap_target}}
            ],
            else: [{:cast, :self, t["leap_spell"], :self}]

        unit ++ arc(t, from, to, perch_look(ctx, to))

      _ ->
        []
    end
  end

  # After a transition he leaps to the middle of the room (a tester, 2026-12-10; [P0929] "jumps to the centre"), at a Leap
  # Target there as on the way up: the leap's ForcedMove goes to its primary target, and cast at himself the client drew
  # no leap down (a tester, 2026-12-11). The unit goes when he lands.
  defp leap_out(ctx, t) do
    lt = t["leap_target"] || %{}

    case Context.owner(ctx) do
      %{position: {_, _, _} = from} ->
        to = landing(ctx)

        unit =
          if lt["creature"],
            do: [
              {:despawn, {:spawned, :leap_target}},
              {:spawn, lt["creature"], to, [tag: :leap_target, count: 1, faction: @hazard_faction] ++ level(ctx)},
              {:set_flags, {:spawned, :leap_target}, %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
              {:auto_attack, {:spawned, :leap_target}, false},
              {:cast, :self, t["leap_spell"], {:spawned, :leap_target}}
            ],
            else: [{:cast, :self, t["leap_spell"], :self}]

        unit ++ arc(t, from, to, nil)

      _ ->
        []
    end
  end

  # The leap from its cast to the landing: its cast (`leap_cast_ms`, 76806's 1 s, the wind-up where he stands) and the
  # flight (`leap_ms`, its ForcedMove's 1 s, in the spell's second phase: flown from the cast's start, the client played
  # the leap as he landed, a tester, 2026-12-11).
  defp leap_total(t), do: (t["leap_cast_ms"] || 0) + t["leap_ms"]

  # A pose along an arc `leap_height` high (our reading of the leap's ForcedMove dataBits06), `leap_ms` long after the
  # cast's `leap_cast_ms`, looking the
  # way he flies; at its end toward `last_look` when one is given.
  defp arc(t, from, to, last_look) do
    ms = t["leap_ms"]
    wait = t["leap_cast_ms"] || 0
    height = t["leap_height"] / 1
    steps = 10
    {fx, _, fz} = from
    {tx, _, tz} = to
    {dx, dz} = {tx - fx, tz - fz}
    far = max(:math.sqrt(dx * dx + dz * dz), 0.001)

    samples =
      for i <- 0..steps do
        f = i / steps
        {x, y, z} = lerp(from, to, f)
        at = {x, y + 4 * height * f * (1 - f), z}
        look = if i == steps and last_look, do: last_look, else: {x + dx / far, elem(at, 1), z + dz / far}
        {wait + round(ms * f), at, look}
      end

    # (he stands where he is through the cast, looking where he will fly)
    start = if wait > 0, do: [{0, from, elem(hd(samples), 2)}], else: []
    [{:hold, :self, wait + ms + 2 * @slack_ms}, {:pose, :self, start ++ samples}]
  end

  # On his spot, turned to the middle: the transition's cast, held facing the middle.
  defp transition_cast(ctx, kind) do
    if state(ctx).step == kind do
      k = kind_cfg(ctx, kind)
      middle = perch_look(ctx, (Context.owner(ctx) || %{})[:position] || landing(ctx))
      spared = Enum.map(Context.players(ctx), & &1.guid)

      # (Shielded, 76815, comes with the cast: 76975 and 76982 proxy it at their start. The script applied it too, and
      # the second copy replaced the first; the cast bar no longer showed on the perch, a tester, 2026-12-11.)
      [{:despawn, {:spawned, :leap_target}}, {:face, :self, middle}, {:cast, :self, k["spell"], :self, spared: spared, hold_facing: middle}] ++
        [{:timer, {:transition_end, kind}, k["cast_ms"] + @slack_ms}] ++
        if(kind == :swarm, do: swarm(ctx, k), else: meteor_storm(ctx, k))
    else
      :ok
    end
  end

  # Meteor Storm: a meteor at a random point of the room every `meteors.every_ms` from `first_ms` to `last_ms` (76975's
  # signals at 0.5 s and 28 s; the veteran storm's meteors run 28 s. A tester, 2026-12-10: random places around the
  # room; the cadence is ours, to tune). To the cast's end, the last ones landed while he leapt.
  defp meteor_storm(ctx, _k), do: [{:timer, {:meteor, 1}, max(cfg(ctx, "meteors")["first_ms"], 1)}]

  # Meteor n: a Meteor Unit (68025) at a random point casts Meteor Strike (76820: its 5 m circle, 1.5 s) on its spot and
  # goes `gone_ms` later. The units take turns on `slots` tags, so each goes on its own timer.
  defp meteor(ctx, n) do
    m = cfg(ctx, "meteors")
    cast_ms = kind_cfg(ctx, :storm)["cast_ms"]

    if state(ctx).step == :storm do
      slot = rem(n, m["slots"])
      tag = {:meteor, slot}
      at = random_in_room(ctx)
      next = if m["first_ms"] + n * m["every_ms"] <= (m["last_ms"] || cast_ms), do: [{:timer, {:meteor, n + 1}, m["every_ms"]}], else: []

      [{:despawn, {:spawned, tag}}] ++
        hazard_unit(ctx, tag, at, m) ++
        [{:cast, {:spawned, tag}, m["spell"], {:spawned, tag}, spared: [ctx.owner], target_visuals: m["hit_phases"]}, {:timer, {:meteor_gone, slot}, m["gone_ms"]}] ++ next
    else
      :ok
    end
  end

  # A point of the room, evenly spread over its floor (kept `margin_m` from the edge), at the middle's height.
  # (within the walls, `meteors.margin_m` from them, on the ground. Kept 2 m from them, the floor by the walls was hit
  # half as often as the rest: of the 5% of the floor a storm happens not to hit, half lay within 3 m of a wall, a
  # simulation of the tester's walls, 2026-12-11; with 0 the walls fare as the rest)
  defp random_in_room(ctx) do
    {_, cy, _} = center(ctx)
    {x, z} = BezgelorCore.Arena.random_point(arena(ctx), cfg(ctx, "meteors")["margin_m"] || cfg(ctx, "room")["margin_m"] || 2.0)
    {x, ground(ctx, x, z) || cy, z}
  end

  # Elemental Swarm: the Flamelings, spread evenly on a ring `ring_m` round the room's middle (`room.landing`, a tester's
  # mark; a tester, 2026-12-10) from a random start; their Instability stacks (`swarm.instability`) and the warning
  # `warn_before_ms` before the cast ends.
  defp swarm(ctx, k) do
    sw = cfg(ctx, "swarm")
    st = sw["instability"]

    {cx, cy, cz} = landing(ctx)
    n = sw["count"]
    r = sw["ring_m"] / 1
    turn = :rand.uniform() * 2 * :math.pi()
    opts = [tag: "flamelings", count: 1, faction: sw["faction"], aggro: true] ++ level(ctx, sw["level"])

    # (the map script opens Flameling Finisher, 4936, as they appear)
    for(i <- 0..(n - 1)//1, a = turn + 2 * :math.pi() * i / n, do: {:spawn, sw["creature"], {cx + r * :math.cos(a), cy, cz + r * :math.sin(a)}, opts}) ++
      for(i <- 1..st["count"]//1, do: {:timer, {:instability, i}, st["first_ms"] + (i - 1) * st["every_ms"]}) ++
      [{:timer, :swarm_warning, max(k["cast_ms"] - sw["warn_before_ms"], 1)}, {:signal, :map, :flamelings, nil}]
  end

  # A stack of Instability on every living Flameling (Spell4 76777: each makes it 10% bigger), as a proxy of his swarm
  # cast (76982 proxies it to its targets): a cast of its own would end the swarm's.
  # Stack k: each Flameling takes one more, and every stack stays an application of its own (`Spell.Auras`): the
  # client multiplies the size by Instability's Scale row, 1.1, for each. `:keep_scale` gives the size so far
  # (`grow` to the power of k) to a client that is sent the Flameling later.
  defp instability(ctx, k) do
    if state(ctx).step == :swarm do
      st = cfg(ctx, "swarm")["instability"]
      parent = kind_cfg(ctx, :swarm)["spell"]
      size = :math.pow(st["grow"], k)

      for guid <- live_flamelings(ctx),
          action <- [
            {:apply_aura, guid, st["spell"], :self, parent: parent},
            {:keep_scale, guid, size}
          ],
          do: action
    else
      :ok
    end
  end

  # The cast ends: the shield goes, the next phase, and the leap to the middle; a step owed waits for the landing.
  defp transition_end(ctx, kind) do
    if state(ctx).step == kind do
      detonate = if kind == :swarm and live_flamelings(ctx) != [], do: for(id <- @flamelings, do: {:signal, {:creature_id, id}, :detonate, %{}}), else: []
      mechanic(ctx, kind_name(kind), "end")
      t = cfg(ctx, "transitions")

      actions = detonate ++ [{:remove_aura, :self, @shield}, {:set_flags, :self, %{invulnerable: false}}]

      Encounter.chain(actions, ctx, fn ctx ->
        Encounter.chain(Encounter.on_signal(:phase, kind_cfg(ctx, kind)["after"], ctx), ctx, fn ctx ->
          {leap_out(ctx, t) ++ [{:timer, :landed, leap_total(t) + @slack_ms}], %{state(ctx) | step: :landing, done: done_after(kind)}}
        end)
      end)
    else
      :ok
    end
  end

  defp landed(ctx) do
    if state(ctx).step == :landing do
      Encounter.chain({[{:despawn, {:spawned, :leap_target}}], %{state(ctx) | step: nil}}, ctx, &next_step/1)
    else
      :ok
    end
  end

  defp live_flamelings(ctx, except \\ nil),
    do: for(id <- @flamelings, c <- Context.creatures(ctx, id), c.alive?, c.guid != except, do: c.guid)

  # (the transitions over after `kind`: Elemental Swarm ends them, the storm skipped or not)
  defp done_after(:storm), do: 1
  defp done_after(:swarm), do: 2

  defp kind_name(:storm), do: "meteor_storm"
  defp kind_name(:swarm), do: "elemental_swarm"

  # -- Inevitable Destruction ---------------------------------------------------------------------

  # Growing Weary (83872) on him as a proxy of Inevitable Destruction (76991 proxies it to its caster): a cast of its own
  # would end the enrage's.
  defp weary(ctx) do
    d = cfg(ctx, "destruction")
    {:apply_aura, :self, d["weary_spell"], :self, parent: d["spell"]}
  end

  # One cast; rings of fireballs from the room's edge inward while it runs, and Growing Weary on him (`weary_*`); when
  # it completes everyone dies.
  defp destruction(ctx) do
    d = cfg(ctx, "destruction")
    mechanic(ctx, "inevitable_destruction", "begin")
    spared = Enum.map(Context.players(ctx), & &1.guid)

    Encounter.chain(Encounter.on_signal(:phase, d["phase"], ctx), ctx, fn ctx ->
      Encounter.chain(gp_off(ctx), ctx, fn ctx ->
        rings = for k <- 0..(d["rings"] - 1), do: {:timer, {:ring, k}, max((d["first_ring_ms"] || 0) + k * d["ring_ms"], 1)}
        weary = for i <- 1..d["weary_count"]//1, do: {:timer, {:weary, i}, d["weary_first_ms"] + (i - 1) * d["weary_every_ms"]}
        told = say(ctx, cfg(ctx, "lines")["destruction"]) ++ panel(cfg(ctx, "texts")["destruction"])

        {told ++ [{:cast, :self, d["spell"], :self, spared: spared}] ++ rings ++ weary ++ [{:timer, :doom, d["cast_ms"] + @slack_ms}],
         %{state(ctx) | step: :doom, doom: true}}
      end)
    end)
  end

  # Ring k of `rings`: round the room's middle (`room.landing`), from `radius_m` (k = 0) inward; `total` fireballs over
  # all the rings, each ring's share by its size (its radius), the rounding carried so the rings add up to `total`.
  defp ring(ctx, k) do
    if state(ctx).step == :doom do
      d = cfg(ctx, "destruction")
      {cx, cy, cz} = landing(ctx)
      # (the share `(rings - k) / rings` of the way from the middle to the walls, less `margin_m`, in each fireball's
      # direction: the rings follow the room's walls; a circle of `radius_m` without them)
      share = (d["rings"] - k) / d["rings"]
      n = ring_count(d["total"], d["rings"], k)
      opts = [tag: "fireballs", count: 1, faction: @hazard_faction] ++ level(ctx)

      # (on the ground: the room is a bowl, and at the middle's height the outer rings sank into its rising floor, a
      # tester, 2026-12-11)
      # (their places worked out once, `positions`, when the room has them: no terrain file needed)
      rings = d["positions"]

      at =
        case is_list(rings) and length(rings) == d["rings"] do
          true ->
            for [x, y, z] <- Enum.at(rings, k), do: {x / 1, y / 1, z / 1}

          false ->
            for i <- 0..(n - 1), a = ring_angle(k, i, n), r = share * to_wall(ctx, d, {cx, cz}, a), {x, z} = {cx + r * :math.cos(a), cz + r * :math.sin(a)},
              do: {x, ground(ctx, x, z) || cy, z}
        end

      for(p <- at, do: {:spawn, d["creature"], p, opts}) ++
        [{:set_flags, {:spawned, "fireballs"}, %{passive: true, stationary: true, invulnerable: true, untargetable: true}}, {:auto_attack, {:spawned, "fireballs"}, false}]
    else
      :ok
    end
  end

  # (each ring of Inevitable Destruction turned by this from the one before, so the rings do not line up in spokes: a
  # tester, 2026-12-11, saw a grid)
  @golden_angle :math.pi() * (3 - :math.sqrt(5))
  @doc "Where fireball `i` of the `n` of ring `k` stands round the middle, in radians."
  def ring_angle(k, i, n), do: 2 * :math.pi() * i / n + k * @golden_angle

    @doc "How many of `total` fireballs ring `k` of `rings` has: shares by radius (`rings - k`), the rounding carried."
  def ring_count(total, rings, k) do
    sum = div(rings * (rings + 1), 2)
    upto = fn j -> Enum.sum(for(i <- 0..j//1, do: rings - i)) end
    round(total * upto.(k) / sum) - if(k == 0, do: 0, else: round(total * upto.(k - 1) / sum))
  end

  # It completes: every fireball detonates at once, Burn Down (Detonate - AOE) 76994 at every player in the instance (no search round each bomb)
  # (1.1% of their maximum health each, its AoE row); `kill_ms` later (its 200% row's delay) whoever still stands dies,
  # whatever would have saved them (a DelayDeath: a tank's AMP, a medic's probe).
  defp doom(ctx) do
    if state(ctx).step == :doom do
      d = cfg(ctx, "destruction")
      mechanic(ctx, "inevitable_destruction", "completed")
      # (sparing him: the detonations killed him, a tester, 2026-12-11)
      detonate = for g <- Context.spawned(ctx, "fireballs"), do: {:cast, g, d["detonate_spell"], g, all_players: true, spared: [ctx.owner]}
      {detonate ++ [{:timer, :doom_kill, d["kill_ms"]}, {:timer, :fireballs_gone, d["kill_ms"] + 1_500}], %{state(ctx) | step: :doomed}}
    else
      :ok
    end
  end

  defp doom_kill(ctx) do
    if state(ctx).step == :doomed do
      killed = for %{alive?: true} = p <- Context.players(ctx), do: {:hurt, p.guid, max(p.health || p.max_health || 1, 1), nil, unpreventable: true}
      mechanic(ctx, "inevitable_destruction", "killed_#{length(killed)}")
      {killed, %{state(ctx) | step: nil}}
    else
      :ok
    end
  end

  # -- Magma Rock ---------------------------------------------------------------------------------

  # Magma Rock is his own 5 s cast at a player (76999): he stands and casts it through, and the client draws its circle on
  # the player and moves it with them. Its throw (77000, proxied at the end) is the script's, aimed at where the circle
  # stopped (`skip_proxies`).
  defp magma_rock(ctx, result) do
    {actions, s} = Encounter.chain(result, ctx, fn _ctx -> :ok end)
    m = cfg(ctx, "magma_rock")
    spell = m["spell"]

    case Enum.split_with(actions, &match?({:cast, :self, ^spell, _}, &1)) do
      {[{:cast, :self, _, player} | _], rest} when is_integer(player) ->
        case Context.player(ctx, player) do
          %{alive?: true} ->
            n = s.rocks + 1
            mechanic(ctx, "magma_rock", "cast")
            # (no hit reaction on the player)
            cast = {:cast, :self, spell, player, skip_proxies: [m["landing_spell"]], target_visuals: false}
            {rest ++ [cast, {:timer, {:rock_lock, n}, m["follow_ms"], player}], %{s | rocks: n}}

          _ ->
            {rest, s}
        end

      {_, rest} ->
        {rest, s}
    end
  end

  # The circle stops where the player is (76999's second phase, 2.5 s): a unit there (`spot`, the Rock 68086, 77000's own
  # positional unit: no model) is where he throws, and the throw (77000) begins as part of his cast, as 76999's proxy
  # does in the data: its circle (14230) marks the spot, and at its own second phase (2.5 s on, as his cast ends) the
  # client throws the rock from his hand to the spot (ClientMissile 11124). The landing is the script's (`rock_land`).
  defp rock_lock(ctx, n, player) do
    m = cfg(ctx, "magma_rock")

    case Context.player(ctx, player) do
      %{alive?: true, position: at} ->
        spot = {:spawned, {:rock_spot, n}}
        land = land_ms(ctx, m, at)
        # (its circle until the spot goes: past 77000's last phase, `phase_ms`, to the landing and `linger_ms` more. The
        # client took it down at that phase, before the rock landed, a tester, 2026-12-11, at any distance)
        hold = max(land - m["phase_ms"] + m["linger_ms"], 0)

        # (his own Assault Power: the rock is his spell, the spot only where it lands)
        {hazard_unit(ctx, {:rock_spot, n}, at, Map.merge(m, %{"creature" => m["spot"], "inherit_stats" => true})) ++
           [
             {:apply_aura, spot, m["landing_spell"], :self, parent: m["spell"], skip_proxies: [m["impact_spell"]], hold_finish_ms: hold},
             {:timer, {:rock_land, n}, land, at}
           ], %{state(ctx) | flying: [n | state(ctx).flying]}}

      _ ->
        :ok
    end
  end

  # When the rock lands, after its circle stopped: 77000's second phase (`throw_ms`, 2.5 s) and the missile's client delay
  # (ClientMissile 11124: 450 ms, also 77003's delayTime), then its flight from his hand at `missile_mps` (75 m/s): a
  # fixed 3.1 s cut the circle's fill short for a far player (a tester, 2026-12-11). `land_ms` (tests) overrides it.
  defp land_ms(ctx, m, at) do
    case {m["land_ms"], Context.owner(ctx)} do
      {ms, _} when is_integer(ms) -> ms
      {_, %{position: {_, _, _} = from}} -> m["throw_ms"] + round(Context.distance(from, at) / m["missile_mps"] * 1000)
      _ -> m["throw_ms"]
    end
  end

  # The rock lands: it hurts within 5 m (77003, at the spot), eight shards fly straight out, evenly spaced; the spot's unit
  # goes soon after.
  defp rock_land(ctx, n, nil), do: {[], %{state(ctx) | flying: List.delete(state(ctx).flying, n)}}

  defp rock_land(ctx, n, {_, _, _} = at) do
    m = cfg(ctx, "magma_rock")
    sh = cfg(ctx, "shards")
    spot = {:spawned, {:rock_spot, n}}
    # (a shard goes no farther than 1 m past the room's edge: Scripts.ProtogamesAcademy.Shrapnel)
    room = %{arena: arena(ctx), slack_m: 1.0}
    # (the shards' shared origin, the landing spot: they tell each other whom they hit by it)
    opts = [tag: "shards", count: 1, faction: @hazard_faction, script_data: %{room: room, origin: at}, inherit_stats: true] ++ level(ctx)

    {[{:cast, spot, m["impact_spell"], spot, spared: [ctx.owner], skip_proxies: sh["spells"]}] ++
       for(i <- 0..(sh["count"] - 1), yaw = 2 * :math.pi() * i / sh["count"], do: {:spawn, sh["creature"], shard_start(ctx, at, yaw, sh["start_m"] || 0.0), opts ++ [yaw: yaw]}) ++
       [{:timer, {:rock_gone, n}, m["linger_ms"]}], %{state(ctx) | flying: List.delete(state(ctx).flying, n)}}
  end

  # Where a shard facing `yaw` starts: on the rim of the rock's circle (`shards.start_m`, 77000's 5 m), on the ground (a
  # tester's review of reference footage, 2026-12-11: the shards' circles start centred on the rock circle's edge).
  defp shard_start(_ctx, at, _yaw, start_m) when start_m <= 0, do: at

  defp shard_start(ctx, {x, y, z}, yaw, start_m) do
    {sx, sz} = {x - :math.sin(yaw) * start_m, z - :math.cos(yaw) * start_m}
    {sx, ground(ctx, sx, sz) || y, sz}
  end

  defp rock_gone(n), do: [{:cancel_timer, {:rock_lock, n}}, {:cancel_timer, {:rock_land, n}}, {:despawn, {:spawned, {:rock_spot, n}}}]

  # A unit that only casts (no aggro, no swings, nothing to kill); `m` its block (`creature`, `level`, `damage_scale`).
  defp hazard_unit(ctx, tag, at, m) do
    scale = m["damage_scale"]

    [
      {:spawn, m["creature"], at, [tag: tag, count: 1, faction: @hazard_faction, inherit_stats: m["inherit_stats"] == true] ++ level(ctx, m["level"])},
      {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:auto_attack, {:spawned, tag}, false}
    ] ++ if(is_number(scale) and scale != 1, do: [{:set_damage_scale, {:spawned, tag}, scale}], else: [])
  end

  # -- the room -----------------------------------------------------------------------------------

  defp center(ctx) do
    [x, y, z] = cfg(ctx, "room")["center"]
    {x / 1, y / 1, z / 1}
  end

  # Where he lands after each transition, and faces through it (`room.landing`; the centre without one).
  defp landing(ctx) do
    case cfg(ctx, "room")["landing"] do
      [x, y, z] -> {x / 1, y / 1, z / 1}
      _ -> center(ctx)
    end
  end

  defp radius(ctx), do: cfg(ctx, "room")["radius"] / 1

  # The floor seen from above (`BezgelorCore.Arena`): its walls (`room.points`), else the circle.
  defp arena(ctx) do
    case cfg(ctx, "room")["points"] do
      [_, _, _ | _] = points -> %{points: for([x, z] <- points, do: {x / 1, z / 1})}
      _ -> %{center: {elem(center(ctx), 0), elem(center(ctx), 2)}, radius: radius(ctx)}
    end
  end

  # How far from `from` toward angle `a` a ring may reach: to the walls less `margin_m`, else `radius_m`.
  defp to_wall(ctx, d, from, a) do
    case cfg(ctx, "room")["points"] do
      [_, _, _ | _] ->
        {_to, t, _} = BezgelorCore.Arena.leg(arena(ctx), from, {:math.cos(a), :math.sin(a)}, cfg(ctx, "room")["margin_m"] || 2.0)
        t

      _ ->
        (d["radius_m"] || radius(ctx)) / 1
    end
  end

  # The terrain's height under a point, or nil (no terrain file for the map).
  defp ground(ctx, x, z), do: BezgelorData.Terrain.height_at(ctx.world_id, x, z)

  # -- what is said -------------------------------------------------------------------------------

  # A line in the client's urgent story panel (the warning frame).
  defp panel(id) when is_integer(id), do: [{:packet, :players, ServerStoryPanelCustomShow.new(:urgent, id)}]
  defp panel(_id), do: []

  # A line of Phineas's (`lines.speaker`; his scene phineas3 left him above the arena): the client's text by its id, for
  # the voice-over, and the words as an NPC say.
  defp say(ctx, id) when is_integer(id) do
    speaker = cfg(ctx, "lines")["speaker"]

    case BezgelorData.get_text(id) do
      {:ok, text} when is_integer(speaker) ->
        words = text |> String.replace(~r/\$\(self\.visual=\d+\)/, "") |> String.trim()
        [{:say, {:creature_id, speaker}, {:line, id}}, {:say, {:creature_id, speaker}, words}]

      _ ->
        []
    end
  end

  defp say(_ctx, _id), do: []

  # -- helpers --------------------------------------------------------------------------------------

  defp cfg(ctx, key), do: args(ctx).extra[key]

  defp lerp({ax, ay, az}, {bx, by, bz}, f), do: {ax + (bx - ax) * f, ay + (by - ay) * f, az + (bz - az) * f}

  # (a point to look at, at the height of `at`: he turns, he does not tilt)
  defp flat_at({x, _, z}, {_, y, _}), do: {x, y, z}

  # Where he looks on his perch at `at`: the way `leap_target.yaw` gives (radians; the way he faced the middle from where
  # he gets up, kept when the perch went deeper into the crevice, a tester, 2026-12-11), else the room's middle.
  defp perch_look(ctx, {x, y, z} = at) do
    case (cfg(ctx, "transitions")["leap_target"] || %{})["yaw"] do
      yaw when is_number(yaw) -> {x - :math.sin(yaw) * 10.0, y, z - :math.cos(yaw) * 10.0}
      _ -> flat_at(landing(ctx), at)
    end
  end

  defp level(ctx, fixed \\ nil) do
    case fixed || (Context.owner(ctx) || %{})[:level] do
      level when is_integer(level) -> [level: level]
      _ -> []
    end
  end

  defp actions_of({actions, _state}) when is_list(actions), do: actions
  defp actions_of(actions) when is_list(actions), do: actions
  defp actions_of(_), do: []

  defp mechanic(ctx, mechanic, outcome),
    do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: args(ctx).name, mechanic: mechanic, outcome: outcome})
end
