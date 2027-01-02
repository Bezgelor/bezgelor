defmodule BezgelorData.AdventureLootTest do
  @moduledoc """
  The gear of each veteran adventure. The items are checked against the client's item table, the stages against the public
  events each adventure's own document plays (`Instances`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{AdventureLoot, Instances, Loot}

  @war_of_the_wilds 1393
  @siege 1233
  @crimelords 1323
  @malgrave 1181
  @bay_of_betrayal 3176
  @worlds [@war_of_the_wilds, @siege, @crimelords, @malgrave, @bay_of_betrayal]
  @hycrest 1149

  @classes [1, 2, 3, 4, 5, 7]
  @warrior 1
  # Item2FamilyId, ItemQuality (excellent, the blue one)
  @weapon 2
  @blue 4

  defp ids(items), do: Enum.map(items, & &1.id)
  defp doc(world), do: Instances.for_world(world)["adventure"]

  defp event_ids(world),
    do: world |> doc() |> Map.fetch!("events") |> Map.keys() |> Enum.map(&String.to_integer/1)

  test "the five adventures have items, each of them in one adventure only" do
    assert Enum.sort(AdventureLoot.worlds()) == Enum.sort(@worlds)
    for world <- @worlds, do: assert(AdventureLoot.items(world) != [], "world #{world}")
    all = Enum.flat_map(@worlds, &ids(AdventureLoot.items(&1)))
    assert all == Enum.uniq(all)
  end

  test "all are blue pieces of item level 68 or 70, and none is in the open world's gear" do
    for world <- @worlds, item <- AdventureLoot.items(world) do
      assert item.quality_id == @blue, "item #{item.id}"
      assert item.power_level in [68, 70], "item #{item.id}: #{item.power_level}"
      assert Loot.gear_item(item.id) == nil, "item #{item.id}"
    end
  end

  # (the client has no sword of these levels for the Malgrave Trail)
  test "every class has a weapon and other gear in every adventure, but for a Warrior's weapon in Malgrave" do
    for world <- @worlds, class <- @classes do
      items = AdventureLoot.items_for(world, class)
      weapon? = Enum.any?(items, &(&1.family_id == @weapon))

      assert weapon? == ({world, class} != {@malgrave, @warrior}),
             "world #{world}, class #{class}"

      assert Enum.any?(items, &(&1.family_id != @weapon)), "world #{world}, class #{class}"
      assert AdventureLoot.items_for(world, {class, 167}) == items
      assert ids(items) -- ids(AdventureLoot.items(world)) == []
      assert length(items) < length(AdventureLoot.items(world))
    end
  end

  test "each weapon is for one class" do
    for world <- @worlds, %{family_id: @weapon} = item <- AdventureLoot.items(world) do
      assert [_] = Enum.filter(@classes, &(item in AdventureLoot.items_for(world, &1))),
             "item #{item.id}"
    end
  end

  test "without a class, and in any other world, there is nothing" do
    for world <- @worlds, do: assert(AdventureLoot.items_for(world, nil) == [])

    for world <- [@hycrest, 382, 0, nil] do
      assert AdventureLoot.items(world) == []
      assert AdventureLoot.items_for(world, 1) == []
      assert AdventureLoot.stages(world) == []
      refute AdventureLoot.stage?(world, 158)
      refute AdventureLoot.main?(world, 158)
      refute AdventureLoot.veteran_only?(world)
      refute AdventureLoot.from_fight?(world, 67_577)
    end
  end

  test "the Siege's stages are its rounds: every division event" do
    assert Enum.sort(AdventureLoot.stages(@siege)) == Enum.sort(event_ids(@siege))
    sides = for {_, side} <- doc(@siege)["sides"], do: side["main_event"]
    assert Enum.all?(sides, &AdventureLoot.main?(@siege, &1))

    for event <- [doc(@siege)["regroup_event"], doc(@siege)["position_event"] | sides],
        do: refute(AdventureLoot.stage?(@siege, event))
  end

  test "the Malgrave Trail's stages are its destinations, four for each of five legs" do
    %{"nodes" => nodes, "intro_event" => intro, "main_event" => main} = doc(@malgrave)

    destinations =
      for {_, %{"event" => event} = node} when event not in [nil, intro] <- nodes,
          do: {event, node["stage"]}

    assert Enum.sort(AdventureLoot.stages(@malgrave)) ==
             destinations |> Enum.map(&elem(&1, 0)) |> Enum.sort()

    assert destinations |> Enum.frequencies_by(&elem(&1, 1)) |> Map.values() == [4, 4, 4, 4, 4]
    assert AdventureLoot.main?(@malgrave, main)
    # (the introduction, the road, the camp, the flights, the adventure itself)
    for event <- [intro, 28, 239, 45, main], do: refute(AdventureLoot.stage?(@malgrave, event))
  end

  test "Crimelords' stages are its rounds and finales, not the introduction or what is played in between" do
    %{
      "intro_event" => intro,
      "defend_event" => defend,
      "interludes" => interludes,
      "main_event" => main
    } = doc(@crimelords)

    between =
      for id <- event_ids(@crimelords),
          inspect(interludes, limit: :infinity) =~ ~r/\b#{id}\b/,
          do: id

    assert Enum.sort(between -- [defend]) == [308, 309, 313, 320, 321]

    assert Enum.sort(AdventureLoot.stages(@crimelords)) ==
             Enum.sort(event_ids(@crimelords) -- [intro | between])

    assert AdventureLoot.main?(@crimelords, main)
    refute AdventureLoot.stage?(@crimelords, main)
  end

  test "Bay of Betrayal has one stage, the adventure itself; War of the Wilds has control points to hold, and no event" do
    main = doc(@bay_of_betrayal)["main_event"]
    assert AdventureLoot.stages(@bay_of_betrayal) == [main]
    assert AdventureLoot.stage?(@bay_of_betrayal, main)
    assert AdventureLoot.main?(@bay_of_betrayal, main)

    main = doc(@war_of_the_wilds)["main_event"]
    assert AdventureLoot.stages(@war_of_the_wilds) == []
    refute AdventureLoot.stage?(@war_of_the_wilds, main)
    assert AdventureLoot.main?(@war_of_the_wilds, main)
    # (the group has the first from the start; all can be reached)
    held = AdventureLoot.held(@war_of_the_wilds)
    totems = length(doc(@war_of_the_wilds)["places"]["totems"])
    assert length(held) == 3 and Enum.all?(held, &(&1 in 2..totems))
    for world <- [0 | @worlds -- [@war_of_the_wilds]], do: assert(AdventureLoot.held(world) == [])

    for trial <- [672, 674, 675, 676, 695],
        do: refute(AdventureLoot.stage?(@bay_of_betrayal, trial))
  end

  test "only Bay of Betrayal gives its items from its fights, and not from Calidor's" do
    [calidor] =
      for %{"name" => "Calidor" <> _} = e <- Instances.for_world(@bay_of_betrayal)["encounters"],
          do: e["creature_id"]["normal"]

    refute AdventureLoot.from_fight?(@bay_of_betrayal, calidor)

    for %{"role" => "rival", "creature_id" => %{"normal" => id}} <-
          Instances.for_world(@bay_of_betrayal)["units"],
        do: assert(AdventureLoot.from_fight?(@bay_of_betrayal, id))

    for world <- @worlds -- [@bay_of_betrayal],
        do: refute(AdventureLoot.from_fight?(world, 67_577))

    assert Enum.filter(@worlds, &AdventureLoot.veteran_only?/1) == [@bay_of_betrayal]
  end
end
