defmodule BezgelorWorld.Scripts.RedmoonTerror.Fight do
  @moduledoc """
  Small helpers the Redmoon Terror's encounter modules share: the F12 mechanic event, positions on a line and
  a ring, the challenge signals to the map script, a lethal hit and a hazard unit (a unit spawned on a position
  that casts a spell on itself, because a spell's telegraph is placed where its caster stands).
  """

  alias BezgelorWorld.Script.Context

  @doc "`encounter.mechanic` for the portal and the event stream."
  def mechanic(ctx, name, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)

    Bezgelor.Events.emit(:encounter_mechanic, %{
      character_id: nil,
      name: name,
      mechanic: mechanic,
      outcome: outcome,
      world_id: ctx.world_id,
      instance_id: instance_id
    })
  end

  @doc "A point `f` (0..1) of the way from `a` to `b`."
  def lerp({x1, y1, z1}, {x2, y2, z2}, f), do: {x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, z1 + (z2 - z1) * f}

  @doc "`n` points on a ring of `radius` around `centre`, starting at angle `offset` (radians)."
  def ring({x, y, z}, n, radius, offset \\ 0.0) do
    for k <- 0..(n - 1) do
      a = offset + 2 * :math.pi() * k / n
      {x + radius * :math.cos(a), y, z + radius * :math.sin(a)}
    end
  end

  @doc "The flat distance between two positions."
  def dist2d({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))

  @doc "The event objective of a boss's challenge or meter, from the data (the scripts keep no objective id in code)."
  def objective(boss, key), do: BezgelorWorld.Scripts.RedmoonTerror.objective(boss, key)

  @doc "A challenge of the map script is lost."
  def fail(objective, why), do: {:signal, :map, :challenge_failed, %{objective: objective, why: why}}

  @doc "A challenge of the map script is earned (it still needs the kill)."
  def earn(objective), do: {:signal, :map, :challenge_earned, %{objective: objective}}

  @doc "A hit no player survives (a wipe, a fall into space)."
  def lethal(player), do: {:hurt, player.guid, max((player.max_health || 1) * 10, 1_000_000), nil}

  @doc """
  A hazard: a unit of `creature` spawned on `position` casts `spell` on itself, and goes `linger_ms` later (the
  encounter runner's `{:hazard, tag}` timer despawns it).
  """
  def hazard(tag, creature, position, spell, linger_ms, opts \\ []) do
    [
      {:spawn, creature, position, [tag: tag, count: 1, level: 50, faction: Keyword.get(opts, :faction, 1209), inherit_stats: true]},
      {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, {:spawned, tag}, false},
      {:cast, {:spawned, tag}, spell, {:spawned, tag}},
      {:timer, {:hazard, tag}, linger_ms}
    ]
  end
end
