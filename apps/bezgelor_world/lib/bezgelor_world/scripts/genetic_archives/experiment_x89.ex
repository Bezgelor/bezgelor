defmodule BezgelorWorld.Scripts.GeneticArchives.ExperimentX89 do
  @moduledoc """
  Experiment X-89 (Genetic Archives, objective 410; Creature2 49198), the
  encounter block in `genetic-archives.json` plus the hexagonal floor.
  Research: `docs/raids/genetic-archives.md` ("1. Experiment X-89").

  **The floor.** The arena is hexagonal platforms over water; the boss's
  abilities destroy them and a player standing where a platform was falls.
  The client data has no platform positions (open question 1 of the doc), so
  the floor is modelled here:

    * one platform is the footprint of Superheated Vapor Dispersion (47469:
      a 19.05 x 11 square and two 120-degree cones of radius 11 = a hexagon
      with circumradius 11, flat-to-flat 19.05; derived);
    * 61 of them (the centre and four rings) fill the radius-80 arena of
      objective 410 (guess; "Skywalker" counts 36 = "more than 35 lost", so
      there are more than 36);
    * a player whose position is on no standing platform for two floor checks
      in a row (1 s apart: the check reads no floor geometry, so one stride over
      a gap is allowed; designed) falls: killed.

  **What destroys platforms** (reference: the wiki and Origination guides):

    * Shattering Shockwave (47271, at the tank): the last platform its 85 m
      line touches (derived line: 12 wide, length 85);
    * Corruption Globule (47316 on a player other than the tank, 5 s): the
      platform under the player when it explodes;
    * Strain Bomb (47285, 10 s, every 4th on the tank; reference RaidCore): the
      platforms within 30 m of the carrier when it explodes (guess for "about
      10 hexes"); the carrier is immune to falling while it carries it ("jumps
      off and is launched back up") and is put back on the nearest platform;
      players within 50 m (its r50 telegraph, derived) take 40 % of their
      health (designed: 47286's damage has no telegraph to deliver it).

  Mighty Leap (58707) when its target is more than 30 m away (reference: "when
  the tank is far"; the distance is a guess). Losing more than 35 platforms
  fails "Skywalker" (2702); running out of floor is the soft enrage
  (reference).

  Script state for the simulator: `hexes` (standing platforms `%{id => {x, z}}`),
  `lost`, `globule` and `bomb` (`%{target, until}`).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @shockwave 47_271
  @globule 47_316
  @strain_bomb 47_285
  @strain_bomb_knock 47_286
  @mighty_leap 58_707

  # The hexagon (derived from 47469's footprint) and the grid (guess).
  @hex_radius 11.0
  @hex_spacing 19.05
  @rings 4
  @shockwave_length 85.0
  @shockwave_half_width 6.0
  @bomb_radius 30.0
  @bomb_blast 50.0
  @bomb_damage_pct 0.4
  @skywalker_max 35
  @arena_range 95.0
  @floor_check_ms 1_000
  @leap_range 30.0

  # Cadences (guess: no published timers).
  @globule_first 15_000
  # How fast the floor goes, with his Shockwave every 19 s (the data): about 410 s ("A limit of ours asks for 60,000 damage a second at
  # most", docs/design/designed-values.md). 15 s, 40 s and 12 s until 1.2.13.
  @globule_every 24_000
  @bomb_first 30_000
  @bomb_every 64_000
  @globule_ms 5_000
  @bomb_ms 10_000

  @doc "The 61 platform centres around `{x, _, z}`: `%{id => {x, z}}`."
  def hexes({ax, _ay, az}) do
    for q <- -@rings..@rings, r <- -@rings..@rings, abs(q + r) <= @rings, into: %{} do
      x = ax + @hex_radius * 1.5 * q
      z = az + @hex_spacing * (r + q / 2)
      {{q, r}, {x, z}}
    end
  end

  @doc "The standing platform under `position` (its id), or nil."
  def platform_at(hexes, {x, _y, z}) do
    case Enum.min_by(hexes, fn {_id, {hx, hz}} -> dist2(x, z, hx, hz) end, fn -> nil end) do
      {id, {hx, hz}} -> if dist2(x, z, hx, hz) <= @hex_radius * @hex_radius, do: id
      nil -> nil
    end
  end

  @doc "The platforms a Shattering Shockwave from `from` towards `to` touches, farthest last."
  def shockwave_line(hexes, {fx, _, fz}, {tx, _, tz}) do
    {dx, dz} = norm(tx - fx, tz - fz)

    hexes
    |> Enum.map(fn {id, {hx, hz}} ->
      along = (hx - fx) * dx + (hz - fz) * dz
      across = abs((hx - fx) * dz - (hz - fz) * dx)
      {id, along, across}
    end)
    |> Enum.filter(fn {_id, along, across} -> along >= 0 and along <= @shockwave_length and across <= @shockwave_half_width + @hex_radius / 2 end)
    |> Enum.sort_by(&elem(&1, 1))
    |> Enum.map(&elem(&1, 0))
  end

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      anchor = anchor(ctx)
      {[], Map.merge(state(ctx), floor_state(anchor))}
    end)
  end

  defp anchor(ctx) do
    case Context.owner(ctx) do
      %{spawn_position: {_, _, _} = p} -> p
      %{position: p} -> p
      _ -> {0.0, 0.0, 0.0}
    end
  end

  defp floor_state(anchor),
    do: %{anchor: anchor, hexes: hexes(anchor), lost: 0, globule: nil, bomb: nil, bombs: 0, falling: MapSet.new(), skywalker_failed: false}

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn _ctx ->
      [
        {:timer, :floor, @floor_check_ms},
        {:timer, :globule, @globule_first},
        {:timer, :strain_bomb, @bomb_first},
        {:timer, :leap_check, 2_000}
      ]
    end)
  end

  @impl true
  def on_timer(:floor, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      off =
        for p <- Context.players_in_range(ctx, s.anchor, @arena_range),
            not carrier?(s, p.guid),
            platform_at(s.hexes, p.position) == nil,
            do: p

      off_ids = MapSet.new(off, & &1.guid)
      falling = for p <- off, MapSet.member?(s.falling, p.guid), do: p

      falls =
        for p <- falling do
          Logger.info("[Script] Experiment X-89: #{p.name} fell (no platform under #{inspect(p.position)}, #{s.lost} lost)", zone_id: ctx.world_id)
          mechanic(ctx, "platform_fall", "player_fell")
          {:hurt, p.guid, max((p.max_health || 1) * 10, 1_000_000), nil}
        end

      {falls ++ [{:timer, :floor, @floor_check_ms}], %{s | falling: MapSet.difference(off_ids, MapSet.new(falling, & &1.guid))}}
    end
  end

  # Corruption Globule on a player other than the tank.
  def on_timer(:globule, _data, ctx) do
    s = state(ctx)

    case s.phase && Encounter.resolve_target(:random_other, ctx) do
      guid when is_integer(guid) ->
        {[{:cast, :self, @globule, guid}, {:timer, :globule, @globule_every}, {:timer, :globule_explode, @globule_ms}],
         %{s | globule: %{target: guid, until: now(ctx) + @globule_ms}}}

      _ ->
        if s.phase, do: [{:timer, :globule, @globule_every}], else: :ok
    end
  end

  # Strain Bomb: every 4th on the tank (reference: RaidCore).
  def on_timer(:strain_bomb, _data, ctx) do
    s = state(ctx)
    n = s.bombs + 1
    target = (rem(n, 4) == 0 && Context.tank(ctx)) || Encounter.resolve_target(:random_other, ctx)

    cond do
      s.phase == nil ->
        :ok

      is_integer(target) ->
        Logger.info("[Script] Experiment X-89: Strain Bomb ##{n}", zone_id: ctx.world_id)

        {[{:cast, :self, @strain_bomb, target}, {:timer, :strain_bomb, @bomb_every}, {:timer, :bomb_explode, @bomb_ms}],
         %{s | bomb: %{target: target, until: now(ctx) + @bomb_ms + 500}, bombs: n}}

      true ->
        [{:timer, :strain_bomb, @bomb_every}]
    end
  end

  def on_timer(:leap_check, _data, ctx) do
    s = state(ctx)

    with true <- s.phase != nil,
         %{target: t, position: bp} when is_integer(t) <- Context.owner(ctx),
         %{position: tp} <- Context.unit(ctx, t),
         true <- Context.distance(bp, tp) > @leap_range do
      Logger.info("[Script] Experiment X-89: Mighty Leap", zone_id: ctx.world_id)
      [{:cast, :self, @mighty_leap, t}, {:move_to, :self, tp, 40.0}, {:timer, :leap_check, 6_000}]
    else
      _ -> if s.phase, do: [{:timer, :leap_check, 2_000}], else: :ok
    end
  end

  # The debuffs run out (Corruption Globule 5 s, Strain Bomb 10 s: the spells'
  # cast/debuff times, derived): the explosions, timed here.
  def on_timer(:globule_explode, _data, ctx), do: globule_explode(ctx)
  def on_timer(:bomb_explode, _data, ctx), do: bomb_explode(ctx)

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_spell_hit(@shockwave, _hit, ctx) do
    s = state(ctx)

    # The line is the one his telegraph is drawn on: the way he faces, which he holds for the cast. His target may be
    # another by now.
    # (one platform per cast: the spell reports a hit per telegraph and proxy)
    with true <- s[:shockwave_at] == nil or now(ctx) - s.shockwave_at > 2_000,
         %{position: bp} = boss <- Context.owner(ctx),
         [_ | _] = line <- shockwave_line(s.hexes, bp, BossKit.offset(bp, BossKit.yaw(boss), 0, 1.0)) do
      {actions, s} = destroy(ctx, [List.last(line)], "shockwave")
      {actions, Map.put(s, :shockwave_at, now(ctx))}
    else
      _ -> :ok
    end
  end

  def on_spell_hit(_spell, _hit, _ctx), do: :ok

  defp globule_explode(ctx) do
    s = state(ctx)

    with %{target: guid} <- s.globule,
         %{position: p} <- Context.player(ctx, guid),
         id when id != nil <- platform_at(s.hexes, p) do
      {actions, s} = destroy(ctx, [id], "corruption_globule")
      {actions, %{s | globule: nil}}
    else
      _ -> {[], %{s | globule: nil}}
    end
  end

  defp bomb_explode(ctx) do
    s = state(ctx)

    with %{target: guid} <- s.bomb,
         %{position: {px, _, pz} = p} <- Context.player(ctx, guid) do
      doomed = for {id, {hx, hz}} <- s.hexes, dist2(px, pz, hx, hz) <= @bomb_radius * @bomb_radius, do: id
      {actions, s} = destroy(ctx, doomed, "strain_bomb")

      blast =
        for o <- Context.players_in_range(ctx, p, @bomb_blast), o.guid != guid,
            do: {:hurt, o.guid, round((o.max_health || 1) * @bomb_damage_pct), nil}

      back =
        case nearest(s.hexes, p) do
          {x, z} -> [{:push, guid, {x, elem(s.anchor, 1), z}}]
          nil -> []
        end

      {actions ++ [{:cast, :self, @strain_bomb_knock, guid}] ++ blast ++ back, %{s | bomb: nil}}
    else
      _ -> {[], %{s | bomb: nil}}
    end
  end

  defp carrier?(%{bomb: %{target: guid}}, guid), do: true
  defp carrier?(_s, _guid), do: false

  defp destroy(ctx, ids, cause) do
    s = state(ctx)
    ids = Enum.filter(ids, &Map.has_key?(s.hexes, &1))

    if ids == [] do
      {[], s}
    else
      lost = s.lost + length(ids)
      Logger.info("[Script] Experiment X-89: #{cause} destroyed #{length(ids)} platform(s), #{lost} lost", zone_id: ctx.world_id)
      mechanic(ctx, "platform_destroyed", cause)
      s = %{s | hexes: Map.drop(s.hexes, ids), lost: lost}

      if lost > @skywalker_max and not s.skywalker_failed do
        {[{:signal, :map, :challenge_failed, %{objective: 2702, why: "Skywalker: #{lost} platforms lost"}}], %{s | skywalker_failed: true}}
      else
        {[], s}
      end
    end
  end

  defp nearest(hexes, {x, _, z}) do
    case Enum.min_by(hexes, fn {_id, {hx, hz}} -> dist2(x, z, hx, hz) end, fn -> nil end) do
      {_id, c} -> c
      nil -> nil
    end
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[{:cancel_timer, :floor}, {:cancel_timer, :globule}, {:cancel_timer, :strain_bomb}, {:cancel_timer, :leap_check}],
       Map.merge(state(ctx), floor_state(state(ctx).anchor))}
    end)
  end

  defp mechanic(ctx, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Experiment X-89", mechanic: mechanic, outcome: outcome, world_id: ctx.world_id, instance_id: instance_id})
  end

  defp dist2(x1, z1, x2, z2), do: (x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2)

  defp norm(dx, dz) do
    d = :math.sqrt(dx * dx + dz * dz)
    if d < 0.001, do: {1.0, 0.0}, else: {dx / d, dz / d}
  end
end
