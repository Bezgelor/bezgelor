defmodule BezgelorWorld.Scripts.ExplorerHiddenPaths do
  @moduledoc """
  The Hidden Paths of the Northern Wilds: an Explorer uses an Explorer-only object and a way of
  "Hidden Path" slabs (Creature2 12973, "Hidden Path - Northern Wilds - Explorer Mission
  Object") appears up a pillar or a cliff to a vista, for them alone, and crumbles after a while.
  The server places the slabs: none is in the captures, so without them the two vistas cannot be
  reached.

    * the "Unusual Rock" (12946, "Examining Unusual Rock", activation spell 55777 "Instant
      Activate + Set Busy (35 s)", Explorer only, prerequisite 2967) halfway up the pillar between
      the Coldburrow Cavern and Camp Icefury: a way from the rock to the vista of "Direct
      Survivors to Camp" (mission 35, WorldLocation2 8912), 26 m higher;
    * the two "Hidden Path" switches (12982, "Revealing Path") of "Sniper Support" (mission 36)
      at Camp Icefury: the lower one makes a way up to the upper one, the upper one a way on to the
      vista (WorldLocation2 9286). "An interactive rock near its base that spawns a hidden path
      (keep climbing) and a second one further on" (a walkthrough of the zone's Explorer missions).

  Using the object again starts its way over; a player of another path gets nothing. Logs
  `[HiddenPath]`.

  The slabs are Platform units, as the client's row of them says: an ordinary unit carries no player, who fell through
  the way (#3384). A slab is a rock 17 by 10 units wide and 5 thick, so a straight line of them would close round the
  player and bury the foot of the way.

  **Guess** (docs/design/designed-values.md, "Explorer Hidden Paths"): the places of the slabs (`steps/1`) and the time
  they stand (`lifetime_ms/0`). Retail placed them and no capture saw a way open. The places were computed from the
  collision meshes of the slab and of the map: each slab is 2.2 units over the one before and reaches under the next,
  nothing hangs over the way, and none lies where the user of the object stands.
  """
  use BezgelorWorld.Script, map: [426]

  require Logger

  alias BezgelorWorld.Script.Context

  @slab 12_973
  @rock 12_946
  @switch 12_982
  @explorer 3

  @first_switch {4590.925, -713.1899, -5288.584}
  @second_switch {4643.363, -683.6536, -5299.523}
  # EntityType Platform: the client lets a player stand on it.
  @platform 11
  # How far the flat of a slab is over its origin (the model's collision mesh).
  @surface 5.25
  @lifetime_ms 60_000

  # Where each slab is walked on: from the rock to the vista on the pillar, from the lower switch to the shelf of the
  # upper one, and from there to the ground that leads to the vista.
  @rock_steps [
    {4452.0, -728.04, -5516.0},
    {4443.0, -725.84, -5516.0},
    {4437.0, -723.64, -5513.0},
    {4428.0, -721.44, -5513.0},
    {4423.0, -719.24, -5517.0},
    {4418.0, -717.04, -5521.0},
    {4423.0, -714.84, -5525.0},
    {4429.0, -712.64, -5522.0},
    {4437.0, -710.44, -5522.0},
    {4445.0, -708.24, -5522.0},
    {4451.0, -706.04, -5525.0},
    {4460.0, -703.84, -5525.0}
  ]

  @first_switch_steps [
    {4585.0, -710.83, -5300.0},
    {4585.0, -708.63, -5305.0},
    {4580.0, -706.43, -5309.0},
    {4586.0, -704.23, -5312.0},
    {4592.0, -702.03, -5309.0},
    {4601.0, -699.83, -5309.0},
    {4606.0, -697.63, -5313.0},
    {4611.0, -695.43, -5309.0},
    {4616.0, -693.23, -5305.0},
    {4611.0, -691.03, -5301.0},
    {4611.0, -688.83, -5296.0},
    {4619.0, -686.63, -5296.0},
    {4624.0, -684.43, -5300.0},
    {4624.0, -682.23, -5305.0},
    {4633.0, -680.03, -5305.0}
  ]

  @second_switch_steps [
    {4632.0, -681.67, -5297.0},
    {4632.0, -679.47, -5292.0},
    {4632.0, -677.27, -5287.0}
  ]

  @doc "Where the slabs of a way are walked on, from the object that opens it to the end."
  def steps(:rock), do: @rock_steps
  def steps(:first_switch), do: @first_switch_steps
  def steps(:second_switch), do: @second_switch_steps

  @doc "How far a slab's origin is under where it is walked on (units)."
  def surface, do: @surface

  @doc "How long a way stands after the last use of its object (ms)."
  def lifetime_ms, do: @lifetime_ms

  @impl true
  def on_load(_ctx), do: {[], %{ways: %{}, next: 1}}

  @impl true
  def on_activate(%{type: :player, guid: guid} = player, %{creature_id: id} = unit, _kind, ctx)
      when id in [@rock, @switch] do
    if Map.get(player, :path) == @explorer, do: reveal(guid, player, unit, ctx), else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # A player who comes later does not see the ways the others opened.
  @impl true
  def on_add_to_map(%{type: :player, guid: guid}, ctx) do
    for {{owner, _source}, %{tag: tag}} <- Context.state(ctx).ways,
        owner != guid,
        do: {:hide_from, guid, {:spawned, tag}}
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_timer({:crumble, key}, n, ctx) do
    s = Context.state(ctx)

    case s.ways[key] do
      %{n: ^n, tag: tag} -> {[{:despawn, {:spawned, tag}}], %{s | ways: Map.delete(s.ways, key)}}
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp reveal(guid, player, %{guid: source, creature_id: id, position: position}, ctx) do
    s = Context.state(ctx)
    key = {guid, source}
    tag = {:hidden_path, s.next}
    slabs = slabs(way(id, position))

    old =
      case s.ways[key] do
        %{tag: old} -> [{:despawn, {:spawned, old}}]
        nil -> []
      end

    others =
      for p <- Context.players(ctx), p.guid != guid, do: {:hide_from, p.guid, {:spawned, tag}}

    Logger.info(
      "[HiddenPath] #{Map.get(player, :name)} opens a way of #{length(slabs)} slabs from #{id}"
    )

    actions =
      old ++
        Enum.map(
          slabs,
          &{:spawn, @slab, &1, %{tag: tag, entity_type: @platform, keep_height: true, yaw: 0.0}}
        ) ++
        others ++ [{:timer, {:crumble, key}, @lifetime_ms, s.next}]

    {actions, %{s | ways: Map.put(s.ways, key, %{tag: tag, n: s.next}), next: s.next + 1}}
  end

  defp way(@rock, _position), do: :rock

  defp way(@switch, position) do
    if distance(position, @first_switch) <= distance(position, @second_switch),
      do: :first_switch,
      else: :second_switch
  end

  # The origins of a way's slabs.
  defp slabs(way), do: for({x, y, z} <- steps(way), do: {x, y - @surface, z})

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by) + (az - bz) * (az - bz))
end
