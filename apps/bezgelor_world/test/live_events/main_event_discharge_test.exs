defmodule BezgelorWorld.LiveEvents.MainEventDischargeTest do
  @moduledoc """
  The Main Event's Proto-Turrets (Creature2 72396) cast "Main Event - Proto Discharge" (Spell4 83380, a 2 s cast;
  one telegraph row 15632, shape 7, 1 to 16 m wide and 40 m long; a damage row for the units in the shape, and a
  3 s effect of type 35 whose target flag is the caster's own). Its base
  names AoE TargetGroup 1116, the players' factions (`Spell.AoeTargets`), so it takes the players in the shape
  and nobody else: not a player outside it, and not a friendly unit of the mall inside it.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity, Telegraph}
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Unit, Vital}

  @discharge 83_380
  @turret 72_396
  @pos {100.0, 0.0, 100.0}
  @exile 167
  # A unit friendly to the players (M.A.C.) and the turret's own faction (hostile to them).
  @friendly 171
  @hostile 166

  defp player(guid, class, position, attrs \\ %{}) do
    vitals =
      for v <- [15, 18], {:ok, c} <- [Vital.canonical(v, class)], into: %{}, do: {c, 1_000.0}

    Map.merge(
      %{
        guid: guid,
        type: :player,
        entity_type: 20,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: @exile,
        level: 15,
        health: 1_000,
        max_health: 1_000,
        shield: 0,
        max_shield: 0,
        properties: PlayerProperties.base(class, 15) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
        alive?: true,
        class: class,
        vitals: vitals,
        abilities: [],
        action_set: [],
        auras: [],
        aura_casters: []
      },
      attrs
    )
  end

  defp creature(guid, position, faction, cid) do
    Unit.from_creature(%{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: cid,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        level: 15,
        health: 1_000,
        max_health: 1_000
      },
      spawn_def: %{faction1: faction, faction2: faction, entity_type: 0},
      ai: AI.new(position)
    })
  end

  # `distance` m from the caster, `degrees` round from its facing.
  defp at(distance, degrees \\ 0.0),
    do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2 + degrees * :math.pi() / 180, distance)

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        lo, hi when hi <= 103 -> div(lo + hi, 2)
        _lo, hi -> hi
      end
    }
  end

  # Cast and execute `spell4_id` from `caster` among `units`: the execution's actions.

  defp run(spell4_id, caster, units, point) do
    request = %{spell4_id: spell4_id, client_cast_id: 7, target_id: 0, ground_position: point}
    {state, actions} = Caster.cast(Caster.new(), request, caster, 1_000)

    case for({:schedule, _, id} <- actions, do: id) do
      [cast_id | _] -> Caster.execute(state, cast_id, caster, 1_000, world([caster | units]))
      [] -> {state, actions}
    end
  end

  defp actions_for(spell4_id, caster, units, point) do
    {state, actions} = run(spell4_id, caster, units, point)

    later =
      for {:schedule, ms, id} <- actions,
          action <-
            elem(Caster.execute(state, id, caster, 1_000 + ms, world([caster | units])), 1),
          do: action

    actions ++ later
  end

  defp hit_by(actions, guid) do
    Enum.filter(actions, fn
      {:impact, _ms, ^guid, _effects, _} -> true
      {:damage, ^guid, _, _} -> true
      {:cc, ^guid, _} -> true
      {:spell_success, _, guids} -> guid in guids
      _ -> false
    end)
  end

  test "Proto Discharge takes the player in its shape and no one else" do
    # The turret faces along `at/1`'s line (yaw 0).
    turret = creature(0x4000_0001, @pos, @hostile, @turret)

    inside = player(0x2000_0001, 1, at(20.0))
    outside = player(0x2000_0002, 1, at(20.0, 90.0))
    mall_unit = creature(0x4000_0002, at(10.0), @friendly, 68_121)

    actions = actions_for(@discharge, turret, [inside, outside, mall_unit], nil)

    assert hit_by(actions, inside.guid) != [],
           "the player in the shape took nothing: #{inspect(Enum.map(actions, &(&1 |> Tuple.to_list() |> Enum.take(2))), limit: 60)}"

    assert Enum.any?(
             hit_by(actions, inside.guid),
             &match?({:damage, _, amount, _} when amount > 0, &1)
           )

    assert hit_by(actions, outside.guid) == []
    assert hit_by(actions, mall_unit.guid) == []
  end
end
