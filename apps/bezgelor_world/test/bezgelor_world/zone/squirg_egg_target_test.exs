defmodule BezgelorWorld.Zone.SquirgEggTargetTest do
  @moduledoc """
  Walking on Eggshells (5536 objective 8282, 5723 objective 8538): "Squash Squirg Eggs in the Squirg Cave". The
  Squirg Egg (Creature2 24352) has a row like Avanti's Snow Mound (uiFlags 0xAF, no activation), which the
  client's mouse pick skips, so a player in the cave could neither click nor target an egg (the 1.2.4 test,
  T-SQUIRG). It is sent with ServerUnitFlags, its own two words less flags bit 0 and uiFlags 0x80.
  """
  use ExUnit.Case, async: false

  import Bitwise

  alias BezgelorWorld.Zone.{Creatures, InstanceHooks}

  test "in world 51 a Squirg Egg (24352) comes with UI flags the client can pick it with (no 0x80)" do
    {_count, zone} =
      InstanceHooks.load_spawns(%{zone_id: 51, zone_data: %{}, zone_creatures: Creatures.new(51)})

    egg = Enum.find(Map.values(zone.creatures), &(&1.entity.creature_id == 24_352))
    assert egg, "no Squirg Egg is spawned in world 51"

    {:ok, row} = BezgelorData.Store.get_creature_full(24_352)
    assert (row.uiFlags &&& 0x80) != 0

    packets = BezgelorProtocol.CreatureView.packets_for(egg)

    assert {:server_unit_flags, bin} = List.keyfind(packets, :server_unit_flags, 0),
           "no ServerUnitFlags for the egg"

    <<guid::little-32, flags::little-32, ui_flags::little-32>> = bin
    assert guid == egg.entity.guid
    # Flag bit 0 makes the client's cast check refuse the unit as an "Invalid Target".
    assert (flags &&& 1) == 0
    assert flags == (row.flags &&& bnot(1))
    assert (ui_flags &&& 0x80) == 0
    assert ui_flags == (row.uiFlags &&& bnot(0x80))
  end
end
