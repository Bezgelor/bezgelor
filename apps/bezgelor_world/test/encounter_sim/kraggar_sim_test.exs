defmodule BezgelorWorld.EncounterSim.KraggarSimTest do
  @moduledoc """
  The published encounter-simulator run of Kraggar the Earth-Render (open-world
  boss, Level 3): groups of `SIM_SIZES` (default 10, 20 and 30) level-50 bots
  in purple dungeon gear summon him in a zone of their own and fight him; with
  `SIM_JOINS` (default `"90:4"`: four players at 90 s) the 20-bot run also has
  late joiners. Asserts the tuning target: the group he is balanced for (20)
  kills him within the limit; a group of 10 may not (it is reported).

  On demand (real time, up to 12 minutes per pull):

      cd apps/bezgelor_world
      SIM_REPORT=../../docs/community/test-reports/kraggar-sim-2026-10-12 \\
        LIMIT_HEAVY=1 ../../scripts/limited.sh mix test test/encounter_sim/kraggar_sim_test.exs --include encounter_sim

  `SIM_REPORT` is a path without extension (`.json` and `.md` are written);
  `SIM_SIZES` ("10,20,30"), `SIM_JOINS` ("90:4,200:3", `seconds:count`),
  `SIM_GEAR` (quest, dungeon, raid), `SIM_ATTEMPTS` (default 2), `SIM_LIMIT_S`
  (default 900), `SIM_RUNS` (default 1), `SIM_DAMAGE_SCALE` and
  `SIM_BOSS_HEALTH` (what-if on top of the JSON's `tuning`).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.EncounterSim
  alias BezgelorWorld.EncounterSim.Report

  @moduletag :encounter_sim
  @moduletag :database
  @moduletag timeout: :infinity

  # Retail reference for the report: nothing published for Kraggar's kill time (guess).
  @reference "none published; balanced for 20 (official 2015 post); 5-15 min is the guess"

  setup do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true, ownership_timeout: :infinity)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    :ok
  end

  defp env_float(name), do: (v = System.get_env(name)) && String.to_float(v)
  defp env_int(name), do: (v = System.get_env(name)) && String.to_integer(v)

  defp sizes, do: System.get_env("SIM_SIZES", "10,20,30") |> String.split(",", trim: true) |> Enum.map(&String.to_integer/1)

  defp joins do
    System.get_env("SIM_JOINS", "90:4")
    |> String.split(",", trim: true)
    |> Enum.map(fn pair ->
      [at, count] = String.split(pair, ":")
      %{at_s: String.to_integer(at), count: String.to_integer(count)}
    end)
  end

  test "Kraggar the Earth-Render: groups of 10, 20 and 30 (and late joiners) fight him in the open world" do
    runs = String.to_integer(System.get_env("SIM_RUNS", "1"))

    reports =
      for size <- sizes(), n <- 1..runs do
        # The 20-bot run also has late joiners (a world boss is joined mid-fight).
        joins = if size == 20, do: joins(), else: []

        report =
          EncounterSim.run(
            world_boss: "kraggar",
            group_size: size,
            joins: joins,
            gear: %{"quest" => :quest, "dungeon" => :dungeon, "raid" => :raid}[System.get_env("SIM_GEAR", "dungeon")],
            attempts: String.to_integer(System.get_env("SIM_ATTEMPTS", "2")),
            time_limit_ms: String.to_integer(System.get_env("SIM_LIMIT_S", "900")) * 1000,
            seed: n,
            boss_damage_scale: env_float("SIM_DAMAGE_SCALE"),
            boss_health: env_int("SIM_BOSS_HEALTH")
          )

        report = Map.put(report, :encounter, "kraggar-#{size}#{if joins != [], do: "+#{Enum.sum(Enum.map(joins, & &1.count))}", else: ""}")

        IO.puts(
          "[sim] kraggar #{size}: #{report.result} ttk=#{inspect(report.time_to_kill_s)} wipes=#{report.wipes} " <>
            "deaths=#{report.attempts |> Enum.map(& &1.deaths) |> Enum.sum()}"
        )

        report
      end

    commit = System.cmd("git", ["rev-parse", "--short", "HEAD"], stderr_to_stdout: true) |> elem(0) |> String.trim()

    # Runs written by earlier invocations (SIM_PREVIOUS, comma-separated .json paths): one document for several.
    previous = for path <- String.split(System.get_env("SIM_PREVIOUS", ""), ",", trim: true), run <- Report.runs_from_file(path), do: run

    runs =
      (previous ++ reports)
      |> Enum.map(&Map.put(&1, :name, label(&1.encounter)))
      |> Enum.sort_by(&{&1.group_size, &1.joiners})

    doc =
      Report.document(runs, %{
        instance: "Kraggar the Earth-Render (open-world boss)",
        commit: commit,
        reference: Map.new(runs, &{&1.encounter, @reference}),
        command:
          "cd apps/bezgelor_world && SIM_SIZES=20 SIM_JOINS=90:4,200:3 SIM_ATTEMPTS=1 SIM_LIMIT_S=900 SIM_REPORT=<path> ../../scripts/limited.sh mix test test/encounter_sim/kraggar_sim_test.exs --include encounter_sim " <>
            "(one invocation per group size, each at most 10 minutes; SIM_PREVIOUS=<a.json>,<b.json> merges their reports into one document)",
        notes: [
          "Bots: level 50, purple dungeon gear (Warrior: 46,000 health, 10,000 armor; EncounterSim.Kit), unlimited resources, 0.7 chance to step out of a telegraph whose cast gives 0.5 s or more, one interrupt each when his armor is finite.",
          "The boss is summoned through his map script in a zone of its own (no instance); his health (the client formula's 14,264,587 before the 2026-10-12 Stamina term, 16,781,287 now) and damage scale (1.0, the retail formula) are the `tuning` of his encounter in world-bosses.json.",
          "One pull of at most 900 s per run: a run that ends without a kill timed out.",
          "A 'death' is a bot at 0 health; nobody is resurrected during the pull.",
          "No retail kill time is published; the 5-15 minute range is a guess for a world boss balanced for 20."
        ]
      })

    case System.get_env("SIM_REPORT") do
      nil ->
        :ok

      path ->
        File.write!(path <> ".json", Report.to_json(doc))
        File.write!(path <> ".md", Report.markdown(doc))
    end

    IO.puts(Report.markdown(doc) |> String.split("## Runs") |> hd())

    for r <- reports, String.starts_with?(r.encounter, "kraggar-20") do
      assert r.kill, "#{r.encounter}: no kill in #{length(r.attempts)} pulls"
    end
  end

  # "kraggar-20+7" is 20 bots with 7 joining mid-fight.
  defp label(encounter) do
    case Regex.run(~r/^kraggar-(\d+)(?:\+(\d+))?$/, encounter) do
      [_, size] -> "Kraggar, #{size} players"
      [_, size, late] -> "Kraggar, #{size} players, #{late} more joining mid-fight"
      _ -> encounter
    end
  end
end
