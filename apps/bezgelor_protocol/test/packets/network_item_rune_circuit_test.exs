defmodule BezgelorProtocol.NetworkItemRuneCircuitTest do
  @moduledoc """
  The client keeps the rune slots of an armour or weapon item only when the item's circuit data
  counts as present, that is when the top byte of RandomCircuitData is at least 1 (the client's
  item initialiser at 0x14056a6f6 sets the count from that byte, and the merge at 0x140412900 clears
  the slot types of an item whose count is 0; docs/research/2026-11-30-rune-crash-circuit-count.md).
  A cleared block made the rune window list no runes and crashed the client on "add slot"
  (bez-x8q7, bez-78a2). So every rune-carrying armour and weapon is sent with that byte set, and
  nothing else about the circuit data changes.
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorProtocol.Packets.World.NetworkItem

  @present 1 <<< 56
  # Rune Rundown shoulders: Item2 family 1 (armour), a fixed Life socket.
  @rundown 84_804
  # An armour piece (family 1) and a weapon (family 2) with random slot types, and a family 26 item.
  @armour 66_464
  @weapon 80_565
  @family26 25_561

  defp stored(item_id, extra \\ %{}) do
    Map.merge(
      %{
        id: 9_000 + item_id,
        item_id: item_id,
        container_type: :bag,
        slot: 1,
        quantity: 1,
        charges: 0,
        durability: 100
      },
      extra
    )
  end

  test "armour and weapons with rune slots carry the circuit-present marker" do
    for id <- [@rundown, @armour, @weapon] do
      item = NetworkItem.from_db(stored(id))
      assert item.random_glyph_data != 0, "item #{id} should carry rune slot types"
      # beside it only the item's random stats, if it has any
      stats = BezgelorData.RandomStats.circuit_data(id, 9_000 + id)
      assert item.random_circuit_data == (@present ||| stats), "item #{id}"
      assert item.random_circuit_data >>> 56 >= 1
    end
  end

  test "the slot types and the glyph entries are unchanged by the marker" do
    item = NetworkItem.from_db(stored(@rundown))
    assert item.random_glyph_data == 6 <<< 7
    assert item.glyphs == [0]
  end

  test "other families need no marker: the client counts their circuit data as present already" do
    item = NetworkItem.from_db(stored(@family26))
    assert item.random_glyph_data != 0
    assert Map.get(item, :random_circuit_data, 0) == 0
  end

  test "an item without rune slots keeps its circuit data as it was" do
    # A plain item with no rune data: nothing is added.
    plain = NetworkItem.from_db(stored(7_311))
    refute Map.has_key?(plain, :random_glyph_data)
    assert Map.get(plain, :random_circuit_data, 0) == 0
  end

  test "crafted gear keeps its circuit properties and gains the marker" do
    circuit = %{"props" => [3, 4, 5, 6, 7], "apsp" => 50, "apsp_max" => 100, "mults" => [1.0], "core" => 12}
    item = NetworkItem.from_db(stored(@armour, %{circuit: circuit}))
    base = NetworkItem.circuit_fields(circuit).random_circuit_data

    assert item.random_circuit_data == Bitwise.bor(base, @present)
    assert (item.random_circuit_data &&& 0x00FF_FFFF_FFFF_FFFF) == base
  end

  describe "the chosen stats of crafted gear (#2158)" do
    # What the client's item stat calculation reads from a socket's byte (WildStar64
    # 0x14040e7a8-0x14040e7bf): 0 is property 197, none; anything else is reduced by one.
    defp client_reads(data, socket) do
      case data >>> (8 * socket) &&& 0xFF do
        0 -> :none
        byte -> byte - 1
      end
    end

    test "the client reads the stored property of every socket back" do
      props = [34, 33, 0, 58, 5]

      item =
        NetworkItem.from_db(stored(@armour, %{circuit: %{"props" => props, "mults" => [1.0]}}))

      assert for(i <- 0..4, do: client_reads(item.random_circuit_data, i)) == [
               34,
               33,
               :none,
               58,
               5
             ]
    end

    test "a crafted item without rune slots carries the marker too, or the client clears its stats" do
      # Apprentice's Prototype System Module: family 15, no rune slots.
      item =
        NetworkItem.from_db(
          stored(84_036, %{circuit: %{"props" => [34, 32, 0, 0, 0], "mults" => [1.0, 1.0]}})
        )

      assert Map.get(item, :random_glyph_data, 0) == 0
      assert item.random_circuit_data >>> 56 == 1
      assert client_reads(item.random_circuit_data, 0) == 34
    end

    test "an item whose sockets are all empty sends no circuit" do
      item = NetworkItem.from_db(stored(84_036, %{circuit: %{"props" => [0, 0, 0, 0, 0]}}))
      assert item.random_circuit_data == 0
    end
  end

  describe "bought slots (bits 3-5 of RandomGlyphData)" do
    # The client's slot count is the item's base count plus RandomGlyphData bits 3-5
    # (0x14040cff6-0x14040d034): a slot the player bought is drawn only if it is counted there.
    test "an item with its base slots sends none" do
      assert NetworkItem.from_db(stored(@rundown)).random_glyph_data == 6 <<< 7
      assert (NetworkItem.from_db(stored(@armour)).random_glyph_data >>> 3 &&& 7) == 0
    end

    test "Rune Rundown shoulders after add slot: types 6 and 4, one bought slot" do
      item = NetworkItem.from_db(stored(@rundown, %{runes: %{"slots" => [6, 4], "installed" => [78_250, 0]}}))
      assert item.random_glyph_data == (6 <<< 7) + (4 <<< 10) + (1 <<< 3)
      assert item.glyphs == [78_250, 0]
    end

    test "a Genetic Archives helmet sends a type for each of its five slots" do
      for saved <- [%{}, %{runes: %{"slots" => [7], "installed" => [0]}}] do
        item = NetworkItem.from_db(stored(69_768, saved))
        types = for i <- 0..4, do: item.random_glyph_data >>> (7 + 3 * i) &&& 7
        assert [7 | drawn] = types
        assert Enum.all?(drawn, &(&1 in 1..6)), inspect(types)
        assert (item.random_glyph_data >>> 3 &&& 7) == 0
        assert length(item.glyphs) == 5
      end
    end

    test "armour with random slots counts the slots beyond its quality's default" do
      {:ok, row} = BezgelorData.Store.get(:items, @armour)
      base = BezgelorData.Runes.base_slots(Map.put(row, :id, @armour))
      assert base == 2
      slots = List.duplicate(2, base + 1)
      item = NetworkItem.from_db(stored(@armour, %{runes: %{"slots" => slots, "installed" => List.duplicate(0, base + 1)}}))
      assert (item.random_glyph_data >>> 3 &&& 7) == 1
    end
  end
end
