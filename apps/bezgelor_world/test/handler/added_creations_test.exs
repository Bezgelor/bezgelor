defmodule BezgelorWorld.Handler.AddedCreationsTest do
  @moduledoc """
  Chua Stalker and Draken Engineer (`BezgelorData.AddedCreations`) through the handlers a client talks to: creating
  one of each of the nine templates, the character list, and entering the world. What every client is sent of the
  creation templates stays what it was, byte for byte. Such a character needs nothing of the templates once it is
  saved, so a server that does not know them signs it in too.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{AccountCurrencies, Characters, Inventory}
  alias BezgelorProtocol.{CharacterListReader, Connection, PacketReader, PacketWriter}
  alias BezgelorProtocol.{CreationStart, StarterCharacters}
  alias BezgelorProtocol.Handler.{CharacterCreateHandler, CharacterListHandler, CharacterSelectHandler}

  @chua 13
  @draken 5
  @stalker 5
  @engineer 2
  @dominion 166
  @boost_token 13

  # {id, the row it copies, race, class, sex, level, experience, world, zone}
  @added [
    {700, 480, @chua, @stalker, 0, 1, 0, 3460, 6009},
    {701, 352, @chua, @stalker, 0, 3, 1710, 870, 1236},
    {702, 553, @chua, @stalker, 0, 50, 26_360_090, 22, 4957},
    {703, 479, @draken, @engineer, 0, 1, 0, 3460, 6009},
    {704, 482, @draken, @engineer, 1, 1, 0, 3460, 6009},
    {705, 351, @draken, @engineer, 0, 3, 1710, 870, 1236},
    {706, 354, @draken, @engineer, 1, 3, 1710, 870, 1236},
    {707, 552, @draken, @engineer, 0, 50, 26_360_090, 22, 4957},
    {708, 555, @draken, @engineer, 1, 50, 26_360_090, 22, 4957}
  ]

  # The enabled rows of the retail client's table: how many, and the SHA-256 of their ids in order, each as the
  # message has it (4 bytes, little-endian). Taken from the table before the server accepted any other id.
  @retail_count 286
  @retail_sha256 "fd7f6947368da6da6e56a8006a39f2ef3d7637247bbfdaebd04ecd7f22081906"

  setup do
    realm = ensure_realm()
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)
    on_exit(&BezgelorWorld.TestHelpers.stop_all_instances/0)
    :ok
  end

  # An account asks for template `id` with the look a starter of the body gets: {result, character or nil, world}.
  defp create(account, id, {race, sex}) do
    {labels, values, bones} = StarterCharacters.appearance(race, sex, @dominion)
    name = "Pair" <> (System.unique_integer([:positive]) |> Integer.to_string() |> String.replace(~r/\d/, &<<?a + String.to_integer(&1)>>))

    writer =
      PacketWriter.new()
      |> PacketWriter.write_uint32_bits(id)
      |> PacketWriter.write_wide_string(name)
      |> PacketWriter.write_bits(1, 3)
      |> PacketWriter.write_uint32_bits(length(labels))

    writer = Enum.reduce(labels ++ values, writer, &PacketWriter.write_uint32_bits(&2, &1))
    writer = PacketWriter.write_uint32_bits(writer, length(bones))
    writer = Enum.reduce(bones, writer, &PacketWriter.write_float32_bits(&2, &1))
    payload = writer |> PacketWriter.flush_bits() |> PacketWriter.to_binary()

    {:reply_world_encrypted, :server_character_create, reply, _state} =
      CharacterCreateHandler.handle(payload, %{session_data: %{account_id: account.id}})

    {:ok, character_id, r} = PacketReader.read_uint64(PacketReader.new(reply))
    {:ok, world, r} = PacketReader.read_uint32(r)
    {:ok, result, _} = PacketReader.read_bits(r, 6)
    {result, if(character_id > 0, do: Characters.get_character(account.id, character_id)), world}
  end

  defp boost(account), do: {:ok, 1} = AccountCurrencies.add(account.id, @boost_token, 1, "test")

  # Item, container and place of everything the character owns.
  defp items(character),
    do: character.id |> Inventory.get_items() |> Enum.map(&{&1.item_id, &1.container_type, &1.slot, &1.quantity}) |> Enum.sort()

  defp list_payload(account) do
    {:reply_multi_world_encrypted, packets, _} =
      CharacterListHandler.handle(<<>>, %{session_data: %{account_id: account.id}})

    {:server_character_list, payload} = List.keyfind(packets, :server_character_list, 0)
    payload
  end

  defp enter(account, character) do
    state = %Connection{connection_type: :world, state: :authenticated, buffer: <<>>, session_data: %{account_id: account.id}}

    assert {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], _} =
             CharacterSelectHandler.handle(<<character.id::little-64>>, state)
  end

  describe "the nine templates" do
    for {id, template, race, class, sex, level, xp, world, zone} <- @added do
      @row {id, template, race, class, sex, level, xp, world, zone}
      test "#{id}: race #{race}, class #{class}, sex #{sex}, level #{level}, with the start and the items of #{template}" do
        {id, template, race, class, sex, level, xp, world, zone} = @row
        account = create_account("pair")
        cassian = create_account("cassian")

        if level == 50 do
          # the Level 50 start costs a Character Boost Token, as the row it copies does
          assert {0x39, nil, 0} = create(account, id, {race, sex})
          boost(account)
          boost(cassian)
        end

        assert {3, character, ^world} = create(account, id, {race, sex})
        assert {3, other, _} = create(cassian, template, {1, sex})

        assert {character.race, character.class, character.sex, character.faction_id} == {race, class, sex, @dominion}
        assert {character.level, character.total_xp, character.world_zone_id} == {level, xp, zone}
        assert AccountCurrencies.balance(account.id, @boost_token) == 0
        assert character.appearance.visuals != []

        assert items(character) == items(other)
        assert items(character) != []

        # signing in again: the list shows it, and it enters the world
        assert [%{id: listed, gear: [_ | _], appearance: [_ | _]}] = CharacterListReader.characters(list_payload(account))
        assert listed == character.id
        enter(account, character)
      end
    end
  end

  test "the list of creation ids is the retail one, byte for byte, for everybody" do
    ids = CreationStart.enabled_ids()
    bytes = for id <- ids, into: <<>>, do: <<id::little-32>>
    assert length(ids) == @retail_count
    assert Base.encode16(:crypto.hash(:sha256, bytes), case: :lower) == @retail_sha256

    # and in the message itself: server time, no characters, the ids, no disabled ids
    assert <<_time::binary-size(8), 0::little-32, @retail_count::little-32, sent::binary-size(@retail_count * 4), 0::little-32, _::binary>> =
             list_payload(create_account("plain"))

    assert sent == bytes
  end

  test "what offers characters knows the pairs as little as before" do
    pairs = for r <- BezgelorData.Store.get_all_character_creations(), uniq: true, do: {r.raceId, r.classId}
    refute {@chua, @stalker} in pairs
    refute {@draken, @engineer} in pairs
  end

  # The way back: a character of the pair as the database has it, with nothing created from a template here.
  test "a saved character of either pair is listed and enters the world without the templates" do
    account = create_account("back")

    for {race, class} <- [{@chua, @stalker}, {@draken, @engineer}] do
      {labels, values, bones} = StarterCharacters.appearance(race, 0, @dominion)

      {:ok, character} =
        Characters.create_character(
          account.id,
          character_attrs(race: race, class: class, faction_id: @dominion, world_id: 870, world_zone_id: 1236, location_x: -8261.4, location_y: -995.5, location_z: -242.4),
          %{labels: labels, values: values, bones: bones, visuals: []}
        )

      assert character.id in Enum.map(CharacterListReader.characters(list_payload(account)), & &1.id)
      enter(account, character)
    end
  end
end
