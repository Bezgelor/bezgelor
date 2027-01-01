defmodule BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden do
  @moduledoc """
  The Sanctuary of the Swordmaiden (world 1271, a dungeon): what the bosses'
  encounter scripts (`sanctuary-of-the-swordmaiden.json`, `Script.Encounter`) do
  not do by themselves. Runs once per instance. Research and the label of every
  value: `docs/research/2026-10-12-sanctuary.md`,
  `docs/dungeons/sanctuary-of-the-swordmaiden.md`.

    * starts public event 166 "The Sanctuary Defiled" (medals by points);
    * the **relics**: a boss that falls leaves its Torine Spirit-Relic (Shallaos
      Blood, Ondu Body, Skash Spirit, Rayna Mind); activating one is objective 481
      (three of the four are needed), the holder in the hub takes them (482);
      a teleporter pad (71112..71114) appears where a wing boss fell and takes
      the player back to the hub;
    * the **Spiritual Revival** (event 202): placing the relics starts it; speaking
      to Selene's Echo begins four waves of the Revival (holdout creatures), one
      every 50 s while a totem charges; a wave not cleared when its totem
      finishes hurts the Echo (she cannot die); each cleared wave gives the
      group a buff; with all four totems charged and the last wave down the
      ritual is done, objective 655 completes and Selene arrives (event phase 1).
      It is also the step "Help Spiritmother Selene's Echo cleanse the Sanctuary of the
      Swordmaiden" of the four quests about the dungeon, for every player in it, and once it is
      done for who comes in or takes the quest later (below);
    * Skash's **prisoner** (objective 1504) stands while he is engaged;
    * the **Soul Spores** (objective 497): activating one destroys the nearest
      Moldwood Gorger;
    * the **challenges**: a death fails 1506 (a fall from the hub, 2211), Resonance
      stacks over 24 fail 2383, a Molten Wave that hits fails 2384, the first pulse of
      Plague Splatter 2385, a Corruption Heartseeker hit 2386, a Totem of Flame's
      Righteous Fire that hits before Rayna is down 1503, a "Lights Out!" with no
      Darkness Effigy interrupted or killed 2387, the Echo being hurt 2212; each loss
      is an `encounter.mechanic` game event;
    * **Kill Enemies** (5346, designed as in Stormtalon's Lair and Skullcano): every kill of a
      trash pack's creature counts;
    * **Selene's death** completes her objective, earns the timer bonus 3204 when
      within 60 minutes of the zone loading and completes the event;
      `instance.completed` is emitted per player when the event ends (medal by
      points, `Definitions`: event 166).
  """
  # "Help Spiritmother Selene's Echo" (QuestObjective), the step before "Defeat Spiritmother Selene the
  # Corrupted": "[Dungeon] Scour the Sanctuary" (9742 Exile, 9743 Dominion, brought by the Echo's own call at
  # the dungeon's door) and the daily "Dungeon: Prime Sanctuary of the Swordmaiden" (9849, 9850). The rows name
  # no unit, group or place (`data` 0, or 1, a test creature), so no event of the zone did them, and Selene's
  # defeat waits for them. "Scour the Sanctuary" tells what its step is: "You helped Spiritmother Selene's Echo to
  # cleanse the Sanctuary of the Swordmaiden and, in the process, returned her to her original physical form", which
  # is the Spiritual Revival. The dailies' own text does not tell of the ritual; their step has the same words, and
  # is read as the same step. Designed (docs/design/designed-values.md, Quests).
  @echo_steps %{9742 => 18_653, 9743 => 18_655, 9849 => 18_829, 9850 => 18_841}

  # QuestState Accepted
  @accepted 1

  use BezgelorWorld.Script, map: 1271, objectives: Map.values(@echo_steps)

  alias BezgelorWorld.Script.{Context, Encounter}

  require Logger

  @event 166
  @ritual 202
  @timer_bonus 3204
  @bonus_minutes 60
  @selene_objective 492

  @deathless 1506
  @no_falling 2211
  @full_health 2212
  @resonance 2383
  @molten 2384
  @splatter 2385
  @heartseeker 2386
  @blink 2387
  @prisoner_objective 1504
  @spores_objective 497
  # "Kill Enemies within the Sanctuary of the Swordmaiden" (20 kills, 2000 points): every trash kill.
  @kill_enemies 5346
  @no_burn 1503
  @challenges [1503, 1504, 1506, 2211, 2212, 2383, 2384, 2385, 2386, 2387]

  @resonance_limit 25
  @fall_y -815.0
  @hub {4165.2, -787.3, -3441.2}
  @hub_location 32_019
  @hub_radius 140.0

  @relics %{"shallaos" => 28_652, "ondu" => 28_638, "skash" => 28_643, "rayna" => 28_644}
  @relic_items Map.values(@relics)
  @relic_at %{
    "shallaos" => {4259.54, -799.45, -3876.0},
    "ondu" => {4033.02, -773.21, -2550.0},
    "skash" => {3607.26, -728.58, -3474.0},
    "rayna" => {5040.48, -758.07, -3309.0}
  }
  # Teleportation Pads: Creature2 71112..71114 "Wing 02..04" (derived); which wing each is, is a guess.
  @pads %{"skash" => 71_112, "ondu" => 71_113, "rayna" => 71_114}
  @pad_ids Map.values(@pads)
  @pad_bosses Map.keys(@pads)

  # Reloaded patch notes (1108-1120) name the crypts, not their triggers.
  # WorldLocation2 rows in the dungeon atlas (degrees), matched to nearby
  # prp_holocrypt_000.m3 props in the client archive. Designed: require 479
  # before the Shallaos exit, use the distant approaches (34429..34431)
  # during wing combat and the closer crypts only once hazards reset.
  @crypts %{
    # WL50200 / 7023951, WL38134 / 2934107
    "shallaos" => {{4271.8, -799.9, -3805.5}, 43, "Shallaos"},
    :hub => {{4187.5, -785.4, -3428.8}, 0, "Sanctuary hub"},
    # WL50207 / 7024099, WL50206 / 7024093, WL50201 / 7023952
    "skash" => {{3514.4, -728.6, -3492.3}, -75, "Skash"},
    "ondu" => {{4095.8, -772.8, -2542.4}, 85, "Ondu"},
    "rayna" => {{5010.5, -757.3, -3359.3}, 224, "Rayna"}
  }
  @approaches %{
    "skash" => {{3884.60, -810.77, -3307.84}, 113, "Skash"},
    "ondu" => {{4229.16, -813.89, -2950.54}, 170, "Ondu"},
    "rayna" => {{4642.77, -810.70, -3298.48}, 239, "Rayna"}
  }

  @doc "The last earned crypt on the party's current route."
  def checkpoint(run) do
    cond do
      not MapSet.member?(run.downed, "shallaos") -> nil
      run.ritual != :idle -> crypt(@crypts.hub)
      run.wing_active -> crypt(Map.fetch!(@approaches, run.wing))
      run.wing != nil -> crypt(Map.fetch!(@crypts, run.wing))
      Enum.any?(@pad_bosses, &MapSet.member?(run.downed, &1)) -> crypt(@crypts.hub)
      true -> crypt(@crypts["shallaos"])
    end
  end

  defp crypt({position, degrees, label}) do
    rotation = {degrees * :math.pi() / 180, 0.0, 0.0}
    {:ok, %{world_id: 1271, position: position, rotation: rotation}, label}
  end

  @prisoner 52_539
  @prison {3584.0, -728.6, -3458.7}
  @gazes [40_402, 40_404]
  @spore 70_947
  @gorgers [43_138, 43_139]
  @spore_reach 60.0

  @echo 29_562
  @hostile 978
  @neutral 219
  @wave_points [
    {4252.5, -784.5, -3453.0},
    {4253.4, -784.8, -3461.7},
    {4252.8, -786.0, -3470.0},
    {4250.9, -789.0, -3479.5}
  ]
  @charge_ms 50_000
  @echo_hurt_pct 0.08
  # {holdout creature normal, veteran, count}
  @waves %{
    1 => [{72_983, 72_995, 2}, {72_987, 72_993, 1}],
    2 => [{72_992, 73_001, 3}, {72_984, 72_997, 1}],
    3 => [{72_990, 72_994, 2}, {72_985, 72_998, 1}],
    4 => [{72_988, 72_999, 1}, {72_992, 73_001, 1}, {72_989, 73_000, 1}]
  }
  # Blademother's Prowess, Blademother's Luck, Vitara's Benevolence, Selene's Tenacity: 81636..81639 on
  # normal (the smaller rows of the same names, guess), 54578/54579/54581/54583 on veteran.
  @buffs %{
    normal: [81_636, 81_637, 81_638, 81_639],
    veteran: [54_578, 54_579, 54_581, 54_583]
  }

  @plague_splatter [42_424, 63_324]
  @heartseeker_hits [42_149, 42_151]
  # The Torine Totems of Flame (43173) in Rayna's wing: Righteous Fire, their flamethrower (its own
  # Damage row; creature_abilities.json, Jabbithole).
  @totem_fire [43_610]
  @molten_waves [54_394, 54_397, 54_401, 54_402, 54_403, 54_404, 54_407]
  @effigies [41_238, 56_936]

  @doc "The dungeon's public event."
  def public_event, do: @event

  @doc "The Spiritual Revival's waves: `%{wave => [{normal id, veteran id, count}]}`."
  def waves, do: @waves

  @impl true
  def on_load(ctx) do
    instance = Context.instance(ctx)
    difficulty = (instance && instance[:difficulty]) || 0

    state = %{
      difficulty: difficulty,
      started_at: Context.now(ctx),
      lost: MapSet.new(),
      deaths: 0,
      complete: false,
      resonance: 0,
      downed: MapSet.new(),
      wing: nil,
      wing_active: false,
      relics: MapSet.new(),
      ritual: :idle,
      charged: 0,
      cleared: MapSet.new(),
      lights_out: nil,
      echo_hurt: false
    }

    {[
       {:public_event, :start, @event},
       {:log, :info, "Sanctuary of the Swordmaiden started (difficulty #{difficulty}, #{inspect(instance && instance.owner)})"}
     ], state}
  end

  # -- signals from the encounters, the event scripts and the sub-scripts ----------------------

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), data, state(ctx), ctx)

  defp boss(%{"boss" => boss}), do: boss
  defp boss(%{boss: boss}), do: to_string(boss)
  defp boss(_), do: nil

  defp signal("boss_engaged", data, state, ctx) do
    boss = boss(data)

    state =
      if is_map_key(@approaches, boss) and state.ritual == :idle and
           MapSet.member?(state.downed, "shallaos") and not MapSet.member?(state.downed, boss),
        do: %{state | wing: boss, wing_active: true},
        else: state

    case boss do
      "skash" ->
        mechanic(ctx, "prisoner", "skash", "fired")

        {[
           {:public_event, :activate, @event, @prisoner_objective},
           {:spawn, @prisoner, @prison, tag: :prisoner, faction: @neutral, level: level(state)},
           {:set_flags, {:spawned, :prisoner}, %{passive: true, stationary: true}},
           {:auto_attack, {:spawned, :prisoner}, false}
         ], state}

      wing when is_map_key(@approaches, wing) ->
        {[], state}

      _ ->
        :ok
    end
  end

  defp signal("boss_reset", data, state, _ctx) do
    boss = boss(data)
    state = if state.wing == boss, do: %{state | wing_active: false}, else: state

    case boss do
      "skash" -> {[{:despawn, {:spawned, :prisoner}}, {:despawn, {:creature_id, @gazes}}], state}
      "selene" -> {[{:despawn, {:creature_id, @effigies}}], %{state | lights_out: nil}}
      wing when is_map_key(@approaches, wing) -> {[], state}
      _ -> :ok
    end
  end

  defp signal("boss_down", data, state, ctx) do
    boss = boss(data)
    state = %{state | downed: MapSet.put(state.downed, boss)}
    state = if state.wing == boss, do: %{state | wing: nil, wing_active: false}, else: state

    case boss do
      "selene" ->
        finish(state, ctx)

      b when b in ["shallaos", "ondu", "skash", "rayna"] ->
        mechanic(ctx, "relic", b, "dropped")
        {relic_actions(b, state) ++ cleanup(b), state}

      _ ->
        :ok
    end
  end

  defp signal("resonance", _data, state, ctx) do
    state = %{state | resonance: state.resonance + 1}

    if state.resonance >= @resonance_limit,
      do: fail(state, @resonance, "#{state.resonance} stacks of Resonance", ctx),
      else: {[], state}
  end

  defp signal("lights_out", _data, state, _ctx), do: {[], %{state | lights_out: :pending}}
  defp signal("effigy_down", _data, %{lights_out: :pending} = state, _ctx), do: {[], %{state | lights_out: :answered}}
  defp signal("effigy_down", _data, _state, _ctx), do: :ok

  defp signal("lights_out_end", _data, %{lights_out: :pending} = state, ctx),
    do: fail(%{state | lights_out: nil}, @blink, "no Darkness Effigy was interrupted or killed during Lights Out!", ctx)

  defp signal("lights_out_end", _data, state, _ctx), do: {[], %{state | lights_out: nil}}

  # Event 166 objective 482 done (three relics placed): the ritual can begin.
  defp signal("relics_placed", _data, %{ritual: :idle} = state, ctx) do
    mechanic(ctx, "revival", "selene", "ready")
    {[{:public_event, :start, @ritual}], %{state | ritual: :ready}}
  end

  defp signal("echo_spoken", _data, %{ritual: :ready} = state, ctx) do
    mechanic(ctx, "revival", "selene", "started")
    {[{:public_event, :activate, @ritual, 677}, {:timer, {:wave, 1}, 500}], %{state | ritual: :running}}
  end

  defp signal(_name, _data, _state, _ctx), do: :ok

  defp level(%{difficulty: 1}), do: 50
  defp level(_), do: 40

  # What stands because of a boss that is down (Skash's prisoner and gazes).
  defp cleanup("skash"), do: [{:despawn, {:spawned, :prisoner}}, {:despawn, {:creature_id, @gazes}}]
  defp cleanup(_), do: []

  defp relic_actions(boss, state) do
    item = @relics[boss]
    {x, y, z} = @relic_at[boss]

    relic = [
      {:spawn, item, {x, y, z}, tag: {:relic, item}, faction: @neutral, level: level(state)},
      {:set_flags, {:spawned, {:relic, item}}, %{passive: true, stationary: true}},
      {:auto_attack, {:spawned, {:relic, item}}, false}
    ]

    pad =
      case @pads[boss] do
        nil ->
          []

        id ->
          [
            {:spawn, id, {x + 6.0, y, z}, tag: {:pad, id}, faction: @neutral, level: level(state)},
            {:set_flags, {:spawned, {:pad, id}}, %{passive: true, stationary: true}},
            {:auto_attack, {:spawned, {:pad, id}}, false}
          ]
      end

    relic ++ pad
  end

  # -- timers: the waves of the Spiritual Revival --------------------------------------------------

  @impl true
  def on_timer({:wave, n}, _data, ctx) do
    state = state(ctx)
    difficulty = if state.difficulty == 1, do: :veteran, else: :normal

    if state.ritual == :running do
      creatures =
        for {{normal, veteran, count}, i} <- Enum.with_index(@waves[n]), _ <- 1..count do
          {i, if(difficulty == :veteran, do: veteran, else: normal)}
        end

      spawns =
        creatures
        |> Enum.with_index()
        |> Enum.map(fn {{_i, id}, k} ->
          {:spawn, id, Enum.at(@wave_points, rem(k, length(@wave_points))), tag: {:wave, n}, aggro: true, faction: @hostile, level: level(state)}
        end)

      mechanic(ctx, "wave_#{n}", "selene", "spawned")
      Logger.info("[Dungeon] Sanctuary: Spiritual Revival wave #{n} (#{length(creatures)} creatures)", zone_id: elem(Context.zone(ctx), 0))
      spawns ++ [{:timer, {:charge, n}, @charge_ms}]
    end
  end

  # Totem n has charged: the objective advances; a wave still standing hurts the Echo; the next wave comes.
  def on_timer({:charge, n}, _data, ctx) do
    state = state(ctx)

    if state.ritual == :running do
      standing = standing(ctx, n)
      {hurt, state} = echo_damage(state, standing, ctx)
      state = %{state | charged: state.charged + 1}
      next = if n < 4, do: [{:timer, {:wave, n + 1}, 500}], else: []

      {lost, state} =
        if standing > 0, do: fail(state, @full_health, "the Echo was hurt (#{standing} enemies standing)", ctx), else: {[], state}

      {done, state} = done_check(state, ctx)
      {[{:public_event, :advance, @ritual, 677, 1}] ++ hurt ++ lost ++ next ++ done, state}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp standing(ctx, n) do
    ctx
    |> Context.spawned({:wave, n})
    |> Enum.count(fn guid ->
      case Context.creature(ctx, guid) do
        %{alive?: true} -> true
        _ -> false
      end
    end)
  end

  defp echo_damage(state, 0, _ctx), do: {[], state}

  defp echo_damage(state, standing, ctx) do
    case Context.creatures(ctx, @echo) do
      [%{guid: guid, health: health, max_health: max} | _] when is_integer(health) and is_integer(max) ->
        amount = min(trunc(max * @echo_hurt_pct * standing), max(health - 1, 0))
        {[{:hurt, guid, amount, nil}], %{state | echo_hurt: true}}

      _ ->
        {[], state}
    end
  end

  # -- unit deaths: the waves, the players -------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player} = unit, _killer, ctx) do
    state = %{state(ctx) | deaths: state(ctx).deaths + 1}
    {lost, state} = fail(state, @deathless, "a player died", ctx)

    {fell, state} =
      case unit.position do
        {x, y, z} when y < @fall_y ->
          if Context.distance({x, elem(@hub, 1), z}, @hub) <= @hub_radius, do: fail(state, @no_falling, "a player fell from the hub", ctx), else: {[], state}

        _ ->
          {[], state}
      end

    {lost ++ fell, state}
  end

  def on_unit_death(%{type: :creature, guid: guid} = unit, _killer, ctx) do
    state = state(ctx)
    killed = if trash?(Map.get(unit, :creature_id)), do: [{:public_event, :advance, @event, @kill_enemies, 1}], else: []

    case if(state.ritual == :running, do: wave_cleared(state, guid, ctx), else: :ok) do
      {actions, state} -> {killed ++ actions, state}
      :ok when killed == [] -> :ok
      :ok -> killed
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # The Sanctuary's trash: the research's trash packs (spawns with a `pack`), both difficulties.
  @doc "Creature2 ids of the trash packs (the research JSON's spawns with a `pack`)."
  def trash_ids do
    for %{"pack" => _, "creature_id" => ids} <- BezgelorData.Instances.for_world(1271)["spawns"] || [],
        id <- if(is_map(ids), do: Map.values(ids), else: [ids]),
        into: MapSet.new(),
        do: id
  end

  defp trash?(creature_id) when is_integer(creature_id), do: MapSet.member?(trash_ids(), creature_id)
  defp trash?(_creature_id), do: false

  defp wave_cleared(state, dying, ctx) do
    found = Enum.find(1..4, fn n -> dying in Context.spawned(ctx, {:wave, n}) end)

    with n when is_integer(n) <- found,
         false <- MapSet.member?(state.cleared, n),
         true <- all_down?(ctx, n, dying) do
      buffs = @buffs[if(state.difficulty == 1, do: :veteran, else: :normal)]
      buff = Enum.at(buffs, n - 1)
      mechanic(ctx, "wave_#{n}", "selene", "cleared")
      state = %{state | cleared: MapSet.put(state.cleared, n)}
      {done, state} = done_check(state, ctx)

      {for(p <- Context.players(ctx), p.alive?, do: {:apply_aura, p.guid, buff}) ++ done, state}
    else
      _ -> :ok
    end
  end

  defp all_down?(ctx, n, dying) do
    ctx
    |> Context.spawned({:wave, n})
    |> Enum.all?(fn guid ->
      guid == dying or
        case Context.creature(ctx, guid) do
          %{alive?: true} -> false
          _ -> true
        end
    end)
  end

  # All four totems charged and every wave cleared: the ritual is done and Selene arrives.
  defp done_check(state, ctx) do
    if state.charged >= 4 and MapSet.size(state.cleared) >= 4 and state.ritual == :running do
      mechanic(ctx, "revival", "selene", "completed")

      helped = Enum.flat_map(Context.players(ctx), &helped_echo(&1.guid))

      {[
         {:public_event, :complete, @ritual, :success},
         {:public_event, :advance, @event, 655, 1},
         {:public_event, :phase, @event, 1}
       ] ++ helped, %{state | ritual: :done}}
    else
      {[], state}
    end
  end

  # The Echo's step of each quest about the dungeon (only a quest the player holds moves).
  defp helped_echo(guid),
    do: for({_quest, step} <- @echo_steps, do: {:advance_objective, guid, step, 1})

  # Who was not there when the ritual ended (a replacement, a lost connection), or takes the quest after it, still
  # has Selene to defeat: her step waits for the Echo's, and the ritual is not done twice in a run.
  @impl true
  def on_add_to_map(%{type: :player, guid: guid}, ctx) do
    if ritual_done?(ctx), do: helped_echo(guid), else: :ok
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: guid}, quest_id, @accepted, _old, ctx)
      when is_map_key(@echo_steps, quest_id) do
    if ritual_done?(ctx), do: [{:advance_objective, guid, @echo_steps[quest_id], 1}], else: :ok
  end

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  defp ritual_done?(ctx), do: match?(%{ritual: :done}, state(ctx))

  # -- challenges from the spells creatures cast -------------------------------------------------------

  @impl true
  def on_creature_spell(_caster, spell4_id, hit, ctx) do
    state = state(ctx)
    players = Enum.filter(hit, &(Context.player(ctx, &1) != nil))

    cond do
      players == [] -> :ok
      spell4_id in @molten_waves -> fail(state, @molten, "hit by a Molten Wave", ctx)
      spell4_id in @plague_splatter -> fail(state, @splatter, "hit by the first pulse of Plague Splatter", ctx)
      spell4_id in @heartseeker_hits -> fail(state, @heartseeker, "hit by Corruption Heartseeker", ctx)
      spell4_id in @totem_fire and not MapSet.member?(state.downed, "rayna") -> fail(state, @no_burn, "burned by a Totem of Flame", ctx)
      true -> :ok
    end
  end

  # -- activations: relics, pads, spores ---------------------------------------------------------------

  @impl true
  def on_activate(player, unit, kind, ctx) when kind in [:activate, :plain, :interact] do
    state = state(ctx)

    cond do
      unit.creature_id in @relic_items ->
        mechanic(ctx, "relic", to_string(unit.creature_id), "collected")
        {[{:despawn, unit.guid}], %{state | relics: MapSet.put(state.relics, unit.creature_id)}}

      unit.creature_id in @pad_ids ->
        [{:teleport, player.guid, {:world_location, @hub_location}}]

      unit.creature_id == @spore ->
        spore(player, unit, ctx)

      true ->
        :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # A Soul Spore destroys the nearest Moldwood Gorger within reach (objective 497).
  defp spore(player, unit, ctx) do
    gorgers =
      for id <- @gorgers, g <- Context.creatures(ctx, id), g.alive?, Context.distance(g.position, unit.position) <= @spore_reach, do: g

    case Enum.sort_by(gorgers, &Context.distance(&1.position, unit.position)) do
      [gorger | _] ->
        mechanic(ctx, "soul_spore", player.name || "player", "used")
        [{:despawn, unit.guid}, {:kill, gorger.guid}, {:public_event, :advance, @event, @spores_objective, 1}]

      [] ->
        [{:log, :debug, "#{player.name} used a Soul Spore with no Gorger in reach"}]
    end
  end

  # -- the end: Selene down ---------------------------------------------------------------------------

  defp finish(state, ctx) do
    elapsed = Context.now(ctx) - state.started_at
    in_time? = elapsed <= @bonus_minutes * 60_000

    Logger.info(
      "[Dungeon] Sanctuary of the Swordmaiden cleared in #{div(elapsed, 1000)} s (timer bonus #{in_time?}, #{state.deaths} deaths)",
      zone_id: elem(Context.zone(ctx), 0)
    )

    actions =
      ensure(ctx, @selene_objective) ++
        if(in_time?, do: [{:public_event, :advance, @event, @timer_bonus, 1}], else: []) ++
        [{:public_event, :complete, @event, :success}, {:cancel_timers}]

    {actions, %{state | complete: true}}
  end

  # A main objective done whatever the order the group took: activated if it wasn't, then completed.
  defp ensure(ctx, objective) do
    case objective_status(ctx, objective) do
      :succeeded -> []
      :active -> [{:public_event, :advance, @event, objective, 1}]
      _ -> [{:public_event, :activate, @event, objective}, {:public_event, :advance, @event, objective, 1}]
    end
  end

  defp objective_status(ctx, objective) do
    with %{} = event <- BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event],
         %{status: status} <- event.objectives[objective],
         do: status,
         else: (_ -> nil)
  end

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    s = state(ctx)
    {world, _} = Context.zone(ctx)
    event = BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event]
    points = if event, do: BezgelorWorld.PublicEvent.medal_points(event), else: 0
    medal = if event && result == :success, do: BezgelorWorld.PublicEvent.medal_tier(event, 0), else: 0
    won = MapSet.difference(MapSet.new(@challenges), s.lost) |> MapSet.size()

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: world,
        difficulty: Encounter.difficulty(ctx),
        duration_s: div(Context.now(ctx) - s.started_at, 1000),
        medal: medal,
        medal_points: points,
        deaths: s.deaths,
        challenges: won,
        outcome: to_string(result)
      })
    end

    Logger.info("[Dungeon] Sanctuary of the Swordmaiden event finished: #{result}, medal #{medal} (#{points} points), #{s.deaths} deaths", zone_id: world)

    # A run that came in by the group finder is over: MatchFinished to the members (a no-op for a run by command).
    [{:match, :finish, if(result == :success, do: :success, else: :failure)}, {:cancel_timers}]
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # A medal objective lost (once): the event fails the objective, the stream hears of it.
  defp fail(state, objective, reason, ctx) do
    if MapSet.member?(state.lost, objective) or state.complete do
      {[], state}
    else
      {world, _} = Context.zone(ctx)
      Logger.info("[Dungeon] Sanctuary of the Swordmaiden: challenge #{objective} lost: #{reason}", zone_id: world)

      Bezgelor.Events.emit(:encounter_mechanic, %{
        character_id: nil,
        name: "Sanctuary of the Swordmaiden",
        mechanic: "challenge #{objective}",
        outcome: "failed"
      })

      {[{:public_event, :fail, @event, objective}], %{state | lost: MapSet.put(state.lost, objective)}}
    end
  end

  defp mechanic(ctx, mechanic, boss, outcome) do
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: boss, mechanic: mechanic, outcome: outcome})
    ctx
  end
end
