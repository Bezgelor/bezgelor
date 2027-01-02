defmodule BezgelorDb.CharactersTest do
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters}
  alias BezgelorDb.Schema.CharacterAppearance

  setup do
    %{account: create_account("char_test")}
  end

  describe "create_character/3" do
    test "creates character with valid attributes", %{account: account} do
      attrs = %{
        realm_id: ensure_realm().id,
        name: "TestHero",
        sex: 0,
        race: 1,
        class: 0,
        faction_id: 166,
        world_id: 1,
        world_zone_id: 1
      }

      appearance_attrs = %{
        hair_style: 5,
        hair_color: 3,
        skin_color: 2
      }

      assert {:ok, character} = Characters.create_character(account.id, attrs, appearance_attrs)
      assert character.name == "TestHero"
      assert character.sex == 0
      assert character.race == 1
      assert character.faction_id == 166
      assert character.appearance != nil
      assert character.appearance.hair_style == 5
      assert character.appearance.hair_color == 3
    end

    test "creates character without appearance attrs", %{account: account} do
      attrs = %{
        realm_id: ensure_realm().id,
        name: "NoAppearance",
        sex: 1,
        race: 4,
        class: 1,
        faction_id: 167,
        world_id: 1,
        world_zone_id: 1
      }

      assert {:ok, character} = Characters.create_character(account.id, attrs)
      assert character.name == "NoAppearance"
      assert character.appearance != nil
      assert character.appearance.hair_style == 0
    end

    test "rejects duplicate name", %{account: account} do
      attrs = %{
        realm_id: ensure_realm().id,
        name: "DuplicateName",
        sex: 0,
        race: 1,
        class: 0,
        faction_id: 166,
        world_id: 1,
        world_zone_id: 1
      }

      assert {:ok, _} = Characters.create_character(account.id, attrs)
      assert {:error, :name_taken} = Characters.create_character(account.id, attrs)
    end

    test "rejects name too short", %{account: account} do
      attrs = %{
        realm_id: ensure_realm().id,
        name: "AB",
        sex: 0,
        race: 1,
        class: 0,
        faction_id: 166,
        world_id: 1,
        world_zone_id: 1
      }

      assert {:error, :invalid_name} = Characters.create_character(account.id, attrs)
    end

    test "creates and renames characters at the length limits", %{account: account} do
      # 29 letters, and the space between the first and the last name.
      name = "Donut TheAmazingAndMagnificent"
      assert String.length(name) == 30
      character = create_character!(account.id, %{name: name})
      assert character.name == name
      assert {:ok, %{name: "Ash"}} = Characters.rename_character(account.id, character.id, "Ash")
      assert {:ok, %{name: ^name}} = Characters.rename_character(account.id, character.id, name)
      assert {:ok, %{original_name: ^name}} = Characters.delete_character(account.id, character.id)
    end

    test "rejects name too long", %{account: account} do
      attrs = %{
        realm_id: ensure_realm().id,
        name: String.duplicate("a", 31),
        sex: 0,
        race: 1,
        class: 0,
        faction_id: 166,
        world_id: 1,
        world_zone_id: 1
      }

      assert {:error, :invalid_name} = Characters.create_character(account.id, attrs)
    end

    test "rejects invalid name characters", %{account: account} do
      attrs = %{
        realm_id: ensure_realm().id,
        name: "Invalid@Name",
        sex: 0,
        race: 1,
        class: 0,
        faction_id: 166,
        world_id: 1,
        world_zone_id: 1
      }

      assert {:error, :invalid_name} = Characters.create_character(account.id, attrs)
    end

    test "rejects wrong faction for race", %{account: account} do
      # Draken (race 5) is Dominion-only
      attrs = %{
        realm_id: ensure_realm().id,
        name: "WrongFaction",
        sex: 0,
        race: 5,
        class: 0,
        faction_id: 167,
        world_id: 1,
        world_zone_id: 1
      }

      assert {:error, :invalid_faction} = Characters.create_character(account.id, attrs)
    end

    test "allows Cassian (race 1) with dominion faction", %{account: account} do
      attrs = %{
        realm_id: ensure_realm().id,
        name: "CassianChar",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 166,
        world_id: 1,
        world_zone_id: 1
      }

      assert {:ok, _character} = Characters.create_character(account.id, attrs)
    end

    test "allows dominion race with dominion faction", %{account: account} do
      attrs = %{
        realm_id: ensure_realm().id,
        name: "DominionChar",
        sex: 0,
        race: 13,
        class: 0,
        faction_id: 166,
        world_id: 1,
        world_zone_id: 1
      }

      assert {:ok, character} = Characters.create_character(account.id, attrs)
      assert character.faction_id == 166
    end
  end

  describe "list_characters/1" do
    test "returns empty list for new account", %{account: account} do
      assert [] == Characters.list_characters(account.id)
    end

    test "returns characters for account", %{account: account} do
      {:ok, _} =
        Characters.create_character(account.id, %{
          realm_id: ensure_realm().id,
          name: "Char1",
          sex: 0,
          race: 1,
          class: 0,
          faction_id: 166,
          world_id: 1,
          world_zone_id: 1
        })

      {:ok, _} =
        Characters.create_character(account.id, %{
          realm_id: ensure_realm().id,
          name: "Char2",
          sex: 1,
          race: 4,
          class: 1,
          faction_id: 167,
          world_id: 1,
          world_zone_id: 1
        })

      characters = Characters.list_characters(account.id)
      assert length(characters) == 2
      names = Enum.map(characters, & &1.name)
      assert "Char1" in names
      assert "Char2" in names
    end

    test "excludes deleted characters", %{account: account} do
      {:ok, char} =
        Characters.create_character(account.id, %{
          realm_id: ensure_realm().id,
          name: "ToDelete",
          sex: 0,
          race: 1,
          class: 0,
          faction_id: 166,
          world_id: 1,
          world_zone_id: 1
        })

      assert length(Characters.list_characters(account.id)) == 1

      {:ok, _} = Characters.delete_character(account.id, char.id)

      assert [] == Characters.list_characters(account.id)
    end

    test "preloads appearance", %{account: account} do
      {:ok, _} =
        Characters.create_character(
          account.id,
          %{
            realm_id: ensure_realm().id,
            name: "WithAppearance",
            sex: 0,
            race: 1,
            class: 0,
            faction_id: 166,
            world_id: 1,
            world_zone_id: 1
          },
          %{hair_style: 10}
        )

      [character] = Characters.list_characters(account.id)
      assert %CharacterAppearance{} = character.appearance
      assert character.appearance.hair_style == 10
    end
  end

  describe "get_character/2" do
    test "returns character by id", %{account: account} do
      {:ok, created} =
        Characters.create_character(account.id, %{
          realm_id: ensure_realm().id,
          name: "GetMe",
          sex: 0,
          race: 1,
          class: 0,
          faction_id: 166,
          world_id: 1,
          world_zone_id: 1
        })

      character = Characters.get_character(account.id, created.id)
      assert character.id == created.id
      assert character.name == "GetMe"
    end

    test "returns nil for wrong account", %{account: account} do
      {:ok, other_account} = Accounts.create_account("other@test.com", "password123")

      {:ok, created} =
        Characters.create_character(account.id, %{
          realm_id: ensure_realm().id,
          name: "NotYours",
          sex: 0,
          race: 1,
          class: 0,
          faction_id: 166,
          world_id: 1,
          world_zone_id: 1
        })

      assert nil == Characters.get_character(other_account.id, created.id)
    end

    test "returns nil for deleted character", %{account: account} do
      {:ok, created} =
        Characters.create_character(account.id, %{
          realm_id: ensure_realm().id,
          name: "Deleted",
          sex: 0,
          race: 1,
          class: 0,
          faction_id: 166,
          world_id: 1,
          world_zone_id: 1
        })

      {:ok, _} = Characters.delete_character(account.id, created.id)

      assert nil == Characters.get_character(account.id, created.id)
    end
  end

  describe "delete_character/2" do
    test "soft deletes character", %{account: account} do
      {:ok, created} =
        Characters.create_character(account.id, %{
          realm_id: ensure_realm().id,
          name: "ToDelete",
          sex: 0,
          race: 1,
          class: 0,
          faction_id: 166,
          world_id: 1,
          world_zone_id: 1
        })

      assert {:ok, deleted} = Characters.delete_character(account.id, created.id)
      assert deleted.deleted_at != nil
      assert deleted.original_name == "ToDelete"
    end

    test "returns error for non-existent character", %{account: account} do
      assert {:error, :not_found} = Characters.delete_character(account.id, 999_999)
    end

    test "returns error for wrong account", %{account: account} do
      {:ok, other_account} = Accounts.create_account("other2@test.com", "password123")

      {:ok, created} =
        Characters.create_character(account.id, %{
          realm_id: ensure_realm().id,
          name: "WrongOwner",
          sex: 0,
          race: 1,
          class: 0,
          faction_id: 166,
          world_id: 1,
          world_zone_id: 1
        })

      assert {:error, :not_found} = Characters.delete_character(other_account.id, created.id)
    end
  end

  describe "rename_character/3 (the owner's rename)" do
    setup %{account: account} do
      %{character: create_character!(account.id, %{name: "Old Name"})}
    end

    test "gives the account's character the new name", %{account: account, character: character} do
      assert {:ok, renamed} = Characters.rename_character(account.id, character.id, "New Name")
      assert renamed.id == character.id
      assert renamed.name == "New Name"
      assert Characters.get_character(character.id).name == "New Name"
      assert Characters.name_available?("Old Name")
    end

    test "another letter case of its own name is a new name", %{
      account: account,
      character: character
    } do
      assert {:ok, %{name: "old name"}} =
               Characters.rename_character(account.id, character.id, "old name")
    end

    test "the name it has now is refused: nothing would change", %{
      account: account,
      character: character
    } do
      assert {:error, :name_taken} = Characters.rename_check(account.id, character.id, "Old Name")

      assert {:error, :name_taken} =
               Characters.rename_character(account.id, character.id, "Old Name")
    end

    test "a name another character has is refused, whatever its case", %{
      account: account,
      character: character
    } do
      create_character!(create_account().id, %{name: "Somebody Else"})

      assert {:error, :name_taken} =
               Characters.rename_check(account.id, character.id, "somebody else")

      assert {:error, :name_taken} =
               Characters.rename_character(account.id, character.id, "SOMEBODY ELSE")

      assert Characters.get_character(character.id).name == "Old Name"
    end

    test "a deleted character's name is free again", %{account: account, character: character} do
      other_account = create_account()
      other = create_character!(other_account.id, %{name: "Gone Soon"})
      {:ok, _} = Characters.delete_character(other_account.id, other.id)

      assert {:ok, %{name: "Gone Soon"}} =
               Characters.rename_character(account.id, character.id, "Gone Soon")
    end

    test "a name of the wrong shape is refused", %{account: account, character: character} do
      for bad <- ["Ab", String.duplicate("a", 31), "Bad_Chars!", "Two  Spaces", " Leading", nil] do
        assert {:error, :invalid_name} = Characters.rename_check(account.id, character.id, bad)

        assert {:error, :invalid_name} =
                 Characters.rename_character(account.id, character.id, bad)
      end
    end

    test "another account's character, a deleted one and an unknown one are not found", %{
      account: account,
      character: character
    } do
      stranger = create_account()

      assert {:error, :not_found} =
               Characters.rename_character(stranger.id, character.id, "New Name")

      assert {:error, :not_found} = Characters.rename_character(account.id, -1, "New Name")

      {:ok, _} = Characters.delete_character(account.id, character.id)
      assert {:error, :not_found} = Characters.rename_check(account.id, character.id, "New Name")

      assert {:error, :not_found} =
               Characters.rename_character(account.id, character.id, "New Name")
    end
  end

  describe "count_characters/1" do
    test "returns 0 for new account", %{account: account} do
      assert 0 == Characters.count_characters(account.id)
    end

    test "counts non-deleted characters", %{account: account} do
      for i <- 1..3 do
        {:ok, _} =
          Characters.create_character(account.id, %{
            realm_id: ensure_realm().id,
            name: "Char#{i}",
            sex: 0,
            race: 1,
            class: 0,
            faction_id: 166,
            world_id: 1,
            world_zone_id: 1
          })
      end

      assert 3 == Characters.count_characters(account.id)
    end
  end

  describe "name_available?/1" do
    test "returns true for available name", %{account: _account} do
      assert Characters.name_available?("UnusedName")
    end

    test "returns false for taken name", %{account: account} do
      {:ok, _} =
        Characters.create_character(account.id, %{
          realm_id: ensure_realm().id,
          name: "TakenName",
          sex: 0,
          race: 1,
          class: 0,
          faction_id: 166,
          world_id: 1,
          world_zone_id: 1
        })

      refute Characters.name_available?("TakenName")
    end

    test "is case insensitive", %{account: account} do
      {:ok, _} =
        Characters.create_character(account.id, %{
          realm_id: ensure_realm().id,
          name: "CaseName",
          sex: 0,
          race: 1,
          class: 0,
          faction_id: 166,
          world_id: 1,
          world_zone_id: 1
        })

      refute Characters.name_available?("casename")
      refute Characters.name_available?("CASENAME")
      refute Characters.name_available?("CaSeName")
    end
  end

  describe "max_characters/0" do
    test "returns character limit" do
      assert Characters.max_characters() == 14
    end
  end

  describe "valid_race_faction?/2" do
    # Faction 166 = Dominion, 167 = Exile; race 1 is Human (Exile) / Cassian (Dominion).
    test "exile races with exile faction" do
      assert Characters.valid_race_faction?(1, 167)
      assert Characters.valid_race_faction?(3, 167)
      assert Characters.valid_race_faction?(4, 167)
      assert Characters.valid_race_faction?(16, 167)
    end

    test "dominion races with dominion faction" do
      assert Characters.valid_race_faction?(1, 166)
      assert Characters.valid_race_faction?(5, 166)
      assert Characters.valid_race_faction?(12, 166)
      assert Characters.valid_race_faction?(13, 166)
    end

    test "exile races with dominion faction invalid" do
      refute Characters.valid_race_faction?(3, 166)
      refute Characters.valid_race_faction?(4, 166)
      refute Characters.valid_race_faction?(16, 166)
    end

    test "dominion races with exile faction invalid" do
      refute Characters.valid_race_faction?(5, 167)
      refute Characters.valid_race_faction?(12, 167)
      refute Characters.valid_race_faction?(13, 167)
    end

    test "race ids outside the CharacterCreation table are invalid for both factions" do
      for race <- [0, 2, 99], faction <- [166, 167] do
        refute Characters.valid_race_faction?(race, faction)
      end
    end
  end
end
