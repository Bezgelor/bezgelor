defmodule BezgelorCore.EntityIdTest do
  use ExUnit.Case, async: true

  alias BezgelorCore.EntityId

  test "a player's first id is 0x2000_0000 + character id" do
    assert EntityId.player(1) == 536_870_913
    assert EntityId.type(EntityId.player(1)) == :player
  end

  describe "a player's two ids" do
    test "other/1 names the one from the other, and nothing for another unit" do
      first = EntityId.player(77)
      assert EntityId.character_id(EntityId.other(first)) == 77
      assert EntityId.other(first) != first
      assert EntityId.other(EntityId.other(first)) == first
      assert EntityId.other(EntityId.build(:creature, 5)) == nil
    end

    # A character of its own for each test: the table lasts as long as the server.
    defp character, do: 1_000_000 + System.unique_integer([:positive])

    test "a change of world gives the other id, the next one the first again" do
      id = character()
      first = EntityId.player(id)
      second = EntityId.next_player(id)
      assert second != first
      assert EntityId.player(id) == second
      assert EntityId.next_player(id) == first
      assert EntityId.player(id) == first
    end

    test "both are player ids that name the character" do
      id = character()

      for guid <- [EntityId.player(id), EntityId.next_player(id)] do
        assert EntityId.player?(guid)
        assert EntityId.character_id(guid) == id
      end

      refute EntityId.character_id(EntityId.build(:creature, 7))
      refute EntityId.character_id(nil)
    end

    test "one character's change of world leaves the others' ids alone" do
      {a, b} = {character(), character()}
      before = EntityId.player(b)
      EntityId.next_player(a)
      assert EntityId.player(b) == before
    end

    test "bit 27 belongs to the character on every world change" do
      low = character()
      high = low + 0x0800_0000

      for base <- [0x2000_0000, 0x3000_0000, 0x2000_0000, 0x3000_0000] do
        for id <- [low, high] do
          guid = EntityId.player(id)
          assert guid == base + id
          assert EntityId.type(guid) == :player
          assert EntityId.character_id(guid) == id
          assert EntityId.next_player(id) == EntityId.other(guid)
        end

        a = EntityId.player(low)
        b = EntityId.player(high)
        assert length(Enum.uniq([a, b, EntityId.other(a), EntityId.other(b)])) == 4
      end
    end

    test "neither id of the highest character id leaves the players' range" do
      highest = 0x0FFF_FFFF
      ids = [EntityId.player(highest), EntityId.next_player(highest)]
      EntityId.next_player(highest)
      assert ids == [0x2FFF_FFFF, 0x3FFF_FFFF]
      assert Enum.all?(ids, &(EntityId.type(&1) == :player))
      assert Enum.all?(ids, &(EntityId.character_id(&1) == highest))
    end
  end

  test "every id fits the uint32 wire field and round-trips its type" do
    for type <- [:creature, :object, :vehicle, :corpse],
        counter <- [0, 1, 12_345, 0x0FFF_FFFF, 0x7FFF_FFFF] do
      id = EntityId.build(type, counter)
      assert id > 0 and id <= 0xFFFF_FFFF
      assert EntityId.type(id) == type
    end
  end

  test "ids of different types never collide" do
    ids =
      for type <- [:creature, :object, :vehicle, :corpse], n <- 0..50, do: EntityId.build(type, n)

    ids = ids ++ Enum.map(1..50, &EntityId.player/1)
    assert length(Enum.uniq(ids)) == length(ids)
  end

  test "type predicates" do
    assert EntityId.creature?(EntityId.build(:creature, 7))
    refute EntityId.player?(EntityId.build(:creature, 7))
    refute EntityId.creature?(0)
    refute EntityId.creature?(0x1_0000_0000)
    assert EntityId.type(nil) == :unknown
  end
end
