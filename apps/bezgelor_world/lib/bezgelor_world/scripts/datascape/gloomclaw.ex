defmodule BezgelorWorld.Scripts.Datascape.Gloomclaw do
  @moduledoc """
  Gloomclaw (Datascape, objective 393; Creature2 30498): the encounter block in
  `datascape.json` plus the Corruption Shield, the burrows, the add waves and the
  corruption clock. Research: `docs/raids/datascape.md` ("4. Gloomclaw").

    * **Corruption Shield** (objective 1557; reference: 100/85/65/45/25/16/0 %
      thresholds, RaidCore): each threshold the JSON's phase list reaches sends
      Gloomclaw into the ground (Burrow 44281, cast 8.5 s; he can't be hurt)
      while a wave of his corridor's creatures comes (designed composition:
      Strain Parasites 44566 x4, Corrupted Frazes 45620 x2 and a Gloomclaw Skurge
      44569; from the third wave a Corrupted Ravager 44568 with Wall of Corruption,
      from the fourth two Volatile Maulers 44563; 840,000 to 1,220,000 health, reference).
      The wave dead (or 60 s, designed), he comes up at the next of the six
      corridor sections with a knockback (45362) and the phase goes on. The
      sections are the client's: WorldLocation2 24136-24141, one in each
      section's WorldZone (4214 down to 4209; derived); he starts in his own
      (4213, his anchor 23396), comes up first in 4214 and then down the
      corridor to 4209 (the order is ours, guess).
    * **Rupture** (44171, cast 4 s, r400; reference: first ~35 s, then 39-43 s,
      interrupt armor 8 since patch 03/17/2015): completed it hurts the raid
      (35 %, designed), puts the corruption clock on 20 % and recorrupts a section:
      "Defy Corruption" (2505) is lost.
    * **The corruption clock** (objective 1572, reference: "full corruption" about
      108 s): it fills while he is up and starts over each time he comes up (designed);
      full, the corridor is lost: the raid dies.
    * **Logic Essences** (31170; meters 1570/1571 and 1582/1583): each wave dead
      repairs them by 20 % (designed); the final phase (16 %) has them whole.
    * The rest of his kit (Plague Smash, Corrupting Rays, Corruption Pool, Blinding
      Fear, Manifest Corruption) is the JSON's.

  Script state for the simulator: `burrowed`, `section`, `wave`, `corruption`,
  `essence`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter, PlaceHealth}

  @event 157
  @shield_objective 1557
  @clock_objective 1572
  @essence_objectives [1570, 1571, 1582, 1583]

  @rupture 44_171
  @burrow 44_281
  @knockback 45_362

  @parasite 44_566
  @fraz 45_620
  @skurge 44_569
  @ravager 44_568
  @mauler 44_563
  # Each its archived page's health (reference).
  @add_health %{@parasite => 840_000, @fraz => 924_000, @skurge => 1_220_000, @ravager => 1_220_000, @mauler => 860_000}

  @clock_ms 108_000
  @clock_step 3_000
  @burrow_ms 8_500
  @wave_max_ms 60_000
  @rupture_hit 0.35
  @rupture_clock 20.0
  @armor 8
  # The sections in the order he comes up, as WorldLocation2 rows (world 1333): his anchor 23396 (in
  # 4213), then 24136 (4214), 24138 (4212), 24139 (4211), 24140 (4210), 24141 (4209). Each row is the
  # one WorldLocation2 of its section's WorldZone with radius 1 on the corridor's axis (x 4310.5).
  @anchor_location {4311.714355, -569.46875, -16753.925781}
  @section_locations [
    {4311.714355, -569.46875, -16753.925781},
    {4310.5, -569.40863, -16650.84375},
    {4310.5, -567.817261, -16811.261719},
    {4310.5, -569.468811, -16901.505859},
    {4310.5, -569.426147, -16998.355469},
    {4310.5, -567.828918, -17069.050781}
  ]
  @shield %{"p1" => 100, "p2" => 85, "p3" => 65, "p4" => 45, "p5" => 25, "p6" => 16}

  @doc """
  The section `k` (0-5) from the boss's anchor: the client's section point
  (`@section_locations`) moved by however far his anchor is from WorldLocation2 23396.
  """
  def section({ax, ay, az}, k) do
    {x0, y0, z0} = @anchor_location
    {x, y, z} = Enum.at(@section_locations, k)
    {ax + x - x0, ay + y - y0, az + z - z0}
  end

  @doc "The add wave `n` (1-5): `[{creature id, count}]`."
  def wave_units(n) do
    [{@parasite, 4}, {@fraz, 2}, {@skurge, 1}] ++ if(n >= 3, do: [{@ravager, 1}], else: []) ++ if(n >= 4, do: [{@mauler, 2}], else: [])
  end

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      anchor =
        case Context.owner(ctx) do
          %{position: p} -> p
          _ -> {0.0, 0.0, 0.0}
        end

      {[{:set_interrupt_armor, :self, @armor}],
       Map.merge(state(ctx), %{anchor: anchor, burrowed: false, returning: false, back: nil, section: 0, wave: 0, corruption: 0.0, essence: 0, rupturing: false, ruptures: 0})}
    end)
  end

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn ctx ->
      {[{:timer, :clock, @clock_step}, {:public_event, :set, @event, {@shield_objective, 100}}], %{state(ctx) | corruption: 0.0}}
    end)
  end

  # -- the shield: a threshold reached ----------------------------------------------------------

  @impl true
  def on_signal("shield", _data, ctx) do
    s = state(ctx)

    cond do
      s.returning ->
        {[], %{s | returning: false}}

      s.burrowed ->
        :ok

      true ->
        n = s.wave + 1
        {x, y, z} = section(s.anchor, s.section)
        Logger.info("[Script] Gloomclaw: shield #{@shield[to_string(s.phase)]} %, he burrows (wave #{n})", zone_id: ctx.world_id)
        mechanic(ctx, "burrow", "wave_#{n}")

        spawns =
          for {{id, count}, i} <- Enum.with_index(wave_units(n)), k <- 1..count do
            a = (i * 3 + k) * 0.9
            {:spawn, id, {x + 14.0 * :math.cos(a), y, z + 14.0 * :math.sin(a)}, %{tag: {:wave, n}, faction: 1209, level: 50, aggro: true}}
          end

        {[
           {:cast, :self, @burrow, :self},
           {:set_flags, :self, %{invulnerable: true, passive: true, stationary: true}},
           {:signal, :self, :phase, "burrow"},
           {:public_event, :set, @event, {@shield_objective, Map.get(@shield, to_string(s.phase), 0)}}
         ] ++ spawns ++ [{:timer, {:wave_flags, n}, 400}, {:timer, :wave_check, 2_000}, {:timer, :resurface, @wave_max_ms}],
         %{s | burrowed: true, back: s.phase, wave: n}}
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  # -- timers -----------------------------------------------------------------------------------

  @impl true
  def on_timer({:wave_flags, _n}, _data, ctx) do
    for {id, health} <- @add_health, whole = PlaceHealth.of(ctx, health), c <- Context.creatures(ctx, id), c.alive?, c.max_health != whole do
      {:set_max_health, {:creature, c.guid}, whole}
    end
  end

  def on_timer(:wave_check, _data, ctx) do
    s = state(ctx)

    cond do
      not s.burrowed ->
        :ok

      wave_alive(ctx, s) == 0 ->
        resurface(ctx, s)

      true ->
        [{:timer, :wave_check, 2_000}]
    end
  end

  def on_timer(:resurface, _data, ctx) do
    s = state(ctx)
    if s.burrowed, do: resurface(ctx, s), else: :ok
  end

  def on_timer(:clock, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil ->
        :ok

      s.burrowed ->
        [{:timer, :clock, @clock_step}]

      true ->
        clock = min(s.corruption + 100.0 * @clock_step / @clock_ms, 100.0)

        if clock >= 100.0 do
          Logger.info("[Script] Gloomclaw: the corridor is fully corrupted", zone_id: ctx.world_id)
          mechanic(ctx, "corruption", "full")

          {[
             {:public_event, :set, @event, {@clock_objective, 100}},
             {:signal, :map, :challenge_failed, %{objective: 2505, why: "the corridor was fully corrupted"}},
             {:hurt, :players, 100_000_000, nil}
           ], %{s | corruption: clock}}
        else
          {[{:public_event, :set, @event, {@clock_objective, round(clock)}}, {:timer, :clock, @clock_step}], %{s | corruption: clock}}
        end
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # He comes up at the next section.
  defp resurface(ctx, s) do
    section = min(s.section + 1, length(@section_locations) - 1)
    dest = section(s.anchor, section)
    essence = min(s.essence + 20, 100)
    Logger.info("[Script] Gloomclaw: up at section #{section + 1}, essences #{essence} %", zone_id: ctx.world_id)
    mechanic(ctx, "resurface", "section_#{section + 1}")

    {[
       {:despawn, {:spawned, {:wave, s.wave}}},
       {:cancel_timer, :wave_check},
       {:cancel_timer, :resurface},
       {:move_to, :self, dest, 90.0},
       {:set_flags, :self, %{invulnerable: false, passive: false, stationary: false}},
       {:cast, :self, @knockback, :self},
       {:signal, :self, :phase, s.back}
     ] ++ for(o <- @essence_objectives, do: {:public_event, :set, @event, {o, essence}}) ++ [{:public_event, :set, @event, {@clock_objective, 0}}],
     %{s | burrowed: false, returning: true, section: section, essence: essence, corruption: 0.0}}
  end

  defp wave_alive(ctx, s) do
    Context.spawned(ctx, {:wave, s.wave}) |> Enum.count(&match?(%{alive?: true}, Context.creature(ctx, &1)))
  end

  # -- Rupture ----------------------------------------------------------------------------------

  # Rupture completed (its cast bar ran out; an interrupt would have stopped the cast: `on_interrupted`).
  @impl true
  def on_cast_completed(@rupture, _hit, ctx) do
    s = state(ctx)
    clock = min(s.corruption + @rupture_clock, 99.0)
    Logger.info("[Script] Gloomclaw: Rupture completed, a section is recorrupted", zone_id: ctx.world_id)
    mechanic(ctx, "rupture", "completed")

    raid = for p <- Context.players(ctx), p.alive?, do: {:hurt, p.guid, round((p.max_health || 1) * @rupture_hit), nil}

    {raid ++ [{:signal, :map, :challenge_failed, %{objective: 2505, why: "Rupture recorrupted a section"}}], %{s | corruption: clock, ruptures: s.ruptures + 1}}
  end

  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    if @rupture in spell4_ids do
      mechanic(ctx, "rupture", "interrupted")
      [{:set_interrupt_armor, :self, @armor}]
    else
      :ok
    end
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      s = state(ctx)
      waves = for n <- 1..max(s.wave, 1), do: {:despawn, {:spawned, {:wave, n}}}

      {waves ++
         [
           {:move_to, :self, s.anchor, 90.0},
           {:set_flags, :self, %{invulnerable: false, passive: false, stationary: false}},
           {:set_interrupt_armor, :self, @armor},
           {:public_event, :set, @event, {@shield_objective, 100}},
           {:public_event, :set, @event, {@clock_objective, 0}}
         ], %{s | burrowed: false, returning: false, back: nil, section: 0, wave: 0, corruption: 0.0, essence: 0}}
    end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx ->
      s = state(ctx)
      {for(n <- 1..max(s.wave, 1), do: {:despawn, {:spawned, {:wave, n}}}) ++ [{:public_event, :set, @event, {@shield_objective, 0}}], s}
    end)
  end

  defp mechanic(ctx, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Gloomclaw", mechanic: mechanic, outcome: outcome, world_id: ctx.world_id, instance_id: instance_id})
  end

  @doc false
  def burrow_spell, do: @burrow
  @doc false
  def burrow_ms, do: @burrow_ms
end
