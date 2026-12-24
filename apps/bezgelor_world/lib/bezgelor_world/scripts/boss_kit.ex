defmodule BezgelorWorld.Scripts.BossKit do
  @moduledoc """
  What the world boss encounter modules share (Wave E, Level 2): damage a
  boss's script deals itself, and ground zones that outlast a cast.

  The spell pipeline hits through a cast's telegraphs once, when the spell
  executes. Some mechanics of the client's tables are longer than that: a
  field under a rock that hurts for 45 s (Kraggar), a laser line that burns for
  12 s (Metal Maw), a ring of fire at the edge of the arena (Scorchwing), a
  cloud of pollen (Dreamspore). The spell rows say how long, how wide and how
  hard (a `duration`, a TelegraphDamage shape, a Damage row's coefficient), but
  not the ticks the server ran. So a module keeps such a field as a **zone**
  in its state, and every `tick_ms` this module hurts the players standing in
  its shape (designed: the tick is the Spell4Effect's `tickTime` where the row
  has one, otherwise a guess).

  Damage is `power` x the boss's assault power (rating 35, for physical and
  tech; support power 36 for magic) x the school's damage-dealt multiplier
  (properties 141 physical, 142 tech, 143 magic: where the encounter's
  `damage_scale` lives) x GameFormula 1266, before the player's armor of that
  school, the same rule the damage calculator applies to a creature's Damage
  row, the difference of level included (`DamageCalculator.level_factor/2`); it has no variance and cannot crit
  (designed). A power may name the spell it stands for, `{spell4_id, power}`: an attack that keeps a share of the
  full damage (`Script.HeldHazards`, `limits`) is lowered here, as the damage
  calculator lowers a cast's.

  **Who a group-wide hit is for** (`group/2`): the players in the fight (`Context.in_fight/1`: whoever would have
  something of the kill) as far as the spell's own circle round the boss reaches (the client's Spell4AoeTargetConstraints), and
  whoever else is within 40 m of him. Nobody on a taxi in flight, who could do nothing about it, takes this or any
  other damage this module deals, and no zone's aura (`Context.on_foot/2`). An open world is
  one zone instance with every player of the continent in it, so `Context.players/1` is not the group there (it is in
  an instance, whose bosses do not use `group/2`). Whatever a world boss does to "everyone" or to a player picked at
  random goes through `group/2` or a range of its own.

  A zone is a map in the module's `zones` state:

      %{id: 1, kind: :laser, position: {x, y, z}, yaw: 0.0, shapes: [telegraph_damage_id],
        ends_at: ms, power: 1.5, school: 2, tick_ms: 2000, aura: nil | spell4_id, tag: atom | nil}

  `add_zone/3` makes one and starts its timer `{:zone, id}`; the module's
  `on_timer({:zone, id}, _, ctx)` calls `tick_zone/3`. `shapes` are
  TelegraphDamage ids placed with `BezgelorCore.Telegraph` (the offsets and
  rotations of the client's table), so any shape the telegraph code can hit-test
  works: circle, ring, cone, rectangle.
  """

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.LevelScaling
  alias BezgelorWorld.Script.{Context, HeldHazards}
  alias BezgelorWorld.Spell.{DamageCalculator, Unit}

  @physical 1
  @tech 2
  @magic 3

  # Assault power (physical, tech) and support power (magic): the creature's rating properties.
  @assault_rating 35
  @support_rating 36
  # How far from a world boss his group-wide hits reach a player who is not in the fight. Ours (designed): close to
  # him. The client's own circles, which hold for the players in the fight, are 200 m for King Crusher, Sting of the
  # Swarm and Rending Tremor, 150 m for Thunderclap and 40 m for Multiple Flash Freeze.
  @bystander_range 40.0
  # The circle for what has none of its own round the boss (the reach of Dreamspore's vegetable): the widest of the
  # client's.
  @widest_circle 200.0
  # Damage-dealt multipliers per school (the encounter's damage scale sets these).
  @dealt %{@physical => 141, @tech => 142, @magic => 143}

  @doc "Damage schools (the Damage row's damageType)."
  def physical, do: @physical
  def tech, do: @tech
  def magic, do: @magic

  # -- damage -------------------------------------------------------------------------

  @doc """
  `power` x the owner's assault power (support power for magic), before armor:
  the damage of a Damage row with that coefficient (see the moduledoc), or
  `{spell4_id, power}`.
  """
  def raw_damage(ctx, power, school \\ @physical) do
    with %{entity: entity} = creature <- ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      power = held_power(power, creature)

      props =
        BezgelorWorld.CreatureProperties.properties(entity.creature_id, entity.level || 50)
        |> Map.merge(Map.get(entity, :properties) || %{})

      scale =
        case Store.get_game_formula(1266) do
          {:ok, f} -> f.datafloat0
          _ -> 0.25
        end

      rating = if school == @magic, do: props[@support_rating], else: props[@assault_rating]
      trunc(power * rating * scale * (props[Map.fetch!(@dealt, school)] || 1.0))
    else
      _ -> 0
    end
  end

  defp held_power({spell4_id, power}, %{entity: entity} = creature) do
    held = HeldHazards.attacks(entity.creature_id, Unit.difficulty(creature)) || %{}
    power * Map.get(held, spell4_id, 1.0)
  end

  defp held_power(power, _creature), do: power

  @doc "The share of a hit the player's own armor leaves, for the school (the damage formula's mitigation)."
  def mitigated(ctx, player, raw, school \\ @physical) do
    case get_in(ctx.z.player_info, [player.guid, :properties]) do
      %{} = properties ->
        round(raw * (1 - DamageCalculator.mitigation(%{level: player.level || 50, properties: properties}, school)))

      _ ->
        raw
    end
  end

  # The boss's level against the one the player plays at.
  defp level_factor(ctx, player) do
    boss = ctx.z.zone_creatures.creatures[ctx.owner].entity.level || 50
    level = LevelScaling.effective_level(ctx.z.player_info[player.guid] || %{}) || player.level
    DamageCalculator.level_factor(%{type: :creature, level: boss}, %{type: :player, level: level})
  end

  @doc """
  `{:hurt, ...}` actions for each of `players` but those on a taxi in flight: `power` x assault power, by the difference of
  level, after each one's armor.
  """
  def hurt_list(ctx, players, power, school \\ @physical) do
    raw = raw_damage(ctx, power, school)

    for p <- Context.on_foot(ctx, players),
        raw > 0,
        do: {:hurt, p.guid, max(mitigated(ctx, p, round(raw * level_factor(ctx, p)), school), 1), :self}
  end

  @doc """
  Whom a world boss's group-wide hit is for (see the moduledoc): the live players in the fight inside the circle of
  `spell4_id` round him (without a spell, or for one without a circle, 200 m), and the others in it who are within
  40 m of him. A player on a taxi in flight is left out, in the fight or not. [] without a boss.
  """
  def group(ctx, spell4_id \\ nil), do: group_within(ctx, circle(spell4_id))

  @doc "`group/2` with a circle of `metres`: the range of a spell or a script instead of a spell's own circle."
  def group_within(ctx, metres) do
    case Context.owner(ctx) do
      %{position: position} ->
        fighting = MapSet.new(Context.in_fight(ctx))

        for p <- Context.on_foot(ctx, Context.players_in_range(ctx, position, metres)),
            MapSet.member?(fighting, p.guid) or
              Context.distance(p.position, position) <= @bystander_range,
            do: p

      _ ->
        []
    end
  end

  defp circle(nil), do: @widest_circle

  defp circle(spell4_id) do
    case Store.spell4_aoe_target_constraints(spell4_id) do
      %{maxRange: range} when is_number(range) and range > 0 -> range / 1
      _ -> @widest_circle
    end
  end

  @doc """
  The group in the circle of `spell4_id` (`group/2`) takes the hit, except those in `except` (unit ids): a raid-wide
  cast whose own spell already hit some of them (`on_cast_completed`'s `hit` list).
  """
  def hurt_all(ctx, spell4_id, power, school \\ @physical, except \\ []) do
    players = for p <- group(ctx, spell4_id), p.guid not in except, do: p
    hurt_list(ctx, players, power, school)
  end

  @doc """
  The unit a result aimed `spell` at (a player's view, or a creature's), or nil. A cast aimed at the boss's `:target` is
  aimed at whom he is fighting, a player or a pet (a Tier 8 Geist).
  """
  def aimed(result, spell, ctx) do
    target = result |> actions_of() |> Enum.find_value(fn {:cast, _, ^spell, t} -> t; _ -> nil end)
    guid = if is_list(target), do: List.first(target), else: target
    guid = if guid == :target, do: (Context.owner(ctx) || %{})[:target], else: guid
    if is_integer(guid), do: Context.unit(ctx, guid)
  end

  @doc "Every live player within `range` of `position` takes the hit."
  def hurt_at(ctx, position, range, power, school \\ @physical),
    do: hurt_list(ctx, Context.players_in_range(ctx, position, range), power, school)

  @doc "Every live player within `range` of the boss takes the hit."
  def hurt_around_owner(ctx, range, power, school \\ @physical) do
    case Context.owner(ctx) do
      %{position: position} -> hurt_at(ctx, position, range, power, school)
      _ -> []
    end
  end

  # -- shapes -------------------------------------------------------------------------

  @doc "TelegraphDamage rows by id (ids the client's tables do not have are left out)."
  def shapes(ids) do
    for id <- List.wrap(ids), {:ok, td} <- [Store.get(:telegraph_damage, id)], do: td
  end

  @doc """
  The live players inside any of the TelegraphDamage `shapes` placed at `position` facing `yaw`, but those on a taxi in
  flight; for a creature's script not those in the Void either, whom it does not reach (`Context.reached/2`).
  """
  def players_inside(ctx, shapes, position, yaw) do
    placed = for td <- shapes, do: Telegraph.new(td, position, yaw, caster_is_player: false)

    for p <- Context.reached(ctx, Context.on_foot(ctx, Context.players(ctx))),
        p.alive?,
        Enum.any?(placed, &Telegraph.inside?(&1, p.position, 1.0)),
        do: p
  end

  @doc "The yaw (radians) a unit view is facing."
  def yaw(%{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  def yaw(_), do: 0.0

  @doc """
  The point `x` to the side and `z` ahead of `position` as a unit facing `yaw` sees it:
  the TelegraphDamage offset convention (a telegraph with a z offset of 8 sits 8 m in front).
  """
  def offset({_, _, _} = position, yaw, x, z) do
    ahead = if z == 0, do: position, else: Telegraph.point_for_telegraph(position, yaw + :math.pi() / 2, z)
    {sx, sy, sz} = ahead
    if x == 0, do: {sx, sy, sz}, else: Telegraph.point_for_telegraph({sx, sy, sz}, yaw + :math.pi(), x)
  end

  @doc "The yaw that faces `from` toward `to` (the telegraph code's angle convention)."
  def yaw_toward(from, to), do: Telegraph.angle_to(from, to)

  # -- the event stream --------------------------------------------------------------

  @doc """
  A mechanic of the fight on the event stream (`encounter.mechanic`: the dashboards, the portal's event log
  and the telemetry that F12 derives from it); `nil` does nothing.
  """
  def mechanic(_boss, nil, _outcome), do: :ok

  def mechanic(boss, mechanic, outcome),
    do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: boss, mechanic: mechanic, outcome: outcome})

  # -- abilities the module triggers --------------------------------------------------

  @doc """
  Start the encounter's ability for `spell4_id` in `ms` (an ability with no `every_ms` of its
  own, whose first timer is an hour away in the data: it is cast when a module asks, as part of
  another ability's sequence). `nil` when the encounter has no such ability.
  """
  def trigger(ctx, spell4_id_or_name, ms) do
    key = if is_binary(spell4_id_or_name), do: :name, else: :spell4_id

    case Enum.find(Context.args(ctx).abilities, &(Map.get(&1, key) == spell4_id_or_name)) do
      nil -> nil
      ability -> {:timer, {:ability, ability.index}, ms}
    end
  end

  @doc "The actions of a hook's result (`actions` or `{actions, state}`)."
  def actions_of({actions, _state}) when is_list(actions), do: actions
  def actions_of(actions) when is_list(actions), do: actions
  def actions_of(_), do: []

  @doc "The positions of the creatures a result spawns (a hazard ability's units)."
  def spawn_positions(result) do
    for {:spawn, _creature, {_, _, _} = position, _opts} <- actions_of(result), do: position
  end

  @doc """
  For each unit a result spawns on a position (a hazard ability aimed at a player), a `{:strike, n}`
  timer `ms` later carrying that position: the module's `on_timer({:strike, _}, position, ctx)` then hurts
  whoever stands there. For hazard spells that deal no damage of their own (a telegraph and a Fluff row:
  Metal Maw Prime's missiles).
  """
  def strikes(result, ms),
    do: for(position <- spawn_positions(result), do: {:timer, {:strike, System.unique_integer([:positive])}, ms, position})

  @doc "Did this result cast `spell4_id`? (An ability that found the boss busy only asks to try again.)"
  def cast?(result, spell4_id),
    do: Enum.any?(actions_of(result), &match?({:cast, _, ^spell4_id, _}, &1))

  # -- zones --------------------------------------------------------------------------

  @doc """
  Add a zone to `state.zones` and start its timer. Returns `{state, id, actions}`.
  `spec` takes `kind`, `position`, `yaw`, `shapes` (TelegraphDamage ids), `ms` (how long
  it lasts), `delay_ms` (before it starts: the cast that draws it), `power` (or `{spell4_id, power}`; nil: no damage),
  `school`, `tick_ms`, `turn_every_ms` and `turn` (it turns by `turn` radians that often), `aura` (a Spell4 the boss casts on the players inside, at most once
  per `aura_every_ms` each: a DoT from the spell tables, so its damage is the spell's own)
  and `tag`.
  """
  def add_zone(state, spec, ctx) do
    id = Map.get(state, :next_zone, 1)
    now = Context.now(ctx)

    zone = %{
      id: id,
      kind: Map.get(spec, :kind, :zone),
      position: Map.fetch!(spec, :position),
      yaw: Map.get(spec, :yaw, 0.0),
      shapes: Map.fetch!(spec, :shapes),
      starts_at: now + Map.get(spec, :delay_ms, 0),
      ends_at: now + Map.get(spec, :delay_ms, 0) + Map.fetch!(spec, :ms),
      power: Map.get(spec, :power),
      school: Map.get(spec, :school, @physical),
      tick_ms: Map.get(spec, :tick_ms, 1_000),
      aura: Map.get(spec, :aura),
      aura_every_ms: Map.get(spec, :aura_every_ms, 0),
      turn_every_ms: Map.get(spec, :turn_every_ms),
      turn: Map.get(spec, :turn, 0.0),
      applied: %{},
      tag: Map.get(spec, :tag)
    }

    state =
      state
      |> Map.put(:next_zone, id + 1)
      |> Map.update(:zones, %{id => zone}, &Map.put(&1, id, zone))

    {state, id, [{:timer, {:zone, id}, Map.get(spec, :delay_ms, 0) + zone.tick_ms}]}
  end

  @doc """
  One tick of zone `id`: its players take the hit (and the aura), and the next tick is
  asked for, until the zone ends. Returns actions or `{actions, state}`.
  """
  def tick_zone(id, ctx, state) do
    case get_in(state, [:zones, id]) do
      nil ->
        :ok

      zone ->
        if Context.now(ctx) >= zone.ends_at do
          {gone(zone), %{state | zones: Map.delete(state.zones, id)}}
        else
          inside = players_inside(ctx, shapes(zone.shapes), zone.position, zone_yaw(zone, Context.now(ctx)))

          now = Context.now(ctx)
          hurt = if zone.power, do: hurt_list(ctx, inside, zone.power, zone.school), else: []

          # An aura (a DoT, a debuff) is cast on a player again once `aura_every_ms` has passed
          # since the last one, so that standing in the zone does not stack it.
          fresh =
            if zone.aura,
              do: Enum.filter(inside, fn p -> (last = Map.get(zone.applied, p.guid)) == nil or now - last >= zone.aura_every_ms end),
              else: []

          auras = for p <- fresh, do: {:apply_aura, p.guid, zone.aura, :self}
          applied = Enum.reduce(fresh, zone.applied, &Map.put(&2, &1.guid, now))
          state = put_in(state, [:zones, id], %{zone | applied: applied})
          {hurt ++ auras ++ [{:timer, {:zone, id}, zone.tick_ms}], state}
        end
    end
  end

  # A zone that turns (the Tri-Plasma Beam's three lines): `turn` radians every `turn_every_ms` from its start.
  defp zone_yaw(%{turn_every_ms: every, turn: turn, yaw: yaw, starts_at: starts}, now) when is_integer(every) and every > 0,
    do: yaw + turn * div(max(now - starts, 0), every)

  defp zone_yaw(%{yaw: yaw}, _now), do: yaw

  @doc """
  An encounter's end (a wipe, a kill): the module's own clean-up actions go **before** the generic runner's,
  because a wipe can despawn the boss (`despawn_on_reset`) and a despawned boss's script can no longer reach what
  it spawned. `result` is what the runner's hook returned; `reset` rewrites the state it left.
  """
  def cleanup_first(result, cleanup, ctx, reset) do
    {actions, state} =
      case result do
        {a, st} when is_list(a) -> {a, st}
        a when is_list(a) -> {a, Context.state(ctx)}
        _ -> {[], Context.state(ctx)}
      end

    {cleanup ++ actions, reset.(state)}
  end

  @doc "Remove every zone (the fight ended): the actions that clean up and the emptied state."
  def clear_zones(state) do
    zones = Map.get(state, :zones, %{})
    actions = zones |> Map.values() |> Enum.flat_map(&gone/1)
    {actions, %{state | zones: %{}}}
  end

  defp gone(%{tag: nil}), do: []
  defp gone(%{tag: tag}), do: [{:despawn, {:spawned, tag}}]
end
