defmodule BezgelorWorld.Why.Hidden do
  @moduledoc """
  Units the player's quest state hides (`BezgelorWorld.Zone.VisibilityGates`), in plain words, for
  `/c why` (docs/design/player-commands.md): "Artemis Zin is hidden from you until you finish
  'The Elder Cube'".

  A unit's gate is a Prerequisite.tbl entry of quest conditions. `sentence/3` evaluates it with the
  server's evaluator (`BezgelorWorld.Spell.Prerequisite.trace/2`) on the player's quest log and says
  what would have to change for it to hold: "until" a step the player can still reach (take a quest,
  finish a step of it, finish it, hand it in), "while" a state that holds now (a quest already handed
  in). Of several ways to the same quest it names the nearest; of several things all needed, the
  furthest. A nested entry (OtherPrerequisite 11) is followed, and one that must *not* hold is
  turned round.

  `findings/1` reads the snapshot (`BezgelorWorld.Zone.CommandHooks.snapshot/3`): its `hidden` set
  (the units the player's gates hide), the target, and the quest units nearby.
  """

  alias BezgelorData.{Names, Tradeskills}
  alias BezgelorWorld.BugReport.Context
  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Why.Quest
  alias BezgelorWorld.Zone.VisibilityGates

  @equal 1
  @not_equal 2
  @max_depth 4
  @max_nearby 3

  @type_quest_state 6
  @type_other_prerequisite 11
  @type_objective_active 43
  @type_quest_objective 68
  @type_progress [22, 23, 33, 34, 35, 36]

  # How far along a quest a clause is, to keep the nearest (any of) or furthest (all of).
  @take 1
  @on_step 2
  @step_done 3
  @finished 4
  @handed_in 5

  # Comparisons turned round: Equal and NotEqual, > and <=, >= and <.
  @opposite %{1 => 2, 2 => 1, 3 => 6, 6 => 3, 4 => 5, 5 => 4}

  @doc """
  What `/c why` says about hidden units: the target when the player's gates hide it, and the quest
  units near the player that they hide (`[%{kind: :info | :blocked, text}]`).
  """
  @spec findings(map()) :: [map()]
  def findings(snap) do
    hidden = Map.get(snap, :hidden) || MapSet.new()

    if MapSet.size(hidden) == 0 do
      []
    else
      target = Map.get(snap, :target)
      target_guid = target && target.guid

      target_finding =
        if target_guid && MapSet.member?(hidden, target_guid) do
          case sentence(target.creature_id, target.name, snap.log) do
            nil -> []
            text -> [%{kind: :blocked, text: text}]
          end
        else
          []
        end

      nearby =
        snap.nearby
        |> Enum.filter(
          &(MapSet.member?(hidden, &1.guid) and &1.guid != target_guid and
              (quest_unit?(&1.creature_id) or VisibilityGates.designed?(&1.creature_id)))
        )
        |> Enum.uniq_by(& &1.creature_id)
        |> Enum.flat_map(fn c ->
          case sentence(c.creature_id, c.name, snap.log) do
            nil -> []
            text -> [%{kind: :info, text: text}]
          end
        end)
        |> Enum.uniq_by(& &1.text)
        |> Enum.take(@max_nearby)

      target_finding ++ nearby
    end
  end

  # A unit a quest uses: it gives or takes in a quest, or an objective's TargetGroup lists it.
  defp quest_unit?(creature_id) do
    BezgelorWorld.Why.Target.given_by(creature_id) != [] or
      BezgelorWorld.Why.Target.received_by(creature_id) != [] or
      Relations.target_groups(creature_id) != []
  end

  @doc """
  "<name> is hidden from you until ..." for a creature whose gate a player with quest log `log` does
  not meet, or nil (no gate the server applies, or the log meets it).
  """
  @spec sentence(non_neg_integer(), String.t() | nil, QuestLog.t()) :: String.t() | nil
  def sentence(creature_id, name, log) do
    with gate when is_integer(gate) <- VisibilityGates.gate(creature_id),
         false <- VisibilityGates.shown?(gate, log),
         {_, [_ | _]} = needs <- needed(gate, log, 0) do
      # A prop whose unit is its open look (the Levian Bay gate): hidden means shut.
      if VisibilityGates.shut_prop?(creature_id),
        do: "The #{name || "way"} stays shut for you #{render(needs)}.",
        else: "#{name || "It"} is hidden from you #{render(needs)}."
    else
      _ -> nil
    end
  end

  # -- what has to change ------------------------------------------------------------------------

  # For an entry that is not met: {:all | :any, clauses}, AND entries needing all of their failing
  # conditions, OR entries any.
  defp needed(_id, _log, depth) when depth > @max_depth, do: {:all, []}

  defp needed(id, log, depth) do
    case Prerequisite.trace(id, %{quests: log}) do
      {:ok, flags, results} ->
        failing = for {c, verdict} <- results, verdict != true, do: make_true(c, log, depth)
        {if(Bitwise.band(flags, 1) == 1, do: :any, else: :all), failing}

      :error ->
        {:all, []}
    end
  end

  # For an entry that is met and must not be: an AND entry fails when any of its conditions does,
  # an OR entry when all of them do.
  defp undone(id, log, depth) do
    case Prerequisite.trace(id, %{quests: log}) do
      {:ok, flags, results} when depth <= @max_depth ->
        holding = for {c, true} <- results, do: make_true(opposite(c), log, depth)
        {if(Bitwise.band(flags, 1) == 1, do: :all, else: :any), holding}

      _ ->
        {:all, []}
    end
  end

  defp make_true({@type_other_prerequisite, @not_equal, id, _v}, log, depth),
    do: undone(id, log, depth + 1)

  defp make_true({@type_other_prerequisite, _cmp, id, _v}, log, depth),
    do: needed(id, log, depth + 1)

  defp make_true({@type_quest_state, cmp, quest_id, value}, log, _depth) do
    state = state(log, quest_id)
    title = Quest.quote_title(quest_id)

    case {cmp, value} do
      {@equal, 0} -> {:while, nil, quest_id, holding_text(state, title)}
      {@equal, 1} when state == 0 -> {:until, @take, quest_id, "you take #{title}"}
      {@equal, 1} -> {:while, nil, quest_id, holding_text(state, title)}
      {@equal, 2} when state == 3 -> {:while, nil, quest_id, "you have handed in #{title}"}
      {@equal, 2} -> {:until, @finished, quest_id, "you finish #{title}"}
      {@equal, 3} -> {:until, @handed_in, quest_id, "you hand in #{title}"}
      {@not_equal, 0} -> {:until, @take, quest_id, "you take #{title}"}
      {@not_equal, 1} -> {:until, @finished, quest_id, "you finish #{title}"}
      {@not_equal, 2} -> {:until, @handed_in, quest_id, "you hand in #{title}"}
      {@not_equal, _} -> {:while, nil, quest_id, "you have handed in #{title}"}
      _ -> unknown()
    end
  end

  defp make_true({@type_quest_objective, @equal, quest_id, index}, _log, _depth),
    do: {:until, @step_done, quest_id, "you finish #{step(quest_id, index)}"}

  defp make_true({@type_quest_objective, @not_equal, quest_id, index}, _log, _depth),
    do: {:while, nil, quest_id, "you have done #{step(quest_id, index)}"}

  defp make_true({@type_objective_active, @equal, quest_id, index}, log, _depth) do
    if QuestLog.objective_complete?(log, quest_id, index),
      do: {:while, nil, quest_id, "you have done #{step(quest_id, index)}"},
      else: {:until, @on_step, quest_id, "you reach #{step(quest_id, index)}"}
  end

  defp make_true({@type_objective_active, @not_equal, quest_id, index}, _log, _depth),
    do: {:until, @step_done, quest_id, "you finish #{step(quest_id, index)}"}

  defp make_true({type, cmp, quest_id, _value}, _log, _depth) when type in @type_progress do
    index = Enum.find_index(@type_progress, &(&1 == type))

    if cmp in [1, 3, 4],
      do: {:until, @step_done, quest_id, "you make progress on #{step(quest_id, index)}"},
      else: {:while, nil, quest_id, "you have made progress on #{step(quest_id, index)}"}
  end

  defp make_true(_condition, _log, _depth), do: unknown()

  defp unknown, do: {:until, nil, nil, "a condition we don't fully understand yet"}

  defp opposite({type, cmp, object, value}),
    do: {type, Map.get(@opposite, cmp, cmp), object, value}

  defp holding_text(3, title), do: "you have handed in #{title}"
  defp holding_text(2, title), do: "you have finished #{title}"
  defp holding_text(_state, title), do: "#{title} is in your quest log"

  # The client's state: a quest not taken, or Botched, Mentioned, Abandoned or Ignored, is 0.
  defp state(log, quest_id) do
    case QuestLog.quest_state(log, quest_id) do
      s when s in [1, 2, 3] -> s
      _ -> 0
    end
  end

  # "\"Kill 3 Yetis\" in 'Title'", or "step 2 of 'Title'".
  defp step(quest_id, index) do
    title = Quest.quote_title(quest_id)

    with {:ok, info} <- Info.get(quest_id),
         %{id: objective_id} <- Enum.at(info.objectives, index),
         text when is_binary(text) and text != "" <- Context.objective_text(objective_id) do
      "\"#{plain(text)}\" in #{title}"
    else
      _ -> "step #{index + 1} of #{title}"
    end
  end

  # The tracker's text without its markup: `$(creature=26072)` and `$creature=53147` become the
  # creature's name (`$p(...)` its possessive), `$(item=6998)` and `$m(schematic=5707)` the item's (a
  # schematic is named by what it makes), other `$...(...)` tokens and `<text ...>` tags go.
  @doc "Quest tracker text without its markup (creature, item and schematic tokens become names). Also used by `Why.Objective`."
  @spec plain(String.t()) :: String.t()
  def plain(text) do
    text
    |> then(
      &Regex.replace(~r/\$(\w?)\(creature=(\d+)\)|\$creature=(\d+)/, &1, fn _, form, id, bare ->
        name = creature_name(String.to_integer(if id == "", do: bare, else: id))
        if form == "p", do: name <> "'", else: name
      end)
    )
    |> then(
      &Regex.replace(~r/\$\w?\((item|schematic)=(\d+)\)/, &1, fn _, kind, id ->
        item_name(kind, String.to_integer(id))
      end)
    )
    |> then(&Regex.replace(~r/\$\w*\([^)]*\)/, &1, ""))
    |> then(&Regex.replace(~r/<\/?text[^>]*>/, &1, ""))
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  defp creature_name(id) do
    case BezgelorData.get_creature_with_name(id) do
      {:ok, %{name: name}} when is_binary(name) and name != "" -> name
      _ -> "someone"
    end
  end

  defp item_name("schematic", id) do
    case Tradeskills.schematic(id) do
      %{item2IdOutput: item_id} -> item_name("item", item_id)
      nil -> "an item"
    end
  end

  defp item_name("item", id), do: Names.text(Names.text_id(:item, id)) || "an item"

  # -- words -----------------------------------------------------------------------------------

  defp render(needs) do
    {joiner, items} = flatten(needs)
    word = if joiner == :any, do: " or ", else: " and "

    # Any one will do: a step the player can still reach says enough.
    items =
      if joiner == :any and Enum.any?(items, &match?({:until, _, _, _}, &1)),
        do: Enum.reject(items, &match?({:while, _, _, _}, &1)),
        else: items

    items
    |> nearest_per_quest(joiner)
    |> Enum.chunk_by(&kind/1)
    |> Enum.map_join(word, fn [first | _] = run ->
      case kind(first) do
        :group -> Enum.map_join(run, word, &render/1)
        k -> "#{k} " <> Enum.map_join(run, word, &elem(&1, 3))
      end
    end)
  end

  # A nested group with the same joiner, or with one thing in it, joins its parent's list.
  defp flatten({joiner, items}) do
    {joiner,
     Enum.flat_map(items, fn
       {j, _} = group when j in [:any, :all] ->
         case flatten(group) do
           {^joiner, inner} -> inner
           {_, [one]} -> [one]
           {_, []} -> []
           other -> [other]
         end

       leaf ->
         [leaf]
     end)}
  end

  defp kind({:until, _, _, _}), do: "until"
  defp kind({:while, _, _, _}), do: "while"
  defp kind({joiner, _}) when joiner in [:any, :all], do: :group

  # Of several "until" clauses about one quest, the nearest when any will do, the furthest when all
  # are needed; groups with nothing in them go.
  defp nearest_per_quest(items, joiner) do
    pick = if joiner == :any, do: &Enum.min_by/2, else: &Enum.max_by/2

    {ranked, rest} =
      Enum.split_with(
        items,
        &match?({:until, rank, quest, _} when is_integer(rank) and is_integer(quest), &1)
      )

    kept =
      ranked
      |> Enum.group_by(&elem(&1, 2))
      |> Enum.map(fn {_quest, clauses} -> pick.(clauses, &elem(&1, 1)) end)
      |> MapSet.new()

    items
    |> Enum.filter(fn item -> item in rest or MapSet.member?(kept, item) end)
    |> Enum.reject(&match?({_, []}, &1))
    |> Enum.uniq()
  end
end
