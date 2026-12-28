defmodule BezgelorWorld.Zone.LightSearchEqualityTest do
  @moduledoc """
  The pet's and the trap's searches answer as they did over whole spell units: `Unit.target_fields/1` is the
  whole unit's fields (and gives the same answer to `Caster.damageable?/2`), and `Instance.trap_foe/5` finds
  the unit the search over `units_near` found.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Spell.{Caster, FieldUnit, Prerequisite, Unit}
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}

  @owner 0x2000_0001

  setup_all do
    {_count, cs} = Creatures.load_spawns(Creatures.new(51))
    {:ok, world51: cs}
  end

  defp owners,
    do: for(faction <- [166, 167], do: %{type: :player, faction: faction, reputation: %{}})

  @tag timeout: 300_000
  test "the target fields are the whole unit's, and as attackable, for every creature of world 51",
       %{world51: cs} do
    answers =
      for {_guid, c} <- cs.creatures,
          c <- [
            c,
            put_in(c.ai.state, :evade),
            put_in(c.entity.health, 0),
            Map.put(c, :script_flags, %{untargetable: true})
          ] do
        whole = Unit.from_creature(c)
        fields = Unit.target_fields(c)
        assert fields == Map.take(whole, Map.keys(fields))

        for owner <- owners() do
          answer = Caster.damageable?(whole, owner)
          assert Caster.damageable?(fields, owner) == answer, "creature #{c.entity.creature_id}"
          answer
        end
      end

    assert answers |> List.flatten() |> Enum.uniq() |> Enum.sort() == [false, true]
  end

  # The state of a running zone with the owner in it, taken out of the process.
  defp zone_state do
    world_id = 966_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    player = %Entity{
      guid: @owner,
      type: :player,
      name: "Tester",
      level: 20,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      health: 900,
      max_health: 900
    }

    character = %BezgelorDb.Schema.Character{
      id: 4613,
      name: "Tester",
      class: 2,
      race: 1,
      level: 20,
      total_xp: 40_000,
      faction_id: 167
    }

    connection = spawn_link(fn -> Process.sleep(:infinity) end)
    :ok = Instance.enter({world_id, 1}, player, character, connection)
    state = :sys.get_state(Instance.via_tuple(world_id, 1))
    InstanceSupervisor.stop_instance(world_id, 1)
    state
  end

  # The search as it was: every unit near, whole, filtered.
  defp foe_over_whole_units(state, owner_unit, position, radius, prerequisite) do
    Instance.spell_world(state).units_near.(position, radius + 2.0)
    |> Enum.filter(fn u ->
      u.guid != @owner and not FieldUnit.field_unit?(u) and
        AI.distance(u.position, position) <= radius + (Map.get(u, :hit_radius) || 1.0) and
        Caster.damageable?(u, owner_unit) and Prerequisite.met?(prerequisite, u)
    end)
    |> Enum.min_by(&AI.distance(&1.position, position), fn -> nil end)
    |> case do
      nil -> nil
      u -> u.guid
    end
  end

  @tag timeout: 300_000
  test "a trap finds the foe it found before, at spots all over world 51", %{world51: cs} do
    state = %{zone_state() | zone_creatures: cs, zone_id: 51}

    owner_unit = %{type: :player, guid: @owner, faction: 167, reputation: %{}}

    answers =
      for {_guid, c} <- cs.creatures |> Enum.sort() |> Enum.take_every(97),
          radius <- [1.0, 5.0, 15.0] do
        {x, y, z} = c.entity.position
        position = {x + 2.0, y, z}
        expected = foe_over_whole_units(state, owner_unit, position, radius, 0)
        assert Instance.trap_foe(state, @owner, position, radius, 0) == expected
        expected
      end

    assert Enum.any?(answers, &is_integer/1)
    assert Enum.any?(answers, &is_nil/1)

    # A foe that is there for one player alone sets off that player's trap, and nobody else's.
    {guid, position} =
      Enum.find_value(cs.creatures, fn {guid, c} ->
        {x, y, z} = c.entity.position
        at = {x + 0.5, y, z}
        if Instance.trap_foe(state, @owner, at, 1.0, 0) == guid, do: {guid, at}
      end)

    for {player, found?} <- [{@owner, true}, {@owner + 1, false}] do
      private =
        update_in(
          state.zone_creatures.creatures[guid].spawn_def,
          &Map.put(&1 || %{}, :only_for, player)
        )

      assert Instance.trap_foe(private, @owner, position, 1.0, 0) == guid == found?
    end
  end
end
