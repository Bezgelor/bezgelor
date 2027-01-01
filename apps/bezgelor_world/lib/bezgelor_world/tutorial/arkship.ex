defmodule BezgelorWorld.Tutorial.Arkship do
  @moduledoc """
  The original arkship tutorials (the Gambler's Ruin, world 1537, and the
  Destiny, world 1634) as data and pure rules, the counterpart of
  `BezgelorWorld.Tutorial` for the New Player Experience. The spec is the `tutorial` block (variant `arkship`) of the
  world's instance data (`exile-arkship.json`, `tools/research/npe/gen_arkship.py`;
  `dominion-arkship.json`, `gen_dominion_arkship.py`); docs/dungeons/exile-arkship.md
  and dominion-arkship.md have the research.

  The chain is ordinary quests with givers and receivers. What the server adds:

    * **The tram and the teleporters**: no Spell4 Teleport effect points into
      the map, and the client sends nothing on a pad, so when a "Ride the tram"
      / "Take the teleporter" EnterArea objective completes the player is moved
      to the next deck (`objective_teleports`).
    * **The Cryo Awakening Protocol's end**: completing it wakes the character
      in the Cryogenics Bay (`quest_teleports`).
    * **The departure**: a Departures Terminal (its yes/no client-side
      interaction answered) takes the player to the chosen zone once the
      briefing (`briefing`, the voyage's first step without one) is done.
    * **Prompts**: the tutorial popups and flag-1 communicator calls of the
      steps (`prompts`).

  The Destiny's steps need three things more, which `tick/5` looks at on every
  tick of the zone. Each reads the quest log alone, so a player who comes back to
  a new instance finds the step as they left it:

    * **Pads** (`pads`): a place that does a step or moves the player: a
      teleporter of an EnterZone step, the tram, a doorway. It works from the
      moment its step's turn comes, and again after it, so nobody is cut off.
    * **Stages** (`stages`): a unit that is there from one step to another (the
      saboteur, then her as a prisoner who follows).
    * **Defences** (`defences`): waves of attackers between two steps.

  Every function returns script actions, like `BezgelorWorld.Tutorial`.
  """

  alias BezgelorWorld.Quest.Info

  @accepted 1
  @achieved 2
  @completed 3
  @use_range 15.0
  # A stage's unit that died without doing its step (nobody had the credit) is back after this long.
  @back_ms 10_000
  # The prisoner follows as a vanity pet does; one left behind by a teleporter is put beside the player.
  @follow_from 5.0
  @follow_to 3.0
  @follow_speed 9.0
  @left_behind 40.0

  @typedoc "What the map has running: units out by stage, pads stood on, the defence's wave."
  @type run :: %{stages: map(), inside: MapSet.t(), waves: map()}

  @doc false
  def parse(t, doc) do
    units = Map.new(doc["spawns"] || [], &{&1["id"], unit(&1)})

    %{
      variant: "arkship",
      world_id: doc["world_id"],
      faction: t["faction"],
      quest_teleports:
        for q <- t["quest_teleports"] || [] do
          %{quest: q["quest"], state: state_code(q["state"]), to: q["to"]}
        end,
      objective_teleports: Map.new(t["objective_teleports"] || [], &{&1["objective"], &1["to"]}),
      escorts: for(e <- t["escorts"] || [], do: %{quest: e["quest"], rescue: e["rescue"], deliver: e["deliver"]}),
      voyage: t["voyage"],
      briefing: t["briefing"],
      pads:
        for p <- t["pads"] || [] do
          %{
            quest: p["quest"],
            objective: p["objective"],
            at: for([x, y, z] <- p["at"], do: {x / 1, y / 1, z / 1}),
            radius: p["radius"] / 1,
            to: p["to"],
            credit: p["credit"] != false
          }
        end,
      stages:
        for s <- t["stages"] || [] do
          %{
            id: s["spawn"],
            unit: Map.fetch!(units, s["spawn"]),
            quest: s["quest"],
            after: s["after"],
            until: s["until"],
            inert: s["inert"] == true,
            follow: s["follow"] == true
          }
        end,
      defences:
        for d <- t["defences"] || [] do
          %{
            quest: d["quest"],
            objective: d["objective"],
            waves: for(wave <- d["waves"], do: Enum.map(wave, &Map.fetch!(units, &1))),
            communicator: d["communicator"]
          }
        end,
      departures:
        for d <- t["departures"] || [] do
          %{creature_id: d["creature_id"], destination: d["destination"], objective_id: d["objective_id"]}
        end,
      locations: Map.new(t["locations"] || %{}, fn {k, l} -> {k, location(l)} end),
      destinations: Map.new(t["destinations"] || %{}, fn {k, l} -> {k, location(l)} end),
      prompts:
        for p <- t["prompts"] || [] do
          %{
            on: String.to_atom(p["on"]),
            quest: p["quest"],
            index: p["index"],
            tutorials: p["tutorials"] || [],
            communicator: p["communicator"]
          }
        end,
      quest_ids: arkship_quests(doc)
    }
  end

  defp unit(%{"position" => [x, y, z]} = s),
    do: %{
      creature_id: get_in(s, ["creature_id", "normal"]),
      position: {x / 1, y / 1, z / 1},
      yaw: (s["yaw"] || 0) * :math.pi() / 180
    }

  @doc """
  Is QuestObjective `objective_id` a defence an arkship runs (`defences`)? Its map marker alone never does it
  (`BezgelorWorld.Quest.ObjectiveRules.event_stand_in?/1`).
  """
  @spec defence_objective?(non_neg_integer() | nil) :: boolean()
  def defence_objective?(objective_id), do: MapSet.member?(defence_objectives(), objective_id)

  defp defence_objectives do
    case :persistent_term.get({__MODULE__, :defences}, nil) do
      nil ->
        ids =
          for %{"tutorial" => %{"defences" => defences}} <- BezgelorData.Instances.all(),
              %{"objective" => objective} <- defences,
              into: MapSet.new(),
              do: objective

        :persistent_term.put({__MODULE__, :defences}, ids)
        ids

      ids ->
        ids
    end
  end

  defp state_code("completed"), do: @completed
  defp state_code("achieved"), do: @achieved
  defp state_code(_), do: @accepted

  defp location(%{"position" => [x, y, z]} = l),
    do: %{
      world_id: l["world_id"],
      zone_id: l["zone_id"] || 0,
      position: {x / 1, y / 1, z / 1},
      rotation: {(l["yaw"] || 0) * :math.pi() / 180, 0.0, 0.0},
      label: l["label"]
    }

  # The quests of the map: the teleports' and the voyage.
  defp arkship_quests(doc) do
    t = doc["tutorial"] || %{}
    Enum.uniq([t["voyage"] | for(q <- t["quest_teleports"] || [], do: q["quest"])]) |> Enum.reject(&is_nil/1)
  end

  @doc "The player entered the map: the first visit's prompts (spawns come with the instance)."
  def arrival(spec, player, quests, _spawned?) do
    if Enum.all?(spec.quest_ids, &(quests.(&1) == nil)), do: prompts(spec, player, :arrival), else: []
  end

  @doc "A quest changed state."
  def quest_changed(spec, player, quest_id, new, _quests) do
    teleports =
      for %{quest: ^quest_id, state: ^new, to: to} <- spec.quest_teleports, action <- teleport(spec, player, to), do: action

    prompts =
      case new do
        @accepted -> prompts(spec, player, {:accepted, quest_id})
        @achieved -> prompts(spec, player, {:achieved, quest_id})
        _ -> []
      end

    teleports ++ prompts
  end

  @doc "An objective progressed: a finished tram/teleporter step moves the player."
  def objective_changed(spec, player, quest_id, index, quests, _construct?) do
    if objective_done?(quests, quest_id, index) do
      teleport =
        with {:ok, info} <- Info.get(quest_id),
             %{id: objective_id} <- Enum.at(info.objectives, index),
             to when is_binary(to) <- Map.get(spec.objective_teleports, objective_id) do
          teleport(spec, player, to)
        else
          _ -> []
        end

      teleport ++ prompts(spec, player, {:objective, quest_id, index})
    else
      escort(spec, player, quest_id, index, quests)
    end
  end

  # An escort objective's delivery (a planter reached) takes every rescued
  # follower along: the delivery count catches up with the rescue count.
  defp escort(spec, player, quest_id, index, quests) do
    with %{rescue: rescued, deliver: deliver} <- Enum.find(spec.escorts, &(&1.quest == quest_id)),
         {:ok, info} <- Info.get(quest_id),
         ^index <- Enum.find_index(info.objectives, &(&1.id == deliver)),
         rescue_index when is_integer(rescue_index) <- Enum.find_index(info.objectives, &(&1.id == rescued)),
         {_state, progress} <- quests.(quest_id) do
      missing = Enum.at(progress, rescue_index, 0) - Enum.at(progress, index, 0)
      if missing > 0, do: [{:advance_objective, player.guid, deliver, missing}], else: []
    else
      _ -> []
    end
  end

  @doc "A unit used: the Departures Terminals."
  def activated(spec, player, unit, _kind, quests) do
    with %{} = d <- Enum.find(spec.departures, &(&1.creature_id == unit.creature_id)),
         true <- near?(player, unit) do
      voyage = spec.voyage

      if state(quests, voyage) in [@accepted, @achieved] and briefed?(spec, quests) do
        [{:advance_objective, player.guid, d.objective_id, 1} | travel(spec, player, d.destination)]
      else
        [{:log, :info, "[Tutorial] departure #{d.creature_id} refused: briefing not done"}]
      end
    else
      _ -> []
    end
  end

  defp briefed?(%{briefing: nil, voyage: voyage}, quests), do: objective_done?(quests, voyage, 0)

  defp briefed?(%{briefing: objective, voyage: voyage}, quests),
    do: done?(quests, voyage, objective)

  @doc "Nothing running yet."
  @spec new_run() :: run()
  def new_run, do: %{stages: %{}, inside: MapSet.new(), waves: %{}}

  @doc """
  One tick of the map's pads, stages and defences for its `players` (`quests_of` gives a player's quest lookup by
  guid, `now` is in milliseconds): `{actions, run}`.
  """
  @spec tick(
          map(),
          [map()],
          (non_neg_integer() -> BezgelorWorld.Tutorial.quests()),
          run(),
          integer()
        ) :: {[tuple()], run()}
  def tick(spec, players, quests_of, run, now) do
    {staged, stages} =
      Enum.flat_map_reduce(spec.stages, run.stages, &stage(&1, players, quests_of, &2, now))

    {fights, waves} =
      Enum.flat_map_reduce(spec.defences, run.waves, &defence(&1, players, quests_of, &2))

    {moves, inside} =
      for(pad <- spec.pads, player <- players, do: {pad, player})
      |> Enum.flat_map_reduce(run.inside, fn {pad, player}, inside ->
        pad(spec, pad, player, quests_of.(player.guid), inside)
      end)

    {staged ++ fights ++ moves, %{run | stages: stages, waves: waves, inside: inside}}
  end

  @doc "A creature died: an attacker is one less of its wave, a stage's unit is down."
  @spec died(map(), run(), non_neg_integer(), integer()) :: run()
  def died(spec, run, creature_id, now) do
    down =
      for %{id: id, unit: %{creature_id: ^creature_id}} <- spec.stages,
          run.stages[id] == :out,
          into: %{},
          do: {id, {:down, now}}

    waves =
      for {objective, %{left: left} = w} <- run.waves, into: run.waves do
        attacker? = Enum.any?(wave(spec, objective, w.wave), &(&1.creature_id == creature_id))
        {objective, if(attacker?, do: %{w | left: max(left - 1, 0)}, else: w)}
      end

    %{run | stages: Map.merge(run.stages, down), waves: waves}
  end

  @doc "The tag a stage's unit is spawned with."
  def stage_tag(id), do: {:arkship_stage, id}

  @doc "A following unit at `from` keeps up with a player at `to`."
  @spec follow(String.t(), {float(), float(), float()}, {float(), float(), float()}) :: [tuple()]
  def follow(id, {x, y, z} = from, {px, py, pz} = to) do
    distance = distance(from, to)
    k = @follow_to / max(distance, @follow_to)
    beside = {px + (x - px) * k, py + (y - py) * k, pz + (z - pz) * k}

    cond do
      distance >= @left_behind -> [{:put, {:spawned, stage_tag(id)}, beside}]
      distance >= @follow_from -> [{:move_to, {:spawned, stage_tag(id)}, beside, @follow_speed}]
      true -> []
    end
  end

  defp stage(stage, players, quests_of, out, now) do
    wanted? = Enum.any?(players, &stage_on?(stage, quests_of.(&1.guid)))
    who = {:spawned, stage_tag(stage.id)}

    case {wanted?, out[stage.id]} do
      {true, nil} ->
        {appear(stage), Map.put(out, stage.id, :out)}

      {true, {:down, at}} when now - at >= @back_ms ->
        {appear(stage), Map.put(out, stage.id, :out)}

      {false, :out} ->
        {[{:despawn, {:alive, who}}], Map.delete(out, stage.id)}

      {false, _} ->
        {[], Map.delete(out, stage.id)}

      _ ->
        {[], out}
    end
  end

  defp stage_on?(stage, quests),
    do:
      state(quests, stage.quest) in [@accepted, @achieved] and
        done?(quests, stage.quest, stage.after) and
        not (stage.until != nil and done?(quests, stage.quest, stage.until))

  defp appear(%{unit: u} = stage) do
    tag = stage_tag(stage.id)
    spawned = {:spawn, u.creature_id, u.position, tag: tag, yaw: u.yaw}

    if stage.inert,
      do: [spawned, {:set_flags, {:spawned, tag}, %{invulnerable: true, passive: true}}],
      else: [spawned]
  end

  # The waves come while the step is the player's to do; the last one's end does it.
  defp defence(%{objective: objective} = d, players, quests_of, waves) do
    defenders =
      for p <- players,
          q = quests_of.(p.guid),
          turn?(q, d.quest, objective),
          not done?(q, d.quest, objective),
          do: p

    case {defenders, waves[objective]} do
      {[], nil} ->
        {[], waves}

      {[], _} ->
        {[{:despawn, {:alive, {:spawned, {:arkship_wave, objective}}}}],
         Map.delete(waves, objective)}

      {_, nil} ->
        attack(d, 0, waves)

      {_, %{left: 0, wave: n}} when n + 1 < length(d.waves) ->
        attack(d, n + 1, waves)

      {_, %{left: 0, over: false} = w} ->
        won =
          for p <- defenders,
              action <- call(p, d.communicator) ++ [{:advance_objective, p.guid, objective, 1}],
              do: action

        {won, Map.put(waves, objective, %{w | over: true})}

      _ ->
        {[], waves}
    end
  end

  defp attack(d, n, waves) do
    wave = Enum.at(d.waves, n)

    spawns =
      for u <- wave,
          do:
            {:spawn, u.creature_id, u.position,
             tag: {:arkship_wave, d.objective}, yaw: u.yaw, aggro: true}

    {spawns, Map.put(waves, d.objective, %{wave: n, left: length(wave), over: false})}
  end

  defp wave(spec, objective, n),
    do: spec.defences |> Enum.find(&(&1.objective == objective)) |> then(&Enum.at(&1.waves, n))

  # It fires once for each time the player steps on it.
  defp pad(spec, pad, player, quests, inside) do
    key = {player.guid, pad.objective}

    cond do
      not Enum.any?(pad.at, &(distance(&1, player.position) <= pad.radius)) ->
        {[], MapSet.delete(inside, key)}

      MapSet.member?(inside, key) or not turn?(quests, pad.quest, pad.objective) ->
        {[], inside}

      true ->
        {step_on(spec, pad, player, quests), MapSet.put(inside, key)}
    end
  end

  defp step_on(spec, pad, player, quests) do
    credit =
      if pad.credit and not done?(quests, pad.quest, pad.objective),
        do: [{:advance_objective, player.guid, pad.objective, 1}],
        else: []

    credit ++ if(pad.to, do: teleport(spec, player, pad.to), else: [])
  end

  # Is the quest under way with every step before this one done?
  defp turn?(quests, quest_id, objective_id) do
    with {state, progress} when state in [@accepted, @achieved] <- quests.(quest_id),
         {:ok, info} <- Info.get(quest_id) do
      info.objectives
      |> Enum.with_index()
      |> Enum.take_while(fn {o, _} -> o.id != objective_id end)
      |> Enum.all?(fn {o, i} ->
        Info.optional?(o) or Enum.at(progress, i, 0) >= Info.max_progress(o)
      end)
    else
      _ -> false
    end
  end

  defp done?(quests, quest_id, objective_id) do
    with {:ok, info} <- Info.get(quest_id),
         index when is_integer(index) <-
           Enum.find_index(info.objectives, &(&1.id == objective_id)) do
      state(quests, quest_id) == @completed or objective_done?(quests, quest_id, index)
    else
      _ -> false
    end
  end

  @doc "The prompts for `:arrival`, `{:accepted, quest}`, `{:achieved, quest}`, `{:objective, quest, index}`."
  def prompts(spec, player, event) do
    for p <- spec.prompts, matches?(p, event), action <- prompt_actions(p, player), do: action
  end

  defp matches?(%{on: :arrival}, :arrival), do: true
  defp matches?(%{on: :accepted, quest: q}, {:accepted, q}), do: true
  defp matches?(%{on: :achieved, quest: q}, {:achieved, q}), do: true
  defp matches?(%{on: :objective, quest: q, index: i}, {:objective, q, i}), do: true
  defp matches?(_, _), do: false

  defp prompt_actions(p, player) do
    tutorials = for id <- p.tutorials, do: {:tutorial, player.guid, id}
    tutorials ++ call(player, p.communicator)
  end

  defp call(_player, nil), do: []

  defp call(player, id),
    do: [
      {:packet, player.guid,
       %BezgelorProtocol.Packets.World.ServerCommunicatorMessage{
         communicator_messages_id: id,
         check_conditions: true
       }}
    ]

  defp teleport(spec, player, key) do
    case Map.get(spec.locations, key) do
      nil -> [{:log, :warning, "[Tutorial] no location #{key}"}]
      loc -> [{:teleport, player.guid, Map.take(loc, [:world_id, :zone_id, :position, :rotation])}]
    end
  end

  defp travel(spec, player, key) do
    case Map.get(spec.destinations, key) do
      nil -> [{:log, :warning, "[Tutorial] no destination #{key}"}]
      loc -> [{:log, :info, "[Tutorial] #{player.name} departs for #{loc.label}"}, {:teleport, player.guid, Map.take(loc, [:world_id, :zone_id, :position, :rotation])}]
    end
  end

  defp state(quests, id) do
    case quests.(id) do
      {state, _} -> state
      nil -> nil
    end
  end

  defp objective_done?(quests, quest_id, index) do
    with {_state, progress} <- quests.(quest_id),
         {:ok, info} <- Info.get(quest_id),
         %{} = o <- Enum.at(info.objectives, index) do
      Enum.at(progress, index, 0) >= Info.max_progress(o)
    else
      _ -> false
    end
  end

  defp near?(%{position: {_, _, _} = a}, %{position: {_, _, _} = b}),
    do: distance(a, b) <= @use_range

  defp near?(_, _), do: false

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
