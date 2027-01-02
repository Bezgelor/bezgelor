defmodule BezgelorDb.AccountFriends do
  @moduledoc """
  Persistence for account friends (friends across all of an account's
  characters, invited by email or by upgrading a character friend) and the
  account social settings (`BezgelorDb.Schema.AccountSocial`), as
  NexusForever's Friendship server keeps them. The rules are in
  `BezgelorWorld.Social.Friends`.
  """

  import Ecto.Query

  alias BezgelorDb.Repo

  alias BezgelorDb.Schema.{
    Account,
    AccountSocial,
    Character,
    FriendshipAccount,
    FriendshipAccountInvite
  }

  ## Social settings

  @doc "An account's settings (defaults when it never set any)."
  @spec social(integer()) :: AccountSocial.t()
  def social(account_id) do
    Repo.get(AccountSocial, account_id) || %AccountSocial{account_id: account_id}
  end

  @doc "Change an account's settings."
  @spec update_social(integer(), map()) :: {:ok, AccountSocial.t()} | {:error, Ecto.Changeset.t()}
  def update_social(account_id, attrs) do
    social(account_id)
    |> AccountSocial.changeset(Map.put(attrs, :account_id, account_id))
    |> Repo.insert_or_update()
  end

  @doc "The account with this email address (case-insensitive), if any."
  @spec account_by_email(String.t()) :: Account.t() | nil
  def account_by_email(email) when is_binary(email) do
    email = email |> String.trim() |> String.downcase()

    Repo.one(
      from a in Account,
        where: fragment("lower(?)", a.email) == ^email and is_nil(a.deleted_at) and a.kind == "human"
    )
  end

  @doc "When any character of the account was last online."
  @spec last_online(integer()) :: DateTime.t() | nil
  def last_online(account_id) do
    Repo.one(
      from c in Character,
        where: c.account_id == ^account_id and is_nil(c.deleted_at),
        select: max(c.last_online)
    )
  end

  ## Friendships

  @doc "An account's friendships: `[%{id, friend_account_id, note}]` (note is its own private note)."
  @spec list(integer()) :: [map()]
  def list(account_id) do
    from(f in FriendshipAccount,
      where: f.inviter_account_id == ^account_id or f.invitee_account_id == ^account_id,
      order_by: f.id
    )
    |> Repo.all()
    |> Enum.map(&view(&1, account_id))
  end

  @doc "The friendship with this id as `account_id` sees it, or nil if it isn't theirs."
  @spec get(integer(), integer()) :: map() | nil
  def get(id, account_id) do
    case Repo.get(FriendshipAccount, id) do
      %FriendshipAccount{inviter_account_id: ^account_id} = f -> view(f, account_id)
      %FriendshipAccount{invitee_account_id: ^account_id} = f -> view(f, account_id)
      _ -> nil
    end
  end

  @doc """
  The name an account shows to its friends. It is what `ServerFriendshipAccountList` carries and
  what the client sends back when a player whispers an account friend.

  1. The account's display name: the nickname the player set in the friends window.
  2. Without one, the name of its highest-level character (the oldest of equals).
  3. With no character either, `Account <id>`.

  The client says "Account Name or Nickname", and an account name is an e-mail address (what
  NexusForever sends): that is never shown here. See "Account friends" in
  docs/design/designed-values.md. Before the two are friends it is `invitation_name/1`.
  """
  @spec display_name(integer()) :: String.t()
  def display_name(account_id), do: display_names([account_id])[account_id]

  @doc """
  The name an account shows to somebody it is not friends with yet, on an invitation: its nickname,
  else `Account <id>`. A character's name is for friends (`display_name/1`).
  """
  @spec invitation_name(integer()) :: String.t()
  def invitation_name(account_id), do: social(account_id).nickname || "Account #{account_id}"

  @doc """
  The account friend of `account_id` whose display name is `name` (case-insensitive, as the
  client compares names), or nil. An account whisper names the friend this way rather than by
  one of its characters' names. When two friends show the same name, it is the one who has a
  character of that name.
  """
  @spec friend_by_display_name(integer(), String.t()) :: integer() | nil
  def friend_by_display_name(account_id, name) when is_binary(name) do
    name = name |> String.trim() |> String.downcase()
    friends = account_id |> list() |> Enum.map(& &1.friend_account_id)
    names = display_names(friends)

    case Enum.filter(friends, &(String.downcase(names[&1]) == name)) do
      [first, _ | _] = friends -> owner_among(friends, name) || first
      friends -> List.first(friends)
    end
  end

  @doc """
  The account friend of `account_id` with a character called `name` (case-insensitive), or nil. A
  deleted character counts too, after the others: the client keeps the name a friend had at login.
  """
  @spec friend_by_character_name(integer(), String.t()) :: integer() | nil
  def friend_by_character_name(account_id, name) when is_binary(name) do
    account_id
    |> list()
    |> Enum.map(& &1.friend_account_id)
    |> owner_among(name |> String.trim() |> String.downcase())
  end

  # The account among `account_ids` that has, or last had, a character of this name (in lower case). A
  # deleted character's own name is in `original_name`.
  defp owner_among([], _name), do: nil

  defp owner_among(account_ids, name) do
    Repo.one(
      from(c in Character,
        where:
          c.account_id in ^account_ids and
            fragment("lower(coalesce(?, ?))", c.original_name, c.name) == ^name,
        order_by: [desc_nulls_first: c.deleted_at, desc: c.id],
        limit: 1,
        select: c.account_id
      )
    )
  end

  # `%{account_id => name}` for all of these accounts (a whisper asks about every account friend
  # once, so they are read together).
  defp display_names([]), do: %{}

  defp display_names(account_ids) do
    nicknames =
      Repo.all(
        from s in AccountSocial,
          where: s.account_id in ^account_ids and not is_nil(s.nickname),
          select: {s.account_id, s.nickname}
      )
      |> Map.new()

    characters = character_names(Enum.reject(account_ids, &is_map_key(nicknames, &1)))

    Map.new(account_ids, fn id ->
      {id, nicknames[id] || characters[id] || "Account #{id}"}
    end)
  end

  defp character_names([]), do: %{}

  defp character_names(account_ids) do
    Repo.all(
      from c in Character,
        where: c.account_id in ^account_ids and is_nil(c.deleted_at),
        distinct: c.account_id,
        order_by: [asc: c.account_id, desc: c.level, asc: c.id],
        select: {c.account_id, c.name}
    )
    |> Map.new()
  end

  @doc "Are the two accounts friends? Returns the friendship id or nil."
  @spec friendship_id(integer(), integer()) :: integer() | nil
  def friendship_id(a, b) do
    Repo.one(
      from f in FriendshipAccount,
        where:
          (f.inviter_account_id == ^a and f.invitee_account_id == ^b) or
            (f.inviter_account_id == ^b and f.invitee_account_id == ^a),
        select: f.id
    )
  end

  @doc "How many account friends an account has."
  @spec count(integer()) :: non_neg_integer()
  def count(account_id) do
    Repo.one(
      from f in FriendshipAccount,
        where: f.inviter_account_id == ^account_id or f.invitee_account_id == ^account_id,
        select: count(f.id)
    )
  end

  @doc "Make two accounts friends."
  @spec create(integer(), integer()) :: {:ok, FriendshipAccount.t()} | {:error, Ecto.Changeset.t()}
  def create(inviter_account_id, invitee_account_id) do
    %FriendshipAccount{}
    |> FriendshipAccount.changeset(%{
      inviter_account_id: inviter_account_id,
      invitee_account_id: invitee_account_id
    })
    |> Repo.insert()
  end

  @doc "End a friendship; returns the friend's account id."
  @spec delete(integer(), integer()) :: {:ok, integer()} | :error
  def delete(id, account_id) do
    with %{friend_account_id: friend} <- get(id, account_id),
         {:ok, _} <- Repo.delete(%FriendshipAccount{id: id}) do
      {:ok, friend}
    else
      _ -> :error
    end
  end

  @doc "Set `account_id`'s private note on the friendship."
  @spec set_note(integer(), integer(), String.t()) :: :ok | :error
  def set_note(id, account_id, note) do
    case Repo.get(FriendshipAccount, id) do
      %FriendshipAccount{inviter_account_id: ^account_id} = f ->
        f |> FriendshipAccount.changeset(%{inviter_note: note}) |> Repo.update() |> ok()

      %FriendshipAccount{invitee_account_id: ^account_id} = f ->
        f |> FriendshipAccount.changeset(%{invitee_note: note}) |> Repo.update() |> ok()

      _ ->
        :error
    end
  end

  defp ok({:ok, _}), do: :ok
  defp ok(_), do: :error

  defp view(%FriendshipAccount{} = f, account_id) do
    if f.inviter_account_id == account_id,
      do: %{id: f.id, friend_account_id: f.invitee_account_id, note: f.inviter_note},
      else: %{id: f.id, friend_account_id: f.inviter_account_id, note: f.invitee_note}
  end

  ## Invites

  @doc "Create an account invite valid for `lifetime_minutes`."
  @spec create_invite(integer(), integer(), String.t() | nil, pos_integer()) ::
          {:ok, FriendshipAccountInvite.t()} | {:error, Ecto.Changeset.t()}
  def create_invite(inviter_id, invitee_id, note, lifetime_minutes) do
    expires_at =
      DateTime.utc_now() |> DateTime.add(lifetime_minutes * 60, :second) |> DateTime.truncate(:second)

    %FriendshipAccountInvite{}
    |> FriendshipAccountInvite.changeset(%{
      inviter_account_id: inviter_id,
      invitee_account_id: invitee_id,
      note: note,
      expires_at: expires_at
    })
    |> Repo.insert()
  end

  @doc "The invite with this id."
  @spec get_invite(integer()) :: FriendshipAccountInvite.t() | nil
  def get_invite(id), do: Repo.get(FriendshipAccountInvite, id)

  @doc "The pending invite from `inviter_id` to `invitee_id` (in either direction), if any."
  @spec pending_invite(integer(), integer()) :: FriendshipAccountInvite.t() | nil
  def pending_invite(a, b) do
    Repo.one(
      from i in FriendshipAccountInvite,
        where:
          (i.inviter_account_id == ^a and i.invitee_account_id == ^b) or
            (i.inviter_account_id == ^b and i.invitee_account_id == ^a),
        limit: 1
    )
  end

  @doc "The unexpired invites an account has received, with the inviter's account."
  @spec invites_for(integer()) :: [{FriendshipAccountInvite.t(), Account.t()}]
  def invites_for(account_id) do
    now = DateTime.utc_now()

    from(i in FriendshipAccountInvite,
      join: a in Account,
      on: a.id == i.inviter_account_id,
      where: i.invitee_account_id == ^account_id and i.expires_at > ^now,
      order_by: i.id,
      select: {i, a}
    )
    |> Repo.all()
  end

  @doc "How many invites an account has waiting."
  @spec invite_count(integer()) :: non_neg_integer()
  def invite_count(account_id) do
    now = DateTime.utc_now()

    Repo.one(
      from i in FriendshipAccountInvite,
        where: i.invitee_account_id == ^account_id and i.expires_at > ^now,
        select: count(i.id)
    )
  end

  @doc "Delete an invite."
  @spec delete_invite(FriendshipAccountInvite.t()) :: {:ok, term()} | {:error, term()}
  def delete_invite(%FriendshipAccountInvite{} = invite), do: Repo.delete(invite)

  @doc "Mark an invite of `account_id` as seen."
  @spec mark_seen(integer(), integer()) :: non_neg_integer()
  def mark_seen(id, account_id) do
    {n, _} =
      from(i in FriendshipAccountInvite, where: i.id == ^id and i.invitee_account_id == ^account_id)
      |> Repo.update_all(set: [seen: true])

    n
  end
end
