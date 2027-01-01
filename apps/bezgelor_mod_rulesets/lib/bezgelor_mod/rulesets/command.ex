defmodule BezgelorMod.Rulesets.Command do
  @moduledoc """
  `/c ruleset`:

  | Typed | What it does |
  |---|---|
  | `/c ruleset` | the rulesets offered, and the character's own |
  | `/c ruleset NAME` | the rules, the rewards and how it stands |
  | `/c ruleset NAME confirm` | take it on |
  | `/c ruleset NAME leave`, `... leave confirm` | what leaving means, and leaving |
  | `/c ruleset NAME top` | the leaderboard, of those who said they may be listed |
  | `/c ruleset public on`, `... off` | may this character be listed? |
  | `/c ruleset restore CHARACTER` | for staff (`characters.revive`): give a Hardcore run back |
  """

  alias Bezgelor.Module.{Api, Caller}
  alias BezgelorDb.Characters
  alias BezgelorMod.Rulesets

  alias BezgelorMod.Rulesets.{
    Beasts,
    Milestones,
    Rewards,
    Rules,
    Ruleset,
    Run,
    Runs,
    Store,
    Texts
  }

  @restore "characters.revive"
  @listed 10

  @doc "The lines answered to `/c ruleset args`."
  @spec run([String.t()], Caller.t()) :: [String.t()]
  def run(args, %Caller{} = caller) do
    case parse(args) do
      :list -> list(caller)
      {:public, wanted} -> public(wanted, caller)
      {:restore, name} -> restore(name, caller)
      {:unknown, words} -> ["There is no ruleset called #{words}. /c ruleset lists them."]
      {action, ruleset} -> act(action, ruleset, caller)
    end
  end

  @doc "What the words typed ask for."
  @spec parse([String.t()]) ::
          :list
          | {:public, :on | :off | nil}
          | {:restore, String.t()}
          | {:explain | :join | :ask_leave | :leave | :top, Ruleset.t()}
          | {:unknown, String.t()}
  def parse(args) do
    case Enum.map(args, &String.downcase/1) do
      [] -> :list
      ["public", "on"] -> {:public, :on}
      ["public", "off"] -> {:public, :off}
      ["public" | _] -> {:public, nil}
      ["restore" | _] -> {:restore, args |> tl() |> Enum.join(" ")}
      words -> about(words)
    end
  end

  defp about(words) do
    {action, name} =
      case Enum.reverse(words) do
        ["confirm", "leave" | name] -> {:leave, Enum.reverse(name)}
        ["leave" | name] -> {:ask_leave, Enum.reverse(name)}
        ["confirm" | name] -> {:join, Enum.reverse(name)}
        ["top" | name] -> {:top, Enum.reverse(name)}
        _ -> {:explain, words}
      end

    case Ruleset.named(name) do
      {:ok, ruleset} -> {action, ruleset}
      :error -> {:unknown, Enum.join(name, " ")}
    end
  end

  # -- Listing and explaining ------------------------------------------------------------------------------

  defp list(caller) do
    offered = Enum.filter(Ruleset.all(), &offered?/1)
    own = for run <- Runs.of(caller.character_id), line = status(run), do: line

    offers =
      if offered == [] do
        ["This server offers no rulesets to new characters."]
      else
        ["Rulesets are rules you can take on for a new character, up to level #{join_level()}:"] ++
          for(r <- offered, do: "#{r.name}: #{r.summary}") ++
          ["/c ruleset NAME says more, as in /c ruleset #{word(hd(offered))}."]
      end

    offers ++ if(own == [], do: [], else: ["This character: " <> Enum.join(own, "; ") <> "."])
  end

  # A run of a ruleset this version has not got says nothing.
  defp status(run) do
    if id = Ruleset.from_string(run.ruleset) do
      name = Ruleset.get(id).name

      case run.state do
        "active" -> name <> leaving(run)
        "finished" -> "#{name} (complete)"
        "fallen" -> String.trim("#{name} (fell #{Texts.fall(run)}") <> ")"
        "left" -> "#{name} (left)"
      end
    end
  end

  defp leaving(%{leave_at: nil}), do: ""
  defp leaving(%{leave_at: at}), do: " (leaving in #{minutes_until(at)})"

  defp minutes_until(at) do
    case max(ceil(DateTime.diff(at, DateTime.utc_now()) / 60), 1) do
      1 -> "a minute"
      n -> "#{n} minutes"
    end
  end

  defp act(:explain, ruleset, caller) do
    run = Runs.get(caller.character_id, ruleset.id)

    ["#{ruleset.name}: #{ruleset.summary}"] ++
      ruleset.rules ++
      numbers(ruleset.id, run) ++
      if(ruleset.finish_level,
        do: ["At level #{ruleset.finish_level} it is complete and the rules are lifted."],
        else: []
      ) ++ rewards(ruleset) ++ stands(ruleset, run, caller)
  end

  defp act(:join, ruleset, caller) do
    case refusal(ruleset, caller) do
      nil -> join(ruleset, caller)
      why -> [why]
    end
  end

  defp act(:ask_leave, ruleset, caller) do
    case Runs.get(caller.character_id, ruleset.id) do
      %Run{state: "active"} ->
        [
          "Leaving #{ruleset.name} is for good: this character cannot take it on again, nor earn the rest of its " <>
            "rewards. It keeps everything it has."
        ] ++
          wait(ruleset.id) ++ ["To leave: /c ruleset #{word(ruleset)} leave confirm"]

      _ ->
        [not_active(ruleset)]
    end
  end

  defp act(:leave, ruleset, caller) do
    cond do
      ruleset.id not in Store.active(caller.character_id) ->
        [not_active(ruleset)]

      ruleset.id == :hardcore and (not caller.in_world? or caller.dead? or caller.in_combat?) ->
        ["Hardcore cannot be left in combat, while dead or between two places."]

      true ->
        leave(ruleset, caller)
    end
  end

  defp act(:top, ruleset, _caller) do
    case leaders(ruleset) do
      [] ->
        ["Nobody is listed for #{ruleset.name} yet. /c ruleset public on lists this character."]

      leaders ->
        [
          "#{ruleset.name}:"
          | for({line, n} <- Enum.with_index(leaders, 1), do: "#{n}. #{line}")
        ]
    end
  end

  defp numbers(:hardcore, _run) do
    settings = Rulesets.settings_now()
    ["Close to your level means within #{settings.hardcore_level_range} levels."]
  end

  defp numbers(:slow_and_steady, _run) do
    settings = Rulesets.settings_now()

    [
      "A kill gives #{Rules.percent(settings.slow_kill_share)}% of its experience; a death costs " <>
        "#{Rules.percent(settings.slow_death_share)}% of the level."
    ]
  end

  defp numbers(:lunatic, run) do
    steps = if run, do: Runs.steps(run.id), else: %{}

    goals =
      for {key, goal} <- Milestones.goals() do
        "#{Rewards.earned_by(key)} #{min(Map.get(steps, key, 0), goal)} of #{goal}"
      end

    ["Milestones: " <> Enum.join(goals, ", ") <> "."]
  end

  defp numbers(:together_forever, _run) do
    settings = Rulesets.settings_now()

    [
      "A fellowship has room for #{settings.fellowship_size}. The founder can remove a member who has been away for " <>
        "#{settings.fellowship_absent_days} days."
    ]
  end

  defp numbers(_id, _run), do: []

  defp rewards(ruleset) do
    reward_line("Rewards", Rewards.list(ruleset)) ++
      reward_line("With #{Ruleset.names(ruleset.with)} as well", Rewards.combined(ruleset))
  end

  defp reward_line(_what, []), do: []

  defp reward_line(what, list) do
    rewards =
      Enum.map_join(list, "; ", fn {key, gifts} ->
        "#{Rewards.earned_by(key)}: #{Rewards.describe(gifts)}"
      end)

    ["#{what}: #{rewards}."]
  end

  defp stands(ruleset, nil, caller) do
    case refusal(ruleset, caller) do
      nil ->
        [
          "It can be taken on once, and leaving it is for good.",
          "To take it on: /c ruleset #{word(ruleset)} confirm"
        ]

      why ->
        [why]
    end
  end

  defp stands(_ruleset, run, _caller), do: ["This character: #{status(run)}."]

  # -- Taking one on ---------------------------------------------------------------------------------------

  @doc "Why the caller cannot take on the ruleset now, or nil."
  @spec refusal(Ruleset.t(), Caller.t()) :: String.t() | nil
  def refusal(ruleset, caller) do
    active = Store.active(caller.character_id)
    conflict = Rules.conflict(ruleset.id, active)

    cond do
      Runs.get(caller.character_id, ruleset.id) != nil ->
        had_it(ruleset)

      not offered?(ruleset) ->
        "#{ruleset.name} is not offered on this server."

      not caller.in_world? or caller.dead? ->
        "A ruleset is taken on alive and in the world."

      too_high?(ruleset.id, caller.level) ->
        "#{ruleset.name} is for characters #{until(ruleset.id)}."

      conflict != nil ->
        excludes(ruleset, conflict)

      true ->
        refusal_of(ruleset.id, caller)
    end
  end

  defp refusal_of(:hardcore, caller) do
    others = caller.group -- [caller.character_id | Store.mates(caller.character_id) || []]

    if Enum.any?(others, &(:hardcore not in Store.active(&1))),
      do: "Hardcore characters group only with each other: leave your group first."
  end

  defp refusal_of(:vagrant, caller) do
    case forbidden(Caller.worn(caller)) do
      [] ->
        nil

      items ->
        "A Vagrant wears only grey and white gear without runes. Take off first: " <>
          Enum.map_join(items, ", ", &Texts.item(&1.item_id)) <> "."
    end
  end

  defp refusal_of(_id, _caller), do: nil

  # What the character was made with may stay on until it is replaced.
  defp forbidden(worn) do
    case Enum.reject(worn, &Rules.plain?/1) do
      [] ->
        []

      items ->
        starting = starting_items()
        Enum.reject(items, &(&1.runes == 0 and MapSet.member?(starting, &1.item_id)))
    end
  end

  defp starting_items do
    for row <- BezgelorData.Store.get_all_character_creations(),
        {key, id} <- row,
        is_integer(id) and id > 0,
        String.starts_with?(to_string(key), "itemId"),
        into: MapSet.new(),
        do: id
  end

  defp join(ruleset, caller) do
    case Store.join(caller.character_id, ruleset.id, caller.level, data(ruleset.id, caller)) do
      {:ok, _run} ->
        Store.announce(
          ruleset.id,
          "#{ruleset.name}: welcome #{caller.name || "a new character"}.",
          caller.character_id
        )

        ["You have taken on #{ruleset.name}. Its rules apply from now on."] ++
          next(ruleset.id) ++ may_be_listed(caller)

      {:error, :had_it} ->
        [had_it(ruleset)]

      {:error, {:conflict, other}} ->
        [excludes(ruleset, other)]

      {:error, _} ->
        [sorry()]
    end
  end

  defp next(:together_forever),
    do: ["No kill gives experience until you have a fellowship: /c fellowship invite NAME"]

  defp next(_id), do: []

  @doc """
  What is kept with a run from its start. A Boaring Adventure hunts the beasts of the character's side, which a filter
  may not look up.
  """
  @spec data(Ruleset.id(), Caller.t()) :: map()
  def data(:boaring_adventure, caller) do
    case Characters.get_character(caller.character_id) do
      %{faction_id: faction} -> %{"side" => Beasts.side(faction)}
      nil -> %{}
    end
  end

  def data(_id, _caller), do: %{}

  # Only players who say yes are listed, and this is where they are asked.
  defp may_be_listed(caller) do
    if Runs.listed?(caller.character_id),
      do: ["This character is on the leaderboard. /c ruleset public off takes it off."],
      else: [
        "May this character be on the leaderboard? If so: /c ruleset public on. Until then it is not listed."
      ]
  end

  defp offered?(ruleset),
    do: Map.get(Rulesets.settings_now(), Ruleset.offer_key(ruleset.id)) == true

  defp join_level, do: Rulesets.settings_now().join_level

  defp too_high?(_id, level) when not is_integer(level), do: true
  defp too_high?(:lunatic, level), do: level > 1
  defp too_high?(_id, level), do: level > join_level()

  defp until(:lunatic), do: "of level 1"
  defp until(_id), do: "up to level #{join_level()}"

  @doc "What is said when something failed on the server."
  @spec sorry() :: String.t()
  def sorry, do: "That did not work, and nothing has changed. Please try again later."

  defp had_it(ruleset),
    do: "This character has taken on #{ruleset.name} already, and it can be had once."

  defp excludes(ruleset, other),
    do: "#{ruleset.name} cannot be combined with #{Ruleset.get(other).name}."

  # -- Leaving ---------------------------------------------------------------------------------------------

  defp leave(ruleset, caller) do
    minutes =
      if ruleset.id == :hardcore, do: Rulesets.settings_now().hardcore_leave_minutes, else: 0

    case Store.leave(caller.character_id, ruleset.id, caller.level, minutes) do
      :left ->
        [Texts.left(ruleset)]

      {:leaving, at} ->
        ["You leave #{ruleset.name} in #{minutes_until(at)}. A death before that still counts."]

      {:error, :not_active} ->
        [not_active(ruleset)]

      {:error, _} ->
        [sorry()]
    end
  end

  defp wait(:hardcore) do
    case Rulesets.settings_now().hardcore_leave_minutes do
      0 -> []
      n -> ["It takes effect after #{n} minutes, and a death before that still counts."]
    end
  end

  defp wait(_id), do: []

  defp not_active(ruleset), do: "This character is not under the rules of #{ruleset.name}."

  # -- The leaderboard -------------------------------------------------------------------------------------

  defp public(nil, caller) do
    if Runs.listed?(caller.character_id),
      do: ["This character may be listed. /c ruleset public off takes it off every leaderboard."],
      else: ["This character is not listed. /c ruleset public on puts it on the leaderboards."]
  end

  defp public(:on, caller) do
    Runs.list(caller.character_id, true)

    [
      "This character may be listed now, with its level and how its rulesets ended. /c ruleset public off takes it off."
    ]
  end

  defp public(:off, caller) do
    Runs.list(caller.character_id, false)
    ["This character is off every leaderboard, with what was listed before."]
  end

  # The highest level first, then the most steps toward a milestone, then who began first.
  defp leaders(ruleset) do
    runs = Runs.listed(BezgelorCore.Realm.id(), ruleset.id)
    ids = Enum.map(runs, & &1.character_id)
    names = Characters.names_by_id(ids)
    levels = Characters.levels(ids)
    steps = Runs.step_totals(Enum.map(runs, & &1.id))

    runs
    |> Enum.filter(&Map.has_key?(levels, &1.character_id))
    |> Enum.map(fn run ->
      level = run.ended_level || levels[run.character_id]
      {run, names[run.character_id], level, Map.get(steps, run.id, 0)}
    end)
    |> Enum.sort_by(fn {run, _name, level, steps} -> {-level, -steps, run.id} end)
    |> Enum.take(@listed)
    |> Enum.map(&leader/1)
  end

  defp leader({%{state: "fallen"} = run, name, _level, _steps}),
    do: "#{name} fell #{Texts.fall(run)}"

  defp leader({%{state: "finished"}, name, _level, _steps}), do: "#{name}, complete"

  defp leader({%{ruleset: "lunatic"}, name, _level, steps}),
    do: "#{name}, #{steps} toward the milestones"

  defp leader({_run, name, level, _steps}), do: "#{name}, level #{level}"

  # -- For staff -------------------------------------------------------------------------------------------

  defp restore(name, caller) do
    with {:may, true} <- {:may, Caller.can?(caller, @restore)},
         %{id: id, name: name} <- find(name) do
      case Store.restore(id, "account #{caller.account_id}") do
        :ok -> ["The Hardcore run of #{name} has been given back."]
        {:error, _} -> ["#{name} has no Hardcore run that ended in a fall."]
      end
    else
      {:may, false} -> ["Your account may not do that."]
      nil -> ["There is no character of that name."]
    end
  end

  defp find(""), do: nil
  defp find(name), do: Characters.get_character_by_name(name)

  # -- At login --------------------------------------------------------------------------------------------

  @doc "Remind a character that enters the world of the rules it is under."
  @spec greet(integer()) :: :ok
  def greet(character_id) do
    if Store.active(character_id) != [] do
      names =
        for %Run{state: "active"} = run <- Runs.of(character_id), line = status(run), do: line

      Api.tell(
        Rulesets.ctx(),
        character_id,
        "Your rulesets: #{Enum.join(names, ", ")}. /c ruleset NAME shows the rules."
      )
    end

    :ok
  end

  # The shortest way to type a ruleset's name.
  defp word(ruleset), do: ruleset.name |> String.split() |> hd() |> String.downcase()
end
