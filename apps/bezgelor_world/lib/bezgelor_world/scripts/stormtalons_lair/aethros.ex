defmodule BezgelorWorld.Scripts.StormtalonsLair.Aethros do
  @moduledoc """
  Aethros (objective 313; Creature2 17166 / 32703): the encounter block in
  `stormtalons-lair.json` plus the Air Shift / Tempest cycle. Research:
  `docs/dungeons/stormtalons-lair.md`.

    * **75% and 35%** (reference [AE] for 75%; 35% from retail combat logs,
      wildstarlogs.com, where four kills show the Gusts at 34-38%, the
      guides said 25%): Air Shift (Spell4 26621): he can't be
      hurt and stops fighting; 3 Gusts of Aethros (17316 / 34707; reference [AE],
      4 per [GS]) attack the group. The Swift Sweeper challenges watch them (map
      script).
    * **The Gusts dead**: the group is pulled to the arena's west entrance
      (Spell4 45341 -> WorldLocation2 28443, derived; done as a push, no
      loading screen) and he channels **Tempest** (39682 normal 30 s, 63114
      veteran 15 s, derived) with interrupt armor 2 normal / 3 veteran
      (reference [AE], [DU]). Interrupted: a Moment of Opportunity (the
      combat rules' MoO) and the fight goes on. On Normal the spell itself
      determines damage on completion; continuation for survivors is uncertain.
    * **Normal**: crossings during both runs and after the second break.
      Retail positions and timings: wildstarlogs.com report 7Fbvt6f3QpJBAxkR,
      fight 10. The exact lane assignment and lightning schedule are unknown.
      Veteran retains its separate timeout, side patrols and teleport schedule.
    * Outside Tempest his interrupt armor is infinite (reference [AE]).

  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}

  @air_shift 26_621
  @gust %{"normal" => 17_316, "veteran" => 34_707}
  @twister %{"normal" => 31_592, "veteran" => 34_712}
  @tempest %{"normal" => 39_682, "veteran" => 63_114}
  @tempest_ms %{"normal" => 30_000, "veteran" => 15_000}
  @tempest_armor %{"normal" => 2, "veteran" => 3}
  @gusts 3
  @autos [70_404, 70_405]
  # WorldLocation2 28443 (Spell4 45341's teleport, derived).
  @pull_point {-124.84, -38.85, 224.48}
  @east {-14.54, -49.13, 203.36}
  @pull_delay 1_000
  # World 382 Spline2 six-node crossings. Use the client paths as candidates,
  # one patrol per path. The observed Twister speed across Z is about 10 m/s.
  @crossings [10_864, 10_865, 10_866, 10_867, 10_868, 10_869, 10_900, 11_327, 20_059, 20_060]
  # Reconstruct the documented contacts from the last Gust's death. The middle
  # strike of the second run uses the first run's offset at the same anchor.
  # This is a partial sample, not a repeating timer inferred from damage.
  @bolts %{
    28_402 => {152_369 - 140_531, {-30.71, -48.73, 208.18}},
    28_403 => {78_776 - 66_248, {-43.39, -48.1, 208.71}},
    28_401 => {153_781 - 140_531, {-18.89, -48.31, 207.7}}
  }
  @bolt_cast 500
  @hazard 56_572
  # The side lanes (guess: rows of the arena's anchor grid).
  @lanes [
    [{-104.0, -40.7, 183.0}, {-5.7, -49.3, 183.0}],
    [{-5.7, -47.3, 246.0}, {-104.0, -38.2, 246.0}]
  ]
  @twister_speed 5.0

  @doc "Where the group is pulled before Tempest (WorldLocation2 28443)."
  def pull_point, do: @pull_point

  defp normal?(ctx), do: Encounter.difficulty(ctx) == "normal"

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[{:set_interrupt_armor, :self, -1}], Map.merge(state(ctx), %{stage: :fight, tempests: 0})}
    end)
  end

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn _ -> [{:signal, :map, :aethros_engaged, nil}] end)
  end

  @impl true
  def on_damaged(attacker, amount, ctx) do
    # Never interrupt a run with another split. A burst directly into phase
    # four consumes the earlier threshold as well.
    if normal?(ctx) and (state(ctx).stage != :fight or state(ctx).phase == 5),
      do: :ok,
      else: super(attacker, amount, ctx)
  end

  @impl true
  def on_signal("air_shift", _data, ctx) do
    cond do
      not normal?(ctx) ->
        gusts(ctx)

      state(ctx).stage != :fight or state(ctx).phase not in [2, 4] ->
        :ok

      true ->
        {[
           {:stop_casting, :self},
           {:auto_attack, :self, false},
           {:set_flags, :self, %{invulnerable: true, passive: true}},
           {:yell, :self, "Aethros starts to dissipate!"},
           {:cast, :self, @air_shift, :self}
         ], %{state(ctx) | stage: :shifting}}
    end
  end

  def on_signal(:gust_down, guid, ctx) do
    tag = if normal?(ctx), do: {:gusts, state(ctx).phase}, else: :gusts
    wave = Context.spawned(ctx, tag)

    cond do
      state(ctx).stage != :gusts ->
        :ok

      normal?(ctx) and guid not in wave ->
        :ok

      Enum.any?(wave, &match?(%{alive?: true}, Context.creature(ctx, &1))) ->
        :ok

      normal?(ctx) ->
        {[{:signal, :map, :gusts_cleared, nil}, {:timer, :pull, @pull_delay}],
         %{state(ctx) | stage: :pull}}

      true ->
        tempest(ctx)
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_cast_completed(@air_shift, _, %{state: %{stage: :shifting}} = ctx), do: gusts(ctx)

  def on_cast_completed(39_682, _, %{state: %{stage: :tempest}} = ctx) do
    if normal?(ctx) do
      Bezgelor.Events.emit(:encounter_mechanic, %{
        character_id: nil,
        name: "Aethros",
        mechanic: "tempest",
        outcome: "completed"
      })

      after_tempest(ctx)
    else
      :ok
    end
  end

  def on_cast_completed(_, _, _), do: :ok

  defp gusts(ctx) do
    id = @gust[Encounter.difficulty(ctx)] || @gust["normal"]
    Logger.info("[Script] Aethros: Air Shift, #{@gusts} Gusts of Aethros", zone_id: ctx.world_id)

    Bezgelor.Events.emit(:encounter_mechanic, %{
      character_id: nil,
      name: "Aethros",
      mechanic: "air_shift",
      outcome: "gusts"
    })

    {transition, tag} =
      if normal?(ctx) do
        {[
           {:set_flags, :self, %{vanished: true, untargetable: true}},
           {:hide_from, :players, :self},
           {:hold, :self, 120_000}
         ], {:gusts, state(ctx).phase}}
      else
        {[
           {:cast, :self, @air_shift, :self},
           {:set_flags, :self, %{invulnerable: true, passive: true}},
           {:auto_attack, :self, false},
           {:hold, :self, 120_000},
           {:yell, :self, "Aethros starts to dissipate!"}
         ], :gusts}
      end

    {transition ++
       [
         # (two Air Shifts a fight: those Gusts give experience, once in a run)
         {:spawn, id, {:around, :self, 15.0}, %{count: @gusts, tag: tag, aggro: true, experience: 2 * @gusts}},
         {:signal, :map, :gusts_spawned, nil}
       ], %{state(ctx) | stage: :gusts}}
  end

  defp tempest(ctx) do
    difficulty = Encounter.difficulty(ctx)
    ms = @tempest_ms[difficulty]

    Logger.info(
      "[Script] Aethros: Tempest (#{div(ms, 1000)} s, interrupt armor #{@tempest_armor[difficulty]})",
      zone_id: ctx.world_id
    )

    {[
       {:signal, :map, :gusts_cleared, nil},
       {:push, {:players_in_range, 150.0}, {-124.8, -38.9, 224.5}},
       {:set_flags, :self, %{invulnerable: false, passive: false}},
       {:set_interrupt_armor, :self, @tempest_armor[difficulty]},
       {:cast, :self, @tempest[difficulty], :self},
       {:timer, :tempest_end, ms + 300}
     ], %{state(ctx) | stage: :tempest}}
  end

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    s = state(ctx)

    accepted = if normal?(ctx), do: [@tempest["normal"]], else: Map.values(@tempest)

    if s.stage == :tempest and Enum.any?(spell4_ids, &(&1 in accepted)) do
      Logger.info("[Script] Aethros: Tempest interrupted", zone_id: ctx.world_id)

      Bezgelor.Events.emit(:encounter_mechanic, %{
        character_id: nil,
        name: "Aethros",
        mechanic: "tempest",
        outcome: "interrupted"
      })

      after_tempest(%{ctx | state: s})
    else
      :ok
    end
  end

  # The cycle goes on: phase 3 after the first Tempest; phase 5 (twisters,
  # teleports) after the second.
  defp after_tempest(ctx) do
    s = state(ctx)
    tempests = s.tempests + 1
    next = if s.phase in [4, 5], do: 5, else: 3
    ctx = %{ctx | state: %{s | stage: :fight, tempests: tempests}}

    Encounter.chain(Encounter.on_signal(:phase, next, ctx), ctx, fn ctx ->
      base = [
        {:cancel_timer, :tempest_end},
        {:set_interrupt_armor, :self, -1},
        {:auto_attack, :self, @autos}
      ]

      cond do
        normal?(ctx) ->
          cancel = for id <- Map.keys(@bolts), do: {:cancel_timer, {:bolt, id}}

          [{:set_flags, :self, %{vanished: false}} | base] ++
            cancel ++ clear_hazards(ctx, next == 3)

        next == 5 and not Map.get(state(ctx), :twisters, false) ->
          {base ++ twisters(ctx), Map.put(state(ctx), :twisters, true)}

        true ->
          base
      end
    end)
  end

  defp crossings(ctx) do
    for id <- @crossings,
        points =
          for(
            n <- BezgelorData.Store.get_spline_nodes(id),
            do: {n.position0, n.position1, n.position2}
          ),
        [start, _ | _] <- [points],
        tag = {:twister, id},
        reduce: [] do
      actions ->
        [
          {:spawn, @twister["normal"], start,
           %{tag: tag, stats_of: ctx.owner, keep_height: true}},
          {:patrol, {:spawned, tag}, points, speed: 10.0, mode: :back_and_forth}
          | actions
        ]
    end
  end

  defp clear_hazards(ctx, stop_crossings?) do
    for {{kind, _} = tag, _} <- ctx.spawned,
        kind == :bolt or (stop_crossings? and kind == :twister),
        do: {:despawn, {:spawned, tag}}
  end

  defp twisters(ctx) do
    id = @twister[Encounter.difficulty(ctx)] || @twister["normal"]

    @lanes
    |> Enum.with_index()
    |> Enum.flat_map(fn {[a, b], i} ->
      tag = {:twister, i}

      [
        {:spawn, id, a, %{tag: tag}},
        {:patrol, {:spawned, tag}, [b, a], speed: @twister_speed, mode: :cyclic}
      ]
    end)
  end

  @impl true
  def on_timer(:pull, _, %{state: %{stage: :pull}} = ctx) do
    bolts =
      for {id, {impact, _}} <- @bolts,
          do: {:timer, {:bolt, id}, impact - @pull_delay - @bolt_cast}

    {[
       {:push, {:players_in_range, 150.0}, @pull_point},
       {:put, :self, @east},
       # Keep the combat visibility exemption (vanished) while the party
       # runs back from beyond sight range. show_to restores the model.
       {:set_flags, :self, %{invulnerable: false, passive: false, untargetable: false}},
       {:show_to, :players, :self},
       {:hold, :self, 0},
       {:set_interrupt_armor, :self, @tempest_armor["normal"]},
       {:cast, :self, @tempest["normal"], :self, around: 300.0, around_players: true}
     ] ++ crossings(ctx) ++ bolts, %{state(ctx) | stage: :tempest}}
  end

  def on_timer({:bolt, id} = tag, _, %{state: %{stage: :tempest}} = ctx) do
    if normal?(ctx) do
      {_, position} = Map.fetch!(@bolts, id)
      unit = {:spawned, tag}

      [
        {:spawn, @hazard, position,
         %{tag: tag, faction: owner(ctx).faction, stats_of: ctx.owner, keep_height: true}},
        {:set_flags, unit, %{invulnerable: true, passive: true, stationary: true, difficulty: 0}},
        {:auto_attack, unit, false},
        {:cast, unit, 39_662, unit}
      ]
    else
      :ok
    end
  end

  def on_timer({:ability, index} = name, data, ctx) do
    case {normal?(ctx), Enum.at(args(ctx).abilities, index)} do
      {true, %{spell4_id: 70_570}} ->
        :ok

      {true, %{spell4_id: 36_028}} ->
        # Keep the base's bar. Place the proxy circles at cast start so that
        # the two 2 s casts overlap, yielding the observed +7 s recovery hit.
        {actions, s} = Encounter.chain(super(name, data, ctx), ctx, fn _ -> :ok end)

        casts =
          Enum.flat_map(actions, fn
            {:cast, :self, 36_028, target} ->
              circles =
                for guid <- Encounter.resolve_target(:all_players, ctx, args(ctx).leash_range),
                    do: {:cast, :self, 36_042, guid}

              [{:cast, :self, 36_028, target, skip_proxies: [36_042]} | circles]

            action ->
              [action]
          end)

        {casts, s}

      _ ->
        super(name, data, ctx)
    end
  end

  def on_timer(:tempest_end, _data, ctx) do
    if not normal?(ctx) and state(ctx).stage == :tempest do
      Logger.info("[Script] Aethros: Tempest completed: the group is blown away",
        zone_id: ctx.world_id
      )

      Bezgelor.Events.emit(:encounter_mechanic, %{
        character_id: nil,
        name: "Aethros",
        mechanic: "tempest",
        outcome: "completed"
      })

      # Legacy Veteran timeout. Exact retail lethality remains unverified.
      [{:hurt, {:players_in_range, 200.0}, 10_000_000, :self}]
    else
      :ok
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {cleanup(ctx) ++
         [
           {:signal, :map, :aethros_reset, nil},
           {:set_interrupt_armor, :self, -1}
         ], Map.merge(state(ctx), %{stage: :fight, tempests: 0, twisters: false})}
    end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx ->
      if normal?(ctx), do: {cleanup(ctx), %{state(ctx) | stage: :dead}}, else: cleanup(ctx)
    end)
  end

  defp cleanup(ctx) do
    if normal?(ctx) do
      [
        {:show_to, :players, :self},
        {:set_flags, :self, %{vanished: false, untargetable: false}},
        {:despawn, {:spawned, {:gusts, 2}}},
        {:despawn, {:spawned, {:gusts, 4}}}
      ] ++ clear_hazards(ctx, true)
    else
      [{:despawn, {:spawned, :gusts}}, {:cancel_timer, :tempest_end}] ++ clear_hazards(ctx, true)
    end
  end
end

defmodule BezgelorWorld.Scripts.StormtalonsLair.Gust do
  @moduledoc "Gust of Aethros (Creature2 17316 / 34707): its death tells Aethros."
  use BezgelorWorld.Script, creature: [17_316, 34_707]

  @aethros [17_166, 32_703]

  @impl true
  def on_load(ctx) do
    # WildStarLogs N29d1CTxcRqVtHzJ fight 34, Gust targetResources.
    if BezgelorWorld.Script.Encounter.difficulty(ctx) == "normal",
      do: [{:set_max_health, :self, 60_759}, {:set_flags, :self, %{difficulty: 0}}],
      else: :ok
  end

  @impl true
  def on_death(_killer, ctx),
    do: for(id <- @aethros, do: {:signal, {:creature_id, id}, :gust_down, ctx.owner})
end

defmodule BezgelorWorld.Scripts.StormtalonsLair.Twister do
  @moduledoc """
  Aethros Twister (Creature2 31592 / 34712): sweeps its lane, can't be hurt,
  doesn't fight; a player it catches (4 m: Twister 39649's circle,
  TelegraphDamage 2592, derived) takes Twister's hit (Spell4 39648: damage and
  a forced move, derived), at most once every 2 s each (guess). Being caught
  loses Tornado Chasing (844, the map script).
  """
  use BezgelorWorld.Script, creature: [31_592, 34_712], range: 4.0

  @twister_hit 39_648
  @per_player_ms 2_000

  @impl true
  def on_load(ctx) do
    setup = [
      {:set_flags, :self, %{invulnerable: true, passive: true}},
      {:auto_attack, :self, false}
    ]

    if BezgelorWorld.Script.Encounter.difficulty(ctx) == "normal" do
      # TD2592 provides the warning. Resolve contacts separately so that the
      # hit test follows the patrol and the same contact cannot hit twice.
      {setup ++
         [
           {:set_flags, :self, %{difficulty: 0}},
           {:cast, :self, 39_649, :self, visual_only: true},
           {:timer, :pulse, 1_000}
         ], %{}}
    else
      {setup, %{}}
    end
  end

  @impl true
  def on_timer(:pulse, _, ctx) do
    nearby = BezgelorWorld.Script.Context.players_in_range(ctx, owner(ctx).position, 4.0)

    Enum.reduce(nearby, {[{:timer, :pulse, 500}], state(ctx)}, fn player, {actions, hits} ->
      case on_enter_range(player, %{ctx | state: hits}) do
        :ok -> {actions, hits}
        {[cast], hits} -> {[cast | actions], hits}
      end
    end)
  end

  @impl true
  def on_enter_range(player, ctx) do
    s = state(ctx) || %{}

    previous = Map.get(s, player.guid)
    first = is_nil(previous) and BezgelorWorld.Script.Encounter.difficulty(ctx) == "normal"

    if player.alive? and (first or now(ctx) - (previous || -@per_player_ms) >= @per_player_ms),
      do: {[{:cast, :self, @twister_hit, player.guid}], Map.put(s, player.guid, now(ctx))},
      else: :ok
  end
end
