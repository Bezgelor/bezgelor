defmodule BezgelorDb.ModulesTest do
  use BezgelorDb.DataCase

  alias BezgelorDb.Modules

  describe "mint/5" do
    test "counts against the cap of the day and refuses what would pass it" do
      day = ~D[2026-12-20]
      assert :ok = Modules.mint("m", "item", 60, 100, day)
      assert :ok = Modules.mint("m", "item", 40, 100, day)
      assert {:error, :cap} = Modules.mint("m", "item", 1, 100, day)
      assert Modules.minted("m", "item", day) == 100
    end

    test "a refused mint counts nothing, also on the first call of the day" do
      day = ~D[2026-12-21]
      assert {:error, :cap} = Modules.mint("m", "item", 101, 100, day)
      assert Modules.minted("m", "item", day) == 0
      assert {:error, :cap} = Modules.mint("m", "item", 1, 0, day)
    end

    test "a new day starts from zero; modules and kinds are counted apart" do
      assert :ok = Modules.mint("m", "item", 100, 100, ~D[2026-12-22])
      assert :ok = Modules.mint("m", "item", 100, 100, ~D[2026-12-23])
      assert :ok = Modules.mint("other", "item", 100, 100, ~D[2026-12-22])
      assert :ok = Modules.mint("m", "credits", 100, 100, ~D[2026-12-22])
    end

    test "minted/3 reads one kind of one module on one day" do
      day = ~D[2026-12-24]
      assert :ok = Modules.mint("m", "item", 7, 100, day)
      assert :ok = Modules.mint("m", "credits", 30, 100, day)
      assert Modules.minted("m", "item", day) == 7
      assert Modules.minted("m", "credits", day) == 30
      assert Modules.minted("other", "item", day) == 0
    end

    test "an amount that is not a positive integer is refused" do
      assert {:error, :cap} = Modules.mint("m", "item", 0, 100)
      assert {:error, :cap} = Modules.mint("m", "item", -5, 100)
    end
  end

  describe "character/4" do
    defp attrs, do: %{sex: 0, race: 1, class: 1, faction_id: 167, world_id: 1, world_zone_id: 1}

    test "makes one character and one account per name, and finds it again" do
      realm = ensure_realm()
      assert {:ok, first} = Modules.character("m", realm.id, "Market Maker", attrs())
      assert {:ok, ^first} = Modules.character("m", realm.id, "Market Maker", attrs())
      assert {:ok, second} = Modules.character("m", realm.id, "Second Maker", attrs())
      refute second.character_id == first.character_id
      assert BezgelorDb.Accounts.get_by_id(first.account_id).kind == "module"
    end

    test "a name a player has is refused and leaves no account behind" do
      realm = ensure_realm()
      account = create_account()
      create_character!(account.id, %{name: "Taken Name"})
      before = BezgelorDb.Repo.aggregate(BezgelorDb.Schema.Account, :count)
      assert {:error, _} = Modules.character("m", realm.id, "Taken Name", attrs())
      assert BezgelorDb.Repo.aggregate(BezgelorDb.Schema.Account, :count) == before
    end
  end
end
