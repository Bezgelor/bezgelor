defmodule BezgelorDb.ModulesTest do
  use BezgelorDb.DataCase

  alias Bezgelor.Hooks
  alias Bezgelor.Hooks.CharacterDeleted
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

  # Issue #2309.
  describe "reward_once/5" do
    test "pays a key once per module, realm and character" do
      me = self()

      pay = fn ->
        send(me, :paid)
        {:ok, 77}
      end

      assert {:ok, :sent} = Modules.reward_once("m", 1, 5, "ten", pay)
      assert_received :paid
      assert {:ok, :already_sent} = Modules.reward_once("m", 1, 5, "ten", pay)
      refute_received :paid

      assert [%{mail_id: 77, key: "ten"}] = BezgelorDb.Repo.all(BezgelorDb.Schema.ModuleReward)

      for {module, realm, character, key} <- [
            {"m", 1, 5, "twenty"},
            {"m", 1, 6, "ten"},
            {"m", 2, 5, "ten"},
            {"n", 1, 5, "ten"}
          ] do
        assert {:ok, :sent} = Modules.reward_once(module, realm, character, key, pay)
        assert_received :paid
      end
    end

    test "what could not be paid is not remembered" do
      assert {:error, :full} = Modules.reward_once("m", 1, 5, "ten", fn -> {:error, :full} end)

      assert_raise RuntimeError, fn ->
        Modules.reward_once("m", 1, 5, "ten", fn -> raise "no" end)
      end

      assert BezgelorDb.Repo.all(BezgelorDb.Schema.ModuleReward) == []
      assert {:ok, :sent} = Modules.reward_once("m", 1, 5, "ten", fn -> {:ok, 1} end)
    end
  end

  describe "the event character_deleted" do
    setup do
      Process.register(self(), :character_deleted_test)
      Hooks.put_table(%{{:event, :character_deleted} => [{:m, :character_deleted_test}]})
      on_exit(fn -> Hooks.put_table(%{}) end)
    end

    test "tells a module who was deleted, once it is stored" do
      {account, character} = account_with_character()
      {:ok, _} = BezgelorDb.Characters.delete_character(account.id, character.id)

      assert_received {:bezgelor_event, :character_deleted, %CharacterDeleted{} = deleted}
      assert deleted.character_id == character.id
      assert deleted.account_id == account.id
      assert deleted.realm_id == character.realm_id
      assert deleted.name == character.name
    end

    test "says nothing of a deletion that was taken back" do
      {account, character} = account_with_character()

      BezgelorDb.Repo.transaction(fn ->
        {:ok, _} = BezgelorDb.Characters.delete_character(account.id, character.id)
        refute_received {:bezgelor_event, _, _}
        BezgelorDb.Repo.rollback(:no)
      end)

      refute_received {:bezgelor_event, _, _}
    end
  end
end
