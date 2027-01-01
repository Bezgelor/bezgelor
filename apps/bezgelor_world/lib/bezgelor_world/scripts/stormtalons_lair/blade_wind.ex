defmodule BezgelorWorld.Scripts.StormtalonsLair.BladeWind do
  @moduledoc """
  Blade-Wind the Invoker (objective 312, Creature2 17160 / 33405).
  The encounter spec owns the threshold, rotation and tuning. Sonic Barrier
  transfers protection from the four Channelers to the Invoker. Normal allows
  ordinary damage to the Channelers from then on. Veteran (including Prime)
  requires a Lightning Strike to break each shield.

  Sources: `docs/dungeons/stormtalons-lair.md`, WildStar Reloaded patch notes
  (Stormtalon's Lair), WildStarLogs 62TypNcLXK8DQMwF fight 20 (transfer),
  R3rKJMzam4cp7dwT fight 3 (Shock tiers) and KxFvVqThg61zN8n7 fight 4 (Jolt).
  """
  use BezgelorWorld.Script.Encounter

  alias BezgelorWorld.Script.{Context, Encounter}

  @lightning_strike 38_751
  @npc_strike 63_331
  @sonic_barrier 36_601
  @static_discharge 26_633
  @static_field 40_598
  @alive_counter 13_638
  @wisp %{"normal" => 36_598, "veteran" => 67_379}
  @channeler %{"normal" => 17_173, "veteran" => 34_702}
  # Normal trace: IA -1 at 4.07, Barrier at 5.655, post release at 11.154,
  # Field at 13.157. The lead and Field delay are estimates from that pull.
  @barrier_lead_ms 1_585
  @field_delay_ms 2_000
  # Spell4 63331, TelegraphDamage 9467.
  @strike_radius 5.0
  @strike_land_ms 1_500
  # Ring order inferred from Jolt contacts and TD2320-29/2345-52. Keep the
  # guides' counts (outer ring disputed) and existing estimated patrol speeds.
  @rings [{2, 25.0, 4.0}, {5, 35.0, 5.0}, {1, 5.0, 2.0}, {1, 15.0, 3.0}]
  @veteran_rings [{2, 24.0, 4.0}, {5, 32.0, 5.0}, {1, 6.0, 2.0}, {1, 14.0, 3.0}]
  @wisp_center {-88.496735, -11.511912, 123.556229}
  @posts [
    {-70.09, -9.51, 118.23},
    {-79.96, -9.4, 141.83},
    {-104.06, -9.37, 132.8},
    {-94.56, -9.26, 108.9}
  ]

  @doc "The Channeler posts (WorldLocation2 28625-28628)."
  def posts, do: @posts

  defp fresh(s),
    do: Map.merge(s, %{down: 0, remaining: nil, strike: nil, waiting: [], transfer: nil})

  @impl true
  def on_load(ctx), do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], fresh(state(ctx))} end)

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn ctx ->
      if Encounter.difficulty(ctx) == "normal", do: barriers(live_channelers(ctx)), else: :ok
    end)
  end

  defp barriers(live), do: for(c <- live, do: {:signal, {:creature, c.guid}, :barrier_up, nil})

  @impl true
  def on_damaged(attacker, amount, ctx) do
    Encounter.chain(super(attacker, amount, ctx), ctx, fn ctx ->
      if state(ctx).phase == 2 and Encounter.difficulty(ctx) == "veteran" and
           live_channelers(ctx) == [],
         do: phase_three(ctx),
         else: :ok
    end)
  end

  @impl true
  def on_signal("channel_phase", _, %{state: %{phase: 2, transfer: nil}} = ctx) do
    if Encounter.difficulty(ctx) == "veteran" do
      # Veteran and Prime keep the immediate transfer in the encounter spec.
      live = live_channelers(ctx)
      {[alive_counter(length(live)) | barriers(live)], %{state(ctx) | transfer: :veteran}}
    else
      actions = [
        {:stop_casting, :self},
        {:auto_attack, :self, false},
        {:timer, :sonic_barrier, @barrier_lead_ms}
      ]

      {actions, %{state(ctx) | transfer: :casting, strike: nil}}
    end
  end

  def on_signal(:channeler_down, _, %{state: %{phase: 2, transfer: :veteran}} = ctx) do
    down = state(ctx).down + 1
    mechanic("channeler_down", Integer.to_string(down))
    result = {[alive_counter(4 - down) | wisp_ring(ctx, down)], %{state(ctx) | down: down}}

    if down == 4 or live_channelers(ctx) == [],
      do: Encounter.chain(result, ctx, &phase_three/1),
      else: result
  end

  # Death signals are synchronous. Only the GUIDs released in this pull count,
  # even when multiple posts die in the same combat update.
  def on_signal(
        :channeler_down,
        guid,
        %{state: %{phase: 2, remaining: %MapSet{} = remaining}} = ctx
      ) do
    if MapSet.member?(remaining, guid) do
      down = state(ctx).down + 1
      left = MapSet.delete(remaining, guid)
      s = %{state(ctx) | remaining: left, down: down}
      mechanic("channeler_down", Integer.to_string(down))
      result = {[alive_counter(MapSet.size(left)) | wisp_ring(ctx, down)], s}
      if MapSet.size(left) == 0, do: Encounter.chain(result, ctx, &phase_three/1), else: result
    else
      :ok
    end
  end

  def on_signal(:channeler_down, _, %{state: %{phase: nil}} = ctx), do: respawn_missing(ctx)
  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_timer(:sonic_barrier, _, %{state: %{phase: 2, transfer: :casting}}),
    do: [{:cast, :self, @sonic_barrier, :self}]

  def on_timer(:static_field, _, %{state: %{phase: 2, transfer: :released}}),
    do: [{:cast, :self, @static_field, :self}]

  # Hold early Normal rotation timers until the transfer completes.
  def on_timer({:ability, _} = name, _, %{state: %{phase: 2, transfer: :casting}} = ctx) do
    s = state(ctx)
    {[], %{s | waiting: [name | s.waiting]}}
  end

  def on_timer({:ability, _} = name, data, ctx) do
    {actions, s} = Encounter.chain(super(name, data, ctx), ctx, fn _ -> :ok end)

    case Enum.find(actions, &match?({:cast, :self, @lightning_strike, _}, &1)) do
      {:cast, :self, _, target} = cast ->
        guid = if target == :target, do: owner(ctx).target, else: target

        if Encounter.difficulty(ctx) == "veteran" do
          {actions ++ [{:timer, :strike_drop, 2_000, guid}], s}
        else
          # The NPC proxy hits allies. Resolve it once below; leave 39935 to the
          # spell pipeline and have the base circle follow the marked player.
          follow =
            {:cast, :self, @lightning_strike, target,
             follow_target: true, skip_proxies: [@npc_strike]}

          {Enum.map(actions, &if(&1 == cast, do: follow, else: &1)),
           %{s | strike: if(s.phase == 2, do: guid)}}
        end

      nil ->
        {actions, s}
    end
  end

  def on_timer(:strike_drop, guid, ctx) do
    case Context.player(ctx, guid) do
      %{position: p} -> [{:timer, :strike_land, @strike_land_ms, p}]
      _ -> :ok
    end
  end

  def on_timer(:strike_land, position, %{state: %{phase: 2, transfer: transfer}} = ctx)
      when transfer in [:released, :veteran] do
    struck =
      for c <- live_channelers(ctx),
          transfer == :veteran or MapSet.member?(state(ctx).remaining, c.guid),
          inside_circle?(c.position, position, Encounter.difficulty(ctx)),
          do: {:signal, {:creature, c.guid}, :struck, ctx.owner}

    if struck == [] do
      [{:signal, :map, :strike_missed, nil}]
    else
      mechanic(
        "channeler_struck",
        if(Encounter.difficulty(ctx) == "normal", do: "vulnerable", else: "barrier_down")
      )

      struck
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # Lock on the first execution of 38751, never on an attempted cast. A player
  # leaving after the lock cannot move the dropped circle.
  @impl true
  def on_spell_hit(@lightning_strike, _, %{state: %{phase: 2, strike: guid}} = ctx)
      when is_integer(guid) do
    actions =
      case Context.player(ctx, guid) do
        %{alive?: true, position: p} -> [{:timer, :strike_land, @strike_land_ms, p}]
        _ -> []
      end

    {actions, %{state(ctx) | strike: nil}}
  end

  def on_spell_hit(_, _, _), do: :ok

  @impl true
  def on_interrupted(ids, ctx) do
    Encounter.chain(super(ids, ctx), ctx, fn ctx ->
      s = state(ctx)
      s = if @lightning_strike in ids, do: %{s | strike: nil}, else: s
      {[], s}
    end)
  end

  @impl true
  def on_cast_completed(@sonic_barrier, _, %{state: %{phase: 2, transfer: :casting}} = ctx) do
    live = live_channelers(ctx)
    s = released(state(ctx), live)

    if live == [] do
      phase_three(%{ctx | state: s})
    else
      release = for c <- live, do: {:signal, {:creature, c.guid}, :release, nil}
      resume = for name <- state(ctx).waiting, do: {:timer, name, 0}
      protect = [{:set_flags, :self, %{invulnerable: true}}, alive_counter(length(live))]
      {protect ++ release ++ [{:timer, :static_field, @field_delay_ms}] ++ resume, s}
    end
  end

  def on_cast_completed(_, _, _), do: :ok

  defp released(s, live),
    do: %{s | remaining: MapSet.new(live, & &1.guid), transfer: :released, waiting: []}

  defp inside_circle?(p, center, "veteran"),
    do: Context.distance(p, center) <= @strike_radius + 1.0

  defp inside_circle?({x, _, z}, {cx, _, cz}, "normal"),
    do: (x - cx) ** 2 + (z - cz) ** 2 <= @strike_radius ** 2

  defp live_channelers(ctx),
    do: Enum.filter(Context.creatures(ctx, @channeler[Encounter.difficulty(ctx)]), & &1.alive?)

  defp alive_counter(n), do: {:set_flags, :self, %{counters: %{@alive_counter => n}}}

  defp phase_three(ctx) do
    Encounter.chain(Encounter.on_signal(:phase, 3, ctx), ctx, fn ctx ->
      common = [{:set_flags, :self, %{invulnerable: false}}, {:remove_aura, :self, @static_field}]

      actions =
        if Encounter.difficulty(ctx) == "veteran" do
          common ++ [{:cast, :self, @static_discharge, :self}]
        else
          [
            {:cancel_timer, :static_field},
            {:cancel_timer, :strike_land},
            {:stop_casting, :self},
            {:remove_aura, :self, @sonic_barrier},
            {:set_interrupt_armor, :self, args(ctx).interrupt_armor},
            {:auto_attack, :self, args(ctx).auto_attack}
          ] ++ common
        end

      {actions ++ [{:threat_reset, :self}], %{state(ctx) | strike: nil, transfer: nil}}
    end)
  end

  defp mechanic(name, outcome) do
    Bezgelor.Events.emit(:encounter_mechanic, %{
      character_id: nil,
      name: "Blade-Wind the Invoker",
      mechanic: name,
      outcome: outcome
    })
  end

  # WorldLocation2 12733, distinct from the Invoker's own position.
  defp wisp_ring(ctx, ring) do
    {{cx, cy, cz}, rings} =
      if Encounter.difficulty(ctx) == "normal",
        do: {@wisp_center, @rings},
        else: {owner(ctx).position, @veteran_rings}

    {count, radius, speed} = Enum.at(rings, ring - 1)
    id = @wisp[Encounter.difficulty(ctx)]
    steps = 12

    Enum.flat_map(0..(count - 1), fn i ->
      start = 2 * :math.pi() * i / count
      tag = {:wisp, ring, i}

      points =
        for k <- 0..(steps - 1) do
          a = start + 2 * :math.pi() * k / steps
          {cx + radius * :math.cos(a), cy, cz + radius * :math.sin(a)}
        end

      [
        {:spawn, id, hd(points), %{tag: tag}},
        {:patrol, {:spawned, tag}, tl(points) ++ [hd(points)], speed: speed, mode: :cyclic}
      ]
    end)
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      reset = for c <- live_channelers(ctx), do: {:signal, {:creature, c.guid}, :reset, nil}

      cleanup =
        if Encounter.difficulty(ctx) == "normal",
          do: [
            {:stop_casting, :self},
            {:remove_aura, :self, @static_field},
            {:remove_aura, :self, @sonic_barrier},
            alive_counter(0)
          ],
          else: []

      {cleanup ++ despawn_wisps(ctx) ++ reset ++ respawn_missing(ctx), fresh(state(ctx))}
    end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx -> {despawn_wisps(ctx), fresh(state(ctx))} end)
  end

  # (The four that stand here from the start give their experience; one that fills a post again is his add and gives none.)
  defp respawn_missing(ctx) do
    live = live_channelers(ctx)
    id = @channeler[Encounter.difficulty(ctx)]

    for post <- @posts,
        not Enum.any?(live, &(Context.distance(&1.position, post) < 3.0)),
        do: {:spawn, id, post, %{tag: :channelers}}
  end

  defp despawn_wisps(ctx) do
    for {{:wisp, _, _} = tag, _} <- ctx.spawned, do: {:despawn, {:spawned, tag}}
  end
end

defmodule BezgelorWorld.Scripts.StormtalonsLair.Channeler do
  @moduledoc """
  Thundercall Channeler. Normal loses protection at transfer. Only Veteran
  requires a strike to remove 26613 (Spell4Effects 158985, prerequisite 14893).
  """
  use BezgelorWorld.Script, creature: [17_173, 34_702]

  alias BezgelorWorld.Script.Encounter

  @blade_wind [17_160, 33_405]
  @vulnerable_ms 8_500
  @sonic_barrier 26_613
  @vulnerability 63_171
  # WildStarLogs 62TypNcLXK8DQMwF #20, R3rKJMzam4cp7dwT #3.
  @normal_health 70_956

  @impl true
  def on_load(ctx) do
    health =
      if Encounter.difficulty(ctx) == "normal",
        do: [{:set_max_health, :self, @normal_health}],
        else: []

    {[
       {:set_flags, :self, %{invulnerable: true, stationary: true, passive: true}},
       {:auto_attack, :self, false}
     ] ++ health, %{released: false}}
  end

  @impl true
  def on_signal(:release, _, ctx) do
    if Encounter.difficulty(ctx) == "normal" do
      {[{:remove_aura, :self, @sonic_barrier}, {:set_flags, :self, %{invulnerable: false}}],
       %{released: true}}
    end
  end

  def on_signal(:struck, boss, ctx) do
    cond do
      Encounter.difficulty(ctx) == "veteran" ->
        [
          {:set_flags, :self, %{invulnerable: false}},
          {:remove_aura, :self, @sonic_barrier},
          {:apply_aura, :self, @vulnerability},
          {:timer, :barrier, @vulnerable_ms}
        ]

      state(ctx).released ->
        # Spell4Effects 158986 -> 63171 (expires naturally after 8.5 s) and
        # 175598 (10% maximum health). The boss suppresses proxy 63331.
        [
          {:apply_aura, :self, @vulnerability},
          {:hurt, :self, round(owner(ctx).max_health * 0.1), boss}
        ]

      true ->
        :ok
    end
  end

  def on_signal(:barrier_up, _, _ctx), do: [{:apply_aura, :self, @sonic_barrier}]

  def on_signal(:reset, _, ctx) do
    restore =
      if Encounter.difficulty(ctx) == "normal", do: [{:set_health, :self, {:pct, 100}}], else: []

    actions = [
      {:cancel_timer, :barrier},
      {:set_flags, :self, %{invulnerable: true}},
      {:remove_aura, :self, @vulnerability},
      {:apply_aura, :self, @sonic_barrier}
    ]

    {actions ++ restore, %{released: false}}
  end

  def on_signal(_, _, _), do: :ok

  @impl true
  def on_timer(:barrier, _, ctx) do
    if Encounter.difficulty(ctx) == "veteran" and match?(%{alive?: true}, owner(ctx)),
      do: [{:set_flags, :self, %{invulnerable: true}}, {:apply_aura, :self, @sonic_barrier}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_death(_killer, ctx),
    do: for(id <- @blade_wind, do: {:signal, {:creature_id, id}, :channeler_down, ctx.owner})
end

defmodule BezgelorWorld.Scripts.StormtalonsLair.StaticWisp do
  @moduledoc """
  Static Wisp (Creature2 36598 / 67379), spawned in rings by Blade-Wind's
  Channeler deaths: it patrols its ring, can't be hurt and doesn't fight; a
  player it touches (3.5 m: Jolt's circles, TelegraphDamage 2321, derived)
  takes Jolt (Spell4 39916: damage and a 3 s stun, derived), at most once
  every 3 s each (guess).
  """
  use BezgelorWorld.Script, creature: [36_598, 67_379], range: 3.5

  alias BezgelorWorld.Script.{Context, Encounter}

  @jolt 39_916
  @per_player_ms 3_000

  @impl true
  def on_load(_ctx) do
    {[{:set_flags, :self, %{invulnerable: true, passive: true}}, {:auto_attack, :self, false}],
     %{}}
  end

  @impl true
  def on_enter_range(player, ctx) do
    s = state(ctx) || %{}

    veteran = Encounter.difficulty(ctx) == "veteran"
    last = Map.get(s, player.guid, if(veteran, do: -@per_player_ms))

    cond do
      not player.alive? or (is_integer(last) and now(ctx) - last < @per_player_ms) ->
        :ok

      veteran ->
        {[{:cast, :self, @jolt, player.guid}], Map.put(s, player.guid, now(ctx))}

      Context.has_aura?(ctx, player.guid, 39_946) ->
        :ok

      true ->
        # A moving unit already supplies the offset. Do not project four more
        # circles 35 m away from the player that the wisp just touched.
        {[{:cast, :self, @jolt, player.guid, direct: true}], Map.put(s, player.guid, now(ctx))}
    end
  end
end
