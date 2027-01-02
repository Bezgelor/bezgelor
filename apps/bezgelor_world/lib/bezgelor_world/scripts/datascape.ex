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
    * **Getting around**: the System Daemons' death brings a Teleporter (65631)
      to their room, which leads to the Oculus, and the client's two
      Teleportation Consoles there. Using one shows its menu, an action bar of 30
      seconds (derived: 65632 casts 75459, which proxies 75079, ActionBarSet
      1560, the three elemental wings; 65719 casts 75460, which proxies 75081,
      ActionBarSet 1561, the five branch rooms). Each button is a teleport of the
      client's own (3 s, Spell4 75061-75082 to WorldLocation2 47449-47456), so
      the spells do it all and this script only places the units. No bar names
      the vortices: three Teleporters in the Oculus lead there once a branch room
      is cleared (designed). A Teleporter at each destination leads back.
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

  # "Teleportation Console" and "Teleportation Console 2": the wings' menu and the branch rooms'.
  @console 65_632
  @rooms_console 65_719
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
  @escher_minis [49_985, 48_065, 48_374]

  # WorldLocation2 49660, where the test realm's "Teleport to Oculus Core" (Spell4 79282) leads. The client has a floor
  # here and under the units round it.
  @oculus_arrival {492.36, -198.86, -178.4}
  @console_at {496.36, -198.86, -178.4}
  @rooms_console_at {496.36, -198.85, -184.4}
  # The Teleporters to the vortices, Alpha nearest to the consoles: 10 m apart, so that one's reach is not another's.
  @vortex_ways [
    alpha: {508.4, -198.99, -190.4},
    beta: {518.4, -198.99, -190.4},
    delta: {528.4, -199.0, -190.4}
  ]
  @daemons_teleporter_at {133.2, -225.9, -110.0}
  @exit_at {618.0, -196.0, -156.0}

  # the progression teleporters' destinations: key, name, position (derived, WorldLocation2 47449-47456; the vortices'
  # are designed, 35 m before the pair), unlock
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

  # Where the Teleporter back stands at each destination: on the client's floor, some 8 m from the arrival, so nobody
  # arrives in its reach.
  @ways_back %{
    earth: {3305.0, -794.7, 3496.7},
    water: {3217.8, -696.4, -3594.0},
    fire: {-4383.4, -826.5, 2635.7},
    escher: {-21_894.6, 815.6, -14_377.5},
    maelstrom: {7329.3, -253.5, -12_029.7},
    gloomclaw: {4302.1, -569.5, -17_087.2},
    limbo: {-9810.6, -723.9, -16_398.2},
    lattice: {16_828.6, -359.1, -17_814.4},
    alpha: {-14_301.5, -551.6, 17_835.0},
    beta: {-4046.0, -577.7, 17_838.0},
    delta: {9748.0, -525.9, 17_833.0}
  }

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

  @vortices_open "The Teleporters along the wall lead to the Elemental Vortices: Alpha, then Beta, then Delta."

  @avalanche_key "frost_boulder_avalanche"
  @escher_keys ~w(abstract_augmentation_algorithm hyper_accelerated_skeledroid augmented_herald_of_avatus)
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
  def rooms_console_at, do: @rooms_console_at
  def vortex_ways, do: @vortex_ways
  def ways_back, do: @ways_back
  def destinations, do: @destinations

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
    done = MapSet.new(defeated)

    spawns =
      for {v, {fixed, floating}} <- roster, not MapSet.member?(pairs_done, v), g <- [fixed, floating] do
        {x, y, z} = @vortices[v]
        dx = if g == fixed, do: -9.0, else: 9.0
        {:spawn, @guardians[g], {x + dx, y, z}, %{tag: {:guardian, g}, faction: 1209, level: 50}}
      end

    reopened =
      (if daemons?, do: [{:public_event, :advance, @event, 385, 1}] ++ oculus_gear(), else: []) ++
        if(unlocked?(:branch, %{done: done}), do: open_vortices(), else: []) ++
        for(v <- pairs_done, do: {:public_event, :advance, @event, @vortex_objective[v], 1})

    {[{:public_event, :start, @event}, {:timer, :seal, 500}] ++ spawns ++ reopened,
     %{
       started_at: now(ctx),
       engaged: MapSet.new(),
       engaged_at: %{},
       failed: MapSet.new(),
       done: done,
       roster: roster,
       dead: %{},
       pairs_done: pairs_done,
       probes: MapSet.new(),
       escher: MapSet.new(),
       antlions: 0,
       deaths: 0,
       complete: false,
       seal_open: MapSet.size(pairs_done) == 3
     }}
  end

  defp oculus_gear do
    [
      {:spawn, @console, @console_at, %{tag: :console}},
      {:spawn, @rooms_console, @rooms_console_at, %{tag: :console}},
      {:spawn, @teleporter, @daemons_teleporter_at, %{tag: :daemons_teleporter}}
    ] ++ ways_back(:daemons) ++ [{:timer, :gear_flags, 300}]
  end

  defp open_vortices do
    ways = for {v, at} <- @vortex_ways, do: {:spawn, @teleporter, at, %{tag: {:vortex_way, v}}}
    ways ++ ways_back(:branch) ++ [{:timer, :gear_flags, 300}]
  end

  defp ways_back(unlock) do
    for {key, _name, _at, ^unlock} <- @destinations,
        do: {:spawn, @teleporter, @ways_back[key], %{tag: :return_teleporter}}
  end

  @impl true
  def on_timer(:seal, _data, ctx) do
    if state(ctx).seal_open,
      do: :ok,
      else: [{:set_flags, {:creature_id, @avatus}, %{invulnerable: true, passive: true}}]
  end

  def on_timer(:gear_flags, _data, _ctx) do
    vortex_ways = for {v, _at} <- @vortex_ways, do: {:vortex_way, v}

    for tag <- [:console, :daemons_teleporter, :return_teleporter] ++ vortex_ways, reduce: [] do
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
    {timers, %{s | engaged: MapSet.put(s.engaged, boss), engaged_at: engaged_at}}
  end

  defp signal("boss_reset", data, ctx) do
    s = state(ctx)
    boss = boss_id(data)
    {[], %{s | engaged: MapSet.delete(s.engaged, boss), engaged_at: Map.delete(s.engaged_at, boss)}}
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

  # Each place is far from the last, so the client gets its loading screen: the floor has to be there on arrival.
  defp signal("teleporter_used", %{player: player, unit: unit}, ctx) do
    {name, to} =
      Enum.find_value(@destinations, {"The Oculus", @oculus_arrival}, fn {key, name, at, _} ->
        if unit in Context.spawned(ctx, {:vortex_way, key}), do: {name, at}
      end)

    Logger.info("[Raid] #{inspect(player)} takes the teleporter to #{name}", zone_id: @world)
    [{:push, player, to, loading_screen: true}]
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
    s = state(ctx)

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

    after_ = %{s | engaged: MapSet.delete(s.engaged, boss), done: MapSet.put(s.done, boss)}

    opened =
      if unlocked?(:branch, after_) and not unlocked?(:branch, s), do: open_vortices(), else: []

    {Enum.map(held, &{:public_event, :advance, @event, &1, 1}) ++ opened, after_}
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

    {saved ++ held ++ core, %{s | pairs_done: pairs_done, seal_open: all?}}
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

  # -- the consoles -----------------------------------------------------------------------

  # The console's own spell shows its menu. What no button says is where the ways to the vortices are.
  @impl true
  def on_activate(player, %{creature_id: id}, kind, ctx)
      when id in [@console, @rooms_console] and kind in [:activate, :plain, :interact] do
    s = state(ctx)

    told =
      if unlocked?(:branch, s),
        do: [{:whisper, {:creature_id, id}, player.guid, @vortices_open}],
        else: []

    {told, s}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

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
  stepping onto it (4 m) is moved by the map script
  (`BezgelorWorld.Scripts.Datascape`), which knows where each one leads: to a
  vortex from the three in the Oculus, else to the Oculus. The unit has no
  activate spell in the client tables we read, so the trigger is its range
  (designed).
  """
  use BezgelorWorld.Script, creature: [65_631], range: 4.0

  @impl true
  def on_enter_range(player, ctx),
    do: [{:signal, :map, :teleporter_used, %{player: player.guid, unit: ctx.owner}}]
end
