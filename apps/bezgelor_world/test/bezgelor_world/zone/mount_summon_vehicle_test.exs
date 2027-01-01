defmodule BezgelorWorld.Zone.MountSummonVehicleTest do
  @moduledoc """
  The Mark IX Rocket Bike of "Storm the Gates" (4670). Its activate spell 39310 has a SummonVehicle
  effect that names Creature2 22404 on UnitVehicle 317 (report 2123). The summoned unit's display
  info comes from the mount table (tools/tbl_extractor transform_mount_creatures), which is generated
  from the client and is not in the repository. A server whose table lacks the row summoned the bike
  with display info 0: no model, so the pilot rode an invisible unit, half in the ground.

  The table's rule is the single entry of the creature's display group (Creature2 27649 holds
  Creature2DisplayInfo 25062 alone). The summon takes that rule when the table has no row.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Mounts

  # Mark IX Rocket Bike: Creature2 22404, display group 27649 with the one entry 25062.
  @bike_creature 22404
  @bike_display_info 25062
  @bike_vehicle 317

  test "a SummonVehicle bike gets its display info when the mount table has no row for it" do
    player = %{guid: 0x1234, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}, faction: 167}

    effect = %{
      spell4_id: 39_310,
      creature_id: @bike_creature,
      vehicle_id: @bike_vehicle,
      item_display_id: 0
    }

    {mount, _packets} = Mounts.summon(player, effect, 0x9001)

    assert mount.display_info == @bike_display_info
    assert mount.vehicle_id == @bike_vehicle
  end

  # The bike's rockets (report: "invalid target" on the Murgh, no way to fire). ActionBarShortcutSet 320
  # holds one button, Spell4 36177 "Q4670 - Rocket Barrage", and nothing in the client tables shows it,
  # so the pilot of the bike had no vehicle bar.
  describe "the rocket bike's vehicle bar" do
    @rocket_barrage 36_177

    defp bike do
      player = %{guid: 0x1234, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}, faction: 167}

      {mount, _} =
        Mounts.summon(
          player,
          %{spell4_id: 39_310, creature_id: @bike_creature, vehicle_id: @bike_vehicle, item_display_id: 0},
          0x9001
        )

      mount
    end

    test "the pilot's vehicle bar (ShortcutSet 0) is set 320, whose button is the Rocket Barrage" do
      assert Mounts.shown_bar(bike(), 0) == 320
      assert Mounts.shown_bar(bike(), 1) == nil
      assert BezgelorData.Store.action_bar_shortcut(320, 0) == {7, @rocket_barrage}
    end

    # vm1 23:17:15: the first Rocket Barrage press dismounted the pilot before the cast started.
    test "firing from the rocket bike keeps the pilot in the saddle; another ride's cast dismounts" do
      refute Mounts.cast_dismounts?(bike())
      assert Mounts.cast_dismounts?(%{creature_id: 34_552})
      assert Mounts.cast_dismounts?(nil)
    end

    # An ordinary mount shares its rider's hits (MountHealthTest); the pilot of a bar vehicle takes them alone.
    test "the rocket bike shares no hits with its pilot" do
      refute Mounts.takes_hits?(bike())
    end

    test "no other ride has the bar" do
      assert Mounts.vehicle_bar(%{creature_id: 34_552}) == nil
      assert Mounts.vehicle_bar(nil) == nil
      assert Mounts.bar_packets(%{creature_id: 34_552}, 0x1234, :mount) == []
    end

    test "mounting shows the bar to the pilot and dismounting hides it" do
      mount = bike()
      assert [{:to_player, :server_show_action_bar, shown}] = Mounts.bar_packets(mount, 0x1234, :mount)
      assert [{:to_player, :server_show_action_bar, hidden}] = Mounts.bar_packets(mount, 0x1234, :dismount)
      assert bits(shown) == {0, 320, 0x1234}
      assert bits(hidden) == {0, 0, 0}
    end

    defp bits(bin) do
      r = BezgelorProtocol.PacketReader.new(bin)
      {:ok, set, r} = BezgelorProtocol.PacketReader.read_bits(r, 4)
      {:ok, id, r} = BezgelorProtocol.PacketReader.read_bits(r, 14)
      {:ok, unit, _} = BezgelorProtocol.PacketReader.read_bits(r, 32)
      {set, id, unit}
    end
  end
end
