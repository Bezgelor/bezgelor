defmodule BezgelorWorld.Scripts.ProtogamesAcademy.Iruki do
  @moduledoc """
  Iruki Boldbeard (objective 4495; Creature2 67663 / 71538): the encounter block in
  `protogames-academy.json` (health, phases) plus the fight's one set of mechanics, which he runs at 66% and again
  at 33% of his health (the phases 2 and 3). Above 66%, between the sets and after the second he only casts Energy
  Bolt. Research: `docs/dungeons/protogames-academy.md`, `docs/research/2026-10-12-protogames-academy.md`.

  A set, in order:

    * **Annihilate**: he casts `annihilate.spell` (10 s) at a Donut Anchor (67690) at one of the two `annihilate.spots`,
      chosen at random: the ring telegraph lies around it, with a 10 m hole. Whoever is outside it when the cast ends loses
      all health. He is untouchable (no damage, and no spell takes him as a target) for as long as the cast's own
      immunity rows last (its UnitPropertyModifier rows on the caster: 9.5 s of the 10 s cast).
    * As it ends, **Meteor Fire** and **Shield and Destroy** together. Shield and Destroy is the
      `Scripts.ProtogamesAcademy.Cycle` (15 s, interrupt armor 2; the interrupt that gets through ends the set and
      gives the 5 s Moment of Opportunity; a cast that completes takes half of each player's maximum health). Meteor Fire
      falls once on up to `meteor_fire.targets` players within `range`: a unit (67838) casts the 6 m circle (`spell`) at
      each player as the selection cast (`select`) would proxy it, 0.7 s in, and the client draws it on the player and
      moves it with them itself (below). 0.1 s before the circle's 5 s cast would complete it stops where the player is:
      the unit goes, which ends its cast, and a field unit there casts `field_spell` on itself; when that proxies its
      field (2.5 s on) the meteor lands and the ground hurts whoever stands in the circle with `damage_spell` as often
      as the field's Proxy row ticks (1 s) for as long as the field lasts (20 s). The timings are those rows' own
      (`Script.SpellRows`). Each volley has its own units and timers: a field burns its own time and goes by itself, unless the
      next Annihilate starts first: its cast clears every volley, so their red never covers the safe zone.

  The circle follows on the client: TelegraphDamage 14078 has no 0x1000 or 0x4000, so the client places it by its
  `targetTypeFlags` (2) on the cast's primary target (`docs/research/2026-10-13-telegraph-rows.md`). A unit moved after
  the player from the server lagged behind them (a tester on the client, 2026-12-08). The circle's cast is cut off
  before it completes: its own chain (76271, 76278) would land on its primary target too, the player, and follow them.

  The field's damage is cast by the script: the client's field (76278) names its periodic spell in `dataBits01`,
  which the spell pipeline's Proxy does not read.

  A set begins on his auto-attack's beat: Annihilate takes the place of the swing that is due next. If his health passes
  33% during the first set, the second begins when the first is over.

  Signals to the map script: `boss_engaged` / `boss_reset` / `boss_down` (the JSON's), `shield_failed`, and
  `annihilate_done` with the number of players outside the hole.
  """
  use BezgelorWorld.Script.Encounter

  alias BezgelorWorld.Script.{Context, Encounter, SpellRows}
  alias BezgelorWorld.Scripts.ProtogamesAcademy.Cycle

  @hazard_faction 691
  @slack_ms 300
  # (a player's body on the ground: half of HitRadius 1.0, as `BezgelorCore.Telegraph` takes it)
  @body_m 0.5
  # (the swing Annihilate replaces is held a little past its time, so the creature tick cannot swing before the cast)
  @swing_slack_ms 150
  # (the circle's caster goes this long before the circle's cast would complete, so its own chain never lands: designed)
  @lock_margin_ms 100

  @impl true
  def on_load(ctx),
    do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], Map.merge(state(ctx), Map.merge(Cycle.fresh(), fresh()))} end)

  # (`meteors`: tag => %{volley, player, at}; `volleys`: the volleys of Meteor Fire begun in this fight, each with its
  # own units and timers, so a field still burning does not end the next volley)
  defp fresh, do: %{set: nil, sets: 0, donut: nil, meteors: %{}, volleys: 0}

  @impl true
  def on_damaged(attacker, amount, ctx), do: Encounter.chain(super(attacker, amount, ctx), ctx, &next_set/1)

  @impl true
  def on_timer(:annihilate, _data, ctx), do: if(state(ctx).set == :pending, do: annihilate(ctx), else: :ok)
  def on_timer(:annihilate_end, _data, ctx), do: annihilate_end(ctx)
  def on_timer(:annihilate_immune_end, _data, ctx), do: if(state(ctx).set == :annihilate, do: [{:set_flags, :self, %{invulnerable: false, untargetable: false}}], else: :ok)
  def on_timer(:cycle_begin, _data, ctx), do: Cycle.begin(ctx)
  def on_timer(:cycle_end, _data, ctx), do: Cycle.finish(ctx)
  def on_timer(name, data, ctx) when name in [:cycle_shielded, :cycle_armor], do: Cycle.shielded(ctx, name, data)
  def on_timer({:meteor_cast, v}, _data, ctx), do: meteor_cast(ctx, v)
  def on_timer({:meteor_lock, v}, _data, ctx), do: meteor_lock(ctx, v)
  def on_timer({:meteor_tick, v}, ticks_left, ctx), do: meteor_tick(ctx, v, ticks_left)
  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    running? = state(ctx).cycle != nil

    Encounter.chain(Cycle.interrupted(ctx, spell4_ids), ctx, fn ctx ->
      s = state(ctx)

      # (the interrupt that got through ends the set)
      if running? and s.cycle == nil and s.set == :shield,
        do: Encounter.chain({[], %{s | set: nil, sets: s.sets + 1}}, ctx, &next_set/1),
        else: :ok
    end)
  end

  @impl true
  def on_evade(ctx), do: Encounter.chain(super(ctx), ctx, &reset/1)

  @impl true
  def on_death(killer, ctx), do: Encounter.chain(super(killer, ctx), ctx, &reset/1)

  defp reset(ctx) do
    s = state(ctx)
    {actions, s2} = Cycle.reset(ctx)

    {actions ++
       [{:set_flags, :self, %{untargetable: false}}, {:despawn, {:spawned, :donut}}] ++
       Enum.flat_map(1..max(s.volleys, 1)//1, &volley_gone(s, &1)) ++ [{:cancel_timer, :annihilate}, {:cancel_timer, :annihilate_end}],
     Map.merge(s2, fresh())}
  end

  # A set is owed for each of 66% and 33% his health has reached (the phases 2 and 3), one at a time. It begins with his
  # next swing, in its place: he holds that swing and casts Annihilate when it was due (a tester's review of reference
  # videos, 2026-12-08: on his auto-attack's beat, not the moment his health reaches the step).
  defp next_set(ctx) do
    s = state(ctx)
    owed = if is_integer(s.phase), do: max(s.phase - 1, 0), else: 0

    if s.set == nil and s.sets < owed do
      due = max((next_swing_at(ctx) || Context.now(ctx)) - Context.now(ctx), 0)
      {[{:hold, :self, due + @swing_slack_ms}, {:timer, :annihilate, due}], %{s | set: :pending}}
    else
      :ok
    end
  end

  # When his next auto-attack is due (the creature's `next_attack_at`), or nil.
  defp next_swing_at(ctx) do
    case ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      %{} = c -> Map.get(c, :next_attack_at)
      _ -> nil
    end
  end

  # -- Annihilate ---------------------------------------------------------------------------------

  defp annihilate(ctx) do
    s = state(ctx)
    cfg = args(ctx).extra["annihilate"]
    [x, y, z] = Enum.random(cfg["spots"])
    position = {x / 1, y / 1, z / 1}
    cast_ms = SpellRows.cast_ms(cfg["spell"]) || 10_000
    immune_ms = min(SpellRows.caster_modifier_ms(cfg["spell"]) || cast_ms, cast_ms)
    mechanic(ctx, "annihilate", "cast")

    # Meteor Fire's ground goes as the cast starts, circles still following their players too, so its red never
    # covers the safe zone (a tester's review of reference videos, 2026-12-08).
    {Enum.flat_map(1..max(s.volleys, 1)//1, &volley_gone(s, &1)) ++
       [
       {:spawn, cfg["anchor"], position, [tag: :donut, count: 1, faction: @hazard_faction] ++ level(ctx)},
       {:set_flags, {:spawned, :donut}, %{passive: true, stationary: true, invulnerable: true}},
       {:auto_attack, {:spawned, :donut}, false},
       # He casts it at the anchor: its rows put his immunity on their caster and the ring and the summon on their target,
       # and the client draws the cast's beam from his staff to the bubble (a tester's review of reference videos,
       # 2026-12-08). Its rows also hurt the 9 m circle of the hole (TelegraphDamage 14157, subtype 1), which our
       # telegraph test counts like any other: who dies is the script's, below.
       {:cast, :self, cfg["spell"], {:spawned, :donut}, spared: Enum.map(Context.players(ctx), & &1.guid)},
       # (no spell takes him while it goes off, not only no damage: a tester, 2026-12-08, reference videos), for as long
       # as the cast's immunity rows on him last
       {:set_flags, :self, %{invulnerable: true, untargetable: true}},
       {:timer, :annihilate_immune_end, immune_ms},
       {:timer, :annihilate_end, cast_ms + @slack_ms}
     ], %{s | set: :annihilate, meteors: %{}, donut: %{position: position, radius: cfg["radius"] / 1}}}
  end

  # Whoever is outside the hole dies; then Shield and Destroy and Meteor Fire together.
  defp annihilate_end(ctx) do
    s = state(ctx)

    case s.donut do
      %{position: position, radius: radius} ->
        outside = for p <- Context.players(ctx), p.alive?, p.max_health, flat(p.position, position) > radius, do: p
        mechanic(ctx, "annihilate", if(outside == [], do: "everyone_safe", else: "wiped_#{length(outside)}"))

        actions =
          for(p <- outside, do: {:hurt, p.guid, max(p.health || p.max_health, 1), nil}) ++
            [{:set_flags, :self, %{untargetable: false}}, {:despawn, {:spawned, :donut}}, {:signal, :map, "annihilate_done", %{"outside" => length(outside)}}]

        Encounter.chain({actions, %{s | donut: nil, set: :shield}}, ctx, fn ctx ->
          Encounter.chain(Cycle.begin(ctx), ctx, &meteor_fire/1)
        end)

      _ ->
        :ok
    end
  end

  # -- Meteor Fire --------------------------------------------------------------------------------

  # A volley: its units are tagged `{:meteor, volley, player}` (the circle's caster) and `{:field, volley, player}` (where
  # it landed), its timers `{name, volley}`.
  defp meteor_fire(ctx) do
    s = state(ctx)
    cfg = meteor(ctx)

    players =
      case Context.owner(ctx) do
        %{position: at} -> Context.players_in_range(ctx, at, cfg["range"] / 1)
        _ -> []
      end
      |> then(&Context.within_reach(ctx, &1))
      |> Enum.take_random(cfg["targets"])

    if players == [] do
      :ok
    else
      v = s.volleys + 1
      units = Enum.flat_map(players, &meteor_unit(ctx, {:meteor, v, &1.guid}, &1.position))
      mechanic(ctx, "meteor_fire", "cast_#{length(players)}")
      fresh = Map.new(players, &{{:meteor, v, &1.guid}, %{volley: v, player: &1.guid, at: nil}})

      {units ++ [{:timer, {:meteor_cast, v}, cfg["cast_after_ms"]}, {:timer, {:meteor_lock, v}, cfg["follow_ms"]}],
       %{s | meteors: Map.merge(s.meteors, fresh), volleys: v}}
    end
  end

  # A Meteor Fire unit: it only casts (no aggro, no swings, nothing to kill).
  defp meteor_unit(ctx, tag, at) do
    cfg = meteor(ctx)
    scale = cfg["damage_scale"]

    [
      {:spawn, cfg["creature"], at, [tag: tag, count: 1, faction: cfg["faction"] || @hazard_faction] ++ level(ctx, cfg["level"])},
      {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:auto_attack, {:spawned, tag}, false}
    ] ++ if(is_number(scale) and scale != 1, do: [{:set_damage_scale, {:spawned, tag}, scale}], else: [])
  end

  defp volley(s, v), do: for({tag, %{volley: ^v} = m} <- s.meteors, do: {tag, m})
  defp field_tag({:meteor, v, guid}), do: {:field, v, guid}

  # The circle, cast at its player: the client draws it on them and it goes where they go.
  defp meteor_cast(ctx, v) do
    spell = meteor(ctx)["spell"]
    # (no hit reaction on them: a tester, 2026-12-08, saw the player flinch as it began)
    for {tag, %{at: nil, player: player}} <- volley(state(ctx), v), do: {:cast, {:spawned, tag}, spell, player, target_visuals: false}
  end

  # The circles stop where their players are: the casters go (their casts end there), a field unit stands at each spot and
  # casts the landing circle and the field on itself; the meteors land `drop_ms` later and the ground hurts for `field_ms`.
  defp meteor_lock(ctx, v) do
    s = state(ctx)
    cfg = meteor(ctx)

    locked =
      for {tag, m} <- volley(s, v) do
        at =
          case Context.player(ctx, m.player) do
            %{alive?: true, position: position} -> position
            _ -> nil
          end

        {tag, %{m | at: at}}
      end

    # The field's own chain (76271, then 76278 2.5 s on) would put its periodic 76532 on every unit in the circle, and it
    # would go with them (a tester, 2026-12-08: it kept hurting them after they left; Iruki, in it, too). The script hurts
    # who stands in it (`meteor_tick`): the cast spares the players and him.
    spared = [ctx.owner | Enum.map(Context.players(ctx), & &1.guid)]

    fields =
      for {tag, %{at: {_, _, _} = at}} <- locked do
        meteor_unit(ctx, field_tag(tag), at) ++
          [{:cast, {:spawned, field_tag(tag)}, cfg["field_spell"], {:spawned, field_tag(tag)}, spared: spared}]
      end

    gone = for {tag, _} <- locked, do: {:despawn, {:spawned, tag}}
    lost = for {tag, %{at: nil}} <- locked, do: tag
    ticks = max(div(cfg["field_ms"], cfg["tick_ms"]), 1)

    {gone ++ List.flatten(fields) ++ [{:timer, {:meteor_tick, v}, cfg["drop_ms"], ticks}],
     %{s | meteors: s.meteors |> Map.merge(Map.new(locked)) |> Map.drop(lost)}}
  end

  defp meteor_tick(ctx, v, ticks_left) do
    s = state(ctx)
    cfg = meteor(ctx)
    radius = cfg["radius"] / 1 + @body_m

    hits =
      for {tag, %{at: {_, _, _} = at}} <- volley(s, v),
          p <- Context.players(ctx),
          p.alive?,
          flat(p.position, at) <= radius,
          do: {:cast, {:spawned, field_tag(tag)}, cfg["damage_spell"], p.guid}

    if is_integer(ticks_left) and ticks_left > 1 do
      hits ++ [{:timer, {:meteor_tick, v}, cfg["tick_ms"], ticks_left - 1}]
    else
      {hits ++ volley_gone(s, v), %{s | meteors: Map.reject(s.meteors, fn {_, m} -> m.volley == v end)}}
    end
  end

  defp volley_gone(s, v),
    do: [{:cancel_timer, {:meteor_cast, v}}, {:cancel_timer, {:meteor_lock, v}}, {:cancel_timer, {:meteor_tick, v}}] ++
          Enum.flat_map(volley(s, v), fn {tag, _} -> [{:despawn, {:spawned, tag}}, {:despawn, {:spawned, field_tag(tag)}}] end)

  # Meteor Fire's block with its timings from the rows (from the volley's start): the circle 0.7 s in, when the selection
  # cast proxies it (phase 1); followed until `@lock_margin_ms` before its 5 s cast completes (5.6 s); the meteor landing
  # when the field proxies its ground (2.5 s later); the ground's 1 s ticks (the Proxy's tickTime) for its 20 s (its
  # duration). A value the block names itself is used in place of the row's (the tests' shorter fights).
  defp meteor(ctx), do: meteor_timings(args(ctx).extra["meteor_fire"])

  @doc "Meteor Fire's block (`extra.meteor_fire`) with its timings, as the script runs it."
  def meteor_timings(cfg) do
    {spell, field} = {cfg["spell"], cfg["field_spell"]}
    ground = Enum.find(SpellRows.proxied(field), 76_278, &(&1 != field))
    cast_after = cfg["cast_after_ms"] || (cfg["select"] && SpellRows.proxy_ms(cfg["select"], spell)) || 700

    Map.merge(
      %{
        "cast_after_ms" => cast_after,
        "follow_ms" => cast_after + (SpellRows.cast_ms(spell) || 5_000) - @lock_margin_ms,
        "drop_ms" => SpellRows.proxy_ms(field, ground) || 2_500,
        "field_ms" => SpellRows.duration_ms(ground) || 20_000,
        "tick_ms" => SpellRows.tick_ms(ground, cfg["damage_spell"]) || 1_000
      },
      cfg
    )
  end

  # -- helpers --------------------------------------------------------------------------------------

  defp level(ctx, fixed \\ nil) do
    case fixed || (Context.owner(ctx) || %{})[:level] do
      level when is_integer(level) -> [level: level]
      _ -> []
    end
  end

  # (on the ground: the height of a player standing in the room does not count)
  defp flat({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) * (ax - bx) + (az - bz) * (az - bz))

  defp mechanic(ctx, mechanic, outcome),
    do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: Context.args(ctx).name, mechanic: mechanic, outcome: outcome})
end
