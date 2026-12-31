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
      offset, aggro, if_missing, yaw, respawn_ms, invulnerable, at_count, leash}` (offset from the anchor; `if_missing`: only when no
      unit of the objective stands, so an objective spawn is the replacement of a static unit that was killed early; `yaw`: the way
      it looks, in radians; `respawn_ms`: how long after it was taken or killed it comes back while the event runs, 0:
      not at all; `invulnerable`: a unit to be used and not fought, nobody can hurt it and it fights nobody). `faction`: the Faction2 it
      stands on in place of its Creature2's (a foe whose own row is a friend's). `on_floor`: it stands at the anchor's height plus its offset, on a floor that is not the terrain
      (an altar's platform); without it a unit goes onto the terrain under its point. `solo`: `%{health, damage}`,
      what its health and its hits are multiplied by for one player alone (the rite of a solo quest, whose foes are of
      a group's difficulty). Only the living members who have hit it or the one before it count, and as long as
      there is none, those whose quest waits for the event: a bystander does not. It is settled as the
      unit comes and again whenever the unit is out of combat, never within a fight. With `aggro` such a unit turns on one of those players, not on
      the nearest one.
      `rewards: false`: its kill counts for the event, quests and achievements and gives no experience and no loot.
      `at_count`, for an objective's: not when it activates but once it has counted that many, so a crowd comes in
      groups; `leash`: how far from there it follows a player, for a unit that runs in from afar.
    * `level` - the event's own level, for its pay (`PublicEvent.Rewards.pay_level/2`): of an open-world event, from
      `priv/data/public_event_levels.json`. An event without one pays by the player's level alone.
    * `omit` - objective ids of the client table that this server cannot run and never builds: the event has no such
      objective, so the client is never told of it.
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
      An objective the client flags initial that is listed here does not open with the event either.
    * `script_counts` - objectives only a script counts (`{:public_event, :advance, ...}`): what a member does with
      the units of their target group adds nothing by itself. For a unit whose use only opens a choice, and the
      choice is what counts (Guardians of the Grove's Seeds of Hope, 2582: a seed is planted when its form is chosen).
    * `credit` - `%{objective_id => %{kill: [ids], activate: [ids],
      interact: [ids], collect: [item ids], amount: n, amounts: %{creature_id => n}}}`: what else counts;
      `amount` is what each of the extra kills adds, `amounts` what a kill of each creature adds (an objective
      whose creatures weigh differently). A unit of `kill` that no player can fight turns hostile when the objective opens
      (`BezgelorWorld.Zone.EventFoes`).
    * `each_use` - `[objective_id]`: activation objectives that count every use of a unit, not one for each unit and
      player: a few units that are to be used many times (Battle For Sterling Lake: three pieces of artillery, armed
      with ten cores). A press the unit's own prerequisites refuse (the player carries no core) is refused by the
      zone too, as nothing else would limit it.
    * `yields` - `%{objective_id => [creature ids]}`: units whose use or kill yields the virtual items of a VirtualCollect
      or VirtualItemDeposit objective that names no source of its own (no TargetGroup, no creature in its text:
      Pikefall's Expedition Supplies).
    * `end_reward` - what the event pays in place of the general reward's credits and item, by medal, as data:
      `%{medals: %{tier => [reward]}, objectives: %{objective_id => [reward]}}`; a member who earned the medal gets its rewards, and
      those of each named objective that succeeded (a bonus). A reward is `{:gear, quality}` (an item for the class, in
      place of the general reward's drawn one), `{:item, item_id, count}` or `{:currency, id, amount}`.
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
    * `veteran_bonus` - the `bonus` of a veteran instance, where the client has other optional objectives for it
      (Fragment Zero asks for 250 Skeech there, 4686, in place of 20, 4416); without it the `bonus` is the same;
    * `medal` - `"bonus"`: the medal is earned from the bonus objectives;
      `"points"`: from the medal points of every objective the group passed,
      against `thresholds` (a dungeon; see `PublicEvent.medal_tier/2`);
      `"took_part"`: one medal for everybody who took part in the kill of the event's unit (a world boss; see
      `PublicEvent.medal_of/2`);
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
    * `by_turns` - `[objective_id]`: gather objectives (participants in a trigger volume) that count every member who has
      been in the area since the step opened, not only those who stand in it at the same moment (Fragment Zero's airlocks,
      which a group runs through one after the other);
    * `early_kills` - `[objective_id]`: kill objectives (TargetGroup kills) of units that stand before the objective opens and
      do not come back (Fragment Zero's three prototypes, which wait from the airlock on while their steps open later, and
      Project "Matron", who spawns with phase 4 before her step): a
      kill made while the objective is still closed is kept and counts when it opens, so the step cannot be lost;
    * `script_only` - `[objective_id]`: objectives that using or talking to a unit of theirs does not advance, only the script
      (Hycrest's captives, 201, who count once each, and only when their guards are down);
    * `once_for_group` - `[objective_id]`: steps a unit counts for once for the whole group, not once for each player, where
      the client's table has no checklist to say so (the Crew Logs of Evil from the Ether, 4947: an ActivateTargetGroup
      whose unit the client asks about like an entry). For an event with the scope `instance`;
    * `script_effects` - `%{name => VisualEffect id}`: rows of the client's VisualEffect table that the event's script plays
      on units and that no spell has, by the name the script asks for (the red column of Fights of Passage, 577);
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
      reward comes from the group finder, `Pvp.Rewards`) and gives no credit for its success either.
    * `no_pay` - the event's success counts as any other's (quests, achievements) and pays nothing itself: its reward is
      the quest's own.
    * `success_spell` - a Spell4 each member casts on itself when the event succeeds (a blessing the event leaves);
      not cast on a member who still has it.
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
  # The levels of the open-world events (`level`), by event.
  @levels_file "public_event_levels.json"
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

  @doc """
  The definition as an instance of this difficulty plays it (`BezgelorWorld.Instances.Rules.difficulty_name/1`): on
  veteran the `veteran_bonus` takes the place of the `bonus`.
  """
  @spec for_difficulty(map(), :normal | :veteran) :: map()
  def for_difficulty(%{veteran_bonus: bonus} = definition, :veteran),
    do: %{definition | bonus: bonus}

  def for_difficulty(definition, _difficulty), do: definition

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

  @doc """
  The creatures an event brings for an objective to keep alive (DefendObjectiveUnit with `objective_spawns`: the
  citizens of A Ravenous Rescue, 221). No player can hurt them (`Faction.protected_defender?/1`).
  """
  @spec defended_creatures() :: MapSet.t(non_neg_integer())
  def defended_creatures do
    case :persistent_term.get({__MODULE__, :defended}, nil) do
      nil ->
        set = all() |> Map.values() |> Enum.flat_map(&defended/1) |> MapSet.new()
        if MapSet.size(set) > 0, do: :persistent_term.put({__MODULE__, :defended}, set)
        set

      set ->
        set
    end
  end

  defp defended(%{objective_spawns: spawns} = definition) when map_size(spawns) > 0 do
    case BezgelorData.PublicEvents.template(definition.id) do
      %{objectives: objectives} ->
        for %{type: :defend_objective_unit, id: id} <- objectives,
            spec <- Map.get(spawns, id, []),
            do: spec.creature_id

      _ ->
        []
    end
  end

  defp defended(_definition), do: []

  @doc "Read the file again (the portal's reload, tests)."
  def reload do
    :persistent_term.erase({__MODULE__, :defended})
    :persistent_term.erase({__MODULE__, :all})
    all()
  end

  @doc "The default area radius."
  def default_radius, do: @default_radius

  @doc "Parse definitions from decoded JSON (string keys), for tests."
  def parse(%{"events" => events}), do: Map.new(events, &{&1["id"], parse_event(&1)})

  defp load do
    levels = levels()

    Map.new(read_definitions(), fn {id, definition} ->
      case levels do
        %{^id => level} -> {id, Map.put(definition, :level, level)}
        _ -> {id, definition}
      end
    end)
  end

  @doc "The levels of the open-world events, `%{event_id => level}`."
  @spec levels() :: %{non_neg_integer() => pos_integer()}
  def levels do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @levels_file)

    with {:ok, body} <- File.read(path),
         {:ok, %{"events" => events}} <- Jason.decode(body) do
      Map.new(events, &{&1["id"], &1["level"]})
    else
      error ->
        Logger.error("[PublicEvent] No event levels (#{path}): #{inspect(error)}")
        %{}
    end
  end

  defp read_definitions do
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
      each_use: e["each_use"] || [],
      yields: int_map(e["yields"], & &1),
      end_reward: end_reward(e["end_reward"]),
      may_fail: e["may_fail"] || [],
      retry: e["retry"] || [],
      same_clock: int_map(e["same_clock"], & &1),
      live_event: e["live_event"],
      not_required: e["not_required"] || [],
      no_complete: e["no_complete"] || [],
      script_activates: e["script_activates"] || [],
      script_counts: e["script_counts"] || [],
      scope: Map.get(%{"instance" => :instance, "zone" => :zone, "script" => :script}, e["scope"], :area),
      medal: Map.get(%{"bonus" => :bonus, "points" => :points, "took_part" => :took_part}, e["medal"], :contribution),
      bonus: e["bonus"] || [],
      veteran_bonus: e["veteran_bonus"],
      hold_unless_failed: e["hold_unless_failed"] || [],
      hidden_challenges: e["hidden_challenges"] || [],
      enter: e["enter"] || [],
      enter_zones: int_map(e["enter_zones"], & &1),
      by_turns: e["by_turns"] || [],
      early_kills: e["early_kills"] || [],
      script_only: e["script_only"] || [],
      once_for_group: e["once_for_group"] || [],
      script_effects: e["script_effects"] || %{},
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
      no_pay: e["no_pay"] == true,
      success_spell: e["success_spell"],
      advance_with:
        int_map(e["advance_with"], fn counts ->
          Map.new(counts, fn {k, v} -> {String.to_integer(k), v} end)
        end),
      run: parse_run(e["run"]),
      level: e["level"],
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
      faction: s["faction"],
      on_floor: s["on_floor"] == true,
      solo: solo(s["solo"]),
      rewards: s["rewards"] != false,
      if_missing: s["if_missing"] || false,
      yaw: num(s["yaw"]) || 0.0,
      respawn_ms: s["respawn_ms"] || 0,
      invulnerable: s["invulnerable"] || false,
      at_count: s["at_count"],
      leash: num(s["leash"])
    }
  end

  defp solo(%{"health" => health, "damage" => damage}),
    do: %{health: health / 1, damage: damage / 1}

  defp solo(_none), do: nil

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

  @medals %{"bronze" => 1, "silver" => 2, "gold" => 3}

  # `%{medals: %{tier => [reward]}, objectives: %{objective_id => [reward]}}`.
  defp end_reward(nil), do: nil

  defp end_reward(e) do
    %{
      medals: Map.new(e["medals"] || %{}, fn {medal, list} -> {Map.fetch!(@medals, medal), Enum.map(list, &one_reward/1)} end),
      objectives: int_map(e["objectives"], fn list -> Enum.map(list, &one_reward/1) end)
    }
  end

  defp one_reward(%{"gear" => quality}), do: {:gear, quality}
  defp one_reward(%{"item" => id} = r), do: {:item, id, r["count"] || 1}
  defp one_reward(%{"currency" => id, "amount" => amount}), do: {:currency, id, amount}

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
