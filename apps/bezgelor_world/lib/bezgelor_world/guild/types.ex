defmodule BezgelorWorld.Guild.Types do
  @moduledoc """
  The guild types and what differs between them: size limits, how many a
  player may belong to, chat channels, level and cost to register.

  | Type | Id | Members | Per player | Chat |
  |---|---|---|---|---|
  | Guild | 1 | 500 | 1 | Guild (15), Guild Officer (16) |
  | Circle | 2 | 500 | 5 | Society (17) |
  | War party | 3 | 30 | 1 | War Party (29), Officer (30) |
  | Arena team 2v2, 3v3, 5v5 | 4, 5, 6 | 2, 3, 5 | 1 each | none |
  | Community | 7 | 20 | 1 | Community (47) |

  The guild and circle sizes are ours (see `max_members/1`); the other sizes and the counts
  are NexusForever's (`Guild`, `Circle`, `WarParty`,
  `ArenaTeam`, `Community`, `GuildManager.GetMaximumGuildTypeCount`); the
  Lua UI agrees (`knMaxNumberOfCircles = 5`). Minimum levels and costs come from
  the client's own `GuildLib.GetMinimumLevel` / `GetCreateCost` (GameFormula
  rows 1044, 872, 764, 1159).

  Arena teams exist as data (they can be created, joined and disbanded) but have no
  PvP behaviour yet: no matches, queue or rating changes. A war party has its warplot
  and its battles (`BezgelorWorld.Warplots`), without a rating.
  """

  import Bitwise, only: [|||: 2]

  alias BezgelorData.Store

  @guild 1
  @circle 2
  @war_party 3
  @community 7
  @arena_types [4, 5, 6]

  # GuildFlag
  @flag_taxes 1
  @flag_recruiting 2
  @flag_mercenary 4
  @flag_rename 8
  @flag_private 0x10

  # Chat channel types (ChatChannel.tbl) of a guild type: {main, officer}
  @channels %{1 => {15, 16}, 2 => {17, nil}, 3 => {29, 30}, 7 => {47, nil}}

  @doc "GuildType.Guild."
  def guild, do: @guild
  @doc "GuildType.Circle."
  def circle, do: @circle
  @doc "GuildType.WarParty."
  def war_party, do: @war_party
  @doc "GuildType.Community."
  def community, do: @community
  @doc "The three arena team types (2v2, 3v3, 5v5)."
  def arena_types, do: @arena_types

  @doc "Is this a valid GuildType id?"
  def valid?(type), do: type in 1..7

  @doc "The GuildFlag bits."
  def flag(:taxes), do: @flag_taxes
  def flag(:recruiting), do: @flag_recruiting
  def flag(:mercenary), do: @flag_mercenary
  def flag(:rename), do: @flag_rename
  def flag(:private), do: @flag_private

  @doc "The flags a rank with the right permission can set (taxes and recruiting)."
  def settable_flags, do: @flag_taxes ||| @flag_recruiting

  @doc "A short name for logs and the portal."
  def name(1), do: "Guild"
  def name(2), do: "Circle"
  def name(3), do: "War party"
  def name(4), do: "Arena team (2v2)"
  def name(5), do: "Arena team (3v3)"
  def name(6), do: "Arena team (5v5)"
  def name(7), do: "Community"
  def name(_), do: "Unknown"

  @doc "Most members of a guild of this type."
  @spec max_members(integer()) :: pos_integer()
  # The client sets the size of a guild and a circle: it silently blanks the guild window when the
  # roster message (ServerGuildRoster, sent whole) is over about 89,700 bytes.
  # 500 always fits, even with 24-letter names and 32-character notes (measured
  # 81,958 bytes in game). The 29 letters a name may have add 10 bytes a member, about 5,000 in all,
  # which still fits. Going higher needs the roster sent in pieces first.
  def max_members(1), do: 500
  def max_members(2), do: 500
  def max_members(3), do: 30
  def max_members(4), do: 2
  def max_members(5), do: 3
  def max_members(6), do: 5
  def max_members(7), do: 20

  @doc "How many guilds of this type one character may be in."
  @spec max_per_character(integer()) :: pos_integer()
  def max_per_character(2), do: 5
  def max_per_character(_), do: 1

  @doc "The GuildResult for being at the cap of this type."
  @spec at_max_result(integer()) :: atom()
  def at_max_result(1), do: :at_max_guild_count
  def at_max_result(2), do: :at_max_circle_count
  def at_max_result(3), do: :max_war_party_count
  def at_max_result(type) when type in 4..6, do: :max_arena_team_count
  def at_max_result(7), do: :at_max_community_count

  @doc "`{main, officer}` chat channel types, or `nil` when the type has no guild chat."
  @spec channels(integer()) :: {integer(), integer() | nil} | nil
  def channels(type), do: Map.get(@channels, type)

  @doc """
  Whether members must share the faction of the guild. Circles and guilds never
  are; war parties, arena teams and communities always are (PvP between the
  factions, housing). Designed: retail kept guilds to one faction.
  """
  @spec faction_locked?(integer()) :: boolean()
  def faction_locked?(type) when type in [@circle, @guild], do: false
  def faction_locked?(_type), do: true

  @doc "Minimum level to register: GameFormula 1044 (guild), 872 (war party); none for the rest."
  @spec min_level(integer()) :: non_neg_integer()
  def min_level(@guild), do: formula(1044, 12)
  def min_level(@war_party), do: formula(872, 50)
  def min_level(_), do: 0

  @doc """
  What registering costs: `%{credits: copper, service_tokens: n | nil}`.
  A guild costs GameFormula 764 (10 gold); a community 1159 (5000 gold, or the
  600 service tokens the "alternate cost" asks for); the others are free (the
  client's `GetCreateCost` has nothing for them).
  """
  @spec create_cost(integer(), boolean()) :: %{credits: non_neg_integer(), service_tokens: non_neg_integer()}
  def create_cost(@guild, _alternate?), do: %{credits: formula(764, 100_000), service_tokens: 0}

  def create_cost(@community, true), do: %{credits: 0, service_tokens: formula(1159, 600, :dataint01)}
  def create_cost(@community, false), do: %{credits: formula(1159, 50_000_000), service_tokens: 0}
  def create_cost(_, _), do: %{credits: 0, service_tokens: 0}

  @doc "Most influence a guild can hold: GameFormula 744 (2,500,000)."
  def influence_cap, do: formula(744, 2_500_000)

  @doc "Most influence a guild can earn in a day: GameFormula 1020 `dataint0` (200,000), the client's daily bonus."
  def daily_bonus, do: formula(1020, 200_000)

  @doc """
  The guild tax in percent: "5% of looted money is sent to the guild bank. This does not include
  item sales, auctions, public event rewards, or quest rewards." (client text 620531).
  """
  def tax_percent, do: 5

  @doc "What changing the holomark costs in influence: GameFormula 945 (100)."
  def holomark_cost, do: formula(945, 100)

  defp formula(id, default, field \\ :dataint0) do
    case Store.get_game_formula(id) do
      {:ok, row} -> Map.get(row, field) || default
      _ -> default
    end
  end
end
