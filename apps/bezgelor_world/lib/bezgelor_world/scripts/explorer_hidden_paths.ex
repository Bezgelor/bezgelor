defmodule BezgelorWorld.Scripts.ExplorerHiddenPaths do
  @moduledoc """
  The Hidden Paths of the Northern Wilds and the leaves of the Everstar Grove: an Explorer uses an
  Explorer-only object and a way of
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
      (keep climbing) and a second one further on" (a walkthrough of the zone's Explorer missions);
    * "Growth Energy" (48741, "Revealing Path") at the foot of the lookout in Elderoot Refuge:
      thirteen leaves (48731, "Everstar Grove Leaf Platform", in the client's notes the Explorer
      platform of mission 1528) in a spiral up to the lookout of "SURVEILLANCE: Barkblight Nests"
      (WorldLocation2 21955), 28 m higher. The mission does not need them: its place is
      reached at the switch already.

  The leaves are Platform units, as their Creature2 row says: an ordinary unit carries no player. The slabs' row and the
  captured one at Camp Icefury say the same of them, but they go up as ordinary units still: a slab is a rock 17 by 10
  units wide whose top is 5.4 over its origin (the client's collision mesh), so the first ones of a way, placed as
  below, would close round the Explorer at the rock. They need another way first.

  Using the object again starts its way over; a player of another path gets nothing. Logs
  `[HiddenPath]`.

  **Guess** (docs/design/designed-values.md, "Explorer Hidden Paths"): the slabs stand on a
  straight line from the object to the next point, as many as keep each step within a jump
  (`max_rise/0` up, `max_run/0` across), never under the terrain; a slab's origin is
  `surface_offset/0` under where it is walked on (the slab is a rock about 4.3 m thick); the way
  lasts `lifetime_ms/1` (the rock is busy 35 s). Retail placed them and no capture saw them. Tuned
  in the game on a NexusForever server: fewer, higher steps were easier to climb.

  The leaves keep to the same steps, but wind up in the open space beside the lookout (`leaves/0`), a
  quarter turn a leaf: a straight line would go through the lookout's own floor. The place was
  computed from the client's props (nothing within 3 m of a leaf's middle) and not yet climbed in a
  client. The ground under some leaves is far below the floor at the switch, so the leaves do not go under a
  climber: while the Explorer is on them at the end of their time they stay, for three minutes in all at
  most (`longest_ms/0`). A climber who is on them even then falls up to 47 m and takes no harm: they get the
  client's "Generic Safe Fall (5s)" (Spell4 39551) as the leaves go, which shows as an aura.
  """
  use BezgelorWorld.Script, map: [426, 990]

  require Logger

  alias BezgelorWorld.Script.Context

  @slab 12_973
  @rock 12_946
  @switch 12_982
  @growth 48_741
  @leaf 48_731
  @explorer 3
  # EntityType Platform.
  @platform 11

  @rock_vista {4469.87, -701.59, -5516.24}
  @first_switch {4590.925, -713.1899, -5288.584}
  @second_switch {4643.363, -683.6536, -5299.523}
  @switch_vista {4614.0, -668.0, -5251.0}

  @max_rise 2.2
  @max_run 6.0
  @surface_offset -4.3

  # The spiral of leaves: its middle, the floor at the switch and the lookout's floor, and the
  # first leaf's angle (degrees). Each leaf is a quarter turn on and 6 m from the one before.
  @leaves 13
  @spiral {-390.5, -3650.0}
  @spiral_radius 4.243
  @spiral_start 260
  @spiral_turn -90
  @spiral_foot -903.53
  @spiral_top -875.43
  # A leaf (scale 1.2) is walked on about half a metre over its origin.
  @leaf_offset -0.5
  # The leaves wait for a climber: looked at this often once their time is up, and gone after the longest time.
  @look_again 2_000
  @longest 180_000
  # "Generic Safe Fall (5s)": FallingDamageMultiplier with no value, which exempts (`Zone.FallDamage`).
  @safe_fall 39_551
  # On the leaves: this close to the middle of one (a jump's middle is 3 m from both), from a little under where it
  # is walked on to the top of a jump.
  @on_leaf 3.5
  @under_leaf 1.0
  @over_leaf 4.0

  @doc "The highest step of a way (units)."
  def max_rise, do: @max_rise
  @doc "The longest step across (units)."
  def max_run, do: @max_run
  @doc "How far a slab's origin is under where it is walked on (units)."
  def surface_offset, do: @surface_offset

  @doc "How long the way of an object stays (ms)."
  def lifetime_ms(@rock), do: 40_000
  def lifetime_ms(@growth), do: 60_000
  def lifetime_ms(_switch), do: 45_000

  @doc "The longest the leaves stay under a climber (ms)."
  def longest_ms, do: @longest

  @impl true
  def on_load(_ctx), do: {[], %{ways: %{}, next: 1}}

  @impl true
  def on_activate(%{type: :player, guid: guid} = player, %{creature_id: id} = unit, _kind, ctx)
      when id in [@rock, @switch, @growth] do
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
      %{n: ^n, tag: tag} = way ->
        climbing? = climbing?(way, key, ctx)

        if climbing? and way.age < @longest do
          way = %{way | age: way.age + @look_again}

          {[{:timer, {:crumble, key}, @look_again, n}], %{s | ways: Map.put(s.ways, key, way)}}
        else
          {guid, _source} = key
          safe_fall = if climbing?, do: [{:apply_aura, guid, @safe_fall}], else: []

          {safe_fall ++ [{:despawn, {:spawned, tag}}], %{s | ways: Map.delete(s.ways, key)}}
        end

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp reveal(guid, player, %{guid: source, creature_id: id, position: position}, ctx) do
    s = Context.state(ctx)
    key = {guid, source}
    tag = {:hidden_path, s.next}
    {slab, slabs} = way(id, position, ctx.world_id)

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
        Enum.map(slabs, &{:spawn, slab, &1, Map.put(kind(slab), :tag, tag)}) ++
        others ++ [{:timer, {:crumble, key}, lifetime_ms(id), s.next}]

    way = %{tag: tag, n: s.next, source: id, age: lifetime_ms(id)}
    {actions, %{s | ways: Map.put(s.ways, key, way), next: s.next + 1}}
  end

  defp kind(@leaf), do: %{entity_type: @platform, keep_height: true}
  defp kind(@slab), do: %{}

  # Is the Explorer who opened the leaves on one of them, or in a jump between two?
  defp climbing?(%{source: @growth}, {guid, _source}, ctx) do
    case Context.player(ctx, guid) do
      %{position: position} -> Enum.any?(leaves(), &on_leaf?(position, &1))
      _ -> false
    end
  end

  defp climbing?(_way, _key, _ctx), do: false

  defp on_leaf?({px, py, pz}, {x, y, z}) do
    over = py - (y - @leaf_offset)

    over >= -@under_leaf and over <= @over_leaf and
      distance({px, 0.0, pz}, {x, 0.0, z}) <= @on_leaf
  end

  # What a way is made of, and where. The leaves hang in the air: sent at their own height, not set
  # down on the terrain 20 m under them.
  defp way(@growth, _position, _world_id), do: {@leaf, leaves()}

  defp way(id, position, world_id) do
    {from, to} = ends(id, position)
    {@slab, slabs(from, to, world_id)}
  end

  # The rock's way goes to its vista; the switch nearer the lower one goes to the upper one (ending
  # a little under it, so it can be used from the way), the other to the vista.
  defp ends(@rock, position), do: {position, @rock_vista}

  defp ends(@switch, position) do
    if distance(position, @first_switch) <= distance(position, @second_switch) do
      {x, y, z} = @second_switch
      {@first_switch, {x, y - 1.0, z}}
    else
      {@second_switch, @switch_vista}
    end
  end

  @doc """
  The leaves of the Everstar Grove, lowest first, as the positions of their origins: the first a step
  over the floor at the switch, the last level with the lookout's floor and 3 m from its edge.
  """
  def leaves do
    {cx, cz} = @spiral

    for i <- 1..@leaves do
      angle = (@spiral_start + @spiral_turn * (i - 1)) * :math.pi() / 180
      y = @spiral_foot + (@spiral_top - @spiral_foot) * i / @leaves

      {cx + @spiral_radius * :math.cos(angle), y + @leaf_offset,
       cz + @spiral_radius * :math.sin(angle)}
    end
  end

  @doc """
  The slabs of a way from `from` to `to` (the first one step after `from`, the last at `to`),
  as the positions of their origins.
  """
  def slabs({fx, fy, fz}, {tx, ty, tz}, world_id) do
    rise = abs(ty - fy)
    run = :math.sqrt((tx - fx) * (tx - fx) + (tz - fz) * (tz - fz))
    count = max(1, ceil(max(rise / @max_rise, run / @max_run)))

    for i <- 1..count do
      t = i / count
      {x, y, z} = {fx + (tx - fx) * t, fy + (ty - fy) * t, fz + (tz - fz) * t}

      # Never under the terrain where the map has some close under the line (a cliff climbs
      # faster than the way).
      y =
        case BezgelorData.Terrain.height_at(world_id, x, z) do
          h when is_number(h) and h + 0.3 > y and h - y < 12 -> h + 0.3
          _ -> y
        end

      {x, y + @surface_offset, z}
    end
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by) + (az - bz) * (az - bz))
end
