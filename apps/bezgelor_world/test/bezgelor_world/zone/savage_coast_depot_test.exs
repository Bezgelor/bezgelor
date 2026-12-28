defmodule BezgelorWorld.Zone.SavageCoastDepotTest do
  @moduledoc """
  The Settler mission Savage Coast (1155, hub 102, Crimson Isle) in the real zone: its depot (Creature2
  24882) stands at the display point of its improvements (WorldLocation2 19243; `designed_spawns.json`,
  derived), and with that one depot a Dominion Settler completes the mission.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorData.{Paths, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{DesignedSpawns, Inventory, SupplySatchel}
  alias BezgelorWorld.Path.{MemoryStore, Settler}

  @moduletag :database

  @crimson_isle 870
  @mission 1155
  @hub 102
  @depot 24_882
  @display_point 19_243
  @salvaged_parts 14_400
  # Their row in the client's TradeskillMaterial table: a material, so it goes to the supply satchel.
  @parts_material 192
  # The other hubs of Crimson Isle: Bloodstone Canyon (104) and Megatech Station (106).
  @other_depots [24_975, 24_976, 24_977, 25_222]

  # Each improvement group of the hub and the unit it puts up.
  @structures %{
    # Assault Power Infuser
    361 => 62_373,
    # Support Drone Station
    450 => 24_925,
    # Bank box
    2621 => 18_838
  }

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
    :ok
  end

  defp display_point, do: location(@display_point)

  defp location(id) do
    {:ok, wl} = Store.get_world_location(id)
    {wl.position0, wl.position1, wl.position2}
  end

  # The units of `creature_id` within `range` of `position`, waiting for the first.
  defp standing(zone, creature_id, position, range) do
    eventually(
      fn ->
        case creatures_of(zone, creature_id, position, range) do
          [] -> nil
          units -> units
        end
      end,
      3_000
    )
  end

  defp settler(position) do
    {_account, character} =
      account_with_character(%{
        world_id: @crimson_isle,
        world_zone_id: 1217,
        faction_id: 166,
        race: 12
      })

    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    zone =
      start_zone(
        world_id: @crimson_isle,
        instance_id: 870_000 + System.unique_integer([:positive])
      )

    guid =
      enter(zone, connection(),
        id: character.id,
        position: position,
        character: [
          active_path: 1,
          world_zone_id: 1217,
          faction_id: 166,
          level: 5,
          name: character.name
        ]
      )

    _ = collect_packets(500)
    {zone, guid, character}
  end

  defp build_result do
    r = PacketReader.new(await_packet(:server_path_settler_build_result, 60_000))
    {:ok, result, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = PacketReader.read_bits(r, 15)
    {:ok, group, _} = PacketReader.read_bits(r, 14)
    {result, group}
  end

  defp mission_update do
    r = PacketReader.new(await_packet(:server_path_mission_update, 60_000))
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, _} = PacketReader.read_bits(r, 1)
    if id == @mission, do: completed == 1, else: mission_update()
  end

  test "the mission's three improvements all belong to this depot" do
    groups = Paths.improvement_groups_for_depot(@depot)
    assert Enum.map(groups, & &1.id) |> Enum.sort() == Map.keys(@structures) |> Enum.sort()
    assert Enum.all?(groups, &(&1.pathSettlerHubId == @hub))

    assert Enum.sum(for g <- groups, do: Settler.contribution(g, 0)) ==
             Paths.row(:settler_hub, @hub).missionCount
  end

  test "only this depot of Crimson Isle is placed, marked as derived, at the display point" do
    spawns = DesignedSpawns.for_world(@crimson_isle)
    assert [depot] = for(s <- spawns, s.creature_id == @depot, do: s)

    for {a, b} <- Enum.zip(depot.position, Tuple.to_list(display_point())),
        do: assert_in_delta(a, b, 0.01)

    file = Application.app_dir(:bezgelor_data, "priv/data/designed_spawns.json")
    entries = file |> File.read!() |> Jason.decode!() |> Map.fetch!("spawns")
    assert [%{"provenance" => "derived"}] = Enum.filter(entries, &(&1["creature_id"] == @depot))
    assert Enum.filter(spawns, &(&1.creature_id in @other_depots)) == []
  end

  test "a Settler gathers Salvaged Parts at the hub's resource place" do
    place = location(Paths.row(:settler_hub, @hub).worldLocation2IdMapResource00Loc00)
    {zone, guid, character} = settler(place)

    assert [node | _] = standing(zone, Paths.resource_node(@salvaged_parts), place, 10.0)
    Instance.activate_unit(zone, guid, node.entity.guid)

    # The client is told the satchel slot's new count: one part, now and then two (`Settler.resource_count/1`; a retail
    # recording shows a node give two, no client table names the number). All of them are in the satchel.
    r = PacketReader.new(await_packet(:server_supply_satchel_update, 10_000))
    {:ok, @parts_material, r} = PacketReader.read_bits(r, 14)
    {:ok, gathered, _} = PacketReader.read_bits(r, 16)
    assert gathered in [1, 2]
    assert SupplySatchel.count(SupplySatchel.load(character.id), @salvaged_parts) == gathered
    assert Inventory.item_count(Inventory.load(character.id), @salvaged_parts) == 0
  end

  test "a Settler builds the three improvements at the one depot and completes Savage Coast" do
    point = display_point()
    {zone, guid, character} = settler(point)

    assert [depot] = standing(zone, @depot, point, 1.0)
    for id <- @other_depots, do: assert(creatures_of(zone, id, point, 5_000.0) == [])

    hub = Paths.row(:settler_hub, @hub)
    ids = @structures |> Map.keys() |> Enum.sort()

    cost =
      for id <- ids,
          {@salvaged_parts, n} <-
            Settler.costs(hub, Settler.tier(Paths.row(:improvement_group, id), 0)),
          do: n

    {:ok, model} =
      Inventory.create(
        Inventory.load(character.id),
        @salvaged_parts,
        Enum.sum(cost),
        :path_reward
      )

    {:ok, _} = Inventory.commit(model)

    Instance.activate_unit(zone, guid, depot.entity.guid)
    _ = await_packet(:server_path_settler_build_invoke, 60_000)

    completed =
      for id <- ids do
        Instance.path_mission(zone, guid, {:build_tier, id, 0})
        assert build_result() == {0, id}
        completed = mission_update()
        unit = @structures[id]

        assert match?([_], standing(zone, unit, point, 10.0)),
               "group #{id} shows no unit #{unit}"

        completed
      end

    assert completed == [false, false, true]
    assert Inventory.item_count(Inventory.load(character.id), @salvaged_parts) == 0

    # All three stand at once, each at its own place.
    places =
      for {_, unit} <- @structures,
          c <- creatures_of(zone, unit, point, 10.0),
          do: c.entity.position

    assert length(Enum.uniq(places)) == 3
  end
end
