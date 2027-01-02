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
      combat rules' MoO) and the fight goes on. Completed: the group is wiped
      (reference: "a wipe if it completes").
    * **After the second Tempest** (from 35%): two Aethros Twisters (31592 /
      34712) sweep the side lanes until he dies (reference [AE]; the lanes are
      the anchor grid's rows at z 183 and 246, guess) and he teleports around
      the room (Air Shift - Teleport Random 70570, derived).
    * Outside Tempest his interrupt armor is infinite (reference [AE]).

  The bolts that walk out of him during Tempest are not built (guess-only
  paths; GitHub enhancement).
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
  @pull_point {-124.8, -38.9, 224.5}
  # The side lanes (guess: rows of the arena's anchor grid).
  @lanes [
    [{-104.0, -40.7, 183.0}, {-5.7, -49.3, 183.0}],
    [{-5.7, -47.3, 246.0}, {-104.0, -38.2, 246.0}]
  ]
  @twister_speed 5.0

  @doc "Where the group is pulled before Tempest (WorldLocation2 28443)."
  def pull_point, do: @pull_point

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
  def on_signal("air_shift", _data, ctx) do
    id = @gust[Encounter.difficulty(ctx)] || @gust["normal"]
    Logger.info("[Script] Aethros: Air Shift, #{@gusts} Gusts of Aethros", zone_id: ctx.world_id)

    Bezgelor.Events.emit(:encounter_mechanic, %{
      character_id: nil,
      name: "Aethros",
      mechanic: "air_shift",
      outcome: "gusts"
    })

    {[
       {:cast, :self, @air_shift, :self},
       {:set_flags, :self, %{invulnerable: true, passive: true}},
       {:auto_attack, :self, false},
       {:hold, :self, 120_000},
       {:yell, :self, "Aethros starts to dissipate!"},
       # (two Air Shifts a fight: those Gusts give experience, once in a run)
       {:spawn, id, {:around, :self, 15.0},
        %{count: @gusts, tag: :gusts, aggro: true, experience: 2 * @gusts}},
       {:set_leash, {:spawned, :gusts}, args(ctx).leash_range},
       {:signal, :map, :gusts_spawned, nil}
     ], %{state(ctx) | stage: :gusts}}
  end

  def on_signal(:gust_down, _guid, ctx) do
    alive =
      for g <- Context.spawned(ctx, :gusts),
          match?(%{alive?: true}, Context.creature(ctx, g)),
          do: g

    if state(ctx).stage == :gusts and alive == [], do: tempest(ctx), else: :ok
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  # The group is drawn into the wind. (Not one in the Void: a push has no caster and would reach them there.)
  defp pulls(ctx) do
    for %{position: at} <- List.wrap(Context.owner(ctx)),
        p <- Context.reached(ctx, Context.players_in_range(ctx, at, 150.0)),
        do: {:push, p.guid, @pull_point}
  end

  defp tempest(ctx) do
    difficulty = Encounter.difficulty(ctx)
    ms = @tempest_ms[difficulty]

    Logger.info(
      "[Script] Aethros: Tempest (#{div(ms, 1000)} s, interrupt armor #{@tempest_armor[difficulty]})",
      zone_id: ctx.world_id
    )

    {[{:signal, :map, :gusts_cleared, nil}] ++
       pulls(ctx) ++
       [
         {:set_flags, :self, %{invulnerable: false, passive: false}},
         {:set_interrupt_armor, :self, @tempest_armor[difficulty]},
         {:cast, :self, @tempest[difficulty], :self},
         {:timer, :tempest_end, ms + 300}
       ], %{state(ctx) | stage: :tempest}}
  end

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    s = state(ctx)

    if s.stage == :tempest and Enum.any?(spell4_ids, &(&1 in Map.values(@tempest))) do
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

      if next == 5 and not Map.get(state(ctx), :twisters, false),
        do: {base ++ twisters(ctx), Map.put(state(ctx), :twisters, true)},
        else: base
    end)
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
  def on_timer(:tempest_end, _data, ctx) do
    if state(ctx).stage == :tempest do
      Logger.info("[Script] Aethros: Tempest completed: the group is blown away",
        zone_id: ctx.world_id
      )

      Bezgelor.Events.emit(:encounter_mechanic, %{
        character_id: nil,
        name: "Aethros",
        mechanic: "tempest",
        outcome: "completed"
      })

      # Reference: a completed Tempest wipes the group (the spell's own damage is 2.0 coefficient).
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
    Encounter.chain(super(killer, ctx), ctx, fn ctx -> cleanup(ctx) end)
  end

  defp cleanup(ctx) do
    [{:despawn, {:spawned, :gusts}}, {:cancel_timer, :tempest_end}] ++
      for {{:twister, _} = tag, _} <- ctx.spawned, do: {:despawn, {:spawned, tag}}
  end
end

defmodule BezgelorWorld.Scripts.StormtalonsLair.Gust do
  @moduledoc "Gust of Aethros (Creature2 17316 / 34707): its death tells Aethros."
  use BezgelorWorld.Script, creature: [17_316, 34_707]

  @aethros [17_166, 32_703]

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
  def on_load(_ctx) do
    {[{:set_flags, :self, %{invulnerable: true, passive: true}}, {:auto_attack, :self, false}],
     %{}}
  end

  @impl true
  def on_enter_range(player, ctx) do
    s = state(ctx) || %{}

    if player.alive? and now(ctx) - Map.get(s, player.guid, -@per_player_ms) >= @per_player_ms,
      do: {[{:cast, :self, @twister_hit, player.guid}], Map.put(s, player.guid, now(ctx))},
      else: :ok
  end
end
