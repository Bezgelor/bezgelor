defmodule BezgelorWorld.Spell.CompanionHealTest do
  @moduledoc """
  The Esper AMP Companion, in a real zone. Its summon 42222 also ticks 87631 on the Esper every
  1.5 s, whose PetCastSpell row has the Companion cast its heal, Companionship 42223. That spell has
  no telegraph, one Heal row for telegraph targets and AoE target constraints 789 (360 degrees, 60 m,
  1 target, MissingMostHealth), and its target mechanic starts the area at its caster: the ally
  missing the most health within 60 m of the Companion is healed, whatever the Esper has targeted.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 60_000

  @summon 42_222
  @position {1000.0, 10.0, 1000.0}
  @health 10_000
  # At level 50 the heal is 10.51 x 50 and more; health regeneration is some 50 a step here.
  @heal 400
  # Two of the Companion's casts (one every 1.5 s) and some room.
  @watch_ms 4_500

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    esper = enter_player(zone, 311, class: 3, level: 50, position: @position, health: @health)
    {:ok, zone: zone, world_id: world_id, esper: esper}
  end

  defp ally(ctx, id, position, health, faction \\ 166) do
    guid =
      enter_player(ctx.zone, id,
        class: 4,
        level: 50,
        position: position,
        health: @health,
        faction: faction
      )

    set_health(ctx, guid, health)
    guid
  end

  # A running match between `teams` (character id => 0 Red, 1 Blue).
  defp start_match(ctx, teams) do
    Instance.pvp(ctx.zone, {
      :setup,
      %{
        match_id: 62,
        map_id: 27,
        world_id: 797,
        teams: teams,
        names: Map.new(teams, fn {id, _team} -> {id, "Fighter#{id}"} end),
        prep_ms: 1_000,
        match_ms: 60_000,
        wave_ms: 30_000
      }
    })

    Instance.pvp(ctx.zone, {:state, :in_progress})
    info = zone_state(ctx.zone).player_info

    for {guid, %{character: %{id: id}} = player} <- info,
        do: assert({guid, player[:pvp_team], player[:pvp_active]} == {guid, teams[id], true})
  end

  defp set_health(ctx, guid, health),
    do: :ok = Instance.update_entity(ctx.zone, guid, &%{&1 | health: health})

  # A hostile creature at half health, the Esper's target.
  defp targeted_foe(ctx) do
    foe = spawn_creature(ctx.world_id, ahead(@position, 0.0, 6.0), health: 1_000_000, level: 50)
    :ok = Instance.update_creature(ctx.zone, foe, &put_in(&1.entity.health, 500_000))
    Instance.set_target(ctx.zone, ctx.esper, foe)
    foe
  end

  defp summon_companion(ctx) do
    Instance.cast_spell(ctx.zone, ctx.esper, %{
      spell4_id: @summon,
      target_id: ctx.esper,
      user_initiated: false
    })

    eventually(fn ->
      map_size(Map.get(zone_state(ctx.zone).player_info[ctx.esper], :pets, %{})) == 1
    end)
  end

  defp health(state, guid) do
    case state.entities[guid] do
      %{health: health} -> health
      nil -> state.zone_creatures.creatures[guid].entity.health
    end
  end

  # The most health each unit gained at once while the Companion cast.
  defp gains(ctx, guids) do
    state = zone_state(ctx.zone)
    start = Map.new(guids, &{&1, {health(state, &1), 0}})
    watch(ctx, start, System.monotonic_time(:millisecond) + @watch_ms)
  end

  defp watch(ctx, seen, deadline) do
    if System.monotonic_time(:millisecond) > deadline do
      Map.new(seen, fn {guid, {_health, gain}} -> {guid, gain} end)
    else
      Process.sleep(20)
      state = zone_state(ctx.zone)

      seen =
        Map.new(seen, fn {guid, {before, gain}} ->
          now = health(state, guid)
          {guid, {now, max(gain, now - before)}}
        end)

      watch(ctx, seen, deadline)
    end
  end

  test "it heals the injured ally while the Esper targets a hostile unit, and not that unit",
       ctx do
    injured = ally(ctx, 312, {1004.0, 10.0, 1000.0}, 1_000)
    foe = targeted_foe(ctx)
    summon_companion(ctx)

    gains = gains(ctx, [injured, foe])
    assert gains[injured] >= @heal, "the injured ally was not healed: #{inspect(gains)}"
    assert gains[foe] == 0, "the hostile unit was healed: #{inspect(gains)}"
  end

  test "it heals the injured ally with nothing targeted", ctx do
    injured = ally(ctx, 312, {1004.0, 10.0, 1000.0}, 1_000)
    summon_companion(ctx)
    assert gains(ctx, [injured])[injured] >= @heal
  end

  test "it takes the ally missing the most health, not the nearest nor the Esper's target", ctx do
    near = ally(ctx, 312, {1002.0, 10.0, 1000.0}, 8_000)
    worst = ally(ctx, 313, {1020.0, 10.0, 1000.0}, 1_000)
    Instance.set_target(ctx.zone, ctx.esper, near)
    summon_companion(ctx)

    gains = gains(ctx, [near, worst])
    assert gains[worst] >= @heal, "the worst injured ally was not healed: #{inspect(gains)}"
    assert gains[near] < @heal, "a second ally was healed: #{inspect(gains)}"
  end

  test "it heals the Esper when the Esper is missing the most health", ctx do
    healthy = ally(ctx, 312, {1004.0, 10.0, 1000.0}, @health)
    set_health(ctx, ctx.esper, 1_000)
    summon_companion(ctx)

    gains = gains(ctx, [ctx.esper, healthy])
    assert gains[ctx.esper] >= @heal
    assert gains[healthy] == 0
  end

  # The Companion heals whom its Esper could heal (`SupportEffects.healable?/2`), not whom a creature of
  # its own faction could.
  test "it heals an injured ally of the other faction", ctx do
    injured = ally(ctx, 312, {1004.0, 10.0, 1000.0}, 1_000, 167)
    foe = targeted_foe(ctx)
    summon_companion(ctx)

    gains = gains(ctx, [injured, foe])
    assert gains[injured] >= @heal, "the other faction's ally was not healed: #{inspect(gains)}"
    assert gains[foe] == 0, "the hostile unit was healed: #{inspect(gains)}"
  end

  test "in a match it heals the injured teammate, not a more injured opponent", ctx do
    teammate = ally(ctx, 312, {1004.0, 10.0, 1000.0}, 3_000, 167)
    opponent = ally(ctx, 313, {1002.0, 10.0, 1000.0}, 1_000)
    start_match(ctx, %{311 => 0, 312 => 0, 313 => 1})
    summon_companion(ctx)

    gains = gains(ctx, [teammate, opponent])
    assert gains[teammate] >= @heal, "the teammate was not healed: #{inspect(gains)}"
    assert gains[opponent] < @heal, "the opponent was healed: #{inspect(gains)}"
  end

  test "in a match it heals its Esper, not a more injured opponent", ctx do
    opponent = ally(ctx, 313, {1002.0, 10.0, 1000.0}, 1_000)
    set_health(ctx, ctx.esper, 3_000)
    start_match(ctx, %{311 => 0, 313 => 1})
    summon_companion(ctx)

    gains = gains(ctx, [ctx.esper, opponent])
    assert gains[ctx.esper] >= @heal, "the Esper was not healed: #{inspect(gains)}"
    assert gains[opponent] < @heal, "the opponent was healed: #{inspect(gains)}"
  end

  test "an injured ally beyond 60 m is not healed", ctx do
    far = ally(ctx, 312, {1080.0, 10.0, 1000.0}, 1_000)
    summon_companion(ctx)
    assert gains(ctx, [far])[far] < @heal
  end

  test "without the Companion the injured ally only regenerates", ctx do
    injured = ally(ctx, 312, {1004.0, 10.0, 1000.0}, 1_000)
    targeted_foe(ctx)
    assert gains(ctx, [injured])[injured] < @heal
  end
end
