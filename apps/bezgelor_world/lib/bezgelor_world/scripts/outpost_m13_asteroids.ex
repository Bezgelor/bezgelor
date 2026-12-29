defmodule BezgelorWorld.Scripts.OutpostM13Asteroids do
  @moduledoc """
  Outpost M-13's surface: asteroids keep falling near the group from the moment
  the Exit Panel sets it down (262 succeeded) until the event ends, as in
  retail (a community tester: "asteroids keep striking here, as on Farside").

  The client's own pieces: Creature2 30936 "W1319 - Asteroid - Hazard" is the
  unit the strike comes from, Spell4 34578 "W1319 - Asteroid - Hazard" the
  strike (3.3 s cast, a hit of 5.5 and one of 0.5, 2.5 s of control loss and a
  knock back). While a living player is on the surface (not in the mine: the
  hive lies north of z 290), one falls every 2 to 4 s on a random spot of the
  surface, aimed at no one (a community tester: "only chance, not on the
  player"): x -420 to -110, z -170 to 285, the area the surface's creatures
  stand in plus the landing place. The unit goes 6 s later. The timing and the
  area are ours (designed).

  None strike in the outpost hall between the barracks gate and the way down to
  the field (a community tester marked it on the client's map between two places
  measured in the client, -332.44/158.16 and -203.77/-28.08; the outline is read
  off that map within a few metres, the same as M13_OUTPOST_HALL in
  tools/research/expedition_definitions.py): a strike point in it is drawn again.
  """
  use BezgelorWorld.Script, map: 1319

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Expedition

  @event 108
  # "Go to the asteroid surface": the Exit Panel was used.
  @surface_objective 262

  @hazard 30_936
  @strike 34_578
  @world 1319
  # (the hive's faction: hostile to both factions, so the strike takes the group)
  @faction 245

  @every_ms {2_000, 4_000}
  @first_ms 3_000
  # The surface (x, z) the strikes fall on; the height is the terrain's.
  @area_x {-420.0, -110.0}
  @area_z {-170.0, 285.0}
  @floor_y -500.0
  @cast_after_ms 200
  @clear_after_ms 6_000
  # The mine (hive and queen) lies north of this line; no asteroids fall in it.
  @mine_z 290.0
  # The outpost hall (x, z): no strikes inside.
  @hall [
    {-184.2, 171.7},
    {-283.6, 173.5},
    {-341.1, 166.0},
    {-347.7, 82.8},
    {-330.7, 23.0},
    {-283.7, -29.6},
    {-217.0, -38.2},
    {-162.6, -23.1},
    {-153.5, 32.6},
    {-166.0, 142.3}
  ]
  @tries 12
  # A few strikes may be on the way at once: each has its own tag, used by turns.
  @slots [:asteroid_0, :asteroid_1, :asteroid_2, :asteroid_3]

  defp initial, do: %{active: false, next: 0}
  defp current(ctx), do: Context.state(ctx) || initial()

  @impl true
  def on_public_event_objective(@event, @surface_objective, :succeeded, _count, ctx) do
    s = current(ctx)
    if s.active, do: :ok, else: {[{:timer, :asteroid, @first_ms}], %{s | active: true}}
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, _result, ctx) do
    s = current(ctx)
    {[{:cancel_timer, :asteroid}] ++ for(tag <- @slots, do: {:despawn, {:spawned, tag}}), %{s | active: false}}
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  @impl true
  def on_timer(:asteroid, _data, ctx) do
    s = current(ctx)

    cond do
      not s.active ->
        :ok

      true ->
        next = [{:timer, :asteroid, between(@every_ms)}]

        with true <- Enum.any?(Context.players(ctx), &on_surface?/1),
             at when at != nil <- strike_point() do
          tag = Enum.at(@slots, rem(s.next, length(@slots)))

          {[
             {:despawn, {:spawned, tag}},
             {:spawn, @hazard, at,
              %{tag: tag, level: Expedition.creature_level(@world, ctx), faction: @faction}},
             {:timer, {:fall, tag}, @cast_after_ms},
             {:timer, {:clear, tag}, @clear_after_ms}
           ] ++ next, %{s | next: s.next + 1}}
        else
          _ -> next
        end
    end
  end

  def on_timer({:fall, tag}, _data, _ctx),
    do: [{:set_flags, {:spawned, tag}, %{passive: true}}, {:cast, {:spawned, tag}, @strike, :self}]

  def on_timer({:clear, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer(_name, _data, _ctx), do: :ok

  @doc false
  def on_surface?(%{alive?: true, position: {_x, _y, z}}), do: z < @mine_z
  def on_surface?(_player), do: false

  @doc false
  # A random point of the surface outside the hall, or nil when a few draws all land in it.
  def strike_point, do: Enum.find_value(1..@tries, fn _ -> anywhere() |> outside_hall() end)

  @doc false
  def area, do: {@area_x, @area_z}

  defp outside_hall(at), do: if(in_hall?(at), do: nil, else: at)

  @doc false
  # Ray casting in x/z: does the point lie inside the hall's outline?
  def in_hall?({x, _y, z}) do
    crossings =
      @hall
      |> Enum.zip(tl(@hall) ++ [hd(@hall)])
      |> Enum.count(fn {{x1, z1}, {x2, z2}} ->
        z1 > z != z2 > z and x < (x2 - x1) * (z - z1) / (z2 - z1) + x1
      end)

    rem(crossings, 2) == 1
  end

  defp anywhere do
    {x0, x1} = @area_x
    {z0, z1} = @area_z
    x = x0 + :rand.uniform() * (x1 - x0)
    z = z0 + :rand.uniform() * (z1 - z0)
    {x, BezgelorData.Terrain.height_at(1319, x, z) || @floor_y, z}
  end

  defp between({lo, hi}), do: lo + :rand.uniform(hi - lo + 1) - 1
end
