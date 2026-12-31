defmodule BezgelorWorld.PublicEvent.Definitions do
  @moduledoc """
  How each open-world public event runs on this server: what starts it, where
  its area is, which creatures are its units, which objectives follow which,
  and the extra credit rules. The client tables say what an event's
  objectives are but not how it is driven (the retail server knew; NexusForever
  drives only instanced events, from scripts), so these are **designed** and
  labelled in `priv/data/public_event_definitions.json` (bezgelor_data), one
  entry per event with its basis.

  Fields (all optional except `id`):

    * `start` - `%{kind: :proximity | :timer | :zone | :script, ...}`:
      * `:proximity` - starts when a player comes within `radius` of the anchor
        and the event's static units are alive (a boss standing in its camp);
      * `:timer` - starts every `interval_ms` (+ up to `jitter_ms`), first after
        `initial_delay_ms`, while players are in the world;
      * `:zone` - starts when a player enters `zone_id` (or a sub-zone);
      * `:script` (default) - only scripts, GM commands and the portal start it.
    * `anchor` - `{x, y, z}`; default the event's WorldLocation2, else its
      first objective's.
    * `radius` - the event area: players inside are members (default the
      location's radius x 2, at least #{100}).
    * `units` - `[%{objective: id | nil, creature_ids: [...]}]`: static spawns
      near the anchor that are the event's (objective) units.
    * `spawns`, `objective_spawns` (`%{objective_id => [spec]}`),
      `phase_spawns` - creatures the event spawns when it starts, when an
      objective activates, or on a phase: `%{creature_id, count, radius,
      offset, aggro, if_missing}` (offset from the anchor; `if_missing`: only when no unit of the objective stands, so
      an objective spawn is the replacement of a static unit that was killed early).
    * `omit` - objective ids of the client table that this server cannot run and never builds: the event has no such
      objective, so the client is never told of it (Pikefall's "VirtualItemDeposit" supply depots, objective type 28,
      which the client's own objective enum lacks and nothing here could advance).
    * `sequence` - `[[objective ids], ...]`: each step activates when the
      previous one has succeeded (the first with the initial objectives).
    * `alongside` - `%{objective_id => [ids]}`: objectives that become active
      together with the objective that names them, outside the sequence, and
      are done on their own (a goal beside a step); the sequence does not move
      on for them.
    * `succeed_with` - `%{objective_id => [ids]}`: objectives that succeed with
      the objective that names them while they are still active (a goal that
      is met when the step it watches is); an inactive one is left alone.
    * `abilities` - `%{objective_id => %{spell4_id, creatures: [creature ids]}}`:
      an objective's ability. While the objective is active its members are sent
      ServerQuestSpellShortcut with reason 3 (a public event objective) and the
      objective's id as its source, the zone accepts a cast of the spell with the
      quest ability key, and a cast that reached one of the listed creatures
      credits the objective once per such creature. With `"once_per_unit": true` the
      credit is once per unit (a unit reached again credits nothing); each unit of
      a listed creature is its own credit.
    * `music` - the event's own music, the Spell4 of an endless aura: each member has it from joining to leaving, or
      to the event's end (a member who died has it again on standing up). An id that is no spell is logged as the zone
      loads, and plays nothing.
    * `script_activates` - objectives of the sequence that do not activate by themselves when the step before
      them is done: a script activates them (`{:public_event, :activate, ...}`) when their moment comes (a
      gather objective that waits for the group to be carried to its room). The sequence goes on from them.
      An objective the client flags initial that is listed here does not open with the event either. Under
      `reveal`, a `bonus` objective listed here is one a script opens at its moment (a timed challenge whose limit
      must not run before its mechanic: Phage Maw's flight, 2615); it is gated like the others.
    * `script_counts` - objectives only a script counts (`{:public_event, :advance, ...}`): what a member does with
      the units of their target group adds nothing by itself. For a unit whose use only opens a choice, and the
      choice is what counts (Guardians of the Grove's Seeds of Hope, 2582: a seed is planted when its form is chosen).
    * `credit` - `%{objective_id => %{kill: [ids], activate: [ids],
      interact: [ids], collect: [item ids], amount: n, amounts: %{creature_id => n}}}`: what else counts;
      `amount` is what each of the extra kills adds, `amounts` what a kill of each creature adds (an objective
      whose creatures weigh differently). A unit of `kill` that no player can fight turns hostile when the objective opens
      (`BezgelorWorld.Zone.EventFoes`).
    * `may_fail` - Main objectives whose failure doesn't fail the event.
    * `retry` - objectives with a failure time that do not fail when it runs out: they stay active, with nothing counted and
      the clock started again. A script hears it as the status `:retry` when something had been counted. For a
      timed step the group may try as often as it likes, whose units the client offers only while the
      objective is active (Jailbreak's balance stabilizers).
    * `same_clock` - `%{objective_id => other_id}`: the objective's time runs from the moment the other one became active, not
      from its own. For two steps under one countdown, of which the client shows the second when the first is done (All
      Aboard: "Plant Explosives inside the Transport", then "Wait for Ayita Sinnatus to spring the trap").
    * `live_event` - the live event (docs/design/live-events.md) the event runs with
      (`BezgelorWorld.LiveEvents`): while it is off the event never starts, whatever its `start`, and
      one that runs as it goes off is reset (not one of a whole instance, `scope`: the SuperMall). The
      client tables carry the link for a holiday's event only as `liveEventIdLifetime`, which is 0 on
      every open-world event the server runs, so a holiday event names its live event here by hand
      (Winterfest's Snowtron Smash, 733 and 776).
    * `not_required` - Main objectives that do not hold up an event with no completes-flag objective (the engine ends
      it when every Main objective without the table's NotRequired flag succeeded): a countdown that runs beside the
      steps, the failure branch of a scripted chain.
    * `scope` - `"instance"`: every player in the zone instance is a member
      (an expedition's event), not only those near the anchor; `"zone"`: every
      player in the WorldZone `start.zone_id` (or a sub-zone of it) is a member
      wherever they stand (a cave or a lab the event is named after, started by
      entering it); `"script"`: its script names the members (`{:public_event, :members, id, [player]}`), who are those
      its gather objectives count (the Dueling Pit of a residence, which stands on whichever plot has the plug). Its runs
      are not written to the history;
    * `no_complete` - objectives with the completes-the-event flag (0x10) whose success does not end the event (a map or event
      script plays the event as a chain of steps and ends it itself: the Crimelords of Whitevale sub-events);
    * `bonus` - objectives active from the start whatever the sequence (medal
      objectives: the timer, the crew logs);
    * `reveal` - `"area"`: a `bonus` objective opens only when the group reaches it, not with the event
      (an instance's room and boss challenges, which the tracker would otherwise list all at once on entry).
      Such an objective is *gated*: it stays Inactive (in ServerPublicEventStart too) until it opens by the
      first of: the zone sees a member reach its area (`PublicEvent.gated/1`, `PublicEvent.reveal/3`, carried
      out by `BezgelorWorld.Zone.PublicEvents`), an objective that names it in `alongside` opens, a script
      activates or advances it, or a kill or use that would count for it (which opens it, then counts; not a use
      under `script_only`). A script that deactivates one still closed withholds it: only a script opens it then. One
      that an `alongside` entry names does not open by its area: the link is its opener. A
      `bonus` objective the client flags initial (0x01), one in the first `sequence` step and one in
      `at_start` is not gated. A gated objective the group never reached stays closed and earns nothing at
      the end (designed: docs/design/designed-values.md, "Public events"). Absent: every `bonus` objective
      opens with the event, as before.
    * `at_start` - `[objective ids]`: objectives that open with the event whatever else the definition says (a
      dungeon-wide challenge with no place and no boss of its own, under `reveal`).
    * `medal` - `"bonus"`: the medal is earned from the bonus objectives;
      `"points"`: from the medal points of every objective the group passed,
      against `thresholds` (a dungeon; see `PublicEvent.medal_tier/2`);
      `hold_unless_failed` - optional
      objectives that succeed at the end unless a script failed them;
      `hidden_challenges` - challenges the group never sees: they stay Inactive (the tracker draws only
      Active objectives) while a script may fail them, and succeed at the end unless failed (opt-in);
    * `resource_pool` - `[objective_id]`: objectives the client table types otherwise (a ScriptWithoutCount, or any
      counting type) but that the event shows as a meter: the engine reads them as a ResourcePool (type 21), the
      unit they name stands for the meter, and a script drains it with `{:public_event, :drain, ...}`
      (`PublicEvent.drain/5`). The Snowtron Smash's pilot objective (4868 / 4870) is the Snowtron's health to the
      player. Designed (docs/design/designed-values.md, "Public events").
    * `run` - a run that draws among the event's stations on every entry (the SuperMall's run of five
      random stations and its Main Event): `%{draw, stations, finished, opening, main_event,
      main_event_objective, main_event_data, time_goals, redraw, reward}` (`BezgelorWorld.PublicEvent.Run`); `main_event_objective` is the
      step whose success completes and pays for the Main Event. Additive: an event without it plays its
      `sequence` as the file gives it.
    * `advance_with` - `%{objective_id => %{other_id => n}}`: an objective counts `n` each time one it
      names succeeds (the SuperMall's completing objective counts one for each of the Main Event's
      three stages).
    * `counts` - `%{objective_id => n}`: how many a count-less objective needs
      (its dynamic maximum: "kill the marauders" with the number we spawn);
    * `enter` - script objectives completed by a member being in their
      WorldLocation2 area (\"Enter the Crew Quarters\");
    * `enter_zones` - `%{objective_id => world_zone_id}`: an `enter` objective that a member inside that WorldZone (or a
      sub-zone; the zone its client last reported) also completes, where the area is a marker the group has already passed
      when the objective opens (Fragment Zero's \"Search inside the Incubation Complex\": the marker 48521 lies outside the
      airlock, and the step opens inside it). An objective of type 6 (participants in a trigger volume) without a count still
      wants every member there (the same event's Creche);
    * `early_kills` - `[objective_id]`: kill objectives (TargetGroup kills) of units that stand before the objective opens and
      do not come back (Fragment Zero's three prototypes, which wait from the airlock on while their steps open later, and
      Project "Matron", who spawns with phase 4 before her step): a
      kill made while the objective is still closed is kept and counts when it opens, so the step cannot be lost;
    * `script_only` - `[objective_id]`: objectives that using or talking to a unit of theirs does not advance, only the script
      (Hycrest's captives, 201, who count once each, and only when their guards are down);
    * `phase_on` - `[%{"phase" => n, "on" => "start" | "active:<objective>" |
      "succeeded:<objective>"}]`: phases that begin at those moments (the
      script of the event spawns that phase's creatures);
    * `thresholds` - bronze, silver, gold contribution (default 25, 50, 100).
    * `offers` - `%{objective_id => [ids]}`: objectives a script opens when the objective does (the Ferris
      Wheel's three goals, opened by its script beside the gather `bonus` names), which the medal counts as
      reachable in the run that has the objective (`PublicEvent.run_thresholds/1`);
    * `threshold_shares` - `[bronze, silver, gold]` as percents, for a `medal: "points"` event whose
      reachable points depend on the run it draws (the SuperMall): the thresholds are then worked out
      for each run, from the points its objectives offer on top of the Main Event's own, and
      `thresholds` is not used (see `PublicEvent.run_thresholds/1`).
    * `points` - `%{objective_id => medal points}`: the points of objectives whose client row has none
      (Ultimate Protogames scores every objective itself; designed, see `public_event_dungeons.json`).
    * `locations` - `%{objective_id => WorldLocation2 id}`: the area of an objective the client table leaves
      without one (a gather objective: the Hycrest Insurrection's "Go into the Basement");
    * `radii` - `%{objective_id => metres}`: the radius of a gather or `enter` objective's area where it is not its
      WorldLocation2's (the area is marked on the ground by a ring that is smaller than the location's radius);
    * `centers` - `%{objective_id => [x, y, z]}`: the centre of a gather or `enter` objective's area where it is not
      its WorldLocation2's (Outpost M-13's \"Head to Captain Milo's shuttle\": retail ends the run at a ring beside the
      shuttle, measured in the client, not on the location's anchor; Infestation's \"Proceed onto the cargo ship\": the
      table's marker lies at the far end of the Blue Sparrow, retail completes the step a few metres ahead of the start);
    * `faction_teams` - `%{faction id => public event team}`: which team a
      member joins by its faction (a battleground's temporary team factions,
      391 Red -> team 6 and 392 Blue -> team 7);
    * `no_reward` - the event pays no public event reward (a battleground's
      reward comes from the group finder, `Pvp.Rewards`).
    * `cooldown_ms` - before a proximity or zone event can start again
      (default #{60_000}).
    * `untouched_cooldown_ms` - the same after a run in which nobody killed anything or contributed
      (`PublicEvent.touched?/1`): somebody who only passed by keeps the event from nobody for long. Without it,
      `cooldown_ms`.
    * `idle_reset_ms` - an event nobody is in ends quietly after this
      (default #{180_000}; an instance's event #{3_600_000}, so that it never ends before the
      empty instance unloads, `BezgelorWorld.Instances.Rules.empty_unload_ms/0`).
    * `takes_part` - `"by_deed"`: being in the event's area makes a player a member (they see its tracker), but not
      one who takes part. Only who began it, or fought or used what an objective asks for, counts as present for
      `idle_reset_ms`, and only a deed is paid at the end (`PublicEvent.took_part?/2`).
  """

  require Logger

  alias BezgelorData.LiveEventStages

  @file_name "public_event_definitions.json"
  # The open-world events generated from the client tables (tools/research/open_world_events.py).
  @open_world_file "public_event_open_world.json"
  # The expeditions' events (instanced, group finder): written by tools/research/expedition_definitions.py.
  @expeditions_file "public_event_expeditions.json"
  # The battlegrounds' events (matching, instanced, two teams by faction).
  @pvp_file "public_event_pvp.json"
  # The dungeons' events (instanced, one per run; medals by the group's medal points).
  @dungeons_file "public_event_dungeons.json"
  @default_radius 100.0

  @doc "Every definition, by event id."
  @spec all() :: %{non_neg_integer() => map()}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        defs = load()
        :persistent_term.put({__MODULE__, :all}, defs)
        defs

      defs ->
        defs
    end
  end

  @doc "The definition of an event (an empty one when none is written)."
  @spec get(non_neg_integer()) :: map()
  def get(id), do: Map.get(all(), id, %{id: id})

  @doc "Definitions of a world's events (by the client table's worldId)."
  @spec for_world(non_neg_integer()) :: [map()]
  def for_world(world_id) do
    all()
    |> Map.values()
    |> Enum.filter(fn d ->
      case BezgelorData.PublicEvents.template(d.id) do
        %{world_id: ^world_id} -> true
        _ -> false
      end
    end)
  end

  @doc "Read the file again (the portal's reload, tests)."
  def reload do
    :persistent_term.erase({__MODULE__, :all})
    all()
  end

  @doc "The default area radius."
  def default_radius, do: @default_radius

  @doc "Parse definitions from decoded JSON (string keys), for tests."
  def parse(%{"events" => events}), do: Map.new(events, &{&1["id"], parse_event(&1)})

  defp load do
    Enum.reduce(
      [@file_name, @open_world_file, @expeditions_file, @pvp_file, @dungeons_file],
      %{},
      fn file, acc ->
        path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> file)

        with {:ok, body} <- File.read(path),
             {:ok, json} <- Jason.decode(body) do
          Map.merge(acc, parse(json))
        else
          error ->
            Logger.warning("[PublicEvent] No event definitions (#{path}): #{inspect(error)}")
            acc
        end
      end
    )
  end

  defp parse_event(e) do
    %{
      id: e["id"],
      name: e["name"],
      label: e["basis"],
      start: parse_start(e["start"] || %{"kind" => "script"}),
      anchor: vec(e["anchor"]),
      radius: num(e["radius"]),
      units:
        Enum.map(
          e["units"] || [],
          &%{objective: &1["objective"], creature_ids: &1["creature_ids"] || []}
        ),
      spawns: Enum.map(e["spawns"] || [], &spec/1),
      objective_spawns: int_map(e["objective_spawns"], fn specs -> Enum.map(specs, &spec/1) end),
      phase_spawns: int_map(e["phase_spawns"], fn specs -> Enum.map(specs, &spec/1) end),
      omit: e["omit"] || [],
      sequence: e["sequence"] || [],
      alongside: int_map(e["alongside"], & &1),
      succeed_with: int_map(e["succeed_with"], & &1),
      abilities: int_map(e["abilities"], &ability/1),
      music: e["music"],
      credit:
        int_map(e["credit"], fn c ->
          %{
            kill: c["kill"] || [],
            activate: c["activate"] || [],
            interact: c["interact"] || [],
            collect: c["collect"] || [],
            amount: c["amount"] || 1,
            amounts: int_map(c["amounts"], & &1)
          }
        end),
      may_fail: e["may_fail"] || [],
      retry: e["retry"] || [],
      same_clock: int_map(e["same_clock"], & &1),
      live_event: e["live_event"],
      not_required: e["not_required"] || [],
      no_complete: e["no_complete"] || [],
      script_activates: e["script_activates"] || [],
      script_counts: e["script_counts"] || [],
      scope: Map.get(%{"instance" => :instance, "zone" => :zone, "script" => :script}, e["scope"], :area),
      medal: Map.get(%{"bonus" => :bonus, "points" => :points}, e["medal"], :contribution),
      bonus: e["bonus"] || [],
      reveal: Map.get(%{"area" => :area}, e["reveal"]),
      at_start: e["at_start"] || [],
      hold_unless_failed: e["hold_unless_failed"] || [],
      hidden_challenges: e["hidden_challenges"] || [],
      enter: e["enter"] || [],
      enter_zones: int_map(e["enter_zones"], & &1),
      early_kills: e["early_kills"] || [],
      script_only: e["script_only"] || [],
      resource_pool: e["resource_pool"] || [],
      counts: int_map(e["counts"], & &1),
      phase_on: Enum.map(e["phase_on"] || [], &phase_on/1),
      thresholds: e["thresholds"] || [25, 50, 100],
      threshold_shares: e["threshold_shares"],
      offers: int_map(e["offers"], & &1),
      points: int_map(e["points"], & &1),
      radii: int_map(e["radii"], &num/1),
      centers: int_map(e["centers"], &vec/1),
      locations: int_map(e["locations"], & &1),
      faction_teams: int_map(e["faction_teams"], & &1),
      no_reward: e["no_reward"] == true,
      takes_part: Map.get(%{"by_deed" => :by_deed}, e["takes_part"]),
      advance_with:
        int_map(e["advance_with"], fn counts ->
          Map.new(counts, fn {k, v} -> {String.to_integer(k), v} end)
        end),
      run: parse_run(e["run"]),
      cooldown_ms: e["cooldown_ms"] || 60_000,
      untouched_cooldown_ms: e["untouched_cooldown_ms"],
      idle_reset_ms: e["idle_reset_ms"] || idle_reset_ms(e["scope"])
    }
    |> Enum.reject(fn {_k, v} -> is_nil(v) end)
    |> Map.new()
    |> with_stage_spawns()
  end

  defp idle_reset_ms("instance"), do: 3_600_000
  defp idle_reset_ms(_scope), do: 180_000

  # A run whose `main_event_data` places its stages' units (`BezgelorData.LiveEventStages`): the stage
  # spawns become the definition's `objective_spawns`, measured from its anchor, so each stage's units
  # appear when its objective opens. A definition that writes its own `objective_spawns` keeps them.
  defp with_stage_spawns(%{run: %{main_event_data: nil}} = definition), do: definition

  defp with_stage_spawns(%{run: %{main_event_data: _}} = definition) do
    stages = LiveEventStages.objective_spawns(definition.id, Map.get(definition, :anchor))
    Map.update(definition, :objective_spawns, stages, &Map.merge(stages, &1))
  end

  defp with_stage_spawns(definition), do: definition

  # %{"phase" => 2, "on" => "start" | "active:4908" | "succeeded:4908"}
  defp phase_on(%{"phase" => phase, "on" => on}) do
    trigger =
      case String.split(to_string(on), ":") do
        ["start"] -> :start
        ["active", id] -> {:active, String.to_integer(id)}
        ["succeeded", id] -> {:succeeded, String.to_integer(id)}
      end

    %{phase: phase, on: trigger}
  end

  defp parse_start(s) do
    %{
      kind:
        Map.get(
          %{"proximity" => :proximity, "timer" => :timer, "zone" => :zone},
          s["kind"],
          :script
        ),
      interval_ms: s["interval_ms"] || 1_800_000,
      jitter_ms: s["jitter_ms"] || 0,
      initial_delay_ms: s["initial_delay_ms"] || 300_000,
      zone_id: s["zone_id"]
    }
  end

  defp spec(s) do
    %{
      creature_id: s["creature_id"],
      count: s["count"] || 1,
      radius: num(s["radius"]) || 10.0,
      offset: vec(s["offset"]) || {0.0, 0.0, 0.0},
      aggro: s["aggro"] || false,
      if_missing: s["if_missing"] || false
    }
  end

  defp ability(a),
    do: %{
      spell4_id: a["spell4_id"],
      creatures: a["creatures"] || [],
      once_per_unit: a["once_per_unit"] == true
    }

  defp int_map(nil, _fun), do: %{}
  defp int_map(map, fun), do: Map.new(map, fn {k, v} -> {String.to_integer(k), fun.(v)} end)

  defp vec([x, y, z]), do: {x / 1, y / 1, z / 1}
  defp vec(_), do: nil

  defp num(nil), do: nil
  defp num(n), do: n / 1

  # The `run` section of a definition that draws among its stations on every entry
  # (`BezgelorWorld.PublicEvent.Run`). Nil for an event without one.
  defp parse_run(nil), do: nil

  defp parse_run(run) do
    %{
      draw: run["draw"],
      stations: Enum.map(run["stations"] || [], &List.wrap(&1)),
      finished: run["finished"],
      opening: Enum.map(run["opening"] || [], &List.wrap(&1)),
      main_event: Enum.map(run["main_event"] || [], &List.wrap(&1)),
      main_event_objective: run["main_event_objective"],
      main_event_data: run["main_event_data"],
      time_goals: int_map(run["time_goals"], & &1),
      units: int_map(run["units"], & &1),
      redraw: run["redraw"] != false,
      reward: reward(run["reward"])
    }
  end

  # The amounts a run pays when it is completed, by its medal, as data (`ColdCash` is CurrencyType 9):
  # `bronze`, `silver` and `gold` (`Run.payout/2`).
  defp reward(nil), do: nil

  defp reward(reward) do
    %{
      "currency" => reward["currency"],
      "bronze" => reward["bronze"],
      "silver" => reward["silver"],
      "gold" => reward["gold"],
      "omnibits" => reward["omnibits"],
      "items" => reward["items"]
    }
    |> Enum.reject(fn {_k, v} -> is_nil(v) end)
    |> Map.new()
  end
end
