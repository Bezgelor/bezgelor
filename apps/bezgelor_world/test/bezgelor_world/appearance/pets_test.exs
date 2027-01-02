defmodule BezgelorWorld.Appearance.PetsTest do
  @moduledoc "Pet flair, naming and the failures the client's windows show (NexusForever PetCustomisationManager)."
  use BezgelorDb.DataCase

  alias BezgelorDb.{Collections, PetCustomisations}
  alias BezgelorWorld.Appearance.Pets

  alias BezgelorProtocol.Packets.World.{
    ServerPetCustomisation,
    ServerPetCustomisationFailed,
    ServerUnlockPetFlair
  }

  # Equivar, a ground mount.
  @equivar 2823

  setup do
    {_account, character} = account_with_character()
    {:ok, character: character}
  end

  describe "flair" do
    test "unlocking sends ServerUnlockPetFlair once", %{character: character} do
      assert {:ok, [%ServerUnlockPetFlair{pet_flair_id: 1}]} = Pets.unlock_flair(character.id, 1)
      assert {:error, :already_unlocked} = Pets.unlock_flair(character.id, 1)
      assert {:error, :unknown_flair} = Pets.unlock_flair(character.id, 99_999)
      assert PetCustomisations.flairs(character.id) == [1]
    end

    test "a ground mount's side flair is told once for each of its two sides, as the next world entry shows it", %{
      character: character
    } do
      told = %ServerUnlockPetFlair{pet_flair_id: 10}
      assert Pets.unlock_flair(character.id, 10) == {:ok, [told, told]}
      assert length(Pets.unlock_bits([10])) == 2
      # The client's count never passes two: a second one is refused, like any other flair the character has.
      assert Pets.unlock_flair(character.id, 10) == {:error, :already_unlocked}
      assert PetCustomisations.flairs(character.id) == [10]
    end

    test "a flair with a prerequisite still unlocks (NexusForever silently doesn't)", %{character: character} do
      assert {:ok, _} = Pets.unlock_flair(character.id, 129)
    end

    test "the unlock bits are the flairs' real indexes, 0 never set" do
      # flair 1: bit 127; flair 10: bits 118 and 117
      assert Pets.unlock_bits([1, 10]) |> Enum.sort() == [117, 118, 127]
      assert Pets.unlock_bits([]) == []
    end
  end

  describe "equipping flair" do
    setup %{character: character} do
      {:ok, _} = Collections.unlock_character_mount(character.id, @equivar, "test")
      Pets.unlock_flair(character.id, 1)
      Pets.unlock_flair(character.id, 2)
      :ok
    end

    defp request(overrides), do: Map.merge(%{type: 1, object_id: @equivar, slot: 0, flair_id: 1}, Map.new(overrides))

    test "a known flair goes in the slot and the pet is sent back", %{character: character} do
      assert [%ServerPetCustomisation{pet: pet}] = Pets.equip_flair(character, request(%{}))
      assert pet == %{type: 1, object_id: @equivar, name: "", flairs: [1, 0, 0, 0]}

      assert [%ServerPetCustomisation{pet: %{flairs: [1, 0, 2, 0]}}] =
               Pets.equip_flair(character, request(%{slot: 2, flair_id: 2}))
    end

    test "flair 0 empties the slot", %{character: character} do
      Pets.equip_flair(character, request(%{}))
      assert [%ServerPetCustomisation{pet: %{flairs: [0, 0, 0, 0]}}] = Pets.equip_flair(character, request(%{flair_id: 0}))
    end

    test "failures carry the client's reasons", %{character: character} do
      assert [%ServerPetCustomisationFailed{reason: :pet_type_not_supported}] = Pets.equip_flair(character, request(%{type: 3}))
      assert [%ServerPetCustomisationFailed{reason: :invalid_slot, slot: 4}] = Pets.equip_flair(character, request(%{slot: 4}))
      assert [%ServerPetCustomisationFailed{reason: :invalid_flair, flair_id: 99_999}] = Pets.equip_flair(character, request(%{flair_id: 99_999}))
      assert [%ServerPetCustomisationFailed{reason: :not_unlocked, flair_id: 3}] = Pets.equip_flair(character, request(%{flair_id: 3}))
      assert [%ServerPetCustomisationFailed{reason: :invalid_object}] = Pets.equip_flair(character, request(%{object_id: 12_345}))
    end

    test "a scanbot needs no mount", %{character: character} do
      assert [%ServerPetCustomisation{}] = Pets.equip_flair(character, request(%{type: 0, object_id: 7}))
    end

    test "a refusal stores nothing", %{character: character} do
      Pets.equip_flair(character, request(%{flair_id: 3}))
      assert PetCustomisations.customisations(character.id) == []
    end
  end

  describe "naming" do
    test "a valid name is stored", %{character: character} do
      assert [%ServerPetCustomisation{pet: %{name: "Beep Boop", type: 0, object_id: 3}}] =
               Pets.rename(character, %{type: 0, object_id: 3, name: "  Beep Boop "})

      assert PetCustomisations.customisation(character.id, 0, 3).name == "Beep Boop"
    end

    test "an invalid name is InvalidName", %{character: character} do
      for name <- ["", "   ", String.duplicate("x", 25), "<b>hi</b>", "tab\tname"] do
        assert [%ServerPetCustomisationFailed{reason: :invalid_name}] =
                 Pets.rename(character, %{type: 0, object_id: 3, name: name})
      end
    end

    test "names allow letters, digits, spaces, apostrophes and hyphens" do
      assert Pets.valid_name?("Sir Fluffs-a-Lot 2")
      assert Pets.valid_name?("D'Artagnan")
      assert Pets.valid_name?("Müller")
      refute Pets.valid_name?("a/b")
    end

    test "naming a mount the character doesn't have is InvalidObject", %{character: character} do
      assert [%ServerPetCustomisationFailed{reason: :invalid_object}] =
               Pets.rename(character, %{type: 1, object_id: @equivar, name: "Horse"})
    end
  end
end
