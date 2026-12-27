defmodule BezgelorWorld.Handler.CharacterListCostumeTest do
  @moduledoc """
  The costume part of the character list, from the database to the bytes sent (#1463): the worn costume's
  seven items and dyes, or nothing. The client wears whatever stands there over the listed gear, so the look's
  labels, once sent there, put item 1 (a chest) on everyone whose look has label 1.
  """
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  alias BezgelorDb.{Characters, Costumes}
  alias BezgelorProtocol.{Appearance, CharacterListReader}
  alias BezgelorProtocol.Handler.CharacterListHandler

  setup do
    realm = ensure_realm()
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)
    account = create_account("costume")

    {:ok, character} =
      Characters.create_character(account.id, character_attrs(realm_id: realm.id), %{
        labels: [1, 2, 3, 4, 7],
        values: [1, 1, 1, 1, 1],
        bones: [],
        visuals: []
      })

    {:ok, account: account, character: character}
  end

  defp listed(account) do
    assert {:reply_multi_world_encrypted, packets, _state} =
             CharacterListHandler.handle(<<>>, %{session_data: %{account_id: account.id}})

    {:server_character_list, payload} = List.keyfind(packets, :server_character_list, 0)
    [character] = CharacterListReader.characters(payload)
    character
  end

  defp wear(character, mask, pieces) do
    {:ok, _} = Costumes.save(character.id, 2, mask, pieces)
    Costumes.set_active(character.id, 2)
  end

  test "no costume worn, one saved: nothing is sent", ctx do
    {:ok, _} = Costumes.save(ctx.character.id, 2, 0x7F, %{0 => %{item2_id: 1}})
    listed = listed(ctx.account)
    assert {listed.costume_items, listed.costume_dyes} == {[], []}
    assert listed.gear_mask == 0xFFFF_FFFF
  end

  test "a full costume", ctx do
    wear(ctx.character, 0x7F, Map.new(0..6, &{&1, %{item2_id: 1001 + &1}}))
    assert listed(ctx.account).costume_items == Enum.to_list(1001..1007)
  end

  test "part of a costume, with a hidden slot and dyes", ctx do
    dye = Appearance.pack_dye_data([6, 44, 1023])

    wear(ctx.character, 0b1111011, %{
      0 => %{item2_id: 1, dye_data: dye},
      2 => %{item2_id: 1130},
      6 => %{item2_id: 39_208}
    })

    listed = listed(ctx.account)
    assert listed.costume_items == [1, 0, 1130, 0, 0, 0, 39_208]
    assert listed.costume_dyes == [dye, 0, 0, 0, 0, 0, 0]
    assert listed.gear_mask == 0b1111011
  end

  test "a costume taken off is gone from the next list", ctx do
    wear(ctx.character, 0x7F, %{0 => %{item2_id: 1}})
    assert [1 | _] = listed(ctx.account).costume_items

    Costumes.set_active(ctx.character.id, -1)
    assert listed(ctx.account).costume_items == []
  end
end
