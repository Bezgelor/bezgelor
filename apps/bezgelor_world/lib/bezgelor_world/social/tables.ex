defmodule BezgelorWorld.Social.Tables do
  @moduledoc """
  The ETS tables the social services mirror their state into, so connections
  and zones read without calling a process. Created once in
  `BezgelorWorld.Application.start/2` (the application process owns them, so
  they survive a service restart); each table has one writer:

  | Table | Rows | Writer |
  |---|---|---|
  | `:presence` | `{character_id, record}` | `Social.Presence` |
  | `:presence_names` | `{lower_name, character_id}` | `Social.Presence` |
  | `:presence_accounts` | `{account_id, character_id}` for each online character | `Social.Presence` |
  | `:relations` | `{{owner_id, other_id}, type, friendship_id}` (online owners) | `Social.Friends` |
  | `:channel_members` | `{chat_id, %{type, name, members: %{character_id => flags}}}` | `Social.Chat` |
  | `:character_channels` | `{character_id, [chat_id]}` | `Social.Chat` |
  | `:mutes` | `{{:character, id} or {:account, id}, mute}` | `Social.Moderation` |
  | `:rate_limits` | `{key, window_start_ms, count}` | any process (`Social.RateLimit`) |
  """

  @tables [
    presence: :set,
    presence_names: :set,
    presence_accounts: :bag,
    relations: :ordered_set,
    channel_members: :set,
    character_channels: :set,
    mutes: :set,
    rate_limits: :set
  ]

  @doc "Create the tables (idempotent)."
  @spec init() :: :ok
  def init do
    for {name, type} <- @tables, :ets.whereis(table(name)) == :undefined do
      :ets.new(table(name), [type, :public, :named_table, read_concurrency: true])
    end

    :ok
  end

  @doc "The ETS name of a table."
  @spec table(atom()) :: atom()
  def table(name), do: Module.concat(__MODULE__, name |> Atom.to_string() |> Macro.camelize())
end
