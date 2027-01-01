defmodule BezgelorWorld.Scripts.SettlerFirePits do
  @moduledoc """
  The Settlers' exhausted fire pits ("Generic Minfrastructure - Settler"): a Settler who uses one
  ("Setting Fire", its activate spell 1817) lights it. Production report 8 (bez-0v7c): "Set Fire"
  did nothing.

  The client data has the two halves but nothing joining them: the exhausted pits (Creature2
  34127 Gray Rock, 27391 Brown Rock; 62 captured, worlds 51, 22, 1061, 426), whose look plays
  only for a Settler (their animation prerequisite 2968, path Settler), and the lit "Fire Pit -
  Generic Minfrastructure - Settler - Cooking Fire" (27394), which no capture has, so retail
  swapped them server-side. The buff is the client's own Settler's Campfire buff, "Back in
  Action" (Spell4 32766: UnitPropertyModifier property 7 x1.03 for an hour), the one a Settler's
  campfire gives.

  Designed (docs/design/designed-values.md, Paths, "Settler fire pits"; a guess at the retail
  rules): only a Settler lights a pit; the lit pit replaces it for `burn_ms/0` (10 minutes) and
  then the exhausted pit comes back; while it burns, a player who comes within `reach/0` (10 m) gets
  "Back in Action" within `look_ms/0` (2 s), and again every `pulse_ms/0` (30 s) while near. The pulse used to
  be one for everybody, so who walked up to a burning pit got nothing for up to 30 s (#1496). Logs `[FirePit]`.
  """
  use BezgelorWorld.Script, map: [51, 22, 1061, 426]

  require Logger

  alias BezgelorWorld.Script.Context

  @settler 1
  @exhausted [34_127, 27_391]
  @lit 27_394
  @buff 32_766
  @burn_ms 600_000
  @pulse_ms 30_000
  @look_ms 2_000
  @reach 10.0
  # Simple (Creature2 CreationTypeEnum 10), as the captured pits are.
  @simple 10

  @doc "How long a lit pit burns (ms)."
  def burn_ms, do: @burn_ms
  @doc "How often the buff is given to a player who stays near a lit pit (ms)."
  def pulse_ms, do: @pulse_ms
  @doc "How often the script looks for players who came near a lit pit (ms)."
  def look_ms, do: @look_ms
  @doc "How near a lit pit a player gets the buff (m)."
  def reach, do: @reach

  @impl true
  # `next_buff`: player => when the buff is given to them again.
  def on_load(_ctx), do: {[], %{lit: %{}, next: 1, next_buff: %{}}}

  @impl true
  def on_activate(%{type: :player, path: @settler} = player, %{creature_id: id} = pit, _kind, ctx)
      when id in @exhausted do
    s = Context.state(ctx)
    n = s.next
    {yaw, _, _} = pit.rotation || {0.0, 0.0, 0.0}
    fire = %{creature_id: id, position: pit.position, yaw: yaw}

    Logger.info(
      "[FirePit] #{player.name} lights fire pit #{pit.guid} (#{id}) at #{inspect(pit.position)}"
    )

    {buffs, next_buff} = buffs([fire], s, ctx)

    actions =
      [
        {:despawn, pit.guid},
        {:spawn, @lit, pit.position, %{tag: {:fire_pit, n}, yaw: yaw, entity_type: @simple}},
        {:timer, {:out, n}, @burn_ms, fire}
      ] ++
        buffs ++
        if(s.lit == %{}, do: [{:timer, :pulse, @look_ms}], else: [])

    {actions, %{s | lit: Map.put(s.lit, n, fire), next: n + 1, next_buff: next_buff}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:out, n}, fire, ctx) do
    s = Context.state(ctx)

    actions = [
      {:despawn, {:spawned, {:fire_pit, n}}},
      {:spawn, fire.creature_id, fire.position, %{yaw: fire.yaw, entity_type: @simple}}
    ]

    {actions, %{s | lit: Map.delete(s.lit, n)}}
  end

  def on_timer(:pulse, _data, ctx) do
    s = Context.state(ctx)

    if s.lit == %{} do
      :ok
    else
      {buffs, next_buff} = buffs(Map.values(s.lit), s, ctx)
      {buffs ++ [{:timer, :pulse, @look_ms}], %{s | next_buff: next_buff}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # "Back in Action" for every living player near one of the lit pits who is due for it, and when each is due again.
  defp buffs(fires, s, ctx) do
    now = Context.now(ctx)
    waiting = Map.filter(s.next_buff, fn {_guid, at} -> at > now end)

    due =
      for %{alive?: true, position: at} = player <- Context.players(ctx),
          not is_map_key(waiting, player.guid),
          Enum.any?(fires, &(distance(&1.position, at) <= @reach)),
          do: player.guid

    {Enum.map(due, &{:apply_aura, &1, @buff}), Map.merge(waiting, Map.new(due, &{&1, now + @pulse_ms}))}
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp distance(_, _), do: :infinity
end
