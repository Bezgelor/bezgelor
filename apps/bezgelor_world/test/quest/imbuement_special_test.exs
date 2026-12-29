defmodule BezgelorWorld.Quest.ImbuementSpecialTest do
  @moduledoc """
  The item special an imbuement gives, in the zone: "Volatile Discharge" (82323), the reward of "Malevolent Marbles"
  (9544) on a shield (48446), "When your shields are destroyed, deal ... damage to enemies" (text 702684).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Spell.{Auras, DamageCalculator, Prerequisite}

  @shield %{item_id: 48_446, slot: 15, imbuement_progress: 1}
  @discharge 82_323
  # "Rune Special - Shield - DPS - Supercharged - Damage - Tier 1", cast by the passive 82314.
  @supercharged 82_315
  # "... Healer - Protective Discharge", cast by the passive 82325.
  @protective 82_326
  @capacity 100

  setup do
    {world, instance} = zone = start_zone()
    guid = enter(zone, connection(), character: [class: 4, level: 50, faction_id: 166, equipped: []])
    {:ok, zone: zone, guid: guid, via: Instance.via_tuple(world, instance)}
  end

  test "the hit that empties the shield sets it off, one that leaves some does not", %{zone: zone, guid: guid, via: via} do
    wear(via, guid, [@shield])
    Instance.refresh_equipment(zone, guid)
    assert eventually(fn -> special(via, guid) != nil end, 3_000)

    # A known shield, and no regeneration during the test.
    :sys.replace_state(via, fn state ->
      state
      |> put_in([:player_info, guid, :properties, 41], @capacity / 1)
      |> put_in([:player_info, guid, :properties, 178], 60_000.0)
      |> put_in([:player_info, guid, :shield], @capacity)
      |> put_in([:player_info, guid, :shield_hit_at], now())
    end)

    # A foe beside the wearer and one out of the 10 m of the discharge.
    near = discharge_target(zone, {4.0, 0.0, 4.0})
    far = discharge_target(zone, {30.0, 0.0, 0.0})
    whole = health(via, near)

    strike(zone, via, guid, @capacity - 1)
    assert info(via, guid).shield == 1
    assert Auras.proc_ready?(special(via, guid), now())
    assert health(via, near) == whole

    strike(zone, via, guid, 1)
    assert info(via, guid).shield == 0
    refute Auras.proc_ready?(special(via, guid), now())

    # What it is for: "deal ... damage to enemies within 10m".
    assert eventually(fn -> health(via, near) < whole end, 3_000), "the discharge hurt nobody"
    assert health(via, far) == whole
  end

  test "an imbuement done while its wearer lies dead gives its special at the wake", %{zone: zone, guid: guid, via: via} do
    {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
    wear(via, guid, [@shield])
    Instance.refresh_equipment(zone, guid)
    assert special(via, guid) == nil

    # Still counted as in combat: the wake gives it all the same.
    :sys.replace_state(via, &%{&1 | players_in_combat: MapSet.put(&1.players_in_combat, guid)})
    {:ok, :revived} = Instance.death_admin(zone, guid, :revive)
    assert eventually(fn -> special(via, guid) != nil end, 3_000)
    assert info(via, guid).set_spells == [@discharge]
  end

  test "Supercharged asks for a full shield and costs its wearer some of it", %{zone: zone, guid: guid, via: via} do
    # Its condition (9098): ShieldCapacity at 100 %.
    assert Prerequisite.met?(9_098, %{shield: @capacity, max_shield: @capacity})
    refute Prerequisite.met?(9_098, %{shield: @capacity - 1, max_shield: @capacity})

    shield = 1_000_000

    :sys.replace_state(via, fn state ->
      state
      |> put_in([:player_info, guid, :properties, 41], shield / 1)
      |> put_in([:player_info, guid, :properties, 178], 60_000.0)
      |> put_in([:player_info, guid, :shield], shield)
      |> put_in([:player_info, guid, :shield_hit_at], now())
    end)

    {:ok, creature} = Instance.spawn_creature(zone, 1, {10.0, 0.0, 10.0})
    unit = Instance.spell_world(:sys.get_state(via)).unit.(guid)
    row = Enum.find(BezgelorData.Store.get_spell4_effects(@supercharged), &(&1.effectType == 138))
    cost = DamageCalculator.base_damage(unit, unit, row)
    assert cost > 0

    Instance.cast_spell(zone, guid, %{spell4_id: @supercharged, target_id: creature, user_initiated: false})
    assert eventually(fn -> info(via, guid).shield < shield end, 3_000)
    assert info(via, guid).shield == shield - cost
  end

  test "Protective Discharge heals the wearer and an ally within 10 m, no one farther off", ctx do
    %{zone: zone, guid: guid, via: via} = ctx
    near = enter(zone, connection(), id: 71_001, position: {4.0, 0.0, 0.0}, character: [class: 4, level: 50, faction_id: 166, equipped: []])
    far = enter(zone, connection(), id: 71_002, position: {30.0, 0.0, 0.0}, character: [class: 4, level: 50, faction_id: 166, equipped: []])
    everyone = [guid, near, far]

    :sys.replace_state(via, fn state ->
      # Compare two ordinary heals. The spell rolls crit independently per recipient.
      healer = state.entities[guid]
      properties = Map.merge(Map.get(healer, :properties) || %{}, %{34 => 0.0, 102 => 0.0})
      state = put_in(state.entities[guid], Map.put(healer, :properties, properties))

      Enum.reduce(everyone, state, fn g, state ->
        update_in(state.entities[g], &%{&1 | health: 100, max_health: 1_000_000, faction: 166})
      end)
    end)

    caster = Instance.spell_world(:sys.get_state(via)).unit.(guid)
    assert DamageCalculator.rating_percent(caster, 34) == 0.0
    Instance.cast_spell(zone, guid, %{spell4_id: @protective, target_id: guid, user_initiated: false})
    assert eventually(fn -> hurt(via, guid) > 200 and hurt(via, near) > 200 end, 3_000), inspect(Enum.map(everyone, &hurt(via, &1)))
    assert_in_delta hurt(via, guid), hurt(via, near), 0.5 * hurt(via, near)
    assert hurt(via, far) < 200
  end

  test "no item special is on its wearer in a PvP instance", %{zone: open, guid: guid, via: via} do
    supercharged = %{@shield | item_id: 40_299}
    wear(via, guid, [supercharged])
    Instance.refresh_equipment(open, guid)
    assert eventually(fn -> info(via, guid)[:set_spells] == [82_314] end, 3_000)

    # Walatiki Temple
    state = :sys.get_state(via)
    assert BezgelorWorld.EquipmentRefresh.sync_set_spells(%{state | zone_id: 797}, guid).player_info[guid].set_spells == []
  end

  # Check the radius with stationary enemies that cannot deflect. A deflect on the
  # far dummy would also hide a discharge that reached beyond its intended range.
  defp discharge_target(zone, position) do
    {:ok, id} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, id, fn creature ->
        properties = Map.merge(Map.get(creature.entity, :properties) || %{}, %{33 => 0.0, 101 => 0.0})
        entity = %{creature.entity | position: position, rotation: {0.0, 0.0, 0.0}}

        # Faction 171 is hostile to the Dominion wearer.
        creature
        |> Map.put(:entity, Map.put(entity, :properties, properties))
        |> Map.put(:ai, BezgelorCore.AI.new(position, wander_enabled: false))
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0})
      end)

    id
  end

  # A settled creature hit that the shield takes `amount` of; the creature is the passive training dummy.
  defp strike(zone, via, guid, amount) do
    {:ok, creature} = Instance.spawn_creature(zone, 1, {10.0, 0.0, 10.0})
    send(GenServer.whereis(via), {:creature_spell_impact, creature, guid, [{:consume_shield, guid, amount}], nil})
  end

  defp wear(via, guid, items), do: :sys.replace_state(via, &put_in(&1.player_info[guid].character.equipped, items))
  defp info(via, guid), do: :sys.get_state(via).player_info[guid]

  defp special(via, guid),
    do: via |> info(guid) |> Map.get(:auras, %{}) |> Map.values() |> Enum.find(&(&1.spell4_id == @discharge))

  defp hurt(via, guid), do: :sys.get_state(via).entities[guid].health
  defp health(via, creature), do: :sys.get_state(via).zone_creatures.creatures[creature].entity.health
  defp now, do: System.monotonic_time(:millisecond)
end
