defmodule BezgelorWorld.EncounterSim.Report do
  @moduledoc """
  Publishing encounter-simulator runs (`docs/community/test-reports/`): one
  JSON document (schema `bezgelor.encounter_sim.v1`) and its Markdown summary.

  `bezgelor.encounter_sim.v1`: `schema`, `date`, `commit`, `instance`,
  `command` (reproduces the run), `notes`, `runs` (every
  `BezgelorWorld.EncounterSim.run/1` report: `encounter`, `name`,
  `difficulty`, `boss_creature_id`, `boss_max_health`, `result`, `kill`,
  `time_to_kill_s`, `wipes`, `attempts` [per pull: `result`, `duration_s`,
  `boss_health_pct_at_end`, `deaths`, `phases`, `mechanic_events`,
  `moments_of_opportunity`, `group` (per bot: damage dealt, DPS, damage
  taken, healing received, heals cast, deaths), `mechanics` (per Spell4: hits
  on the group, players hit, casts and, in reports written since it is counted,
  the health it took: `damage`), `damage_without_spell`,
  `damage_taken_by_source`], `group`, `settings`),
  and `summary` (per encounter: runs, kills, median time to kill, wipes,
  deaths, retail reference times).
  """

  @doc "The publishable document."
  def document(runs, meta) do
    %{
      schema: "bezgelor.encounter_sim.v1",
      date: Map.get(meta, :date, Date.to_iso8601(Date.utc_today())),
      commit: Map.get(meta, :commit),
      instance: Map.get(meta, :instance),
      command: Map.get(meta, :command),
      notes: Map.get(meta, :notes, []),
      summary: summary(runs, Map.get(meta, :reference, %{})),
      runs: runs
    }
  end

  @doc """
  The runs of a document written earlier (`to_json/1`), to publish several
  invocations as one document: the JSON read back with atom keys (values stay
  strings, which the Markdown prints the same way).
  """
  @spec runs_from_file(Path.t()) :: [map()]
  def runs_from_file(path) do
    path |> File.read!() |> Jason.decode!(keys: :atoms) |> Map.fetch!(:runs) |> Enum.map(&revive/1)
  end

  # `result` and the attempts' `result` are atoms in a live run; `kill` stays a boolean.
  defp revive(%{} = run) do
    run
    |> Map.update(:result, nil, &String.to_atom/1)
    |> Map.update(:attempts, [], fn attempts -> Enum.map(attempts, &Map.update(&1, :result, nil, fn r -> String.to_atom(r) end)) end)
  end

  @doc "The document as JSON (atoms, tuples and sets made plain)."
  def to_json(doc), do: doc |> jsonable() |> Jason.encode!(pretty: true)

  @doc "Per encounter: runs, kills, median and range of time to kill, wipes, deaths."
  def summary(runs, reference \\ %{}) do
    runs
    |> Enum.group_by(& &1.encounter)
    |> Enum.map(fn {encounter, rs} ->
      times = rs |> Enum.map(& &1.time_to_kill_s) |> Enum.reject(&is_nil/1) |> Enum.sort()
      deaths = rs |> Enum.flat_map(& &1.attempts) |> Enum.map(& &1.deaths) |> Enum.sum()

      %{
        encounter: encounter,
        name: hd(rs).name,
        boss_max_health: hd(rs).boss_max_health,
        runs: length(rs),
        kills: Enum.count(rs, & &1.kill),
        median_time_to_kill_s: median(times),
        min_time_to_kill_s: List.first(times),
        max_time_to_kill_s: List.last(times),
        wipes: rs |> Enum.map(& &1.wipes) |> Enum.sum(),
        deaths: deaths,
        reference: Map.get(reference, encounter)
      }
    end)
    |> Enum.sort_by(& &1.encounter)
  end

  defp median([]), do: nil

  defp median(list) do
    n = length(list)
    if rem(n, 2) == 1, do: Enum.at(list, div(n, 2)), else: Float.round((Enum.at(list, div(n, 2) - 1) + Enum.at(list, div(n, 2))) / 2, 1)
  end

  @doc "The document's Markdown summary."
  def markdown(doc) do
    """
    # Encounter simulator: #{doc.instance} (#{doc.date})

    The raw numbers are in the JSON file of the same name (schema
    `#{doc.schema}`). All data is synthetic: in-process bot players (a tank,
    a healer and damage dealers; groups of #{group_sizes(doc)}) fighting each boss in a real
    zone instance on a test server. Commit `#{doc.commit}`.

    Reproduce:

    ```bash
    #{doc.command}
    ```

    ## Summary

    | Encounter | Boss health | Runs | Kills | Time to kill (median, range) | Wipes | Deaths | Retail reference |
    |---|---|---|---|---|---|---|---|
    #{Enum.map_join(doc.summary, "\n", &summary_row/1)}

    #{Enum.map_join(doc.notes, "\n", &"- #{&1}")}

    ## Runs

    #{Enum.map_join(doc.runs, "\n\n", &run_section/1)}
    """
  end

  defp group_sizes(doc) do
    doc.runs
    |> Enum.map(&Map.get(&1, :group_size, length(&1.group)))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.join(", ")
  end

  defp summary_row(s) do
    ttk =
      case s.median_time_to_kill_s do
        nil -> "no kill"
        m -> "#{fmt_s(m)} (#{fmt_s(s.min_time_to_kill_s)}-#{fmt_s(s.max_time_to_kill_s)})"
      end

    "| #{s.name} | #{s.boss_max_health} | #{s.runs} | #{s.kills} | #{ttk} | #{s.wipes} | #{s.deaths} | #{s.reference || ""} |"
  end

  defp run_section(run) do
    attempts =
      Enum.map_join(run.attempts, "\n", fn a ->
        "| #{a.attempt} | #{a.result} | #{fmt_s(a.duration_s)} | #{a.boss_health_pct_at_end}% | #{a.deaths} | #{a.moments_of_opportunity} | " <>
          Enum.join(Enum.map(a.mechanic_events, &"#{&1.mechanic} #{&1.outcome} @#{&1.at_s}s") ++ Enum.map(Map.get(a, :encounter_events, []) |> Enum.reject(&(to_string(&1.event) == "engaged")), &"ENCOUNTER #{&1.event} @#{&1.at_s}s"), ", ") <> " |"
      end)

    last = List.last(run.attempts)

    group =
      if length(last.group) <= 8 do
        Enum.map_join(last.group, "\n", fn g ->
          "| #{g.role} | #{g.class} | #{g.dps} | #{g.damage_dealt} | #{g.damage_taken} | #{g.healing_received} | #{g.deaths} |"
        end)
      else
        # A raid: one row per role and class (players, mean DPS, totals).
        last.group
        |> Enum.group_by(&{&1.role, &1.class})
        |> Enum.sort_by(fn {{role, class}, _} -> {role_order(role), class} end)
        |> Enum.map_join("\n", fn {{role, class}, gs} ->
          n = length(gs)
          "| #{role} x#{n} | #{class} | #{div(Enum.sum(Enum.map(gs, & &1.dps)), n)} | #{Enum.sum(Enum.map(gs, & &1.damage_dealt))} | " <>
            "#{Enum.sum(Enum.map(gs, & &1.damage_taken))} | #{Enum.sum(Enum.map(gs, & &1.healing_received))} | #{Enum.sum(Enum.map(gs, & &1.deaths))} |"
        end)
      end

    timeline =
      case Map.get(last, :timeline, []) do
        [] ->
          ""

        rows ->
          "\nThe pull over time (every 30 s):\n\n| Time | Players alive | Boss health | Boss from spawn |\n|---|---|---|---|\n" <>
            Enum.map_join(rows, "\n", &"| #{fmt_s(&1.t_s)} | #{&1.alive} / #{&1.players} | #{&1.boss_health_pct}% | #{&1[:boss_from_anchor_m]} m |") <> "\n"
      end

    event =
      case Map.get(last, :event) do
        %{status: status} = e -> "\nPublic event: #{status}#{if e[:units], do: ", #{e[:units]} unit(s)", else: ""}.\n"
        _ -> ""
      end

    mechanics =
      last.mechanics
      |> Enum.take(12)
      |> Enum.map_join("\n", fn m ->
        # (a report written before damage was counted per spell has none)
        "| #{m.spell4_id} | #{m.name} | #{m.casts} | #{m.hits} | #{m.players_hit} | #{m[:damage] || "-"} |"
      end)

    no_spell =
      case Map.get(last, :damage_without_spell, 0) do
        0 -> ""
        n -> "\nDamage no spell did (a fall, a drain, a script's own): #{n}.\n"
      end

    """
    ### #{run.name} (#{run.difficulty}): #{run.result}#{if run.time_to_kill_s, do: " in #{fmt_s(run.time_to_kill_s)}", else: ""}, #{run.wipes} wipe(s)

    | Pull | Result | Duration | Boss health left | Deaths | MoO | Mechanics |
    |---|---|---|---|---|---|---|
    #{attempts}

    Last pull, #{if length(last.group) <= 8, do: "per bot", else: "per role and class (#{length(last.group)} bots#{if Map.get(last, :late_joiners, 0) > 0, do: ", #{last.late_joiners} joined mid-fight", else: ""})"}:

    | Role | Class | DPS | Damage dealt | Damage taken | Healing received | Deaths |
    |---|---|---|---|---|---|---|
    #{group}
    #{timeline}#{event}
    Mechanics that hit the group (last pull):

    | Spell4 | Name | Casts | Hits | Players hit | Damage |
    |---|---|---|---|---|---|
    #{mechanics}
    #{no_spell}
    """
  end

  defp role_order(role) when role in [:tank, "tank"], do: 0
  defp role_order(role) when role in [:healer, "healer"], do: 1
  defp role_order(_), do: 2

  defp fmt_s(nil), do: "-"
  defp fmt_s(s) when is_number(s), do: "#{div(trunc(s), 60)}:#{String.pad_leading(Integer.to_string(rem(trunc(s), 60)), 2, "0")}"

  # Atoms and tuples into JSON-friendly values.
  defp jsonable(%MapSet{} = s), do: s |> MapSet.to_list() |> jsonable()
  defp jsonable(%{__struct__: _} = s), do: s |> Map.from_struct() |> jsonable()
  defp jsonable(m) when is_map(m), do: Map.new(m, fn {k, v} -> {to_string(k), jsonable(v)} end)
  defp jsonable(l) when is_list(l), do: Enum.map(l, &jsonable/1)
  defp jsonable(t) when is_tuple(t), do: t |> Tuple.to_list() |> jsonable()
  defp jsonable(a) when is_atom(a) and a not in [nil, true, false], do: to_string(a)
  defp jsonable(v), do: v
end
