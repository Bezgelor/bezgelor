defmodule BezgelorWorld.Housing.CrateRefusalTest do
  @moduledoc """
  ClientHousingAddItemToCrate refused after the item was taken (the crate is full): the item is given back,
  maybe under a new guid, and the client is told of both, so its bags match the server's.
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ServerItemAdd, ServerItemDelete}
  alias BezgelorWorld.{Housing, Inventory}
  alias BezgelorWorld.Handler.HousingHandler

  # Item2 15083, a decor item (residence_flow_test crates it).
  @decor_item 15_083

  setup do
    limit = Application.get_env(:bezgelor_world, :housing_owned_decor_limit)

    on_exit(fn ->
      if limit,
        do: Application.put_env(:bezgelor_world, :housing_owned_decor_limit, limit),
        else: Application.delete_env(:bezgelor_world, :housing_owned_decor_limit)
    end)

    ensure_realm()
    {_account, character} = account_with_character(%{level: 14})
    {:ok, _} = Housing.ensure_residence(character)
    {:ok, model} = Inventory.add(Inventory.load(character.id), @decor_item, 1)
    {:ok, _} = Inventory.commit(model)
    %{character: character}
  end

  defp item(cid),
    do: cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == @decor_item))

  test "a full crate gives the item back and tells the client", %{character: character} do
    Application.put_env(:bezgelor_world, :housing_owned_decor_limit, 0)
    old = item(character.id)

    state = %{
      session_data: %{character: character, character_name: character.name, entity_guid: 1}
    }

    payload =
      PacketWriter.new() |> PacketWriter.write_bits(old.id, 64) |> PacketWriter.to_binary()

    assert {:reply_multi_world_encrypted, sent, _state} =
             HousingHandler.handle(:client_housing_add_item_to_crate, payload, state)

    # Each payload starts with the item's guid (uint64): the old one deleted, the one in the bags added.
    guids = fn opcode -> for {^opcode, <<guid::little-64, _::bitstring>>} <- sent, do: guid end
    new = item(character.id)
    assert new
    assert old.id in guids.(ServerItemDelete.opcode())
    assert new.id in guids.(ServerItemAdd.opcode())

    # Nothing lost, nothing crated.
    assert %{crated: 0} = BezgelorDb.Housing.decor_counts(Housing.residence_of(character.id).id)
  end
end
