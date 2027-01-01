defmodule BezgelorDb.BotsTest do
  use BezgelorDb.DataCase

  import Ecto.Query

  alias BezgelorDb.{Accounts, BotTokens, BotNames, Bots, Characters, Repo}
  alias BezgelorDb.Schema.{Account, BotProfile}

  setup do
    realm = ensure_realm()
    {owner, hero} = account_with_character(%{level: 12})
    %{realm: realm.id, owner: owner, hero: hero}
  end

  defp name, do: "Bot" <> for(_ <- 1..8, into: "", do: <<Enum.random(?a..?z)>>)

  defp bot!(ctx, opts \\ []) do
    name = Keyword.get(opts, :name, name())
    :ok = BotNames.reserve(name, 1)
    {:ok, account} = Bots.create_account()
    character = create_character!(account.id, %{name: name})
    :ok = BotNames.given(name, character.id)

    {:ok, profile} =
      Bots.create_profile(%{
        character_id: character.id,
        account_id: account.id,
        owner_account_id: ctx.owner.id,
        realm_id: ctx.realm
      })

    {name, account, character, profile}
  end

  describe "a bot's account" do
    test "no login finds it, whatever is typed" do
      {:ok, bot} = Bots.create_account()
      assert bot.kind == "bot"
      assert Accounts.get_by_email(bot.email) == nil
      assert BezgelorDb.AccountFriends.account_by_email(bot.email) == nil

      # Even with a session key on the row
      key = String.duplicate("AB", 16)

      Repo.update_all(from(a in Account, where: a.id == ^bot.id),
        set: [session_key: key, session_key_created_at: DateTime.utc_now(:second)]
      )

      assert {:error, _} = Accounts.validate_session_key_with_account(bot.email, key, bot.id)
    end

    test "is not in the list or the count of accounts" do
      before = Accounts.count_accounts()
      {:ok, bot} = Bots.create_account()
      assert Accounts.count_accounts() == before
      assert Accounts.list_accounts(search: bot.email) == []
      assert Accounts.list_accounts_with_character_counts(search: bot.email) == []
    end
  end

  describe "what the database refuses" do
    test "a profile for a person's character", ctx do
      assert {:error, changeset} =
               Bots.create_profile(%{
                 character_id: ctx.hero.id,
                 account_id: ctx.owner.id,
                 owner_account_id: ctx.owner.id,
                 realm_id: ctx.realm
               })

      assert changeset.errors[:account_id]
    end

    test "a profile that names another account than the character's", ctx do
      {:ok, bot} = Bots.create_account()

      assert {:error, changeset} =
               Bots.create_profile(%{
                 character_id: ctx.hero.id,
                 account_id: bot.id,
                 owner_account_id: ctx.owner.id,
                 realm_id: ctx.realm
               })

      assert changeset.errors[:character_id]
    end

    test "turning a bot's account into a person's", ctx do
      {_, account, _, _} = bot!(ctx)

      assert_raise Postgrex.Error, ~r/bot_profiles/, fn ->
        Repo.update_all(from(a in Account, where: a.id == ^account.id), set: [kind: "human"])
      end
    end
  end

  describe "names" do
    test "a bot's is shown with the suffix, a person's is not, and both forms find the character",
         ctx do
      {name, _, character, _} = bot!(ctx)
      assert BotNames.shown(name) == name <> " [bot]"
      assert BotNames.shown(ctx.hero.name) == ctx.hero.name
      assert BotNames.bare(name <> " [Bot]") == name
      assert BotNames.bare("[bot]") == "[bot]"
      assert Characters.get_character_by_name(name <> " [bot]").id == character.id
      assert Characters.get_character_by_name(name).id == character.id
    end

    test "a person cannot take a bot's name, not by creating, renaming or restoring", ctx do
      {name, _, _, profile} = bot!(ctx)

      attrs = %{
        name: String.upcase(name),
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 166,
        world_id: 870,
        world_zone_id: 1,
        realm_id: ctx.realm
      }

      assert {:error, :name_taken} = Characters.create_character(ctx.owner.id, attrs)

      # Also once the bot is gone
      :ok = Bots.delete(profile)
      refute Characters.name_taken?(name)
      assert {:error, :name_taken} = Characters.create_character(ctx.owner.id, attrs)
      assert {:error, :name_taken} = Characters.admin_rename(ctx.hero, name)

      assert {:error, :name_taken} =
               Characters.rename_check(ctx.hero.account_id, ctx.hero.id, name)

      gone = %{ctx.hero | original_name: name}
      assert {:error, :name_taken} = Characters.admin_restore_character(gone)
    end

    test "a bot cannot take a person's name or another bot's", ctx do
      {name, _, _, _} = bot!(ctx)
      assert {:error, :name_taken} = BotNames.reserve(String.downcase(name))
      assert {:error, :name_taken} = BotNames.reserve(ctx.hero.name)
    end

    test "a name whose bot was never made is given back; a used one is not", ctx do
      free = name()
      :ok = BotNames.reserve(free)
      :ok = BotNames.release(free)
      refute BotNames.bot?(free)
      refute BotNames.reserved?(free)

      {used, _, _, _} = bot!(ctx)
      :ok = BotNames.release(used)
      assert BotNames.reserved?(used)
    end
  end

  describe "an owner's bots" do
    test "only the owner's are found", ctx do
      {name, _, character, _} = bot!(ctx)
      {stranger, _} = account_with_character()
      assert [%BotProfile{character_id: id}] = Bots.list(ctx.owner.id, ctx.realm)
      assert id == character.id
      assert Bots.get_owned(ctx.owner.id, ctx.realm, name <> " [bot]").character_id == id
      assert Bots.get_owned(stranger.id, ctx.realm, name) == nil
      assert Bots.count(ctx.owner.id, ctx.realm) == 1
      assert Bots.count(stranger.id, ctx.realm) == 0
    end

    test "the level cap is the highest on the person's own account; a bot raises nobody's", ctx do
      assert Bots.level_cap(ctx.owner.id, ctx.realm) == 12
      {_, account, character, profile} = bot!(ctx)
      {:ok, profile} = Bots.assign_level(profile, 12, 34_567)
      assert profile.assigned_level == 12
      assert %{level: 12, total_xp: 34_567} = Characters.get_character(character.id)
      assert Bots.level_cap(account.id, ctx.realm) == 0
    end

    test "deleting one removes the character and closes the account", ctx do
      {name, account, character, profile} = bot!(ctx)
      assert :ok = Bots.delete(profile)
      assert Characters.get_character(character.id) == nil
      assert Accounts.get_by_id(account.id).deleted_at
      assert Bots.list(ctx.owner.id, ctx.realm) == []
      assert Bots.get_owned(ctx.owner.id, ctx.realm, name) == nil
    end
  end

  describe "tokens" do
    test "a token works on its realm until it is revoked, and is not stored", ctx do
      assert {:ok, row, "blt_" <> _ = token} = BotTokens.issue(ctx.owner.id, ctx.realm, "my bot")
      assert {:ok, %{account_id: account_id}} = BotTokens.verify(token, ctx.realm)
      assert account_id == ctx.owner.id
      assert BotTokens.verify(token, ctx.realm + 1) == :error
      assert BotTokens.verify(token <> "x", ctx.realm) == :error
      assert BotTokens.verify(nil, ctx.realm) == :error
      assert [%{last_used_at: %DateTime{}} = kept] = BotTokens.list(ctx.owner.id, ctx.realm)

      refute inspect(kept, limit: :infinity) =~
               Base.url_decode64!(String.slice(token, 4..-1//1), padding: false) |> inspect()

      assert kept.token_hash == :crypto.hash(:sha256, token)

      {stranger, _} = account_with_character()
      assert {:error, :not_found} = BotTokens.revoke(stranger.id, row.id)
      assert BotTokens.valid?(row.id)
      assert {:ok, _} = BotTokens.revoke(ctx.owner.id, row.id)
      assert BotTokens.verify(token, ctx.realm) == :error
      refute BotTokens.valid?(row.id)
      assert {:error, :not_found} = BotTokens.renew(ctx.owner.id, row.id)
    end

    test "an expired token does not work; renewing it makes it work again", ctx do
      {:ok, row, token} = BotTokens.issue(ctx.owner.id, ctx.realm, "old")
      past = DateTime.add(DateTime.utc_now(:second), -60)

      Repo.update_all(from(k in "bot_link_tokens", where: k.id == ^row.id),
        set: [expires_at: past]
      )

      assert BotTokens.verify(token, ctx.realm) == :error
      assert {:ok, _} = BotTokens.renew(ctx.owner.id, row.id)
      assert {:ok, _} = BotTokens.verify(token, ctx.realm)
    end

    test "a token works for 30 days, or as long as the server says", ctx do
      {:ok, row, _} = BotTokens.issue(ctx.owner.id, ctx.realm, "a")
      assert DateTime.diff(row.expires_at, DateTime.utc_now(), :hour) in 719..720
      Application.put_env(:bezgelor_db, :bot_token_days, 7)
      on_exit(fn -> Application.delete_env(:bezgelor_db, :bot_token_days) end)
      {:ok, short, _} = BotTokens.issue(ctx.owner.id, ctx.realm, "b")
      {:ok, renewed} = BotTokens.renew(ctx.owner.id, row.id)

      for t <- [short, renewed],
          do: assert(DateTime.diff(t.expires_at, DateTime.utc_now(), :hour) in 167..168)
    end

    test "names and the number of tokens have limits", ctx do
      assert {:error, :invalid_name} = BotTokens.issue(ctx.owner.id, ctx.realm, "  ")
      for n <- 1..20, do: {:ok, _, _} = BotTokens.issue(ctx.owner.id, ctx.realm, "k#{n}")
      assert {:error, :too_many_tokens} = BotTokens.issue(ctx.owner.id, ctx.realm, "one more")
    end
  end
end
