defmodule BezgelorWorld.EncounterSim.RedmoonTerrorSimTest do
  @moduledoc """
  The published encounter-simulator run of the Redmoon Terror (Level 3, #331): twenty bots
  (`EncounterSim.Raid.composition(20, healers: 5)`: 2 tanks, 5 healers, 13 damage dealers) at level 50 in
  dungeon gear fight the seven bosses (`EncounterSim.Strategies.RedmoonTerror`: the saw lanes of the Shredder, the
  spread and the laser of the Robomination, the airlock anchors of Mordechai, the Navigation Core started before the
  Starmap). Asserts the tuning target: a kill within the attempt and within ten minutes (Mordechai within five;
  designed, docs/design/designed-values.md "Redmoon Terror").

  On demand (real time, up to ten minutes a boss):

      cd apps/bezgelor_world
      SIM_ENCOUNTERS=swabbie_skili SIM_ATTEMPTS=1 SIM_LIMIT_S=600 SIM_REPORT=/tmp/swabbie \\
        ../../scripts/limited.sh mix test test/encounter_sim/redmoon_terror_sim_test.exs --include encounter_sim

  `SIM_REPORT` is a path without extension (`.json` and `.md` are written; `SIM_PREVIOUS`, comma-separated `.json`
  paths, merges earlier invocations' runs into the document); `SIM_ENCOUNTERS` limits the bosses; `SIM_ATTEMPTS`
  (default 2), `SIM_LIMIT_S` (default 720) bound the pulls; `SIM_DAMAGE_SCALE`, `SIM_BOSS_HEALTH` and `SIM_HEALTHS`
  (`boss:health,...`) are what-if tuning; `SIM_NO_ASSERT=1` only measures.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.EncounterSim
  alias BezgelorWorld.EncounterSim.Report

  @moduletag :encounter_sim
  @moduletag :database
  @moduletag timeout: :infinity

  @all ~w(swabbie_skili robomination engineers mordechai_redmoon star_eater starmap laveka)

  # The tuning target: a kill within this many seconds (Mordechai: the challenge asks for 4 minutes; designed).
  @targets %{
    "swabbie_skili" => 600,
    "robomination" => 600,
    "engineers" => 600,
    "mordechai_redmoon" => 300,
    "star_eater" => 600,
    "starmap" => 600,
    "laveka" => 600
  }

  # Retail evidence for timings (docs/raids/redmoon-terror.md).
  @reference %{
    "swabbie_skili" => "the saws at the end of each leg, waves at 11/45/66 % of a leg, lanes W/M/E (RaidCore); no published kill time",
    "robomination" => "Crush 7.5 s then 17.5 s, laser 18.5 s then 42.5 s, belch 15.6 s then 31.75 s, arms every 45 s, mazes at 75 and 50 % (RaidCore); no published kill time",
    "engineers" => "Liquidate 12 s then 22 s, Electroshock 11 s then 18 s, cores at 30 %, Engine Heat (RaidCore); no published kill time",
    "mordechai_redmoon" => "airlocks at 85/60/35/10 %, Shatter Shock 11 s then 22 s, Vicious Barrage 19 s then 44 s, orbs 22 s then 27 s (RaidCore); the challenge asks for under 4 minutes; no published kill time",
    "star_eater" => "Chaos Orbs at 85 % then 80 s and 85 s, the Supernova at 65/35/5 % with a 25 s wipe (RaidCore); no published kill time",
    "starmap" => "an asteroid every 26 s, a World Ender from 52 s every 78 s, Catastrophic Solar Event at 75/45/12 % (RaidCore); no published kill time",
    "laveka" => "barriers at 75/50/25 % (RaidCore), 25 Apparitions within 15 s (challenge 5354); no published kill time"
  }

  setup do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true, ownership_timeout: :infinity)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    :ok
  end

  defp env_float(name), do: (v = System.get_env(name)) && String.to_float(v)
  defp env_int(name), do: (v = System.get_env(name)) && String.to_integer(v)

  # What-if health per boss: SIM_HEALTHS=swabbie_skili:12000000,laveka:9000000 (SIM_BOSS_HEALTH applies to all).
  defp health_for(encounter) do
    per = for pair <- String.split(System.get_env("SIM_HEALTHS", ""), ",", trim: true), [k, v] = String.split(pair, ":"), into: %{}, do: {k, String.to_integer(v)}
    Map.get(per, encounter) || env_int("SIM_BOSS_HEALTH")
  end

  defp encounters do
    case System.get_env("SIM_ENCOUNTERS") do
      nil -> @all
      list -> String.split(list, ",", trim: true)
    end
  end

  test "Redmoon Terror: twenty bots kill Mordechai Redmoon" do
    runs = String.to_integer(System.get_env("SIM_RUNS", "1"))

    reports =
      for encounter <- encounters(), n <- 1..runs do
        report =
          EncounterSim.run(
            world_id: 3032,
            encounter: encounter,
            # 2 tanks, 5 healers, 13 damage dealers in dungeon gear (EncounterSim.Raid)
            group_size: 20,
            healers: 5,
            gear: :dungeon,
            attempts: String.to_integer(System.get_env("SIM_ATTEMPTS", "2")),
            time_limit_ms: String.to_integer(System.get_env("SIM_LIMIT_S", "720")) * 1000,
            seed: n,
            boss_damage_scale: env_float("SIM_DAMAGE_SCALE"),
            boss_health: health_for(encounter)
          )

        last = List.last(report.attempts)

        IO.puts(
          "[sim] #{encounter} run #{n}: #{report.result} ttk=#{inspect(report.time_to_kill_s)} wipes=#{report.wipes} " <>
            "deaths=#{report.attempts |> Enum.map(& &1.deaths) |> Enum.sum()} boss_end=#{last.boss_health_pct_at_end}% " <>
            "raid_dps=#{last.group |> Enum.map(& &1.dps) |> Enum.sum()} taken=#{last.group |> Enum.map(& &1.damage_taken) |> Enum.sum()} " <>
            "healed=#{last.group |> Enum.map(& &1.healing_received) |> Enum.sum()} dur=#{last.duration_s}s"
        )

        report
      end

    commit = System.cmd("git", ["rev-parse", "--short", "HEAD"], stderr_to_stdout: true) |> elem(0) |> String.trim()

    previous = for path <- String.split(System.get_env("SIM_PREVIOUS", ""), ",", trim: true), run <- Report.runs_from_file(path), do: run
    order = Map.new(Enum.with_index(@all))
    all_runs = Enum.sort_by(previous ++ reports, &Map.get(order, &1.encounter, 99))

    doc =
      Report.document(all_runs, %{
        instance: "Redmoon Terror (normal)",
        commit: commit,
        reference: @reference,
        command:
          "cd apps/bezgelor_world && SIM_ENCOUNTERS=<boss> SIM_ATTEMPTS=1 SIM_LIMIT_S=600 SIM_REPORT=<path> ../../scripts/limited.sh mix test test/encounter_sim/redmoon_terror_sim_test.exs --include encounter_sim (one boss is up to ten minutes; SIM_PREVIOUS=<a.json>,<b.json> merges invocations into one document)",
        notes: [
          "Bots: a 20-player raid (EncounterSim.Raid.composition(20, healers: 5)): 2 tanks, 5 healers (Medic, Esper, Spellslinger), 13 damage dealers of every class; level 50 in dungeon gear, unlimited resources.",
          "Each boss is pulled fresh in its own instance (EncounterSim.Strategies.RedmoonTerror): the raid follows the Shredder along the bridge and stands in the safe lane for each saw; spreads out round the Robomination, keeps out of its laser and steps out of every Crush; stands at the airlock anchors for Mordechai; the Starmap is started by a bot at the Navigation Core.",
          "Boss numbers are the encounter tuning in redmoon-terror.json, set by this simulation (the client-table formula x 0.45 left Mordechai at 65 % after 9 minutes: the bots deal 20,000 to 60,000 damage a second to a boss that can be hurt); damage scale 1.0; cadences are RaidCore's where it gives them (docs/raids/redmoon-terror.md). The Robomination's arms and Scanning Eye take the boss's ratio to the formula."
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
        assert r.time_to_kill_s <= @targets[r.encounter], "#{r.encounter}: #{r.time_to_kill_s} s"
      end
    end
  end
end
