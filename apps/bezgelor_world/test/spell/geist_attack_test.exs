defmodule BezgelorWorld.Spell.GeistAttackTest do
  @moduledoc """
  GitHub #2911 (M08): the Geist struck with its model's attack at every tier, and the lifesteal of its fourth
  tier ("that health is transferred to you unmitigated", text 508580) healed nobody.

    * The summons are "Esper - Geist - Summon Pet - Tier N", the attacks "Esper - Pet - Geist - Auto Attack
      #1 - Tier N": the tooltips name the damage rows of those (74583, 133409 ... 133417).
    * From the fifth Spell4 tier (the ability's Tier 4) each strike proxies "Esper - Geist - Tier 5 - Heal"
      (55912 to 55916) at the pet itself, whose area takes one ally within 30 m. The Phantoms of Spectral Swarm
      have the same proxy (55707 to 55711, text "that health is transferred to you").
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.AoeTargets
  alias BezgelorWorld.Zone.{Instance, Pets}

  @origin {1000.0, 10.0, 1000.0}
  # What the zone works out for a level 50 player without gear: a higher health would have no room for a heal.
  @max_health 10_000
  @half 5_000
  @assault_power 35

  # Spell4 tier => the Geist's summon, its attack and the damage row the summon's tooltip names.
  @geist [
    {1, 36_155, 36_174, 74_583},
    {2, 55_888, 55_896, 133_409},
    {3, 55_889, 55_897, 133_410},
    {4, 55_890, 55_898, 133_411},
    {5, 55_891, 55_899, 133_413},
    {6, 55_892, 55_900, 133_414},
    {7, 55_893, 55_901, 133_415},
    {8, 55_894, 55_902, 133_416},
    {9, 55_895, 55_903, 133_417}
  ]
  # The ability's Tier 3 and Tier 4.
  @geist_t3 55_890
  @geist_t4 55_891
  @geist_t4_attack 55_899
  # Spectral Swarm's.
  @swarm_t3 55_668
  @swarm_t4 55_669

  describe "the attack" do
    test "each tier's Geist strikes with its tier's Auto Attack #1, the row its tooltip names" do
      for {tier, summon, attack, row} <- @geist do
        assert {tier, Pets.pet_attack(summon)} == {tier, attack}
        assert Enum.any?(Store.get_spell4_effects(attack), &(&1.id == row and &1.effectType == 8))
      end
    end

    test "the other pets keep theirs" do
      # Spectral Swarm tiers 1 and 9, the Artillerybot, the Figment; a spell that summons nothing.
      assert Enum.map([33_353, 55_681, 42_814, 41_775, 55_912], &Pets.pet_attack/1) ==
               [26_385, 55_690, 34_521, 41_906, nil]
    end
  end

  describe "whose heal it is" do
    test "only a class pet's own heal is its owner's" do
      pet = %{type: :creature, guid: 2, heals_as: %{guid: 1, type: :player}}
      spell = fn id -> elem(Store.get(:spells, id), 1) end

      for id <- [55_912, 55_916, 55_707, 55_711],
          do: assert(AoeTargets.owner_heal?(spell.(id), pet))

      # The strikes, a Phantom's explosion, the Repairbot's shield (`Pets.pet_owner_heal/1` casts that).
      for id <- [55_899, 55_715, 70_622], do: refute(AoeTargets.owner_heal?(spell.(id), pet))
      # A creature that is nobody's pet, and a player.
      refute AoeTargets.owner_heal?(spell.(55_912), %{type: :creature, guid: 2})
      refute AoeTargets.owner_heal?(spell.(55_912), %{type: :player, guid: 2})
    end

    test "it takes the owner within 30 m of the pet, and nobody in the owner's place" do
      {:ok, heal} = Store.get(:spells, 55_912)

      pet =
        %{unit(2, 0.0) | type: :creature}
        |> Map.put(:heals_as, %{guid: 1, type: :player, faction: 166})

      cast = %{spell4: heal, ground_position: pet.position}

      taken = fn owner_at ->
        units = [pet, unit(1, owner_at), unit(3, 2.0)]
        world = %{units_near: fn _point, _radius -> units end}
        cast |> AoeTargets.select(pet, world, fn _, _ -> false end) |> Enum.map(& &1.guid)
      end

      assert taken.(5.0) == [1]
      assert taken.(29.0) == [1]
      assert taken.(33.0) == []
    end
  end

  describe "in a zone" do
    setup do
      {zone, world_id} = start_zone()
      owner = enter_esper(zone, 1, @origin)
      {:ok, zone: zone, world_id: world_id, owner: owner}
    end

    test "a Tier 4 Geist's strike heals its owner, not the ally who stands nearer to it", ctx do
      %{zone: zone, owner: owner} = ctx
      # Beside the foe, so nearer to the Geist than its owner is.
      ally = enter_esper(zone, 2, ahead(@origin, 0.0, 10.0))
      foe = foe(ctx, 12.0, [owner, ally])

      geist = summon(zone, owner, @geist_t4, foe)
      assert creature(zone, geist).pet_attack == @geist_t4_attack
      :ok = Instance.update_creature(zone, geist, &put_in(&1.entity.health, 1_000))
      healed = healed_by_first_strike(zone, owner, foe)
      assert creature(zone, geist).entity.health == 1_000, "the Geist healed itself"

      # 0.12822 x Assault Power (30,000 rating) + 7.3 x level 50: well over the level part alone.
      assert healed > 7.3 * 50, "healed #{healed}"
      assert health(zone, ally) == @half, "the ally was healed"
    end

    test "a Tier 3 Geist strikes and heals nobody", ctx do
      %{zone: zone, owner: owner} = ctx
      foe = foe(ctx, 4.0, [owner])
      summon(zone, owner, @geist_t3, foe)
      eventually(fn -> hurt?(zone, foe) end, 5_000, "the Geist never struck")
      Process.sleep(500)
      assert health(zone, owner) == @half
    end

    test "its strikes count for its owner once, not the four times of their rows", ctx do
      %{zone: zone, owner: owner} = ctx
      assert [%{threatMultiplier: 4.0}] = for(%{id: 74_583} = row <- Store.get_spell4_effects(36_174), do: row)

      for summon <- [36_155, @geist_t4] do
        foe = foe(ctx, 4.0, [owner])
        # The threat a fight opens with: entering combat, now or later, leaves it as it is.
        opening = AI.opening_threat()
        :ok = Instance.update_creature(zone, foe, &put_in(&1.ai.threat_table[owner], opening))
        summon(zone, owner, summon, foe)
        eventually(fn -> hurt?(zone, foe) end, 5_000, "the Geist never struck")
        %{entity: %{health: health, max_health: max}, ai: ai} = creature(zone, foe)
        assert_in_delta ai.threat_table[owner] - opening, max - health, 2
        dismiss(zone, owner)
      end
    end

    test "a Tier 4 Phantom's bite heals its owner, a Tier 3 Phantom's does not", ctx do
      %{zone: zone, owner: owner} = ctx
      foe = foe(ctx, 4.0, [owner])
      summon(zone, owner, @swarm_t3, foe)
      eventually(fn -> hurt?(zone, foe) end, 5_000, "no Phantom bit")
      Process.sleep(500)
      assert health(zone, owner) == @half

      dismiss(zone, owner)
      foe = foe(ctx, 5.0, [owner])
      summon(zone, owner, @swarm_t4, foe)
      assert healed_by_first_strike(zone, owner, foe) > 0
    end
  end

  # -- helpers ------------------------------------------------------------------------------

  # A player as spells see it, `x` m from the origin.
  defp unit(guid, x),
    do: %{
      type: :player,
      guid: guid,
      position: {x, 0.0, 0.0},
      hit_radius: 0.5,
      faction: 166,
      health: @half,
      max_health: @max_health,
      alive?: true
    }

  # A level 50 Esper with 30,000 Assault Power rating.
  defp enter_esper({world, instance} = zone, id, position) do
    guid =
      enter_player(zone, id,
        class: 3,
        level: 50,
        health: @max_health,
        position: position,
        report: false
      )

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state, [:player_info, guid, :properties], &Map.put(&1, @assault_power, 30_000.0))
    end)

    guid
  end

  # It never swings, and it fights `players`, who then have no health regeneration: from half health, only a
  # pet's heal changes theirs.
  defp foe(%{zone: zone, world_id: world_id}, distance, players) do
    foe = spawn_creature(world_id, ahead(@origin, 0.0, distance), health: 50_000_000, level: 50)

    :ok =
      Instance.update_creature(zone, foe, fn c ->
        c
        |> Map.put(:auto_attack, false)
        |> Map.update!(:ai, &Enum.reduce(players, &1, fn p, ai -> AI.add_threat(ai, p, 1) end))
      end)

    eventually(fn -> MapSet.subset?(MapSet.new(players), zone_state(zone).players_in_combat) end)
    for player <- players, do: set_player_health(zone, player, @half)
    foe
  end

  defp summon(zone, owner, spell4_id, foe) do
    Instance.set_target(zone, owner, foe)

    Instance.cast_spell(zone, owner, %{
      spell4_id: spell4_id,
      target_id: owner,
      user_initiated: false
    })

    eventually(fn -> List.first(pets(zone, owner)) end, 3_000, "no pet came")
  end

  defp dismiss({world, instance} = zone, owner) do
    :sys.replace_state(Instance.via_tuple(world, instance), &Pets.dismiss_all(&1, owner))
    eventually(fn -> pets(zone, owner) == [] end)
  end

  defp pets(zone, owner),
    do: zone_state(zone).player_info[owner] |> Map.get(:pets, %{}) |> Map.keys()

  defp healed_by_first_strike(zone, owner, foe) do
    eventually(fn -> hurt?(zone, foe) end, 8_000, "the pet never struck")

    eventually(
      fn -> health(zone, owner) > @half end,
      1_500,
      "the strike healed its owner nothing"
    )

    health(zone, owner) - @half
  end

  defp hurt?(zone, foe) do
    %{health: health, max_health: max} = creature(zone, foe).entity
    health < max
  end

  defp health(zone, guid), do: player(zone, guid).health
end
