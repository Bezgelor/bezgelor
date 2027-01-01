defmodule BezgelorWorld.Spell.DotTicksTest do
  @moduledoc """
  Damage-over-time abilities tick for the whole duration the client's tables give them
  (GitHub #1000, player reports 565, 781, 896 and 991).

  The rows of each ability's first tier (a game Tier 4 is tier index 5 in the client's
  AbilityTiers, the row carrying the 5-point milestone cost):

    * Warrior Atomic Surge, Spell4Base 18578, Spell4 32351 (the report's cast list names
      Rampage 37968). Its Proxy row 84060 casts the DoT 38514 at every foe in its 12 m
      circle, and 38514's row 82888 is Damage (technology) with a 1000 ms tickTime and a
      4000 ms duration: four ticks.
    * Engineer Unsteady Miasma, Spell4Base 25680, Spell4 41484. Its Proxy row 93216 casts
      the field spell 41491 (3 s), whose row 229624 is Damage (technology) every 1000 ms,
      flag 0x2, no durationTime: three ticks.
    * Esper Telekinetic Storm, Spell4Base 19024, Spell4 32814 (the report tags Telekinetic
      Strike 19102). Its Proxy row 98848 casts the Hit 43248 on the caster; the Hit's Proxy
      rows pick the storm by the Psi Points spent (emmValue 0 to 4), the first being 32828
      (7 s), whose row 62036 is Damage (magic) every 1000 ms, flag 0x2, no durationTime:
      seven ticks.
    * Esper Pyrokinetic Flame, Spell4Base 22282, Spell4 36821. Its Proxy row 171794 casts
      the field spell 43973 (6 s) at the foes, and 43973 has a Damage row 100978 (magic,
      1000 ms, flag 0x2, no durationTime: seven ticks, the first as it lands) and a Heal Proxy row 171809 (950 ms)
      casting 36822, which proxies the Heal 71014: the allies in its 10 m circle are healed
      every tick. Its game Tier 4 (tier index 5, Spell4 61122) proxies 61146, whose Damage
      row 148611 is the same 1 s DoT with the T4 amounts and whose row 213177 casts the Proc
      80480 at the foe: trigger 16 (the holder took damage), every 500 ms, ten times, while
      its 1 s buff (spell 80479's row 221102) lasts, and its spell 80479 is the 4 s Empower (UnitPropertyModifier
      35 and 36) that every party member damaging the foe receives.

  Every one of those Damage rows lands as a damage-over-time aura and ticks for the spell's
  whole duration: `Spell.Caster.bound_periodic_damage/2` bounds an until-removed row by its
  spell's duration (Spell.AuraEffects.bounded/2), and Zone.Instance runs the auras' ticks.

  The four reports predate that rule: the periodic Damage and Transference rows of a spell with
  a duration are bounded when the field cast runs, so each of these abilities ticks for its
  whole duration on main, and every count below passes there unchanged. The tests are kept as
  the guard for it; no spell or aura code was changed for them. Each player is the class's own
  (Warrior 1, Engineer 2, Esper 3) at level 20, above the 6 to 9 the four abilities need, and
  casts at an ordinary hostile creature that cannot hit back.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}

  @atomic_surge 32_351
  @atomic_surge_dot 38_514
  @unsteady_miasma 41_484
  @unsteady_miasma_field 41_491
  @telekinetic_storm 32_814
  @telekinetic_storm_fields [32_828, 32_831, 32_832, 32_833, 32_834]
  @pyrokinetic_flame 36_821
  @pyrokinetic_flame_damage 43_973
  @pyrokinetic_flame_t4 61_122
  @pyrokinetic_flame_t4_damage 61_146
  @pyrokinetic_flame_empower 80_479

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  # A player of `class` at @pos with every vital full enough to cast, and a hostile creature
  # 4 m ahead with far more health than a duration of ticks takes. The creature is disarmed, so
  # only the spells under test change the player's health.
  defp fight(ctx, id, class) do
    player = enter_player(ctx.zone, id, position: @pos, class: class, level: 20)
    mob = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0), health: 1_000_000, level: 20)
    :ok = Instance.update_creature(ctx.zone, mob, &Map.put(&1, :auto_attack, false))
    for vital <- 0..30, do: Instance.change_vital(ctx.zone, player, vital, 1_000)
    {player, mob}
  end

  # Cast `spell4` at the creature; at `:ground` the point 4 m ahead when given.
  defp cast_spell(ctx, player, spell4, mob, opts \\ []) do
    request = %{spell4_id: spell4, target_id: mob, client_cast_id: 1}

    request =
      case Keyword.get(opts, :ground) do
        nil -> request
        point -> Map.put(request, :ground_position, point)
      end

    Instance.cast_spell(ctx.zone, player, request)
  end

  defp creature_health(ctx, mob), do: creature(ctx.zone, mob).entity.health
  defp player_health(ctx, player), do: player(ctx.zone, player).health
  defp now_ms, do: System.monotonic_time(:millisecond)

  # The creature's health each time it changed (oldest first), once it changed `ticks` times. A field hits as it lands,
  # maybe before the first look here: its test gives the health `from` before the cast.
  defp damage_ticks(ctx, mob, ticks, from \\ nil) do
    collect(now_ms() + ticks * 1_000 + 3_000, [from || creature_health(ctx, mob)], fn seen ->
      seen = Enum.dedup(seen ++ [creature_health(ctx, mob)])

      if length(seen) > ticks,
        do: {:done, seen},
        else: {:wait, seen}
    end)
    |> tap(fn seen ->
      assert length(seen) == ticks + 1,
             "the damage over time ticked #{length(seen) - 1} times, not #{ticks}: #{inspect(seen)}"
    end)
  end

  defp collect(deadline, acc, fun, interval \\ 50) do
    case fun.(acc) do
      {:done, result} ->
        result

      {:wait, acc} ->
        if now_ms() > deadline,
          do: flunk("gave up waiting: #{inspect(acc)}"),
          else: Process.sleep(interval) && collect(deadline, acc, fun, interval)
    end
  end

  # No further tick after the last the data allows: the aura has run its duration out.
  defp no_more_ticks(ctx, mob, healths, ms \\ 1_500) do
    Process.sleep(ms)

    assert creature_health(ctx, mob) == List.last(healths),
           "the damage over time ticked past its duration"
  end

  # The creature's damage-over-time auras, as `{spell4_id, tick_ms}`.
  defp dot_auras(ctx, mob) do
    ctx.zone
    |> creature(mob)
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.filter(&match?(%{periodic: %{effect: %{effectType: 8}}}, &1))
    |> Enum.map(&{&1.spell4_id, &1.periodic.tick_ms})
  end

  # Wait for a damage-over-time aura of one of `spells` on the creature.
  defp wait_dot(ctx, mob, spells) do
    eventually(
      fn ->
        case Enum.filter(dot_auras(ctx, mob), fn {spell4, _} -> spell4 in spells end) do
          [] -> nil
          auras -> auras
        end
      end,
      3_000,
      "no damage-over-time aura of #{inspect(spells)} on the creature"
    )
  end

  # The player's auras of `spell4`.
  defp player_auras(ctx, player, spell4) do
    ctx.zone
    |> zone_state()
    |> Map.get(:player_info)
    |> Map.get(player, %{})
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.filter(&(&1.spell4_id == spell4))
  end

  test "Atomic Surge damages every second for its 4 s", ctx do
    {player, mob} = fight(ctx, 1, 1)
    before = creature_health(ctx, mob)
    cast_spell(ctx, player, @atomic_surge, mob)

    # The burn is on the foe with the ability's own hit, and ticks a second later for the first time.
    assert [{@atomic_surge_dot, 1_000}] = wait_dot(ctx, mob, [@atomic_surge_dot])
    eventually(fn -> creature_health(ctx, mob) < before end, 900, "Atomic Surge itself did not hit")
    healths = damage_ticks(ctx, mob, 4)
    assert healths == Enum.sort(healths, :desc)
    no_more_ticks(ctx, mob, healths)
    assert_consistent(ctx.zone)
  end

  test "Unsteady Miasma damages every second for its 3 s", ctx do
    {player, mob} = fight(ctx, 2, 2)
    cast_spell(ctx, player, @unsteady_miasma, mob, ground: ahead(@pos, 0.0, 4.0))

    assert [{@unsteady_miasma_field, 1_000}] = wait_dot(ctx, mob, [@unsteady_miasma_field])
    healths = damage_ticks(ctx, mob, 3, 1_000_000)
    assert healths == Enum.sort(healths, :desc)
    no_more_ticks(ctx, mob, healths)
    assert_consistent(ctx.zone)
  end

  test "Telekinetic Storm damages every second for its 7 s", ctx do
    {player, mob} = fight(ctx, 3, 3)
    cast_spell(ctx, player, @telekinetic_storm, mob)

    assert [{storm, 1_000}] = wait_dot(ctx, mob, @telekinetic_storm_fields)
    assert storm in @telekinetic_storm_fields
    healths = damage_ticks(ctx, mob, 7)
    assert healths == Enum.sort(healths, :desc)
    no_more_ticks(ctx, mob, healths)
    assert_consistent(ctx.zone)
  end

  test "Pyrokinetic Flame damages and heals every second for its 6 s", ctx do
    {player, mob} = fight(ctx, 4, 3)
    # An ally stands in the field: its Heal (36822, then 71014) is cast at the allies in the
    # 10 m circle, and never at the caster itself (its rows aim at the field's targets).
    ally = enter_player(ctx.zone, 5, position: ahead(@pos, 0.0, 5.0), class: 1, level: 20)
    for vital <- 0..30, do: Instance.change_vital(ctx.zone, ally, vital, 1_000)
    set_player_health(ctx.zone, ally, div(player(ctx.zone, ally).max_health, 2))
    before = {creature_health(ctx, mob), player_health(ctx, ally)}
    cast_spell(ctx, player, @pyrokinetic_flame, mob, ground: ahead(@pos, 0.0, 4.0))

    assert [{@pyrokinetic_flame_damage, 1_000}] = wait_dot(ctx, mob, [@pyrokinetic_flame_damage])

    # Seven ticks of the damage, the first as the field lands, and, every 950 ms from the same
    # moment, a heal on the ally (each far larger than its own health regeneration between two
    # samples): seven heals, both watched in one pass so neither is missed.
    {healths, heals} = damage_and_heals(ctx, mob, ally, 7, before)

    assert length(healths) == 8,
           "the field damaged #{length(healths) - 1} times: #{inspect(healths)}"

    assert healths == Enum.sort(healths, :desc)

    assert heals == 7,
           "the Heal Proxy 171809 (950 ms over the 6 s field) healed the ally #{heals} times, not 7"

    no_more_ticks(ctx, mob, healths)
    assert_consistent(ctx.zone)
  end

  # The creature's health samples until they changed `ticks` times and the ally's health
  # samples for one second past the last of them, as a `{healths, heals}` pair (`heals`: the
  # rises of more than 50 health, each heal far larger than the regeneration between samples).
  defp damage_and_heals(ctx, mob, ally, ticks, {health, ally_health}) do
    deadline = now_ms() + ticks * 1_000 + 8_000
    seen = [health]
    healed = [ally_health]

    {seen, healed} =
      collect(
        deadline,
        {seen, healed, nil},
        fn {seen, healed, after_last_tick} ->
          seen = Enum.dedup(seen ++ [creature_health(ctx, mob)])
          healed = Enum.dedup(healed ++ [player_health(ctx, ally)])

          after_last_tick =
            cond do
              after_last_tick -> after_last_tick
              length(seen) > ticks -> now_ms() + 1_000
              true -> nil
            end

          if after_last_tick && now_ms() >= after_last_tick,
            do: {:done, {seen, healed}},
            else: {:wait, {seen, healed, after_last_tick}}
        end,
        10
      )

    {seen, heal_count(healed)}
  end

  defp heal_count(healths) do
    healths |> Enum.chunk_every(2, 1, :discard) |> Enum.count(fn [a, b] -> b - a > 50 end)
  end

  test "Pyrokinetic Flame's Tier 4 damages every second and gives its Empower", ctx do
    {player, mob} = fight(ctx, 5, 3)
    cast_spell(ctx, player, @pyrokinetic_flame_t4, mob, ground: ahead(@pos, 0.0, 4.0))

    assert [{@pyrokinetic_flame_t4_damage, 1_000}] =
             wait_dot(ctx, mob, [@pyrokinetic_flame_t4_damage])

    healths = damage_ticks(ctx, mob, 7, 1_000_000)
    assert healths == Enum.sort(healths, :desc)

    # The T4 Proc 80480 on the foe casts its 4 s Empower on the ally that damages the foe.
    eventually(
      fn -> player_auras(ctx, player, @pyrokinetic_flame_empower) != [] end,
      5_000,
      "the Tier 4 Empower never landed on the caster"
    )

    no_more_ticks(ctx, mob, healths)
    assert_consistent(ctx.zone)
  end
end
