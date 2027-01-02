defmodule BezgelorWorld.Scripts.Datascape.ElementalGuardian do
  @moduledoc """
  One of the six Elemental Guardians (Datascape objectives 395-397; Creature2
  30499 Megalith/Earth, 30500 Hydroflux/Water, 30501 Visceralus/Life, 30502
  Aileron/Air, 30503 Pyrobane/Fire, 30504 Mnemesis/Logic): one module for all six,
  each with the kit its partner gives it (the JSON's per-pairing phases). The map
  script spawns the pairs from the weekly roster. Research: `docs/raids/datascape.md`
  ("6. Elemental Pairs").

    * **The pairing**: at the pull the guardian finds its partner (the other one
      within 100 m), enters `with_<partner>`, which starts that pairing's abilities
      (reference: the Origination Jabbit pairs guide, RaidCore `Ep*.lua`), and
      pulls it.
    * **Proximity** (reference, patch 05/19/2015: "the guardians take 90 % less
      damage when close together"): within 30 m of its partner (guess: "close")
      a guardian heals back 90 % of the damage it takes.
    * **Health by the pair** (reference: the archived creature pages list one health
      for each pairing): both of a pair have the same, set once they stand beside each
      other. A guardian alone has the client formula's (the data's).
    * **Life pairs share a health pool** (reference, wiki Elemental Guardians):
      after a hit the partner's health percent is the same.
    * **Avatus incoming** (reference, RaidCore / LUI `Ep*.lua`: Earth + Air 280 s,
      Earth + Logic 310, Water + Fire 380, Water + Logic 421, Earth + Fire 425,
      Life + Logic 480, Life + Air 500; the others are not given: 480, designed):
      the fixed guardian yells "Time to die, sapients!" then, 34 s later, the pair's
      Obliteration (78363 / 78370 / 78371, guess that it is the enrage cast) ends the
      raid.
    * **Whiteout** (2509, Water + Air): the third Glacial Icestorm (46307) lost it.
    * **Water + Fire**: the bombs, Drenched and Engulfed, and the ice tombs (`Datascape.WaterFire`, run by Hydroflux).
    * **Supercell** (73285, Air with Earth): its ForcedMove row (150 m back in 8 s) is for the unit it is cast at. The
      client's cast is at a unit of its own; ours has Aileron cast it on himself, so the row took him 150 m off, and past
      his leash when he stood off his place. It moves nothing here (`scripted_moves`). No row of it moves a player: those in
      its telegraph get script signals alone.

  Script state for the simulator: `partner`, `element`, `icestorms`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter, PlaceHealth}
  alias BezgelorWorld.Scripts.Datascape.WaterFire

  @ids %{earth: 30_499, water: 30_500, life: 30_501, air: 30_502, fire: 30_503, logic: 30_504}
  @fixed [:earth, :water, :life]
  @obliteration %{earth: 78_363, water: 78_370, life: 78_371}
  @incoming %{
    {:earth, :air} => 280,
    {:earth, :logic} => 310,
    {:water, :fire} => 380,
    {:water, :logic} => 421,
    {:earth, :fire} => 425,
    {:life, :logic} => 480,
    {:life, :air} => 500
  }
  @incoming_default 480
  @pair_health %{
    {:earth, :air} => 14_000_000,
    {:earth, :logic} => 16_200_001,
    {:earth, :fire} => 17_500_000,
    {:water, :fire} => 16_000_000,
    {:water, :air} => 16_690_001,
    {:water, :logic} => 20_000_000,
    {:life, :air} => 12_000_000,
    {:life, :fire} => 12_500_000,
    {:life, :logic} => 18_800_000
  }
  @wipe_after 34
  @close 30.0
  @reduction 0.9
  @partner_range 100.0
  @icestorm 46_307
  @supercell 73_285

  @doc "Seconds from the pull to \"Avatus incoming\" for a pair (order-free)."
  def avatus_incoming(a, b), do: Map.get(@incoming, {a, b}) || Map.get(@incoming, {b, a}) || @incoming_default

  @doc "The health of each of a pair (order-free), or nil."
  def pair_health(a, b), do: Map.get(@pair_health, {a, b}) || Map.get(@pair_health, {b, a})

  @doc "The element of a Creature2 id."
  def element(creature_id), do: Enum.find_value(@ids, fn {k, id} -> if id == creature_id, do: k end)

  @doc "The Creature2 id of an element."
  def id_of(element), do: @ids[element]

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      element = element(args(ctx).creature_id)

      {[{:timer, :pair_health, 1_000} | keeps_his_place(element)],
       Map.merge(state(ctx), %{element: element, partner: nil, partner_id: nil, icestorms: 0, incoming: false, sized: false, water_fire: WaterFire.new()})}
    end)
  end

  # Aileron's Supercell does not move him (see the moduledoc).
  defp keeps_his_place(:air), do: [{:set_flags, :self, %{scripted_moves: [@supercell]}}]
  defp keeps_his_place(_element), do: []

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn ctx ->
      s = state(ctx)
      partner = find_partner(ctx, s.element)

      case partner do
        nil ->
          {[], s}

        {key, guid} ->
          Logger.info("[Script] #{args(ctx).name}: paired with #{key}", zone_id: ctx.world_id)
          mechanic(ctx, "pair", "#{s.element}+#{key}")
          lead = s.element in @fixed

          timers =
            if lead,
              do: [{:timer, :avatus_incoming, avatus_incoming(s.element, key) * 1000}],
              else: []

          together = if {s.element, key} == {:water, :fire}, do: WaterFire.start(), else: []

          {[{:signal, :self, :phase, "with_#{key}"}, {:signal, {:creature, guid}, :pull, target}] ++ timers ++ together ++ size(ctx, s, key),
           %{s | partner: key, partner_id: guid, sized: true, water_fire: WaterFire.new()}}
      end
    end)
  end

  # The pair's health, once.
  defp size(_ctx, %{sized: true}, _partner), do: []

  defp size(ctx, s, partner) do
    case pair_health(s.element, partner) do
      nil -> []
      health -> [{:set_max_health, :self, PlaceHealth.of(ctx, health)}]
    end
  end

  # The nearest living guardian of another element within range: `{element, guid}`.
  defp find_partner(ctx, element) do
    me = Context.owner(ctx)

    for {key, id} <- @ids, key != element, g <- Context.creatures(ctx, id), g.alive?, me != nil, Context.distance(g.position, me.position) <= @partner_range do
      {key, g.guid, Context.distance(g.position, me.position)}
    end
    |> Enum.min_by(&elem(&1, 2), fn -> nil end)
    |> case do
      nil -> nil
      {key, guid, _} -> {key, guid}
    end
  end

  @impl true
  def on_signal(:pull, target, ctx) do
    # Joins the fight (designed): the fixate gets it moving, and its own encounter starts (a fixate alone does not enter combat).
    if state(ctx).phase == nil and is_integer(target) do
      Encounter.chain(on_enter_combat(target, ctx), ctx, fn _ctx -> [{:fixate, :self, target, 2_000}] end)
    else
      :ok
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  # -- proximity and the shared pool -----------------------------------------------------------------

  @impl true
  def on_damaged(attacker, amount, ctx) do
    Encounter.chain(super(attacker, amount, ctx), ctx, fn ctx ->
      s = state(ctx)

      with %{} = me <- Context.owner(ctx),
           true <- s.partner_id != nil,
           %{alive?: true} = partner <- Context.creature(ctx, s.partner_id) do
        heal =
          if Context.distance(me.position, partner.position) <= @close and me.alive? do
            back = min(me.health + round(amount * @reduction), me.max_health)
            [{:set_health, :self, back}]
          else
            []
          end

        pool =
          if :life in [s.element, s.partner] and me.alive? and me.health_pct > 0,
            do: [{:set_health, s.partner_id, {:pct, me.health_pct}}],
            else: []

        {heal ++ pool, s}
      else
        _ -> {[], s}
      end
    end)
  end

  # -- the pair's health, and Avatus incoming --------------------------------------------------------------

  # Before the pull, so that the bar shows the pair's health from the start.
  @impl true
  def on_timer(:pair_health, _data, ctx) do
    s = state(ctx)

    case find_partner(ctx, s.element) do
      {key, _} when not s.sized -> {size(ctx, s, key), %{s | sized: true}}
      _ -> :ok
    end
  end

  def on_timer({:water_fire, name}, _data, ctx) do
    s = state(ctx)
    {actions, water_fire} = WaterFire.timer(name, ctx, s.water_fire)
    {actions, %{s | water_fire: water_fire}}
  end

  def on_timer(:avatus_incoming, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      Logger.info("[Script] #{args(ctx).name}: Avatus incoming (#{s.element}+#{s.partner})", zone_id: ctx.world_id)
      mechanic(ctx, "avatus_incoming", "#{s.element}+#{s.partner}")
      {[{:yell, :self, "Time to die, sapients!"}, {:timer, :obliteration, @wipe_after * 1000}], %{s | incoming: true}}
    end
  end

  def on_timer(:obliteration, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      mechanic(ctx, "obliteration", "enrage")
      {[{:cast, :self, @obliteration[s.element], :self}, {:hurt, :players, 100_000_000, nil}], s}
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def update(_elapsed_ms, ctx) do
    with %{water_fire: water_fire} = s <- state(ctx),
         {actions, water_fire} <- WaterFire.tick(ctx, water_fire) do
      {actions, %{s | water_fire: water_fire}}
    else
      _ -> :ok
    end
  end

  # Glacial Icestorm: the third one loses Whiteout.
  @impl true
  def on_spell_hit(@icestorm, _hit, ctx) do
    s = state(ctx)
    n = s.icestorms + 1
    fail = if n == 3, do: [{:signal, :map, :challenge_failed, %{objective: 2509, why: "a third Glacial Icestorm was summoned"}}], else: []
    {fail, %{s | icestorms: n}}
  end

  def on_spell_hit(_spell, _hit, _ctx), do: :ok

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {actions, water_fire} = WaterFire.over(state(ctx).water_fire)
      {actions, %{state(ctx) | partner: nil, partner_id: nil, icestorms: 0, incoming: false, water_fire: water_fire}}
    end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx ->
      {actions, water_fire} = WaterFire.over(state(ctx).water_fire)
      {actions, %{state(ctx) | water_fire: water_fire}}
    end)
  end

  defp mechanic(ctx, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Elemental Pairs", mechanic: mechanic, outcome: outcome, world_id: ctx.world_id, instance_id: instance_id})
  end
end
