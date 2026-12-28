defmodule BezgelorWorld.Sweep.VisibilityAudit do
  @moduledoc """
  A static audit of the quest-state visibility gates (`BezgelorWorld.Zone.VisibilityGates`) over the
  release scope (`BezgelorWorld.Sweep.Scope.quests/0`): no quest's giver, objective target or receiver
  may be hidden at the moment the quest needs it.

  | Role | The moment | The quest log |
  |---|---|---|
  | giver | the quest can be taken | its chain completed (`Quest.Chain`, as `/c quest prep` does), the quest not taken |
  | target | the objective is open | the chain completed; the quest Accepted with the objectives before it done (or every other one done) and this one not |
  | receiver | the quest can be handed in | the chain completed; the quest Achieved (or, for an auto-complete quest, also not taken: it is handed in as it is taken) |

  Givers are not needed for a quest a communicator call offers or a task the zone's list shows, nor
  receivers for one the communicator takes in (`QuestLog.accept/3`, `complete/5`). A role is met when
  one of its spawned units (`Scope.spawned?/1`) is shown at one of its moments; a unit without a gate
  is always shown. The chain is the one for no particular character (`Chain.required/1`): where a
  quest takes any one of several, the one open to the most characters of its faction; the gates
  read only quest state, so a per-race pass would differ only by the quests of such a choice.
  The one gate that also asks for a live event (`Quest.LiveEventGivers.giver_gate/1`) is open for a giver: its
  quests can be taken only while their event is on, whatever the day of the audit.
  Copies of one NPC for different stages are why a role has several units, so a
  hidden copy beside a shown one is not a failure (it is counted, as `hidden_copies`).

  Each role is checked twice:

    * **by its gates alone** (`VisibilityGates.shown?/2`): a role all of whose units are hidden is a
      `gate_failure`, with its cause: `:copy` when another creature of the same name has a gate the
      log meets (the copy for that step of the story; the zone stands the one it has in for it,
      `VisibilityGates.stand_ins/3`), else `:unexplained`;
    * **as the zone shows it** (`VisibilityGates.hidden/3` over the role's units, stand-ins included):
      a role all of whose units are hidden is a `failure`.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.Quest.{Chain, Communicator, Info, LiveEventGivers, QuestLog, Relations}
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Sweep.Scope
  alias BezgelorWorld.Zone.VisibilityGates

  @accepted 1
  @achieved 2
  @completed 3

  @doc """
  Run the audit: `%{quests, units, gated, evaluations, failures, gate_failures, hidden_copies}`. `units`
  counts the (quest, role, unit) triples checked, `gated` those with a gate, `evaluations` the gate
  evaluations. A failure is `%{quest_id, title, zone, role, objective, units, chain}` (`units`: each
  hidden unit with its gate and the gate's conditions); a gate failure has a `cause` too.
  """
  def run(quests \\ Scope.quests()) do
    Relations.warm()
    ctx = %{gates: cache(), names: name_index()}

    acc = %{
      quests: 0,
      units: 0,
      gated: 0,
      evaluations: 0,
      failures: [],
      gate_failures: [],
      hidden_copies: []
    }

    result =
      Enum.reduce(quests, acc, fn q, acc ->
        acc = %{acc | quests: acc.quests + 1}
        Enum.reduce(roles(q), acc, &check_role(&1, q, ctx, &2))
      end)

    :ets.delete(ctx.gates)

    %{
      result
      | failures: Enum.reverse(result.failures),
        gate_failures: Enum.reverse(result.gate_failures),
        hidden_copies: Enum.reverse(result.hidden_copies)
    }
  end

  # [{role, objective index or nil, unit ids, [logs]}]
  defp roles(q) do
    info = q.info
    base = chain_quests(q.id)
    count = length(info.objectives)
    goals = Enum.map(info.objectives, &Info.max_progress/1)
    not_taken = QuestLog.new(base)

    givers = if offered_without_giver?(info), do: [], else: Relations.givers(q.id)
    receivers = if Info.communicator_received?(info), do: [], else: Relations.receivers(q.id)

    targets =
      for {o, i} <- Enum.with_index(info.objectives) do
        in_order = Enum.take(goals, i) ++ List.duplicate(0, count - i)
        all_others = List.replace_at(goals, i, 0)

        logs =
          Enum.uniq([in_order, all_others])
          |> Enum.map(&QuestLog.new(base ++ [own(q.id, @accepted, &1)]))

        {:target, i, targets(Map.put(o, :quest_id, q.id)), logs}
      end

    achieved = QuestLog.new(base ++ [own(q.id, @achieved, goals)])
    hand_in = if Info.auto_complete?(info), do: [achieved, not_taken], else: [achieved]

    [{:giver, nil, givers, [not_taken]} | targets] ++ [{:receiver, nil, receivers, hand_in}]
  end

  defp own(id, state, progress),
    do: %{id: id, state: state, flags: 0, objectives: progress, reset: nil}

  defp offered_without_giver?(info) do
    Communicator.delivered?(info.id) or
      (Info.field(info, :type) == 11 and Info.starter_items(info) == [])
  end

  defp chain_quests(quest_id) do
    case Chain.required(quest_id) do
      {:ok, ids, _truncated?} -> for id <- ids, do: own(id, @completed, [])
      :error -> []
    end
  end

  # The creatures an objective names (`DayOne.Knowledge.plan/1`).
  defp targets(o) do
    case Knowledge.plan(o) do
      {kind, ids} when kind in [:kill, :activate, :talk] and is_list(ids) -> ids
      {:use_item, _item, ids} -> ids
      {:mixed, use, fight} -> use ++ fight
      {:holdout, holdout} -> Knowledge.attackers(holdout)
      {:spell, _spell, ids} -> ids
      _ -> []
    end
    |> Enum.uniq()
  end

  defp check_role({_role, _index, [], _logs}, _q, _ctx, acc), do: acc

  defp check_role({role, index, ids, logs}, q, ctx, acc) do
    spawned = Enum.filter(ids, &Scope.spawned?/1)

    gates =
      for id <- spawned,
          g = gate(ctx, id),
          g != nil and not in_season?(role, g, q.id),
          into: %{},
          do: {id, g}

    acc = %{acc | units: acc.units + length(spawned), gated: acc.gated + map_size(gates)}

    if map_size(gates) == 0 do
      acc
    else
      acc = %{acc | evaluations: acc.evaluations + map_size(gates) * length(logs)}

      raw_hidden =
        for {id, g} <- gates, not Enum.any?(logs, &VisibilityGates.shown?(g, &1)), do: {id, g}

      # As the zone shows them: its units, one per creature.
      zone = %{
        creatures:
          Map.new(Enum.with_index(spawned), fn {id, i} -> {i, %{entity: %{creature_id: id}}} end)
      }

      shown_by_zone? =
        Enum.any?(logs, fn log ->
          hidden = VisibilityGates.hidden(zone, gates, log)
          map_size(zone.creatures) > MapSet.size(hidden)
        end)

      entry = fn units ->
        %{
          quest_id: q.id,
          title: q.title,
          zone: q.zone,
          role: role,
          objective: index,
          units: Enum.map(units, &describe(&1, hd(logs))),
          chain: length(chain_quests(q.id))
        }
      end

      cond do
        raw_hidden == [] ->
          acc

        length(raw_hidden) < length(spawned) ->
          copies = %{
            quest_id: q.id,
            role: role,
            objective: index,
            hidden: Enum.map(raw_hidden, &elem(&1, 0))
          }

          %{acc | hidden_copies: [copies | acc.hidden_copies]}

        true ->
          gate_failure = Map.put(entry.(raw_hidden), :cause, cause(raw_hidden, logs, ctx))
          acc = %{acc | gate_failures: [gate_failure | acc.gate_failures]}
          if shown_by_zone?, do: acc, else: %{acc | failures: [entry.(raw_hidden) | acc.failures]}
      end
    end
  end

  # A giver whose gate waits for the live event of this quest: in view at the moment the quest can be taken.
  defp in_season?(:giver, {:event_giver, events, _quests}, quest_id),
    do: LiveEventGivers.event_of(quest_id) in events

  defp in_season?(_role, _gate, _quest_id), do: false

  # A creature of the same name whose gate one of the moment's logs meets: the copy for that step.
  defp cause(hidden, logs, ctx) do
    copy? =
      Enum.any?(hidden, fn {id, _g} ->
        name = Knowledge.creature_name(id)

        Enum.any?(Map.get(ctx.names, name, []), fn other ->
          other_gate = if other != id, do: gate(ctx, other)
          other_gate != nil and Enum.any?(logs, &VisibilityGates.shown?(other_gate, &1))
        end)
      end)

    if copy?, do: :copy, else: :unexplained
  end

  defp describe({id, g}, log) do
    %{
      creature_id: id,
      name: Knowledge.creature_name(id),
      gate: g,
      conditions: conditions(g, log, 0)
    }
  end

  # The gate's conditions, nested entries expanded, each with its verdict on `log`.
  defp conditions(id, log, depth) when depth < 4 do
    case Prerequisite.trace(id, %{quests: log}) do
      {:ok, flags, results} ->
        %{
          id: id,
          flags: flags,
          conditions:
            for {{type, _cmp, object, _value} = c, verdict} <- results do
              %{
                condition: c,
                verdict: verdict,
                nested: if(type == 11, do: conditions(object, log, depth + 1)),
                state: if(type != 11, do: QuestLog.quest_state(log, object))
              }
            end
        }

      :error ->
        %{id: id, missing: true}
    end
  end

  defp conditions(id, _log, _depth), do: %{id: id, too_deep: true}

  @doc "One line for a failure, for a person."
  def format(failure) do
    where = if failure.objective, do: " objective #{failure.objective}", else: ""
    cause = if Map.has_key?(failure, :cause), do: " [#{failure.cause}]", else: ""

    units =
      Enum.map_join(failure.units, "; ", fn u ->
        "#{u.name || "?"} #{u.creature_id} gate #{inspect(u.gate)} #{format_conditions(u.conditions)}"
      end)

    "#{failure.quest_id} #{inspect(failure.title)} (#{failure.zone}, chain #{failure.chain}) #{failure.role}#{where}#{cause}: #{units}"
  end

  # type/comparison/object/value=verdict, OR or AND as the entry's flags say.
  defp format_conditions(%{conditions: cs, flags: flags}) do
    joiner = if Bitwise.band(flags, 1) == 1, do: " OR ", else: " AND "

    "[" <>
      Enum.map_join(cs, joiner, fn %{
                                     condition: {t, c, o, v},
                                     verdict: verdict,
                                     nested: nested,
                                     state: state
                                   } ->
        inner = if nested, do: format_conditions(nested), else: ""
        st = if state != nil, do: " (state #{state})", else: ""
        "#{t}/#{c}/#{o}/#{v}=#{verdict}#{st}#{inner}"
      end) <> "]"
  end

  defp format_conditions(other), do: inspect(other)

  # -- lookups --------------------------------------------------------------------------------------

  defp cache, do: :ets.new(:visibility_audit_gates, [:set, :private])

  defp gate(ctx, id) do
    case :ets.lookup(ctx.gates, id) do
      [{^id, g}] ->
        g

      [] ->
        g = VisibilityGates.gate(id)
        :ets.insert(ctx.gates, {id, g})
        g
    end
  end

  # Creature2 ids by name.
  defp name_index do
    for c <- Store.list(:creatures_full),
        name = Knowledge.text(Map.get(c, :localizedTextIdName)),
        is_binary(name),
        reduce: %{} do
      acc -> Map.update(acc, name, [c[:ID]], &[c[:ID] | &1])
    end
  end
end
