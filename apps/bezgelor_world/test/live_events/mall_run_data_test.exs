defmodule BezgelorWorld.LiveEvents.MallRunDataTest do
  @moduledoc """
  The SuperMall's run (world 3094, public event 679) over the data: the instance document places
  the units the run counts, opens and credits, and the event's definition names only objectives and
  creatures the mall really has (`instances/protostar-supermall.json`,
  `public_event_definitions.json`).

  The mall's units come from the data contributed in PR #408 (Quantica), which entries keep their
  basis: a unit the world never places makes the run impossible to finish, which no test of the
  definition alone would show.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent.Definitions

  @mall 3094
  @event 679

  # The units main placed before the run's data arrived: the arrival cast and the ways in and out.
  @standing [68_635, 68_926, 72_563, 72_564, 68_349, 68_270]

  defp doc, do: Instances.for_world(@mall)

  defp spawns, do: Instances.spawns(doc(), :normal)

  # Units no document and no stage places: a script spawns them while its station runs (the Nest Slanks
  # (72562) come out of a pressed nest, `BezgelorWorld.Scripts.Winterfest.FerrisSlanks`).
  @script_spawned [72_562]

  # The instance document's units, plus the ones a stage spawns when it opens (`objective_spawns`):
  # both are placed, one from the start and one when its stage's moment comes.
  defp placed do
    spawned =
      for {_objective, specs} <- Map.get(Definitions.get(@event), :objective_spawns, %{}),
          %{creature_id: creature} <- specs,
          do: creature

    MapSet.new(Enum.map(spawns(), & &1.creature_id) ++ spawned ++ @script_spawned)
  end

  # The Creature2 ids the definition counts, activates or credits.
  defp relied_on(definition) do
    credited =
      definition
      |> Map.get(:credit, %{})
      |> Enum.flat_map(fn {_objective, c} -> c.kill ++ c.activate ++ c.interact end)

    abilities =
      definition
      |> Map.get(:abilities, %{})
      |> Enum.flat_map(fn {_objective, a} -> a.creatures end)

    units =
      definition
      |> Map.get(:units, [])
      |> Enum.flat_map(& &1.creature_ids)

    Enum.uniq(credited ++ abilities ++ units)
  end

  test "the document is the mall main already had, now with the run's units" do
    assert doc()["slug"] == "protostar-supermall"
    assert doc()["world_id"] == @mall
    assert Instances.kind(doc()) == :expedition
    assert Instances.validate(doc()) == []
    assert doc()["public_event_ids"] == [@event]
    assert length(spawns()) > 1_000
  end

  test "every unit the document places has its own id, a position and its basis" do
    ids = Enum.map(doc()["spawns"], & &1["id"])

    assert length(ids) == length(Enum.uniq(ids)), "two spawns share an id"

    for spawn <- doc()["spawns"] do
      assert %{"provenance" => provenance, "basis" => basis} = spawn
      assert provenance in ~w(derived reference guess)
      assert is_binary(basis) and basis != ""
      assert [_, _, _] = spawn["position"]
      assert is_integer(spawn["creature_id"])
    end
  end

  test "the cast and the ways in and out that were already placed stay" do
    ids = placed()

    for id <- @standing, do: assert(id in ids, "creature #{id} left the mall")
  end

  test "every creature the run counts, activates or credits stands in the mall" do
    relied_on(Definitions.get(@event))
    |> tap(&assert(&1 != [], "the 679 definition relies on no unit at all"))
    |> Enum.each(fn id ->
      assert id in placed(),
             "creature #{id} is counted, activated or credited by event #{@event} but the mall places it nowhere"
    end)
  end

  # Units moved on 21 Dec 2026 out of the client's collision geometry, found with the geometry scripts
  # (designed-values.md, "placed mall units stand outside the client's collision geometry"): each
  # stands where the check put it, and its basis says it was moved.
  @moved %{
    "u1358" => [297.171, -860.718, 272.466],
    "u1428" => [343.621, -906.62, 229.14]
  }

  test "the units moved out of the client's geometry stand where the geometry check put them" do
    for {id, position} <- @moved do
      spawn = Enum.find(doc()["spawns"], &(&1["id"] == id))

      assert spawn["position"] == position,
             "#{id} stands at #{inspect(spawn["position"])}, not at #{inspect(position)}"

      assert spawn["basis"] =~ "moved out of the client's geometry on 21 Dec 2026",
             "#{id}'s basis does not say it was moved out of the client's geometry"
    end
  end
end
