defmodule BezgelorWorld.Scripts.GuardiansOfTheGrove.Battle do
  @moduledoc """
  The battle of Guardians of the Grove (public event 523), from its first seed to its end. The flow is the client's own rules: the panel and
  Drusera's lines for the event (LocalizedText 529721, 529712, 530665 to 530667, 569309 to 569313, 530266) and the objectives with their timers.

    1. **Build phase 1** (2392, 600 s): the players choose what grows from the sixteen Seeds of Hope (2582): an Offensive, a Defensive or, in
       this phase alone, a Special Sproutling (2440). What nobody planted grows by itself, at random. The phase ends a moment after the last
       seed is planted.
    2. **Defend phase n** (2401, 2404, 2407, 480 s): the Strain comes in waves for the sproutlings and the primals; constructs come to help from
       the tree. The round is won when its time is up, or when its last wave is destroyed. It is lost when no primal is left,
       or when its last wave comes and no player has fought in it.
    3. **Attack phase** (2402, 2405, 600 s) after a lost round 1 or 2: the sproutlings are out of reach, Anti-Primals stand in the primals'
       places, and destroying them (2591, 2594) takes the tree back. Time up: the event is lost.
    4. **Rest and build phase n** (2403, 2406, 120 s): the fallen Offensive and Defensive Sproutlings have a seed again (2592, 2595), which
       grows what it was when nobody chooses. A fallen Special Sproutling's place stays empty.

  The third round decides: won, the event is won ("Phase Holder" 2415) and its medal follows the Special Sproutlings that stand; lost, it is
  lost. The final attack phase (2408, 2597) never opens: patch 2015-09-29 removed it.

  The objectives' bars are filled from here (`{:public_event, :set, ...}`, percents): the zone's own health bars count only what a player
  does to a unit. What the fight between creatures takes off a unit is set, not dealt (`{:set_health, ...}`): a blow with no player behind it
  would put the unit in combat with nobody, and it would run home. Every unit is spawned and taken away here too, as the
  client alone knows the rows' visibility prerequisites (25967, 26054). The blows come from `Fight`, the places, waves and numbers from `Plan`.

  A unit of the Strain or an Anti-Primal whose last opponent dies runs home as any creature does, and keeps its wounds (`keeps_wounds: true`):
  one player alone would otherwise begin again with every death (designed).

  The battle counts who takes part in it (`Defenders`), and only them: a wave is as big as they are many, a round in which nobody has fought
  when its last wave comes is lost, and when the battle is won they are rewarded, wherever in the zone they are.
  """
  use BezgelorWorld.Script, public_event: 523, name: "GuardiansOfTheGrove.Battle"

  require Logger

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.AdventureChain
  alias BezgelorWorld.Scripts.GuardiansOfTheGrove.{Defenders, Fight, Plan}

  @event 523

  # -- objectives
  @build_timer 2392
  @plant 2582
  @summon_specials 2440
  @protect_specials 2598
  @phase_holder 2415
  # Quest 9200's objective, "Defend the Tree of Life against the Strain by repelling their attack, or cleansing it of corruption"
  @quest_objective 17_625

  # -- the client's lines
  @begun 529_721
  @build_one 530_669
  @special_lines [530_665, 530_666, 530_667]
  @rest_panel 529_712
  @rest_lines [570_976, 570_977, 570_978]
  @remnants 530_266
  @tree_attacked 527_429
  @tree_taken 529_727
  @taunts [529_728, 529_729, 529_730, 529_731]
  @retake_lines [570_959, 570_960, 570_961]
  @interrupted 570_751

  # The seed's use, whose bar goes with the choice; and the event's own "Tree-jection" (its caster stands by the tree, Creature2 58368).
  @seed_use 61_239
  @ejection 64_928
  @ejector 58_368

  @tick_ms 2_000
  @opening_ms 1_500
  # Between the last seed planted and the first round (designed).
  @planted_ms 10_000
  # Between the failed attack's blast and the event's end: the cast's own 8 s.
  @ejection_ms 8_000
  # How near a seed a player stands who chose no other (the grow spells' own range).
  @grow_range 10.0
  # How far a hunter of the Strain looks for a player (designed), and how far it follows.
  @hunt_range 60.0
  @panel_ms 8_000

  @still %{passive: true, stationary: true}

  @impl true
  def on_load(_ctx) do
    state = %{
      phase: :build,
      # {quadrant, i} => %{form: nil | :offensive | :defensive | :special, status: :seed | :grown | :empty}
      slots: Map.new(Plan.seeds(), fn {slot, _} -> {slot, %{form: nil, status: :seed}} end),
      # the wave that came last, and those still walking in: guid => when it is there
      wave: 0,
      arrivals: %{},
      orders: %{},
      specials?: false,
      attacked?: false,
      # who takes part, and whether anybody has fought in this round
      defenders: Defenders.new(),
      fought?: false,
      # the characters who have struck down a unit since the last turn
      killers: [],
      # how many Anti-Primals an attack phase began with
      anti_primals: 0
    }

    {Enum.map(Plan.seeds(), &seed/1) ++
       Enum.flat_map(Plan.primals(), &primal/1) ++
       [{:timer, :opening, @opening_ms}, {:timer, :tick, @tick_ms}], state}
  end

  # Whatever ended the event takes its units along (a corpse is left to decay: its killer may still loot it).
  @impl true
  def on_unload(ctx), do: for({_tag, unit} <- units(ctx), do: {:despawn, unit.guid})

  # -- a seed's form is chosen --------------------------------------------------------------------

  @impl true
  def on_signal(:grow, %{player: player, form: form} = choice, ctx) do
    s = state(ctx)

    with true <- may_grow?(s.phase, form),
         {_quadrant, _i} = slot <- chosen_seed(choice, ctx) do
      s = grown(s, slot, form)
      s = %{s | defenders: Defenders.planted(s.defenders, character(player, ctx), now(ctx))}

      {grow(slot, form) ++
         [{:remove_aura, player, @seed_use}] ++
         for(id <- counters(s.phase, form), do: {:public_event, :advance, @event, id, 1}), s}
    else
      _ -> :ok
    end
  end

  # A unit's list of threat goes with its life, so whoever strikes one down between two turns is noted here for the next.
  def on_signal(:killed, %{killer: killer}, ctx) do
    s = state(ctx)

    if character = character(killer, ctx),
      do: {[], %{s | killers: [character | s.killers]}},
      else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # "This is the only time during the battle you can form a sproutling into a Special Sproutling" (530665, the first build phase).
  defp may_grow?(:build, _form), do: true
  defp may_grow?({:rest, _n}, form), do: form in [:offensive, :defensive]
  defp may_grow?(_phase, _form), do: false

  defp counters(:build, :special), do: [@summon_specials, @plant]
  defp counters(:build, _form), do: [@plant]
  defp counters({:rest, n}, _form), do: [Plan.objectives(n).seeds]

  # The seed the choice is for: the one the spell reached, else the player's target, else the nearest within the spell's range.
  defp chosen_seed(%{player: guid, targets: targets}, ctx) do
    with %{} = player <- player(ctx, guid) do
      seeds = for {{:seed, slot}, unit} <- units(ctx), do: Map.put(unit, :slot, slot)
      wanted = targets ++ [player.target]

      case Enum.find(seeds, &(&1.guid in wanted)) ||
             Fight.nearest(seeds, player.position, @grow_range) do
        nil -> nil
        seed -> seed.slot
      end
    end
  end

  defp grown(s, slot, form), do: put_in(s.slots[slot], %{form: form, status: :grown})

  defp grow(slot, form), do: [{:despawn, {:spawned, {:seed, slot}}} | sproutling(slot, form)]

  # -- the timers ------------------------------------------------------------------------------------

  @impl true
  def on_timer(:opening, _data, ctx),
    do:
      panel(ctx, @begun) ++
        panel(ctx, @build_one, :urgent) ++
        for(line <- @special_lines, action <- caretaker(ctx, [line]), do: action)

  # Every seed is planted: the first round comes.
  def on_timer(:planted, _data, ctx),
    do:
      if(state(ctx).phase == :build,
        do: [{:public_event, :succeed, @event, @build_timer}],
        else: :ok
      )

  def on_timer(:wave, _data, ctx) do
    case state(ctx) do
      %{phase: {:defend, n}} = s -> wave(n, s.wave + 1, s, ctx)
      _ -> :ok
    end
  end

  def on_timer(:tick, _data, ctx) do
    {actions, s} = tick(state(ctx).phase, ctx)
    {[{:timer, :tick, @tick_ms} | actions], s}
  end

  def on_timer(:ejected, _data, _ctx), do: [{:public_event, :complete, @event, :failure}]
  def on_timer(_name, _data, _ctx), do: :ok

  # -- the client's timers and counts move the battle on ---------------------------------------------

  @impl true
  def on_objective_status(objective, _count, ctx),
    do: moved_on(state(ctx).phase, objective, AdventureChain.status(ctx, @event, objective), ctx)

  defp moved_on(:build, @plant, :succeeded, _ctx), do: [{:timer, :planted, @planted_ms}]
  defp moved_on(:build, @build_timer, :succeeded, ctx), do: defend(1, ctx)

  defp moved_on({phase, n}, objective, status, ctx) do
    case {phase, objective, status} do
      {:defend, id, :succeeded} ->
        if id == Plan.objectives(n).defend, do: won_round(n, ctx), else: :ok

      {:attack, id, :succeeded} ->
        if id == Plan.objectives(n).attack, do: rest(n + 1, state(ctx), ctx), else: :ok

      {:attack, id, :failed} ->
        if id == Plan.objectives(n).attack, do: ejected(ctx), else: :ok

      {:rest, id, :succeeded} ->
        if id == Plan.objectives(n).rest, do: defend(n, ctx), else: :ok

      _ ->
        :ok
    end
  end

  defp moved_on(_phase, _objective, _status, _ctx), do: :ok

  # -- a defend phase --------------------------------------------------------------------------------

  defp defend(n, ctx) do
    objectives = Plan.objectives(n)
    {planted, s} = plant_the_rest(state(ctx))

    specials? =
      Enum.any?(s.slots, fn {_, slot} -> slot.form == :special and slot.status == :grown end)

    s = %{
      s
      | phase: {:defend, n},
        wave: 0,
        arrivals: %{},
        orders: %{},
        attacked?: false,
        fought?: false,
        killers: [],
        specials?: s.specials? or specials?
    }

    Logger.info(
      "[PublicEvent] Guardians of the Grove: defend phase #{n}, #{size(s, ctx)} of #{length(members(ctx))} players take part",
      zone_id: Plan.world()
    )

    # (the challenge to summon Special Sproutlings has had its phase; the one to protect them starts with the first round)
    challenges =
      cond do
        n > 1 ->
          []

        specials? ->
          [{:public_event, :deactivate, @event, @summon_specials} | bar(@protect_specials, 100)]

        true ->
          [{:public_event, :deactivate, @event, @summon_specials}]
      end

    {planted ++
       challenges ++
       seeds_done(n) ++
       [{:public_event, :activate, @event, objectives.defend}] ++
       bar(objectives.onslaught, 0) ++
       bar(objectives.primals, 100) ++
       Enum.flat_map(Plan.quadrants(), &bar(Plan.health_bar(n, &1), 100)) ++
       panel(ctx, objectives.call, :urgent) ++
       [{:timer, :wave, Plan.first_wave_ms()}], s}
  end

  # The count of seeds goes from the tracker with its phase (nothing when every one was planted: it is done).
  defp seeds_done(1), do: [{:public_event, :deactivate, @event, @plant}]
  defp seeds_done(n), do: [{:public_event, :deactivate, @event, Plan.objectives(n).seeds}]

  # "Any seed not manually grown will be automatically grown into a random sproutling type"; in a rest "automatically restored to their
  # previous forms".
  defp plant_the_rest(s) do
    for {slot, %{status: :seed, form: was}} <- s.slots, reduce: {[], s} do
      {actions, s} ->
        form = was || Enum.random([:offensive, :defensive, :special])
        {actions ++ grow(slot, form), grown(s, slot, form)}
    end
  end

  defp wave(n, k, s, ctx) do
    last? = k >= Plan.waves_per_round()
    size = size(s, ctx)
    standing = ctx |> primals() |> Enum.map(& &1.quadrant) |> Enum.uniq() |> Enum.shuffle()
    wave = Plan.wave(n, k, size, standing)

    came =
      for {quadrant, kinds} <- wave, {kind, i} <- Enum.with_index(kinds) do
        [start | way] = Plan.approach(quadrant, i)
        creature = Plan.strain(kind)
        tag = {:strain, {n, k}, quadrant, i}
        pace = Plan.speed(creature)

        {{tag, travel_ms([start | way], pace)},
         [
           {:spawn, creature, start,
            %{
              tag: tag,
              level: Plan.level(),
              ground: true,
              keeps_wounds: true,
              script_data: %{kind: kind}
            }},
           {:set_leash, {:spawned, tag}, @hunt_range},
           {:move_path, {:spawned, tag}, way, pace}
         ] ++
           if(kind == :breaker,
             do: [{:set_max_health, {:spawned, tag}, Plan.breaker_health(size)}],
             else: []
           )}
      end

    warnings =
      for {quadrant, kinds} <- wave,
          kind <- Enum.uniq(kinds),
          [_ | _] = lines <- [Plan.warning_lines(kind, quadrant)] do
        panel(ctx, Enum.random(lines), :urgent)
      end

    # Constructs come with every other wave, a Grove Protector where a Grove-Breaker does (designed).
    constructs =
      for {quadrant, kinds} <- wave, rem(k, 2) == 0 or :breaker in kinds do
        construct(if(:breaker in kinds, do: :protector, else: :defender), {n, k}, quadrant)
      end

    arrivals = came |> Enum.map(&elem(&1, 0)) |> Kernel.++(Enum.map(constructs, &elem(&1, 0)))

    s = %{
      s
      | wave: k,
        arrivals:
          Map.merge(s.arrivals, Map.new(arrivals, fn {tag, ms} -> {tag, now(ctx) + ms} end))
    }

    next = if last?, do: panel(ctx, @remnants), else: [{:timer, :wave, Plan.wave_ms()}]
    {Enum.flat_map(came ++ constructs, &elem(&1, 1)) ++ List.flatten(warnings) ++ next, s}
  end

  defp construct(kind, wave, quadrant) do
    [start | way] = Plan.construct_path(quadrant)
    creature = Plan.construct(kind)
    tag = {:construct, wave, quadrant}
    pace = Plan.speed(creature)

    {{tag, travel_ms([start | way], pace)},
     [
       {:spawn, creature, start, %{tag: tag, level: Plan.level(), keep_height: true}},
       {:set_flags, {:spawned, tag}, %{passive: true}},
       {:move_path, {:spawned, tag}, way, pace}
     ]}
  end

  defp travel_ms(points, pace) do
    points
    |> Enum.zip(tl(points))
    |> Enum.map(fn {a, b} -> Fight.dist(a, b) end)
    |> Enum.sum()
    |> then(&round(&1 / pace * 1000))
  end

  # A turn of the fight, then the bars it leaves behind.
  defp tick({:defend, n}, ctx) do
    s = state(ctx)
    field = field(ctx)
    objectives = Plan.objectives(n)
    {actions, s} = fight(field, s, ctx)
    {fallen, s} = fallen(field.sproutlings, s, ctx)
    primals = primals(ctx)
    share = share(primals, length(Plan.primals()))

    bars =
      [
        set(objectives.primals, share),
        set(objectives.onslaught, cleared(field.strain, n, s.wave))
      ] ++
        Enum.flat_map(Plan.quadrants(), &quadrant_bar(&1, n, primals)) ++
        special_bar(field.sproutlings, s)

    {warned, s} =
      if share < 100 and not s.attacked?,
        do: {panel(ctx, @tree_attacked), %{s | attacked?: true}},
        else: {[], s}

    cond do
      # (nobody has fought by the time its last wave comes: the tree is not held by itself)
      primals == [] or (s.wave >= Plan.waves_per_round() and not s.fought?) ->
        {lost, s} = lost_round(n, s, ctx)
        {actions ++ fallen ++ bars ++ lost, s}

      s.wave >= Plan.waves_per_round() and field.strain == [] ->
        {actions ++ fallen ++ bars ++ [{:public_event, :succeed, @event, objectives.defend}], s}

      true ->
        {actions ++ fallen ++ bars ++ warned, s}
    end
  end

  defp tick({:attack, n}, ctx) do
    s = state(ctx)
    field = field(ctx)
    objectives = Plan.objectives(n)
    {actions, s} = fight(field, s, ctx)

    if field.anti_primals == [] do
      {actions ++
         [
           {:public_event, :succeed, @event, objectives.anti},
           {:public_event, :succeed, @event, objectives.attack}
         ], s}
    else
      {actions ++ [set(objectives.anti, 100 - share(field.anti_primals, s.anti_primals))], s}
    end
  end

  defp tick(_phase, ctx), do: {[], state(ctx)}

  defp fight(field, s, ctx) do
    turn = Fight.turn(field, s.orders)
    foes = field.strain ++ field.anti_primals

    {defenders, fighters} =
      Defenders.fought(s.defenders, threat(foes, ctx), s.killers, casts(ctx), now(ctx))

    hunts =
      for guid <- turn.hunts, unit = Enum.find(field.strain, &(&1.guid == guid)) do
        {:engage, guid,
         ctx |> Context.players_in_range(unit.position, @hunt_range) |> Enum.map(& &1.guid)}
      end

    {for({guid, position, pace} <- turn.moves, do: {:move_to, guid, position, pace}) ++
       hunts ++
       wounds(turn.hits, foes, :strain) ++
       wounds(turn.hits, field.sproutlings ++ field.primals ++ field.constructs, :grove),
     %{
       s
       | orders: turn.orders,
         defenders: defenders,
         killers: [],
         fought?: s.fought? or fighters != []
     }}
  end

  # (one that runs home from a fight cannot be wounded, by anybody: `Creatures.refusal/1`)
  defp wounds(hits, units, side) do
    for %{ai_state: ai_state} = unit when ai_state != :evade <- units,
        amount = hits[unit.guid],
        left = Fight.left(unit, amount, side),
        left != unit.health,
        do: {:set_health, unit.guid, left}
  end

  # What the players have done to these units, or for those who fight them: the threat they have there.
  defp threat(units, ctx) do
    for unit <- units,
        {guid, n} <- Context.threat(ctx, unit.guid),
        character = character(guid, ctx),
        into: %{},
        do: {{unit.guid, character}, n}
  end

  # When each player in the zone last cast something themselves.
  defp casts(ctx),
    do:
      Map.new(Context.players(ctx), fn player ->
        {character(player), Context.own_cast_at(ctx, player.guid)}
      end)

  # The sproutlings that stood and stand no more: their quadrant's line, and their place (an Offensive or Defensive one is a seed again at the
  # next rest, a Special one's stays empty).
  defp fallen(sproutlings, s, ctx) do
    standing = MapSet.new(sproutlings, & &1.slot)

    for {{quadrant, _} = slot, %{status: :grown} = place} <- s.slots,
        slot not in standing,
        reduce: {[], s} do
      {actions, s} ->
        {actions ++ panel(ctx, Plan.fallen_line(quadrant)),
         put_in(s.slots[slot], %{place | status: :empty})}
    end
  end

  # A quadrant's bar; one that has lost its last primal is lost for the round.
  defp quadrant_bar(quadrant, n, primals) do
    bar = Plan.health_bar(n, quadrant)

    case share(Enum.filter(primals, &(&1.quadrant == quadrant)), 4) do
      0 -> [set(bar, 0), {:public_event, :fail, @event, bar}]
      share -> [set(bar, share)]
    end
  end

  # "Protect Special Sproutlings for the battle's duration": the health of those that were grown.
  defp special_bar(_sproutlings, %{specials?: false}), do: []

  defp special_bar(sproutlings, s) do
    grown = Enum.count(s.slots, fn {_, slot} -> slot.form == :special end)

    case share(Enum.filter(sproutlings, &(&1.form == :special)), grown) do
      0 -> [set(@protect_specials, 0), {:public_event, :fail, @event, @protect_specials}]
      share -> [set(@protect_specials, share)]
    end
  end

  # The waves of round `n` that are destroyed, in percent of all that come.
  defp cleared(strain, n, came) do
    here = strain |> Enum.map(& &1.wave) |> Enum.uniq() |> Enum.count(&match?({^n, _}, &1))
    div(100 * (came - here), Plan.waves_per_round())
  end

  # The health of `units` in percent of that of `count` of them, at least 1 while one lives.
  defp share([], _count), do: 0

  defp share([%{max_health: full} | _] = units, count),
    do: (100 * Enum.sum(Enum.map(units, & &1.health)) / (full * count)) |> ceil() |> min(100)

  # -- a round's end ----------------------------------------------------------------------------------

  defp won_round(n, ctx) do
    objectives = Plan.objectives(n)

    over =
      for id <- [objectives.onslaught, objectives.primals | standing_bars(n, ctx)],
          do: {:public_event, :succeed, @event, id}

    # (a sproutling may have fallen since the last turn)
    {fallen, s} = fallen(field(ctx).sproutlings, state(ctx), ctx)
    {next, s} = if n < Plan.last_round(), do: rest(n + 1, s, ctx), else: victory(s, ctx)
    {over ++ fallen ++ next, s}
  end

  defp standing_bars(n, ctx),
    do:
      for(
        quadrant <- ctx |> primals() |> Enum.map(& &1.quadrant) |> Enum.uniq(),
        do: Plan.health_bar(n, quadrant)
      )

  defp victory(s, ctx) do
    s = %{s | phase: :over}

    specials =
      for {{:sproutling, slot}, _} <- units(ctx), s.slots[slot].form == :special, do: slot

    # Those who took part, wherever they are in the zone now.
    rewarded =
      for player <- Context.players(ctx),
          character = character(player),
          Defenders.took_part?(s.defenders, character),
          into: %{},
          do: {character, player.guid}

    Logger.info(
      "[PublicEvent] Guardians of the Grove won, #{length(specials)} Special Sproutlings stand, #{map_size(rewarded)} players took part",
      zone_id: Plan.world()
    )

    {for(
       {_character, guid} <- rewarded,
       do: {:advance_objective, guid, @quest_objective, 1}
     ) ++
       if(specials == [], do: [], else: [{:public_event, :succeed, @event, @protect_specials}]) ++
       [
         {:public_event, :rewarded, @event, rewarded},
         {:public_event, :thresholds, @event, Plan.thresholds(length(specials))},
         {:public_event, :succeed, @event, @phase_holder}
       ], s}
  end

  # The last primal fell, or nobody fought for them: the Strain has the tree. The first two rounds have a second chance, the third has none.
  defp lost_round(n, s, ctx) do
    objectives = Plan.objectives(n)

    Logger.info("[PublicEvent] Guardians of the Grove: defend phase #{n} lost",
      zone_id: Plan.world()
    )

    failed =
      for id <- [
            objectives.onslaught,
            objectives.primals,
            objectives.defend | standing_bars(n, ctx)
          ],
          do: {:public_event, :fail, @event, id}

    if n < Plan.last_round() do
      {attack, s} = attack(n, s, ctx)
      {failed ++ attack, s}
    else
      {failed ++ [{:public_event, :complete, @event, :failure}], %{s | phase: :over}}
    end
  end

  # -- an attack phase ---------------------------------------------------------------------------------

  # "If the Strain takes the tree, you must take it back from outside the grove with help from Eldan constructs, but no sproutlings" (569313).
  defp attack(n, s, ctx) do
    objectives = Plan.objectives(n)
    standing = Plan.anti_primals(size(s, ctx))

    anti_primals =
      for {{quadrant, i}, position} <- Plan.primals(), i <= standing[quadrant] do
        tag = {:anti_primal, {quadrant, i}}

        [
          {:spawn, Plan.anti_primal(), position,
           %{tag: tag, level: Plan.level(), keeps_wounds: true}},
          {:set_flags, {:spawned, tag}, %{stationary: true}}
        ]
      end

    guards =
      for {quadrant, count} <- standing, i <- 1..count//1 do
        position = Plan.around(Plan.quadrant_centre(quadrant), 9.0, 45 + 360 * i / count)
        tag = {:strain, {n, :guard}, quadrant, i}

        # (it follows as far as it looks: with a shorter leash it ran out for a player and home again, over and over)
        [
          {:spawn, Plan.strain(:striker), position,
           %{
             tag: tag,
             level: Plan.level(),
             ground: true,
             keeps_wounds: true,
             script_data: %{kind: :striker}
           }},
          {:set_leash, {:spawned, tag}, @hunt_range}
        ]
      end

    constructs =
      for quadrant <- Plan.quadrants(), do: construct(:protector, {n, :attack}, quadrant)

    arrivals = Map.new(constructs, fn {{tag, ms}, _} -> {tag, now(ctx) + ms} end)

    s = %{
      s
      | phase: {:attack, n},
        arrivals: arrivals,
        orders: %{},
        killers: [],
        anti_primals: length(anti_primals)
    }

    {off(ctx, [:strain, :construct, :sproutling, :primal]) ++
       [{:cancel_timer, :wave}] ++
       List.flatten(anti_primals) ++
       List.flatten(guards) ++
       Enum.flat_map(constructs, &elem(&1, 1)) ++
       [{:public_event, :activate, @event, objectives.attack}] ++
       bar(objectives.anti, 0) ++
       panel(ctx, @tree_taken, :urgent) ++
       [{:yell, {:spawned, {:anti_primal, {:green, 1}}}, Enum.map(@taunts, &{:text_id, &1})}] ++
       caretaker(ctx, @retake_lines), s}
  end

  # The attack's time is up: the blast of dark energy throws the attackers back, and the battle is lost.
  defp ejected(ctx) do
    s = %{state(ctx) | phase: :over}

    {[{:cast, {:creature_id, @ejector}, @ejection, :self, [visual_only: true]}] ++
       panel(ctx, @interrupted, :urgent) ++ [{:timer, :ejected, @ejection_ms}], s}
  end

  # -- a rest -------------------------------------------------------------------------------------------

  defp rest(n, s, ctx) do
    objectives = Plan.objectives(n)
    here = units(ctx)

    # Every primal is back at full health, and so is every sproutling that stood when the round ended (designed).
    primals =
      for {place, _} = at <- Plan.primals() do
        if unit = here[{:primal, place}], do: [healed(unit)], else: primal(at)
      end

    standing =
      for {slot, %{status: :grown, form: form}} <- s.slots do
        if unit = here[{:sproutling, slot}], do: [healed(unit)], else: sproutling(slot, form)
      end

    fallen = for {slot, %{status: :empty, form: form}} <- s.slots, form != :special, do: slot
    slots = Enum.reduce(fallen, s.slots, fn slot, slots -> put_in(slots[slot].status, :seed) end)

    {off(ctx, [:strain, :construct, :anti_primal]) ++
       [{:cancel_timer, :wave}] ++
       List.flatten(primals) ++
       List.flatten(standing) ++
       Enum.map(fallen, &seed({&1, Plan.seed_place(&1)})) ++
       [{:public_event, :activate, @event, objectives.rest}] ++
       if(fallen == [],
         do: [],
         else: [{:public_event, :activate, @event, {objectives.seeds, length(fallen)}}]
       ) ++
       panel(ctx, @rest_panel) ++
       panel(ctx, objectives.build, :urgent) ++
       caretaker(ctx, @rest_lines),
     %{s | phase: {:rest, n}, slots: slots, arrivals: %{}, orders: %{}}}
  end

  defp healed(unit), do: {:set_health, unit.guid, {:pct, 100}}

  # -- units ---------------------------------------------------------------------------------------------

  defp seed({slot, position}), do: {:spawn, Plan.seed(), position, %{tag: {:seed, slot}}}

  defp primal({place, position}) do
    [
      {:spawn, Plan.primal(), position, %{tag: {:primal, place}, level: Plan.level()}},
      {:set_flags, {:spawned, {:primal, place}}, @still}
    ]
  end

  defp sproutling(slot, form) do
    tag = {:sproutling, slot}

    [
      {:spawn, Plan.sproutling(form), Plan.seed_place(slot), %{tag: tag, level: Plan.level()}},
      {:set_flags, {:spawned, tag}, @still}
    ]
  end

  # This script's living units, by their tag (each has one unit alive at a time). A seed is a prop: it stands while it is there.
  defp units(ctx) do
    for {tag, guids} <- ctx.spawned,
        guid <- guids,
        %{} = unit <- [Context.creature(ctx, guid)],
        unit.alive? or elem(tag, 0) == :seed,
        into: %{},
        do: {tag, unit}
  end

  defp primals(ctx),
    do:
      for({{:primal, {quadrant, _}}, unit} <- units(ctx), do: Map.put(unit, :quadrant, quadrant))

  # What `Fight` works on.
  defp field(ctx) do
    s = state(ctx)

    for {tag, unit} <- units(ctx),
        reduce: %{strain: [], sproutlings: [], primals: [], constructs: [], anti_primals: []} do
      field ->
        # (the clock is the BEAM's, which is below 0: a unit without an arrival has none to wait for)
        arrives = s.arrivals[tag]
        walking? = arrives != nil and arrives > now(ctx)

        case tag do
          {:strain, wave, quadrant, _} ->
            unit =
              Map.merge(unit, %{
                kind: kind(unit.creature_id),
                quadrant: quadrant,
                wave: wave,
                walking?: walking?,
                # (one that runs home from a fight goes on when it is there)
                busy?: unit.ai_state in [:combat, :evade]
              })

            %{field | strain: [unit | field.strain]}

          {:sproutling, {quadrant, _} = slot} ->
            unit = Map.merge(unit, %{quadrant: quadrant, slot: slot, form: s.slots[slot].form})
            %{field | sproutlings: [unit | field.sproutlings]}

          {:primal, {quadrant, _}} ->
            %{field | primals: [Map.put(unit, :quadrant, quadrant) | field.primals]}

          {:construct, _, _} ->
            %{field | constructs: [Map.put(unit, :walking?, walking?) | field.constructs]}

          {:anti_primal, _} ->
            %{field | anti_primals: [unit | field.anti_primals]}

          _ ->
            field
        end
    end
  end

  defp kind(creature_id), do: Enum.find(Plan.strain_kinds(), &(Plan.strain(&1) == creature_id))

  # Take away the living units of these kinds.
  defp off(ctx, kinds),
    do: for({tag, unit} <- units(ctx), elem(tag, 0) in kinds, do: {:despawn, unit.guid})

  # -- players ---

  # How many the battle is for: those in the event who take part.
  defp size(s, ctx) do
    here = ctx |> members() |> Enum.map(&character(&1, ctx))
    Defenders.count(s.defenders, here, now(ctx))
  end

  # A player's character id (nil for a guid that is no player's in the zone).
  defp character(guid, ctx) do
    with %{} = player <- player(ctx, guid), do: character(player)
  end

  defp character(player), do: player.character_id || player.guid

  # -- objectives and lines ---------------------------------------------------------------------------------

  # An objective whose bar runs to 100, opened at `percent`.
  defp bar(id, percent), do: [{:public_event, :activate, @event, {id, 100}}, set(id, percent)]

  defp set(id, percent), do: {:public_event, :set, @event, {id, percent}}

  defp members(ctx) do
    case BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event] do
      %{members: members} -> Map.keys(members)
      _ -> []
    end
  end

  defp panel(ctx, text, type \\ :informational),
    do:
      for(
        guid <- members(ctx),
        do: {:packet, guid, ServerStoryPanelCustomShow.new(type, text, duration_ms: @panel_ms)}
      )

  # A line of the Caretaker's, with its portrait.
  defp caretaker(ctx, lines) do
    line = Enum.random(lines)
    for guid <- members(ctx), do: {:talking_head, guid, {:text, line, Plan.caretaker()}}
  end
end
