defmodule BezgelorWorld.Zone.SettlerPlatformTest do
  @moduledoc """
  A Settler's platform carries a player: an ordinary unit does not, a Platform unit (EntityType 11) does, so a
  structure whose Creature2 is one goes up as one, at its own height (#4346).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorData.{Paths, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Path.{MemoryStore, Settler}

  @moduletag :database

  @wilderrun 22
  # The Tactical Platform of the Exiles in Kel Ulgar, and the unit it puts up.
  @group 2250
  @tactical_platform 49_885
  @platform 11

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
    :ok
  end

  # ServerEntityCreate: the unit id (32 bits), the EntityType (6), and for a Platform or a NonPlayer the Creature2 id (18).
  defp kind_and_creature(data) do
    {:ok, _guid, reader} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, type, reader} = PacketReader.read_bits(reader, 6)
    {:ok, creature_id, _} = PacketReader.read_bits(reader, 18)
    {type, creature_id}
  end

  test "the Tactical Platform of Kel Ulgar goes up as a Platform unit, at its own height" do
    group = Paths.row(:improvement_group, @group)

    [depot_at] =
      for z <- [Store.get_all_spawn_zones()],
          s <- spawns(z),
          s.creature_id == group.creature2IdDepot,
          do: s.position

    position = List.to_tuple(depot_at)

    {_account, character} = account_with_character(%{world_id: @wilderrun, world_zone_id: 26})
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    zone =
      start_zone(world_id: @wilderrun, instance_id: 220_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: character.id,
        position: position,
        character: [active_path: 1, world_zone_id: 26, level: 40, name: character.name]
      )

    hub = Paths.row(:settler_hub, group.pathSettlerHubId)

    for {item, count} <- Settler.costs(hub, Settler.tier(group, 0)) do
      {:ok, model} = Inventory.create(Inventory.load(character.id), item, count, :path_reward)
      {:ok, _} = Inventory.commit(model)
    end

    depots = fn -> creatures_of(zone, group.creature2IdDepot, position, 2.0) end
    assert [depot | _] = eventually(depots, 5_000)
    Instance.activate_unit(zone, guid, depot.entity.guid)
    _ = await_packet(:server_path_settler_build_invoke, 60_000)
    Instance.path_mission(zone, guid, {:build_tier, @group, 0})

    platforms = fn -> creatures_of(zone, @tactical_platform, position, 40.0) end
    assert [platform] = eventually(fn -> with([] <- platforms.(), do: nil) end, 60_000)
    assert platform.spawn_def.keep_height

    kinds =
      for {:server_entity_create, data} <- collect_packets_for(2_000), do: kind_and_creature(data)

    assert {@platform, @tactical_platform} in kinds
    refute {0, @tactical_platform} in kinds
  end

  defp spawns(zones),
    do:
      for(
        %{world_id: @wilderrun} = zone <- zones,
        s <- zone.creature_spawns ++ Map.get(zone, :object_spawns, []),
        do: s
      )
end
