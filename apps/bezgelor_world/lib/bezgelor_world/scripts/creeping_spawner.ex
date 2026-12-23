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

    * The spawner casts when a living player comes within `notice_range/0`, and again every `period_ms/0` (the
      spell's cooldown) while one is there and fewer than `most/0` of its crawlers live. It does nothing else: it
      still neither moves nor strikes.
    * The cast that ran to its end brings the crawlers that are missing. They attack the nearest player at once.
      They come out at the spell's distance where the ground there is known, level and in sight of the spawner, else
      close beside it (12 of the 59 stand in caves, whose floor no file holds).
    * They drop nothing (as any creature's adds) and give no experience, since they never end.
    * They go when the spawner dies, and when no player is within `let_go_range/0`.
  """
  use BezgelorWorld.Script, creature: [38_054, 58_674], range: 12.0

  alias BezgelorData.Terrain
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Sight

  @spell 45_121
  @crawler 46_330
  @notice_range 12.0
  @let_go_range 60.0
  @most 3
  @period_ms 18_000
  @pulse_ms 1_000
  # The spell's rows: each crawler's direction (degrees round from the spawner's facing) and how far (m).
  @directions [0, 45, 315]
  @near 15.0
  @far 25.0
  # Beside the spawner, and the most the ground may rise or fall to the spell's own spot.
  @beside 4.0
  @step 5.0

  @doc "How close a player comes to set a spawner off (m): the distance at which creatures notice one."
  def notice_range, do: @notice_range

  @doc "How far away every player is when its crawlers go (m)."
  def let_go_range, do: @let_go_range

  @doc "The most crawlers of one spawner at a time."
  def most, do: @most

  @doc "The least time between two casts (ms)."
  def period_ms, do: @period_ms

  @impl true
  def on_load(_ctx), do: {[], %{watching: false, ready_at: nil}}

  @impl true
  def on_enter_range(_player, ctx) do
    if Context.state(ctx).watching, do: :ok, else: watch(ctx)
  end

  @impl true
  def on_timer(:watch, _data, ctx), do: watch(ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_cast_completed(@spell, _hit, ctx) do
    missing = @most - length(crawlers(ctx))

    with %{alive?: true} = spawner <- Context.owner(ctx),
         [_ | _] = foes <- foes(ctx, spawner, @let_go_range) do
      spawns =
        for angle <- Enum.take(@directions, missing) do
          yaw = elem(spawner.rotation, 0) + angle * :math.pi() / 180

          {:spawn, @crawler, spot(ctx.world_id, spawner.position, yaw),
           tag: :crawlers,
           yaw: yaw,
           level: spawner.level,
           faction: spawner.faction,
           experience: false}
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

      casts?(ctx, spawner, state) ->
        {[{:cast, :self, @spell, :self}, {:timer, :watch, @pulse_ms}],
         %{state | watching: true, ready_at: Context.now(ctx) + @period_ms}}

      true ->
        {[{:timer, :watch, @pulse_ms}], %{state | watching: true}}
    end
  end

  defp casts?(ctx, spawner, state) do
    spawner.alive? and (state.ready_at == nil or Context.now(ctx) >= state.ready_at) and
      length(crawlers(ctx)) < @most and foes(ctx, spawner, @notice_range) != []
  end

  defp foes(ctx, spawner, range) do
    for p <- Context.players_in_range(ctx, spawner.position, range), not p.arriving?, do: p.guid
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
