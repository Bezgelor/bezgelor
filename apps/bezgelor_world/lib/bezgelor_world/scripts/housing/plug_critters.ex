defmodule BezgelorWorld.Scripts.Housing.PlugCritters do
  @moduledoc """
  The animals of two 1x1 plot plugs (GitHub #1020): the Gnawing Jabbits (Creature2 37058) that eat the hedges of the Hedge
  Maze (HousingPlugItem 98), and the fish (40249) of the Zen Pond (290). A finished plug stands them
  (`BezgelorWorld.Housing.Plugs.prop_units/2`); this script lets them go from place to place, with a rest at each.
  Research: `docs/research/2026-12-25-housing-small-plugs.md`.

  **From the client tables** (reference): each Creature2 names its plug ("1x1 Hedge Maze", "1x1 Koi Pond"), and the
  achievement "Hedge Defender" (2424) counts the jabbits killed.

  **From the recorded places of the original game** (reference): 86 of the jabbits, in three parts of the maze and none on
  the Large Hedge Maze (99); nine of the fish, all where the pond is deep.

  **Designed** (docs/design/designed-values.md, "Hedge Maze" and "Zen Pond"): how many there are, their stops (the
  jabbits' by the recorded places and on ways clear of the hedges, the fish's the recorded places), their pace and their
  rests, that they never fight back, that another jabbit comes a minute after one is killed, and that a jabbit gives no
  loot and no experience, like the other units of a plot (its spawn says so, `BezgelorWorld.Housing.Plugs`). Logs
  `[Script] PlugCritters`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorData.Housing, as: Data
  alias BezgelorWorld.Script.Context

  @jabbit 37_058
  @fish 40_249
  @look_ms 1_000
  # How often a residence without an animal is looked at (ms).
  @idle_ms 2_000
  # How near a stop an animal is at it (m).
  @at_stop 0.6

  # `stops`: `{x, z}` from the middle of the plot. Of `:runs`, each animal has its own and goes from one stop to the next
  # or the one before; from a stop of a `:pool`, to any other.
  @critters %{
    @jabbit => %{
      stops:
        {:runs,
         [
           [{-10.5, -6.2}, {-9.8, -8.2}, {-5.4, -8.8}, {-5.0, -11.0}, {-6.2, -12.8}],
           [{6.4, -4.0}, {5.6, -2.6}, {6.4, 0.0}, {7.6, 1.6}, {6.0, 2.4}],
           [{-4.8, 15.2}, {-5.0, 13.0}, {-6.2, 10.8}, {-2.4, 9.0}, {0.8, 8.3}, {2.8, 11.0}]
         ]},
      speed: 2.5,
      rest_ms: 3_000..8_000
    },
    @fish => %{
      stops:
        {:pool,
         [
           {-4.0, 1.0},
           {-3.0, 0.0},
           {-2.0, -1.0},
           {-2.0, -3.0},
           {-4.0, 2.0},
           {-3.0, -4.0},
           {-1.0, 1.0},
           {-4.0, -4.0},
           {-3.0, 3.0}
         ]},
      speed: 0.8,
      rest_ms: 1_000..5_000
    }
  }

  @doc "The Gnawing Jabbit's Creature2 id."
  def jabbit, do: @jabbit

  @doc "The fish's Creature2 id."
  def fish, do: @fish

  @doc "The stops of `creature_id`: `{:runs, [[{x, z}]]}` or `{:pool, [{x, z}]}`, from the middle of the plot."
  @spec stops(pos_integer()) :: {:runs | :pool, list()}
  def stops(creature_id), do: @critters[creature_id].stops

  @doc """
  Where the animal `creature_id` at `{x, z}` may go from there: the stops before and after the one it is at (of a pool, any
  other), or, when it is at none, the nearest one.
  """
  @spec next_stops(pos_integer(), {number(), number()}) :: [{float(), float()}]
  def next_stops(creature_id, at) do
    {kind, stops} = stops(creature_id)

    {run, i, stop} =
      for(
        run <- if(kind == :pool, do: [stops], else: stops),
        {s, i} <- Enum.with_index(run),
        do: {run, i, s}
      )
      |> Enum.min_by(fn {_run, _i, stop} -> apart(stop, at) end)

    cond do
      apart(stop, at) > @at_stop -> [stop]
      kind == :pool -> List.delete_at(run, i)
      true -> for n <- [i - 1, i + 1], n >= 0, next = Enum.at(run, n), do: next
    end
  end

  defp apart({ax, az}, {bx, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  # `rests`: an animal => when it goes on.
  @impl true
  def on_load(_ctx), do: {[{:timer, :look, @look_ms}], %{rests: %{}}}

  @impl true
  def on_timer(:look, _data, ctx) do
    %{rests: rests} = Context.state(ctx)
    now = Context.now(ctx)

    critters =
      for id <- Map.keys(@critters),
          %{alive?: true, plot: plot} = c <- Context.creatures(ctx, id),
          plot != nil,
          do: c

    new = for c <- critters, not is_map_key(rests, c.guid), do: c
    going = for c <- critters, not c.in_combat?, Map.get(rests, c.guid, now + 1) <= now, do: c

    look = if(critters == [], do: @idle_ms, else: @look_ms)

    legs =
      for %{guid: guid, creature_id: id, position: {px, py, pz}, socket_id: socket} <- going,
          %{x_min: x0, z_min: z0, x_max: x1, z_max: z1} <- [Data.plot_socket(socket)] do
        {cx, cz} = {(x0 + x1) / 2, (z0 + z1) / 2}
        here = {px - cx, pz - cz}
        {x, z} = stop = Enum.random(next_stops(id, here))
        speed = @critters[id].speed
        {{:move_to, guid, {cx + x, py, cz + z}, speed}, round(apart(here, stop) / speed * 1_000)}
      end

    # (the rest begins at the stop, so an animal is not turned round on its way)
    ways = Map.new(legs, fn {{:move_to, guid, _to, _speed}, way_ms} -> {guid, way_ms} end)

    rested =
      Map.new(new ++ going, fn %{guid: guid, creature_id: id} ->
        {guid, now + Map.get(ways, guid, 0) + Enum.random(@critters[id].rest_ms)}
      end)

    {for(c <- new, do: {:set_flags, c.guid, %{passive: true}}) ++
       for(c <- new, do: {:auto_attack, c.guid, false}) ++
       Enum.map(legs, &elem(&1, 0)) ++ [{:timer, :look, look}],
     %{rests: rests |> Map.take(Enum.map(critters, & &1.guid)) |> Map.merge(rested)}}
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
