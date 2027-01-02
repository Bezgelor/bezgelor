defmodule BezgelorWorld.BugReport.Conversation do
  @moduledoc """
  The guided `/c bug` conversation as a pure state machine (docs/design/bug-reports.md).

  A player's progress is a `t()` (kept in the connection's session, so it is per player and goes
  away with the connection). `handle/4` takes the text after `/c bug`, returns the new state, the
  lines to show and what happened:

      {conversation_or_nil, lines, events}

  with events `{:submit, draft}` (the player has described the problem: file the report) and
  `{:cancelled, reason, step}` (`:cancelled` or `:expired`).

  Steps, in order (each is skipped when it has nothing to ask):

      area -> quest_pick -> quest_issue          (quest)
      area -> ability_pick                       (combat or ability: recent abilities + target)
      area -> challenge_pick                     (optional, from the player's challenges)
      area -> describe                           (item, NPC, housing, crafting, PvP, other;
                                                  the NPC step also shows the target)
      ... -> describe -> submit

  There is no confirm step: as soon as the player's own words are in (given at the start, kept
  from a numbered step or answered at `describe`) and every question is answered, the report is
  sent and its summary shown with the thanks.
  A player answers with `/c bug 2` (a number from the list shown) or `/c bug <text>`. Text at a
  numbered step is kept as the description (and the options are shown again), so
  `/c bug the quest ate my herbs` at any point is never lost; later text replaces it, except for its links. A bare yes or no is never taken as
  a description (it would replace the kept words, or send a report that says only "yes"); the
  question is asked again. `/c bug cancel` stops. A conversation
  nobody touches for #{div(600_000, 60_000)} minutes expires (`ttl_ms/0`).

  What the conversation can offer (current quests, challenges, recent abilities, target) comes
  from `ctx`, a map of functions evaluated only when the step needs them:

      %{quests: fn -> [%{id: 1, title: "..."}] end,
        challenges: fn -> [%{id: 2, title: "...", active: true}] end,
        abilities: fn -> [%{id: 3, name: "..."}] end,
        target: fn -> %{name: "..."} | nil end}

  Wording is short and plain on purpose: the readers are players, not developers.
  """

  alias BezgelorWorld.BugReport.Categories

  # How long an unfinished conversation stays open (designed value, docs/design/designed-values.md).
  @ttl_ms 600_000
  @max_description 500
  @link ~r{(?:https?://|www\.)\S+}i

  @issues [
    {:didnt_count, "An objective didn't count"},
    {:didnt_appear, "The quest didn't appear, or I can't get it"},
    {:cant_hand_in, "I can't hand it in"},
    {:other, "Something else"}
  ]

  @keywords %{
    "quest" => :quest,
    "combat" => :combat,
    "ability" => :combat,
    "spell" => :combat,
    "item" => :item,
    "vendor" => :item,
    "npc" => :npc,
    "creature" => :npc,
    "housing" => :housing,
    "house" => :housing,
    "crafting" => :crafting,
    "pvp" => :pvp_instance,
    "instance" => :pvp_instance,
    "dungeon" => :pvp_instance,
    "challenge" => :challenge,
    "challenges" => :challenge,
    "other" => :other
  }

  defstruct step: :area,
            area: nil,
            issue: nil,
            quest_id: nil,
            quest_title: nil,
            challenge_id: nil,
            challenge_title: nil,
            ability_id: nil,
            ability_name: nil,
            target_name: nil,
            description: nil,
            options: [],
            at: 0

  @type step :: :area | :quest_pick | :quest_issue | :challenge_pick | :ability_pick | :describe
  @type t :: %__MODULE__{}
  @type event :: {:submit, map()} | {:cancelled, :cancelled | :expired, step()}

  @doc "Milliseconds an idle conversation stays open."
  def ttl_ms, do: @ttl_ms

  @doc "The longest description (the client's own window allows the same)."
  def max_description, do: @max_description

  @doc "The quest problems offered, `[{atom, label}]`."
  def issues, do: @issues

  @doc """
  Handle `input` (the text after `/c bug`) for a player whose conversation is `conv` (nil when none).
  `now` is a millisecond clock.
  """
  @spec handle(t() | nil, String.t(), map(), integer()) :: {t() | nil, [String.t()], [event()]}
  def handle(conv, input, ctx, now) do
    input = clean(input)

    if expired?(conv, now) do
      # Dropped with a note; the new input starts a fresh conversation.
      {fresh, lines, events} = do_handle(nil, input, ctx, now)
      {fresh, ["Your earlier report timed out, so I closed it."] ++ lines, [{:cancelled, :expired, conv.step} | events]}
    else
      do_handle(conv, input, ctx, now)
    end
  end

  defp do_handle(conv, input, ctx, now) do
    cond do
      cancel?(input) -> cancel(conv)
      conv == nil and input == "" -> start(now, nil)
      conv == nil and downcase(input) in ["yes", "y", "send", "ok"] -> {nil, ["There is nothing to send yet. Type /c bug to report a problem."], []}
      # A number with nothing to answer (`/c bug 2` after the conversation ended): start over.
      conv == nil and match?({_, ""}, Integer.parse(input)) -> start(now, nil)
      # `/c bug <text>`: keep the words and ask what it is about.
      conv == nil -> start(now, input)
      input == "" -> {touch(conv, now), prompt(conv), []}
      true -> advance(conv, input, ctx, now)
    end
  end

  defp expired?(nil, _now), do: false
  defp expired?(%__MODULE__{at: at}, now), do: now - at > @ttl_ms

  defp cancel?(input), do: downcase(input) in ["cancel", "stop", "quit", "exit", "abort"]

  defp cancel(nil), do: {nil, ["There is no report in progress."], []}

  defp cancel(%__MODULE__{step: step}),
    do: {nil, ["Okay, I stopped. Nothing was sent. Type /c bug whenever you want to report something."], [{:cancelled, :cancelled, step}]}

  defp start(now, text) do
    conv = %__MODULE__{step: :area, at: now, description: if(text, do: words(text, nil))}

    intro =
      if text,
        do: ["Thanks, I kept your words. Which part of the game is it about?"],
        else: ["Let's report a problem. Which part of the game is it about?"]

    {conv, intro ++ prompt(conv), []}
  end

  # -- steps ---------------------------------------------------------------------------

  defp advance(%__MODULE__{step: :area} = conv, input, ctx, now) do
    case choose(input) do
      {:ok, area} -> enter_area(touch(conv, now), area, ctx)
      :text -> keep_text(conv, input, now)
    end
  end

  defp advance(%__MODULE__{step: :quest_pick} = conv, input, _ctx, now) do
    case pick(input, conv.options, :title) do
      {:ok, :none} ->
        conv = %{touch(conv, now) | quest_id: nil, quest_title: nil}
        to_issue(conv)

      {:ok, %{id: id, title: title}} ->
        to_issue(%{touch(conv, now) | quest_id: id, quest_title: title})

      :text ->
        keep_text(conv, input, now)
    end
  end

  defp advance(%__MODULE__{step: :quest_issue} = conv, input, _ctx, now) do
    case pick(input, conv.options, :label) do
      {:ok, %{key: key}} -> to_describe(%{touch(conv, now) | issue: key})
      {:ok, :none} -> to_describe(%{touch(conv, now) | issue: :other})
      :text -> keep_text(conv, input, now)
    end
  end

  defp advance(%__MODULE__{step: :challenge_pick} = conv, input, _ctx, now) do
    case pick(input, conv.options, :title) do
      {:ok, :none} ->
        to_describe(touch(conv, now))

      {:ok, %{id: id, title: title}} ->
        to_describe(%{touch(conv, now) | challenge_id: id, challenge_title: title})

      :text ->
        keep_text(conv, input, now)
    end
  end

  defp advance(%__MODULE__{step: :ability_pick} = conv, input, _ctx, now) do
    case pick(input, conv.options, :name) do
      {:ok, :none} -> to_describe(%{touch(conv, now) | ability_id: nil, ability_name: nil})
      {:ok, %{id: id, name: name}} -> to_describe(%{touch(conv, now) | ability_id: id, ability_name: name})
      :text -> keep_text(conv, input, now)
    end
  end

  defp advance(%__MODULE__{step: :describe} = conv, input, _ctx, now) do
    if confirmation?(input) do
      {touch(conv, now), ["Nothing is sent yet: first tell me what happened."] ++ prompt(conv),
       []}
    else
      submit(%{touch(conv, now) | description: words(input, conv.description)})
    end
  end

  defp enter_area(conv, :quest, ctx) do
    quests = safe(ctx[:quests], [])

    case quests do
      [] ->
        # No current quests: nothing to pick, go straight to what went wrong.
        to_issue(%{conv | area: :quest, quest_id: nil})
        |> prepend("You don't have any quests right now, so tell me what went wrong.")

      quests ->
        conv = %{conv | area: :quest, step: :quest_pick, options: Enum.take(quests, 15)}
        {conv, prompt(conv), []}
    end
  end

  defp enter_area(conv, :challenge, ctx) do
    # Keep the list the player saw, even if a timer expires before their answer.
    case safe(ctx[:challenges], []) do
      [] ->
        to_describe(%{conv | area: :challenge})

      choices ->
        conv = %{conv | area: :challenge, step: :challenge_pick, options: choices}
        {conv, prompt(conv), []}
    end
  end

  defp enter_area(conv, :combat, ctx) do
    abilities = safe(ctx[:abilities], [])
    target = safe(ctx[:target], nil)
    conv = %{conv | area: :combat, target_name: target && target[:name], options: Enum.take(abilities, 8)}

    if conv.options == [] do
      to_describe(%{conv | step: :describe})
      |> prepend(target_line(conv))
    else
      conv = %{conv | step: :ability_pick}
      {conv, prompt(conv), []}
    end
  end

  defp enter_area(conv, :npc, ctx) do
    target = safe(ctx[:target], nil)
    conv = %{conv | area: :npc, target_name: target && target[:name]}
    to_describe(conv) |> prepend(target_line(conv))
  end

  defp enter_area(conv, area, _ctx), do: to_describe(%{conv | area: area})

  defp to_issue(conv) do
    options = for {key, label} <- @issues, do: %{key: key, label: label}
    conv = %{conv | step: :quest_issue, options: options}
    {conv, prompt(conv), []}
  end

  defp to_describe(conv) do
    if conv.description in [nil, ""] do
      conv = %{conv | step: :describe, options: []}
      {conv, prompt(conv), []}
    else
      submit(conv)
    end
  end

  # Every question answered and the player's words in: send it, and show what was sent.
  defp submit(conv), do: {nil, summary(conv), [{:submit, draft(conv)}]}

  defp prepend({conv, lines, events}, nil), do: {conv, lines, events}
  defp prepend({conv, lines, events}, line), do: {conv, [line | lines], events}

  defp target_line(%{target_name: nil}), do: nil
  defp target_line(%{target_name: name}), do: "Your target right now: #{name}."

  # Text where a number was expected: keep it as the description and ask again. A yes or
  # no there answers the wrong question and is not a description: it must not replace the
  # words already kept (bug report 5: "/c bug yes" at the ability list overwrote the
  # player's description, and the next "/c bug yes" sent a report that said only "yes").
  defp keep_text(conv, input, now) do
    if confirmation?(input) do
      {touch(conv, now),
       ["Nothing is sent yet: first answer with a number from the list."] ++ prompt(conv), []}
    else
      conv = %{touch(conv, now) | description: words(input, conv.description)}
      {conv, ["I kept your words."] ++ prompt(conv), []}
    end
  end

  defp confirmation?(input), do: downcase(input) in ["yes", "y", "send", "ok", "no", "n"]

  # -- prompts (what the player reads) -----------------------------------------------------

  @doc "The lines that ask the current question."
  @spec prompt(t()) :: [String.t()]
  def prompt(%__MODULE__{step: :area}) do
    ["Reply with /c bug and a number (for example /c bug 1):"] ++
      (Categories.areas() |> Enum.with_index(1) |> Enum.map(fn {{_, label}, i} -> "#{i}. #{label}" end)) ++
      ["Or type /c bug cancel to stop."]
  end

  # The quests the player tracks come first (`Context.current_quests/1`), marked, so the quest on
  # their screen is number 1.
  def prompt(%__MODULE__{step: :quest_pick, options: quests}) do
    ["Which quest is it? Reply with /c bug and a number:"] ++
      (quests
       |> Enum.with_index(1)
       |> Enum.map(fn {q, i} ->
         "#{i}. #{q.title}" <> if(Map.get(q, :tracked), do: " (the quest you track)", else: "")
       end)) ++
      ["0. None of these"]
  end

  def prompt(%__MODULE__{step: :quest_issue}) do
    ["What went wrong? Reply with /c bug and a number:"] ++
      (@issues |> Enum.with_index(1) |> Enum.map(fn {{_, label}, i} -> "#{i}. #{label}" end))
  end

  def prompt(%__MODULE__{step: :challenge_pick, options: choices}) do
    rows =
      Enum.with_index(choices, 1)
      |> Enum.map(fn {c, i} -> "#{i}. #{c.title}" <> if(c.active, do: " (active)", else: "") end)

    ["Which challenge is it? Reply with /c bug and a number."] ++ rows ++ ["0. None of these"]
  end

  def prompt(%__MODULE__{step: :ability_pick, options: abilities} = conv) do
    target = if conv.target_name, do: ["Your target right now: #{conv.target_name}."], else: []

    target ++
      ["Your last abilities. Which one went wrong? Reply with /c bug and a number:"] ++
      (abilities |> Enum.with_index(1) |> Enum.map(fn {a, i} -> "#{i}. #{a.name}" end)) ++
      ["0. None of these, or all of them"]
  end

  def prompt(%__MODULE__{step: :describe}),
    do: ["Now tell me what happened in your own words, in one message: /c bug <your words>"]

  @doc "The lines that sum up the report, shown when it is sent."
  @spec summary(t()) :: [String.t()]
  def summary(%__MODULE__{} = c) do
    area = "About: " <> Categories.area_label(c.area || :other)
    quest = if c.quest_title, do: ["Quest: #{c.quest_title}"], else: []
    challenge = if c.challenge_title, do: ["Challenge: #{c.challenge_title}"], else: []
    issue = if c.issue, do: ["Problem: " <> issue_label(c.issue)], else: []
    ability = if c.ability_name, do: ["Ability: #{c.ability_name}"], else: []
    target = if c.target_name, do: ["Target: #{c.target_name}"], else: []

    ["Here is your report.", area] ++
      quest ++
      challenge ++
      issue ++
      ability ++
      target ++
      ["You wrote: " <> (c.description || "")]
  end

  defp issue_label(key), do: @issues |> List.keyfind(key, 0) |> elem(1)

  @doc "The report fields the finished conversation produced."
  @spec draft(t()) :: map()
  def draft(%__MODULE__{} = c) do
    %{
      area: c.area || :other,
      issue: c.issue,
      quest_id: c.quest_id,
      challenge_id: c.challenge_id,
      ability_id: c.ability_id,
      description: c.description || ""
    }
  end

  # -- helpers ---------------------------------------------------------------------------

  # A number from the area list, or a short keyword ("quest", "housing").
  defp choose(input) do
    case Integer.parse(input) do
      {n, ""} ->
        case Categories.area_by_number(n) do
          {:ok, area} -> {:ok, area}
          :error -> :text
        end

      _ ->
        words = input |> downcase() |> String.split(~r/[^a-z]+/, trim: true)

        case words do
          [word] -> if area = Map.get(@keywords, word), do: {:ok, area}, else: :text
          _ -> :text
        end
    end
  end

  # A number from a list (0 = none), or a unique title/name match; anything else is text.
  defp pick(input, options, label_key) do
    case Integer.parse(input) do
      {0, ""} ->
        {:ok, :none}

      {n, ""} when n >= 1 ->
        case Enum.at(options, n - 1) do
          nil -> :text
          option -> {:ok, option}
        end

      _ ->
        needle = downcase(input)

        case Enum.filter(options, &String.contains?(downcase(to_string(Map.get(&1, label_key, ""))), needle)) do
          [one] when byte_size(needle) >= 3 -> {:ok, one}
          _ -> :text
        end
    end
  end

  defp touch(conv, now), do: %{conv | at: now}

  # The new words take the place of the kept ones, but a link in either stays: it is often a recording of the problem,
  # and nobody types it twice. In a text that is too long the links go to the end, and the words before them are cut.
  defp words(text, kept) do
    links = Enum.uniq(links(text) ++ links(kept))
    whole = Enum.join([text | links -- links(text)], " ")
    tail = Enum.join(links, " ")
    room = @max_description - String.length(tail) - 1

    cond do
      String.length(whole) <= @max_description -> whole
      links == [] or room < 0 -> String.slice(whole, 0, @max_description)
      true -> String.trim((text |> String.replace(@link, "") |> String.slice(0, room)) <> " " <> tail)
    end
  end

  defp links(text), do: @link |> Regex.scan(to_string(text)) |> List.flatten()

  # Control characters and runs of blanks out; chat already stripped the "/c bug".
  defp clean(input) do
    input
    |> to_string()
    |> String.replace(~r/[\x00-\x1F\x7F]/u, " ")
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
  end

  defp downcase(s), do: String.downcase(s)

  defp safe(nil, default), do: default

  defp safe(fun, default) when is_function(fun, 0) do
    fun.()
  rescue
    _ -> default
  catch
    :exit, _ -> default
  end
end
