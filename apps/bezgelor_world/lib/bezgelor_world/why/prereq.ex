defmodule BezgelorWorld.Why.Prereq do
  @moduledoc """
  A Prerequisite.tbl entry in plain words, for `/c why` (docs/design/player-commands.md).

  `explain/3` evaluates the entry with the server's own evaluator
  (`BezgelorWorld.Spell.Prerequisite.trace/2`, the one quest acceptance uses) and turns each
  condition that fails into a sentence: "needs level 6", "finish 'Reporting for Duty' first",
  "Dominion only". It adds no rule of its own: a condition the evaluator cannot decide
  (`:unhandled`: a type it has no rule for) is never guessed at; it is reported as

      a condition we don't fully understand yet

  with the client's own failure wording in quotes when the semantic registry
  (`apps/bezgelor_data/priv/semantics/prerequisites.json`) has one for the type.

  A type the evaluator decides but that has no sentence here is reported as known, in the
  client's own failure wording (`the game says "..."`) when the registry has one.

  A reason is `%{kind: :known | :unknown, text: String.t()}`; `[]` means the entry is met.
  """

  alias BezgelorWorld.Spell.Prerequisite

  @races %{
    1 => "Human",
    2 => "Cassian",
    3 => "Granok",
    4 => "Aurin",
    5 => "Draken",
    12 => "Mechari",
    13 => "Chua",
    16 => "Mordesh"
  }
  @classes %{
    1 => "Warrior",
    2 => "Engineer",
    3 => "Esper",
    4 => "Medic",
    5 => "Stalker",
    7 => "Spellslinger"
  }
  @factions %{166 => "Dominion", 167 => "Exile"}
  @paths %{0 => "Soldier", 1 => "Settler", 2 => "Scientist", 3 => "Explorer"}

  @equal 1
  @not_equal 2

  @world_type_names %{
    0 => "the open world",
    2 => "a housing area",
    3 => "a battleground",
    5 => "a housing area",
    6 => "an adventure",
    7 => "a warplot",
    8 => "a warplot",
    9 => "a raid",
    11 => "a dungeon"
  }
  @greater 3
  @greater_or_equal 4
  @less 5
  @less_or_equal 6
  @max_depth 3

  @doc "The class names (shared with `BezgelorWorld.Why.Quest`)."
  def class_name(id), do: Map.get(@classes, id, "another class")

  @doc "The race names."
  def race_name(id), do: Map.get(@races, id, "another race")

  @doc "The faction names (Faction2 166 and 167)."
  def faction_name(id), do: Map.get(@factions, id, "another faction")

  @doc "The reasons entry `id` is not met for `unit`: `[]` when it is (or `id` is 0)."
  @spec explain(non_neg_integer() | nil, map(), non_neg_integer()) :: [map()]
  def explain(id, unit, depth \\ 0)
  def explain(id, _unit, _depth) when id in [0, nil], do: []

  def explain(_id, _unit, depth) when depth > @max_depth,
    do: [unknown("a condition inside a condition inside a condition")]

  def explain(id, unit, depth) do
    if Prerequisite.met?(id, unit) do
      []
    else
      case Prerequisite.trace(id, unit) do
        {:ok, flags, results} -> reasons(Bitwise.band(flags, 1), results, unit, depth)
        :error -> [unknown("a condition that is missing from the game's data")]
      end
    end
  end

  # AND: every failing condition is a reason. OR: nothing held, so "one of" them is needed.
  defp reasons(0, results, unit, depth),
    do: for({c, verdict} <- results, verdict != true, r <- one(c, verdict, unit, depth), do: r)

  defp reasons(1, results, unit, depth) do
    all = for {c, verdict} <- results, verdict != true, do: one(c, verdict, unit, depth)

    case all do
      [single] -> single
      many -> [merge_or(Enum.concat(many))]
    end
  end

  defp merge_or(reasons) do
    kind = if Enum.any?(reasons, &(&1.kind == :unknown)), do: :unknown, else: :known
    %{kind: kind, text: "one of these: " <> Enum.map_join(reasons, "; or ", & &1.text)}
  end

  # -- one condition ---------------------------------------------------------------------

  defp one({type, _cmp, _obj, _val} = c, :unhandled, _unit, _depth), do: [unknown_type(type, c)]
  defp one(c, false, unit, depth), do: describe(c, unit, depth)

  # OtherPrerequisite: the nested entry decides.
  defp describe({11, @not_equal, _id, _v}, _unit, _depth),
    do: [known("something you have already done or have blocks this")]

  defp describe({11, _cmp, id, _v}, unit, depth), do: explain(id, unit, depth + 1) |> or_unknown()

  defp describe({1, cmp, _obj, value}, _unit, _depth), do: [known(level_text(cmp, value))]

  defp describe({2, cmp, _obj, value}, _unit, _depth),
    do: [
      known(
        if(cmp == @not_equal,
          do: "not for #{race_name(value)}s",
          else: "#{race_name(value)} only"
        )
      )
    ]

  defp describe({3, cmp, _obj, value}, _unit, _depth),
    do: [
      known(
        if(cmp == @not_equal,
          do: "not for #{class_name(value)}s",
          else: "#{class_name(value)} only"
        )
      )
    ]

  defp describe({type, cmp, _obj, value}, _unit, _depth) when type in [243, 250],
    do: [
      known(
        if(cmp == @not_equal,
          do: "not for the #{faction_name(value)}",
          else: "#{faction_name(value)} only"
        )
      )
    ]

  defp describe({52, cmp, _obj, value}, _unit, _depth),
    do: [
      known(
        if(cmp == @not_equal,
          do: "not for the #{Map.get(@paths, value, "another")} path",
          else: "#{Map.get(@paths, value, "another")} path only"
        )
      )
    ]

  defp describe({6, cmp, quest_id, value}, _unit, _depth),
    do: [known(quest_state_text(cmp, quest_id, value))]

  # QuestObjective (68): a step of the quest is done (the client words it "Quest objective requirement not met").
  defp describe({68, @not_equal, quest_id, _index}, _unit, _depth),
    do: [known("you must not have done that step of #{quote_title(quest_id)}")]

  defp describe({68, _cmp, quest_id, _index}, _unit, _depth),
    do: [known("finish #{quote_title(quest_id)} first")]

  # QuestObjective0-5 progress (22, 23, 33-36): some progress on a step of the quest.
  defp describe({type, _cmp, quest_id, _v}, _unit, _depth) when type in [22, 23, 33, 34, 35, 36],
    do: [known("needs progress on #{quote_title(quest_id)}")]

  defp describe({28, cmp, _obj, _v}, _unit, _depth),
    do: [known(if(cmp == @not_equal, do: "cannot be done in combat", else: "only in combat"))]

  defp describe({109, cmp, world_id, _v}, _unit, _depth) do
    name = world_name(world_id)
    [known(if(cmp == @not_equal, do: "not in #{name}", else: "only in #{name}"))]
  end

  # WorldType (240): the World.type of the player's world (11 dungeon, 9 raid, 6 adventure, 3 battleground,
  # 7 and 8 warplots, 2 and 5 housing, 0 the open world).
  defp describe({240, cmp, world_type, _v}, _unit, _depth) do
    kind = Map.get(@world_type_names, world_type, "this kind of place")
    [known(if(cmp == @not_equal, do: "not in #{kind}", else: "only in #{kind}"))]
  end

  # InSubZone (26): the player is in WorldZone `value` or inside it (the client's failure text is "Incorrect zone").
  defp describe({26, cmp, _obj, zone_id}, _unit, _depth) do
    name = zone_name(zone_id)
    [known(if(cmp == @not_equal, do: "not in #{name}", else: "only in #{name}"))]
  end

  defp describe({214, cmp, spell_base_id, _v}, _unit, _depth) do
    name =
      BezgelorWorld.BugReport.Context.ability_name(spell_base_id) || "an ability you do not have"

    [
      known(
        if(cmp == @not_equal, do: "you must not know #{name}", else: "you need to know #{name}")
      )
    ]
  end

  # Type 7 compares the achievement's completion (1 or 0) with `value` (Spell.Prerequisite).
  defp describe({7, cmp, _id, v}, _unit, _depth),
    do: [
      known(
        if((cmp == @not_equal and v == 1) or (cmp != @not_equal and v == 0),
          do: "you must not have a certain achievement",
          else: "needs a certain achievement"
        )
      )
    ]

  defp describe({type, cmp, _obj, _v}, _unit, _depth) when type in [15, 50],
    do: [
      known(
        if(cmp == @not_equal,
          do: "cannot be done while a certain effect is on you",
          else: "needs a certain effect on you"
        )
      )
    ]

  defp describe({19, _cmp, _obj, _v}, _unit, _depth),
    do: [known("needs more skill in a tradeskill")]

  defp describe({116, cmp, _obj, _v}, _unit, _depth),
    do: [
      known(
        if(cmp == @not_equal, do: "cannot be done while stealthed", else: "only while stealthed")
      )
    ]

  defp describe({type, cmp, _obj, _v}, _unit, _depth) when type in [117, 118],
    do: [
      known(
        if(cmp == @not_equal,
          do: "not while a certain event is running",
          else: "only during a certain event"
        )
      )
    ]

  defp describe({288, cmp, _obj, _v}, _unit, _depth),
    do: [
      known(
        if(cmp == @not_equal,
          do: "you must not own a certain title",
          else: "needs a certain title"
        )
      )
    ]

  defp describe({73, _cmp, _obj, _v}, _unit, _depth),
    do: [known("needs more (or less) of one of your resources, such as focus")]

  # PathEpisode (53): the player's current path episode.
  defp describe({53, cmp, _obj, episode_id}, _unit, _depth),
    do: [
      known(
        if(cmp == @not_equal,
          do: "not during the path episode #{episode_name(episode_id)}",
          else: "only during the path episode #{episode_name(episode_id)}"
        )
      )
    ]

  # PathMissionCountInEpisode (61): missions done in an episode (0: the player's current one).
  defp describe({61, cmp, episode_id, value}, _unit, _depth),
    do: [known(mission_count_text(cmp, value, episode_id))]

  # A handled type with no sentence of its own above: the server decided it, so the reason is
  # known; the client's own failure wording, when the registry has one, says what it is.
  defp describe({type, _cmp, _obj, _v} = c, _unit, _depth) do
    case client_wording(type) do
      nil -> [unknown_type(type, c)]
      wording -> [known("the game says \"#{wording}\"")]
    end
  end

  defp or_unknown([]), do: [unknown("a condition we don't fully understand yet")]
  defp or_unknown(reasons), do: reasons

  # -- sentences --------------------------------------------------------------------------

  defp level_text(@greater_or_equal, value), do: "needs level #{value}"
  defp level_text(@equal, value), do: "only at level #{value}"
  defp level_text(@greater, value), do: "needs a level above #{value}"
  defp level_text(@less, value), do: "only below level #{value}"
  defp level_text(@less_or_equal, value), do: "only up to level #{value}"
  defp level_text(@not_equal, value), do: "not at level #{value}"
  defp level_text(_cmp, value), do: "needs level #{value}"

  # QuestState: a quest the player does not have is state 0 (Accepted 1, Achieved 2, Completed 3).
  defp quest_state_text(cmp, quest_id, value) do
    title = quote_title(quest_id)

    case {cmp, value} do
      {@equal, 0} -> "you must not have started #{title}"
      {@not_equal, 0} -> "start #{title} first"
      {@equal, 1} -> "needs #{title} in progress"
      {@equal, 2} -> "needs #{title} finished but not handed in"
      {@equal, 3} -> "finish #{title} first"
      {@not_equal, 3} -> "you must not have finished #{title}"
      {@not_equal, _} -> "not while #{title} is in that state"
      _ -> "finish #{title} first"
    end
  end

  defp mission_count_text(cmp, value, episode_id) do
    episode = if episode_id == 0, do: "of your current path episode", else: "of the path episode #{episode_name(episode_id)}"
    missions = if value == 1, do: "mission", else: "missions"

    case cmp do
      @greater_or_equal -> "needs #{value} #{missions} #{episode} done"
      @greater -> "needs more than #{value} #{missions} #{episode} done"
      @equal -> "needs exactly #{value} #{missions} #{episode} done"
      @not_equal -> "not with #{value} #{missions} #{episode} done"
      @less -> "only with fewer than #{value} #{missions} #{episode} done"
      @less_or_equal -> "only with at most #{value} #{missions} #{episode} done"
      _ -> "needs #{value} #{missions} #{episode} done"
    end
  end

  defp episode_name(episode_id) do
    with %{localizedTextIdName: text_id} when is_integer(text_id) and text_id > 0 <-
           BezgelorData.Paths.episode(episode_id),
         {:ok, name} <- BezgelorData.get_text(text_id) do
      "'#{name}'"
    else
      _ -> "#{episode_id}"
    end
  end

  defp quote_title(quest_id) do
    case BezgelorWorld.BugReport.Context.quest_title(quest_id) do
      nil -> "a quest"
      title -> "'#{title}'"
    end
  end

  defp zone_name(zone_id) do
    with {:ok, %{name_text_id: text_id}} when is_integer(text_id) and text_id > 0 <-
           BezgelorData.Store.get(:zones, zone_id),
         {:ok, name} <- BezgelorData.get_text(text_id) do
      name
    else
      _ -> "a certain zone"
    end
  end

  defp world_name(world_id) do
    case BezgelorData.Store.get_world(world_id) do
      {:ok, %{localizedTextIdName: text_id}} when is_integer(text_id) and text_id > 0 ->
        case BezgelorData.get_text(text_id) do
          {:ok, name} -> name
          _ -> "a certain place"
        end

      _ ->
        "a certain place"
    end
  end

  defp known(text), do: %{kind: :known, text: text}
  defp unknown(text), do: %{kind: :unknown, text: text}

  defp unknown_type(type, _condition) do
    case client_wording(type) do
      nil ->
        unknown("a condition we don't fully understand yet")

      wording ->
        unknown("a condition we don't fully understand yet (the game words it \"#{wording}\")")
    end
  end

  # The client's own failure text for a type, when the registry has one (hypothesis entries quote it
  # in the meaning; an entry whose meaning is settled keeps it in its PrerequisiteType.tbl evidence).
  defp client_wording(type) do
    with %{"meaning" => meaning} = value <- registry_value(type),
         [_, text] <-
           Regex.run(~r/failure text says: '([^']+)'/, meaning) ||
             Enum.find_value(Map.get(value, "evidence", []), fn e ->
               Regex.run(~r/^failure text: '([^']+)'/, Map.get(e, "note") || "")
             end) do
      text
    else
      _ -> nil
    end
  end

  defp registry_value(type) do
    key = {__MODULE__, :registry}

    values =
      case :persistent_term.get(key, nil) do
        nil ->
          path = :bezgelor_data |> :code.priv_dir() |> Path.join("semantics/prerequisites.json")

          values =
            with {:ok, text} <- File.read(path),
                 {:ok, %{"values" => values}} <- Jason.decode(text),
                 do: values,
                 else: (_ -> %{})

          :persistent_term.put(key, values)
          values

        values ->
          values
      end

    Map.get(values, to_string(type))
  end
end
