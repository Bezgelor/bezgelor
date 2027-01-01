defmodule BezgelorWorld.EncounterSim.InitializationCoreY83SimTest do
  @moduledoc """
  The published encounter-simulator run of the Initialization Core Y-83 (Level 3 attempt): twenty bots
  (`EncounterSim.Raid.composition(20, healers: 5)`: 2 tanks, 5 healers, 13 damage dealers) at level 50 in
  dungeon gear fight the three Prime Evolutionary Operants. The bots follow `EncounterSim.Strategies.
  InitializationCoreY83` (damage on the compromised Operant, the tanks on the other two in line with their links,
  a run out of the Transmission's maze). Asserts the tuning target: a kill within the attempt and within ten
  minutes (designed, docs/design/designed-values.md "Initialization Core Y-83").

  On demand (real time, up to fifteen minutes):

      cd apps/bezgelor_world
      SIM_ATTEMPTS=1 SIM_LIMIT_S=840 SIM_REPORT=../../docs/community/test-reports/initialization-core-y83-sim-2026-10-14 \\
        ../../scripts/limited.sh mix test test/encounter_sim/initialization_core_y83_sim_test.exs --include encounter_sim

  `SIM_REPORT` is a path without extension (`.json` and `.md` are written); `SIM_ATTEMPTS` (default 2),
  `SIM_LIMIT_S` (default 840) bound the pulls; `SIM_DAMAGE_SCALE` and `SIM_BOSS_HEALTH` are what-if tuning;
  `SIM_NO_ASSERT=1` only measures.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.EncounterSim
  alias BezgelorWorld.EncounterSim.Report

  @moduletag :encounter_sim
  @moduletag :database
  @moduletag timeout: :infinity

  @encounter "prime_evolutionary_operants"

  # The tuning target: a kill within this many seconds (designed).
  @target_s 600

  # Retail evidence for timings (docs/raids/initialization-core-y83.md).
  @reference %{
    @encounter =>
      "Radiation Bath first at 27 s, then every ~26 s, 40 s after a Transmission; switches at 60 and 20 % (RaidCore); Nanostrain Infusion at 15 stacks corrupts a Purifier; " <>
        "the developers called the raid a boss in a box, under 30 minutes in all; no published kill time"
  }

  setup do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true, ownership_timeout: :infinity)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    :ok
  end

  defp env_float(name), do: (v = System.get_env(name)) && String.to_float(v)
  defp env_int(name), do: (v = System.get_env(name)) && String.to_integer(v)

  test "Initialization Core Y-83: twenty bots kill the Prime Evolutionary Operants" do
    runs = String.to_integer(System.get_env("SIM_RUNS", "1"))

    reports =
      for n <- 1..runs do
        report =
          EncounterSim.run(
            world_id: 3040,
            encounter: @encounter,
            # 2 tanks, 5 healers, 13 damage dealers in dungeon gear (EncounterSim.Raid)
            group_size: 20,
            healers: 5,
            gear: :dungeon,
            attempts: String.to_integer(System.get_env("SIM_ATTEMPTS", "2")),
            time_limit_ms: String.to_integer(System.get_env("SIM_LIMIT_S", "840")) * 1000,
            seed: n,
            boss_damage_scale: env_float("SIM_DAMAGE_SCALE"),
            boss_health: env_int("SIM_BOSS_HEALTH")
          )

        last = List.last(report.attempts)

        IO.puts(
          "[sim] #{@encounter} run #{n}: #{report.result} ttk=#{inspect(report.time_to_kill_s)} wipes=#{report.wipes} " <>
            "deaths=#{report.attempts |> Enum.map(& &1.deaths) |> Enum.sum()} boss_end=#{last.boss_health_pct_at_end}% " <>
            "raid_dps=#{last.group |> Enum.map(& &1.dps) |> Enum.sum()} taken=#{last.group |> Enum.map(& &1.damage_taken) |> Enum.sum()} " <>
            "healed=#{last.group |> Enum.map(& &1.healing_received) |> Enum.sum()} dur=#{last.duration_s}s"
        )

        report
      end

    commit = System.cmd("git", ["rev-parse", "--short", "HEAD"], stderr_to_stdout: true) |> elem(0) |> String.trim()

    doc =
      Report.document(reports, %{
        instance: "Initialization Core Y-83 (normal)",
        commit: commit,
        reference: @reference,
        command:
          "cd apps/bezgelor_world && SIM_ATTEMPTS=1 SIM_LIMIT_S=840 SIM_REPORT=<path> ../../scripts/limited.sh mix test test/encounter_sim/initialization_core_y83_sim_test.exs --include encounter_sim",
        notes: [
          "Bots: a 20-player raid (EncounterSim.Raid.composition(20, healers: 5)): 2 tanks, 5 healers (Medic, Esper, Spellslinger), 13 damage dealers of every class; level 50 in dungeon gear, unlimited resources.",
          "The three Operants are pulled fresh in their own instance. The bots put the damage on the compromised Operant, the tanks hold the other two in line with their links, and in a Transmission they run out of the maze along a bearing that stays in the gaps (EncounterSim.Strategies.InitializationCoreY83).",
          "Numbers are the encounter tuning in initialization-core-y83.json (damage scale 1.0); cadences are RaidCore's where it gives them (docs/raids/initialization-core-y83.md); the health is what this simulation set (docs/design/designed-values.md)."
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

    unless System.get_env("SIM_NO_ASSERT") do
      for r <- reports do
        assert r.kill, "#{r.encounter}: no kill in #{length(r.attempts)} pulls"
        assert r.time_to_kill_s <= @target_s, "#{r.encounter}: #{r.time_to_kill_s} s"
      end
    end
  end
end
