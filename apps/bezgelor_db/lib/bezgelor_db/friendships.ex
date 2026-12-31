defmodule BezgelorDb.Friendships do
  @moduledoc """
  Persistence for the character friends list: friends, rivals and ignores
  (`BezgelorDb.Schema.Friendship`) and friend invites
  (`BezgelorDb.Schema.FriendshipInvite`), as NexusForever's Friendship server
  keeps them. The rules (limits, who may invite whom) are in
  `BezgelorWorld.Social.Friends.Core`; this module only reads and writes.

  A friendship type is 0 friend, 1 ignore, 3 rival, 4 friend and rival.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{Character, Friendship, FriendshipInvite}

  @friend_types [0, 4]
  @rival_types [3, 4]

  ## Characters

  @doc "A character (not deleted) by id, without its appearance."
  @spec character(integer()) :: Character.t() | nil
  def character(id) do
    Repo.one(from c in Character, where: c.id == ^id and is_nil(c.deleted_at))
  end

  @doc "A character (not deleted) by name, case-insensitive, without its appearance."
  @spec character_by_name(String.t()) :: Character.t() | nil
  def character_by_name(name) do
    lower = name |> String.trim() |> String.downcase()

    Repo.one(
      from c in Character, where: fragment("lower(?)", c.name) == ^lower and is_nil(c.deleted_at)
    )
  end

  @doc "Record that a character was last online now."
  @spec touch_last_online(integer()) :: :ok
  def touch_last_online(id) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    Repo.update_all(from(c in Character, where: c.id == ^id), set: [last_online: now])
    :ok
  end

  ## Friends, rivals, ignores

  @doc "The entries of a character's list (those it added), oldest first."
  @spec list(integer()) :: [Friendship.t()]
  def list(character_id) do
    from(f in Friendship, where: f.character_id == ^character_id, order_by: f.id)
    |> Repo.all()
  end

  @doc "The entry with this id."
  @spec get(integer()) :: Friendship.t() | nil
  def get(id), do: Repo.get(Friendship, id)

  @doc "A character's entry for another character."
  @spec get_pair(integer(), integer()) :: Friendship.t() | nil
  def get_pair(character_id, friend_character_id) do
    Repo.get_by(Friendship, character_id: character_id, friend_character_id: friend_character_id)
  end

  @doc "How many entries of a kind (`:friend`, `:rival`, `:ignore`) a character has."
  @spec count(integer(), :friend | :rival | :ignore) :: non_neg_integer()
  def count(character_id, kind) do
    types =
      case kind do
        :friend -> @friend_types
        :rival -> @rival_types
        :ignore -> [1]
      end

    Repo.one(
      from f in Friendship,
        where: f.character_id == ^character_id and f.type in ^types,
        select: count(f.id)
    )
  end

  @doc "Add an entry (or change its type and note if the pair exists)."
  @spec put(integer(), integer(), integer(), String.t() | nil) ::
          {:ok, Friendship.t()} | {:error, Ecto.Changeset.t()}
  def put(character_id, friend_character_id, type, note \\ nil) do
    case get_pair(character_id, friend_character_id) do
      nil ->
        %Friendship{}
        |> Friendship.changeset(%{
          character_id: character_id,
          friend_character_id: friend_character_id,
          type: type,
          note: note
        })
        |> Repo.insert()

      existing ->
        existing |> Friendship.changeset(%{type: type}) |> Repo.update()
    end
  end

  @doc "Change an entry's type."
  @spec set_type(Friendship.t(), integer()) :: {:ok, Friendship.t()} | {:error, Ecto.Changeset.t()}
  def set_type(%Friendship{} = friendship, type),
    do: friendship |> Friendship.changeset(%{type: type}) |> Repo.update()

  @doc "Change an entry's note."
  @spec set_note(Friendship.t(), String.t() | nil) ::
          {:ok, Friendship.t()} | {:error, Ecto.Changeset.t()}
  def set_note(%Friendship{} = friendship, note),
    do: friendship |> Friendship.changeset(%{note: note}) |> Repo.update()

  @doc "Delete an entry."
  @spec delete(Friendship.t()) :: {:ok, Friendship.t()} | {:error, Ecto.Changeset.t()}
  def delete(%Friendship{} = friendship), do: Repo.delete(friendship)

  @doc """
  The characters that have `character_id` in their list as a friend or rival
  (not ignored): `[{owner_character_id, friendship_id}]`. They are told when it
  comes online, goes offline or levels up.
  """
  @spec watchers(integer()) :: [{integer(), integer()}]
  def watchers(character_id) do
    from(f in Friendship,
      where: f.friend_character_id == ^character_id and f.type != 1,
      select: {f.character_id, f.id}
    )
    |> Repo.all()
  end

  @doc "Does any character of the account have `character_id` on the ignore list?"
  @spec account_ignores?(integer(), integer()) :: boolean()
  def account_ignores?(account_id, character_id) do
    from(f in Friendship,
      join: c in Character,
      on: c.id == f.character_id,
      where: c.account_id == ^account_id and is_nil(c.deleted_at),
      where: f.friend_character_id == ^character_id and f.type == 1
    )
    |> Repo.exists?()
  end

  @doc "Every character that has `character_id` listed as an ignore."
  @spec ignored_by(integer()) :: [integer()]
  def ignored_by(character_id) do
    from(f in Friendship,
      where: f.friend_character_id == ^character_id and f.type == 1,
      select: f.character_id
    )
    |> Repo.all()
  end

  @doc "Every entry of a character's list with the other character's current details."
  @spec list_with_characters(integer()) :: [{Friendship.t(), Character.t()}]
  def list_with_characters(character_id) do
    from(f in Friendship,
      join: c in Character,
      on: c.id == f.friend_character_id,
      where: f.character_id == ^character_id and is_nil(c.deleted_at),
      order_by: f.id,
      select: {f, c}
    )
    |> Repo.all()
  end

  ## Invites

  @doc "Create an invite valid for `lifetime_minutes`."
  @spec create_invite(integer(), integer(), String.t() | nil, pos_integer()) ::
          {:ok, FriendshipInvite.t()} | {:error, Ecto.Changeset.t()}
  def create_invite(inviter_id, invitee_id, note, lifetime_minutes) do
    expires_at =
      DateTime.utc_now() |> DateTime.add(lifetime_minutes * 60, :second) |> DateTime.truncate(:second)

    %FriendshipInvite{}
    |> FriendshipInvite.changeset(%{
      inviter_character_id: inviter_id,
      invitee_character_id: invitee_id,
      note: note,
      expires_at: expires_at
    })
    |> Repo.insert()
  end

  @doc "The invite with this id."
  @spec get_invite(integer()) :: FriendshipInvite.t() | nil
  def get_invite(id), do: Repo.get(FriendshipInvite, id)

  @doc "The invite `inviter_id` has pending for `invitee_id`, if any."
  @spec pending_invite(integer(), integer()) :: FriendshipInvite.t() | nil
  def pending_invite(inviter_id, invitee_id) do
    Repo.get_by(FriendshipInvite, inviter_character_id: inviter_id, invitee_character_id: invitee_id)
  end

  @doc "The unexpired invites a character has received, oldest first, with the inviter."
  @spec invites_for(integer()) :: [{FriendshipInvite.t(), Character.t()}]
  def invites_for(invitee_id) do
    now = DateTime.utc_now()

    from(i in FriendshipInvite,
      join: c in Character,
      on: c.id == i.inviter_character_id,
      where: i.invitee_character_id == ^invitee_id and i.expires_at > ^now,
      order_by: i.id,
      select: {i, c}
    )
    |> Repo.all()
  end

  @doc "How many invites a character has waiting."
  @spec invite_count(integer()) :: non_neg_integer()
  def invite_count(invitee_id) do
    now = DateTime.utc_now()

    Repo.one(
      from i in FriendshipInvite,
        where: i.invitee_character_id == ^invitee_id and i.expires_at > ^now,
        select: count(i.id)
    )
  end

  @doc "Delete an invite."
  @spec delete_invite(FriendshipInvite.t()) :: {:ok, FriendshipInvite.t()} | {:error, term()}
  def delete_invite(%FriendshipInvite{} = invite), do: Repo.delete(invite)

  @doc "Mark the invites `ids` of a character as seen."
  @spec mark_seen([integer()], integer()) :: non_neg_integer()
  def mark_seen(ids, invitee_id) do
    {n, _} =
      from(i in FriendshipInvite, where: i.id in ^ids and i.invitee_character_id == ^invitee_id)
      |> Repo.update_all(set: [seen: true])

    n
  end

  @doc "Delete expired invites (housekeeping); returns how many."
  @spec delete_expired_invites() :: non_neg_integer()
  def delete_expired_invites do
    now = DateTime.utc_now()
    {n, _} = Repo.delete_all(from i in FriendshipInvite, where: i.expires_at <= ^now)
    n
  end

  ## Portal

  @doc """
  A character's whole graph for the portal: what it listed, who listed it, and
  its pending invites (sent and received), as lists of `{entry, other_character}`.
  """
  @spec graph(integer()) :: map()
  def graph(character_id) do
    listed =
      from(f in Friendship,
        join: c in Character,
        on: c.id == f.friend_character_id,
        where: f.character_id == ^character_id,
        order_by: [f.type, c.name],
        select: {f, c}
      )

    listed_by =
      from(f in Friendship,
        join: c in Character,
        on: c.id == f.character_id,
        where: f.friend_character_id == ^character_id,
        order_by: [f.type, c.name],
        select: {f, c}
      )

    received =
      from(i in FriendshipInvite,
        join: c in Character,
        on: c.id == i.inviter_character_id,
        where: i.invitee_character_id == ^character_id,
        order_by: i.id,
        select: {i, c}
      )

    sent =
      from(i in FriendshipInvite,
        join: c in Character,
        on: c.id == i.invitee_character_id,
        where: i.inviter_character_id == ^character_id,
        order_by: i.id,
        select: {i, c}
      )

    %{
      listed: Repo.all(listed),
      listed_by: Repo.all(listed_by),
      invites_received: Repo.all(received),
      invites_sent: Repo.all(sent)
    }
  end
end
