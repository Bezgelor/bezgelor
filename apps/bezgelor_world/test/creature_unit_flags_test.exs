defmodule BezgelorWorld.CreatureUnitFlagsTest do
  @moduledoc "ServerUnitFlags after a creature's create (`BezgelorData.UnitFlags`)."
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorData.{Store, UnitFlags}
  alias BezgelorProtocol.Packets.World.ServerUnitFlags
  alias BezgelorProtocol.PacketWriter

  test "the words are the client's columns with the listed bits added and removed" do
    {id, [add, remove, ui_add, ui_remove]} = Enum.at(UnitFlags.all(), 0)
    {:ok, row} = Store.get_creature_full(id)
    {flags, ui_flags} = UnitFlags.get(id)

    assert (flags &&& add) == add and (flags &&& remove) == 0
    assert flags == ((row.flags ||| add) &&& bnot(remove) &&& 0xFFFFFFFF)
    assert ui_flags == ((row.uiFlags ||| ui_add) &&& bnot(ui_remove) &&& 0xFFFFFFFF)
  end

  test "no entry changes the corpse bit of the second word" do
    for {_id, [_, _, ui_add, ui_remove]} <- UnitFlags.all() do
      assert ((ui_add ||| ui_remove) &&& 0x100) == 0
    end
  end

  test "the Rowsdowers of Rowsdower at Stake (32882, 33385) are sent without uiFlags 0x1, which hides a unit's health" do
    # With it the client has no health for the unit: no target frame, and the placeholder "44" in the holdout window
    # for each Rowsdower a run defends.
    for id <- [32_882, 33_385] do
      {:ok, row} = Store.get_creature_full(id)
      {flags, ui_flags} = UnitFlags.get(id)

      assert (row.uiFlags &&& 0x1) == 0, "the row of #{id} does not hide its health"
      assert flags == row.flags
      assert (ui_flags &&& 0x1) == 0
    end
  end

  test "the wild Rowsdower (32882) shows its name only to who targets it, the quest's own (33385) to everybody" do
    # uiFlags 0x20: no nameplate unless the unit is the target (Nameplates.lua, HelperVerifyVisibilityOptions).
    {:ok, wild} = Store.get_creature_full(32_882)
    {:ok, own} = Store.get_creature_full(33_385)
    assert UnitFlags.get(32_882) == {wild.flags, wild.uiFlags ||| 0x20}
    assert UnitFlags.get(33_385) == {own.flags, own.uiFlags}
    assert (own.uiFlags &&& 0x20) == 0
  end

  test "an unlisted creature has none" do
    assert UnitFlags.get(1) == nil
    assert UnitFlags.get(nil) == nil
  end

  test "the packet is the unit id and the two words" do
    packet = %ServerUnitFlags{unit_id: 7, flags: 0x40000000, ui_flags: 2}
    {:ok, writer} = ServerUnitFlags.write(packet, PacketWriter.new())
    assert PacketWriter.to_binary(writer) == <<7::little-32, 0x40000000::little-32, 2::little-32>>
  end

  test "a unit with an activate spell and no condition of its own is sent without the bit that asks for one" do
    # (the Anti-Primal Custodial Suit Charger, 10014)
    {:ok, row} = Store.get_creature_full(70_437)
    assert {row.uiFlags &&& 0x80, row.spell4IdActivate00} == {0x80, 80_000}
    assert {row.prerequisiteIdAnimState, row.questAnimStateId} == {0, 0}
    assert UnitFlags.get(70_437) == {row.flags, row.uiFlags - 0x80}
  end
end
