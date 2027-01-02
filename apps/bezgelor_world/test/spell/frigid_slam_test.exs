defmodule BezgelorWorld.Spell.FrigidSlamTest do
  @moduledoc """
  Frigid Slam (Spell4 45117, the Girroks' and Crushers' slam) strikes four hidden squares end to end, one after the
  other, under one drawn lane. A player who stands still is on one of them, so one slam strikes them once; beside
  the lane and behind the caster nobody is hit (GitHub #2288).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster

  @frigid_slam 45_117
  # Four squares of the same size, a metre farther out, under rows of its own.
  @slime_tract 39_943
  @squares 4288..4291
  @lane 4292
  @player 0x2000_0001
  @at {812.4, 31.0, -1_290.7}
  @yaw 0.9

  @crusher %{
    guid: 0x4000_0100,
    type: :creature,
    entity_type: 0,
    position: @at,
    rotation: {@yaw, 0.0, 0.0},
    hit_radius: 3.0,
    faction: 1264,
    level: 50,
    health: 1_000_000,
    max_health: 1_000_000,
    shield: 0,
    max_shield: 0,
    properties: %{35 => 1_000.0, 36 => 1_000.0},
    alive?: true,
    abilities: [],
    action_set: [],
    vitals: %{},
    auras: [],
    class: nil
  }

  test "the rows: four hidden squares end to end under one drawn lane" do
    rows = Map.new(Store.get_spell4_telegraphs(@frigid_slam), &{&1.id, &1})
    hidden = for id <- @squares, do: Map.fetch!(rows, id)

    assert for(td <- hidden, do: {td.damageShapeEnum, td.param00, td.param02, td.zPositionOffset}) ==
             for(middle <- [2.0, 6.0, 10.0, 14.0], do: {2, 4.0, 4.0, middle})

    for td <- hidden do
      assert Bitwise.band(td.telegraphDamageFlags, 0x40) != 0
      assert (Map.get(td, :xPositionOffset) || 0) == 0
      assert (Map.get(td, :rotationDegrees) || 0) == 0
    end

    assert Bitwise.band(rows[@lane].telegraphDamageFlags, 0x40) == 0
  end

  test "a player who stands still is struck once, in the middle of a square and on a seam" do
    for along <- [0.5, 2.0, 3.9, 4.0, 4.1, 6.0, 8.0, 10.0, 12.0, 14.0, 15.9], side <- [0.0, 1.5] do
      assert length(struck(@frigid_slam, along, side)) == 1, "#{along} m ahead, #{side} m aside"
    end
  end

  test "beside the lane, behind the caster and past its end nobody is struck" do
    for {along, side} <- [{6.0, 2.2}, {6.0, -2.2}, {4.0, 3.0}, {4.0, 4.4}, {-1.0, 0.0}, {-2.4, 0.0}, {16.2, 0.0}, {18.4, 0.0}] do
      assert struck(@frigid_slam, along, side) == [], "#{along} m ahead, #{side} m aside"
    end
  end

  test "the slam keeps its warning and runs outward: square by square, 200 ms apart" do
    assert for(along <- [2.0, 6.0, 10.0, 14.0], do: struck(@frigid_slam, along, 0.0)) == [[2_066], [2_266], [2_466], [2_666]]
  end

  test "another spell's squares of the same size strike as every square, two at a seam" do
    assert length(struck(@slime_tract, 5.0, 0.0)) == 1
    assert length(struck(@slime_tract, 7.0, 0.0)) == 2
    assert length(struck(@slime_tract, 7.0, 2.4)) == 2
    assert struck(@slime_tract, 7.0, 2.6) == []
  end

  # When (ms after the cast began) one cast of `spell` strikes a player who stands there and does not move.
  defp struck(spell, along, side) do
    ahead = Telegraph.point_for_telegraph(@at, @yaw + :math.pi() / 2, along)
    units = [@crusher, player(Telegraph.point_for_telegraph(ahead, @yaw + :math.pi(), side))]
    cast = %{spell4_id: spell, target_id: @player, user_initiated: false}
    {caster, actions} = Caster.cast(Caster.new(), cast, @crusher, 0)
    [id] = Map.keys(caster.pending)
    run(caster, id, actions, 0, units)
  end

  defp run(caster, id, actions, now, units) do
    case for({:schedule, delay, ^id} <- actions, do: delay) do
      [delay | _] ->
        now = now + delay
        {caster, actions} = Caster.execute(caster, id, @crusher, now, world(units))
        List.duplicate(now, hits(actions)) ++ run(caster, id, actions, now, units)

      [] ->
        []
    end
  end

  # Damage to the player, landed now or held for the client's timing (`{:impact, ...}`).
  defp hits(actions) do
    Enum.sum(
      for action <- actions do
        case action do
          {:damage, @player, _, _} -> 1
          {:impact, _ms, @player, landed, _} -> hits(landed)
          _ -> 0
        end
      end
    )
  end

  defp player(position) do
    %{
      guid: @player,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 50,
      health: 50_000_000,
      max_health: 50_000_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true
    }
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
      end
    }
  end
end
