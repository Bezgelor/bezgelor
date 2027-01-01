defmodule BezgelorWorld.Scripts.Datascape do
  @moduledoc """
  The Datascape (world 1333, 20-player raid; 40 at launch): the map script, one
  per instance. Research: `docs/raids/datascape.md`; data: `datascape.json`
  (spawns, the bosses', minibosses', units' and trash encounter blocks) and
  `public_event_dungeons.json` (event 157). Build notes:
  `docs/research/2026-10-13-datascape.md`.

    * **Public event 157** "Reconstructive Memory Dive" (derived) for every
      player of the instance. The sequence is the guides' (reference, Origination
      Jabbit): the System Daemons guard the way into the Oculus (385), the three
      elemental pairs (395-397: Megalith, Hydroflux and Visceralus with a weekly
      partner each), the datacores placed in the Caretaker's Memory Core (398),
      Avatus (399). The branch bosses (Maelstrom Authority, Gloomclaw, Limbo
      Infomatrix, Volatility Lattice), the wings' minibosses and the challenges
      are bonus objectives, in any order.
    * **Getting around** (designed; the client's own menu is an action bar,
      `ActionBarSet`, which is not built): the System Daemons' death brings a
      Teleporter (65631) to their room, which leads to the Oculus, where a
      Teleportation Console (65632) sends whoever activates it to the next
      destination of the progression teleporters (Spell4 75061-75090, derived
      WorldLocation2 47449-47456, 47472), the vortices once a branch room is
      cleared; a Teleporter at each destination brings the player back.
    * **The weekly pairs** (reference: "Earth, Water and Life fixed, each paired
      with Fire, Air or Logic", wiki Elemental Guardians): a seeded permutation of
      Air, Fire and Logic over the vortices Alpha, Beta, Delta, from the lockout
      week, so every instance of a week agrees (designed seed; `roster/1`).
    * **The Avatus seal** (designed): Avatus can't be hurt until the third pair
      is dead (the datacores are placed on the third kill: objective 398).
    * **Challenges** (derived objectives, script-held: they succeed when their
      boss dies unless failed): Immortal (2579-2589, 2651, 2652: a death while the
      boss is engaged), the bosses' own (2503-2505, 2512, 2521-2522, the pairs'),
      Cool Running (2518: two minutes), Defy Perspective (2526: 25 minutes),
      Firewalker (2519). The bosses' scripts fail them by signal
      (`challenge_failed`).
    * **The end**: Avatus's death completes 399 and the event, opens the exit
      (Creature2 65316, "Leave the Datascape") and emits `instance.completed` per
      player.

  The raid lockout (weekly; any boss or miniboss kill saves) is the instance
  manager's: every encounter of the data saves on its kill; Limbo and the pairs
  are saved by this script (`Manager` `:encounter_defeated`).

  Logging `[Raid]`; events `encounter.*`, `instance.completed`.
  """
  use BezgelorWorld.Script, map: 1333

  require Logger

  alias BezgelorWorld.Instances.{Manager, Rules}
  alias BezgelorWorld.Script.Context

  @event 157
  @world 1333

  @console 65_632
  @teleporter 65_631
  @exit_portal 65_316
  @instance_portal 14

  @avatus 30_505
  @daemons [30_495, 30_496]
  @wdb 48_213
  # The Oculus probes P2-Z, TX-67 and ED-1 (Creature2 31667, 61818, 61819) and the objectives that name them (648-650).
  @probes %{31_667 => 648, 61_818 => 649, 61_819 => 650}
  @avalanche 31_677
  @targresh 48_177

  # WL49660 (test-realm teleport): the client has a floor here and four
  # metres east, where the console stands. Both arrivals must reach it.
  @oculus_arrival {492.36, -198.86, -178.4}
  @console_at {496.36, -198.86, -178.4}
  @daemons_teleporter_at {133.2, -225.9, -110.0}
  @exit_at {618.0, -196.0, -156.0}

  # the progression teleporters' destinations: key, name, position (derived, WorldLocation2 47449-47456), unlock
  @destinations [
    {:earth, "Earthen Biomes", {3299.0, -793.7, 3490.7}, :daemons},
    {:water, "Glacial Fortress", {3212.8, -694.9, -3599.5}, :daemons},
    {:fire, "Obsidian Wastes", {-4388.9, -824.0, 2629.7}, :daemons},
    {:escher, "Contemplations on Perspective", {-21_900.6, 816.3, -14_383.5}, :daemons},
    {:maelstrom, "Quantum Maelstrom", {7323.3, -252.8, -12_035.7}, :daemons},
    {:gloomclaw, "Corrupted Assembly Corridor", {4296.1, -565.6, -17_093.2}, :daemons},
    {:limbo, "Limbo Infomatrix", {-9816.6, -722.8, -16_404.2}, :daemons},
    {:lattice, "Volatility Lattice", {16_822.6, -358.7, -17_820.4}, :daemons},
    {:alpha, "Elemental Vortex Alpha", {-14_307.5, -551.8, 17_841.0}, :branch},
    {:beta, "Elemental Vortex Beta", {-4052.0, -578.0, 17_844.0}, :branch},
    {:delta, "Elemental Vortex Delta", {9742.0, -526.0, 17_839.0}, :branch}
  ]

  @vortices %{alpha: {-14_307.55, -551.83, 17_876.13}, beta: {-4052.0, -578.0, 17_879.0}, delta: {9742.0, -526.0, 17_874.0}}
  @floating [:air, :fire, :logic]
  @guardians %{earth: 30_499, water: 30_500, life: 30_501, air: 30_502, fire: 30_503, logic: 30_504}
  @guardian_names %{earth: "Megalith", water: "Hydroflux", life: "Visceralus", air: "Aileron", fire: "Pyrobane", logic: "Mnemesis"}
  @vortex_objective %{alpha: 395, beta: 396, delta: 397}
  @datacore %{alpha: 386, beta: 2048, delta: 2049}
  @memory_core 398
  @immortal_guardian %{earth: 2584, water: 2585, fire: 2586, logic: 2587, air: 2651, life: 2652}
  # the pairs' challenges (derived texts, PublicEventObjective 2506-2511, 2523-2525)
  @pair_challenge %{
    {:earth, :air} => 2506,
    {:earth, :fire} => 2507,
    {:earth, :logic} => 2508,
    {:water, :air} => 2509,
    {:water, :fire} => 2510,
    {:water, :logic} => 2511,
    {:life, :air} => 2523,
    {:life, :fire} => 2524,
    {:life, :logic} => 2525
  }

  # boss id (the "engaged" signal's) => {kill objective, challenges, immortal}
  @bosses %{
    "system_daemons" => {385, [2503], 2579},
    "maelstrom_authority" => {390, [2504], 2580},
    "gloomclaw" => {393, [2505], 2581},
    "volatility_lattice" => {394, [2522], 2588},
    "limbo_infomatrix" => {392, [], 2589},
    "avatus" => {399, [2512], 2583}
  }

  @avalanche_key "frost_boulder_avalanche"
  @havok_objective 2521
  @havok 9
  @cool_running 2518
  @cool_running_ms 120_000
  @defy_perspective 2526
  @defy_ms 1_500_000
  @firewalker 2519
  @firewalker_spell 47_921
  @ragnarok 49_890

  def public_event, do: @event
  def oculus_arrival, do: @oculus_arrival
  def console_at, do: @console_at
  def destinations, do: @destinations

  # Designed triggers. The July 1 2014 notes mention miniboss unlocks; the
  # Protogames notes (PCGamesN) mention a crypt before Abstract Augmentation
  # Algorithm and one closer to Avatus. Neither gives exact coordinates.
  # Use the live progression landings, with client floor heights for two of
  # them. WorldLocation2 49660 is supported (client floor -198.897), about
  # 126 m from Avatus. The old console arrival had no floor within 7 m.
  @minis %{
    31_885 => {"bio_enhanced_broodmother", :earth},
    48_168 => {"fully_optimized_canimid", :earth},
    48_171 => {"logic_guided_rockslide", :earth},
    @avalanche => {@avalanche_key, :water},
    31_674 => {"frostbringer_warlock", :water},
    48_295 => {"warmonger_agratha", :fire},
    48_916 => {"warmonger_chuna", :fire},
    48_917 => {"warmonger_talarii", :fire},
    @targresh => {"grand_warmonger_targresh", :fire},
    49_985 => {"abstract_augmentation_algorithm", :escher},
    48_065 => {"hyper_accelerated_skeledroid", :escher},
    48_374 => {"augmented_herald_of_avatus", :escher}
  }
  @escher_keys for {_, {key, :escher}} <- @minis, do: key
  @escher_minis for {id, {_, :escher}} <- @minis, do: id
  @routes Map.merge(Map.new(Map.values(@minis)), %{
            "system_daemons" => :halls,
            "optimized_memory_probes" => :oculus,
            "maelstrom_authority" => :maelstrom,
            "gloomclaw" => :gloomclaw,
            "limbo_infomatrix" => :limbo,
            "volatility_lattice" => :lattice
          })

  def checkpoint(%{route: :halls}), do: crypt("Halls of the Infinite Mind", {-44.1, -227.2, -54.2})

  def checkpoint(%{route: route} = s) do
    if unlocked?(:daemons, s) do
      case List.keyfind(@destinations, route, 0) do
        {key, name, pos, _} -> crypt(name, floor_position(key, pos))
        nil -> crypt(if(s.seal_open, do: "Avatus approach", else: "The Oculus"), @oculus_arrival)
      end
    end
  end

  def checkpoint(_), do: nil

  defp crypt(name, position),
    do: {:ok, %{world_id: @world, position: position, rotation: {0.0, 0.0, 0.0}}, name}

  defp floor_position(:escher, {x, _, z}), do: {x, 814.42, z}
  defp floor_position(:limbo, {x, _, z}), do: {x, -723.875, z}
  defp floor_position(_, pos), do: pos

  defp guardian_route(s, "guardian_" <> key) do
    Enum.find_value(s.roster, fn {v, {a, b}} ->
      if key in [Atom.to_string(a), Atom.to_string(b)], do: v
    end)
  end

  defp guardian_route(_, _), do: nil

  defp enter_route(s, boss) do
    route = @routes[boss] || guardian_route(s, boss)

    cond do
      boss == "avatus" and s.seal_open -> %{s | route: :oculus}
      boss in s.done or is_nil(route) -> s
      route == :halls -> %{s | route: route}
      not unlocked?(:daemons, s) -> s
      route in s.pairs_done -> s
      is_map_key(@vortices, route) and not unlocked?(:branch, s) -> s
      true -> %{s | route: route}
    end
  end

  @doc """
  The weekly roster: for each vortex, `{fixed guardian, floating guardian}`. A seeded permutation of
  Air, Fire and Logic from the lockout week (`week` is any integer; `current_week/0` for now).
  """
  @spec roster(integer()) :: %{alpha: {atom(), atom()}, beta: {atom(), atom()}, delta: {atom(), atom()}}
  def roster(week) do
    [a, b, d] = Enum.sort_by(@floating, &:erlang.phash2({:datascape, week, &1}))
    %{alpha: {:earth, a}, beta: {:water, b}, delta: {:life, d}}
  end

  @doc "The lockout week: the next weekly reset's date in weeks, so one number per reset period."
  def current_week do
    Rules.reset_at(:weekly, DateTime.utc_now()) |> DateTime.to_date() |> Date.to_gregorian_days() |> div(7)
  end

  @doc "The vortex a guardian stands in this week, or nil."
  def vortex_of(roster, guardian) do
    Enum.find_value(roster, fn {v, {fixed, floating}} -> if guardian in [fixed, floating], do: v end)
  end

  @doc "The guardian key of a Creature2 id, or nil."
  def guardian_of(creature_id), do: Enum.find_value(@guardians, fn {k, id} -> if id == creature_id, do: k end)

  @impl true
  def on_load(ctx) do
    defeated = MapSet.new((Context.instance(ctx) || %{})[:defeated] || [])
    roster = roster(current_week())

    Logger.info(
      "[Raid] Datascape #{inspect(Context.zone(ctx))}: #{MapSet.size(defeated)} encounters already defeated; this week's pairs " <>
        Enum.map_join(roster, ", ", fn {v, {f, g}} -> "#{v}: #{@guardian_names[f]} + #{@guardian_names[g]}" end),
      zone_id: @world
    )

    pairs_done = MapSet.new(for {v, _} <- roster, "pair_#{v}" in defeated, do: v)
    daemons? = "system_daemons" in defeated

    spawns =
      for {v, {fixed, floating}} <- roster, not MapSet.member?(pairs_done, v), g <- [fixed, floating] do
        spawn_guardian(v, fixed, g)
      end

    reopened =
      (if daemons?, do: [{:public_event, :advance, @event, 385, 1}] ++ oculus_gear(), else: []) ++
        for(v <- pairs_done, do: {:public_event, :advance, @event, @vortex_objective[v], 1})

    {[{:public_event, :start, @event}, {:timer, :seal, 500}] ++ spawns ++ reopened,
     %{
       started_at: now(ctx),
       engaged: MapSet.new(),
       engaged_at: %{},
       failed: MapSet.new(),
       done: MapSet.new(for e <- defeated, do: e),
       roster: roster,
       dead: %{},
       pairs_done: pairs_done,
       route: :oculus,
       console: %{},
       returns: MapSet.new(),
       probes: MapSet.new(),
       escher: MapSet.new(),
       antlions: 0,
       deaths: 0,
       complete: false,
       seal_open: MapSet.size(pairs_done) == 3
     }}
  end

  defp spawn_guardian(v, fixed, g) do
    {x, y, z} = @vortices[v]
    dx = if g == fixed, do: -9.0, else: 9.0
    {:spawn, @guardians[g], {x + dx, y, z}, %{tag: {:guardian, g}, faction: 1209, level: 50}}
  end

  defp oculus_gear do
    [
      {:spawn, @console, @console_at, %{tag: :console}},
      {:spawn, @teleporter, @daemons_teleporter_at, %{tag: :daemons_teleporter}},
      {:timer, :gear_flags, 300}
    ]
  end

  @impl true
  def on_timer(:seal, _data, ctx) do
    if state(ctx).seal_open,
      do: :ok,
      else: [{:set_flags, {:creature_id, @avatus}, %{invulnerable: true, passive: true}}]
  end

  def on_timer(:gear_flags, _data, _ctx) do
    for tag <- [:console, :daemons_teleporter, :return_teleporter], reduce: [] do
      acc ->
        acc ++ [{:set_flags, {:spawned, tag}, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, {:spawned, tag}, false}]
    end
  end

  def on_timer(:cool_running, _data, ctx) do
    s = state(ctx)
    since = Map.get(s.engaged_at, @avalanche_key)

    if since != nil and now(ctx) - since >= @cool_running_ms - 1_000 and not MapSet.member?(s.done, @avalanche_key),
      do: fail(ctx, @cool_running, "Cool Running: two minutes passed"),
      else: :ok
  end

  def on_timer(:defy_perspective, _data, ctx) do
    s = state(ctx)
    since = Map.get(s.engaged_at, :escher)

    if since != nil and now(ctx) - since >= @defy_ms - 1_000 and MapSet.size(s.escher) < 3,
      do: fail(ctx, @defy_perspective, "Defy Perspective: 25 minutes passed"),
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- signals from the encounters --------------------------------------------------------

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), data, ctx)

  defp signal("boss_engaged", data, ctx) do
    s = state(ctx)
    boss = boss_id(data)
    escher? = boss in @escher_keys

    timers =
      cond do
        boss == @avalanche_key and not Map.has_key?(s.engaged_at, boss) -> [{:timer, :cool_running, @cool_running_ms}]
        escher? and not Map.has_key?(s.engaged_at, :escher) -> [{:timer, :defy_perspective, @defy_ms}]
        true -> []
      end

    engaged_at = s.engaged_at |> Map.put_new(boss, now(ctx)) |> then(&if(escher?, do: Map.put_new(&1, :escher, now(ctx)), else: &1))
    {timers, %{enter_route(s, boss) | engaged: MapSet.put(s.engaged, boss), engaged_at: engaged_at}}
  end

  defp signal("boss_reset", data, ctx) do
    s = state(ctx)
    boss = boss_id(data)
    s = %{s | engaged: MapSet.delete(s.engaged, boss), engaged_at: Map.delete(s.engaged_at, boss)}
    vortex = guardian_route(s, boss)

    # Dynamic guardians do not respawn. Restore only the lost partner,
    # once, and never combine kills from separate pulls.
    if vortex && vortex not in s.pairs_done && Map.has_key?(s.dead, vortex) do
      {fixed, _} = s.roster[vortex]
      spawns = for g <- s.dead[vortex], do: spawn_guardian(vortex, fixed, g)
      {spawns, %{s | dead: Map.delete(s.dead, vortex)}}
    else
      {[], s}
    end
  end

  defp signal("challenge_failed", %{objective: objective, why: why}, ctx), do: fail(ctx, objective, why)
  defp signal("challenge_failed", %{"objective" => objective, "why" => why}, ctx), do: fail(ctx, objective, why)

  # A room is cleared by its own script (Limbo: the last Keeper; saved here, no creature of it saves).
  defp signal("room_cleared", %{room: "limbo_infomatrix"}, ctx), do: room_down(ctx, "limbo_infomatrix")
  defp signal("room_cleared", %{room: room}, ctx), do: room_down(ctx, room)

  # An Infomatrix Antlion died (counted for Havok in Limbo, 2521: nine, then escape).
  defp signal("antlion_down", _data, ctx) do
    s = state(ctx)
    held = if s.antlions < @havok and not MapSet.member?(s.failed, @havok_objective), do: [{:public_event, :advance, @event, @havok_objective, 1}], else: []
    {held, %{s | antlions: s.antlions + 1}}
  end

  defp signal("teleporter_used", player, _ctx) do
    Logger.info("[Raid] #{inspect(player)} takes the teleporter to the Oculus", zone_id: @world)
    [{:push, player, @oculus_arrival}]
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
      case immortal_of(boss) do
        nil ->
          {acc, st}

        immortal ->
          {more, st} = fail(%{ctx | state: st}, immortal, "Immortal (#{boss}): #{player.name} died")
          {acc ++ more, st}
      end
    end)
  end

  def on_unit_death(%{type: :creature, creature_id: id}, _killer, ctx) do
    s =
      case @minis[id] do
        {boss, _} -> enter_route(state(ctx), boss)
        nil -> state(ctx)
      end

    cond do
      id in @daemons ->
        daemons_down(ctx)

      id == @avatus ->
        finish(ctx)

      id == @wdb ->
        room_down(ctx, "volatility_lattice")

      is_map_key(@probes, id) ->
        probe_down(ctx, @probes[id])

      id in @escher_minis ->
        held = if MapSet.member?(s.failed, @defy_perspective), do: [], else: [{:public_event, :advance, @event, @defy_perspective, 1}]
        {held, %{s | escher: MapSet.put(s.escher, id)}}

      id == @avalanche ->
        in_time? = Map.has_key?(s.engaged_at, @avalanche_key) and not MapSet.member?(s.failed, @cool_running)
        {if(in_time?, do: [{:public_event, :advance, @event, @cool_running, 1}], else: []), %{s | done: MapSet.put(s.done, @avalanche_key)}}

      id == @targresh and not MapSet.member?(s.failed, @firewalker) ->
        {[{:public_event, :advance, @event, @firewalker, 1}], s}

      is_map_key(@minis, id) ->
        {[], s}

      id in [30_497, 30_498] ->
        boss_down(ctx, if(id == 30_497, do: "maelstrom_authority", else: "gloomclaw"))

      guardian_of(id) != nil ->
        guardian_down(ctx, guardian_of(id))

      true ->
        :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  defp immortal_of(boss) do
    case @bosses[boss] do
      {_, _, immortal} -> immortal
      nil -> guardian_immortal(boss)
    end
  end

  defp guardian_immortal("guardian_" <> key) do
    case Enum.find(@guardians, fn {k, _} -> Atom.to_string(k) == key end) do
      {k, _} -> @immortal_guardian[k]
      nil -> nil
    end
  end

  defp guardian_immortal(_), do: nil

  # Both daemons die together (the module kills the other); once.
  defp daemons_down(ctx) do
    s = state(ctx)

    if MapSet.member?(s.done, "system_daemons") do
      :ok
    else
      Logger.info("[Raid] the System Daemons are down: the way into the Oculus opens", zone_id: @world)
      {actions, s} = boss_down(ctx, "system_daemons")
      {actions ++ oculus_gear(), s}
    end
  end

  # A boss down: its challenges that weren't failed succeed; the kill objective is the event's credit
  # (creature kills) or ours (rooms).
  defp boss_down(ctx, boss) do
    s = state(ctx)
    {_kill, challenges, immortal} = @bosses[boss]
    held = for o <- challenges ++ [immortal], not MapSet.member?(s.failed, o), do: o
    Logger.info("[Raid] #{boss} defeated; challenges held: #{inspect(held)}", zone_id: @world)

    {Enum.map(held, &{:public_event, :advance, @event, &1, 1}),
     %{s | route: :oculus, engaged: MapSet.delete(s.engaged, boss), done: MapSet.put(s.done, boss)}}
  end

  defp room_down(ctx, room) when room in ["limbo_infomatrix", "volatility_lattice"] do
    s = state(ctx)

    if MapSet.member?(s.done, room) do
      :ok
    else
      {kill, _, _} = @bosses[room]
      {actions, s} = boss_down(ctx, room)
      # the Lattice's WDB Avatus dies and saves itself; Limbo has no creature of its own to save it
      saved =
        if room == "limbo_infomatrix" do
          Manager.cast({:encounter_defeated, Context.zone(ctx), room})
          [{:log, :info, "[Raid] #{room} saved to the lockout"}]
        else
          []
        end

      {[{:public_event, :advance, @event, kill, 1}] ++ actions ++ saved, s}
    end
  end

  defp room_down(_ctx, _room), do: :ok

  # An Oculus probe: the objective that names it.
  defp probe_down(ctx, objective) do
    s = state(ctx)

    if MapSet.member?(s.probes, objective),
      do: :ok,
      else: {[{:public_event, :advance, @event, objective, 1}], %{s | probes: MapSet.put(s.probes, objective)}}
  end

  # A guardian died: its Immortal succeeds (unless failed); with its partner dead the pair is down.
  defp guardian_down(ctx, guardian) do
    s = state(ctx)
    vortex = vortex_of(s.roster, guardian)
    dead = Map.update(s.dead, vortex, MapSet.new([guardian]), &MapSet.put(&1, guardian))
    immortal = @immortal_guardian[guardian]
    held = if MapSet.member?(s.failed, immortal), do: [], else: [{:public_event, :advance, @event, immortal, 1}]
    s = %{s | dead: dead, engaged: MapSet.delete(s.engaged, "guardian_#{guardian}")}
    {fixed, floating} = s.roster[vortex]

    if MapSet.size(dead[vortex]) == 2 and not MapSet.member?(s.pairs_done, vortex) do
      {more, s} = pair_down(ctx, s, vortex, {fixed, floating})
      {held ++ more, s}
    else
      {held, s}
    end
  end

  defp pair_down(ctx, s, vortex, {fixed, floating} = pair) do
    challenge = @pair_challenge[pair]
    pairs_done = MapSet.put(s.pairs_done, vortex)
    all? = MapSet.size(pairs_done) == 3

    Logger.info("[Raid] the #{@guardian_names[fixed]} + #{@guardian_names[floating]} pair is down (#{MapSet.size(pairs_done)}/3)", zone_id: @world)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Elemental Pairs", mechanic: "pair_down", outcome: "#{fixed}+#{floating}"})

    Manager.cast({:encounter_defeated, Context.zone(ctx), "pair_#{vortex}"})
    saved = [{:log, :info, "[Raid] pair_#{vortex} saved to the lockout"}]

    held = if MapSet.member?(s.failed, challenge), do: [], else: [{:public_event, :advance, @event, challenge, 1}]

    # The datacore of the vortex; the third places them in the Memory Core (designed): Avatus opens.
    core =
      [{:public_event, :advance, @event, @vortex_objective[vortex], 1}, {:public_event, :advance, @event, @datacore[vortex], 1}] ++
        if(all?, do: [{:public_event, :advance, @event, @memory_core, 1}, {:set_flags, {:creature_id, @avatus}, %{invulnerable: false, passive: false}}], else: [])

    {saved ++ held ++ core, %{s | route: :oculus, pairs_done: pairs_done, seal_open: all?}}
  end

  # -- challenges from creature spells ----------------------------------------------------

  @impl true
  def on_creature_spell(_caster, spell4_id, hit, ctx) do
    players = Enum.filter(hit, &(Context.player(ctx, &1) != nil))

    cond do
      players == [] -> :ok
      spell4_id == @firewalker_spell -> fail(ctx, @firewalker, "Firewalker: Meteor Storm's fire hit a player")
      spell4_id == @ragnarok -> fail(ctx, 2507, "The Floor Is Lava: Ragnarok hit a player")
      true -> :ok
    end
  end

  defp fail(ctx, objective, why) do
    s = state(ctx)

    if MapSet.member?(s.failed, objective) or s.complete do
      {[], s}
    else
      Logger.info("[Raid] challenge lost: #{why}", zone_id: @world)
      Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Datascape", mechanic: "challenge #{objective}", outcome: "failed"})
      {[{:public_event, :fail, @event, objective}], %{s | failed: MapSet.put(s.failed, objective)}}
    end
  end

  # -- the console ------------------------------------------------------------------------

  @impl true
  def on_activate(player, %{creature_id: @console}, kind, ctx) when kind in [:activate, :plain, :interact] do
    s = state(ctx)
    open = for {_k, _n, _p, unlock} = d <- @destinations, unlocked?(unlock, s), do: d

    if open == [] do
      :ok
    else
      idx = rem(Map.get(s.console, player.guid, -1) + 1, length(open))
      {key, name, {x, y, z}, _} = Enum.at(open, idx)
      Logger.info("[Raid] #{player.name} uses the Teleportation Console: #{name}", zone_id: @world)
      Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Datascape", mechanic: "console", outcome: Atom.to_string(key)})

      {[
         {:whisper, {:creature_id, @console}, player.guid, "Teleporting to #{name}. Use the console again for the next destination."},
         {:push, player.guid, {x, y, z}}
       ] ++ return_teleporter(s, key, {x, y, z}), %{s | console: Map.put(s.console, player.guid, idx), returns: MapSet.put(s.returns, key)}}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # A Teleporter at each destination, once (back to the Oculus).
  defp return_teleporter(s, key, {x, y, z}) do
    if MapSet.member?(s.returns, key),
      do: [],
      else: [{:spawn, @teleporter, {x + 6.0, y, z + 6.0}, %{tag: :return_teleporter}}, {:timer, :gear_flags, 300}]
  end

  defp unlocked?(:daemons, s), do: MapSet.member?(s.done, "system_daemons")
  defp unlocked?(:branch, s), do: Enum.any?(~w(limbo_infomatrix volatility_lattice gloomclaw), &MapSet.member?(s.done, &1))

  # -- the end -------------------------------------------------------------------------------

  defp finish(ctx) do
    {actions, s} = boss_down(ctx, "avatus")
    elapsed = now(ctx) - s.started_at
    Logger.info("[Raid] Avatus defeated after #{div(elapsed, 1000)} s (#{s.deaths} deaths)", zone_id: @world)
    {x, y, z} = @exit_at

    {actions ++
       [
         {:public_event, :complete, @event, :success},
         {:spawn, @exit_portal, {x, y, z}, %{entity_type: @instance_portal, tag: :exit}}
       ], %{s | complete: true}}
  end

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    s = state(ctx)
    elapsed_s = div(now(ctx) - s.started_at, 1000)

    all = Enum.flat_map(@bosses, fn {_, {_, c, i}} -> [i | c] end) ++ Map.values(@pair_challenge) ++ Map.values(@immortal_guardian)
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

    Logger.info("[Raid] event 157 finished: #{result}, #{s.deaths} deaths, #{held} challenges held", zone_id: @world)
    :ok
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.Datascape.Teleporter do
  @moduledoc """
  The Datascape's progression Teleporter (Creature2 65631, derived): a player
  stepping onto it (4 m) is moved to the Oculus by the map script
  (`BezgelorWorld.Scripts.Datascape`). The unit has no activate spell in the
  client tables we read, so the trigger is its range (designed).
  """
  use BezgelorWorld.Script, creature: [65_631], range: 4.0

  @impl true
  def on_enter_range(player, _ctx), do: [{:signal, :map, :teleporter_used, player.guid}]
end
