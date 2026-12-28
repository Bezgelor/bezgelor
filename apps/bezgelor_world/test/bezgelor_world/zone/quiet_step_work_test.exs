defmodule BezgelorWorld.Zone.QuietStepWorkTest do
  @moduledoc """
  The work a player's step does in world 51 where nothing can happen: open ground far from every
  pass-through unit, walk-in portal and Eldan Teleporter pad, by a player with no pending cast and in
  no duel. A step there can cross, fire, interrupt or log nothing, so it needs none of the per-unit or
  per-pad tests, nor the checks that only a pending cast or a duel needs.

  The place is chosen here from the zone's units and pads and the teleporter data file, by plain
  distance: nothing of any kind within the widest trigger's radius plus 100 m. The work is counted with
  the runtime's call counters on functions that v1.2.6 already had, so the same test runs on v1.2.6.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PortalPads}

  @moduletag timeout: 600_000
  @world 51
  @steps 10

  defp radius({:sphere, radius}), do: radius / 1
  defp radius({radius, _height}), do: radius / 1

  # {x, z, radius} of every Eldan Teleporter pad of world 51 and of the map markers they name, from the
  # data files.
  defp teleporter_triggers do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/eldan_teleporters.json")
    %{"teleporters" => pads} = path |> File.read!() |> Jason.decode!()

    for %{"from" => %{"world_id" => @world, "position" => [x, _y, z]}} = pad <- pads,
        radius = (pad["radius"] || 4.0) / 1,
        trigger <- [{x / 1, z / 1, radius} | marker(pad, radius)],
        do: trigger
  end

  defp marker(%{"from_marker" => id}, radius) when is_integer(id) and id > 0 do
    case BezgelorData.Store.get(:world_locations, id) do
      {:ok, %{worldId: @world, position0: x, position2: z}} -> [{x / 1, z / 1, radius}]
      _ -> []
    end
  end

  defp marker(_pad, _radius), do: []

  # A place with nothing within the widest trigger's radius plus 100 m: every step of the walk from it
  # stays further than that from every unit and pad.
  defp quiet_place(state) do
    things =
      for({{x, _, z}, {_, _, trigger}} <- state.inert_units, do: {x, z, radius(trigger)}) ++
        for(
          %{position: {x, _, z}} = pad <- state.portal_pads,
          do: {x, z, (pad.radius || 4.0) / 1}
        ) ++
        teleporter_triggers()

    clear = (things |> Enum.map(&elem(&1, 2)) |> Enum.max()) + 100.0 + @steps * 2.0
    {xs, zs} = {Enum.map(things, &elem(&1, 0)), Enum.map(things, &elem(&1, 1))}

    place =
      Enum.find_value(
        for(
          x <- Enum.take_every(trunc(Enum.min(xs))..trunc(Enum.max(xs)), 25),
          z <- Enum.take_every(trunc(Enum.min(zs))..trunc(Enum.max(zs)), 25),
          do: {x / 1, z / 1}
        ),
        fn {x, z} = place ->
          if Enum.all?(things, fn {tx, tz, _} ->
               :math.sqrt((tx - x) ** 2 + (tz - z) ** 2) > clear
             end),
             do: place
        end
      )

    assert place, "no open ground in world #{@world}"
    {length(state.inert_units), length(state.portal_pads), place}
  end

  # Start world 51 with one player on open ground, take two steps there (the first step after an arrival
  # is never quiet), and give the walk ahead.
  defp quiet_walk(_context) do
    instance = 900 + rem(System.unique_integer([:positive]), 90)
    zone = {@world, instance}

    {:ok, zpid} =
      InstanceSupervisor.start_instance(@world, instance, %{id: @world, name: "Quiet step"})

    on_exit(fn -> InstanceSupervisor.stop_instance(@world, instance) end)

    {units, pads, {x, z}} = quiet_place(:sys.get_state(zpid, 300_000))
    assert units > 0 and pads > 0
    y = -1_000.0

    conn =
      spawn_link(fn -> Stream.repeatedly(fn -> receive do: (_ -> :ok) end) |> Stream.run() end)

    player = %Entity{
      guid: EntityId.player(91_002),
      type: :player,
      name: "Tester",
      level: 9,
      position: {x, y, z},
      rotation: {0.0, 0.0, 0.0},
      health: 1_000_000,
      max_health: 1_000_000
    }

    character = %{
      id: 91_002,
      name: "Tester",
      race: 1,
      sex: 0,
      class: 1,
      level: 9,
      faction_id: 167
    }

    :ok = Instance.enter(zone, player, character, conn)
    step(zone, player.guid, {x + 1.0, y, z})
    step(zone, player.guid, {x + 2.0, y, z})

    %{zone: zone, guid: player.guid, walk: for(i <- 2..(@steps + 1), do: {x + i * 2.0, y, z})}
  end

  defp step(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    Instance.player_position(zone, guid)
  end

  # How many times `mfa` ran during the walk, in any process.
  defp calls(%{zone: zone, guid: guid, walk: walk}, {module, _, _} = mfa) do
    Code.ensure_loaded!(module)
    :erlang.trace_pattern(mfa, true, [:local, :call_count])

    try do
      Enum.each(walk, &step(zone, guid, &1))
      {:call_count, count} = :erlang.trace_info(mfa, :call_count)
      count
    after
      :erlang.trace_pattern(mfa, false, [:local, :call_count])
    end
  end

  setup :quiet_walk

  test "a step on open ground tests no pass-through unit", context do
    # The per-unit filter of the zone's pass-through units (`Zone.Instance`), run for each unit a step
    # could cross.
    assert calls(context, {Instance, :touch_open?, 1}) == 0
  end

  test "a step on open ground tests no walk-in portal", context do
    # The crossing test of each walk-in portal of the zone (`Zone.PortalPads`).
    assert calls(context, {PortalPads, :crossed?, 3}) == 0
  end

  test "a step on open ground reads no Eldan Teleporter pad", context do
    # The zone's live pads, read for the fall check and the pad check of every step (`Zone.TeleporterHooks`).
    assert calls(context, {Teleporters, :live, 1}) == 0
  end
end
