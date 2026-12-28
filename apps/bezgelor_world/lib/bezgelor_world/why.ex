defmodule BezgelorWorld.Why do
  @moduledoc """
  The `/c why` chat command (docs/design/player-commands.md): one command that works out what the
  player is asking about and says, in plain words, why something does not work.

      /c why                  a target is selected: what we know about it (a quest giver whose quest
                            can't be taken, a creature that can't be attacked, a unit that can't
                            be used, a corpse with no loot for you).
                            No target: your quests nearby that can't be taken yet and your quests
                            that can't be handed in, each with the reason
      /c why 2                more about the second thing the last answer listed
      /c why <words>          a quest name first, then an ability, then an item you carry

  It uses the checks the server already has and invents none:

    * quests: `BezgelorWorld.Why.Quest` (the checks of `QuestLog.accept/3` and `complete/5`, and the
      Prerequisite.tbl evaluator through `BezgelorWorld.Why.Prereq`);
    * targets: `BezgelorWorld.Why.Target`;
    * units the player's quest state hides (`BezgelorWorld.Zone.VisibilityGates`): the target, or a
      quest unit nearby, "is hidden from you until ..." (`BezgelorWorld.Why.Hidden`);
    * abilities: `BezgelorWorld.Why.Ability` (learned, on the action bar, cooldown);
    * items: `BezgelorWorld.Why.Item` (the level, class, race and faction columns the server's
      `Marketplace.Rules.equippable_by?/5` reads).

  Where a condition's meaning is unknown in the semantic registry it says "a condition we don't
  fully understand yet". When nothing is wrong that the server can see, it says so and suggests
  `/c bug`.

  Pure over the zone snapshot (`BezgelorWorld.Zone.CommandHooks.snapshot/3`) and a small
  context: `run/3` returns `{lines, offered, meta}`; `offered` is the list `/c why <number>`
  refers to, `meta` what happened, for the event (`about`, `answer`, `quest_id`, `creature_id`).
  """

  alias BezgelorData.Store
  alias BezgelorWorld.BugReport.Context
  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}
  alias BezgelorWorld.Why.{Ability, Hidden, Item, Quest, Target}

  @max_list 6
  @max_candidates 5
  # Quests the overview checks: those offered by creatures this close.
  @nearby_range 120.0

  @type offered :: [%{kind: :take | :hand_in | :quest | :ability | :item, id: non_neg_integer()}]

  @doc "The lines `/c why help` shows."
  @spec help() :: [String.t()]
  def help do
    [
      "/c why explains why something does not work. Target a quest giver or creature and type /c why.",
      "With nothing targeted it lists the quests nearby you cannot take and the ones you cannot hand in.",
      "/c why <name> works for a quest, an ability or an item you carry. /c why <number> gives more detail.",
      "/c why quest [step] explains the quest you track, step by step (/c why quest <quest id> [step] for another). /c known lists problems we already know about in your quests.",
      "If nothing is wrong that I can see, type /c bug and tell us."
    ]
  end

  @doc """
  Answer `text` (what follows `/c why`) for the snapshot `snap`. `ctx`: `offered` (the list the last
  answer made), `item_ids` (the item ids the player carries; only read when an item might be meant).
  """
  @spec run(String.t(), map(), map()) :: {[String.t()], offered(), map()}
  def run(text, snap, ctx \\ %{}) do
    text = String.trim(text)

    cond do
      text == "" and snap.target != nil -> target(snap)
      text == "" -> overview(snap)
      match?({_, ""}, Integer.parse(text)) -> detail(String.to_integer(text), snap, ctx)
      true -> search(text, snap, ctx)
    end
  end

  # -- a target ------------------------------------------------------------------------------

  defp target(snap) do
    result = Target.explain(snap)
    result = %{result | findings: Hidden.findings(snap) ++ result.findings}
    level = if result.level, do: " (level #{result.level})", else: ""

    lines =
      case result.findings do
        [] ->
          ["#{result.name}#{level}: nothing is wrong that I can see.", nothing_wrong()]

        findings ->
          ["About #{result.name}#{level}:"] ++ (findings |> Enum.take(@max_list) |> Enum.map(&("- " <> &1.text)))
      end

    answer = answer_of(result.findings)
    creature_id = snap.target && snap.target.creature_id
    offered = for id <- Enum.uniq(result.quest_ids), do: %{kind: :quest, id: id}
    {lines, offered, %{about: :target, answer: answer, quest_id: List.first(result.quest_ids), creature_id: creature_id}}
  end

  defp answer_of(findings) do
    cond do
      Enum.any?(findings, &(&1.kind == :unknown)) -> :unknown_condition
      Enum.any?(findings, &(&1.kind == :blocked)) -> :blocked
      true -> :nothing_wrong
    end
  end

  # -- no target: the quests nearby --------------------------------------------------------------

  defp overview(snap) do
    take = cannot_take(snap) |> Enum.take(@max_list)
    hand_in = cannot_hand_in(snap) |> Enum.take(@max_list)
    offered = Enum.map(take, &%{kind: :take, id: &1.id}) ++ Enum.map(hand_in, &%{kind: :hand_in, id: &1.id})

    hidden = Enum.map(Hidden.findings(snap), & &1.text)

    cond do
      offered == [] and hidden == [] ->
        {["I do not see a quest nearby that you cannot take, or one you cannot hand in.",
          "Target a creature, or type /c why <quest, ability or item name>.", nothing_wrong()], [],
         %{about: :nothing_found, answer: :nothing_wrong, quest_id: nil, creature_id: nil}}

      # Only units the player's quest state hides: what each waits for.
      offered == [] ->
        {hidden ++ ["Target a creature, or type /c why <quest, ability or item name>.", nothing_wrong()], [],
         %{about: :hidden, answer: :blocked, quest_id: nil, creature_id: nil}}

      true ->
        take_lines =
          if take == [],
            do: [],
            else: ["Quests nearby you cannot take yet:"] ++ numbered(take, 0)

        hand_lines =
          if hand_in == [],
            do: [],
            else: ["Quests you cannot hand in yet:"] ++ numbered(hand_in, length(take))

        unknown? = Enum.any?(take ++ hand_in, & &1.unknown?)

        {take_lines ++ hand_lines ++ hidden ++ ["Type /c why <number> for more detail, or /c why <quest name>."], offered,
         %{about: :quest, answer: if(unknown?, do: :unknown_condition, else: :blocked), quest_id: List.first(offered).id, creature_id: nil}}
    end
  end

  defp numbered(entries, offset) do
    for {e, i} <- Enum.with_index(entries, offset + 1), do: "#{i}. #{Quest.quote_title(e.id)}: #{e.summary}"
  end

  # Quests offered by creatures close to the player that the player cannot take (and could, one day:
  # not the ones closed to them for good by faction, race or class). A creature the player's quest
  # state hides is not offering anything to them (`Why.Hidden` says what it waits for).
  defp cannot_take(snap) do
    hidden = Map.get(snap, :hidden) || MapSet.new()

    snap.nearby
    |> Enum.filter(&(&1.distance <= @nearby_range and not MapSet.member?(hidden, &1.guid)))
    |> Enum.flat_map(fn c -> for id <- Target.given_by(c.creature_id), do: {id, c.distance} end)
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.flat_map(fn {id, _distance} ->
      with false <- QuestLog.quest_state(snap.log, id) != nil,
           {:ok, reasons} <- Quest.blockers(id, snap),
           true <- Quest.blocked?(reasons),
           false <- Quest.identity_only?(reasons) do
        [%{id: id, summary: hd(reasons).text, unknown?: Enum.any?(reasons, &(&1.kind == :unknown))}]
      else
        _ -> []
      end
    end)
  end

  # Quests of the log whose receiver stands near the player but that are not finished.
  defp cannot_hand_in(snap) do
    near_ids = MapSet.new(snap.nearby, & &1.creature_id)

    snap.log
    |> QuestLog.active()
    |> Enum.sort_by(& &1.id)
    |> Enum.flat_map(fn quest ->
      with true <- quest.state == 1,
           true <- Enum.any?(Relations.receivers(quest.id), &MapSet.member?(near_ids, &1)),
           {:ok, {:objectives, [first | rest]}} <- Quest.hand_in(quest.id, snap) do
        [%{id: quest.id, summary: first <> if(rest == [], do: "", else: " (and #{length(rest)} more)"), unknown?: false}]
      else
        _ -> []
      end
    end)
  end

  # -- /c why <number> ---------------------------------------------------------------------------

  defp detail(number, snap, ctx) do
    case Enum.at(Map.get(ctx, :offered, []), number - 1) do
      nil ->
        {["There is no number #{number} in the last answer. Type /c why to see the list again."], Map.get(ctx, :offered, []),
         %{about: :nothing_found, answer: :not_found, quest_id: nil, creature_id: nil}}

      %{kind: kind, id: id} when kind in [:take, :hand_in, :quest] ->
        {lines, meta} = explain_quest(id, snap)
        {lines, Map.get(ctx, :offered, []), meta}

      %{kind: :ability, id: id} ->
        explain_ability(%{base_id: id, name: Context.ability_name(id) || "that ability", level: nil}, snap, Map.get(ctx, :offered, []))

      %{kind: :item, id: id} ->
        explain_item(%{item_id: id, name: Item.name(id) || "that item"}, snap, Map.get(ctx, :offered, []))
    end
  end

  # -- /c why <words> ------------------------------------------------------------------------------

  defp search(text, snap, ctx) do
    case quest_matches(text, snap) do
      [one] ->
        {lines, meta} = explain_quest(one.id, snap)
        {lines, [%{kind: :quest, id: one.id}], meta}

      [_ | _] = many ->
        shown = Enum.take(many, @max_candidates)

        lines =
          ["Which quest do you mean? Type /c why and a number:"] ++
            (shown |> Enum.with_index(1) |> Enum.map(fn {q, i} -> "#{i}. #{q.title}" end))

        {lines, Enum.map(shown, &%{kind: :quest, id: &1.id}), %{about: :quest, answer: :not_found, quest_id: nil, creature_id: nil}}

      [] ->
        search_abilities_items(text, snap, ctx)
    end
  end

  defp search_abilities_items(text, snap, ctx) do
    case Ability.find(text, snap) do
      [one | rest] ->
        if rest == [] or exact?(one.name, text), do: explain_ability(one, snap, []), else: pick_ability([one | rest])

      [] ->
        item_ids = (fn f -> if is_function(f, 0), do: f.(), else: f end).(Map.get(ctx, :item_ids, []))

        case Item.find(text, item_ids) do
          [] ->
            {["I could not find a quest, ability or item called \"#{String.slice(text, 0, 40)}\".",
              "Check the spelling, or target what you mean and type /c why. If you think something is wrong, type /c bug."], [],
             %{about: :nothing_found, answer: :not_found, quest_id: nil, creature_id: nil}}

          [one | rest] ->
            if rest == [] or exact?(one.name, text), do: explain_item(one, snap, []), else: pick_item([one | rest])
        end
    end
  end

  defp exact?(name, text), do: String.downcase(name) == String.downcase(String.trim(text))

  defp pick_ability(matches) do
    shown = Enum.take(matches, @max_candidates)

    {["Which ability do you mean? Type /c why and a number:"] ++
       (shown |> Enum.with_index(1) |> Enum.map(fn {a, i} -> "#{i}. #{a.name}" end)),
     Enum.map(shown, &%{kind: :ability, id: &1.base_id}), %{about: :ability, answer: :not_found, quest_id: nil, creature_id: nil}}
  end

  defp pick_item(matches) do
    shown = Enum.take(matches, @max_candidates)

    {["Which item do you mean? Type /c why and a number:"] ++
       (shown |> Enum.with_index(1) |> Enum.map(fn {a, i} -> "#{i}. #{a.name}" end)),
     Enum.map(shown, &%{kind: :item, id: &1.item_id}), %{about: :item, answer: :not_found, quest_id: nil, creature_id: nil}}
  end

  # Quests whose title contains the words; those in the player's log first, then those offered nearby.
  defp quest_matches(text, snap) do
    needle = String.downcase(text)

    if String.length(needle) < 3 do
      []
    else
      near = MapSet.new(snap.nearby, & &1.creature_id)

      Enum.filter(titles(), fn {_id, lower, _title} -> String.contains?(lower, needle) end)
      |> Enum.map(fn {id, lower, title} ->
        rank =
          {lower != needle, not Map.has_key?(snap.log.quests, id),
           not Enum.any?(Relations.givers(id), &MapSet.member?(near, &1)), String.length(lower)}

        {rank, %{id: id, title: title}}
      end)
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map(&elem(&1, 1))
      |> narrow(needle)
    end
  end

  # An exact title (or the only one in the log) settles it; otherwise the candidates are offered.
  defp narrow([first | _] = matches, needle) do
    cond do
      String.downcase(first.title) == needle -> [first]
      true -> matches
    end
  end

  defp narrow([], _), do: []

  # [{quest id, lowercase title, title}], read once.
  defp titles do
    key = {__MODULE__, :titles}

    case :persistent_term.get(key, nil) do
      nil ->
        list =
          for q <- Store.list(:quests),
              id = Map.get(q, :id) || Map.get(q, :ID),
              title = Context.quest_title(id),
              is_binary(title),
              title != "" do
            {id, String.downcase(title), title}
          end

        if list != [], do: :persistent_term.put(key, list)
        list

      list ->
        list
    end
  end

  # -- explaining one thing ----------------------------------------------------------------------

  @doc "The lines that explain one quest: why it cannot be taken, or why it cannot be handed in."
  @spec explain_quest(non_neg_integer(), map()) :: {[String.t()], map()}
  def explain_quest(quest_id, snap) do
    title = Quest.quote_title(quest_id)
    meta = %{about: :quest, quest_id: quest_id, creature_id: nil}
    quest = Map.get(snap.log.quests, quest_id)

    if quest && quest.state in [1, 2] do
      case Quest.hand_in(quest_id, snap) do
        {:ok, {:objectives, todo}} ->
          {["#{title} cannot be handed in yet. Still to do:" | Enum.map(todo, &("- " <> &1))], Map.merge(meta, %{answer: :blocked})}

        {:ok, {:far, []}} ->
          {["#{title} is finished. The one who takes it is not near you."],
           Map.merge(meta, %{answer: :blocked})}

        {:ok, {:far, names}} ->
          {["#{title} is finished. Hand it in to #{join(names)}, who is not near you."], Map.merge(meta, %{answer: :blocked})}

        {:ok, :nobody} ->
          {[
             "#{title} is finished, but there is nobody on this server to hand it in to. You can abandon it."
           ], Map.merge(meta, %{answer: :blocked})}

        {:ok, :communicator} ->
          {["#{title} is finished. Hand it in from your communicator.", nothing_wrong()],
           Map.merge(meta, %{answer: :nothing_wrong})}

        {:ok, {:ready, names}} ->
          {["#{title} is finished and nothing stops you from handing it in#{at(names)}.", nothing_wrong()], Map.merge(meta, %{answer: :nothing_wrong})}

        _ ->
          {["I could not look at #{title}."], Map.merge(meta, %{answer: :not_found})}
      end
    else
      take_lines(quest_id, title, snap, meta)
    end
  end

  defp take_lines(quest_id, title, snap, meta) do
    case Quest.blockers(quest_id, snap) do
      :error ->
        {["I do not know that quest."], Map.merge(meta, %{answer: :not_found})}

      {:ok, []} ->
        givers = Info.get(quest_id) |> giver_names(quest_id)

        {["Nothing stops you from taking #{title}." <> if(givers == "", do: "", else: " Talk to #{givers}."), nothing_wrong()],
         Map.merge(meta, %{answer: :nothing_wrong})}

      {:ok, reasons} ->
        if Quest.blocked?(reasons) do
          answer = if Enum.any?(reasons, &(&1.kind == :unknown)), do: :unknown_condition, else: :blocked
          {["You cannot take #{title} because:" | Enum.map(reasons, &("- " <> &1.text))], Map.merge(meta, %{answer: answer})}
        else
          # Only where the quest stands (already yours, already done) or where to stand.
          {Enum.map(reasons, &(capitalize(&1.text) <> ".")), Map.merge(meta, %{answer: :blocked})}
        end
    end
  end

  defp giver_names(_info, quest_id) do
    quest_id
    |> Relations.givers()
    |> Enum.map(fn id ->
      case BezgelorData.get_creature_with_name(id) do
        {:ok, %{name: name}} when name != "" -> name
        _ -> nil
      end
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.take(2)
    |> join()
  end

  defp explain_ability(match, snap, offered) do
    reasons = Ability.blockers(match, snap)
    meta = %{about: :ability, quest_id: nil, creature_id: nil}

    if reasons == [] do
      {["Nothing stops you from using #{match.name} that I can see.", nothing_wrong()], offered, Map.put(meta, :answer, :nothing_wrong)}
    else
      {["You cannot use #{match.name} because:" | Enum.map(reasons, &("- " <> &1.text))], offered, Map.put(meta, :answer, :blocked)}
    end
  end

  defp explain_item(match, snap, offered) do
    reasons = Item.blockers(match, snap)
    meta = %{about: :item, quest_id: nil, creature_id: nil}

    if reasons == [] do
      {["Nothing stops you from using #{match.name} that I can see.", nothing_wrong()], offered, Map.put(meta, :answer, :nothing_wrong)}
    else
      {["You cannot use #{match.name} because:" | Enum.map(reasons, &("- " <> &1.text))], offered, Map.put(meta, :answer, :blocked)}
    end
  end

  defp capitalize(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest
  defp capitalize(other), do: other

  defp nothing_wrong, do: "If it still does not work, type /c bug and tell us what you did."

  defp at([]), do: ""
  defp at(names), do: ": hand it in to #{join(names)}"

  defp join([]), do: ""
  defp join([one]), do: one
  defp join(many), do: Enum.join(Enum.drop(many, -1), ", ") <> " or " <> List.last(many)
end
