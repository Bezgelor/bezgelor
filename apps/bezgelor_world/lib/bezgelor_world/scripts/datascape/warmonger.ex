defmodule BezgelorWorld.Scripts.Datascape.Warmonger do
  @moduledoc """
  Warmongers Agratha, Chuna and Talarii (Datascape, Obsidian Wastes, objectives 389, 1878 and 1879; Creature2 48295,
  48916, 48917): the encounter blocks in `datascape.json` plus two spells whose rows pick their own targets. Research:
  `docs/raids/datascape.md` ("Minibosses and wings").

    * **Conflagration** (47663, cast 2.9 s): its third phase, 1.25 s into the cast, draws a circle of 5 m round five
      random players within 70 m (72275, 2 s), and its fire (47664, 5 s, every 0.75 s) burns in those circles when they
      have been drawn (derived: the SpellPhase, Proxy, telegraph and Spell4AoeTargetConstraints rows). The fire is where
      its circle was drawn and not where its player has gone since (designed).
    * **Conjure Fire Elementals** (47667, channel 11 s): every second a Conjured Fire Elemental (49622) comes 2 to 5 m
      from one random player within 100 m, for 10 s (derived: its SummonCreature row). A ring of fire, Cinders (47674, 3 m), lies
      round it (derived). It stands where it came (designed).

  An interrupt of either cast ends what is still to come of it. The cast of Conflagration also pushes away and disorients (77491,
  49485); the client draws neither area, so both are left out.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}

  @conflagration 47_663
  @circles 72_275
  @fire 47_664
  @push 77_491
  @disorient 49_485

  @summons 47_667
  @elemental 49_622
  @cinders 47_674

  # "[DS] Fire Room - Conjured Fire Elemental - Invisible Unit": what the circles and the fire lie round.
  @fire_unit 49_645

  # 47663's SpellPhase rows: 0 + 250 + 1,000 ms to its third phase. Its constraints (545): 5 random units within 70 m.
  @circles_at_ms 1_250
  @burned 5
  @burn_range 70.0
  # The Proxy row of 47664 comes 2 s after that of 72275 (its delayTime); the channel is 5 s.
  @drawn_ms 2_000
  @fire_ms 5_000
  @grace_ms 500

  # 47667: a pulse each second from 1 s on, 11 of them; constraints 314: 1 random unit within 100 m.
  @pulse_ms 1_000
  @pulses 11
  @summon_range 100.0
  @elemental_ms 10_000

  @impl true
  def on_timer({:ability, _index} = name, data, ctx) do
    {actions, state} = Encounter.chain(super(name, data, ctx), ctx, fn _ctx -> :ok end)
    {Enum.flat_map(actions, &with_targets/1), state}
  end

  def on_timer(:circles, _data, ctx) do
    with %{alive?: true} = boss <- owner(ctx),
         [_ | _] = players <- near(ctx, boss, @burn_range) do
      players |> Enum.take_random(@burned) |> Enum.flat_map(&circle(&1, boss))
    else
      _ -> :ok
    end
  end

  def on_timer({:fire, tag}, _data, _ctx) do
    [
      {:cast, {:spawned, tag}, @fire, {:spawned, tag}},
      {:timer, {:gone, tag}, @fire_ms + @grace_ms}
    ]
  end

  def on_timer({:gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer(:elemental, left, ctx) do
    with %{alive?: true} = boss <- owner(ctx),
         [_ | _] = players <- near(ctx, boss, @summon_range) do
      again = if left > 1, do: [{:timer, :elemental, @pulse_ms, left - 1}], else: []
      elemental(Enum.random(players), boss) ++ again
    else
      _ -> :ok
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # The runner's own cast, and what its rows do to the players they pick.
  defp with_targets({:cast, _, @conflagration, _} = cast) do
    [
      Tuple.insert_at(cast, 4, skip_proxies: [@circles, @fire, @push, @disorient]),
      {:timer, :circles, @circles_at_ms}
    ]
  end

  defp with_targets({:cast, _, @summons, _} = cast),
    do: [cast, {:timer, :elemental, @pulse_ms, @pulses}]

  defp with_targets(action), do: [action]

  defp circle(player, boss) do
    tag = {:conflagration, System.unique_integer([:positive])}

    [
      {:spawn, @fire_unit, player.position,
       tag: tag,
       level: 50,
       faction: boss.faction,
       inherit_stats: true,
       inherit_difficulty: true,
       experience: false},
      {:set_flags, {:spawned, tag},
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:auto_attack, {:spawned, tag}, false},
      {:cast, {:spawned, tag}, @circles, {:spawned, tag}},
      {:timer, {:fire, tag}, @drawn_ms}
    ]
  end

  defp elemental(%{position: {x, y, z}}, boss) do
    tag = {:elemental, System.unique_integer([:positive])}
    turn = :rand.uniform() * 2 * :math.pi()
    away = 2.0 + 3.0 * :rand.uniform()

    [
      {:spawn, @elemental, {x + away * :math.cos(turn), y, z + away * :math.sin(turn)},
       tag: tag, level: 50, faction: boss.faction, experience: false},
      {:set_flags, {:spawned, tag}, %{stationary: true}},
      {:cast, {:spawned, tag}, @cinders, {:spawned, tag}},
      {:timer, {:gone, tag}, @elemental_ms}
    ]
  end

  defp near(ctx, boss, range),
    do: Context.reached(ctx, Context.players_in_range(ctx, boss.position, range))

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    Encounter.chain(super(spell4_ids, ctx), ctx, fn _ctx ->
      if(@conflagration in spell4_ids, do: [{:cancel_timer, :circles}], else: []) ++
        if(@summons in spell4_ids, do: [{:cancel_timer, :elemental}], else: [])
    end)
  end

  @impl true
  def on_evade(ctx), do: Encounter.chain(super(ctx), ctx, &over/1)

  @impl true
  def on_death(killer, ctx), do: Encounter.chain(super(killer, ctx), ctx, &over/1)

  # The fight is over: nothing of it burns on.
  defp over(ctx) do
    gone =
      for {{kind, _} = tag, [_ | _]} <- ctx.spawned,
          kind in [:conflagration, :elemental],
          do: {:despawn, {:spawned, tag}}

    [{:cancel_timer, :circles}, {:cancel_timer, :elemental} | gone]
  end
end
