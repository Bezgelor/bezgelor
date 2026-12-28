defmodule BezgelorWorld.Scripts.HycrestInsurrection.Council do
  @moduledoc """
  The people of the Hycrest Insurrection who talk with the group between its stages, as data (`routes.council` of
  `hycrest-insurrection.json`): Vesna Taranoft, Ayita and Lysion Sinnatus at each rally point, what they argue about
  while a vote is open, who sends the group off, what is said when a stage or the adventure is over. Pure: it answers
  with script actions, and the director (`Scripts.HycrestInsurrection`) carries them out.

  A **line** is `{"line": text_id | [text_ids], "by": creature_id | [creature_ids]}`: a LocalizedText row the client
  looks up itself, said by one living unit of those creatures (nobody there: nothing is said). `"head": true` plays it
  on every player's communicator instead, with the portrait of `by`. `"ms"` says it that much later.
  """

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.HycrestInsurrection.Stage

  @level 15
  # A stage's own unit this near to the rally point is the council's member: two of them would stand side by side.
  @same_place 40.0

  @doc "The council's data."
  def data, do: Stage.routes()["council"] || %{}

  @doc "The actions that put the council at a rally point (its regroup objective); `path` is the stages done."
  def gather(rally, path) do
    dismiss() ++
      for member <- at(rally),
          member["after"] == nil or member["after"] in path,
          action <- stand(member, tag(member["spawn"])),
          do: action
  end

  @doc "The actions that send the whole council away."
  def dismiss, do: for(creature <- creatures(), do: {:despawn, {:spawned, tag(creature)}})

  @doc "The actions that send away the members of whom `event` starts with one of its own at the rally point."
  def make_way(event, rally) do
    for %{"spawn" => creature, "at" => at} <- at(rally),
        Enum.any?(starters(event), fn {id, position} ->
          id in twins(creature) and Context.distance(position, List.to_tuple(at)) < @same_place
        end),
        do: {:despawn, {:spawned, tag(creature)}}
  end

  @doc "How long the council stays after a stage began, for its last words."
  def leave_ms, do: data()["leave_ms"]

  @doc "The timers of the talk while `vote` is open: `{:council, vote, index}`."
  def talk(vote) do
    for {_, i} <- Enum.with_index(lines(vote)),
        do: {:timer, {:council, vote, i}, data()["first_ms"] + i * data()["gap_ms"]}
  end

  @doc "The actions that stop the talk of `vote`."
  def hush(vote),
    do: for({_, i} <- Enum.with_index(lines(vote)), do: {:cancel_timer, {:council, vote, i}})

  @doc "Line `index` of the talk of `vote`, or nil."
  def line(vote, index), do: vote |> lines() |> Enum.at(index)

  @doc "What is said when the vote chose `event`, and when `event` is done: a line or nil."
  def sent(event), do: get_in(data(), ["sent", to_string(event)])
  def done(event), do: get_in(data(), ["done", to_string(event)])

  @doc "The people who stand where the finale `event` ended."
  def ending(event),
    do:
      for(
        unit <- get_in(data(), ["ends", to_string(event), "stand"]) || [],
        action <- stand(unit, :council_end),
        do: action
      )

  @doc "What is said after the finale: those people's lines, and the Caretaker's verdict (the medal, the third mission, the finale)."
  def closing(path, medal) do
    verdict = data()["verdict"]
    finale = to_string(List.first(path))
    ending = get_in(data(), ["ends", finale]) || %{}
    third = Enum.find(path, &verdict["third"][to_string(&1)])

    words = [
      verdict["medals"][to_string(medal)],
      verdict["third"][to_string(third)],
      verdict["finales"][finale]
    ]

    judged =
      for {line, i} <- words |> Enum.reject(&is_nil/1) |> Enum.with_index(),
          do: %{
            "line" => line,
            "by" => verdict["by"],
            "head" => true,
            "ms" => (ending["verdict_ms"] || verdict["first_ms"]) + i * verdict["gap_ms"]
          }

    (ending["say"] || []) ++ judged
  end

  @doc "The action that says a line now (its `ms` is the caller's): one of the texts, by one living unit of the speakers."
  def speak(%{"line" => line, "by" => by} = v, ctx) do
    text = line |> List.wrap() |> Enum.random()

    if v["head"] do
      [{:talking_head, :players, {:text, text, by}}]
    else
      speakers =
        for id <- by |> List.wrap() |> Enum.flat_map(&twins/1),
            unit <- Context.creatures(ctx, id),
            unit.alive?,
            do: unit.guid

      if speakers == [], do: [], else: [{:say, Enum.random(speakers), {:line, text}}]
    end
  end

  # -- helpers -----------------------------------------------------------------------------------------------------------

  defp at(rally), do: get_in(data(), ["rallies", to_string(rally)]) || []
  defp lines(vote), do: get_in(data(), ["votes", to_string(vote)]) || []

  defp creatures,
    do: for({_, members} <- data()["rallies"] || %{}, m <- members, uniq: true, do: m["spawn"])

  defp tag(creature), do: Stage.tag("council_#{creature}")

  # The Creature2 ids of one person: some stages have their own row for them.
  defp twins(creature), do: get_in(data(), ["twins", to_string(creature)]) || [creature]

  defp starters(event) do
    for %{"on" => "start", "do" => verbs} <- (Stage.stage(event) || %{})["triggers"] || [],
        %{"spawn" => _} = v <- verbs,
        id <- Stage.ids(v),
        position <- Stage.positions(v),
        do: {id, position}
  end

  defp stand(%{"spawn" => creature, "at" => at, "yaw" => yaw}, tag) do
    [
      {:spawn, creature, List.to_tuple(at),
       %{level: @level, yaw: yaw * :math.pi() / 180, keep_height: true, tag: tag}},
      {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, {:spawned, tag}, false}
    ]
  end
end
