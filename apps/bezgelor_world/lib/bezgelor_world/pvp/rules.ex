defmodule BezgelorWorld.Pvp.Rules do
  @moduledoc """
  Battlegrounds' constants, formulas and designed values in one place, pure
  (each designed one also in `docs/design/designed-values.md`, "Battlegrounds").

  What the client's tables give: team sizes, level brackets, preparation time
  and match length (`MatchingGameType`), the wave respawn interval
  (`matchingRulesData00` of a `WaveRespawn` type), the temporary team factions
  (`Faction2` 391 and 392, mutually Reviled in `Faction2Relationship`), the
  public event teams (`PublicEventTeam` Red 6, Blue 7). Everything else here is
  designed or from the public record, and says which.

  Every value reads `config :bezgelor_world, <key>` first, so tests and
  operators can change it.
  """

  # MatchTeam (NexusForever): Red 0, Blue 1.
  @red 0
  @blue 1

  # Faction2 "Matching Team 1" / "Matching Team 2" (NexusForever Faction.MatchingTeam1/2).
  @team_factions %{@red => 391, @blue => 392}

  # PublicEventTeam RedTeam_2 / BlueTeam_2 (NexusForever EventBasePvpContentMapScript).
  @event_teams %{@red => 6, @blue => 7}

  # PvpGameState (NexusForever; the client's MatchingGameLib.PVPGameState order).
  @states %{initialized: 0, preparation: 1, in_progress: 2, finished: 3}

  # MatchWinner Red 0, Blue 1, Draw 2; MatchEndReason Completed 0, Forfeit 1, TimeExpired 2, Cancelled 3.
  @draw 2
  @reasons %{completed: 0, forfeit: 1, time_expired: 2, cancelled: 3}

  # Faction ids of the players (Dominion 166, Exile 167).
  @dominion 166
  @exile 167

  @type team :: 0 | 1

  def red, do: @red
  def blue, do: @blue
  def draw, do: @draw

  @doc "The other team."
  @spec other(team()) :: team()
  def other(@red), do: @blue
  def other(@blue), do: @red

  @doc "The temporary faction of a team's members (Matching Team 1 / 2)."
  @spec team_faction(team()) :: non_neg_integer()
  def team_faction(team), do: Map.fetch!(@team_factions, team)

  @doc "The team of a temporary faction, or nil."
  @spec faction_team(term()) :: team() | nil
  def faction_team(391), do: @red
  def faction_team(392), do: @blue
  def faction_team(_), do: nil

  @doc "The public event team of a match team (PublicEventTeam 6 / 7)."
  @spec event_team(team()) :: non_neg_integer()
  def event_team(team), do: Map.fetch!(@event_teams, team)

  @doc "The wire number of a PvP state."
  @spec state_code(atom()) :: 0..3
  def state_code(state), do: Map.fetch!(@states, state)

  @doc "The wire number of an end reason."
  @spec reason_code(atom()) :: 0..3
  def reason_code(reason), do: Map.fetch!(@reasons, reason)

  @doc "The wire number of a winner (`team` or `:draw`)."
  @spec winner_code(team() | :draw) :: 0..2
  def winner_code(:draw), do: @draw
  def winner_code(team) when team in [@red, @blue], do: team

  @doc """
  Which team a faction's players form in a faction-vs-faction match (designed):
  the Dominion is Red, the Exile Blue. Basis: the carrier spells the tables
  give the stolen masks ("Exile Moodie Mask Carrier" is the thief of the Red
  totem's mask, "Dominion..." of the Blue's), which put the Dominion on Red.
  """
  @spec faction_team_for_player(non_neg_integer()) :: team()
  def faction_team_for_player(@dominion), do: @red
  def faction_team_for_player(@exile), do: @blue
  def faction_team_for_player(_), do: @blue

  # -- values ------------------------------------------------------------------------------

  @doc "How long the match waits for everyone to arrive before the preparation starts (NexusForever: 10 s)."
  def entry_wait_ms, do: Application.get_env(:bezgelor_world, :pvp_entry_wait_ms, 10_000)

  @doc """
  The preparation time of the map: config `:pvp_prep_ms` for tests and short GM
  matches, else the game type's `preparationTimeMS` (Walatiki: 90 s).
  """
  def prep_ms(map), do: Application.get_env(:bezgelor_world, :pvp_prep_ms) || map.prep_ms

  @doc "The match length: config `:pvp_match_ms`, else the game type's `matchTimeMS` (Walatiki: 30 min)."
  def match_ms(map), do: Application.get_env(:bezgelor_world, :pvp_match_ms) || map.match_ms

  @doc """
  The wave respawn interval (the game type's `matchingRulesData00` when its
  rules are WaveRespawn: 30 s for Walatiki, 20 s for the Halls); config
  `:pvp_wave_ms` overrides it.
  """
  def wave_ms(map), do: Application.get_env(:bezgelor_world, :pvp_wave_ms) || Map.get(map, :wave_ms) || 30_000

  @doc """
  The fewest players per side a short match may start with (designed: 5; a GM
  match starts with any number). Retail started full matches only as far as
  anyone remembers; a fill timeout keeps small servers playable.
  """
  def min_per_side, do: Application.get_env(:bezgelor_world, :pvp_min_per_side, 5)

  @doc "How long the oldest request waits for a full match before a short one may start (designed: 3 minutes)."
  def fill_timeout_ms, do: Application.get_env(:bezgelor_world, :pvp_fill_timeout_ms, 180_000)

  @doc "A side with nobody left for this long forfeits (designed: 60 s; a relog is allowed)."
  def forfeit_grace_ms, do: Application.get_env(:bezgelor_world, :pvp_forfeit_grace_ms, 60_000)

  @doc "Deserter penalty (queue lockout) for leaving a match in progress (designed: 15 minutes)."
  def deserter_ms, do: Application.get_env(:bezgelor_world, :pvp_deserter_ms, 900_000)

  @doc """
  Does leaving a match of this type while it is under way close the queue (`deserter_ms/0`)? Not in an open arena
  (match type 6), which is for practice: the match ends as a forfeit when a side is empty, and nothing else follows
  (designed).
  """
  def deserter_penalty?(match_type), do: match_type != 6

  @doc "How long the fight of an open arena must have lasted for a forfeit to pay (designed: 3 minutes)."
  def forfeit_pays_after_ms,
    do: Application.get_env(:bezgelor_world, :pvp_forfeit_pays_after_ms, 180_000)

  @doc """
  Does a match pay its members? `fought_ms` is how long the fight had lasted when the match ended, nil when it had
  not begun. Every match pays but one: an open arena (match type 6) that ends by forfeit before the fight or in its
  first `forfeit_pays_after_ms/0` gives nothing, to either side (designed). A match fought to its end pays however
  short it was.
  """
  @spec pays?(non_neg_integer(), atom(), non_neg_integer() | nil) :: boolean()
  def pays?(6, :forfeit, nil), do: false
  def pays?(6, :forfeit, fought_ms), do: fought_ms >= forfeit_pays_after_ms()
  def pays?(_match_type, _reason, _fought_ms), do: true

  @doc """
  A kill's assist window: damage to the victim in the last N ms counts as an
  assist for the damager (designed: 10 s).
  """
  def assist_window_ms, do: 10_000

  # -- Walatiki Temple ----------------------------------------------------------------------

  @doc """
  Mask rules (designed unless noted):

    * `to_win` 5 (derived: objectives 775/776);
    * `pickup_ms` 3000, `range` 5 (derived: Creature2 activate cast time and range);
    * `first_neutral_ms` the neutral mask appears when the match starts (reference: the gates open and a mask appears);
    * `neutral_respawn_ms` 120 s after a neutral mask is socketed (reference: "every couple of minutes");
    * `neutral_return_ms` a dropped neutral mask goes back to a spawn point after 60 s (designed);
    * `stolen_return_ms` a dropped stolen mask goes home after 30 s (designed);
    * `carrier_speed`: none (the carrier spells disable Sprint and Dash; reference: Ten Ton Hammer also says carriers walk slower, which the spell tables do not show).
  """
  def mask do
    base = %{
      to_win: 5,
      pickup_ms: 3_000,
      range: 5.0,
      neutral_respawn_ms: 120_000,
      neutral_return_ms: 60_000,
      stolen_return_ms: 30_000
    }

    Map.merge(base, Map.new(Application.get_env(:bezgelor_world, :pvp_mask, [])))
  end

  # -- Halls of the Bloodsworn ----------------------------------------------------------------

  @doc """
  Hold the Line's rules (docs/research/2026-10-12-battlegrounds.md, "Halls of the
  Bloodsworn"). Each value says where it comes from:

    * `rounds_to_win` 2 and `max_rounds` 3 (derived: the map's description "The
      first team to win two rounds wins the match!"; the round objectives 5173,
      5174, 5203);
    * `pool` 1000 (derived: the victory pool objectives 5170 and 5171);
    * the first round follows the game type's preparation (60 s, objective 5157);
      between rounds there are `between_rounds_ms` 30 000 (derived: objectives
      5159 and 5175, count 30 000), of which the last `between_prep_ms` 20 000
      are the preparation (derived: their `failureTimeMs`) and the first
      `round_end_ms` (guess: the difference, 10 s) the round-over pause, in which
      the winner is shown and nobody can be hurt;
    * `point_rate` 3 victory points per second for each control point a team
      owns (guess: sized so that a team holding all three wins a round in
      about 111 s and the best of three fits the game type's 10 minutes);
    * `capture_radius` 10 (guess), `owner_needs` the strict majority of living
      players on the point (derived: text 742164, "The team with more people on
      the Control Point owns it");
    * `ejector_range` 5 and `ejector_cast_ms` 3 000 (derived: Creature2 73162);
      `ejector_push` 30 m (derived: Spell4 84056, ForcedMove away), but a player
      is put just outside the point (`ejector_clearance` 4 m beyond its radius;
      guess: the hall's walls are not known to the server);
      `ejector_burst` 20 victory points for each enemy blasted off the point
      (guess: the description says "a burst of Victory Points");
      `ejector_initial_ms` 30 000 until a panel first "initializes" in a round and
      `ejector_cooldown_ms` 60 000 until it can be used again (guess).

  Config `:pvp_hold` (a keyword list) overrides any of them, for tests and operators.
  """
  def hold do
    base = %{
      rounds_to_win: 2,
      max_rounds: 3,
      pool: 1_000,
      between_rounds_ms: 30_000,
      between_prep_ms: 20_000,
      round_end_ms: 10_000,
      point_rate: 3,
      capture_radius: 10.0,
      ejector_range: 5.0,
      ejector_cast_ms: 3_000,
      ejector_push: 30.0,
      ejector_clearance: 4.0,
      ejector_burst: 20,
      ejector_initial_ms: 30_000,
      ejector_cooldown_ms: 60_000
    }

    Map.merge(base, Map.new(Application.get_env(:bezgelor_world, :pvp_hold, [])))
  end

  # -- rewards --------------------------------------------------------------------------------

  @prestige 5

  @doc "Prestige's CurrencyType id."
  def prestige_currency, do: @prestige

  @doc """
  A player's reward for a finished match (designed; the tables give no figures
  and the retail values are not on record): `[{:currency, 5, prestige}, {:xp, xp, reason}]`.

    * Prestige: 100 for a win, 40 for a loss, 60 for a draw, plus 2 per kill and
      1 per assist, plus 10 per objective (mask) the player placed; halved for a
      player who was present for less than half the match.
    * Experience: a quest of difficulty 4 at the player's level for a win, 3 for
      anything else (the public events' quest-like formula).

  `participation` is 0.0..1.0, the share of the match the player was inside.
  """
  @spec rewards(%{result: :win | :loss | :draw, kills: integer(), assists: integer(), objectives: integer(), participation: float()}) ::
          %{prestige: non_neg_integer(), xp_difficulty: 3 | 4}
  def rewards(%{result: result} = p) do
    base = Map.fetch!(%{win: 100, loss: 40, draw: 60}, result)
    gross = base + 2 * Map.get(p, :kills, 0) + Map.get(p, :assists, 0) + 10 * Map.get(p, :objectives, 0)
    prestige = if Map.get(p, :participation, 1.0) < 0.5, do: div(gross, 2), else: gross
    %{prestige: prestige, xp_difficulty: if(result == :win, do: 4, else: 3)}
  end

  # -- Arenas (the Slaughterdome) -------------------------------------------------------------------

  @doc """
  The fewest players per team a short arena match may start with, once the
  fill timeout has passed (designed: half the team size, rounded up: 1 of 2, 2
  of 3, 3 of 5; the larger team is trimmed to the smaller, so the sides are
  equal). Retail arenas started only with whole registered teams as far as the
  public record goes.
  """
  def arena_min_per_side(team_size), do: Application.get_env(:bezgelor_world, :pvp_arena_min_per_side, div(team_size + 1, 2))

  @doc """
  The delay before a dead arena player is brought back at its start, when the
  team still has a respawn (the game type's `matchingRulesData00`, 5 000 ms:
  **derived** only by analogy with the wave interval in the same column;
  config `:pvp_respawn_ms` overrides it). Pressing Wake Here in the Death
  window brings the player back at once.
  """
  def respawn_ms(%{respawn_ms: ms}) when is_integer(ms) and ms > 0, do: Application.get_env(:bezgelor_world, :pvp_respawn_ms) || ms
  def respawn_ms(_map), do: Application.get_env(:bezgelor_world, :pvp_respawn_ms, 5_000)

  @doc """
  An arena player's reward (designed; the client's MatchingRandomReward rows for
  the arena match types are all zero, so the pay is Prestige only, with the
  battleground experience formula): 60 for a win, 40 for a draw, 20 for a loss,
  +3 per kill, +1 per assist; halved for a player present for less than half of
  the match. Shorter than a battleground (a few minutes, not twenty), so lower.
  """
  @spec arena_rewards(%{result: :win | :loss | :draw, kills: integer(), assists: integer(), participation: float()}) ::
          %{prestige: non_neg_integer(), xp_difficulty: 3 | 4}
  def arena_rewards(%{result: result} = p) do
    base = Map.fetch!(%{win: 60, loss: 20, draw: 40}, result)
    gross = base + 3 * Map.get(p, :kills, 0) + Map.get(p, :assists, 0)
    prestige = if Map.get(p, :participation, 1.0) < 0.5, do: div(gross, 2), else: gross
    %{prestige: prestige, xp_difficulty: if(result == :win, do: 4, else: 3)}
  end

  # -- PvP power and defense ------------------------------------------------------------------

  @doc """
  The match's designed PvP Power and Defense factor. Each rating point is worth
  `1 / 10 000` of a fraction at the level cap and scales with `50 / level`, capped at 50%:

      factor = (1 + offense_pct + offense_offset) / (1 + defense_pct + defense_offset)

  The build 16042 UI helpers at `0x140464600`, `0x140464750` and `0x140464930`
  apply the signed offsets after the rating terms. That verifies the offsets,
  not the rating scale or the ratio used by the server. Healing uses offense only.
  """
  @spec power_factor(number(), number(), pos_integer(), {number(), number()}) :: float()
  def power_factor(
        offense_rating,
        defense_rating,
        level,
        {offense_offset, defense_offset} \\ {0.0, 0.0}
      ) do
    defense = 1 + pct(defense_rating, level)
    adjusted_defense = defense + defense_offset
    # If an invalid offset would make the divisor nonpositive, use rating alone.
    divisor = if adjusted_defense > 0.0, do: adjusted_defense, else: defense
    heal_factor(offense_rating, level, offense_offset) / divisor
  end

  @spec heal_factor(number(), pos_integer(), number()) :: float()
  def heal_factor(offense_rating, level, offense_offset \\ 0.0),
    do: max(1 + pct(offense_rating, level) + offense_offset, 0.0)

  defp pct(rating, level) when is_number(rating) and rating > 0, do: min(rating / 10_000 * 50 / max(level, 1), 0.5)
  defp pct(_, _), do: 0.0
end
