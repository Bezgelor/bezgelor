defmodule BezgelorWorld.Zone.ArcanusSquadsTest do
  @moduledoc """
  The two squads of Arcanus Base on Farside (GitHub #4414): Millburn, Smallgrove and Harlock for the Exiles, Vita,
  Fifield and Paxton for the Dominion. They go along with players, so the archive of sightings has them all the way
  down the Ravenous Ravine and through Derelict Silo E23, and 160 of them stood there, several side by side. Each
  stands once at a place now, and at every place their quests name.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, Relations}

  @farside 1421
  @exiles [27_367, 27_368, 27_369]
  @dominion [29_318, 29_319, 29_320]
  @squads @exiles ++ @dominion

  # WorldLocation2 of the two bases, of the ravine's camp (radius 160) and of the silo (radius 1,000).
  @exile_base 21_016
  @dominion_base 22_619
  @camp 21_155
  @silo 21_150

  setup do
    instance_id = 886_000 + System.unique_integer([:positive])
    %{zone: start_zone(world_id: @farside, instance_id: instance_id, scripts: nil, load_timeout: 60_000)}
  end

  test "each of the six stands once at a place, and nobody waits inside the silo", %{zone: zone} do
    all = squad(zone, {4200.0, -650.0, -8500.0}, 20_000.0)
    assert Enum.sort(Enum.uniq(for {id, _} <- all, do: id)) == @squads

    for {id, place} = one <- all, {^id, other} = two <- all, one != two do
      assert distance(place, other) > 60.0, "#{id} stands at #{inspect(place)} and at #{inspect(other)}"
    end

    # Nobody stands in another of the squad either.
    for {id, place} <- all, {other_id, other} <- all, id != other_id do
      assert distance(place, other) > 1.5, "#{id} and #{other_id} stand in each other at #{inspect(place)}"
    end

    {silo, radius} = location(@silo)
    assert squad(zone, silo, radius) == []
  end

  test "a player finds all three at the base for Meet the Team", %{zone: zone} do
    # 6149 (Exile) and 6453 (Dominion): one TalkTo step for each of the three.
    for {quest_id, base, members} <- [{6149, @exile_base, @exiles}, {6453, @dominion_base, @dominion}] do
      {:ok, info} = Info.get(quest_id)
      assert Enum.sort(for o <- info.objectives, do: o.data) == members
      {place, _} = location(base)
      assert Enum.sort(for {id, _} <- squad(zone, place, 20.0), do: id) == members
    end
  end

  test "who takes a quest back stands at its hand-in, and the next giver beside them", %{zone: zone} do
    {camp, radius} = location(@camp)
    at_camp = for {id, _} <- squad(zone, camp, radius), do: id

    # "Life Signs Detected", handed in at the camp, and "Secondhand Research", given there and handed in at the base.
    for {found, receiver, research, scientist} <- [{6151, 27_367, 6152, 27_368}, {6455, 29_319, 6456, 29_318}] do
      assert receiver in Relations.receivers(found)
      assert receiver in at_camp
      assert scientist in Relations.givers(research)
      assert scientist in at_camp

      {:ok, %{WorldLocation2IdReceiver: hand_in}} = Store.get_quest(research)
      assert scientist in Relations.receivers(research)
      {place, _} = location(hand_in)
      assert Enum.any?(squad(zone, place, 20.0), &match?({^scientist, _}, &1))
    end
  end

  test "Harlock and Paxton stand where the last quest sends a player to find them", %{zone: zone} do
    # The finding steps of 6159 (Harlock) and 6463 (Paxton), in the control room under the base.
    for {marker, wanted} <- [{22_646, 27_369}, {35_768, 29_320}] do
      {place, _} = location(marker)
      assert [{^wanted, _}] = squad(zone, place, 5.0)
    end
  end

  defp squad(zone, place, range) do
    for id <- @squads, c <- creatures_of(zone, id, place, range), do: {id, c.entity.position}
  end

  defp location(id) do
    {:ok, l} = Store.get_world_location(id)
    {{l.position0, l.position1, l.position2}, l.radius}
  end

  defp distance({x, y, z}, {x2, y2, z2}),
    do: :math.sqrt(:math.pow(x - x2, 2) + :math.pow(y - y2, 2) + :math.pow(z - z2, 2))
end
