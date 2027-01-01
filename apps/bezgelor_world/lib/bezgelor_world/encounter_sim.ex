defmodule BezgelorWorld.EncounterSim do
  @moduledoc """
  The encounter simulator (Wave E, Level 3 tooling): a scripted headless
  group of five bot players with simple role logic (a tank, a healer and three
  damage dealers) fights one encounter **in a real zone instance**: the
  instance's own spawns, map script and encounter scripts, the real spell
  pipeline for every ability on both sides, the real AI, threat, interrupt
  armor and Moments of Opportunity. It reports time to kill, damage taken,
  deaths and wipes, the phases reached and which mechanics hit whom.

      report = BezgelorWorld.EncounterSim.run(world_id: 382, encounter: "blade_wind")

  Options (`run/1`):

    * `:world_id`, `:encounter` - the instance (its `BezgelorData.Instances`
      document) and the encounter id in it (required);
    * `:difficulty` - `:normal` (default) or `:veteran`;
    * `:level` - the bots' level (default the instance's normal creature
      level); `:group` - `[%{role, class}]` (default `default_group/0`);
    * `:attempts` - pulls before giving up (default 3); `:time_limit_ms` per
      pull (default 600 s);
    * `:dodge` - the chance a bot steps out of a telegraph it stands in
      (default 0.7); `:tick_ms` - the bots' decision interval (default 400);
    * `:strategy` - the `EncounterSim.Strategy` module (default by world:
      `Strategies.StormtalonsLair` for 382, else the plain default);
    * `:map_args` - the map script's args (Stormtalon's Lair: `%{miniboss:
      :drift_catcher}`); `:seed` - the bots' dodge rolls;
    * `:boss_health`, `:boss_damage_scale` - what-if tuning on top of the
      encounter's own (and short tests); `:unit_health` - `%{creature_id =>
      health}` for the other units of a council (the Phageborn Convergence's
      five bosses run behind an invisible controller, the encounter's unit).

  **Open world and raid groups** (Level 3 of a world boss):

    * `:world_boss` - the slug of a world boss (`world-bosses.json`, e.g.
      `"kraggar"`) in place of `:world_id` and `:encounter`: the boss is
      summoned in a zone of its own, outside any instance, through its map
      script (`WorldBoss`, the arrival countdown shortened to `:arrival_ms`,
      default 3 s) and fights at level 50 (`:level`);
    * `:group_size` - a group of that many (`EncounterSim.Raid.composition/1`:
      1-2 tanks, one healer per 8, the rest damage), or `:group` as before;
    * `:joins` - `[%{at_s: 90, count: 4}]`: players who enter the zone that
      many seconds into the fight (`Raid.joiners/1`), through the same
      `Zone.Instance.enter/4` a login uses; they leave again on a wipe and
      join again on the next pull;
    * `:gear` - the bots' gear tier, `:quest`, `:dungeon` or `:raid`
      (`EncounterSim.Kit`; default `:quest`, `:dungeon` for a world boss).

  The bots have unlimited resources (their output is paced by the global
  cooldown, ability cooldowns and cast times) and wear level-appropriate quest
  gear (`EncounterSim.Kit`). Everything they do goes through the zone's public
  API (`Zone.Instance.cast_spell/3`, `player_moved/4`): nothing is faked on
  the zone's side. Its numbers come from `:telemetry`: the creature-spell
  event of the scripting layer, the event stream's combat events and the
  encounter events.

  A mechanic's damage is the health its spell took from the bots
  (`combat.damage_taken`; what a shield or an absorb held is not in it).

  The report is a map (see `EncounterSim.Report` for the published JSON and
  Markdown). Time is real: a pull lasts as long as it would in the game.
  """

  require Logger

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Instances
  alias BezgelorWorld.EncounterSim.{Bot, Kit, Raid}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @telemetry [
    [:bezgelor, :script, :creature_spell],
    [:bezgelor, :combat, :damage_taken],
    [:bezgelor, :combat, :damage_dealt],
    [:bezgelor, :combat, :healing],
    [:bezgelor, :combat, :death],
    [:bezgelor, :combat, :moment_of_opportunity],
    [:bezgelor, :encounter, :phase],
    [:bezgelor, :encounter, :mechanic],
    [:bezgelor, :encounter, :reset],
    [:bezgelor, :encounter, :defeated],
    [:bezgelor, :encounter, :engaged]
  ]
  @resources [{6, 1_000}, {8, 100}, {9, 100}, {15, 1_000}]
  @ranges %{1 => 3.5, 5 => 3.5, 4 => 12.0, 2 => 20.0, 3 => 20.0, 7 => 20.0}
  @class_names %{1 => "Warrior", 2 => "Engineer", 3 => "Esper", 4 => "Medic", 5 => "Stalker", 7 => "Spellslinger"}

  @doc "Tank Warrior, healer Medic, damage Stalker, Spellslinger and Engineer (melee, ranged, ranged)."
  def default_group do
    [
      %{role: :tank, class: 1},
      %{role: :healer, class: 4},
      %{role: :dps, class: 5},
      %{role: :dps, class: 7},
      %{role: :dps, class: 2}
    ]
  end

  @doc "Run the simulation (see the moduledoc); returns the report."
  @spec run(keyword() | map()) :: map()
  def run(opts) do
    opts = Map.new(opts)

    base =
      case Map.get(opts, :world_boss) do
        nil -> instance_base(opts)
        slug -> world_boss_base(slug, opts)
      end

    strategy = Map.get(opts, :strategy) || default_strategy(base.world_id)
    gear = Map.get(opts, :gear) || if(base.world_boss, do: :dungeon, else: :quest)

    group =
      cond do
        g = Map.get(opts, :group) -> g
        n = Map.get(opts, :group_size) -> Raid.composition(n, Map.take(opts, [:tanks, :healers]))
        true -> default_group()
      end

    joiners = Raid.joiners(Map.get(opts, :joins, []))

    sim =
      Map.merge(base, %{
        strategy: strategy,
        gear: gear,
        group_spec: group,
        joiner_specs: joiners,
        tick_ms: Map.get(opts, :tick_ms, 400),
        dodge: Map.get(opts, :dodge, 0.7),
        seed: Map.get(opts, :seed, 1),
        attempts: Map.get(opts, :attempts, 3),
        time_limit_ms: Map.get(opts, :time_limit_ms, 600_000),
        engage_delay_ms: Map.get(opts, :engage_delay_ms, 2_000),
        overrides: Map.take(opts, [:boss_health, :boss_damage_scale, :unit_health]),
        # A raid instance runs as one (its scripts read the kind); its adds are seen farther
        # out (Ohmna's power cores stand 85 m from her).
        kind: BezgelorWorld.Instances.Rules.kind(base.world_id),
        enemy_range: if(BezgelorWorld.Instances.Rules.kind(base.world_id) == :raid, do: 130.0, else: 70.0)
      })

    zone = start_zone(sim, Map.get(opts, :map_args))
    handler = "encounter-sim-#{System.unique_integer([:positive])}"
    me = self()
    {_, instance_id} = zone

    :telemetry.attach_many(handler, @telemetry, &__MODULE__.handle_telemetry/4, %{pid: me, instance_id: instance_id})

    try do
      bots = enter_bots(zone, sim, group, 0)
      sim = Map.merge(sim, %{zone: zone, bots: bots, waiting: [], starts: starts(sim.anchor, bots)})
      sim = Map.put(sim, :waiting, build_waiting(sim, length(bots)))
      strategy.prepare(zone, sim.encounter_id, bots)
      Process.sleep(300)
      summon(sim)
      override_boss(sim)
      {sim, attempts} = attempt_loop(sim, 1, [])
      report(sim, attempts)
    after
      :telemetry.detach(handler)
      {world, instance} = zone
      InstanceSupervisor.stop_instance(world, instance)
    end
  end

  # An instance's encounter (a dungeon boss).
  defp instance_base(opts) do
    world_id = Map.fetch!(opts, :world_id)
    encounter_id = Map.fetch!(opts, :encounter)
    doc = Instances.for_world(world_id) || raise ArgumentError, "no instance data for world #{world_id}"
    encounter = Enum.find(doc["encounters"] || [], &(&1["id"] == encounter_id)) || raise ArgumentError, "no encounter #{encounter_id}"
    difficulty = Map.get(opts, :difficulty, :normal)

    %{
      world_id: world_id,
      world_boss: nil,
      encounter_id: encounter_id,
      encounter: encounter,
      boss_ids: boss_ids(encounter),
      boss_id: boss_id(encounter, difficulty),
      difficulty: difficulty,
      level: Map.get(opts, :level) || level_of(doc, difficulty),
      anchor: anchor(doc, encounter_id)
    }
  end

  # An open-world boss (`world-bosses.json`): summoned through its map script.
  defp world_boss_base(slug, opts) do
    boss = Registry.world_bosses()[slug] || raise ArgumentError, "no world boss #{slug}"
    boss = %{boss | arrival_ms: Map.get(opts, :arrival_ms, 3_000)}

    %{
      world_id: boss.world_id,
      world_boss: boss,
      encounter_id: slug,
      encounter: %{"name" => boss.name},
      boss_ids: [boss.creature_id],
      boss_id: boss.creature_id,
      difficulty: :normal,
      level: Map.get(opts, :level, 50),
      anchor: boss.position
    }
  end

  # Late joiners, not yet in the zone: bots with their index after the group's.
  defp build_waiting(sim, offset) do
    sim.joiner_specs
    |> Enum.with_index(offset)
    |> Enum.map(fn {spec, index} -> {index, spec} end)
  end

  # A world boss is called up by its map script's `summon` signal (the arrival countdown, then the spawn).
  defp summon(%{world_boss: nil}), do: :ok

  defp summon(sim) do
    %{id: id} = Enum.find(Instance.scripts(sim.zone, :list), &(&1.module == BezgelorWorld.Scripts.WorldBoss))
    Instance.scripts(sim.zone, {:trigger, id, :on_signal, [:summon, %{boss: sim.world_boss.slug}]})
    wait_boss(sim, 100)
  end

  # Until the boss stands in the zone (the arrival countdown has run).
  defp wait_boss(_sim, 0), do: :timeout

  defp wait_boss(sim, n) do
    if Enum.any?(zone_state(sim.zone).zone_creatures.creatures, fn {_, c} -> c.entity.creature_id in sim.boss_ids and c.ai.state != :dead end) do
      :ok
    else
      Process.sleep(250)
      wait_boss(sim, n - 1)
    end
  end

  @doc false
  # Telemetry handler (runs in the emitting process): forward this instance's events.
  def handle_telemetry(event, measurements, meta, %{pid: pid, instance_id: instance_id}) do
    case Map.get(meta, :instance_id) do
      id when id in [nil, instance_id] -> send(pid, {:sim_telemetry, event, measurements, meta})
      _ -> :ok
    end
  end

  defp default_strategy(382), do: BezgelorWorld.EncounterSim.Strategies.StormtalonsLair
  defp default_strategy(1462), do: BezgelorWorld.EncounterSim.Strategies.GeneticArchives
  defp default_strategy(1333), do: BezgelorWorld.EncounterSim.Strategies.Datascape
  defp default_strategy(3032), do: BezgelorWorld.EncounterSim.Strategies.RedmoonTerror
  defp default_strategy(3040), do: BezgelorWorld.EncounterSim.Strategies.InitializationCoreY83
  defp default_strategy(_), do: BezgelorWorld.EncounterSim.Strategies.Default

  defp level_of(doc, :veteran), do: get_in(doc, ["level", "veteran_creature_level"]) || 50
  defp level_of(doc, _), do: get_in(doc, ["level", "normal_creature_level"]) || 20

  defp boss_ids(%{"creature_id" => %{} = ids}), do: ids |> Map.values() |> Enum.filter(&is_integer/1)
  defp boss_ids(%{"creature_id" => id}) when is_integer(id), do: [id]

  defp boss_id(%{"creature_id" => %{} = ids}, difficulty), do: ids[Atom.to_string(difficulty)] || ids["normal"]
  defp boss_id(%{"creature_id" => id}, _), do: id

  # The boss's spawn (or, for a boss summoned by its map script, its encounter's first spawn).
  defp anchor(doc, encounter_id) do
    spawn =
      Enum.find(doc["spawns"] || [], &(&1["encounter"] == encounter_id and &1["role"] in ["boss", "miniboss"])) ||
        Enum.find(doc["spawns"] || [], &(&1["encounter"] == encounter_id))

    case spawn do
      %{"position" => [x, y, z]} -> {x / 1, y / 1, z / 1}
      _ -> {0.0, 0.0, 0.0}
    end
  end

  # -- the zone -------------------------------------------------------------------------

  # A real instance of the world, with the registry's scripts (the map script
  # may take `map_args`, e.g. which miniboss spawns). A world boss gets a zone
  # of its own (a synthetic world id, no instance data: it is the open world),
  # with its map script and its fight bound.
  defp start_zone(%{world_boss: boss}, _map_args) when boss != nil do
    zone_world = 970_000_000 + System.unique_integer([:positive])

    scripts = [
      {:map, :all, BezgelorWorld.Scripts.WorldBoss, boss},
      {:creature, [boss.creature_id], boss.encounter.module || BezgelorWorld.Script.Encounter, boss.encounter}
    ]

    {:ok, _pid} = InstanceSupervisor.start_instance(zone_world, 1, %{id: zone_world, name: "Encounter simulator (open world)", scripts: scripts})
    zone = {zone_world, 1}
    _ = Instance.info(zone)
    zone
  end

  defp start_zone(sim, map_args) do
    instance_id = 800_000 + System.unique_integer([:positive])

    scripts =
      for b <- Registry.all(), b.type in [:creature, :map], b.type == :creature or b.id == sim.world_id do
        args = if b.type == :map and map_args, do: map_args, else: b.args
        {b.type, [b.id], b.module, args}
      end

    zone_data = %{
      id: sim.world_id,
      name: "Encounter simulator",
      instance: %{kind: if(Map.get(sim, :kind) == :raid, do: :raid, else: :dungeon), difficulty: if(sim.difficulty == :veteran, do: 1, else: 0), owner: {:solo, 0}},
      scripts: scripts
    }

    {:ok, _pid} = InstanceSupervisor.start_instance(sim.world_id, instance_id, zone_data)
    zone = {sim.world_id, instance_id}
    _ = Instance.info(zone)
    zone
  end

  # Enter `group` (`[%{role, class}]`, optionally with a `join_at_s`), numbering
  # the bots from `offset` (their index picks their start spot).
  defp enter_bots(zone, sim, group, offset) do
    group
    |> Enum.with_index(offset)
    |> Enum.map(fn {spec, index} -> enter_bot(zone, sim, spec, index) end)
  end

  defp enter_bot(zone, sim, %{role: role, class: class} = spec, index) do
    id = 9_400_000 + System.unique_integer([:positive])
    guid = EntityId.player(id)
    start = start_for(sim.anchor, index)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: "Sim#{index}",
      level: sim.level,
      position: start,
      rotation: {0.0, 0.0, 0.0},
      health: 1,
      max_health: 1
    }

    character = %{
      id: id,
      name: "Sim#{role}#{index}",
      race: 1,
      sex: 0,
      flags: 0,
      class: class,
      level: sim.level,
      faction_id: 167,
      login: false,
      equipped: Kit.gear(class, sim.level, sim.gear)
    }

    me = self()
    conn = spawn(fn -> sink(me, guid) end)
    :ok = Instance.enter(zone, entity, character, conn)

    %{
      guid: guid,
      character_id: id,
      role: role,
      class: class,
      index: index,
      join_at_s: Map.get(spec, :join_at_s),
      kit: Kit.abilities(class, sim.level),
      range: Map.get(@ranges, class, 15.0),
      connection: conn
    }
  end

  # A connection that drops what the zone sends (the sim reads the zone's
  # state), except refused casts, which it reports (`cast_failures`).
  defp sink(sim, guid) do
    receive do
      :stop ->
        :ok

      {:"$gen_cast", {:send_packet, :server_spell_cast_result, data}} ->
        r = BezgelorProtocol.PacketReader.new(data)

        with {:ok, _id, r} <- BezgelorProtocol.PacketReader.read_uint32(r),
             {:ok, spell4, r} <- BezgelorProtocol.PacketReader.read_bits(r, 18),
             {:ok, result, _} <- BezgelorProtocol.PacketReader.read_bits(r, 9) do
          send(sim, {:sim_cast_failed, guid, spell4, result})
        end

        sink(sim, guid)

      _ ->
        sink(sim, guid)
    end
  end

  # Ten to a column, 2 m apart, columns 3 m apart: 28 m from the boss.
  defp start_for({x, y, z}, index), do: {x + 28.0 + div(index, 10) * 3.0, y, z + (rem(index, 10) - 2) * 2.0}

  defp starts(anchor, bots), do: Map.new(bots, &{&1.guid, start_for(anchor, &1.index)})

  # What-if tuning (and short tests): `boss_health`, `boss_damage_scale` on the
  # boss as it stands, through the same actions its encounter's `tuning` uses.
  defp override_boss(sim) do
    health = Map.get(sim.overrides, :boss_health)
    scale = Map.get(sim.overrides, :boss_damage_scale)
    units = Map.get(sim.overrides, :unit_health) || %{}

    if units != %{} do
      for {guid, c} <- zone_state(sim.zone).zone_creatures.creatures, h = units[c.entity.creature_id] do
        Instance.update_creature(sim.zone, guid, fn c -> %{c | entity: %{c.entity | health: h, max_health: h}} end)
      end
    end

    if health || scale do
      state = zone_state(sim.zone)

      for {guid, c} <- state.zone_creatures.creatures, c.entity.creature_id in sim.boss_ids do
        Instance.update_creature(sim.zone, guid, fn c ->
          c = if health, do: %{c | entity: %{c.entity | health: health, max_health: health}}, else: c

          if scale do
            base = BezgelorWorld.CreatureProperties.properties(c.entity.creature_id, c.entity.level || 1)
            props = Map.new([141, 142, 143], &{&1, (base[&1] || 1.0) * scale})
            %{c | entity: Map.put(c.entity, :properties, Map.merge(Map.get(c.entity, :properties) || %{}, props))}
          else
            c
          end
        end)
      end
    end

    :ok
  end

  # -- pulls ---------------------------------------------------------------------------

  defp attempt_loop(sim, n, acc) when n > sim.attempts, do: {sim, Enum.reverse(acc)}

  defp attempt_loop(sim, n, acc) do
    Logger.info("[EncounterSim] #{sim.encounter_id} attempt #{n}")
    flush_telemetry()
    attempt = run_attempt(sim, n)
    sim = attempt.sim
    acc = [Map.delete(attempt, :sim) | acc]

    case attempt.result do
      :killed ->
        {sim, Enum.reverse(acc)}

      # (the last pull: nothing to wait for, the zone is stopped when the run ends)
      _ when n >= sim.attempts ->
        {sim, Enum.reverse(acc)}

      _ ->
        sim = recover(sim)
        attempt_loop(sim, n + 1, acc)
    end
  end

  defp run_attempt(sim, n) do
    started = now()
    stats = %{engaged_at: nil, mechanics: %{}, casts: %{}, events: [], phases: [], damage_taken: %{}, damage_dealt: %{}, healing: %{}, deaths: %{}, moo: 0, by_source: %{}, by_spell: %{}, heal_casts: %{},
              cast_failures: %{}, actions: %{}, ticks: 0, boss_min: 100.0, boss_max_health: nil, timeline: [], next_sample_s: 0}
    {result, stats, _snap, sim} = tick(sim, stats, 0, started)
    duration = (now() - (stats.engaged_at || started)) / 1000

    %{
      attempt: n,
      result: result,
      duration_s: Float.round(duration, 1),
      # The lowest it got (after a wipe it is back at full health).
      boss_health_pct: if(result == :killed, do: 0.0, else: Float.round(stats.boss_min / 1, 1)),
      boss_max_health: stats.boss_max_health,
      bots: sim.bots,
      event: public_event(sim),
      stats: stats,
      sim: sim
    }
  end

  # The world boss's public event after the pull: its status, objective counts and units.
  defp public_event(%{world_boss: nil}), do: nil

  defp public_event(sim) do
    Process.sleep(600)

    case Instance.scripts(sim.zone, :public_events) do
      %{} = events ->
        case events[sim.world_boss.public_event_id] do
          nil -> nil
          e -> %{status: e.status, objectives: Map.get(e, :objectives), units: Map.get(e, :units)}
        end

      _ ->
        nil
    end
  end

  # Players whose time has come enter the zone (a login mid-fight).
  defp maybe_join(%{waiting: []} = sim, _stats), do: sim
  defp maybe_join(sim, %{engaged_at: nil}), do: sim

  defp maybe_join(sim, stats) do
    elapsed = (now() - stats.engaged_at) / 1000

    case Enum.split_with(sim.waiting, fn {_index, spec} -> spec.join_at_s <= elapsed end) do
      {[], _} ->
        sim

      {due, rest} ->
        new = for {index, spec} <- due, do: enter_bot(sim.zone, sim, spec, index)
        Logger.info("[EncounterSim] #{length(new)} players join #{Float.round(elapsed, 1)} s into the fight")
        %{sim | bots: sim.bots ++ new, waiting: rest}
    end
  end

  # One sample every 30 s of the fight: players alive and the boss's health.
  defp sample(stats, snap) do
    case stats.engaged_at do
      nil ->
        stats

      at ->
        elapsed = (now() - at) / 1000

        if elapsed >= stats.next_sample_s do
          alive = Enum.count(Map.values(snap.players), & &1.alive?)
          row = %{
            t_s: round(elapsed),
            alive: alive,
            players: map_size(snap.players),
            boss_health_pct: snap.boss && Float.round(snap.boss.health_pct / 1, 1),
            # (a council: every unit's health, in the order the strategy lists them)
            units_health_pct: if(length(snap.bosses) > 1, do: Enum.map(snap.bosses, &Float.round(&1.health_pct / 1, 1))),
            # How far the boss has been drawn from where it spawned (its leash is measured from the pull).
            boss_from_anchor_m: snap.boss && Float.round(BezgelorCore.Telegraph.distance(snap.boss.position, snap.anchor) / 1, 1)
          }
          %{stats | timeline: stats.timeline ++ [row], next_sample_s: stats.next_sample_s + 30}
        else
          stats
        end
    end
  end

  # The boss is in combat, or (a raid council's invisible controller) its units near it are.
  defp engaged?(%{boss: %{in_combat?: true}}), do: true
  defp engaged?(%{boss: %{invulnerable?: true}, enemies: enemies}), do: Enum.any?(enemies, & &1.in_combat?)
  defp engaged?(_snap), do: false

  defp tick(sim, stats, tick, started) do
    stats = drain(sim, stats)
    sim = maybe_join(sim, stats)
    snap = snapshot(sim, stats, tick)

    stats =
      if stats.engaged_at == nil and engaged?(snap), do: %{stats | engaged_at: now()}, else: stats

    stats = if snap.boss, do: %{stats | boss_min: min(stats.boss_min, snap.boss.health_pct), boss_max_health: stats.boss_max_health || snap.boss.max_health}, else: stats
    stats = sample(stats, snap)

    alive = Enum.count(Map.values(snap.players), & &1.alive?)

    cond do
      snap.boss != nil and not snap.boss.alive? and stats.engaged_at != nil ->
        {:killed, drain(sim, stats), snap, sim}

      alive == 0 ->
        Process.sleep(500)
        {:wiped, drain(sim, stats), snap, sim}

      now() - started > sim.time_limit_ms ->
        {:timeout, drain(sim, stats), snap, sim}

      true ->
        opts = %{dodge: sim.dodge, seed: sim.seed, tick_ms: sim.tick_ms, engage_delay_ms: sim.engage_delay_ms}
        snap = %{snap | engaged_at: stats.engaged_at}

        decided =
          for bot <- sim.bots do
            if rem(tick, 4) == 0, do: for({vital, amount} <- @resources, do: Instance.change_vital(sim.zone, bot.guid, vital, amount))
            actions = Bot.decide(bot, snap, sim.strategy, opts)
            Enum.each(actions, &apply_action(sim, bot, &1))
            {bot, actions}
          end

        stats = %{stats | ticks: stats.ticks + 1}

        stats =
          for {bot, actions} <- decided,
              {:cast, base, _target} <- actions,
              base in bot.kit.heal,
              reduce: stats do
            st -> update_in(st, [:heal_casts, bot.character_id], &((&1 || 0) + 1))
          end

        stats =
          decided
          |> Enum.flat_map(&elem(&1, 1))
          |> Enum.reduce(stats, fn a, st -> update_in(st, [:actions], &Map.update(&1, elem(a, 0), 1, fn n -> n + 1 end)) end)

        Process.sleep(sim.tick_ms)
        tick(sim, stats, tick + 1, started)
    end
  end

  defp apply_action(sim, bot, {:move, position}), do: Instance.player_moved(sim.zone, bot.guid, position, {0.0, 0.0, 0.0})

  defp apply_action(sim, bot, {:cast, base, target}) do
    Instance.set_target(sim.zone, bot.guid, target)
    face(sim, bot, target)
    Instance.cast_spell(sim.zone, bot.guid, %{spell4_base_id: base, target_id: target, client_cast_id: :rand.uniform(1_000_000)})
  end

  # Face the target before casting (frontal abilities).
  defp face(sim, bot, target) do
    with {:ok, %{position: from}} <- Instance.get_entity(sim.zone, bot.guid),
         to when to != nil <- unit_position(sim, target) do
      # (NexusForever GetAngle is the facing yaw itself.)
      yaw = BezgelorCore.Telegraph.angle_to(from, to)
      Instance.player_moved(sim.zone, bot.guid, from, {yaw, 0.0, 0.0})
    end
  end

  defp unit_position(sim, guid) do
    case Instance.get_unit(sim.zone, guid) do
      %{entity: %{position: p}} ->
        p

      _ ->
        case Instance.get_entity(sim.zone, guid) do
          {:ok, %{position: p}} -> p
          _ -> nil
        end
    end
  end

  # After a wipe: wait for the boss to reset (a world boss reforms: its arrival
  # countdown runs again), the late joiners leave (they join again on the next
  # pull), the group comes back at full health at the start.
  defp recover(sim) do
    wait_reset(sim, 40)
    if sim.world_boss, do: wait_boss(sim, 160)

    {late, early} = Enum.split_with(sim.bots, & &1.join_at_s)

    for bot <- late do
      Instance.leave(sim.zone, bot.guid)
      send(bot.connection, :stop)
    end

    waiting =
      (sim.waiting ++ for(b <- late, do: {b.index, %{role: b.role, class: b.class, join_at_s: b.join_at_s}}))
      |> Enum.sort_by(&elem(&1, 0))

    for bot <- early do
      Instance.resurrect(sim.zone, bot.guid, 1)
    end

    Process.sleep(500)

    for bot <- early do
      Instance.update_entity(sim.zone, bot.guid, fn e -> %{e | health: e.max_health} end)
      Instance.player_moved(sim.zone, bot.guid, start_for(sim.anchor, bot.index), {0.0, 0.0, 0.0})
    end

    sim = %{sim | bots: early, waiting: waiting}
    override_boss(sim)
    Process.sleep(1_000)
    sim
  end

  defp wait_reset(_sim, 0), do: :ok

  defp wait_reset(sim, n) do
    state = zone_state(sim.zone)

    busy =
      Enum.any?(state.zone_creatures.creatures, fn {_, c} ->
        c.entity.creature_id in sim.boss_ids and c.ai.state in [:combat, :evade]
      end)

    if busy do
      Process.sleep(500)
      wait_reset(sim, n - 1)
    end
  end

  # -- the snapshot ------------------------------------------------------------------------

  @doc false
  def zone_state({world_id, instance_id}), do: GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state, 10_000)

  @doc """
  What the bots see this tick: the players (position, health, cooldowns), the
  boss (health, whether it can be hurt or interrupted, its encounter script's
  state), the other live hostile creatures near it, and every pending hostile
  telegraph.
  """
  def snapshot(sim, stats, tick) do
    state = zone_state(sim.zone)
    now = now()
    roles = Map.new(sim.bots, &{&1.guid, &1})

    players =
      for {guid, info} <- state.player_info, %Entity{} = e <- [state.entities[guid]], into: %{} do
        bot = roles[guid] || %{role: :other, index: 0}

        {guid,
         %{
           guid: guid,
           position: e.position,
           health: e.health || 0,
           max_health: e.max_health || 1,
           alive?: (e.health || 0) > 0 and info[:ghost] == nil,
           cooldowns: (info[:caster] && info.caster.cooldowns) || %{},
           role: bot.role,
           index: bot.index,
           range: Map.get(bot, :range)
         }}
      end

    creatures = state.zone_creatures.creatures
    script_states = script_states(state)

    # Every unit of the boss's creature ids (a council of three Operants): `boss` is the first alive one, or,
    # with several alive, the one lowest in health (the fight is over when none is alive).
    bosses =
      creatures
      |> Map.values()
      |> Enum.filter(&(&1.entity.creature_id in sim.boss_ids))
      |> Enum.sort_by(&if(&1.ai.state == :dead, do: 1, else: 0))
      |> Enum.map(&creature_view(&1, state, script_states, now))

    boss =
      case Enum.filter(bosses, & &1.alive?) do
        [] -> List.first(bosses)
        [one] -> one
        alive -> Enum.min_by(alive, & &1.health_pct)
      end

    center = (boss && boss.position) || sim.anchor

    enemies =
      for {_, c} <- creatures,
          c.entity.creature_id not in sim.boss_ids,
          c.ai.state != :dead,
          hostile?(c),
          BezgelorCore.Telegraph.distance(c.entity.position, center) < Map.get(sim, :enemy_range, 70.0),
          do: creature_view(c, state, script_states, now)

    telegraphs =
      for {guid, caster} <- state.creature_casters,
          {cast_id, %{telegraphs: [_ | _] = ts} = cast} <- caster.pending,
          t <- ts,
          do: %{cast_id: {guid, cast_id}, spell4_id: cast.spell4.id, cast_time: cast.spell4.cast_time || 0, channel_ms: channel_ms(cast), caster: guid, telegraph: t}

    telegraphs = telegraphs ++ ground_hazards(boss)

    %{
      now: now,
      tick: tick,
      engaged_at: stats.engaged_at,
      encounter: sim.encounter_id,
      anchor: sim.anchor,
      starts: sim.starts,
      boss: boss,
      bosses: bosses,
      players: players,
      enemies: enemies,
      telegraphs: telegraphs,
      group_size: map_size(players)
    }
  end

  # Persistent ground zones of the boss (its script state's `hazards`: Kraggar's Seized Earth
  # fields, `%{position, radius, ends_at}` once formed): red circles the group steps out of
  # and keeps out of, like any telegraph (the client draws them for their whole life).
  defp ground_hazards(%{guid: guid, script_state: %{hazards: hazards}}) when is_map(hazards) do
    for {_id, %{ends_at: _, position: position, radius: radius, tag: tag}} <- hazards do
      td = %{id: 0, damageShapeEnum: 0, param00: radius, param01: 0.0, param02: 0.0, xPositionOffset: 0.0, yPositionOffset: 0.0, zPositionOffset: 0.0, rotationDegrees: 0.0}

      %{cast_id: {:hazard, tag}, spell4_id: 0, cast_time: 60_000, caster: guid, telegraph: BezgelorCore.Telegraph.new(td, position, 0.0)}
    end
  end

  defp ground_hazards(_boss), do: []

  # How long a channelled cast's beam lasts (the last pulse's offset; 0 for any other cast).
  defp channel_ms(%{kind: :channel, steps: [_ | _] = steps}), do: steps |> List.last() |> Map.get(:at, 0)
  defp channel_ms(_cast), do: 0

  defp script_states(state) do
    case Map.get(state, :scripts) do
      %{instances: instances} -> for({_, %{owner: owner, state: s}} <- instances, is_integer(owner), into: %{}, do: {owner, s})
      _ -> %{}
    end
  end

  defp hostile?(c), do: BezgelorProtocol.Packets.World.ServerEntityCreate.creature_factions(c) |> elem(0) |> then(&(BezgelorWorld.Faction.disposition(&1, 167) == :hostile))

  defp creature_view(c, state, script_states, now) do
    guid = c.entity.guid
    flags = Map.get(c, :script_flags, %{})
    armor = Map.get(c, :interrupt_armor) || stat_armor(c)
    pending = (state.creature_casters[guid] && state.creature_casters[guid].pending) || %{}
    # The longest cast in progress (a boss's 10 s Static Wave beside its swings).
    casting =
      pending
      |> Enum.map(fn {_id, %{spell4: s}} -> s end)
      |> Enum.filter(&((&1.cast_time || 0) > 0))
      |> Enum.max_by(& &1.cast_time, fn -> nil end)

    %{
      guid: guid,
      creature_id: c.entity.creature_id,
      position: BezgelorWorld.Zone.CreatureCombat.current_position(c, now),
      alive?: c.ai.state != :dead and (c.entity.health || 0) > 0,
      in_combat?: c.ai.state == :combat,
      health_pct: if((c.entity.max_health || 0) > 0, do: c.entity.health * 100 / c.entity.max_health, else: 0.0),
      max_health: c.entity.max_health,
      invulnerable?: Map.get(flags, :invulnerable, false),
      casting: casting && casting.id,
      interruptible?: casting != nil and armor >= 0,
      target: c.ai.target_guid,
      script_state: Map.get(script_states, guid)
    }
  end

  defp stat_armor(c) do
    (get_in(c, [:spawn_def, :stat_overrides]) || [])
    |> Enum.find_value(0, fn
      %{stat_id: 21, value: v} -> trunc(v)
      _ -> nil
    end)
  end

  # -- statistics -------------------------------------------------------------------------

  defp flush_telemetry do
    receive do
      {:sim_telemetry, _, _, _} -> flush_telemetry()
      {:sim_cast_failed, _, _, _} -> flush_telemetry()
    after
      0 -> :ok
    end
  end

  defp drain(sim, stats) do
    receive do
      {:sim_telemetry, event, measurements, meta} ->
        drain(sim, record(sim, stats, event, measurements, meta))

      {:sim_cast_failed, _guid, spell4, result} ->
        drain(sim, update_in(stats, [:cast_failures], &Map.update(&1 || %{}, {spell4, result}, 1, fn n -> n + 1 end)))
    after
      0 -> stats
    end
  end

  defp record(sim, stats, [:bezgelor, :script, :creature_spell], _m, meta) do
    bot_guids = MapSet.new(sim.bots, & &1.guid)
    hits = Enum.filter(meta.hit, &MapSet.member?(bot_guids, &1))

    stats = update_in(stats.casts, &Map.update(&1, {meta.creature_id, meta.spell4_id}, 1, fn n -> n + 1 end))

    if hits == [] do
      stats
    else
      update_in(stats.mechanics, fn m ->
        Map.update(m, meta.spell4_id, %{caster: meta.creature_id, hits: length(hits), players: MapSet.new(hits)}, fn x ->
          %{x | hits: x.hits + length(hits), players: MapSet.union(x.players, MapSet.new(hits))}
        end)
      end)
    end
  end

  defp record(_sim, stats, [:bezgelor, :combat, :damage_taken], m, meta) do
    stats
    |> update_in([:damage_taken], &Map.update(&1, meta.character_id, m.amount, fn x -> x + m.amount end))
    |> update_in([:by_source], &Map.update(&1, meta[:source_id], m.amount, fn x -> x + m.amount end))
    |> update_in([:by_spell], &spell_damage(&1, meta, m.amount))
  end

  defp record(_sim, stats, [:bezgelor, :combat, :damage_dealt], m, meta),
    do: update_in(stats.damage_dealt, &Map.update(&1, meta.character_id, m.amount, fn x -> x + m.amount end))

  defp record(_sim, stats, [:bezgelor, :combat, :healing], m, meta),
    do: update_in(stats.healing, &Map.update(&1, meta.character_id, m.amount, fn x -> x + m.amount end))

  defp record(_sim, stats, [:bezgelor, :combat, :death], _m, meta),
    do: update_in(stats.deaths, &Map.update(&1, meta.character_id, 1, fn x -> x + 1 end))

  defp record(_sim, stats, [:bezgelor, :combat, :moment_of_opportunity], _m, _meta), do: %{stats | moo: stats.moo + 1}

  defp record(_sim, stats, [:bezgelor, :encounter, :phase], _m, meta),
    do: %{stats | phases: stats.phases ++ [%{name: meta[:name], phase: meta[:phase], at_s: elapsed(stats)}]}

  defp record(_sim, stats, [:bezgelor, :encounter, kind], _m, meta),
    do: %{stats | events: stats.events ++ [%{event: kind, name: meta[:name], mechanic: meta[:mechanic], outcome: meta[:outcome], at_s: elapsed(stats)}]}

  defp record(_sim, stats, _event, _m, _meta), do: stats

  defp elapsed(%{engaged_at: nil}), do: 0.0
  defp elapsed(%{engaged_at: at}), do: Float.round((now() - at) / 1000, 1)

  @doc """
  `by_spell` (Spell4 id, nil for damage no spell did, to `%{amount, hits, players, caster}`) with one more
  `combat.damage_taken` event of `amount` in it.
  """
  def spell_damage(by_spell, meta, amount) do
    players = MapSet.new([meta.character_id])
    new = %{amount: amount, hits: 1, players: players, caster: meta[:source_id]}

    Map.update(by_spell, meta[:spell4_id], new, fn x ->
      players = MapSet.union(x.players, players)
      %{x | amount: x.amount + amount, hits: x.hits + 1, players: players}
    end)
  end

  @doc """
  The report's mechanics, the most damage first: every spell that hit the group (`mechanics`, counted from the
  creatures' casts) with the damage it did (`by_spell`), and the spells known by their damage only (a tick of a
  spell on the player, a proxy).
  """
  def mechanics_rows(%{mechanics: mechanics, by_spell: by_spell, casts: casts}) do
    ids = Enum.uniq(Map.keys(mechanics) ++ for({id, _} <- by_spell, is_integer(id), do: id))

    rows =
      for id <- ids do
        damage = Map.get(by_spell, id, %{amount: 0, hits: 0, players: MapSet.new(), caster: nil})
        hit = Map.get(mechanics, id, damage)

        %{
          spell4_id: id,
          name: spell_name(id),
          caster_creature_id: hit.caster,
          hits: hit.hits,
          players_hit: MapSet.size(hit.players),
          casts: Map.get(casts, {hit.caster, id}, 0),
          damage: damage.amount
        }
      end

    Enum.sort_by(rows, &{-&1.damage, -&1.hits, &1.spell4_id})
  end

  # -- the report ---------------------------------------------------------------------------

  defp report(sim, attempts) do
    last = List.last(attempts)

    attempt_reports =
      for a <- attempts do
        s = a.stats

        %{
          attempt: a.attempt,
          result: a.result,
          duration_s: a.duration_s,
          boss_health_pct_at_end: a.boss_health_pct,
          deaths: s.deaths |> Map.values() |> Enum.sum(),
          phases: s.phases,
          mechanic_events: s.events |> Enum.filter(&(&1.event == :mechanic)) |> Enum.map(&Map.take(&1, [:mechanic, :outcome, :at_s])),
          # The encounter's own lifecycle: engaged, reset (a wipe or the leash), defeated.
          encounter_events: s.events |> Enum.filter(&(&1.event in [:engaged, :reset, :defeated, :enrage])) |> Enum.map(&Map.take(&1, [:event, :at_s])),
          moments_of_opportunity: s.moo,
          group_size: length(a.bots),
          late_joiners: Enum.count(a.bots, & &1.join_at_s),
          event: a.event,
          timeline: s.timeline,
          group:
            for bot <- a.bots do
              cid = bot.character_id
              dealt = Map.get(s.damage_dealt, cid, 0)
              # A late joiner fought for the rest of the pull only.
              present_s = max(a.duration_s - (bot.join_at_s || 0), 1.0)

              %{
                role: bot.role,
                class: Map.get(@class_names, bot.class, bot.class),
                join_at_s: bot.join_at_s,
                damage_dealt: dealt,
                dps: if(a.duration_s > 0, do: round(dealt / present_s), else: 0),
                damage_taken: Map.get(s.damage_taken, cid, 0),
                healing_received: Map.get(s.healing, cid, 0),
                heal_casts: Map.get(s.heal_casts, cid, 0),
                deaths: Map.get(s.deaths, cid, 0)
              }
            end,
          mechanics: mechanics_rows(s),
          # What no spell did: a fall, a drain, a script's own damage.
          damage_without_spell: get_in(s.by_spell, [nil, :amount]) || 0,
          damage_taken_by_source: Map.new(s.by_source, fn {k, v} -> {to_string(k), v} end),
          # What the bots did: moves and casts.
          bot_actions: s.actions,
          # How often the bots decided (a tick is 400 ms of sleep plus the time the decisions took).
          bot_ticks: s.ticks,
          bot_tick_ms: if(s.ticks > 0, do: round(a.duration_s * 1000 / s.ticks), else: nil),
          # Casts the zone refused, by "spell4/CastResult".
          cast_failures: Map.new(s.cast_failures, fn {{spell, result}, n} -> {"#{spell}/#{result}", n} end)
        }
      end

    %{
      world_id: sim.world_id,
      encounter: sim.encounter_id,
      name: sim.encounter["name"],
      difficulty: sim.difficulty,
      boss_creature_id: sim.boss_id,
      boss_max_health: last.boss_max_health,
      result: last.result,
      kill: last.result == :killed,
      time_to_kill_s: if(last.result == :killed, do: last.duration_s),
      wipes: Enum.count(attempts, &(&1.result == :wiped)),
      attempts: attempt_reports,
      open_world: sim.world_boss != nil,
      group_size: length(sim.group_spec),
      joiners: length(sim.joiner_specs),
      roles: Raid.roles(sim.group_spec),
      event: last.event,
      group:
        for bot <- last.bots do
          props = BezgelorWorld.Spell.PlayerProperties.for_character(%{class: bot.class, level: sim.level}, Kit.gear(bot.class, sim.level, sim.gear))

          %{role: bot.role, class: Map.get(@class_names, bot.class, bot.class), level: sim.level, gear_tier: sim.gear,
            max_health: trunc(Map.get(props, 7, 0)), assault_rating: round(Map.get(props, 35, 0)), armor: round(Map.get(props, 42, 0)),
            gear: Enum.map(Kit.gear(bot.class, sim.level, sim.gear), & &1.item_id),
            abilities: %{damage: length(bot.kit.damage), heal: length(bot.kit.heal), interrupt: length(bot.kit.interrupt)}}
        end,
      settings: %{dodge: sim.dodge, tick_ms: sim.tick_ms, engage_delay_ms: sim.engage_delay_ms, seed: sim.seed, attempts: sim.attempts,
                  time_limit_s: div(sim.time_limit_ms, 1000), resources: "unlimited", gear: sim.gear, strategy: inspect(sim.strategy),
                  overrides: sim.overrides}
    }
  end

  defp spell_name(id) do
    case BezgelorData.Store.get(:spells, id) do
      {:ok, %{description: d}} when is_binary(d) and d != "" -> d
      _ -> "Spell4 #{id}"
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
