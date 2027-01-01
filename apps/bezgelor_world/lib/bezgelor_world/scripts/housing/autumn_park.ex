defmodule BezgelorWorld.Scripts.Housing.AutumnPark do
  @moduledoc """
  The Autumn Park (HousingPlugItem 565, a 1x1 plot plug; GitHub #1020). A finished plug has a seat on each of its two
  benches (`BezgelorWorld.Housing.Plugs.prop_units/2`); this script brings the Autumn Park Jabbits and Rowsdowers.
  Research: `docs/research/2026-12-25-housing-party-plugs.md`.

  **From the client tables** (reference):

    * Using one of them is "Feed" (Spell4 87679), which makes it 1.2 times as large and stays on it, twice at the most.
    * "Feed - Stage 2" (87680) can only be cast at one that holds two of the first. It makes it 1.5 times as large, and
      0.9 s later it bursts and its feeder is thrown back.
    * Stage 2 has the Activate effect, so it is what the achievement "It's Only Wafer Thin" counts (7083 to 7086,
      text 764631: the animals that burst by the player's hand).

  **Designed** (docs/design/designed-values.md, "Autumn Park"): that whoever feeds an animal the second time goes on
  with stage 2 by itself, how many animals there are and where they stand, and that a new one comes `back_ms/0` after
  one burst. Logs `[Script] AutumnPark`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @plug 565
  @bench 75_583
  @jabbit 75_578
  @rowsdower 75_581
  @feed 87_679
  @burst 87_680
  @full 2
  # The Scale rows of the first spell: 1.2 for each on it.
  @growth 1.2
  # The spell's explosion plays 900 ms after its cast.
  @burst_ms 900
  @back_ms 30_000
  @look_ms 2_000
  # The aura of the feeding that was just cast is on the animal by then.
  @landed_ms 50

  # Which animals there are: Creature2 id, the place in the cell, the yaw.
  @animals %{
    1 => {@jabbit, {3.0, 0.0, 1.0}, 0.7},
    2 => {@jabbit, {-4.0, 0.0, 3.5}, -2.2},
    3 => {@jabbit, {-2.5, 0.0, -4.0}, 2.9},
    4 => {@rowsdower, {5.5, 0.0, -5.0}, 2.3},
    5 => {@rowsdower, {-7.0, 0.0, -1.5}, -1.6}
  }

  @doc "The animals: `%{number => {Creature2 id, place in the cell, yaw}}`."
  def animals, do: @animals

  @doc "The Spell4 ids of the two feedings."
  def spells, do: %{feed: @feed, burst: @burst}

  @doc "How long after an animal has burst another one comes (ms)."
  def back_ms, do: @back_ms

  @impl true
  def on_load(_ctx), do: {[{:timer, :look, 0}], %{parks: [], away: MapSet.new()}}

  @impl true
  def on_timer(:look, _data, ctx) do
    s = Context.state(ctx)
    parks = parks(ctx)
    guids = Enum.map(parks, & &1.guid)

    gone =
      for park <- s.parks -- guids,
          n <- Map.keys(@animals),
          a <- PlugUnits.despawn(ctx, {park, n}),
          do: a

    here =
      for park <- parks,
          {n, {creature_id, offset, yaw}} <- @animals,
          tag = {park.guid, n},
          Context.spawned(ctx, tag) == [] and tag not in s.away,
          action <- [
            {:spawn, creature_id, PlugUnits.place(park, @plug, :park_bench, offset),
             tag: tag, yaw: yaw, keep_height: true},
            {:set_flags, {:spawned, tag}, %{passive: true, stationary: true}}
          ],
          do: action

    {gone ++ here ++ [{:timer, :look, @look_ms}], %{s | parks: guids}}
  end

  # A feeding has landed: the animal's size for who comes into view later, and stage 2 once it is full.
  def on_timer({:fed, unit}, player, ctx) do
    case Context.stacks(ctx, unit, @feed) do
      0 -> :ok
      n when n < @full -> [{:keep_scale, unit, :math.pow(@growth, n)}]
      n -> [{:keep_scale, unit, :math.pow(@growth, n)}, {:player_cast, player, @burst, unit}]
    end
  end

  def on_timer({:burst, unit}, _data, ctx) do
    s = Context.state(ctx)

    case for(
           park <- s.parks,
           n <- Map.keys(@animals),
           unit in Context.spawned(ctx, {park, n}),
           do: {park, n}
         ) do
      [tag] ->
        {[{:despawn, unit}, {:timer, {:back, tag}, @back_ms}],
         %{s | away: MapSet.put(s.away, tag)}}

      [] ->
        :ok
    end
  end

  def on_timer({:back, tag}, _data, ctx) do
    s = Context.state(ctx)
    {[{:timer, :look, 0}], %{s | away: MapSet.delete(s.away, tag)}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_signal(:fed, %{player: player, unit: unit, spell: @feed}, _ctx),
    do: [{:timer, {:fed, unit}, @landed_ms, player}]

  def on_signal(:fed, %{player: player, unit: unit, spell: @burst}, _ctx),
    do: [{:log, :info, "#{player} burst #{unit}"}, {:timer, {:burst, unit}, @burst_ms}]

  def on_signal(_name, _data, _ctx), do: :ok

  # Each park by one of its two benches, the first of the cell's (the one at its higher z), the `:park_bench`.
  defp parks(ctx) do
    for {_plot, benches} <- ctx |> Context.creatures(@bench) |> Enum.group_by(& &1.plot),
        do: Enum.max_by(benches, &elem(&1.position, 2))
  end

  defmodule Feeding do
    @moduledoc "The two feedings of an Autumn Park animal, told to the park's script (`BezgelorWorld.Scripts.Housing.AutumnPark`)."
    use BezgelorWorld.Script, spell: [87_679, 87_680], name: "AutumnParkFeeding"

    @impl true
    def on_cast(player, spell4_id, units, _ctx),
      do:
        for(
          unit <- units,
          do: {:signal, :map, :fed, %{player: player, unit: unit, spell: spell4_id}}
        )
  end
end
