defmodule BezgelorWorld.Zone.DisguiseVisualTest do
  @moduledoc """
  A player who casts a Disguise is sent its new look, and its own look back when the disguise ends. The client draws
  the creature only from the CreatureId and DisplayInfo of ServerEntityVisualUpdate (handler 0x1403dbb70, model
  0x140466ec0); the spell alone left the player in its own model with the spell's visual playing on it.

  "Veggie Disguise - Scientist Scan Galeras" (Spell4 39827): an instant self cast whose Disguise row 87652 lasts 60 s
  as the Galeras Sprout 48451 (Creature2DisplayInfo 22600).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityVisualUpdate
  alias BezgelorWorld.EquipmentRefresh
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @veggie_disguise 39_827
  @sprout 48_451
  @sprout_display 22_600
  @pos {1000.0, 10.0, 1000.0}

  setup do
    world_id = 962_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    {_account, character} = account_with_character()
    {:ok, zone: {world_id, 1}, character: character}
  end

  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp character_map(character) do
    %{
      id: character.id,
      account_id: character.account_id,
      name: character.name,
      race: 1,
      sex: 0,
      class: 1,
      level: 10,
      faction_id: 167
    }
  end

  defp enter(zone, character) do
    guid = EntityId.player(character.id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 10,
      position: @pos,
      rotation: {0.5, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    :ok = Instance.enter(zone, player, character_map(character), connection())
    guid
  end

  defp drain do
    receive do
      {:sent, _, _} -> drain()
    after
      200 -> :ok
    end
  end

  defp next_visual_update(timeout \\ 5_000) do
    receive do
      {:sent, :server_entity_visual_update, data} ->
        {:ok, update, _reader} = ServerEntityVisualUpdate.read(PacketReader.new(data))
        update

      {:sent, _, _} ->
        next_visual_update(timeout)
    after
      timeout -> flunk("no visual update came")
    end
  end

  defp disguise_cast_id({world_id, instance_id}, guid) do
    state = :sys.get_state(Instance.via_tuple(world_id, instance_id))

    state.player_info[guid].auras
    |> Map.values()
    |> List.flatten()
    |> Enum.find_value(&(is_map(&1) and Map.get(&1, :disguise) == @sprout and &1.cast_id))
  end

  test "the Veggie Disguise sends the sprout's look, and its end the player's own", %{
    zone: zone,
    character: character
  } do
    guid = enter(zone, character)
    drain()

    Instance.cast_spell(zone, guid, %{spell4_id: @veggie_disguise})

    disguised = next_visual_update()
    assert disguised.unit_id == guid
    assert disguised.creature_id == @sprout, "the disguise's creature was not sent"
    assert disguised.display_info == @sprout_display, "the disguise's display was not sent"
    assert disguised.item_visuals == []

    # A refresh while disguised (a gear change, a costume) keeps the disguise.
    Instance.refresh_visuals(zone, guid)
    assert %{creature_id: @sprout, display_info: @sprout_display} = next_visual_update()

    cast_id = disguise_cast_id(zone, guid)
    assert is_integer(cast_id)
    Instance.cancel_effect(zone, guid, cast_id)

    own = next_visual_update()
    plain = EquipmentRefresh.visual_update(guid, character_map(character))
    assert own.creature_id == 0
    assert own.display_info == 0
    assert own.item_visuals == plain.item_visuals
  end

  # "Polymorph to splorg" (Spell4 47545, quest 8910): its Disguise (row 111723) has a delayTime of 500 ms, as has the
  # MovementSpeed row (111722) that lasts while the player is in Southern Wilderrun (WorldZone 1405).
  test "a look that comes later than its spell's first row lands as that cast's aura, beside its others", %{
    zone: {world_id, instance_id} = zone,
    character: character
  } do
    guid = enter(zone, character)
    Instance.zone_entered(zone, guid, 1405)
    drain()

    auras = fn ->
      state = :sys.get_state(Instance.via_tuple(world_id, instance_id))
      for %{spell4_id: 47_545} = a <- state.player_info[guid].auras |> Map.values() |> List.flatten(), do: a
    end

    Instance.cast_spell(zone, guid, %{spell4_id: 47_545, user_initiated: false})
    assert %{creature_id: 32_327} = next_visual_update()

    assert look = Enum.find(auras.(), &(&1.effect_id == 111_723))
    assert speed = Enum.find(auras.(), &(&1.effect_id == 111_722))
    assert is_integer(look.cast_id)
    assert look.cast_id == speed.cast_id
  end
end
