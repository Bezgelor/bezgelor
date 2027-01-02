defmodule BezgelorWorld.Scripts.InitializationCoreY83.Fight do
  @moduledoc """
  Small helpers the Initialization Core Y-83's modules share: the F12 mechanic event, positions on a ring,
  hit tests against the client's own telegraph rows (`TelegraphDamage`, through `BezgelorCore.Telegraph`, so
  the script's areas are the ones the client draws), a lethal hit and a hazard unit (a unit spawned on a
  position that casts a spell on itself, because a spell's telegraph is placed where its caster stands).
  """

  alias BezgelorCore.Telegraph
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

  @doc "`n` points on a ring of `radius` around `centre`, starting at angle `offset` (radians)."
  def ring({x, y, z}, n, radius, offset \\ 0.0) do
    for k <- 0..(n - 1) do
      a = offset + 2 * :math.pi() * k / n
      {x + radius * :math.cos(a), y, z + radius * :math.sin(a)}
    end
  end

  @doc "The flat distance between two positions."
  def dist2d({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))

  @doc "A telegraph from a `TelegraphDamage` row id, placed at `position` facing `yaw` (radians, the client's convention)."
  def telegraph(row_id, position, yaw) do
    case BezgelorData.Store.get(:telegraph_damage, row_id) do
      {:ok, td} -> Telegraph.new(td, position, yaw, caster_is_player: false)
      _ -> nil
    end
  end

  @doc "Is a player (or any unit) at `position` inside the telegraph?"
  def inside?(nil, _position), do: false
  def inside?(%Telegraph{} = t, position), do: Telegraph.inside?(t, position, 1.0)

  @doc "Is `position` inside any of the telegraphs built from `row_ids` at `position0`, facing `yaw`?"
  def inside_any?(row_ids, position0, yaw, position),
    do: Enum.any?(row_ids, &inside?(telegraph(&1, position0, yaw), position))

  @doc "The yaw of a unit at `from` looking at `to` (the client's convention, `Telegraph.angle_to/2`)."
  def yaw_to(from, to), do: Telegraph.angle_to(from, to)

  @doc "A hit no player survives (a wipe)."
  def lethal(player), do: {:hurt, player.guid, max((player.max_health || 1) * 10, 1_000_000), nil}

  @doc "A hit of `pct` percent of the player's maximum health."
  def pct_hit(player, pct), do: {:hurt, player.guid, max(round((player.max_health || 1) * pct / 100), 1), nil}

  @doc """
  A hazard: a unit of `creature` spawned on `position` casts `spell` on itself, and goes `linger_ms` later (the
  `{:hazard, tag}` timer of the encounter runner, or the module's own, despawns it).
  """
  def hazard(tag, creature, position, spell, opts \\ []) do
    [
      {:spawn, creature, position, [tag: tag, count: 1, level: 50, faction: Keyword.get(opts, :faction, 1209), inherit_stats: true]},
      {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, {:spawned, tag}, false},
      {:cast, {:spawned, tag}, spell, {:spawned, tag}}
    ]
  end
end
