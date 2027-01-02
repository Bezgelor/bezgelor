defmodule BezgelorWorld.Scripts.GeneticArchives.GeneticMonstrosity do
  @moduledoc """
  The Genetic Monstrosity (Genetic Archives, Act 1, objective 2395; Creature2 54968): the encounter block in
  `genetic-archives.json` plus its pustules and the radiation baths. Research: `docs/raids/genetic-archives.md`
  ("Minibosses and event rooms").

    * **Cellular Amplification** (61317): every 5 s of the fight a stack of 61326, a tenth more damage dealt and less
      taken (derived).
    * **Repulsive Cultivation** (61357): a completed cast leaves a **Pustule** (54970, 2 health) in each of its four circles,
      10 m ahead or behind and 10 m to either side (derived: the SummonCreature rows name the circles). One that is hit bursts:
      **Foul Rupture** (61341, 7 m, knocked down for 2 s) and then **Putrid Slime** (61342, 7 m), which lies there
      until the fight is over (derived; reference: "eggs that explode when you hit them", "the round persistent areas of
      the exploded eggs", olbat/ws-strategies mini_bosses_1).
    * **Radiation Bath**: a player uses a Radiation Bath Terminal (54972) and its bath (54973) pours on whoever stands under
      it (61378: 2 s, then 61379 for 2.5 s, 12 m). The Monstrosity under it loses Cellular Amplification and gives a
      **Moment of Opportunity** (74360, 10 s) (derived: both rows ask for Creature2 54968; reference: "one player turns the
      shower on when the boss is below it").

  The two baths are under the client's WorldLocation2 43301 and 43302, 14 m over the floor at the two ends of the room
  (derived); the client has two terminals (its activate spell sends one of two signals) and no place for them: guess,
  outside their own bath. A terminal is ready again after `recharge_ms/0` (designed).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Script.Context

  @cultivation 61_357
  @amplification 61_317
  @amplified 61_326
  @pustule 54_970
  @bath 54_973
  @terminal 54_972
  @radiation 61_378
  @opportunity 74_360

  @bath_radius 12.0
  @bath_cast_ms 2_000
  @bath_pulse_ms 500
  @bath_pulses 6
  @recharge_ms 30_000
  @reset_ms 1_000

  # The floor under WorldLocation2 43301 and 43302.
  @baths %{1 => {-463.5, -81.3, -180.2}, 2 => {-463.5, -81.3, -68.5}}
  # guess: beside its bath, outside it
  @terminals %{1 => {-447.5, -81.3, -180.2}, 2 => {-447.5, -81.3, -68.5}}

  @doc "The two baths' places, by number."
  def baths, do: @baths

  @doc "The two terminals' places, by the number of their bath."
  def terminals, do: @terminals

  @doc "How long a used terminal is out of use (ms, designed)."
  def recharge_ms, do: @recharge_ms

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      baths =
        for {n, at} <- @baths,
            do: {:spawn, @bath, at, %{tag: {:bath, n}}}

      still =
        for n <- Map.keys(@baths),
            action <- [
              {:set_flags, {:spawned, {:bath, n}},
               %{invulnerable: true, passive: true, stationary: true, untargetable: true}},
              {:auto_attack, {:spawned, {:bath, n}}, false}
            ],
            do: action

      {baths ++ still ++ Enum.flat_map(Map.keys(@terminals), &terminal/1),
       Map.put(state(ctx), :bathed, nil)}
    end)
  end

  defp terminal(n),
    do: [
      {:despawn, {:spawned, {:terminal, n}}},
      {:spawn, @terminal, @terminals[n], %{tag: {:terminal, n}}}
    ]

  @impl true
  def on_enter_combat(target, ctx),
    do:
      Encounter.chain(super(target, ctx), ctx, fn _ctx ->
        [{:cast, :self, @amplification, :self}]
      end)

  # -- the pustules ------------------------------------------------------------------------

  @impl true
  def on_cast_completed(@cultivation, _hit, ctx) do
    case owner(ctx) do
      %{alive?: true} = boss ->
        for at <- circles(boss),
            do:
              {:spawn, @pustule, at,
               %{tag: :pustule, faction: boss.faction, undying: true, experience: false}}

      _ ->
        :ok
    end
  end

  def on_cast_completed(_spell4_id, _hit, _ctx), do: :ok

  # Where the cast's circles lie round the boss.
  defp circles(%{position: position, rotation: {yaw, _, _}}) do
    for row <- BezgelorData.Store.get_spell4_telegraphs(@cultivation),
        do: Telegraph.new(row, position, yaw).position
  end

  # -- the baths ---------------------------------------------------------------------------

  @impl true
  def on_signal(:terminal_used, terminal, ctx) do
    case Enum.find(Map.keys(@terminals), &(terminal in Context.spawned(ctx, {:terminal, &1}))) do
      nil ->
        :ok

      n ->
        if state(ctx).phase == nil do
          # (its spell leaves a used terminal busy: a new one, for the fight)
          [{:timer, {:terminal, n}, @reset_ms}]
        else
          Logger.info("[Script] Genetic Monstrosity: radiation bath #{n} is on",
            zone_id: ctx.world_id
          )

          {[
             {:cast, {:spawned, {:bath, n}}, @radiation, {:spawned, {:bath, n}}},
             {:timer, {:bath, n}, @bath_cast_ms, @bath_pulses},
             {:timer, {:terminal, n}, @recharge_ms}
           ], %{state(ctx) | bathed: nil}}
        end
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_timer({:terminal, n}, _data, _ctx), do: terminal(n)

  def on_timer({:bath, n}, pulses, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil or s.bathed == n ->
        :ok

      under?(owner(ctx), n) ->
        Logger.info(
          "[Script] Genetic Monstrosity: under radiation bath #{n}, Moment of Opportunity",
          zone_id: ctx.world_id
        )

        mechanic(ctx, "radiation_bath", "bathed")

        {[{:remove_aura, :self, @amplified}, {:apply_aura, :self, @opportunity}],
         %{s | bathed: n}}

      pulses > 1 ->
        [{:timer, {:bath, n}, @bath_pulse_ms, pulses - 1}]

      true ->
        mechanic(ctx, "radiation_bath", "missed")
        :ok
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  defp under?(%{alive?: true, position: {x, _, z}}, n) do
    {bx, _, bz} = @baths[n]
    :math.sqrt((x - bx) ** 2 + (z - bz) ** 2) <= @bath_radius
  end

  defp under?(_owner, _n), do: false

  # -- the end -----------------------------------------------------------------------------

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[{:despawn, {:spawned, :pustule}}] ++ Enum.flat_map(Map.keys(@terminals), &terminal/1),
       %{state(ctx) | bathed: nil}}
    end)
  end

  @impl true
  def on_death(killer, ctx),
    do:
      Encounter.chain(super(killer, ctx), ctx, fn _ctx -> [{:despawn, {:spawned, :pustule}}] end)

  defp mechanic(ctx, mechanic, outcome) do
    Bezgelor.Events.emit(:encounter_mechanic, %{
      character_id: nil,
      name: "Genetic Monstrosity",
      mechanic: mechanic,
      outcome: outcome,
      world_id: ctx.world_id
    })
  end
end

defmodule BezgelorWorld.Scripts.GeneticArchives.GeneticMonstrosity.Terminal do
  @moduledoc "A Radiation Bath Terminal (Creature2 54972): its use turns the bath on (`GeneticArchives.GeneticMonstrosity`)."
  use BezgelorWorld.Script, creature: [54_972]

  @impl true
  def on_activate(_player, unit, _kind, _ctx),
    do: [{:signal, {:creature_id, 54_968}, :terminal_used, unit.guid}]
end

defmodule BezgelorWorld.Scripts.GeneticArchives.GeneticMonstrosity.Pustule do
  @moduledoc """
  A Pustule of the Genetic Monstrosity (Creature2 54970): it stands where it grew, and the first hit on it bursts it
  (61339, a Proc on a hit taken, casts Foul Rupture 61341). It is no target any more then, and its slime stays.
  """
  use BezgelorWorld.Script, creature: [54_970]

  @rupture 61_341
  # its cast (0.5 s) and the phase that hurts
  @rupture_ms 1_000
  @slime 61_342
  # Foul Rupture's Disguise row: the unit has no look of its own any more.
  @gone 2_995

  @impl true
  def on_load(_ctx),
    do:
      {[
         {:set_flags, :self, %{passive: true, never_fights: true, stationary: true}},
         {:auto_attack, :self, false}
       ], %{burst: false}}

  @impl true
  def on_damaged(_attacker, _amount, ctx) do
    if state(ctx).burst do
      :ok
    else
      {[
         {:set_flags, :self, %{invulnerable: true, untargetable: true}},
         {:cast, :self, @rupture, :self},
         {:timer, :slime, @rupture_ms}
       ], %{burst: true}}
    end
  end

  @impl true
  def on_timer(:slime, _data, _ctx),
    do: [{:keep_display, :self, @gone}, {:cast, :self, @slime, :self, field: true}]

  def on_timer(_name, _data, _ctx), do: :ok
end
