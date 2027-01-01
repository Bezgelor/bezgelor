defmodule BezgelorWorld.Scripts.RedmoonTerror do
  @moduledoc """
  The Redmoon Terror (world 3032, 20-player raid): the map script, one per instance. Research:
  `docs/raids/redmoon-terror.md`; data: `redmoon-terror.json` (spawns, the bosses', minibosses', units' and
  trash encounter blocks) and `public_event_dungeons.json` (event 705). Build notes:
  `docs/research/2026-10-13-redmoon-terror.md`.

    * **Public event 705** "Redmoon Terror" (derived) for every player of the instance. The order is the public
      record's (reference): Chief Warden Lockjaw (4590), Swabbie Ski'Li (4558), the Robomination (4549), the
      Redmoon Engineers (4550), Mordechai (4554), the seven turrets on the deck (4555) and Star-Eater (4556),
      the Starmap (4620), Laveka (4621). The minibosses, the progress steps and the challenges are bonus
      objectives, in any order.
    * **The Brig** (reference: "Fight your way through the Brig", 10 kills, then "Defeat Chief Warden Lockjaw to
      escape the Brig"): Lockjaw can't be hurt (his own spell, "Shielded", Spell4 87556) until ten of the Brig's
      creatures are dead (designed).
    * **Getting around** (designed; the progression teleporters of the client, Spell4 87891-87896, are
      reproduced by a Teleportation Console, Creature2 75655 "Progression Initializer", at the start and in the
      hub): activating it sends the player to the next destination he has unlocked (WorldLocation2 of the
      teleporters, derived), and a Teleport Panel (75656 "Return to Hub", derived) at each destination
      takes him back to the hub. Destinations open with the boss before them.
    * **The Starmap**: the Navigation Core (73622, a holo panel) starts the simulation when a player activates
      it (Spell4 85595 "Engage Simulation" despawns it): Alpha Cassus (66154) and the three planets appear.
    * **Challenges** (derived objectives, script-held): Immortal (5280-5286: a death while the boss is engaged);
      the held ones succeed when their boss dies unless failed (the Robomination's arms 5349, Engine Heat 5350,
      Mordechai's four minutes 5351, Star-Eater's Supernova 5352, the Starmap's impacts 5353); the earned
      ones when their feat is done (Swabbie's 20 Risen 5348, Laveka's 25 Apparitions 5354). The bosses' scripts
      fail or earn them by signal (`challenge_failed`, `challenge_earned`).
    * **The end**: Laveka's death completes 4621 and the event, opens a Getaway Ship (Creature2 75507, the
      exit) near her room and emits `instance.completed` per player.

  The raid lockout (weekly; any boss or miniboss kill saves) is the instance manager's: every encounter of
  the data saves on its kill.

  Logging `[Raid]`; events `encounter.*`, `instance.completed`.
  """
  use BezgelorWorld.Script, map: 3032

  require Logger

  alias BezgelorWorld.Script.Context

  @event 705
  @world 3032

  @console 75_655
  @panel 75_656
  @exit_portal 75_507
  @instance_portal 14
  @holo 73_622
  @sun 66_154
  @planets [{66_155, 20.0, 0.0}, {66_165, 40.0, 2.094}, {66_166, 60.0, 4.189}]

  @start {51.9, 732.1, -298.8}
  @hub {-35.6, 626.3, -268.8}
  @console_start_at {55.9, 732.1, -294.8}
  @console_hub_at {-31.6, 626.3, -264.8}
  @exit_start_at {59.9, 732.1, -290.8}
  @exit_end_at {-723.7, 186.8, -225.0}
  @starmap_at {-76.78, -95.0, 356.81}

  @lockjaw 75_214
  @brig_kills [72_895, 72_892, 72_894, 75_210]
  @brig_needed 10

  @cannon_arm 66_084
  @flailing_arm 66_083
  @apparition 65_998
  @apparitions_needed 25
  @apparitions_window_ms 15_000
  @mordechai_ms 240_000

  # destinations of the console: key, name, position (derived WorldLocation2 of the teleporters), unlocked by
  @destinations [
    {:hub, "the Teleportation Hub", {-35.6, 626.3, -268.8}, nil},
    {:shredder, "the Shredder", {88.6, 619.0, -681.6}, "chief_warden_lockjaw"},
    {:robomination, "the Bowels of the Ship", {90.4, -151.9, -1407.7}, "swabbie_skili"},
    {:engineers, "the Main Engineering Core", {311.8, -200.6, -748.6}, "robomination"},
    {:crew, "the Crew Quarters", {195.8, -193.2, -685.9}, "engineers"},
    {:mordechai, "Mordechai's Airlock", {108.9, 354.0, 224.9}, "engineers"},
    {:star_eater, "the Bridge", {-4.8, 203.3, 1001.5}, "mordechai_redmoon"},
    {:starmap, "the Navigation Core", {-257.4, -107.0, 317.7}, "star_eater"},
    {:medbay, "the Medbay", {-297.1, 226.9, 262.1}, "starmap"},
    {:laveka, "Laveka's Lair", {-671.6, 198.7, -95.2}, "starmap"}
  ]

  def public_event, do: @event
  def destinations, do: @destinations
  def start_at, do: @start

  # Designed release points, not verified retail resurrection sites. Follow event 705
  # (docs/raids/redmoon-terror.md, route 0-10). Stay in Engineering through the
  # crew quarters and elevator. The Bridge (53212) is surrounded by officers and
  # lacks a walkable exit; the Navigation Core (53213) intersects a room prop.
  # After the Starmap the console already offers PTR 51550, 178 m from Laveka.
  @route [
    {"chief_warden_lockjaw", :hub},
    {"swabbie_skili", :robomination},
    {"robomination", :engineers},
    {"engineers", :engineers},
    {"mordechai_redmoon", :mordechai},
    {"star_eater", :mordechai},
    {"starmap", :laveka}
  ]

  @doc "Latest earned console landing, shared by all raid difficulties."
  def checkpoint(%{stage: stage}) when stage > 0 and stage <= length(@route) do
    {_, key} = Enum.at(@route, stage - 1)
    {^key, name, position, _} = List.keyfind(@destinations, key, 0)
    {:ok, %{world_id: @world, position: position, rotation: {0.0, 0.0, 0.0}}, name}
  end

  def checkpoint(_run), do: nil

  defp advance(run, boss) do
    case Enum.at(@route, run.stage) do
      {^boss, _} -> %{run | stage: run.stage + 1}
      _ -> run
    end
  end

  @doc """
  The bosses, from the data (`redmoon-terror.json`, each encounter's `objectives` block): encounter id =>
  `%{order, kill, immortal, held, earned, before, creatures}`. The event's objective ids live in the data (#242).
  """
  def bosses do
    for %{"role" => "boss", "id" => id, "objectives" => o} = e <- encounters(), into: %{} do
      challenges = o["challenges"] || %{}

      {id,
       %{
         order: e["order"],
         kill: o["kill"],
         immortal: o["immortal"],
         held: for({_, %{"id" => c, "mode" => "held"}} <- challenges, do: c),
         earned: for({_, %{"id" => c, "mode" => "earned"}} <- challenges, do: c),
         before: for(%{"id" => b, "amount" => n} <- o["before"] || [], do: {b, n}),
         creatures: e["defeated_by"] || Map.values(e["creature_id"])
       }}
    end
  end

  @doc "The minibosses, from the data: encounter id => `[{objective, progress}]`."
  def minibosses do
    for %{"role" => "miniboss", "id" => id} = e <- encounters(), into: %{} do
      {id, [{e["objective_id"], e["progress"] || 1} | for(x <- e["extra_objectives"] || [], do: {x, 1})]}
    end
  end

  @doc "The objective of a boss's challenge (`key`: \"arms\", \"time\", ...) or meter, from the data."
  def objective(boss, key) do
    o = Enum.find_value(encounters(), &if(&1["id"] == boss, do: &1["objectives"]))
    get_in(o, ["challenges", key, "id"]) || get_in(o, ["meters", key])
  end

  defp encounters, do: BezgelorData.Instances.for_world(@world)["encounters"]

  @doc "Whether a kill of Mordechai `elapsed_ms` after the pull is too slow for challenge 5351 (under four minutes)."
  def too_slow?(elapsed_ms), do: elapsed_ms >= @mordechai_ms

  @doc "The boss id (as the JSON's `engaged` signal names it) of a Creature2 id, or nil."
  def boss_of(creature_id), do: Enum.find_value(bosses(), fn {id, b} -> if creature_id in b.creatures, do: id end)

  @impl true
  def on_load(ctx) do
    defeated = MapSet.new((Context.instance(ctx) || %{})[:defeated] || [])

    Logger.info("[Raid] Redmoon Terror #{inspect(Context.zone(ctx))}: #{MapSet.size(defeated)} encounters already defeated", zone_id: @world)

    # (in the event's order: an objective only takes progress once the one before it has succeeded)
    bosses = bosses()
    minis = minibosses()

    reopened =
      (for({objective, n} <- Map.get(minis, "chief_warden_lockjaw", []), "chief_warden_lockjaw" in defeated, do: {:public_event, :advance, @event, objective, n}) ++
         for {id, b} <- Enum.sort_by(bosses, fn {_, b} -> b.order end), id in defeated, {objective, n} <- b.before ++ [{b.kill, 1}] do
           {:public_event, :advance, @event, objective, n}
         end) ++
        for {id, objectives} <- minis, id in defeated, id != "chief_warden_lockjaw", {objective, n} <- objectives do
          {:public_event, :advance, @event, objective, n}
        end

    {[{:public_event, :start, @event}, {:timer, :seal, 500}] ++ gear() ++ reopened,
     %{
       started_at: now(ctx),
       engaged: MapSet.new(),
       engaged_at: %{},
       failed: MapSet.new(),
       earned: MapSet.new(),
       done: MapSet.new(defeated),
       stage: length(Enum.take_while(@route, fn {id, _} -> id in defeated end)),
       turrets: MapSet.new(),
       dead: MapSet.new(),
       brig: 0,
       seal_open: "chief_warden_lockjaw" in defeated,
       console: %{},
       returns: MapSet.new(),
       apparitions: [],
       simulation: "starmap" in defeated,
       deaths: 0,
       complete: false
     }}
  end

  defp gear do
    [
      {:spawn, @console, @console_start_at, %{tag: :console}},
      {:spawn, @console, @console_hub_at, %{tag: :console}},
      {:spawn, @exit_portal, @exit_start_at, %{entity_type: @instance_portal, tag: :exit}},
      {:timer, :gear_flags, 300}
    ]
  end

  @impl true
  def on_timer(:seal, _data, ctx) do
    if state(ctx).seal_open,
      do: :ok,
      else: [{:set_flags, {:creature_id, @lockjaw}, %{invulnerable: true, passive: true}}]
  end

  def on_timer(:gear_flags, _data, _ctx) do
    for tag <- [:console, :return_panel, :exit, :exit_end], reduce: [{:set_flags, {:creature_id, @holo}, %{invulnerable: true, passive: true, stationary: true}}] do
      acc -> acc ++ [{:set_flags, {:spawned, tag}, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, {:spawned, tag}, false}]
    end
  end

  def on_timer(:planet_flags, _data, _ctx) do
    for {id, _, _} <- @planets, do: {:set_flags, {:creature_id, id}, %{invulnerable: true, passive: true, stationary: true}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- signals from the encounters --------------------------------------------------------

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), data, ctx)

  defp signal("boss_engaged", data, ctx) do
    s = state(ctx)
    boss = boss_id(data)
    {[], %{s | engaged: MapSet.put(s.engaged, boss), engaged_at: Map.put_new(s.engaged_at, boss, now(ctx))}}
  end

  defp signal("boss_reset", data, ctx) do
    s = state(ctx)
    boss = boss_id(data)
    {[], %{s | engaged: MapSet.delete(s.engaged, boss), engaged_at: Map.delete(s.engaged_at, boss), apparitions: if(boss == "laveka", do: [], else: s.apparitions)}}
  end

  defp signal("challenge_failed", %{objective: objective, why: why}, ctx), do: fail(ctx, objective, why)
  defp signal("challenge_failed", %{"objective" => objective, "why" => why}, ctx), do: fail(ctx, objective, why)

  defp signal("challenge_earned", %{objective: objective}, ctx), do: earn(ctx, objective)
  defp signal("challenge_earned", %{"objective" => objective}, ctx), do: earn(ctx, objective)

  # A Teleport Panel was stepped on: back to the hub.
  defp signal("panel_used", player, _ctx) do
    {x, y, z} = @hub
    [{:push, player, {x + :rand.uniform() * 4, y, z + :rand.uniform() * 4}}]
  end

  defp signal(_name, _data, _ctx), do: :ok

  defp boss_id(%{"boss" => boss}), do: boss
  defp boss_id(%{boss: boss}), do: to_string(boss)
  defp boss_id(other), do: to_string(other)

  # -- deaths --------------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player} = player, _killer, ctx) do
    s = %{state(ctx) | deaths: state(ctx).deaths + 1}

    Enum.reduce(s.engaged, {[], s}, fn boss, {acc, st} ->
      case bosses()[boss] do
        %{immortal: immortal} ->
          {more, st} = fail(%{ctx | state: st}, immortal, "Immortal (#{boss}): #{player.name} died")
          {acc ++ more, st}

        nil ->
          {acc, st}
      end
    end)
  end

  def on_unit_death(%{type: :creature, creature_id: 75_645, guid: guid}, _killer, ctx) do
    s = state(ctx)

    if "mordechai_redmoon" in s.done,
      do: {[], %{s | turrets: MapSet.put(s.turrets, guid)}},
      else: :ok
  end

  def on_unit_death(%{type: :creature, creature_id: id}, _killer, ctx) do
    s = state(ctx)

    cond do
      id in @brig_kills and not s.seal_open ->
        brig = s.brig + 1
        Logger.info("[Raid] the Brig: #{brig}/#{@brig_needed}", zone_id: @world)

        if brig >= @brig_needed do
          Logger.info("[Raid] the Brig is cleared: Chief Warden Lockjaw can be fought", zone_id: @world)
          Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Redmoon Terror", mechanic: "brig", outcome: "cleared"})
          {[{:set_flags, {:creature_id, @lockjaw}, %{invulnerable: false, passive: false}}], %{s | brig: brig, seal_open: true}}
        else
          {[], %{s | brig: brig}}
        end

      id == @lockjaw ->
        Logger.info("[Raid] Chief Warden Lockjaw is down: the way out of the Brig opens", zone_id: @world)
        {[], advance(%{s | done: MapSet.put(s.done, "chief_warden_lockjaw")}, "chief_warden_lockjaw")}

      id == @cannon_arm ->
        flailing = Enum.filter(Context.creatures(ctx, @flailing_arm), & &1.alive?)
        if flailing != [] and "robomination" in s.engaged, do: fail(ctx, objective("robomination", "arms"), "a Cannon Arm was killed while a Flailing Arm lived"), else: :ok

      id == @apparition ->
        apparition_down(ctx)

      id == @sun ->
        boss_down(ctx, "starmap")

      id == 65_997 ->
        finish(ctx)

      id in [65_758, 65_759] ->
        dead = MapSet.put(s.dead, id)
        s = %{s | dead: dead}
        if MapSet.size(dead) == 2, do: boss_down(%{ctx | state: s}, "engineers"), else: {[], s}

      (boss = boss_of(id)) != nil ->
        boss_down(ctx, boss)

      true ->
        mini_down(ctx, id)
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # The minibosses' own kills only mark them done (their objectives are the event definition's credit).
  defp mini_down(ctx, id) do
    s = state(ctx)

    case BezgelorData.Instances.encounter_creatures(BezgelorData.Instances.for_world(@world))[id] do
      nil -> :ok
      encounter -> {[], %{s | done: MapSet.put(s.done, encounter)}}
    end
  end

  # A boss down: its held challenges that weren't failed succeed, and the earned ones.
  defp boss_down(ctx, boss) do
    s = state(ctx)

    if MapSet.member?(s.done, boss) do
      :ok
    else
      %{held: held, earned: earned, immortal: immortal} = bosses()[boss]
      time_limited = objective("mordechai_redmoon", "time")
      engaged_at = Map.get(s.engaged_at, boss)
      too_slow? = boss == "mordechai_redmoon" and engaged_at != nil and too_slow?(now(ctx) - engaged_at)

      won =
        for o <- held ++ [immortal] ++ Enum.filter(earned, &MapSet.member?(s.earned, &1)),
            not MapSet.member?(s.failed, o),
            not (too_slow? and o == time_limited),
            do: o

      Logger.info("[Raid] #{boss} defeated; challenges held: #{inspect(won)}", zone_id: @world)
      Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Redmoon Terror", mechanic: "boss_down", outcome: boss})

      despawn = if boss == "starmap", do: for({id, _, _} <- @planets, do: {:despawn, {:creature_id, id}}), else: []

      # Saved kills replay the turret objective via `before`; live kills need
      # the distinct turret deaths before Star-Eater falls.
      s = if boss == "star_eater" and MapSet.size(s.turrets) < 7, do: s, else: advance(s, boss)

      {Enum.map(won, &{:public_event, :advance, @event, &1, 1}) ++ despawn,
       %{s | engaged: MapSet.delete(s.engaged, boss), done: MapSet.put(s.done, boss)}}
    end
  end

  # Laveka's Apparitions: 25 of them within 15 s (challenge 5354).
  defp apparition_down(ctx) do
    s = state(ctx)
    t = now(ctx)
    recent = [t | Enum.filter(s.apparitions, &(t - &1 <= @apparitions_window_ms))]

    if "laveka" in s.engaged and length(recent) >= @apparitions_needed do
      {more, s2} = earn(%{ctx | state: %{s | apparitions: []}}, objective("laveka", "apparitions"))
      {more, s2}
    else
      {[], %{s | apparitions: recent}}
    end
  end

  defp earn(ctx, objective) do
    s = state(ctx)
    Logger.info("[Raid] challenge earned: #{objective}", zone_id: @world)
    {[], %{s | earned: MapSet.put(s.earned, objective)}}
  end

  defp fail(ctx, objective, why) do
    s = state(ctx)

    if MapSet.member?(s.failed, objective) or s.complete do
      {[], s}
    else
      Logger.info("[Raid] challenge lost: #{why}", zone_id: @world)
      Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Redmoon Terror", mechanic: "challenge #{objective}", outcome: "failed"})
      {[{:public_event, :fail, @event, objective}], %{s | failed: MapSet.put(s.failed, objective)}}
    end
  end

  # -- the console and the Navigation Core ---------------------------------------------------

  @impl true
  def on_activate(player, %{creature_id: @console}, kind, ctx) when kind in [:activate, :plain, :interact] do
    s = state(ctx)
    open = for {_k, _n, _p, unlock} = d <- @destinations, unlocked?(unlock, s), do: d
    idx = rem(Map.get(s.console, player.guid, -1) + 1, length(open))
    {key, name, {x, y, z}, _} = Enum.at(open, idx)
    Logger.info("[Raid] #{player.name} uses the Teleportation Console: #{name}", zone_id: @world)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Redmoon Terror", mechanic: "console", outcome: Atom.to_string(key)})

    {[
       {:whisper, {:creature_id, @console}, player.guid, "Teleporting to #{name}. Use the console again for the next destination."},
       {:push, player.guid, {x, y, z}}
     ] ++ return_panel(s, key, {x, y, z}), %{s | console: Map.put(s.console, player.guid, idx), returns: MapSet.put(s.returns, key)}}
  end

  def on_activate(player, %{creature_id: @holo}, kind, ctx) when kind in [:activate, :plain, :interact] do
    s = state(ctx)

    if s.simulation do
      :ok
    else
      Logger.info("[Raid] #{player.name} engages the Starmap simulation", zone_id: @world)
      {x, y, z} = @starmap_at

      planets =
        for {id, radius, angle} <- @planets do
          {:spawn, id, {x + radius * :math.cos(angle), y, z + radius * :math.sin(angle)}, %{tag: {:planet, id}, faction: 219, level: 50}}
        end

      {[{:despawn, {:creature_id, @holo}}, {:spawn, @sun, {x, y, z}, %{tag: :sun, faction: 1351, level: 50}}] ++ planets ++ [{:timer, :planet_flags, 400}],
       %{s | simulation: true}}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp unlocked?(nil, _s), do: true
  defp unlocked?(boss, s), do: MapSet.member?(s.done, boss)

  # A Teleport Panel at each destination, once (back to the hub).
  defp return_panel(s, key, {x, y, z}) do
    if key == :hub or MapSet.member?(s.returns, key),
      do: [],
      else: [{:spawn, @panel, {x + 6.0, y, z + 6.0}, %{tag: :return_panel}}, {:timer, :gear_flags, 300}]
  end

  # -- the end -------------------------------------------------------------------------------

  defp finish(ctx) do
    case boss_down(ctx, "laveka") do
      :ok ->
        :ok

      {actions, s} ->
        elapsed = now(ctx) - s.started_at
        Logger.info("[Raid] Laveka defeated after #{div(elapsed, 1000)} s (#{s.deaths} deaths)", zone_id: @world)

        {actions ++
           [
             {:public_event, :complete, @event, :success},
             {:spawn, @exit_portal, @exit_end_at, %{entity_type: @instance_portal, tag: :exit_end}},
             {:timer, :gear_flags, 300}
           ], %{s | complete: true}}
    end
  end

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    s = state(ctx)
    elapsed_s = div(now(ctx) - s.started_at, 1000)

    all = Enum.flat_map(bosses(), fn {_, b} -> [b.immortal | b.held ++ b.earned] end)
    held = MapSet.size(MapSet.difference(MapSet.new(all), s.failed))

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: @world,
        difficulty: BezgelorWorld.Script.Encounter.difficulty(ctx),
        duration_s: elapsed_s,
        medal: 0,
        medal_points: 0,
        deaths: s.deaths,
        challenges: held,
        outcome: to_string(result)
      })
    end

    Logger.info("[Raid] event 705 finished: #{result}, #{s.deaths} deaths, #{held} challenges held", zone_id: @world)
    :ok
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.RedmoonTerror.ReturnPanel do
  @moduledoc """
  The Redmoon Terror's Teleport Panel "Return to Hub" (Creature2 75656, derived): a player stepping onto it
  (4 m) is moved back to the hub by the map script (`BezgelorWorld.Scripts.RedmoonTerror`). The unit has no
  activate spell in the client tables we read, so the trigger is its range (designed).
  """
  use BezgelorWorld.Script, creature: [75_656], range: 4.0

  @impl true
  def on_enter_range(player, _ctx), do: [{:signal, :map, :panel_used, player.guid}]
end
