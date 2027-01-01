defmodule BezgelorWorld.Spell.DistractionTest do
  @moduledoc """
  The Scientist's Holographic Distraction (Spell4Base 46819) with the client's tables. Its tiers have a Fluff row and
  nothing else, so the cast ended with no hologram and no creature noticed any less. The time and the reach are those
  of the aura 47891 (30 s; 5, 10 and 15 m), the debuff is 69674 and the units are 61413 and 61414.
  """
  use BezgelorDb.DataCase
  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, Distraction, PlayerProperties}
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Summons}

  @tiers [{69_724, 5.0}, {69_725, 10.0}, {69_726, 15.0}]
  @debuff 69_674
  @projector 61_413
  @hologram 61_414
  @point {112.0, 0.0, 100.0}

  defp scientist do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.25, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 34,
      health: 3000,
      max_health: 3000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(4, 34),
      alive?: true,
      class: 4,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: [],
      world_id: 426,
      world_zone_id: 35
    }
  end

  test "each tier puts the projector and the hologram at the point for 30 s, the hologram with its tier's reach" do
    for {spell4_id, reach} <- @tiers do
      {:ok, spell4} = Store.get(:spells, spell4_id)
      assert [projector, hologram] = Distraction.actions(scientist(), spell4, %{ground_position: @point})

      assert {:summon_creature, 0x2000_0001, %{creature_id: @projector, position: @point, duration_ms: 30_000} = summon} = projector
      refute Map.has_key?(summon, :distracts)
      assert {:summon_creature, 0x2000_0001, %{creature_id: @hologram, distracts: ^reach, duration_ms: 30_000}} = hologram
    end
  end

  test "another spell, or a cast with no point, puts nothing" do
    {:ok, spell4} = Store.get(:spells, 69_724)
    assert Distraction.actions(scientist(), spell4, %{ground_position: nil}) == []
    {:ok, campfire} = Store.get(:spells, 32_759)
    assert Distraction.actions(scientist(), campfire, %{ground_position: @point}) == []
  end

  test "a cast brings them at its execution, not before" do
    request = %{spell4_id: 69_724, client_cast_id: 7, ground_position: @point}
    {_caster, actions} = Caster.cast(Caster.new(), request, scientist(), 1_000)
    assert Enum.any?(actions, &match?({:schedule, _, _}, &1))
    refute Enum.any?(actions, &match?({:summon_creature, _, _}, &1))
  end

  test "the share of the range: whole without the debuff, the least of several with it" do
    assert Distraction.awareness(nil) == 1.0
    assert Distraction.awareness(%{1 => %{spell4_id: 5}}) == 1.0
    assert Distraction.awareness(%{1 => %{awareness: 0.5}, 2 => %{spell4_id: 5}}) == 0.5
  end

  describe "in a zone" do
    @describetag timeout: 60_000
    @at {1000.0, 10.0, 1000.0}

    # Who the creature would start a fight with: a player `d` m from it, of its level.
    defp noticed(creature, d) do
      {x, y, z} = position = creature.entity.position

      player = %{
        position: {x + d, y, z},
        hit_radius: 1.0,
        faction: 166,
        level: 3,
        alive?: true,
        stealthed?: false,
        connection: nil,
        world_id: nil
      }

      CreatureCombat.aggro_target(creature, %{10 => player}, position)
    end

    defp distracted?(zone, guid),
      do: zone |> creature(guid) |> Map.get(:auras, %{}) |> Enum.any?(fn {_, aura} -> aura.spell4_id == @debuff end)

    test "the foes round the hologram notice at half their range; one farther off does not change" do
      {zone, world_id} = start_zone()
      scientist = enter_player(zone, 1, position: @at, health: 100_000, report: false)
      point = ahead(@at, 0.0, 30.0)
      near = spawn_creature(world_id, ahead(@at, 0.0, 33.0))
      far = spawn_creature(world_id, ahead(@at, 0.0, 50.0))
      friend = spawn_creature(world_id, ahead(@at, 0.0, 31.0), faction: 166)
      assert noticed(creature(zone, near), 9.0) == 10

      BezgelorWorld.Zone.Instance.cast_spell(zone, scientist, %{spell4_id: 69_724, client_cast_id: 1, ground_position: point})

      assert eventually(fn -> distracted?(zone, near) end, 8_000)
      assert noticed(creature(zone, near), 9.0) == nil
      assert noticed(creature(zone, near), 4.0) == 10
      refute distracted?(zone, far)
      refute distracted?(zone, friend)
      assert noticed(creature(zone, far), 9.0) == 10
      # It started no fight.
      assert creature(zone, near).ai.state not in [:combat, :evade]

      summons = Summons.summons(zone_state(zone))
      assert [@projector, @hologram] == summons |> Enum.map(fn {_, s} -> s.creature_id end) |> Enum.sort()

      # The hologram has the Scientist's look.
      {hologram, _} = Enum.find(summons, fn {_, s} -> s.creature_id == @hologram end)
      assert %{mimic: %{race: 1, sex: 0}} = creature(zone, hologram)

      # Under the debuff already: no second cast. In a fight: none at all.
      state = zone_state(zone)
      now = System.monotonic_time(:millisecond)
      assert BezgelorWorld.Zone.Distraction.casts(state, now) == []
      bare = Creatures.update(state.zone_creatures, near, &Map.put(&1, :auras, %{}))
      assert [{^hologram, %{spell4_id: @debuff, target_id: ^near}}] = BezgelorWorld.Zone.Distraction.casts(%{state | zone_creatures: bare}, now)
      fighting = Creatures.enter_combat(bare, near, scientist, now)
      assert BezgelorWorld.Zone.Distraction.casts(%{state | zone_creatures: fighting}, now) == []
    end
  end
end
