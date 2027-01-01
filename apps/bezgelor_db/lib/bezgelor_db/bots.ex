defmodule BezgelorDb.Bots do
  @moduledoc """
  Bot accounts and the profiles of bot characters (docs/plans/2026-12-14-player-bots-spec.md, sections 12
  and 14).

  Each bot has an account of its own, because the server runs one session per account. Such an account has
  kind `"bot"`, no password that could match and an address nobody can receive mail at;
  `BezgelorDb.Accounts.get_by_email/1` does not find it, so no login server and no page of the website lets
  it in. The database ties the kind, the account and the character together, so a person's character cannot be
  made a bot, nor a bot's account a person's.

  Limits count by **owner**: the account of the person who runs the bot.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{Account, BotProfile, Character}

  # Not a hex value, so no password's salt or verifier can equal it.
  @no_password "none"

  @doc "Make the account of one bot."
  @spec create_account() :: {:ok, Account.t()} | {:error, Ecto.Changeset.t()}
  def create_account do
    # `.invalid` is reserved for names that never resolve (RFC 2606).
    email = "bot-#{Ecto.UUID.generate()}@bots.invalid"

    %Account{kind: "bot"}
    |> Account.changeset(%{email: email, salt: @no_password, verifier: @no_password})
    |> Repo.insert()
  end

  @doc "Whether this is a bot's account."
  @spec bot_account?(integer()) :: boolean()
  def bot_account?(account_id),
    do: Repo.exists?(from(a in Account, where: a.id == ^account_id and a.kind == "bot"))

  @doc "Remove a bot account no character was made on."
  @spec discard_account(Account.t()) :: :ok
  def discard_account(%Account{id: id, kind: "bot"}) do
    Repo.delete_all(from(a in Account, where: a.id == ^id and a.kind == "bot"))
    :ok
  end

  @doc "Record a character as a bot."
  @spec create_profile(map()) :: {:ok, BotProfile.t()} | {:error, Ecto.Changeset.t()}
  def create_profile(attrs), do: %BotProfile{} |> BotProfile.changeset(attrs) |> Repo.insert()

  @doc "An owner's bots on a realm, with their characters, oldest first."
  @spec list(integer(), integer()) :: [BotProfile.t()]
  def list(owner_account_id, realm_id) do
    active()
    |> where([p], p.owner_account_id == ^owner_account_id and p.realm_id == ^realm_id)
    |> order_by([p], p.character_id)
    |> Repo.all()
  end

  @doc "Every bot on a realm, with its character."
  @spec list_all(integer()) :: [BotProfile.t()]
  def list_all(realm_id) do
    active() |> where([p], p.realm_id == ^realm_id) |> order_by([p], p.character_id) |> Repo.all()
  end

  @doc "An owner's bot by its character's name, or nil: also when it is another owner's."
  @spec get_owned(integer(), integer(), String.t()) :: BotProfile.t() | nil
  def get_owned(owner_account_id, realm_id, name) when is_binary(name) do
    name = name |> BezgelorDb.BotNames.bare() |> String.downcase()

    active()
    |> where([p, c], p.owner_account_id == ^owner_account_id and p.realm_id == ^realm_id)
    |> where([p, c], fragment("lower(?)", c.name) == ^name)
    |> Repo.one()
  end

  @doc "How many bots an owner has on a realm, online or not."
  @spec count(integer(), integer()) :: non_neg_integer()
  def count(owner_account_id, realm_id) do
    Repo.aggregate(
      from(p in BotProfile,
        where:
          p.owner_account_id == ^owner_account_id and p.realm_id == ^realm_id and
            p.status == "active"
      ),
      :count
    )
  end

  @doc """
  The highest level of the characters on a person's own account on a realm: the highest level their bots may be
  given. 0 with none. A bot's account always answers 0, so a bot never raises anyone's.
  """
  @spec level_cap(integer(), integer()) :: non_neg_integer()
  def level_cap(account_id, realm_id) do
    Repo.one(
      from(c in Character,
        join: a in Account,
        on: a.id == c.account_id,
        where:
          c.account_id == ^account_id and c.realm_id == ^realm_id and is_nil(c.deleted_at) and
            a.kind == "human",
        select: max(c.level)
      )
    ) || 0
  end

  @doc """
  Give an offline bot's character a level and the experience it stands for, and with `place` (`%{world_id, zone_id,
  position, rotation}`) put it there; nil leaves it where it is.
  """
  @spec assign_level(BotProfile.t(), 1..50, non_neg_integer(), map() | nil) ::
          {:ok, BotProfile.t()} | {:error, term()}
  def assign_level(%BotProfile{} = profile, level, total_xp, place \\ nil) when level in 1..50 do
    Repo.transaction(fn ->
      {1, _} =
        Repo.update_all(
          from(c in Character,
            where: c.id == ^profile.character_id and c.account_id == ^profile.account_id
          ),
          set: [level: level, total_xp: total_xp, time_played_level: 0] ++ stands_at(place)
        )

      profile |> BotProfile.changeset(%{assigned_level: level}) |> Repo.update!()
    end)
  end

  defp stands_at(nil), do: []

  defp stands_at(%{position: {x, y, z}, rotation: {yaw, pitch, roll}} = place) do
    [
      world_id: place.world_id,
      world_zone_id: place.zone_id,
      location_x: x,
      location_y: y,
      location_z: z,
      rotation_x: yaw,
      rotation_y: pitch,
      rotation_z: roll
    ]
  end

  @doc """
  Delete a bot: its character as a player deletes one, and its account. The name stays reserved.
  The caller makes sure it is offline.
  """
  @spec delete(BotProfile.t()) :: :ok | {:error, term()}
  def delete(%BotProfile{} = profile) do
    Repo.transaction(fn ->
      case BezgelorDb.Characters.delete_character(profile.account_id, profile.character_id) do
        {:ok, _character} -> :ok
        {:error, reason} -> Repo.rollback(reason)
      end

      Repo.update_all(from(p in BotProfile, where: p.character_id == ^profile.character_id),
        set: [status: "deleted"]
      )

      Repo.update_all(from(a in Account, where: a.id == ^profile.account_id and a.kind == "bot"),
        set: [deleted_at: DateTime.utc_now(:second)]
      )
    end)
    |> case do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # The name is in a join, so a bot whose character is gone is never listed.
  defp active do
    from(p in BotProfile,
      join: c in assoc(p, :character),
      where: p.status == "active" and is_nil(c.deleted_at),
      preload: [character: c]
    )
  end
end
