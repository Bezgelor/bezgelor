defmodule BezgelorWorld.Scripts.GeneticArchives do
  @moduledoc """
  The Genetic Archives (world 1462, 20-player raid): the map script, one per
  instance. Research: `docs/raids/genetic-archives.md`; data:
  `genetic-archives.json` (spawns, the six bosses', ten minibosses' and trash
  encounter blocks, the Convergence's and Prototypes' `units`) and
  `public_event_dungeons.json` (event 159). Build notes:
  `docs/research/2026-10-12-genetic-archives.md`.

    * **Public event 159** "From Archives into Armies" (derived) for every
      player of the instance: Act 1 (the Fetid Miscreation unlocks Act 2), the
      four Malfunctioning minibosses (the "Ohmna seal"), then Dreadphage Ohmna;
      the other bosses, minibosses, event rooms and challenges are bonus
      objectives. The event reveals them as the raid gets there (`reveal`):
      the first floor's on entry, the second floor's room by room. The
      Malfunctioning four open when the Phageborn Convergence (416) succeeds,
      not with the Fetid's death (guess, `public_event_dungeons.json`; a kill
      of one made before that counts when they open), or on load when the
      lockout already has the Convergence.
    * **Act 1 -> Act 2** (reference: "Fetid Miscreation unlocks the second
      floor"): the Fetid Miscreation's death brings the Genetic Archives
      Teleporter Unit (59792, derived; its place, the Fetid's anchor, a guess);
      a player stepping onto it is moved to the Act 2 hub (WorldLocation2
      36754, guess; no client table links the two acts).
    * **The Ohmna seal** (reference): Ohmna can't be pulled (invulnerable,
      passive) until the Malfunctioning Battery, Piston, Dynamo and Gear are
      dead.
    * **Challenges** (derived objectives, script-held: they succeed when their
      boss dies unless failed): Immortal (2572-2577: a death while the boss is
      engaged), Skywalker (2702, from X-89), Deadly Dance Revolution (2498: an
      Overload or Tainted Ventilation hit), Clear The Air (2499, 2615),
      Event Horizon (2500), Production Halted (2604: Forced Production
      completed), Preemptive Strike (2501), Power Conservation (2502); Merely
      the Prototype! (2605) when the four Prototypes challenges hold.
      Phagetech Phasedancer (2602) and Cut the Red Wire (2603) hold (their
      mechanics, the phase realm and the destructobots' 5 s, are not tracked).
    * **The end**: Ohmna's death completes 415 and the event, opens the exit
      (Creature2 54969, InstancePortal 106) at WorldLocation2 46459 (guess) and
      emits `instance.completed` per player.

  The raid lockout (weekly; any boss or miniboss kill saves) is the instance
  manager's: every encounter of the data saves on its kill.

  Logging `[Raid]`; events `encounter.*`, `instance.completed`.
  """
  use BezgelorWorld.Script, map: 1462

  require Logger

  alias BezgelorWorld.Script.Context

  @event 159
  @world 1462

  @teleporter 59_792
  @fetid_anchor {-464.18, -93.36, -490.14}
  @act2_arrival {2793.5, -337.0, 87.2}
  @exit_portal 54_969
  @exit_position {2793.2, -450.0, -159.6}
  @instance_portal 14

  @ohmna 49_395
  @convergence 416
  @seal %{56_174 => 2388, 56_106 => 2389, 54_935 => 2390, 55_066 => 2391}

  # encounter id => {kill objective, challenges, immortal}
  @bosses %{
    "experiment_x89" => {410, [2702], 2572},
    "kuralak" => {412, [2498], 2573},
    "phage_maw" => {411, [2499, 2615], 2574},
    "phagetech_prototypes" => {413, [2500, 2602, 2603, 2604], 2575},
    "phageborn_convergence" => {416, [2501], 2576},
    "dreadphage_ohmna" => {415, [2502], 2577}
  }
  @prototype_challenges [2500, 2602, 2603, 2604]
  @merely 2605

  @deadly_dance [60_366, 58_407, 58_408, 58_409, 58_410, 56_578, 60_965, 64_902, 64_903]
  @forced_production 60_810

  def public_event, do: @event
  def act2_arrival, do: @act2_arrival
  def teleporter, do: @teleporter

  @impl true
  def on_load(ctx) do
    defeated = MapSet.new((Context.instance(ctx) || %{})[:defeated] || [])
    Logger.info("[Raid] Genetic Archives #{inspect(Context.zone(ctx))}: #{MapSet.size(defeated)} encounters already defeated", zone_id: @world)

    teleporter = if "fetid_miscreation" in defeated, do: teleporter_spawn(), else: []
    seal_objectives = if "phageborn_convergence" in defeated, do: open_seal(), else: []

    {[{:public_event, :start, @event}, {:timer, :seal, 500}] ++ teleporter ++ seal_objectives,
     %{
       started_at: now(ctx),
       engaged: MapSet.new(),
       failed: MapSet.new(),
       seal: MapSet.new(for {id, _} <- @seal, encounter_of(id) in defeated, do: id),
       deaths: 0,
       complete: false
     }}
  end

  # The Malfunctioning four (the event's second step, which a script opens: `script_activates`).
  defp open_seal, do: for({_creature, objective} <- Enum.sort(@seal), do: {:public_event, :activate, @event, objective})

  defp teleporter_spawn, do: [{:spawn, @teleporter, @fetid_anchor, %{tag: :teleporter}}, {:timer, :teleporter_flags, 300}]

  @impl true
  def on_timer(:seal, _data, ctx) do
    if MapSet.size(state(ctx).seal) < 4,
      do: [{:set_flags, {:creature_id, @ohmna}, %{invulnerable: true, passive: true}}],
      else: :ok
  end

  def on_timer(:teleporter_flags, _data, _ctx),
    do: [{:set_flags, {:spawned, :teleporter}, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, {:spawned, :teleporter}, false}]

  def on_timer(_name, _data, _ctx), do: :ok

  # -- signals from the encounters --------------------------------------------------------

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), data, ctx)

  defp signal("boss_engaged", %{"boss" => boss}, ctx), do: {[], %{state(ctx) | engaged: MapSet.put(state(ctx).engaged, boss)}}
  defp signal("boss_reset", %{"boss" => boss}, ctx), do: {[], %{state(ctx) | engaged: MapSet.delete(state(ctx).engaged, boss)}}
  defp signal("challenge_failed", %{objective: objective, why: why}, ctx), do: fail(ctx, objective, why)

  defp signal("teleporter_used", player, _ctx) do
    Logger.info("[Raid] #{inspect(player)} takes the teleporter to the Techno-Phaged Laboratories", zone_id: @world)
    {x, y, z} = @act2_arrival
    [{:push, player, {x, y, z}}]
  end

  defp signal(_name, _data, _ctx), do: :ok

  # -- deaths --------------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player} = player, _killer, ctx) do
    s = state(ctx)
    s = %{s | deaths: s.deaths + 1}

    Enum.reduce(s.engaged, {[], s}, fn boss, {acc, st} ->
      {_, _, immortal} = @bosses[boss] || {nil, nil, nil}

      if immortal do
        {more, st} = fail(%{ctx | state: st}, immortal, "Immortal (#{boss}): #{player.name} died")
        {acc ++ more, st}
      else
        {acc, st}
      end
    end)
  end

  def on_unit_death(%{type: :creature, creature_id: id}, _killer, ctx) do
    s = state(ctx)
    encounter = encounter_of(id)

    cond do
      id == @ohmna ->
        finish(ctx)

      Map.has_key?(@seal, id) ->
        seal = MapSet.put(s.seal, id)
        Logger.info("[Raid] #{MapSet.size(seal)}/4 of the Ohmna seal", zone_id: @world)

        unseal =
          if MapSet.size(seal) == 4 do
            Logger.info("[Raid] the seal is broken: Dreadphage Ohmna can be fought", zone_id: @world)
            Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Genetic Archives", mechanic: "ohmna_seal", outcome: "broken"})
            [{:set_flags, {:creature_id, @ohmna}, %{invulnerable: false, passive: false}}]
          else
            []
          end

        {unseal, %{s | seal: seal}}

      encounter == "fetid_miscreation" ->
        Logger.info("[Raid] the Fetid Miscreation is dead: the teleporter to Act 2 opens", zone_id: @world)
        teleporter_spawn()

      Map.has_key?(@bosses, encounter) ->
        boss_down(ctx, encounter)

      true ->
        :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  defp encounter_of(creature_id) do
    BezgelorData.Instances.encounter_creatures(BezgelorData.Instances.for_world(@world))[creature_id]
  end

  # A boss down: its kill objective succeeds and its challenges that weren't failed do. (The kill objective is
  # advanced here as well as by the event's kill credit: the Phageborn Convergence's god unit dies by its script with
  # no player credited, which the kill credit never sees, so 416 stayed open; an objective already done ignores it.)
  defp boss_down(ctx, boss) do
    s = state(ctx)
    {kill, challenges, immortal} = @bosses[boss]
    held = for o <- challenges ++ [immortal], not MapSet.member?(s.failed, o), do: o
    Logger.info("[Raid] #{boss} defeated; challenges held: #{inspect(held)}", zone_id: @world)

    merely =
      if boss == "phagetech_prototypes" and Enum.all?(@prototype_challenges, &(&1 in held)),
        do: [{:public_event, :advance, @event, @merely, 1}],
        else: []

    {Enum.map(held, &{:public_event, :advance, @event, &1, 1}) ++ merely ++ [{:public_event, :advance, @event, kill, 1}],
     %{s | engaged: MapSet.delete(s.engaged, boss)}}
  end

  # -- challenges from creature spells ----------------------------------------------------

  @impl true
  def on_creature_spell(_caster, spell4_id, hit, ctx) do
    players = Enum.filter(hit, &(Context.player(ctx, &1) != nil))

    cond do
      spell4_id == @forced_production -> fail(ctx, 2604, "Production Halted: Forced Production completed")
      players == [] -> :ok
      spell4_id in @deadly_dance -> fail(ctx, 2498, "Deadly Dance Revolution: hit by Overload or Tainted Ventilation")
      true -> :ok
    end
  end

  defp fail(ctx, objective, why) do
    s = state(ctx)

    if MapSet.member?(s.failed, objective) or s.complete do
      {[], s}
    else
      Logger.info("[Raid] challenge lost: #{why}", zone_id: @world)
      Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Genetic Archives", mechanic: "challenge #{objective}", outcome: "failed"})
      {[{:public_event, :fail, @event, objective}], %{s | failed: MapSet.put(s.failed, objective)}}
    end
  end

  # -- the end -------------------------------------------------------------------------------

  defp finish(ctx) do
    {actions, s} = boss_down(ctx, "dreadphage_ohmna")
    elapsed = now(ctx) - s.started_at
    Logger.info("[Raid] Dreadphage Ohmna defeated after #{div(elapsed, 1000)} s (#{s.deaths} deaths)", zone_id: @world)

    {actions ++
       [
         {:public_event, :complete, @event, :success},
         {:spawn, @exit_portal, @exit_position, %{entity_type: @instance_portal, tag: :exit}}
       ], %{s | complete: true}}
  end

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    s = state(ctx)
    elapsed_s = div(now(ctx) - s.started_at, 1000)
    held = MapSet.size(MapSet.difference(MapSet.new(Enum.flat_map(@bosses, fn {_, {_, c, i}} -> [i | c] end)), s.failed))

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

    Logger.info("[Raid] event 159 finished: #{result}, #{s.deaths} deaths, #{held} challenges held", zone_id: @world)
    :ok
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # The Phageborn Convergence's objective succeeded: the Malfunctioning four open.
  @impl true
  def on_public_event_objective(@event, @convergence, :succeeded, _count, _ctx) do
    Logger.info("[Raid] the Phageborn Convergence is defeated: the Malfunctioning minibosses open", zone_id: @world)
    open_seal()
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.GeneticArchives.Teleporter do
  @moduledoc """
  The Genetic Archives Teleporter Unit (Creature2 59792, derived): a player
  stepping onto it (4 m) is moved to the Act 2 hub by the map script
  (`BezgelorWorld.Scripts.GeneticArchives`). The unit has no activate spell in
  the client tables, so the trigger is its range (designed).
  """
  use BezgelorWorld.Script, creature: [59_792], range: 4.0

  @impl true
  def on_enter_range(player, _ctx), do: [{:signal, :map, :teleporter_used, player.guid}]
end
