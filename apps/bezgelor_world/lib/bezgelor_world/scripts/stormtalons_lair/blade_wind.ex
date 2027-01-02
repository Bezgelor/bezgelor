defmodule BezgelorWorld.Scripts.StormtalonsLair.BladeWind do
  @moduledoc """
  Blade-Wind the Invoker (objective 312; Creature2 17160 / 33405): the
  encounter block in `stormtalons-lair.json` (phases, rotation, tuning) plus
  what data can't say. Research: `docs/dungeons/stormtalons-lair.md`.

    * **Phase 1** (100% to the phase-2 threshold): the four Thundercall
      Channelers (17173 / 34702) are invulnerable and channel into him; he casts
      Lightning Strike on a random player and Thunder Cross (interruptible,
      interrupt armor 2: reference [BW]).
    * **Phase 2**: he disarms the group (Static Discharge 26633), puts up his
      barrier (Sonic Barrier 36601) and is invulnerable. A Lightning Strike's
      circle follows its player for the 2 s cast and is then dropped where they
      stand; 1.5 s later it lands (proxies 39935 / 63331, derived; [DU]). One
      that lands within its 5 m circle (TelegraphDamage 1829, derived) of a Channeler
      breaks that Channeler's barrier for 8.5 s (Spell4 63171 Vulnerability,
      derived): the group kills them one by one. Each death adds a ring of Static
      Wisps (counts reference; radii and speeds guess). A strike that hits no
      Channeler loses the Stormchaser challenge (2380).
    * **Phase 2 also**: Static Field (Spell4 40598, derived: a proxy of Shock
      40599 every 4 s) on him until phase 3. Shock's damage rows are tiers (x0.2
      to x0.8) gated by Prerequisite type 76 on counter 13638 = 1..4; retail
      combat logs (wildstarlogs.com) show its damage stepping down as each
      Channeler dies, so he keeps 13638 = the Channelers alive (hypothesis).
    * **Phase 3** (the last Channeler dead): a second disarm, a threat reset and
      Electrostatic Pulse instead of Thunder Cross; his barrier and Static Field
      are down.
    * **A wipe** resets him: the wisps go, dead Channelers come back.

  Signals: `:channeler_down` (a Channeler's script). Telemetry and events:
  the runner's `encounter.*`, plus `encounter.mechanic` for the Channelers.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}

  @lightning_strike 38_751
  @static_discharge 26_633
  @static_field 40_598
  # Prerequisite type 76's counter for Shock's damage tier: the Channelers alive.
  @alive_counter 13_638
  @channelers [17_173, 34_702]
  @wisp %{"normal" => 36_598, "veteran" => 67_379}
  @channeler %{"normal" => 17_173, "veteran" => 34_702}
  # TelegraphDamage 1829 / 2332 / 9467: circles r5. Spell4 38751 casts 2 s with its circle on the player, then
  # proxies 39935 (players) and 63331 (the Channelers: SpellForceRemove 26613) at the player: each a 1.5 s cast,
  # so the strike is dropped where the player stands 2 s in and lands 1.5 s later (derived).
  @strike_radius 5.0
  @strike_drop_ms 2_000
  @strike_land_ms 1_500
  # Wisp rings per Channeler death: {count (reference [BW]/[DU]), radius, speed} (radius and speed guess).
  @rings [{2, 24.0, 4.0}, {5, 32.0, 5.0}, {1, 6.0, 2.0}, {1, 14.0, 3.0}]
  # The four Channeler posts (WorldLocation2 28625-28628, derived positions; their use is a guess).
  @posts [
    {-70.09, -9.51, 118.23},
    {-79.96, -9.4, 141.83},
    {-104.06, -9.37, 132.8},
    {-94.56, -9.26, 108.9}
  ]

  @doc "The Channeler posts (WorldLocation2 28625-28628)."
  def posts, do: @posts

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{down: 0, strike: nil})}
    end)
  end

  # A Lightning Strike cast by the rotation: its circle follows the player until the cast ends, then it is
  # dropped where they stand ([DU]: "the circle will stop follow you and will be dropped at your last position").
  @impl true
  def on_timer({:ability, _} = name, data, ctx) do
    result = super(name, data, ctx)

    Encounter.chain(result, ctx, fn ctx ->
      case Enum.find(ctx_actions(result), &match?({:cast, :self, @lightning_strike, _}, &1)) do
        {:cast, :self, _, target} ->
          case target_guid(ctx, target) do
            nil -> :ok
            guid -> [{:timer, :strike_drop, @strike_drop_ms, guid}]
          end

        nil ->
          :ok
      end
    end)
  end

  def on_timer(:strike_drop, guid, ctx) do
    case target_position(ctx, guid) do
      nil -> :ok
      position -> [{:timer, :strike_land, @strike_land_ms, position}]
    end
  end

  def on_timer(:strike_land, position, ctx) do
    s = state(ctx)

    struck =
      for c <- live_channelers(ctx),
          Context.distance(c.position, position) <= @strike_radius + 1.0,
          do: c.guid

    cond do
      s.phase != 2 ->
        :ok

      struck == [] ->
        [{:signal, :map, :strike_missed, nil}]

      true ->
        Logger.info(
          "[Script] Blade-Wind's Lightning Strike broke #{length(struck)} Channeler barrier(s)",
          zone_id: ctx.world_id
        )

        Bezgelor.Events.emit(:encounter_mechanic, %{
          character_id: nil,
          name: "Blade-Wind the Invoker",
          mechanic: "channeler_struck",
          outcome: "barrier_down"
        })

        for guid <- struck, do: {:signal, {:creature, guid}, :struck, nil}
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  defp ctx_actions(result) do
    case result do
      {actions, _} when is_list(actions) -> actions
      actions when is_list(actions) -> actions
      _ -> []
    end
  end

  defp target_guid(ctx, :target) do
    with %{target: guid} when is_integer(guid) <- owner(ctx), do: guid, else: (_ -> nil)
  end

  defp target_guid(_ctx, guid) when is_integer(guid), do: guid
  defp target_guid(_ctx, _), do: nil

  defp target_position(ctx, guid) when is_integer(guid) do
    case Context.player(ctx, guid) do
      %{position: p} -> p
      _ -> nil
    end
  end

  defp target_position(_ctx, _), do: nil

  defp live_channelers(ctx),
    do: Enum.flat_map(@channelers, &Context.creatures(ctx, &1)) |> Enum.filter(& &1.alive?)

  # Phase 2 with no Channeler left (a wipe after they all died is reset below, so
  # this is only a safety): straight to phase 3.
  @impl true
  def on_damaged(attacker, amount, ctx) do
    Encounter.chain(super(attacker, amount, ctx), ctx, fn ctx ->
      if state(ctx).phase == 2 and live_channelers(ctx) == [] and state(ctx).down < 4,
        do: phase_three(ctx),
        else: :ok
    end)
  end

  # A Channeler that dies while he is not fighting (struck just before a wipe, killed after the reset,
  # or its death signal arriving after the reset): it does not count; its post is filled again.
  @impl true
  def on_signal(:channeler_down, _guid, %{state: %{phase: nil}} = ctx),
    do: {respawn_missing(ctx), state(ctx)}

  def on_signal(:channeler_down, _guid, ctx) do
    s = state(ctx)
    down = s.down + 1
    {count, radius, speed} = Enum.at(@rings, min(down, length(@rings)) - 1)

    Logger.info("[Script] Blade-Wind: Channeler #{down} of 4 down, #{count} Static Wisp(s)",
      zone_id: ctx.world_id
    )

    Bezgelor.Events.emit(:encounter_mechanic, %{
      character_id: nil,
      name: "Blade-Wind the Invoker",
      mechanic: "channeler_down",
      outcome: "#{down}"
    })

    wisps = [alive_counter(max(4 - down, 0)) | wisp_ring(ctx, down, count, radius, speed)]
    ctx = %{ctx | state: %{s | down: down}}

    if down >= 4 or live_channelers(ctx) == [],
      do: Encounter.chain({wisps, ctx.state}, ctx, &phase_three/1),
      else: {wisps, ctx.state}
  end

  # Phase 2 begins (the JSON's on_enter): the Channelers raise their barrier aura (now,
  # with the group there: a buff reaches a client only with the cast's ServerSpellGo,
  # so one cast at spawn is never seen).
  def on_signal("channel_phase", _data, ctx) do
    live = live_channelers(ctx)
    his = for c <- live, do: {:set_flags, c.guid, %{fight_of: ctx.owner}}

    [alive_counter(length(live)) | his] ++
      for(c <- live, do: {:signal, {:creature, c.guid}, :barrier_up, nil})
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  defp alive_counter(n), do: {:set_flags, :self, %{counters: %{@alive_counter => n}}}

  # The last Channeler: phase 3 (the runner's), a disarm, a threat reset, his barrier down.
  defp phase_three(ctx) do
    Encounter.chain(Encounter.on_signal(:phase, 3, ctx), ctx, fn _ctx ->
      [
        {:set_flags, :self, %{invulnerable: false}},
        {:remove_aura, :self, @static_field},
        {:cast, :self, @static_discharge, :self},
        {:threat_reset, :self}
      ]
    end)
  end

  # `count` wisps on a circle of `radius` around him, each patrolling it.
  defp wisp_ring(ctx, ring, count, radius, speed) do
    case owner(ctx) do
      %{position: {cx, cy, cz}} ->
        id = @wisp[Encounter.difficulty(ctx)] || @wisp["normal"]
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

      _ ->
        []
    end
  end

  # A wipe: the runner resets; the wisps go; dead Channelers come back at their posts.
  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx -> reset_room(ctx) end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx ->
      {despawn_wisps(ctx), Map.merge(state(ctx), %{down: 0, strike: nil})}
    end)
  end

  # The live Channelers get their barrier back (one struck just before the wipe would otherwise stay
  # open for the rest of its 8.5 s); empty posts are filled.
  defp reset_room(ctx) do
    barriers = for c <- live_channelers(ctx), do: {:signal, {:creature, c.guid}, :reset, nil}

    {despawn_wisps(ctx) ++ barriers ++ respawn_missing(ctx),
     Map.merge(state(ctx), %{down: 0, strike: nil})}
  end

  # (The four that stand here from the start give their experience; one that fills a post again is his add and gives none.)
  defp respawn_missing(ctx) do
    live = live_channelers(ctx)
    id = @channeler[Encounter.difficulty(ctx)] || @channeler["normal"]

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
  Thundercall Channeler (Creature2 17173 / 34702), Blade-Wind's adds: they
  stand at their posts channelling into him, invulnerable (Sonic Barrier 26613,
  derived) until one of his Lightning Strikes lands on them (`:struck`, from
  `StormtalonsLair.BladeWind`), which drops the barrier for 8.5 s (Spell4
  63171, derived). Their deaths tell Blade-Wind.

  The barrier and the opening are auras as well as the `invulnerable` flag, so
  players see them: Sonic Barrier 26613 (an absorb) from the start of phase 2
  (cast then, not at spawn, so the group's clients get it); when
  struck, what the strike's proxy on the NPC does (63331: SpellForceRemove
  26613, then Vulnerability 63171, "Static Barrier - MOO", for 8.5 s, derived);
  the barrier goes back up when the opening ends. 63331 itself is not cast: its
  effects carry a prerequisite of type 143, which the server does not read.
  """
  use BezgelorWorld.Script, creature: [17_173, 34_702]

  @blade_wind [17_160, 33_405]
  @vulnerable_ms 8_500
  @sonic_barrier 26_613
  @vulnerability 63_171

  # Normal health: designed (the client's formula gives 59,493, Jabbithole's
  # launch value 70,956; 24,000 from the encounter simulator of 2026-10-13: the
  # fight takes 2:30 with the group's unlimited resources, docs/design/designed-values.md).
  @health %{17_173 => 24_000}

  @impl true
  def on_load(ctx) do
    health =
      for(
        %{creature_id: id} <- [owner(ctx)],
        h = @health[id],
        h != nil,
        do: {:set_max_health, :self, h}
      )

    {[
       {:set_flags, :self, %{invulnerable: true, stationary: true, passive: true}},
       {:auto_attack, :self, false}
     ] ++ health, %{}}
  end

  @impl true
  def on_signal(:struck, _data, _ctx),
    do: [
      {:set_flags, :self, %{invulnerable: false}},
      {:remove_aura, :self, @sonic_barrier},
      {:apply_aura, :self, @vulnerability},
      {:timer, :barrier, @vulnerable_ms}
    ]

  def on_signal(:barrier_up, _data, _ctx), do: [{:apply_aura, :self, @sonic_barrier}]

  # Blade-Wind reset (a wipe): the barrier is back at once, its aura with it, and the opening's goes.
  def on_signal(:reset, _data, _ctx),
    do: [
      {:cancel_timer, :barrier},
      {:set_flags, :self, %{invulnerable: true}},
      {:remove_aura, :self, @vulnerability},
      {:apply_aura, :self, @sonic_barrier}
    ]

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer(:barrier, _data, ctx) do
    case owner(ctx) do
      %{alive?: true} ->
        [{:set_flags, :self, %{invulnerable: true}}, {:apply_aura, :self, @sonic_barrier}]

      _ ->
        :ok
    end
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
