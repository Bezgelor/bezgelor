defmodule BezgelorWorld.Script.InstanceEncountersStayInsideTest do
  @moduledoc """
  A creature of an instance document fights by that document wherever it stands: its encounter is bound by its Creature2 id,
  not by its world (`Script.Registry`). So none of them may stand in the open world, where it would hit as hard as in its
  instance. An open-world unit that needs the same looks has a Creature2 row of its own.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Instances, Store}
  alias BezgelorWorld.{DesignedSpawns, LiveEvents}
  alias BezgelorWorld.Script.EncounterSpec

  defp fighters do
    for {source, spec} <- EncounterSpec.load_instance_encounters(),
        into: %{},
        do: {spec.creature_id, source}
  end

  # {world, Creature2} of every unit the captured, the designed and the live events' spawns place.
  defp placed do
    captured =
      for %{world_id: world, creature_spawns: spawns} <- Store.get_all_spawn_zones(),
          %{creature_id: creature} <- spawns,
          do: {world, creature}

    designed =
      for {world, defs} <- DesignedSpawns.all(),
          %{creature_id: creature} <- defs,
          do: {world, creature}

    events =
      for %{id: id} <- LiveEvents.definitions(),
          %{world_id: world, creature_id: creature} <- LiveEvents.event_spawn_defs(id),
          do: {world, creature}

    %{captured: captured, designed: designed, events: events}
  end

  defp outside(placed, fighters) do
    for {world, creature} <- placed,
        source = fighters[creature],
        Instances.for_world(world) == nil,
        uniq: true,
        do: {world, creature, source}
  end

  test "no creature with an instance's encounter stands in the open world" do
    fighters = fighters()
    placed = placed()

    # (every list is really read)
    assert map_size(fighters) > 500

    for {kind, units} <- placed,
        do: assert(length(units) > 100, "#{kind}: #{length(units)} units")

    assert placed |> Map.values() |> Enum.concat() |> outside(fighters) == []
  end

  test "one put into the open world is found, one in its instance is not" do
    fighters = fighters()
    # Bosun Octog: Skullcano is world 1263, Alizar 51.
    assert [{51, 24_486, source}] = outside([{51, 24_486}, {1_263, 24_486}], fighters)
    assert source =~ "skullcano"
  end
end
