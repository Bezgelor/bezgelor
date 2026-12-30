defmodule BezgelorWorld.Zone.RentedMountsTest do
  @moduledoc """
  When the client is told that it knows a Provisionary licence's mount, and when that it no longer does (GitHub #2921,
  #1484). The whole way with a client: `BezgelorWorld.E2E.RentalMountSessionTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.AbilityPackets
  alias BezgelorWorld.Crafting.LootBags
  alias BezgelorWorld.Zone.RentedMounts

  @velocirex 77_357
  @equivar 77_503
  # The licence without the unlock: the same mount.
  @equivar_buff 77_505
  @equivar_mount 77_504
  # The Equivar a player owns for good.
  @owned 2823

  defp base(licence), do: AbilityPackets.rented_mount(licence)

  defp info(licences, mount \\ nil) do
    auras = for {spell, id} <- Enum.with_index(licences), into: %{}, do: {id, %{spell4_id: spell}}
    %{connection: self(), auras: auras, mount: mount && %{spell4_id: mount}}
  end

  # What was sent, in order: `{base, known?}`.
  defp told do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_update, <<bits::little-32>>}} ->
        [{Bitwise.band(bits, 0x3FFFF), Bitwise.band(bits, 0x2000000) != 0} | told()]
    after
      0 -> []
    end
  end

  test "an entry takes out the mounts no licence pays for, and leaves the others" do
    mounts = [base(@velocirex), base(@equivar)]
    RentedMounts.entered(info([@equivar]), mounts)
    assert told() == [{base(@velocirex), false}]

    RentedMounts.entered(info([]), mounts)
    assert Enum.sort(told()) == Enum.sort(for mount <- mounts, do: {mount, false})

    RentedMounts.entered(info([]), [])
    assert told() == []
  end

  test "a licence comes on and runs out" do
    RentedMounts.aura_events(info([@equivar]), [{:added, %{spell4_id: @equivar}}])
    assert told() == [{base(@equivar), true}]

    RentedMounts.aura_events(info([]), [{:removed, %{spell4_id: @equivar}, :expired}])
    assert told() == [{base(@equivar), false}]
  end

  test "one licence of two for the same mount runs out: the mount stays" do
    RentedMounts.aura_events(info([@equivar_buff]), [{:removed, %{spell4_id: @equivar}, :expired}])

    assert told() == [{base(@equivar), true}]
  end

  test "one mount's licence says nothing of the other's" do
    RentedMounts.aura_events(info([@equivar]), [{:removed, %{spell4_id: @velocirex}, :expired}])
    assert told() == [{base(@velocirex), false}]
  end

  test "other buffs, and the ride on an owned mount, say nothing" do
    RentedMounts.aura_events(info([]), [
      {:removed, %{spell4_id: 80_530}, :removed},
      {:added, %{spell4_id: 80_530}}
    ])

    RentedMounts.dismounted(info([]), %{spell4_id: @owned})
    assert told() == []
  end

  test "a licence that runs out during the ride: the mount goes when the player is on foot" do
    RentedMounts.aura_events(info([], @equivar_mount), [
      {:removed, %{spell4_id: @equivar}, :expired}
    ])

    assert told() == []

    RentedMounts.dismounted(info([]), %{spell4_id: @equivar_mount})
    assert told() == [{base(@equivar), false}]
  end

  test "a licence that runs out during a ride on another mount: its mount goes at once" do
    RentedMounts.aura_events(info([], @owned), [{:removed, %{spell4_id: @equivar}, :expired}])
    assert told() == [{base(@equivar), false}]
  end

  test "the end of a ride with the licence still on says nothing" do
    RentedMounts.dismounted(info([@equivar]), %{spell4_id: @equivar_mount})
    assert told() == []
  end

  # The items: the first rucksack's two licences and those of every vendor.
  test "the licences of the first rucksack are rented mounts" do
    licences = for item <- [49_854, 49_979], do: base(licence_spell(item))
    assert Enum.sort(licences) == Enum.sort([base(@velocirex), base(@equivar)])
    contents = inspect(LootBags.contents(80_875))
    assert contents =~ "49854" and contents =~ "49979"
  end

  test "every licence of the client's items rents a mount" do
    for item <- [49_854, 49_973, 49_979, 49_980, 74_276],
        do: assert(is_integer(base(licence_spell(item))))

    # The same five spells whose buff is written down for the next login.
    assert Enum.count(BezgelorDb.CharacterBuffs.licences(), &is_integer(base(&1))) == 5
    assert length(Enum.uniq(BezgelorDb.CharacterBuffs.licences())) == 5
  end

  defp licence_spell(item_id), do: BezgelorData.Store.get_item_special(item_id).spell4IdOnActivate
end
