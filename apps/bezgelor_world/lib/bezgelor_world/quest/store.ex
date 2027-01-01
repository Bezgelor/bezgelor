defmodule BezgelorWorld.Quest.Store do
  @moduledoc """
  Persistence for a player's quests, experience and currency, used by the zone
  instance that owns the player (`BezgelorWorld.Zone.PlayerQuests`). Writes are
  made as changes happen (NexusForever saves on a timer), behind the client:
  `BezgelorWorld.Quest.DbStore` queues them on the character's writer
  (`BezgelorDb.WriteBehind`) and `load/1` waits for them, which keeps a zone
  change - leave one zone, enter the next - consistent.

  The implementation is `Application.get_env(:bezgelor_world, :quest_store)`,
  default `BezgelorWorld.Quest.DbStore`. Tests use `BezgelorWorld.Quest.MemoryStore`.

  Quests are `BezgelorWorld.Quest.QuestLog` quest maps
  (`%{id, state, flags, objectives, reset}`).
  """

  @doc """
  The stored quests. Raises when the database does not answer: `[]` means a character without any.

  A quest that is stored and cannot be read is `%{id: quest_id, unread: reason}`; `%{id: :all, unread: reason}` stands
  for all of them. `QuestLog.new/1` keeps these apart from the quests (`QuestLog.loaded?/2`).
  """
  @callback load(character_id :: integer()) :: [map()]
  @callback save_quest(character_id :: integer(), quest :: map()) :: :ok
  @callback delete_quest(character_id :: integer(), quest_id :: integer()) :: :ok
  @callback complete_quest(character_id :: integer(), quest :: map()) :: :ok

  @doc "Forget quests entirely, active rows and history (the tester command `/c quest reset`); without it `delete_quest/2` is used."
  @callback forget_quests(character_id :: integer(), quest_ids :: [integer()]) :: :ok
  @optional_callbacks forget_quests: 2

  @callback save_experience(
              character_id :: integer(),
              total_xp :: integer(),
              level :: integer(),
              rest_bonus_xp :: integer()
            ) ::
              :ok
  @callback add_currency(
              character_id :: integer(),
              currency_type :: integer(),
              amount :: integer()
            ) ::
              {:ok, new_total :: non_neg_integer()} | {:error, term()}

  @doc """
  Add Elder Points to a character, in the week that began at `week_start`, and pay the gems they complete:
  `BezgelorDb.Inventory.add_elder_points/4`.
  """
  @callback add_elder_points(
              character_id :: integer(),
              amount :: pos_integer(),
              week_start :: DateTime.t(),
              rules :: BezgelorCore.ElderPoints.rules()
            ) ::
              {:ok, map()} | {:error, term()}

  @doc """
  `add_elder_points/4` for a kill: queued, so the caller never waits for it. `told` gets what it returned once it
  is stored, in another process; nothing when it could not be stored.
  """
  @callback queue_elder_points(
              character_id :: integer(),
              amount :: non_neg_integer(),
              week_start :: DateTime.t(),
              rules :: BezgelorCore.ElderPoints.rules(),
              told :: (map() -> term())
            ) :: :ok

  @doc """
  Add `amount` of an account currency (AccountCurrencyType id) to the account:
  the new balance and the packets telling the client. `details` is stored with
  the balance change.
  """
  @callback add_account_currency(
              account_id :: integer(),
              currency_id :: integer(),
              amount :: pos_integer(),
              details :: map()
            ) ::
              {:ok, new_balance :: non_neg_integer(), packets :: [struct()]} | {:error, term()}

  @doc "The configured implementation."
  @spec impl() :: module()
  def impl, do: Application.get_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)
end
