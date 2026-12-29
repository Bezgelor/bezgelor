defmodule BezgelorWorld.Spell.CreatureCasterRespawnTest do
  @moduledoc """
  A creature's caster (`creature_casters`: its cooldowns, charges and casts) belongs to one life. It is kept
  while the creature is dead, for the casts it had going, and dropped when it respawns: the new life starts
  with none, a late message of the last life's cast does not put one back, and the zone does not keep a
  caster for every creature that ever cast (Alizar has some 14,000 that can fight). A creature casting Dagun
  Packleader's Gnashing Teeth, as in `GmInterruptZoneTest`, and one casting an instant ability with a
  cooldown, both picked from the tables (`instant_ability/0`).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{CreatureAbilities, Store}
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @packleader 24_111
  @gnashing_teeth 34_564
  # Spell4Effects effectType 8: Damage
  @damage 8
  # Longer than a kill, a respawn and the new life's first cast take, shorter than the test waits for a cast.
  @cooldowns 4_000..7_000

  setup do
    {zone, world_id} = start_zone()
    player = enter_player(zone, 2, position: @pos, health: 1_000_000, level: 20)
    {:ok, zone: zone, world_id: world_id, player: player}
  end

  test "a respawned creature has no caster from its last life, cooldowns included", ctx do
    guid = casting_creature(ctx)

    # A cooldown of its last life that would outlast its corpse (a long one, or a short respawn).
    until = System.monotonic_time(:millisecond) + 600_000
    put_cooldown(ctx.zone, guid, @gnashing_teeth, until)

    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, guid, ctx.player, 100_000_000)

    assert get_in(casters(ctx), [guid, Access.key(:cooldowns), @gnashing_teeth]) == until,
           "a dead creature keeps its caster for the casts it had going"

    respawn(ctx.zone, guid)

    refute Map.has_key?(casters(ctx), guid), "the respawned creature kept its last life's caster"
  end

  test "a late execute and finish of the last life's cast leave no caster, a cast of the new life does",
       ctx do
    guid = casting_creature(ctx)
    [old_cast] = Map.keys(casters(ctx)[guid].pending)

    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, guid, ctx.player, 100_000_000)
    respawn(ctx.zone, guid)

    send(zone_pid(ctx.zone), {:creature_spell_execute, guid, old_cast})
    send(zone_pid(ctx.zone), {:creature_spell_finish, guid, old_cast})

    refute Map.has_key?(casters(ctx), guid),
           "a late execute or finish of the last life's cast put a caster back"

    Instance.creature_enter_combat(ctx.zone, guid, ctx.player)

    eventually(
      fn -> match?(%{pending: p} when map_size(p) > 0, casters(ctx)[guid]) end,
      8_000,
      "the respawned creature never cast"
    )

    refute old_cast in Map.keys(casters(ctx)[guid].pending)
  end

  test "the new life casts a spell with a cooldown at once, on a cooldown of its own", ctx do
    %{creature: creature_id, spell: spell, cooldown: cooldown} = picked = instant_ability()

    # No deflect or glance, so a cast that lands always hurts (as in `SightAtImpactTest`).
    :ok =
      Instance.update_entity(ctx.zone, ctx.player, fn entity ->
        Map.put(entity, :properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})
      end)

    guid =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0),
        creature_id: creature_id,
        health: 5_000_000,
        level: 3
      )

    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :attack_override, spell))
    Instance.creature_enter_combat(ctx.zone, guid, ctx.player)

    # Its last life casts it: the cooldown runs to `old_until`.
    old_until =
      eventually(
        fn -> get_in(casters(ctx), [guid, Access.key(:cooldowns), spell]) end,
        8_000,
        "the creature never cast: #{inspect(picked)}"
      )

    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, guid, ctx.player, 100_000_000)
    respawn(ctx.zone, guid)
    set_player_health(ctx.zone, ctx.player, 1_000_000)
    Instance.creature_enter_combat(ctx.zone, guid, ctx.player)

    # The new life casts it while the last life's cooldown would still run, and its own cooldown starts
    # from that cast (a creature that kept its caster waits for `old_until` first).
    new_until =
      eventually(
        fn ->
          case get_in(casters(ctx), [guid, Access.key(:cooldowns), spell]) do
            until when is_integer(until) and until > old_until -> until
            _ -> nil
          end
        end,
        8_000,
        "the respawned creature never cast: #{inspect(picked)}"
      )

    assert new_until - cooldown < old_until,
           "the new life's cast waited for the last life's cooldown " <>
             "(#{new_until - cooldown - old_until} ms after it): #{inspect(picked)}"

    # And it lands on the player.
    eventually(
      fn -> player(ctx.zone, ctx.player).health < 1_000_000 end,
      5_000,
      "the new life's cast never hit: #{inspect(picked)}"
    )
  end

  # A creature and an ability it was seen casting in retail captures (creature_abilities.json) whose client rows
  # (Spell4, Spell4Effects, Spell4Telegraph) make it instant and damaging, with a cooldown in `@cooldowns` and one
  # telegraph (several can leave out the target straight ahead): the first by id. The cooldown is the Spell4 row's.
  defp instant_ability do
    found =
      for {creature, {source, spells}} <- Enum.sort(CreatureAbilities.index()),
          source in [:ours, :both],
          {:ok, _} <- [BezgelorData.get_creature(creature)],
          spell <- Enum.sort(spells),
          {:ok, %{cooldown: cooldown, cast_time: 0}} when cooldown in @cooldowns <- [
            BezgelorData.get_spell(spell)
          ],
          Enum.any?(Store.get_spell4_effects(spell), &(&1[:effectType] == @damage)),
          match?([_], Store.get_spell4_telegraphs(spell)),
          do: %{creature: creature, spell: spell, cooldown: cooldown}

    List.first(found) ||
      flunk(
        "these client tables have no captured creature ability that is instant, does damage, has one " <>
          "telegraph and a cooldown of #{inspect(@cooldowns)} ms: is the extraction complete?"
      )
  end

  # A Packleader in its Gnashing Teeth channel at the player.
  defp casting_creature(ctx) do
    assert {:ok, _} = BezgelorData.get_spell(@gnashing_teeth),
           "Spell4 #{@gnashing_teeth} (Gnashing Teeth) is not in these client tables"

    guid =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0),
        creature_id: @packleader,
        health: 5_000_000,
        level: 3
      )

    :ok =
      Instance.update_creature(ctx.zone, guid, &Map.put(&1, :attack_override, @gnashing_teeth))

    Instance.creature_enter_combat(ctx.zone, guid, ctx.player)

    eventually(
      fn -> match?(%{pending: p} when map_size(p) > 0, casters(ctx)[guid]) end,
      8_000,
      "never started its cast"
    )

    guid
  end

  defp put_cooldown(zone, guid, spell, until) do
    :sys.replace_state(zone_pid(zone), fn state ->
      update_in(state.creature_casters[guid].cooldowns, &Map.put(&1, spell, until))
    end)
  end

  defp respawn(zone, guid) do
    send(zone_pid(zone), {:respawn_creature, guid})
    eventually(fn -> creature(zone, guid).ai.state == :idle end, 3_000, "never respawned")
  end

  defp casters(ctx), do: zone_state(ctx.zone).creature_casters

  defp zone_pid({world_id, instance}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance))
end
