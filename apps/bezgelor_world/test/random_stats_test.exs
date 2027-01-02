defmodule BezgelorWorld.RandomStatsTest do
  @moduledoc """
  The random stats of an item (`BezgelorData.RandomStats`): what is rolled, and that it stays, what it
  is worth, and what the client reads from the item message. `client_stats/1` follows the client's own
  steps (WildStar64.exe): the seven data bytes count only when the top byte is at least 1 (0x40c660,
  0x40bdf0), and a random slot (ItemStat type 2) reads its byte as a place, from 1, in its group's rows
  of ItemRandomStat (0x40e790 to 0x40e831).
  """
  use ExUnit.Case, async: false

  import Bitwise
  import ExUnit.CaptureLog

  alias BezgelorData.{RandomStats, Store}
  alias BezgelorProtocol.Packets.World.NetworkItem
  alias BezgelorWorld.{ItemProperties, RandomStatTable, Runecrafting}

  # A level 5 weapon with one random slot (group 1: critical hit, critical severity, strikethrough).
  @weapon 50_873
  # Level 35 armour with two of group 8, which has multi-hit too; a quarter and three quarters of its budget.
  @armour 66_464
  # Armour with three of group 11, which has intensity too.
  @three 1_251
  # An implant or the like (family 15): no rune slots.
  @gadget 1_663
  @shield 1_148
  # Armour with one fixed stat, critical severity.
  @fixed 1_137

  @random 2

  setup do
    RandomStatTable.put()
  end

  defp stored(item_id, extra \\ %{}) do
    Map.merge(
      %{
        id: 90_000 + item_id,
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

  defp client_stats(item) do
    word = Map.get(item, :random_circuit_data, 0)
    data = if word >>> 56 >= 1, do: word &&& 0x00FF_FFFF_FFFF_FFFF, else: 0
    {:ok, %{stat_id: stat_id}} = Store.get(:items, item.item_id)
    {:ok, stat} = Store.get(:item_stats, stat_id)

    for {{@random, group}, i} <- stat.types |> Enum.zip(stat.data) |> Enum.with_index() do
      rows =
        Store.list(:item_random_stats)
        |> Enum.filter(&(&1.itemRandomStatGroupId == group))
        |> Enum.sort_by(& &1.id)

      case data >>> (8 * i) &&& 0xFF do
        0 -> :none
        place -> Enum.at(rows, place - 1).itemStatData
      end
    end
  end

  defp rolled(item_id, seed),
    do: for({_i, _place, stat} <- RandomStats.roll(item_id, seed), do: stat)

  # The same with either answer to whether two slots may get the same stat.
  defp rolled(item_id, seed, same_stat_twice?) do
    for {_i, _place, stat} <- RandomStats.roll(item_id, seed, same_stat_twice?), do: stat
  end

  # What the item's number adds to it, by property.
  defp added(item_id, seed) do
    plain = ItemProperties.properties(item_id)

    for {property, value} <- ItemProperties.properties(item_id, nil, nil, nil, seed),
        more = value - Map.get(plain, property, 0.0),
        more != 0.0,
        into: %{},
        do: {property, more}
  end

  test "the rows are the client's" do
    assert Enum.sort_by(Store.list(:item_random_stats), & &1.id)
           |> Enum.map(&{&1.id, &1.itemRandomStatGroupId, &1.itemStatData}) ==
             Enum.map(RandomStatTable.rows(), &{&1.id, &1.itemRandomStatGroupId, &1.itemStatData})
  end

  describe "the roll" do
    @numbers [0, 1, 2, 77, 2_147_483_647]

    # If one of these fails, every such item that players own has other stats than before: the
    # calculation, or the order or the length of a group's list, has changed. Don't change the numbers
    # here. (Which of the two answers is in force is `@same_stat_twice` in `BezgelorData.RandomStats`.)
    test "gives an item with this number these stats, for good, when a stat may come twice" do
      assert for(seed <- @numbers, do: rolled(@armour, seed, true)) ==
               [[29, 32], [29, 32], [34, 34], [32, 29], [47, 34]]

      assert for(seed <- @numbers, do: rolled(@three, seed, true)) ==
               [[57, 29, 29], [32, 34, 29], [32, 47, 29], [29, 47, 34], [34, 34, 34]]
    end

    test "gives an item with this number these stats, for good, when each stat comes once" do
      assert for(seed <- @numbers, do: rolled(@armour, seed, false)) ==
               [[29, 47], [29, 34], [34, 29], [32, 34], [47, 32]]

      assert for(seed <- @numbers, do: rolled(@three, seed, false)) ==
               [[57, 47, 29], [32, 47, 29], [32, 57, 47], [29, 34, 32], [34, 32, 29]]
    end

    # The draw as the server makes it, with nothing chosen by the test: an item players own and its stats.
    test "gives these items these stats: a released draw never changes" do
      assert RandomStats.same_stat_twice?()

      assert for(seed <- @numbers, do: rolled(@armour, seed)) ==
               [[29, 32], [29, 32], [34, 34], [32, 29], [47, 34]]

      assert for(seed <- @numbers, do: rolled(@three, seed)) ==
               [[57, 29, 29], [32, 34, 29], [32, 47, 29], [29, 47, 34], [34, 34, 34]]
    end

    test "follows the answer in force" do
      answer = RandomStats.same_stat_twice?()

      for item_id <- [@weapon, @armour, @three], seed <- 0..60 do
        assert RandomStats.roll(item_id, seed) == RandomStats.roll(item_id, seed, answer)
      end
    end

    test "each stat of the group is as likely as another, in each slot" do
      for item_id <- [@weapon, @armour, @three], twice? <- [true, false] do
        rolls = for seed <- 1..6_000, do: rolled(item_id, seed, twice?)

        for {{_i, stats}, slot} <- Enum.with_index(RandomStats.slots(item_id)) do
          counts = Enum.frequencies_by(rolls, &Enum.at(&1, slot))
          assert Enum.sort(Map.keys(counts)) == Enum.sort(stats)
          share = 6_000 / length(stats)
          for {stat, n} <- counts, do: assert_in_delta(n, share, 0.1 * share, "stat #{stat}")
        end
      end
    end

    test "two slots get the same stat one time in four with four stats, or never" do
      same = fn twice? ->
        Enum.count(1..6_000, &match?([stat, stat], rolled(@armour, &1, twice?)))
      end

      assert_in_delta same.(true), 1_500, 150
      assert same.(false) == 0
      for seed <- 1..500, do: assert(length(Enum.uniq(rolled(@three, seed, false))) == 3)
    end

    test "an item without random slots, and one without a number, have none" do
      assert RandomStats.roll(@fixed, 1) == []
      assert RandomStats.roll(999_999_999, 1) == []
      assert RandomStats.roll(@armour, nil) == []
    end

    test "shields have none" do
      assert RandomStats.slots(@shield) == []
      assert RandomStats.roll(@shield, 1) == []

      assert ItemProperties.properties(@shield, nil, nil, nil, 1) ==
               ItemProperties.properties(@shield)
    end
  end

  describe "what the client reads from the message" do
    test "is what was rolled, whatever kind of item it is" do
      for item_id <- [@weapon, @armour, @three, @gadget], seed <- 0..60 do
        item = NetworkItem.from_db(stored(item_id, %{random_seed: seed}))
        assert client_stats(item) == rolled(item_id, seed), "item #{item_id}, number #{seed}"
        refute :none in client_stats(item)
      end
    end

    test "an item players already own, without a number of its own, shows the stats of its row" do
      item = stored(@armour)
      assert client_stats(NetworkItem.from_db(item)) == rolled(@armour, item.id)
      # and the same when it is shown outside the bags
      assert NetworkItem.state_fields(Map.merge(%{circuit: nil, runes: nil}, item)).random_circuit_data ==
               NetworkItem.from_db(item).random_circuit_data
    end

    test "an item with fixed stats is sent as before, and so is a shield" do
      for item_id <- [@fixed, @shield] do
        data = Map.get(NetworkItem.from_db(stored(item_id)), :random_circuit_data, 0)
        assert (data &&& 0x00FF_FFFF_FFFF_FFFF) == 0
      end
    end

    test "stored crafting data comes first" do
      circuit = %{"props" => [34, 0, 0, 0, 0], "mults" => [1.0]}
      with_number = stored(@armour, %{circuit: circuit, random_seed: 1})

      assert (NetworkItem.from_db(with_number).random_circuit_data &&& 0x00FF_FFFF_FFFF_FFFF) ==
               35

      assert ItemProperties.properties(@armour, circuit, nil, nil, 1) ==
               ItemProperties.properties(@armour, circuit)
    end
  end

  describe "the character's stats" do
    test "gain what was rolled and nothing else" do
      for item_id <- [@weapon, @armour, @three], seed <- 0..60 do
        added = added(item_id, seed)
        assert Enum.sort(Map.keys(added)) == Enum.sort(Enum.uniq(rolled(item_id, seed)))
        assert Enum.all?(added, fn {_property, more} -> more > 0.0 end)
      end
    end

    test "one stat in both slots counts for both" do
      # by which slot has it alone: a quarter of the item's budget, and three quarters
      alone = fn slot ->
        Enum.find_value(0..500, fn seed ->
          stats = rolled(@armour, seed)
          if Enum.at(stats, slot) == 34 and stats != [34, 34], do: added(@armour, seed)[34]
        end)
      end

      assert_in_delta alone.(1), 3 * alone.(0), 1.0e-6

      case Enum.find(0..500, &(rolled(@armour, &1) == [34, 34])) do
        nil -> refute RandomStats.same_stat_twice?()
        both -> assert_in_delta added(@armour, both)[34], alone.(0) + alone.(1), 1.0e-6
      end
    end

    test "worn items count with their own number, or their row's" do
      row = stored(@armour, %{id: 77})
      by_number = ItemProperties.sum([%{row | id: 5} |> Map.put(:random_seed, 77)])
      assert ItemProperties.sum([row]) == by_number
      assert by_number == ItemProperties.properties(@armour, nil, nil, nil, 77)
      # an item id alone is an item without a number (a simulated fight's gear)
      assert ItemProperties.sum([@armour]) == ItemProperties.properties(@armour)
    end
  end

  # A rune slot more or less is an item worth more or less: the number of an item does not touch them.
  test "the rune slots of an item are the ones of its row, whatever its number" do
    for item_id <- [@weapon, @armour], id <- 1..40 do
      row = stored(item_id, %{id: id})
      %{slots: slots} = Runecrafting.state(row, nil)
      assert slots != []
      plain = NetworkItem.from_db(row)

      for number <- [0, 1, 77] do
        numbered = Map.put(row, :random_seed, number)
        assert Runecrafting.state(numbered, nil).slots == slots

        assert Runecrafting.kept_runes(numbered, nil) ==
                 %{"slots" => slots, "installed" => List.duplicate(0, length(slots))}

        assert NetworkItem.from_db(numbered).random_glyph_data == plain.random_glyph_data
      end
    end
  end

  describe "a new item" do
    test "with random slots draws a number of its own, and keeps one it brings" do
      numbers = for _ <- 1..50, do: RandomStats.new_item(@armour, %{circuit: nil}).random_seed
      assert Enum.all?(numbers, &(&1 in 0..2_147_483_647))
      assert length(Enum.uniq(numbers)) > 45
      assert RandomStats.new_item(@armour, %{random_seed: 0}) == %{random_seed: 0}
    end

    test "without random slots has none" do
      assert RandomStats.new_item(@fixed) == %{}
      assert RandomStats.new_item(999_999_999) == %{}
    end
  end

  describe "a server whose tables were extracted without the random stats" do
    setup do
      RandomStatTable.take_away()
    end

    test "rolls nothing, and a new item still has its number for when they are there" do
      assert RandomStats.slots(@armour) == []
      assert RandomStats.roll(@armour, 1) == []
      assert RandomStats.circuit_data(@armour, 1) == 0
      item = NetworkItem.from_db(stored(@armour))
      assert (item.random_circuit_data &&& 0x00FF_FFFF_FFFF_FFFF) == 0
      assert ItemProperties.sum([stored(@armour)]) == ItemProperties.properties(@armour)
      assert %{random_seed: number} = RandomStats.new_item(@armour)

      :ets.insert(
        :bezgelor_data_item_random_stats,
        Enum.map(RandomStatTable.rows(), &{&1.id, &1})
      )

      assert [_, _] = RandomStats.roll(@armour, number)
      :ets.delete_all_objects(:bezgelor_data_item_random_stats)
    end

    test "says so in its log when it starts" do
      assert capture_log(&Store.report_no_random_stats/0) =~ "ItemRandomStat.json is missing"
    end
  end

  test "a server that has them says nothing" do
    refute capture_log(&Store.report_no_random_stats/0) =~ "ItemRandomStat"
  end
end
