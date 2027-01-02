defmodule BezgelorWorld.Scripts.Gargantua do
  @moduledoc """
  Gargantua (Creature2 56829; world boss, public event 852, the Defile in Blighthaven's world): the
  encounter block in `world-bosses.json` plus the mechanics his Spell4 rows imply, Level 2. Research:
  `docs/world-bosses/gargantua.md`, `docs/research/2026-10-13-world-bosses-level-2b.md`.

  **What the public record says** (reference): "kill the centre of his bubble and dodge his slow effect"
  (the Gaiscioch world boss thread); the Reloaded patch fixed the Lethargic debuff; Jabbithole's launch-era
  page lists a different kit (Tainted Soul, Waves of Corruption, Corporal Punishment, Putrid Pugilance,
  Noxious Breath) that the final tables replaced. Everything else is read from the client's tables
  (**derived**: spells, cast times, telegraphs, coefficients, the Vein and the barriers); every cadence is a
  **guess**.

    * **Neutralize** (82967, a 270 degree cone of 6 m), **Upheaval** (82950: a circle and four rings),
      **Forlorn Rage** (82939: a circle follows a player, then he is knocked down) and the autos Pound and
      Swipe (whose Blight proxies add Lethargic) are the spell pipeline's.
    * **Lethargic** (82929: a snare and less damage dealt) has no duration in the tables: it is cleared in
      the retail game by a dash (Shake It Off 82965). The server has no dash, so it is **designed** to wear off
      `@lethargic_ms` after the player last stood in the bubble or was last hit by it (a sweep each second).
    * **Contaminated Containment** (82916): a 30 s cast. A **Containment Vein** (71976) comes out 30 m away
      toward a player with a **Containment Barrier** (71978); the bubble is the circle of 23 m round it for 30 s
      (82938: magic damage every 2 s, Lethargic on whoever stands in it). The Vein casts **Euthanize** (82979, a
      27 s cast): if it still lives when the cast ends, everyone in the bubble is euthanized (designed: killed;
      the tables give the cast a signal and a despawn, no damage). Killing it ends the bubble at once.
    * **Languid Spores** (82980 -> 82917): the line (a 5 m wide, 45 m long square) burns for 30 s once its 3 s
      cast has run: a **zone** (`BossKit`), magic damage every second.
    * **Isolation** (Forlorn Rage's Proxy 82940 -> 82941): the Isolation Barrier (71981) stands where the
      victim was for 7.1 s.

  Not built: the pull into the bubble (ForcedMove, #274), the jump that avoids Upheaval (#274), the dash
  that sheds Lethargic, the Isolation achievement check (86781), a warning before instant casts (#273), a
  simulator run (#278).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @neutralize 82_967
  @upheaval 82_950
  @forlorn_rage 82_939
  @languid_spores 82_980
  @containment 82_916
  @euthanize 82_979
  @lethargic 82_929

  @vein 71_976
  @barrier 71_978
  @isolation_barrier 71_981
  @boss_faction 978

  # TelegraphDamage: circle[23] (the bubble) and square[5, 20, 45] (the spore line).
  @bubble_shape 15_490
  @spores_shape 15_489
  @bubble_offset 30.0
  @bubble_ms 30_000
  @bubble_tick_ms 2_000
  @bubble_power {82_938, 1.0}
  @euthanize_ms 27_000
  @spores_cast_ms 3_000
  @spores_ms 30_000
  @spores_power {82_917, 1.0}
  # Forlorn Rage's row for the tracking circle (82940) comes 1 s after it goes off, the circle follows for 2 s.
  @isolation_delay_ms 3_000
  @isolation_ms 7_100
  @lethargic_ms 10_000
  @sweep_ms 1_000
  @bubble_radius 23.0

  @boss_name "Gargantua"
  # Casts that go on the event stream (`encounter.mechanic`, outcome "cast").
  @mechanics %{82_967 => "neutralize", 82_950 => "upheaval", 82_939 => "forlorn_rage", 82_980 => "languid_spores", 82_916 => "containment"}

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{zones: %{}, next_zone: 1, bubble: nil, seen: %{}})}
    end)
  end

  @impl true
  def on_enter_combat(target, ctx),
    do: Encounter.chain(super(target, ctx), ctx, fn _ctx -> [{:timer, :sweep, @sweep_ms}] end)

  @impl true
  def on_timer({:ability, index} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:burst, index, _n} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:zone, id}, _data, ctx), do: BossKit.tick_zone(id, ctx, state(ctx))

  # Once a second: Lethargic wears off, the Vein is looked after.
  def on_timer(:sweep, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      {removals, s} = lethargy(s, ctx)
      {actions, s} = watch_vein(s, ctx)
      {removals ++ actions ++ [{:timer, :sweep, @sweep_ms}], s}
    end
  end

  # The Vein has lived 27 s: the bubble euthanizes everyone in it.
  def on_timer(:euthanize, _data, ctx) do
    s = state(ctx)

    case s.bubble do
      %{centre: centre} ->
        Logger.info("[Script] Gargantua's bubble euthanizes", zone_id: ctx.world_id)
        BossKit.mechanic(@boss_name, "containment", "euthanized")
        inside = Context.on_foot(ctx, Context.players_in_range(ctx, centre, @bubble_radius))
        victims = for p <- inside, do: {:hurt, p.guid, max(p.max_health || p.health || 1, 1), :self}
        {taken_down, s} = end_bubble(s)
        {victims ++ taken_down, s}

      _ ->
        :ok
    end
  end

  # Isolation: the barrier closes round the victim after the 2 s of the tracking circle.
  def on_timer({:isolate, victim}, _data, ctx) do
    with true <- state(ctx).phase != nil, %{position: position} <- Context.player(ctx, victim) do
      [
        {:spawn, @isolation_barrier, position, tag: :isolation, count: 1, level: 50, faction: @boss_faction},
        {:set_flags, {:spawned, :isolation}, %{passive: true, stationary: true, invulnerable: true}},
        {:auto_attack, {:spawned, :isolation}, false},
        {:timer, :isolation_gone, @isolation_ms}
      ]
    else
      _ -> :ok
    end
  end

  def on_timer(:isolation_gone, _data, _ctx), do: [{:despawn, {:spawned, :isolation}}]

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

  # The line of spores lies where the cast aimed it, once the 3 s cast has drawn it.
  defp after_cast(@languid_spores, result, ctx) do
    with %{position: from} <- Context.owner(ctx),
         %{position: to} <- aimed(result, @languid_spores, ctx) do
      {s, _id, actions} =
        BossKit.add_zone(
          state(ctx),
          %{
            kind: :languid_spores,
            position: from,
            yaw: BossKit.yaw_toward(from, to),
            shapes: [@spores_shape],
            delay_ms: @spores_cast_ms,
            ms: @spores_ms,
            tick_ms: 1_000,
            power: @spores_power,
            school: BossKit.magic()
          },
          ctx
        )

      {actions, s}
    else
      _ -> :ok
    end
  end

  # From 1 s on the tracking circle follows the victim for 2 s; then the barrier closes round him.
  defp after_cast(@forlorn_rage, result, ctx) do
    case aimed(result, @forlorn_rage, ctx) do
      %{guid: victim} -> [{:timer, {:isolate, victim}, @isolation_delay_ms}]
      _ -> :ok
    end
  end

  # The bubble: a Vein 30 m away toward a player, inside a 23 m circle.
  defp after_cast(@containment, _result, ctx) do
    s = state(ctx)

    with nil <- s.bubble,
         %{position: from} <- Context.owner(ctx) do
      toward =
        case Context.random_player(ctx, 100.0) do
          %{position: to} -> BossKit.yaw_toward(from, to)
          _ -> 0.0
        end

      centre = BossKit.offset(from, toward, 0, @bubble_offset)

      {s, id, zone_actions} =
        BossKit.add_zone(
          s,
          %{
            kind: :bubble,
            position: centre,
            shapes: [@bubble_shape],
            ms: @bubble_ms,
            tick_ms: @bubble_tick_ms,
            power: @bubble_power,
            school: BossKit.magic(),
            aura: @lethargic,
            aura_every_ms: @bubble_tick_ms
          },
          ctx
        )

      Logger.info("[Script] Gargantua's bubble forms at #{inspect(centre)}", zone_id: ctx.world_id)

      {[
         {:spawn, @vein, centre, tag: :vein, count: 1, level: 50, faction: @boss_faction},
         {:set_flags, {:spawned, :vein}, %{passive: true, stationary: true}},
         {:auto_attack, {:spawned, :vein}, false},
         {:spawn, @barrier, centre, tag: :barrier, count: 1, level: 50, faction: @boss_faction},
         {:set_flags, {:spawned, :barrier}, %{passive: true, stationary: true, invulnerable: true}},
         {:auto_attack, {:spawned, :barrier}, false},
         {:cast, {:spawned, :vein}, @euthanize, {:spawned, :vein}},
         {:timer, :euthanize, @euthanize_ms}
       ] ++ zone_actions, %{s | bubble: %{centre: centre, zone: id, started_at: Context.now(ctx)}}}
    else
      _ -> :ok
    end
  end

  defp after_cast(@neutralize, _result, _ctx), do: :ok
  defp after_cast(@upheaval, _result, _ctx), do: :ok
  defp after_cast(_spell, _result, _ctx), do: :ok

  # -- the bubble ----------------------------------------------------------------------

  # The Vein is gone (killed): the bubble ends. (The generator unit despawns on its own at 30 s.)
  defp watch_vein(%{bubble: nil} = s, _ctx), do: {[], s}

  defp watch_vein(%{bubble: bubble} = s, ctx) do
    vein = Enum.find(Context.spawned(ctx, :vein), &(Context.creature(ctx, &1) || %{alive?: false}).alive?)

    cond do
      vein == nil and Context.now(ctx) - bubble.started_at > 1_000 ->
        Logger.info("[Script] Gargantua's Containment Vein is dead: the bubble ends", zone_id: ctx.world_id)
        BossKit.mechanic(@boss_name, "containment", "vein_killed")
        {actions, s} = end_bubble(s)
        {[{:cancel_timer, :euthanize} | actions], s}

      Context.now(ctx) - bubble.started_at >= @bubble_ms + 1_000 ->
        {actions, s} = end_bubble(s)
        {actions, s}

      true ->
        {[], s}
    end
  end

  # Take the bubble down: its zone, the Vein and the barrier.
  defp end_bubble(%{bubble: %{zone: id}} = s) do
    {[{:despawn, {:spawned, :vein}}, {:despawn, {:spawned, :barrier}}], %{s | bubble: nil, zones: Map.delete(s.zones, id)}}
  end

  defp end_bubble(s), do: {[], s}

  # -- Lethargic -----------------------------------------------------------------------

  # A player who has it keeps it while he stands in the bubble, and loses it @lethargic_ms after.
  defp lethargy(s, ctx) do
    now = Context.now(ctx)

    {removals, seen} =
      Enum.reduce(Context.players(ctx), {[], s.seen}, fn p, {acc, seen} ->
        cond do
          not lethargic?(ctx, p.guid) ->
            {acc, Map.delete(seen, p.guid)}

          in_bubble?(s, p) ->
            {acc, Map.put(seen, p.guid, now)}

          true ->
            since = Map.get(seen, p.guid, now)
            if now - since >= lethargic_ms(ctx), do: {[{:remove_aura, p.guid, @lethargic} | acc], Map.delete(seen, p.guid)}, else: {acc, Map.put(seen, p.guid, since)}
        end
      end)

    {removals, %{s | seen: seen}}
  end

  # (`extra.lethargic_ms` shortens it: for tests)
  defp lethargic_ms(ctx) do
    extra = args(ctx).extra
    Map.get(extra, :lethargic_ms) || Map.get(extra, "lethargic_ms") || @lethargic_ms
  end

  defp lethargic?(ctx, guid) do
    case get_in(ctx.z.player_info, [guid, :auras]) do
      %{} = auras -> Enum.any?(auras, fn {_id, aura} -> Map.get(aura, :spell4_id) == @lethargic end)
      _ -> false
    end
  end

  defp in_bubble?(%{bubble: %{centre: centre}}, %{position: position}), do: Context.distance(centre, position) <= @bubble_radius
  defp in_bubble?(_s, _p), do: false

  # -- helpers -------------------------------------------------------------------------

  # The unit a result aimed `spell` at (a view), or nil.
  defp aimed(result, spell, ctx) do
    target = result |> BossKit.actions_of() |> Enum.find_value(fn {:cast, _, ^spell, t} -> t; _ -> nil end)
    guid = if is_list(target), do: List.first(target), else: target
    # (an ability aimed at his `target` carries `:target`: the player he is fighting, or a pet, a Tier 8 Geist)
    guid = if guid == :target, do: (Context.owner(ctx) || %{})[:target], else: guid
    if is_integer(guid), do: Context.unit(ctx, guid)
  end

  # What to take away when the fight ends: the Vein, the barriers, the zones and the slow.
  defp gone(ctx) do
    {actions, _} = BossKit.clear_zones(state(ctx))

    [
      {:despawn, {:spawned, :vein}},
      {:despawn, {:spawned, :barrier}},
      {:despawn, {:spawned, :isolation}},
      {:remove_aura, :players, @lethargic},
      {:cancel_timer, :euthanize},
      {:cancel_timer, :sweep}
      | actions
    ]
  end

  defp reset(s), do: %{s | zones: %{}, bubble: nil, seen: %{}}
end
