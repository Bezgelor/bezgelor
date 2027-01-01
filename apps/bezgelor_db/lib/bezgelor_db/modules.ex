defmodule BezgelorDb.Modules do
  @moduledoc """
  Which server modules a realm enables and their settings (`BezgelorDb.Schema.ModuleRealm`,
  `BezgelorDb.Schema.ModuleSetting`). The module system itself is `apps/bezgelor_modules`.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Characters
  alias BezgelorDb.Schema.{Account, ModuleCharacter, ModuleRealm, ModuleReward, ModuleSetting}

  @doc "The ids of the modules enabled on `realm_id`."
  @spec enabled(integer()) :: [String.t()]
  def enabled(realm_id) do
    Repo.all(
      from(r in ModuleRealm, where: r.realm_id == ^realm_id and r.enabled, select: r.module)
    )
  end

  @doc "Enable or disable a module on a realm."
  @spec set_enabled(String.t(), integer(), boolean(), integer() | nil) ::
          {:ok, ModuleRealm.t()} | {:error, Ecto.Changeset.t()}
  def set_enabled(module, realm_id, enabled?, account_id \\ nil) do
    %ModuleRealm{}
    |> ModuleRealm.changeset(%{
      module: module,
      realm_id: realm_id,
      enabled: enabled?,
      updated_by_account_id: account_id
    })
    |> Repo.insert(
      on_conflict: {:replace, [:enabled, :updated_by_account_id, :updated_at]},
      conflict_target: [:module, :realm_id]
    )
  end

  @doc """
  A module's stored settings for a realm: `%{"key" => value}`. A realm's own row wins over the row that
  applies to every realm.
  """
  @spec settings(String.t(), integer()) :: %{String.t() => term()}
  def settings(module, realm_id) do
    from(s in ModuleSetting,
      where: s.module == ^module and s.realm_id in [0, ^realm_id],
      order_by: [asc: s.realm_id]
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn s, acc -> Map.put(acc, s.key, s.value["v"]) end)
  end

  @doc "Store one setting. `realm_id` 0 is the value for every realm."
  @spec put_setting(String.t(), integer(), String.t(), term(), integer() | nil) ::
          {:ok, ModuleSetting.t()} | {:error, Ecto.Changeset.t()}
  def put_setting(module, realm_id, key, value, account_id \\ nil) do
    %ModuleSetting{}
    |> ModuleSetting.changeset(%{
      module: module,
      realm_id: realm_id,
      key: key,
      value: %{"v" => value},
      updated_by_account_id: account_id
    })
    |> Repo.insert(
      on_conflict: {:replace, [:value, :updated_by_account_id, :updated_at]},
      conflict_target: [:module, :realm_id, :key]
    )
  end

  @doc """
  Run the Ecto migrations in `path` in the Postgres schema `prefix` (created if missing), which also holds their
  `schema_migrations`: a module's own tables (`Bezgelor.Modules.Migrate`). Running it again does nothing when
  everything has run. The migrator's table lock is not used: only the module registry migrates, one module at a
  time.
  """
  @spec migrate(Path.t(), String.t()) :: :ok
  def migrate(path, prefix) do
    Repo.query!(~s(CREATE SCHEMA IF NOT EXISTS "#{prefix}"))

    Ecto.Migrator.run(Repo, path, :up,
      all: true,
      prefix: prefix,
      log: false,
      migration_lock: false
    )

    :ok
  end

  @doc """
  Count `amount` of `kind` (`"item"` or `"credits"`) against a module's daily cap, in one statement: `:ok` when
  the day's total stays within `cap`, `{:error, :cap}` (nothing counted) when it would not.
  """
  @spec mint(String.t(), String.t(), pos_integer(), integer(), Date.t()) :: :ok | {:error, :cap}
  def mint(module, kind, amount, cap, day \\ Date.utc_today())

  def mint(module, kind, amount, cap, day)
      when is_integer(amount) and amount > 0 and is_integer(cap) and amount <= cap do
    %{num_rows: rows} =
      Repo.query!(
        """
        INSERT INTO module_mints AS m (module, day, kind, amount) VALUES ($1, $2, $3, $4)
        ON CONFLICT (module, day, kind) DO UPDATE SET amount = m.amount + EXCLUDED.amount
        WHERE m.amount + EXCLUDED.amount <= $5
        """,
        [module, day, kind, amount, cap]
      )

    if rows == 1, do: :ok, else: {:error, :cap}
  end

  def mint(_module, _kind, _amount, _cap, _day), do: {:error, :cap}

  @doc "What a module has minted of `kind` on `day`."
  @spec minted(String.t(), String.t(), Date.t()) :: non_neg_integer()
  def minted(module, kind, day \\ Date.utc_today()) do
    %{rows: rows} =
      Repo.query!(
        "SELECT amount FROM module_mints WHERE module = $1 AND day = $2 AND kind = $3",
        [module, day, kind]
      )

    case rows do
      [[amount]] -> amount
      [] -> 0
    end
  end

  @doc """
  Pay a character one reward of a module, once for all time: `pay` runs only when `key` has not been paid to the
  character by this module before, in the transaction that stores the key. It answers `{:ok, mail_id}` or
  `{:error, reason}`.

  `{:ok, :sent}` when it was paid now, `{:ok, :already_sent}` when it had been, `{:error, reason}` when it could not
  be: then the key is not stored either, and the next call tries again. Of two calls at once the second waits for the
  first to commit, and pays only if that one failed.
  """
  @spec reward_once(String.t(), integer(), integer(), String.t(), (-> {:ok, integer()}
                                                                      | {:error, term()})) ::
          {:ok, :sent | :already_sent} | {:error, term()}
  def reward_once(module, realm_id, character_id, key, pay) do
    Repo.transaction(fn ->
      row = %{
        module: module,
        realm_id: realm_id,
        character_id: character_id,
        key: key,
        inserted_at: DateTime.utc_now(:second)
      }

      with {1, _} <- Repo.insert_all(ModuleReward, [row], on_conflict: :nothing),
           {:ok, mail_id} <- pay.() do
        from(r in ModuleReward,
          where:
            r.module == ^module and r.realm_id == ^realm_id and r.character_id == ^character_id and
              r.key == ^key
        )
        |> Repo.update_all(set: [mail_id: mail_id])

        :sent
      else
        {0, _} -> :already_sent
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc """
  The character `name` of a module on a realm, made on first use: an account of kind `"module"` (an address
  nobody can receive mail at and no password that could match, so nobody can sign in to it) and a character
  that never logs in. `attrs` are the character's own fields (`:race`, `:class`, `:faction_id`, `:sex`,
  `:world_id`, `:world_zone_id`, ...).
  """
  @spec character(String.t(), integer(), String.t(), map()) ::
          {:ok, %{account_id: integer(), character_id: integer()}} | {:error, term()}
  def character(module, realm_id, name, attrs) do
    case Repo.get_by(ModuleCharacter, module: module, realm_id: realm_id, name: name) do
      %ModuleCharacter{} = row ->
        {:ok, %{account_id: row.account_id, character_id: row.character_id}}

      nil ->
        create_character(module, realm_id, name, attrs)
    end
  end

  # The advisory lock keeps two first calls from making two characters.
  defp create_character(module, realm_id, name, attrs) do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1))", [
        "module_character:#{module}:#{realm_id}:#{name}"
      ])

      case Repo.get_by(ModuleCharacter, module: module, realm_id: realm_id, name: name) do
        %ModuleCharacter{} = row ->
          %{account_id: row.account_id, character_id: row.character_id}

        nil ->
          with {:ok, account} <- new_account(),
               {:ok, character} <-
                 Characters.create_character(
                   account.id,
                   Map.merge(attrs, %{name: name, realm_id: realm_id})
                 ),
               {:ok, _row} <-
                 Repo.insert(%ModuleCharacter{
                   module: module,
                   realm_id: realm_id,
                   name: name,
                   account_id: account.id,
                   character_id: character.id
                 }) do
            %{account_id: account.id, character_id: character.id}
          else
            {:error, reason} -> Repo.rollback(reason)
          end
      end
    end)
  end

  @no_password "none"

  defp new_account do
    email = "module-#{Ecto.UUID.generate()}@modules.invalid"

    %Account{kind: "module"}
    |> Account.changeset(%{email: email, salt: @no_password, verifier: @no_password})
    |> Repo.insert()
  end
end
