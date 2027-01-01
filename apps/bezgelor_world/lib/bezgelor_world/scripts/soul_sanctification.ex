defmodule BezgelorWorld.Scripts.SoulSanctification do
  @moduledoc """
  "Soul Sanctification" (challenge 977, Wilderrun, the Everpool Approach; GitHub #3988): "Purify Tainted Spirits before
  they reach the Everpool". No spirit was there to purify.

  From the client's tables:

    * The Purifier (Spell4 45867, aimed at one unit within 75 m) is the challenge's own ability. Its Proxy row, "Advance
      Challenge" (69764), takes the unit away after 0.3 s and is for the Tainted Torine Spirits (47180, 47234) alone:
      a Purified Torine Spirit (47235, 48045) is the wrong target ("That Torine was not tainted").
    * All four are for players whose challenge runs (Creature2 visibility prerequisite 19239), a condition the zone
      does not read by itself (`BezgelorWorld.Zone.VisibilityGates`): this script hides them from everybody else.
    * Spline2 14402, 14425 and 14426 come down to the Everpool from the north. Nothing else uses them, and the 168 places
      Jabbithole's users saw the spirits at (creatures 12556 and 12535 of https://datacube.nexus) lie along them.

  While a player near the pool runs the challenge, a spirit sets off every `every_ms/0` on the next of the three ways,
  each second one tainted, and is gone at the pool. Designed (docs/design/designed-values.md, "Soul Sanctification"): that
  pace, the order, and the walk of `speed/0`.
  """
  use BezgelorWorld.Script, map: [22]

  alias BezgelorWorld.Script.{Context, TimedHazard}

  @challenge 977
  # The challenge's marker (WorldLocation2 44030) and how far from it its players are looked for.
  @pool {2085.2, -740.8, -3185.5}
  @near 120.0
  @ways [14_402, 14_425, 14_426]
  # Tainted and purified in turn: four kinds on three ways, so each way has all of them.
  @spirits [47_180, 47_235, 47_234, 48_045]
  @speed 2.5
  @every_ms 4_000

  @doc "The client's splines the spirits walk."
  def ways, do: @ways

  @doc "The spirits in the order they set off."
  def spirits, do: @spirits

  @doc "A spirit's pace (m/s)."
  def speed, do: @speed

  @doc "Time between two spirits (ms)."
  def every_ms, do: @every_ms

  @doc "The points of a way that are walked: a spline's first and last node only shape its ends."
  def walked(way), do: way |> TimedHazard.lane() |> Enum.slice(1..-2//1)

  @impl true
  def on_load(_ctx), do: {[{:timer, :next, @every_ms}], %{next: 0, out: MapSet.new()}}

  @impl true
  def on_timer(:next, _data, ctx) do
    s = Context.state(ctx)
    near = for p <- Context.players(ctx), Context.distance(p.position, @pool) <= @near, do: p.guid
    {running, others} = Enum.split_with(near, &(Context.challenge(ctx, &1, @challenge) != nil))
    views = views(ctx, s.out, running, others)
    again = {:timer, :next, @every_ms}

    if running == [] do
      [again | views]
    else
      {spirit, actions} = set_off(s.next)
      hide = for guid <- others, do: {:hide_from, guid, {:spawned, spirit}}
      {[again | views] ++ actions ++ hide, %{s | next: s.next + 1, out: MapSet.put(s.out, spirit)}}
    end
  end

  def on_timer({:gone, spirit}, _data, ctx) do
    s = Context.state(ctx)
    {[{:despawn, {:spawned, spirit}}], %{s | out: MapSet.delete(s.out, spirit)}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp set_off(n) do
    spirit = {:spirit, n}
    way = Enum.at(@ways, rem(n, length(@ways)))
    points = walked(way)
    who = {:spawned, spirit}

    {spirit,
     [
       {:spawn, Enum.at(@spirits, rem(n, length(@spirits))), hd(points), %{tag: spirit, keep_height: true}},
       {:set_flags, who, %{passive: true}},
       {:follow_spline, who, way, @speed},
       {:timer, {:gone, spirit}, round(TimedHazard.length_of(points) / @speed * 1_000)}
     ]}
  end

  # Who began the challenge with spirits on their way sees them, whose challenge is over does not any more.
  defp views(ctx, out, running, others) do
    units = Enum.flat_map(out, &Context.spawned(ctx, &1))

    for(guid <- running, unit <- units, Context.hidden_from?(ctx, guid, unit), do: {:show_to, guid, unit}) ++
      for guid <- others, unit <- units, not Context.hidden_from?(ctx, guid, unit), do: {:hide_from, guid, unit}
  end
end
