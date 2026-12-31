defmodule BezgelorWorld.PublicEvent.RevealDataTest do
  @moduledoc """
  The shipped definitions that reveal an instance's objectives as the group reaches them (`reveal: "area"`, in
  `public_event_dungeons.json`), checked against the client's objective rows:

    * every gated objective (a `bonus` objective that does not open with the event) has a way to open: a
      WorldLocation2 the zone can reach (`PublicEvent.gated/1`), an objective that opens and names it in
      `alongside`, or a script that opens it (`script_activates`); none is left closed for good;
    * an objective an `alongside` entry names opens with its link, never by its place (it is not in `gated/1`),
      and one whose link is open from the start is open from the start;
    * the ids the definitions list are objectives of their event;
    * the Genetic Archives (event 159) opens nothing of its second floor (WorldZone 2769) or of Ohmna's pools (2768)
      on entry, and the Fetid Miscreation's death does not open the Malfunctioning four (2388-2391): the map script
      opens them when the Phageborn Convergence (416) succeeds.

  Needs the client tables (the objective rows, flags and WorldLocation2), so it is not tagged `:no_client_data`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  @revealing [145, 148, 159, 166, 595, 667]

  @ga 159
  @fetid 2433
  @convergence 416
  @malfunctioning [2388, 2389, 2390, 2391]
  @floor_two 2769
  @pools 2768

  defp revealing do
    for {id, d} <- Definitions.all(), Map.get(d, :reveal) == :area, into: %{}, do: {id, d}
  end

  defp start(id) do
    d = Definitions.get(id)
    template = Data.template(id)
    assert template, "event #{id} has no client row"
    {event, _out} = PublicEvent.new(template, d, 0)
    {event, d}
  end

  # The zone opens a gated objective whose WorldLocation2 it can find (its sub-zone or its place).
  defp reachable_place?(location) do
    match?({:ok, %{position0: _}}, BezgelorData.get_world_location(location))
  end

  # The objectives that can open at all: those open from the start, the sequence's steps, the ones a script opens,
  # the gated ones with a place the zone can reach, and, repeatedly, those an objective that can open names in
  # `alongside`.
  defp reachable(event, d) do
    open = for {id, o} <- event.objectives, o.status == :active, do: id
    steps = d |> Map.get(:sequence, []) |> List.flatten()

    placed =
      for %{id: id, location: loc} <- PublicEvent.gated(event), reachable_place?(loc), do: id

    seed = MapSet.new(open ++ steps ++ Map.get(d, :script_activates, []) ++ placed)
    close_alongside(seed, Map.get(d, :alongside, %{}))
  end

  defp close_alongside(set, alongside) do
    more =
      for {from, ids} <- alongside,
          MapSet.member?(set, from),
          id <- ids,
          not MapSet.member?(set, id),
          do: id

    if more == [], do: set, else: close_alongside(MapSet.union(set, MapSet.new(more)), alongside)
  end

  defp zones_of(location) do
    case BezgelorData.get_world_location(location) do
      {:ok, %{worldZoneId: zone}} when is_integer(zone) and zone > 0 -> zone_chain(zone, [])
      _ -> []
    end
  end

  defp zone_chain(zone, acc) when is_integer(zone) and zone > 0 and length(acc) < 16 do
    case BezgelorData.Store.get(:zones, zone) do
      {:ok, %{parent_zone_id: parent}} -> zone_chain(parent, [zone | acc])
      _ -> Enum.reverse([zone | acc])
    end
  end

  defp zone_chain(_zone, acc), do: Enum.reverse(acc)

  test "the instances that reveal their objectives by area are the expected ones" do
    assert revealing() |> Map.keys() |> Enum.sort() == Enum.sort(@revealing)
  end

  test "every gated objective of a revealing instance can open" do
    for id <- Map.keys(revealing()) do
      {event, d} = start(id)
      reachable = reachable(event, d)
      orphans = event.gated |> Enum.reject(&MapSet.member?(reachable, &1)) |> Enum.sort()

      assert orphans == [],
             "event #{id}: gated objectives #{inspect(orphans)} have no place the zone can reach, no objective " <>
               "that opens them (alongside) and no script that opens them (script_activates)"
    end
  end

  test "an objective named in alongside opens with its link, not by its place" do
    for id <- Map.keys(revealing()) do
      {event, d} = start(id)
      alongside = Map.get(d, :alongside, %{})
      linked = alongside |> Map.values() |> List.flatten() |> MapSet.new()

      placed = for %{id: o} <- PublicEvent.gated(event), MapSet.member?(linked, o), do: o

      assert placed == [],
             "event #{id}: linked objectives #{inspect(placed)} would also open by their place"

      # (a link that opens with the event opens what it names with it)
      closed =
        for {from, ids} <- alongside,
            event.objectives[from].status == :active,
            o <- ids,
            event.objectives[o].status == :inactive,
            do: {from, o}

      assert closed == [],
             "event #{id}: open from the start, yet what they name is closed: #{inspect(closed)}"
    end
  end

  test "the objectives a revealing definition names are objectives of its event" do
    for id <- Map.keys(revealing()) do
      {event, d} = start(id)
      alongside = Map.get(d, :alongside, %{})

      named =
        Map.get(d, :at_start, []) ++
          Map.get(d, :script_activates, []) ++
          Map.keys(alongside) ++ List.flatten(Map.values(alongside))

      unknown =
        named |> Enum.reject(&Map.has_key?(event.objectives, &1)) |> Enum.uniq() |> Enum.sort()

      assert unknown == [], "event #{id} names objectives it does not have: #{inspect(unknown)}"
    end
  end

  test "the Genetic Archives opens none of the second floor or the pools on entry" do
    {event, _d} = start(@ga)

    upstairs =
      for {id, o} <- event.objectives,
          o.def.location > 0,
          Enum.any?(zones_of(o.def.location), &(&1 in [@floor_two, @pools])),
          do: id

    # (the second floor's bosses, rooms, Guardians and minibosses, and Ohmna, are all placed there)
    assert length(upstairs) >= 15
    open = for id <- Enum.sort(upstairs), event.objectives[id].status != :inactive, do: id
    assert open == [], "second-floor objectives open on entry: #{inspect(open)}"
  end

  test "the Fetid Miscreation's death does not open the Malfunctioning four; nor does the Convergence by itself" do
    {event, _d} = start(@ga)
    {event, _} = PublicEvent.succeed(event, @fetid, 1_000)
    assert event.objectives[@fetid].status == :succeeded

    opened = for id <- @malfunctioning, event.objectives[id].status != :inactive, do: id
    assert opened == [], "the Fetid Miscreation's death opened #{inspect(opened)}"

    # (the map script opens them when 416 succeeds, `GeneticArchives.on_public_event_objective/5`)
    {event, _} = PublicEvent.succeed(event, @convergence, 2_000)

    assert for(id <- @malfunctioning, do: event.objectives[id].status) == [
             :inactive,
             :inactive,
             :inactive,
             :inactive
           ]

    {event, _} = PublicEvent.activate(event, hd(@malfunctioning), 3_000)
    assert event.objectives[hd(@malfunctioning)].status == :active
  end
end
