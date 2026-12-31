defmodule BezgelorProtocol.CollectionAbilityBookTest do
  @moduledoc """
  A learned mount or vanity pet is in the client's ability book on every action set, at login, when it
  is learned and when a book is sent again. The client asks its active set: with set 0's entry alone, a
  learned pet read as unknown on the other three (the account inventory offered the Spacefaring Dagun
  again, Prerequisite 39391 -> 37662: SpellBaseId (214) NotEqual 54233).
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorDb.Collections
  alias BezgelorProtocol.{AbilityPackets, PacketReader}

  # Summon Spacefaring Dagun and the Equivar's summon spell, with their Spell4Base ids.
  @dagun 78_421
  @dagun_base 54_233
  @equivar 2823

  setup do
    {_account, character} = account_with_character()
    {:ok, character: character, equivar_base: AbilityPackets.spell4_base(@equivar)}
  end

  # What the client knows after a packet list: `%{{spell4_base_id, set} => tier}`. A book writes the
  # sets it names, a ServerSpellUpdate the one it names.
  defp client_book(packets) do
    Enum.reduce(packets, %{}, fn
      {:server_ability_book, data}, known ->
        Enum.reduce(entries(data), known, fn {base, tier, set}, known ->
          Map.put(known, {base, set}, tier)
        end)

      {:server_spell_update, data}, known ->
        {:ok, base, r} = PacketReader.read_bits(PacketReader.new(data), 18)
        {:ok, tier, r} = PacketReader.read_bits(r, 4)
        {:ok, set, _} = PacketReader.read_bits(r, 3)
        Map.put(known, {base, set}, tier)

      _other, known ->
        known
    end)
  end

  defp entries(data) do
    {:ok, count, reader} = PacketReader.read_uint32(PacketReader.new(data))

    {entries, _reader} =
      Enum.map_reduce(1..count//1, reader, fn _, r ->
        {:ok, base, r} = PacketReader.read_bits(r, 18)
        {:ok, tier, r} = PacketReader.read_bits(r, 4)
        {:ok, set, r} = PacketReader.read_bits(r, 3)
        {{base, tier, set}, r}
      end)

    entries
  end

  defp login_entries(character) do
    {:server_ability_book, data} =
      character |> AbilityPackets.initial_packets() |> List.keyfind(:server_ability_book, 0)

    entries(data)
  end

  for set <- 0..3 do
    describe "action set #{set}" do
      @describetag set: set

      test "a learned pet is known at login", %{character: character, set: set} do
        {:ok, _} = Collections.unlock_character_pet(character.id, @dagun, "spell")
        assert {@dagun_base, 1, set} in login_entries(character)
      end

      test "a learned mount is known at login", %{
        character: character,
        set: set,
        equivar_base: base
      } do
        {:ok, _} = Collections.unlock_character_mount(character.id, @equivar, "spell")
        assert {base, 1, set} in login_entries(character)
      end

      test "a pet is known as soon as it is learned", %{character: character, set: set} do
        packets = AbilityPackets.pet_unlock_packets(character, @dagun, 0)
        assert client_book(packets)[{@dagun_base, set}] == 1
      end

      test "a mount is known as soon as it is learned", %{
        character: character,
        set: set,
        equivar_base: base
      } do
        packets = AbilityPackets.mount_unlock_packets(character, @equivar, 0)
        assert client_book(packets)[{base, set}] == 1
      end

      test "a book sent again in play keeps both", %{
        character: character,
        set: set,
        equivar_base: base
      } do
        {:ok, _} = Collections.unlock_character_pet(character.id, @dagun, "spell")
        {:ok, _} = Collections.unlock_character_mount(character.id, @equivar, "spell")
        book = AbilityPackets.book_packet(character, [], AbilityPackets.spec_state(character))

        for known <- [@dagun_base, base],
            do: assert(%{spell4_base_id: known, tier: 1, spec_index: set} in book.spells)
      end
    end
  end

  test "learning sends the item, the update, the book, then one unlock message", %{
    character: character
  } do
    assert Enum.map(AbilityPackets.pet_unlock_packets(character, @dagun, 0), &elem(&1, 0)) ==
             [
               :server_item_add,
               :server_spell_update,
               :server_ability_book,
               :server_unlock_vanity_pet
             ]

    assert Enum.map(AbilityPackets.mount_unlock_packets(character, @equivar, 0), &elem(&1, 0)) ==
             [:server_item_add, :server_spell_update, :server_ability_book, :server_unlock_mount]
  end

  test "the book of a learned pet holds nothing else", %{character: character} do
    {:server_ability_book, data} =
      character
      |> AbilityPackets.pet_unlock_packets(@dagun, 0)
      |> List.keyfind(:server_ability_book, 0)

    assert entries(data) == for(set <- 0..3, do: {@dagun_base, 1, set})
  end

  test "everything else in the login book is as before, and a pet not learned is not in it", %{
    character: character
  } do
    before = login_entries(character)
    refute Enum.any?(before, fn {base, _, _} -> base == @dagun_base end)

    {:ok, _} = Collections.unlock_character_pet(character.id, @dagun, "spell")
    assert login_entries(character) == before ++ for(set <- 0..3, do: {@dagun_base, 1, set})
    # The recall spells keep their one entry.
    for base <- AbilityPackets.system_abilities(),
        do: assert(for({^base, tier, set} <- before, do: {tier, set}) == [{1, 0}])
  end

  test "a character with 116 pets and 128 mounts (the free Ability slots) gets each once per set",
       %{character: character} do
    {pets, mounts} = {summons(0x88, 116), summons(0x7D, 128)}
    for id <- pets, do: {:ok, _} = Collections.unlock_character_pet(character.id, id, "spell")
    for id <- mounts, do: {:ok, _} = Collections.unlock_character_mount(character.id, id, "spell")

    packets = AbilityPackets.initial_packets(character)
    {:server_ability_book, data} = List.keyfind(packets, :server_ability_book, 0)
    entries = entries(data)

    assert entries == Enum.uniq(entries)

    collected =
      MapSet.new(
        AbilityPackets.pet_abilities(character) ++ AbilityPackets.mount_abilities(character)
      )

    assert MapSet.size(collected) == 244
    assert Enum.count(entries, fn {base, _, _} -> base in collected end) == 4 * 244
    # 25 bits an entry: a few KB.
    assert byte_size(data) < 8_192
    # One ability item each, as before: the extra entries are not extra items.
    assert Enum.count(packets, &(elem(&1, 0) == :server_item_add)) ==
             244 + length(AbilityPackets.abilities(character)) +
               length(AbilityPackets.system_abilities())
  end

  # The first `count` summon spells, one per Spell4Base, that an effect of this type teaches.
  defp summons(effect_type, count) do
    Store.list(:spells)
    |> Stream.flat_map(fn %{id: id} -> Store.get_spell4_effects(id) end)
    |> Stream.filter(&(Map.get(&1, :effectType) == effect_type))
    |> Stream.map(&Map.get(&1, :dataBits00, 0))
    |> Stream.filter(&AbilityPackets.spell4_base/1)
    |> Stream.uniq_by(&AbilityPackets.spell4_base/1)
    |> Enum.take(count)
  end
end
