defmodule BezgelorWorld.Scripts.Expeditions.CreepyCave do
  @moduledoc """
  Creepy Cave (housing expedition, world 1895, public event 333): find what makes the cave creepy, with a flashlight.

  ## The run

    1. **Researcher Davon** (objective 1330) asks for the flashlight (1258): it puts the helmet on the player, lights the ground
       ahead for 150 s and shows a button that charges it again (Spell4 50156 with 41029 and 41048, the client's own). Each player
       takes one; the crate keeps it.
    2. **Five Mysterious Fissures** (1326) stand somewhere in the dark, others than the last time. A player with a light looks into
       one and something comes out of it, to be destroyed (1760): a **Dark Totem**, whose Cloud of Darkness heals the Shadow Peeps in
       it faster than anybody hurts them; a **Shadow Peep Nest**, which hatches more and blinds who looks at it; a **Devourer Trap**
       with a Devourer. Some packs lie hidden on the way. A Shadowling leaves a Shadow Bolt that goes after a player for a while.
    3. **The Shadow Dweller** (1259). At half his health he fills the cave with darkness, which hurts whoever is not in the light of
       Davon's Sciencebot: the group runs to it (2355), goes with it from one to the next of four Corruption Totems (2356) and
       destroys them. Then he can be hurt again. A group that dies in the darkness finds him whole, and the totems whole; once
       they are destroyed he has no more darkness.

  The order is that of Davon's lines and of a walkthrough of 2014; the places are players' sightings
  (`tools/research/housing_creepy_cave.py`, docs/research/2026-12-25-housing-expeditions.md). How many of each thing come and how
  often is designed (docs/design/designed-values.md, "Housing expeditions").
  """
  use BezgelorWorld.Script, map: 1895

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Expeditions

  @world 1895
  @event 333

  @investigate 1326
  @run_to_davon 2355
  @corruption 2356
  @kill_boss 1259

  @flashlight 38_732
  @fissure 48_252
  @dark_totem 48_241
  @nest 48_222
  @trap 48_301
  @corruption_totem 54_610
  @devourer 48_125
  # The Shadow Peeps of a totem and of a nest; the Shadow Krawl; the Shadowling and what it leaves.
  @peep 38_784
  @hatched_peep 38_785
  @krawl 38_783
  @shadowling 38_848
  @bolt 48_321
  @sciencebot 54_606
  @boss 38_798

  # The light on the ground ahead (150 s) and the helmet with its button.
  @light 41_029
  @helmet 41_048
  # Cast Cloud of Darkness, Blind Terror, Cast Radiant Sanctum and the Sanctum itself (a circle of 7 m, by which the darkness
  # knows whom to leave alone), Consuming Shadows (the aura on the boss).
  @cloud 63_312
  @blind 46_675
  @sanctum 60_936
  @radiant 60_923
  @sanctum_reach 7.0
  # Cloud of Darkness, what the totem's cast puts on the peeps round it: 35% of their health back every second, and the light
  # does not hurt them. It is theirs only as long as they stand in the cloud of a totem.
  @in_cloud 61_155
  @cloud_reach 15.0
  @darkness 60_962
  # Seek and destroy (a circle that is armed after 3 s and goes after 7) and its burst.
  @bolt_circle 46_743
  @bolt_burst 46_704

  @boss_at {19.5, 4.64, 86.5}

  # Davon's lines (CommunicatorMessages).
  @take_flashlight 4_748
  @flashlight_on 4_750
  @totem_line 4_751
  @light_out 4_753
  @cloud_line 4_804
  @done_line 4_806
  @run_line 5_407
  @bot_line 5_408
  @weakened_line 5_409

  @tick_ms 1_000
  # A fissure opens this long after it was looked into.
  @open_ms 1_000
  # More peeps come out of a nest and to a clouded totem this often, while fewer than so many are about.
  @hatch_ticks 12
  @cloud_ticks 20
  @peeps_most 6
  @blind_ticks 14
  @bolt_step_ms 500
  @bolt_armed 6
  @bolt_gone 14
  @bolt_reach 2.5
  @bolt_speed 4.0
  # The darkness is cast for 10 s: whoever is not with the bot by then is on their own.
  @darkness_falls_ms 11_000

  @doc "The expedition's public event."
  def public_event, do: @event

  @impl true
  def on_load(ctx) do
    {actions, s} = Expeditions.start(ctx, @event)

    {actions ++ [{:timer, :tick, @tick_ms}],
     Map.merge(s, %{
       carrying: MapSet.new(),
       lit: MapSet.new(),
       fissures: MapSet.new(),
       opened: MapSet.new(),
       kinds: [],
       packs: [],
       sites: %{},
       bolts: 0,
       dark: nil,
       told: MapSet.new()
     })}
  end

  # A fissure is looked into by who has a light on ("grab the flashlight": a dark one shows nothing), and once: it stands for
  # a moment after that.
  def refuses_unit?(player, unit, s),
    do:
      MapSet.member?(s.opened, unit) or
        (MapSet.member?(s.fissures, unit) and not MapSet.member?(s.lit, player))

  # -- the event ----------------------------------------------------------------------

  @impl true
  def on_public_event_objective(@event, 1258, :active, 0, _ctx),
    do: [Expeditions.line(@take_flashlight)]

  def on_public_event_objective(@event, @investigate, :active, 0, ctx) do
    s = Context.state(ctx)

    if s.kinds != [] do
      :ok
    else
      %{"fissures" => f, "packs" => p} = Expeditions.config(@world)
      places = Expeditions.draw(f["at"], f["draw"], f["apart"])
      spawns = for at <- places, do: {:spawn, @fissure, at, %{tag: :fissures, entity_type: 10}}

      {spawns ++ [Expeditions.line(@flashlight_on)],
       %{
         s
         | kinds: kinds(length(places)),
           packs: Expeditions.draw(p["at"], p["draw"], p["apart"])
       }}
    end
  end

  def on_public_event_objective(@event, @kill_boss, :active, 0, ctx) do
    s = Context.state(ctx)

    {[
       {:despawn, {:spawned, :fissures}},
       {:spawn, @boss, @boss_at, %{tag: :boss, yaw: :math.pi()}}
     ], %{s | fissures: MapSet.new(), packs: []}}
  end

  # Everybody is with the bot: it goes.
  def on_public_event_objective(@event, @run_to_davon, :succeeded, _count, ctx),
    do: begin_round(ctx)

  def on_public_event_objective(@event, @corruption, :succeeded, _count, ctx) do
    s = Context.state(ctx)

    {[
       {:cancel_timer, :darkness_falls},
       {:remove_aura, {:spawned, :boss}, @darkness, :any},
       {:signal, {:creature_id, @boss}, :phase, 3},
       Expeditions.line(@weakened_line)
     ], %{s | dark: :done, sites: %{}}}
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    {actions, s} = Expeditions.finish(ctx, @world, @event, result)
    {actions ++ if(result == :success, do: [Expeditions.line(@done_line)], else: []), s}
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # -- what players use ------------------------------------------------------------------

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @flashlight}, _kind, ctx) do
    s = Context.state(ctx)
    {[], %{s | carrying: MapSet.put(s.carrying, player), lit: MapSet.put(s.lit, player)}}
  end

  def on_activate(_player, %{creature_id: @fissure, guid: unit, position: at}, _kind, ctx) do
    s = Context.state(ctx)

    if MapSet.member?(s.fissures, unit) do
      [kind | kinds] = s.kinds

      {[{:timer, {:open, unit}, @open_ms, {kind, at}}],
       %{
         s
         | fissures: MapSet.delete(s.fissures, unit),
           opened: MapSet.put(s.opened, unit),
           kinds: kinds ++ [kind]
       }}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # What the fissures hold: each kind in turn from a random one, so a run of five has all three.
  defp kinds(n),
    do: [:totem, :nest, :trap] |> Enum.shuffle() |> Stream.cycle() |> Enum.take(max(n, 3))

  defp open(:totem, n, at) do
    [
      {:spawn, @dark_totem, at, %{tag: {:site, n}}},
      {:set_flags, {:spawned, {:site, n}}, %{stationary: true, passive: true}},
      {:cast, {:spawned, {:site, n}}, @cloud, :self},
      peeps(n, @peep, 4, at)
    ]
  end

  defp open(:nest, n, at) do
    [
      {:spawn, @nest, at, %{tag: {:site, n}}},
      {:set_flags, {:spawned, {:site, n}}, %{stationary: true, passive: true}},
      peeps(n, @hatched_peep, 3, at)
    ]
  end

  defp open(:trap, n, at) do
    [
      {:spawn, @trap, at, %{tag: {:site, n}}},
      {:set_flags, {:spawned, {:site, n}}, %{stationary: true, passive: true}},
      {:spawn, @devourer, beside(at, 3.0), %{tag: {:adds, n}, aggro: true}}
    ]
  end

  defp open(:corruption, n, at) do
    [
      {:spawn, @corruption_totem, at, %{tag: {:site, n}}},
      {:set_flags, {:spawned, {:site, n}}, %{stationary: true, passive: true}},
      {:cast, {:spawned, {:site, n}}, @cloud, :self},
      peeps(n, @peep, 3, at)
    ]
  end

  defp peeps(n, creature, count, at),
    do: {:spawn, creature, Expeditions.ring(at, 3.0, count), %{tag: {:adds, n}, aggro: true}}

  defp beside({x, y, z}, m), do: {x + m, y, z}

  # -- timers -----------------------------------------------------------------------------

  @impl true
  def on_timer({:open, _unit}, {kind, at}, ctx) do
    s = Context.state(ctx)
    n = map_size(s.sites) + 1

    {open(kind, n, at) ++
       [Expeditions.line(if(kind == :totem, do: @cloud_line, else: @totem_line))],
     put_in(s, [:sites, n], %{kind: kind, at: at, ticks: 0})}
  end

  def on_timer(:tick, _data, ctx) do
    {actions, s} =
      Enum.reduce(
        [&lights/2, &packs/2, &sites/2, &clouds/2, &round/2, &sanctum/2],
        {[], Context.state(ctx)},
        fn step, {actions, s} ->
          {more, s} = step.(ctx, s)
          {actions ++ more, s}
        end
      )

    {actions ++ [{:timer, :tick, @tick_ms}], s}
  end

  # The darkness is over the cave: the round begins with whoever got to the bot.
  def on_timer(:darkness_falls, _data, ctx), do: begin_round(ctx)

  def on_timer({:bolt, n}, step, ctx) do
    tag = {:bolt, n}

    with %{position: at, guid: guid} <- Expeditions.unit(ctx, tag),
         true <- step < @bolt_gone,
         [_ | _] = players <- Expeditions.alive(ctx) do
      %{position: to} = Enum.min_by(players, &Context.distance(&1.position, at))

      if step >= @bolt_armed and Context.distance(to, at) <= @bolt_reach,
        do: [
          {:stop, guid},
          {:cast, guid, @bolt_burst, :self},
          {:timer, tag, @bolt_step_ms, @bolt_gone}
        ],
        else: [{:move_to, guid, to, @bolt_speed}, {:timer, tag, @bolt_step_ms, step + 1}]
    else
      _ -> [{:despawn, {:spawned, tag}}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Who carries a flashlight and stands wears it (a death takes it off), and is told once when its light is out.
  defp lights(ctx, s) do
    carrying = for p <- Expeditions.alive(ctx), MapSet.member?(s.carrying, p.guid), do: p.guid
    lit = for guid <- carrying, Context.has_aura?(ctx, guid, @light), into: MapSet.new(), do: guid

    helmets =
      for guid <- carrying,
          not Context.has_aura?(ctx, guid, @helmet),
          do: {:apply_aura, guid, @helmet}

    out =
      for guid <- carrying,
          MapSet.member?(s.lit, guid),
          not MapSet.member?(lit, guid),
          do: Expeditions.line(@light_out, guid)

    {helmets ++ out, %{s | lit: lit}}
  end

  # A pack that lies hidden comes out when a player is upon it.
  defp packs(ctx, s) do
    reach = if s.packs == [], do: 0.0, else: Expeditions.config(@world)["packs"]["reach"]
    {out, packs} = Enum.split_with(s.packs, &Expeditions.near?(Expeditions.alive(ctx), &1, reach))

    actions =
      for at <- out,
          spawn <- [
            {:spawn, @shadowling, at, %{aggro: true}},
            {:spawn, @krawl, Expeditions.ring(at, 2.5, 2), %{aggro: true}}
          ],
          do: spawn

    {actions, %{s | packs: packs}}
  end

  # What stands where a fissure was, or a Corruption Totem: it goes on hatching, and blinding, until it is destroyed.
  defp sites(ctx, s) do
    Enum.reduce(s.sites, {[], s}, fn {n, site}, {actions, s} ->
      case Expeditions.living(ctx, {:site, n}) do
        [] ->
          {actions, s}

        [_ | _] ->
          ticks = site.ticks + 1

          {actions ++ site_tick(ctx, n, site.kind, site.at, ticks),
           put_in(s, [:sites, n, :ticks], ticks)}
      end
    end)
  end

  defp site_tick(ctx, n, :nest, at, ticks) do
    blind =
      if rem(ticks, @blind_ticks) == 2,
        do: [{:cast, {:spawned, {:site, n}}, @blind, :self}],
        else: []

    blind ++ if(rem(ticks, @hatch_ticks) == 0, do: hatch(ctx, n, @hatched_peep, at), else: [])
  end

  defp site_tick(ctx, n, kind, at, ticks) when kind in [:totem, :corruption],
    do: if(rem(ticks, @cloud_ticks) == 0, do: hatch(ctx, n, @peep, at), else: [])

  defp site_tick(_ctx, _n, _kind, _at, _ticks), do: []

  # Whoever leads them out of the cloud, or destroys the totem, can hurt them.
  defp clouds(ctx, s), do: {clouded(ctx, nil), s}

  # (`fallen`: a totem that dies now)
  defp clouded(ctx, fallen) do
    totems =
      for id <- [@dark_totem, @corruption_totem],
          t <- Context.creatures(ctx, id),
          t.alive? and t.guid != fallen,
          do: t

    for id <- [@peep, @hatched_peep],
        c <- Context.creatures(ctx, id),
        c.alive?,
        action <- cloud(ctx, c, totems),
        do: action
  end

  defp cloud(ctx, c, totems) do
    totem = Enum.find(totems, &(Context.distance(c.position, &1.position) <= @cloud_reach))

    case {totem, Context.stacks(ctx, c.guid, @in_cloud) > 0} do
      {nil, true} -> [{:remove_aura, c.guid, @in_cloud, :any}]
      {%{guid: totem}, false} -> [{:apply_aura, c.guid, @in_cloud, totem}]
      _ -> []
    end
  end

  defp hatch(ctx, n, creature, at),
    do:
      if(length(Expeditions.living(ctx, {:adds, n})) < @peeps_most,
        do: [peeps(n, creature, 2, at)],
        else: []
      )

  # -- the fight ----------------------------------------------------------------------------

  # (his encounter block signals it at half his health)
  @impl true
  def on_signal("darkness", _data, ctx) do
    case Context.state(ctx) do
      %{dark: :done} ->
        [
          {:stop_casting, {:spawned, :boss}},
          {:remove_aura, {:spawned, :boss}, @darkness, :any},
          {:signal, {:creature_id, @boss}, :phase, 3}
        ]

      s ->
        [%{"way" => [bot | _]} | _] = legs = Expeditions.config(@world)["round"]["legs"]

        {[
           {:public_event, :activate, @event, @run_to_davon},
           Expeditions.line(@run_line),
           {:spawn, @sciencebot, Expeditions.at(bot), %{tag: :bot}},
           {:set_flags, {:spawned, :bot}, %{passive: true, invulnerable: true}},
           {:cast, {:spawned, :bot}, @sanctum, :self},
           {:timer, :darkness_falls, @darkness_falls_ms}
         ],
         %{
           s
           | dark: %{walking: false, totems: Enum.map(legs, &Enum.random(&1["spots"])), queue: []}
         }}
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # The four totems stand, and the bot sets out: along each leg of the round to its totem, and back to the leg's end.
  defp begin_round(ctx) do
    case Context.state(ctx) do
      %{dark: %{walking: false} = dark} = s ->
        legs = Expeditions.config(@world)["round"]["legs"]
        first = map_size(s.sites) + 1
        totems = Enum.with_index(dark.totems, first)

        sites =
          for {spot, n} <- totems,
              into: s.sites,
              do: {n, %{kind: :corruption, at: Expeditions.at(spot["at"]), ticks: 0}}

        queue =
          Enum.zip(legs, totems)
          |> Enum.flat_map(fn {leg, {spot, n}} -> leg_queue(leg, spot, n) end)

        {[
           {:cancel_timer, :darkness_falls},
           {:public_event, :deactivate, @event, @run_to_davon},
           {:public_event, :activate, @event, @corruption},
           Expeditions.line(@bot_line)
         ] ++
           Enum.flat_map(totems, fn {spot, n} ->
             open(:corruption, n, Expeditions.at(spot["at"]))
           end), %{s | sites: sites, dark: %{dark | walking: true, queue: queue}}}

      _ ->
        :ok
    end
  end

  # The bot stops this far short of a totem (its light reaches 7 m).
  @beside_totem 3.5

  defp leg_queue(leg, spot, n) do
    way = Enum.map(leg["way"], &Expeditions.at/1)
    by = Enum.map(spot["by"] || [], &Expeditions.at/1)
    back = List.last(way)
    stop = short_of(Expeditions.at(spot["at"]), List.last([back | by]), @beside_totem)

    Enum.map(way ++ by ++ [stop], &{:walk, &1}) ++
      [{:until, n}] ++ Enum.map(Enum.reverse(by) ++ [back], &{:walk, &1})
  end

  defp short_of({x, y, z} = to, {fx, fy, fz} = from, m) do
    case Context.distance(to, from) do
      d when d > m -> {x + (fx - x) * m / d, y + (fy - y) * m / d, z + (fz - z) * m / d}
      _ -> from
    end
  end

  defp round(ctx, %{dark: %{walking: true, queue: queue}} = s) do
    queue =
      case queue do
        [{:until, n} | rest] ->
          if Expeditions.living(ctx, {:site, n}) == [], do: rest, else: queue

        queue ->
          queue
      end

    {actions, queue} =
      Expeditions.guide(ctx, :bot, queue, Expeditions.config(@world)["round"]["speed"])

    {actions, put_in(s, [:dark, :queue], queue)}
  end

  defp round(_ctx, s), do: {[], s}

  # The Sanctum goes with the bot: who has come into it has it on them, who is out of it has not.
  defp sanctum(ctx, s) do
    bot = Expeditions.unit(ctx, :bot)

    actions =
      for p <- Context.players(ctx),
          inside =
            p.alive? and bot != nil and
              Context.distance(p.position, bot.position) <= @sanctum_reach,
          inside != Context.has_aura?(ctx, p.guid, @radiant),
          do:
            if(inside,
              do: {:apply_aura, p.guid, @radiant, bot.guid},
              else: {:remove_aura, p.guid, @radiant}
            )

    {actions, s}
  end

  # The group died, or ran: he is whole again, and so is his darkness while a totem stands.
  @impl true
  def on_unit_evade(%{creature_id: @boss}, ctx) do
    case Context.state(ctx) do
      %{dark: %{}} = s ->
        gone =
          for {n, %{kind: :corruption}} <- s.sites,
              tag <- [{:site, n}, {:adds, n}],
              do: {:despawn, {:spawned, tag}}

        {[
           {:cancel_timer, :darkness_falls},
           {:despawn, {:spawned, :bot}},
           {:remove_aura, {:spawned, :boss}, @darkness, :any},
           {:public_event, :deactivate, @event, @run_to_davon},
           {:public_event, :set, @event, {@corruption, 0}},
           {:public_event, :deactivate, @event, @corruption}
         ] ++ gone, %{s | dark: nil}}

      _ ->
        :ok
    end
  end

  def on_unit_evade(_unit, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :player}, _killer, ctx), do: Expeditions.player_died(ctx)

  def on_unit_death(%{creature_id: id, guid: guid}, _killer, ctx)
      when id in [@dark_totem, @corruption_totem],
      do: {clouded(ctx, guid), Context.state(ctx)}

  def on_unit_death(%{creature_id: @shadowling, position: at}, _killer, ctx) do
    s = Context.state(ctx)
    n = s.bolts + 1
    tag = {:bolt, n}

    {[
       {:spawn, @bolt, at, %{tag: tag}},
       {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true}},
       {:cast, {:spawned, tag}, @bolt_circle, :self},
       {:timer, tag, @bolt_step_ms, 1}
     ], %{s | bolts: n}}
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # A fissure stands: it is one a player with a light may look into.
  @impl true
  def on_add_to_map(%{creature_id: @fissure, guid: guid}, ctx) do
    s = Context.state(ctx)
    {[], %{s | fissures: MapSet.put(s.fissures, guid)}}
  end

  def on_add_to_map(_entity, _ctx), do: :ok
end
