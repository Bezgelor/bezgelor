defmodule BezgelorWorld.Why.Objective do
  @moduledoc """
  "Why isn't this working?" for a quest and its steps (`/c why quest <id> [step]`, the Field Kit's
  `why.quest`; docs/design/player-commands.md, docs/design/field-kit.md).

  For each step (objective) of the quest, in plain words:

    * **what it counts** (defeating, using or talking to which creatures; an item in your bags;
      reaching the marked place; the waves of a quest holdout; arriving in a zone), from the same rules that advance it
      (`BezgelorWorld.Quest.ObjectiveRules`, `BezgelorWorld.TeleportShortcuts.objective_creatures/1`);
    * **what it is still waiting for**: how many are left, or the earlier step it follows
      (`QuestLog.can_update?/4`), or that it finishes with the others (`Info.undriven?/1`);
    * **the units involved and where they are**: near you, hidden from you by your quest state
      until something happens (`BezgelorWorld.Why.Hidden`), elsewhere in this area, all defeated
      for now, only in another world, or nowhere we know of (no spawn);
    * **what blocks it**, when something does (no spawn anywhere, all hidden);
    * the quest's **known issues** (`BezgelorWorld.BugReport.KnownIssues`).

  A quest the player does not have says why they cannot take it (`BezgelorWorld.Why.Quest`); a
  finished one where to hand it in.

  Internals (objective ids and types, creature ids, counts) are kept out of the player's text
  and go into `details`, which only testers are shown.

  Pure over the zone snapshot (`BezgelorWorld.Zone.CommandHooks.snapshot/3`) with the `counts`
  of `creature_ids/2` (`PlayerCommands.snapshot(session, count: ids)`). `opts`: `:known` (the
  quest's known issues, `KnownIssues.for_quests/2`), `:spawn_worlds` (tests: replaces
  `TeleportShortcuts.spawn_worlds/1`), `:creatures` (tests: replaces
  `TeleportShortcuts.objective_creatures/1`).
  """

  alias BezgelorData.{Names, Store}
  alias BezgelorWorld.BugReport.{Context, KnownIssues}
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, ZoneAbilities}
  alias BezgelorWorld.TeleportShortcuts
  alias BezgelorWorld.Why.{Hidden, Item, Quest}

  @accepted 1
  @achieved 2
  @completed 3
  @max_units 4
  @kinds [kill: "defeat", activate: "use", interact: "talk to"]

  @doc "The creatures a quest's steps (or one step) count: what the snapshot should count."
  @spec creature_ids(non_neg_integer(), non_neg_integer() | nil, keyword()) :: [non_neg_integer()]
  def creature_ids(quest_id, index, opts \\ []) do
    case Info.get(quest_id) do
      {:ok, info} ->
        info
        |> steps(index)
        |> Enum.flat_map(fn {o, _i} -> creatures(o, opts) end)
        |> Enum.uniq()

      :error ->
        []
    end
  end

  defp steps(info, nil), do: Enum.with_index(info.objectives)

  defp steps(info, index),
    do: info.objectives |> Enum.with_index() |> Enum.filter(&(elem(&1, 1) == index))

  defp creatures(objective, opts) do
    fun = Keyword.get(opts, :creatures, &TeleportShortcuts.objective_creatures/1)
    fun.(objective)
  end

  @doc """
  Explain quest `quest_id` (all its steps, or step `index`, 0-based as the tracker counts) for
  the snapshot `snap`. `{:ok, result}` or `:error` for a quest the game does not know, or
  `{:error, :no_step}` for a step the quest does not have.
  """
  @spec explain(non_neg_integer(), non_neg_integer() | nil, map(), keyword()) ::
          {:ok, map()} | :error | {:error, :no_step}
  def explain(quest_id, index, snap, opts \\ []) do
    with {:ok, info} <- Info.get(quest_id),
         :ok <- step_exists(info, index) do
      quest = Map.get(snap.log.quests, quest_id)
      title = Quest.quote_title(quest_id)
      known = Keyword.get(opts, :known, [])

      {state, quest_lines, answer} = quest_state(quest_id, quest, snap)

      objectives =
        if quest && quest.state in [@accepted, @achieved] do
          for {o, i} <- steps(info, index), not Info.hidden?(o) or index == i do
            step(o, i, quest, info, snap, opts)
          end
        else
          []
        end

      known =
        Enum.filter(known, fn k ->
          k.quest_id == quest_id and (index == nil or k.objectives == [] or index in k.objectives)
        end)

      blocked? = Enum.any?(objectives, & &1.blocked)

      answer =
        cond do
          answer != :nothing_wrong -> answer
          Enum.any?(objectives, & &1.unknown) -> :unknown_condition
          blocked? or known != [] -> :blocked
          true -> answer
        end

      {:ok,
       %{
         quest_id: quest_id,
         title: title,
         index: index,
         state: state,
         quest_lines: quest_lines,
         objectives: objectives,
         known: known,
         answer: answer,
         details: quest_details(quest_id, quest, snap)
       }}
    end
  end

  defp step_exists(_info, nil), do: :ok

  defp step_exists(info, index),
    do: if(index >= 0 and index < length(info.objectives), do: :ok, else: {:error, :no_step})

  # -- the quest -----------------------------------------------------------------------------

  defp quest_state(quest_id, nil, snap), do: not_taken(quest_id, snap)

  defp quest_state(quest_id, %{state: @completed}, _snap) do
    {"done", ["You have finished #{Quest.quote_title(quest_id)} and handed it in."],
     :nothing_wrong}
  end

  defp quest_state(quest_id, %{state: @achieved}, snap) do
    title = Quest.quote_title(quest_id)

    case Quest.hand_in(quest_id, snap) do
      {:ok, {:ready, names}} ->
        {"ready", ["Every step of #{title} is done: hand it in#{to(names)}."], :nothing_wrong}

      {:ok, {:far, names}} ->
        {"ready",
         ["Every step of #{title} is done. Hand it in to #{join(names)}, who is not near you."],
         :blocked}

      _ ->
        {"ready", ["Every step of #{title} is done."], :nothing_wrong}
    end
  end

  defp quest_state(_quest_id, %{state: @accepted}, _snap), do: {"in_progress", [], :nothing_wrong}
  defp quest_state(quest_id, _other, snap), do: not_taken(quest_id, snap)

  defp not_taken(quest_id, snap) do
    title = Quest.quote_title(quest_id)

    case Quest.blockers(quest_id, snap) do
      {:ok, []} ->
        {"not_taken", ["You do not have #{title}. Nothing stops you from taking it."],
         :nothing_wrong}

      {:ok, reasons} ->
        if Quest.blocked?(reasons) do
          answer =
            if Enum.any?(reasons, &(&1.kind == :unknown)), do: :unknown_condition, else: :blocked

          {"not_taken",
           [
             "You do not have #{title}, and you cannot take it yet because:"
             | Enum.map(reasons, &("- " <> &1.text))
           ], answer}
        else
          {"not_taken", Enum.map(reasons, &(String.capitalize(&1.text) <> ".")), :nothing_wrong}
        end

      :error ->
        {"not_taken", ["I do not know that quest."], :not_found}
    end
  end

  # -- one step ------------------------------------------------------------------------------

  defp step(o, i, quest, info, snap, opts) do
    progress = Enum.at(quest.objectives, i, 0)
    max = Info.max_progress(o)
    done? = progress >= max or quest.state == @achieved
    ids = creatures(o, opts)
    {counts, unknown?} = counts_text(o, ids)
    units = units(ids, snap, opts)

    {waiting, blocked?} =
      cond do
        done? -> {["This step is done."], false}
        Info.undriven?(o) -> {["It finishes by itself when you finish the other steps."], false}
        not QuestLog.can_update?(quest, info, o, i) -> {[earlier(info, quest, i)], false}
        true -> waiting(o, progress, max, units)
      end

    %{
      index: i,
      text: text(o) || "Step #{i + 1}",
      progress: progress,
      max: max,
      done: done?,
      optional: Info.optional?(o),
      counts: counts,
      waiting: waiting,
      units: Enum.map(units, &Map.drop(&1, [:alive, :dead, :worlds])),
      blocked: blocked?,
      unknown: unknown? and not done?,
      details: step_details(o, i, progress, max, units)
    }
  end

  # The earlier step a sequential step follows.
  defp earlier(info, quest, i) do
    info.objectives
    |> Enum.take(i)
    |> Enum.with_index()
    |> Enum.find(fn {o, j} ->
      not Info.optional?(o) and Enum.at(quest.objectives, j, 0) < Info.max_progress(o)
    end)
    |> case do
      {o, j} -> "It starts after step #{j + 1}: #{text(o) || "the step before it"}."
      nil -> "It starts after an earlier step."
    end
  end

  defp waiting(o, progress, max, units) do
    # A dynamic step counts in per mille (Info.dynamic?/1) and the tracker shows it as a
    # percentage; a kill is worth more or less by the creature's difficulty
    # (BezgelorWorld.Quest.KillCredit), so there is no count of kills left to name.
    left =
      cond do
        Info.dynamic?(o) ->
          done = div(progress, 10)
          "Still to do: #{100 - done}% more (#{done}% so far; tougher enemies count for more)."

        max > 1 ->
          "Still to do: #{max - progress} more (#{progress} of #{max} so far)."

        true ->
          "Still to do."
      end

    statuses = Enum.map(units, & &1.status)

    blocked =
      cond do
        units == [] ->
          []

        Enum.all?(statuses, &(&1 == "no_spawn")) ->
          [
            {true,
             "None of them appear anywhere in the world we know of, so this step cannot be done yet."}
          ]

        Enum.all?(statuses, &(&1 in ["hidden", "no_spawn"])) ->
          [{true, "They are hidden from you for now (see below)."}]

        true ->
          []
      end

    {[left | Enum.map(blocked, &elem(&1, 1))], blocked != []}
  end

  # -- what it counts --------------------------------------------------------------------------

  # Vital Harvest's farmers have no activation prompt. The tracker supplies the toss.
  defp counts_text(%{id: 9447} = o, _ids) do
    range = o.id |> ZoneAbilities.spell_for() |> ZoneAbilities.radius() |> round()

    {"After collecting Fresh Bingberries, target an unfed Famished Farmer within #{range} m. " <>
       "Use Bingberry Toss on the quest tracker.", false}
  end

  # Raving Ravenok's catch and return (`BezgelorWorld.Scripts.RavingRavenok`).
  defp counts_text(%{id: 12_876}, _ids) do
    {"Target an Escaped Ravenok and use Throw Splorg Bait on the quest tracker: it then follows you. " <>
       "It counts when you bring it to Dio at Mistymurk Camp. Up to 5 can follow you at once. Killing one does not count.",
     false}
  end

  # Creative Marketing: the blimp is the ride, its bar's Plushie Cannon is what counts.
  defp counts_text(%{id: 8930}, _ids) do
    {"Board the Protostar B.L.I.M.P. in Prosperity Junction. On its flight over Augment Facility " <>
       "X426, use Plushie Cannon on the vehicle bar and aim at the Ascendancy: each one your " <>
       "plushies land on counts. Board it again if the flight ends before you are done.", false}
  end

  defp counts_text(o, ids) do
    cond do
      item = Info.collect_item(o) ->
        {"It counts #{Item.name(item) || "an item"} in your bags.", false}

      item = ObjectiveRules.equip_item(o) ->
        {"It counts when you equip #{Item.name(item) || "the item it names"}.", false}

      zone = ObjectiveRules.destination_zone(o) ->
        {"It counts when you arrive in #{zone_name(zone)}.", false}

      BezgelorData.QuestHoldouts.holdout?(o.id) ->
        {"It counts when you defeat the waves of attackers at #{holdout_place(o.id)}." <>
           holdout_start(o.id), false}

      ObjectiveRules.location_objective?(o) ->
        {"It counts when you reach the place marked on your map.", false}

      ids != [] ->
        {"It counts when you " <> kinds_text(o, ids) <> ": " <> names(ids) <> ".", false}

      true ->
        {"I can't tell from the game data what this step counts.", true}
    end
  end

  defp kinds_text(o, ids) do
    groups = Map.new(ids, &{&1, MapSet.new(BezgelorWorld.Quest.Relations.target_groups(&1))})

    verbs =
      for {kind, verb} <- @kinds,
          Enum.any?(ids, &ObjectiveRules.matches?(o, {kind, &1}, groups[&1])),
          do: verb

    case verbs do
      [] -> "deal with"
      [one] -> one
      many -> Enum.join(Enum.drop(many, -1), ", ") <> " or " <> List.last(many)
    end
  end

  defp names(ids) do
    shown = ids |> Enum.map(&creature_name/1) |> Enum.uniq() |> Enum.take(@max_units)
    more = length(Enum.uniq(Enum.map(ids, &creature_name/1))) - length(shown)
    join(shown) <> if(more > 0, do: " (and #{more} more)", else: "")
  end

  # -- the units -------------------------------------------------------------------------------

  defp units(ids, snap, opts) do
    counts = Map.get(snap, :counts) || %{}
    hidden = Map.get(snap, :hidden) || MapSet.new()
    nearby = Map.get(snap, :nearby) || []
    worlds_fun = Keyword.get(opts, :spawn_worlds, &TeleportShortcuts.spawn_worlds/1)
    worlds = if ids == [], do: %{}, else: worlds_fun.(ids)

    ids
    |> Enum.uniq_by(&creature_name/1)
    |> Enum.take(@max_units)
    |> Enum.map(fn id ->
      near = Enum.filter(nearby, &(&1.creature_id == id))
      shown = Enum.reject(near, &MapSet.member?(hidden, &1.guid))
      count = Map.get(counts, id, %{alive: 0, dead: 0, nearest: nil})
      name = creature_name(id)
      spawn_worlds = Map.get(worlds, id, [])

      {status, text, distance} =
        cond do
          shown != [] ->
            d = shown |> Enum.map(& &1.distance) |> Enum.min()
            {"near", "#{name}: near you (the closest is #{round(d)} m away).", d}

          near != [] ->
            {"hidden",
             Hidden.sentence(id, name, snap.log) ||
               "#{name} is near you but hidden from you for now.", nil}

          count.alive > 0 ->
            {"here",
             "#{name}: #{count.alive} in this area, not near you#{nearest(count.nearest)}.",
             count.nearest}

          count.dead > 0 ->
            {"dead", "#{name}: all defeated for now; they come back after a while.", nil}

          spawn_worlds != [] and snap.world_id not in spawn_worlds ->
            {"elsewhere",
             "#{name}: not in this world; found in #{Enum.map_join(Enum.take(spawn_worlds, 2), " and ", &TeleportShortcuts.world_name/1)}.",
             nil}

          spawn_worlds != [] ->
            {"far", "#{name}: elsewhere in this world, too far to see from here.", nil}

          true ->
            {"no_spawn", "#{name}: we do not know of one in the world.", nil}
        end

      %{
        creature_id: id,
        name: name,
        status: status,
        text: text,
        distance: distance && Float.round(distance * 1.0, 1),
        alive: count.alive,
        dead: count.dead,
        worlds: spawn_worlds
      }
    end)
  end

  defp nearest(nil), do: ""
  defp nearest(d), do: " (the closest is #{round(d)} m away)"

  # -- details for testers ---------------------------------------------------------------------

  defp quest_details(quest_id, quest, snap) do
    state =
      if quest,
        do:
          "state #{quest.state}, flags #{quest.flags || 0}, progress #{inspect(quest.objectives)}",
        else: "not in the log"

    ["Quest #{quest_id}: #{state}; world #{snap.world_id}, zone #{snap.zone_id}."]
  end

  defp step_details(o, i, progress, max, units) do
    [
      "Step #{i + 1}: objective #{o.id}, type #{o.type}, data #{o.data}, target group #{Map.get(o, :target_group, 0)}, " <>
        "count #{o.count}, flags 0x#{Integer.to_string(o.flags || 0, 16)}, progress #{progress}/#{max}."
    ] ++
      for u <- units do
        "  creature #{u.creature_id} (#{u.name}): #{u.status}, #{u.alive} alive and #{u.dead} dead in this instance, spawns in worlds #{inspect(u.worlds)}."
      end
  end

  # -- where to go -----------------------------------------------------------------------------

  @doc """
  Where to go for quest `quest_id` (the Field Kit's *Take me there*, the "Where" line of `/c why
  quest`): step `index` when given, else the first unfinished step of a quest in progress, else
  (not taken, or no place known for the step) its giver. `{:ok, %{kind, index, world_id,
  zone_id, map_zone_id, position, label}}` or `:none`. Nothing moves.
  """
  @spec where(non_neg_integer(), non_neg_integer() | nil, map()) :: {:ok, map()} | :none
  def where(quest_id, index, snap) do
    me = %{world_id: snap.world_id, instance_id: snap[:instance_id], position: snap.position}
    quest = Map.get(snap.log.quests, quest_id)

    step =
      cond do
        is_integer(index) ->
          index

        quest && quest.state == @accepted ->
          with {:ok, info} <- Info.get(quest_id) do
            info.objectives
            |> Enum.with_index()
            |> Enum.find_value(fn {o, i} ->
              if Enum.at(quest.objectives, i, 0) < Info.max_progress(o) and not Info.hidden?(o) and
                   QuestLog.can_update?(quest, info, o, i),
                 do: i
            end)
          else
            _ -> nil
          end

        true ->
          nil
      end

    found =
      with i when is_integer(i) <- step,
           {:ok, place} <- TeleportShortcuts.place_of(quest_id, {:objective, i}, me) do
        {:ok, Map.merge(place, %{kind: "objective", index: i})}
      else
        _ ->
          with {:ok, place} <- TeleportShortcuts.place_of(quest_id, :giver, me),
               do: {:ok, Map.merge(place, %{kind: "giver", index: nil})}
      end

    case found do
      {:ok, place} ->
        {:ok, Map.put(place, :map_zone_id, Context.map_zone(place.world_id, place.zone_id))}

      _ ->
        :none
    end
  end

  # -- words -----------------------------------------------------------------------------------

  @doc """
  The answer as chat lines. `details?` adds the tester details. `known_lines` are the known
  issue lines (`KnownIssues.lines/1`).
  """
  @spec lines(map(), boolean()) :: [String.t()]
  def lines(result, details? \\ false) do
    head =
      case {result.state, result.index} do
        {"in_progress", nil} -> ["About #{result.title}:"]
        {"in_progress", i} -> ["About step #{i + 1} of #{result.title}:"]
        _ -> []
      end

    steps =
      Enum.flat_map(result.objectives, fn s ->
        status = if s.done, do: " (done)", else: ""

        intro =
          if result.index == nil,
            do: ["#{s.index + 1}. #{s.text}#{status}"],
            else: ["#{s.text}#{status}"]

        intro ++
          Enum.map([s.counts | s.waiting], &("   " <> &1)) ++
          if(s.done, do: [], else: Enum.map(s.units, &("   - " <> &1.text)))
      end)

    known = KnownIssues.lines(result.known)

    where =
      case Map.get(result, :where) do
        %{label: label, kind: "giver"} -> ["Where to go: #{label}, who gives the quest."]
        %{label: label} -> ["Where to go: #{label}."]
        _ -> []
      end

    tail =
      if result.answer == :nothing_wrong and result.state == "in_progress" and known == [],
        do: ["If it still does not work, type /c bug and tell us what you did."],
        else: []

    details =
      if details?,
        do: ["Details:" | result.details ++ Enum.flat_map(result.objectives, & &1.details)],
        else: []

    head ++ result.quest_lines ++ steps ++ where ++ known ++ tail ++ details
  end

  @doc "The answer as data for the Field Kit (`details` only when `details?`)."
  @spec data(map(), boolean()) :: map()
  def data(result, details? \\ false) do
    %{
      quest_id: result.quest_id,
      title: result.title,
      state: result.state,
      answer: result.answer,
      quest_lines: result.quest_lines,
      objectives:
        Enum.map(result.objectives, fn s ->
          s
          |> Map.drop([:details, :unknown])
          |> then(&if(details?, do: Map.put(&1, :details, s.details), else: &1))
        end),
      known: Enum.map(result.known, &Map.drop(&1, [:bead_id])),
      where: place_data(Map.get(result, :where)),
      details: if(details?, do: result.details)
    }
  end

  @doc "A place (`where/3`) as JSON-friendly data: the position as `%{x, y, z}`."
  @spec place_data(map() | nil) :: map() | nil
  def place_data(nil), do: nil

  def place_data(%{position: {x, y, z}} = place) do
    place
    |> Map.take([:kind, :index, :world_id, :zone_id, :map_zone_id, :label])
    |> Map.put(:position, %{
      x: Float.round(x * 1.0, 2),
      y: Float.round(y * 1.0, 2),
      z: Float.round(z * 1.0, 2)
    })
  end

  # -- names and text ----------------------------------------------------------------------------

  defp text(o) do
    case Context.objective_text(o.id) do
      nil ->
        nil

      text ->
        text
        |> then(
          &Regex.replace(~r/\$\(vitem=(\d+)\)/, &1, fn _, id ->
            virtual_item(String.to_integer(id))
          end)
        )
        |> Hidden.plain()
    end
  end

  defp virtual_item(id) do
    with {:ok, row} <- Store.get(:virtual_items, id),
         name when is_binary(name) <- Names.text(Map.get(row, :localizedTextIdName)) do
      name
    else
      _ -> "items"
    end
  end

  # (the steps of "Last One In, Shut the Door" mark the building's entrance, not the console they are fought at; "The
  # Lifeblood Pool" is fought at the root, inside its marker, not at Polovic who starts it)
  defp holdout_place(objective_id) do
    case BezgelorData.QuestHoldouts.get(objective_id) do
      %{at_marker?: false, start: {:use, creature_id}} -> creature_name(creature_id)
      _ -> "the place marked on your map"
    end
  end

  # The unit that has to be used before the attackers come, where the holdout is the quest's first step. ("Ravenous
  # Dusk" and "The Lifeblood Pool" have a step of their own for it, and a lost one starts again for who stands at the
  # place.)
  defp holdout_start(objective_id) do
    with %{start: {:use, creature_id}, quest_id: quest_id} <-
           BezgelorData.QuestHoldouts.get(objective_id),
         {:ok, %{objectives: [%{id: ^objective_id} | _]}} <- Info.get(quest_id) do
      " Using #{creature_name(creature_id)} starts them."
    else
      _ -> ""
    end
  end

  defp creature_name(id) do
    case BezgelorData.get_creature_with_name(id) do
      {:ok, %{name: name}} when is_binary(name) and name != "" -> String.trim(name)
      _ -> "a creature"
    end
  end

  defp zone_name(zone_id) do
    case BezgelorData.get_zone_with_name(zone_id) do
      {:ok, %{name: name}} when is_binary(name) and name != "" -> name
      _ -> "the next area"
    end
  end

  defp to([]), do: ""
  defp to(names), do: " to #{join(names)}"

  defp join([]), do: ""
  defp join([one]), do: one
  defp join(many), do: Enum.join(Enum.drop(many, -1), ", ") <> " or " <> List.last(many)
end
