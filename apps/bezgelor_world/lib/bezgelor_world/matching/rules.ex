defmodule BezgelorWorld.Matching.Rules do
  @moduledoc """
  The group finder's constants and designed values, in one place (each also
  in docs/design/designed-values.md, "Matching (group finder)").

  Timers that NexusForever has: the role check and the match proposal wait 30
  seconds for answers; a finished match closes after GameFormula 656
  (`Dataint0`, 300 s). Everything else here is **designed** (NexusForever has
  no vote-kick, replacement or short-handed rules; the client only says that
  the messages exist).

  Every value reads `config :bezgelor_world, <key>` first, so tests and the
  operator can change it.
  """

  alias BezgelorData.Store

  # MatchType (NexusForever Static.Matching.MatchType)
  @match_types %{
    battleground: 0,
    dungeon: 1,
    adventure: 2,
    arena: 3,
    warplot: 4,
    rated_battleground: 5,
    open_arena: 6,
    event: 7,
    shiphand: 8,
    world_story: 9,
    prime_dungeon: 10,
    prime_expedition: 11,
    prime_adventure: 12,
    scaled_prime_adventure: 13,
    scaled_prime_dungeon: 14,
    scaled_prime_expedition: 15,
    none: 16
  }

  @pvp [0, 3, 4, 5, 6]
  @composition [1, 2, 10, 12, 13, 14]

  # MatchingQueueFlags
  @flag_group_is_queued 0x04
  @flag_as_mercenary 0x20
  @flag_solo_match 0x80
  @flag_veteran 0x100

  # MatchingGameTypeEnumFlags (read from the table: 0x20 marks veteran types)
  @type_flag_veteran 0x20

  @doc "The match type number of a name (`:shiphand` is 8)."
  def match_type(name), do: Map.fetch!(@match_types, name)

  @doc "All match type numbers except `none`."
  def match_types, do: for({_n, v} <- @match_types, v != 16, do: v) |> Enum.sort()

  @doc "A match type's name."
  def match_type_name(number) do
    Enum.find_value(@match_types, fn {name, n} -> if n == number, do: name end) || :unknown
  end

  @doc "Queue flag constants."
  def flag(:group_is_queued), do: @flag_group_is_queued
  def flag(:as_mercenary), do: @flag_as_mercenary
  def flag(:solo_match), do: @flag_solo_match
  def flag(:veteran), do: @flag_veteran
  def flag(:type_veteran), do: @type_flag_veteran

  @doc "Is the match type PvP (battlegrounds, arenas, warplots)? Battlegrounds, open arenas and warplots are built."
  def pvp?(match_type), do: match_type in @pvp

  @doc """
  Is the match type an arena (3 rated, 6 open)? An arena is a team deathmatch:
  its teams are built from whole queue requests, not by faction like a
  battleground's (`Matcher.try_arena`), and its respawns come from a pool
  (`Pvp.Deathmatch`).
  """
  def arena?(match_type), do: match_type in [3, 6]

  @doc """
  Can the server run the PvP match type? Unrated battlegrounds (0), open
  arenas (6: the Slaughterdome) and warplots (4). Rated battlegrounds (5) and rated arenas (3)
  need ratings and arena teams (guilds of type ArenaTeam).
  """
  def pvp_built?(match_type), do: match_type in [0, 4, 6]

  @doc """
  Is the match type the warplots' (4)? Its teams are two warparties, each filled up with mercenaries
  (`Matcher.try_warplot`), and may be of both factions.
  """
  def warplot?(match_type), do: match_type == 4

  @doc """
  Are roles enforced (one tank, one healer, three damage dealers) for the
  match type? NexusForever: dungeons and adventures. Designed: also their
  prime and scaled-prime variants, which are the same content.
  """
  def composition_enforced?(match_type), do: match_type in @composition

  @doc """
  Must a team be of one faction? NexusForever enforces it for adventures and
  open arenas. Designed: PvP teams are of one faction (a battleground's two
  teams are the factions, an arena's are built of one each); PvE teams may mix
  the two, as groups may (`Group.Core`: each member's client is told its
  groupmates of the other faction are of its own). Direct invites, join requests and
  the group finder all follow this. A warparty may have members of both factions, and so may its team.
  """
  def single_faction?(match_type), do: pvp?(match_type) and not warplot?(match_type)

  @doc """
  Can a player who left a match come back (the client's per-type flag, bit 0 of
  the table NexusForever keeps in `MatchingDataManager.matchTypeFlags`)?
  """
  def can_reenter?(match_type), do: match_type in [1, 2, 8, 9, 10, 11, 12, 13, 14, 15]

  @doc """
  The fewest players a short-handed team may start with. Designed (the
  client only has team sizes): expeditions and world stories scale down to one
  player (the research says "scaled from 1 to 5 players"), adventures need
  two, dungeons are fixed at their full size.
  """
  def min_team_size(match_type, team_size) do
    cond do
      match_type in [8, 11, 15, 9] -> 1
      match_type in [2, 12, 13] -> min(2, team_size)
      true -> team_size
    end
  end

  @doc """
  How long the oldest queued request waits for a full team before a team of
  at least the minimum size may start (designed: 45 s;
  `:matching_fill_timeout_ms`). nil (config `:never`) never starts short.
  """
  def fill_timeout_ms do
    case Application.get_env(:bezgelor_world, :matching_fill_timeout_ms, 45_000) do
      :never -> nil
      ms -> ms
    end
  end

  @doc "How long a role check waits for answers (NexusForever: 30 s)."
  def role_check_ms, do: Application.get_env(:bezgelor_world, :matching_role_check_ms, 30_000)

  @doc "How long a match proposal waits for answers (NexusForever: 30 s)."
  def proposal_ms, do: Application.get_env(:bezgelor_world, :matching_proposal_ms, 30_000)

  @doc "How long a finished match stays open (GameFormula 656 `Dataint0`; NexusForever's fallback 300 s)."
  def close_after_finish_ms do
    case Application.get_env(:bezgelor_world, :matching_close_ms) do
      ms when is_integer(ms) ->
        ms

      _ ->
        case Store.get_game_formula(656) do
          {:ok, %{dataint0: ms}} when is_integer(ms) and ms > 0 -> ms
          _ -> 300_000
        end
    end
  rescue
    _ -> 300_000
  end

  @doc """
  How long a member who couldn't be teleported at match start (dead, loading,
  on a taxi) keeps being retried (designed: every 5 s for 2 minutes; the
  client's Transfer-into-match button works at any time).
  """
  def teleport_retry_ms, do: Application.get_env(:bezgelor_world, :matching_teleport_retry_ms, 5_000)
  def teleport_give_up_ms, do: Application.get_env(:bezgelor_world, :matching_teleport_give_up_ms, 120_000)

  @doc "A vote to kick lasts this long (designed: 30 s) and needs more than half of the other members."
  def vote_ms, do: Application.get_env(:bezgelor_world, :matching_vote_ms, 30_000)

  @doc "Players who must be in the match for a kick vote (designed: 3, so a pair can't gang up on the third; NF has none)."
  def kick_min_members, do: 3

  @doc "After starting a kick vote the initiator must wait this long to start another (designed: 5 minutes)."
  def kick_personal_cooldown_ms, do: Application.get_env(:bezgelor_world, :matching_kick_cooldown_ms, 300_000)

  @doc "After any kick vote in a match the next may start after this (designed: 60 s)."
  def kick_global_cooldown_ms, do: Application.get_env(:bezgelor_world, :matching_kick_global_cooldown_ms, 60_000)

  @doc "A member who was kicked can't queue for this long (designed: 15 minutes; 0 disables)."
  def kick_penalty_ms, do: Application.get_env(:bezgelor_world, :matching_kick_penalty_ms, 900_000)

  @doc "Penalty for declining a proposal or not answering it (designed: none; 0)."
  def decline_penalty_ms, do: Application.get_env(:bezgelor_world, :matching_decline_penalty_ms, 0)

  @doc "The wait time the client shows before any request has been matched (NexusForever: 10 minutes)."
  def default_average_wait_ms, do: 600_000

  @doc "How many queue time samples the average keeps (NexusForever: 10)."
  def wait_samples, do: 10
end
