defmodule BezgelorWorld.Scripts.Expeditions.TestLab do
  @moduledoc """
  Abandoned Eldan Test Lab (housing expedition, world 1894, public event 330 "A Test of Worth"): the Caretaker's tests.

  ## The run

    1. **The Caretaker** (objective 1707) sends the group onto the **Augmentation Platform** (2299), which gives everybody three
       powers in the action bar's place (Spell4 45858) until the turrets are done.
    2. **The powers**, one after the other: Golden Spear on a large Holoturret (2296), Heavenly Wind on three standard ones (2297),
       Wave of Light on nine micro ones (2298). Then **fifty Holoturrets** in 90 s (1696): they stand all over the room, and one is
       there again some seconds after it is destroyed. When the time runs out the count begins again.
    3. **The jumping room** (1234): round a pit and up to the Control Terminal, in three levels; the platforms of the second come and
       go. Who falls stands before the first platform again.
    4. **The Augmented Predecessors** (2303), three packs of two, and the **Augmented Gronyx** (1235), whose death ends the run.

  A door closes each of the two other rooms until its test begins.

  The order is that of the Caretaker's lines; the places are players' sightings and the client's own
  (`tools/research/housing_abandoned_eldan_test_lab.py`, docs/research/2026-12-25-housing-expeditions.md). Where the platforms hang and
  how the turrets stand together is designed (docs/design/designed-values.md, "Housing expeditions").
  """
  use BezgelorWorld.Script, map: 1894

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Expeditions

  @world 1894
  @event 330

  @stage 2299
  @large 2296
  @standard 2297
  @micro 2298
  @turrets 1696
  @terminal 1234
  @predecessors 2303
  @gronyx 1235

  # The Augmentation Platform's gift: the bar of the three powers and the Eldan's outfit, until it is taken off.
  @powers 45_858

  # The Caretaker's lines (CommunicatorMessages).
  @step_on 4697
  @attuned 5336
  @golden_spear 5337
  @heavenly_wind 5338
  @wave_of_light 5339
  @destroy_them 4698
  @disappointed 5044
  @to_the_jumps 3851
  @to_the_fight 3852
  @living_stone 5350
  @worthy 3853

  @tick_ms 500
  # Between two lines of his that follow each other: the first is on the screen for 6 to 8 s.
  @line_ms 6_000
  # From the terminal back to the first room.
  @back_ms 3_000

  @boss 38_851

  @doc "The expedition's public event."
  def public_event, do: @event

  @impl true
  def on_load(ctx) do
    {actions, s} = Expeditions.start(ctx, @event)
    doors = config("doors")

    closed =
      for name <- ~w(jumping_room third_room),
          %{"at" => at, "yaw" => yaw, "prop" => prop} = doors[name] do
        {:spawn, doors["creature"], Expeditions.at(at),
         %{
           door: true,
           tag: {:door, name},
           yaw: radians(yaw),
           active_prop_id: prop,
           keep_height: true
         }}
      end

    {actions ++ closed ++ [{:timer, :tick, @tick_ms}],
     Map.merge(s, %{on: nil, powers: false, field: [], jumps: nil, up: MapSet.new()})}
  end

  # -- the event ----------------------------------------------------------------------

  @impl true
  def on_public_event_objective(@event, objective, :active, 0, ctx) do
    {actions, s} = test(objective, Context.state(ctx))
    {actions, %{s | on: objective}}
  end

  # The time ran out: he is disappointed, and the count begins again.
  def on_public_event_objective(@event, @turrets, :retry, _count, ctx) do
    {actions, s} = field(Context.state(ctx))

    {[
       Expeditions.line(@disappointed),
       {:timer, {:line, @turrets, @destroy_them}, @line_ms},
       {:despawn, {:spawned, :field}} | actions
     ], s}
  end

  def on_public_event_objective(@event, @turrets, :succeeded, _count, ctx) do
    {[
       {:remove_aura, :players, @powers},
       {:despawn, {:spawned, :field}},
       Expeditions.line(@to_the_jumps),
       open("jumping_room")
     ], %{Context.state(ctx) | powers: false, field: [], jumps: 0}}
  end

  def on_public_event_objective(@event, @terminal, :succeeded, _count, _ctx),
    do: [Expeditions.line(@to_the_fight), {:timer, :back, @back_ms}, open("third_room")]

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # What a test begins with.
  defp test(@stage, s), do: {[Expeditions.line(@step_on)], s}

  defp test(@large, s),
    do:
      {[
         Expeditions.line(@attuned),
         {:timer, {:line, @large, @golden_spear}, @line_ms} | intro("large", 1, 0.0)
       ], %{s | powers: true}}

  defp test(@standard, s), do: {[Expeditions.line(@heavenly_wind) | intro("standard", 3, 2.2)], s}
  defp test(@micro, s), do: {[Expeditions.line(@wave_of_light) | intro("micro", 9, 3.0)], s}

  defp test(@turrets, s) do
    {actions, s} = field(s)
    {[Expeditions.line(@destroy_them) | actions], s}
  end

  defp test(@predecessors, s),
    do:
      {for(
         [creature, at, yaw] <- config("predecessors")["at"],
         do: {:spawn, creature, Expeditions.at(at), %{tag: :predecessors, yaw: radians(yaw)}}
       ), s}

  defp test(@gronyx, s) do
    %{"at" => at, "yaw" => yaw} = config("gronyx")

    {[
       Expeditions.line(@living_stone),
       {:spawn, @boss, Expeditions.at(at), %{tag: :gronyx, yaw: radians(yaw)}}
     ], s}
  end

  defp test(_objective, s), do: {[], s}

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    {actions, s} = Expeditions.finish(ctx, @world, @event, result)
    {if(result == :success, do: [Expeditions.line(@worthy) | actions], else: actions), s}
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # -- the turrets --------------------------------------------------------------------

  # They are targets: they never strike back, and there is nothing to be had from one.
  @target %{
    passive: true,
    stationary: true,
    never_fights: true,
    no_loot: true,
    no_experience: true
  }

  defp intro(kind, count, radius) do
    %{"intro" => at} = turrets = config("turrets")
    targets(turrets[kind], Expeditions.ring(Expeditions.at(at), radius, count), :intro)
  end

  defp targets(creature, places, tag),
    do: [{:spawn, creature, places, %{tag: tag}}, {:set_flags, {:spawned, tag}, @target}]

  # The field: groups of one kind at places drawn anew each time. The state keeps where each stands, for when it grows again.
  defp field(s) do
    %{"at" => at, "apart" => apart, "groups" => groups} = config("field")
    kinds = for g <- groups, _ <- 1..g["groups"], do: g
    places = Expeditions.draw(at, length(kinds), apart)

    field =
      for {g, place} <- Enum.zip(kinds, places),
          p <- Expeditions.ring(place, g["ring"], g["each"]),
          do: {g["creature"], p}

    {for(
       {creature, places} <- Enum.group_by(field, &elem(&1, 0), &elem(&1, 1)),
       action <- targets(creature, places, :field),
       do: action
     ), %{s | field: field}}
  end

  @impl true
  def on_unit_death(%{type: :player}, _killer, ctx), do: Expeditions.player_died(ctx)

  def on_unit_death(%{creature_id: creature, position: died}, _killer, ctx) do
    case for {^creature, at} <- Context.state(ctx).field, Context.distance(at, died) < 1.0, do: at do
      [at | _] -> [{:timer, {:regrow, creature, at}, config("field")["regrow_ms"]}]
      [] -> :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # -- timers -----------------------------------------------------------------------------

  @impl true
  def on_timer(:tick, _data, ctx) do
    s = Context.state(ctx)
    {jumps, s} = jumps(ctx, s)
    {powers(ctx, s) ++ jumps ++ [{:timer, :tick, @tick_ms}], s}
  end

  # The second of two lines, unless the test it is about is done with.
  def on_timer({:line, objective, line}, _data, ctx),
    do: if(Context.state(ctx).on == objective, do: [Expeditions.line(line)], else: :ok)

  # (a turret of a field that is gone, because the time ran out or the test is done with, does not grow again)
  def on_timer({:regrow, creature, at}, _data, ctx),
    do:
      if({creature, at} in Context.state(ctx).field,
        do: targets(creature, [at], :field),
        else: :ok
      )

  # Everybody who is in the jumping room comes back to its door, and the platforms are done with.
  def on_timer(:back, _data, ctx) do
    %{"beyond" => beyond, "done" => done} = config("fall")
    s = Context.state(ctx)

    {push(ctx, &(elem(&1, 2) > beyond), done) ++
       for(n <- s.up, do: {:despawn, {:spawned, {:platform, n}}}),
     %{s | jumps: nil, up: MapSet.new()}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Whoever is in the lab has the powers while they are asked for: also who comes in later, or stands up again.
  defp powers(_ctx, %{powers: false}), do: []

  defp powers(ctx, _s),
    do:
      for(
        p <- Expeditions.alive(ctx),
        not Context.has_aura?(ctx, p.guid, @powers),
        do: {:apply_aura, p.guid, @powers}
      )

  # The platforms that come and go, every other one half a turn later; and whoever fell stands before the first again.
  defp jumps(_ctx, %{jumps: nil} = s), do: {[], s}

  defp jumps(ctx, s) do
    %{"creature" => creature, "at" => places, "up_ms" => up, "away_ms" => away} =
      config("platforms")

    turn = up + away
    platforms = Enum.with_index(places)

    there =
      for {_, n} <- platforms,
          rem(s.jumps * @tick_ms + rem(n, 2) * div(turn, 2), turn) < up,
          into: MapSet.new(),
          do: n

    changes =
      for {at, n} <- platforms, MapSet.member?(there, n) != MapSet.member?(s.up, n) do
        if MapSet.member?(there, n),
          do:
            {:spawn, creature, Expeditions.at(at),
             %{tag: {:platform, n}, entity_type: 11, keep_height: true}},
          else: {:despawn, {:spawned, {:platform, n}}}
      end

    %{"below" => below, "beyond" => beyond, "back" => back} = config("fall")

    {changes ++ push(ctx, fn {_, y, z} -> y < below and z > beyond end, back),
     %{s | jumps: s.jumps + 1, up: there}}
  end

  defp push(ctx, who?, to),
    do:
      for(p <- Expeditions.alive(ctx), who?.(p.position), do: {:push, p.guid, Expeditions.at(to)})

  # -- small things ------------------------------------------------------------------------

  defp config(part), do: Expeditions.config(@world)[part]
  defp radians(degrees), do: degrees * :math.pi() / 180
  defp open(name), do: {:door, {:spawned, {:door, name}}, :open}
end
