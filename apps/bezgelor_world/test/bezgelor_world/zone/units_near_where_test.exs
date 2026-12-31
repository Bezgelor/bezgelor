defmodule BezgelorWorld.Zone.UnitsNearWhereTest do
  @moduledoc """
  A spell's telegraph picks its targets from the units near it (`Spell.Caster` `select_targets/5`). The zone's
  `units_near_where` gives the same units, in the same order, as `units_near` filtered by the telegraph's test,
  while building in full only the creatures the test keeps (`Spell.Unit.from_creature/1` costs 0.1 to 0.5 ms a
  creature, and on world 51 a player's spell execute spent most of its 12 ms building units the telegraph then
  passed over).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.AI
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Creatures, Instance}

  defp zone(seed) do
    :rand.seed(:exsss, {seed, 3, 5})

    cs =
      Enum.reduce(1..400, Creatures.new(1), fn i, cs ->
        p = {:rand.uniform() * 200.0, 0.0, :rand.uniform() * 200.0}
        {{:ok, guid}, cs} = Creatures.spawn(cs, rem(i, 3) + 1, p)

        case rem(i, 10) do
          # A ground cast's field unit and a corpse: the one is never a telegraph's target, the other is
          # not a spell's candidate at all.
          0 ->
            Creatures.update(cs, guid, &Map.put(&1, :spawn_def, %{field_unit: %{spell4_id: 1}}))

          1 ->
            Creatures.update(cs, guid, fn c -> %{c | ai: %{c.ai | state: :dead}} end)

          _ ->
            cs
        end
      end)

    %{zone_id: 1, zone_creatures: cs, player_info: %{}, entities: %{}}
  end

  test "the light unit's fields are the whole unit's" do
    for {_guid, c} <- zone(1).zone_creatures.creatures do
      whole = Unit.from_creature(c)
      light = Unit.light_from_creature(c, Unit.hit_radius(c.entity.creature_id))
      # (`planes` is left out of the light form in the world's own plane)
      assert Map.put_new(light, :planes, {1, 1}) == Map.take(whole, [:guid, :position, :hit_radius, :field_unit?, :planes])
    end
  end

  test "a unit that is there for one player alone says so in its light form too, and an area of another passes it by" do
    [{_guid, c} | _] = Enum.to_list(zone(1).zone_creatures.creatures)
    mine = Map.put(c, :spawn_def, Map.put(Map.get(c, :spawn_def) || %{}, :only_for, 7))

    for unit <- [Unit.from_creature(mine), Unit.light_from_creature(mine, 1.0)] do
      assert Unit.shown_to_caster?(unit, %{type: :player, guid: 7})
      refute Unit.shown_to_caster?(unit, %{type: :player, guid: 8})
      assert Unit.shown_to_caster?(unit, %{type: :creature, guid: 9, owner_guid: 7})
      refute Unit.shown_to_caster?(unit, %{type: :creature, guid: 9, owner_guid: 8})
      assert Unit.shown_to_caster?(unit, %{type: :creature, guid: 9, owner_guid: nil})
    end

    refute is_map_key(Unit.light_from_creature(c, 1.0), :spawn_def)
    assert Unit.shown_to_caster?(Unit.light_from_creature(c, 1.0), %{type: :player, guid: 8})
  end

  test "the same units, in the same order, as units_near filtered" do
    state = zone(2)
    world = Instance.spell_world(state)
    guids = state.zone_creatures.creatures |> Map.keys()

    for _ <- 1..300 do
      at = {:rand.uniform() * 200.0, 0.0, :rand.uniform() * 200.0}
      radius = :rand.uniform() * 40.0
      r = :rand.uniform() * radius
      skip = Enum.random(guids)

      # A test that reads only what a telegraph's does: the guid, the position, the hit radius and the
      # field-unit flag (a circle of radius r widened by half the hit radius).
      keep? = fn u ->
        u.guid != skip and not Map.get(u, :field_unit?, false) and
          AI.distance(u.position, at) <= r + Map.get(u, :hit_radius, 1.0) * 0.5
      end

      expected = world.units_near.(at, radius) |> Enum.filter(keep?)
      assert world.units_near_where.(at, radius, keep?) == expected
    end
  end
end
