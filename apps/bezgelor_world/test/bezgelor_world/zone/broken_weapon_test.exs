defmodule BezgelorWorld.Zone.BrokenWeaponTest do
  @moduledoc """
  A weapon at 0 durability stops giving its stats in combat (GitHub #2353, a level 30 Medic in
  Wilderrun: "a weapon at zero durability still grants its stats and full ability damage").

  The rules the test holds the zone to:

    * a level 30 Medic's weapon (`BezgelorWorld.ItemProperties`: assault and support rating)
      is part of the player's properties in the zone, both in its player info and in the
      unit the damage formulas read, and it raises the base damage of one of the class's
      damaging abilities;
    * wearing the weapon down to 0 by the hits it lands (40 hits per percent,
      `BezgelorWorld.Durability.Wear`) takes its stats out of both, and the ability's base
      damage drops by the weapon's part of it;
    * a character that enters the zone with the weapon already at 0 never has its stats in
      the first place.

  Damage is compared with `BezgelorWorld.Spell.DamageCalculator.base_damage/3` from the
  player's own unit in the zone against a plain dummy, so the comparison has no variance,
  crit or deflect roll in it.
  """

  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.Durability.Wear
  alias BezgelorWorld.ItemProperties
  alias BezgelorWorld.Spell.{DamageCalculator, PlayerProperties}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, ServiceHooks}

  # A level-35 two-handed weapon (Item2Family 2) whose item stats give assault and support
  # rating (`ItemProperties.properties/1`: 35 => 2923.59, 36 => 974.53).
  @weapon 66_980
  @weapon_slot 16

  # UnitProperty2: AssaultRating, SupportRating.
  @assault_rating 35
  @support_rating 36

  # The reporter's class (Medic) at its level; Spell4Base 16322 is one of its damage
  # abilities (tier 1: Spell4 29874), scaled by assault power and level.
  @class 4
  @level 30
  @ability 16_322

  @dummy %{level: 30, health: 1_000, max_health: 1_000, shield: 0, max_shield: 0, properties: %{}}

  setup do
    world_id = 970_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    {:ok, zone: {world_id, 1}, via: pid}
  end

  defp character(weapon_durability) do
    {_account, character} =
      account_with_character(%{class: @class, level: @level, race: 1, faction_id: 167})

    wear(character, weapon_durability)
    character
  end

  # The character wears the weapon at `durability` percent (100 when not given).
  defp wear(character, durability) do
    %InventoryItem{}
    |> InventoryItem.changeset(%{
      character_id: character.id,
      item_id: @weapon,
      container_type: :equipped,
      bag_index: 0,
      slot: @weapon_slot,
      quantity: 1,
      max_stack: 1,
      durability: durability,
      max_durability: 100
    })
    |> Repo.insert!()
  end

  # A connection reporting every packet the zone sends as `{:sent, opcode, payload}`.
  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, payload}} -> send(test, {:sent, opcode, payload})
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  # The character enters the zone; returns its guid.
  defp enter(zone, character) do
    guid = EntityId.player(character.id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: "Broken",
      level: character.level,
      position: {1000.0, 10.0, 1000.0},
      rotation: {0.0, 0.0, 0.0},
      health: 1_000,
      max_health: 1_000
    }

    :ok = Instance.enter(zone, player, character, connection())
    guid
  end

  defp state(via), do: :sys.get_state(via)

  # The properties the zone keeps for the player (its character sheet) ...
  defp info_properties(via, guid), do: state(via).player_info[guid].properties

  # ... and those of the unit its spells and damage formulas read (`Spell.Unit.from_player`,
  # with the auras' modifiers).
  defp unit(via, guid), do: Instance.spell_world(state(via)).unit.(guid)

  # The base damage of the Medic's damaging ability, from the player's own unit against a
  # plain dummy (no variance, no crit, no deflect).
  defp base_damage(via, guid) do
    effect = damage_effect()
    DamageCalculator.base_damage(unit(via, guid), @dummy, effect)
  end

  # The tier-1 Spell4 effects of a Spell4Base.
  defp ability_effects(base) do
    {:ok, %{id: spell4}} = BezgelorData.Store.get_spell4_for_tier(base, 1)
    BezgelorData.Store.get_spell4_effects(spell4)
  end

  # The ability's damaging effect row (SpellEffectType Damage): Spell4 29874's effect 69127,
  # scaled by assault power (parameter type 12) and level (10).
  defp damage_effect, do: Enum.find(ability_effects(@ability), &(Map.get(&1, :effectType) == 8))

  defp weapon_properties, do: ItemProperties.properties(@weapon)

  defp base_properties, do: PlayerProperties.base(@class, @level)

  test "a weapon worn down to 0 in combat stops giving its stats and its damage", %{
    zone: zone,
    via: via
  } do
    character = character(1)
    guid = enter(zone, character)

    # (a) before: the weapon's assault and support rating are part of what the zone has.
    props = info_properties(via, guid)

    assert_in_delta props[@assault_rating],
                    base_properties()[@assault_rating] + weapon_properties()[@assault_rating],
                    0.01

    assert_in_delta props[@support_rating],
                    base_properties()[@support_rating] + weapon_properties()[@support_rating],
                    0.01

    assert_in_delta unit(via, guid).properties[@assault_rating], props[@assault_rating], 0.01

    # (The character sheet the client is sent had them too, on entry.)
    assert sent_rating(base_properties()[@assault_rating] + weapon_properties()[@assault_rating])
    damage_before = base_damage(via, guid)
    assert damage_before > bare_damage()

    # (b) hits it lands wear it: 40 hits per percent (Durability.Wear), from 1% to 0.
    hits = Wear.hits_per_percent()

    :sys.replace_state(via, fn state ->
      Enum.reduce(1..hits, state, fn _, state -> ServiceHooks.dealt_hit(state, guid) end)
    end)

    # (c) and its stats are gone from both, in the zone's properties and in the unit the
    # damage formulas read.
    wait_until(
      fn -> info_properties(via, guid)[@assault_rating] == base_properties()[@assault_rating] end,
      5_000
    )

    props = info_properties(via, guid)
    assert_in_delta props[@assault_rating], base_properties()[@assault_rating], 0.01
    assert_in_delta props[@support_rating], base_properties()[@support_rating], 0.01

    unit_props = unit(via, guid).properties
    assert_in_delta unit_props[@assault_rating], base_properties()[@assault_rating], 0.01
    assert_in_delta unit_props[@support_rating], base_properties()[@support_rating], 0.01

    # (And the client is told: the character sheet it is sent drops the weapon's rating.)
    assert sent_rating(base_properties()[@assault_rating])

    assert base_damage(via, guid) == bare_damage()
    assert base_damage(via, guid) < damage_before
    assert stored_durability(character) == 0
  end

  test "a character that enters with the weapon already at 0 gets no stats from it", %{
    zone: zone,
    via: via
  } do
    guid = enter(zone, character(0))

    props = info_properties(via, guid)
    assert_in_delta props[@assault_rating], base_properties()[@assault_rating], 0.01
    assert_in_delta props[@support_rating], base_properties()[@support_rating], 0.01

    assert_in_delta unit(via, guid).properties[@assault_rating],
                    base_properties()[@assault_rating],
                    0.01

    assert base_damage(via, guid) == bare_damage()
  end

  # The same ability's base damage with no equipment at all: the value a broken weapon
  # has to leave the player at.
  defp bare_damage do
    effect = damage_effect()

    bare = %{
      guid: 1,
      type: :player,
      entity_type: 20,
      level: @level,
      health: 1_000,
      max_health: 1_000,
      shield: 0,
      max_shield: 0,
      properties: base_properties()
    }

    DamageCalculator.base_damage(bare, @dummy, effect)
  end

  # ServerEntityPropertiesUpdate: unit id (32), count (8), then per property its id (8),
  # base value and value (two float32s); all byte aligned.
  defp decode_properties(<<_unit::little-32, count::8, rest::binary>>) do
    entries =
      for <<id::8, _base::little-float-32, value::little-float-32 <- rest>>, do: {id, value}

    entries
    |> Enum.take(count)
    |> Map.new()
  end

  # Did a ServerEntityPropertiesUpdate carrying assault rating `value` (a float32 on the wire)
  # arrive within `timeout`? The earlier updates on the way are skipped.
  defp sent_rating(value, timeout \\ 3_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    await_rating(value, deadline)
  end

  defp await_rating(value, deadline) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {:sent, :server_entity_properties_update, payload} ->
        case decode_properties(payload) do
          %{@assault_rating => sent} when is_float(sent) ->
            if BezgelorWorld.Durability.f32(value) == sent,
              do: true,
              else: await_rating(value, deadline)

          _ ->
            await_rating(value, deadline)
        end

      {:sent, _, _} ->
        await_rating(value, deadline)
    after
      left -> false
    end
  end

  defp stored_durability(character) do
    character.id
    |> BezgelorDb.Inventory.get_items(:equipped)
    |> Enum.find(&(&1.item_id == @weapon))
    |> Map.fetch!(:durability)
  end
end
