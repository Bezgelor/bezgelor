defmodule BezgelorWorld.EncounterSim.Bot do
  @moduledoc """
  An encounter-simulator bot's decision for one tick, as data (pure, unit
  tested): given the bot, a snapshot of the fight (`EncounterSim.snapshot/3`)
  and the encounter's strategy (`EncounterSim.Strategy`), what it does now:

    * `{:move, position}` - one step towards where it wants to be (players
      can't cast while moving, so a tick that moves doesn't cast);
    * `{:cast, spell4_base_id, target_guid}` - an ability.

  The role logic is deliberately simple, the way a competent pick-up group
  plays (designed, docs/design/designed-values.md "Encounter simulator"):

    1. **Dodge**: standing in a telegraph that will land (a hostile creature's
       pending cast), the bot steps out with probability `dodge` (rolled once
       per telegraph), unless the strategy wants it to stay.
    2. **Interrupt**: the target is casting a spell with a cast time and its
       interrupt armor isn't infinite: a bot with an interrupt ability ready
       uses it (tank and damage dealers; the healer keeps healing).
    3. **Position**: the strategy's spot for its role (tank in front, melee
       behind, ranged at range, or a mechanic's spot).
    4. **Act**: the healer casts the heal, and faces the ally, that reach the most
       missing health of the allies under 95% (`EncounterSim.Kit.heal_reach/1`:
       a heal's telegraph lies where the healer stands and looks); when a heal is
       ready and none reaches anybody hurt, it walks towards the most hurt ally;
       with nobody hurt it attacks. The others cast their damage abilities in
       turn at the strategy's target.
  """

  alias BezgelorCore.Telegraph

  @run_speed 7.0
  @heal_below 0.95
  @arrive 1.5
  # A telegraph is dodged only if its cast gives this long to react (designed).
  @react_ms 500
  # The zone counts a player whose body (hit radius 1 m) touches a telegraph as hit (Caster candidates); a bot judges
  # itself by the same radius and steps to a spot that clears the edge by 0.8 m (designed).
  @hit_radius 1.0
  @clear_radius 1.6
  # The healer looks at each of this many allies, the most hurt first, for the best way to face (designed).
  @faced 5

  @type bot :: %{
          guid: integer(),
          role: :tank | :healer | :dps,
          class: integer(),
          index: non_neg_integer(),
          kit: map(),
          range: float()
        }

  @doc "What `bot` does this tick (`dt_ms` since the last one). `rolls` maps `{guid, cast_id}` to a 0..1 roll."
  @spec decide(bot(), map(), module(), map()) :: [tuple()]
  def decide(bot, snap, strategy, opts) do
    me = snap.players[bot.guid]

    cond do
      me == nil or not me.alive? -> []
      engaged_wait?(bot, snap, opts) -> move_or_stay(me, strategy.start_position(bot, snap), opts)
      escape = dodge(bot, me, snap, strategy, opts) -> [{:move, step(me.position, escape, opts)}]
      cast = interrupt(bot, me, snap, strategy) -> [cast]
      true -> position_then_act(bot, me, snap, strategy, opts)
    end
  end

  # Damage dealers and the healer wait for the tank to engage (2 s, designed).
  defp engaged_wait?(%{role: :tank}, _snap, _opts), do: false

  defp engaged_wait?(_bot, snap, opts) do
    case snap.engaged_at do
      nil -> true
      at -> snap.now - at < Map.get(opts, :engage_delay_ms, 2_000)
    end
  end

  defp move_or_stay(_me, nil, _opts), do: []

  defp move_or_stay(me, target, opts) do
    if Telegraph.distance(me.position, target) > @arrive, do: [{:move, step(me.position, target, opts)}], else: []
  end

  # -- dodge ------------------------------------------------------------------------

  defp dodge(bot, me, snap, strategy, opts) do
    threats =
      for t <- snap.telegraphs,
          # Instant swings and casts leave no time to react.
          reactable?(t, snap, strategy),
          Telegraph.inside?(t.telegraph, me.position, @hit_radius),
          strategy.dodge?(bot, t, snap),
          roll(opts, bot.guid, t.cast_id) < dodge_chance(strategy, bot, t, snap, opts),
          do: t

    if threats != [], do: escape_point(me.position, snap.telegraphs, &safe_spot?(strategy, bot, &1, snap)), else: nil
  end

  # Optional strategy callbacks (a raid's lethal mechanics): `dodge_chance/3`
  # (nil: the run's `dodge`) and `safe_spot?/3` (where a bot may step: a floor).
  defp dodge_chance(strategy, bot, t, snap, opts) do
    chance = if function_exported?(strategy, :dodge_chance, 3), do: strategy.dodge_chance(bot, t, snap)
    chance || Map.get(opts, :dodge, 0.7)
  end

  defp safe_spot?(strategy, bot, position, snap),
    do: not function_exported?(strategy, :safe_spot?, 3) or strategy.safe_spot?(bot, position, snap)

  defp roll(opts, guid, cast_id) do
    seed = Map.get(opts, :seed, 1)
    :erlang.phash2({seed, guid, cast_id}, 10_000) / 10_000
  end

  # The nearest spot (4-16 m away, 8 directions) outside every pending telegraph.
  defp escape_point({x, y, z}, telegraphs, safe?) do
    candidates =
      for d <- [4.0, 5.0, 7.0, 10.0, 13.0, 16.0], k <- 0..7 do
        a = k * :math.pi() / 4
        {x + d * :math.cos(a), y, z + d * :math.sin(a)}
      end

    # (None: nowhere to go, e.g. a ring that will cover the room: interrupt it instead.)
    Enum.find(candidates, fn p -> safe?.(p) and not Enum.any?(telegraphs, &Telegraph.inside?(&1.telegraph, p, @clear_radius)) end)
  end

  # -- interrupt ----------------------------------------------------------------------

  defp interrupt(%{role: :healer}, _me, _snap, _strategy), do: nil

  defp interrupt(bot, me, snap, strategy) do
    with %{} = target <- strategy.interrupt_target(bot, snap),
         true <- target.interruptible?,
         [_ | _] = ready <- Enum.filter(bot.kit.interrupt, &ready?(me, bot, &1, snap.now)),
         true <- Telegraph.distance(me.position, target.position) <= bot.range + 4.0 do
      {:cast, hd(ready), target.guid}
    else
      _ -> nil
    end
  end

  # Cooldowns are kept by Spell4 id (the ability's tier-1 row).
  # (Monotonic time can be negative: no entry means ready.)
  defp ready?(me, bot, base, now) do
    case Map.get(me.cooldowns, Map.get(bot.kit.spell4, base, base)) do
      until when is_integer(until) -> until <= now
      _ -> true
    end
  end

  # -- position and act -------------------------------------------------------------

  # Its spot is a preference unless the strategy says the mechanic needs it
  # there: in reach of its target, it acts where it stands.
  defp position_then_act(bot, me, snap, strategy, opts) do
    spot = strategy.position(bot, snap)
    target = strategy.target(bot, snap)

    cond do
      spot == nil ->
        act(bot, me, snap, strategy, opts)

      Telegraph.distance(me.position, spot) <= @arrive ->
        act(bot, me, snap, strategy, opts)

      not strategy.must_position?(bot, snap) and
          (in_reach?(bot, me, target) or can_heal?(bot, me, snap)) ->
        act(bot, me, snap, strategy, opts)

      true ->
        next = step(me.position, spot, opts)

        # Don't walk back into a telegraph that is about to land (unless the strategy's mechanic is worse).
        if not through_telegraphs?(bot, snap, strategy) and danger?(next, snap, strategy) and not danger?(me.position, snap, strategy),
          do: act(bot, me, snap, strategy, opts),
          else: [{:move, next}]
    end
  end

  # Optional strategy callback `through_telegraphs?/2`: the bot walks on to its spot whatever is about to land
  # (a lethal mechanic elsewhere, Swabbie's saws).
  defp through_telegraphs?(bot, snap, strategy),
    do: function_exported?(strategy, :through_telegraphs?, 2) and strategy.through_telegraphs?(bot, snap)

  defp danger?(position, snap, strategy) do
    Enum.any?(snap.telegraphs, &(reactable?(&1, snap, strategy) and Telegraph.inside?(&1.telegraph, position, @hit_radius)))
  end

  # A telegraph the bot can step out of: its cast gives time to react, or (for a strategy that asks for it,
  # `dodge_channels?/1`) it is a channelled beam that stays on the ground for a while.
  defp reactable?(t, snap, strategy) do
    Map.get(t, :cast_time, 1_000) >= @react_ms or
      (Map.get(t, :channel_ms, 0) >= @react_ms and function_exported?(strategy, :dodge_channels?, 1) and strategy.dodge_channels?(snap))
  end

  # Within its range of the target (plus a big creature's body, 3 m).
  defp in_reach?(_bot, _me, nil), do: false
  defp in_reach?(bot, me, target), do: Telegraph.distance(me.position, target.position) <= bot.range + 3.0

  defp act(%{role: :healer} = bot, me, snap, strategy, opts) do
    case {hurt(snap), ready_heals(bot, me, snap)} do
      {[worst | _] = hurt, [_ | _] = heals} ->
        case best_heal(bot, me, hurt, heals, snap) do
          nil -> walk_to(bot, me, worst, snap, strategy, opts)
          {base, guid} -> [{:cast, base, guid}]
        end

      _ ->
        attack(bot, me, snap, strategy)
    end
  end

  defp act(bot, me, snap, strategy, _opts), do: attack(bot, me, snap, strategy)

  # -- healing ----------------------------------------------------------------------

  # The allies under 95%, the most hurt first.
  defp hurt(snap) do
    snap.players
    |> Map.values()
    |> Enum.filter(&(&1.alive? and missing(&1) > 1 - @heal_below))
    |> Enum.sort_by(&(-missing(&1)))
  end

  defp missing(player), do: 1 - player.health / max(player.max_health, 1)

  defp ready_heals(bot, me, snap), do: Enum.filter(bot.kit.heal, &ready?(me, bot, &1, snap.now))

  defp can_heal?(%{role: :healer} = bot, me, snap) do
    case {hurt(snap), ready_heals(bot, me, snap)} do
      {[_ | _] = hurt, [_ | _] = heals} -> best_heal(bot, me, hurt, heals, snap) != nil
      _ -> false
    end
  end

  defp can_heal?(_bot, _me, _snap), do: false

  # `{base, ally to face}`: the pair that reaches the most missing health; heals that reach the same take turns.
  # nil: none reaches anybody hurt.
  defp best_heal(bot, me, hurt, heals, snap) do
    options =
      for base <- heals,
          ally <- Enum.take(hurt, @faced),
          healed = reached(heal_reach(bot, base), me, ally, hurt),
          healed > 0,
          do: {healed, base, ally.guid}

    case options do
      [] ->
        nil

      _ ->
        most = options |> Enum.map(&elem(&1, 0)) |> Enum.max()
        best = options |> Enum.filter(&(elem(&1, 0) == most)) |> Enum.uniq_by(&elem(&1, 1))
        {_, base, guid} = Enum.at(best, rem(snap.tick + bot.index, length(best)))
        {base, guid}
    end
  end

  # (a kit that does not say: on the ally it is cast at, wherever it stands)
  defp heal_reach(bot, base) do
    kit = Map.get(bot.kit, :heal_reach, %{})
    Map.get(kit, base, %{rows: [], single?: true, self?: false, limit: nil})
  end

  # The missing health (each ally's as a share of its own maximum, summed) a heal reaches when the healer faces `ally`.
  defp reached(reach, me, ally, hurt) do
    yaw = Telegraph.angle_to(me.position, ally.position)
    telegraphs = Enum.map(reach.rows, &Telegraph.new(&1, me.position, yaw))

    inside? = fn %{position: at} ->
      telegraphs == [] or Enum.any?(telegraphs, &Telegraph.inside?(&1, at, @hit_radius))
    end

    if reach.single? do
      if inside?.(ally), do: missing(ally), else: 0
    else
      {own, others} = Enum.split_with(hurt, &(reach.self? and &1.guid == me.guid))
      others = Enum.filter(others, inside?)
      others = if reach.limit, do: Enum.take(others, reach.limit), else: others
      Enum.sum(Enum.map(own ++ others, &missing/1))
    end
  end

  # Towards an ally no ready heal reaches, unless the strategy holds the healer at its spot or the step is a bad one.
  defp walk_to(bot, me, ally, snap, strategy, opts) do
    next = step(me.position, ally.position, opts)

    if strategy.must_position?(bot, snap) or danger?(next, snap, strategy) or
         not safe_spot?(strategy, bot, next, snap),
       do: attack(bot, me, snap, strategy),
       else: [{:move, next}]
  end

  defp attack(bot, me, snap, strategy) do
    with %{guid: target} <- strategy.target(bot, snap),
         abilities = if(bot.kit.damage == [], do: bot.kit.all, else: bot.kit.damage),
         [_ | _] = ready <- Enum.filter(abilities, &ready?(me, bot, &1, snap.now)) do
      [{:cast, Enum.at(ready, rem(snap.tick + bot.index, length(ready))), target}]
    else
      _ -> []
    end
  end

  @doc "One run step (`@run_speed` m/s over the tick) from `from` towards `to`."
  def step({fx, fy, fz} = from, {tx, ty, tz} = to, opts) do
    dt = Map.get(opts, :tick_ms, 400) / 1000
    d = Telegraph.distance(from, to)
    max_step = @run_speed * dt

    if d <= max_step do
      to
    else
      f = max_step / d
      {fx + (tx - fx) * f, fy + (ty - fy) * f, fz + (tz - fz) * f}
    end
  end
end
