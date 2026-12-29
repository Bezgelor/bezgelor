defmodule BezgelorWorld.Scripts.CreepingSpawner do
  @moduledoc """
  The Creeping Spawners of the Creeping Abyss (Creature2 38054, 42 captured spawns, and 58674, 17; Southern
  Grimvault): "the creeping spawners that continue to fill the Creeping Abyss with endless waves of their
  Strain-ridden progeny" ("Can't Turn Back Now" 7704 and 8030; GitHub #1420). They are drawn with a prop's model, a
  unit drawn so never fights (`BezgelorWorld.Zone.CreatureCombat`), and a creature casts only in a fight, so nothing
  ever came.

  Retail captures show them casting "Creeping Crawler Spawn" (Spell4 45121, 2 s) in combat. Its three SummonCreature
  rows each put one Creeping Crawler (46330) 15 to 25 m off, straight ahead and 45 degrees to either side. Each row
  has a caster prerequisite of a type no table names (47, one value per row), which reads as "this row's crawler is
  not there".

  What the server does, **designed** (docs/design/designed-values.md, "Combat: creatures"):

    * The spawner casts when it notices a player, by the rules any creature of its level starts a fight by
      (`Context.noticed/1`: within 12 m, 11 m for a player one to three levels above it, never one of four levels or
      more above; not a stealthed or dead one, nor one on a taxi), or when a player hits it; and again every
      `period_ms/0` (the 2 s of the cast, the spell's cooldown of 18 s, which runs from the end of the cast, and a
      second to spare: a cast asked for too early is refused, and the next would wait another period) while that holds
      and fewer than `most/0` of its crawlers live. It neither moves nor has an attack of its own.
    * The cast itself strikes, by the client's rows: at its end, players 10 to 25 m ahead of the spawner (a quarter
      circle) are knocked down for 1 s. The client draws that area on the ground from the start of the cast, 2 s
      before (TelegraphDamage 4287: `displayFlags` 0xE, no hidden flag). Its damage row reads a parameter we do not
      know (type 6), so it takes no health.
    * At most `most/0` crawler of a spawner lives at a time, though the spell has three rows: a player of the quest's
      level alone cannot stand up to three (an estimate, to be measured).
    * The cast that ran to its end brings the crawlers that are missing. They attack the player who set the spawner
      off, or a nearer member of that player's group who is fighting already; nobody else.
      They come out at the spell's distance where the ground there is known, level and in sight of the spawner, else
      close beside it (12 of the 59 stand in caves, whose floor no file holds).
    * Of two spawners side by side (two pairs stand 11 m apart) one at a time has crawlers out.
    * The crawlers never end, so killing one counts for nothing: no loot, no experience, no quest, challenge or
      achievement (`credit: false`). Creeping Crawlers of the map itself count as before.
    * They go when the spawner dies, and when no player is within `let_go_range/0`.
  """
  use BezgelorWorld.Script, creature: [38_054, 58_674], range: 12.0

  alias BezgelorData.Terrain
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Sight

  @spawners [38_054, 58_674]
  @spell 45_121
  @crawler 46_330
  @notice_range 12.0
  @let_go_range 60.0
  # Two spawners nearer than this take turns (the pairs stand 11 m apart, the next nearest two 38 m).
  @pair_range 15.0
  # One, so that a player alone can destroy a spawner (ours: a level 46 player in quest gear needs about 25 s for a
  # crawler and 45 to 65 s for the spawner; three at a time take a tenth of that player's health each second).
  @most 1
  @period_ms 21_000
  @pulse_ms 1_000
  # The spell's rows: each crawler's direction (degrees round from the spawner's facing) and how far (m).
  @directions [0, 45, 315]
  @near 15.0
  @far 25.0
  # Beside the spawner, and the most the ground may rise or fall to the spell's own spot.
  @beside 4.0
  @step 5.0

  @doc "How close a player of its level comes to set a spawner off (m): the distance at which creatures notice one."
  def notice_range, do: @notice_range

  @doc "How far away every player is when its crawlers go (m)."
  def let_go_range, do: @let_go_range

  @doc "The most crawlers of one spawner at a time."
  def most, do: @most

  @doc "The least time between two casts (ms)."
  def period_ms, do: @period_ms

  @impl true
  def on_load(_ctx), do: {[], %{watching: false, ready_at: nil, foe: nil, hit_by: nil}}

  @impl true
  def on_enter_range(_player, ctx) do
    if Context.state(ctx).watching, do: :ok, else: watch(ctx)
  end

  # Whoever hits it sets it off, as a creature fights back whatever the attacker's level.
  @impl true
  def on_damaged(attacker, _amount, ctx) do
    state = Context.state(ctx)

    if Context.player(ctx, attacker) do
      state = %{state | hit_by: {attacker, Context.now(ctx)}}

      if state.watching,
        do: {[], state},
        else: {[{:timer, :watch, @pulse_ms}], %{state | watching: true}}
    else
      :ok
    end
  end

  @impl true
  def on_timer(:watch, _data, ctx), do: watch(ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_cast_completed(@spell, _hit, ctx) do
    missing = @most - length(crawlers(ctx))

    with %{alive?: true} = spawner <- Context.owner(ctx),
         [_ | _] = foes <- foes(ctx, spawner),
         false <- partner_out?(ctx, spawner) do
      spawns =
        for angle <- Enum.take(@directions, missing) do
          yaw = elem(spawner.rotation, 0) + angle * :math.pi() / 180

          {:spawn, @crawler, spot(ctx.world_id, spawner.position, yaw),
           tag: :crawlers, yaw: yaw, level: spawner.level, faction: spawner.faction, credit: false}
        end

      spawns ++ [{:engage, {:alive, {:spawned, :crawlers}}, foes}]
    else
      _ -> :ok
    end
  end

  def on_cast_completed(_spell4_id, _hit, _ctx), do: :ok

  @impl true
  def on_death(_killer, _ctx), do: [{:despawn, {:alive, {:spawned, :crawlers}}}]

  # While players are about: a cast when one is due. (Also while the spawner is dead: it comes back to them.)
  defp watch(ctx) do
    state = Context.state(ctx)
    spawner = Context.owner(ctx)

    cond do
      spawner == nil or Context.players_in_range(ctx, spawner.position, @let_go_range) == [] ->
        {[{:despawn, {:alive, {:spawned, :crawlers}}}], %{state | watching: false}}

      foe = casts?(ctx, spawner, state) && (hit_by(ctx, spawner, state) || Context.noticed(ctx)) ->
        {[{:cast, :self, @spell, :self}, {:timer, :watch, @pulse_ms}],
         %{state | watching: true, foe: foe, ready_at: Context.now(ctx) + @period_ms}}

      true ->
        {[{:timer, :watch, @pulse_ms}], %{state | watching: true}}
    end
  end

  defp casts?(ctx, spawner, state) do
    spawner.alive? and (state.ready_at == nil or Context.now(ctx) >= state.ready_at) and
      length(crawlers(ctx)) < @most and not partner_out?(ctx, spawner)
  end

  # The player who hit it since its last cast was due, if still about.
  defp hit_by(ctx, spawner, %{hit_by: {guid, at}}) do
    if Context.now(ctx) - at <= @period_ms and
         Enum.any?(
           Context.players_in_range(ctx, spawner.position, @let_go_range),
           &(&1.guid == guid)
         ),
       do: guid
  end

  defp hit_by(_ctx, _spawner, _state), do: nil

  # Whom its crawlers may attack: the player who set it off, and those of that player's group who fight already.
  defp foes(ctx, spawner) do
    foe = Context.state(ctx).foe

    group =
      with %{character_id: id} when is_integer(id) <- Context.player(ctx, foe),
           do: Groups.members(id)

    for p <- Context.players_in_range(ctx, spawner.position, @let_go_range),
        not p.arriving?,
        p.guid == foe or
          (is_list(group) and p.character_id in group and Context.in_combat?(ctx, p.guid)),
        do: p.guid
  end

  # Is a spawner beside this one casting, or are crawlers of it alive?
  defp partner_out?(ctx, spawner) do
    near = Context.creatures_in_range(ctx, spawner.position, @let_go_range)

    Enum.any?(near, fn other ->
      other.creature_id in @spawners and other.guid != spawner.guid and
        Context.distance(other.position, spawner.position) <= @pair_range and
        (Context.casting?(ctx, other.guid) or
           Enum.any?(
             near,
             &(&1.creature_id == @crawler and &1.add_of == other.guid and &1.alive?)
           ))
    end)
  end

  defp crawlers(ctx) do
    for guid <- Context.spawned(ctx, :crawlers),
        %{alive?: true} <- [Context.creature(ctx, guid)],
        do: guid
  end

  @doc """
  Where a crawler comes out for a spawner at `from`, in the direction `yaw`: at the spell's distance where the ground
  is known, at most #{@step} m higher or lower than the spawner and in sight of it, else #{@beside} m beside it.
  """
  @spec spot(non_neg_integer(), {float(), float(), float()}, float()) ::
          {float(), float(), float()}
  def spot(world_id, {_, y, _} = from, yaw) do
    distances = [@near + (@far - @near) * :rand.uniform(), @near]

    if level?(ground(world_id, from), y, 3.0),
      do: Enum.find_value(distances, beside(from, yaw), &open_spot(world_id, from, yaw, &1)),
      else: beside(from, yaw)
  end

  defp open_spot(world_id, {_, y, _} = from, yaw, distance) do
    {x, _, z} = to = ahead(from, yaw, distance)
    height = ground(world_id, to)

    if level?(height, y, @step) and Sight.clear?(world_id, from, {x, height, z}),
      do: {x, height, z}
  end

  defp beside(from, yaw), do: ahead(from, yaw, @beside)

  # Forward is (-sin yaw, -cos yaw).
  defp ahead({x, y, z}, yaw, distance),
    do: {x - :math.sin(yaw) * distance, y / 1, z - :math.cos(yaw) * distance}

  defp ground(world_id, {x, _, z}), do: Terrain.height_at(world_id, x, z)

  defp level?(height, y, most), do: is_number(height) and abs(height - y) <= most
end
