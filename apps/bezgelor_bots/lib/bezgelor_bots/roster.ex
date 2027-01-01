defmodule BezgelorBots.Roster do
  @moduledoc """
  Making and removing bots (docs/plans/2026-12-14-player-bots-spec.md, 4.4 and 4.5).

  A bot is a character like any other: its own account, the normal character creation, a name from the server. What is
  special is the owner, the limits that count by owner, and the level it may be given: at most the highest of the
  characters on the owner's own account, on this realm. A level given comes with plain gear, abilities and AMPs, and a
  starting point in a zone for it (`BezgelorWorld.LevelKit`).
  """

  alias BezgelorBots.{Config, Names}
  alias BezgelorData.Store
  alias BezgelorDb.{BotNames, Bots}
  alias BezgelorProtocol.Handler.CharacterCreateHandler
  alias BezgelorProtocol.Packets.World.ClientCharacterCreate
  alias BezgelorProtocol.StarterCharacters
  alias BezgelorWorld.LevelKit
  alias BezgelorWorld.Quest.Experience

  require Logger

  @classes %{
    "warrior" => 1,
    "engineer" => 2,
    "esper" => 3,
    "medic" => 4,
    "stalker" => 5,
    "spellslinger" => 7
  }
  @races %{
    "human" => 1,
    "cassian" => 1,
    "granok" => 3,
    "aurin" => 4,
    "draken" => 5,
    "mechari" => 12,
    "chua" => 13,
    "mordesh" => 16
  }
  @factions %{"exile" => 167, "dominion" => 166}
  @paths %{"soldier" => 0, "settler" => 1, "scientist" => 2, "explorer" => 3}
  @sexes %{"male" => 0, "female" => 1}

  # CharacterCreationStart: 3 begins on Nexus at level 3 (what every player may choose), 4 in the tutorial.
  @starts %{"nexus" => 3, "tutorial" => 4}
  @name_attempts 20

  @doc "The names the API uses for a character's class, race and faction."
  @spec describe(map()) :: map()
  def describe(character) do
    %{
      class: name_of(@classes, character.class),
      race: race_name(character),
      faction: name_of(@factions, character.faction_id),
      path: name_of(@paths, character.active_path)
    }
  end

  # One race in the client's tables, two names in the world
  defp race_name(%{race: 1, faction_id: 166}), do: "cassian"
  defp race_name(%{race: 1}), do: "human"
  defp race_name(%{race: race}), do: name_of(@races, race)

  defp name_of(names, id), do: Enum.find_value(names, fn {name, i} -> if i == id, do: name end)

  @doc """
  Make one bot for `owner` (`%{id: account id, operator: boolean}`). `spec` has the request's string keys: `class`,
  `faction`, and optionally `race`, `sex`, `path`, `start` and `level`. `{:error, reason, details}` on refusal, and
  then nothing is left behind.
  """
  @spec create(map(), map()) :: {:ok, BezgelorDb.Schema.BotProfile.t()} | {:error, atom(), map()}
  def create(owner, spec) when is_map(spec) do
    # One creation at a time per owner, so that two connections cannot pass the limit together.
    :global.trans({{__MODULE__, owner.id}, self()}, fn -> do_create(owner, spec) end, [node()])
  end

  def create(_owner, _spec), do: {:error, :invalid, %{}}

  defp do_create(owner, spec) do
    with {:ok, choice} <- choice(spec),
         :ok <- check_owned(owner),
         {:ok, row} <- creation_row(choice),
         {:ok, level} <- check_level(owner, spec["level"], row),
         {:ok, character} <- new_character(row, choice) do
      record(owner, character, level)
    end
  end

  defp choice(spec) do
    with {:ok, class} <- pick(spec, "class", @classes, :required),
         {:ok, faction} <- pick(spec, "faction", @factions, :required),
         {:ok, race} <- pick(spec, "race", @races, :any),
         {:ok, sex} <- pick(spec, "sex", @sexes, :any),
         {:ok, path} <- pick(spec, "path", @paths, :any),
         {:ok, start} <- pick(spec, "start", @starts, :any) do
      {:ok,
       %{
         class: class,
         faction: faction,
         race: race,
         sex: sex,
         path: path || Enum.random(Map.values(@paths)),
         start: start || @starts["nexus"]
       }}
    end
  end

  defp pick(spec, field, names, need) do
    case spec[field] do
      nil when need == :any -> {:ok, nil}
      value when is_map_key(names, value) -> {:ok, names[value]}
      _ -> {:error, :invalid, %{field: field, choices: names |> Map.keys() |> Enum.sort()}}
    end
  end

  defp check_owned(%{operator: true}), do: :ok

  defp check_owned(owner) do
    max = Config.get(:limits, :owned)

    if Bots.count(owner.id, Config.realm_id()) < max,
      do: :ok,
      else: {:error, :limit_owned, %{max: max}}
  end

  # A row a player may use: enabled, free and behind no entitlement (as StarterCharacters chooses).
  defp creation_row(choice) do
    rows =
      Enum.filter(Store.get_all_character_creations(), fn row ->
        row.characterCreationStartEnum == choice.start and row.enabled == true and
          row.entitlementIdRequired == 0 and
          BezgelorProtocol.CreationStart.cost(row) == nil and row.classId == choice.class and
          row.factionId == choice.faction and choice.race in [nil, row.raceId] and
          choice.sex in [nil, row.sex]
      end)

    if rows == [], do: {:error, :no_such_character, %{}}, else: {:ok, Enum.random(rows)}
  end

  # The level a new character starts at is everyone's; a higher one is the owner's highest at most.
  defp check_level(_owner, nil, _row), do: {:ok, nil}

  defp check_level(owner, level, row) when is_integer(level) and level in 1..50 do
    start =
      row
      |> BezgelorProtocol.CreationStart.experience()
      |> BezgelorProtocol.CreationStart.level_for_xp()

    max = max(start, Bots.level_cap(owner.id, Config.realm_id()))

    cond do
      level > max -> {:error, :level_above_owner, %{max: max}}
      level <= start -> {:ok, nil}
      true -> {:ok, level}
    end
  end

  defp check_level(_owner, _level, _row), do: {:error, :invalid, %{field: "level"}}

  defp new_character(row, choice) do
    {:ok, account} = Bots.create_account()
    {labels, values, bones} = StarterCharacters.appearance(row.raceId, row.sex, row.factionId)

    packet = %ClientCharacterCreate{
      character_creation_id: row.id,
      path: choice.path,
      labels: labels,
      values: values,
      bones: bones
    }

    case named(account, packet, row.raceId, @name_attempts) do
      {:ok, character} ->
        {:ok, character}

      {:error, reason} ->
        Bots.discard_account(account)
        Logger.warning("[Bots] a character was not created: #{inspect(reason)}")
        {:error, :creation_failed, %{}}
    end
  end

  defp named(_account, _packet, _race, 0), do: {:error, :no_free_name}

  defp named(account, packet, race, attempts) do
    name = Names.random(race)

    case BotNames.reserve(name, race) do
      :ok ->
        case CharacterCreateHandler.create(account.id, %{packet | name: name}) do
          {:ok, character} ->
            {:ok, character}

          {:error, reason} ->
            BotNames.release(name)

            if reason == :name_taken,
              do: named(account, packet, race, attempts - 1),
              else: {:error, reason}
        end

      {:error, :name_taken} ->
        named(account, packet, race, attempts - 1)
    end
  end

  defp record(owner, character, level) do
    origin = if owner.operator, do: "fleet", else: "external"

    {:ok, profile} =
      Bots.create_profile(%{
        character_id: character.id,
        account_id: character.account_id,
        owner_account_id: owner.id,
        realm_id: character.realm_id,
        origin: origin
      })

    BotNames.given(character.name, character.id, origin)
    profile = %{profile | character: character}
    if level, do: assign(profile, level), else: {:ok, profile}
  end

  @doc "Raise an offline bot to `level`, within its owner's cap. Its own level again changes nothing."
  @spec set_level(map(), BezgelorDb.Schema.BotProfile.t(), integer()) ::
          {:ok, BezgelorDb.Schema.BotProfile.t()} | {:error, atom(), map()}
  def set_level(owner, profile, level) when is_integer(level) and level in 1..50 do
    max = Bots.level_cap(owner.id, Config.realm_id())

    cond do
      level > max -> {:error, :level_above_owner, %{max: max}}
      level < profile.character.level -> {:error, :level_too_low, %{min: profile.character.level}}
      level == profile.character.level -> {:ok, profile}
      true -> assign(profile, level)
    end
  end

  def set_level(_owner, _profile, _level), do: {:error, :invalid, %{field: "level"}}

  defp assign(%{character: character} = profile, level) do
    place = LevelKit.place(character.faction_id, character.race, level)

    with {:ok, profile} <-
           Bots.assign_level(profile, level, Experience.min_xp_for_level(level) || 0, place) do
      # (A kit that cannot be given is in the log: the bot is made all the same.)
      LevelKit.give(character, level)
      {:ok, %{profile | character: %{character | level: level}}}
    end
  end
end
