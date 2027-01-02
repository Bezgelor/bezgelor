defmodule BezgelorWorld.Scripts.CrimelordsOfWhitevale.Escort do
  @moduledoc """
  Brings the freed people of the Crimelords of Whitevale out of the hideouts: "Protect ... and escape the Meatlocker" of a Hostage
  Rescue (308, 320, 321), "Protect First Mate Barugh" and "Escape the Holding Cells" of Redmoon Rescue (292).

  Runs beside `.Event`, which plays the event's chain of steps. While the objectives of the variant's `escort` are open
  (`tools/research/crimelords_hideouts.py`), the freed person walks the client's own spline from their cell to the pad inside. At the
  pad the objectives are done and they go through it: the chain's next step has them outside. When they die the first objective has failed,
  and with it the event. The rules of the walk are `WayOut`'s.
  """
  use BezgelorWorld.Script, public_event: [292, 308, 320, 321]

  alias BezgelorData.Store
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.{AdventureChain, Expedition}
  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale, as: Adventure
  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale.WayOut

  @world 1323
  @look_ms 500
  # Ours: the pace of somebody who has sat in a cell, and how far apart the attackers of a wave come up.
  @speed 6.0
  @apart 2.5

  @impl true
  def on_load(_ctx), do: {[], nil}

  @impl true
  def on_signal(:begin, %{variant: variant}, ctx) do
    variants = get_in(Adventure.adventure(), ["events", to_string(ctx.owner), "variants"]) || []

    case Enum.at(variants, variant)["escort"] do
      nil -> :ok
      escort -> {[{:timer, :look, @look_ms}], %{escort: escort, walk: nil, done?: false}}
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer(:look, _data, ctx) do
    case state(ctx) do
      %{done?: false} = s -> look(s, ctx)
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The event is over: who came for the freed goes (`.Event` takes the others).
  @impl true
  def on_public_event_status(result, ctx) when result in [:success, :failure] do
    {[{:despawn, {:alive, {:spawned, :ambush}}}], state(ctx) && %{state(ctx) | done?: true}}
  end

  def on_public_event_status(_status, _ctx), do: :ok

  # -- the walk -----------------------------------------------------------------------------------------------------

  defp look(s, ctx) do
    person = person(s.escort, ctx)

    cond do
      AdventureChain.status(ctx, ctx.owner, hd(s.escort["objectives"])) != :active -> {again(), s}
      s.walk == nil and person == nil -> {again(), s}
      s.walk == nil -> set_off(s, person, ctx)
      true -> go_on(s, person, ctx)
    end
  end

  defp again, do: [{:timer, :look, @look_ms}]

  defp set_off(s, person, ctx) do
    gate = if gate = s.escort["gate"], do: [{:despawn, {:creature_id, gate}}], else: []
    walk = WayOut.new(WayOut.points([person.position | way(s.escort["spline"])]), s.escort["waves"])
    {actions, s} = go_on(%{s | walk: walk}, person, ctx)
    {gate ++ [{:set_flags, person.guid, %{passive: true}}] ++ actions, s}
  end

  defp way(spline_id) do
    for n <- Store.get_spline_nodes(spline_id), do: {n.position0, n.position1, n.position2}
  end

  defp go_on(s, person, ctx) do
    seen = %{
      person: person,
      players: for(p <- Context.players(ctx), p.alive?, do: p.position),
      foes: foes(s.escort, ctx)
    }

    {walk, orders} = WayOut.look(s.walk, seen)
    s = %{s | walk: walk}

    cond do
      :out in orders -> {for(o <- s.escort["objectives"], do: {:public_event, :advance, ctx.owner, o, 1}), %{s | done?: true}}
      :lost in orders -> {[{:public_event, :fail, ctx.owner, hd(s.escort["objectives"])}], %{s | done?: true}}
      true -> {Enum.flat_map(orders, &act(&1, person, ctx)) ++ again(), s}
    end
  end

  defp act({:walk, points}, person, _ctx), do: [{:move_path, person.guid, points, @speed}]
  defp act(:stand, person, _ctx), do: [{:stop, person.guid}]
  defp act({:go_for, foe}, person, _ctx), do: [{:move_to, foe, person.position}]
  defp act({:hurt, share}, person, _ctx), do: [{:set_health, person.guid, max(person.health - ceil(person.max_health * share), 0)}]

  defp act({:ambush, %{"at" => [x, y, z], "count" => count, "creature_id" => ids}}, _person, ctx) do
    id = ids[to_string(Expedition.difficulty(ctx))] || ids["normal"]
    level = Expedition.creature_level(@world, ctx)

    for i <- 1..count do
      turn = 2 * :math.pi() * i / count
      {:spawn, id, {x + @apart * :math.cos(turn), y, z + @apart * :math.sin(turn)}, %{tag: :ambush, level: level}}
    end
  end

  defp person(escort, ctx), do: escort["unit"] |> Enum.flat_map(&Context.living(ctx, &1)) |> List.first()

  # Who stops the walk: the waves, and the enemies of the step (the captors a group walked past, Bad Cop Skarn).
  defp foes(escort, ctx) do
    came = for guid <- Context.spawned(ctx, :ambush), unit = Context.creature(ctx, guid), unit.alive?, do: unit
    there = Enum.flat_map(escort["foes"], &Context.living(ctx, &1))

    for unit <- Enum.uniq_by(came ++ there, & &1.guid), do: %{guid: unit.guid, position: unit.position, busy?: unit.in_combat?}
  end
end
