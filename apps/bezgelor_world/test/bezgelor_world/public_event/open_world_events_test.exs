defmodule BezgelorWorld.PublicEvent.OpenWorldEventsTest do
  @moduledoc """
  The open-world events generated from the client tables (`public_event_open_world.json`,
  `tools/research/open_world_events.py`): every definition loads, everything it names resolves in the client
  tables, and the pure engine can play each one from its start to a success.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: EventData
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  @file_name "public_event_open_world.json"
  @other_files ~w(public_event_definitions.json public_event_expeditions.json public_event_pvp.json public_event_dungeons.json)

  defp read(file) do
    :bezgelor_data
    |> :code.priv_dir()
    |> Path.join("data/" <> file)
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("events")
  end

  defp generated, do: read(@file_name)

  test "the file has events and each carries provenance and basis" do
    events = generated()
    assert length(events) >= 40

    for e <- events do
      assert e["provenance"] in ["reference", "derived", "guess"], "event #{e["id"]}"
      assert is_binary(e["basis"]) and String.length(e["basis"]) > 40, "event #{e["id"]}: basis"
    end
  end

  test "an event is defined once, here or in the hand-written and instanced files" do
    mine = Enum.map(generated(), & &1["id"])
    assert mine == Enum.uniq(mine)

    others = for f <- @other_files, e <- read(f), do: e["id"]
    assert others -- Enum.uniq(others) == []
    assert MapSet.disjoint?(MapSet.new(mine), MapSet.new(others))

    # every one is served by Definitions.all/0
    all = Definitions.all()
    for id <- mine, do: assert(Map.has_key?(all, id), "event #{id}")
  end

  test "each event is a PublicEvent row of type 0 on a map a player walks, and starts in its own world" do
    for e <- generated() do
      template = EventData.template(e["id"])
      assert template, "event #{e["id"]} is in the client table"
      assert template.type == 0, "event #{e["id"]}: open world (type 0)"
      assert {:ok, %{type: 0}} = BezgelorData.Store.get_world(template.world_id), "event #{e["id"]}: world #{template.world_id}"
      assert [x, y, z] = e["anchor"]
      assert is_number(x) and is_number(y) and is_number(z)
      assert e["radius"] >= 50 and e["radius"] <= 300
      assert get_in(e, ["start", "kind"]) in ["proximity", "zone"], "event #{e["id"]}"
    end
  end

  test "everything a definition names resolves: objectives of the event, creatures, the zone of a zone start" do
    for e <- generated() do
      template = EventData.template(e["id"])
      ids = MapSet.new(template.objectives, & &1.id)
      name = "event #{e["id"]}"

      named =
        List.flatten(e["sequence"] || []) ++
          (e["may_fail"] || []) ++
          (e["not_required"] || []) ++
          (e["enter"] || []) ++
          Enum.map(e["units"] || [], & &1["objective"]) ++
          Enum.map(Map.keys(e["objective_spawns"] || %{}), &String.to_integer/1) ++
          Enum.map(Map.keys(e["counts"] || %{}), &String.to_integer/1) ++
          Enum.map(Map.keys(e["credit"] || %{}), &String.to_integer/1)

      for id <- named, do: assert(MapSet.member?(ids, id), "#{name}: objective #{id} belongs to the event")

      creatures =
        Enum.flat_map(e["units"] || [], & &1["creature_ids"]) ++
          for({_, specs} <- e["objective_spawns"] || %{}, s <- specs, do: s["creature_id"]) ++
          for({_, c} <- e["credit"] || %{}, kind <- ["kill", "activate", "interact"], id <- c[kind] || [], do: id)

      for id <- creatures, do: assert({:ok, _} = BezgelorData.get_creature(id), "#{name}: Creature2 #{id}")

      for {_, specs} <- e["objective_spawns"] || %{}, s <- specs do
        assert s["count"] in 1..40, "#{name}: spawn count"
      end

      # an `enter` objective is completed by being in its WorldLocation2
      for id <- e["enter"] || [] do
        o = Enum.find(template.objectives, &(&1.id == id))
        assert o.location > 0 and match?({:ok, _}, BezgelorData.get_world_location(o.location)), "#{name}: enter #{id}"
      end

      if get_in(e, ["start", "kind"]) == "zone" do
        zone_id = get_in(e, ["start", "zone_id"])
        assert {:ok, _} = BezgelorData.get_zone(zone_id), "#{name}: WorldZone #{zone_id}"
        assert e["scope"] == "zone", "#{name}: a zone start takes the zone's players"
      end
    end
  end

  test "the parsed definitions keep what the file says" do
    for e <- generated() do
      d = Definitions.get(e["id"])
      assert d.start.kind == String.to_existing_atom(e["start"]["kind"])
      assert d.cooldown_ms == e["cooldown_ms"]
      assert d.scope == (if e["scope"] == "zone", do: :zone, else: :area)
      assert d.sequence == (e["sequence"] || [])
      assert map_size(d.credit) == map_size(e["credit"] || %{})
    end
  end

  # An Exterminate objective whose text names no creature takes the units Jabbithole's players recorded in its
  # event (public_event_units_reference.json): the weakest kind is the one the event spawns, not the camp's boss.
  test "Meteorite Crash spawns Starfell Scuttlers, the kind Jabbithole recorded, for \"Destroy the strange Meteorite Creatures\"" do
    e = Enum.find(generated(), &(&1["id"] == 254))
    assert [%{"creature_id" => 36_770, "count" => 6}] = e["objective_spawns"]["1004"]
    assert e["basis"] =~ "Jabbithole recorded"
  end

  # The three Hidden Mines of Algoroc record each other's units: a word of the text picks among them, and a text
  # that names none of them keeps the creature of its word.
  test "the Hidden Mines of Algoroc spawn the kind their text names" do
    spawns = fn id, objective ->
      e = Enum.find(generated(), &(&1["id"] == id))
      Enum.map(e["objective_spawns"][objective], & &1["creature_id"])
    end

    # "Exterminate Marauders": none of the recorded kinds is a marauder; the Marauder Electroscanner.
    assert spawns.(262, "1020") == [34_966]
    # "Exterminate Skeech": the Duskfall Scratcher (a Skeech), not the Duskfall Gnasher (a skug).
    assert spawns.(263, "1021") == [20_978]
    # "Exterminate Augmented Creatures": an Augmented Rockhound, not a skug.
    assert spawns.(264, "1022") == [21_003]
  end

  test "an objective a captured creature's name settles keeps it (Elder Stalagmight)" do
    e = Enum.find(generated(), &(&1["id"] == 255))
    refute e["basis"] =~ "Jabbithole"
  end

  # A KillEventObjectiveUnit counts only the units spawned for it (`PublicEvent.unit_killed/6`), so two such objectives
  # cannot share one: the Ward of the Maker (701) has four, with a womb on each one's marker.
  test "every step that wants its own unit dead has one" do
    for e <- generated(),
        o <- EventData.template(e["id"]).objectives,
        o.type in [:kill_event_objective_unit, :kill_cluster_event_objective_unit],
        o.category == :main do
      own =
        Map.has_key?(e["objective_spawns"] || %{}, Integer.to_string(o.id)) or
          Enum.any?(e["units"] || [], &(&1["objective"] == o.id)) or
          get_in(e, ["credit", Integer.to_string(o.id), "kill"]) not in [nil, []]

      assert own, "event #{e["id"]}: objective #{o.id} has no unit of its own"
    end

    maker = Enum.find(generated(), &(&1["id"] == 701))["objective_spawns"]

    for {id, location} <- [{"4514", 48_949}, {"4521", 48_950}, {"4522", 48_951}, {"4523", 48_952}] do
      assert [%{"creature_id" => 68_251, "offset" => [x, _, z]}] = maker[id]
      {:ok, at} = BezgelorData.get_world_location(location)
      {:ok, centre} = BezgelorData.get_world_location(48_946)
      assert_in_delta x, at.position0 - centre.position0, 0.1
      assert_in_delta z, at.position2 - centre.position2, 0.1
    end
  end

  # "Kill the invading Groundswell Fodder in Tempest Refuge": Creature2 19286 is described as the event's Groundswell
  # Fodder. The word "groundswell" alone names the camp on the hill and the drills, props nobody can attack.
  test "Tempest Refuge Invasion spawns the Groundswell Fodder its text names, two for each drill" do
    e = Enum.find(generated(), &(&1["id"] == 43))
    refute e["units"]

    assert [_, _, _] = specs = e["objective_spawns"]["52"]

    assert Enum.all?(
             specs,
             &match?(%{"creature_id" => 19_286, "count" => 2, "radius" => 3.0}, &1)
           )
  end

  describe "the pure engine plays each event from its start to a success" do
    for e <- Jason.decode!(File.read!(Path.join(Application.app_dir(:bezgelor_data, "priv/data"), "public_event_open_world.json")))["events"] do
      @event_id e["id"]
      test "event #{e["id"]} #{e["name"]}" do
        e = play(@event_id)
        states = for {id, o} <- Enum.sort(e.objectives), do: {id, o.status, o.count}
        assert e.status == :success, "event #{@event_id} cannot be played to a success: #{inspect(states)}"
      end
    end
  end

  # Drive the event with the inputs its objectives wait for: timers run out, counts are credited, units appear and
  # die. Returns the event's status after at most a few rounds per objective.
  defp play(id) do
    template = EventData.template(id)
    definition = Definitions.get(id)
    {event, out} = PublicEvent.new(template, definition, 0)
    player = %{guid: 1, character_id: 1, name: "T", class: 1, path: 0, level: 3}
    {event, _} = PublicEvent.join(event, player, 0)
    event = spawn_units(event, out, 0)
    {event, _now} =
      Enum.reduce_while(1..(2 * length(template.objectives) + 4), {event, 1_000}, fn _round, {e, now} ->
        if e.status != :active, do: {:halt, {e, now}}, else: {:cont, {step(e, now), now + 3_600_000}}
      end)

    event
  end

  defp step(e, now) do
    active = for {_id, o} <- e.objectives, o.status == :active, do: o

    Enum.reduce(active, e, fn o, e ->
      o = e.objectives[o.id]

      cond do
        e.status != :active or o.status != :active ->
          e

        o.def.type == :timed_win ->
          {e, _} = PublicEvent.tick(e, now + o.def.failure_ms + o.activated_at, %{})
          e

        o.def.type == :participants_in_trigger_volume ->
          {e, _} = PublicEvent.tick(e, now, %{o.id => 1})
          e

        PublicEvent.required(o) == 0 ->
          # a count-less objective (Exterminate): its units appear and die
          unit = 0x7000_0000 + o.id
          {e, _} = PublicEvent.add_unit(e, unit, o.id, %{creature_id: 1})
          {e, _} = PublicEvent.unit_killed(e, unit, 1, [], 1, now)
          e

        true ->
          {e, _} = PublicEvent.advance(e, o.id, PublicEvent.required(o), now, 1)
          e
      end
    end)
  end

  # (units the definition spawns are not needed by the engine to count, only for count-less objectives, see step/2)
  defp spawn_units(e, _out, _now), do: e
end
