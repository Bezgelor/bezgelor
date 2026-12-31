defmodule BezgelorDb.RunFeed do
  @moduledoc """
  What this server keeps for the feed of runs (docs/design/run-feed.md): who each character and guild is
  there, and the runs that were in it.

  Each character has an id that never changes and a name that can. A player can make a character
  anonymous (`set_anonymous/3`): it goes by "Anonymous 482137" from then on, always the same one, and
  has no guild. To the feed that is the same thing as a rename: this id has another name now. So
  whoever reads the feed only ever sees an id and a name, and cannot tell why the name changed.

  `untold/1` are the characters whose name readers have yet to hear of. `sweep/0` finds the ones that
  were renamed or deleted, so nothing that renames or deletes a character has to know about it.
  """

  import Ecto.Query

  alias BezgelorDb.Repo

  alias BezgelorDb.Schema.{
    Account,
    Character,
    RunFeedCharacter,
    RunFeedGuild,
    RunFeedRun,
    Guild,
    GuildMember
  }

  # Guild type 1 is a guild (2 a circle, 3 a war party, 4 to 6 arena teams).
  @guild 1

  @type person :: %{
          required(:account_id) => integer(),
          required(:who) => String.t(),
          required(:name) => String.t(),
          optional(:guild) => %{id: integer(), who: String.t(), name: String.t()}
        }

  # -- for the runs in the feed ----------------------------------------------------------

  @doc """
  Characters as they go into the feed: `%{character_id => person}`. New ones, and new guilds, get
  their lasting ids here. An anonymous character has no guild.
  """
  @spec people([integer()]) :: %{integer() => person()}
  def people([]), do: %{}

  def people(character_ids) do
    know(character_ids)

    guilds =
      from(m in GuildMember,
        join: g in Guild,
        on: g.id == m.guild_id,
        where: g.type == @guild and is_nil(g.deleted_at),
        select: %{character_id: m.character_id, id: g.id, name: g.name}
      )

    rows =
      Repo.all(
        from(f in RunFeedCharacter,
          left_join: g in subquery(guilds),
          on: g.character_id == f.character_id and not f.anonymous,
          where: f.character_id in ^character_ids,
          select: {f.character_id, map(f, [:account_id, :who, :name]), g.id, g.name}
        )
      )

    whos = guild_whos(for({_, _, guild, _} <- rows, guild, uniq: true, do: guild))

    Map.new(rows, fn
      {id, person, nil, _} -> {id, person}
      {id, person, g, name} -> {id, Map.put(person, :guild, %{id: g, who: whos[g], name: name})}
    end)
  end

  # Every one of these characters has a row after this. A deleted one, and one of a closed account, is anonymous.
  defp know(character_ids) do
    rows =
      Repo.all(
        from(c in Character,
          join: a in Account,
          on: a.id == c.account_id,
          left_join: f in RunFeedCharacter,
          on: f.character_id == c.id,
          where: c.id in ^character_ids,
          select: %{
            id: c.id,
            account_id: a.id,
            name: c.name,
            gone?: not is_nil(a.deleted_at) or not is_nil(c.deleted_at),
            known?: not is_nil(f.character_id),
            anonymous?: coalesce(f.anonymous, false)
          }
        )
      )

    for r <- rows, r.known? and r.gone? and not r.anonymous?, do: hide(r.id)

    new = Enum.reject(rows, & &1.known?)
    shy = shy_accounts(for(r <- new, uniq: true, do: r.account_id))
    now = now()

    new =
      for r <- new do
        hidden = if r.gone? or r.account_id in shy, do: anonymous_name()

        %{
          character_id: r.id,
          account_id: r.account_id,
          who: Ecto.UUID.generate(),
          name: hidden || r.name,
          told_name: hidden || r.name,
          anonymous: hidden != nil,
          anonymous_name: hidden,
          inserted_at: now,
          updated_at: now
        }
      end

    Repo.insert_all(RunFeedCharacter, new, on_conflict: :nothing, conflict_target: :character_id)
    :ok
  end

  # Players all of whose characters are anonymous: so is a new one, until they say otherwise.
  defp shy_accounts([]), do: []

  defp shy_accounts(account_ids) do
    Repo.all(
      from(f in RunFeedCharacter,
        join: c in Character,
        on: c.id == f.character_id and is_nil(c.deleted_at),
        where: f.account_id in ^account_ids,
        group_by: f.account_id,
        having: fragment("bool_and(?)", f.anonymous),
        select: f.account_id
      )
    )
  end

  # Random, so it tells nothing about when or by whom it was made.
  defp anonymous_name do
    name = "Anonymous #{Enum.random(100_000..999_999)}"

    if Repo.exists?(from(f in RunFeedCharacter, where: f.anonymous_name == ^name)),
      do: anonymous_name(),
      else: name
  end

  defp guild_whos(guild_ids) do
    now = now()

    rows =
      for id <- guild_ids,
          do: %{guild_id: id, who: Ecto.UUID.generate(), inserted_at: now, updated_at: now}

    Repo.insert_all(RunFeedGuild, rows, on_conflict: :nothing, conflict_target: :guild_id)

    Repo.all(
      from(g in RunFeedGuild, where: g.guild_id in ^guild_ids, select: {g.guild_id, g.who})
    )
    |> Map.new()
  end

  @doc "Write down a run that starts, or who is in it by now (the public mark stays as it is)."
  @spec put_run(map()) :: :ok
  def put_run(%{id: _, account_ids: _} = run) do
    now = now()

    run =
      run
      |> Map.merge(%{inserted_at: now, updated_at: now})
      |> Map.update!(:started_at, &DateTime.truncate(&1, :second))

    Repo.insert_all(RunFeedRun, [run],
      on_conflict: {:replace, [:account_ids, :leader_account_id, :updated_at]},
      conflict_target: :id
    )

    :ok
  end

  # -- names -----------------------------------------------------------------------------

  @doc "The player makes a character of theirs anonymous, or lets it be seen by its name again."
  @spec set_anonymous(integer(), integer(), boolean()) :: :ok | {:error, :not_found}
  def set_anonymous(account_id, character_id, on?) do
    mine =
      Repo.all(
        from(c in Character,
          where: c.account_id == ^account_id and is_nil(c.deleted_at),
          select: c.id
        )
      )

    if character_id in mine do
      # (all of them: one that is only known after this would start as anonymous as this one)
      know(mine)
      if on?, do: hide(character_id), else: show(character_id)
    else
      {:error, :not_found}
    end
  end

  defp hide(character_id) do
    # (the one it had before stays; two at once agree on the first)
    Repo.update_all(
      from(f in RunFeedCharacter,
        where: f.character_id == ^character_id,
        update: [
          set: [
            anonymous: true,
            anonymous_name: coalesce(f.anonymous_name, ^anonymous_name()),
            updated_at: ^now()
          ]
        ]
      ),
      []
    )

    Repo.update_all(
      from(f in RunFeedCharacter,
        where: f.character_id == ^character_id and f.anonymous,
        update: [set: [name: f.anonymous_name]]
      ),
      []
    )

    :ok
  end

  defp show(character_id) do
    Repo.update_all(
      from(f in RunFeedCharacter,
        join: c in Character,
        on: c.id == f.character_id,
        where: f.character_id == ^character_id,
        update: [set: [anonymous: false, name: c.name, updated_at: ^now()]]
      ),
      []
    )

    :ok
  end

  @doc """
  Characters that were renamed since go by their new name, and deleted ones and those of closed
  accounts become anonymous. Returns how many changed.
  """
  @spec sweep() :: non_neg_integer()
  def sweep do
    {renamed, _} =
      Repo.update_all(
        from(f in RunFeedCharacter,
          join: c in Character,
          on: c.id == f.character_id,
          where: not f.anonymous and is_nil(c.deleted_at) and f.name != c.name,
          update: [set: [name: c.name, updated_at: ^now()]]
        ),
        []
      )

    gone =
      Repo.all(
        from(f in RunFeedCharacter,
          join: c in Character,
          on: c.id == f.character_id,
          join: a in Account,
          on: a.id == c.account_id,
          where: not f.anonymous and (not is_nil(c.deleted_at) or not is_nil(a.deleted_at)),
          select: f.character_id
        )
      )

    Enum.each(gone, &hide/1)
    renamed + length(gone)
  end

  @doc "The characters whose name readers of the feed have yet to hear of."
  @spec untold(pos_integer()) :: [RunFeedCharacter.t()]
  def untold(limit \\ 200) do
    Repo.all(
      from(f in RunFeedCharacter,
        where: f.name != f.told_name,
        order_by: f.character_id,
        limit: ^limit
      )
    )
  end

  @doc "That name is in the feed."
  @spec told(RunFeedCharacter.t()) :: :ok
  def told(%RunFeedCharacter{character_id: id, name: name}) do
    # (it may have another one again by now, which then is still to be told)
    Repo.update_all(from(f in RunFeedCharacter, where: f.character_id == ^id),
      set: [told_name: name]
    )

    :ok
  end

  @doc "The feed was lost: who is anonymous has to be said again, for a reader that had not come that far."
  @spec tell_again() :: :ok
  def tell_again do
    Repo.update_all(from(f in RunFeedCharacter, where: f.anonymous), set: [told_name: ""])
    :ok
  end

  # -- for the website -------------------------------------------------------------------

  @doc "The account's characters, by name: `[%{name, feed: RunFeedCharacter}]`. Those without a lasting id get one."
  @spec characters(integer()) :: [%{name: String.t(), feed: RunFeedCharacter.t()}]
  def characters(account_id) do
    mine =
      from(c in Character,
        where: c.account_id == ^account_id and is_nil(c.deleted_at),
        order_by: c.name
      )

    know(Repo.all(from(c in mine, select: c.id)))

    Repo.all(
      from(c in mine,
        join: f in RunFeedCharacter,
        on: f.character_id == c.id,
        select: %{name: c.name, feed: f}
      )
    )
  end

  @doc "The account's last runs, newest first."
  @spec runs(integer(), pos_integer()) :: [RunFeedRun.t()]
  def runs(account_id, limit \\ 20) do
    Repo.all(
      from(r in RunFeedRun,
        where: fragment("? @> ARRAY[?]::bigint[]", r.account_ids, ^account_id),
        order_by: [desc: r.started_at],
        limit: ^limit
      )
    )
  end

  @doc """
  May this account make the run public, or take that back? The leader may do both, everybody who was
  in it may take it back.
  """
  @spec may_publish?(RunFeedRun.t(), integer(), boolean()) :: boolean()
  def may_publish?(%RunFeedRun{} = run, account_id, true),
    do: account_id == run.leader_account_id and account_id in run.account_ids

  def may_publish?(%RunFeedRun{} = run, account_id, false), do: account_id in run.account_ids

  @doc "A run by its id."
  @spec run(Ecto.UUID.t()) :: RunFeedRun.t() | nil
  def run(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get(RunFeedRun, id)
      :error -> nil
    end
  end

  @doc "The run is public now, or not any more (it is in the feed)."
  @spec set_public(RunFeedRun.t(), boolean()) :: :ok
  def set_public(%RunFeedRun{id: id}, on?) do
    Repo.update_all(from(r in RunFeedRun, where: r.id == ^id),
      set: [public: on?, updated_at: now()]
    )

    :ok
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
