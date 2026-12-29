defmodule BezgelorWorld.Scripts.InitializationCoreY83.Operants do
  @moduledoc """
  One of the three Prime Evolutionary Operants (objective 2683; Creature2 50472): the encounter block in
  `initialization-core-y83.json` (cleave, Digitize, Corruption Spike, Strain Injection) plus what belongs to the unit.
  The fight between them (Radiation Bath, Transmission and the maze, the switches, Strain Incubation, the
  Decontamination Sequence) is `InitializationCoreY83.Controller`. Research: `docs/raids/initialization-core-y83.md`.

    * **Compromised Circuitry** (Spell4 48735, derived): the compromised Operant (the Prime Phage Distributor of
      RaidCore) takes 25 % more damage (UnitPropertyModifier 159-161 = 1.25, the damage-taken multipliers). The
      zone has no damage-taken multiplier, so the module adds a quarter of every player hit as a second hit
      from the same player (**designed**). The Disguise (the unit becomes a Distributor 50423) is not built.
    * **The links and Nanostrain Infusion** (reference: RaidCore, "the beam from the wall buffs the boss when it
      is not hit by the boss itself; at 15 stacks A Prime Purifier has been corrupted"; Spell4 50075, +3 % per
      stack on avoid-reduce and armor-ignore): an Operant gains a stack every 6 s (designed) and its damage grows
      3 % a stack (designed use of the property). Its Digitize beam (Spell4 48699, rect 11 x 80) breaks the link
      (a Circuit Breaker, 61597, in the beam when the cast ends, guess for what the links are) and clears its
      stacks: tanks aim the beam into the links (reference: the tanks' job in the guides). 15 stacks corrupt a
      Purifier (the controller starts the Decontamination Sequence).
    * **Switch signals**: the encounter block's phases at 60 and 20 % send `threshold` to the controller.
    * **Strain Injection** (Spell4 48599 -> 71280, circle r5): the players it hits are told to the controller.
    * **Hard mode** (Disintegration Resistant Coating, Spell4 79895, derived): maximum health x 1.6 (the 2015-05-05
      patch notes: "each Operant ~24m health in hard mode"), damage dealt x 1.2, set before the pull.

  Script state for the simulator: `compromised`, `stacks`, `maze` (`%{n, at, until, centre, yaw}` while this
  Operant is transmitting, so a simulated raid can walk out of the maze), `final`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit
  alias BezgelorWorld.Scripts.InitializationCoreY83.Fight

  @controller 50_979
  @breaker 61_597
  @digitize 48_699
  @injection_proxy 71_280
  @compromised_aura 48_735
  # TelegraphDamage 5697: rect [11, 20, 80], the Digitize beam
  @beam_row 5_697

  @nano_every_ms 6_000
  @nano_max 15
  @nano_step 0.03
  @bonus 0.25
  @final_scale 1.5
  @coating_health 1.6
  @coating_damage 1.2

  def nano_max, do: @nano_max

  @doc "The damage scale for a number of Nanostrain stacks, the base scale (the tuning's) and the final phase."
  def damage_scale(base, stacks, final?), do: base * (1 + @nano_step * stacks) * if(final?, do: @final_scale, else: 1.0)

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), fresh(ctx))}
    end)
  end

  defp fresh(ctx) do
    %{compromised: false, stacks: 0, final: false, corrupted: false, maze: nil, hard: false, pending_bonus: nil, base_scale: base_scale(ctx)}
  end

  defp base_scale(ctx) do
    case Map.get(args(ctx).tuning, Encounter.difficulty(ctx)) do
      %{damage_scale: x} when is_number(x) -> x
      _ -> 1.0
    end
  end

  defp hard_factor(s), do: if(s.hard, do: @coating_damage, else: 1.0)
  defp scale(s), do: damage_scale(s.base_scale, s.stacks, s.final) * hard_factor(s)

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn ctx ->
      s = state(ctx)
      {[{:signal, {:creature_id, @controller}, "engaged", %{guid: ctx.owner}}, {:timer, :nano, nano_every(s)}], s}
    end)
  end

  defp nano_every(_s), do: @nano_every_ms

  # The compromised Operant takes a quarter more: a second hit from the same player (designed).
  @impl true
  def on_damaged(attacker, amount, ctx) do
    Encounter.chain(super(attacker, amount, ctx), ctx, fn ctx ->
      s = state(ctx)

      cond do
        s.pending_bonus == amount ->
          {[], %{s | pending_bonus: nil}}

        s.compromised and s.phase != nil and match?(%{type: :player}, attacker && Context.player(ctx, attacker)) ->
          extra = round(amount * @bonus)
          if extra > 0, do: {[{:hurt, :self, extra, attacker}], %{s | pending_bonus: extra}}, else: :ok

        true ->
          :ok
      end
    end)
  end

  @impl true
  def on_signal("threshold", data, ctx) do
    level = get(data, :level)
    {[{:signal, {:creature_id, @controller}, "threshold", %{unit: ctx.owner, level: level}}], state(ctx)}
  end

  # The controller names the compromised Operant (nil: nobody, during a Transmission).
  def on_signal("compromise", data, ctx) do
    s = state(ctx)
    me? = get(data, :guid) == ctx.owner

    cond do
      me? and not s.compromised ->
        Logger.info("[Script] Operant #{ctx.owner}: Compromised Circuitry", zone_id: ctx.world_id)
        {[{:apply_aura, :self, @compromised_aura}], %{s | compromised: true}}

      not me? and s.compromised ->
        {[], %{s | compromised: false}}

      true ->
        :ok
    end
  end

  # Transmitting: it stands still and can't be hurt until the maze is over (the cast stuns it, Spell4 71356).
  def on_signal("transmit", data, ctx) do
    s = state(ctx)
    ms = max(get(data, :until) - now(ctx), 0)

    {[{:set_flags, :self, %{invulnerable: true, passive: true}}, {:hold, :self, ms}],
     %{s | maze: %{n: get(data, :n), at: now(ctx), until: get(data, :until), centre: get(data, :centre), yaw: get(data, :yaw)}, compromised: false}}
  end

  # Transmission ends: Nanostrain Infusion is gone from all of them (reference: patch 05/05/2015, "properly removed after Transmission").
  def on_signal("stacks_clear", _data, ctx) do
    s = %{state(ctx) | stacks: 0, corrupted: false}
    {[{:set_damage_scale, :self, scale(s)}], s}
  end

  def on_signal("transmit_end", _data, ctx) do
    {[{:set_flags, :self, %{invulnerable: false, passive: false}}, {:hold, :self, 0}], %{state(ctx) | maze: nil}}
  end

  # The burn: all three have fallen to 20 %: they hit 1.5 times as hard.
  def on_signal("final", _data, ctx) do
    s = %{state(ctx) | final: true}
    {[{:set_damage_scale, :self, scale(s)}], s}
  end

  def on_signal("hard_mode", _data, ctx) do
    s = %{state(ctx) | hard: true}
    e = Context.owner(ctx)
    health = if e, do: round(e.max_health * @coating_health), else: nil
    {(if health, do: [{:set_max_health, :self, health}], else: []) ++ [{:set_damage_scale, :self, scale(s)}], s}
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  # Nanostrain Infusion: a stack for every beam from the wall that Digitize does not stop.
  @impl true
  def on_timer(:nano, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      stacks = s.stacks + 1
      s = %{s | stacks: stacks}

      corrupt =
        if stacks >= @nano_max and not s.corrupted do
          Logger.info("[Script] Operant #{ctx.owner}: #{stacks} Nanostrain stacks, a Prime Purifier is corrupted", zone_id: ctx.world_id)
          [{:signal, {:creature_id, @controller}, "purifier_corrupted", %{unit: ctx.owner}}]
        else
          []
        end

      {[{:set_damage_scale, :self, scale(s)}, {:timer, :nano, nano_every(s)}] ++ corrupt, %{s | corrupted: s.corrupted or stacks >= @nano_max}}
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # Digitize ran its course: a link in the beam is broken.
  @impl true
  def on_cast_completed(@digitize, _hit, ctx) do
    s = state(ctx)

    # (the beam is where its telegraph is drawn: the way it faces, held for the cast; its target may be another by now)
    with %{position: from} = operant <- Context.owner(ctx),
         beam when beam != nil <- Fight.telegraph(@beam_row, from, BossKit.yaw(operant)),
         own = own_link(ctx, from),
         true <- Fight.inside?(beam, own.position),
         links = [own] do
      Logger.info("[Script] Operant #{ctx.owner}: Digitize breaks #{length(links)} link(s), #{s.stacks} Nanostrain stacks gone", zone_id: ctx.world_id)
      Fight.mechanic(ctx, "Prime Evolutionary Operants", "link", "broken")
      s = %{s | stacks: 0, corrupted: false}

      {[{:set_damage_scale, :self, scale(s)}, {:signal, {:creature_id, @controller}, "link_broken", %{unit: ctx.owner, positions: Enum.map(links, & &1.position)}}] ++
         Enum.map(links, &{:despawn, &1.guid}), s}
    else
      _ -> :ok
    end
  end

  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  # Its own link: the nearest Circuit Breaker (the one 28 m towards the middle of the room; another Operant's beam crossing it breaks nothing of this one).
  defp own_link(ctx, from) do
    Context.creatures(ctx, @breaker) |> Enum.min_by(&Fight.dist2d(&1.position, from), fn -> nil end) |> then(&(&1 || %{position: {1.0e9, 0.0, 1.0e9}}))
  end

  # Strain Injection's circle: whoever it hit carries Strain Incubation.
  @impl true
  def on_spell_hit(@injection_proxy, hit, ctx) do
    players = for g <- hit, match?(%{type: :player}, Context.player(ctx, g)), do: g
    if players == [], do: :ok, else: [{:signal, {:creature_id, @controller}, "injected", %{players: players}}]
  end

  def on_spell_hit(_spell, _hit, _ctx), do: :ok

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx ->
      {[{:signal, {:creature_id, @controller}, "operant_down", %{guid: ctx.owner}}], state(ctx)}
    end)
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      s = Map.merge(state(ctx), fresh(ctx))
      {[{:set_damage_scale, :self, s.base_scale}, {:signal, {:creature_id, @controller}, "evaded", %{guid: ctx.owner}}], s}
    end)
  end

  defp get(data, key) when is_map(data), do: Map.get(data, key) || Map.get(data, Atom.to_string(key))
  defp get(_data, _key), do: nil
end
