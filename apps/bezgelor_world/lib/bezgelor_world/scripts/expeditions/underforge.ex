defmodule BezgelorWorld.Scripts.Expeditions.Underforge do
  @moduledoc """
  Kel Voreth Underforge (housing expedition, world 1892, public event 319): break the Osun's forge, and get out before the lava comes.

  ## The run

    1. **Four Steelshapers** (objective 1171) and **four Living Fire Essences** (1584), open from the start and in any order. The
       essences lie hidden, others than the last time, one in each part of the caves; a player takes one by walking into it.
    2. **Karg's Forge** (1615): Karg the Overseer is there once the essences are together, and dies (1445).
    3. **Three Explosive Barrels** (1616) within 45 s; when the time runs out they are to be rigged again, all three.
    4. **The escape** (1585): the forge blows up and the way back burns. Whoever dies on it has not escaped ("without dying"), also when
       they stand up at the way in. The run is won when everybody who still can is out, or, as the time runs out, with those who are;
       with nobody left it is lost, as it is after 180 s.

  **The Warp Hammer** (Spell4 45093, the ability of objective 1587, a leap of up to 25 m that knocks down what it lands on) is on the
  tracker for the whole run. An Osun Power Amplifier charges it for 30 s (45217), and it hits harder.

  The order is that of the event's objectives; the places are players' sightings
  (`tools/research/housing_kel_voreth_underforge.py`, docs/research/2026-12-25-housing-expeditions.md). What burns when, and where the
  essences lie, is designed (docs/design/designed-values.md, "Housing expeditions").
  """
  use BezgelorWorld.Script, map: 1892

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Expeditions

  @world 1892
  @event 319

  @essences 1584
  @find_forge 1615
  @rig 1616
  @escape 1585
  @amplify 2294

  @karg 41_293
  @essence 45_889
  @amplifier 46_391
  @barrel 46_240
  @meteor_caster 46_118
  @rain_caster 46_117
  @geyser 45_956
  @forge_geyser 46_517
  # The geyser that Volcanic Hammer leaves.
  @hammer_geyser 50_681

  # The amplifier's charge (30 s): with it the Warp Hammer's second damage row applies.
  @charge 45_217
  # Fire Meteor (2.5 s, a circle of 10 m, a tenth of the health and a knockdown), Fire Rain (8.3 s, 10 m).
  @meteor 44_929
  @rain 44_873
  # "Hazard Scaled Lava" (45017) takes 7.5 % of the health every half second, from who stands in a geyser's lava. The
  # row is one its caster takes from itself, so the share is taken here.
  @lava_share 0.075
  @lava_reach 3.0

  @tick_ms 500
  # A caster strikes again after so many seconds, one caster after the other, while a player is this near.
  @meteor_every 7
  @rain_every 21
  @near 35.0
  # (the client's own time of the objective, and how long before its end those who are out win the run)
  @escape_s 180
  @last_call_s 5

  @doc "The expedition's public event."
  def public_event, do: @event

  @impl true
  def on_load(ctx) do
    {actions, s} = Expeditions.start(ctx, @event)

    {actions ++ [{:timer, :tick, @tick_ms}],
     Map.merge(s, %{
       ticks: 0,
       essences: %{},
       rigged: MapSet.new(),
       escape: nil,
       fallen: MapSet.new()
     })}
  end

  # A barrel is rigged once.
  def refuses_unit?(_player, unit, s), do: MapSet.member?(s.rigged, unit)

  # -- the event ----------------------------------------------------------------------

  @impl true
  def on_public_event_objective(@event, @essences, :active, 0, ctx) do
    s = Context.state(ctx)

    if s.essences != %{} do
      :ok
    else
      parts = Expeditions.config(@world)["essences"]["parts"]

      essences =
        for {part, n} <- Enum.with_index(parts, 1),
            into: %{},
            do: {n, part |> Enum.random() |> Expeditions.at()}

      {for(
         {n, at} <- essences,
         do: {:spawn, @essence, at, %{tag: {:essence, n}, entity_type: 10, keep_height: true}}
       ), %{s | essences: essences}}
    end
  end

  def on_public_event_objective(@event, @find_forge, :active, 0, _ctx) do
    %{"at" => at, "yaw" => yaw} = Expeditions.config(@world)["karg"]
    [{:spawn, @karg, Expeditions.at(at), %{tag: :karg, yaw: yaw * :math.pi() / 180}} | barrels()]
  end

  # The time ran out: all three again, and new ones, because a barrel is spent for the player who rigged it.
  def on_public_event_objective(@event, @rig, :retry, _count, ctx),
    do:
      {[{:despawn, {:spawned, :barrels}} | barrels()],
       %{Context.state(ctx) | rigged: MapSet.new()}}

  def on_public_event_objective(@event, @escape, :active, 0, ctx) do
    %{"meteors" => meteors, "rains" => rains, "geysers" => geysers, "forge" => forge} =
      Expeditions.config(@world)["escape"]

    s = Context.state(ctx)
    asleep = %{passive: true, invulnerable: true, stationary: true}

    spawns =
      for {creature, tag, places} <- [
            {@meteor_caster, :meteors, meteors},
            {@rain_caster, :rains, rains},
            {@geyser, :geysers, geysers},
            {@forge_geyser, :forge, [forge]}
          ],
          action <- [
            {:spawn, creature, Enum.map(places, &Expeditions.at/1), %{tag: tag}},
            {:set_flags, {:spawned, tag}, asleep}
          ],
          do: action

    {spawns, %{s | escape: 0}}
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    {actions, s} = Expeditions.finish(ctx, @world, @event, result)

    {for(tag <- [:meteors, :rains, :geysers], do: {:despawn, {:spawned, tag}}) ++ actions,
     %{s | escape: nil}}
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # -- what players use ------------------------------------------------------------------

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @amplifier}, _kind, _ctx),
    do: [{:apply_aura, player, @charge}, {:public_event, :advance, @event, @amplify, 1}]

  def on_activate(_player, %{creature_id: @barrel, guid: unit}, _kind, ctx) do
    s = Context.state(ctx)
    {[], %{s | rigged: MapSet.put(s.rigged, unit)}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Each has its own entry of the checklist.
  defp barrels do
    for {at, n} <- Enum.with_index(Expeditions.config(@world)["barrels"]["at"]),
        do:
          {:spawn, @barrel, Expeditions.at(at),
           %{tag: :barrels, entity_type: 20, quest_checklist_idx: n, keep_height: true}}
  end

  # -- timers -----------------------------------------------------------------------------

  @impl true
  def on_timer(:tick, _data, ctx) do
    s = Context.state(ctx)
    s = %{s | ticks: s.ticks + 1}

    {actions, s} =
      Enum.reduce([&essences/2, &lava/2, &escape/2], {[], s}, fn step, {actions, s} ->
        {more, s} = step.(ctx, s)
        {actions ++ more, s}
      end)

    {actions ++ [{:timer, :tick, @tick_ms}], s}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # An essence belongs to the first who walks into it.
  defp essences(_ctx, %{essences: essences} = s) when essences in [%{}, :all], do: {[], s}

  defp essences(ctx, s) do
    reach = Expeditions.config(@world)["essences"]["reach"]

    {taken, left} =
      Enum.split_with(s.essences, fn {_n, at} ->
        Expeditions.near?(Expeditions.alive(ctx), at, reach)
      end)

    {for(
       {n, _at} <- taken,
       action <- [
         {:despawn, {:spawned, {:essence, n}}},
         {:public_event, :advance, @event, @essences, 1}
       ],
       do: action
     ), %{s | essences: if(left == [], do: :all, else: Map.new(left))}}
  end

  # Whoever stands in the lava of a geyser burns: what the spell's row takes, each half second (this script's tick).
  defp lava(ctx, s) do
    pools = for id <- [@geyser, @hammer_geyser], c <- Context.creatures(ctx, id), do: c

    burns =
      for p <- if(pools == [], do: [], else: Expeditions.alive(ctx)),
          pool = Enum.find(pools, &(Context.distance(&1.position, p.position) <= @lava_reach)),
          do: {:hurt, p.guid, max(round(p.max_health * @lava_share), 1), pool.guid}

    {burns, s}
  end

  defp escape(_ctx, %{escape: nil} = s), do: {[], s}

  defp escape(ctx, s) do
    players = Context.players(ctx)

    s = %{
      s
      | escape: s.escape + 1,
        fallen: for(p <- players, not p.alive?, into: s.fallen, do: p.guid)
    }

    seconds = div(s.escape * @tick_ms, 1000)
    %{"way_out" => way_out, "reach" => reach} = Expeditions.config(@world)["escape"]

    {out, inside} =
      players
      |> Enum.reject(&MapSet.member?(s.fallen, &1.guid))
      |> Enum.split_with(&(Context.distance(&1.position, Expeditions.at(way_out)) <= reach))

    cond do
      players == [] ->
        {[], s}

      out == [] and inside == [] ->
        {[{:public_event, :fail, @event, @escape}], %{s | escape: nil}}

      out != [] and (inside == [] or seconds >= @escape_s - @last_call_s) ->
        {[{:public_event, :succeed, @event, @escape}], %{s | escape: nil}}

      rem(s.escape, div(1000, @tick_ms)) == 0 ->
        {burning(ctx, seconds), s}

      true ->
        {[], s}
    end
  end

  # Each caster in its own turn, and only where somebody is.
  defp burning(ctx, seconds) do
    for {tag, spell, every, apart} <- [
          {:meteors, @meteor, @meteor_every, 3},
          {:rains, @rain, @rain_every, 5}
        ],
        {guid, n} <- ctx |> Context.spawned(tag) |> Enum.with_index(),
        rem(seconds + n * apart, every) == 0,
        %{position: at} <- [Context.creature(ctx, guid)],
        Expeditions.near?(Expeditions.alive(ctx), at, @near),
        do: {:cast, guid, spell, :self}
  end

  @impl true
  def on_unit_death(%{type: :player}, _killer, ctx), do: Expeditions.player_died(ctx)
  def on_unit_death(_unit, _killer, _ctx), do: :ok
end
