defmodule BezgelorWorld.LiveEvents.MallRunDefinitionTest do
  @moduledoc """
  The SuperMall's public event 679 (`public_event_definitions.json`): the run of the stations as a
  `sequence`, the timed bonuses beside the steps (`alongside`, `succeed_with`), the three objectives
  whose ability credits them (`abilities`) and what else counts (`credit`).

  Main had no definition for 679; the client's rows give the objectives, and this file says how they
  run. Its objectives must be the event's own, and every creature it names must exist.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Instances
  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.PublicEvent.Definitions

  @mall 3094
  @event 679

  # The first step: entering the mall gathers the group at the greeter.
  @greeter 4388
  # The step whose success ends the run (the completes-the-event flag).
  @last 4577

  setup do
    Definitions.reload()
    :ok
  end

  defp definition, do: Definitions.get(@event)

  defp objectives do
    Data.template(@event).objectives |> Enum.map(& &1.id) |> MapSet.new()
  end

  test "the mall has a definition for its event, started by its map script at an arrival, for the instance" do
    assert definition().id == @event
    assert definition().start.kind == :script
    assert definition().scope == :instance
    assert is_binary(definition().label) and definition().label != ""
  end

  test "the run starts at the greeter and ends with the last station" do
    assert [[@greeter] | _] = definition().sequence
    assert [[@last]] == Enum.take(definition().sequence, -1)
  end

  test "every objective it names is the event's own" do
    known = objectives()

    named =
      definition().sequence
      |> List.flatten()
      |> Kernel.++(Map.keys(definition().alongside))
      |> Kernel.++(Enum.flat_map(definition().alongside, fn {_id, ids} -> ids end))
      |> Kernel.++(Map.keys(definition().succeed_with))
      |> Kernel.++(Enum.flat_map(definition().succeed_with, fn {_id, ids} -> ids end))
      |> Kernel.++(Map.keys(definition().credit))
      |> Kernel.++(Map.keys(definition().abilities))
      |> Enum.uniq()

    for id <- named, do: assert(id in known, "objective #{id} is not event #{@event}'s")
  end

  test "the timed bonuses open with their step and succeed with it" do
    alongside = definition().alongside
    succeed_with = definition().succeed_with

    # (the first station's timed bonus: open with it, done in time)
    assert 4543 in Map.get(alongside, 4476, [])
    assert 4543 in Map.get(succeed_with, 4476, [])

    # (the Doorbuster's clock: its script opens it eight seconds into the first store, so it is offered with
    # that store and not opened beside it, and it succeeds with the last store)
    assert 4559 in Map.get(definition().offers, 4502, [])
    refute 4559 in Map.get(alongside, 4502, [])
    assert 4559 in Map.get(succeed_with, 4505, [])
  end

  test "the three abilities name a spell and the creatures it counts on" do
    abilities = definition().abilities

    assert %{spell4_id: 78_051, creatures: [68_863]} = abilities[4480]
    assert %{spell4_id: 78_051, creatures: [68_831]} = abilities[4647]
    assert %{spell4_id: 80_344, creatures: [68_226]} = abilities[4581]

    for {_id, %{spell4_id: spell}} <- abilities do
      assert {:ok, _} = BezgelorData.Store.get(:spells, spell)
    end
  end

  test "the units the credit rules name stand in the mall" do
    spawned =
      for {_objective, specs} <- Map.get(definition(), :objective_spawns, %{}),
          %{creature_id: creature} <- specs,
          do: creature

    placed =
      Instances.spawns(Instances.for_world(@mall), :normal)
      |> Enum.map(& &1.creature_id)
      |> Kernel.++(spawned)
      |> MapSet.new()

    for {_objective, credit} <- definition().credit,
        id <- credit.kill ++ credit.activate ++ credit.interact do
      assert id in placed, "creature #{id} stands nowhere in the mall"
    end
  end

  test "the other public events keep their definitions alongside the mall" do
    file =
      :bezgelor_data
      |> :code.priv_dir()
      |> Path.join("data/public_event_definitions.json")
      |> File.read!()
      |> Jason.decode!()

    # Keep the original definitions and Exo-Lab 14 (245). A fixed count would reject
    # a new event but miss one that replaces an existing event.
    existing =
      [49, 96, 100, 142, 147, 150, 154, 163, 169, 177, 245, 252] ++
        [372, 437, 491, 586, 590, 593, 641, 847, 852, 855, 870]

    ids = Enum.map(file["events"], & &1["id"])
    assert existing -- ids == []
    assert [%{"id" => 154} | _] = file["events"]
    assert @event in ids
    assert ids == Enum.uniq(ids)

    # Check every other definition, including future additions. 733 and 776 are Snowtron Smash.
    for event <- file["events"], event["id"] not in [@event, 733, 776] do
      assert Definitions.get(event["id"]).name == event["name"],
             "definition #{event["id"]} changed"

      assert Definitions.get(event["id"]).sequence == (event["sequence"] || []),
             "definition #{event["id"]} changed"
    end
  end
end
