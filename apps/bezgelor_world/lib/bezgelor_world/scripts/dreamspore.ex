defmodule BezgelorWorld.Scripts.Dreamspore do
  @moduledoc """
  Dreamspore (Creature2 30921; world boss, public event 590, Glintrock Dale in Ellevar), formerly the
  Hoarding Stemdragon: the encounter block in `world-bosses.json` plus the mechanics her Spell4 rows
  imply, Level 2. Research: `docs/world-bosses/dreamspore.md`,
  `docs/research/2026-10-13-world-bosses-level-2.md`.

  What the public record says (reference): the Reloaded patch renamed her ("the encounter has received a
  major update") and the Gaiscioch world boss thread says to avoid the carrot-like hallucinations her spores
  cause. The rest is read from the tables (**derived**: spells, cast times, telegraphs, coefficients, the pod and
  vegetable creatures) and the cadences, the pods' lifetime and what the hallucination does are **guesses**.

    * **Pollinate** (80065, three cones one after the other, a knockback each), **Net of Thorns** (63705, twelve
      spokes in turn, a root) and the 8 m impact of **Pollen Cloud** (64815) are the spell pipeline's.
    * **Pollen Cloud**: a hazard unit stands where the player stood, casts the impact and the cloud (Proxy
      64814); the cloud is a **zone** (`BossKit`): 5 m for 30 s, and whoever stands in it takes **Allergic
      Reaction** (63816, 10% more damage taken for 30 s, refreshed).
    * **Spore Pods** (63554 -> 63401): six pods (57012) fall at the offsets of the spell's six small circles. A pod
      that is killed (or has lived 20 s: a guess) **releases its spores** where it stood (63400's Proxy Random
      Exclusive): half the time **poisonous** (63398: a 10 m circle, a 4 s build-up, then 4.5 x support power every
      0.5 s for 11 s, magic) and half **medicinal** (63399: 20% more damage dealt and 20% less taken for 15 s).
      The hazard unit casts the spell for the circle (the first hit and the telegraph); the zone keeps the
      poison going. The Heal row of the medicinal spores is not applied (the spell is cast by a hostile unit).
    * **Psychotropic Spores** (63652 -> 63653 -> 63326): a 3 m circle on a player (3 s), then 30 s of
      magic damage (0.5 x support power a second) and a hallucination: an **Impossibly Large Vegetable** (57055)
      comes for him. The vegetable is fixated on him for 30 s, dashes (Veggie Dash 80088) 6 s in and swings Carrot
      Crush (80083, a 9.1 s cast) 12 s in, which hurts him and whoever stands within 6 m of him (5.0 x assault
      power: designed, the spell's telegraph shape is the client's own and unknown to the server). All of it is for
      her group alone (`BossKit.group/2`), and none of it happens once the vegetable is dead.

  Not built: the heal of the medicinal spores, the poison's disorient, a hallucination only its victim sees,
  Carrot Crush's real shape (#276), a warning before the instant casts (#273), a simulator run (#278).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @spore_pods 63_554
  # Where the six pods fall, as the spell's six telegraph circles have them (x to the side, z ahead of the target).
  @pod_offsets [{0.0, 0.0}, {25.0, -8.0}, {-17.0, 22.0}, {9.0, -26.0}, {9.0, 33.0}, {-15.0, -30.0}]
  @pod 57_012
  @pod_life_ms 20_000
  @poison 63_398
  @medicine 63_399
  # circle[10] of the spore cloud (t4000-15000 in the table).
  @spore_shape 9_603
  @spore_build_ms 4_000
  @spore_ms 11_000
  @poison_power 4.5
  @pollen_cloud 64_815
  @cloud_shape 10_667
  @cloud_ms 30_000
  @allergic 63_816
  @psychotropic 63_652
  @vegetable 57_055
  # How near its victim Carrot Crush hurts (m).
  @carrot_range 6.0
  @veggie_ms 30_000
  @veggie_dash 80_088
  @carrot_crush 80_083
  @carrot_power 5.0
  @hazard_unit 26_762
  @boss_faction 239
  # (his damage value: `Script.HeldHazards`)
  @add_scale BezgelorWorld.Script.HeldHazards.adds(30_921)

  @boss_name "Dreamspore"
  # Casts that go on the event stream (`encounter.mechanic`, outcome "cast").
  @mechanics %{63_554 => "spore_pods", 64_815 => "pollen_cloud", 63_652 => "psychotropic_spores", 63_705 => "net_of_thorns", 80_065 => "pollinate"}

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{zones: %{}, next_zone: 1, pods: %{}, victims: %{}})}
    end)
  end

  @impl true
  def on_timer({:ability, index} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:burst, index, _n} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:zone, id}, _data, ctx), do: BossKit.tick_zone(id, ctx, state(ctx))

  # The pods fall.
  def on_timer(:pods_fall, positions, ctx) do
    s = state(ctx)

    if s.phase != nil do
      {[
         {:timer, :pod_check, 500}
         | for(p <- positions, do: {:spawn, @pod, p, tag: :pods, count: 1, level: 50, faction: @boss_faction})
       ] ++ [{:set_damage_scale, {:spawned, :pods}, @add_scale}], s}
    else
      :ok
    end
  end

  # Once a second: a pod that has died, or lived too long, releases its spores.
  def on_timer(:pod_check, _data, ctx) do
    s = state(ctx)
    now = now(ctx)

    if s.phase == nil do
      :ok
    else
      alive = for g <- Context.spawned(ctx, :pods), c = Context.creature(ctx, g), c.alive?, into: %{}, do: {g, c.position}
      known = Enum.reduce(alive, s.pods, fn {g, pos}, acc -> Map.update(acc, g, %{position: pos, born: now}, &%{&1 | position: pos}) end)
      {gone, kept} = Enum.split_with(known, fn {g, p} -> not Map.has_key?(alive, g) or now - p.born >= @pod_life_ms end)

      {actions, s} =
        Enum.reduce(gone, {[], %{s | pods: Map.new(kept)}}, fn {g, p}, {acc, s} ->
          {a, s} = release(p.position, s, ctx)
          {acc ++ if(Map.has_key?(alive, g), do: [{:despawn, g}], else: []) ++ a, s}
        end)

      {actions ++ if(map_size(s.pods) > 0 or alive != %{}, do: [{:timer, :pod_check, 500}], else: []), s}
    end
  end

  # The hallucination: the vegetable comes for the victim.
  def on_timer({:hallucinate, victim}, _data, ctx) do
    with true <- state(ctx).phase != nil, %{position: {x, y, z}} <- in_group(ctx, victim) do
      [
        {:spawn, @vegetable, {x + 4.0, y, z}, tag: :vegetable, count: 1, level: 50, faction: @boss_faction, aggro: true},
        {:set_damage_scale, {:spawned, :vegetable}, @add_scale},
        {:fixate, {:spawned, :vegetable}, victim, @veggie_ms},
        {:timer, {:veggie, :dash, victim}, 6_000},
        {:timer, {:veggie, :crush, victim}, 12_000},
        {:timer, :veggie_gone, @veggie_ms}
      ]
    else
      _ -> :ok
    end
  end

  def on_timer({:veggie, :dash, victim}, _data, ctx) do
    if prey(ctx, victim),
      do: [{:cast, {:spawned, :vegetable}, @veggie_dash, victim}],
      else: :ok
  end

  def on_timer({:veggie, :crush, victim}, _data, ctx) do
    if prey(ctx, victim),
      do: [{:cast, {:spawned, :vegetable}, @carrot_crush, victim}, {:timer, {:veggie, :crush_hit, victim}, 9_100}],
      else: :ok
  end

  def on_timer({:veggie, :crush_hit, victim}, _data, ctx) do
    case prey(ctx, victim) do
      %{position: at} ->
        beside =
          for p <- BossKit.group(ctx), Context.distance(p.position, at) <= @carrot_range, do: p

        BossKit.hurt_list(ctx, beside, @carrot_power, BossKit.physical())

      nil ->
        :ok
    end
  end

  def on_timer(:veggie_gone, _data, _ctx), do: [{:despawn, {:spawned, :vegetable}}]

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_evade(ctx), do: BossKit.cleanup_first(super(ctx), gone(ctx), ctx, &reset/1)

  @impl true
  def on_death(killer, ctx), do: BossKit.cleanup_first(super(killer, ctx), gone(ctx), ctx, &reset/1)

  # -- what a cast implies -----------------------------------------------------------

  defp follow(result, nil, _ctx), do: result

  defp follow(result, %{spell4_id: spell}, ctx) do
    if BossKit.cast?(result, spell) do
      BossKit.mechanic(@boss_name, Map.get(@mechanics, spell), "cast")
      Encounter.chain(result, ctx, fn ctx -> after_cast(spell, result, ctx) end)
    else
      result
    end
  end

  # The pods fall around the player the cast was aimed at.
  defp after_cast(@spore_pods, result, ctx) do
    with %{position: from} <- Context.owner(ctx),
         %{position: to} <- aimed(result, @spore_pods, ctx) do
      yaw = BossKit.yaw_toward(from, to)
      positions = for {x, z} <- @pod_offsets, do: BossKit.offset(to, yaw, x, z)
      [{:timer, :pods_fall, 2_200, positions}]
    else
      _ -> :ok
    end
  end

  # A pollen cloud settles where the hazard unit stands.
  defp after_cast(@pollen_cloud, result, ctx) do
    Enum.reduce(BossKit.spawn_positions(result), {[], state(ctx)}, fn position, {acc, s} ->
      {s, _id, actions} =
        BossKit.add_zone(
          s,
          %{kind: :pollen_cloud, position: position, shapes: [@cloud_shape], ms: @cloud_ms, tick_ms: 1_000, aura: @allergic, aura_every_ms: 25_000},
          ctx
        )

      {acc ++ actions, s}
    end)
  end

  # The 3 s circle lands on the player; the hallucination follows.
  defp after_cast(@psychotropic, result, ctx) do
    case aimed(result, @psychotropic, ctx) do
      %{guid: victim} -> [{:timer, {:hallucinate, victim}, 5_000}]
      _ -> :ok
    end
  end

  defp after_cast(_spell, _result, _ctx), do: :ok

  # -- the spores ----------------------------------------------------------------------

  # Poisonous or medicinal, by chance (Release Spores is a Proxy Random Exclusive).
  defp release(position, s, ctx) do
    spell =
      case Map.get(args(ctx).extra, :spore) || Map.get(args(ctx).extra, "spore") do
        "poison" -> @poison
        "medicine" -> @medicine
        # (`extra.spore` fixes the roll: for tests)
        _ -> if :rand.uniform() < 0.5, do: @poison, else: @medicine
      end

    tag = :"spore_#{System.unique_integer([:positive])}"
    BossKit.mechanic(@boss_name, "spores", if(spell == @poison, do: "poison", else: "medicine"))

    zone =
      if spell == @poison,
        do: %{kind: :poison, shapes: [@spore_shape], power: @poison_power, school: BossKit.magic(), tick_ms: 500, delay_ms: @spore_build_ms, ms: @spore_ms},
        else: %{kind: :medicine, shapes: [@spore_shape], aura: @medicine, aura_every_ms: 14_000, tick_ms: 1_000, delay_ms: @spore_build_ms, ms: @spore_ms}

    {s, _id, actions} = BossKit.add_zone(s, Map.merge(zone, %{position: position, tag: tag}), ctx)

    unit = [
      {:spawn, @hazard_unit, position, tag: tag, count: 1, level: 50, faction: @boss_faction},
      {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, {:spawned, tag}, false},
      {:cast, {:spawned, tag}, spell, {:spawned, tag}}
    ]

    {unit ++ actions, s}
  end

  # -- helpers -------------------------------------------------------------------------

  # The vegetable's victim (a view) while the fight goes on, the vegetable lives and the victim is in the group
  # (`BossKit.group/2`); else nil. Who has woken in a town is not followed there.
  defp prey(ctx, victim) do
    if state(ctx).phase != nil and vegetable?(ctx), do: in_group(ctx, victim)
  end

  defp vegetable?(ctx) do
    ctx
    |> Context.spawned(:vegetable)
    |> Enum.any?(&match?(%{alive?: true}, Context.creature(ctx, &1)))
  end

  defp in_group(ctx, guid), do: Enum.find(BossKit.group(ctx), &(&1.guid == guid))

  # The player a result aimed `spell` at (a view), or nil.
  defp aimed(result, spell, ctx) do
    target = result |> BossKit.actions_of() |> Enum.find_value(fn {:cast, _, ^spell, t} -> t; _ -> nil end)
    guid = if is_list(target), do: List.first(target), else: target
    if is_integer(guid), do: Context.player(ctx, guid)
  end

  defp gone(ctx) do
    {actions, _} = BossKit.clear_zones(state(ctx))
    [{:despawn, {:spawned, :pods}}, {:despawn, {:spawned, :vegetable}} | actions]
  end

  defp reset(s), do: %{s | zones: %{}, pods: %{}}
end
