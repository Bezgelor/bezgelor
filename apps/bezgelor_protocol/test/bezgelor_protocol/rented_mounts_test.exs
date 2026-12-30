defmodule BezgelorProtocol.RentedMountsTest do
  @moduledoc """
  The mounts of the Provisionary licences (GitHub #2921, #1484): the client's book holds them only while a licence lasts, so
  the book sent in play leaves them alone and a ServerSpellUpdate says when they come and go.
  """
  use BezgelorDb.DataCase

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorDb.Collections
  alias BezgelorProtocol.AbilityPackets

  @unlock_mount 125
  # The licence of the client's tables: [Rental Mount] spell => its mount spell.
  @velocirex {77_357, 77_358}
  @equivar {77_503, 77_504}
  @arcterra {80_223, 80_222}
  # The Equivar a player owns for good.
  @owned 2823

  # {spell, the mount spell it unlocks, how long} of every UnlockMount row.
  defp unlocks do
    for %{effectType: @unlock_mount} = row <- Store.list(:spell4_effects),
        do: {row.spellId, Map.get(row, :dataBits00, 0), Map.get(row, :durationTime, 0)}
  end

  test "are those whose unlock has a duration in the client's table, and only those" do
    timed = for {spell, mount, ms} <- unlocks(), ms > 0, do: {spell, mount}
    assert Enum.sort(timed) == Enum.sort([@velocirex, @equivar, @arcterra])

    for {spell, mount} <- timed do
      base = AbilityPackets.spell4_base(mount)
      assert is_integer(base)
      assert AbilityPackets.rented_mount(spell) == base
      assert AbilityPackets.rented_mount_base(mount) == base
    end

    for {spell, mount, 0} <- unlocks() do
      assert AbilityPackets.rented_mount(spell) == nil
      assert AbilityPackets.rented_mount_base(mount) == nil
    end
  end

  test "no spell unlocks one of them for good" do
    rented =
      for {_, mount} <- [@velocirex, @equivar, @arcterra], do: AbilityPackets.spell4_base(mount)

    for {spell, mount, 0} <- unlocks(),
        do:
          refute(
            AbilityPackets.spell4_base(mount) in rented,
            "spell #{spell} unlocks a rented mount for good"
          )
  end

  test "an owned mount is none of them" do
    owned = AbilityPackets.spell4_base(@owned)
    rented = AbilityPackets.spell4_base(77_504)
    assert AbilityPackets.rented_mounts([owned, rented]) == [rented]
  end

  test "the update names every action set at once" do
    base = AbilityPackets.rented_mount(77_503)

    for known? <- [true, false] do
      assert {:server_spell_update, <<bits::little-32>>} =
               AbilityPackets.rented_mount_packet(base, known?)

      assert (bits &&& 0x3FFFF) == base
      assert (bits >>> 18 &&& 0xF) == if(known?, do: 1, else: 0)
      assert (bits >>> 22 &&& 0x7) == 4
      assert (bits >>> 25 &&& 1) == if(known?, do: 1, else: 0)
    end
  end

  test "a book sent in play names the owned mount and leaves the rented one as it is" do
    {_account, character} = account_with_character()
    {:ok, _} = Collections.unlock_character_mount(character.id, @owned, "spell")
    {:ok, _} = Collections.unlock_character_mount(character.id, 77_504, "spell")

    book = AbilityPackets.book_packet(character, [], AbilityPackets.spec_state(character))
    bases = Enum.map(book.spells, & &1.spell4_base_id)
    assert AbilityPackets.spell4_base(@owned) in bases
    refute AbilityPackets.spell4_base(77_504) in bases
  end
end
