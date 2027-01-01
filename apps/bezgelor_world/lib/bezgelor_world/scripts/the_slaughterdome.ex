defmodule BezgelorWorld.Scripts.TheSlaughterdome do
  @moduledoc """
  The Slaughterdome (world 1535, `Map/PvPArena`): the map script of the client's
  first arena, in the shape of `BezgelorWorld.Scripts.WalatikiTemple` and after
  NexusForever's `TheSlaughterdomeMapScript` / `TheSlaughterdomeEventScript` /
  `TheSlaughterdomeSubEventScript` (public events 205 and 209; here also 210 and 211
  for the 3v3 and 5v5 games).

  What it does, in the order of a match:

    * **load**: the two PvP forcefield doors (Creature2 35296, which stands in for
      the capture's 35295 as well: the client would keep that one drawn shut) stand
      closed in front of the team starts, each bound to the forcefield prop of the
      client's map it stands on (`active_prop_id`), which the client keeps shut until
      the unit says open;
    * **initialized**: public event 205 ("Arena": the scoreboard, objectives 739 and
      740 "Defeat the Enemy Team") and the sub event of the game size (209 2v2, 210
      3v3, 211 5v5: "Prepare for Battle", then "Participate in the Arena") start;
    * **preparation** (30 s): nobody can hurt anybody, the doors are shut;
    * **in progress** (30 min): the doors open, the preparation objective is done and
      the fight objective is active. The respawn pool, the deaths and the winner are
      the zone's (`Zone.PvpHooks` with `Pvp.Deathmatch`): the script is told only
      the states;
    * **finish**: the winner's "Defeat the Enemy Team" objective is done and both
      events end (the scoreboard is shown); the doors open so the arena can be
      walked; the group finder announces the result and pays the rewards. A match that pays
      nobody (`Pvp.Rules.pays?/3`) counts for nothing: no objective is done and both events
      end as failed.

  The arena has no other mechanic in the client's tables: no power-ups, flags or
  control points (the older `Dominion/Exile Flag - PvP Object` rows of the world
  database are not placed in the capture). Spectator creatures (Creature2 35330 and
  its siblings) stood on the rim; they are decoration and not built (issue filed).
  """
  use BezgelorWorld.Script, map: 1535

  @event 205
  # PublicEventObjective "Defeat the Enemy Team": Red (team 6) 739, Blue (team 7) 740.
  @objective %{0 => 739, 1 => 740}
  # Sub events by team size, each with its "Prepare for Battle" and "Participate in the Arena" objectives.
  @sub %{
    2 => %{event: 209, prepare: 766, fight: 767},
    3 => %{event: 210, prepare: 768, fight: 769},
    5 => %{event: 211, prepare: 770, fight: 771}
  }

  @doc "The map's public events for a team size: the match and its sub event."
  def public_events(team_size), do: [@event, sub(team_size).event]

  # -- hooks -------------------------------------------------------------------------------

  @impl true
  def on_load(_ctx) do
    actions =
      for d <- doors() do
        {:spawn, d.creature_id, d.position,
         door: true, tag: :doors, yaw: d.yaw * :math.pi() / 180, active_prop_id: d.active_prop_id}
      end

    {actions, %{events?: false, done: false, result: nil}}
  end

  @impl true
  def on_pvp_match_state(:initialized, ctx) do
    {start, s} = ensure_events(state(ctx), ctx)
    {start, s}
  end

  def on_pvp_match_state(:preparation, ctx) do
    {start, s} = ensure_events(state(ctx), ctx)
    sub = sub(team_size(ctx))
    {start ++ [{:public_event, :activate, sub.event, {sub.prepare, 1}}], s}
  end

  def on_pvp_match_state(:in_progress, ctx) do
    {start, s} = ensure_events(state(ctx), ctx)
    sub = sub(team_size(ctx))

    actions =
      start ++
        [
          {:log, :info, "the forcefield doors open"},
          {:door, {:spawned, :doors}, :open},
          {:public_event, :advance, sub.event, {sub.prepare, 1}},
          {:public_event, :activate, sub.event, sub.fight}
        ]

    {actions, s}
  end

  # The time limit: the zone names the winner (more respawns and players left), not the script.
  def on_pvp_match_state(_state, _ctx), do: :ok

  @impl true
  def on_pvp_match_finish(winner, reason, ctx) do
    s = state(ctx)
    sub = sub(team_size(ctx))
    unpaid? = match?(%{pvp: %{unpaid: true}}, ctx.z)
    result = if winner == :draw or reason == :cancelled or unpaid?, do: :failure, else: :success

    won =
      if winner in [0, 1] and not unpaid?,
        do: [
          {:public_event, :activate, @event, {@objective[winner], 1}},
          {:public_event, :advance, @event, {@objective[winner], 1}}
        ],
        else: []

    actions =
      won ++
        [
          {:door, {:spawned, :doors}, :open},
          {:public_event, :complete, sub.event, result},
          {:public_event, :complete, @event, result}
        ]

    {actions, %{s | done: true, result: {winner, reason}}}
  end

  # -- helpers ---------------------------------------------------------------------------------

  # Both public events start once: with the match's first state, whichever the script hears first.
  defp ensure_events(%{events?: true} = s, _ctx), do: {[], s}

  defp ensure_events(s, ctx) do
    sub = sub(team_size(ctx))
    {[{:public_event, :start, @event}, {:public_event, :start, sub.event}], %{s | events?: true}}
  end

  # The game size of this match (2, 3 or 5); the zone's PvP state has it from the group finder.
  defp team_size(ctx) do
    case ctx.z do
      %{pvp: %{team_size: n}} when n in [2, 3, 5] -> n
      _ -> 2
    end
  end

  defp sub(team_size), do: Map.fetch!(@sub, team_size)

  # -- data --------------------------------------------------------------------------------------

  defp instance do
    case BezgelorData.Instances.get("the-slaughterdome") do
      %{"pvp" => _} = instance -> instance
      _ -> raise "the-slaughterdome instance data missing"
    end
  end

  defp doors do
    for d <- instance()["doors"] || [],
        do: %{
          creature_id: d["creature_id"],
          team: d["team"],
          position: List.to_tuple(d["position"]),
          yaw: (d["yaw"] || 0) / 1,
          active_prop_id: d["active_prop_id"]
        }
  end
end
