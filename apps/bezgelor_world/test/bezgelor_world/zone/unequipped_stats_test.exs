defmodule BezgelorWorld.Zone.UnequippedStatsTest do
  @moduledoc """
  The character sheet after gear is taken off. The client keeps each property at the last value it was
  told (ServerEntityPropertiesUpdate), so one that only the gear gave has to be told again when it is gone (#4463).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @chest 81_359
  @weapon 81_346

  setup do
    {_account, character} = account_with_character(%{class: 1, race: 1, faction_id: 167})

    for {item_id, slot} <- [{@chest, 0}, {@weapon, 16}] do
      %InventoryItem{}
      |> InventoryItem.changeset(%{
        character_id: character.id,
        item_id: item_id,
        container_type: :equipped,
        bag_index: 0,
        slot: slot,
        quantity: 1,
        max_stack: 1
      })
      |> Repo.insert!()
    end

    world_id = 932_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 1,
      position: {0.0, 0.0, 0.0},
      health: 200,
      max_health: 200
    }

    :ok =
      Instance.enter({world_id, 1}, entity, Map.put(character, :appearance, nil), client(self()))

    {:ok, zone: {world_id, 1}, pid: pid, guid: guid, character_id: character.id}
  end

  # The player's connection: what it is sent of properties comes to the test.
  defp client(test) do
    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, :server_entity_properties_update, data}} ->
            send(test, {:told, data})

          _ ->
            :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  # The sheet as the client has it: each property at the last value it was told.
  defp sheet(guid, sheet) do
    receive do
      {:told, <<^guid::little-32, count, rest::binary>>} ->
        told =
          for <<id, _base::little-float-32,
                value::little-float-32 <- binary_part(rest, 0, count * 9)>>,
              into: %{},
              do: {id, value}

        sheet(guid, Map.merge(sheet, told))

      {:told, _other} ->
        sheet(guid, sheet)
    after
      500 -> sheet
    end
  end

  defp properties(pid, guid), do: :sys.get_state(pid).player_info[guid].properties

  test "gear taken off leaves none of its stats on the character sheet", ctx do
    %{pid: pid, guid: guid} = ctx
    dressed = properties(pid, guid)
    worn = sheet(guid, %{})

    for item_id <- [@chest, @weapon] do
      InventoryItem
      |> Repo.get_by!(character_id: ctx.character_id, item_id: item_id)
      |> Repo.delete!()
    end

    Instance.refresh_equipment(ctx.zone, guid)
    bare = properties(pid, guid)
    now = sheet(guid, worn)

    gone = Map.keys(dressed) -- Map.keys(bare)
    default = &BezgelorData.Store.unit_property_default/1

    assert Enum.any?(gone, &(abs(worn[&1] - default.(&1)) > 0.001)),
           "the gear gives nothing that a bare player lacks"

    for id <- gone,
        do: assert_in_delta(now[id], default.(id), 0.001, "property #{id} stays at #{now[id]}")

    # (the class and level's own assault and support rating are still there)
    for id <- [35, 36], do: assert_in_delta(now[id], bare[id], 0.01, "property #{id}")
  end
end
