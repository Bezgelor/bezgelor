defmodule BezgelorWorld.Challenge do
  @moduledoc """
  One player's challenges: what is unlocked, the active challenge of each
  type, tiers, timers, cooldowns and share offers. Pure: functions take the
  state and the time (system ms) and return `{state, out}`:

    * `{:send, packet}` - to the player
    * `{:save, challenge_id, attrs}` - persist the record (`BezgelorDb.Challenges`)
    * `{:reward, challenge_id, tier, first_gold?}` - pay medal `tier` (1-3) of a run
    * `{:share, challenge_id}` - offer it to the group
    * `{:log, level, message}`

  NexusForever has no challenges; this is designed from the client
  (docs/research/2026-10-11-events-challenges.md):

    * the messages and their meaning from the client's handlers:
      ServerChallengeUpdate (the state; `*Dt` are ms remaining), ServerChallengeResult
      (Unlock 0, Activate 1, Abandon 3, TimerExpired 4, LeftArea 5,
      AreaRestriction 7, Completed 8 and TierAchieved 9 with the tier
      0-based, TypeAlreadyActive 10, CooldownActive 11,
      LeftAreaWarning 12), ClientChallengeChoice (Activate 1, Abandon 2,
      AcceptShared 14, RejectShared 15);
    * one active challenge per type (the client keeps one slot per type);
    * tiers from ChallengeTier counts (`challengeTierId00-02`); a
      time-tiered challenge (flag 0x08) has its goal in tier 0 and the ms that
      must remain for silver and gold in tiers 1 and 2 (a race between its own units has those as its
      goal: `goal/2`);
    * what counts, by type: Combat (0) kills of the TargetGroup `target`;
      Ability (1) casts of Spell4 `target`, one aimed at a unit only when it hits a unit of its
      reward pane (`aimed_past_pane?/3`); General (2) a Spell4 or TargetGroup
      target like the others (a Spell4 that is one of a unit's activate spells
      with the unit's other activate spells: the Wiggleroot Radish's three pulls,
      `general_casts/1`), or with target 0 the touches of its challenge
      NPCs (`touch_creatures/1`: Flitterfly Chaser's flitterflies) when it has
      some, the touches of units it names that can only be passed through (Larallen Lake Currents,
      `passed_creatures/1`), or with a reward pane the uses of the pane's units (Frantic Field
      Medicine's wounded; `pane_counts?/1`; with a target too, Help Wanted's wine glasses), or the uses of the units
      labelled with it (Dig Site Security's lights; `labelled_creatures/1`), chosen for it (Chasing Fireflies'
      swarms; `@designed_units`) or offered for it (Every Hellrose Has Its Thorn's Hellroses; `offered_creatures/1`),
      or what a map script counts (Dancing with Data; `played_by_script?/1`), else reaching
      its indicator location; Item (4) and Collect (5) kills or
      uses (activations) of the
      units in the group of `targetGroupIdRewardPane` (`creature_groups/1`; designed: a drop each). The panes say
      which: of the 75 Collect challenges, 36 panes hold only challenge objects
      (Creature2 creation type 8, such as Pilfering Pearls' Seaspine Mollusk, used
      and never killed) and 18 only creatures ("by killing Slateface Gronyx");
      11 have no pane (their `target` is the collected virtual item, whose source
      the tables do not give): those count the uses of the one challenge object
      named as the item (`collect_creatures/1`, designed), Battlesworn Medallion Collector the kills of a
      Battlesworn Slaughterer (a recording), the others are not counted; ChecklistActivate (7)
      activations of the TargetGroup `target`;
    * unlocking on entering the challenge's area (`worldZoneIdRestriction`,
      else its zone; a housing plug's challenge on the plot holding its plug,
      `BezgelorWorld.Housing.PlugChallenges`), or on using the unit that gives it, and then not by
      its area (`given_by/1`: Turret Short Circuit's EMP Pistol; `played_by_script?/1`); starting from the log
      (Activate), within 30 units of
      `worldLocation2IdStartLocation` when it has one, by itself on its first
      counted kill, use, touch or cast when it has no flag 0x04 (Record Time's
      first Data Beacon), else on the use of the unit that starts it, when the
      world has one (Supply Run's crate; `starters/1`), else on walking into its
      start place. By itself only until the character has tried it (`tried?/2`);
      then from the log or with its unit;
    * the time limit per challenge (`duration_ms/1`: a retail time from
      `designed_challenge_durations.json`, else 5 minutes, NexusForever's
      capture notes: "varies, most commonly 5 minutes"); designed cooldown
      ("typically 30 minutes") and area fail ("typically 10 seconds").
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.{ServerChallengeResult, ServerChallengeUpdate}
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Zone.PassThrough

  @duration_ms 300_000
  @cooldown_ms 1_800_000
  @area_fail_ms 10_000
  @start_radius 30.0
  # Ravenok Racer starts at its "GO!" and not as the player walks up to the ravenok it is ridden on (recordings,
  # `BezgelorWorld.Scripts.RavenokRacer`). Its row is like that of the races that do start so (flags 0x0C, a start place).
  @started_by_script [511]
  @reach_radius 6.0
  @share_timeout_ms 30_000
  @unlimited 0xFFFFFFFF

  # How many units a time-tiered challenge takes, our choice and not retail evidence
  # (docs/design/designed-values.md, Challenges): its row has only the times for silver and gold. Veggie
  # Delight (294) takes the 12 vegetables of Green Thumb's (185) gold, the same task in Galeras.
  @designed_goals %{294 => 12}

  @flag_time_tiered 0x08
  @flag_auto_start 0x20
  @flag_start_place 0x04
  # A Combat challenge with both counts every kill as 1 (`step/4`).
  @flags_one_per_kill 0xA0
  # Either: the client draws CurrentCount for the Combat challenge (`objective_completion/2`).
  @flags_current_count 0x140

  # The XpMultiplier that is one of a Combat challenge's count where no recording shows it
  # (`weight_per_count/1`): what Buzz Off and Bot Basher have, next to the median of the
  # eighteen measured ones, 0.5225.
  @weight_per_count 0.52
  @kill_scales_file "designed_challenge_kill_scales.json"

  # GameFormula 1268 dataint0..2: challenge reward points per tier.
  @points_formula 1268
  @default_points 100

  @type_combat 0
  @type_ability 1
  # Spell4TargetMechanics `targetType`: the spell is cast at one unit.
  @target_type_unit 1
  # The units of an Ability challenge's spell (Spell4Base `targetGroupIdCastGroup`, a column our tables do not have) that
  # its reward pane does not name: Vulcarrion Vaccination and That's the Spirit! have no pane, the panes of Sticks and
  # Moonstones and Perpetual Emotion name others, and 545's leaves one out.
  @cast_units %{466 => [30_482, 30_649], 545 => [61_944], 636 => [37_810], 1057 => [26_374], 1059 => [26_374]}
  # Whipthorn Sampler: the client's spell names no units.
  @any_unit [844]
  @type_general 2
  @type_item 4
  @type_collect 5
  @type_checklist 7

  # Prerequisite types: another prerequisite, a challenge running, unlocked, on cooldown; the comparisons Equal
  # and NotEqual; the flag of a row that holds when one of its conditions does (`starters/1`).
  @prerequisite 11
  @challenge_running 69
  @challenge_unlocked 74
  @challenge_on_cooldown 125
  # (the player's faction, 166 Dominion or 167 Exile, in the row's value)
  @base_faction 250
  @equal 1
  @not_equal 2
  @any_condition 0x01

  # What the conditions on a challenge read before it is unlocked, while it can be started, while it runs
  # and while it cools down: {unlocked, running, on cooldown}.
  @locked {false, false, false}
  @idle {true, false, false}
  @running {true, true, false}
  @cooling {true, false, true}

  # Challenge 415's client objective text requires reaching the Canopy Tree base without falling damage.
  @careful_descent 415
  # Bull's-Eye!: a landing gives one medal at most (55 of 50 stays bronze until the next; recordings, designed-values.md).
  @bulls_eye 621
  # "IMBUEMENT: An Urnest Request" (quest 9306)
  @urnest_request 1054
  @careful_descent_objective 250_553
  # Challenges whose game a map script plays and counts, begun at a unit that gives them once its quest is done:
  # "Dancing with Data" (536) at the Datapad Interface of "Data Mining" (`BezgelorWorld.Scripts.DataMining`).
  @played_by_script [536]

  # "Don't Drink the Juice" in Exo-Lab Z42 (1039) and Y23 (1051): the drink starts it ("Drink the Untested
  # Concoction to restart the challenge.", text 506279; `BezgelorWorld.Scripts.UntestedConcoction`).
  @juice [1039, 1051]
  @cannonball 1032

  # Incorruptible counts its illusions one by one. They come one at a time and are all the same creature, of the
  # weakest difficulty (XpMultiplier 0.2): over the usual scale its goals of 5, 10 and 15 would be 13, 26 and 39
  # kills. Our choice, no recording shows its counter (docs/design/designed-values.md).
  @one_a_kill [657]

  # Ability challenges that count the units of their reward pane a cast hits, one each, and not the
  # cast (`counts_hits?/2`). Snow's Fall: Snowball Fight 286 ("Hit Lopp children with snowballs"): in
  # a retail recording each of twenty throws added one or two, some in two steps half a second apart
  # (docs/design/designed-values.md). No other is measured, and they count each cast.
  @counted_by_hit [286]

  # `inside`: the challenges whose start place the player stood in at the last check, by position
  # alone (`arrived/3` starts a challenge on the way in, not while the player stays). nil until the
  # first check: where the player is then is where the player logged in or entered the zone.
  # `walked_in`: the start places walked into at the last check outside the challenge's area, tried
  # once more at the next check (the zone change that comes with a move can be seen a check later).
  defstruct records: %{}, active: %{}, shares: %{}, inside: nil, walked_in: MapSet.new()

  @type t :: %__MODULE__{}

  @doc "Designed times: `%{duration_ms, cooldown_ms, area_fail_ms}` (`duration_ms`: the default, see `duration_ms/1`)."
  def times,
    do: %{duration_ms: @duration_ms, cooldown_ms: @cooldown_ms, area_fail_ms: @area_fail_ms}

  @durations_file "designed_challenge_durations.json"
  @levels_file "designed_challenge_levels.json"
  @medal_factions_file "designed_medal_factions.json"
  @dominion 166
  @exile 167

  @doc """
  How long challenge `id` runs, in ms. The client tables do not say: the retail server sent it
  (ServerChallengeUpdate TimeTotalActive). A challenge whose time a retail source shows has it in
  `apps/bezgelor_data/priv/data/designed_challenge_durations.json` (Record Time, 315: 4 minutes,
  from a recording); any other runs #{div(@duration_ms, 60_000)} minutes, the time NexusForever's
  captures saw most often.
  """
  @spec duration_ms(non_neg_integer()) :: pos_integer()
  def duration_ms(id), do: Map.get(durations(), id, @duration_ms)

  defp durations do
    case :persistent_term.get({__MODULE__, :durations}, nil) do
      nil ->
        durations = load_durations()
        :persistent_term.put({__MODULE__, :durations}, durations)
        durations

      durations ->
        durations
    end
  end

  defp load_durations do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @durations_file)

    with {:ok, body} <- File.read(path),
         {:ok, %{"challenges" => rows}} when is_list(rows) <- Jason.decode(body) do
      for %{"id" => id, "duration_ms" => ms} <- rows,
          is_integer(id) and is_integer(ms) and ms > 0,
          into: %{},
          do: {id, ms}
    else
      _ -> %{}
    end
  end

  @doc """
  The level challenge `id`'s medals are paid by (`PublicEvent.Rewards.medal_amounts/3`), from
  `apps/bezgelor_data/priv/data/designed_challenge_levels.json`; nil for one that is paid by the player's level.
  """
  @spec level(non_neg_integer()) :: pos_integer() | nil
  def level(id), do: Map.get(levels(), id)

  defp levels do
    with nil <- :persistent_term.get({__MODULE__, :levels}, nil) do
      levels = load_levels()
      :persistent_term.put({__MODULE__, :levels}, levels)
      levels
    end
  end

  defp load_levels do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @levels_file)

    with {:ok, body} <- File.read(path),
         {:ok, %{"challenges" => rows}} when is_list(rows) <- Jason.decode(body) do
      for %{"id" => id, "level" => level} <- rows, is_integer(id) and is_integer(level) and level > 0, into: %{}, do: {id, level}
    else
      _ -> %{}
    end
  end

  @doc """
  The faction the reputation of a medal won in zone `zone_id` counts with for a player of `player_faction` (166 or 167):
  that of the zone in `apps/bezgelor_data/priv/data/designed_medal_factions.json`, else of the nearest zone above it
  that is listed; nil where none is listed for the player's side (the starting zones, the capitals,
  Murkmire, housing and the PvP maps among them).
  """
  @spec medal_faction(non_neg_integer() | nil, non_neg_integer() | nil) :: pos_integer() | nil
  def medal_faction(zone_id, player_faction), do: medal_faction(medal_factions(), zone_id, player_faction, 12)

  defp medal_faction(factions, zone_id, player_faction, depth) when is_integer(zone_id) and zone_id > 0 and depth > 0 do
    with nil <- factions[{zone_id, player_faction}],
         {:ok, zone} <- Store.get(:zones, zone_id) do
      medal_faction(factions, Map.get(zone, :parent_zone_id), player_faction, depth - 1)
    else
      :error -> nil
      faction -> faction
    end
  end

  defp medal_faction(_factions, _zone_id, _player_faction, _depth), do: nil

  defp medal_factions do
    with nil <- :persistent_term.get({__MODULE__, :medal_factions}, nil) do
      factions = load_medal_factions()
      :persistent_term.put({__MODULE__, :medal_factions}, factions)
      factions
    end
  end

  defp load_medal_factions do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @medal_factions_file)

    with {:ok, body} <- File.read(path),
         {:ok, %{"factions" => rows}} when is_list(rows) <- Jason.decode(body) do
      for %{"zone_id" => zone, "side" => side, "faction_id" => faction} <- rows, into: %{} do
        {{zone, if(side == "exile", do: @exile, else: @dominion)}, faction}
      end
    else
      _ -> %{}
    end
  end

  @doc """
  The XpMultiplier that is one of Combat challenge `id`'s count. In retail recordings it differs from
  challenge to challenge, and no client table was found that gives it: those that a recording shows are
  in `apps/bezgelor_data/priv/data/designed_challenge_kill_scales.json`; any other has #{@weight_per_count}.
  """
  @spec weight_per_count(non_neg_integer()) :: float()
  def weight_per_count(id), do: Map.get(kill_scale(id), :weight, @weight_per_count)

  # `goals`: the medals' goals a recording shows where the client's table has 0 for each. `by`: the weight of a
  # kill its readings follow, `:kill_weight` (XpMultiplier) or `:cluster_weight` (`step/4`).
  defp kill_scale(id), do: Map.get(kill_scales(), id, %{goals: nil, by: :kill_weight})

  defp kill_scales do
    case :persistent_term.get({__MODULE__, :kill_scales}, nil) do
      nil ->
        scales = load_kill_scales()
        :persistent_term.put({__MODULE__, :kill_scales}, scales)
        scales

      scales ->
        scales
    end
  end

  defp load_kill_scales do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @kill_scales_file)

    with {:ok, body} <- File.read(path),
         {:ok, %{"challenges" => rows}} when is_list(rows) <- Jason.decode(body) do
      for %{"id" => id, "weight_per_count" => w} = row <- rows,
          is_integer(id) and is_number(w) and w > 0,
          into: %{},
          do: {id, %{weight: w / 1, goals: row["goals"], by: scale_weight(row["weights"])}}
    else
      _ -> %{}
    end
  end

  defp scale_weight("cluster"), do: :cluster_weight
  defp scale_weight(_), do: :kill_weight

  # -- table ------------------------------------------------------------------------------

  @doc "A challenge's table data (nil when the client has none)."
  def info(id) do
    key = {__MODULE__, :info, id}

    case :persistent_term.get(key, :none) do
      :none ->
        info = build_info(id)
        if info, do: :persistent_term.put(key, info)
        info

      info ->
        info
    end
  end

  defp build_info(id) do
    case Store.get_challenge(id) do
      {:ok, row} ->
        c = if race?(row), do: Map.put(row, :target, 0), else: row
        tiers = tier_counts(c)

        # (Where the client's table has 0 for each, the goals a recording shows.)
        tiers = if Enum.all?(tiers, &(&1 == 0)), do: kill_scale(id).goals || tiers, else: tiers

        %{
          id: id,
          type: c.challengeTypeEnum,
          target: c.target,
          flags: c.challengeFlags,
          zone_id: c.worldZoneId,
          restriction_zone: c.worldZoneIdRestriction,
          start_location: c.worldLocation2IdStartLocation,
          indicator: c.worldLocation2IdIndicator,
          completion_limit: c.completionCount,
          tiers: tiers,
          reward_track: c.rewardTrackId,
          reward_pane: c.targetGroupIdRewardPane,
          name_text_id: c.localizedTextIdName,
          # The housing plug it belongs to: its area is that plug's plot (`in_area?/2`).
          plug: PlugChallenges.plug(id),
          # A target that is a Spell4 is counted by its cast (`{:cast, t}`); its pane is not then also counted.
          spell_target: c.target > 0 and Store.get(:spells, c.target) != :error,
          time_tiered: (c.challengeFlags &&& @flag_time_tiered) != 0,
          touch: touched_units(c),
          collect:
            if(c.challengeTypeEnum == @type_collect and c.targetGroupIdRewardPane in [0, nil],
              do: collect_creatures(c.target),
              else: []
            ),
          casts: general_casts(c),
          labelled: labelled_units(c, tiers),
          pressed_pane: pressed_pane?(c),
          stops: race_stops(c)
        }

      :error ->
        nil
    end
  end

  # A race to a place whose row also names a list of creatures. "Windy Climb" (1085, "Make it to the hut
  # overlooking Skywind Ruins before time runs out") carries the target of the challenge before it (1084, 1027;
  # as a group that is one creature the client does not have), "Windrunner" (166, "Race to the top of Kel
  # Vishal") three Crimson Spiderbots. Both are timed, start at one marker, end at another and have no reward
  # pane, and neither text names a creature, so arrival is what counts and the list is not read. The other timed
  # races name no target; those that name something else than creatures (Splashin' Dash 477, Back to Basic 956) or
  # have a pane (1136) are not meant here (docs/design/designed-values.md, Challenges).
  defp race?(c) do
    c.challengeTypeEnum == @type_general and
      (c.challengeFlags &&& (@flag_time_tiered ||| @flag_start_place)) ==
        (@flag_time_tiered ||| @flag_start_place) and
      c.worldLocation2IdStartLocation > 0 and c.worldLocation2IdIndicator > 0 and
      c.targetGroupIdRewardPane in [0, nil] and c.target > 0 and creature_group?(c.target)
  end

  defp tier_counts(c) do
    for t <- [c.challengeTierId00, c.challengeTierId01, c.challengeTierId02], t > 0 do
      case Store.get_challenge_tier(t) do
        {:ok, %{count: n}} -> n
        _ -> 0
      end
    end
  end

  @doc "Read the kill scales and build the creature indexes below now (each reads a client table whole), not in the first zone that asks."
  @spec warm() :: :ok
  def warm do
    PlugChallenges.warm()
    durations()
    levels()
    medal_factions()
    collect_creatures(0)
    touch_creatures(0)
    starters(0)
    passed_creatures(0)
    starters(0)
    labelled_creatures(0)
    offered_creatures(0)
    area_index()
    creature_groups(0)
    activate_index()
    givers()
    pane_names_units?(0)
    kill_scales()
    :ok
  end

  # The places a timed race calls at: the Platform units labelled with the challenge (Creature2 description
  # "Ch477", EntityType 11), where they stand in the world of its start. For a race that names a spell as its
  # target and no reward pane. Splashin' Dash (477, "Run from geyser to geyser as they erupt") is the only one:
  # its spell, 31722, is the plain activation of many units, and its twenty Water Geysers (52251) cannot be
  # used, only run to. The other races with labelled platforms (923, 979) have no target and end at a marker.
  @entity_platform 11

  defp race_stops(%{challengeTypeEnum: @type_general, challengeFlags: flags, target: t} = c)
       when (flags &&& (@flag_time_tiered ||| @flag_start_place)) ==
              (@flag_time_tiered ||| @flag_start_place) and t > 0 do
    with true <- c.targetGroupIdRewardPane in [0, nil],
         {:ok, _spell} <- Store.get(:spells, t),
         {:ok, %{worldId: world}} <-
           BezgelorData.get_world_location(c.worldLocation2IdStartLocation) do
      platforms =
        Enum.filter(Store.get_object_spawns(world), &(&1.entity_type == @entity_platform))

      ours =
        for creature <- platforms |> Enum.map(& &1.creature_id) |> Enum.uniq(),
            labelled_with?(creature, c.id),
            into: MapSet.new(),
            do: creature

      for %{creature_id: creature, position: [x, y, z]} <- platforms,
          MapSet.member?(ours, creature),
          do: {x, y, z}
    else
      _ -> []
    end
  end

  defp race_stops(_c), do: []

  defp labelled_with?(creature_id, id) do
    with {:ok, creature} <- Store.get_creature_full(creature_id),
         [_, challenge] <-
           Regex.run(~r/\b(?:CH|Challenge) ?(\d+)\b/i, Map.get(creature, :description) || "") do
      String.to_integer(challenge) == id
    else
      _ -> false
    end
  end

  # A General challenge's Spell4 target that is one of a unit's activate spells, among others the client
  # chooses by their prerequisites: the Wiggleroot Radish (33717) of "Everything's Coming Up Radishes"
  # (521, target 37176 "Radish Pull - lvl 1") offers lvl 2 (38433) and lvl 3 (38434) once Gardener's Grip
  # (38432) stacks (prerequisites 12970, 12972), so no pull after the first was 37176 (issue #982). The
  # other activate spells of the units that have the target count too, those no other unit uses.
  defp general_casts(%{challengeTypeEnum: @type_general, target: t})
       when is_integer(t) and t > 0 do
    index = activate_index()
    holders = Map.get(index, t, MapSet.new())

    for c <- holders,
        s <- activate_spells(c),
        s != t,
        MapSet.subset?(Map.get(index, s, MapSet.new()), holders),
        uniq: true,
        do: s
  end

  defp general_casts(_c), do: []

  # A General challenge whose Spell4 target no unit offers, while each unit of its reward pane has an activate
  # spell of its own: "Roan Tipping" (138) targets 28252 "Tip Roan - Activate", which nothing casts, and its
  # Sleeping Longhorn (19937) is pressed with the generic Activate (1817). The use of a pane unit is then what
  # counts, not the spell. 138 is the only such row; the panes of the other General challenges whose target is
  # the number of a spell hold units with nothing to press.
  defp pressed_pane?(%{
         challengeTypeEnum: @type_general,
         target: t,
         targetGroupIdRewardPane: pane
       })
       when is_integer(t) and t > 0 and is_integer(pane) and pane > 0 do
    units = BezgelorData.Paths.target_group_creatures(pane)

    units != [] and Store.get(:spells, t) != :error and
      not Map.has_key?(activate_index(), t) and Enum.all?(units, &(activate_spells(&1) != []))
  end

  defp pressed_pane?(_c), do: false

  # Spell4 id -> the Creature2 ids that have it as an activate spell (`spell4IdActivate00-03`).
  defp activate_index do
    case :persistent_term.get({__MODULE__, :activate_index}, nil) do
      nil ->
        rows = Store.list(:creatures_full)

        index =
          Enum.reduce(rows, %{}, fn row, acc ->
            Enum.reduce(activate_spells(row), acc, fn s, acc ->
              Map.update(acc, s, MapSet.new([row_id(row)]), &MapSet.put(&1, row_id(row)))
            end)
          end)

        # Static data not loaded yet (a test without the Store): don't cache.
        if rows != [], do: :persistent_term.put({__MODULE__, :activate_index}, index)
        index

      index ->
        index
    end
  end

  defp activate_spells(%{} = row),
    do: for(i <- 0..3, s = Map.get(row, :"spell4IdActivate0#{i}") || 0, s > 0, do: s)

  defp activate_spells(creature_id) when is_integer(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, row} -> activate_spells(row)
      _ -> []
    end
  end

  defp row_id(row), do: Map.get(row, :ID) || Map.get(row, :id)

  @doc """
  The collectable of a Collect challenge with no reward pane, by the virtual item it collects
  (`target`): the one Creature2 of creation type 8 (a challenge object, used) whose name is the
  virtual item's name, else none. "Grim Cargo" (1047) collects virtual item 970 "Grimvoid Shipping
  Manifest", the name of Creature2 54220 alone (reports 1021, 1466, 1697, 1745); Scrap Yard (80)
  and Roan Skulls (576) likewise. A name shared by several collectables (996 "Eldan Artifact")
  takes none. Designed (the tables give no source for the item). The virtual item of a quest step whose units
  `ObjectiveRules.named_units/1` lists takes those: "What's that doing here?" (1027) collects the item 951 of "Incongruous
  Implications" (9276), and the four objects have "c1027" in their Creature2 description.
  """
  @spec collect_creatures(non_neg_integer()) :: [non_neg_integer()]
  def collect_creatures(virtual_item_id) do
    case BezgelorWorld.Quest.ObjectiveRules.named_units(virtual_item_id) do
      [] -> collectable_named(virtual_item_id)
      units -> units
    end
  end

  defp collectable_named(virtual_item_id) do
    index =
      case :persistent_term.get({__MODULE__, :collect_names}, nil) do
        nil ->
          index = build_collect_index()
          if map_size(index) > 0, do: :persistent_term.put({__MODULE__, :collect_names}, index)
          index

        index ->
          index
      end

    with {:ok, virtual} <- Store.get(:virtual_items, virtual_item_id),
         name when is_binary(name) <- plain_name(Map.get(virtual, :localizedTextIdName)),
         [creature_id] <- Map.get(index, name, []) do
      [creature_id]
    else
      _ -> []
    end
  end

  # Creation type 8 (CollectableUnit) Creature2 ids by plain name.
  defp build_collect_index do
    for c <- Store.list(:creatures_full),
        Map.get(c, :CreationTypeEnum) == 8,
        name = plain_name(Map.get(c, :localizedTextIdName)),
        is_binary(name) and name != "",
        reduce: %{} do
      acc -> Map.update(acc, name, [c[:ID]], &[c[:ID] | &1])
    end
  end

  # A text without its plural markup ("Oxian Oil{p:Oxian Oil}"), as quest objectives match names.
  defp plain_name(text_id) when is_integer(text_id) and text_id > 0 do
    case Store.get(:texts, text_id) do
      {:ok, text} when is_binary(text) ->
        text |> String.replace(~r/\{p:[^}]*\}/, "") |> String.trim()

      _ ->
        nil
    end
  end

  defp plain_name(_text_id), do: nil

  @doc """
  The challenge NPCs of challenge `id`: the Creature2 rows the designers labelled with it, a
  description that opens with `CH<id>` and says "Challenge NPC" ("CH410 - Everstar Butterfly -
  Everstar Grove - Challenge NPC", the flitterflies of Flitterfly Chaser). A General challenge with
  no target and such NPCs counts their touches (`{:touch, creature_id}`) instead of reaching its
  indicator: Flitterfly Chaser's tier is 6 (ChallengeTier 929) and its achievement, 3505 "Flitter
  Flyin'", asks for six catches. Of the General challenges with no target, only 410 has
  such a label; the other `CH<id>` units are auras, beacons or quest targets (derived from the
  client tables).
  """
  @spec touch_creatures(non_neg_integer()) :: [non_neg_integer()]
  def touch_creatures(id) do
    index =
      case :persistent_term.get({__MODULE__, :touch}, nil) do
        nil ->
          index = build_touch_index()
          if map_size(index) > 0, do: :persistent_term.put({__MODULE__, :touch}, index)
          index

        index ->
          index
      end

    Map.get(index, id, [])
  end

  defp build_touch_index do
    for c <- Store.list(:creatures_full),
        description = Map.get(c, :description) || "",
        String.contains?(String.downcase(description), "challenge npc"),
        [_, ch] <- [Regex.run(~r/\A\s*CH ?(\d+)\b/, description)],
        reduce: %{} do
      acc -> Map.update(acc, String.to_integer(ch), [c[:ID]], &[c[:ID] | &1])
    end
    |> Map.new(fn {k, v} -> {k, Enum.sort(v)} end)
  end

  defp touched_units(%{challengeTypeEnum: @type_general, target: 0} = c),
    do: Enum.uniq(touch_creatures(c.id) ++ passed_creatures(c.id))

  defp touched_units(%{challengeTypeEnum: @type_general} = c), do: passed_creatures(c.id)
  defp touched_units(_c), do: []

  @doc """
  The units challenge `id` counts by a player passing through them ("Swim through Larallen lake currents",
  "jump into the updraft to collect floating embers"): the units that name it (a Creature2 description with
  "CHnnn" or "Challenge nnn") or that its target group lists, whose own name is in the challenge's progress text
  and which have no activate spell. Only for a General challenge that counts (a first tier above 1, not
  time-tiered) and has no reward pane, whose units are used or killed.

  Five challenges have such units: 494 (Larallen Lake Current 32094), 488 (Floating Embers 32051), 496 (Flow
  Energy Crystal 32188), 832 (Gloomthorn Egg 43413) and 845 (Gloomthorn Flowers 43443); the world has only the
  first three. Their touch is reported by `BezgelorWorld.Scripts.ChallengePassThrough`. The rule is derived from the
  client tables, which name the units but not how they count (docs/design/designed-values.md, Challenges).
  """
  @spec passed_creatures(non_neg_integer()) :: [non_neg_integer()]
  def passed_creatures(id) do
    index =
      case :persistent_term.get({__MODULE__, :passed}, nil) do
        nil ->
          index = build_passed_index()
          if map_size(index) > 0, do: :persistent_term.put({__MODULE__, :passed}, index)
          index

        index ->
          index
      end

    Map.get(index, id, [])
  end

  defp build_passed_index do
    groups = Map.new(Store.list(:target_groups), &{&1.id, &1})
    challenges = Store.list(:challenges) |> Enum.filter(&counts_units?/1) |> Map.new(&{&1.id, &1})

    named =
      for {id, c} <- challenges,
          cid <- group_members(c.target, groups, MapSet.new()),
          reduce: %{} do
        acc -> Map.update(acc, cid, [id], &[id | &1])
      end

    for c <- Store.list(:creatures_full),
        id <- Enum.uniq(labels(c) ++ Map.get(named, row_id(c), [])),
        challenge = challenges[id],
        activate_spells(c) == [],
        names?(challenge, c),
        reduce: %{} do
      acc -> Map.update(acc, id, [row_id(c)], &Enum.sort([row_id(c) | &1]))
    end
  end

  defp counts_units?(c) do
    c.challengeTypeEnum == @type_general and (c.challengeFlags &&& @flag_time_tiered) == 0 and
      c.targetGroupIdRewardPane in [0, nil] and
      match?({:ok, %{count: count}} when count > 1, Store.get_challenge_tier(c.challengeTierId00))
  end

  defp labels(c) do
    ~r/\b(?:CH|Challenge) ?(\d+)\b/i
    |> Regex.scan(Map.get(c, :description) || "", capture: :all_but_first)
    |> Enum.map(fn [n] -> String.to_integer(n) end)
  end

  defp names?(challenge, c) do
    with name when is_binary(name) and name != "" <- plain_name(Map.get(c, :localizedTextIdName)),
         text when is_binary(text) <- plain_name(challenge.localizedTextIdProgress) do
      String.contains?(String.downcase(text), String.downcase(name))
    else
      _ -> false
    end
  end

  @doc """
  The units of the world that start challenge `id` when a player uses them. The client says which do: it
  offers a unit for use by its Creature2 conditions (`prerequisiteIdAnimState`, WildStar64.exe `0x14046c4d0`
  and `0x140479560`, and `prerequisiteIdActivateSpell00`, `0x14046c580`), and a starter's ask that its
  challenge is not unlocked yet, not running or not on cooldown: the Supply Crate (18389) of Supply Run (47),
  Drill Sergeant Corvia (56446) for Back to Basic (956), the Collegium Creature Catcher (40682) for Experiment
  Escapees (703), Priest Cathus Vollos (31432) for Hear Ye, Hear Ye (457). So: a unit with an activate spell,
  offered while the challenge is locked, not while it is on cooldown, and while it runs only if it is also
  offered before (Sommelier Imbiron, 40533). A unit that is offered while it runs and not before is one the
  challenge counts.

  Only a challenge with flag 0x04 (any other starts on its first counted event), not one of a housing plug
  (its script starts it, `BezgelorWorld.Scripts.Housing`), not a unit the challenge counts, not a challenge
  whose rows do not say what counts (`goal_unknown?/1`), and only units the world's spawns have: where a row
  has none (979's Dominion Pathfinder 67572), nothing could start the challenge but walking in.

  With `faction` (166 or 167) only those the client offers to it: a Rocket Launcher (21162) is the Exiles' (a
  condition of type 250), so for a Dominion player Exploding Icetails (182) starts at its start place.
  """
  @spec starters(non_neg_integer(), non_neg_integer() | nil) :: [non_neg_integer()]
  def starters(id, faction \\ nil) do
    index = starter_index()

    for creature <- Map.get(index.starters, id, []),
        faction == nil or Map.get(index.sides, creature, faction) == faction,
        do: creature
  end

  @doc "The challenges (ids, ascending) that using a unit of `creature_id` starts (`starters/1`)."
  @spec started_by(non_neg_integer()) :: [non_neg_integer()]
  def started_by(creature_id), do: Map.get(starter_index().challenges, creature_id, [])

  # The challenges whose unit has a script that starts them (`start_scripted/4`), and the unit: the Hololopp of
  # Holo-Visions (`Scripts.HoloVisions`) and the antennas of Eldan Echoes (`Scripts.EldanEchoes`). `starters/1`
  # leaves both out: one has no flag 0x04, and the antennas are also offered while their challenge runs.
  @started_by_script_of %{991 => 50_595, 1091 => 59_687}

  @doc """
  Does challenge `id` stay locked until its starter is used? The client offers some starters only while the
  challenge is not unlocked (the Creature Catcher, Priest Cathus Vollos, the Hololopp), so entering the area must
  not unlock it: the unit would be there and could not be used.
  """
  @spec unlocked_by_starter?(non_neg_integer()) :: boolean()
  def unlocked_by_starter?(id), do: MapSet.member?(starter_index().unlock, id)

  defp starter_index do
    case :persistent_term.get({__MODULE__, :starters}, nil) do
      nil ->
        index = build_starter_index()

        if map_size(index.starters) > 0,
          do: :persistent_term.put({__MODULE__, :starters}, index)

        index

      index ->
        index
    end
  end

  defp build_starter_index do
    pairs =
      for c <- Store.list(:creatures_full),
          (c[:spell4IdActivate00] || 0) > 0,
          id <- conditioned(c),
          offered?(c, id, @locked) and not offered?(c, id, @cooling),
          not offered?(c, id, @running) or offered?(c, id, @idle),
          starts?(id, c[:ID]),
          do: {id, c[:ID]}

    # (No client tables, no pairs: the spawns are not read for them.)
    placed = if pairs == [], do: MapSet.new(), else: placed_units()

    pairs =
      pairs
      |> Enum.filter(fn {_, creature} -> MapSet.member?(placed, creature) end)
      |> Enum.sort()

    starters = Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1))

    scripted =
      if pairs == [], do: %{}, else: Map.new(@started_by_script_of, fn {id, c} -> {id, [c]} end)

    %{
      starters: starters,
      challenges: Enum.group_by(pairs, &elem(&1, 1), &elem(&1, 0)),
      # The starters the client offers to one faction only.
      sides:
        for(
          {_, creature} <- pairs,
          side = side(creature),
          uniq: true,
          into: %{},
          do: {creature, side}
        ),
      # Every starter of it is offered only before it is unlocked.
      unlock:
        for(
          {id, creatures} <- Map.merge(scripted, starters),
          not Enum.any?(creatures, &offered_idle?(&1, id)),
          into: MapSet.new(),
          do: id
        )
    }
  end

  # The faction the client offers the creature to, nil for both.
  defp side(creature_id) do
    {:ok, creature} = Store.get_creature_full(creature_id)

    Enum.find_value(gates(creature), fn
      {@base_faction, @equal, faction} -> faction
      _ -> nil
    end)
  end

  # The challenges a creature's gates read.
  defp conditioned(creature) do
    for {type, _, id} <- gates(creature),
        type in [@challenge_running, @challenge_unlocked, @challenge_on_cooldown],
        uniq: true,
        do: id
  end

  # Does the client offer the creature for use with challenge `id` in that state?
  defp offered?(creature, id, at) do
    holds(creature[:prerequisiteIdActivateSpell00] || 0, id, at, 4) != false and
      holds(creature[:prerequisiteIdAnimState] || 0, id, at, 4) != false
  end

  defp offered_idle?(creature_id, id) do
    {:ok, creature} = Store.get_creature_full(creature_id)
    offered?(creature, id, @idle)
  end

  # Does the prerequisite hold for challenge `id` in that state? nil when it does not read the challenge; its
  # other conditions (a level, a quest) are left out.
  defp holds(prerequisite, id, at, depth) when prerequisite > 0 and depth > 0 do
    case Store.get_prerequisite(prerequisite) do
      {:ok, row} ->
        read = for i <- 0..2, held = condition_holds(row, i, id, at, depth), do: held == :yes

        cond do
          read == [] -> nil
          ((row[:flags] || 0) &&& @any_condition) != 0 -> Enum.any?(read)
          true -> Enum.all?(read)
        end

      :error ->
        nil
    end
  end

  defp holds(_prerequisite, _id, _at, _depth), do: nil

  # :yes or :no, nil for a condition that does not read the challenge.
  defp condition_holds(row, i, id, {unlocked, running, cooling} = at, depth) do
    object = row[:"objectId#{i}"] || 0

    value =
      case row[:"prerequisiteTypeId#{i}"] || 0 do
        @prerequisite -> holds(object, id, at, depth - 1)
        @challenge_running when object == id -> running
        @challenge_unlocked when object == id -> unlocked
        @challenge_on_cooldown when object == id -> cooling
        _ -> nil
      end

    case {value, row[:"prerequisiteComparisonId#{i}"]} do
      {nil, _} -> nil
      {value, @equal} -> if value, do: :yes, else: :no
      {value, @not_equal} -> if value, do: :no, else: :yes
      _ -> nil
    end
  end

  defp starts?(id, creature_id) do
    case Store.get_challenge(id) do
      {:ok, c} ->
        info = info(id)

        # (The cup of the juice asks first, and its script starts the challenge: `Scripts.UntestedConcoction`.)
        # So do the cannons of Cannonball, which count one with it (`Scripts.Cannonball`).
        (info.flags &&& @flag_start_place) != 0 and id not in @juice and id != @cannonball and
          not PlugChallenges.housing?(c) and
          not retired_row?(c) and not without_reward_track?(c) and not goal_unknown?(info) and
          not counts?(info, {:activate, creature_id, creature_groups(creature_id)})

      :error ->
        false
    end
  end

  # A General challenge whose rows name an indicator location and no unit, and that asks for a number of things
  # (Shipside Delivery 958: 3, 5 and 6 goods) or has no other place to start (Diagnostic Tests 1078): what it
  # counts is not known, so its unit does not start it.
  defp goal_unknown?(%{type: @type_general, target: 0, touch: []} = info) do
    counted? = not info.time_tiered and match?([n | _] when n > 1, info.tiers)

    not pane_counts?(info) and
      (counted? or info.start_location in [0, info.indicator])
  end

  defp goal_unknown?(_info), do: false

  # The conditions of a creature's gates, what it asks for to be offered (`conditions/2`).
  defp gates(creature) do
    Enum.flat_map(
      [:prerequisiteIdAnimState, :prerequisiteIdActivateSpell00],
      &conditions(creature[&1] || 0, 4)
    )
  end

  # `{type, comparison, object}` of a prerequisite's conditions and of those it nests (of a faction's, its value).
  defp conditions(id, depth) when is_integer(id) and id > 0 and depth > 0 do
    case Store.get_prerequisite(id) do
      {:ok, row} ->
        Enum.flat_map(0..2, fn i ->
          object = row[:"objectId#{i}"] || 0

          case row[:"prerequisiteTypeId#{i}"] || 0 do
            0 ->
              []

            @prerequisite ->
              conditions(object, depth - 1)

            @base_faction = type ->
              [{type, row[:"prerequisiteComparisonId#{i}"], row[:"value#{i}"]}]

            type ->
              [{type, row[:"prerequisiteComparisonId#{i}"], object}]
          end
        end)

      :error ->
        []
    end
  end

  defp conditions(_id, _depth), do: []

  # Chasing Fireflies (493), "Collect Fireflies near Celestial Falls", count 6: its row names nothing to count (target
  # 0, no reward pane) and its unit, the Fireflies 30974, carries the label of the quest of the same place (Q6680), not
  # the challenge's. In recordings the first swarm jumped through starts it at 1/6
  # (docs/design/designed-values.md, Challenges). A swarm is used by moving through it (`Zone.SpeedPads`).
  @designed_units %{493 => [30_974]}

  # The units a General challenge counts by their label (`labelled_creatures/1`) or by our choice
  # (`@designed_units`), or with neither by the client's offer of them (`offered_creatures/1`): only when nothing else
  # in its row says what counts. Not one without a count to reach (`counted_goal?/2`), nor one with a reward pane, a
  # target that is a list of creatures or one that is a unit's activate spell (Radish Pull 521).
  defp labelled_units(c, tiers),
    do: if(names_nothing?(c, tiers), do: counted_creatures(c.id), else: [])

  defp names_nothing?(%{challengeTypeEnum: @type_general, target: target} = c, tiers) do
    counted_goal?(c, tiers) and c.targetGroupIdRewardPane in [0, nil] and
      not (target > 0 and Map.has_key?(activate_index(), target)) and
      not creature_group?(target)
  end

  defp names_nothing?(_c, _tiers), do: false

  defp counted_creatures(id) do
    case labelled_creatures(id) ++ Map.get(@designed_units, id, []) do
      [] -> offered_creatures(id)
      units -> units
    end
  end

  # Has the challenge a number of units to count to: its first tier, unless its tiers are times, or a
  # designed one (`@designed_goals`).
  defp counted_goal?(%{id: id}, _tiers) when is_map_key(@designed_goals, id), do: true

  defp counted_goal?(c, [goal | _]) when goal > 0,
    do: (c.challengeFlags &&& @flag_time_tiered) == 0

  defp counted_goal?(_c, _tiers), do: false

  defp creature_group?(id) do
    match?({:ok, %{type: type}} when type in [1, 9, 10, 11], Store.get(:target_groups, id))
  end

  # Labelled with a challenge, but what it asks the player to leave alone: the two "Bad Vegetable" of
  # Green Thumb (185, "Collect healthy vegetables"), whose activate spell 39920 also poisons, and the
  # plagued radish and carrot of Veggie Delight (294, "Gather good Veggies"; its spell 31167 is "Slow Plague").
  @not_counted [21_186, 21_188, 25_447, 25_448]

  # Spell4Effects type DespawnUnit: the use takes the unit away.
  @effect_despawn_unit 0x61

  # Prerequisite types: a challenge is active; other prerequisites hold.
  @prerequisite_challenge_active 69
  @prerequisite_challenge_unlocked 74
  @prerequisite_challenge_on_cooldown 125
  @comparison_equal 1
  @comparison_not_equal 2
  @prerequisite_prerequisite 11

  @doc """
  The units that challenge `id`'s uses are counted by when only their label says so: the Creature2
  rows whose description names the challenge, by its number ("Dominion Bio-Mech Security - Challenge
  504 - ...", "stray flame - ch467 target", "Darkspur Speeder - C424") or by its name ("Eldan Relay -
  ... - Shifting Priorities"), with the units that have the same name and the same activate spell (the
  Fire Motes 45263 and 45271 of the two Hot Feet, 952 and 954: the world has only the first, in both
  halls). A label alone also names what starts a challenge (a beacon, a cabinet, a rider), so one of
  these must hold too:

    * the use takes the unit away (an activate spell with a DespawnUnit effect);
    * the challenge starts on its first counted event (no flag 0x04), and the client offers the unit for
      it (its `prerequisiteIdAnimState` reads "challenge is active") or the label calls it a target.

  It is the rule for thirteen General challenges: 185, 236, 294, 424, 437, 467, 490, 504, 505, 603, 710,
  952 and 954 (docs/design/designed-values.md, Challenges).
  """
  @spec labelled_creatures(non_neg_integer()) :: [non_neg_integer()]
  def labelled_creatures(id) do
    index =
      case :persistent_term.get({__MODULE__, :labelled}, nil) do
        nil ->
          index = build_labelled_index()
          if map_size(index) > 0, do: :persistent_term.put({__MODULE__, :labelled}, index)
          index

        index ->
          index
      end

    Map.get(index, id, [])
  end

  defp build_labelled_index do
    rows = for c <- Store.list(:creatures_full), row_id(c) not in @not_counted, do: c
    names = challenge_names()

    labelled =
      for c <- rows,
          activate_spells(c) != [],
          challenge <- labels(Map.get(c, :description) || "", names),
          counted_unit?(c, challenge),
          do: {challenge, unit_look(c)}

    looks = MapSet.new(labelled, &elem(&1, 1))

    units =
      for c <- rows, look = unit_look(c), MapSet.member?(looks, look), reduce: %{} do
        acc -> Map.update(acc, look, [row_id(c)], &[row_id(c) | &1])
      end

    labelled
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, looks} ->
      {id, looks |> Enum.flat_map(&units[&1]) |> Enum.uniq() |> Enum.sort()}
    end)
  end

  # The challenges a description names: the first number, and any General challenge's name as one part of it.
  defp labels(description, names) do
    numbered =
      case Regex.run(~r/\b(?:CH|C|Challenge) ?(\d+)\b/i, description) do
        [_, id] -> [String.to_integer(id)]
        nil -> []
      end

    named =
      for part <- String.split(description, " - "),
          id <- Map.get(names, String.trim(part), []),
          do: id

    Enum.uniq(numbered ++ named)
  end

  defp challenge_names do
    for c <- Store.list(:challenges),
        c.challengeTypeEnum == @type_general,
        name = plain_name(c.localizedTextIdName),
        name not in [nil, ""],
        reduce: %{} do
      acc -> Map.update(acc, name, [c.id], &[c.id | &1])
    end
  end

  defp counted_unit?(c, challenge) do
    Enum.any?(activate_spells(c), &despawns?/1) or
      (not starts_at_place?(challenge) and
         (offered_for?(Map.get(c, :prerequisiteIdAnimState), challenge) or
            Regex.match?(~r/\btarget\b/i, Map.get(c, :description))))
  end

  # Does the challenge start at a place, before anything counts (flag 0x04)?
  defp starts_at_place?(challenge) do
    case Store.get_challenge(challenge) do
      {:ok, c} -> (c.challengeFlags &&& @flag_start_place) != 0
      _ -> true
    end
  end

  # Does the prerequisite, or one it asks for, read that `challenge` is active?
  defp offered_for?(prerequisite, challenge, depth \\ 0)

  defp offered_for?(id, challenge, depth) when is_integer(id) and id > 0 and depth < 8 do
    case Store.get_prerequisite(id) do
      {:ok, row} ->
        Enum.any?(0..2, fn i ->
          object = Map.get(row, :"objectId#{i}")

          case Map.get(row, :"prerequisiteTypeId#{i}") do
            @prerequisite_challenge_active -> object == challenge
            @prerequisite_prerequisite -> offered_for?(object, challenge, depth + 1)
            _ -> false
          end
        end)

      _ ->
        false
    end
  end

  defp offered_for?(_id, _challenge, _depth), do: false

  @doc """
  The units that challenge `id`'s uses are counted by when only the client's offer of them says so: Creature2
  rows with an activate spell whose `prerequisiteIdAnimState` offers them while the challenge runs (type 69,
  Equal) or until it is on cooldown (type 125, NotEqual), and does not take them away while it runs (type 69,
  NotEqual: those start it, `starters/1`). A unit that starts a challenge can be offered the same way (the
  arcade machine 52873 of Dan's Dancer Evolution!, the datapad 33347 of Dancing with Data), so the world must
  have as many of the unit as the last tier asks for: twelve Malgrave Hellroses (36571) for the twelve of Every
  Hellrose Has Its Thorn (585), twelve Alchemical Supplies (37391) for the eight of Seek and Destroy (620).

  Those two are the General challenges it decides. Six that their labels decide have the same units by this
  rule: 424, 437, 490, 504, 505 and 710. For Waterlogged (603) and Hot Feet (952) it finds one of the units their
  labels name; the labels decide those too (docs/design/designed-values.md, Challenges).
  """
  @spec offered_creatures(non_neg_integer()) :: [non_neg_integer()]
  def offered_creatures(id) do
    index =
      case :persistent_term.get({__MODULE__, :offered}, nil) do
        nil ->
          index = build_offered_index()
          if map_size(index) > 0, do: :persistent_term.put({__MODULE__, :offered}, index)
          index

        index ->
          index
      end

    Map.get(index, id, [])
  end

  defp build_offered_index do
    pairs =
      for c <- Store.list(:creatures_full),
          row_id(c) not in @not_counted,
          activate_spells(c) != [],
          id <- offered_while_running(c),
          do: {id, row_id(c)}

    placed = if pairs == [], do: %{}, else: Enum.frequencies(placed_ids())

    for {id, creature} <- Enum.sort(pairs, :desc),
        enough?(id, Map.get(placed, creature, 0)),
        reduce: %{} do
      index -> Map.update(index, id, [creature], &[creature | &1])
    end
  end

  defp offered_while_running(creature) do
    conditions = conditions(creature[:prerequisiteIdAnimState] || 0, 4)

    for {type, comparison, id} <- conditions,
        {type, comparison} in [
          {@prerequisite_challenge_active, @comparison_equal},
          {@prerequisite_challenge_on_cooldown, @comparison_not_equal}
        ],
        {@prerequisite_challenge_active, @comparison_not_equal, id} not in conditions,
        uniq: true,
        do: id
  end

  # Does the challenge's row name nothing to count, and has the world the units for its last tier?
  defp enough?(id, count) do
    with {:ok, c} <- Store.get_challenge(id) do
      tiers = tier_counts(c)
      names_nothing?(c, tiers) and count >= List.last(tiers, 1)
    else
      _ -> false
    end
  end

  defp unit_look(c), do: {plain_name(Map.get(c, :localizedTextIdName)), activate_spells(c)}

  defp despawns?(spell),
    do:
      spell
      |> Store.get_spell4_effects()
      |> Enum.any?(&(Map.get(&1, :effectType) == @effect_despawn_unit))

  @doc """
  Is challenge `id` a retired row: no name text and no progress text in the client's text table
  (66 rows, the strings are gone), which no area unlocks. A game master can still unlock one by id.
  """
  @spec retired?(non_neg_integer()) :: boolean()
  def retired?(id) do
    case Store.get_challenge(id) do
      {:ok, c} -> retired_row?(c)
      _ -> false
    end
  end

  defp retired_row?(c) do
    blank?(BezgelorData.Names.text(c.localizedTextIdName)) and
      blank?(BezgelorData.Names.text(c.localizedTextIdProgress))
  end

  defp blank?(text), do: text in [nil, ""]

  # The client's challenge log cannot show a challenge without a reward track: selecting it stores
  # `Challenge:GetRewardTrack()` as the log's track, and for a `rewardTrackId` that is no known track
  # (0) the binding (WildStar64.exe 0x1406858d0) pushes nothing and returns the challenge itself, so
  # `UpdateRewardTracker` (ChallengeLog.lua 542) calls `GetAllRewards` on a Challenge: a Lua error on
  # every redraw, and the log's reward tracker cannot be used (Imbuement: Eager Egg Hunt 1026).
  defp without_reward_track?(c) do
    id = c.rewardTrackId || 0
    id == 0 or Store.get(:reward_tracks, id) == :error
  end

  @doc """
  Challenge ids by area (`worldZoneIdRestriction`, else `worldZoneId`; `zones_entered/3` leaves out those a
  unit gives); not a
  retired row's, nor one without a reward track (`without_reward_track?/1`), nor one of the Housing
  zone (a plug's, unlocked on its plot: `plots_entered/3`).
  """
  def area_index do
    case :persistent_term.get({__MODULE__, :areas}, nil) do
      nil ->
        index =
          :challenges
          |> Store.list()
          # (A housing plug's challenge is unlocked on its plot, not in its zone: `plots_entered/3`.)
          |> Enum.reject(
            &(retired_row?(&1) or without_reward_track?(&1) or PlugChallenges.housing?(&1))
          )
          |> Enum.group_by(
            fn c ->
              if c.worldZoneIdRestriction > 0, do: c.worldZoneIdRestriction, else: c.worldZoneId
            end,
            & &1.id
          )

        if map_size(index) > 0, do: :persistent_term.put({__MODULE__, :areas}, index)
        index

      index ->
        index
    end
  end

  @doc """
  The challenge TargetGroups (targets of Combat, ChecklistActivate and
  General challenges, reward panes) a creature belongs to. Challenge groups
  use types the quest index doesn't (9: Creature2 ids as type 1; 11: groups of
  groups), so they get their own reverse index. A unit that a reward pane does not name
  can be in its group too (`own_objects/1`).
  """
  def creature_groups(creature_id), do: Map.get(group_index().groups, creature_id, [])

  defp group_index do
    case :persistent_term.get({__MODULE__, :group_index}, nil) do
      nil ->
        index = build_groups()
        if map_size(index.groups) > 0, do: :persistent_term.put({__MODULE__, :group_index}, index)
        index

      index ->
        index
    end
  end

  defp build_groups do
    groups = Map.new(Store.list(:target_groups), &{&1.id, &1})

    wanted =
      :challenges
      |> Store.list()
      |> Enum.flat_map(fn c ->
        target =
          cond do
            c.target == 0 ->
              []

            c.challengeTypeEnum in [@type_combat, @type_checklist] ->
              [c.target]

            c.challengeTypeEnum == @type_general and
                (Store.get(:spells, c.target) == :error or
                   creature_group_target?(c.target, groups)) ->
              [c.target]

            true ->
              []
          end

        target ++ if(c.targetGroupIdRewardPane > 0, do: [c.targetGroupIdRewardPane], else: [])
      end)
      |> Enum.uniq()

    members = for tg <- wanted, cid <- group_members(tg, groups, MapSet.new()), do: {cid, tg}

    owners = own_objects(members)
    added = Map.keys(owners) -- members

    index =
      Enum.reduce(members ++ added, %{}, fn {cid, tg}, acc ->
        Map.update(acc, cid, [tg], &[tg | &1])
      end)

    %{groups: index, owners: owners}
  end

  # A unit belongs to an Item or Collect challenge when it has the activate spells of a pane member and its
  # `prerequisiteIdAnimState` reads that the challenge is active. Two such units are missing from their panes,
  # both for the second challenge of a pane two challenges share: the Elemental
  # Heart 39656 of 661 (pane 5013 names 659's, 39638) and the Razorbeak Feathers 57150 of "Feather in Your Cap" (1084;
  # pane 8712 names the camera 57145 of 1083). Keep the challenge ids for the listed objects too: a successful
  # activation of the camera says nothing about whether it was offered for the running challenge.
  defp own_objects(members) do
    challenges =
      for c <- Store.list(:challenges),
          c.challengeTypeEnum in [@type_item, @type_collect],
          c.targetGroupIdRewardPane > 0,
          reduce: %{} do
        acc -> Map.update(acc, c.targetGroupIdRewardPane, [c.id], &[c.id | &1])
      end

    uses =
      for {cid, tg} <- members,
          Map.has_key?(challenges, tg),
          {:ok, c} <- [Store.get_creature_full(cid)],
          offered_when(c) > 0,
          [_ | _] = spells <- [activate_spells(c)],
          reduce: %{} do
        acc -> Map.update(acc, spells, [tg], &Enum.uniq([tg | &1]))
      end

    for c <- Store.list(:creatures_full),
        offered_when(c) > 0,
        tg <- Map.get(uses, activate_spells(c), []),
        [_ | _] = ids <- [Enum.filter(challenges[tg], &offered_for?(offered_when(c), &1))],
        into: %{},
        do: {{row_id(c), tg}, ids}
  end

  defp offered_when(c), do: Map.get(c, :prerequisiteIdAnimState) || 0

  # A General target that is also a Spell4 id is read as the group when it is a list of creatures
  # (TargetGroup types 1, 9, 11 with a member): the nine challenges that never counted (253, 442,
  # 482, 488, 963, 968, 985, 987, 991) name such units in their progress text, and every Spell4 row
  # of those ids is deprecated, a test or unrelated. A target with no creature group stays a spell
  # (Radish Pull 521, Roan Tipping 138).
  defp creature_group_target?(id, groups) do
    group_members(id, groups, MapSet.new()) != []
  end

  # Designed members of a challenge's group, our choice and not retail evidence (docs/design/designed-values.md,
  # Challenges). Cavern Clearing (44), "Kill yeti in Icemaw Cavern": its target, group 1609, holds only
  # 16040-16042, three "Discovery - Cave Entrance" units, so no yeti kill started or counted it (reports 1563,
  # 1597). The Icemaw yetis of TargetGroup 1894 (Alpha, Mauler, Frostclaw) count, as they do for the same
  # step of Yeti Extermination (4536, objective 6176, group 1584 of the same three units).
  # A Quick Snog(lug) (527), "Kill Mistymurk Snoglugs": its target, group 4023, holds the Mistymurk Snoglug (33772, 3
  # spawns) and the Mistymurk Slimer (61511), while most of the snoglugs on Mistymurk Shore are the Murkshore Snoglug
  # (46054, 17 spawns), the same quest unit (Q5698) that the quest groups 6500 and 7674 list with both; killing one
  # started nothing. It counts, as the quest's own groups say.
  # Skeech Slayer (103), "Kill the Skeech": its target, group 8851, holds 2309 and 8852, both of type 9, whose
  # values read as creatures are a weapon rack, a rock door and Shockwing Stormers, so no Skeech started or
  # counted it (#3825). The client's group 1850 lists 2309 beside 1848 and 1849, the Skeech it names
  # "NW_Skeech_Challenge_Full": those six count, and the Dagun Tracker (12518), as recordings show. So do the Skeech of
  # the Soldier holdout beside them (14055, 17545, 36429, 36443), by their name and place: 14054, of the same waves, is in
  # the client's list (#1062). Chompacabra Challenger (221), "Kill Chompacabra in Palerock Wilds": its target, group 2392
  # (type 9, "Whitevale Chompacabras"), lists a Snow Lopp, an id with no creature row and an Exile Soldier; the Frostjaw
  # and the Boulderpack Chompacabra of the client's list 2388 count.
  @designed_members %{
    1609 => [16_630, 16_631, 16_632],
    2309 => [11_907, 11_910, 11_912, 11_913, 11_917, 14_054, 12_518, 14_055, 17_545, 36_429, 36_443],
    2392 => [22_598, 22_642],
    4023 => [46_054]
  }

  defp group_members(id, groups, seen) do
    if MapSet.member?(seen, id) do
      []
    else
      case groups[id] do
        %{type: t} = g when t in [1, 9] ->
          data(g) ++ Map.get(@designed_members, id, [])

        %{type: t} = g when t in [10, 11] ->
          Enum.flat_map(data(g), &group_members(&1, groups, MapSet.put(seen, id)))

        _ ->
          []
      end
    end
  end

  defp data(g), do: for(i <- 0..6, v = Map.get(g, String.to_atom("data#{i}"), 0), v > 0, do: v)

  @doc """
  The goal count of the tier being worked on (or the last tier's); a race with stops has each of them to call at.
  """
  def goal(%{id: id}, _tier) when is_map_key(@designed_goals, id),
    do: Map.fetch!(@designed_goals, id)

  def goal(%{stops: [_ | _] = stops}, _tier), do: length(stops)
  def goal(%{time_tiered: true, tiers: [g | _]}, _tier), do: max(g, 1)
  def goal(%{tiers: []}, _tier), do: 1
  def goal(%{tiers: tiers}, tier), do: max(Enum.at(tiers, min(tier, length(tiers) - 1)), 1)

  @doc "Tiers achieved with `count` (count-tiered challenges)."
  def tiers_for(%{tiers: tiers}, count), do: Enum.count(tiers, &(count >= max(&1, 1)))

  @doc "Tiers achieved when a time-tiered challenge's goal is reached with `remaining_ms` left."
  def time_tiers(%{tiers: [_goal | times]}, remaining_ms),
    do: 1 + Enum.count(times, &(remaining_ms >= &1))

  def time_tiers(_info, _remaining), do: 1

  @doc "Reward points for completing with `tiers` (GameFormula 1268 dataint0..2, cumulative)."
  def reward_points(tiers) do
    per =
      case Store.get_game_formula(@points_formula) do
        {:ok, f} -> [Map.get(f, :dataint0), Map.get(f, :dataint01), Map.get(f, :dataint02)]
        _ -> []
      end

    per
    |> Enum.concat(List.duplicate(@default_points, 3))
    |> Enum.take(3)
    |> Enum.map(&if(is_integer(&1) and &1 > 0, do: &1, else: @default_points))
    |> Enum.take(tiers)
    |> Enum.sum()
  end

  # -- state ----------------------------------------------------------------------------------

  @doc "From the stored records (`BezgelorDb.Challenges.load/1`)."
  def load(records) do
    %__MODULE__{
      records:
        Map.new(records, fn {id, r} ->
          {id,
           %{
             # (One that its starter unlocks and that was never finished or failed was unlocked by its
             # area before; it is locked again, else the client does not offer the starter.)
             unlocked:
               r.unlocked_at != nil and
                 ((r.completion_count || 0) + (r.failure_count || 0) > 0 or
                    not unlocked_by_starter?(id)),
             completion_count: r.completion_count || 0,
             failure_count: r.failure_count || 0,
             best_tier: r.best_tier || 0,
             last_tier: r.last_tier || 0,
             reward_points: r.reward_points || 0,
             cooldown_until: to_ms(r.cooldown_until),
             dismissed: Map.get(r, :dismissed_at) != nil
           }}
        end)
    }
  end

  defp to_ms(nil), do: nil
  defp to_ms(%DateTime{} = dt), do: DateTime.to_unix(dt, :millisecond)

  defp record(s, id),
    do:
      Map.get(s.records, id, %{
        unlocked: false,
        completion_count: 0,
        failure_count: 0,
        best_tier: 0,
        last_tier: 0,
        reward_points: 0,
        cooldown_until: nil,
        dismissed: false
      })

  @doc """
  Has the character tried challenge `id`: finished, failed or given it up? Until then it starts by itself, on its first
  counted event or on the way into its start place; from then on the player starts it, from the log or with the unit that
  starts it (designed, docs/design/designed-values.md). A run that ended with a logout or a teleport is no try.
  """
  @spec tried?(t(), non_neg_integer()) :: boolean()
  def tried?(%__MODULE__{} = s, id) do
    r = record(s, id)
    r.completion_count > 0 or r.failure_count > 0 or r.dismissed
  end

  @doc """
  The challenges active, those unlocked or active, and those on cooldown at `now` (ms):
  prerequisite types 69, 74 and 125, as ServerChallengeUpdate tells the client (an
  unlocked challenge that is not running and whose cooldown has time left; `entry/3`).
  """
  def unit_view(%__MODULE__{} = s, now \\ 0) do
    active = MapSet.new(Map.keys(s.active))
    unlocked = for({id, %{unlocked: true}} <- s.records, into: active, do: id)

    on_cooldown =
      for {id, %{unlocked: true, cooldown_until: until}} <- s.records,
          not Map.has_key?(s.active, id),
          is_integer(until) and until > now,
          into: MapSet.new(),
          do: id

    %{challenges_activated: active, challenges_unlocked: unlocked, challenges_on_cooldown: on_cooldown}
  end

  @doc "Is a challenge active?"
  def active?(%__MODULE__{active: a}, id), do: Map.has_key?(a, id)

  @doc "The active challenge of a type, if any."
  def active_of_type(%__MODULE__{active: a}, type),
    do: Enum.find_value(a, fn {id, r} -> if r.type == type, do: id end)

  # -- client view ------------------------------------------------------------------------------

  @doc "ServerChallengeUpdate with every unlocked (or active) challenge: sent at world entry."
  def login_packet(%__MODULE__{} = s, now) do
    ids = for({id, %{unlocked: true}} <- s.records, do: id) ++ Map.keys(s.active)

    %ServerChallengeUpdate{
      challenges:
        ids
        |> Enum.uniq()
        |> Enum.sort()
        |> Enum.map(&entry(s, &1, now))
        |> Enum.reject(&is_nil/1)
    }
  end

  @doc "One challenge's ServerChallengeUpdate entry."
  def entry(%__MODULE__{} = s, id, now) do
    case info(id) do
      nil ->
        nil

      info ->
        r = record(s, id)
        run = s.active[id]
        cooldown_left = if r.cooldown_until, do: max(r.cooldown_until - now, 0), else: 0

        # (Over but cooling down: the tier it ended with. The banner is drawn again from the client's
        # copy when the mouse passes over it, and a teleport in between had set that copy to tier 0.)
        tier =
          cond do
            run -> run.tier
            cooldown_left > 0 -> r.last_tier
            true -> 0
          end

        %{
          id: id,
          type: info.type,
          target_group_id: info.target,
          # (Not above the goal sent: a kill can pass it, and the next medal takes another kill.)
          current_count: if(run, do: min(trunc(run.count), goal(info, tier)), else: 0),
          goal_count: goal(info, if(run, do: tier, else: 0)),
          objective_completion: objective_completion(info, run),
          current_tier: tier,
          last_reward_tier: r.last_tier,
          completion_count: r.completion_count,
          unlocked: r.unlocked or run != nil,
          activated: run != nil,
          on_cooldown: run == nil and cooldown_left > 0,
          left_area: run != nil and run.area_fail_at != nil,
          time_activated_dt: if(run, do: max(run.deadline - now, 0), else: 0),
          time_total_active: if(run, do: run.duration, else: duration_ms(id)),
          time_cooldown_dt: if(run, do: 0, else: cooldown_left),
          time_total_cooldown: @cooldown_ms,
          time_area_fail_dt:
            if(run && run.area_fail_at, do: max(run.area_fail_at - now, 0), else: 0),
          time_total_area_fail: @area_fail_ms,
          tier_goals: info.tiers
        }
    end
  end

  # ObjectiveCompletion is what the client draws a multi-kill Combat challenge's progress from:
  # Challenge:GetTotalCount answers 100 for a Combat challenge (no flag 0x40 or 0x100) with a goal
  # above 1, and GetCurrentCount then reads ObjectiveCompletion as a percentage of the final tier
  # goal, never CurrentCount (WildStar64.exe 0x14048f9f0: (OC * 0.01 - G[tier] / G[final]) /
  # (GoalCount / G[final] - G[tier] / G[final]), clamped to 0..1, times 100: the progress within
  # the tier being worked on). We sent 0 and the tracker sat at 0% the whole run (production
  # reports 10 and 15, bez-gdfd). Time-tiered challenges keep sending the count: their tier goals
  # after the first are times, and what the client draws for the few time-tiered Combat ones is
  # unverified.
  defp objective_completion(_info, nil), do: 0
  defp objective_completion(%{time_tiered: true}, run), do: trunc(run.count)

  # A Combat challenge counts weighted kills (`step/4`), so the count may have a fraction; the
  # percentage is rounded down (after rounding off the float error: 4.1 of 10 is 41, not 40).
  defp objective_completion(%{tiers: tiers}, run) do
    final = max(List.last(tiers) || 1, 1)
    min(100, trunc(Float.round(run.count * 100 / final, 6)))
  end

  defp update_packet(s, id, now),
    do: {:send, %ServerChallengeUpdate{challenges: Enum.reject([entry(s, id, now)], &is_nil/1)}}

  defp result(id, r, data \\ 0),
    do: {:send, %ServerChallengeResult{challenge_id: id, result: r, data: data}}

  # -- unlocking --------------------------------------------------------------------------------

  @doc """
  The player is in these zones (its WorldZone and parents): unlock the challenges of those areas, but
  not one that a unit gives (`given_by/1`, `played_by_script?/1`), whether or not the player is offered that unit, nor
  one that its starter unlocks (`unlocked_by_starter?/1`).
  """
  def zones_entered(%__MODULE__{} = s, zones, now) do
    index = area_index()
    given = givers() |> Map.values() |> MapSet.new() |> MapSet.union(MapSet.new(@played_by_script))

    ids =
      zones
      |> Enum.flat_map(&Map.get(index, &1, []))
      |> Enum.uniq()
      |> Enum.reject(&(MapSet.member?(given, &1) or unlocked_by_starter?(&1)))

    unlock_all(s, ids, now)
  end

  @doc """
  The challenge that using a unit of `creature_id` gives, or nil. Its Creature2 row says so: its visibility
  condition asks that the challenge is not unlocked (`prerequisiteIdVisibility`, ChallengeLocked 74 NotEqual;
  39905 and 58405 are also shown while theirs runs), and it has an activate spell. The EMP Pistol (22133) gives Turret Short Circuit (208), the
  Fire Bombs (57121) Cooking with Fire (63), the Discarded Torch (34184) Burn the Bodies (522), the Glop
  Gun (35384) Tar and Feather (557), the Dead Striketeam Soldier (39905) and the Dead Dropteam Trooper (58405)
  Disarming Fingers (689 and 1088).

  The client offers such a unit for use only while its `prerequisiteIdAnimState` holds, which reads the
  same condition: unlocked on entering the area (GitHub #3490), the challenge took its own giver away.
  A giver that no spawn places (the Field Medic's Kit 18811 of 112) gives nothing, and its
  challenge stays unlocked by its area.
  """
  @spec given_by(non_neg_integer()) :: non_neg_integer() | nil
  def given_by(creature_id), do: Map.get(givers(), creature_id)

  @doc """
  Does a map script play the game of challenge `id`? Then its unit gives it (`{:challenge, player, :give, id}`), being at
  its indicator counts nothing, and the script hears of a run that the client's log or a group's offer begins
  (`Zone.PlayerChallenges.choice/4`). The unit's Creature2 row asks for the challenge in its `prerequisiteIdAnimState`
  alone, beside its quest, as about 140 do that give none: so these are named, not read.
  """
  @spec played_by_script?(non_neg_integer()) :: boolean()
  def played_by_script?(id), do: id in @played_by_script

  # %{creature id => challenge id}
  defp givers do
    case :persistent_term.get({__MODULE__, :givers}, nil) do
      nil ->
        index = build_givers()
        # (not before the creatures and the spawns are loaded)
        if index != %{}, do: :persistent_term.put({__MODULE__, :givers}, index)
        index

      index ->
        index
    end
  end

  defp build_givers do
    candidates =
      for c <- Store.list_referencing(:creatures_full, :prerequisiteIdVisibility),
          id = locked_challenge(Map.get(c, :prerequisiteIdVisibility)),
          activate_spells(c) != [],
          info(id) != nil and not retired?(id),
          into: %{},
          do: {row_id(c), id}

    placed = placed_units()
    Map.filter(candidates, fn {cid, _id} -> MapSet.member?(placed, cid) end)
  end

  # The Creature2 ids with a place in the world: the captured spawns and our own that are switched on.
  defp placed_units, do: MapSet.new(placed_ids())

  # The same, one for each place.
  defp placed_ids do
    captured =
      for zone <- Store.get_all_spawn_zones(),
          list <- [:creature_spawns, :object_spawns, :resource_spawns],
          %{creature_id: cid} <- Map.get(zone, list) || [],
          do: cid

    for {_world, defs} <- DesignedSpawns.all(),
        d <- defs,
        DesignedSpawns.switched_on?(d),
        reduce: captured do
      ids -> [d.creature_id | ids]
    end
  end

  # The challenge a prerequisite asks to be not unlocked.
  defp locked_challenge(id) when is_integer(id) and id > 0 do
    case Store.get_prerequisite(id) do
      {:ok, row} ->
        Enum.find_value(0..2, fn i ->
          if Map.get(row, :"prerequisiteTypeId#{i}") == @prerequisite_challenge_unlocked and
               Map.get(row, :"prerequisiteComparisonId#{i}") == @comparison_not_equal,
             do: Map.get(row, :"objectId#{i}")
        end)

      _ ->
        nil
    end
  end

  defp locked_challenge(_id), do: nil

  @doc """
  The player used the unit that gives challenge `id` (`given_by/1`): it unlocks, and starts as from the
  log, wherever in its area the unit lies. One already unlocked is left alone.
  """
  def given(%__MODULE__{} = s, id, now, ctx) do
    if record(s, id).unlocked do
      {s, []}
    else
      {s, unlocked} = unlock(s, id, now)
      {s, started} = activate(s, id, now, Map.put(ctx, :touched, true))
      {s, unlocked ++ started}
    end
  end

  @doc """
  The player stands on the plots of these housing plug challenges (`Zone.HousingPlugs.challenges_at/2`):
  unlock them, as entering a challenge's zone unlocks it (`BezgelorWorld.Housing.PlugChallenges`).
  """
  def plots_entered(%__MODULE__{} = s, ids, now), do: unlock_all(s, Enum.sort(ids), now)

  defp unlock_all(s, ids, now) do
    Enum.reduce(ids, {s, []}, fn id, {s, out} ->
      if record(s, id).unlocked do
        {s, out}
      else
        {s, more} = unlock(s, id, now)
        {s, out ++ more}
      end
    end)
  end

  @doc "Unlock a challenge (area, GM): ServerChallengeUpdate, then Result Unlock (\"Unlocked!\")."
  def unlock(%__MODULE__{} = s, id, now) do
    if info(id) == nil or record(s, id).unlocked do
      {s, []}
    else
      s = put_record(s, id, %{unlocked: true})

      {s,
       [
         update_packet(s, id, now),
         result(id, :unlock),
         {:save, id, %{unlocked_at: DateTime.utc_now()}},
         {:log, :info, "unlocked #{id}"}
       ]}
    end
  end

  defp put_record(s, id, changes),
    do: %{s | records: Map.put(s.records, id, Map.merge(record(s, id), changes))}

  # Challenge => the spell that bars it (`barred?/2`).
  @barred_by %{979 => 44_437, 981 => 44_437}

  # -- starting -------------------------------------------------------------------------------

  @doc """
  ClientChallengeChoice Activate (or a GM): `ctx` = `%{position, zones}`
  (`force: true` skips the start location and area checks). Refusals: cooldown
  (Result 11), outside the start location or area (Result 7), the completion
  limit or a spell the challenge forbids (GenericFail). Another challenge of the type is abandoned first
  (Result 10).
  """
  def activate(%__MODULE__{} = s, id, now, ctx \\ %{}) do
    info = info(id)
    r = record(s, id)
    force = Map.get(ctx, :force, false)

    cond do
      info == nil ->
        {s, [{:log, :warning, "activate #{id} refused: unknown challenge"}]}

      active?(s, id) ->
        {s, []}

      not r.unlocked and not force and not Map.get(ctx, :shared, false) ->
        {s, [result(id, :generic_fail), {:log, :warning, "activate #{id} refused: not unlocked"}]}

      # (before another challenge is given up for it)
      barred?(id, ctx) and not force ->
        {s,
         [result(id, :generic_fail), {:log, :warning, "activate #{id} refused: under spell #{@barred_by[id]}"}]}

      is_integer(r.cooldown_until) and r.cooldown_until > now and not force ->
        {s, [result(id, :cooldown_active), {:log, :warning, "activate #{id} refused: cooldown"}]}

      info.completion_limit != @unlimited and r.completion_count >= info.completion_limit and
          not force ->
        {s,
         [
           result(id, :generic_fail),
           {:log, :warning, "activate #{id} refused: completed #{r.completion_count} times"}
         ]}

      not force and not Map.get(ctx, :touched, false) and not at_start?(info, ctx) ->
        {s,
         [
           result(id, :area_restriction),
           {:log, :warning, "activate #{id} refused: not at the start location"}
         ]}

      not force and not in_area?(info, ctx) ->
        {s,
         [
           result(id, :area_restriction),
           {:log, :warning, "activate #{id} refused: outside the area"}
         ]}

      true ->
        {s, out} =
          case active_of_type(s, info.type) do
            nil -> {s, []}
            other -> abandon_out(s, other, now, [result(id, :type_already_active, other)])
          end

        run = %{
          id: id,
          type: info.type,
          count: 0,
          tier: 0,
          started_at: now,
          duration: duration_ms(id),
          deadline: now + duration_ms(id),
          area_fail_at: nil
        }

        s = %{
          s
          | active: Map.put(s.active, id, run),
            records: Map.put(s.records, id, Map.put(r, :unlocked, true))
        }

        share = if Map.get(ctx, :shared, false), do: [], else: [{:share, id}]

        {s,
         out ++
           [update_packet(s, id, now), result(id, :activate), {:log, :info, "activated #{id}"}] ++
           share}
    end
  end

  @doc """
  The use of a unit that starts challenge `id`: as `activate/4`, but never in place of another running challenge of
  its type. That one goes on, and the client is told (Result 10, TypeAlreadyActive).
  """
  def offer(%__MODULE__{} = s, id, now, ctx \\ %{}) do
    with %{type: type} <- info(id),
         other when other != nil and other != id <- active_of_type(s, type) do
      {s,
       [
         result(id, :type_already_active, other),
         {:log, :info, "offered #{id}: #{other} of the same type is running"}
       ]}
    else
      _ -> activate(s, id, now, ctx)
    end
  end

  defp at_start?(%{start_location: 0}, _ctx), do: true

  # A housing plug's start location (the two Trench Battlefields': by their Start Control) is in the
  # plug's cell of the shared plug map, not on the residence: its plot (`in_area?/2`) is the place to start.
  defp at_start?(%{plug: plug}, _ctx) when is_integer(plug), do: true

  defp at_start?(%{start_location: loc}, ctx) do
    case {Map.get(ctx, :position), BezgelorData.get_world_location(loc)} do
      {{_, _, _} = p, {:ok, wl}} ->
        distance(p, {wl.position0, wl.position1, wl.position2}) <=
          max(wl.radius || 0.0, @start_radius)

      {nil, _} ->
        true

      _ ->
        true
    end
  end

  @doc """
  Is the player inside the challenge's area? `where` is the event's ctx (`%{zones, plug_areas}`) or
  the player's zones (its WorldZone and parents; nil = unknown). A housing plug's challenge (`plug`)
  is in its area on the plot holding its plug: `plug_areas` lists the plug challenges whose plot the
  player stands on (`Zone.HousingPlugs.challenges_at/2`; nil = unknown), its zones do not count
  (`BezgelorWorld.Housing.PlugChallenges`).
  """
  def in_area?(%{plug: plug, id: id}, %{} = ctx) when is_integer(plug) do
    case Map.get(ctx, :plug_areas) do
      nil -> true
      ids -> id in ids
    end
  end

  def in_area?(info, %{} = ctx), do: in_area?(info, Map.get(ctx, :zones))
  def in_area?(%{restriction_zone: 0}, _zones), do: true
  def in_area?(_info, nil), do: true
  def in_area?(%{restriction_zone: z}, zones), do: z in zones

  @doc """
  ClientChallengeChoice Abandon: Result Abandon. No cooldown without a medal; a medal won stays, and the cooldown
  begins (inferred: in a retail recording the consoles of Temple Consolation Prize, 532, which the client lights only
  while it is not on cooldown or quest 6794 is accepted, stay dark after such a run).
  """
  def abandon(%__MODULE__{} = s, id, now) do
    if active?(s, id), do: abandon_out(s, id, now, []), else: {s, []}
  end

  @doc """
  Something other than the player ends the run as if given up (a door that takes them away): the client is told the
  same, and it is no try (`tried?/2`), so the challenge still starts by itself. A medal won stays, as in `abandon/3`.
  """
  @spec take_back(t(), non_neg_integer(), integer()) :: {t(), list()}
  def take_back(%__MODULE__{} = s, id, now) do
    if active?(s, id) do
      {s, saved} = given_up(s, id, now)

      {s, [result(id, :abandon), update_packet(s, id, now)] ++ saved ++ [{:log, :info, "ended #{id} for the player"}]}
    else
      {s, []}
    end
  end

  # (once kept, it is not written again)
  defp abandon_out(s, id, now, out) do
    {s, saved} = given_up(s, id, now)
    r = record(s, id)

    # (after a medal the run itself counts as a try)
    kept =
      if r.dismissed or r.completion_count > 0, do: [], else: [{:save, id, %{dismissed_at: DateTime.utc_now()}}]

    s = put_record(s, id, %{dismissed: true})

    {s,
     out ++
       [result(id, :abandon), update_packet(s, id, now)] ++
       saved ++ kept ++ [{:log, :info, "abandoned #{id}"}]}
  end

  defp given_up(s, id, now) do
    tier = run_tier(s, id)
    s = %{s | active: Map.delete(s.active, id)}

    if tier > 0 do
      changes = run_changes(record(s, id), tier, now)
      {put_record(s, id, changes), [save_record(id, changes)]}
    else
      {s, []}
    end
  end

  @doc "Leaving the world (logout, teleport): the active challenges end quietly (no failure; a medal is saved when it is won)."
  def drop_active(%__MODULE__{} = s), do: %{s | active: %{}, shares: %{}}

  # -- progress ---------------------------------------------------------------------------------

  @doc """
  Something happened that may count: `{:kill, creature_id, groups}`,
  `{:cast, spell4_id}`, `{:spell_hit, spell4_id, creature_id, groups}`, `{:run_over, spell4_id}`,
  `{:activate, creature_id, groups}`. An unlocked challenge
  without flag 0x04 starts on the first of them that it counts, in its area (`ctx`).
  `ctx.kill_weight` is the XpMultiplier of the creature killed (nil for none);
  `ctx.cluster_weight` its rank's cluster contribution;
  `ctx.hit` the creature ids a cast hit (`aimed_past_pane?/3`);
  `step/4` says what a Combat challenge counts for it. The running
  challenges in `except` are left alone (a unit that already counted for them).
  """
  def event(%__MODULE__{} = s, what, now, ctx \\ %{}, except \\ []) do
    {s, out} = maybe_auto_start(s, what, now, ctx)

    {s, out, counted} =
      Enum.reduce(Map.values(s.active), {s, out, []}, fn run, {s, out, counted} ->
        info = info(run.id)

        if run.id not in except and counts?(info, what) and not aimed_past_pane?(info, what, ctx) do
          {s, more} = advance(s, run.id, step(info, run, what, ctx), now, medals(info, what))
          {s, out ++ more, [run.id | counted]}
        else
          {s, out, counted}
        end
      end)

    {s, out ++ use_log(s, what, Enum.sort(counted))}
  end

  # A kill advances a Combat challenge that is not time-tiered by the creature's XpMultiplier
  # (`ctx.kill_weight`, from `Zone.PlayerChallenges.kill_weight/2`) over the challenge's own
  # `weight_per_count/1`; a creature without one counts 1. Two exceptions. A challenge with flags
  # 0x20 and 0x80 counts every kill as 1: in the recorded runs of five such challenges (Splorg Stomp
  # 440, Hacking the System 997, Smush Shrooms 59, Firestorm Fighter 449, Guardian Crusher 400) each
  # Fodder and each Challenger counted 1 (docs/design/designed-values.md; what 0x80 means is not
  # known). One with flag 0x40 or 0x100, or with a goal of 1 for the tier being worked on, gains at
  # least 1 per kill: the client draws CurrentCount for those, which is whole (WildStar64.exe
  # 0x14048f880). Anything else counts 1; time-tiered challenges count each event as 1.
  defp step(%{id: id}, _run, {:kill, _, _}, _ctx) when id in @one_a_kill, do: 1

  # The weight is the rank's cluster contribution (`ctx.cluster_weight`: Challenger 0.8, Superior 1.25) for the
  # challenges whose recording follows that one (Get Off My Ship! 693 and 969).
  defp step(
         %{type: @type_combat, time_tiered: false, flags: flags} = info,
         run,
         {:kill, _, _},
         ctx
       ) do
    weight = Map.get(ctx, kill_scale(info.id).by)
    counts = if is_number(weight), do: weight / weight_per_count(info.id), else: 1

    cond do
      (flags &&& @flags_one_per_kill) == @flags_one_per_kill -> 1
      (flags &&& @flags_current_count) != 0 or goal(info, run.tier) <= 1 -> max(counts, 1)
      true -> counts
    end
  end

  # Each skeleton of the juice counts two: the counter of a recorded run shows even numbers only (0, 6, 8, 14 ... 66;
  # docs/design/designed-values.md, "Don't Drink the Juice").
  defp step(%{id: id}, _run, {:kill, _, _}, _ctx) when id in @juice, do: 2

  defp step(_info, _run, _what, _ctx), do: 1

  # A weighted kill gives one medal at most, also when the count passes two goals: the next
  # kill gives the next one, and the HUD stays at 100% until then (Lifeglade Kills 520 and Bleeder of
  # the Pack 50 in retail recordings, docs/design/designed-values.md).
  defp medals(%{type: @type_combat}, {:kill, _, _}), do: 1
  defp medals(_info, _what), do: :any

  @doc "The ids of the running challenges that `what` (as for `event/5`) would advance."
  def crediting(%__MODULE__{} = s, what),
    do: for(run <- Map.values(s.active), counts?(info(run.id), what), do: run.id)

  # A used unit that a challenge of the player's takes is logged, counted or not, so that "the
  # clams do nothing" (Pilfering Pearls, 2026-11-30) can be told from "never reached the server":
  # which challenges counted the use, or which unlocked ones would have taken it if started.
  defp use_log(s, {:activate, cid, groups}, counted) do
    waiting =
      for {id, %{unlocked: true}} <- s.records,
          id not in counted,
          not Map.has_key?(s.active, id),
          info = info(id),
          info != nil,
          takes_use?(info, cid, groups) or cid in info.labelled,
          do: id

    cond do
      counted != [] ->
        [{:log, :info, "used creature #{cid}: counted for #{inspect(counted)}"}]

      waiting != [] ->
        [
          {:log, :info,
           "used creature #{cid}: not counted, #{inspect(Enum.sort(waiting))} unlocked but not started (start it from the challenge log)"}
        ]

      true ->
        []
    end
  end

  defp use_log(_s, _what, _counted), do: []

  # Without a challenge-specific prerequisite, membership in the pane suffices.
  defp takes_use?(%{id: id, type: t, reward_pane: tg}, cid, groups)
       when t in [@type_item, @type_collect] and tg > 0,
       do: tg in groups and id in Map.get(group_index().owners, {cid, tg}, [id])

  defp takes_use?(%{type: @type_checklist, target: tg}, _cid, groups), do: tg in groups
  defp takes_use?(%{type: @type_general} = info, _cid, groups), do: general_use?(info, groups)
  defp takes_use?(_info, _cid, _groups), do: false

  # A race with stops counts them (`call_at_stops/5`), not the casts of its target, which other units offer.
  defp counts?(%{stops: [_ | _]}, _what), do: false

  # Trench Battlefield: an invader counts whoever kills it, a turret too, which the plug's script counts
  # (Scripts.Housing.TrenchBattlefield).
  defp counts?(%{id: id}, {:kill, _cid, _groups}) when id in [746, 978], do: false

  # Squirg Run: its goal is 1, for all of the zombies, which the plug's script counts
  # (Scripts.Housing.SquirgRun); by its target group the first one killed would complete it.
  defp counts?(%{id: 1136}, {:kill, _cid, _groups}), do: false

  # The Price of Clean Energy: its reward pane (12233) holds the Controls, the suit and the wasteoids, but what counts is
  # the waste brought to the intake, which the plug's script counts (Scripts.Housing.PriceOfCleanEnergy).
  defp counts?(%{id: 1114}, {what, _cid, _groups}) when what in [:kill, :activate], do: false

  defp counts?(%{type: @type_combat, target: tg}, {:kill, _cid, groups}), do: tg in groups

  # Dump Diving: its reward pane (5538) holds the Slime Covered Treasures and the Stinky monsters, but
  # a find counts by its size (the Massive one 10, the Large 7), which the Garbage Dump's script counts
  # (Scripts.Housing.DumpDiving).
  defp counts?(%{id: 739}, {:kill, _cid, _groups}), do: false

  # Heart and Souls: its reward pane (6471) is the Loosely Packed Dirt, but a dig counts nothing by
  # itself; a spirit counts when it has what it wants and crosses over, which the Spooky
  # Graveyard's script counts (Scripts.Housing.HeartAndSouls).
  defp counts?(%{id: 742}, {:activate, _cid, _groups}), do: false

  # Ride the Lightning: its target group (9053) holds the Lightning Rods, but a rod counts when Thunder
  # Call strikes it, which that spell's script counts (Scripts.ThunderCall).
  defp counts?(%{id: 1038}, {:activate, _cid, _groups}), do: false

  defp counts?(%{type: t, reward_pane: tg}, {:kill, _cid, groups})
       when t in [@type_item, @type_collect] and tg > 0, do: tg in groups

  # A challenge object is used, not killed (Pilfering Pearls: the Seaspine Mollusk, bez-8brj).
  defp counts?(%{type: t, reward_pane: tg} = info, {:activate, cid, groups})
       when t in [@type_item, @type_collect] and tg > 0, do: takes_use?(info, cid, groups)

  # Battlesworn Medallion Collector: no table says who carries its medallion (virtual item 816, "pulled from the
  # neck of the Battlesworn Voreth"). In a retail recording the death of a Battlesworn Slaughterer gives one, at once,
  # and those of Initiates, Warmongers and the Overseer after it give none (docs/design/designed-values.md).
  defp counts?(%{id: 492}, {:kill, cid, _groups}), do: cid == 61_989

  # A pane-less Collect challenge: the use of its collectable (`collect_creatures/1`).
  defp counts?(%{type: @type_collect, collect: [_ | _] = creatures}, {:activate, cid, _groups}),
    do: cid in creatures

  # Eldan Echoes: each antenna counts once in a run and the one that starts it not then, which the antennas'
  # script counts (Scripts.EldanEchoes).
  defp counts?(%{id: 1091}, {:activate, _cid, _groups}), do: false

  defp counts?(%{type: @type_checklist, target: tg}, {:activate, _cid, groups}), do: tg in groups

  # Horn of Heralding: only the Dazeroot proxy (Spell4Effects 71332) counts.
  # The parent spell pulses even when the player is only waking animals.
  defp counts?(%{id: 480, target: 34_573}, {:cast, spell}), do: spell == 35_485

  # That's the Spirit!: its target, the Spirit Zapper (40716), is the channel that drags a spirit,
  # each pulse a cast; a spirit counts when it reaches a Spirit Trapper (the client's 40883 "C636
  # Advance Challenge"), which the Bone Pit's script counts (Scripts.Housing.ThatsTheSpirit).
  defp counts?(%{id: 636}, {:cast, _spell}), do: false

  # Steamglider Flurry: its target, Target Painting (77109), is the rocket launcher's volley, cast
  # whether it hits a Steamglider or not; a glider counts when it is shot down, which the Anti-Air
  # Defense Tower's script counts (Scripts.Housing.SteamgliderFlurry).
  defp counts?(%{id: 989}, {:cast, _spell}), do: false

  # Give 'Em the Boot: its target is the kick (72335), cast whether it hits a jabbit or not; a
  # corrupted jabbit counts when it lands in the maw, which the Strain Maw's script counts
  # (Scripts.Housing.GiveEmTheBoot).
  defp counts?(%{id: 1096}, {:cast, _spell}), do: false

  # The use of its pane's units counts, not a cast (`pressed_pane?/1`): one use is one count.
  defp counts?(%{pressed_pane: true}, {:cast, _spell}), do: false

  defp counts?(%{id: id}, {:cast, _spell}) when id in @counted_by_hit, do: false

  defp counts?(%{id: id, target: spell, reward_pane: tg}, {:spell_hit, spell, _cid, groups})
       when id in @counted_by_hit, do: tg in groups

  defp counts?(%{type: @type_ability, target: spell}, {:cast, spell}), do: true
  defp counts?(%{type: @type_general, target: t}, {:cast, t}) when t > 0, do: true
  defp counts?(%{type: @type_general, target: t}, {:run_over, t}) when t > 0, do: true

  # The target's alternates on the same units (`general_casts/1`).
  defp counts?(%{type: @type_general, casts: [_ | _] = casts}, {:cast, s}), do: s in casts

  defp counts?(%{type: @type_general, touch: [_ | _] = creatures}, {:touch, cid}),
    do: cid in creatures

  defp counts?(%{type: @type_general, target: t}, {:kill, _cid, groups}) when t > 0,
    do: t in groups

  defp counts?(%{type: @type_general} = info, {:activate, cid, groups}),
    do: general_use?(info, groups) or cid in Map.get(info, :labelled, [])

  defp counts?(_info, _what), do: false

  # An Ability challenge's cast aimed at one unit (its Spell4TargetMechanics `targetType` 1) that hit none
  # of the units its reward pane names: the EMP pistol of Turret Short Circuit (208, for turrets by its
  # task, text 188475) fired at a wolf. A cast at an area or at the caster, and a challenge whose pane names no
  # creature with a place in the world (Peep Chase 690), count by the cast alone.
  defp aimed_past_pane?(%{type: @type_ability, reward_pane: pane}, {:cast, spell}, %{hit: hit}),
    do:
      pane > 0 and aimed?(spell) and pane_names_units?(pane) and
        not Enum.any?(hit, &(pane in creature_groups(&1)))

  defp aimed_past_pane?(_info, _what, _ctx), do: false

  defp aimed?(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, spell} -> Store.spell4_target_type(spell) == @target_type_unit
      _ -> false
    end
  end

  defp pane_names_units?(pane) do
    case :persistent_term.get({__MODULE__, :placed_panes}, nil) do
      nil ->
        placed = placed_units()
        panes = for {cid, groups} <- group_index().groups, cid in placed, tg <- groups, into: MapSet.new(), do: tg
        if MapSet.size(panes) > 0, do: :persistent_term.put({__MODULE__, :placed_panes}, panes)
        pane in panes

      panes ->
        pane in panes
    end
  end

  # A General challenge's use: its target (a TargetGroup or a Spell4 that a unit is in), or the
  # uses of its reward pane's units (`pane_counts?/1`). Frantic Field Medicine 112 has no target
  # and counts its pane (pane 4376, its wounded roan and farmers); Help Wanted 708 has a target
  # (553) that is neither a spell nor a group, so its pane (5268, the wine glasses and bottles)
  # is the only way its uses count.
  defp general_use?(%{target: t, reward_pane: tg} = info, groups),
    do: (t > 0 and t in groups) or (tg > 0 and tg in groups and pane_counts?(info))

  # Only what can start now: the player asked for nothing, so a kill on cooldown or away from the start place gets
  # no refusal either.
  defp legacy_auto_start(s, {:kill, _cid, _groups} = what, now, ctx) do
    candidates =
      for {id, %{unlocked: true}} <- s.records,
          info = info(id),
          info != nil,
          info.type == @type_combat,
          (info.flags &&& @flag_auto_start) != 0,
          not tried?(s, id),
          counts?(info, what),
          active_of_type(s, info.type) == nil,
          in_area?(info, ctx),
          off_cooldown?(s, id, now),
          under_limit?(s, id, info),
          at_start?(info, ctx),
          do: id

    case candidates do
      [id | _] ->
        {s, out} = activate(s, id, now, Map.put(ctx, :auto, true))
        # The kill that started it counts too (handled by event/4's loop).
        _ = what
        {s, out}

      [] ->
        {s, []}
    end
  end

  # Touching a challenge NPC starts its unlocked challenge (Flitterfly Chaser: catching a flitterfly
  # starts it, a walkthrough video of the challenge), as a log Activate would; the touch then counts.
  defp legacy_auto_start(s, {:touch, cid}, now, ctx) do
    candidates =
      for {id, %{unlocked: true}} <- s.records,
          not Map.has_key?(s.active, id),
          info = info(id),
          info != nil,
          cid in Map.get(info, :touch, []),
          not tried?(s, id),
          active_of_type(s, info.type) == nil,
          in_area?(info, ctx),
          off_cooldown?(s, id, now),
          under_limit?(s, id, info),
          do: id

    case candidates do
      # Anywhere in its area: the challenge NPCs are spread over it, not at its start place.
      [id | _] -> activate(s, id, now, ctx |> Map.put(:auto, true) |> Map.put(:touched, true))
      [] -> {s, []}
    end
  end

  defp legacy_auto_start(s, _what, _now, _ctx), do: {s, []}

  defp unlock_and_activate(s, id, now, ctx) do
    {s, unlocked} = unlock(s, id, now)
    {s, out} = activate(s, id, now, Map.put(ctx, :auto, true))
    {s, unlocked ++ out}
  end

  @doc """
  A script starts challenge `id`, as the client's Activate would. One that its unit unlocks
  (`unlocked_by_starter?/1`) is unlocked with the start, and stays locked when the start is refused: the client
  offers the unit only until then.
  """
  @spec start_scripted(t(), non_neg_integer(), integer(), map()) :: {t(), list()}
  def start_scripted(%__MODULE__{} = s, id, now, ctx) do
    ctx = Map.put(ctx, :auto, true)

    if unlocked_by_starter?(id) do
      {unlocked, told} = unlock(s, id, now)
      {started, out} = activate(unlocked, id, now, ctx)
      if active?(started, id), do: {started, told ++ out}, else: {s, out}
    else
      activate(s, id, now, ctx)
    end
  end

  # -- the challenge's own ability --------------------------------------------------------------

  @doc """
  The Spell4 an Ability challenge (type 1) asks the player to cast, while it runs: its `target`,
  when that is a Spell4 (`spell_target`). The player has no item that casts it (challenge 457's
  "Vigilant Bell" is no Item2 and no ItemSpecial casts Spell4 35155), so the challenge hands it to
  them instead (`shortcut/2`).
  """
  @spec ability_spell(non_neg_integer()) :: non_neg_integer() | nil
  def ability_spell(id) do
    case info(id) do
      %{type: @type_ability, target: spell} = info when spell > 0 ->
        if Map.get(info, :spell_target, false), do: spell, else: nil

      _ ->
        nil
    end
  end

  @doc """
  The `{spell4_id, challenge_id}` shortcuts the player's running Ability challenges call for: the
  spell button the challenge tracker draws for `ChallengeType_Ability` (ChallengeTracker.xml's
  `ListItemSpell`) casts them with ClientCastObjectiveAbility. The XML calls it a `TSMBar`
  button, a path mission's, but the tracker hands it the challenge (`SetContentId(clgChallenge)`)
  and the client then makes it a `TSCBar` button (WildStar64.exe `0x6ca6fc`), whose spell it looks
  up by reason 4 and the challenge id (`0x6c580c`, `0x3ba420`).
  """
  @spec ability_shortcuts(t()) :: MapSet.t({non_neg_integer(), non_neg_integer()})
  def ability_shortcuts(%__MODULE__{} = s) do
    for id <- Map.keys(s.active), spell = ability_spell(id), into: MapSet.new() do
      {spell, id}
    end
  end

  # A race whose own spell lies on the racer for as long as it runs. Diabolic Drift Dash (1134): Spell4 83359 "Snowdrift
  # Sprinter - Race Music and Phasing", 180 s, the race's own time. It takes the racer off a mount and takes away the
  # damage of a fall, and the way leaps off a hill twice. Resonance Runner's own (63214) is not cast here yet: that race
  # has no leap, and it runs without it.
  @race_spells %{1134 => 83_359}

  @doc "The spells that lie on the player while a race of theirs runs (`@race_spells`)."
  @spec race_spells(t()) :: MapSet.t(non_neg_integer())
  def race_spells(%__MODULE__{} = s),
    do:
      for({id, spell} <- @race_spells, Map.has_key?(s.active, id), into: MapSet.new(), do: spell)

  @doc "Every spell `race_spells/1` can name."
  @spec race_spells() :: [non_neg_integer()]
  def race_spells, do: Map.values(@race_spells)

  @doc "Is `spell4_id` the spell of one of the player's running Ability challenges?"
  @spec ability_cast?(t(), non_neg_integer()) :: boolean()
  def ability_cast?(%__MODULE__{} = s, spell4_id),
    do: Enum.any?(Map.keys(s.active), &(ability_spell(&1) == spell4_id))

  @doc """
  May the ability of a running challenge be cast at a unit of `creature_id` (nil for no unit, and for one that is no
  creature, a player)? One aimed at a unit is for the units of its challenge only, as the client has it by the spell's
  cast group: those of the reward pane and `@cast_units`. The EMP Pistol (29225) of challenge 208 is for the Crimson
  Intrusion Turret alone.
  """
  @spec ability_aimed?(t(), non_neg_integer(), non_neg_integer() | nil) :: boolean()
  def ability_aimed?(%__MODULE__{} = s, spell4_id, creature_id) do
    Enum.any?(Map.keys(s.active), fn id ->
      ability_spell(id) == spell4_id and at_own_unit?(id, spell4_id, creature_id)
    end)
  end

  defp at_own_unit?(id, spell4_id, creature_id) do
    pane = info(id).reward_pane
    more = Map.get(@cast_units, id, [])

    cond do
      id in @any_unit or (pane == 0 and more == []) or not aimed?(spell4_id) -> true
      creature_id == nil -> false
      true -> creature_id in more or pane in creature_groups(creature_id) or pane in Relations.faction_groups(creature_id)
    end
  end

  @doc """
  Does one of the player's running challenges count the units a cast of `spell4_id` hits (and not the
  cast)? Each is then given to `event/5` as a `{:spell_hit, spell4_id, creature_id, groups}`.
  """
  @spec counts_hits?(t(), non_neg_integer()) :: boolean()
  def counts_hits?(%__MODULE__{} = s, spell4_id),
    do:
      Enum.any?(@counted_by_hit, &(Map.has_key?(s.active, &1) and ability_spell(&1) == spell4_id))

  # The first event that counts for an unlocked challenge without flag 0x04 starts it, anywhere in
  # its area, as a log Activate would; the event then counts. A challenge with flag 0x04 starts at
  # its start place instead (`arrived/3`). Retail recordings (FlamingGnats' Dominion playthrough,
  # October 2018): of the challenges whose start is on screen, every one without the flag came up
  # with its first kill or use already counted (Record Time 1/5, Pilfering Pearls 1/6, Savannah
  # Slayer 8%, 45 in all), and 10 of the 11 with it came up at 0 (Grimvoid Rampage 0%, Falkrin War
  # Banners 0/6). A unit that starts a challenge starts it wherever it stands in the area, and unlocks one
  # that is still locked (`starters/1`). When no challenge starts in one of these ways, a Combat challenge
  # flagged 0x20 starts on a kill and a challenge NPC's challenge on a touch (`legacy_auto_start/4`).
  defp maybe_auto_start(s, what, now, ctx) do
    case first_event_start(s, what, now, ctx) || starter_start(s, what, now, ctx) do
      nil ->
        {s, out} = legacy_auto_start(s, what, now, ctx)
        {s, out ++ starter_refusal(s, what, now, ctx)}

      id ->
        unlock_and_activate(s, id, now, Map.put(ctx, :touched, true))
    end
  end

  defp first_event_start(s, what, now, ctx) do
    s.records
    |> Map.keys()
    |> Enum.sort()
    |> Enum.find(fn id ->
      info = info(id)

      record(s, id).unlocked and not Map.has_key?(s.active, id) and info != nil and
        not tried?(s, id) and
        starts_on_event?(info) and counts?(info, what) and
        not aimed_past_pane?(info, what, ctx) and active_of_type(s, info.type) == nil and
        in_area?(info, ctx) and off_cooldown?(s, id, now) and
        under_limit?(s, id, info)
    end)
  end

  # The challenge that the used unit starts (`started_by/1`), if it can start now: never with a refusal, and
  # never in place of a running challenge of its type. Only for a player the client offers the unit to
  # (`ctx.offered?`, which the zone reads from the unit's own conditions: the EMP Pistol of 208 asks for an Exile
  # of level 14).
  defp starter_start(_s, _what, _now, %{offered?: false}), do: nil

  defp starter_start(s, {:activate, creature, _groups}, now, ctx) do
    Enum.find(started_by(creature), fn id ->
      (record(s, id).unlocked or unlocked_by_starter?(id)) and startable?(s, id, now) and
        not barred?(id, ctx) and in_area?(info(id), ctx)
    end)
  end

  defp starter_start(_s, _what, _now, _ctx), do: nil

  # Why the used unit started nothing, in the client's own results: outside the area (AreaRestriction,
  # the text in the open challenge log) or another challenge of the type running (TypeAlreadyActive,
  # which the client's own windows do not show). On cooldown or at the limit the client does not offer
  # the unit; one whose challenge runs is used for something else.
  defp starter_refusal(_s, _what, _now, %{offered?: false}), do: []

  defp starter_refusal(s, {:activate, creature, _groups}, now, ctx) do
    ids = started_by(creature)

    if Enum.any?(ids, &active?(s, &1)),
      do: [],
      else: Enum.find_value(ids, [], &refusal(s, &1, now, ctx))
  end

  defp starter_refusal(_s, _what, _now, _ctx), do: []

  defp refusal(s, id, now, ctx) do
    info = info(id)

    if (record(s, id).unlocked or unlocked_by_starter?(id)) and off_cooldown?(s, id, now) and
         under_limit?(s, id, info) do
      if in_area?(info, ctx) do
        with other when other != nil <- active_of_type(s, info.type) do
          [
            result(id, :type_already_active, other),
            {:log, :info,
             "the unit that starts #{id} was used: #{other} of the same type is running"}
          ]
        end
      else
        [
          result(id, :area_restriction),
          {:log, :info, "the unit that starts #{id} was used outside the challenge's area"}
        ]
      end
    end
  end

  # Something the challenge counts can start it: not a General challenge with no target, no
  # challenge NPCs and no counted pane (reaching its indicator is its goal).
  defp starts_on_event?(info),
    do: (info.flags &&& @flag_start_place) == 0 and countable?(info)

  defp countable?(%{type: @type_general, target: 0} = info),
    do: Map.get(info, :touch, []) != [] or pane_counts?(info)

  defp countable?(_info), do: true

  defp off_cooldown?(s, id, now) do
    case record(s, id) do
      %{cooldown_until: until} when is_integer(until) -> until <= now
      _ -> true
    end
  end

  defp under_limit?(s, id, info),
    do:
      info.completion_limit == @unlimited or
        record(s, id).completion_count < info.completion_limit

  @doc """
  Once a second for every player in the zone: an unlocked challenge of the player's zones starts
  when the player walks into its start place: its `worldLocation2IdStartLocation`, else its
  indicator location (`worldLocation2IdIndicator`, the circle its map marker and the log's
  locate arrow point at), within the location's radius (at least #{@start_radius} units). It
  starts by itself only until the character has tried it once (`tried?/2`), on the way in only (the first check after a login or zone entry only records where
  the player stands, so standing inside at login is not a walk in), and only when it could be started from the log without a refusal:
  not active, no other challenge of its type running, off cooldown, under its completion limit,
  the player not under a spell it forbids.
  Only for a challenge with flag 0x04: one without it starts on its first counted event
  (`event/5`). Nor for one that a unit of the world starts for the player's faction (`starters/2`): it starts when the player uses
  the unit (Supply Run 47 started 30 m from its crate, which the client then no longer offers, report 2598).

  Without it no challenge without flag 0x20 ever started by itself: Arachnicide (252) and Egg
  Smasher (253) on Crimson Isle and Pilfering Pearls (328) in Levian Bay sat unlocked in the log
  while the player stood in their areas (player reports 686, 687, 706). Designed
  (docs/design/designed-values.md "Challenges").

  Inside or outside a start place is decided by the position alone; the player's zones only say
  whether a walk in starts the challenge (it must be in its area, at that check or the next). A
  change of zone while the player stays inside is not a walk in: in Engineering Sublevel Theta the
  terrain map gives Olyssia (3030) and the server's zone switches between it and 1346 near the deck
  at marker 20019, inside Skeech Slayer's (336) circle, and each switch back started the challenge,
  which failed 10 s after the next switch out (report 2533).
  """
  def arrived(%__MODULE__{} = s, now, ctx) do
    position = Map.get(ctx, :position)
    zones = Map.get(ctx, :zones)

    if position == nil or zones == nil do
      {s, []}
    else
      world_id = Map.get(ctx, :world_id)

      # Inside or outside a start place by position alone, whatever zone the player is in.
      inside =
        for {id, %{unlocked: true}} <- s.records,
            info = info(id),
            info != nil,
            loc = start_place(info, ctx[:faction]),
            loc > 0,
            within?(loc, position, world_id),
            into: MapSet.new(),
            do: id

      if s.inside == nil do
        # The first check after login or a zone entry: standing in a start place is not
        # walking into it (report 1311).
        {%{s | inside: inside, walked_in: MapSet.new()}, []}
      else
        index = area_index()
        in_area = for zone <- zones, id <- Map.get(index, zone, []), into: MapSet.new(), do: id

        entered = MapSet.difference(inside, s.inside)

        # A walk in seen before its zone change (the zone follows the move): tried at this check too.
        late = MapSet.intersection(s.walked_in, inside)

        s = %{s | inside: inside, walked_in: MapSet.difference(entered, in_area)}

        entered
        |> MapSet.union(late)
        |> MapSet.intersection(in_area)
        |> Enum.sort()
        |> Enum.reduce({s, []}, fn id, {s, out} ->
          if startable?(s, id, now) and not tried?(s, id) and not barred?(id, ctx) do
            {s, more} = activate(s, id, now, Map.put(ctx, :auto, true))
            {s, out ++ more}
          else
            {s, out}
          end
        end)
      end
    end
  end

  # Where a challenge starts by itself (0: it does not): a challenge that starts on its first event
  # (`starts_on_event?/1`) or on the use of a unit (`starters/1`) has no start place to walk into.
  defp start_place(%{id: id}, _faction) when id in @started_by_script, do: 0

  defp start_place(info, faction) do
    if starts_on_event?(info) or starters(info.id, faction) != [],
      do: 0,
      else: legacy_start_place(info)
  end

  defp legacy_start_place(%{type: @type_combat, flags: flags})
       when (flags &&& @flag_auto_start) != 0,
       do: 0

  # Started by a drink, not by passing the lab's teleporter, where their marker is.
  defp legacy_start_place(%{id: id}) when id in @juice, do: 0
  defp legacy_start_place(%{start_location: loc}) when loc > 0, do: loc

  # Its units say what it counts, and with flag 0x04 it starts at its place, at 0 (Seek and Destroy 620).
  defp legacy_start_place(%{type: @type_general, target: 0, labelled: [_ | _], indicator: loc})
       when is_integer(loc),
       do: loc

  defp legacy_start_place(%{type: @type_general, target: 0}), do: 0
  defp legacy_start_place(%{indicator: loc}) when is_integer(loc), do: loc
  defp legacy_start_place(_info), do: 0

  defp within?(loc, position, world_id) do
    case BezgelorData.get_world_location(loc) do
      {:ok, wl} when is_integer(world_id) and wl.worldId != world_id ->
        false

      {:ok, wl} ->
        distance(position, {wl.position0, wl.position1, wl.position2}) <=
          max(wl.radius || 0.0, @start_radius)

      _ ->
        false
    end
  end

  defp startable?(s, id, now) do
    info = info(id)
    r = record(s, id)

    not active?(s, id) and active_of_type(s, info.type) == nil and
      not (is_integer(r.cooldown_until) and r.cooldown_until > now) and
      (info.completion_limit == @unlimited or r.completion_count < info.completion_limit)
  end

  @doc "Advance an active challenge by `n` (events, GM)."
  def progress(%__MODULE__{} = s, id, n, now),
    do: advance(s, id, n, now, if(id == @bulls_eye, do: 1, else: :any))

  @doc "The row of a running challenge begins again: its count is 0. The clock runs on, and a medal won stays."
  def restart(%__MODULE__{} = s, id, now) do
    case s.active[id] do
      %{count: count} = run when count > 0 ->
        s = %{s | active: Map.put(s.active, id, %{run | count: 0})}
        {s, [update_packet(s, id, now)]}

      _ ->
        {s, []}
    end
  end

  # `medals`: how many tiers this step may give, or `:any`.
  defp advance(s, id, n, now, medals) do
    case s.active[id] do
      nil ->
        {s, []}

      run ->
        info = info(id)

        # (Weighted kills add fractions such as 0.5 / 3.75. A sum next to a whole number is that number,
        # so that a float error does not hold back a tier: thirty Grunts make 4 of Arachnicide's 4.)
        count = whole(run.count + n)

        if info.time_tiered do
          if count >= goal(info, 0) do
            complete(s, %{run | count: count}, time_tiers(info, max(run.deadline - now, 0)), now)
          else
            s = %{s | active: Map.put(s.active, id, %{run | count: count})}
            {s, [update_packet(s, id, now)]}
          end
        else
          reached = tiers_for(info, count)
          # (a row that began again, `restart/3`, is below the medal it has)
          tier = max(run.tier, if(medals == :any, do: reached, else: min(reached, run.tier + medals)))
          run = %{run | count: count, tier: tier}
          max_tier = max(length(info.tiers), 1)

          cond do
            tier >= max_tier ->
              complete(s, run, tier, now)

            tier > run_tier(s, id) ->
              won = medals_won(s, run, tier, now)
              s = %{s | active: Map.put(s.active, id, run)}
              {s, [update_packet(s, id, now), result(id, :tier_achieved, tier - 1)] ++ won}

            true ->
              s = %{s | active: Map.put(s.active, id, run)}
              {s, [update_packet(s, id, now)]}
          end
        end
    end
  end

  # The goals are whole numbers.
  defp whole(n) when is_float(n) and abs(n - round(n)) < 1.0e-6, do: round(n) / 1
  defp whole(n), do: n

  defp run_tier(s, id), do: s.active[id].tier

  # Each medal is paid when it is reached, and the run goes on to the next (retail recordings of 2018,
  # docs/design/designed-values.md). The record is saved with it as if the run ended here, for a run that
  # a logout or a crash cuts short. The state keeps the record of before the run: the client hears of no cooldown
  # while the run goes on, and every save of a run counts from the same record.
  defp medals_won(s, run, tier, now) do
    r = record(s, run.id)
    [save_record(run.id, run_changes(r, tier, now)) | rewards(run.id, r, run_tier(s, run.id), tier)]
  end

  # One reward for each medal above `paid`. A time-tiered challenge has one medal, at its end.
  defp rewards(id, r, paid, tier) do
    medals = if info(id).time_tiered, do: [tier], else: Enum.to_list((paid + 1)..tier//1)
    for medal <- medals, do: {:reward, id, medal, medal >= 3 and r.best_tier < 3}
  end

  # What a run that ends now with `tier` makes of the record `r` of before it.
  defp run_changes(r, tier, now) do
    %{
      completion_count: r.completion_count + 1,
      best_tier: max(r.best_tier, tier),
      last_tier: tier,
      reward_points: r.reward_points + reward_points(tier),
      cooldown_until: now + @cooldown_ms
    }
  end

  defp save_record(id, changes) do
    {:save, id,
     Map.merge(changes, %{
       last_completed_at: DateTime.utc_now(),
       cooldown_until: from_ms(changes.cooldown_until)
     })}
  end

  # The run is over with `tiers`; the medals not paid yet are paid. `ended`: the results that say why, when the goal
  # was not what ended it.
  #
  # The client draws the banner ("Completed" or "Failed") when a result arrives, from the state it
  # holds then (WildStar64.exe 0x14048e2b0; ChallengeDisplay.lua), so the state that says the run is
  # over goes first:
  #
  #   * its 15 s timer that closes the banner starts only when no challenge is activated. An update
  #     without Activated fires no ChallengeUpdated (0x14048ded0), so one sent after the result is
  #     never looked at, and the banner stayed (#1403);
  #   * the medal and the points of the banner come from CurrentTier (0 there said "0 points",
  #     production report 15), and so does the Complete button's when it is pressed (#1442).
  #
  # The update before it fills the count of the run.
  # Completed carries the tier 0-based, like TierAchieved: the client takes Data + 1 as the tier
  # reached and, when that is the last tier (or the challenge is time-tiered), fires
  # ChallengeTierAchieved with it, whose sound is the bronze, silver or gold voice line
  # (0x14048e2b0 case 8). Sent 1-based, a silver run that the timer ended announced
  # gold and a gold run announced nothing (#1816).
  defp complete(s, run, tiers, now, ended \\ []) do
    id = run.id
    r = record(s, id)
    changes = run_changes(r, tiers, now)
    won = rewards(id, r, run_tier(s, id), tiers)

    final = %{s | active: Map.put(s.active, id, %{run | tier: tiers, area_fail_at: nil})}
    s = %{s | active: Map.delete(s.active, id)} |> put_record(id, changes)
    {over, after_result} = over_packets(s, run, now)

    {s,
     [update_packet(final, id, now), over] ++
       ended ++
       [result(id, :completed, tiers - 1)] ++
       after_result ++
       [save_record(id, changes) | won] ++
       [{:log, :info, "completed #{id} with #{tiers} tiers"}]}
  end

  # The state that says the run is over, and what goes after the result. The client draws the star of a
  # time-tiered challenge from its timer when Completed arrives (ChallengeTierAchieved,
  # ChallengeDisplay:UpdateActiveListItem), and the timer of a challenge that is over is its cooldown:
  # with half an hour there the star was one medal too high. So the time that was left on the run stands
  # there until the result is out.
  defp over_packets(s, run, now) do
    over = update_packet(s, run.id, now)

    if info(run.id).time_tiered do
      {:send, %ServerChallengeUpdate{challenges: [c]}} = over
      left = %{c | time_cooldown_dt: max(run.deadline - now, 0)}
      {{:send, %ServerChallengeUpdate{challenges: [left]}}, [over]}
    else
      {over, []}
    end
  end

  # A run that ends with a medal is completed with it, whatever ended it: for the timer, the area and
  # the raid group alike the client then says "Complete!" or "Achieved", plays the completed sound, and
  # does not list it as a failure (0x14048e2b0 cases 4, 5, 6 and 17; ChallengeLog:OnChallengeFail).
  # Without one it fails, with no cooldown (designed, player report 1078): the failed-challenge panel's
  # Retry button starts it again. The state goes before the result, as in `complete/5`.
  defp fail(s, id, reason, now, data \\ 0) do
    case s.active[id] do
      %{tier: tier} = run when tier >= 1 ->
        complete(s, run, tier, now, [result(id, reason, data)])

      run ->
        changes = %{failure_count: record(s, id).failure_count + 1, cooldown_until: nil}
        s = %{s | active: Map.delete(s.active, id)} |> put_record(id, changes)

        {s,
         back_in_area(s, run, now) ++
           [
             update_packet(s, id, now),
             result(id, reason, data),
             {:save, id, changes},
             {:log, :info, "failed #{id} (#{reason})"}
           ]}
    end
  end

  # The "out of bounds" line under the banner is hidden only when an activated challenge is drawn whose
  # area timer does not run (ChallengeDisplay:UpdateActiveListItem), so such a state goes ahead.
  defp back_in_area(s, %{area_fail_at: at} = run, now) when at != nil do
    s = %{s | active: Map.put(s.active, run.id, %{run | area_fail_at: nil})}
    [update_packet(s, run.id, now)]
  end

  defp back_in_area(_s, _run, _now), do: []

  @doc "Careful Descent fails if the player loses health to a fall during the attempt."
  def fall_damaged(%__MODULE__{} = s, now) do
    if active?(s, @careful_descent),
      do: fail(s, @careful_descent, :generic_fail, now, @careful_descent_objective),
      else: {s, []}
  end

  defp from_ms(ms), do: DateTime.from_unix!(ms, :millisecond)

  # -- the tick ---------------------------------------------------------------------------------

  @doc "The moments a run's clock or its area timer ends, of those within `ms` from `now`: each needs a tick of its own."
  @spec ends_within(t(), integer(), pos_integer()) :: [integer()]
  def ends_within(%__MODULE__{active: active}, now, ms) do
    for {_id, run} <- active, at <- [run.deadline, run.area_fail_at], is_integer(at), at > now, at <= now + ms, do: at
  end

  @doc """
  Once a second for every player in the zone: the cooldowns that have run out go, and the client is told. It
  keeps the OnCooldown bit of the last ServerChallengeUpdate (WildStar64.exe 0x14048ded0 is the only place that
  writes it), so a unit it offers only off cooldown (`starters/1`) would stay off until the next login.
  """
  @spec cooldowns_over(t(), integer()) :: {t(), list()}
  def cooldowns_over(%__MODULE__{} = s, now) do
    over =
      for {id, %{cooldown_until: until}} <- s.records, is_integer(until) and until <= now, do: id

    s = Enum.reduce(over, s, &put_record(&2, &1, %{cooldown_until: nil}))
    {s, for(id <- Enum.sort(over), not active?(s, id), do: update_packet(s, id, now))}
  end

  @doc """
  Once a second, and as a run's clock or area timer ends: timers (expiry: a run whose goal is reached by then
  completes; else TimerExpired, completed with the tiers reached or failed), the area (leaving: LeftAreaWarning and the area timer;
  its end: LeftArea, completed or failed likewise), a spell the challenge forbids, reaching a
  General challenge's indicator, share offers that timed out. `ctx` = `%{position, zones, spells, fall_pending?}`.
  """
  def tick(%__MODULE__{} = s, now, ctx) do
    {s, out} =
      Enum.reduce(Map.values(s.active), {s, []}, fn run, {s, out} ->
        info = info(run.id)

        cond do
          barred?(run.id, ctx) ->
            {s, more} = fail(s, run.id, :generic_fail, now)
            {s, out ++ more}

          now >= run.deadline ->
            {s, last} = if reached?(info, ctx), do: reached(s, run, info, now), else: {s, []}
            {s, more} = if active?(s, run.id), do: fail(s, run.id, :timer_expired, now), else: {s, []}
            {s, out ++ last ++ more}

          run.area_fail_at && now >= run.area_fail_at ->
            {s, more} = fail(s, run.id, :left_area, now)
            {s, out ++ more}

          not in_area?(info, ctx) and run.area_fail_at == nil ->
            run = %{run | area_fail_at: now + @area_fail_ms}
            s = %{s | active: Map.put(s.active, run.id, run)}
            {s, out ++ [update_packet(s, run.id, now), result(run.id, :left_area_warning)]}

          in_area?(info, ctx) and run.area_fail_at != nil ->
            run = %{run | area_fail_at: nil}
            s = %{s | active: Map.put(s.active, run.id, run)}
            {s, out ++ [update_packet(s, run.id, now), result(run.id, :left_area_warning)]}

          Map.get(info, :stops, []) != [] ->
            {s, more} = call_at_stops(s, run, info, now, ctx)
            {s, out ++ more}

          reached?(info, ctx) ->
            {s, more} = reached(s, run, info, now)
            {s, out ++ more}

          true ->
            {s, out}
        end
      end)

    expired =
      for {cid, %{id: id, at: at}} <- s.shares, now - at >= @share_timeout_ms, do: {cid, id}

    Enum.reduce(expired, {s, out}, fn {cid, id}, {s, out} ->
      {%{s | shares: Map.delete(s.shares, cid)},
       out ++
         [{:send, %BezgelorProtocol.Packets.World.ServerChallengeShareTimeout{challenge_id: id}}]}
    end)
  end

  # "Doing Things The Hard Way" (979 Dominion, 981 Exile): "Reach the Terraformer platform without using a Jetpack". The
  # jetpack of Mutually Assured Destruction puts its wearer under Spell4 44437, and three of the client's prerequisites
  # (19313, 19316, 19317: not under 44437 and in a trigger volume) fit its start and its goal, though no table we have
  # names them. That the pack bars the start is our reading of that text: a recording of the quest passes beside the
  # start place with the pack, and no challenge shows. That a pack taken during the run ends it is ours, from the
  # text (docs/design/designed-values.md, "Mutually Assured Destruction").

  defp barred?(id, ctx) when is_map_key(@barred_by, id),
    do: Map.fetch!(@barred_by, id) in Map.get(ctx, :spells, [])

  defp barred?(_id, _ctx), do: false

  # A race with stops (`race_stops/1`) counts each stop once in a run, in any order: the way since the last
  # check came within @reach_radius of it. A geyser's captured place is the low end of its rise, 16.3 m under
  # its top, which is at the ground (Spline2 16516 to 16535), hence the height.
  @stop_height 25.0

  defp call_at_stops(s, run, %{stops: stops}, now, %{position: {_, _, _} = to}) do
    from = Map.get(run, :from) || to
    called = Map.get(run, :called, MapSet.new())

    new =
      for stop <- stops,
          not MapSet.member?(called, stop),
          PassThrough.crossed?(from, to, stop, @reach_radius, @stop_height),
          into: MapSet.new(),
          do: stop

    run = Map.merge(run, %{from: to, called: MapSet.union(called, new)})
    s = %{s | active: Map.put(s.active, run.id, run)}
    if MapSet.size(new) > 0, do: progress(s, run.id, MapSet.size(new), now), else: {s, []}
  end

  defp call_at_stops(s, _run, _info, _now, _ctx), do: {s, []}

  # A player who stands at the finish has reached it, also at the tick that ends the clock.
  defp reached(s, run, info, now), do: progress(s, run.id, max(goal(info, run.tier) - run.count, 1), now)

  # The finish radius can be entered before the fall detector sees the landing.
  defp reached?(%{id: @careful_descent}, %{fall_pending?: true}), do: false

  # "Carry the Cassian Urn to the graveyard before time runs out": its indicator is its own start, the urn. The end of
  # the walk completes it (`challenge_id` of the route, `BezgelorWorld.Scripts.Escorts`).
  defp reached?(%{id: @urnest_request}, _ctx), do: false

  # "Land in the center of the pond after being fired out of the XAS Retrofitted Cannon": the cannon's script counts each
  # landing (`BezgelorWorld.Scripts.XasCannon`); being in the pond is none.
  defp reached?(%{id: @bulls_eye}, _ctx), do: false

  # "Consecutively mine Data Nodes from Darkwhisper's database without missing one": the script counts each hit.
  defp reached?(%{id: id}, _ctx) when id in @played_by_script, do: false

  # A General challenge with no target is reaching its indicator location (races, vistas), unless it
  # counts touches of its NPCs, uses of its reward pane's units or uses of the units that stand in for a
  # pane (`pane_counts?/1`).
  defp reached?(%{touch: [_ | _]}, _ctx), do: false

  defp reached?(%{type: @type_general, target: 0, indicator: loc} = info, %{
         position: {_, _, _} = p
       })
       when loc > 0 do
    if pane_counts?(info), do: false, else: at_indicator?(loc, p)
  end

  defp reached?(_info, _ctx), do: false

  defp at_indicator?(loc, p) do
    case BezgelorData.get_world_location(loc) do
      {:ok, wl} ->
        distance(p, {wl.position0, wl.position1, wl.position2}) <=
          max(wl.radius || 0.0, @reach_radius)

      _ ->
        false
    end
  end

  # A General challenge counts its reward pane's units (TargetGroup targetGroupIdRewardPane) when
  # its tiers are counts (not a time-tiered challenge's milliseconds) and its first tier has one.
  # With no target that is the rule for 13 challenges, from Frantic Field Medicine (112) to The
  # Price of Clean Energy (1114, whose script counts instead: `counts?/2`);
  # Pulp-Gulp Guzzler (666, time-tiered) and the three whose tier is
  # 0 (Grounding the Storm 743, Top of the World 753, Diagnostic Tests 1078) keep the indicator.
  # With a target that is not a cast spell, the pane counts as well (Help Wanted 708, Junk Collector
  # 674, Heart and Souls 742); a target that is a Spell4 is counted by its cast, and its pane is not
  # counted too, so one use is one count. Road Rage 263 is counted by its target too, for each creature
  # its hoverbike runs over (`{:run_over, spell4_id}`, `Zone.RunOver`).
  # A challenge with no pane that counts the units labelled with it or chosen for it stands here as if they
  # were its pane.
  defp pane_counts?(%{labelled: [_ | _]}), do: true
  # Nor does one whose target spell nothing casts wait for the cast (`pressed_pane?/1`).
  defp pane_counts?(%{pressed_pane: true}), do: true

  defp pane_counts?(
         %{
           type: @type_general,
           reward_pane: tg,
           time_tiered: false,
           tiers: [n | _]
         } = info
       )
       when tg > 0 and n > 0,
       do: info.target == 0 or not Map.get(info, :spell_target, false)

  defp pane_counts?(_info), do: false

  # -- sharing ----------------------------------------------------------------------------------

  @doc "A group member shared `id` (ServerChallengeShared): remembered until accepted, rejected or 30 s pass."
  def offered(%__MODULE__{} = s, id, sharer_guid, now) do
    if active?(s, id) or info(id) == nil do
      {s, []}
    else
      {%{s | shares: Map.put(s.shares, id, %{id: id, sharer: sharer_guid, at: now})},
       [
         {:send,
          %BezgelorProtocol.Packets.World.ServerChallengeShared{
            challenge_id: id,
            sharer_unit_id: sharer_guid
          }}
       ]}
    end
  end

  @doc "AcceptShared: start it (where the sharer is, without the start-location check)."
  def accept_shared(%__MODULE__{} = s, id, now, ctx) do
    case Map.pop(s.shares, id) do
      {nil, _} ->
        {s, []}

      {_offer, shares} ->
        activate(
          %{s | shares: shares},
          id,
          now,
          Map.merge(ctx, %{shared: true, force: false}) |> Map.put(:position, nil)
        )
    end
  end

  @doc "RejectShared."
  def reject_shared(%__MODULE__{} = s, id), do: {%{s | shares: Map.delete(s.shares, id)}, []}

  # -- GM ----------------------------------------------------------------------------------------

  @doc "Clear a cooldown (GM, portal)."
  def clear_cooldown(%__MODULE__{} = s, id, now) do
    s = put_record(s, id, %{cooldown_until: nil})
    {s, [update_packet(s, id, now), {:save, id, %{cooldown_until: nil}}]}
  end

  @doc "A summary for the portal and tests."
  def summary(%__MODULE__{} = s, now) do
    %{
      unlocked: for({id, %{unlocked: true}} <- s.records, do: id) |> Enum.sort(),
      active:
        Map.new(s.active, fn {id, r} ->
          {id,
           %{
             count: r.count,
             tier: r.tier,
             remaining_ms: max(r.deadline - now, 0),
             left_area: r.area_fail_at != nil
           }}
        end),
      records: s.records
    }
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
