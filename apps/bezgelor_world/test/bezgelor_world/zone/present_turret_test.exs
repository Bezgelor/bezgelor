defmodule BezgelorWorld.Zone.PresentTurretTest do
  @moduledoc """
  The Proto-Present Turret (Item2 85109) with the client's tables. Its activate spell 83471 has a RavelSignal row and
  nothing else, so a use did nothing. The presents, their spots and their time are those of the spells 83472 and 83478
  to 83481.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Zone.PresentTurret

  @place 83_470
  @turret 72_470
  @presents [72_473, 72_474, 72_475, 72_476, 72_477]
  @here {0.0, 0.0, 0.0}
  # 1.5 m in front of a player who faces north (yaw 0): the turret is used from there.
  @point {0.0, 0.0, -1.5}

  # Distance and degrees off the facing, by the client's Spell4Base rows.
  @spots %{72_473 => {16.0, 0.0}, 72_474 => {13.0, 10.0}, 72_475 => {16.5, 15.0}, 72_476 => {14.0, -8.0}, 72_477 => {17.0, -11.0}}

  defp spot(creature_id) do
    {distance, degrees} = @spots[creature_id]
    angle = degrees * :math.pi() / 180
    {x, _, z} = @point
    {x - :math.sin(angle) * distance, z - :math.cos(angle) * distance}
  end

  defp turret(yaw \\ 0.0), do: %{entity: %{creature_id: @turret, position: @point, rotation: {yaw, 0.0, 0.0}}}

  defp presents(zone), do: Enum.flat_map(@presents, &creatures_of(zone, &1, @point, 30.0))

  test "the volley is the five spells, each at its own spot before the turret" do
    spells = Enum.take_while(Stream.iterate(PresentTurret.first(), &PresentTurret.next/1), & &1)
    assert spells == [83_472, 83_478, 83_479, 83_480, 83_481]
    assert PresentTurret.volley_ms() == 5_500

    for {spell4_id, creature_id} <- Enum.zip(spells, @presents) do
      %{ground_position: {x, _, z}} = PresentTurret.request(turret(), spell4_id)
      {sx, sz} = spot(creature_id)
      assert_in_delta x, sx, 0.01
      assert_in_delta z, sz, 0.01
    end

    # It throws the way it faces: turned a quarter to the left, 16 m west.
    %{ground_position: {x, _, z}} = PresentTurret.request(turret(:math.pi() / 2), 83_472)
    assert_in_delta x, -16.0, 0.01
    assert_in_delta z, -1.5, 0.01
  end

  test "no other spell goes on with a volley, and no other unit throws one" do
    assert PresentTurret.next(83_470) == nil
    assert PresentTurret.request(%{entity: %{creature_id: 1, position: @point, rotation: nil}}, 83_472) == nil
    assert PresentTurret.kind(%{entity: %{creature_id: 1}}) == nil
    assert PresentTurret.kind(nil) == nil
  end

  @tag timeout: 90_000
  test "placed by its item's spell and used, it throws the five presents; one that is picked up is gone" do
    zone = start_zone()
    player = enter(zone, connection(), position: @here)
    Instance.cast_spell(zone, player, %{spell4_id: @place, client_cast_id: 1, ground_position: @point})

    assert eventually(fn -> creatures_of(zone, @turret, @point, 1.0) != [] end, 8_000)
    [%{entity: %{guid: turret}}] = creatures_of(zone, @turret, @point, 1.0)
    assert presents(zone) == []

    Instance.activate_unit(zone, player, turret, :cast, 2)
    assert eventually(fn -> presents(zone) != [] end, 8_000)
    # A second use while it is throwing does nothing.
    Instance.activate_unit(zone, player, turret, :cast, 3)
    assert eventually(fn -> length(presents(zone)) == 5 end, 15_000)

    thrown = presents(zone)
    assert thrown |> Enum.map(& &1.entity.creature_id) |> Enum.sort() == @presents

    for %{entity: %{creature_id: id, position: {x, _, z}}} <- thrown do
      {sx, sz} = spot(id)
      assert_in_delta x, sx, 0.1
      assert_in_delta z, sz, 0.1
    end

    collect_packets_for(3_000)
    assert length(presents(zone)) == 5

    %{entity: %{guid: present, position: {x, y, z}}} = Enum.find(thrown, &(&1.entity.creature_id == 72_473))
    Instance.player_moved(zone, player, {x, y, z + 1.0}, {0.0, 0.0, 0.0})
    Instance.activate_unit(zone, player, present, :cast, 4)
    assert eventually(fn -> Instance.get_creature(zone, present) == nil end, 8_000)
    assert length(presents(zone)) == 4
  end
end
