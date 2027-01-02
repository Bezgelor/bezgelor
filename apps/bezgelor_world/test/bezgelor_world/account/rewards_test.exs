defmodule BezgelorWorld.Account.RewardsTest do
  @moduledoc "Reward properties from RewardPropertyPremiumModifier.tbl (NexusForever RewardPropertyManager)."
  use ExUnit.Case, async: true

  alias BezgelorWorld.Account.Rewards

  @none %{account: %{}, character: %{}}

  # RewardPropertyType
  @costume_slots 11
  @bank_slots 13
  @character_slots 29
  @rest_xp_accrual 9

  test "costume slots are the base 4 plus the character's CostumeSlots entitlement (3)" do
    assert Rewards.costume_cap(0, @none) == 4
    assert Rewards.costume_cap(0, %{account: %{}, character: %{3 => 2}}) == 6
    assert Rewards.costume_cap(1, %{account: %{}, character: %{3 => 8}}) == 12
  end

  test "a disabled entitlement counts as none" do
    # Entitlement 10 (BaseCharacterProgressionCaps) is disabled (flags 3); no property uses it.
    assert Rewards.values(0, %{account: %{10 => 1}, character: %{10 => 1}}) ==
             Rewards.values(0, @none)
  end

  test "an entitlement's account and character counts are added" do
    assert Rewards.costume_cap(0, %{account: %{3 => 5}, character: %{}}) == 9
    assert Rewards.costume_cap(0, %{account: %{3 => 4}, character: %{3 => 2}}) == 10
  end

  test "an entitlement's counts are capped at its maximum" do
    assert Rewards.costume_cap(0, %{account: %{3 => 8}, character: %{3 => 8}}) == 12
  end

  test "the costume cap never exceeds the client's 12" do
    assert Rewards.costume_cap(0, %{account: %{}, character: %{3 => 100}}) == 12
  end

  test "tier 1 rows are added to the fall-through rows of tier 0" do
    # Bank slots: tier 0 and tier 1 rows are 2 each and neither falls through; plus ExtraBankSlots (27)
    basic = Rewards.values(0, @none)
    signature = Rewards.values(1, @none)
    assert {1, 2} = basic[{@bank_slots, 0}]
    assert {1, 2} = signature[{@bank_slots, 0}]
    assert {1, 4} = Rewards.values(0, %{account: %{27 => 2}, character: %{}})[{@bank_slots, 0}]
  end

  test "rested XP accrual halves for Signature (a multiplicative float)" do
    assert {2, 1.0} = Rewards.values(0, @none)[{@rest_xp_accrual, 0}]
    assert {2, 0.5} = Rewards.values(1, @none)[{@rest_xp_accrual, 0}]
  end

  test "character slots are 2 plus the BaseCharacterSlots entitlement (12)" do
    assert {1, 2} = Rewards.values(0, @none)[{@character_slots, 0}]
    assert {1, 12} = Rewards.values(0, %{account: %{12 => 10}, character: %{}})[{@character_slots, 0}]
  end

  test "a challenge track's points are multiplied by 1 and the Signature quarter; the client takes 1 without a row" do
    assert %{{4, 3} => {0, 1.25}} = Rewards.values(1, @none)
    refute Map.has_key?(Rewards.values(0, @none), {4, 3})
    assert Rewards.challenge_track_points(1, 100) == 125
    assert Rewards.challenge_track_points(1, 300) == 375
    assert Rewards.challenge_track_points(0, 100) == 100
  end

  test "the packet lists every property, in id order" do
    packet = Rewards.packet(0, @none)
    ids = Enum.map(packet.properties, & &1.id)
    assert ids == Enum.sort(ids)
    assert @costume_slots in ids
  end

  test "an entitlement change sends only the properties that use it" do
    packet = Rewards.packet(0, %{account: %{}, character: %{3 => 1}}, only_entitlements: [3])
    assert [%{id: @costume_slots, type: 1, value: 5}] = packet.properties
  end

  test "an entitlement no property uses sends no properties" do
    assert Rewards.packet(0, @none, only_entitlements: [36]).properties == []
  end

  test "the entitlements a tier's properties depend on" do
    assert 3 in Rewards.dependent_entitlements(0)
    assert 27 in Rewards.dependent_entitlements(1)
  end
end
