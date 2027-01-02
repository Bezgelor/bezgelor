defmodule BezgelorWorld.Scripts.ProtogamesAcademy.Cycle do
  @moduledoc """
  The interrupt-armor cycle the Academy teaches ("IA Cycle" in the client's spell texts): the
  boss raises a shield (immune to damage), casts Shield and Destroy and opens a few points of
  interrupt armor; the group has to break the armor with interrupts, and the interrupt that gets
  through cancels the cast and gives a Moment of Opportunity. A cast that completes is a failure:
  every player loses the share of their maximum health the cast's Damage row deals (normal: half, for each of the
  three bosses' casts; the veteran casts' rows deal 500% / 200%, a kill) and the boss tries again if anyone is left. With `after_fail_share` every completed
  cast after the fight's first failure takes that share instead (Invulnotron: 2.0, a kill; designed).

  Used by Invulnotron, Gromka and Iruki (`Scripts.ProtogamesAcademy.*`). The encounter's `extra.cycle` block
  of `protogames-academy.json` names the casts and what the client's tables do not hold:

      "cycle": {"first_ms": 1000, "gap_ms": 4000, "retry_ms": 5000, "after_fail_share": 2.0,
                "variants": {"1": {"spell": 76164},
                             "2": {"spell": 76109,
                                   "hold": {"kind": "anchor", "aura": 76110, "creature": 33916}}}}

  What the cast does comes from its own rows (`BezgelorWorld.Script.SpellRows`): how long it lasts, when its
  Shielded aura makes the boss untouchable (its Proxy row's phase) and when the aura's interrupt armor opens and
  how many points (the aura's UnitPropertyModifier of property 44, after that row's delay: Invulnotron's Tether
  cast shields him 0.5 s in and opens 3 points 1 s later), whether it throws the group as it begins or as it
  completes (its ForcedMove rows), when it proxies the hold, and the share of health a completed cast takes.
  A variant's `cast_ms` and the cycle's `armor` are used only for a spell whose rows say nothing.

  The boss keeps the facing it has while the cast runs (`hold_facing`): Gromka turned after the players through
  it (a tester on the client, 2026-12-07). With `"face": [x, y, z]` it first turns to look at that point: Gromka
  faces the middle of her room for each cast, wherever her Teleport left her (a tester on the client, 2026-12-08).

  ## Which cast, and when

  Without `repeat_ms` a variant is chosen by the boss's phase, and a new phase starts a new cycle (Gromka,
  Iruki). With `repeat_ms` (Invulnotron) the next cast begins that long after an interrupt got through (the
  length of his Moment of Opportunity), whatever his health; the first cast is variant `"1"` and every later
  one is chosen by his health: `"later": {"above_pct": 33, "above": "2", "below": "3"}`.

  ## The pushback and what holds a player

  A cast whose ForcedMove row runs as it begins throws every living player away from the boss then; one whose row
  runs as it completes throws those still alive when it completes (Invulnotron's casts: 20 m in 1.5 s, 10 m high:
  the row's dataBits01, dataBits03 and dataBits06). They land `by_m` further from him along the line from him to
  where they stand; with a `knockdown` aura of the cycle's `pushback` they land knocked down, without one they move
  again as soon as they land, and nobody casts while flying (`Zone.Instance`: the 1.5 s the casts' AbilityRestriction
  rows last). A throw always goes away from him: it stops at the arena's edge (below) and never brings anyone nearer
  to him. A variant's `hold` is a crowd control that lasts until the player ends it themselves, put on each of them
  as they land, or when the cast proxies it if that is later (the Tether 1.85 s into its cast, the Subdue 1.6 s):

    * `"kind": "anchor"` (the Tether, CCState 20): a Tether Anchor (Creature2 33916, the unit the client's
      GameFormula 646 names) stands where the player lands. The boss casts the tether at them from it, so it
      is the unit the tether is measured from (`BezgelorWorld.Spell.Tether`). Destroying the anchor ends the
      tether.
    * `"kind": "weapon"` (Subdue, CCState 24): the boss's Subdue drops the player's weapon `away_m` from where
      they land, in any direction (the cast's `subdue_at`). The zone spawns the Disarmed Weapon there and ends
      the Subdue when the player reaches it, as for every Subdue (`BezgelorWorld.Zone.SubdueHooks`).

  The boss casts the hold as a proxy of the cast that runs (its root and parent spell), as the cast's own
  Proxy rows do in the client's tables (197104, 197109). Their visual signals belong to that order.

  Nobody and no weapon lands outside the cycle's `arena` (`{"center": [x, z], "toward": [x, z], "along_m":
  [from, to], "half_width_m": w}`: a rectangle about `center`, its long axis pointing at `toward`): a throw
  stops where its line leaves it, and a player already outside it is not thrown; a weapon beyond it is moved
  to its edge. An arena the boss does not stand in is ignored.

  Neither ends by itself, and neither ends when the cast is interrupted: the rows last until removed
  (Spell4Effects 197107 and 197112, flag 2) and the boss's dispels (76104, 78066) do not name them. They end
  with the player's death, with the fight, and when the next cast begins. `watch/1` looks every
  #{250} ms at whether an anchor is gone or a weapon was reached.

  A module that uses it keeps `Cycle.fresh/0` in its state, calls `schedule/2` after it enters combat
  and (without `repeat_ms`) after damage, `begin/1` on `:cycle_begin`, `finish/1` on `:cycle_end`,
  `land/2` on `:cycle_hold`, `watch/1` on `:cycle_watch`, `shielded/3` on `:cycle_shielded` and `:cycle_armor`,
  `interrupted/2` from `on_interrupted` and `reset/1` when the fight ends.

  Signals to the map script: `shield_failed` (`%{"boss" => id}`). Events: `encounter.mechanic`
  (`shield` up / interrupted / failed; `tether` and `disarm` broken).
  """

  alias BezgelorWorld.Script.{Context, SpellRows}

  @slack_ms 300
  @watch_ms 250

  @doc "The state a cycle keeps (`casts`: how many began in this fight; `holds`: what holds which player)."
  def fresh, do: %{cycle: nil, fails: 0, started: nil, pending: false, retry: nil, casts: 0, holds: %{}}

  @doc "The cycle block of the encounter."
  def config(ctx), do: Map.get(Context.args(ctx).extra || %{}, "cycle", %{})

  @doc """
  Plan the next cycle: `:first` after the pull, `:phase` after damage (when the phase changed and no
  cycle runs). Returns `:ok` or `{actions, state}`.
  """
  def schedule(ctx, :first) do
    s = Context.state(ctx)
    {[{:timer, :cycle_begin, config(ctx)["first_ms"] || 4000}], %{s | pending: true, started: nil, cycle: nil, fails: 0, retry: nil, casts: 0}}
  end

  def schedule(ctx, :phase) do
    s = Context.state(ctx)

    if s.phase != nil and s.cycle == nil and not s.pending and s.started != s.phase do
      {[{:timer, :cycle_begin, config(ctx)["gap_ms"] || 4000}], %{s | pending: true}}
    else
      :ok
    end
  end

  @doc """
  The variant to start: a retry's; with `later`, `1` for the first cast of the fight and after it the one the
  boss's health names; else the phase's.
  """
  def variant(ctx) do
    s = Context.state(ctx)

    case {s.retry, config(ctx)["later"]} do
      {retry, _} when retry != nil -> retry
      {_, %{} = later} when s.casts > 0 -> if health_pct(ctx) > (later["above_pct"] || 0), do: later["above"], else: later["below"]
      {_, %{}} -> 1
      _ -> s.phase || 1
    end
  end

  @doc "Start the cycle of the current phase (or the retry of a failed one)."
  def begin(ctx) do
    s = Context.state(ctx)
    cfg = config(ctx)
    variants = cfg["variants"] || %{}
    variant = variant(ctx)
    v = variants[to_string(variant)] || variants |> Enum.max_by(fn {k, _} -> k end) |> elem(1)
    spell = v["spell"]
    throw = throw(cfg, spell, :start)
    {thrown, landings} = pushback(ctx, cfg, throw, reached_players(ctx))
    # (what the last cast left on a player goes: they are thrown again)
    freed = if thrown != [] or v["hold"], do: release_all(s), else: []
    hold = if thrown != [] or v["hold"], do: [{:timer, :cycle_hold, hold_ms(spell, v["hold"], thrown != [] && throw), landings}], else: []

    actions =
      shield(cfg, spell) ++ [{:cast, :self, spell, :self, hold_facing: facing(cfg)}] ++
        freed ++ thrown ++ hold ++ [{:timer, :cycle_end, cast_ms(v) + @slack_ms}]

    mechanic(ctx, "shield", "up")
    holds = if freed == [], do: s.holds, else: %{}
    {actions, %{s | cycle: %{variant: variant, spell: spell, hold: v["hold"], pushback: thrown != []}, started: s.phase, pending: false, retry: nil, casts: s.casts + 1, holds: holds}}
  end

  # The cast's length: its rows' (a variant's `cast_ms` only for a spell they say nothing of).
  defp cast_ms(v), do: v["cast_ms"] || SpellRows.cast_ms(v["spell"]) || 30_000

  # The shield comes with the cast, its Proxy of the Shielded aura (the proxied spell whose rows give interrupt armor):
  # untouchable when the aura lands, the armor open when the aura's armor row's delay is over. Invulnotron's Tether cast
  # proxies Shielded 76103 0.5 s in, whose 3 points come 1 s later; Gromka's and Iruki's casts shield at once.
  defp shield(cfg, spell) do
    {aura, armor} =
      Enum.find_value(SpellRows.rows(spell, 26), {nil, nil}, fn row ->
        # (a row that proxies nothing has no `dataBits00`)
        aura = Map.get(row, :dataBits00, 0)
        armor = Map.get(row, :targetFlags) == 1 && SpellRows.interrupt_armor(aura)
        if armor, do: {aura, armor}
      end)

    shielded = (aura && SpellRows.proxy_ms(spell, aura)) || 0
    armor_at = shielded + ((armor && armor.delay_ms) || 0)
    points = (armor && armor.armor) || cfg["armor"] || 2

    at(shielded, :cycle_shielded, true, {:set_flags, :self, %{invulnerable: true}}) ++
      at(armor_at, :cycle_armor, points, {:set_interrupt_armor, :self, points})
  end

  defp at(0, _timer, _data, action), do: [action]
  defp at(ms, timer, data, _action), do: [{:timer, timer, ms, data}]

  @doc "`:cycle_shielded` / `:cycle_armor`: the shield of the cast that runs lands (untouchable; its armor opens)."
  def shielded(ctx, :cycle_shielded, _data), do: if(Context.state(ctx).cycle, do: [{:set_flags, :self, %{invulnerable: true}}], else: :ok)
  def shielded(ctx, :cycle_armor, points), do: if(Context.state(ctx).cycle, do: [{:set_interrupt_armor, :self, points}], else: :ok)

  # The throw of the spell's ForcedMove row that runs as the cast begins or completes, with the cycle's `pushback`
  # (its `knockdown`), or nil.
  defp throw(cfg, spell, at) do
    case SpellRows.throw(spell, at) do
      %{by_m: by, ms: ms, height_m: height} -> Map.merge(cfg["pushback"] || %{}, %{"by_m" => by, "ms" => ms, "height_m" => height})
      nil -> nil
    end
  end

  # When the hold lands: as the players land from the throw, or when the cast proxies the hold's aura if that is later.
  defp hold_ms(spell, hold, throw) do
    landed = if throw, do: (throw["ms"] || 1_500) + 50, else: 50
    proxied = (hold && SpellRows.proxy_ms(spell, hold["aura"])) || 0
    max(landed, proxied)
  end

  # What the boss holds its facing to through the cast: the point `face` (`[x, y, z]`) when the cycle names one, else the
  # facing it has.
  defp facing(%{"face" => [x, y, z]}), do: {x / 1, y / 1, z / 1}
  defp facing(_cfg), do: true

  # The throw (`throw/3`): each of `players` lands `by_m` further from the boss along the line from him to them, or
  # where that line leaves the arena, so never nearer to him than they stood. `{actions, %{guid => landing}}`; with
  # no throw the landings are where the players stand.
  defp pushback(ctx, cfg, throw, players) do
    case {throw, Context.owner(ctx)} do
      {%{} = throw, %{position: {bx, _, bz}}} ->
        by = (throw["by_m"] || 20.0) / 1
        flight = %{ms: throw["ms"] || 1_500, height: (throw["height_m"] || 3.0) / 1, fall_damage: false}

        landings =
          Map.new(players, fn %{guid: guid, position: {x, y, z}} ->
            {dx, dz} = {x - bx, z - bz}
            d = :math.sqrt(dx * dx + dz * dz)
            # (a player standing in him is thrown along the x axis)
            {ux, uz} = if d < 0.01, do: {1.0, 0.0}, else: {dx / d, dz / d}
            t = reach(ctx, cfg, {x, z}, {ux, uz}, by)
            {guid, if(t > 0.0, do: {x + ux * t, y / 1, z + uz * t}, else: {x, y, z})}
          end)

        thrown = for p <- players, landings[p.guid] != p.position, do: {:push, p.guid, landings[p.guid], flight: flight}
        {thrown, landings}

      _ ->
        {[], Map.new(players, &{&1.guid, &1.position})}
    end
  end

  # How far a throw from `{x, z}` along the unit vector `{ux, uz}` goes, at most `by`: as far as the arena
  # allows (0.0 for a player already outside it). Without an arena, or one the boss is not in, `by`.
  defp reach(ctx, cfg, {x, z}, {ux, uz}, by) do
    with %{"center" => [cx, cz], "toward" => [tx, tz], "along_m" => [from, to], "half_width_m" => half} <- cfg["arena"],
         n when n > 0.01 <- :math.sqrt((tx - cx) * (tx - cx) + (tz - cz) * (tz - cz)),
         {ax, az} = {(tx - cx) / n, (tz - cz) / n},
         local = fn {px, pz} -> {(px - cx) * ax + (pz - cz) * az, (px - cx) * az - (pz - cz) * ax} end,
         outside? = fn {a, l} -> a < from or a > to or abs(l) > half end,
         %{position: {bx, _, bz}} <- Context.owner(ctx),
         false <- outside?.(local.({bx, bz})) do
      # (in the arena's own axes: `a` along it, `l` across it)
      {a, l} = local.({x, z})
      {da, dl} = {ux * ax + uz * az, ux * az - uz * ax}

      if outside?.({a, l}) do
        0.0
      else
        by |> min(slab(a, da, from, to)) |> min(slab(l, dl, -half, half)) |> max(0.0)
      end
    else
      _ -> by
    end
  end

  # How far a point at `p` moving `dp` per metre can go and stay within `[lo, hi]`.
  defp slab(p, dp, lo, hi) do
    cond do
      dp > 1.0e-9 -> (hi - p) / dp
      dp < -1.0e-9 -> (lo - p) / dp
      true -> :infinity
    end
  end

  # `position` held inside the cycle's `arena` (the moduledoc): as it is when there is none, or when the boss
  # does not stand in it.
  defp within(ctx, cfg, {x, y, z} = position) do
    with %{"center" => [cx, cz], "toward" => [tx, tz], "along_m" => [from, to], "half_width_m" => half} <- cfg["arena"],
         n when n > 0.01 <- :math.sqrt((tx - cx) * (tx - cx) + (tz - cz) * (tz - cz)),
         {ux, uz} = {(tx - cx) / n, (tz - cz) / n},
         local = fn {px, _, pz} -> {(px - cx) * ux + (pz - cz) * uz, (px - cx) * uz - (pz - cz) * ux} end,
         inside? = fn {a, l} -> a >= from and a <= to and abs(l) <= half end,
         %{position: boss} <- Context.owner(ctx),
         true <- inside?.(local.(boss)) do
      {a, l} = local.(position)
      {a, l} = {a |> max(from) |> min(to), l |> max(-half) |> min(half)}
      {cx + a * ux + l * uz, y, cz + a * uz - l * ux}
    else
      _ -> {x, y, z}
    end
  end

  @doc """
  `:cycle_hold`: the players have landed (`landings`: `%{guid => position}`). They are knocked down if the
  pushback names a `knockdown`, and the cast's `hold` is put on each of them with its unit (the moduledoc's "what holds a player").
  """
  def land(ctx, landings) do
    s = Context.state(ctx)

    case s.cycle do
      nil ->
        :ok

      cycle ->
        knockdown = (config(ctx)["pushback"] || %{})["knockdown"]
        landed = for p <- reached_players(ctx), at = landings[p.guid], do: {p.guid, at}
        down = if knockdown && cycle[:pushback], do: for({guid, _} <- landed, do: {:apply_aura, guid, knockdown, :self}), else: []

        case cycle[:hold] do
          %{"aura" => _} = hold ->
            since = System.monotonic_time(:millisecond)

            {down ++ Enum.flat_map(landed, &hold_actions(ctx, hold, &1)) ++ [{:timer, :cycle_watch, @watch_ms}],
             %{s | holds: Map.merge(s.holds, Map.new(landed, fn {guid, _} -> {guid, Map.put(hold, "since", since)} end))}}

          _ ->
            down
        end
    end
  end

  defp hold_tag(guid), do: {:hold, guid}

  # The spell of the cast that runs (the hold is its proxy), or nil.
  defp cast_spell(ctx) do
    case Context.state(ctx).cycle do
      %{spell: spell} when is_integer(spell) -> spell
      _ -> nil
    end
  end

  # A Tether Anchor where the player landed. He casts the tether at the player as a proxy of his cast (the
  # client's own order: the cast's Proxy row 197104 / 197109 on each of its targets), from the anchor, so the
  # tether is measured from it.
  defp hold_actions(ctx, %{"kind" => "anchor", "aura" => aura, "creature" => creature}, {guid, at}) do
    tag = hold_tag(guid)

    # (with its own faction, Creature2 33916's 988: the players see it as neutral, and can attack it)
    [
      {:spawn, creature, at, tag: tag},
      {:set_flags, {:spawned, tag}, %{passive: true, stationary: true}},
      {:auto_attack, {:spawned, tag}, false},
      {:apply_aura, guid, aura, :self, origin: {:spawned, tag}, parent: cast_spell(ctx)}
    ]
  end

  # The Subdue, with its weapon `away_m` from where the player landed, in any direction (it may lie beyond
  # the boss), inside the arena. The zone drops the weapon there and ends the Subdue when the player reaches
  # it (Zone.SubdueHooks): every Subdue works so.
  defp hold_actions(ctx, %{"kind" => "weapon", "aura" => aura} = hold, {guid, {x, y, z}}) do
    away = (hold["away_m"] || 16.0) / 1
    angle = :rand.uniform() * 2 * :math.pi()
    at = within(ctx, config(ctx), {x + :math.cos(angle) * away, y, z + :math.sin(angle) * away})
    [{:apply_aura, guid, aura, :self, parent: cast_spell(ctx), subdue_at: at}]
  end

  defp hold_actions(_ctx, _hold, _landed), do: []

  @doc """
  `:cycle_watch`: a hold ends when its anchor is destroyed, when its weapon is reached, or when its player is
  dead or gone. Looks again while any is left.
  """
  def watch(ctx) do
    s = Context.state(ctx)
    {over, kept} = Enum.split_with(s.holds, fn {guid, hold} -> over?(ctx, guid, hold) end)

    for {guid, hold} <- over, match?(%{alive?: true}, Context.player(ctx, guid)) do
      mechanic(ctx, if(hold["kind"] == "weapon", do: "disarm", else: "tether"), "broken")
    end

    again = if kept == [], do: [], else: [{:timer, :cycle_watch, @watch_ms}]
    {Enum.flat_map(over, &release/1) ++ again, %{s | holds: Map.new(kept)}}
  end

  # (a Subdue is over when the player is no longer subdued, once it has had a moment to land)
  @land_ms 1_000

  defp over?(ctx, guid, hold) do
    units = ctx |> Context.spawned(hold_tag(guid)) |> Enum.map(&Context.creature(ctx, &1)) |> Enum.filter(&match?(%{alive?: true}, &1))
    settled? = System.monotonic_time(:millisecond) - (hold["since"] || 0) >= @land_ms

    case {Context.player(ctx, guid), hold["kind"]} do
      {%{alive?: true} = p, "weapon"} -> settled? and 24 not in (p[:cc_states] || [])
      {%{alive?: true}, _} -> units == []
      _ -> true
    end
  end

  defp release({guid, hold}), do: [{:remove_aura, guid, hold["aura"]}, {:despawn, {:spawned, hold_tag(guid)}}]
  defp release_all(s), do: Enum.flat_map(s.holds, &release/1)

  @doc """
  An interrupt got through the armor: the cast stops and the shield goes (with `dispel`, the Spell4 the boss
  casts on itself to end the shield's aura). What holds a player stays until
  they end it. With `repeat_ms` the next cast is planned. `:ok` when the cast that stopped is not the cycle's.
  """
  def interrupted(ctx, spell4_ids) do
    s = Context.state(ctx)

    case s.cycle do
      %{spell: spell} ->
        if spell in spell4_ids do
          mechanic(ctx, "shield", "interrupted")

          again = if is_number(config(ctx)["repeat_ms"]), do: [{:timer, :cycle_begin, config(ctx)["repeat_ms"]}], else: []

          # (the shield's aura ends with the boss's own Dispel, `dispel` of the cycle: Gromka's 76203 takes Shielded 76202)
          dispel = if is_integer(config(ctx)["dispel"]), do: [{:cast, :self, config(ctx)["dispel"], :self}], else: []

          {[{:cancel_timer, :cycle_end}, {:cancel_timer, :cycle_hold}, {:cancel_timer, :cycle_shielded}, {:cancel_timer, :cycle_armor}, {:set_interrupt_armor, :self, -1}, {:set_flags, :self, %{invulnerable: false}}] ++ dispel ++ again,
           %{s | cycle: nil, retry: nil, pending: again != []}}
        else
          :ok
        end

      _ ->
        :ok
    end
  end

  @doc """
  `:cycle_end`: the cast completed. Everyone pays (`fail_share/3`), a cast that throws as it completes throws those
  still alive (Invulnotron's), and the boss tries again.
  """
  def finish(ctx) do
    s = Context.state(ctx)

    case s.cycle do
      nil ->
        :ok

      %{variant: variant, spell: spell} ->
        cfg = config(ctx)
        share = fail_share(cfg, spell, s.fails)
        mechanic(ctx, "shield", "failed")

        paid =
          for p <- live_players(ctx), p.max_health do
            health = p.health || p.max_health
            amount = if share >= 1.0, do: max(health, 1), else: max(trunc(p.max_health * share), 1)
            {p, amount, health - amount > 0}
          end

        hurt = for {p, amount, _} <- paid, do: {:hurt, p.guid, amount, nil}
        alive = for {p, _, true} <- paid, do: p
        {thrown, _} = pushback(ctx, cfg, throw(cfg, spell, :finish), Context.reached(ctx, alive))
        boss = Context.args(ctx).encounter_id

        {[{:cancel_timer, :cycle_hold}, {:cancel_timer, :cycle_watch}, {:cancel_timer, :cycle_shielded}, {:cancel_timer, :cycle_armor}] ++
           release_all(s) ++ hurt ++ thrown ++ [{:signal, :map, "shield_failed", %{"boss" => boss}}, {:timer, :cycle_begin, cfg["retry_ms"] || 5000}],
         %{s | cycle: nil, fails: s.fails + 1, retry: variant, pending: true, holds: %{}}}
    end
  end

  @doc "The fight is over (wipe or death): the state goes back, what holds the players ends."
  def reset(ctx) do
    s = Context.state(ctx)
    {[{:cancel_timer, :cycle_shielded}, {:cancel_timer, :cycle_armor}] ++ release_all(s), Map.merge(s, fresh())}
  end

  # The share of their maximum health a completed cast takes from each player: its Damage row's (parameterType 7: half,
  # for the three bosses' casts); after the fight's first failure the cycle's `after_fail_share` when it names one
  # (Invulnotron: 2.0, a kill: the group had its one failure; designed).
  defp fail_share(cfg, spell, fails) do
    cond do
      fails > 0 and is_number(cfg["after_fail_share"]) -> cfg["after_fail_share"] / 1
      share = SpellRows.max_health_share(spell) -> share
      true -> 1.0
    end
  end

  defp health_pct(ctx), do: (Context.owner(ctx) || %{})[:health_pct] || 100.0

  defp live_players(ctx), do: Enum.filter(Context.players(ctx), & &1.alive?)

  # Whom a throw and what holds a player take: not one in the Void (neither has a caster that would ask).
  defp reached_players(ctx), do: Context.reached(ctx, live_players(ctx))

  defp mechanic(ctx, mechanic, outcome) do
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: Context.args(ctx).name, mechanic: mechanic, outcome: outcome})
  end
end
