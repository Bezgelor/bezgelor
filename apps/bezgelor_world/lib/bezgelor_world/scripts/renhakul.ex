defmodule BezgelorWorld.Scripts.Renhakul do
  @moduledoc """
  Tower-Engineer Renhakul (Creature2 70445; world boss, public event 870, Winterbone Woods in Arcterra): the
  encounter block in `world-bosses.json` plus the mechanics his Spell4 rows imply, Level 2. Research:
  `docs/world-bosses/tower-engineer-renhakul.md`, `docs/research/2026-10-13-world-bosses-level-2c.md`.

  **What the public record says** (reference): the patch notes of 2016-05-04 and 2016-06-07 call him "the master
  architect of Shiverskull Tower" (a Pell, servant of the Osun), a world boss that Progenitor Access Particles
  force-spawn, with a "World Boss Cache" on his kill. No guide, post or video description of the fight survives; the
  fact store has nothing. **The kit is the client's** (25 rows named "(Zone Boss) Tower-Engineer - ...", **derived**)
  and how its pieces fit is **read from their tooltips and the localized texts** (**guess**): Charging Condenser
  Coils and Compressing Nucleation Primers are machines "powering up" (60 s), Coalescing Evocation "channels magic
  into the Condensation Matrix causing Engineered Elementals to form periodically", Cantrip of Ice "sends a blast of
  magic into the Rapid Crystallization Matrix, causing engineered elementals to be converted into augmented
  elementals", Glacial Wall is "immune to all damage" (93 s), the Power Crystal (Engineered Harmonic Stabilizer)
  "begins feeding power to the Tower-Engineer's machines!" and "the Tower-Engineer is healing by draining the life
  from an elemental!".

    * **Icy Headwinds** (80234: three strips and a ring, a push, Ice Encrusted) and **Multiple Flash Freeze**
      (82355: 7 m circles, 45 s cooldown) are the spell pipeline's; Flash Freeze's **Ice Sheets** (80265, 60 s)
      are zones that give Ice Encrusted (82210, "difficult to get your footing") to whoever stands in them (three
      sheets under random players, **designed**; at most six at a time).
    * **The machine cycle** (**designed** from the tooltips): the first 60 s after the pull, then every 150 s, the
      Power Crystal (71814) appears 20 m from him and he is wrapped in the Glacial Wall (immune, flag) for the
      spell's 93 s. Every 9 s (Coalescing Elemental's cooldown) an Engineered Elemental (70582, level 45) forms,
      up to six. After the machines' 60 s charge the elementals are converted to Amplified Elementals (70584), and the
      ones that form afterwards are amplified. Killing the crystal ends the wall at once, clears the elementals and
      opens his Moment of Opportunity (80365: Vulnerable, 50% more damage taken, 15 s). The wall also ends by itself
      after 93 s; an unbroken crystal keeps the elementals coming.
    * **Icy Veins** (81697): an 8.5 s cast, every 30 s (its cooldown) while an elemental lives: when the bar runs out
      (`on_cast_completed`) he drains one elemental and heals 4% of his health (**designed**); with no elemental
      left there is nothing to drain. (He has no interrupt armor in the data.)

  Not built: Moment of Opportunity on interrupts and his armor (80365 is the only MoO row; no armor value anywhere),
  the machines as props (no capture of Winterbone Woods; `Charging Condenser Coils` 80324, `Compressing Nucleation
  Primers` 80379, `Activate Machines` 80327 and the Message rows are not cast), Crystal Destroyed's 999,999 damage
  (82768: taken to be the clearing of the elementals), a warning before instant casts (#273), a simulator run (#278).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @icy_veins 81_697
  @multiple_flash_freeze 82_355
  @moo 80_365
  @ice_encrusted 82_210
  @ice_sheet_shape 15_177
  @ice_sheets 3
  @ice_sheets_max 6
  @ice_sheet_delay_ms 1_200
  @ice_sheet_ms 60_000

  @elemental 70_582
  @amplified 70_584
  @crystal 71_814
  @elementals_max 6
  @elemental_every_ms 9_000
  @crystal_distance 20.0

  @machines_first_ms 60_000
  @machines_every_ms 150_000
  @charge_ms 60_000
  @wall_ms 93_000
  @veins_first_ms 20_000
  @veins_every_ms 30_000
  @veins_heal 0.04
  # "The Engineered Harmonic Stabilizer begins feeding power to the Tower-Engineer's machines!"
  @feeding_text 695_721

  @boss_faction 1416
  # The adds hit as hard as the boss's tuning (the encounter's damage scale: 1.0, the retail formula).
  # (his damage value: `Script.HeldHazards`)
  @add_scale BezgelorWorld.Script.HeldHazards.adds(70_445)

  @boss_name "Tower-Engineer Renhakul"
  # Casts that go on the event stream (`encounter.mechanic`, outcome "cast").
  @mechanics %{80_234 => "icy_headwinds", 82_355 => "multiple_flash_freeze", 81_697 => "icy_veins"}

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{zones: %{}, next_zone: 1, machine: nil, cycles: 0})}
    end)
  end

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn _ctx ->
      [{:timer, :machines, @machines_first_ms}, {:timer, :veins, @veins_first_ms}]
    end)
  end

  @impl true
  def on_timer({:ability, index} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:burst, index, _n} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:zone, id}, _data, ctx), do: BossKit.tick_zone(id, ctx, state(ctx))

  # The machines power up: the crystal appears and the wall goes up.
  def on_timer(:machines, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil ->
        :ok

      s.machine != nil ->
        [{:timer, :machines, @machines_every_ms}]

      true ->
        Logger.info("[Script] Renhakul's machines power up (cycle #{s.cycles + 1})", zone_id: ctx.world_id)
        BossKit.mechanic(@boss_name, "machines", "started")
        now = Context.now(ctx)

        {[
           {:spawn, @crystal, {:around, :self, @crystal_distance}, tag: :crystal, count: 1, level: 50, faction: @boss_faction},
           {:set_flags, {:spawned, :crystal}, %{passive: true, stationary: true}},
           {:auto_attack, {:spawned, :crystal}, false},
           {:set_flags, :self, %{invulnerable: true}},
           {:yell, :self, {:text_id, @feeding_text}},
           {:timer, :elemental, @elemental_every_ms},
           {:timer, :amplify, @charge_ms},
           {:timer, :wall_end, @wall_ms},
           {:timer, :crystal_check, 1_000},
           {:timer, :machines, @machines_every_ms}
         ], %{s | machine: %{started: now, amplified: false, wall: true}, cycles: s.cycles + 1}}
    end
  end

  # An elemental forms (Coalescing Elemental, every 9 s), up to six.
  def on_timer(:elemental, _data, ctx) do
    s = state(ctx)

    if s.phase == nil or s.machine == nil do
      :ok
    else
      id = if s.machine.amplified, do: @amplified, else: @elemental

      form =
        if length(living(ctx, :elementals)) < @elementals_max do
          BossKit.mechanic(@boss_name, "elemental", "formed")

          [
            {:spawn, id, {:around, :self, 12.0}, tag: :elementals, count: 1, level: 45, faction: @boss_faction, aggro: true},
            {:set_damage_scale, {:spawned, :elementals}, @add_scale}
          ]
        else
          []
        end

      form ++ [{:timer, :elemental, @elemental_every_ms}]
    end
  end

  # The machines' charge is done: the elementals are converted (Cantrip of Ice), and the next ones form amplified.
  def on_timer(:amplify, _data, ctx) do
    s = state(ctx)

    if s.phase == nil or s.machine == nil do
      :ok
    else
      BossKit.mechanic(@boss_name, "machines", "amplified")

      swaps =
        for guid <- living(ctx, :elementals),
            %{creature_id: @elemental, position: position} <- [Context.creature(ctx, guid)],
            action <- [
              {:despawn, guid},
              {:spawn, @amplified, position, tag: :elementals, count: 1, level: 45, faction: @boss_faction, aggro: true}
            ],
            do: action

      {swaps ++ [{:set_damage_scale, {:spawned, :elementals}, @add_scale}], %{s | machine: %{s.machine | amplified: true}}}
    end
  end

  # The Glacial Wall has run its 93 s.
  def on_timer(:wall_end, _data, ctx) do
    s = state(ctx)

    if s.machine != nil and s.machine.wall do
      BossKit.mechanic(@boss_name, "glacial_wall", "expired")
      {[{:set_flags, :self, %{invulnerable: false}}], %{s | machine: %{s.machine | wall: false}}}
    else
      :ok
    end
  end

  # Is the Power Crystal still standing?
  def on_timer(:crystal_check, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil or s.machine == nil -> :ok
      living(ctx, :crystal) != [] -> [{:timer, :crystal_check, 1_000}]
      true -> crystal_destroyed(s, ctx)
    end
  end

  # Icy Veins is asked for every 30 s while an elemental lives.
  def on_timer(:veins, _data, ctx) do
    if state(ctx).phase == nil do
      :ok
    else
      ask = if living(ctx, :elementals) != [], do: Enum.reject([BossKit.trigger(ctx, @icy_veins, 0)], &is_nil/1), else: []
      ask ++ [{:timer, :veins, @veins_every_ms}]
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # Icy Veins' bar ran out: he drains an elemental and heals.
  @impl true
  def on_cast_completed(@icy_veins, _hit, ctx) do
    with [victim | _] <- living(ctx, :elementals),
         %{health: health, max_health: max} when is_integer(health) and is_integer(max) <- Context.owner(ctx) do
      Logger.info("[Script] Renhakul drains an elemental", zone_id: ctx.world_id)
      BossKit.mechanic(@boss_name, "icy_veins", "drained")
      [{:despawn, victim}, {:set_health, :self, min(health + trunc(max * @veins_heal), max)}]
    else
      _ ->
        BossKit.mechanic(@boss_name, "icy_veins", "starved")
        :ok
    end
  end

  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  @impl true
  def on_evade(ctx), do: BossKit.cleanup_first(super(ctx), gone(ctx), ctx, &reset/1)

  @impl true
  def on_death(killer, ctx), do: BossKit.cleanup_first(super(killer, ctx), gone(ctx), ctx, &reset/1)

  # -- what a cast implies -----------------------------------------------------------

  defp follow(result, nil, _ctx), do: result

  defp follow(result, %{spell4_id: spell}, ctx) do
    if BossKit.cast?(result, spell) do
      BossKit.mechanic(@boss_name, Map.get(@mechanics, spell), "cast")
      Encounter.chain(result, ctx, fn ctx -> after_cast(spell, ctx) end)
    else
      result
    end
  end

  # Flash Freeze: Ice Sheets under three random players in the spell's circle (40 m), once the 1.2 s delay has run.
  defp after_cast(@multiple_flash_freeze, ctx) do
    positions =
      ctx
      |> Context.within_reach(BossKit.group(ctx, @multiple_flash_freeze))
      |> Enum.shuffle()
      |> Enum.take(@ice_sheets)
      |> Enum.map(& &1.position)

    {s, actions} =
      Enum.reduce(positions, {state(ctx), []}, fn position, {s, acc} ->
        {s, dropped} = drop_oldest_sheet(s)

        {s, _id, zone_actions} =
          BossKit.add_zone(
            s,
            %{
              kind: :ice_sheet,
              position: position,
              shapes: [@ice_sheet_shape],
              delay_ms: @ice_sheet_delay_ms,
              ms: @ice_sheet_ms,
              tick_ms: 1_000,
              aura: @ice_encrusted,
              aura_every_ms: 10_000
            },
            ctx
          )

        {s, acc ++ dropped ++ zone_actions}
      end)

    {actions, s}
  end

  defp after_cast(_spell, _ctx), do: :ok

  # A seventh sheet takes the oldest down (designed).
  defp drop_oldest_sheet(s) do
    sheets = s.zones |> Enum.filter(fn {_id, z} -> z.kind == :ice_sheet end) |> Enum.sort_by(&elem(&1, 0))

    if length(sheets) >= @ice_sheets_max do
      {id, _} = hd(sheets)
      {%{s | zones: Map.delete(s.zones, id)}, []}
    else
      {s, []}
    end
  end

  # The crystal is dead: the wall falls, the elementals go, he is open for 15 s.
  defp crystal_destroyed(s, ctx) do
    Logger.info("[Script] Renhakul's Power Crystal is destroyed", zone_id: ctx.world_id)
    BossKit.mechanic(@boss_name, "machines", "crystal_destroyed")

    {[
       {:set_flags, :self, %{invulnerable: false}},
       {:despawn, {:spawned, :elementals}},
       {:despawn, {:spawned, :crystal}},
       {:cancel_timer, :elemental},
       {:cancel_timer, :amplify},
       {:cancel_timer, :wall_end},
       {:cancel_timer, :crystal_check},
       {:apply_aura, :self, @moo}
     ], %{s | machine: nil}}
  end

  # -- helpers -------------------------------------------------------------------------

  # Unit ids of the live creatures this script spawned with `tag`.
  defp living(ctx, tag),
    do: Enum.filter(Context.spawned(ctx, tag), &((Context.creature(ctx, &1) || %{alive?: false}).alive?))

  # What to take away when the fight ends: the crystal, the elementals, the sheets and the wall.
  defp gone(ctx) do
    {actions, _} = BossKit.clear_zones(state(ctx))
    [{:set_flags, :self, %{invulnerable: false}}, {:despawn, {:spawned, :elementals}}, {:despawn, {:spawned, :crystal}} | actions]
  end

  defp reset(s), do: %{s | zones: %{}, machine: nil, cycles: 0}
end
