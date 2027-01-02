defmodule BezgelorWorld.Path.FarsideSideMissionsTest do
  @moduledoc """
  The challenge and the path missions of Farside's Dominion half that could not be begun, because the unit that stood there
  was the Exiles' one of the same name (`BezgelorWorld.FarsideTwinsTest`): "Hot Feet" (954, its Fire Motes), the
  Scientist's "Desert Adaptation" (2280, its microscope) and "Datacube Decryption" (2241, two of its cubes), and the
  Settler's depots ("Civil Service: Farside of the Moon", 3117). Each is played for the Dominion, and the Exiles' own one
  beside it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.ClientGate

  import BezgelorWorld.ScriptCase,
    only: [
      activity: 2,
      await_packet: 2,
      await_spell_start: 1,
      collect_packets: 1,
      connection: 0,
      creatures_of: 4,
      enter: 3,
      eventually: 2,
      start_zone: 1
    ]

  alias BezgelorData.{Lore, Paths, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{Challenge, Inventory}
  alias BezgelorWorld.Path.{MemoryStore, Settler}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 240_000

  @farside 1421
  @exile 167
  @dominion 166
  @settler 1
  @scientist 2
  @patience 20_000
  # Farside, and in it the moon, the bio-domes and the Alpha Complex, which "Hot Feet" is restricted to.
  @surface 936
  @moon 1412
  @domes 1413
  @alpha_complex 2040

  setup_all do
    {:ok,
     zone:
       start_zone(
         world_id: @farside,
         instance_id: 885_000 + System.unique_integer([:positive]),
         load_timeout: 120_000
       )}
  end

  # {challenge, side, its Fire Mote}
  for {challenge, faction, mote} <- [{954, @dominion, 45_271}, {952, @exile, 45_263}] do
    test "Hot Feet (#{challenge}) counts the Fire Motes of its own hall", %{zone: zone} do
      challenge = unquote(challenge)
      at = location(Challenge.info(challenge).indicator)
      {_id, guid} = player(zone, at, unquote(faction), 0, @alpha_complex)

      motes = creatures_of(zone, unquote(mote), at, 200.0)
      # the first medal's count
      assert length(motes) >= hd(Challenge.info(challenge).tiers)
      # as walking into the hall, or the log's button, begins it
      assert activity(zone, {:challenge, guid, :activate, challenge, 1}) == :ok

      for {mote, n} <- motes |> Enum.take(3) |> Enum.with_index(1) do
        Instance.player_moved(zone, guid, mote.entity.position, nil)
        _ = Instance.info(zone)
        assert_offered(zone, guid, mote)
        Instance.activate_unit(zone, guid, mote.entity.guid, :cast, n)
        # the client's tapping game, begun and won
        {:ok, cast, _} =
          44_314 |> await_spell_start() |> PacketReader.new() |> PacketReader.read_uint32()

        Instance.client_side_interaction(zone, guid, cast, 3)
        Instance.client_side_interaction(zone, guid, cast, 1)

        assert eventually(fn -> count(zone, guid, challenge) == n end, @patience),
               "mote #{n}: #{inspect(count(zone, guid, challenge))}"
      end
    end
  end

  # {mission, side, its microscope}
  for {mission, faction, microscope} <- [{2280, @dominion, 49_451}, {2272, @exile, 39_470}] do
    test "Desert Adaptation (#{mission}) is done at its side's own microscope", %{zone: zone} do
      mission = unquote(mission)
      at = location(Paths.mission(mission).worldLocation2Id00)
      {_id, guid} = player(zone, at, unquote(faction), @scientist, @domes)

      assert [unit] = creatures_of(zone, unquote(microscope), at, 5.0)

      refute unit.entity.guid in Instance.hidden_units(zone, guid),
             "the client is not shown #{unquote(microscope)}"

      Instance.activate_unit(zone, guid, unit.entity.guid, :plain)

      {:ok, _unit, r} =
        :server_path_scientist_experimentation_invoke
        |> await_packet(@patience)
        |> PacketReader.new()
        |> PacketReader.read_bits(32)

      {:ok, code, _} = PacketReader.read_bytes(r, 16)
      Instance.path_mission(zone, guid, {:attempt_experiment, code})
      assert %{completed: true} = await_mission(mission)
    end
  end

  # Datacube.datacubeFactionEnum gives a cube to one side or to both. The client counts for a player the cubes of the
  # zone that are for that player's side (GetNumNeeded, 0x14056d330, over the list 0x1404a8d30 fills): on Farside fifteen
  # of the nineteen for each side, eleven for both and four of its own.
  for {faction, side} <- [{@dominion, 2}, {@exile, 1}] do
    test "Datacube Decryption (2241) is done with the cubes of side #{side}", %{zone: zone} do
      {id, guid} = player(zone, location(19_326), unquote(faction), @scientist, @domes)

      cubes =
        for {unit, cube} <- Paths.datacube_creatures(),
            {:ok, row} <- [Store.get(:datacubes, cube)],
            row.worldZoneId == @surface and row.datacubeTypeEnum == 0,
            do: {unit, row}

      {own, other} =
        Enum.split_with(cubes, fn {_, row} -> Lore.for_faction?(row, unquote(side)) end)

      assert {length(own), length(other)} == {15, 4}

      # The other side's counts for nothing.
      for {unit, _} <- other, do: press(zone, guid, unit)
      assert mission_count(id, 2241) == 0

      for {{unit, _}, n} <- Enum.with_index(own, 1) do
        press(zone, guid, unit)
        assert %{state: _, flags: ^n, completed: completed} = await_mission(2241)
        assert completed == (n == 15), "#{n} of 15"
      end
    end
  end

  # Until 2027-01-01 the mission asked for the other side's four as well: who had found all of their own waited for good.
  test "a player who has found every cube of their side before is done when they come back", %{
    zone: zone
  } do
    saved = %{mission_id: 2241, completed: false, state_flags: 2}
    at = location(19_326)

    for {found, done} <- [{15, true}, {14, false}] do
      {id, _guid} =
        player(zone, at, @exile, @scientist, @domes, Map.put(saved, :objective_flags, found))

      assert %{completed: ^done, objective_flags: ^found} = MemoryStore.dump(id).missions[2241]
    end
  end

  test "an admin completes it for a player who is away with the cubes of their side" do
    {_account, %{id: id}} =
      account_with_character(level: 50, faction_id: @exile, world_id: @farside)

    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    assert BezgelorWorld.Path.Admin.complete(id, 2241) == :ok
    assert %{completed: true, objective_flags: 15} = MemoryStore.dump(id).missions[2241]
  end

  for {mission, faction} <- [{3117, @dominion}, {2989, @exile}] do
    test "Civil Service: Farside of the Moon (#{mission}) is done at its side's own depots", %{
      zone: zone
    } do
      mission = unquote(mission)
      row = Paths.mission(mission)

      tasks =
        for k <- 0..5,
            do: location(Map.get(Paths.row(:mayor, row.objectId), :"worldLocation2Id0#{k}"))

      {id, guid} = player(zone, hd(tasks), unquote(faction), @settler, @moon)

      for {at, n} <- Enum.with_index(tasks, 1) do
        assert {depot, groups} = depot_at(zone, at), "no depot of any side at #{inspect(at)}"
        # what it builds belongs to the hub of this side's own missions
        hub = Paths.row(:settler_hub, hd(groups).pathSettlerHubId)

        assert hub.id == unquote(if faction == @dominion, do: 164, else: 163),
               "#{depot.entity.creature_id} is a depot of hub #{hub.id}"

        # one that needs no other first
        group = Enum.find(groups, &(&1.pathSettlerImprovementGroupIdOutpostRequired == 0))
        for {item, count} <- Settler.costs(hub, Settler.tier(group, 0)), do: give(id, item, count)
        Instance.player_relocated(zone, guid, at, nil)
        Instance.activate_unit(zone, guid, depot.entity.guid)
        _ = await_packet(:server_path_settler_build_invoke, @patience)
        Instance.path_mission(zone, guid, {:build_tier, group.id, 0})
        assert %{completed: completed} = await_mission(mission)
        assert completed == (n == 6), "#{n} of 6 depots"
      end
    end
  end

  defp player(zone, at, faction, path, world_zone, saved \\ nil) do
    {_account, %{id: id}} =
      account_with_character(level: 50, faction_id: faction, world_id: @farside)

    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    if saved, do: :ok = MemoryStore.save_mission(id, saved)

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        health: 5_000_000,
        character: [level: 50, faction_id: faction, active_path: path, world_zone_id: world_zone]
      )

    _ = collect_packets(500)
    {id, guid}
  end

  defp press(zone, guid, unit) do
    # "Cerebral Enhancement", which is for both sides, stands in each half.
    assert [%{entity: %{guid: target, position: at}} | _] =
             creatures_of(zone, unit, {4000.0, -900.0, -1500.0}, 20_000.0)

    Instance.player_relocated(zone, guid, at, nil)
    Instance.activate_unit(zone, guid, target, :plain)
    _ = Instance.info(zone)
  end

  defp depot_at(zone, at) do
    Enum.find_value(Instance.creatures_in_range(zone, at, 15.0), fn unit ->
      case Paths.improvement_groups_for_depot(unit.entity.creature_id) do
        [] -> nil
        groups -> {unit, Enum.sort_by(groups, & &1.id)}
      end
    end)
  end

  defp give(id, item, count) do
    {:ok, model} = Inventory.create(Inventory.load(id), item, count, :path_reward)
    {:ok, _} = Inventory.commit(model)
  end

  defp count(zone, guid, challenge) do
    case activity(zone, {:player_challenges, guid}) do
      %{challenges: %{active: %{^challenge => %{count: n}}}} -> n
      other -> other
    end
  end

  defp mission_count(id, mission) do
    case MemoryStore.dump(id).missions do
      %{^mission => %{objective_flags: n}} -> n
      _ -> 0
    end
  end

  defp location(id) do
    {:ok, wl} = Store.get_world_location(id)
    {wl.position0, wl.position1, wl.position2}
  end

  defp await_mission(mission) do
    r = PacketReader.new(await_packet(:server_path_mission_update, @patience))
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, r} = PacketReader.read_bits(r, 32)
    {:ok, state, _} = PacketReader.read_bits(r, 32)

    if id == mission,
      do: %{completed: completed == 1, flags: flags, state: state},
      else: await_mission(mission)
  end
end
