defmodule BezgelorWorld.Scripts.GeneticArchives.DreadphageOhmna do
  @moduledoc """
  Dreadphage Ohmna (Genetic Archives, objective 415; Creature2 49395), the
  encounter block in `genetic-archives.json` (phases and rotation) plus the
  power cores, the leeches, the submerges, the tentacles and the Ravenous
  Maws. Research: `docs/raids/genetic-archives.md` ("6. Dreadphage Ohmna").

    * **Power cores** (meters 2157 N, 2158 E, 2159 S, 2160 W of event 159,
      100 each, derived; at WorldLocation2 39608 / 39607 / 39610 / 39609, the
      compass labels a guess): a Phageborn Plasma Leech (49695) appears on a
      random core every 25 s (reference: "A plasma leech begins draining")
      and drains it by 1 a second while it lives (designed: an untended core
      empties in 100 s). A core at 0 fails "Power Conservation" (2502) and
      empowers her: her damage x 1.25 per drained core (guess for the
      research's open "wipes or empowers her").
    * **Submerges** at 85 % and 65 % (guess; reference: "Add interphases,
      Dreadphage Ohmna submerges"): she can't be hurt for 25 s (47975);
      Genetic Mutations (49503, 50841-50844) walk in from the four cores; each
      that reaches her is eaten (Gene Splice 47494) and heals her 2 % (designed).
    * **50 %** (reference): a tentacle (Ohmna's Tentacle 54609) on a random
      player every 20 s, casting Genetic Spew (58817, 5 s, interruptible).
    * **17 %** (RaidCore warns at 20/17 %; the guides say 15 %): three Ravenous
      Maws (62881) north, south-east and south-west of her (30 m, guess).
    * **8 %** (guess for "the final phase"): Might of the Dreadphage (72641),
      the giant Torrent and Body Slam (the JSON's phase "final").

  Not built (open in the doc): the platform tiles that Body Slam breaks and
  the Bio-Phage goo (47671) under them, Corner Prey (60933).

  Script state: `cores` (`%{objective => energy}`), `leeches` (`%{core => true}`),
  `drained`, `submerged`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter, PlaceHealth}

  @event 159
  @cores %{2157 => {2792.5, -446.7, -199.3}, 2158 => {2879.5, -447.4, -112.0}, 2159 => {2792.8, -447.0, -28.4}, 2160 => {2707.2, -447.4, -111.3}}
  @leech 49_695
  @mutations [49_503, 50_841, 50_842, 50_843, 50_844]
  @tentacle 54_609
  @maw 62_881
  @invulnerable 47_975
  @gene_splice 47_494
  @might 72_641

  @leech_every 25_000
  @drain_tick 1_000
  @drain_per_tick 1
  @empower 1.25
  @submerge_ms 25_000
  @eat_range 8.0
  @eat_heal_pct 2.0
  @tentacle_every 20_000
  # Adds' health: the archived pages' (reference: the leech, the Maw), else the client's formula (derived: the tentacle's row
  # gives it 7,000; the five mutations, within the range of their page).
  @add_health %{49_695 => 524_108, 54_609 => 7_056, 62_881 => 6_001_722, 49_503 => 476_014, 50_841 => 171_409, 50_842 => 193_409, 50_843 => 343_409, 50_844 => 128_409}

  def cores, do: @cores

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), fresh(anchor(ctx)))}
    end)
  end

  defp fresh(anchor), do: %{anchor: anchor, cores: Map.new(@cores, fn {o, _} -> {o, 100} end), leeches: %{}, drained: 0, submerged: false, eaten: 0}

  defp anchor(ctx) do
    case Context.owner(ctx) do
      %{spawn_position: {_, _, _} = p} -> p
      %{position: p} -> p
      _ -> {0.0, 0.0, 0.0}
    end
  end

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn _ctx ->
      meters = for {o, _} <- @cores, do: {:public_event, :set, @event, {o, 100}}
      meters ++ [{:timer, :leech, 10_000}, {:timer, :drain, @drain_tick}]
    end)
  end

  # Phase entries from the JSON (signals).
  @impl true
  def on_signal("submerge", _data, ctx) do
    s = state(ctx)
    Logger.info("[Script] Dreadphage Ohmna submerges", zone_id: ctx.world_id)
    mechanic(ctx, "submerge", "started")
    {ax, ay, az} = s.anchor

    adds =
      for {{_o, {cx, _, cz}}, k} <- Enum.with_index(@cores) do
        {:spawn, Enum.at(@mutations, rem(k + s.eaten, length(@mutations))), {cx, ay, cz}, %{tag: :mutations, faction: 1209}}
      end

    {[{:say, :self, "Dreadphage Ohmna submerges!"}, {:apply_aura, :self, @invulnerable}, {:set_flags, :self, %{invulnerable: true}}, {:hold, :self, @submerge_ms}] ++
       adds ++ [{:timer, :mutations_walk, 300}, {:timer, :eat_check, 1_000}, {:timer, :resurface, @submerge_ms}, {:timer, :add_health, 200}], %{s | submerged: true}}
    |> then(fn {a, st} -> {a, Map.put(st, :walk_to, {ax, ay, az})} end)
  end

  def on_signal("tentacles", _data, ctx) do
    Logger.info("[Script] The Archives tremble... (tentacles)", zone_id: ctx.world_id)
    [{:say, :self, "The Archives tremble as Dreadphage Ohmna's tentacles burst through the floor!"}, {:timer, :tentacle, 2_000}]
  end

  def on_signal("maws", _data, ctx) do
    {ax, ay, az} = state(ctx).anchor
    Logger.info("[Script] Dreadphage Ohmna: three Ravenous Maws", zone_id: ctx.world_id)
    mechanic(ctx, "ravenous_maws", "spawned")
    # North, south-east, south-west (-Z north, guess).
    for a <- [-:math.pi() / 2, :math.pi() / 6, 5 * :math.pi() / 6] do
      {:spawn, @maw, {ax + 30.0 * :math.cos(a), ay, az + 30.0 * :math.sin(a)}, %{tag: :maws, aggro: true, faction: 1209}}
    end ++ [{:timer, :add_health, 200}]
  end

  def on_signal("final", _data, ctx) do
    Logger.info("[Script] Dreadphage Ohmna: Might of the Dreadphage", zone_id: ctx.world_id)
    mechanic(ctx, "final_phase", "started")
    [{:cast, :self, @might, :self}]
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_timer(:leech, _data, ctx) do
    s = state(ctx)

    if s.phase do
      free = for {o, e} <- s.cores, e > 0, not Map.has_key?(s.leeches, o), do: o

      case free do
        [] ->
          [{:timer, :leech, @leech_every}]

        _ ->
          core = Enum.random(free)
          Logger.info("[Script] Dreadphage Ohmna: a plasma leech begins draining core #{core}", zone_id: ctx.world_id)
          {[{:spawn, @leech, @cores[core], %{tag: {:leech, core}, aggro: true, faction: 1209}}, {:timer, :leech, @leech_every}, {:timer, :add_health, 200}],
           %{s | leeches: Map.put(s.leeches, core, true)}}
      end
    else
      :ok
    end
  end

  def on_timer(:drain, _data, ctx) do
    s = state(ctx)

    if s.phase do
      {cores, leeches, events} =
        Enum.reduce(s.leeches, {s.cores, s.leeches, []}, fn {core, _}, {cores, leeches, ev} ->
          alive = Enum.any?(Context.spawned(ctx, {:leech, core}), &match?(%{alive?: true}, Context.creature(ctx, &1)))

          cond do
            not alive -> {cores, Map.delete(leeches, core), ev}
            true -> {Map.update!(cores, core, &max(&1 - @drain_per_tick, 0)), leeches, ev ++ [core]}
          end
        end)

      meters = for core <- Enum.uniq(events), do: {:public_event, :set, @event, {core, cores[core]}}
      newly = for core <- Enum.uniq(events), s.cores[core] > 0, cores[core] == 0, do: core
      drained = s.drained + length(newly)

      empower =
        if newly == [] do
          []
        else
          Logger.info("[Script] Dreadphage Ohmna: core #{inspect(newly)} drained (#{drained}), she grows stronger", zone_id: ctx.world_id)
          mechanic(ctx, "power_core", "drained")
          base = get_in(args(ctx), [:tuning, Encounter.difficulty(ctx), :damage_scale]) || 1.0

          [{:set_damage_scale, :self, base * :math.pow(@empower, drained)}, {:signal, :map, :challenge_failed, %{objective: 2502, why: "Power Conservation: a power core was drained"}}] ++
            Enum.map(newly, &{:despawn, {:spawned, {:leech, &1}}})
        end

      leeches = Map.drop(leeches, newly)
      {meters ++ empower ++ [{:timer, :drain, @drain_tick}], %{s | cores: cores, leeches: leeches, drained: drained}}
    else
      :ok
    end
  end

  def on_timer(:mutations_walk, _data, ctx) do
    to = state(ctx)[:walk_to] || state(ctx).anchor
    for m <- Context.spawned(ctx, :mutations), do: {:move_to, m, to, 4.0}
  end

  def on_timer(:eat_check, _data, ctx) do
    s = state(ctx)

    if s.submerged do
      arrived =
        for m <- Context.spawned(ctx, :mutations), %{alive?: true, position: p} <- [Context.creature(ctx, m)], Context.distance(p, s.anchor) <= @eat_range, do: m

      eat =
        if arrived == [] do
          []
        else
          mechanic(ctx, "gene_splice", "#{length(arrived)}_eaten")
          owner = Context.owner(ctx)
          pct = min((owner && owner.health_pct || 100.0) + @eat_heal_pct * length(arrived), 100.0)
          [{:cast, :self, @gene_splice, :self}, {:set_health, :self, {:pct, pct}}] ++ Enum.map(arrived, &{:despawn, &1})
        end

      {eat ++ [{:timer, :eat_check, 1_000}], %{s | eaten: s.eaten + length(arrived)}}
    else
      :ok
    end
  end

  def on_timer(:resurface, _data, ctx) do
    Logger.info("[Script] Dreadphage Ohmna resurfaces", zone_id: ctx.world_id)
    {[{:set_flags, :self, %{invulnerable: false}}, {:hold, :self, 0}, {:despawn, {:spawned, :mutations}}], %{state(ctx) | submerged: false}}
  end

  def on_timer(:tentacle, _data, ctx) do
    s = state(ctx)

    if s.phase do
      case Context.random_player(ctx, 120.0, s.anchor) do
        %{position: p} -> [{:spawn, @tentacle, p, %{tag: :tentacles, aggro: true, faction: 1209}}, {:timer, :tentacle, @tentacle_every}, {:timer, :add_health, 200}]
        nil -> [{:timer, :tentacle, @tentacle_every}]
      end
    else
      :ok
    end
  end

  # A new add takes its health (once: an add already at it is left alone).
  def on_timer(:add_health, _data, ctx) do
    tags = [:mutations, :tentacles, :maws] ++ for(o <- Map.keys(@cores), do: {:leech, o})

    for tag <- tags, guid <- Context.spawned(ctx, tag), %{alive?: true, creature_id: id, max_health: m} <- [Context.creature(ctx, guid)],
        h = @add_health[id], h != nil, whole = PlaceHealth.of(ctx, h), m != whole,
        do: {:set_max_health, guid, whole}
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {cleanup(), Map.merge(state(ctx), fresh(state(ctx).anchor))}
    end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn _ctx -> cleanup() end)
  end

  defp cleanup do
    [{:despawn, {:spawned, :mutations}}, {:despawn, {:spawned, :tentacles}}, {:despawn, {:spawned, :maws}}] ++
      for(o <- Map.keys(@cores), do: {:despawn, {:spawned, {:leech, o}}})
  end

  defp mechanic(ctx, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Dreadphage Ohmna", mechanic: mechanic, outcome: outcome, world_id: ctx.world_id, instance_id: instance_id})
  end
end

defmodule BezgelorWorld.Scripts.GeneticArchives.OhmnaTentacle do
  @moduledoc "Ohmna's Tentacle (Creature2 54609): Genetic Spew (58817, a 5 s cone, interruptible) at a player every 10 s (guess). See `GeneticArchives.DreadphageOhmna`."
  use BezgelorWorld.Script, creature: [54_609]

  @impl true
  def on_load(_ctx), do: [{:set_flags, :self, %{stationary: true}}, {:set_interrupt_armor, :self, 0}, {:timer, :spew, 3_000}]

  @impl true
  def on_timer(:spew, _data, ctx) do
    case BezgelorWorld.Script.Context.random_player(ctx, 30.0) do
      %{guid: g} -> [{:cast, :self, 58_817, g}, {:timer, :spew, 10_000}]
      nil -> [{:timer, :spew, 10_000}]
    end
  end

  def on_timer(_n, _d, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.GeneticArchives.RavenousMaw do
  @moduledoc "A Ravenous Maw of the Dreadphage (Creature2 62881): her Body Slam (72662) and Erupt (72701) every 15 s, alternating (guess). See `GeneticArchives.DreadphageOhmna`."
  use BezgelorWorld.Script, creature: [62_881]

  @impl true
  def on_load(_ctx), do: {[{:set_flags, :self, %{stationary: true}}, {:timer, :maw, 6_000}], %{n: 0}}

  @impl true
  def on_timer(:maw, _data, ctx) do
    n = ctx.state.n
    spell = if rem(n, 2) == 0, do: 72_662, else: 72_701
    {[{:cast, :self, spell, :target}, {:timer, :maw, 15_000}], %{n: n + 1}}
  end

  def on_timer(_n, _d, _ctx), do: :ok
end
