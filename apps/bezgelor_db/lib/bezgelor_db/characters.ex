defmodule BezgelorDb.Characters do
  @moduledoc """
  Character management context.

  ## Overview

  Provides functions for managing player characters including:
  - Listing characters for an account
  - Creating new characters with appearance
  - Selecting characters for play
  - Soft-deleting characters

  ## Character Limits

  Accounts can have a configurable maximum number of characters.
  The default is 12 characters per account.

  ## Soft Delete

  Characters are not permanently deleted - they are marked with a
  `deleted_at` timestamp and can potentially be restored. The character
  name is preserved in `original_name` and a new unique suffix is added
  to the `name` field to free up the name for other characters.
  """

  import Ecto.Query
  require Logger
  alias BezgelorDb.{Inventory, Repo}
  alias BezgelorDb.Schema.{Character, CharacterAppearance, CharacterCurrency}

  # The most character slots an account can have: the base 2 plus the BaseCharacterSlots
  # entitlement's maxCount, 12 (Entitlement.tbl 12; its client text: "a total of 14 total
  # character slots"). The world server passes the account's own slots (`:max_characters`).
  @max_characters 14

  # Valid {race_id, faction_id} pairs, from the client's CharacterCreation table.
  # Faction 166 = Dominion, 167 = Exile (NexusForever Faction enum). Race 1 (Human)
  # is playable on both sides: Exile Humans and Dominion Cassians share the race id.
  @valid_race_factions MapSet.new([
                         {1, 166},
                         {1, 167},
                         {3, 167},
                         {4, 167},
                         {5, 166},
                         {12, 166},
                         {13, 166},
                         {16, 167}
                       ])

  @doc """
  List all characters for an account.

  Returns characters ordered by most recently logged in.
  Excludes soft-deleted characters.
  """
  @spec list_characters(integer()) :: [Character.t()]
  def list_characters(account_id) do
    Character
    |> where([c], c.account_id == ^account_id)
    |> where([c], is_nil(c.deleted_at))
    |> preload(:appearance)
    |> order_by([c], desc: c.last_online)
    |> Repo.all()
  end

  @doc """
  List characters for an account on a specific realm.

  Returns characters ordered by most recently logged in.
  Excludes soft-deleted characters.
  """
  @spec list_characters(integer(), integer()) :: [Character.t()]
  def list_characters(account_id, realm_id) do
    Character
    |> where([c], c.account_id == ^account_id)
    |> where([c], c.realm_id == ^realm_id)
    |> where([c], is_nil(c.deleted_at))
    |> preload(:appearance)
    |> order_by([c], desc: c.last_online)
    |> Repo.all()
  end

  @doc "The characters of an account with the realm of each: `[{id, realm_id}]`. Deleted ones are left out."
  @spec ids_and_realms(integer()) :: [{integer(), integer()}]
  def ids_and_realms(account_id) do
    Character
    |> where([c], c.account_id == ^account_id and is_nil(c.deleted_at))
    |> select([c], {c.id, c.realm_id})
    |> Repo.all()
  end

  # How often `await_rows/2` looks, in milliseconds.
  @await_rows_ms 20

  @doc """
  Wait, `timeout` milliseconds at most, until no transaction is at work on the character, its items or its money. One
  that has just been sent to the database is stored, or not, by then. (A row that is added for the character holds the
  character's own row by its foreign key.)

  It looks again and again and holds nothing while it waits, so it keeps no writer waiting in turn.
  """
  @spec await_rows(integer(), pos_integer()) :: :ok | {:error, :timeout}
  def await_rows(character_id, timeout) when is_integer(character_id) and is_integer(timeout),
    do: await_rows_until(character_id, System.monotonic_time(:millisecond) + timeout)

  defp await_rows_until(character_id, until) do
    left = until - System.monotonic_time(:millisecond)

    cond do
      left <= 0 ->
        Logger.warning("Character #{character_id}: its rows are still held")
        {:error, :timeout}

      rows_held?(character_id, left) ->
        Process.sleep(min(@await_rows_ms, left))
        await_rows_until(character_id, until)

      true ->
        :ok
    end
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      Logger.warning(
        "Character #{character_id}: its rows could not be looked at: #{Exception.message(error)}"
      )

      {:error, :timeout}
  end

  # The rows that can be locked at once are fewer than there are: another transaction has one.
  defp rows_held?(character_id, timeout) do
    Enum.any?(
      [
        {"characters", "id"},
        {"inventory_items", "character_id"},
        {"character_currencies", "character_id"}
      ],
      fn {table, column} ->
        %{rows: [[held]]} =
          Repo.query!(
            "SELECT (SELECT count(*) FROM #{table} WHERE #{column} = $1) <> " <>
              "(SELECT count(*) FROM " <>
              "(SELECT 1 FROM #{table} WHERE #{column} = $1 FOR UPDATE SKIP LOCKED) free)",
            [character_id],
            timeout: timeout
          )

        held
      end
    )
  end

  @doc """
  Get a character by ID, ensuring it belongs to the account.

  Returns nil if character doesn't exist, belongs to a different
  account, or has been deleted.
  """
  @spec get_character(integer(), integer()) :: Character.t() | nil
  def get_character(account_id, character_id) do
    Character
    |> where([c], c.id == ^character_id and c.account_id == ^account_id)
    |> where([c], is_nil(c.deleted_at))
    |> preload(:appearance)
    |> Repo.one()
  end

  @doc """
  Get a character by ID without account verification.

  Used internally when account ownership has already been verified.
  """
  @spec get_character(integer()) :: Character.t() | nil
  def get_character(character_id) do
    Character
    |> where([c], c.id == ^character_id)
    |> where([c], is_nil(c.deleted_at))
    |> preload(:appearance)
    |> Repo.one()
  end

  @doc "The level of each of these characters, by id, in one query. Deleted characters are left out."
  @spec levels([integer()]) :: %{integer() => integer()}
  def levels([]), do: %{}

  def levels(character_ids) do
    Character
    |> where([c], c.id in ^character_ids and is_nil(c.deleted_at))
    |> select([c], {c.id, c.level})
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  Get a character by name (case-insensitive).

  Used for social features like friend/ignore lookups.
  """
  @spec get_character_by_name(String.t()) :: Character.t() | nil
  def get_character_by_name(name) when is_binary(name) do
    # A client names a bot as it is shown it, with the suffix
    name = BezgelorDb.BotNames.bare(name)

    Character
    |> where([c], fragment("lower(?)", c.name) == ^String.downcase(name))
    |> where([c], is_nil(c.deleted_at))
    |> preload(:appearance)
    |> Repo.one()
  end

  @doc """
  Create a new character with appearance.

  ## Options

  Character attributes:
  - `:name` - Character name (required, 3-30 chars)
  - `:sex` - 0 (male) or 1 (female)
  - `:race` - Race ID
  - `:class` - Class ID
  - `:faction_id` - Faction (must match race)
  - `:world_id` - Starting world ID
  - `:world_zone_id` - Starting zone ID

  Appearance attributes are passed separately.

  ## Returns

  - `{:ok, character}` - Character created successfully
  - `{:error, :max_characters}` - Account has max characters
  - `{:error, :name_taken}` - Character name already in use
  - `{:error, :invalid_name}` - Name doesn't meet requirements
  - `{:error, :invalid_faction}` - Race doesn't match faction
  - `{:error, changeset}` - Other validation error
  """
  @spec create_character(integer(), map(), map(), keyword()) ::
          {:ok, Character.t()} | {:error, atom() | Ecto.Changeset.t()}
  def create_character(account_id, attrs, appearance_attrs \\ %{}, opts \\ []) do
    with :ok <- check_character_limit(account_id, attrs, Keyword.get(opts, :max_characters, @max_characters)),
         :ok <- validate_name_format(attrs[:name] || attrs["name"]),
         :ok <- check_name_available(attrs[:name] || attrs["name"]),
         :ok <- check_bot_name(attrs[:name] || attrs["name"], account_id),
         :ok <- validate_race_faction(attrs) do
      do_create_character(account_id, attrs, appearance_attrs)
    end
  end

  @doc """
  Soft delete a character.

  The character is marked with `deleted_at` timestamp and the name
  is modified to free it up for new characters.

  Returns `{:error, :not_found}` if character doesn't exist or
  doesn't belong to the account, and `{:error, {:guild_leader, count}}` while
  the character leads a guild (the client's DeleteFailed_GuildMaster).
  """
  @spec delete_character(integer(), integer()) ::
          {:ok, Character.t()}
          | {:error, :not_found | {:guild_leader, pos_integer()} | Ecto.Changeset.t()}
  def delete_character(account_id, character_id) do
    case get_character(account_id, character_id) do
      nil ->
        {:error, :not_found}

      character ->
        admin_delete_character(character)
    end
  end

  @doc """
  Count non-deleted characters for an account.
  """
  @spec count_characters(integer()) :: integer()
  def count_characters(account_id) do
    Character
    |> where([c], c.account_id == ^account_id)
    |> where([c], is_nil(c.deleted_at))
    |> Repo.aggregate(:count)
  end

  @doc """
  Count non-deleted characters for an account on a specific realm.
  """
  @spec count_characters(integer(), integer()) :: integer()
  def count_characters(account_id, realm_id) do
    Character
    |> where([c], c.account_id == ^account_id)
    |> where([c], c.realm_id == ^realm_id)
    |> where([c], is_nil(c.deleted_at))
    |> Repo.aggregate(:count)
  end

  @doc "Whether the account has had a character on the realm, deleted ones included."
  @spec ever_had_character?(integer(), integer()) :: boolean()
  def ever_had_character?(account_id, realm_id) do
    Character
    |> where([c], c.account_id == ^account_id and c.realm_id == ^realm_id)
    |> Repo.exists?()
  end

  @doc """
  Check if a character name is available.

  Names are case-insensitive. Returns false if the name is taken
  by a non-deleted character.
  """
  @spec name_available?(String.t()) :: boolean()
  def name_available?(name) when is_binary(name) do
    not name_taken?(name)
  end

  @doc """
  Check if a character name is taken.
  """
  @spec name_taken?(String.t()) :: boolean()
  def name_taken?(name) when is_binary(name) do
    Character
    |> where([c], fragment("lower(?)", c.name) == ^String.downcase(name))
    |> where([c], is_nil(c.deleted_at))
    |> Repo.exists?()
  end

  @doc "Is `name` the name of a character of another account than `account_id`?"
  @spec name_of_another?(String.t(), integer()) :: boolean()
  def name_of_another?(name, account_id) when is_binary(name) do
    Character
    |> where([c], fragment("lower(?)", c.name) == ^String.downcase(name))
    |> where([c], is_nil(c.deleted_at) and c.account_id != ^account_id)
    |> Repo.exists?()
  end

  @doc """
  Update character's last online timestamp.
  """
  @spec update_last_online(Character.t()) :: {:ok, Character.t()} | {:error, Ecto.Changeset.t()}
  def update_last_online(character) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    character
    |> Ecto.Changeset.change(last_online: now)
    |> Repo.update()
  end

  @doc """
  Replace the CharacterFlag bits of `mask` by `flags` in one atomic update; the
  other bits stay. Returns all the new flags.
  """
  @spec set_flags(integer(), non_neg_integer(), non_neg_integer()) ::
          {:ok, integer()} | {:error, :not_found}
  def set_flags(character_id, mask, flags) when is_integer(mask) and is_integer(flags) do
    query =
      from(c in Character,
        where: c.id == ^character_id,
        update: [
          set: [
            flags:
              fragment("(coalesce(?, 0) & ~(?::integer)) | ?::integer", c.flags, ^mask, ^flags)
          ]
        ],
        select: c.flags
      )

    case Repo.update_all(query, []) do
      {1, [all]} -> {:ok, all}
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Set or clear a CharacterFlag bit (NexusForever `CharacterFlag`, e.g.
  IgnoreDuelRequests 0x8) in one atomic update (safe to repeat). Returns the
  new flags.
  """
  @spec set_flag(integer(), non_neg_integer(), boolean()) :: {:ok, integer()} | {:error, :not_found}
  def set_flag(character_id, bit, on?) when is_integer(bit) and bit > 0 do
    query =
      if on?,
        do: from(c in Character, where: c.id == ^character_id, update: [set: [flags: fragment("coalesce(?, 0) | ?::integer", c.flags, ^bit)]], select: c.flags),
        else: from(c in Character, where: c.id == ^character_id, update: [set: [flags: fragment("coalesce(?, 0) & ~(?::integer)", c.flags, ^bit)]], select: c.flags)

    case Repo.update_all(query, []) do
      {1, [flags]} -> {:ok, flags}
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Update character position.
  """
  @spec update_position(Character.t(), map()) ::
          {:ok, Character.t()} | {:error, Ecto.Changeset.t()}
  def update_position(character, attrs) do
    character
    |> Character.position_changeset(attrs)
    |> Repo.update()
  end

  @position_fields ~w(location_x location_y location_z rotation_x rotation_y rotation_z
                      world_id world_zone_id)a

  @doc """
  Write the position fields given in `attrs` to the character, in one statement and whatever the
  row holds: for a caller that has no up-to-date struct to compare with (`update_position/2`
  leaves out a value equal to the struct's).
  """
  @spec save_position(integer(), map()) :: :ok | {:error, :not_found}
  def save_position(character_id, attrs) do
    now = DateTime.truncate(DateTime.utc_now(), :second)
    changes = attrs |> Map.take(@position_fields) |> Map.to_list()

    case Character
         |> where([c], c.id == ^character_id)
         |> Repo.update_all(set: changes ++ [updated_at: now]) do
      {1, _} -> :ok
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Add experience points to a character.

  ## Returns

  - `{:ok, character}` - XP added, no level up
  - `{:ok, character, level_up: true}` - XP added and character leveled up
  - `{:error, changeset}` - Update failed
  """
  @spec add_experience(Character.t(), non_neg_integer()) ::
          {:ok, Character.t()} | {:ok, Character.t(), keyword()} | {:error, Ecto.Changeset.t()}
  def add_experience(%Character{} = character, xp_amount) when xp_amount >= 0 do
    new_total = character.total_xp + xp_amount
    current_level = character.level

    # Calculate if level up occurred
    {new_level, leveled_up} = calculate_level(new_total, current_level)

    changes = %{
      total_xp: new_total,
      level: new_level
    }

    case character
         |> Ecto.Changeset.change(changes)
         |> Repo.update() do
      {:ok, updated} ->
        if leveled_up do
          {:ok, updated, level_up: true}
        else
          {:ok, updated}
        end

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  @doc """
  Set a character's total experience and level (NexusForever XpManager.Save;
  the level is derived from XpPerLevel by the world server).
  """
  @spec set_experience(integer(), non_neg_integer(), pos_integer()) :: :ok | {:error, :not_found}
  def set_experience(character_id, total_xp, level, rest_bonus_xp \\ nil) do
    # A queued value must not land after this one (BezgelorDb.WriteBehind).
    BezgelorDb.WriteBehind.flush(character_id, [:character])

    changes =
      [total_xp: total_xp, level: level] ++
        if(rest_bonus_xp, do: [rest_bonus_xp: rest_bonus_xp], else: [])

    # A new level starts the level's time played again, in the same update (the CASE reads the
    # level the row had).
    query =
      Character
      |> where([c], c.id == ^character_id)
      |> update([c],
        set: [
          time_played_level:
            fragment("CASE WHEN ? = ? THEN ? ELSE 0 END", c.level, type(^level, :integer), c.time_played_level)
        ]
      )

    case Repo.update_all(query, set: changes) do
      {1, _} -> :ok
      _ -> {:error, :not_found}
    end
  end

  @doc "Add `seconds` of play to a character's total and current-level time played."
  @spec add_played(integer(), integer()) :: :ok
  def add_played(character_id, seconds) when is_integer(seconds) and seconds > 0 do
    Character
    |> where([c], c.id == ^character_id)
    |> Repo.update_all(inc: [time_played_total: seconds, time_played_level: seconds])

    :ok
  end

  def add_played(_character_id, _seconds), do: :ok

  @doc """
  Set the key set a character uses (ClientSetInputKeySet: 3 the account's, 4 the character's;
  NexusForever Player.InputKeySet). ServerPlayerCreate sends it at the next login (bez-wk8o).
  """
  @spec set_input_key_set(integer(), 0..4) :: :ok | {:error, :not_found}
  def set_input_key_set(character_id, input_key_set) when input_key_set in 0..4 do
    case Character
         |> where([c], c.id == ^character_id)
         |> Repo.update_all(set: [input_key_set: input_key_set]) do
      {1, _} -> :ok
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Get XP required for a given level.

  WildStar XP curve: level * 1000 base, with exponential growth.
  """
  @spec xp_for_level(non_neg_integer()) :: non_neg_integer()
  def xp_for_level(level) when level >= 1 do
    # Simplified WildStar XP curve
    round(level * 1000 * :math.pow(1.1, level - 1))
  end

  @doc """
  Get total XP required to reach a level (cumulative).
  """
  @spec total_xp_for_level(non_neg_integer()) :: non_neg_integer()
  def total_xp_for_level(1), do: 0

  def total_xp_for_level(level) when level > 1 do
    1..(level - 1)
    |> Enum.map(&xp_for_level/1)
    |> Enum.sum()
  end

  # ============================================================================
  # Currency Functions
  # ============================================================================

  @doc """
  Add currency to a character.

  ## Parameters

  - `character_id` - The character ID
  - `currency_type` - Atom like :gold, :elder_gems, :prestige, etc.
  - `amount` - Amount to add (must be positive)

  ## Returns

  - `{:ok, updated_currency}` on success
  - `{:error, :character_not_found}` if character doesn't exist
  - `{:error, changeset}` on database error
  """
  @spec add_currency(integer(), atom(), non_neg_integer()) ::
          {:ok, CharacterCurrency.t()} | {:error, term()}
  def add_currency(character_id, currency_type, amount)
      when is_integer(character_id) and is_atom(currency_type) and amount >= 0 do
    Inventory.modify_currency(character_id, currency_type, amount)
  end

  @doc "Lock the character before its wallet or inventory rows in an ongoing transaction."
  @spec lock_for_write(integer()) :: :ok | {:error, :character_not_found}
  def lock_for_write(character_id) do
    # A non-key lock still allows foreign-key references to the character.
    query =
      from(c in Character, where: c.id == ^character_id, select: c.id, lock: "FOR NO KEY UPDATE")

    case Repo.one(query) do
      nil -> {:error, :character_not_found}
      _id -> :ok
    end
  end

  @doc """
  Get currency record for a character, creating if needed.
  """
  @spec get_or_create_currency(integer()) ::
          {:ok, CharacterCurrency.t()} | {:error, :character_not_found | Ecto.Changeset.t()}
  def get_or_create_currency(character_id) do
    case Repo.get_by(CharacterCurrency, character_id: character_id) do
      nil ->
        # Check if character exists
        if Repo.exists?(from(c in Character, where: c.id == ^character_id)) do
          %CharacterCurrency{}
          |> CharacterCurrency.changeset(%{character_id: character_id})
          |> Repo.insert()
        else
          {:error, :character_not_found}
        end

      currency ->
        {:ok, currency}
    end
  end

  @doc """
  Get the maximum number of characters allowed per account.
  """
  @spec max_characters() :: integer()
  def max_characters, do: @max_characters

  @doc """
  Validate that a race is valid for a faction.

  WildStar has faction-locked races:
  - Exile: Human, Granok, Aurin, Mordesh
  - Dominion: Cassian (race 1, shared with Human), Draken, Mechari, Chua
  """
  @spec valid_race_faction?(integer(), integer()) :: boolean()
  def valid_race_faction?(race, faction_id) when is_integer(race) and is_integer(faction_id) do
    MapSet.member?(@valid_race_factions, {race, faction_id})
  end

  # Private functions

  # Calculate new level based on total XP
  defp calculate_level(total_xp, current_level) do
    max_level = 50

    new_level =
      Enum.reduce_while(current_level..max_level, current_level, fn level, _acc ->
        if total_xp >= total_xp_for_level(level + 1) do
          {:cont, level + 1}
        else
          {:halt, level}
        end
      end)

    {min(new_level, max_level), new_level > current_level}
  end

  # Counted on the character's realm when it has one: the client lists (and counts) the
  # realm's characters only.
  defp check_character_limit(account_id, attrs, limit) do
    count =
      case attrs[:realm_id] || attrs["realm_id"] do
        nil -> count_characters(account_id)
        realm_id -> count_characters(account_id, realm_id)
      end

    if count >= limit do
      {:error, :max_characters}
    else
      :ok
    end
  end

  defp validate_name_format(nil), do: {:error, :invalid_name}

  defp validate_name_format(name) when is_binary(name) do
    cond do
      String.length(name) not in Character.name_length_range() -> {:error, :invalid_name}
      not valid_name_chars?(name) -> {:error, :invalid_name}
      true -> :ok
    end
  end

  defp valid_name_chars?(name) do
    # Allow letters, numbers, and single spaces (not at start/end)
    Regex.match?(~r/^[a-zA-Z0-9]+(?:\s[a-zA-Z0-9]+)*$/, name)
  end

  defp check_name_available(name) do
    if name_available?(name) do
      :ok
    else
      {:error, :name_taken}
    end
  end

  # A bot's name is never a person's, also after the bot is gone (BezgelorDb.BotNames); the bot's own account
  # creates the character the name was reserved for.
  defp check_bot_name(name, account_id) do
    if BezgelorDb.BotNames.reserved?(name) and not BezgelorDb.Bots.bot_account?(account_id),
      do: {:error, :name_taken},
      else: :ok
  end

  defp validate_race_faction(attrs) do
    race = attrs[:race] || attrs["race"]
    faction_id = attrs[:faction_id] || attrs["faction_id"]

    cond do
      is_nil(race) or is_nil(faction_id) -> :ok
      valid_race_faction?(race, faction_id) -> :ok
      true -> {:error, :invalid_faction}
    end
  end

  defp do_create_character(account_id, attrs, appearance_attrs) do
    Repo.transaction(fn ->
      character_attrs = Map.put(attrs, :account_id, account_id)

      with {:ok, character} <- insert_character(character_attrs),
           {:ok, _appearance} <- insert_appearance(character.id, appearance_attrs) do
        Repo.preload(character, :appearance)
      else
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  defp insert_character(attrs) do
    %Character{}
    |> Character.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Replace a character's customization values and body visuals (the
  `character_appearances` row): `attrs` holds `:values` and `:visuals`. Used to
  repair a look whose stored values give no visual
  (`BezgelorProtocol.Customization`).
  """
  @spec update_customization(CharacterAppearance.t(), map()) ::
          {:ok, CharacterAppearance.t()} | {:error, Ecto.Changeset.t()}
  def update_customization(%CharacterAppearance{} = appearance, attrs) do
    appearance
    |> CharacterAppearance.changeset(Map.take(attrs, [:values, :visuals]))
    |> Repo.update()
  end

  @doc """
  Save a look chosen at a stylist (ClientCharacterAppearanceChange): the character's
  `:race` and `:sex`, and its appearance row's `:labels`, `:values`, `:bones` and
  `:visuals`, in one transaction. Returns the character with its new appearance.
  """
  @spec change_appearance(Character.t(), map()) :: {:ok, Character.t()} | {:error, term()}
  def change_appearance(
        %Character{appearance: %CharacterAppearance{} = appearance} = character,
        attrs
      ) do
    Repo.transaction(fn ->
      with {:ok, character} <-
             character |> Ecto.Changeset.change(Map.take(attrs, [:race, :sex])) |> Repo.update(),
           {:ok, appearance} <-
             appearance
             |> CharacterAppearance.changeset(
               Map.take(attrs, [:labels, :values, :bones, :visuals])
             )
             |> Repo.update() do
        %{character | appearance: appearance}
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  def change_appearance(_character, _attrs), do: {:error, :no_appearance}

  defp insert_appearance(character_id, attrs) do
    appearance_attrs = Map.put(attrs, :character_id, character_id)

    %CharacterAppearance{}
    |> CharacterAppearance.changeset(appearance_attrs)
    |> Repo.insert()
  end

  # ============================================================================
  # Admin Functions
  # ============================================================================

  @doc """
  Search characters by name (admin).

  ## Options

  - `:search` - Partial name search
  - `:account_id` - Filter by account
  - `:include_deleted` - Include deleted characters
  - `:limit` - Max results (default 50)
  - `:offset` - Pagination offset
  """
  @spec search_characters(keyword()) :: [map()]
  def search_characters(opts \\ []) do
    search = Keyword.get(opts, :search)
    account_id = Keyword.get(opts, :account_id)
    include_deleted = Keyword.get(opts, :include_deleted, false)
    limit = Keyword.get(opts, :limit, 50)
    offset = Keyword.get(opts, :offset, 0)

    query =
      from(c in Character,
        join: a in assoc(c, :account),
        order_by: [asc: c.name],
        limit: ^limit,
        offset: ^offset,
        select: %{
          id: c.id,
          name: c.name,
          level: c.level,
          race: c.race,
          class: c.class,
          faction_id: c.faction_id,
          last_online: c.last_online,
          deleted_at: c.deleted_at,
          account_id: a.id,
          account_email: a.email
        }
      )

    query =
      if include_deleted do
        query
      else
        from([c, a] in query, where: is_nil(c.deleted_at))
      end

    query =
      if search && search != "" do
        search_term = "%#{search}%"
        from([c, a] in query, where: ilike(c.name, ^search_term))
      else
        query
      end

    query =
      if account_id do
        from([c, a] in query, where: c.account_id == ^account_id)
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Ids of every character that isn't deleted (admin broadcasts such as system mail).
  """
  @spec list_character_ids() :: [integer()]
  def list_character_ids do
    Repo.all(from(c in Character, where: is_nil(c.deleted_at), order_by: c.id, select: c.id))
  end

  @doc "`%{id => name}` for the given character ids (deleted characters included)."
  @spec names_by_id([integer()]) :: %{integer() => String.t()}
  def names_by_id([]), do: %{}

  def names_by_id(ids) do
    Repo.all(from(c in Character, where: c.id in ^ids, select: {c.id, c.name})) |> Map.new()
  end

  @doc """
  Get a character for admin view (includes deleted, no account check).
  """
  @spec get_character_for_admin(integer()) :: Character.t() | nil
  def get_character_for_admin(character_id) do
    Character
    |> where([c], c.id == ^character_id)
    |> preload([:appearance, :account])
    |> Repo.one()
  end

  @doc """
  Admin rename a character.

  Bypasses account ownership check.
  """
  @spec admin_rename(Character.t(), String.t()) ::
          {:ok, Character.t()} | {:error, :name_taken | :invalid_name | Ecto.Changeset.t()}
  def admin_rename(character, new_name) do
    with :ok <- validate_name_format(new_name),
         :ok <- check_name_available_except(new_name, character.id),
         :ok <- check_bot_name(new_name, character.account_id) do
      character
      |> Ecto.Changeset.change(name: new_name)
      |> Repo.update()
    end
  end

  @doc """
  May this account give its character this name (the character screen's Rename Character)? The
  character must be the account's and not deleted, and the name passes the checks of a new
  character's name. The name the character has now, in the same letters, counts as taken, so a
  request that changes nothing is refused.
  """
  @spec rename_check(integer(), integer(), String.t()) ::
          {:ok, Character.t()} | {:error, :not_found | :invalid_name | :name_taken}
  def rename_check(account_id, character_id, new_name) do
    with %Character{} = character <-
           get_character(account_id, character_id) || {:error, :not_found},
         :ok <- validate_name_format(new_name),
         :ok <- if(character.name == new_name, do: {:error, :name_taken}, else: :ok),
         :ok <- check_name_available_except(new_name, character.id),
         :ok <- check_bot_name(new_name, account_id) do
      {:ok, character}
    end
  end

  @doc """
  Rename one of an account's characters at its owner's request, after `rename_check/3`. Call it
  inside the transaction that takes what the rename costs
  (`BezgelorDb.AccountCurrencies.subtract/5`, `:write`).
  """
  @spec rename_character(integer(), integer(), String.t()) ::
          {:ok, Character.t()} | {:error, :not_found | :invalid_name | :name_taken}
  def rename_character(account_id, character_id, new_name) do
    with {:ok, character} <- rename_check(account_id, character_id, new_name) do
      character
      |> Ecto.Changeset.change(name: new_name)
      |> Ecto.Changeset.unique_constraint(:name, name: :characters_name_index)
      |> Repo.update()
      |> case do
        {:ok, renamed} -> {:ok, renamed}
        {:error, %Ecto.Changeset{}} -> {:error, :name_taken}
      end
    end
  end

  defp check_name_available_except(name, character_id) do
    exists =
      Character
      |> where([c], fragment("lower(?)", c.name) == ^String.downcase(name))
      |> where([c], c.id != ^character_id)
      |> where([c], is_nil(c.deleted_at))
      |> Repo.exists?()

    if exists, do: {:error, :name_taken}, else: :ok
  end

  @doc """
  Admin set character level.
  """
  @spec admin_set_level(Character.t(), integer()) ::
          {:ok, Character.t()} | {:error, Ecto.Changeset.t()}
  def admin_set_level(character, level) when level >= 1 and level <= 50 do
    character
    |> Ecto.Changeset.change(
      [level: level] ++ if(level != character.level, do: [time_played_level: 0], else: [])
    )
    |> Repo.update()
  end

  def admin_set_level(_character, _level), do: {:error, :invalid_level}

  @doc """
  Admin teleport a character.
  """
  @spec admin_teleport(Character.t(), map()) ::
          {:ok, Character.t()} | {:error, Ecto.Changeset.t() | :timeout | :not_found}
  def admin_teleport(character, attrs) do
    # A place the character's logout has queued is older than this one, and `character` was read before it.
    with :ok <- BezgelorDb.WriteBehind.flush(character.id),
         %Character{} = stored <- Repo.get(Character, character.id),
         {:ok, moved} <- stored |> Character.position_changeset(attrs) |> Repo.update() do
      {:ok, Map.merge(character, Map.take(moved, @position_fields))}
    else
      nil -> {:error, :not_found}
      {:error, _} = error -> error
    end
  end

  @doc """
  Admin delete a character (bypasses account check). A guild leader is not
  deleted: `{:error, {:guild_leader, count}}`.
  """
  @spec admin_delete_character(Character.t()) ::
          {:ok, Character.t()} | {:error, {:guild_leader, pos_integer()} | Ecto.Changeset.t()}
  def admin_delete_character(character) do
    case BezgelorDb.Guilds.led_count(character.id) do
      0 ->
        character
        |> Character.delete_changeset()
        |> Repo.update()

      count ->
        {:error, {:guild_leader, count}}
    end
  end

  @doc """
  Admin restore a deleted character.
  """
  @spec admin_restore_character(Character.t()) ::
          {:ok, Character.t()} | {:error, :name_taken | Ecto.Changeset.t()}
  def admin_restore_character(character) do
    # Check if original name is available
    original_name = character.original_name || character.name

    if name_taken?(original_name) or check_bot_name(original_name, character.account_id) != :ok do
      {:error, :name_taken}
    else
      character
      |> Ecto.Changeset.change(
        deleted_at: nil,
        name: original_name,
        original_name: nil
      )
      |> Repo.update()
    end
  end
end
