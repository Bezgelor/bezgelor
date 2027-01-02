defmodule BezgelorWorld.DayOne.Bot do
  @moduledoc """
  A headless player for the day-one test: it creates a character through the
  real protocol (`BezgelorWorld.TestClient`, every server packet checked by
  the client's parser) and plays it - quests, combat with the class's
  abilities, loot, equipment, path missions, public events, level-ups, tier
  points and AMPs - until it reaches the target level, runs out of content or
  out of time. Every point where progress stops is recorded in the report
  (`BezgelorWorld.DayOne.Report`) as a blocker, with what the server logged.

  It acts only through client messages. To decide what to do it reads what a
  player would know: the client's tables (`BezgelorWorld.DayOne.Knowledge`),
  the spawn list (a guide's map), its own quest log as the server stores it,
  and the live positions of the creatures around (`Zone.Instance`, as the
  client would see them).

  Modes:

    * `:strict` - no GM commands but `!teleport` (travel is not content); a scenario start
      (`:start_at`, DAY_ONE_START_AT) may set the level first.
    * `:fast` - GM commands where content runs out: `!character xp` to reach the
      level the next quests need, `!character level` when nothing is left.
  """

  # The bot's revision, recorded in every run's config (`bot_revision`). Raise it with any change
  # that alters how the bot plays or what it counts, so that runs of different bots are never
  # compared: the levelling pages rank only the runs of the newest revision. Reports without it
  # are older bots. 1: each death counted once (they were counted about twice), and the
  # Holo-Crypt when something hostile stays beside the body. 2: group quests skipped
  # (group_quests_skipped); spell objectives cast at distinct targets; use objectives keep their
  # used units across attempts and search past the spawns already searched. 3: an activation
  # waits out its activate spell's cooldown, a refused or interrupted one is made again, and a
  # used unit counts again once its respawn period has run (bez-3pc). 4: bags looked after
  # (bez-f9c): bags equipped, room made before a turn-in for its item rewards, a margin of free
  # slots kept, junk and unwanted gear sold at a vendor close by (items_sold, items_discarded,
  # bags_equipped, turn_in_room_made). 5: walks onto the training-room teleporters as a client
  # must (no ClientEntityInteract 0x24); first runs with creature auto-attacks that deal damage
  # (130 models had hit for 0), so earlier runs underrate difficulty. 6: follows escorts and
  # rides tours to their end, runs and jumps through pass-through units at walkway height; first
  # runs with hit timing, sight and reach, and area target limits on the server. 7: interrupts kept
  # for the target's cast and pressed when its cast bar is up; an immune target that casts is not
  # given up while the interrupt recharges (bez-h1e7); first runs with Gate's stun on its path.
  # 8: walks in steps at a legal run speed and goes on from the server's position after a correction
  # (bez-xrl9), so the movement check finds nothing; runs take longer (walking is real time).
  # 9: the owner's revision-7 list for the 1-15 milestone: spell objectives keyed on
  # Abilities.tracked_spell/1; zone abilities cast, never activated; Support Training dummies
  # engaged and re-engaged 2.5 s after the last hit, healing dummies healed, no F press; a
  # healer's tier-1 heal first on the bar from level 6; bags give up quality 3+ non-gear, then
  # non-upgrade gear, then finished-quest items, and a refused turn-in retried once; holdout rests
  # between waves.
  # 10: metres walked, per quest and per level, with the straight-line distance of each waypoint
  # (metres_walked, metres_straight, walk in the report); the play is revision 9's. 11: less walking,
  # as a player walks. Flight-path taxis when a flight saves time over walking (taxi_flights, taxi_s,
  # taxi_refused; DAY_ONE_TAXI=0 turns them off); a door is taken only when its far end is nearer the
  # target, and not again in one journey (door_candidates); open objectives of a quest are worked
  # nearest first, and quests of one level nearest first (nearest_first); no walk to a point the bot
  # already stands within reach of (near).
  # 12: every taxi decision is counted by its reason (taxi_no_<reason>) and the trips of 50 m or more
  # are noted with the reason and its numbers (taxi_notes, at most 80); every travel is counted
  # (travel_calls) with the gate that kept it from a flight search (taxi_gate_<gate>); the play is revision 11's.
  # 13: a unit whose use or spell cast moved nothing is tried again after 15 s, twice, instead of
  # being taken for used until its respawn (units_credited, units_missed); something attacking the bot
  # is fought before a unit is used or a quest spell cast (attackers_cleared); a spell cast waits out
  # its cast time and channel and reads the progress for 2.5 s more before the next target; each
  # SpellSuccess cast is noted with its target and the units the spell hit (spell_cast_notes); a fight
  # that did no damage bans its creature only when the bot stood in reach and cast at least three times,
  # and only after a second such fight (fights_unproven: the unit alone is left for two minutes);
  # creatures with no spawn in this world are looked for in the run's world where they spawn.
  # 14: a world change that came while the bot was busy (the Holo-Crypt wake is a full world change,
  # also within the same world) is finished (ClientEnteredWorld, the new position) before the bot
  # waits out a death or picks its next target: the bot had pressed a cannon of "Shellshock!" (3487)
  # from where it died, out of the world, until the objective's budget ran out.
  # 15: after a world change it finished, the bot reports the WorldZone it arrived in (ClientZoneChange),
  # as the client does (the zone of an instanced map from its WorldLocation2 markers,
  # Knowledge.area_at/2): the click on the Blue Sparrow transport (5346) took it into world 1232 and the
  # EnterZone objective never moved.
  # 16: "Sylvan Test of Spirit" (7023) is played with the vind's own bar (`dig_for_the_totem/2`): Dig is not on the quest
  # tracker any more, and its two visible steps are done by the third dig alone.
  @revision 16

  @doc "The bot's revision (see the comment above `@revision`)."
  def revision, do: @revision

  require Logger

  alias BezgelorCore.ItemClass
  alias BezgelorWorld.DayOne.{Bags, Clock, ExplorerPlan, Gear, Knowledge, LogCapture, PathInterleave, ProgressFile, QuestPick, Reach, Report, ScenarioKit, ScientistPlan, SettlerPlan, Taxis, Wire}
  alias BezgelorWorld.DayOne.WalkTrace
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.Instance
  alias BezgelorWorld.Quest.{ObjectiveRules, QuestLog, Store}

  # WorldZone -> teleporter creature of the Combat Training Room (used before
  # travelling and when entering; defined up here for the early use).
  @training_teleporters %{4819 => 71_124, 4821 => 71_123, 4820 => 71_103, 4822 => 71_122}

  # Free bag slots housekeeping keeps (see manage_bags/1).
  @bag_margin 4

  # QuestState
  @accepted 1
  @achieved 2
  @completed 3

  defstruct client: nil,
            config: %{},
            report: nil,
            account: nil,
            character_id: nil,
            guid: nil,
            world: nil,
            # The instance of the world the player is in (1 in the open world).
            instance: 1,
            world_zone: 0,
            position: {0.0, 0.0, 0.0},
            # When the last step sent is walked off (monotonic ms): the next waits for it (`pay_for_step`).
            step_due_ms: nil,
            # The quest the bot is working on in this step (its walks count towards it), or nil.
            walk_quest: nil,
            walk_trace: nil,
            # Flight-path taxis are not tried before this (monotonic ms): a refused or failed one walks instead.
            taxi_off_until: nil,
            # The walk to a point in progress: {world, point, the door pads stepped on in it} (`travel`).
            journey: nil,
            seq: 1,
            started_ms: 0,
            deadline_ms: 0,
            level: 1,
            # Quests given up on (blocked), and objectives that didn't move.
            given_up: MapSet.new(),
            # Turn-ins already retried once after an ItemInventoryFull refusal (revision 7).
            retried_turn_ins: MapSet.new(),
            # Path interleave (`PathInterleave`): quests handed in since the last interleaved path mission, and the
            # end (monotonic ms) of the time slice of the one in hand (nil outside it).
            turn_ins_since_path: 0,
            slice_until_ms: nil,
            attempts: %{},
            # LAS: the Spell4Base ids slotted, and the zone's ability list (bag index order).
            las: [],
            abilities: [],
            tiers: %{},
            amps: [],
            las_dirty: true,
            # Casts: bag index of each client cast id, and when each bag index may
            # be tried again (after a refusal: cooldown, resource, global cooldown).
            cast_slots: %{},
            # Quest ability presses (ClientCastObjectiveAbility): the Spell4 of each client cast id,
            # for the ServerSpellConfirmCast that answers them.
            objective_casts: %{},
            ready_at: %{},
            busy_until: nil,
            # Loot notifies not yet vacuumed.
            loot: [],
            # Quest abilities on the tracker (ServerQuestSpellShortcut): %{{spell4_id, objective_id} => true}.
            quest_spells: MapSet.new(),
            deaths: 0,
            # Creatures (Creature2 ids) not fought again: two fights in reach that did them no damage
            # (`futile_fights` counts those), or two deaths to them (`avoid_killer`).
            futile: MapSet.new(),
            futile_fights: %{},
            # Units (guids) left alone for a while after a fight that did them no damage: the next
            # target is another unit of the same kind (`avoid_unit/2`), %{guid => until monotonic ms}.
            avoid_units: %{},
            visited_worlds: [],
            last_progress_ms: 0,
            # When the last level-up happened (elapsed seconds), and when the live progress file
            # was last written (monotonic ms; nil = never).
            last_level_s: 0.0,
            progress_written_ms: nil,
            # Every packet received, numbered (newest first, the last 4000), so
            # a wait can look back past packets a nested pump already took.
            pkt_seq: 0,
            recent: [],
            # Quests to hand in in another world: %{quest_id => world}.
            deferred: %{},
            # Log mark at the start of the current step (blockers carry the
            # server's warnings since).
            step_mark: 0,
            # When the equipment was last repaired (or the repair last failed).
            repair_at: nil,
            # Deaths by creature id (a person stops attacking what has killed them twice).
            killed_by: %{},
            # When the resurrection offer arrived and has not been taken (bot version 2 waits for the
            # creatures that killed it to leave).
            rez_since: nil,
            # Whether this death was counted: the server shows the death window again after a
            # refused option and sends it with `dead` 0 when the player wakes.
            death_counted: false,
            # The last place nothing hostile was near (where to go after waking beside the pack that
            # killed us), and where we just woke ({world, position}, or false).
            safe_pos: nil,
            woke: false,
            # Public events joined (Prerequisite type 117 reads them: a quest
            # gated on an event stays untried until the event is joined).
            joined_events: MapSet.new(),
            # Group quests (Quest2 groupSize 2 or more) passed over: a lone player doesn't take them.
            group_skipped: MapSet.new(),
            # Units already used (activated, talked to, given an item, cast at) for an objective:
            # %{{quest_id, objective_id} => %{guid => {used_at_ms, creature_id, misses}}}, kept across
            # its attempts (such an objective counts each unit once until its respawn period has run)
            # and dropped when the quest completes. `misses` counts the uses that moved nothing in a
            # row (`used_entry/4`): such a unit is tried again soon, not after its respawn period.
            used_units: %{},
            # When each activate spell (Spell4 id) may be cast again: its cooldown from the last cast.
            activate_ready: %{},
            packets: 0

  @type t :: %__MODULE__{}

  # -- entry point ----------------------------------------------------------------------

  @doc """
  Play a character from creation. `config`:

    * `:port` - the world listener
    * `:account`, `:session_key`, `:email` - an account with a session key
    * `:creation_id` - CharacterCreation row (race, class, sex, faction, start)
    * `:class`, `:faction` - for the report and quest checks
    * `:path` - 0 Soldier, 1 Settler, 2 Scientist, 3 Explorer
    * `:mode` - `:strict` or `:fast`
    * `:gear` - `:levelling` (default) or `:overkill` (`BezgelorWorld.DayOne.Gear`: the character cannot be stopped
      by the creatures; for "can this be done at all", never a statement about the level)
    * `:target_level` (15), `:time_budget_s` (3600)
    * `:worlds` - the open worlds to play through, in order, after the start
  """
  def run(config, walk_trace \\ nil) do
    # Bots sharing a VM (DAY_ONE_PARALLEL) read only the server lines that are theirs (LogCapture).
    LogCapture.unbind()
    if config[:email], do: LogCapture.bind(account: config.email)
    mark = LogCapture.mark()
    now = now_ms()

    s0 = %__MODULE__{
      config: config,
      walk_trace: walk_trace,
      report: Report.new(Map.drop(config, [:account, :session_key])) |> bag_counters(),
      account: config.account,
      started_ms: now,
      deadline_ms: now + config.time_budget_s * 1000,
      last_progress_ms: now
    }

    Process.delete(:day_one_last)
    Clock.reset()

    s =
      try do
        s0
        |> connect()
        |> create_character()
        |> enter_world()
        |> scenario_start()
        |> play()
      rescue
        e ->
          trace = Exception.format(:error, e, __STACKTRACE__)
          IO.puts(trace)
          s = Process.get(:day_one_last) || s0

          report =
            Report.blocker(s.report, :crash,
              detail: Exception.message(e) |> String.slice(0, 500),
              logs: [String.slice(trace, 0, 1500)] ++ LogCapture.problems(mark)
            )

          %{s | report: Report.note(report, "run stopped by an exception")}
      catch
        :throw, {:day_one_budget, s} ->
          note(
            s,
            "time budget (#{s.config.time_budget_s} s) spent during a step at level #{current_level(s)}: stopped"
          )

        kind, reason ->
          s = Process.get(:day_one_last) || s0

          %{
            s
            | report:
                Report.blocker(s.report, :crash,
                  detail: "#{kind}: #{inspect(reason) |> String.slice(0, 500)}",
                  logs: LogCapture.problems(mark)
                )
          }
      end

    s = server_log_summary(s, mark)

    content =
      safe(fn -> Knowledge.readiness(config.worlds, config.target_level, config.faction) end) ||
        []

    s = %{s | report: %{s.report | content: content}}
    finish(s)
  end

  # The server's warnings and errors over the run, counted by [Tag], and its
  # alerts (zone tick overruns, ...) as findings.
  defp server_log_summary(s, mark) do
    problems = LogCapture.problems(mark)

    tags =
      problems
      |> Enum.map(fn text ->
        case Regex.run(~r/^\[([A-Za-z]+)\]/, text) do
          [_, tag] -> tag
          _ -> "untagged"
        end
      end)
      |> Enum.frequencies()

    report = %{s.report | counters: Map.put(s.report.counters, :server_warnings_by_tag, tags)}

    alerts =
      problems
      |> Enum.filter(&String.starts_with?(&1, "[Alert]"))
      |> Enum.map(&Regex.replace(~r/[0-9.]+ ms/, &1, "N ms"))
      |> Enum.frequencies()

    report =
      Enum.reduce(alerts, report, fn {text, n}, report ->
        Enum.reduce(1..n, report, fn _, r ->
          Report.blocker(r, :server_alert, detail: text, logs: [])
        end)
      end)

    %{s | report: report}
  end

  defp finish(s) do
    level = current_level(s)
    s = %{s | level: level}
    result = if level >= s.config.target_level and reached_target_done?(s), do: :reached_target, else: :stopped

    character = %{
      id: s.character_id,
      level: level,
      class: s.config.class,
      faction: s.config.faction,
      world: s.world,
      deaths: s.deaths
    }

    character = Map.merge(s.report.character, character)

    report =
      %{s.report | character: character}
      |> Report.count(:client_packets_received, s.packets)
      |> then(fn r ->
        Enum.reduce(Clock.snapshot(), r, fn {cat, secs}, r ->
          Report.count(r, String.to_atom("time_#{cat}_s"), secs)
        end)
      end)
      |> Report.finish(result, elapsed_s(s))

    if s.client, do: TestClient.close(s.client)
    report
  end

  # -- session --------------------------------------------------------------------------

  defp connect(s) do
    c = s.config

    client =
      c.port
      |> TestClient.connect(oracle: Map.get(c, :oracle, true))
      |> TestClient.record_failures()
      # Every opcode is checked; a busy zone's stream (creature movement) is
      # sampled so the oracle keeps up (see TestClient.oracle_sample/3).
      |> TestClient.oracle_sample(200, 50)
      |> TestClient.hello_realm(c.account.id, c.session_key, c.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    %{s | client: client}
  end

  defp create_character(s) do
    c = s.config
    name = c[:name] || "Day#{rem(System.unique_integer([:positive]), 100_000_000)}"
    s = send_msg(s, :client_character_create, Wire.character_create(c.creation_id, name, c.path))

    case await(s, &match?({:server_character_create, _}, &1), 15_000) do
      {s, {_, data}} ->
        case Wire.character_created(data) do
          {id, world, 3} when id > 0 ->
            LogCapture.bind(char: name, character_id: id)

            report =
              Report.note(
                s.report,
                "created #{name} (character #{id}) from CharacterCreation #{c.creation_id}; ServerCharacterCreate world #{world}"
              )

            %{s | character_id: id, guid: BezgelorCore.EntityId.player(id), report: report}

          other ->
            raise "character creation failed: #{inspect(other)}"
        end

      {_s, nil} ->
        raise "no ServerCharacterCreate"
    end
  end

  defp enter_world(s) do
    s = send_msg(s, :client_character_select, Wire.character_select(s.character_id))
    {s, _} = expect!(s, :server_player_create, 120_000)
    character = BezgelorDb.Characters.get_character(s.character_id)
    # This answers the login's own ServerChangeWorld: left pending, the next settle_world_change would answer
    # it again, and the server ignores a second ClientEnteredWorld for a map the player has joined.
    Process.delete(:day_one_change_world)
    s = send_msg(s, :client_entered_world, Wire.entered_world(character.world_zone_id || 0))
    {s, _} = expect!(s, :server_player_entered_world, 300_000)

    s = %{
      s
      | world: character.world_id,
        world_zone: character.world_zone_id || 0,
        position: {character.location_x, character.location_y, character.location_z}
    }

    # A zone of its own (the New Player Experience) is not instance 1: read which one the player is in.
    s = locate(s)
    s = %{s | level: current_level(s)}
    s = entered(s)
    report = Report.level(s.report, s.level, elapsed_s(s))
    npe_prelude(%{s | report: report})
  end

  # The New Player Experience (world 3460): the awakening cinematic plays first and the
  # server starts the first quest behind it; the client answers the cinematic as done
  # (ClientCinematicState 3, 0) once the quest is in. Wait for it (the server ran the whole chain
  # for a headless client in e2e/npe_session_test.exs).
  defp npe_prelude(%{world: 3460} = s) do
    s = npe_wait_for_first_quest(s, 40)
    s = send_msg(s, :client_cinematic_state, <<3, 0>>)
    {s, _} = pump(s, 1_500)
    note(s, "the New Player Experience: the awakening cinematic answered")
  end

  defp npe_prelude(s), do: s

  defp npe_wait_for_first_quest(s, 0), do: s

  defp npe_wait_for_first_quest(s, n) do
    {s, _} = pump(s, 1_000)
    if map_size(quest_log(s).quests) == 0, do: npe_wait_for_first_quest(s, n - 1), else: s
  end

  # A scenario run (one mechanic under test): start at a place and level, taking
  # only the quests named (`:only_quests`) and stopping when `:stop_after` are done.
  # Fast mode only (it uses GM commands for the level and the teleport).
  defp scenario_start(%{config: %{start_at: {world, {x, y, z}, level}}} = s) do
    s = setup_chat(s, "character level #{level}")
    {s, _} = pump(s, 1_500)

    # DAY_ONE_WEAR=<percent>: start with every worn item at that durability (exercises the repair trip).
    s =
      if wear = Map.get(s.config, :wear),
        do:
          elem(
            pump(
              setup_chat(setup_chat(s, "currency character add credits 5000"), "durability set #{wear}"),
              800
            ),
            0
          ),
        else: s

    s = apply_scenario_kit(s, level)
    s = teleport(s, world, {x, y, z})
    s = %{s | level: current_level(s)}
    s = maybe_level_up(s)

    s =
      if Map.has_key?(s.config, :grind),
        do: %{
          s
          | safe_pos: s.position,
            config: Map.put(s.config, :grind, Map.put(s.config.grind, :anchor, s.position))
        },
        else: s

    note(
      s,
      "scenario: level #{level} at world #{world} #{inspect(round_pos({x, y, z}))}, quests #{inspect(Map.get(s.config, :only_quests))}"
    )
  end

  defp scenario_start(s), do: s

  # The gear of a scenario start (`ScenarioKit`): in the levelling gear mode a character set to a level
  # above the veteran start level wears what a player of that class and level would. Each item is added
  # with the tester's `item add` (a setup command, counted in gm_commands), then moved from the bags to its
  # equipped slot with the ClientItemMove the bot sends for any upgrade. A refused or missing item is noted
  # (`scenario_kit_refused`) and the run goes on with what it has; the kit applied is recorded in the
  # report's character as `scenario_kit` (`"<item id>@<slot>"`).
  defp apply_scenario_kit(s, level) do
    kit =
      if Map.get(s.config, :gear, :levelling) == :overkill,
        do: [],
        else: ScenarioKit.for_character(s.config.class, level)

    if kit == [] do
      s
    else
      s = Enum.reduce(kit, s, &setup_chat(&2, "item add #{&1.item_id}"))
      {s, _} = pump(s, 1_500)

      bag =
        for i <- safe(fn -> BezgelorDb.Inventory.get_items(s.character_id, :bag) end) || [],
            do: %{item_id: i.item_id, slot: i.slot}

      moves = ScenarioKit.moves(kit, bag)

      s =
        Enum.reduce(moves, s, fn {entry, bag_slot}, s ->
          s = send_msg(s, :client_item_move, Wire.item_move({1, bag_slot}, {0, entry.slot}))

          case await(s, &(elem(&1, 0) in [:server_item_move, :server_item_swap, :server_item_error]), 3_000) do
            {s, {:server_item_error, data}} ->
              note(
                %{s | report: Report.count(s.report, :scenario_kit_refused)},
                "scenario kit: item #{entry.item_id} to slot #{entry.slot} refused: ServerItemError #{Base.encode16(data)}"
              )

            {s, {_, _}} ->
              %{s | report: Report.count(s.report, :scenario_kit_equipped)}

            {s, nil} ->
              note(
                %{s | report: Report.count(s.report, :scenario_kit_refused)},
                "scenario kit: item #{entry.item_id} to slot #{entry.slot}: no answer"
              )
          end
        end)

      missing = length(kit) - length(moves)

      s =
        if missing > 0,
          do: note(%{s | report: Report.count(s.report, :scenario_kit_refused, missing)}, "scenario kit: #{missing} item(s) did not reach the bags"),
          else: s

      {s, _} = pump(s, 500)
      report = %{s.report | character: Map.put(s.report.character, :scenario_kit, ScenarioKit.label(kit))}
      note(%{s | report: report}, "scenario kit for level #{level}: #{Enum.join(ScenarioKit.label(kit), " ")}")
    end
  end

  defp scenario_done?(%{config: %{stop_after: quests}} = s) when is_list(quests) do
    log = quest_log(s)
    Enum.all?(quests, &(quest_state(log, &1) == @completed))
  end

  defp scenario_done?(_), do: false

  # The target level ends a run only once the quests it was drilled for are done (stop_after). Quests the
  # chain still needs (4761 after 4759's talk, drill 20261105T221050) stay open at the target level, so the
  # run goes on to finish them, up to its time budget. A run with no stop_after ends at the level as before.
  @doc false
  def reached_target_done?(%{config: %{stop_after: quests}} = s) when is_list(quests) and quests != [],
    do: scenario_done?(s)

  def reached_target_done?(_s), do: true

  # After entering a world: record it, settle, refresh abilities; quests to
  # hand in here can be tried again.
  defp entered(s) do
    {s, _} = pump(s, 1_500)
    {here, rest} = Enum.split_with(s.deferred, fn {_q, w} -> w == s.world end)

    s = %{
      s
      | deferred: Map.new(rest),
        given_up:
          Enum.reduce(here, s.given_up, fn {q, _}, acc -> MapSet.delete(acc, {:turn_in, q}) end)
    }

    s = %{s | visited_worlds: Enum.uniq(s.visited_worlds ++ [s.world])}
    s = %{s | report: Report.world(s.report, s.world, elapsed_s(s), current_level(s))}
    refresh_abilities(s)
  end

  # -- packets --------------------------------------------------------------------------

  defp send_msg(s, opcode, payload),
    do: %{s | client: TestClient.send_packet(s.client, opcode, payload)}

  defp chat(s, text) do
    s = send_msg(s, :client_chat, Wire.chat("!" <> text))
    note_gm(s, text)
  end

  # The GM commands that set a scenario up (the level, the credits and the wear of `scenario_start`) are
  # not play: a strict run that starts at a level and a place (DAY_ONE_START_AT, for example a segment of a
  # lane) may send them. They are counted as `gm_commands`; every command after the start is checked as before.
  defp setup_chat(s, text) do
    s = send_msg(s, :client_chat, Wire.chat("!" <> text))
    %{s | report: Report.count(s.report, :gm_commands)}
  end

  defp note_gm(s, text) do
    if s.config.mode == :strict and not String.starts_with?(text, "tele"),
      do: raise("strict mode used a GM command: #{text}")

    %{s | report: Report.count(s.report, :gm_commands)}
  end

  # Receive for `ms`, take what came: global handling (oracle failures, deaths,
  # loot, world changes, level), returns {s, packets}.
  defp pump(s, ms) do
    # Past the budget (plus a minute's grace for the step in hand): stop here,
    # whatever the step, rather than overrun.
    if now_ms() > s.deadline_ms + 60_000 do
      throw({:day_one_budget, finish_walk(s, :time_budget)})
    end

    Clock.pumped(ms)
    s = maybe_wake(s)
    s = maybe_overkill(s)
    {client, packets} = TestClient.collect(s.client, ms)
    client = TestClient.clear(client)
    {client, failures} = TestClient.take_failures(client)
    s = %{
      s
      | client: client,
        packets: s.packets + length(packets),
        walk_trace: WalkTrace.observe(s.walk_trace, packets, s.guid)
    }

    {recent, seq} =
      Enum.reduce(packets, {s.recent, s.pkt_seq}, fn {op, data}, {acc, n} ->
        {[{n + 1, op, data} | acc], n + 1}
      end)

    s = %{s | recent: Enum.take(recent, 4000), pkt_seq: seq}
    s = Enum.reduce(failures, s, &oracle_failure(&2, &1))
    s = if Map.get(s.config, :trace), do: Enum.reduce(packets, s, &trace_packet(&2, &1)), else: s
    Enum.each(packets, &ring_packet/1)
    s = Enum.reduce(packets, s, &handle_packet(&2, &1))
    # The heartbeat: a bot that works quietly (no level, death or blocker yet) still has a fresh progress file.
    s = progress(s)
    Process.put(:day_one_last, s)
    {s, packets}
  end

  # DAY_ONE_GEAR=overkill (`Gear`): the character is kept unkillable and strong; a second is enough
  # between two goes, and a level-up or a gear change (which recompute the properties) is caught by the next.
  defp maybe_overkill(%{config: %{gear: :overkill}, world: world, instance: instance, guid: guid} = s)
       when is_integer(world) and is_integer(guid) do
    now = now_ms()

    # (Monotonic time can be negative: no default of 0 to compare against.)
    last = Process.get(:day_one_overkill_ms)

    if last == nil or now - last >= 1_000 do
      Process.put(:day_one_overkill_ms, now)
      Gear.apply({world, instance}, guid)
    end

    s
  end

  defp maybe_overkill(s), do: s

  # DAY_ONE_TRACE=1: our spell traffic with times, as notes (what a fight really does).
  @traced [
    :server_spell_start,
    :server_spell_confirm_cast,
    :server_spell_go,
    :server_spell_finish,
    :server_spell_interrupted1,
    :server_spell_cast_result,
    :server_spell_threshold_update,
    :server_spell_threshold_clear
  ]

  defp trace_packet(s, {op, data}) when op in @traced do
    if length(s.report.notes) < 600 do
      cast =
        case data do
          <<id::little-32, _::bits>> -> id
          _ -> nil
        end

      extra =
        case op do
          :server_spell_start ->
            with {:ok, sp, _} <-
                   BezgelorProtocol.PacketReader.read_bits(
                     BezgelorProtocol.PacketReader.new(binary_part(data, 4, byte_size(data) - 4)),
                     18
                   ),
                 do: " spell4=#{sp}",
                 else: (_ -> "")

          :server_spell_cast_result ->
            with {:ok, _sp, r} <-
                   BezgelorProtocol.PacketReader.read_bits(
                     BezgelorProtocol.PacketReader.new(binary_part(data, 4, byte_size(data) - 4)),
                     18
                   ),
                 {:ok, res, _} <- BezgelorProtocol.PacketReader.read_bits(r, 9),
                 do: " result=0x#{Integer.to_string(res, 16)}",
                 else: (_ -> "")

          _ ->
            ""
        end

      note(s, "trace #{round(now_ms() - s.started_ms)} ms #{op} cast=#{cast}#{extra}")
    else
      s
    end
  end

  defp trace_packet(s, _), do: s

  # The last spell packets of the fight in progress, kept for the note of a fight that ends without
  # damage (`fight_ring/1`): the time, the packet, the spell (a start) or the result (a cast result).
  @ring_size 60

  defp ring_packet({op, data}) when op in @traced do
    what =
      case {op, data} do
        {:server_spell_start, <<_::little-32, rest::binary>>} ->
          with {:ok, sp, _} <- BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(rest), 18),
               do: "spell4=#{sp}",
               else: (_ -> "")

        {:server_spell_cast_result, <<_::little-32, rest::binary>>} ->
          with {:ok, _sp, r} <- BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(rest), 18),
               {:ok, res, _} <- BezgelorProtocol.PacketReader.read_bits(r, 9),
               do: "result=0x#{Integer.to_string(res, 16)}",
               else: (_ -> "")

        _ ->
          ""
      end

    ring = [{now_ms(), op, what} | Process.get(:day_one_ring, [])]
    Process.put(:day_one_ring, Enum.take(ring, @ring_size))
  end

  defp ring_packet(_packet), do: :ok

  defp fight_ring(since) do
    for {at, op, what} <- Enum.reverse(Process.get(:day_one_ring, [])), at >= since do
      "#{at - since}ms #{op |> Atom.to_string() |> String.replace_prefix("server_spell_", "")} #{what}"
    end
    |> Enum.join("; ")
  end

  # DAY_ONE_TRACE: a note on how an objective's targets were chosen (which unit, why none). These
  # go on to 1200 notes, past the packet traces' 600: a few fights fill those (a 5520 scenario's
  # had none left by the time it reached the objective).
  defp trace(s, text) do
    if Map.get(s.config, :trace) && length(s.report.notes) < 1200,
      do: note(s, "trace #{round(now_ms() - s.started_ms)} ms " <> text),
      else: s
  end

  # Pump until a packet matches `pred` (also among the ones just taken).
  defp await(s, pred, timeout) do
    deadline = now_ms() + timeout
    do_await(s, pred, deadline)
  end

  # The same, also matching packets received since packet mark `since`
  # (`s.pkt_seq` taken earlier), which nested pumps may already have taken.
  defp await_since(s, since, pred, timeout) do
    case seen(s, since, pred) do
      nil -> await(s, pred, timeout)
      found -> {s, found}
    end
  end

  defp seen(s, since, pred) do
    Enum.find_value(s.recent, fn {n, op, data} ->
      if n > since and pred.({op, data}), do: {op, data}
    end)
  end

  defp do_await(s, pred, deadline) do
    {s, packets} = pump(s, 150)

    case Enum.find(packets, pred) do
      nil -> if now_ms() >= deadline, do: {s, nil}, else: do_await(s, pred, deadline)
      found -> {s, found}
    end
  end

  defp expect!(s, opcode, timeout) do
    case await(s, &match?({^opcode, _}, &1), timeout) do
      {s, {_, data}} -> {s, data}
      {_s, nil} -> raise "no #{opcode} within #{timeout} ms"
    end
  end

  defp oracle_failure(s, {name, payload, reason}) do
    kind = if is_atom(name), do: :oracle_rejected, else: :unknown_opcode

    blocker(s, kind,
      detail: "#{inspect(name)}: #{inspect(reason) |> String.slice(0, 300)}",
      logs: ["payload #{Base.encode16(binary_part(payload, 0, min(byte_size(payload), 64)))}"]
    )
  end

  # A ClientSideInteraction window (castMethod 5: the activate spell of a rescue, a
  # keypad, a yes/no prompt) opened by our activation: a player answers it, and the
  # activation counts only then (Zone.ClientSideInteractions). The bot answers as the
  # client does: 3 when the interaction starts, then 1 for its success, both at once;
  # the minigames' skill is not played. `DAY_ONE_CSI=0` leaves the windows open, as the
  # first bots did.
  defp answer_csi(s, cast, spell4) do
    with true <- Map.get(s.config, :csi, true),
         {:ok, spell} <- BezgelorData.Store.get(:spells, spell4),
         5 <- BezgelorWorld.Spell.CastMethod.of(spell) do
      base = Map.get(spell, :base_spell_id) || 0
      started = BezgelorWorld.Zone.ClientSideInteractions.code(:started)
      succeeded = BezgelorWorld.Zone.ClientSideInteractions.code(:succeeded)
      s = send_msg(s, :client_spell_client_side_interaction, Wire.csi_response(cast, started, base + 1))
      s = send_msg(s, :client_spell_client_side_interaction, Wire.csi_response(cast, succeeded, base + 1))
      %{s | report: Report.count(s.report, :csi_answered)}
    else
      _ -> s
    end
  end

  defp handle_packet(s, {:server_loot_notify, data}) do
    {owner, items} = Wire.loot_notify(data)
    mine = Enum.filter(items, & &1.can_loot)
    s = %{s | report: Report.count(s.report, :loot_offered, length(mine))}
    if mine == [], do: s, else: %{s | loot: s.loot ++ [{owner, mine}]}
  end

  # A quest ability on, or off, the tracker (reason 2 = a quest objective).
  defp handle_packet(s, {:server_quest_spell_shortcut, data}) do
    {:ok, spell, r} =
      BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 18)

    {:ok, _reason, r} = BezgelorProtocol.PacketReader.read_bits(r, 3)
    {:ok, source, r} = BezgelorProtocol.PacketReader.read_uint32(r)
    {:ok, add, _} = BezgelorProtocol.PacketReader.read_bits(r, 1)
    key = {spell, source}

    s = %{
      s
      | report:
          Report.count(
            s.report,
            if(add == 1, do: :quest_abilities_granted, else: :quest_abilities_removed)
          )
    }

    %{
      s
      | quest_spells:
          if(add == 1,
            do: MapSet.put(s.quest_spells, key),
            else: MapSet.delete(s.quest_spells, key)
          )
    }
  end

  defp handle_packet(s, {:server_spell_cast_result, data}) do
    <<cast_id::little-32, _::bits>> = data
    result = cast_result_code(data)
    s = %{s | report: Report.count(s.report, :"cast_refused_0x#{Integer.to_string(result, 16)}")}

    case Map.pop(s.cast_slots, cast_id) do
      {nil, _} ->
        s

      {slot, rest} ->
        # Global cooldown: soon; spell cooldown or no charges: a while; resources and the rest: a little.
        wait =
          case result do
            0x0E -> 300
            r when r in [0x0F, 0xB6] -> 4_000
            _ -> 1_500
          end

        %{s | cast_slots: rest, ready_at: Map.put(s.ready_at, slot, now_ms() + wait)}
    end
  end

  defp handle_packet(s, {:server_action_set, data}) do
    case Wire.action_set(data) do
      %{spec: 0, result: 1, abilities: abilities} ->
        %{s | las: for({slot, id} <- abilities, slot < 8, do: id)}

      _ ->
        s
    end
  end

  # Experience by source: the pace analysis (#129) needs quest XP against kill XP.
  defp handle_packet(s, {:server_experience_gained, data}) do
    {total, rest, reason} = Wire.experience(data)

    key =
      case reason do
        3 -> :xp_quest
        2 -> :xp_kill
        1 -> :xp_gm
        _ -> :xp_other
      end

    report = s.report |> Report.count(key, total) |> Report.count(:xp_rest_bonus, rest)
    report = if reason == 2, do: Report.count(report, :xp_kill_events), else: report
    %{s | report: report}
  end

  defp handle_packet(s, {:server_loot_grant, _}),
    do: %{s | report: Report.count(s.report, :loot_granted)}

  # A cast of ours started: its ability is on cooldown (Spell4 cooldown) and
  # the next press waits for its cast time.
  defp handle_packet(s, {:server_spell_start, data}) do
    s = %{s | report: Report.count(s.report, :spells_started)}
    r = BezgelorProtocol.PacketReader.new(data)
    {:ok, cast, r} = BezgelorProtocol.PacketReader.read_uint32(r)
    {:ok, spell4, r} = BezgelorProtocol.PacketReader.read_bits(r, 18)
    {:ok, root, r} = BezgelorProtocol.PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = BezgelorProtocol.PacketReader.read_bits(r, 18)
    {:ok, caster, _} = BezgelorProtocol.PacketReader.read_uint32(r)

    s = if caster == s.guid and root in [0, spell4], do: answer_csi(s, cast, spell4), else: s

    # Only our own top-level casts (not procs, passives' pulses or others' spells).
    with true <- caster == s.guid and root in [0, spell4],
         {:ok, spell} <- BezgelorData.Store.get(:spells, spell4),
         slot when is_integer(slot) <- Enum.find_index(s.abilities, &(&1 == spell.base_spell_id)) do
      now = now_ms()

      %{
        s
        | ready_at: Map.put(s.ready_at, slot, now + (spell.cooldown || 0)),
          busy_until: now + max(spell.cast_time || 0, 600)
      }
    else
      _ -> s
    end
  end

  # Our own press, confirmed (ServerSpellConfirmCast, #393: client cast id, server cast id):
  # the pressed ability's spell started, as a ServerSpellStart of ours does above.
  defp handle_packet(s, {:server_spell_confirm_cast, <<client_cast_id::little-32, server_id::little-32, _::binary>>}) do
    s = %{s | report: Report.count(s.report, :spells_started)}

    # A quest ability's press is confirmed too: its window (castMethod 5) is answered as on a start.
    s =
      case Map.pop(s.objective_casts, client_cast_id) do
        {nil, _} -> s
        {spell4, rest} -> answer_csi(%{s | objective_casts: rest}, server_id, spell4)
      end

    with slot when is_integer(slot) <- Map.get(s.cast_slots, client_cast_id),
         base when is_integer(base) <- Enum.at(s.abilities, slot),
         {:ok, spell} <- BezgelorData.Store.get_spell4_for_tier(base, 1) do
      now = now_ms()

      %{
        s
        | ready_at: Map.put(s.ready_at, slot, now + (spell.cooldown || 0)),
          busy_until: now + max(spell.cast_time || 0, 600)
      }
    else
      _ -> s
    end
  end

  defp handle_packet(s, {:server_combat_log, data}) do
    s = %{s | report: Report.count(s.report, :combat_log_entries)}
    log_entry(s, data)
  end

  # ServerResurrectionShow: ghost, cost and countdown (uint32 each), then the `dead` bit. One death
  # is counted once: not again for the window reopened after a refused option, nor for the
  # `dead` 0 message that closes it when the player wakes.
  defp handle_packet(s, {:server_resurrection_show, <<_::binary-size(12), flags, _::binary>>})
       when Bitwise.band(flags, 1) == 0,
       do: %{s | death_counted: false}

  defp handle_packet(s, {:server_resurrection_show, _}) do
    s =
      if s.death_counted,
        do: s,
        else:
          (%{
             s
             | deaths: s.deaths + 1,
               death_counted: true,
               report: Report.count(s.report, :deaths)
           }
           |> progress())

    cond do
      not v2?(s) -> send_msg(s, :client_resurrect_accept, Wire.resurrect_accept(s.guid, 1))
      s.rez_since == nil -> %{s | rez_since: now_ms()}
      true -> s
    end
  end

  defp handle_packet(s, {:server_change_world, _}) do
    Process.put(:day_one_change_world, true)
    # The player's unit has another id in the next world.
    %{s | guid: BezgelorCore.EntityId.player(s.character_id)}
  end

  # Moved in place within the world (a spell's teleport, Recall, the Holo-Crypt).
  defp handle_packet(s, {:server_loading_screen, _}) do
    Process.put(:day_one_relocated, true)
    s
  end

  defp handle_packet(s, {:server_quest_state_change, data}) do
    {quest, state} = Wire.quest_state(data)

    case state do
      @achieved -> report_quest(s, quest, :achieved)
      _ -> s
    end
  end

  defp handle_packet(s, {:server_chat, data}) do
    case Wire.chat_text(data) do
      text when is_binary(text) ->
        if String.contains?(text, [
             "Unknown command",
             "Usage",
             "permission",
             "not found",
             "not a valid"
           ]),
           do: blocker(s, :gm_command_refused, detail: text),
           else: s

      _ ->
        s
    end
  end

  defp handle_packet(s, _), do: s

  # ServerSpellCastResult: the CastResult (after the cast id and the 18-bit spell).
  defp cast_result_code(data) do
    {:ok, _spell, r} =
      BezgelorProtocol.PacketReader.read_bits(
        BezgelorProtocol.PacketReader.new(binary_part(data, 4, byte_size(data) - 4)),
        18
      )

    {:ok, result, _} = BezgelorProtocol.PacketReader.read_bits(r, 9)
    result
  end

  # Damage and heal entries of the combat log (CombatLogDamage 3, CombatLogHeal 12) by spell,
  # for what we dealt and what we took: where a class's damage and a creature's come from. Our
  # hits that show as immune (CombatLogImmune 18) are noted for the fight (hold_futile_clock/2).
  defp log_entry(s, data) do
    alias BezgelorProtocol.PacketReader, as: R
    r = R.new(data)
    {:ok, type, r} = R.read_bits(r, 6)

    parsed =
      case type do
        3 ->
          with {:ok, mitigated, r} <- R.read_uint32(r),
               {:ok, _raw, r} <- R.read_uint32(r),
               {:ok, shield, r} <- R.read_uint32(r),
               {:ok, absorbed, r} <- R.read_uint32(r),
               {:ok, _overkill, r} <- R.read_uint32(r),
               {:ok, _glance, r} <- R.read_uint32(r),
               {:ok, _, r} <- R.read_bits(r, 3),
               {:ok, _, r} <- R.read_bits(r, 3),
               {:ok, _, r} <- R.read_bits(r, 8),
               {:ok, caster, r} <- R.read_uint32(r),
               {:ok, target, r} <- R.read_uint32(r),
               {:ok, spell4, r} <- R.read_bits(r, 18),
               {:ok, result, _} <- R.read_bits(r, 4),
               do: {:damage, caster, target, spell4, mitigated + shield + absorbed, result},
               else: (_ -> nil)

        12 ->
          with {:ok, amount, r} <- R.read_uint32(r),
               {:ok, _overheal, r} <- R.read_uint32(r),
               {:ok, _absorption, r} <- R.read_uint32(r),
               {:ok, _, r} <- R.read_bits(r, 8),
               {:ok, caster, r} <- R.read_uint32(r),
               {:ok, target, r} <- R.read_uint32(r),
               {:ok, spell4, r} <- R.read_bits(r, 18),
               {:ok, result, _} <- R.read_bits(r, 4),
               do: {:heal, caster, target, spell4, amount, result},
               else: (_ -> nil)

        # CombatLogImmune: the hit showed as immune (cast data only).
        18 ->
          with {:ok, caster, r} <- R.read_uint32(r),
               {:ok, target, _} <- R.read_uint32(r),
               do: {:immune, caster, target},
               else: (_ -> nil)

        _ ->
          nil
      end

    case parsed do
      {:immune, caster, target} ->
        if caster == s.guid, do: fight_seen(:immune, target)
        s

      {kind, caster, target, spell4, amount, result} ->
        cond do
          caster == s.guid ->
            %{s | report: Report.hit(s.report, :dealt, kind, spell4, amount, result)}

          target == s.guid ->
            %{s | report: Report.hit(s.report, :taken, kind, spell4, amount, result)}

          true ->
            s
        end

      nil ->
        s
    end
  rescue
    _ -> s
  end

  # A world change the bot didn't ask for (a spell's teleport, an instance portal's click): finish
  # loading, then report the WorldZone the player arrived in, as the client does on arrival
  # (ClientZoneChange): "Use the transport ship" (5346) is an EnterZone the Blue Sparrow's
  # arrival credits, and nothing else would tell the server.
  defp settle_world_change(s) do
    cond do
      Process.delete(:day_one_change_world) ->
        Process.delete(:day_one_relocated)
        s = send_msg(s, :client_entered_world, Wire.entered_world(0))
        {s, _} = expect!(s, :server_player_entered_world, 300_000)
        s = locate(s)
        s |> entered() |> zone_check()

      Process.delete(:day_one_relocated) ->
        locate(s)

      true ->
        s
    end
  end

  # Which world the player is in now, and where.
  defp locate(s) do
    found =
      Enum.find_value(BezgelorWorld.Zone.InstanceSupervisor.list_instances(), fn {world, instance,
                                                                                  _pid} ->
        case safe(fn -> Instance.get_entity({world, instance}, s.guid) end) do
          {:ok, entity} -> {world, instance, entity.position}
          _ -> nil
        end
      end)

    case found do
      {world, instance, position} -> %{s | world: world, instance: instance, position: position}
      nil -> s
    end
  end

  # -- reading the world ------------------------------------------------------------------

  defp zone(s), do: {s.world, s.instance}

  defp me(s) do
    case safe(fn -> Instance.get_entity(zone(s), s.guid) end) do
      {:ok, entity} -> entity
      _ -> nil
    end
  end

  defp current_level(s) do
    case me(s) do
      %{level: level} when is_integer(level) -> level
      _ -> s.level
    end
  end

  defp quest_log(s), do: QuestLog.new(Store.impl().load(s.character_id))

  defp quest_state(log, quest_id), do: QuestLog.quest_state(log, quest_id)

  defp creatures_near(s, position, range, include_dead \\ false) do
    safe(fn -> Instance.creatures_in_range(zone(s), position, range, include_dead) end) || []
  end

  defp creature(s, guid), do: safe(fn -> Instance.get_creature(zone(s), guid) end)

  defp alive?(nil), do: false
  defp alive?(c), do: not BezgelorCore.AI.dead?(c.ai) and c.entity.health > 0

  # The Ability list in bag index order, as the connection keeps it (casts name a
  # bag index; level-ups append).
  defp refresh_abilities(s) do
    case connection_session(s) do
      %{abilities: abilities} when is_list(abilities) -> %{s | abilities: abilities}
      _ -> s
    end
  end

  defp connection_session(s) do
    with %{connection_pid: pid} when is_pid(pid) <-
           BezgelorWorld.WorldManager.get_session_by_character(s.character_id),
         %{session_data: session} <- :sys.get_state(pid, 5_000) do
      session
    else
      other ->
        _ = other
        nil
    end
  catch
    _, _ -> nil
  end

  # -- moving ---------------------------------------------------------------------------

  # Walk (ClientEntityCommand SetPosition) to a point of this world, facing `face`, as a client does
  # (bez-xrl9): in short steps, one every `@step_ms`, each well inside what the server's movement check
  # allows (`BezgelorProtocol.TrustChecks.movement/0`), never one jump. It takes the time the walk takes.
  # Where the server has moved the player (a correction, a knockback, Gate's blink) the walk goes on
  # from there: the position is read again at the start and after any ServerMovementControl.
  # A turn on the spot (`position == s.position`) sends the position the server holds.
  defp move_to(s, position, face \\ nil) do
    turning = position == s.position
    s = adopt_server_position(s)
    target = if(turning, do: s.position, else: position)
    # The waypoint's straight-line distance (the steps are counted in walk_steps).
    s = %{s | report: Report.walk(s.report, s.walk_quest, s.level, 0.0, Knowledge.distance(s.position, target))}
    walk(s, target, face, 0)
  end

  # Milliseconds between steps, and the share of the allowed run speed a step covers. The check fills
  # its budget at run_speed * tolerance (12.5 m/s by default), so 96% of run_speed (9.6 m/s, 1.2 m a
  # step) stays inside it with room for the pump's own delays. No sprint or mount: the base run speed
  # is legal whatever the session's speed properties are (slows are not enforced).
  @step_ms 125
  @walk_share 0.96
  # A server correction restarts the walk from where the player was put; after this many in one move
  # the bot stops where it is.
  @max_corrections 3
  # The zone's position for the player may trail the bot's by a step or two; a difference beyond
  # this is the server having moved the player.
  @resync_m 5.0

  defp walk(s, target, face, corrections) do
    step_m = BezgelorProtocol.TrustChecks.movement().run_speed * @step_ms / 1000 * @walk_share
    n = max(ceil(BezgelorCore.MovementBudget.distance(s.position, target) / step_m), 1)
    s = %{s | walk_trace: WalkTrace.start(s.walk_trace, zone(s), s.position)}
    walk_steps(s, s.position, target, face, 1, n, corrections)
  end

  defp finish_walk(s, reason \\ nil)
  defp finish_walk(%{walk_trace: nil} = s, _), do: s

  defp finish_walk(s, reason) do
    # A GM teleport can land in a private instance while the bot still assumes
    # the open world. Never certify a leg against a different instance.
    reason =
      case BezgelorWorld.WorldManager.get_session(s.account.id) do
        %{zone_id: world, instance_id: instance} when {world, instance} == s.walk_trace.zone ->
          reason

        _ ->
          reason || :zone_mismatch
      end

    %{s | walk_trace: WalkTrace.finish(s.walk_trace, reason)}
  end

  defp walk_steps(s, from, {tx, ty, tz} = target, face, i, n, corrections) do
    {x, y, z} = from
    f = i / n
    at = if i == n, do: target, else: {x + (tx - x) * f, y + (ty - y) * f, z + (tz - z) * f}

    yaw =
      case face do
        nil -> nil
        {fx, _, fz} -> yaw_towards(at, {fx, 0.0, fz})
      end

    s = pay_for_step(s, at)
    time = rem(now_ms() - s.started_ms, 4_000_000_000)
    payload = Wire.move(time, at, yaw)
    s = send_msg(s, :client_entity_command, payload)
    step_m = Knowledge.distance(s.position, at)
    s = %{
      s
      | position: at,
        report: Report.walk(s.report, s.walk_quest, s.level, step_m, 0.0),
        walk_trace: WalkTrace.sent(s.walk_trace, payload)
    }

    if i == n do
      finish_walk(s)
    else
      {s, packets} = pump(s, @step_ms)

      cond do
        # The server moved the player to another place (a teleport, a spell's): the walk is over.
        Enum.any?(packets, fn {op, _} -> op in [:server_change_world, :server_loading_screen] end) ->
          finish_walk(s)

        # The server took the control and put the player somewhere: read where, go on from there.
        Enum.any?(packets, fn {op, _} -> op in [:server_movement_control, :server_movement_control_remove] end) ->
          s = finish_walk(s)
          s = %{s | report: Report.count(s.report, :move_corrections)}
          s = adopt_server_position(s, 0.0)

          if corrections < @max_corrections,
            do: walk(s, target, face, corrections + 1),
            else: note(s, "walk to #{inspect(round_pos(target))} stopped after #{corrections} corrections")

        true ->
          walk_steps(s, from, target, face, i + 1, n, corrections)
      end
    end
  end

  # A step takes the time it takes to walk: wait out the previous step's before sending the next, so
  # moves in quick succession (callers that walk a few metres at a time) also stay at walking speed.
  defp pay_for_step(s, at) do
    rate = BezgelorProtocol.TrustChecks.movement().run_speed * @walk_share / 1000
    wait = if s.step_due_ms, do: s.step_due_ms - now_ms(), else: 0
    s = if wait > 0, do: elem(pump(s, wait), 0), else: s
    %{s | step_due_ms: now_ms() + round(BezgelorCore.MovementBudget.distance(s.position, at) / rate)}
  end

  # Take the position the zone holds for the player when it is not where the bot thinks (beyond `min_m`).
  defp adopt_server_position(s, min_m \\ @resync_m) do
    case me(s) do
      %{position: {_, _, _} = p} ->
        if Knowledge.distance(s.position, p) > min_m,
          do: %{s | position: p, report: Report.count(s.report, :position_resyncs)},
          else: s

      _ ->
        s
    end
  end

  defp yaw_towards({x, _, z}, {tx, _, tz}), do: :math.atan2(-(tx - x), -(tz - z))

  # Travel to a point, in this world or another (GM teleport for other worlds
  # and long distances; travel isn't content).
  defp travel(s, world, position) do
    Clock.within(:travel, fn ->
      s = %{s | report: Report.count(s.report, :travel_calls)}
      s = maybe_fly(s, world, position)
      s = travel_untimed(s, world, position, journey_tried(s, world, position))
      # Arrived: the journey is over. Otherwise its pads stay tried for the next leg (`through_door`).
      if Knowledge.distance(s.position, position) <= 6.0, do: %{s | journey: nil}, else: s
    end)
  end

  # The pads a journey to this point has stepped on already (`journey`: the world, the point and the pads).
  # A journey is the walk to one point; a leg to a point near it (within 30 units) is the same journey.
  defp journey_tried(s, world, position) do
    case s.journey do
      {^world, target, tried} -> if Knowledge.distance(target, position) <= 30.0, do: tried, else: MapSet.new()
      _ -> MapSet.new()
    end
  end

  # A flight-path taxi, when a flight saves time over walking (`Taxis.trip/6`; config `taxis`, on in the
  # day-one test): the bot buys the route from the nearest vendor and rides it, as a player does, and
  # walks on from where it lands. One flight per travel.
  @taxi_retry_ms 300_000
  defp maybe_fly(s, world, position) do
    faction = Map.get(s.config, :faction)

    cond do
      not Map.get(s.config, :taxis, false) -> gate(s, :off)
      faction == nil -> gate(s, :no_faction)
      world != s.world -> gate(s, :other_world)
      s.world == 3460 -> gate(s, :npe)
      # Monotonic time can be negative, so the first state is nil, not 0.
      s.taxi_off_until != nil and now_ms() < s.taxi_off_until -> gate(s, :retry_wait)
      true ->
        case Taxis.trip(s.world, current_level(s), faction, s.position, position) do
          {:flight, plan} -> fly(s, world, position, plan)
          {:walk, reason, info} -> taxi_declined(s, position, reason, info)
        end
    end
  end

  # A travel that does not look for a flight, by the gate that skipped it (taxi_gate_<gate>).
  defp gate(s, name), do: %{s | report: Report.count(s.report, String.to_atom("taxi_gate_#{name}"))}

  # Why a flight was not taken counts as taxi_no_<reason>. The trips of 50 m or more are noted, the first
  # 80 of them (taxi_notes), with the reason and its numbers, so a run shows where a flight would have helped.
  defp taxi_declined(s, position, reason, info) do
    s = %{s | report: Report.count(s.report, String.to_atom("taxi_no_#{reason}"))}
    metres = Knowledge.distance(s.position, position)

    if metres >= 50.0 and Map.get(s.report.counters, :taxi_notes, 0) < 80 do
      s = %{s | report: Report.count(s.report, :taxi_notes)}

      note(
        s,
        "taxi: walk (#{reason} #{inspect(info)}) #{round(metres)} m from #{inspect(round_pos(s.position))} to #{inspect(round_pos(position))}"
      )
    else
      s
    end
  end

  # The walk to the vendor, the route bought, and the wait for the landing: the server runs the flight
  # (ServerVehiclePassengerAdd as the taxi takes the player up, ServerMovementControl once it is down).
  defp fly(s, world, target, plan) do
    s =
      note(
        s,
        "taxi: vendor #{plan.vendor_creature} of node #{plan.origin} to node #{plan.destination} by routes #{inspect(plan.route_ids)} " <>
          "from #{inspect(round_pos(s.position))} to #{inspect(round_pos(target))}: walking #{round(plan.direct_s)} s, " <>
          "a flight estimated at #{round(plan.est_s)} s (walk #{round(plan.walk_s)} s, flight #{round(plan.flight_s)} s)"
      )

    s = travel_untimed(s, world, near(plan.vendor_position, s.position, 4.0))

    case find_unit(s, plan.vendor_creature, plan.vendor_position, 12.0) do
      nil ->
        refuse_taxi(s, "no vendor #{plan.vendor_creature} within reach")

      unit ->
        # ClientEntityInteract FlightPath (0x30): the taxi map opens and names the vendor (as the client does).
        s = send_msg(s, :client_entity_interact, Wire.interact(unit.entity.guid, 0x30))
        {s, _} = pump(s, 300)
        s = send_msg(s, :client_purchase_flight_path, Wire.flight_path(plan.route_ids))
        started = now_ms()

        case await(s, &match?({op, _} when op in [:server_vehicle_passenger_add, :server_generic_error], &1), 8_000) do
          {s, {:server_vehicle_passenger_add, _}} ->
            timeout = round(plan.flight_s * 2_000) + 60_000

            case await(s, &match?({:server_movement_control, _}, &1), timeout) do
              {s, {:server_movement_control, _}} ->
                s = zone_check(adopt_server_position(s, 0.0))
                secs = round((now_ms() - started) / 1000)
                s = %{s | report: s.report |> Report.count(:taxi_flights) |> Report.count(:taxi_s, secs)}
                note(s, "taxi: landed at node #{plan.destination} after #{secs} s")

              {s, nil} ->
                s
                |> blocker(:taxi_stuck, detail: "no landing within #{timeout} ms of the purchase of routes #{inspect(plan.route_ids)}")
                |> then(&%{&1 | taxi_off_until: now_ms() + @taxi_retry_ms})
            end

          {s, {:server_generic_error, _}} ->
            refuse_taxi(s, "the purchase was refused (routes #{inspect(plan.route_ids)})")

          {s, nil} ->
            refuse_taxi(s, "no answer to the purchase (routes #{inspect(plan.route_ids)})")
        end
    end
  end

  defp refuse_taxi(s, reason) do
    s = %{s | taxi_off_until: now_ms() + @taxi_retry_ms, report: Report.count(s.report, :taxi_refused)}
    note(s, "taxi: #{reason}; walking for the next #{div(@taxi_retry_ms, 1000)} s")
  end

  defp travel_untimed(s, world, position, tried \\ MapSet.new()) do
    s = settle_world_change(s)

    cond do
      # The New Player Experience is an instance of its own: a GM teleport would
      # leave it, so the bot walks (the projectors and terminals move it between sub-zones).
      world == 3460 and s.world == 3460 ->
        s = step_towards(s, position)
        {s, _} = pump(s, 250)
        zone_check(s)

      world != s.world ->
        teleport(s, world, position)

      # A lab behind an Eldan Teleporter (a place under a hillside): through its door, as a person would.
      door = Knowledge.door(world, s.position, position, tried) ->
        through_door(s, world, door, position, tried)

      Knowledge.distance(s.position, position) > 600 ->
        teleport(s, world, position)

      true ->
        s = step_towards(s, position)
        {s, _} = pump(s, 250)
        zone_check(s)
    end
  end

  # Walk onto the pad of an Eldan Teleporter (a far journey is a GM teleport to the pad's side first: travel isn't
  # content, the door is), let the world change finish, and go on from where it landed. A pad that does not carry the
  # player is not tried twice in one journey.
  defp through_door(s, world, door, position, tried) do
    {x, y, z} = door.position

    s =
      note(
        s,
        "door: #{door.name} (#{door.id}) from #{inspect(round_pos(s.position))} towards #{inspect(round_pos(position))}"
      )

    s =
      if Knowledge.distance(s.position, door.position) > 600,
        do: teleport(s, world, {x + 12.0, y, z}),
        else: s

    s = step_towards(s, door.position)
    {s, _} = pump(s, 800)
    s = settle_world_change(s)
    tried = MapSet.put(tried, door.id)
    s = %{s | report: Report.count(s.report, :doors), journey: {world, position, tried}}
    travel_untimed(s, world, position, tried)
  end

  # The client reports the WorldZone it walks into (ClientZoneChange): path
  # episodes, EnterZone objectives and communicator calls follow it.
  defp zone_check(s) do
    case Knowledge.area_at(s.world, s.position) do
      area when is_integer(area) and area != s.world_zone ->
        s = send_msg(s, :client_zone_change, Wire.zone_change(s.world_zone || 0, area))
        {s, _} = pump(s, 200)
        %{s | world_zone: area, report: Report.count(s.report, :zone_changes)}

      _ ->
        s
    end
  end

  # Walk to the point: `move_to` takes it in steps, so the zone sees the way (areas, visibility).
  defp step_towards(s, target), do: move_to(s, target)

  defp teleport(s, world, {x, y, z}) do
    s = %{s | report: Report.count(s.report, :teleports)}
    since = s.pkt_seq

    s =
      send_msg(
        s,
        :client_chat,
        Wire.chat("!teleport coordinates #{f(x)} #{f(y + 1.0)} #{f(z)} #{world}")
      )

    case await(
           s,
           &match?({op, _} when op in [:server_change_world, :server_loading_screen], &1),
           45_000
         ) do
      # Within the open world it is in, the player is moved in place behind a loading screen.
      {s, {:server_loading_screen, _}} ->
        {s, _} = pump(s, 500)
        zone_check(%{s | position: {x, y + 1.0, z}})

      {s, {_, _}} ->
        Process.delete(:day_one_change_world)
        s = send_msg(s, :client_entered_world, Wire.entered_world(0))
        {s, _} = expect!(s, :server_player_entered_world, 300_000)
        s = %{s | world: world, instance: 1, position: {x, y + 1.0, z}}

        s =
          if world in s.visited_worlds,
            do: refresh_abilities(elem(pump(s, 500), 0)),
            else: entered(s)

        zone_check(s)

      {s, nil} ->
        replies =
          for {n, op, data} <- s.recent,
              n > since,
              op in [:server_chat, :server_generic_error],
              do:
                if(op == :server_chat,
                  do: Wire.chat_text(data),
                  else: "ServerGenericError #{Base.encode16(data)}"
                )

        blocker(s, :teleport_failed,
          detail:
            "no ServerChangeWorld or ServerLoadingScreen for world #{world} #{inspect({x, y, z})}; server said #{inspect(replies)}"
        )
    end
  end

  defp f(n), do: :erlang.float_to_binary(n * 1.0, decimals: 2)

  # -- the main loop ------------------------------------------------------------------------

  defp play(s) do
    s = settle_world_change(s)
    s = maybe_level_up(s)
    level = current_level(s)

    cond do
      level >= s.config.target_level and reached_target_done?(s) ->
        note(s, "reached level #{level}")

      scenario_done?(s) ->
        note(s, "scenario done: quests #{inspect(s.config.stop_after)} completed")

      now_ms() > s.deadline_ms ->
        note(s, "time budget (#{s.config.time_budget_s} s) spent at level #{level}")

      true ->
        case next_step(s) do
          {:ok, s} -> play(s)
          {:done, s} -> s
        end
    end
  end

  # One thing to do: turn in, work on a quest, pick up quests, move on.
  defp next_step(%{config: %{grind: _}} = s), do: {:ok, grind_step(s)}

  defp next_step(s) do
    s = %{s | step_mark: LogCapture.mark()}
    log = quest_log(s)
    s = %{s | level: current_level(s)}
    s = recover(s)
    s = maybe_repair(s)
    s = manage_bags(s)

    s = if s.config.mode == :fast, do: fast_catch_up(s, log), else: s
    s = skip_group_quests(s, log)

    # The walks of this step count towards the quest it is about (Report.walk).
    s = %{s | walk_quest: nil}

    cond do
      PathInterleave.due?(Map.get(s.config, :path_interleave), s.turn_ins_since_path) ->
        {:ok, interleave_path(s)}

      (q = turn_in_candidate(s, log)) != nil -> {:ok, turn_in(%{s | walk_quest: q.id}, q)}
      (q = work_candidate(s, log)) != nil -> {:ok, work_on(%{s | walk_quest: q.id}, q, log)}
      (offer = accept_candidate(s, log)) != nil -> {:ok, accept(%{s | walk_quest: elem(offer, 0)}, offer)}
      true -> move_on(s, log)
    end
  end

  # The grind scenario (`DAY_ONE_GRIND`): fight the nearest creatures of about the
  # character's level around the start point, nothing else, for the whole budget.
  # Class against class on equal ground: the fight records (time to kill, damage
  # taken) are the measurement, not the quests.
  defp grind_step(s) do
    s = s |> settle_world_change() |> maybe_level_up()
    s = recover(s)

    anchor = s.config.grind.anchor
    s = if Knowledge.distance(s.position, anchor) > 150, do: travel(s, s.world, anchor), else: s

    all = creatures_near(s, s.position, 90)

    candidates =
      all
      |> Enum.filter(fn c ->
        alive?(c) and abs(c.entity.level - s.level) <= s.config.grind.spread and
          not MapSet.member?(s.futile, c.entity.creature_id) and attackable_by_me?(s, c) and
          not Enum.any?(
            BezgelorWorld.Scripts.CombatTrainingRoom.dummies(),
            &(&1 == c.entity.creature_id)
          )
      end)

    # Not the elites and bosses among them: more than 1.8 times the middle creature's health.
    candidates =
      case candidates |> Enum.map(& &1.entity.max_health) |> Enum.sort() do
        [] ->
          candidates

        healths ->
          Enum.filter(
            candidates,
            &(&1.entity.max_health <= 1.8 * Enum.at(healths, div(length(healths), 2)))
          )
      end

    candidates =
      if v2?(s),
        do: pull_order(s, all, candidates),
        else: Enum.sort_by(candidates, &Knowledge.distance(&1.entity.position, s.position))

    case candidates do
      [] ->
        {s, _} = Clock.within(:combat, fn -> pump(s, 3_000) end)
        s

      [c | _] ->
        s = fight(s, c)
        s |> vacuum() |> equip_upgrades() |> manage_bags() |> maybe_repair()
    end
  end

  # Not dead, health back before the next fight.
  defp recover(s), do: Clock.within(:recover, fn -> recover_untimed(s) end)

  defp recover_untimed(s) do
    case me(s) do
      %{health: h, max_health: m} when m > 0 and h < m * 0.5 ->
        {s, _} = pump(s, 3_000)
        if now_ms() < s.deadline_ms, do: recover_wait(s, 8), else: s

      _ ->
        s
    end
  end

  defp recover_wait(s, 0), do: s

  defp recover_wait(s, n) do
    case me(s) do
      %{health: h, max_health: m} when m > 0 and h < m * 0.8 ->
        {s, _} = pump(s, 2_000)
        recover_wait(s, n - 1)

      _ ->
        s
    end
  end

  # -- quests: what to do ---------------------------------------------------------------------

  defp active(log), do: QuestLog.active(log)

  defp turn_in_candidate(s, log) do
    log
    |> active()
    |> Enum.filter(&(&1.state == @achieved and not MapSet.member?(s.given_up, {:turn_in, &1.id})))
    |> Enum.sort_by(& &1.id)
    |> List.first()
  end

  defp work_candidate(s, log) do
    log
    |> active()
    |> Enum.filter(&(&1.state == @accepted and not MapSet.member?(s.given_up, &1.id)))
    # A Support Training quest whose room portal is above the character's level
    # (the Combat Training Room teleporters are minLevel 6) waits: attempting it
    # would only collect wrong-level refusals and give the quest up for good.
    |> Enum.reject(&portal_too_high?(s, &1.id))
    # A quest whose only open objectives have quiet plans (CompleteQuest
    # umbrellas such as Lightreach Mission 6603, The Protectors of Celestion
    # 8860: their sub-quests do the work) is not workable: work_on would do
    # nothing for it, and as the lowest-level accepted quest it would be
    # picked again every step, wedging the run (bez-cb5: both 4h warriors
    # idled from ~2400 s to the budget on exactly this loop). It is skipped
    # here, not given up: it completes when its sub-quests do.
    |> Enum.reject(&quiet_only?(s, &1))
    # Among the quests of one level (independent of each other), the one with the nearest pending
    # objective first; the lower level still goes first.
    |> Enum.sort_by(fn q -> {quest_level_of(q.id), quest_distance(s, q), q.id} end)
    |> List.first()
  end

  # The distance to the nearest open objective of the quest in this world (nil when none is nearby).
  defp quest_distance(s, quest) do
    info = Knowledge.info(quest.id)

    info.objectives
    |> Enum.with_index()
    |> Enum.reject(fn {o, i} ->
      done?(o, Enum.at(quest.objectives, i, 0)) or optional?(o) or
        MapSet.member?(s.given_up, {quest.id, i})
    end)
    |> Enum.map(fn {o, _i} -> objective_distance(s, o) end)
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> nil
      distances -> Enum.min(distances)
    end
  end

  # Whether every objective the quest still needs has a quiet plan (see
  # attempt/5): nothing to work on, by design.
  defp quiet_only?(s, quest) do
    info = Knowledge.info(quest.id)
    log = quest_log(s)

    info.objectives
    |> Enum.with_index()
    |> Enum.reject(fn {o, i} ->
      done?(o, Enum.at(quest.objectives, i, 0)) or optional?(o) or
        MapSet.member?(s.given_up, {quest.id, i})
    end)
    |> Enum.all?(fn {o, i} ->
      quiet_plan?(o) or waits_on_predecessor?(s, info, quest.objectives, i, log)
    end)
  end

  # An objective that waits on a sub-quest (a CompleteQuest objective of an earlier index) which is accepted.
  defp waits_on_predecessor?(s, info, progress, index, log) do
    case Knowledge.waits_on(info, progress, index) do
      {_wait_index, waited} -> waiting_on_predecessor?(s, waited, quest_state(log, waited.data))
      nil -> false
    end
  end

  # Whether the sequential objective behind `waited` must wait: `waited` is a CompleteQuest whose quest is not
  # yet Completed, and that quest is either accepted, or not taken yet but one the drill plays (its `only`
  # list). A sub-quest that is neither is not waited for, so its objective is attempted as before.
  # The objective is not attempted until the sub-quest is done, and then the attempts are all left.
  @doc false
  def waiting_on_predecessor?(s, %{type: 24, data: quest_id}, state)
      when is_integer(quest_id) and quest_id > 0 do
    state != @completed and
      (state == @accepted or (state == nil and quest_id in (Map.get(s.config, :only_quests) || [])))
  end

  def waiting_on_predecessor?(_s, _waited, _state), do: false

  defp portal_too_high?(s, quest_id) do
    case Knowledge.support_room(quest_id) do
      nil ->
        false

      zone_id ->
        portal = Map.get(@training_teleporters, zone_id)

        with {:ok, %{instancePortalId: id}} when id != nil <-
               BezgelorData.Store.get_creature_full(portal),
             {:ok, %{minLevel: min}} when min != nil and min > 0 <-
               BezgelorData.Store.get_instance_portal(id) do
          current_level(s) < min
        else
          _ -> false
        end
    end
  end

  defp quest_level_of(quest_id) do
    case Knowledge.info(quest_id) do
      nil -> 99
      info -> quest_level(info)
    end
  end

  defp quest_level(info), do: BezgelorWorld.Quest.Info.field(info, :conLevel)

  # The nearest quest this character may take, offered by a creature of this world.
  defp accept_candidate(s, log) do
    ctx = prerequisite_ctx(s)

    Knowledge.quests_offered(s.world)
    # Only givers the character's side can talk to: an enemy's conversation is not offered.
    |> Enum.map(fn {quest_id, givers} ->
      {quest_id, Enum.reject(givers, fn {cid, _pos} -> Knowledge.hostile_to?(cid, s.config.faction) end)}
    end)
    |> Enum.filter(fn {quest_id, givers} ->
      givers != [] and not MapSet.member?(s.given_up, {:accept, quest_id}) and
        quest_state(log, quest_id) in [nil, 5, 6] and
        eligible?(log, quest_id, ctx)
    end)
    |> Enum.map(fn {quest_id, givers} ->
      {cid, pos} = Enum.min_by(givers, fn {_c, p} -> Knowledge.distance(p, s.position) end)
      info = Knowledge.info(quest_id)
      {quest_id, cid, pos, quest_level(info)}
    end)
    |> Enum.sort_by(fn {_q, _c, pos, level} ->
      QuestPick.sort_key(level, Knowledge.distance(pos, s.position), s.level, Map.has_key?(s.config, :start_at))
    end)
    |> List.first()
  end

  defp prerequisite_ctx(s) do
    # The WorldZone the player stands in, as zone_check reports it: an InSubZone (26) condition
    # reads it, and without it the condition is unhandled and fails. So a quest gated on a zone
    # was never offered (9837 is gated on zone 483; its giver stands in 484, inside 483; the
    # 2026-10-27 drill had "0 quests seen").
    zone = Knowledge.area_at(s.world, s.position)

    %{
      level: s.level,
      race: s.config.race,
      class: s.config.class,
      faction: s.config.faction,
      only_quests: Map.get(s.config, :only_quests),
      meets_prerequisite: fn id -> prerequisite_met?(s, id, zone) end
    }
  end

  defp prerequisite_met?(s, id, zone) do
    BezgelorWorld.Spell.Prerequisite.met?(
      id,
      %{
        race: s.config.race,
        class: s.config.class,
        level: s.level,
        quests: quest_log(s),
        public_events: MapSet.to_list(s.joined_events),
        world_zone_id: zone
      }
    )
  rescue
    _ -> true
  end

  # A group quest ("WANTED: Razorhorn [GROUP 2+]") is never taken: a lone player wouldn't, and
  # a lone bot only collects objective_stuck on its elite. The quests passed over are counted
  # (group_quests_skipped), not recorded as blockers.
  defp eligible?(log, quest_id, ctx),
    do: not group_quest?(quest_id) and eligible_alone?(log, quest_id, ctx)

  defp group_quest?(quest_id) do
    case Knowledge.info(quest_id) do
      nil -> false
      info -> BezgelorWorld.Quest.Info.field(info, :groupSize) >= 2
    end
  end

  # Group quests of this world the character could otherwise take, each counted once.
  defp skip_group_quests(s, log) do
    ctx = prerequisite_ctx(s)

    Knowledge.quests_offered(s.world)
    |> Map.keys()
    |> Enum.filter(fn quest_id ->
      not MapSet.member?(s.group_skipped, quest_id) and group_quest?(quest_id) and
        quest_state(log, quest_id) in [nil, 5, 6] and eligible_alone?(log, quest_id, ctx)
    end)
    |> Enum.sort()
    |> Enum.reduce(s, fn quest_id, s ->
      s = %{
        s
        | group_skipped: MapSet.put(s.group_skipped, quest_id),
          report: Report.count(s.report, :group_quests_skipped)
      }

      note(s, "quest #{quest_id} #{inspect(Knowledge.title(quest_id))} is a group quest: skipped")
    end)
  end

  defp eligible_alone?(log, quest_id, ctx) do
    case Knowledge.info(quest_id) do
      nil ->
        false

      info ->
        # Skip contracts, dailies and tradeskill quests (not the levelling chain).
        repeat = BezgelorWorld.Quest.Info.repeat_period(info)
        type = BezgelorWorld.Quest.Info.field(info, :type)

        repeat == 0 and type != 5 and not BezgelorWorld.Quest.Info.contract?(info) and
          (ctx[:only_quests] == nil or quest_id in ctx.only_quests) and
          support_training_feasible?(quest_id, ctx) and
          QuestLog.meets_prerequisites?(log, info, ctx)
    end
  rescue
    _ -> false
  end

  # -- quests: doing --------------------------------------------------------------------------

  defp accept(s, offer), do: Clock.within(:dialog, fn -> accept_untimed(s, offer) end)

  defp accept_untimed(s, {quest_id, giver_cid, giver_pos, level}) do
    title = Knowledge.title(quest_id)
    mark = LogCapture.mark()
    s = %{s | report: Report.quest(s.report, quest_id, :offered, %{title: title, level: level})}
    s = travel(s, s.world, near(giver_pos, s.position, 3.0))

    case find_unit(s, giver_cid, giver_pos, search_range(s, giver_cid, giver_pos)) do
      nil ->
        s
        |> blocker(:no_spawn,
          quest: quest_id,
          quest_title: title,
          detail:
            "quest giver #{giver_cid} (#{Knowledge.creature_name(giver_cid)}) not found live near #{inspect(round_pos(giver_pos))}"
        )
        |> give_up({:accept, quest_id})

      unit ->
        # Room for the items the quest pushes on accept (revision 7).
        s =
          if free_slots(s) < @bag_margin,
            do: s |> equip_bags() |> make_room(@bag_margin - free_slots(s)),
            else: s

        s = move_to(s, near(unit.entity.position, s.position, 3.0), unit.entity.position)
        s = send_msg(s, :client_entity_interact, Wire.interact(unit.entity.guid))
        {s, dialog} = await(s, &match?({:server_dialog_start, _}, &1), 12_000)

        s =
          if dialog,
            do: s,
            else:
              blocker(s, :no_dialog,
                quest: quest_id,
                detail: "no ServerDialogStart from #{giver_cid}"
              )

        s = send_msg(s, :client_quest_accept, Wire.quest_accept(quest_id))

        case await(s, &quest_state?(&1, quest_id, [@accepted, @achieved]), 15_000) do
          {s, {_, _}} ->
            s = %{
              s
              | report: Report.quest(s.report, quest_id, :accepted),
                last_progress_ms: now_ms()
            }

            maybe_auto_complete(s, quest_id, unit)

          {s, nil} ->
            s
            |> blocker(:accept_refused,
              quest: quest_id,
              quest_title: title,
              detail:
                "no ServerQuestStateChange Accepted from #{Knowledge.creature_name(giver_cid)} (#{giver_cid})",
              logs: LogCapture.problems(mark)
            )
            |> give_up({:accept, quest_id})
        end
    end
  end

  # Quests without objectives are achieved at once: hand them in while there.
  defp maybe_auto_complete(s, _quest_id, _unit), do: s

  defp turn_in(s, quest), do: Clock.within(:dialog, fn -> turn_in_untimed(s, quest) end)

  defp turn_in_untimed(s, %{id: quest_id}) do
    title = Knowledge.title(quest_id)
    mark = LogCapture.mark()

    case receiver_location(s, quest_id) do
      :communicator ->
        complete(s, quest_id, title, true, mark)

      {:world, world} ->
        # Handed in where the story goes on: when the bot gets there.
        note(s, "#{quest_id} #{inspect(title)} is turned in in world #{world}")
        |> give_up({:turn_in, quest_id})
        |> Map.update!(:deferred, &Map.put(&1, quest_id, world))

      :none ->
        others = BezgelorWorld.Quest.Relations.receivers(quest_id)

        blocker(s, :no_receiver,
          quest: quest_id,
          quest_title: title,
          detail:
            "receivers #{inspect(others)} (#{Enum.map_join(others, ", ", &inspect(Knowledge.creature_name(&1)))}) have no spawn in any world played (#{inspect(s.config.worlds)}) and the quest can't be turned in by communicator"
        )
        |> give_up({:turn_in, quest_id})

      {:here, cid, pos} ->
        s = travel(s, s.world, near(pos, s.position, 3.0))

        case find_unit(s, cid, pos, search_range(s, cid, pos)) do
          nil ->
            blocker(s, :no_spawn,
              quest: quest_id,
              quest_title: title,
              detail:
                "receiver #{cid} (#{Knowledge.creature_name(cid)}) not found live near #{inspect(round_pos(pos))}"
            )
            |> give_up({:turn_in, quest_id})

          unit ->
            s = move_to(s, near(unit.entity.position, s.position, 3.0), unit.entity.position)
            s = send_msg(s, :client_entity_interact, Wire.interact(unit.entity.guid))
            {s, _} = await(s, &match?({:server_dialog_start, _}, &1), 10_000)
            complete(s, quest_id, title, false, mark)
        end
    end
  end

  # Where a quest is handed in: a receiver spawned in this world, else in
  # another world played, else by communicator (Quest2 flag 0x08).
  defp receiver_location(s, quest_id) do
    here = Knowledge.receivers_in(s.world, quest_id)
    info = Knowledge.info(quest_id)
    communicator? = info != nil and BezgelorWorld.Quest.Info.communicator_received?(info)

    cond do
      here != [] ->
        {cid, pos} = Enum.min_by(here, fn {_c, p} -> Knowledge.distance(p, s.position) end)
        {:here, cid, pos}

      communicator? ->
        :communicator

      (world = Enum.find(s.config.worlds, &(Knowledge.receivers_in(&1, quest_id) != []))) != nil ->
        {:world, world}

      true ->
        :none
    end
  end

  defp complete(s, quest_id, title, communicator, mark) do
    reward = choose_reward(s, quest_id)
    {s, room} = room_for_rewards(s, quest_id, reward)
    s = send_msg(s, :client_quest_complete, Wire.quest_complete(quest_id, reward, communicator))

    case await(s, &(quest_state?(&1, quest_id, [@completed]) or inventory_full?(&1)), 15_000) do
      {s, {:server_generic_error, _}} ->
        if MapSet.member?(s.retried_turn_ins, quest_id) do
          blocker(s, :turn_in_refused,
            quest: quest_id,
            quest_title: title,
            detail:
              "ServerGenericError ItemInventoryFull again after making room: the rewards take #{room.needed} slots, #{room.free} free; bags: #{bag_dump(s)}",
            logs: LogCapture.problems(mark)
          )
          |> give_up({:turn_in, quest_id})
        else
          # Revision 7: a refused turn-in is retried once after giving up items in the order of
          # `Bags.candidates/3` (the blocker note carries the bag list for the first refusal).
          s = %{s | retried_turn_ins: MapSet.put(s.retried_turn_ins, quest_id)}
          note(s, "turn-in #{quest_id} refused (full): making room; bags: #{bag_dump(s)}")

          s =
            s
            |> equip_bags()
            |> make_room(max(room.needed + 2 - free_slots(s), 1))

          complete(s, quest_id, title, communicator, mark)
        end

      {s, {_, _}} ->
        s = %{
          s
          | report: Report.quest(s.report, quest_id, :completed, %{title: title}),
            last_progress_ms: now_ms(),
            used_units: Map.reject(s.used_units, fn {{q, _o}, _} -> q == quest_id end)
        }

        s = %{
          s
          | report: Report.count(s.report, :quests_completed),
            turn_ins_since_path: s.turn_ins_since_path + 1
        }

        s |> vacuum() |> equip_upgrades() |> manage_bags()

      {s, nil} ->
        blocker(s, :turn_in_refused,
          quest: quest_id,
          quest_title: title,
          detail: "no ServerQuestStateChange Completed",
          logs: LogCapture.problems(mark)
        )
        |> give_up({:turn_in, quest_id})
    end
  end

  # The best reward the class can use when the quest offers a choice: the highest vendor value
  # of its items, the lower id breaking a tie; the best reward of all when none is usable
  # (revision 7: a player picks the best, not the lowest id).
  defp choose_reward(s, quest_id) do
    case Knowledge.info(quest_id) do
      nil ->
        0

      info ->
        choices =
          info.rewards
          |> Map.values()
          |> Enum.filter(&(Map.get(&1, :flags, 0) != 0))

        best = fn rewards ->
          rewards
          |> Enum.sort_by(fn r ->
            worth =
              if Map.get(r, :quest2RewardTypeId) == 1,
                do: Bags.reward_value(r.objectId, Map.get(r, :objectAmount, 1) || 1),
                else: 0

            {-worth, r.id}
          end)
          |> List.first()
        end

        usable = Enum.filter(choices, &(Map.get(&1, :quest2RewardTypeId) == 1 and usable_item?(s, &1.objectId)))

        case best.(usable) || best.(choices) do
          nil -> 0
          r -> r.id
        end
    end
  end

  defp quest_state?({:server_quest_state_change, data}, quest_id, states) do
    {q, state} = Wire.quest_state(data)
    q == quest_id and state in states
  end

  defp quest_state?(_, _, _), do: false

  defp inventory_full?({:server_generic_error, <<code, _::binary>>}),
    do: code == BezgelorProtocol.Packets.World.ServerGenericError.item_inventory_full()

  defp inventory_full?(_), do: false

  # Before a turn-in: room for its item rewards (the fixed ones and the chosen one) plus one, as a
  # careful player makes before talking to the receiver: the server refuses a turn-in the bags
  # can't hold (ServerGenericError ItemInventoryFull). Bags first, then `make_room/2`.
  defp room_for_rewards(s, quest_id, reward) do
    needed = Bags.reward_slots(Knowledge.info(quest_id), reward)

    if needed == 0 do
      {s, %{needed: 0, free: free_slots(s)}}
    else
      free = free_slots(s)

      if free >= needed + 1 do
        {s, %{needed: needed, free: free}}
      else
        s = s |> equip_bags() |> make_room(needed + 1 - free_slots(s))
        s = %{s | report: Report.count(s.report, :turn_in_room_made)}
        {s, %{needed: needed, free: free_slots(s)}}
      end
    end
  end

  # What is in the bags, for a refused turn-in's blocker: `item x quantity / Item2Family /
  # quality / P when `Bags.protected?/2` keeps it, - when it may go`.
  defp bag_dump(s) do
    items = safe(fn -> BezgelorDb.Inventory.get_items(s.character_id) end) || []
    active = s |> quest_log() |> QuestLog.active()
    needed = active |> Enum.map(&Knowledge.info(&1.id)) |> Bags.needed_items()
    active_ids = MapSet.new(active, & &1.id)

    for i <- items, i.container_type == :bag do
      {family, quality} =
        case BezgelorData.Store.get(:items, i.item_id) do
          {:ok, d} -> {d.family_id, d.quality_id}
          _ -> {nil, nil}
        end

      keep = if Bags.protected?(i.item_id, needed, active_ids), do: "P", else: "-"
      "#{i.item_id}x#{i.quantity}/f#{family}/q#{quality}/#{keep}"
    end
    |> Enum.join(" ")
  end

  defp report_quest(s, quest_id, event),
    do: %{s | report: Report.quest(s.report, quest_id, event)}

  # Work on the first objective of the quest that isn't done (in order: the
  # sequential ones gate the rest).
  defp work_on(s, quest, log) do
    info = Knowledge.info(quest.id)
    title = Knowledge.title(quest.id)

    open =
      info.objectives
      |> Enum.with_index()
      |> Enum.reject(fn {o, i} -> done?(o, Enum.at(quest.objectives, i, 0)) end)
      |> Enum.reject(fn {o, i} -> MapSet.member?(s.given_up, {quest.id, i}) or optional?(o) end)
      |> nearest_first(s, info, quest)

    case open do
      [] ->
        # Only optional or given-up objectives left and still not achieved.
        stuck =
          for {o, i} <- Enum.with_index(info.objectives),
              not done?(o, Enum.at(quest.objectives, i, 0)),
              do: {o, i}

        # Plans the bot deliberately does nothing for (see attempt/5) complete on
        # their own; a quest left with only those needs no blocker, it will be
        # achieved once they do. (work_candidate skips such quests now, so this
        # branch is a backstop: reaching it means work_on did nothing and must
        # not be called for the same quest again in a tight loop - bez-cb5.)
        quiet? = fn {o, _i} ->
          plan = Knowledge.plan(o)
          elem(plan, 0) in [:quest, :reputation, :follows_previous]
        end

        if Enum.all?(stuck, quiet?) do
          note(
            s,
            "quest #{quest.id} #{inspect(title)} waits on its sub-quests; working on something else"
          )
        else
          s
          |> blocker(:quest_not_achieved,
            quest: quest.id,
            quest_title: title,
            detail:
              "objectives left: #{Enum.map_join(stuck, ", ", fn {o, i} -> "##{i} #{o.id} (type #{o.type})" end)}"
          )
          |> give_up(quest.id)
        end

      [{objective, index} | _] ->
        _ = log

        case Knowledge.waits_on(info, quest.objectives, index) do
          # A sequential objective behind one the bot gave up on (its blocker says why) can't
          # move, and its quest ability never reaches the tracker: the quest is given up here,
          # not reported as an ability never granted (Unnatural Selection 6918: "Feed Chick
          # Veggie Mash" waits on "Collect Spotted Splorg", stuck at 7/10; bez-wts). One behind
          # a quiet step (a sub-quest, a standing: it completes on its own) is tried as before.
          {wait_index, waited} ->
            cond do
              # A CompleteQuest the sub-quest of which is accepted: the objective is not attempted until
              # that quest is done (the attempts of a talk behind it were burned in drill 20261105T221050).
              waiting_on_predecessor?(s, waited, quest_state(log, waited.data)) ->
                note(s, "quest #{quest.id} #{inspect(title)}: objective ##{index} #{objective.id} waits on quest #{waited.data}; not attempted yet")

              quiet_plan?(waited) ->
                attempt(s, quest, info, title, objective, index)

              true ->
                leave_waiting(s, quest, title, objective, index, wait_index, waited)
            end

          nil ->
            attempt(s, quest, info, title, objective, index)
        end
    end
  end

  # The open objectives in the order the bot works them: the leading run of objectives that wait on
  # no earlier one (sequential ones behind an open objective are never in it, so sequencing holds),
  # nearest first by the spawns or markers each objective leads to in this world (objectives with
  # none keep their list order after those). The rest keep the list order.
  @doc false
  def nearest_first(open, s, info, quest) do
    order_nearest(
      open,
      fn {_o, i} -> Knowledge.waits_on(info, quest.objectives, i) != nil end,
      fn {o, _i} -> objective_distance(s, o) end
    )
  end

  @doc false
  # The pure part of `nearest_first/4`: `open` is `[{objective, index}]` in list order, `waits?` tells
  # whether an entry waits on an earlier one, `distance` gives its distance (nil when unknown).
  def order_nearest(open, waits?, distance) do
    {run, rest} = Enum.split_while(open, &(not waits?.(&1)))

    ranked =
      run
      |> Enum.map(fn {_o, i} = item -> {{distance.(item), i}, item} end)
      |> Enum.sort_by(fn {key, _} -> key end)
      |> Enum.map(fn {_, item} -> item end)

    ranked ++ rest
  end

  # The distance from the bot to the nearest point its objective leads to in its world (a spawn of
  # the creatures it needs, a marker of its location), or nil when there is none in this world.
  defp objective_distance(s, objective) do
    points =
      case Knowledge.plan(objective) do
        {:location, places} ->
          for {world, p} <- places, world == s.world, do: p

        {:holdout, %{world: world, position: p}} ->
          if world == s.world, do: [p], else: []

        {:ride, vehicle} ->
          for {_cid, sp} <- Knowledge.spawns_of(s.world, [vehicle]), do: sp.position

        {kind, ids} when kind in [:kill, :activate, :talk] and is_list(ids) ->
          for {_cid, sp} <- Knowledge.spawns_of(s.world, ids), do: sp.position

        {:use_item, _item, ids} ->
          for {_cid, sp} <- Knowledge.spawns_of(s.world, ids), do: sp.position

        {:spell, _spell, ids} ->
          for {_cid, sp} <- Knowledge.spawns_of(s.world, ids), do: sp.position

        _ ->
          []
      end

    case points do
      [] -> nil
      _ -> points |> Enum.map(&Knowledge.distance(s.position, &1)) |> Enum.min()
    end
  end

  defp quiet_plan?(objective),
    do: elem(Knowledge.plan(objective), 0) in [:quest, :reputation, :follows_previous]

  defp leave_waiting(s, quest, title, objective, index, wait_index, waited) do
    s
    |> note(
      "quest #{quest.id} #{inspect(title)}: objective ##{index} #{objective.id} waits on ##{wait_index} #{waited.id}, given up; leaving the quest"
    )
    |> give_up(quest.id)
  end

  defp optional?(o), do: Bitwise.band(o.flags, 0x20) != 0
  defp done?(o, progress), do: progress >= BezgelorWorld.Quest.Info.max_progress(o)

  # Try an objective once more; after three attempts without progress, give up on it.
  # Plans the bot deliberately does nothing for (a CompleteQuest umbrella objective
  # completes when its sub-quest does; reputation follows its own standing; a
  # follows-previous step with the step before it) need no attempts: the objective
  # is given up quietly, so the quest's other objectives and quests keep moving.
  # The 2026-10-14 runs showed the noise without this: three no-op tries recorded
  # objective_stuck even while the quest completed.
  defp attempt(s, quest, _info, title, objective, index) do
    case Knowledge.plan(objective) do
      plan when elem(plan, 0) in [:quest, :reputation, :follows_previous] ->
        give_up(s, {quest.id, index})

      plan ->
        attempt_with_plan(s, quest, title, objective, index, plan)
    end
  end

  # The attempts of an objective that the bot is down for do not try it: a dead bot's presses go nowhere
  # (use_loop returns at once), so three such attempts gave "Fiery Distraction" 3886 (objective 5052,
  # 2/3) up in 0 s while the bot lay dead (levelling drill of 2026-10-27, the third attempt "0 s last").
  # A bot down at the start wakes first; an attempt the death cut short is not counted, for the first
  # `@down_attempts` of them: an objective that keeps killing the bot is given up as before.
  @down_attempts 3

  @doc false
  # Whether a failed attempt is one the bot's death cut short (`down?`) and is not a try: `down_count`
  # is how many such attempts this objective has had already.
  def down_attempt?(down?, down_count), do: down? and down_count < @down_attempts

  defp attempt_with_plan(s, quest, title, objective, index, plan) do
    s = if dead?(s), do: await_alive(s), else: s
    key = {quest.id, index}
    down_key = {key, :down}
    before = progress_of(s, quest.id, index)
    mark = LogCapture.mark()
    started = now_ms()
    deaths = s.deaths
    s = do_objective(s, quest, objective, index, plan)
    after_progress = progress_of(s, quest.id, index)
    if after_progress <= before, do: Clock.stuck(now_ms() - started)
    s = %{s | report: Report.count(s.report, :objective_attempts)}
    down? = dead?(s) or s.deaths > deaths

    cond do
      after_progress > before or quest_state(quest_log(s), quest.id) != @accepted ->
        %{
          s
          | attempts: s.attempts |> Map.delete(key) |> Map.delete(down_key),
            last_progress_ms: now_ms()
        }

      down_attempt?(down?, Map.get(s.attempts, down_key, 0)) ->
        %{s | attempts: Map.update(s.attempts, down_key, 1, &(&1 + 1))}

      true ->
        count_failed_attempt(s, quest, title, objective, plan, key, after_progress, started, mark)
    end
  end

  defp count_failed_attempt(s, quest, title, objective, plan, key, after_progress, started, mark) do
    n = Map.get(s.attempts, key, 0) + 1
    s = %{s | attempts: Map.put(s.attempts, key, n)}

    if n >= 3 or match?({:unsupported, _}, plan) do
      detail =
        "#{describe_plan(plan)}; objective text: #{Knowledge.objective_text(objective.id) |> inspect()}; progress #{after_progress}/#{BezgelorWorld.Quest.Info.max_progress(objective)} after #{n} attempts (#{div(now_ms() - started, 1000)} s last)"

      kind =
        if match?({:unsupported, _}, plan), do: :unsupported_objective, else: :objective_stuck

      s
      |> blocker(kind,
        quest: quest.id,
        quest_title: title,
        objective: objective.id,
        objective_type: objective.type,
        detail: detail,
        logs: LogCapture.problems(mark)
      )
      |> give_up(key)
      |> then(fn s ->
        if Bitwise.band(objective.flags, 0x02) != 0, do: give_up(s, quest.id), else: s
      end)
    else
      s
    end
  end

  defp progress_of(s, quest_id, index) do
    case Map.get(quest_log(s).quests, quest_id) do
      nil -> 0
      %{state: state} when state in [@achieved, @completed] -> 1_000_000
      q -> Enum.at(q.objectives, index, 0)
    end
  end

  defp describe_plan({kind, list}) when is_list(list),
    do: "#{kind} #{inspect(Enum.take(list, 8))}"

  defp describe_plan({:colour_game, game}), do: "colour game at panel #{game.panel}"

  defp describe_plan({:escort, route}),
    do: "#{route.kind} #{route.creature_id} over #{length(route.points)} points (#{route.provenance})"

  defp describe_plan(plan), do: inspect(plan)

  # -- objectives ---------------------------------------------------------------------------

  defp ride_on(s, quest, index, max, until) do
    if progress_of(s, quest.id, index) >= max or now_ms() > until do
      s
    else
      {s, _} = pump(s, 1_000)
      ride_on(s, quest, index, max, until)
    end
  end

  defp hold(s, quest, index, holdout, max, until) do
    if progress_of(s, quest.id, index) >= max or now_ms() > until do
      s
    else
      s =
        case nearest_live(s, Knowledge.attackers(holdout), 100.0) do
          nil -> s |> pump(1_000) |> elem(0)
          target -> fight(s, target)
        end

      hold(s, quest, index, holdout, max, until)
    end
  end

  # The unit that starts a holdout counts for no step: go to it and use it once.
  defp start_holdout(s, holdout, creature) do
    s = travel(s, holdout.world, holdout.position)

    case nearest_live(s, [creature], 60.0) do
      nil -> s
      unit -> s |> move_to(near(unit.entity.position, s.position, 3.0), unit.entity.position) |> use_unit(unit, :activate)
    end
  end

  defp play(s, quest, index, max, game, until) do
    if progress_of(s, quest.id, index) >= max or now_ms() > until do
      s
    else
      nodes = for c <- creatures_near(s, s.position, 30.0), c.spawn_def[:only_for] == s.guid, do: c.entity

      button =
        Enum.find_index(game.lanes, fn lane ->
          Enum.any?(nodes, &(&1.creature_id == lane.node and abs(elem(&1.position, 1) - lane.reticule) < 0.5))
        end)

      s = if button, do: send_msg(s, :client_game_command, Wire.bar_button(1, 0, button, s.guid)), else: s
      {s, _} = pump(s, 250)
      play(s, quest, index, max, game, until)
    end
  end

  defp escort_follow(s, quest, index, route, max, until) do
    if progress_of(s, quest.id, index) >= max or now_ms() > until do
      s
    else
      # (an ambush of its scene holds the unit up until it is beaten)
      foe = nearest_live(s, BezgelorWorld.Escorts.ambushers(route), 40.0)
      s = if foe, do: fight(s, foe), else: s

      copy =
        s
        |> creatures_near(s.position, 150.0)
        |> Enum.filter(&(&1.entity.creature_id in BezgelorWorld.Escorts.creatures(route)))
        |> Enum.max_by(& &1.entity.guid, fn -> nil end)

      s = if copy && route.kind == :escort, do: move_to(s, near(copy.entity.position, s.position, 3.0), copy.entity.position), else: s
      {s, _} = pump(s, 1_000)
      escort_follow(s, quest, index, route, max, until)
    end
  end

  # Sylvan Test of Spirit: both steps on the tracker are done by the last of three hidden digs.
  defp do_objective(s, %{id: 7023} = quest, _objective, _index, _plan), do: dig_for_the_totem(s, quest)

  defp do_objective(s, quest, objective, index, {:kill, ids}),
    do: kill_for(s, quest, objective, index, ids)

  # Units that count only in the order the objective's text gives (ObjectiveRules.activation_order/1,
  # Bug Zapper 6891): `ids` is that order (Knowledge.plan/1); each is used once, in turn.
  defp do_objective(s, quest, objective, index, {:activate, ids}) do
    if ObjectiveRules.activation_order(objective) == ids,
      do: use_in_order(s, quest, objective, index, ids),
      else: use_for(s, quest, objective, index, ids, :activate)
  end

  # The units have no activation of their own: use the quest's item on each of them
  # (Knowledge.plan's {:use_item, item_id, ids}, the item a quest-gated objective gets
  # on accept, see Store.quest_activation_items/1).
  defp do_objective(s, quest, objective, index, {:use_item, item_id, ids}),
    do: use_for(s, quest, objective, index, ids, {:item, item_id})

  defp do_objective(s, quest, objective, index, {:talk, ids}),
    do: use_for(s, quest, objective, index, ids, :talk)

  # VirtualCollect whose group holds both objects to use and creatures to
  # fight (Knowledge.plan's {:mixed, use, fight}, the sweep's shape): the
  # usable ones are activated, the rest fought, until the objective is full.
  # A use counts at once or, as a kill, when the loot it left is taken (a
  # kill for a hidden step: at once too), so either order works.
  defp do_objective(s, quest, objective, index, {:mixed, use, fight}) do
    s = if use == [], do: s, else: use_for(s, quest, objective, index, use, :activate)

    if fight != [] and
         progress_of(s, quest.id, index) < BezgelorWorld.Quest.Info.max_progress(objective) do
      kill_for(s, quest, objective, index, fight)
    else
      s
    end
  end

  # A holdout (Knowledge.plan's {:holdout, holdout}): use the unit that starts it (its own step may be an
  # optional one, which the bot passes over), then stand at its place and fight each wave as it comes.
  defp do_objective(s, quest, objective, index, {:holdout, holdout}) do
    s =
      case Knowledge.holdout_start(holdout) do
        {:unit, creature} -> start_holdout(s, holdout, creature)
        {o, i} -> if progress_of(s, quest.id, i) > 0, do: s, else: do_objective(s, quest, o, i, Knowledge.plan(o))
        nil -> s
      end

    max = BezgelorWorld.Quest.Info.max_progress(objective)
    s |> travel(holdout.world, holdout.position) |> hold(quest, index, holdout, max, now_ms() + Knowledge.holdout_budget(holdout))
  end

  # An escort or a watch (Knowledge.plan's {:escort, route}, BezgelorWorld.Escorts): the server
  # walks a copy of its unit for this player once they stand at the route's start (a watch: near
  # its end). Go there, then keep beside the copy (the newest unit of the route's creature: it was
  # spawned after the world's own) until it arrives and the objective is done, or the route's time
  # and a minute have passed.
  defp do_objective(s, quest, objective, index, {:escort, route}) do
    start = if route.kind == :watch, do: List.last(route.points), else: hd(route.points)
    s = travel(s, route.world_id, start)
    s = if route.starts_on_use, do: start_holdout(s, %{world: route.world_id, position: start}, route.creature_id), else: s
    lengths = route.points |> Enum.chunk_every(2, 1, :discard) |> Enum.map(fn [a, b] -> Knowledge.distance(a, b) end)
    budget = round(Enum.sum(lengths) / BezgelorWorld.Escorts.speed(route) * 1000) + 60_000
    # (30 s for each kind of attacker of its ambushes)
    budget = budget + 30_000 * length(BezgelorWorld.Escorts.ambushers(route))
    max = BezgelorWorld.Quest.Info.max_progress(objective)
    escort_follow(s, quest, index, route, max, now_ms() + budget)
  end

  # A colour game (Knowledge.plan's {:colour_game, game}, BezgelorWorld.Scripts.DataMining): use the panel, then press
  # the button of each node of the bot's own as it passes its reticule, until the step is done or a session's time is over.
  defp do_objective(s, quest, objective, index, {:colour_game, game}) do
    with [{world, at} | _] <- Knowledge.locations(objective),
         s = travel(s, world, at),
         %{} = panel <- nearest_live(s, [game.panel], 30.0) do
      at = panel.entity.position
      s = s |> move_to(near(at, s.position, 2.0), at) |> use_unit(panel, :activate)
      play(s, quest, index, BezgelorWorld.Quest.Info.max_progress(objective), game, now_ms() + game.time_ms)
    else
      _ -> s
    end
  end

  # A ride (Knowledge.plan's {:ride, vehicle}, BezgelorWorld.Escorts): board the quest vehicle
  # (ClientVehicleBoard) and stay on; the server flies its route, sets the rider down at its end
  # and the objective is done there. Then the bot is where the server put it.
  defp do_objective(s, quest, objective, index, {:ride, vehicle}) do
    with {:ok, %{world_id: world, at: [x, y, z]}} <- BezgelorData.Store.get_vehicle_route(vehicle),
         s = travel(s, world, {x, y, z}),
         %{entity: %{guid: unit, position: at}} <-
           s |> creatures_near({x, y, z}, 40.0) |> Enum.find(&(&1.entity.creature_id == vehicle)) do
      s = s |> move_to(near(at, s.position, 2.0), at) |> send_msg(:client_vehicle_board, Wire.vehicle_board(unit))
      max = BezgelorWorld.Quest.Info.max_progress(objective)
      s = ride_on(s, quest, index, max, now_ms() + 420_000)

      case me(s) do
        %{position: position} -> %{s | position: position}
        _ -> s
      end
    else
      _ -> s
    end
  end

  defp do_objective(s, _quest, _objective, _index, {:location, places}) do
    Enum.reduce(places, s, fn {world, pos}, s ->
      s = travel(s, world, pos)
      {s, _} = pump(s, 600)
      s
    end)
  end

  # VirtualCollect from a vendor: open the shop (ClientEntityInteract, Vendor 0x31) and buy one.
  defp do_objective(s, quest, _objective, _index, {:buy, buys}) do
    Enum.find_value(buys, s, fn {cid, vendor_index, item_id} ->
      case Knowledge.spawns_of(s.world, [cid]) do
        [{_, spawn} | _] ->
          s = travel(s, s.world, near(spawn.position, s.position, 3.0))

          case find_unit(s, cid, spawn.position, search_range(s, cid, spawn.position)) do
            nil ->
              nil

            unit ->
              s = send_msg(s, :client_entity_interact, Wire.interact(unit.entity.guid, 0x31))
              {s, _} = await(s, &match?({:server_vendor_items_updated, _}, &1), 3_000)
              s = send_msg(s, :client_vendor_purchase, Wire.vendor_purchase(vendor_index, 1))
              {s, _} = pump(s, 1_200)

              s =
                note(
                  s,
                  "bought item #{item_id} from #{inspect(Knowledge.creature_name(cid))} for quest #{quest.id}"
                )

              %{s | report: Report.count(s.report, :purchases)}
          end

        [] ->
          nil
      end
    end)
  end

  # Support Training: the Combat Training Room's teleporter (an InstancePortal object).
  defp do_objective(s, quest, _objective, _index, {:training_room, zone_id}),
    do: enter_training_room(s, quest, zone_id)

  # Support Training inside the room: engage the taunt dummies and heal the healing ones; no F
  # press (revision 7).
  defp do_objective(s, quest, objective, index, {:support, _room, ids}) do
    budget = now_ms() + objective_budget(s)
    needed = BezgelorWorld.Quest.Info.max_progress(objective)
    support_loop(s, quest, objective, index, ids, needed, budget)
  end

  # EnterZone: walk to a place inside the zone and report the zone the client would, the innermost one there.
  defp do_objective(s, quest, objective, index, {:zone, zone_id}) do
    case zone_place(s, quest, objective, index, zone_id) do
      nil ->
        blocker(s, :no_place,
          quest: quest.id,
          detail: "no marker, exit or spawn in WorldZone #{zone_id} of world #{s.world}"
        )

      {pos, reported} ->
        s = travel(s, s.world, pos)
        s = send_msg(s, :client_zone_change, Wire.zone_change(s.world_zone || 0, reported))
        {s, _} = pump(s, 800)
        %{s | world_zone: reported}

      # The zone lies in another world of the run (Southern Wilderrun 1405 of world 22, drill
      # 20261106T025739-a6ba1af1: the objective's marker in Thayd is at the spaceport, and the zone is
      # reached by the ship; the bot's cross-world travel stands in for it, as for any other world).
      {:elsewhere, world, pos, reported} ->
        s = travel(s, world, pos)
        s = send_msg(s, :client_zone_change, Wire.zone_change(s.world_zone || 0, reported))
        {s, _} = pump(s, 800)
        %{s | world_zone: reported}
    end
  end

  # SpellSuccess: the quest ability key (ClientCastObjectiveAbility) when the
  # server put the spell on the tracker for this objective; a class ability of
  # the action set otherwise (the Spell4 may be one of the player's own).
  defp do_objective(s, quest, objective, index, {:spell, spell4_id, ids}) do
    # The tracker keys a quest ability by the spell the player actually casts
    # (`BezgelorWorld.Quest.Abilities.tracked_spell/1`: the Proxy parent when the objective's
    # spell is the child's), so the check and the cast use that, not the raw Spell4 (revision 7:
    # 6667, 6975, 6904).
    tracked = BezgelorWorld.Quest.Abilities.tracked_spell(spell4_id)
    base = spell_base(tracked)
    # (Bug Sweep's device is on the quest's own line)
    key = Enum.find([{tracked, quest.id}], {tracked, objective.id}, &MapSet.member?(s.quest_spells, &1))

    # The quest log is read from the store, the tracker from packets: a step the server credited
    # after the last pump (a ClientSideInteraction cast is credited once the bot's answer, sent
    # while handling that pump's packets, arrives: "Construct the Moodie Fear Fetish" 34608 in
    # Moodoo Voodoo 6667) is already done in the log while the next objective's
    # ServerQuestSpellShortcut, sent in the same burst, is still unread. Read it first (bez-wts).
    s =
      if MapSet.member?(s.quest_spells, key) or Enum.member?(s.abilities, base),
        do: s,
        else: await_quest_ability(s, key, 3_000)

    caster =
      cond do
        MapSet.member?(s.quest_spells, key) -> :quest_ability
        bag_index = Enum.find_index(s.abilities, &(&1 == base)) -> {:ability, bag_index}
        true -> nil
      end

    {_all, spawns} = live_spawns(s, ids)

    cond do
      caster == nil ->
        blocker(s, :spell_not_known,
          quest: quest.id,
          objective: objective.id,
          detail:
            "SpellSuccess needs Spell4 #{spell4_id} (tracked #{tracked}, base #{inspect(base)}): not on the quest tracker, not in the ability list"
        )

      # A zone ability (BezgelorWorld.Quest.ZoneAbilities): the cast is the player's own, at
      # no target; the script takes the nearest unit of the objective in reach (revision 9).
      zone?(s, objective, tracked) ->
        spell_loop(s, quest, objective, index, ids, {caster, tracked, spell4_id}, BezgelorWorld.Quest.Info.max_progress(objective), now_ms() + objective_budget(s), 0)

      # No targets the spawn list knows of (a spell cast on oneself or the ground, or at a
      # creature of another source): one cast at whatever is near.
      spawns == [] ->
        case nearest_live(s, ids, 400.0) do
          nil ->
            cast_objective_spell(s, caster, tracked, 0)

          c ->
            s
            |> approach(c, spell_reach(tracked))
            |> cast_objective_spell(caster, tracked, c.entity.guid)
        end

      # Each target counts once ("Use the Glop Gun on tar pit creatures" 3651: the glopped
      # creature stays alive and nearest, and casting at it again credited nothing): cast at
      # distinct live targets, nearest first, as use_for uses distinct units.
      true ->
        budget = now_ms() + objective_budget(s)
        needed = BezgelorWorld.Quest.Info.max_progress(objective)
        spell_loop(s, quest, objective, index, ids, {caster, tracked, spell4_id}, needed, budget, 0)
    end
  end

  defp do_objective(s, _quest, _objective, _index, {:quest, _quest_id}), do: s

  # Reputation thresholds follow the standing (quests and kills raise it); nothing to do here.
  defp do_objective(s, _quest, _objective, _index, {:reputation, _faction}), do: s

  # Completes with the step before it (a designed stand-in, QuestLog).
  defp do_objective(s, _quest, _objective, _index, {:follows_previous, _data}), do: s

  defp do_objective(s, quest, objective, _index, {:event, data}),
    do:
      blocker(s, :event_objective,
        quest: quest.id,
        objective: objective.id,
        detail: "CompleteEvent #{data}: public event objective"
      )

  # An area objective with no marker of its own ("Enter Exo-Lab 78"): the quest's other marker is where it is
  # ("Go to the Terminite Mound Containing Exo-Lab 78"); the bot goes there and waits a moment.
  defp do_objective(
         s,
         quest,
         _objective,
         _index,
         {:unsupported, "location objective without a map marker"}
       ) do
    case sibling_marker(s, quest) do
      nil ->
        s

      pos ->
        s = travel(s, s.world, pos)
        {s, _} = pump(s, 1_200)
        s
    end
  end

  defp do_objective(s, _quest, _objective, _index, {:unsupported, _}), do: s

  # The quest's form, the vind, has Dig as the second button of its bar (BezgelorWorld.Scripts.SylvanTestOfSpirit.Bar). A bot
  # that lost the form asks Yaenna (33221) for it again, as the quest's first step says.
  @dig_button 1
  @dig_ms 5_600
  defp dig_for_the_totem(s, %{id: id} = quest) do
    [asked | _] = quest_log(s).quests[id].objectives

    s =
      if asked == 0,
        do: use_for(s, quest, hd(Knowledge.info(id).objectives), 0, [33_221], :talk),
        else: s

    Enum.reduce(BezgelorWorld.Scripts.SylvanTestOfSpirit.Bar.digs(), s, fn dig, s ->
      with %{state: 1, objectives: progress} <- quest_log(s).quests[id],
           0 <- Enum.at(progress, dig.index),
           {:ok, spot} <- BezgelorData.Store.get_world_location(dig.location) do
        s = travel(s, spot.worldId, {spot.position0, spot.position1, spot.position2})
        s = send_msg(s, :client_game_command, Wire.bar_button(s.seq, 0, @dig_button, 0))
        {s, _} = pump(%{s | seq: s.seq + 1}, @dig_ms)
        s
      else
        _ -> s
      end
    end)
  end

  # Cast the objective's spell at live targets of `ids` not cast at before (`used_units`), nearest
  # first, until the objective is full, its budget is spent or no unused target is left. `spell` is
  # {caster, the Spell4 cast (`tracked_spell`), the objective's own Spell4}. Something attacking us is
  # fought first (but not a target of the objective: those are cast at). After each cast the bot
  # stands until the spell has run (its cast time and channel: the Fear Fetish of "Moodoo Voodoo" 6667
  # channels 5 s) and reads the progress until it moves or `@spell_credit_ms` pass: a credit can land
  # after the cast ends (Cast of the Guardian 6672: the smash lands about 1.5 s after the 2 s cast,
  # and the bot pressed a fourth Flingatron after the objective was done). Each cast is noted with
  # its target and what the spell hit (`note_spell_cast/7`); a target the cast did not credit is
  # tried again later (`used_entry/4`).
  @spell_credit_ms 2_500

  defp spell_loop(
         s,
         quest,
         objective,
         index,
         ids,
         {caster, spell4_id, raw} = spell,
         needed,
         budget,
         casts
       ) do
    cond do
      progress_of(s, quest.id, index) >= needed or now_ms() > budget or casts >= 25 ->
        s

      # A dead player's casts go nowhere (the step after recovers).
      dead?(s) ->
        s

      true ->
        case usable_target(s, quest, objective, ids, used_units(s, quest, objective)) do
          {:error, s} ->
            s

          {:ok, s, c} ->
            s = clear_attackers(s, ids)
            before = progress_of(s, quest.id, index)
            zone? = zone?(s, objective, spell4_id)
            reach = if zone?, do: BezgelorWorld.Quest.ZoneAbilities.radius(spell4_id), else: spell_reach(spell4_id)
            s = approach(s, c, reach)
            {mark, client_cast_id, started} = {s.pkt_seq, s.seq, now_ms()}
            s = cast_objective_spell(s, caster, spell4_id, if(zone?, do: 0, else: c.entity.guid))
            s = pump_steps(s, started + spell_run_ms([spell4_id, raw]) + 500 - now_ms())
            s = await_credit(s, quest.id, index, before, @spell_credit_ms)
            after_progress = progress_of(s, quest.id, index)
            s = note_spell_cast(s, quest, objective, spell, c, {mark, client_cast_id}, {before, after_progress})
            s = mark_used(s, quest, objective, c, after_progress > before)
            spell_loop(s, quest, objective, index, ids, spell, needed, budget, casts + 1)
        end
    end
  end

  # How long a cast of these spells runs: the longest cast time plus channel among them (at most 10 s).
  defp spell_run_ms(spell4_ids) do
    spell4_ids
    |> Enum.uniq()
    |> Enum.map(fn id ->
      case BezgelorData.Store.get(:spells, id) do
        {:ok, sp} -> (Map.get(sp, :cast_time) || 0) + (Map.get(sp, :channel_max_time) || 0)
        _ -> 0
      end
    end)
    |> Enum.max(fn -> 0 end)
    |> min(10_000)
  end

  # Pump until the objective's progress is above `before` (or the quest left Accepted), at most `ms`.
  defp await_credit(s, quest_id, index, before, ms) do
    deadline = now_ms() + ms

    Stream.repeatedly(fn -> nil end)
    |> Enum.reduce_while(s, fn _, s ->
      if progress_of(s, quest_id, index) > before or now_ms() >= deadline do
        {:halt, s}
      else
        {s, _} = pump(s, 250)
        {:cont, s}
      end
    end)
  end

  # One note per SpellSuccess cast (at most 150 in a run): the objective, the spell, the target unit
  # and its distance, our spells the server started, its refusals and the units those spells hit
  # (ServerSpellGo), with the progress before and after. It shows whether a cast reaches a creature
  # of the objective's target group ("Moodoo Voodoo" 6667, 6624, 6975, 6904 stuck short of their count).
  defp note_spell_cast(s, quest, objective, {caster, spell4_id, raw}, c, {mark, client_cast_id}, {before, after_progress}) do
    if Map.get(s.report.counters, :spell_cast_notes, 0) < 150 do
      packets =
        s.recent
        |> Enum.filter(fn {n, _op, _data} -> n > mark end)
        |> Enum.reverse()
        |> Enum.map(fn {_n, op, data} -> {op, data} end)

      t = cast_trace_of(packets, s.guid, client_cast_id)

      hits =
        Enum.map_join(t.hits, " ", fn guid ->
          case creature(s, guid) do
            %{entity: %{creature_id: cid}} -> "#{guid}/#{cid}"
            _ -> if guid == s.guid, do: "#{guid}/self", else: "#{guid}/?"
          end
        end)

      how = if caster == :quest_ability, do: "quest ability", else: "ability"
      refused = Enum.map(t.refused, &("0x" <> Integer.to_string(&1, 16)))
      distance = round(Knowledge.distance(s.position, c.entity.position))
      s = %{s | report: Report.count(s.report, :spell_cast_notes)}

      note(
        s,
        "spell cast q#{quest.id} o#{objective.id}: #{how} #{spell4_id} (objective spell #{raw}) at #{c.entity.creature_id} guid #{c.entity.guid}, #{distance} m; " <>
          "started #{inspect(t.spells)}, refused #{inspect(refused)}, hits [#{hits}]; progress #{before} -> #{after_progress}"
      )
    else
      s
    end
  end

  @doc false
  # What a cast did, from the packets after it (oldest first): `spells`, the Spell4 ids of our
  # ServerSpellStarts (the cast and the spells it casts, a Proxy's child among them); `hits`, the
  # units in the ServerSpellGo of those casts and of the one the server confirmed for `client_cast_id`
  # (ServerSpellConfirmCast); `refused`, the CastResults for `client_cast_id`. Public for its tests.
  def cast_trace_of(packets, guid, client_cast_id) do
    acc = %{ids: MapSet.new(), spells: [], hits: [], refused: []}
    t = Enum.reduce(packets, acc, fn {op, data}, acc -> trace_step(acc, op, data, guid, client_cast_id) end)

    %{
      spells: Enum.reverse(t.spells),
      hits: t.hits |> Enum.reverse() |> Enum.uniq(),
      refused: Enum.reverse(t.refused)
    }
  end

  defp trace_step(acc, :server_spell_start, data, guid, _client_cast_id) do
    r = BezgelorProtocol.PacketReader.new(data)

    with {:ok, server_id, r} <- BezgelorProtocol.PacketReader.read_uint32(r),
         {:ok, spell, r} <- BezgelorProtocol.PacketReader.read_bits(r, 18),
         {:ok, _root_and_parent, r} <- BezgelorProtocol.PacketReader.read_bits(r, 36),
         {:ok, ^guid, _} <- BezgelorProtocol.PacketReader.read_uint32(r) do
      %{acc | ids: MapSet.put(acc.ids, server_id), spells: [spell | acc.spells]}
    else
      _ -> acc
    end
  end

  defp trace_step(acc, :server_spell_confirm_cast, <<id::little-32, server_id::little-32, _::binary>>, _guid, cast_id)
       when id == cast_id,
       do: %{acc | ids: MapSet.put(acc.ids, server_id)}

  defp trace_step(acc, :server_spell_go, data, _guid, _client_cast_id) do
    {server_id, units} = Wire.spell_go(data)

    if MapSet.member?(acc.ids, server_id),
      do: %{acc | hits: Enum.reverse(units) ++ acc.hits},
      else: acc
  end

  defp trace_step(acc, :server_spell_cast_result, <<id::little-32, _::bits>> = data, _guid, cast_id)
       when id == cast_id,
       do: %{acc | refused: [cast_result_code(data) | acc.refused]}

  defp trace_step(acc, _op, _data, _guid, _client_cast_id), do: acc

  # Something fighting us (`attacker_of_mine/1`) is fought before a unit is used or a spell cast, up
  # to three in turn, as a player clears what hits them before a cast or a channel. `spare` are
  # creature ids not fought (the objective's own targets of a spell), and a creature the bot no longer
  # fights (`futile`) is left to the fight that follows. By the Dominion cannons of "Shellshock!" (3487)
  # guards stand beside the cannons, and a warrior died there 16 times in one run.
  defp clear_attackers(s, spare, n \\ 0)

  defp clear_attackers(s, _spare, n) when n >= 3, do: s

  defp clear_attackers(s, spare, n) do
    case attacker_of_mine(s) do
      nil ->
        s

      c ->
        if c.entity.creature_id in spare or MapSet.member?(s.futile, c.entity.creature_id) or dead?(s) or
             outclassed_attacker?(c, s) do
          s
        else
          s = %{s | report: Report.count(s.report, :attackers_cleared)}
          s |> fight(c) |> clear_attackers(spare, n + 1)
        end
    end
  end

  # A creature ten or more levels above the bot that no objective or kill target names is not fought to
  # clear it (a quest giver of the other side, Victor Lazarin 24937, level 50, drill d06, fought for
  # 1150 s): a player walks on from it. Its own attacks still land, and the futility rule ends any
  # fight the bot does start.
  @outclassed_levels 10

  defp outclassed_attacker?(c, s) do
    not BezgelorWorld.Faction.kill_target?(c.entity.creature_id) and
      outclassed?(c.entity.level, s.level)
  end

  @doc false
  def outclassed?(creature_level, our_level)
      when is_integer(creature_level) and is_integer(our_level),
      do: creature_level >= our_level + @outclassed_levels

  def outclassed?(_creature_level, _our_level), do: false

  # Is the objective done with a zone ability (BezgelorWorld.Quest.ZoneAbilities): cast at the
  # player, never at the unit (revision 9).
  defp zone?(_s, objective, spell4_id) do
    BezgelorWorld.Quest.ZoneAbilities.spell_for(objective.id) == spell4_id
  end

  # Pump until the quest ability `key` ({spell4_id, objective_id}) is on the tracker, for at most `ms`.
  defp await_quest_ability(s, key, ms) do
    deadline = now_ms() + ms

    Stream.repeatedly(fn -> nil end)
    |> Enum.reduce_while(s, fn _, s ->
      cond do
        MapSet.member?(s.quest_spells, key) ->
          {:halt, %{s | report: Report.count(s.report, :quest_ability_awaited)}}

        now_ms() >= deadline ->
          {:halt, s}

        true ->
          {s, _} = pump(s, 250)
          {:cont, s}
      end
    end)
  end

  # The point a quest ability press names (ClientCastObjectiveAbility's position): the targeted unit's
  # position when a unit is targeted, else the point on the ground (`own`, the bot's feet, for a zone
  # ability). The client sends the unit's position (protocol doc of ClientCastObjectiveAbility). The
  # GOOP Cannon's Proxy hits a 5 m circle at that point (36528 -> 69964): with the bot's feet there,
  # its casts from 27 m away hit only the creatures standing by the bot, never the target (day-one
  # spellslinger 6975, 2026-10-27: 9/10 with 40 accepted casts hitting only the caster).
  @doc false
  def objective_point(%{entity: %{position: {_, _, _} = p}}, _own), do: p
  def objective_point(_creature, own), do: own

  # A quest ability refused on cooldown or for want of charges (0x0F, 0xB6) is cast again at the same
  # target once its Spell4 cooldown has run, as the coverage sweep does: the Glop Gun's (23229) is
  # longer than the pause after a cast, and without the wait the casts between were refused.
  defp cast_objective_spell(s, caster, spell4_id, target, retries \\ 0)

  defp cast_objective_spell(s, :quest_ability, spell4_id, target, retries) do
    since = s.pkt_seq
    s = %{
      s
      | report: Report.count(s.report, :quest_ability_casts),
        objective_casts: Map.put(s.objective_casts, s.seq, spell4_id)
    }

    s =
      send_msg(
        s,
        :client_cast_objective_ability,
        Wire.cast_objective_ability(
          s.seq,
          spell4_id,
          target,
          objective_point(creature(s, target), s.position)
        )
      )

    {s, _} = pump(s, 2_600)

    refused? =
      seen(s, since, fn {op, data} ->
        op == :server_spell_cast_result and cast_result_code(data) in [0x0F, 0xB6]
      end) != nil

    if refused? and retries < 5 and now_ms() < s.deadline_ms do
      {s, _} = pump(s, min(spell_cooldown(spell4_id), 12_000) + 500)
      cast_objective_spell(s, :quest_ability, spell4_id, target, retries + 1)
    else
      s
    end
  end

  defp cast_objective_spell(s, {:ability, bag_index}, _spell4_id, target, _retries) do
    s = cast(s, bag_index, target)
    {s, _} = pump(s, 2_000)
    s
  end

  # How near to stand to cast at a target: 5 inside the spell's range (the Glop Gun's is 30), not
  # beside the creature, which pulled the tar pit creatures of 3651 onto the bot (3 deaths in a
  # scenario); beside it when the range is unknown.
  defp spell_reach(spell4_id) do
    case BezgelorData.Store.get(:spells, spell4_id) do
      {:ok, %{max_range: range}} when is_number(range) and range > 7.5 -> range - 5.0
      _ -> 2.5
    end
  end

  # A spell's Spell4 cooldown in ms (at least 1.5 s, the global cooldown).
  defp spell_cooldown(spell4_id) do
    case BezgelorData.Store.get(:spells, spell4_id) do
      {:ok, sp} -> max(Map.get(sp, :cooldown) || 0, 1_500)
      _ -> 1_500
    end
  end

  defp sibling_marker(s, quest) do
    case Knowledge.info(quest.id) do
      nil ->
        nil

      info ->
        Enum.find_value(info.objectives, fn o ->
          Enum.find_value(Knowledge.locations(o), fn {w, p} -> if w == s.world, do: p end)
        end)
    end
  end

  # Where a sub-zone is ("Gain access to Exo-Lab 71", "Enter Exo-Lab 79"), as {position, zone the client reports}:
  # a marker, exit or spawn inside the zone (Knowledge.place_in_zone), else the objective's own map marker, else the
  # marker of another objective of the quest in this world ("Go to the Terminite Mound containing Exo-Lab 79" comes
  # first). The client reports the zone it walks into; the bot walks to the place and reports it.
  defp zone_place(s, quest, objective, _index, zone_id) do
    case Knowledge.place_in_zone(s.world, zone_id, objective) do
      nil ->
        case elsewhere_zone_place(Knowledge.zone_worlds(zone_id), s.world, fn w ->
               Knowledge.place_in_zone(w, zone_id, objective)
             end) do
          {w, pos, reported} ->
            {:elsewhere, w, pos, reported}

          nil ->
            own = for {w, p} <- Knowledge.locations(objective), w == s.world, do: p

            case own ++ List.wrap(sibling_marker(s, quest)) do
              [p | _] -> {p, zone_id}
              [] -> nil
            end
        end

      found ->
        found
    end
  end

  @doc false
  # The first world of the run other than `current` where the zone has a place (`place_fun.(world)`, the
  # `Knowledge.place_in_zone/3` answer: `{position, zone}` or nil): `{world, position, zone}`, or nil.
  def elsewhere_zone_place(worlds, current, place_fun) do
    Enum.find_value(worlds, fn w ->
      if w != current do
        case place_fun.(w) do
          {pos, zone} -> {w, pos, zone}
          _ -> nil
        end
      end
    end)
  end

  defp spell_base(spell4_id) do
    case BezgelorData.Store.get(:spells, spell4_id) do
      {:ok, spell} -> Map.get(spell, :base_spell_id) || Map.get(spell, :spell4BaseIdBaseSpell)
      :error -> nil
    end
  end

  # Kill creatures of `ids` until the objective moves (up to its count, within a budget).
  defp kill_for(s, quest, objective, index, ids) do
    budget = now_ms() + objective_budget(s)
    needed = BezgelorWorld.Quest.Info.max_progress(objective)
    kill_loop(s, quest, objective, index, ids, needed, budget, 0)
  end

  defp kill_loop(s, quest, objective, index, ids, needed, budget, kills) do
    progress = progress_of(s, quest.id, index)

    cond do
      progress >= needed ->
        s

      now_ms() > budget ->
        s

      kills >= 30 ->
        s

      true ->
        case target_for(s, quest, objective, ids) do
          {:error, s} ->
            s

          {:ok, s, target} ->
            s = fight(s, target)
            s = s |> vacuum() |> equip_upgrades() |> manage_bags() |> maybe_repair()
            kill_loop(s, quest, objective, index, ids, needed, budget, kills + 1)
        end
    end
  end

  # A live creature of `ids`: near the objective's markers, else the nearest spawn.
  defp target_for(s, quest, objective, ids) do
    s = settle_world_change(s)
    ids = ids |> Enum.uniq() |> Enum.reject(&MapSet.member?(s.futile, &1))

    if ids == [], do: {:error, s}, else: target_for_ids(s, quest, objective, ids)
  end

  defp target_for_ids(s, quest, objective, ids) do
    case nearest_live(s, ids, 150.0) do
      nil ->
        {all_spawns, spawns} = live_spawns(s, ids)
        markers = for {w, p} <- Knowledge.locations(objective), w == s.world, do: p

        # The marker is where the client points, not necessarily where the
        # creature stands: captures put single elites hundreds of metres from
        # their objective's marker (31654 is 335 m from 24552, 32491 175 m
        # from 49400), so after the markers also try the recorded spawn
        # positions, nearest to the first marker first.
        places =
          case markers do
            [] ->
              spawns
              |> Enum.map(fn {_c, sp} -> sp.position end)
              |> Enum.sort_by(&Knowledge.distance(&1, s.position))
              |> Enum.take(6)

            [first | _] = markers ->
              spawn_places =
                spawns
                |> Enum.map(fn {_c, sp} -> sp.position end)
                |> Enum.sort_by(&Knowledge.distance(&1, first))
                |> Enum.take(6)

              markers ++ Enum.reject(spawn_places, &(&1 in markers))
          end

        # An objective whose targets are of another world the quest chain
        # leads to (Deadstar Annihilation 3780 is offered in the Northern
        # Wilds but its Deadstar packs live in Algoroc's Deadstar Ravine):
        # go where the objective's markers are, and look there.
        # The same when the creatures have no spawn here at all but do in a world played, whatever
        # this world's markers say: "Finish Him!" (3770) points into world 930, where its 13147 has no
        # spawn, and its stand-in spawns in world 51; the bot searched the marker in 930 and gave up.
        elsewhere = if all_spawns == [], do: objective_world(s, objective, ids) || spawn_world(s, ids)

        cond do
          elsewhere != nil ->
            {w, p} = elsewhere
            s = travel(s, w, p)

            if s.world == w,
              do: target_for_ids(s, quest, objective, ids),
              else: {:error, blocker(s, :no_spawn, quest: quest.id, objective: objective.id, detail: "no spawn of #{inspect(Enum.take(ids, 8))} in world #{s.world}; the travel to world #{w} did not arrive")}

          all_spawns != [] and spawns == [] ->
            {:error, not_spawned(s, quest, objective, all_spawns)}

          spawns == [] and markers == [] ->
            {:error,
             blocker(s, :no_spawn,
               quest: quest.id,
               objective: objective.id,
               detail:
                 "no spawn of #{inspect(Enum.take(ids, 8))} (#{Enum.map_join(Enum.take(ids, 3), ", ", &inspect(Knowledge.creature_name(&1)))}) in world #{s.world}"
             )}

          true ->
            search(s, places, ids, quest, objective)
        end

      c ->
        {:ok, s, c}
    end
  end

  # Spawns of `ids` in this world, and the ones the server makes.
  defp live_spawns(s, ids) do
    all = Knowledge.spawns_of(s.world, ids)
    {all, Enum.filter(all, fn {_c, sp} -> sp.live end)}
  end

  # Another world this objective belongs to: one of its markers' worlds where
  # the target creatures have live spawns. Nil when the objective is of this
  # world or nowhere the creatures spawn.
  defp objective_world(s, objective, ids) do
    objective
    |> Knowledge.locations()
    |> Enum.reject(fn {w, _} -> w == s.world end)
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.find(fn {w, _} ->
      Knowledge.spawns_of(w, ids) |> Enum.any?(fn {_c, sp} -> sp.live end)
    end)
    |> case do
      {w, p} -> {w, p}
      nil -> nil
    end
  end

  # A world of the run (`config.worlds`) other than this one where creatures of `ids` have live
  # spawns, with the position of the first: {world, position}, or nil.
  defp spawn_world(s, ids) do
    s.config
    |> Map.get(:worlds, [])
    |> Enum.filter(&(is_integer(&1) and &1 != s.world))
    |> Enum.find_value(fn w ->
      Enum.find_value(Knowledge.spawns_of(w, ids), fn {_c, sp} -> if sp.live, do: {w, sp.position} end)
    end)
  end

  defp not_spawned(s, quest, objective, all_spawns) do
    types = all_spawns |> Enum.map(fn {_c, sp} -> sp.entity_type end) |> Enum.uniq()
    ids = all_spawns |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    blocker(s, :object_not_spawned,
      quest: quest.id,
      objective: objective.id,
      detail:
        "#{inspect(ids)} (#{Enum.map_join(Enum.take(ids, 3), ", ", &inspect(Knowledge.creature_name(&1)))}) are only object spawns of entity types #{inspect(types)} (5 HarvestUnit, 10 Simple, ...), which the zone doesn't make"
    )
  end

  defp search(s, [], ids, quest, objective) do
    # All spawns dead or missing: wait for a respawn before giving up. The
    # world's named quest targets are often single spawns with a 300 s
    # respawn that something else (a public event's creatures) killed
    # shortly before; the 2026-10-14 runs carried seven quests lost to that
    # race, each within its 300 s window.
    {s, _} = pump(s, 5_000)
    s = wait_for_respawn(s, ids)

    case nearest_live(s, ids, 150.0) do
      nil ->
        {:error,
         blocker(s, :no_live_target,
           quest: quest.id,
           objective: objective.id,
           detail: "no live #{inspect(Enum.take(ids, 8))} near their spawns in world #{s.world}"
         )}

      c ->
        {:ok, s, c}
    end
  end

  defp search(s, [place | rest], ids, quest, objective) do
    s = travel(s, s.world, place)

    case nearest_live(s, ids, 150.0) do
      nil -> search(s, rest, ids, quest, objective)
      c -> {:ok, s, c}
    end
  end

  # Up to a respawn window (the spawn data's longest respawn of these
  # creatures, at most 90 s) in 5 s steps, checking after each.
  defp wait_for_respawn(s, ids) do
    window = Knowledge.respawn_window(s.world, ids)

    if window > 0 do
      # At least one step: a scaled window can be shorter than 5 s, and 1..0 would take two.
      Enum.reduce_while(1..max(div(window, 5_000), 1), s, fn _, s ->
        case nearest_live(s, ids, 150.0) do
          nil ->
            {s, _} = pump(s, 5_000)
            {:cont, s}

          _ ->
            {:halt, s}
        end
      end)
    else
      s
    end
  end

  defp nearest_live(s, ids, range) do
    set = MapSet.new(ids)
    all = creatures_near(s, s.position, range)

    live =
      Enum.filter(all, &(MapSet.member?(set, &1.entity.creature_id) and alive?(&1) and not avoided?(s, &1.entity.guid)))

    if v2?(s),
      do: s |> pull_order(all, live) |> List.first(),
      else: Enum.min_by(live, &Knowledge.distance(&1.entity.position, s.position), fn -> nil end)
  end

  # Where to look for a quest giver or receiver: 40 units around its spawn, and the length of its patrol
  # when it walks one (Farmer Horato, "Baiting the Giant").
  defp search_range(s, creature_id, position),
    do: max(40.0, Knowledge.patrol_radius(s.world, creature_id, position) + 20.0)

  defp find_unit(s, creature_id, position, range) do
    s
    |> creatures_near(position, range, true)
    |> Enum.filter(&(&1.entity.creature_id == creature_id))
    |> Enum.min_by(&Knowledge.distance(&1.entity.position, position), fn -> nil end)
  end

  # Use (activate) or talk to creatures of `ids` until the objective moves. The units used stay
  # used across the objective's attempts (`used_units`): the objective counts each one once, so
  # a fresh set every attempt went back to the units it had used ("Destroy" 5520 stuck at 3/5).
  defp use_for(s, quest, objective, index, ids, how) do
    budget = now_ms() + objective_budget(s)
    needed = BezgelorWorld.Quest.Info.max_progress(objective)
    use_loop(s, quest, objective, index, ids, how, needed, budget, 0)
  end

  defp used_units(s, quest, objective),
    do: Map.get(s.used_units, {quest.id, objective.id}, %{})

  # Record a use of `c` for the objective; `credited?` says whether the objective moved with it.
  defp mark_used(s, quest, objective, c, credited?) do
    key = {quest.id, objective.id}
    units = Map.get(s.used_units, key, %{})
    entry = used_entry(Map.get(units, c.entity.guid), c.entity.creature_id, credited?, now_ms())
    counter = if credited?, do: :units_credited, else: :units_missed

    %{
      s
      | used_units: Map.put(s.used_units, key, Map.put(units, c.entity.guid, entry)),
        report: Report.count(s.report, counter)
    }
  end

  # A use that moved nothing is tried again after this long, up to `@unit_misses` uses in a row; then
  # the unit cools down (`@unit_cooldown_ms`) and is tried again, while the objective still needs
  # units. The server records a unit as used
  # for an objective only when it credits it (`QuestLog.objective_update_by_unit/5`) or leaves its
  # item as loot (`QuestLog.record_use/3`, taken right after the use), so a press that
  # was interrupted, refused or answered nothing leaves the unit usable. Taken for used, one failed
  # press on each of the four Dominion cannons of "Shellshock!" (3487, 3/4), the single Grim Slave Pen
  # Generator of "Breakout" (4741, 0/1) and the three beacons of "Lost in the Fog" (5865, 0/3 and 1/3)
  # left nothing to press: the second and third attempts ended in 0 s (round of 2026-10-25).
  @unit_retry_ms 15_000
  @unit_misses 4
  # After `@unit_misses` misses in a row a unit cools down for this long, not for its respawn
  # period: a multi-unit objective ("Overload" 4489, four cannons) still needs the units that
  # did credit to come round again, and a respawn period of minutes or hours strands it.
  @unit_cooldown_ms 120_000

  @doc false
  # The used-unit record after a use (`previous`: the unit's record or nil): `{at, creature_id,
  # misses}`, misses 0 after a credited use, else one more than the record's.
  def used_entry(previous, creature_id, credited?, now) do
    misses =
      case {credited?, previous} do
        {true, _} -> 0
        {false, {_at, _cid, n}} -> n + 1
        {false, _} -> 1
      end

    {now, creature_id, misses}
  end

  @doc false
  # How long after its use the record keeps the unit from being used again: `reuse` (its respawn
  # period, ms or :infinity) after a credited use, `@unit_retry_ms` after a miss while the unit has
  # attempts left, `@unit_cooldown_ms` once it has used them all.
  def used_window({_at, _cid, misses}, _reuse) when misses > 0 and misses < @unit_misses,
    do: @unit_retry_ms

  def used_window({_at, _cid, misses}, _reuse) when misses >= @unit_misses,
    do: @unit_cooldown_ms

  def used_window(_entry, reuse), do: reuse

  # The server's answers to our casts so far: spell starts (and confirms) and refusals. A press
  # the server never answered leaves this count where it was.
  defp press_answers(s) do
    Enum.reduce(s.report.counters, 0, fn
      {:spells_started, n}, acc ->
        acc + n

      {key, n}, acc when is_atom(key) and is_integer(n) ->
        if String.starts_with?(Atom.to_string(key), "cast_refused_"), do: acc + n, else: acc

      _, acc ->
        acc
    end)
  end

  @doc false
  # Did the server answer a press: the bot was alive for it and a cast of ours started or was
  # refused since (`answers_before` and `answers_after`, `press_answers/1`). An answered press with
  # no credit is a miss against the unit; an unanswered one is not.
  def press_answered?(alive?, answers_before, answers_after),
    do: alive? and answers_after > answers_before

  @doc false
  # The used-unit records of the misses in the `window` ms before a death taken back: a unit that
  # missed while the bot was going down gets its attempts again once the bot is up. Credited
  # records stay (they hold the unit for its respawn period, as before).
  def forgive_recent_misses(used, now, window \\ 120_000) do
    for {guid, {at, _cid, misses} = entry} <- used,
        not (misses > 0 and now - at <= window),
        into: %{},
        do: {guid, entry}
  end

  # A used unit counts again for the objective once its respawn period has run since the use, as
  # the server keeps the record (`QuestLog.unit_used?/3`, `Knowledge.unit_reuse_window/2`): the five
  # designed Skeech Burrows of "Collapse $m(creature=26640)" (Skeech Incursion 5960) were exactly the
  # count, so one press that failed left the objective short for good (one more stands there now). A unit with no spawn to
  # take a period from stays used. A use that moved nothing holds it only briefly (`used_window/2`).
  defp spent?(s, used, c) do
    case Map.get(used, c.entity.guid) do
      nil -> false
      {at, creature_id, _} = entry -> held?(used_window(entry, reuse_window(s, creature_id)), now_ms() - at)
    end
  end

  defp held?(:infinity, _since), do: true
  defp held?(window, since), do: since < window

  defp reuse_window(s, creature_id) do
    case Knowledge.unit_reuse_window(s.world, creature_id) do
      0 -> :infinity
      ms -> ms
    end
  end

  # ms until the first used unit of `ids` counts again, or nil.
  defp next_reuse_in(s, used, ids) do
    set = MapSet.new(ids)

    used
    |> Enum.filter(fn {_guid, {_at, cid, _}} -> MapSet.member?(set, cid) end)
    |> Enum.map(fn {_guid, {at, cid, _} = entry} ->
      case used_window(entry, reuse_window(s, cid)) do
        :infinity -> nil
        window -> max(at + window - now_ms(), 0)
      end
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(fn -> nil end)
  end

  # No unused unit left: wait (in 5 s steps) for a used one to count again when that comes within
  # the objective's budget, then carry on; otherwise the objective is left as it is.
  defp wait_for_reuse(s, quest, objective, ids, budget) do
    case next_reuse_in(s, used_units(s, quest, objective), ids) do
      ms when is_integer(ms) and ms > 0 ->
        if now_ms() + ms + 1_000 < budget do
          s =
            trace(
              s,
              "all #{inspect(Enum.take(ids, 4))} used: waiting #{ms} ms for one to count again"
            )

          {:ok, pump_steps(s, ms + 500), budget}
        else
          {:error, s}
        end

      _ ->
        wait_for_dead_target(s, quest, objective, ids, budget)
    end
  end

  # The units of the objective were killed rather than used (the overkill-gear bot's area spells
  # took the three Cartel holdouts of "The Justice Assembly" (4784, objective 6634) at 66 to 69 s
  # of the drill of cace644e). A dead unit comes back after its respawn time (60 s for the holdouts of that time),
  # so the bot waits for one of them to be alive again rather than giving the objective up.
  defp wait_for_dead_target(s, quest, objective, ids, budget) do
    used = used_units(s, quest, objective)
    listed = creatures_near(s, s.position, 150.0, true)

    dead = Enum.filter(listed, &dead_target?(s, used, ids, &1))

    unseen =
      if Enum.any?(listed, &(&1.entity.creature_id in ids)),
        do: 0,
        else: s |> reach_spawns(ids) |> length()

    # The wait is held to the run's deadline, not the objective's budget: a fast-mode objective has
    # 90 s, which cannot hold a 90 s wait, and the wait is time the run spends, not the objective's
    # work. The objective's budget is extended by the time waited, so the use loop still has its
    # attempts after it.
    case respawn_wait(pending_respawns(length(dead), unseen), now_ms(), s.deadline_ms) do
      {:wait, ms} ->
        started = now_ms()

        s =
          trace(
            s,
            "all #{inspect(Enum.take(ids, 4))} dead or unseen (#{length(dead)} dead in reach, " <>
              "#{unseen} spawn(s) in reach not listed): waiting up to #{ms} ms for one to respawn"
          )

        case await_respawned(s, used, ids, started + ms) do
          {:ok, s} -> {:ok, s, budget + (now_ms() - started)}
          {:error, s} -> {:error, s}
        end

      :none ->
        {:error, s}
    end
  end

  # The respawn wait: only when a unit of the objective lies dead in reach, or a live spawn of it
  # does and the zone lists none of the objective's units there (the server takes a killed unit's
  # corpse out of its list, and it comes back at its respawn; a designed spawn it has not made yet
  # comes the same way). The limit is the run's deadline, and it must be able to hold the wait.
  @respawn_wait_ms 90_000

  @doc false
  # The units that may still come back in reach: the dead ones, or, when none of the objective's
  # units is listed in reach, the live spawns there that are not listed.
  def pending_respawns(dead, unseen) when dead + unseen > 0, do: dead + unseen
  def pending_respawns(_dead, _unseen), do: 0

  @doc false
  def respawn_wait(pending, now, budget) when is_integer(pending) and pending > 0 do
    if now + @respawn_wait_ms + 1_000 < budget, do: {:wait, @respawn_wait_ms}, else: :none
  end

  def respawn_wait(_pending, _now, _budget), do: :none

  # Live spawns of `ids` within reach of the bot (the spawn data; the zone may not list them).
  defp reach_spawns(s, ids) do
    {_all, spawns} = live_spawns(s, ids)

    for {_c, sp} <- spawns, Knowledge.distance(sp.position, s.position) <= 150.0, do: sp
  end

  defp dead_target?(s, used, ids, c) do
    c.entity.creature_id in ids and not alive?(c) and not spent?(s, used, c)
  end

  defp await_respawned(s, used, ids, until) do
    live =
      s
      |> creatures_near(s.position, 150.0)
      |> Enum.any?(&(&1.entity.creature_id in ids and alive?(&1) and not spent?(s, used, &1)))

    cond do
      live -> {:ok, s}
      now_ms() > until -> {:error, s}
      true -> await_respawned(pump_steps(s, 1_000), used, ids, until)
    end
  end

  defp pump_steps(s, ms) when ms <= 0, do: s

  defp pump_steps(s, ms) do
    {s, _} = pump(s, min(ms, 5_000))
    pump_steps(s, ms - 5_000)
  end

  # How long after a use the progress is read again before the use counts as one that moved nothing.
  @use_credit_ms 1_000

  # A use that takes the player to another world (a click on an instance portal, "Use the transport
  # ship" 10112 and 10113): the server credits the objective when the player has arrived, so the
  # arrival is finished and the credit awaited before the objective is read again. Without it the loop
  # looked for the portal in the new world and recorded "no spawn of [70993] in world 3404" (a blocker
  # in the Dominion rounds and in the PASSED Exile drill of 2026-11-04) although the objective was
  # about to be credited.
  @world_credit_ms 5_000

  defp settle_for_credit(s, quest_id, index) do
    if world_change_pending?() do
      before = progress_of(s, quest_id, index)
      s |> settle_world_change() |> await_credit(quest_id, index, before, @world_credit_ms)
    else
      s
    end
  end

  @doc false
  def world_change_pending?, do: Process.get(:day_one_change_world) != nil

  # Rounds of an ordered objective (`use_in_order/5`): a round whose presses were all made credits it;
  # the second is for a round a press of which went wrong (a unit not found, a cast cut short).
  @order_rounds 2

  defp use_in_order(s, quest, objective, index, order),
    do: use_in_order(s, quest, objective, index, order, @order_rounds)

  # One round uses each unit of `order` once, in order (a unit used out of order starts the server's
  # order again); the objective counts on the last. No unit is marked used: no press but the last moves
  # the objective, and `use_loop/9` would take the others for misses.
  defp use_in_order(s, _quest, _objective, _index, _order, 0), do: s

  defp use_in_order(s, quest, objective, index, order, rounds) do
    needed = BezgelorWorld.Quest.Info.max_progress(objective)
    progress = progress_of(s, quest.id, index)

    if progress >= needed or dead?(s) do
      s
    else
      s =
        Enum.reduce_while(order, s, fn creature_id, s ->
          case usable_target(s, quest, objective, [creature_id], %{}) do
            {:ok, s, c} ->
              s = s |> clear_attackers([]) |> approach(c) |> use_unit(c, :activate)

              s =
                trace(
                  s,
                  "use in order #{creature_id} guid #{c.entity.guid} at #{inspect(round_pos(c.entity.position))}"
                )

              if dead?(s), do: {:halt, s}, else: {:cont, s}

            {:error, s} ->
              {:halt, trace(s, "use in order: no unit of #{creature_id} found")}
          end
        end)

      s = await_credit(s, quest.id, index, progress, @use_credit_ms)
      use_in_order(s, quest, objective, index, order, rounds - 1)
    end
  end

  defp use_loop(s, quest, objective, index, ids, how, needed, budget, uses) do
    s = settle_for_credit(s, quest.id, index)
    progress = progress_of(s, quest.id, index)

    cond do
      progress >= needed or now_ms() > budget or uses >= 25 ->
        s

      # A dead player uses nothing (the step after recovers).
      dead?(s) ->
        s

      # Without the quest's item no unit can be used with it ("Weapons of War" 4951, item 12635):
      # none is tried, so none is marked used for the attempts after the item arrives.
      match?({:item, _}, how) and bag_item(s, elem(how, 1)) == nil ->
        blocker(s, :quest_item_missing,
          quest: quest.id,
          objective: objective.id,
          detail: "the quest's item #{elem(how, 1)} is not in the bags"
        )

      true ->
        case usable_target(s, quest, objective, ids, used_units(s, quest, objective)) do
          {:error, s} ->
            case wait_for_reuse(s, quest, objective, ids, budget) do
              {:ok, s, budget} ->
                use_loop(s, quest, objective, index, ids, how, needed, budget, uses + 1)

              {:error, s} ->
                s
            end

          {:ok, s, c} ->
            s = clear_attackers(s, [])
            progress = progress_of(s, quest.id, index)
            was_alive? = not dead?(s)
            answers_before = press_answers(s)

            pass_through? =
              how == :activate and ObjectiveRules.pass_through_unit?(c.entity.creature_id)

            s =
              if pass_through?,
                do: pass_through(s, objective, c),
                else: s |> take_tool(c, how) |> approach(c) |> use_unit(c, how)

            # Not an object and nothing moved: a creature to defeat ("free",
            # "rescue" and escort objectives also count kills).
            s =
              if how == :activate and progress_of(s, quest.id, index) == progress and
                   alive?(creature(s, c.entity.guid)) and not pass_through? and
                   not Knowledge.usable?(c.entity.creature_id),
                 do:
                   support_or_fight(s, c, fn s -> progress_of(s, quest.id, index) >= needed end),
                 else: s

            s = await_credit(s, quest.id, index, progress, @use_credit_ms)
            after_progress = progress_of(s, quest.id, index)

            s =
              trace(
                s,
                "use #{inspect(how)} #{c.entity.creature_id} guid #{c.entity.guid} at #{inspect(round_pos(c.entity.position))}: progress #{progress} -> #{after_progress}"
              )

            # A press counts against the unit only when the bot was alive for it and the server
            # answered it (a cast started or was refused, or the objective moved). A press sent
            # while dead, or one the server never answered, is not a miss: the unit stays usable.
            credited? = after_progress > progress

            s =
              if credited? or
                   press_answered?(
                     was_alive? and not dead?(s),
                     answers_before,
                     press_answers(s)
                   ),
                 do: mark_used(s, quest, objective, c, credited?),
                 else: s

            use_loop(s, quest, objective, index, ids, how, needed, budget, uses + 1)
        end
    end
  end

  # Looks for a target near, then walks to the nearest spawn more than 100 from every
  # place already searched, at most four times: with every target of the nearest cluster
  # used (or dead), walking back and forth between two clusters went on for 2,000 s of
  # the first Warrior run of this audit ("Shellshock!", the Dominion cannons of Camp
  # Icefury). The nearest spawn more than 100 from where the bot stood was not enough:
  # two spawns of used units 116 apart ("Destroy $m(creature=24006)", 5520) took all four
  # hops in turn, and the unused units 130 to 270 away were never reached.
  @max_hops 4

  defp usable_target(s, quest, objective, ids, used, searched \\ []) do
    s = settle_world_change(s)
    set = MapSet.new(Enum.reject(ids, &MapSet.member?(s.futile, &1)))

    if MapSet.size(set) == 0 do
      {:error, s}
    else
      usable_target_in(s, quest, objective, ids, used, [s.position | searched], set)
    end
  end

  defp usable_target_in(s, quest, objective, ids, used, searched, set) do
    hops = length(searched) - 1

    near =
      s
      |> creatures_near(s.position, 150.0)
      |> Enum.filter(&(MapSet.member?(set, &1.entity.creature_id) and not spent?(s, used, &1)))
      |> Enum.min_by(&Knowledge.distance(&1.entity.position, s.position), fn -> nil end)

    case near do
      nil ->
        {all_spawns, spawns} = live_spawns(s, ids)

        far =
          spawns
          |> Enum.map(fn {_c, sp} -> sp.position end)
          |> Enum.sort_by(&Knowledge.distance(&1, s.position))
          |> Enum.find(fn p -> Enum.all?(searched, &(Knowledge.distance(p, &1) > 100)) end)

        cond do
          all_spawns != [] and spawns == [] ->
            {:error, not_spawned(s, quest, objective, all_spawns)}

          spawns == [] ->
            {:error,
             blocker(s, :no_spawn,
               quest: quest.id,
               objective: objective.id,
               detail:
                 "no spawn of #{inspect(Enum.take(ids, 8))} (#{Enum.map_join(Enum.take(ids, 3), ", ", &inspect(Knowledge.creature_name(&1)))}) in world #{s.world}"
             )}

          far == nil or hops >= @max_hops ->
            s =
              trace(
                s,
                "no unused #{inspect(Enum.take(ids, 4))} within 150 of #{inspect(round_pos(s.position))} (#{map_size(used)} used), hop #{hops}: none left"
              )

            {:error, s}

          true ->
            s =
              trace(
                s,
                "no unused #{inspect(Enum.take(ids, 4))} within 150 of #{inspect(round_pos(s.position))} (#{map_size(used)} used), hop #{hops + 1} to #{inspect(round_pos(far))}"
              )

            s = travel(s, s.world, far)
            usable_target(s, quest, objective, ids, used, searched)
        end

      c ->
        {:ok, s, c}
    end
  end

  # Go to within `reach` of the unit (beside it, to use or talk to it), facing it.
  defp approach(s, c, reach \\ 2.5)

  defp approach(s, nil, _reach), do: s

  defp approach(s, c, reach), do: Clock.within(:travel, fn -> approach_untimed(s, c, reach) end)

  defp approach_untimed(s, c, reach) do
    target = c.entity.position

    s =
      if Knowledge.distance(s.position, target) > 100,
        do: travel(s, s.world, near(target, s.position, reach)),
        else: s

    move_to(s, near(target, s.position, reach), target)
  end

  # A unit an objective says to move through (`ObjectiveRules.pass_through_unit?/1`): the client
  # sends nothing for it, only its movement, so the bot runs through it as a player does, at the
  # height a client stands at there (`Knowledge.pass_through_height/4`): from 8 m before it to 6 m
  # past it, 1 m beside its centre, jumping 2.5 m over the middle 6 m, with position updates
  # 0.875 m apart (a client's 125 ms at 7 m/s). Before, the bot stood 2.5 m from the spawn point
  # at the spawn point's height, which is 5 m under the walkway for the Primal Manifestations of
  # the New Player Experience: no client can be there (player report 60).
  defp pass_through(s, objective, c),
    do: Clock.within(:using, fn -> pass_through_untimed(s, objective, c) end)

  defp pass_through_untimed(s, objective, c) do
    {x, _, z} = position = c.entity.position
    height = Knowledge.pass_through_height(s.world, c.entity.creature_id, position, objective)
    {px, _, pz} = s.position
    d = :math.sqrt((x - px) ** 2 + (z - pz) ** 2)
    {dx, dz} = if d < 0.01, do: {1.0, 0.0}, else: {(x - px) / d, (z - pz) / d}
    {sx, sz} = {x - dz, z + dx}
    start = {sx - 8 * dx, height, sz - 8 * dz}

    s =
      if Knowledge.distance(s.position, start) > 100,
        do: travel(s, s.world, start),
        else: move_to(s, start)

    s = %{s | report: Report.count(s.report, :activations)}

    Enum.reduce(-8..6, s, fn i, s ->
      t = i * 0.875
      lift = if abs(t) <= 3.0, do: 2.5 * (1 - t * t / 9), else: 0.0
      s = move_to(s, {sx + t * dx, height + lift, sz + t * dz})
      {s, _} = pump(s, 125)
      s
    end)
  end

  # What the unit's use takes, from the nearest unit that hands it over (`Knowledge.tools_for/1`): the medspray before each
  # wounded patient of 4760, for it lasts ten seconds.
  defp take_tool(s, c, :activate) do
    with [_ | _] = tools <- Knowledge.tools_for(c.entity.creature_id),
         %{} = tool <- nearest_live(s, tools, 60.0) do
      s |> approach(tool) |> use_unit(tool, :activate)
    else
      _ -> s
    end
  end

  defp take_tool(s, _c, _how), do: s

  defp use_unit(s, c, how), do: Clock.within(:using, fn -> use_unit_untimed(s, c, how) end)

  defp use_unit_untimed(s, c, :talk) do
    s = send_msg(s, :client_entity_interact, Wire.interact(c.entity.guid))
    {s, _} = pump(s, 700)
    s
  end

  # (what the use left as loot is the progress: `BezgelorWorld.Quest.KillDrops`)
  defp use_unit_untimed(s, c, :activate) do
    s |> begin_use(c) |> vacuum()
  end

  # Use the quest's item (`item_id`) on the unit: ClientItemUse with the unit as its
  # target, which casts the item's ItemSpecial spell on it.
  defp use_unit_untimed(s, c, {:item, item_id}) do
    case bag_item(s, item_id) do
      nil ->
        blocker(s, :quest_item_missing,
          detail:
            "the quest's item #{item_id} is not in the bags, so the unit #{c.entity.creature_id} cannot be used"
        )

      item ->
        s = send_msg(s, :client_item_use, Wire.item_use(s.seq, item.slot, c.entity.guid))
        s = %{s | seq: s.seq + 1, report: Report.count(s.report, :item_uses)}
        # The item's spell has its own cooldown (Spell4.cooldown): wait it out so the
        # next use on another unit isn't refused.
        {s, _} = pump(s, min(item_cooldown(s, item_id), 10_000) + 900)
        send_unit_interact(s, c)
    end
  end

  # The cooldown of the item's use spell (0 when it has none).
  defp item_cooldown(_s, item_id) do
    with %{spell4IdOnActivate: spell} when is_integer(spell) and spell > 0 <-
           BezgelorData.Store.get_item_special(item_id),
         {:ok, %{cooldown: cooldown}} when is_integer(cooldown) <-
           BezgelorData.Store.get(:spells, spell) do
      cooldown
    else
      _ -> 0
    end
  end

  defp bag_item(s, item_id) do
    s.character_id
    |> BezgelorDb.Inventory.get_items(:bag)
    |> Enum.find(&(&1.item_id == item_id))
  end

  defp begin_use(s, c) do
    cond do
      # A vehicle is used by boarding it: the client's Vehicle activation comes before its others
      # (BezgelorWorld.Zone.VehicleSeats). Aexa's Tour Hot Rod counts "Hop on" only so (9902).
      BezgelorWorld.Zone.VehicleSeats.vehicle(c.entity.creature_id) != nil ->
        s = send_msg(s, :client_vehicle_board, Wire.vehicle_board(c.entity.guid))
        s = %{s | report: Report.count(s.report, :activations)}
        {s, _} = pump(s, 900)
        s

      # A unit with an activate spell is used by casting it (ClientActivateUnitCast);
      # one without ("Collecting" a Murdered Aurin) by pressing F (ClientActivateUnit).
      Knowledge.activatable?(c.entity.creature_id) ->
        s |> activate_cast(c, 0) |> interact_after_use(c)

      Knowledge.usable?(c.entity.creature_id) ->
        s = send_msg(s, :client_activate_unit, Wire.activate_plain(c.entity.guid))
        s = %{s | seq: s.seq + 1, report: Report.count(s.report, :activations)}
        {s, _} = pump(s, 900)
        interact_after_use(s, c)

      # No prompt to press: the client sends nothing (the interaction below is all there is).
      true ->
        s = %{s | seq: s.seq + 1, report: Report.count(s.report, :activations)}
        {s, _} = pump(s, 900)
        send_unit_interact(s, c)
    end
  end

  # A ClientActivateUnitCast is a real cast: Creature2.activateSpellCastTime is the creature's
  # own override (usually 0); the unit's activate spell carries the time. Wait for the server's
  # cast end so the next action doesn't cancel it (`Caster.cancel_pending_activation`).
  #
  # The activate spell has a cooldown of its own (Spell4 cooldown, `Knowledge.activate_cooldown/1`):
  # the next press waits it out, as a client's does, and a press refused all the same (cooldown,
  # global cooldown, no charges) is made again once it has run. A cast that was interrupted is
  # made once more. Pressed 1.2 s apart, every second ICI Aegis Interface (activate spell 53454,
  # 2 s cooldown) was refused with 0x0F and taken for used, and "Hack $m(creature=33126)" (6987)
  # stopped at 3/4 with six consoles, in every Exile run of 2026-10-20.
  @activate_retries 3

  defp activate_cast(s, c, tries) do
    creature_id = c.entity.creature_id
    spell4_id = Knowledge.activate_spell(creature_id)
    s = wait_activate_ready(s, spell4_id)
    cast_id = s.seq
    since = s.pkt_seq
    s = send_msg(s, :client_activate_unit_cast, Wire.activate_unit(cast_id, c.entity.guid))
    s = %{s | seq: s.seq + 1, report: Report.count(s.report, :activations)}

    cast_time = Knowledge.activate_cast_time(creature_id)
    {s, _} = pump(s, min(cast_time, 10_000) + 900)
    {s, outcome} = await_activation(s, since, cast_id, spell4_id, cast_time)

    case outcome do
      {:refused, code} when code in [0x0E, 0x0F, 0xB6] and tries < @activate_retries ->
        s =
          trace(
            s,
            "activate #{creature_id} guid #{c.entity.guid} refused 0x#{Integer.to_string(code, 16)}: again after the cooldown"
          )

        wait =
          if code == 0x0E, do: 1_500, else: max(Knowledge.activate_cooldown(creature_id), 1_500)

        {s, _} = pump(s, min(wait, 12_000) + 500)
        activate_cast(s, c, tries + 1)

      :interrupted when tries < 1 ->
        s = trace(s, "activate #{creature_id} guid #{c.entity.guid} interrupted: once more")
        {s, _} = pump(s, 1_000)
        activate_cast(s, c, tries + 1)

      _ ->
        cooldown = Knowledge.activate_cooldown(creature_id)

        if spell4_id != nil and cooldown > 0,
          do: %{s | activate_ready: Map.put(s.activate_ready, spell4_id, now_ms() + cooldown)},
          else: s
    end
  end

  defp wait_activate_ready(s, nil), do: s

  defp wait_activate_ready(s, spell4_id) do
    case Map.get(s.activate_ready, spell4_id) do
      at when is_integer(at) ->
        if at > now_ms(), do: elem(pump(s, min(at - now_ms(), 12_000) + 100), 0), else: s

      _ ->
        s
    end
  end

  # Some objectives are talked through rather than used.
  defp send_unit_interact(s, c) do
    s = send_msg(s, :client_entity_interact, Wire.interact(c.entity.guid))
    {s, _} = pump(s, 300)
    s
  end

  # The F press that follows a use (ClientEntityInteract 0x24), except on a clickable portal: the
  # client never sends 0x24 for one, its click is the activation (`Knowledge.interact_after_use?/1`).
  # Sending it anyway would take the player through on the old path and hide the activation.
  defp interact_after_use(s, c) do
    if Knowledge.interact_after_use?(c.entity.creature_id),
      do: send_unit_interact(s, c),
      else: s
  end

  # The server's own word on this activation: ServerSpellCastResult for our cast id (refused, with its
  # code), or our ServerSpellStart of the activate spell and then its ServerSpellGo/Finish (it ran) or
  # ServerSpellInterrupted1 (interrupted). Only our own cast's packets count: another unit's spell
  # going off nearby (a creature's attack) ended the wait while ours still cast. Bounded by the cast
  # time so an instant activate spell doesn't stall; `:unknown` when nothing came.
  defp await_activation(s, since, cast_id, spell4_id, cast_time) do
    deadline = now_ms() + min(max(cast_time, 0), 10_000) + 2_500
    activation_outcome(s, since, cast_id, spell4_id, deadline)
  end

  defp activation_outcome(s, since, cast_id, spell4_id, deadline) do
    case read_activation(s, since, cast_id, spell4_id) do
      nil ->
        if now_ms() >= deadline do
          {s, :unknown}
        else
          {s, _} = pump(s, 150)
          activation_outcome(s, since, cast_id, spell4_id, deadline)
        end

      outcome ->
        {s, outcome}
    end
  end

  defp read_activation(s, since, cast_id, spell4_id) do
    s.recent
    |> Enum.filter(fn {n, _op, _data} -> n > since end)
    |> Enum.reverse()
    |> Enum.map(fn {_n, op, data} -> {op, data} end)
    |> activation_of(s.guid, cast_id, spell4_id)
  end

  @doc false
  # The outcome of the activation `cast_id` (ClientActivateUnitCast's cast id) of `spell4_id` by
  # the player `guid` in `packets` (oldest first): `{:refused, code}`, `:done`, `:interrupted`,
  # or nil while none of them came. Public for the tests of the outcome.
  def activation_of(packets, guid, cast_id, spell4_id),
    do: activation_in(packets, guid, cast_id, spell4_id, nil)

  defp activation_in([], _guid, _cast_id, _spell4_id, _server_id), do: nil

  defp activation_in([{op, data} | rest], guid, cast_id, spell4_id, server_id) do
    first = with <<id::little-32, _::bits>> <- data, do: id, else: (_ -> nil)

    cond do
      op == :server_spell_cast_result and first == cast_id ->
        {:refused, cast_result_code(data)}

      # The client's own object for the activation, confirmed (`Spell.Caster`: every activation
      # but a ClientSideInteraction's): client cast id, then the server's.
      op == :server_spell_confirm_cast and server_id == nil and first == cast_id ->
        <<_::little-32, confirmed::little-32, _::bits>> = data
        activation_in(rest, guid, cast_id, spell4_id, confirmed)

      op == :server_spell_start and server_id == nil ->
        activation_in(rest, guid, cast_id, spell4_id, own_cast_start(data, guid, spell4_id))

      server_id != nil and first == server_id and op in [:server_spell_go, :server_spell_finish] ->
        :done

      server_id != nil and first == server_id and op == :server_spell_interrupted1 ->
        :interrupted

      true ->
        activation_in(rest, guid, cast_id, spell4_id, server_id)
    end
  end

  # The server cast id of a ServerSpellStart by `guid` casting `spell4_id` (as the spell or its
  # root; any spell when unknown), or nil.
  defp own_cast_start(data, guid, spell4_id) do
    r = BezgelorProtocol.PacketReader.new(data)
    {:ok, server_id, r} = BezgelorProtocol.PacketReader.read_uint32(r)
    {:ok, spell, r} = BezgelorProtocol.PacketReader.read_bits(r, 18)
    {:ok, root, r} = BezgelorProtocol.PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = BezgelorProtocol.PacketReader.read_bits(r, 18)
    {:ok, caster, _} = BezgelorProtocol.PacketReader.read_uint32(r)
    if caster == guid and (spell4_id == nil or spell4_id in [spell, root]), do: server_id
  end

  defp objective_budget(s), do: if(s.config.mode == :fast, do: 90_000, else: 180_000)

  # -- Support Training (#103) -------------------------------------------------------------

  # Classes whose abilities heal at the quests' level (Esper 6, Medic 6, Spellslinger 6).
  @healer_classes [3, 4, 7]
  # The Combat Training Room's teleporter of each room (`@training_teleporters`): Tanking
  # 4819 (Exile) and 4820 (Dominion), Healing 4821 and 4822.
  # Training dummies: the Holo-Assailants hit and the M.A.C. healed, not defeated.
  @healing_dummies [70_966, 70_967]

  defp support_training_feasible?(quest_id, ctx) do
    case Knowledge.support_room(quest_id) do
      nil -> true
      tanking when tanking in [4819, 4820] -> true
      healing when healing in [4821, 4822] -> ctx.class in @healer_classes
      _ -> false
    end
  end

  # Step onto the room's teleporter and load into the room. The client offers no click for it
  # (InstancePortal type 0, `BezgelorWorld.Zone.PortalPads`): walking in is all a player can do.
  defp enter_training_room(s, quest, zone_id) do
    portal = Map.get(@training_teleporters, zone_id)

    cond do
      s.world == 3406 ->
        s

      portal == nil ->
        blocker(s, :no_place,
          quest: quest.id,
          detail: "no Combat Training Room teleporter for WorldZone #{zone_id}"
        )

      true ->
        {_all, spawns} = live_spawns(s, [portal])

        case spawns
             |> Enum.map(fn {_c, sp} -> sp.position end)
             |> Enum.sort_by(&Knowledge.distance(&1, s.position)) do
          [] ->
            blocker(s, :no_spawn,
              quest: quest.id,
              detail: "no spawn of teleporter #{portal} in world #{s.world}"
            )

          [position | _] ->
            # Beside it first (outside its trigger and re-arm margin), then onto it.
            s = travel(s, s.world, near(position, s.position, 6.0))
            {s, _} = pump(s, 500)

            case find_unit(s, portal, position, 40.0) do
              nil ->
                blocker(s, :no_place,
                  quest: quest.id,
                  detail:
                    "teleporter #{portal} is not in the zone near #{inspect(round_pos(position))}"
                )

              unit ->
                since = s.pkt_seq
                s = move_to(s, unit.entity.position)

                case await_since(s, since, &match?({:server_change_world, _}, &1), 20_000) do
                  {s, {_, _}} ->
                    Process.delete(:day_one_change_world)
                    s = send_msg(s, :client_entered_world, Wire.entered_world(0))
                    {s, _} = expect!(s, :server_player_entered_world, 120_000)
                    s = locate(s)

                    s = %{
                      s
                      | report: Report.count(s.report, :training_room_entries),
                        world_zone: zone_id
                    }

                    entered(s)

                  {s, nil} ->
                    blocker(s, :teleport_failed,
                      quest: quest.id,
                      detail: "stepping onto teleporter #{portal} gave no ServerChangeWorld"
                    )
                end
            end
        end
    end
  end

  # A unit that is neither an object to use nor a creature to defeat: the training
  # dummies. Healing dummies are healed with the class's heals; others are hit
  # (a hit or threat is a taunt) until the objective moves.
  defp support_or_fight(s, c, until) do
    if c.entity.creature_id in @healing_dummies,
      do: Clock.within(:combat, fn -> heal_target(s, c, until) end),
      else: fight(s, c, until)
  end

  # Support Training: the healing dummies are healed to full; the taunt dummies are engaged with the
  # class's abilities (a hit or threat is a taunt), and re-engaged 2.5 s after the last hit if the
  # objective did not move (revision 7). A dummy is never pressed: no F.
  defp support_loop(s, quest, objective, index, ids, needed, budget) do
    cond do
      progress_of(s, quest.id, index) >= needed ->
        s

      now_ms() > budget or dead?(s) ->
        s

      true ->
        case nearest_dummy(s, ids) do
          nil ->
            {s, _} = pump(s, 500)
            support_loop(s, quest, objective, index, ids, needed, budget)

          c ->
            progress = progress_of(s, quest.id, index)

            s =
              if c.entity.creature_id in @healing_dummies,
                do: Clock.within(:combat, fn -> heal_to_full(s, c) end),
                else: engage_dummy(s, quest, index, c, progress)

            support_loop(s, quest, objective, index, ids, needed, budget)
        end
    end
  end

  # A healed M.A.C. stays healed (#1331): the next is one that is still hurt.
  defp nearest_dummy(s, ids) do
    if Enum.any?(ids, &(&1 in @healing_dummies)) do
      s
      |> creatures_near(s.position, 60.0)
      |> Enum.filter(
        &(&1.entity.creature_id in ids and alive?(&1) and &1.entity.health < &1.entity.max_health)
      )
      |> Enum.min_by(&Knowledge.distance(&1.entity.position, s.position), fn -> nil end)
    else
      nearest_live(s, ids, 60.0)
    end
  end

  # Hit or threaten a taunt dummy until the objective moves; if it did not, wait 2.5 s and try
  # again (the server counts the taunt on a fresh engagement).
  defp engage_dummy(s, quest, index, c, progress) do
    until = fn s -> progress_of(s, quest.id, index) > progress end
    s = if alive?(c), do: fight(s, c, until), else: s

    if until.(s) do
      s
    else
      {s, _} = pump(s, 2_500)
      s
    end
  end

  defp heal_to_full(s, c) do
    full = fn s ->
      case creature(s, c.entity.guid) do
        %{entity: %{health: h, max_health: m}} when is_integer(h) and is_integer(m) -> h >= m
        _ -> true
      end
    end

    heal_target(s, c, full)
  end

  # Bag indexes of the slotted abilities that heal (Spell4Effects Heal, type 10).
  defp heal_bag_indices(s) do
    for base <- s.las,
        i = Enum.find_index(s.abilities, &(&1 == base)),
        i != nil,
        {:ok, spell4} <- [BezgelorData.Store.get_spell4_for_tier(base, 1)],
        Enum.any?(
          BezgelorData.Store.get_spell4_effects(spell4.id),
          &(Map.get(&1, :effectType) == 10)
        ),
        do: i
  end

  defp heal_target(s, c, until) do
    guid = c.entity.guid
    heals = heal_bag_indices(s)
    s = approach(s, c)
    s = send_msg(s, :client_entity_select, Wire.entity_select(guid))

    s =
      if heals == [],
        do:
          blocker(s, :no_heal, detail: "no healing ability in the action set #{inspect(s.las)}"),
        else: s

    heal_loop(s, guid, heals, now_ms() + 60_000, 0, until)
  end

  defp heal_loop(s, _guid, [], _deadline, _n, _until), do: s

  defp heal_loop(s, guid, heals, deadline, n, until) do
    cond do
      now_ms() > deadline ->
        s

      dead?(s) ->
        s

      until.(s) ->
        s

      true ->
        now = now_ms()
        ready = Enum.filter(heals, &(Map.get(s.ready_at, &1, now) <= now))
        busy? = is_integer(s.busy_until) and now < s.busy_until

        s =
          if ready == [] or busy?,
            do: s,
            else: cast(s, Enum.at(ready, rem(n, length(ready))), guid)

        {s, _} = pump(s, 400)
        heal_loop(s, guid, heals, deadline, n + 1, until)
    end
  end

  # -- combat ----------------------------------------------------------------------------

  # Fight a creature with the class's abilities until it dies (or we do).
  defp fight(s, c, until \\ nil), do: Clock.within(:combat, fn -> fight_untimed(s, c, until) end)

  defp fight_untimed(s, c, until) do
    s = await_alive(s)

    # Still dead (the wake took longer than the wait): no fight to record, the next step wakes first.
    if dead?(s), do: s, else: fight_alive(s, c, until)
  end

  defp fight_alive(s, c, until) do
    {s, c} = if v2?(s), do: prepare_fight(s, c), else: {s, c}
    guid = c.entity.guid
    # Where the target stands now: it may have run to meet the bot since the caller looked, and a walk
    # to a stale place ends inside it (a cone's dead zone, `@too_close_m`).
    c = creature(s, guid) || c
    s = approach(s, c)
    s = send_msg(s, :client_entity_select, Wire.entity_select(guid))
    started = now_ms()
    c0 = creature(s, guid)
    pre = fight_pre(s, c0)
    casts0 = Map.get(s.report.counters, :casts, 0)
    Process.put(:day_one_fight_hp, {c0 && c0.entity.health, now_ms()})
    Process.put(:day_one_fight_counters, s.report.counters)
    Process.put(:day_one_fight_started, started)
    # The last time the target stood out of reach (`fight_outcome/4`): out until the loop sees it near.
    Process.put(:day_one_fight_out_at, now_ms())
    Process.put(:day_one_fight_seen, %{guid: guid, immune: false, cast: false})
    Process.put(:day_one_fight_presses, 0)
    Process.put(:day_one_fight_chases, 0)
    Process.put(:day_one_fight_backoffs, 0)
    Process.delete(:day_one_chase_obs)
    Process.delete(:day_one_press)
    s = trace(s, fight_edge_line("fight start", s, c0))
    s = fight_loop(s, guid, started + fight_budget(s), 0, until)
    s = flush_press(s, guid)
    s = trace(s, fight_edge_line("fight end", s, creature(s, guid)))
    secs = div(now_ms() - started, 1000)
    s = %{s | report: Report.count(s.report, :fight_seconds, secs)}

    s =
      fight_diagnosis(
        s,
        c0,
        creature(s, guid),
        secs,
        Map.get(s.report.counters, :casts, 0) - casts0,
        until
      )

    s =
      fight_record(
        s,
        pre,
        c0,
        creature(s, guid),
        secs,
        Map.get(s.report.counters, :casts, 0) - casts0,
        until
      )

    if alive?(creature(s, guid)) do
      %{s | report: Report.count(s.report, :fights_unfinished)}
    else
      # Its pinatas come with the death: take them while still in reach.
      s = %{s | report: Report.count(s.report, :kills)}

      if Enum.any?(s.loot, &(elem(&1, 0) == guid)) do
        vacuum(s)
      else
        {s, _} = Clock.within(:loot, fn -> await(s, &loot_of?(&1, guid), 1_500) end)
        vacuum(s)
      end
    end
  end

  # A fight that does no damage is given up after this long: the target can't
  # be hurt (an object's crystal, a training dummy that heals back), so more
  # casts won't change it. The first runs spent 60 s on each (#129).
  @futile_ms 10_000

  defp futile?(nil), do: false

  defp futile?(c) do
    now = now_ms()
    health = c.entity.health
    max = Map.get(c.entity, :max_health) || 0
    {anchor, since} = Process.get(:day_one_fight_hp, {health, now})
    {verdict, anchor, since} = futile_step(anchor, since, health, max, now)
    Process.put(:day_one_fight_hp, {anchor, since})
    verdict == :futile
  end

  # The futility window (`futile_step/5`): a target that loses less than `@futile_fraction` of its
  # maximum health in `@futile_ms` is futile. Compared with the maximum, not with "any change": a
  # 100 M-health quest giver (Victor Lazarin, 24937, drill d06) took 12,609 damage a minute and
  # changed every second, so the old rule never fired and each fight ran its full 60 s (1150 s of
  # the 1200 s budget went there).
  @futile_fraction 0.01

  @doc false
  # `{:futile | :continue, anchor, since}`: `anchor` is the health the window started at, `since`
  # when. A change of at least the threshold (or any change when the maximum is unknown) restarts it.
  def futile_step(anchor, since, health, max, now) do
    threshold = if is_number(max) and max > 0, do: max(1, round(max * @futile_fraction)), else: 1

    cond do
      abs(anchor - health) >= threshold -> {:continue, health, now}
      now - since > @futile_ms -> {:futile, anchor, since}
      true -> {:continue, anchor, since}
    end
  end

  # A fight ended by `futile?/1` proves the target can't be hurt only when the bot stood within
  # `@fight_reach` of it for (nearly) the whole `@futile_ms` and pressed at least `@futile_casts`
  # abilities; otherwise the fight is `:unproven`. Before, one such fight put the creature in `futile`
  # for the rest of the run: a Vulcarrion 47 m off on its patrol after 2 casts ("Roan Killers" 3912), a
  # Site 14 Augmentor beside the bot after 1 cast ("Spawned Out" 4987) and the summoned Moodie right
  # after the bot's death ("Relic Calling" 6663) were all killable (killed in other fights of the same
  # runs), and the objectives that needed them ended in 0 s (round of 2026-10-25).
  @fight_reach 5.0
  @futile_casts 3

  @doc false
  # `:futile` or `:unproven` for a fight ended by `futile?/1`: `casts` pressed in the fight, the target
  # within reach for the last `in_reach_ms`.
  def futile_verdict(casts, in_reach_ms) do
    if casts >= @futile_casts and in_reach_ms >= @futile_ms - 1_000, do: :futile, else: :unproven
  end

  # How a fight ended: `:killed`, `:died`, `:goal` (`until` met), `:futile` or `:unproven` (no damage
  # for `@futile_ms`, see `futile_verdict/2`), `:timeout`.
  defp fight_outcome(s, c1, casts, until) do
    cond do
      not alive?(c1) -> :killed
      dead?(s) -> :died
      is_function(until, 1) and until.(s) -> :goal
      futile?(c1) -> futile_verdict(casts, now_ms() - Process.get(:day_one_fight_out_at, now_ms()))
      true -> :timeout
    end
  end

  # A unit to leave alone for a while after a fight that did it no damage: the next target is another
  # unit of its kind, and this one is fought again once the time has run.
  @avoid_unit_ms 120_000

  defp avoid_unit(s, guid),
    do: %{s | avoid_units: Map.put(s.avoid_units, guid, now_ms() + @avoid_unit_ms)}

  defp avoided?(s, guid) do
    case Map.get(s.avoid_units, guid) do
      nil -> false
      until -> until > now_ms()
    end
  end

  # A fight in reach that did the target no damage: the unit is left alone for a while, and its kind
  # is not fought again after the second such fight (an object's crystal that can't be hurt).
  defp futile_fight(s, c) do
    id = c.entity.creature_id
    n = Map.get(s.futile_fights, id, 0) + 1
    s = %{avoid_unit(s, c.entity.guid) | futile_fights: Map.put(s.futile_fights, id, n)}
    if n >= 2, do: %{s | futile: MapSet.put(s.futile, id)}, else: s
  end

  # Our hits show as immune on a target that casts, and our interrupt is recharging: the clock
  # above stands still until it is ready (bez-h1e7). A player reads the Sim-Turret's tooltip
  # ("protected from damage unless it is interrupted while charging") and waits for the next
  # charge with the interrupt ready; Kick recharges in 20 s, Crush in 35 s. Before, the second
  # turret, fought while the interrupt spent on the first recharged, took nothing for ten seconds
  # and was written off as a target that can't be hurt, and its objective with it.
  defp hold_futile_clock(s, c) do
    seen = Process.get(:day_one_fight_seen, %{})
    now = now_ms()

    # Out of reach the bot is still closing on the target (a chase; the walk to it is not a fight that
    # did nothing): the clock stands still, and the fight's own budget bounds the chase.
    with false <- press_ready?(s.position, c.entity.position, press_reach(s)),
         {health, _} <- Process.get(:day_one_fight_hp) do
      Process.put(:day_one_fight_hp, {health, now})
    end

    recharging? =
      Enum.any?(slotted(s), fn {i, kind} -> kind == :interrupt and Map.get(s.ready_at, i, now) > now end)

    with %{guid: guid, immune: true, cast: true} <- seen,
         true <- c.entity.guid == guid and recharging?,
         {health, _} <- Process.get(:day_one_fight_hp) do
      Process.put(:day_one_fight_hp, {health, now})
    end

    s
  end

  # What the fight's target has shown: our hits on it immune (CombatLogImmune), a cast of its own.
  defp fight_seen(key, guid) do
    case Process.get(:day_one_fight_seen) do
      %{guid: ^guid} = seen -> Process.put(:day_one_fight_seen, Map.put(seen, key, true))
      _ -> nil
    end
  end

  # The state a fight starts in: ours (health, how worn the equipment is) and the
  # creatures already fighting around the target (its pack).
  defp fight_pre(s, c0) do
    me = me(s)

    items =
      safe(fn -> BezgelorDb.Inventory.get_items(s.character_id, :equipped) end) || []

    durable = for i <- items, is_number(Map.get(i, :durability)), do: i.durability

    others =
      if c0 do
        s
        |> creatures_near(c0.entity.position, 15)
        |> Enum.count(fn c ->
          c.entity.guid != c0.entity.guid and alive?(c) and BezgelorCore.AI.in_combat?(c.ai)
        end)
      else
        0
      end

    %{
      hp: me && me.health,
      max_hp: me && me.max_health,
      broken: Enum.count(durable, &(&1 <= 0)),
      pieces: length(durable),
      durability: if(durable == [], do: nil, else: round(Enum.sum(durable) / length(durable))),
      pack: others
    }
  end

  # What the server answered to the fight's presses: the refusals by code and the spells started
  # (a fight with presses and no damage is told apart by these: refused for a resource, or cast
  # and without effect).
  defp fight_answers(s) do
    before = Process.get(:day_one_fight_counters, %{})

    delta =
      for {k, n} <- s.report.counters,
          is_atom(k),
          name = Atom.to_string(k),
          String.starts_with?(name, "cast_refused_") or name == "spells_started",
          d = n - Map.get(before, k, 0),
          d > 0,
          do: "#{name} #{d}"

    "server answers: " <> if(delta == [], do: "none", else: Enum.join(Enum.sort(delta), ", "))
  end

  # One record per fight (the cause analysis of #129's follow-up: time to kill,
  # damage taken and what the fight started with, per class and creature level).
  defp fight_record(s, pre, c0, c1, secs, casts, until) do
    if c0 == nil do
      s
    else
      outcome = fight_outcome(s, c1, casts, until)
      me = me(s)
      hp0 = c0.entity.health
      hp1 = if c1, do: c1.entity.health, else: 0

      record = %{
        at_s: round((now_ms() - s.started_ms) / 1000),
        player_level: s.level,
        creature: c0.entity.creature_id,
        creature_level: c0.entity.level,
        creature_hp: c0.entity.max_health,
        outcome: outcome,
        secs: secs,
        casts: casts,
        dealt: max(hp0 - max(hp1, 0), 0),
        hp_before: pre.hp,
        max_hp: pre.max_hp,
        hp_after: me && me.health,
        broken: pre.broken,
        pieces: pre.pieces,
        durability: pre.durability,
        pack: pre.pack
      }

      s = %{s | report: Report.fight(s.report, record)}
      avoid_killer(s, c0, outcome)
    end
  end

  # Version 2: what has killed us twice (the [GROUP 2+] elites of the WANTED quests, alone) is left
  # alone, as the futile targets are: the objective is given up for the time being, not fought to
  # a sixth death.
  defp avoid_killer(s, c0, :died) do
    if v2?(s) do
      id = c0.entity.creature_id
      n = Map.get(s.killed_by, id, 0) + 1
      s = %{s | killed_by: Map.put(s.killed_by, id, n)}

      if n >= 2 do
        s = %{
          s
          | futile: MapSet.put(s.futile, id),
            report: Report.count(s.report, :creatures_avoided)
        }

        note(
          s,
          "avoiding creature #{id} #{inspect(Knowledge.creature_name(id))} (L#{c0.entity.level}, #{c0.entity.max_health} health): it has killed us twice"
        )
      else
        s
      end
    else
      s
    end
  end

  defp avoid_killer(s, _c0, _outcome), do: s

  # Why fights end as they do (#129): counted by outcome with their seconds, and the
  # first unfinished ones described (creature, its health, ours, casts, seconds).
  defp fight_diagnosis(s, c0, c1, secs, casts, until) do
    outcome = fight_outcome(s, c1, casts, until)

    s = %{
      s
      | report:
          s.report
          |> Report.count(:"fights_#{outcome}")
          |> Report.count(:"fight_secs_#{outcome}", secs)
    }

    # Not hurt at all in the whole fight: a target that can't be (an object's crystal,
    # an unattackable quest target). The first runs fought the same crystal 40 times. The unit is
    # left alone for a while, its kind for good after a second such fight (`futile_fight/2`); after
    # an unproven one (out of reach, hardly a cast) only the unit, for a while.
    dummy? = c0 != nil and c0.entity.creature_id in BezgelorWorld.Scripts.CombatTrainingRoom.dummies()

    s =
      cond do
        outcome == :futile and c0 != nil and c1 != nil and c0.entity.health == c1.entity.health and not dummy? ->
          futile_fight(s, c0)

        outcome == :unproven and c0 != nil and not dummy? ->
          avoid_unit(s, c0.entity.guid)

        true ->
          s
      end

    if outcome in [:timeout, :died, :futile, :unproven] and Map.get(s.report.counters, :fight_notes, 0) < 40 and
         c0 != nil do
      hp = fn c -> if c, do: "#{c.entity.health}/#{c.entity.max_health}", else: "gone" end
      me = me(s)

      s = %{s | report: Report.count(s.report, :fight_notes)}

      note(
        s,
        "fight #{outcome}: creature #{c0.entity.creature_id} #{inspect(Knowledge.creature_name(c0.entity.creature_id))} L#{c0.entity.level} hp #{hp.(c0)} -> #{hp.(c1)} " <>
          "after #{secs} s, #{casts} casts; we #{(me && "#{me.health}/#{me.max_health}") || "?"}; distance #{round(Knowledge.distance(s.position, c0.entity.position))}; " <>
          "ai #{inspect(c1 && c1.ai && Map.get(c1.ai, :state))}, faction #{inspect(c1 && c1.entity.faction)}, flags #{inspect(c1 && Map.get(c1, :script_flags))}, " <>
          "shield #{inspect(c1 && Map.get(c1.entity, :shield))}; #{fight_answers(s)}; seen #{inspect(Process.get(:day_one_fight_seen))}; " <>
          "we at #{inspect(me && me.position)} rotation #{inspect(me && me.rotation)}, it at #{inspect(c1 && c1.entity.position)} rotation #{inspect(c1 && c1.entity.rotation)}, exact distance #{Float.round(Knowledge.distance(s.position, c0.entity.position) * 1.0, 2)}; " <>
          "spell packets (last #{@ring_size}): #{fight_ring(Process.get(:day_one_fight_started, 0))}"
      )
    else
      s
    end
  end

  defp loot_of?({:server_loot_notify, <<owner::little-32, _::bits>>}, guid), do: owner == guid
  defp loot_of?(_, _), do: false

  defp fight_budget(_s), do: 60_000

  defp fight_loop(s, guid, deadline, n, until) do
    c = creature(s, guid)
    s = settle_world_change(s)
    if casting?(c), do: fight_seen(:cast, guid)
    s = if v2?(s) and c != nil, do: hold_futile_clock(s, c), else: s

    cond do
      not alive?(c) ->
        s

      now_ms() > deadline ->
        s

      dead?(s) ->
        s

      is_function(until, 1) and until.(s) ->
        s

      futile?(c) ->
        s

      true ->
        target = c.entity.position
        reach = press_reach(s)
        stand = stand_of(reach)

        # Only move when the target got away (moving cancels a Stationary, 0x40, cast): from beyond
        # the stand distance, and not for a ranged press already within its range.
        s =
          if Knowledge.distance(s.position, target) > max(4.5, stand + 1.0),
            do: chase(s, guid, target, stand),
            else: s

        s = back_off(s, target, stand)

        # The walk takes seconds, and a patrolling target keeps moving meanwhile: the press is judged
        # on where it stands now, not where the walk began (Site 14 Augmentor 21534, 4987: a target
        # 105 m off at its fight's start, pressed at from where it had walked away).
        target = creature_position(s, guid, target)

        if press_ready?(s.position, target, reach) do
          s = if v2?(s), do: face_target(s, target), else: s
          mark = s.pkt_seq
          seq = s.seq
          s = rotation_cast(s, guid, n)
          {s, _} = pump(s, 250)
          s = note_press(s, guid, mark, seq)
          fight_loop(s, guid, deadline, n + 1, until)
        else
          # Out of reach: no press (it could not hit), the next pass walks to the target's current place.
          Process.put(:day_one_fight_out_at, now_ms())
          {s, _} = pump(s, 250)
          fight_loop(s, guid, deadline, n + 1, until)
        end
    end
  end

  # A telegraphed cone starts `param00` (about 3 m) out from the caster, less half the caster's radius, and
  # takes nothing nearer (`BezgelorCore.Telegraph`, ported as the client draws it; a rectangle takes the
  # unit at the caster's feet). A player can stand inside a creature (units do not collide), and then the
  # cones miss it while the rectangles hit: Biting Boulders (quest 3904, objective 8973) died at a tenth
  # of the damage rate to a bot standing 0.1 m from them (a walk to the place the creature had left, as
  # it ran to meet the bot). A player steps back; so does the bot, at most @max_backoffs times a fight
  # (a melee creature follows, and the fight must not become a chase).
  @too_close_m 2.0
  @max_backoffs 3

  defp back_off(s, target, stand) do
    n = Process.get(:day_one_fight_backoffs, 0)
    to = back_off_point(s.position, target, min(stand, 2.5), @too_close_m)

    if n < @max_backoffs and to != nil do
      Process.put(:day_one_fight_backoffs, n + 1)
      s = trace(s, "fight back off #{n + 1}: #{round1(Knowledge.distance(s.position, target))} m from the target")
      move_to(s, to, target)
    else
      s
    end
  end

  @doc false
  # The point `stand` m from `target` on the side `from` is on (the +x side when it is on the target),
  # when `from` is nearer than `too_close` m; else nil. Horizontal, at `from`'s height.
  def back_off_point({fx, fy, fz}, {tx, _ty, tz}, stand, too_close) do
    dx = fx - tx
    dz = fz - tz
    d = :math.sqrt(dx * dx + dz * dz)

    cond do
      d >= too_close -> nil
      d < 0.01 -> {tx + stand, fy, tz}
      true -> {tx + dx / d * stand, fy, tz + dz / d * stand}
    end
  end

  # One walk toward a fight's target, to `stand` m from where it stands now. The first
  # @chase_trace_max walks of a fight are traced: the distance to the target, and how far the walk
  # took the bot in how long (a chase that closes too slowly shows here).
  @chase_trace_max 10

  # A chase walks in short steps (a patrolling target covers 90 m in the 10 s one walk took, and the
  # walk was aimed at where it had been). Each step is at most @chase_step_m, aimed at where the target
  # will be after the walk (its speed from the last chase, `chase_velocity/2`, at most @chase_lead_s).
  @chase_step_m 12.0
  @chase_lead_s 3.0

  defp chase(s, guid, target, stand) do
    before = s.position
    started = now_ms()
    now = now_ms()
    prev = Process.get(:day_one_chase_obs)
    Process.put(:day_one_chase_obs, {now, target})
    velocity = chase_velocity(prev, {now, target})
    run = BezgelorProtocol.TrustChecks.movement().run_speed
    secs = min(Knowledge.distance(s.position, target) / run, @chase_lead_s)
    aim = lead_point(target, velocity, secs)
    s = move_to(s, chase_step(s.position, aim, stand, @chase_step_m), target)
    n = Process.get(:day_one_fight_chases, 0)
    Process.put(:day_one_fight_chases, n + 1)

    if n < @chase_trace_max do
      speed = if velocity, do: round1(vector_length(velocity)), else: 0.0

      trace(
        s,
        "fight chase #{n + 1} at #{guid}: target #{inspect(round_pos(target))}, #{round1(Knowledge.distance(before, target))} m off, " <>
          "moving #{speed} m/s; walked #{round1(Knowledge.distance(before, s.position))} m in #{now_ms() - started} ms; " <>
          "we at #{inspect(round_pos(s.position))}"
      )
    else
      s
    end
  end

  @doc false
  # The velocity (m/s, per axis) of a target from its last two positions `{ms, position}`, or nil when
  # there is no earlier one, the gap is over 5 s, or the speed is over 15 m/s (a teleport, not a walk).
  def chase_velocity({t0, p0}, {t1, p1}) when t1 > t0 and t1 - t0 <= 5_000 do
    dt = (t1 - t0) / 1000

    v =
      Tuple.to_list(p1) |> Enum.zip(Tuple.to_list(p0)) |> Enum.map(fn {a, b} -> (a - b) / dt end)

    v = List.to_tuple(v)
    if vector_length(v) > 15.0, do: nil, else: v
  end

  def chase_velocity(_prev, _now), do: nil

  defp vector_length(v),
    do: :math.sqrt(v |> Tuple.to_list() |> Enum.map(&(&1 * &1)) |> Enum.sum())

  @doc false
  # Where the target will be `secs` from now at `velocity` (nil: where it is).
  def lead_point(pos, nil, _secs), do: pos

  def lead_point({x, y, z}, {vx, vy, vz}, secs), do: {x + vx * secs, y + vy * secs, z + vz * secs}

  @doc false
  # The point a chase step walks to: along the way to `aim`, at most `max_step` m, stopping `stand` m short.
  def chase_step(from, aim, stand, max_step) do
    d = Knowledge.distance(from, aim)

    if d <= stand do
      from
    else
      f = min(d - stand, max_step) / d
      {fx, fy, fz} = from
      {ax, ay, az} = aim
      {fx + (ax - fx) * f, fy + (ay - fy) * f, fz + (az - fz) * f}
    end
  end

  @doc false
  # Whether a fight's target is near enough for a press to reach it: a press at a target out of reach
  # is a press that cannot hit (the server refuses or hits nothing), so the bot chases instead.
  def press_ready?(from, target, reach \\ @fight_reach),
    do: Knowledge.distance(from, target) <= reach

  @doc false
  # The reach of the fight's presses: the longest range of the class's damage abilities (a ranged
  # class presses from inside its range, as a player does), never less than the melee reach.
  def press_reach_of(ranges), do: Enum.max([@fight_reach | ranges])

  @doc false
  # Where to stand to press from: a ranged ability from 5 m inside its range (`spell_reach/1`'s rule),
  # a melee one beside the target.
  def stand_of(reach) when reach > 7.5, do: reach - 5.0
  def stand_of(_reach), do: 2.5

  # The longest range among the damage abilities slotted now (see `press_reach_of/1`).
  defp press_reach(s) do
    ranges =
      for {i, :damage} <- slotted(s),
          {:ok, spell4} <- [BezgelorData.Store.get_spell4_for_tier(Enum.at(s.abilities, i), 1)],
          is_number(Map.get(spell4, :max_range)),
          do: spell4.max_range / 1

    press_reach_of(ranges)
  end

  # Where the fight's target stands now in the bot's record (it moves while the bot walks), else `default`.
  defp creature_position(s, guid, default) do
    case creature(s, guid) do
      %{entity: %{position: p}} when is_tuple(p) -> p
      _ -> default
    end
  end

  # DAY_ONE_TRACE, per press of a fight (the first @press_trace_max of each): the target's ai state and
  # evading?, its distance, the spell4 the press started and whether the ServerSpellGo of that press
  # listed the target as a hit. A press's line is written when the next press (or the fight's end)
  # comes, so the go packets that arrive after its 250 ms pump still count. Trace only.
  @press_trace_max 20

  defp note_press(s, guid, mark, seq) do
    s = flush_press(s, guid)
    presses = Process.get(:day_one_fight_presses, 0)

    if s.seq != seq and presses < @press_trace_max do
      c = creature(s, guid)
      Process.put(:day_one_fight_presses, presses + 1)

      Process.put(:day_one_press, %{
        n: presses + 1,
        mark: mark,
        seq: seq,
        guid: guid,
        ai_state: c && c.ai && Map.get(c.ai, :state),
        distance: c && round1(Knowledge.distance(s.position, c.entity.position))
      })
    end

    s
  end

  defp flush_press(s, guid) do
    case Process.delete(:day_one_press) do
      nil ->
        s

      p ->
        packets =
          s.recent
          |> Enum.filter(fn {n, _op, _data} -> n > p.mark end)
          |> Enum.reverse()
          |> Enum.map(fn {_n, op, data} -> {op, data} end)

        t = cast_trace_of(packets, s.guid, p.seq)

        trace(
          s,
          press_trace(%{
            n: p.n,
            ai_state: p.ai_state,
            distance: p.distance,
            spell4: List.first(t.spells),
            hit?: guid in t.hits
          })
        )
    end
  end

  @doc false
  # The line for one press (`n` is its number in the fight, `ai_state` the target's at the press).
  def press_trace(%{n: n, ai_state: state, distance: distance, spell4: spell4, hit?: hit?}) do
    "fight press #{n}: ai #{inspect(state)}, evading? #{state == :evade}, distance #{distance || "?"}, " <>
      "spell4 #{spell4 || "none"}, hit #{hit?}"
  end

  defp round1(d), do: Float.round(d * 1.0, 1)

  # Where the target stood at a fight's start or end, and where the bot stood then.
  defp fight_edge_line(label, s, c) do
    case c do
      %{entity: e} = unit ->
        "#{label}: target #{e.creature_id} guid #{e.guid} at #{inspect(round_pos(e.position))} " <>
          "ai #{inspect(unit.ai && Map.get(unit.ai, :state))}, distance #{round1(Knowledge.distance(s.position, e.position))}; " <>
          "we at #{inspect(round_pos(s.position))}"

      _ ->
        "#{label}: target gone; we at #{inspect(round_pos(s.position))}"
    end
  end

  # Dead: the resurrection offer comes with ServerResurrectionShow (answered in
  # handle_packet); wait for it to take. Without this a dead bot spent each of
  # its next fights ending at once (30 in the same second in the first run).
  # Long enough for the Holo-Crypt: the bot waits up to @wake_wait_ms at the body first.
  defp await_alive(s, waited \\ 0) do
    # The Holo-Crypt wake is a full world change: until the bot has entered the world again its
    # unit is in no zone, so it reads as not dead, and everything it sends is dropped.
    s = settle_world_change(s)

    # The misses counted just before a death were the bot going down, not the units: they are
    # taken back, so the units get their attempts again once the bot is up.
    s =
      if waited == 0 and dead?(s) do
        now = now_ms()
        %{s | used_units: Map.new(s.used_units, fn {k, units} -> {k, forgive_recent_misses(units, now)} end)}
      else
        s
      end

    if dead?(s) and waited < 90_000 and now_ms() < s.deadline_ms + 60_000 do
      {s, _} = Clock.within(:recover, fn -> pump(s, 500) end)
      await_alive(s, waited + 500)
    else
      if waited > 0 do
        state = if dead?(s), do: "still dead", else: "alive"
        note(s, "death: #{state} after #{div(waited, 1000)} s of waiting")
      else
        s
      end
    end
  end

  defp dead?(s) do
    case me(s) do
      %{health: h} when h <= 0 -> true
      %{is_dead: true} -> true
      _ -> false
    end
  end

  # Press the next ability of the action set (round robin); the default attack in between.
  defp rotation_cast(s, guid, n) do
    if v2?(s), do: rotation_cast_v2(s, guid, n), else: rotation_cast_basic(s, guid, n)
  end

  defp rotation_cast_basic(s, guid, n) do
    slotted =
      for base <- s.las, i = Enum.find_index(s.abilities, &(&1 == base)), i != nil, do: i

    slotted =
      if slotted == [], do: Enum.to_list(0..(min(length(s.abilities), 4) - 1)//1), else: slotted

    now = now_ms()
    ready = Enum.filter(slotted, &(Map.get(s.ready_at, &1, now) <= now))
    ready = if is_integer(s.busy_until) and now < s.busy_until, do: [], else: ready

    case ready do
      [] when slotted == [] ->
        send_msg(s, :client_cast_default_attack, Wire.default_attack())

      [] ->
        s

      _ ->
        cast(s, Enum.at(ready, rem(n, length(ready))), guid)
    end
  end

  # -- the player's habits (bot version 2) ------------------------------------------------------
  #
  # The first strict runs (#129) pressed every slotted ability in turn, heals and shields
  # included, fought on at half health after each death and never rested between kills of
  # one objective or repaired the equipment that every death wears down (Durability: 5% a
  # death, a broken item gives no stats). Version 2 plays as a person does: damage
  # abilities in turn, a heal below half health and a shield below three quarters, rest
  # to nearly full health before the next fight (and fight whatever attacks meanwhile),
  # repair at a vendor when the equipment is worn. `DAY_ONE_BOT=basic` runs version 1.

  defp v2?(s), do: Map.get(s.config, :bot, :v2) == :v2

  # Face the target before casting: the narrow telegraphs (Telekinetic Strike's rectangle, Quick
  # Draw's long cone) are placed along the caster's facing, so a creature that circles us is
  # missed. A turn on the spot doesn't interrupt a cast (Caster.moved).
  defp face_target(s, target), do: move_to(s, s.position, target)

  # What an ability does, from its Spell4Effects (proxies followed): :interrupt (a CCStateSet 4 of
  # a state that stops a cast, `BezgelorWorld.Spell.InterruptArmor.interrupt?/1`: every class's
  # first-level interrupt, Kick, Zap, Crush, Paralytic Surge, Stagger, Gate), :heal (Heal 10 that
  # reaches the caster), :support (a heal that reaches only the telegraph, see `heal_reaches_caster?/1`:
  # pressed by no rule of the bot), :shield (Absorption 29), else :damage (attacks and everything else).
  defp ability_kind(base) do
    key = {:day_one_kind, base}

    case Process.get(key) do
      nil ->
        kind = compute_kind(base)
        Process.put(key, kind)
        kind

      kind ->
        kind
    end
  end

  @doc false
  def ability_kind_of(base), do: ability_kind(base)

  defp compute_kind(base) do
    case BezgelorData.Store.get_spell4_for_tier(base, 1) do
      {:ok, spell4} ->
        types = effect_types(spell4.id, 0)

        cond do
          Enum.any?(types, &match?({:cc, _}, &1)) -> :interrupt
          Enum.any?(types, &(&1 in [8, 12, 33])) -> :damage
          10 in types and heal_reaches_caster?(spell4.id) -> :heal
          10 in types -> :support
          29 in types -> :shield
          true -> :damage
        end

      _ ->
        :damage
    end
  end

  # Whether a heal of the spell reaches its caster: an own Heal row aimed at the caster (targetFlags 1)
  # or at the primary target (2), which the bot names as itself. A heal aimed only at the telegraph
  # (4) never does: NexusForever's SearchCheckTelegraph skips the caster, and so does
  # Caster.select_targets. Runic Healing (23012, a cone 25 m long in front of the caster)
  # heals the allies in that cone and nobody when the bot is alone. A spell whose heal rows are not
  # its own (a threshold stage, a proxy) is taken to reach.
  defp heal_reaches_caster?(spell4_id) do
    flags =
      for ef <- BezgelorData.Store.get_spell4_effects(spell4_id),
          Map.get(ef, :effectType) == 10,
          do: Map.get(ef, :targetFlags) || 0

    flags == [] or Enum.any?(flags, &(Bitwise.band(&1, 0x3) != 0))
  end

  defp effect_types(spell4_id, depth) do
    # A charged ability's stages are other spells (Spell4Thresholds: Vitality Burst heals in its C1).
    staged =
      if depth < 3,
        do:
          Enum.flat_map(
            BezgelorData.Store.get_spell4_thresholds(spell4_id),
            &effect_types(&1.spell4IdToCast, depth + 1)
          ),
        else: []

    staged ++ own_effect_types(spell4_id, depth)
  end

  defp own_effect_types(spell4_id, depth) do
    for ef <- BezgelorData.Store.get_spell4_effects(spell4_id), reduce: [] do
      acc ->
        case Map.get(ef, :effectType) do
          26 when depth < 3 ->
            sub =
              case Map.get(ef, :dataBits08, 0) do
                1 ->
                  case BezgelorData.Store.get_spell4_for_tier(Map.get(ef, :dataBits00, 0), 1) do
                    {:ok, sp} -> sp.id
                    _ -> nil
                  end

                _ ->
                  Map.get(ef, :dataBits00, 0)
              end

            acc ++ if(sub, do: effect_types(sub, depth + 1), else: [])

          # CCStateSet: its state (dataBits00; absent in the table when it is 0, Stun).
          4 ->
            cc = Map.get(ef, :dataBits00) || 0
            acc ++ [4 | if(BezgelorWorld.Spell.InterruptArmor.interrupt?(cc), do: [{:cc, cc}], else: [])]

          type ->
            acc ++ [type]
        end
    end
  end

  defp hp_fraction(s) do
    case me(s) do
      %{health: h, max_health: m} when is_integer(m) and m > 0 -> h / m
      _ -> 1.0
    end
  end

  # The slotted abilities as {bag index, kind}.
  defp slotted(s) do
    for base <- s.las,
        i = Enum.find_index(s.abilities, &(&1 == base)),
        i != nil,
        do: {i, ability_kind(base)}
  end

  # The unit's cast bar is up (a cast of its own with a cast time).
  defp casting?(%{casting_until: until}) when is_integer(until), do: until > now_ms()
  defp casting?(_), do: false

  # An interrupt is kept for the target's cast, as a player keeps it (its 20-35 s cooldown spent
  # on a hit leaves nothing for the cast that matters), and pressed as soon as the cast bar is up
  # (bez-h1e7: the Sim-Turrets of the New Player Experience can be hurt only once interrupted
  # mid-charge).
  defp rotation_cast_v2(s, guid, n) do
    slotted = slotted(s)
    now = now_ms()
    ready = Enum.filter(slotted, fn {i, _} -> Map.get(s.ready_at, i, now) <= now end)
    busy? = is_integer(s.busy_until) and now < s.busy_until
    hp = hp_fraction(s)
    of_kind = fn kind -> for {i, ^kind} <- ready, do: i end

    cond do
      slotted == [] ->
        send_msg(s, :client_cast_default_attack, Wire.default_attack())

      busy? ->
        s

      of_kind.(:interrupt) != [] and casting?(creature(s, guid)) ->
        s = cast(s, hd(of_kind.(:interrupt)), guid)
        %{s | report: Report.count(s.report, :interrupts_cast)}

      hp < 0.5 and of_kind.(:heal) != [] ->
        s = cast(s, hd(of_kind.(:heal)), s.guid)
        %{s | report: Report.count(s.report, :heals_cast)}

      hp < 0.75 and of_kind.(:shield) != [] ->
        s = cast(s, hd(of_kind.(:shield)), s.guid)
        %{s | report: Report.count(s.report, :shields_cast)}

      of_kind.(:damage) != [] ->
        damage = of_kind.(:damage)
        cast(s, Enum.at(damage, rem(n, length(damage))), guid)

      true ->
        s
    end
  end

  # Before a fight: rest to nearly full health (the fight starts anyway when something
  # attacks meanwhile), then the target is the nearest creature already fighting us.
  defp prepare_fight(s, c) do
    s = s |> retreat_after_wake() |> rest_up() |> note_safe_place()

    case attacker_of_mine(s) do
      nil -> {s, c}
      other -> {s, other}
    end
  end

  # Woke beside the pack: leave at once for the last place that was quiet (a person runs).
  # Only while still where we woke (within the 30 a pack is looked for in): a Soldier who
  # died in one holdout and walked on to the next was sent back to the last quiet place by
  # the next fight, out of the second holdout's area as its first wave came (FailLeaveArea,
  # bez-450).
  defp retreat_after_wake(%{woke: {world, {_, _, _} = at}, safe_pos: {_, _, _} = safe} = s)
       when world == s.world and is_tuple(s.position) do
    s = %{s | woke: false}

    cond do
      Knowledge.distance(s.position, at) > 30 ->
        s

      Knowledge.distance(s.position, safe) > 20 ->
        s = %{s | report: Report.count(s.report, :retreats)}
        Clock.within(:recover, fn -> travel(s, s.world, safe) end)

      true ->
        %{s | report: Report.count(s.report, :retreats)}
    end
  end

  defp retreat_after_wake(s), do: %{s | woke: false}

  # Remember where we stand when no hostile creature is within 30 of us.
  defp note_safe_place(s) do
    if hostile_near?(s, s.position, 30), do: s, else: %{s | safe_pos: s.position}
  end

  defp hostile_near?(s, position, range) do
    s
    |> creatures_near(position, range)
    |> Enum.any?(fn c -> alive?(c) and attackable_by_me?(s, c) end)
  end

  defp attackable_by_me?(s, c),
    do: BezgelorWorld.Faction.can_attack?(s.config.faction, c.entity.faction)

  # How many other live hostile creatures stand within 18 of `c` (its pack: walking up to it
  # wakes them too). `all` is the creatures around.
  defp pack_size(s, all, c) do
    Enum.count(all, fn o ->
      o.entity.guid != c.entity.guid and alive?(o) and attackable_by_me?(s, o) and
        Knowledge.distance(o.entity.position, c.entity.position) <= 18
    end)
  end

  # Targets by pack size (a lone creature first, a pack of 1 next, bigger packs last), then distance.
  defp pull_order(s, all, candidates) do
    Enum.sort_by(candidates, fn c ->
      bucket =
        case pack_size(s, all, c) do
          0 -> 0
          1 -> 1
          n when n <= 3 -> 2
          _ -> 3
        end

      {bucket, Knowledge.distance(c.entity.position, s.position)}
    end)
  end

  # Wake Here (at the body with half the health) once no hostile creature is left beside the
  # body, else the Holo-Crypt after 40 s. Waking at once beside the pack that just won was most of
  # the first strict runs' deaths (a death every few seconds, each wearing the equipment down).
  @wake_wait_ms 40_000

  # ClientResurrectAccept options (BezgelorWorld.Death flags).
  @rez_wake_here 0x01
  @rez_holocrypt 0x02

  defp maybe_wake(%{rez_since: nil} = s), do: s

  defp maybe_wake(s) do
    waited = now_ms() - s.rez_since

    cond do
      # Nothing hostile left beside the body: Wake Here, half the health, on the spot.
      not hostile_near_body?(s) ->
        s = %{s | rez_since: nil, woke: {s.world, s.position}}
        s = note(s, "death: Wake Here after #{div(waited, 1000)} s at the body")
        send_msg(s, :client_resurrect_accept, Wire.resurrect_accept(s.guid, @rez_wake_here))

      # Still something hostile there after the wait: the Holo-Crypt, away from it. Waking at the
      # body beside a creature that had only gone home to its spawn, at half health, was a death
      # every ten seconds (a level 4 spellslinger and a Skeech Shaman, 2026-10-18).
      waited >= @wake_wait_ms ->
        s = %{
          s
          | rez_since: nil,
            woke: {s.world, s.position},
            report: Report.count(s.report, :holocrypt_wakes)
        }

        s =
          note(
            s,
            "death: Holo-Crypt after #{div(waited, 1000)} s, hostile creatures still near the body"
          )
        send_msg(s, :client_resurrect_accept, Wire.resurrect_accept(s.guid, @rez_holocrypt))

      true ->
        s
    end
  end

  # Any live hostile creature near the body, fighting or not: one that went home to a spawn this
  # close pulls the player again as soon as they stand up.
  defp hostile_near_body?(s), do: hostile_near?(s, s.position, 30)

  @rest_below 0.7
  @rest_until 0.92

  # Each rest is noted with its health, its length and why it stopped, so the time a
  # character spends getting its health back can be split by cause in a report.
  defp rest_up(s) do
    if hp_fraction(s) < @rest_below and not dead?(s) do
      hp0 = hp_fraction(s)
      started = now_ms()
      {s, why} = Clock.within(:recover, fn -> rest_loop(s, hp0, 0) end)
      secs = div(now_ms() - started, 1000)
      s = note(s, "rest #{pct(hp0)} to #{pct(hp_fraction(s))} in #{secs} s, stopped: #{why}")

      # A long rest that gained nothing: say why the zone keeps us from regenerating.
      if why == :cap_90_s and hp_fraction(s) - hp0 < 0.01,
        do: note(s, "rest stalled: " <> regen_diagnosis(s)),
        else: s
    else
      s
    end
  end

  # What stops out-of-combat regeneration, read from the zone: the combat set, the
  # ghost, the health values, and every creature holding us on its threat list.
  defp regen_diagnosis(s) do
    case safe(fn -> :sys.get_state(Instance.via_tuple(s.world, s.instance), 5_000) end) do
      %{players_in_combat: in_combat, zone_creatures: zc, entities: entities, player_info: infos} ->
        me = Map.get(entities, s.guid)
        info = Map.get(infos, s.guid) || %{}
        my_pos = me && me.position

        holders =
          for {guid, c} <- zc.creatures,
              is_map_key(c.ai.threat_table, s.guid),
              do: describe_holder(guid, c, my_pos)

        "in combat set #{MapSet.member?(in_combat, s.guid)}, ghost #{Map.get(info, :ghost) != nil}, " <>
          "health #{inspect(me && me.health)}/#{inspect(me && me.max_health)}, " <>
          "#{length(holders)} holding threat on us" <>
          if(holders == [], do: "", else: ": " <> Enum.join(Enum.take(holders, 4), "; "))

      _ ->
        "zone state not readable"
    end
  end

  defp describe_holder(guid, c, my_pos) do
    pos = c.entity.position
    leash = Map.get(c, :leash_position)

    cc =
      for {_, a} <- Map.get(c, :auras, %{}),
          a[:cc_state] != nil,
          do: {a[:cc_state], a[:expires_at]}

    "#{c.entity.creature_id} \"#{Knowledge.creature_name(c.entity.creature_id)}\" guid #{guid} " <>
      "ai #{inspect(c.ai.state)} target #{inspect(c.ai.target_guid)} " <>
      "distance #{if my_pos, do: round(Knowledge.distance(pos, my_pos)), else: "?"} " <>
      "dy #{if my_pos, do: round(elem(pos, 1) - elem(my_pos, 1)), else: "?"} " <>
      "from leash #{if leash, do: round(Knowledge.distance(pos, leash)), else: "nil"} " <>
      "moving #{Map.get(c, :move) != nil} type #{inspect(get_in(c, [Access.key(:spawn_def, %{}), :entity_type]))} " <>
      "flags #{inspect(Map.get(c, :script_flags))} cc #{inspect(cc)} " <>
      "attack #{inspect(get_in(c, [Access.key(:profile, %{}), :spell4_id]))} " <>
      "range #{inspect(get_in(c, [Access.key(:profile, %{}), :range]))}"
  end

  defp rest_loop(s, last, n) do
    hp = hp_fraction(s)

    cond do
      hp >= @rest_until -> {s, :healed}
      n >= 90 -> {s, :cap_90_s}
      dead?(s) -> {s, :dead}
      n > 0 and hp < last - 0.01 -> {s, :hit}
      attacker_of_mine(s) != nil -> {s, :attacker}
      true -> rest_step(s, hp, n)
    end
  end

  defp rest_step(s, hp, n) do
    s = rest_heal(s)
    {s, _} = pump(s, 1_000)
    rest_loop(s, hp, n + 1)
  end

  defp pct(fraction), do: "#{round(fraction * 100)}%"

  # Resting with a heal at hand: the classes that have one cast it (a Focus cost) rather than wait
  # for the 2% a second the body regenerates.
  defp rest_heal(s) do
    now = now_ms()
    busy? = is_integer(s.busy_until) and now < s.busy_until

    ready =
      for base <- s.las,
          i = Enum.find_index(s.abilities, &(&1 == base)),
          i != nil,
          ability_kind(base) == :heal,
          Map.get(s.ready_at, i, now) <= now,
          do: i

    if busy? or ready == [] do
      s
    else
      s = cast(s, hd(ready), s.guid)
      %{s | report: Report.count(s.report, :rest_heals)}
    end
  end

  # A live creature in combat with us, within reach.
  defp attacker_of_mine(s) do
    s
    |> creatures_near(s.position, 30)
    |> Enum.filter(fn c ->
      alive?(c) and BezgelorCore.AI.in_combat?(c.ai) and c.ai.target_guid == s.guid
    end)
    |> Enum.min_by(&Knowledge.distance(&1.entity.position, s.position), fn -> nil end)
  end

  # Equipment worn down by deaths: repair at the nearest vendor of the world, then back.
  @repair_every_ms 120_000

  defp maybe_repair(s) do
    if v2?(s) and (s.repair_at == nil or now_ms() - s.repair_at > @repair_every_ms) and worn?(s),
      do: repair_trip(s),
      else: s
  end

  defp worn?(s) do
    items = safe(fn -> BezgelorDb.Inventory.get_items(s.character_id, :equipped) end) || []
    durable = for i <- items, is_number(Map.get(i, :durability)), do: i.durability
    durable != [] and (Enum.any?(durable, &(&1 <= 0)) or Enum.sum(durable) / length(durable) < 60)
  end

  # Any creature repairs on this server (an empty shop, designed); a person looks for the armorer or a merchant.
  defp repair_vendor?(cid) do
    match?({:ok, _}, BezgelorData.Store.get_entity_vendor(cid)) or
      Regex.match?(
        ~r/armorer|vendor|merchant|trader|quartermaster|weaponsmith|supplier/i,
        to_string(Knowledge.creature_name(cid))
      )
  end

  defp repair_trip(s), do: Clock.within(:housekeeping, fn -> repair_trip_untimed(s) end)

  defp repair_trip_untimed(s) do
    s = %{s | repair_at: now_ms()}
    {world, home} = {s.world, s.position}
    spawns = Knowledge.spawns(world)

    candidates =
      for {cid, list} <- spawns, repair_vendor?(cid), sp <- list, sp.live, do: {cid, sp.position}

    case Enum.min_by(candidates, fn {_, pos} -> Knowledge.distance(pos, home) end, fn -> nil end) do
      nil ->
        note(s, "repair: no vendor in world #{world}")

      {cid, pos} ->
        s = travel(s, world, pos)

        case find_unit(s, cid, pos, 40) do
          nil ->
            note(s, "repair: vendor #{cid} not found at #{inspect(round_pos(pos))}")

          unit ->
            repair_at_vendor(s, cid, unit, world, home)
        end
    end
  end

  # At the vendor's place: only a bot that stands within the server's reach of the unit asks (one killed or
  # blocked on the way is somewhere else, and the server refuses "vendor too far").
  defp repair_at_vendor(s, cid, unit, world, home) do
    cond do
      dead?(s) ->
        note(s, "repair: dead on the way to vendor #{cid}; no request sent")

      not Reach.in_reach?(s.position, unit.entity.position) ->
        s = %{s | report: Report.count(s.report, :repair_not_reached)}

        note(
          s,
          "repair: did not reach vendor #{cid} (#{round(Knowledge.distance(s.position, unit.entity.position))} m away at #{inspect(round_pos(s.position))}); no request sent"
        )

      true ->
        s = send_msg(s, :client_entity_interact, Wire.interact(unit.entity.guid, 0x31))
        {s, _} = await(s, &match?({:server_vendor_items_updated, _}, &1), 3_000)
        s = send_msg(s, :client_repair_items, <<0::little-64, 0::little-64, 0::little-64>>)

        {s, done} =
          await(
            s,
            &(elem(&1, 0) in [
                :server_repair_completed,
                :server_generic_error,
                :server_item_error
              ]),
            3_000
          )

        s = %{
          s
          | report:
              Report.count(
                s.report,
                if(match?({:server_repair_completed, _}, done),
                  do: :repairs,
                  else: :repairs_refused
                )
              )
        }

        s =
          note(
            s,
            "repair at #{inspect(Knowledge.creature_name(cid))}: #{inspect(done && elem(done, 0))} #{done && Base.encode16(elem(done, 1))}"
          )

        # While at the vendor: sell the junk and unwanted gear, and the cheapest commons
        # the margin of free slots needs.
        candidates = room_candidates(s)
        low = for {tier, item} <- candidates, tier <= 2, do: item
        short = max(@bag_margin - free_slots(s) - length(low), 0)
        commons = for {3, item} <- candidates, do: item
        {s, _sold} = sell(s, low ++ Enum.take(commons, short))
        travel(s, world, home)
    end
  end

  defp cast(s, bag_index, target) do
    s = send_msg(s, :client_cast_spell, Wire.cast_spell(s.seq, bag_index, target, true))
    s = send_msg(s, :client_cast_spell, Wire.cast_spell(s.seq, bag_index, target, false))

    %{
      s
      | seq: s.seq + 1,
        cast_slots: Map.put(s.cast_slots, s.seq, bag_index),
        report: Report.count(s.report, :casts)
    }
  end

  # -- loot and items ------------------------------------------------------------------------

  defp vacuum(%{loot: []} = s), do: s

  defp vacuum(s), do: Clock.within(:loot, fn -> vacuum_untimed(s) end)

  defp vacuum_untimed(s) do
    s = send_msg(%{s | loot: []}, :client_loot_vacuum, <<>>)
    {s, _} = pump(s, 800)
    %{s | report: Report.count(s.report, :vacuums)}
  end

  defp usable_item?(s, item_id) do
    case BezgelorData.Store.get(:items, item_id) do
      {:ok, item} ->
        ItemClass.allows?(item.class_required, s.config.class) and (item.required_level || 0) <= s.level

      :error ->
        false
    end
  end

  # Equip bag items better than what's worn in the same slot (same item type, a
  # class may wear it, higher power level or quality), then the bags (`equip_bags/1`).
  defp equip_upgrades(s), do: Clock.within(:housekeeping, fn -> equip_upgrades_untimed(s) end)

  defp equip_upgrades_untimed(s) do
    items = BezgelorDb.Inventory.get_items(s.character_id)
    equipped = for i <- items, i.container_type == :equipped, into: %{}, do: {i.slot, i}
    bag = for i <- items, i.container_type == :bag, do: i

    Enum.reduce(bag, s, fn item, s ->
      case upgrade_slot(s, item, equipped) do
        nil ->
          s

        slot ->
          s = send_msg(s, :client_item_move, Wire.item_move({1, item.slot}, {0, slot}))

          case await(
                 s,
                 &(elem(&1, 0) in [:server_item_move, :server_item_swap, :server_item_error]),
                 3_000
               ) do
            {s, {:server_item_error, data}} ->
              blocker(s, :equip_refused,
                detail:
                  "item #{item.item_id} (bag #{item.slot}) to equipped slot #{slot}: ServerItemError #{Base.encode16(data)}"
              )

            {s, {_, _}} ->
              %{s | report: Report.count(s.report, :equipped_upgrades)}

            {s, nil} ->
              blocker(s, :equip_refused,
                detail:
                  "item #{item.item_id} (bag #{item.slot}) to equipped slot #{slot}: no answer"
              )
          end
      end
    end)
    |> equip_bags()
  end

  defp upgrade_slot(s, item, equipped) do
    with {:ok, data} <- BezgelorData.Store.get(:items, item.item_id),
         true <-
           ItemClass.allows?(data.class_required, s.config.class) and (data.required_level || 0) <= s.level,
         slot_type when is_integer(slot_type) and slot_type > 0 <-
           BezgelorData.Store.get_item_slot(item.item_id),
         [index | _] <- BezgelorProtocol.EquippedSlot.indexes(slot_type),
         %{item_id: worn_id} <- Map.get(equipped, index),
         {:ok, worn} <- BezgelorData.Store.get(:items, worn_id),
         true <- worn.type_id == data.type_id,
         true <- {data.power_level, data.quality_id} > {worn.power_level, worn.quality_id} do
      index
    else
      _ -> nil
    end
  end

  # Housekeeping keeps a margin of free slots (`@bag_margin`), in the order of
  # `Bags.candidates/3`: junk, unwanted gear, the cheapest common items. `bags_full` counts the
  # checks that found 2 or fewer free (as bots before revision 4 counted them).
  defp manage_bags(s), do: Clock.within(:housekeeping, fn -> manage_bags_untimed(s) end)

  defp manage_bags_untimed(s) do
    free = free_slots(s)
    s = if free <= 2, do: %{s | report: Report.count(s.report, :bags_full)}, else: s

    if free < @bag_margin do
      s = equip_bags(s)
      make_room(s, @bag_margin - free_slots(s))
    else
      s
    end
  end

  defp free_slots(s) do
    items = safe(fn -> BezgelorDb.Inventory.get_items(s.character_id, :bag) end) || []
    bag_capacity(s) - length(items)
  end

  defp bag_counters(report),
    do:
      update_in(
        report.counters,
        &Map.merge(
          %{bags_equipped: 0, items_sold: 0, items_discarded: 0, turn_in_room_made: 0},
          &1
        )
      )

  # Bags from loot and rewards into the bag slots (EquippedItem Bag0-3) through ClientItemMove, as
  # gear is: an empty slot first, then in place of a smaller bag (`Bags.bag_moves/3`).
  defp equip_bags(s) do
    items = safe(fn -> BezgelorDb.Inventory.get_items(s.character_id) end) || []
    bag = for i <- items, i.container_type == :bag, usable_item?(s, i.item_id), do: i
    equipped = for i <- items, i.container_type == :equipped, do: i
    free = bag_capacity(s) - Enum.count(items, &(&1.container_type == :bag))

    Enum.reduce(Bags.bag_moves(bag, equipped, free), s, fn {item, slot}, s ->
      s = send_msg(s, :client_item_move, Wire.item_move({1, item.slot}, {0, slot}))

      case await(
             s,
             &(elem(&1, 0) in [:server_item_move, :server_item_swap, :server_item_error]),
             3_000
           ) do
        {s, {:server_item_error, data}} ->
          blocker(s, :equip_refused,
            detail:
              "bag #{item.item_id} (bag #{item.slot}) to bag slot #{slot}: ServerItemError #{Base.encode16(data)}"
          )

        {s, {_, _}} ->
          %{s | report: Report.count(s.report, :bags_equipped)}

        {s, nil} ->
          blocker(s, :equip_refused,
            detail: "bag #{item.item_id} (bag #{item.slot}) to bag slot #{slot}: no answer"
          )
      end
    end)
  end

  # Free `n` slots in the order of `Bags.candidates/3`. With a vendor close by
  # (`@sell_distance`), walk over and sell instead: all the junk and unwanted gear while there,
  # and the common items the room needs; else delete what the room needs. Never quest items,
  # items an active quest needs, equipped items or bags still worth wearing.
  @sell_distance 150

  defp make_room(s, n) when n <= 0, do: s

  defp make_room(s, n) do
    candidates = room_candidates(s)

    case candidates != [] && nearby_vendor(s) do
      {cid, pos} ->
        low = for {tier, item} <- candidates, tier <= 2, do: item
        commons = for {3, item} <- candidates, do: item
        to_sell = low ++ Enum.take(commons, max(n - length(low), 0))
        {s, sold} = sell_trip(s, cid, pos, to_sell)
        left = n - length(sold)
        sold_ids = MapSet.new(sold, & &1.id)

        discard(
          s,
          candidates |> Enum.reject(fn {_t, i} -> i.id in sold_ids end) |> Enum.take(max(left, 0))
        )

      _ ->
        discard(s, Enum.take(candidates, n))
    end
  end

  defp room_candidates(s) do
    items = safe(fn -> BezgelorDb.Inventory.get_items(s.character_id) end) || []
    bag = for i <- items, i.container_type == :bag, do: i
    equipped = for i <- items, i.container_type == :equipped, do: i
    active = s |> quest_log() |> QuestLog.active() |> Enum.map(&Knowledge.info(&1.id))

    Bags.candidates(bag, equipped, %{
      class: s.config.class,
      level: s.level,
      needed: Bags.needed_items(active),
      active: MapSet.new(s |> quest_log() |> QuestLog.active(), & &1.id)
    })
  end

  defp discard(s, candidates) do
    Enum.reduce(candidates, s, fn {tier, i}, s ->
      s = send_msg(s, :client_item_delete, Wire.item_delete({1, i.slot}))

      case await(s, &(elem(&1, 0) in [:server_item_delete, :server_item_error]), 2_000) do
        {s, {:server_item_delete, _}} ->
          s = %{s | report: Report.count(s.report, :items_discarded)}
          if tier == 1, do: %{s | report: Report.count(s.report, :junk_deleted)}, else: s

        {s, other} ->
          note(
            s,
            "discard: item #{i.item_id} (bag #{i.slot}) not deleted: #{inspect(other && elem(other, 0))}"
          )
      end
    end)
  end

  # The nearest vendor of this world within `@sell_distance`, as `{creature_id, position}`.
  defp nearby_vendor(s) do
    vendors =
      case Process.get({:day_one_vendors, s.world}) do
        nil ->
          list =
            for {cid, spawns} <- Knowledge.spawns(s.world),
                repair_vendor?(cid),
                sp <- spawns,
                sp.live,
                do: {cid, sp.position}

          Process.put({:day_one_vendors, s.world}, list)
          list

        list ->
          list
      end

    vendors
    |> Enum.filter(fn {_, pos} -> Knowledge.distance(pos, s.position) <= @sell_distance end)
    |> Enum.min_by(fn {_, pos} -> Knowledge.distance(pos, s.position) end, fn -> nil end)
  end

  # Walk to the vendor, sell, walk back. `{s, sold}`.
  defp sell_trip(s, cid, pos, items) do
    {world, home} = {s.world, s.position}
    s = travel(s, world, near(pos, s.position, 3.0))

    case find_unit(s, cid, pos, 40) do
      nil ->
        {note(s, "sell: vendor #{cid} not found at #{inspect(round_pos(pos))}")
         |> travel(world, home), []}

      unit ->
        s = move_to(s, near(unit.entity.position, s.position, 3.0), unit.entity.position)
        s = send_msg(s, :client_entity_interact, Wire.interact(unit.entity.guid, 0x31))
        {s, _} = await(s, &match?({:server_vendor_items_updated, _}, &1), 3_000)
        {s, sold} = sell(s, items)
        {travel(s, world, home), sold}
    end
  end

  # Sell to the open vendor (ClientSellItemToVendor, the whole stack); stops at the first sale
  # that gets no answer (the shop is not open).
  defp sell(s, items) do
    Enum.reduce_while(items, {s, []}, fn i, {s, sold} ->
      s = send_msg(s, :client_sell_item_to_vendor, Wire.vendor_sell({1, i.slot}))

      case await(
             s,
             &(elem(&1, 0) in [:server_item_delete, :server_item_error, :server_generic_error]),
             2_000
           ) do
        {s, {:server_item_delete, _}} ->
          {:cont, {%{s | report: Report.count(s.report, :items_sold)}, [i | sold]}}

        {s, other} ->
          s =
            note(
              s,
              "sell: item #{i.item_id} (bag #{i.slot}) not sold: #{inspect(other && elem(other, 0))}"
            )

          {:halt, {s, sold}}
      end
    end)
  end

  defp bag_capacity(s) do
    BezgelorDb.Inventory.capacity(s.character_id, :bag)
  rescue
    _ -> 16
  catch
    _, _ -> 16
  end

  # -- level ups ------------------------------------------------------------------------------

  defp maybe_level_up(s), do: Clock.within(:housekeeping, fn -> maybe_level_up_untimed(s) end)

  defp maybe_level_up_untimed(s) do
    level = current_level(s)

    s =
      if level > s.level do
        s = %{
          s
          | level: level,
            report: Report.level(s.report, level, elapsed_s(s)),
            las_dirty: true,
            last_level_s: elapsed_s(s)
        }

        refresh_abilities(s) |> progress()
      else
        s
      end

    if s.las_dirty, do: update_action_set(s), else: s
  end

  # Slot the class abilities known (as many as the open LAS slots), spend the
  # tier points on the first one, take the AMPs the power allows (level 10+).
  defp update_action_set(s) do
    level = s.level
    known = class_abilities(s)
    open = Enum.count(0..7, &BezgelorData.Abilities.slot_unlocked?(&1, level))
    current = Enum.filter(s.las, &(&1 in known))

    # A healer's puts its tier-1 heal in the first slot from level 6: the slots already taken
    # come after it, so a full bar still makes room for the heal (revision 9).
    heals =
      if s.config.class in @healer_classes and level >= 6,
        do: Enum.filter(known, &heal_ability?/1),
        else: []

    las = Enum.take(Enum.uniq(heals ++ current ++ known), open)
    tiers = spend_tiers(las, level, Map.take(s.tiers, las))
    amps = choose_amps(s, level)
    new_amps = amps -- s.amps

    if las == s.las and tiers == s.tiers and new_amps == [] do
      %{s | las_dirty: false}
    else
      s =
        send_msg(
          s,
          :client_request_action_set_changes,
          Wire.action_set_changes(las, 0, Map.to_list(tiers), new_amps)
        )

      case await(s, &match?({:server_action_set, _}, &1), 5_000) do
        {s, {_, data}} ->
          case Wire.action_set(data) do
            %{result: 1} ->
              s = %{s | tiers: tiers, amps: s.amps ++ new_amps, las_dirty: false}

              s = %{
                s
                | report:
                    s.report
                    |> Report.count(:action_set_updates)
                    |> Report.count(:amps_taken, length(new_amps))
              }

              note(
                s,
                "action set: #{inspect(las)}, tiers #{inspect(tiers)}, AMPs #{inspect(s.amps)}"
              )

            %{result: 0x1E} ->
              # In combat: the client wouldn't send it; try again later.
              %{s | report: Report.count(s.report, :action_set_in_combat)}

            %{result: 0x1B} ->
              # Dead (a level-up while the corpse waits for revival): keep the
              # change dirty and retry after revival, like in-combat. The
              # Dominion engineer run spent its late budget without updated
              # abilities after this refusal (bez-2op).
              %{s | report: Report.count(s.report, :action_set_dead_retry)}

            %{result: result} ->
              blocker(s, :action_set_refused,
                detail:
                  "ClientRequestActionSetChanges refused (result 0x#{Integer.to_string(result, 16)}): las #{inspect(las)} tiers #{inspect(tiers)} amps #{inspect(new_amps)}"
              )
          end

        {s, nil} ->
          blocker(s, :action_set_refused,
            detail: "no ServerActionSet after ClientRequestActionSetChanges"
          )
      end
    end
  end

  # Class abilities (SpellLevel, by level learned) the character knows.
  defp heal_ability?(base) do
    case BezgelorData.Store.get_spell4_for_tier(base, 1) do
      {:ok, spell4} ->
        Enum.any?(
          BezgelorData.Store.get_spell4_effects(spell4.id),
          &(Map.get(&1, :effectType) == 10)
        )

      _ ->
        false
    end
  end

  defp class_abilities(s) do
    for entry <- BezgelorData.Store.get_class_spell_levels(s.config.class),
        entry.characterLevel <= s.level,
        entry.prerequisiteId == 0,
        base = spell_base(entry.spell4Id),
        base in s.abilities,
        uniq: true,
        do: base
  end

  defp spend_tiers([], _level, tiers), do: tiers

  defp spend_tiers([first | _], level, tiers) do
    points =
      BezgelorData.Abilities.tier_points(level) - BezgelorData.Abilities.spent_tier_points(tiers)

    raise_tier(first, Map.get(tiers, first, 1), points, level, tiers)
  end

  defp raise_tier(base, tier, points, level, tiers) do
    next = tier + 1
    cost = BezgelorData.Abilities.tier_cost(base, next)

    if next <= BezgelorData.Abilities.max_tier(base) and
         BezgelorData.Abilities.tier_level(next) <= level and cost <= points and cost > 0 do
      raise_tier(base, next, points - cost, level, Map.put(tiers, base, next))
    else
      tiers
    end
  end

  # Greedy: the cheapest AMPs of the lowest category tiers, while they validate.
  defp choose_amps(s, level) when level < 10, do: s.amps

  defp choose_amps(s, level) do
    ctx = %{class: s.config.class, level: level, bonus_power: 0, unlocked: []}

    BezgelorData.Amps.catalog(s.config.class)
    |> Enum.filter(&(&1.powerCost > 0 and &1.spell4IdAugment != 0))
    |> Enum.sort_by(&{&1.categoryTier, &1.powerCost, &1.id})
    |> Enum.reduce(s.amps, fn amp, taken ->
      if amp.id in taken or BezgelorData.Amps.validate(taken ++ [amp.id], ctx) != :ok,
        do: taken,
        else: taken ++ [amp.id]
    end)
  end

  # -- moving on ---------------------------------------------------------------------------

  defp move_on(s, log) do
    case side_content(s) do
      {:did, s} -> {:ok, s}
      {:none, s} -> leave_world(s, log)
    end
  end

  # Before leaving a world: its public events and the path episode's missions
  # (one thing per step, so the loop stays responsive).
  defp side_content(s) do
    s = %{s | report: Report.count(s.report, :side_content_checks)}

    cond do
      s.world not in s.config.worlds ->
        {:none, %{s | report: Report.count(s.report, :side_content_foreign_world)}}

      (event = next_event(s)) != nil ->
        {:did, public_event(s, event)}

      true ->
        s = note_path_offers(s)

        case next_path_mission(s) do
          nil -> {:none, s}
          mission -> {:did, path_mission(s, mission)}
        end
    end
  end

  # Path interleave: one open path mission of this zone's episode, within a time slice, then back to the quests.
  # Counted in `path_interleave_fired`; `path_interleave_none` when the zone has no open mission (or the bot is
  # not in one of the run's worlds). The mission itself is counted as any path mission is (path_missions_*).
  defp interleave_path(s) do
    s = %{s | turn_ins_since_path: 0, report: Report.count(s.report, :path_interleave_fired)}

    if s.world in s.config.worlds do
      s = note_path_offers(s)

      case next_path_mission(s) do
        nil ->
          %{s | report: Report.count(s.report, :path_interleave_none)}

        mission ->
          slice_s = Map.get(s.config, :path_slice_s, PathInterleave.default_slice_s())
          until_ms = PathInterleave.slice_until(now_ms(), slice_s, s.deadline_ms)
          s = path_mission(%{s | slice_until_ms: until_ms}, mission)
          %{s | slice_until_ms: nil}
      end
    else
      %{s | report: Report.count(s.report, :path_interleave_none)}
    end
  end

  defp leave_world(s, log) do
    worlds = s.config.worlds
    next = Enum.find(worlds, &(&1 not in s.visited_worlds))
    s = if s.world not in worlds, do: start_world_done(s, log), else: s

    back =
      Enum.find_value(s.deferred, fn {_q, w} ->
        if w != s.world and w in s.visited_worlds, do: w
      end)

    cond do
      back != nil ->
        s = note(s, "back to world #{back} to hand in quests")
        s = %{s | visited_worlds: s.visited_worlds -- [back]}
        {:ok, travel(s, back, world_entry_point(s, back, log))}

      # A quest objective took the run out of its worlds (an expedition's
      # entrance, a marker elsewhere): the quests of its own worlds are still
      # there. Without this the run stayed stranded and levelled with GM experience.
      s.world not in worlds and worlds != [] ->
        home = Enum.find(Enum.reverse(s.visited_worlds), &(&1 in worlds)) || hd(worlds)
        s = note(s, "back to world #{home} (the run was taken to world #{s.world})")
        s = %{s | visited_worlds: s.visited_worlds -- [home]}
        {:ok, travel(s, home, home_point(s, home, log))}

      next != nil ->
        case first_offer_in(s, next, log) do
          nil ->
            s = note(s, "world #{next}: no quest available on arrival at level #{s.level}")
            {:ok, %{s | visited_worlds: s.visited_worlds ++ [next]}}

          {_q, _cid, pos, _lvl} ->
            s = note(s, "moving on to world #{next} at level #{s.level}")
            {:ok, travel(s, next, pos)}
        end

      s.config.mode == :fast and s.level < s.config.target_level ->
        {:ok, fast_forward(s, log)}

      true ->
        {:done,
         note(
           s,
           "no quest left to accept, work on or turn in at level #{s.level} (worlds #{inspect(s.visited_worlds)})"
         )
         |> list_unfinished(log)}
    end
  end

  # Leaving the start world (the New Player Experience): if its quest chain
  # never started, that's the tutorial stall.
  defp start_world_done(s, log) do
    done_here = for {id, q} <- s.report.quests, Map.has_key?(q, :completed_ms), do: id
    starters = tutorial_starters(s.world, s.config.faction)

    if done_here == [] and Enum.all?(starters, &(quest_state(log, &1) == nil)) do
      detail =
        "world #{s.world}: the tutorial chain's first quests #{Enum.map_join(starters, ", ", &"#{&1} #{inspect(Knowledge.title(&1))}")} " <>
          "have no quest giver (Creature2), no communicator call delivers them and nothing on the server starts them; " <>
          "the chain (A Claim to Stake, Lots in Store!, Servicing Circuitry, Deconstruct the Construct, Bon Voyage) needs them completed"

      s
      |> blocker(:npe_stalled, detail: detail)
      |> note(
        "the New Player Experience can't be played: going on to the faction's Nexus start, as Bon Voyage would"
      )
    else
      s
    end
  end

  # Quests of the world's zones that nothing gives (no giver creature, level 1):
  # the tutorial's auto-started steps.
  defp tutorial_starters(world, faction) do
    zones =
      world
      |> Knowledge.spawns()
      |> Enum.flat_map(fn {_c, spawns} -> Enum.map(spawns, & &1.area_id) end)
      |> Enum.uniq()
      |> Enum.flat_map(&zone_and_parents/1)
      |> MapSet.new()

    for q <- BezgelorData.Store.list(:quests),
        Map.get(q, :worldZoneId, 0) != 0,
        MapSet.member?(zones, Map.get(q, :worldZoneId)),
        Knowledge.title(q.id) not in [nil, ""],
        Map.get(q, :conLevel) == 1,
        BezgelorWorld.Quest.Relations.givers(q.id) == [],
        Map.get(q, :questPlayerFactionEnum) == if(faction == 167, do: 0, else: 1),
        do: q.id
  end

  defp zone_and_parents(0), do: []

  defp zone_and_parents(zone_id) do
    case BezgelorData.Store.get(:zones, zone_id) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent != zone_id ->
        [zone_id | zone_and_parents(parent)]

      _ ->
        [zone_id]
    end
  end

  # Where to arrive in a world: a receiver of a quest to hand in there, else
  # the giver of the first quest offered.
  defp world_entry_point(s, world, log) do
    receiver =
      Enum.find_value(s.deferred, fn {q, w} ->
        if w == world, do: Knowledge.receivers_in(world, q) |> List.first()
      end)

    case receiver do
      {_cid, pos} ->
        pos

      nil ->
        case first_offer_in(s, world, log) do
          {_q, _cid, pos, _lvl} -> pos
          nil -> s.position
        end
    end
  end

  # Where to arrive in one of the run's own worlds: its first quest giver.
  defp home_point(s, world, log) do
    case first_offer_in(s, world, log) do
      {_q, _cid, pos, _lvl} ->
        pos

      nil ->
        world
        |> Knowledge.quests_offered()
        |> Map.values()
        |> List.flatten()
        |> Enum.map(&elem(&1, 1))
        |> List.first()
        |> Kernel.||(s.position)
    end
  end

  defp first_offer_in(s, world, log) do
    %{s | world: world, position: {0.0, 0.0, 0.0}} |> accept_candidate(log)
  end

  # Fast mode: the next quests need a higher level, or there are none: GM experience.
  defp fast_forward(s, log) do
    ctx = prerequisite_ctx(s)

    next_level =
      s.visited_worlds
      |> Enum.flat_map(fn w -> Map.keys(Knowledge.quests_offered(w)) end)
      |> Enum.uniq()
      |> Enum.filter(
        &(quest_state(log, &1) == nil and not MapSet.member?(s.given_up, {:accept, &1}))
      )
      |> Enum.reject(&group_quest?/1)
      |> Enum.map(&Knowledge.info/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.filter(&QuestLog.meets_prerequisites?(log, &1, %{ctx | level: 50}))
      |> Enum.map(&BezgelorWorld.Quest.Info.field(&1, :preq_level))
      |> Enum.filter(&(&1 > s.level))
      |> Enum.min(fn -> s.level + 1 end)

    level = min(next_level, s.config.target_level)
    s = chat(s, "character level #{level}")
    {s, _} = pump(s, 1_500)

    s =
      note(
        s,
        "fast: levelled to #{level} with !character level (no quest available at #{s.level})"
      )

    # Quests whose level now fits can be tried again.
    %{s | given_up: MapSet.reject(s.given_up, &match?({:accept, _}, &1))}
  end

  # Fast mode: keep the character at the level of the world's quests (the
  # skipped tutorial would have given the first levels; grinding is skipped).
  defp fast_catch_up(s, log) do
    if s.world in s.config.worlds do
      ctx = %{prerequisite_ctx(s) | level: 50}

      content =
        Knowledge.quests_offered(s.world)
        |> Map.keys()
        |> Enum.filter(
          &(quest_state(log, &1) == nil and not MapSet.member?(s.given_up, {:accept, &1}))
        )
        |> Enum.filter(&eligible?(log, &1, ctx))
        |> Enum.map(&quest_level_of/1)
        |> Enum.min(fn -> 0 end)

      target = min(content, s.config.target_level)

      if target > s.level do
        s = chat(s, "character level #{target}")
        {s, _} = pump(s, 1_500)

        s =
          note(
            s,
            "fast: !character level #{target} (the world's next quests are level #{content})"
          )

        maybe_level_up(s)
      else
        s
      end
    else
      s
    end
  end

  defp list_unfinished(s, log) do
    open = for q <- active(log), do: "#{q.id} #{Knowledge.title(q.id)} (state #{q.state})"
    if open == [], do: s, else: note(s, "quests left in the log: #{Enum.join(open, "; ")}")
  end

  # -- public events ---------------------------------------------------------------------------

  # The next event of this world started by walking up to it (a boss in its camp).
  defp next_event(s) do
    BezgelorWorld.PublicEvent.Definitions.for_world(s.world)
    |> Enum.filter(&proximity_event?/1)
    |> Enum.filter(
      &(Map.get(&1, :anchor) != nil and not MapSet.member?(s.given_up, {:event, &1.id}))
    )
    |> Enum.sort_by(&Knowledge.distance(anchor(&1), s.position))
    |> List.first()
  end

  defp proximity_event?(d) do
    case Map.get(d, :start) do
      %{kind: kind} -> kind in [:proximity, "proximity"]
      _ -> false
    end
  end

  defp anchor(%{anchor: {_, _, _} = a}), do: a
  defp anchor(%{anchor: [x, y, z]}), do: {x * 1.0, y * 1.0, z * 1.0}

  # Go to the event, join it (ServerPublicEventStart), fight its units until it ends.
  defp public_event(s, d), do: Clock.within(:side, fn -> public_event_untimed(s, d) end)

  defp public_event_untimed(s, d) do
    s = give_up(s, {:event, d.id})
    name = Map.get(d, :name) || "event #{d.id}"
    since = s.pkt_seq
    s = travel(s, s.world, anchor(d))
    {s, start} = await_since(s, since, &match?({:server_public_event_start, _}, &1), 8_000)

    # Already a member (the bot passed by the camp while questing): no new Start.
    running? =
      match?(
        %{status: :active},
        Map.get(safe(fn -> Instance.scripts(zone(s), :public_events) end) || %{}, d.id)
      )

    start = start || if(running?, do: :already_joined)

    if start == nil do
      s = %{s | report: Report.count(s.report, :events_not_started)}
      units = event_units(d)

      alive =
        for c <- creatures_near(s, anchor(d), (Map.get(d, :radius) || 100) * 1.0),
            c.entity.creature_id in units,
            alive?(c),
            do: c.entity.creature_id

      running = safe(fn -> Instance.scripts(zone(s), :public_events) end)

      detail =
        "public event #{d.id} (#{name}) didn't start on arrival: its units alive within the radius #{inspect(alive)} (of #{inspect(units)}); events in the zone #{inspect(running) |> String.slice(0, 300)}"

      if alive != [],
        do: blocker(s, :event_not_started, detail: detail),
        else: note(s, detail)
    else
      s = %{
        s
        | joined_events: MapSet.put(s.joined_events, d.id),
          report: Report.count(s.report, :events_joined)
      }

      units = event_units(d)
      started = now_ms()
      {s, outcome} = event_loop(s, d, units, started + 240_000, since)
      s = %{s | report: Report.count(s.report, :"events_#{outcome}")}

      s =
        note(
          s,
          "public event #{d.id} (#{name}): #{outcome} after #{div(now_ms() - started, 1000)} s"
        )

      if outcome == :timeout,
        do:
          blocker(s, :event_not_finished,
            detail:
              "public event #{d.id} (#{name}) joined but not finished in 4 minutes (units #{inspect(units)})"
          ),
        else: s
    end
  end

  defp event_units(d) do
    from_units = for u <- Map.get(d, :units) || [], id <- Map.get(u, :creature_ids) || [], do: id
    from_spawns = for sp <- Map.get(d, :spawns) || [], do: Map.get(sp, :creature_id)

    # (only the aggressive ones are fought: an event's clickable units, the generated definitions' activation targets,
    # are not killed by a bot that is after the event's kills)
    from_objectives =
      for {_o, list} <- Map.get(d, :objective_spawns) || %{},
          sp <- list,
          Map.get(sp, :aggro, true),
          do: Map.get(sp, :creature_id)

    Enum.uniq(Enum.reject(from_objectives ++ from_spawns ++ from_units, &is_nil/1))
  end

  defp event_loop(s, d, units, deadline, since) do
    {s, _packets} = pump(s, 300)

    cond do
      seen(s, since, &match?({:server_public_event_end, _}, &1)) ->
        {s, :finished}

      now_ms() > deadline ->
        {s, :timeout}

      dead?(s) ->
        event_loop(elem(pump(s, 2_000), 0), d, units, deadline, since)

      true ->
        case nearest_live(%{s | position: anchor(d)}, units, (Map.get(d, :radius) || 100) * 1.5) do
          nil -> event_loop(s, d, units, deadline, since)
          c -> event_loop(s |> fight(c) |> vacuum(), d, units, deadline, since)
        end
    end
  end

  # -- path missions ---------------------------------------------------------------------------

  # The WorldZone the player is in: the area of the nearest spawn.
  defp current_area(s) do
    s.world
    |> Knowledge.spawns()
    |> Enum.flat_map(fn {_c, spawns} -> spawns end)
    |> Enum.filter(&(&1.area_id != 0))
    |> Enum.min_by(&Knowledge.distance(&1.position, s.position), fn ->
      %{area_id: s.world_zone}
    end)
    |> Map.get(:area_id)
  end

  # The open missions of the path episode of the zone the player is in, in order.
  defp open_path_missions(s) do
    case BezgelorData.Paths.episode_for_zone(s.config.path, current_area(s)) do
      nil ->
        {nil, []}

      episode ->
        state = BezgelorWorld.Path.Store.impl().load(s.character_id, s.config.path)

        open =
          BezgelorData.Paths.episode_missions(episode.id, s.config.faction)
          |> Enum.reject(fn m -> match?(%{completed: true}, Map.get(state.missions, m.id)) end)
          |> Enum.reject(&MapSet.member?(s.given_up, {:path, &1.id}))

        {episode, open}
    end
  end

  # The next open mission of the path episode of the zone the player is in.
  defp next_path_mission(s) do
    {_episode, open} = open_path_missions(s)
    List.first(open)
  end

  # Report the episode of this zone and its open missions (path_missions_offered), or that there is none.
  defp note_path_offers(s) do
    case open_path_missions(s) do
      {nil, _} ->
        %{s | report: Report.count(s.report, :path_no_episode)}

      {episode, open} ->
        %{s | report: Report.path_offered(s.report, episode.id, current_area(s), open)}
    end
  end

  defp path_mission(s, m), do: Clock.within(:side, fn -> path_mission_untimed(s, m) end)

  defp path_mission_untimed(s, m) do
    type = m.pathMissionTypeEnum
    before = path_completed?(s, m.id)
    s = %{s | report: Report.path_result(s.report, m, :tried)}

    s =
      case type do
        # A holdout is retried (holdout_attempts/2): a FailDeath leaves its mission open, so
        # give_up waits for the last attempt.
        0 ->
          holdout_attempts(s, m)

        # Assassinate and SWAT: the beacon starts the mission, then the targets are killed.
        t when t in [4, 7] ->
          s |> give_up({:path, m.id}) |> path_beacon(m) |> path_kill(m)

        # Demolition and Rescue: the beacon, then the targets are activated. Explorer checklist (17) has no beacon.
        t when t in [5, 6] ->
          s |> give_up({:path, m.id}) |> path_beacon(m) |> path_activate(m)

        17 ->
          s |> give_up({:path, m.id}) |> path_activate(m)

        # Settler hub (Expansion): gather its resources, build at a depot.
        19 ->
          s |> give_up({:path, m.id}) |> path_hub(m)

        # Settler public safety (Sheriff): completing its quests; the bot takes no group quest.
        26 ->
          s |> give_up({:path, m.id}) |> path_sheriff(m)

        # Settler project (Infrastructure): collect its resource units, turn them in at the depot.
        21 ->
          s |> give_up({:path, m.id}) |> path_project(m)

        # Settler civil service (Mayor): build at the depots of its tasks.
        25 ->
          s |> give_up({:path, m.id}) |> path_mayor(m)

        # Explorer cartography: reveal the zone map of the mission.
        16 ->
          s |> give_up({:path, m.id}) |> path_cartography(m)

        # Explorer power map: the bot does not play it: a bot gap where the mission has a row, else a server gap.
        18 ->
          {:error, reason} = ExplorerPlan.power_map_plan(m)
          s |> give_up({:path, m.id}) |> path_gap(m, ExplorerPlan.describe_gap(m.id, reason))

        # Explorer scavenger hunt: start it, solve its clues.
        13 ->
          s |> give_up({:path, m.id}) |> path_hunt(m)

        # Explorer door: use or kill one of its creatures.
        12 ->
          s |> give_up({:path, m.id}) |> path_door(m)

        # Explorer area and vista, Settler cache (Scout): walk to each of the mission's nodes.
        t when t in [3, 15, 27] ->
          s |> give_up({:path, m.id}) |> path_nodes(m)

        # Scientist scans (Scan, ScanChecklist): the scanbot scans the target units.
        t when t in [2, 14, 20, 23] ->
          s |> give_up({:path, m.id}) |> path_scan(m)

        # Scientist experimentation: not modelled by the server (a placeholder); reported as that gap.
        22 ->
          s |> give_up({:path, m.id}) |> path_experiment(m)

        # Scientist datacube discovery: press the creatures that hold the zone's datacubes.
        24 ->
          s |> give_up({:path, m.id}) |> path_datacube(m)

        _ ->
          s
          |> Map.update!(:report, &Report.path_result(&1, m, :unsupported))
          |> give_up({:path, m.id})
          |> blocker(:path_mission_unsupported,
            detail: "path mission #{m.id} type #{type}: the bot doesn't drive this type"
          )
      end

    cond do
      path_completed?(s, m.id) and not before ->
        %{s | report: Report.path_result(s.report, m, :completed)}

      # Ruled out before any attempt (the plan found a gap): already counted as unsupported, with its reason.
      path_unsupported?(s, m) ->
        s

      type in [0, 2, 3, 4, 5, 6, 7, 12, 13, 14, 15, 16, 17, 20, 23, 24, 19, 21, 25, 27] ->
        s
        |> Map.update!(:report, &Report.path_result(&1, m, :stuck))
        |> give_up({:path, m.id})
        |> blocker(:path_mission_stuck,
          detail: "path mission #{m.id} (type #{type}, object #{m.objectId}) not completed" <> stuck_hint(s, m)
        )

      true ->
        s
    end
  end

  # What is known about why a mission of a type is slow or short, for its stuck blocker.
  defp stuck_hint(s, %{pathMissionTypeEnum: 17} = m) do
    spawns = Knowledge.spawns(s.world)
    units = path_targets(m) |> Enum.map(&length(Enum.filter(Map.get(spawns, &1, []), fn sp -> sp.live end))) |> Enum.sum()

    case ExplorerPlan.checklist_hint(m, units) do
      nil -> ""
      text -> "; " <> text
    end
  end

  defp stuck_hint(_s, _m), do: ""

  # A Soldier holdout gets three attempts (1261, 1356, 1361 Dominion; 33, 34, 156 Exile): its
  # result code is read (PlayerPathSoldierResult 9 Success; anything else is a failure the beacon
  # can be pressed for again while the mission is open). Before each retry the bot wakes, rests and
  # walks back to the beacon; every attempt is noted.
  @holdout_attempts 3

  defp holdout_attempts(s, m) do
    Enum.reduce_while(1..@holdout_attempts, s, fn attempt, s ->
      cond do
        path_completed?(s, m.id) ->
          {:halt, s}

        attempt > 1 and slice_spent?(s) ->
          {:halt, note(s, "holdout #{m.id}: the time slice is spent, no attempt #{attempt}")}

        true ->
          s = if attempt == 1, do: s, else: prepare_holdout_retry(s, m)
          {s, result} = holdout(s, m)
          s = note(s, "holdout #{m.id} attempt #{attempt}: #{inspect(holdout_result(result))}")

          if holdout_result(result) in [:success, :completed] or path_completed?(s, m.id),
            do: {:halt, s},
            else: {:cont, s}
      end
    end)
  end

  defp slice_spent?(%{slice_until_ms: nil}), do: false
  defp slice_spent?(s), do: now_ms() >= s.slice_until_ms

  defp holdout_result(:success), do: :success
  defp holdout_result({:failed, reason}), do: {:failed, reason}
  defp holdout_result(other), do: other

  # Before another attempt: wake, rest up, and walk back to the mission's start.
  defp prepare_holdout_retry(s, m) do
    s = s |> await_alive() |> rest_up()

    case BezgelorData.Paths.holdout(m.id) do
      %{location: %{position: pos}} -> travel(s, s.world, pos)
      _ -> s
    end
  end

  defp path_completed?(s, id) do
    state = BezgelorWorld.Path.Store.impl().load(s.character_id, s.config.path)
    match?(%{completed: true}, Map.get(state.missions, id))
  end

  # The progress flags of a path mission (a checklist's bits, a counted mission's count): 0 when none yet.
  defp path_progress(s, id),
    do:
      BezgelorWorld.Path.Store.impl().load(s.character_id, s.config.path).missions |> Map.get(id)

  defp path_flags(s, id) do
    case path_progress(s, id) do
      %{objective_flags: flags} -> flags
      _ -> 0
    end
  end

  # Settler cache (Scout 27) and the other node missions: walk to each node not yet reached, nearest
  # first. The server counts a node when the player is within its radius plus a margin, as it moves
  # (`PathHooks.moved/4`); the client's own report (ClientPathExplorerProgressReport) is sent when the
  # walk alone did not set the bit. Nodes in another world are noted, not travelled to (a cache is
  # in the episode's own zone).
  defp path_nodes(s, m) do
    flags = path_flags(s, m.id)
    here = SettlerPlan.unreached_nodes(m, flags, s.world)

    s =
      case SettlerPlan.other_world_nodes(m, flags, s.world) do
        [] -> s
        other -> note(s, "path mission #{m.id}: #{length(other)} node(s) in another world, not visited")
      end

    case here do
      [] ->
        blocker(s, :no_target, detail: "path mission #{m.id}: no unreached node in world #{s.world}")

      nodes ->
        nodes
        |> SettlerPlan.visit_order(s.position)
        |> Enum.reduce_while(s, fn node, s ->
          cond do
            path_completed?(s, m.id) -> {:halt, s}
            slice_spent?(s) -> {:halt, note(s, "path mission #{m.id}: the time slice is spent")}
            true -> {:cont, path_node(s, m, node)}
          end
        end)
    end
  end

  defp path_node(s, m, node) do
    s = travel(s, s.world, node.position)
    {s, _} = pump(s, 700)

    if node_reached?(s, m.id, node.index) do
      s
    else
      s = send_msg(s, :client_path_explorer_progress_report, Wire.path_explorer_report(m.id, node.index))
      {s, _} = pump(s, 700)
      s
    end
  end

  # -- Scientist scans (Scan 2) --------------------------------------------------------------
  #
  # With the scanbot out, the unit the player has targeted is scanned on the Scan key (0x015F) when it is
  # one of the mission's target creatures within the scanbot's seek distance (`PathHooks.maybe_start_scan/4`): the scan takes
  # the profile's scanTimeMS, the scanbot then cools down, and each unit is scanned once. The plan
  # (`ScientistPlan.scan_plan/3`) names a mission the data cannot satisfy (no derived target, fewer
  # units than scans) as a gap, without playing it.
  @scan_wait_ms 14_000
  @scan_reach 10.0
  @scan_misses 4

  defp path_scan(s, m) do
    case ScientistPlan.scan_plan(m, path_flags(s, m.id), Knowledge.spawns(s.world)) do
      {:error, :done} ->
        s

      {:error, reason} ->
        path_gap(s, m, ScientistPlan.describe_gap(m.id, reason))

      {:ok, plan} ->
        s =
          note(
            s,
            "path mission #{m.id}: #{plan.scans} scan(s) of #{length(plan.targets)} creature(s), " <>
              "#{plan.units} unit(s) in the world; targets: #{ScientistPlan.basis(m)}"
          )

        s = scanbot_out(s)
        budget = scan_budget_ms(objective_budget(s), plan.scans, length(plan.targets))
        deadline = PathInterleave.cap(now_ms() + budget, s.slice_until_ms)
        scan_loop(s, m, plan.targets, deadline, %{}, %{})
    end
  end

  # Summon the scanbot (a second request while it is out changes nothing).
  defp scanbot_out(s) do
    since = s.pkt_seq
    s = send_msg(s, :client_path_scientist_request_scanbot, Wire.scientist_request_scanbot())

    case await_since(s, since, &match?({:server_path_scientist_scanbot_state, _}, &1), 4_000) do
      {s, nil} -> note(s, "scanbot: the server sent no state for the request (already out, or not a Scientist)")
      {s, _} -> s
    end
  end

  # A scan attempt takes about 30 s (the scanbot's scan and its cooldown, the walk to the unit). The budget
  # of a scan mission is the objective budget, or one attempt per scan still needed and per candidate
  # creature's misses, whichever is longer, capped: 1033 stopped at 4 of 5 scans and 1103 with 12 candidates
  # untried, both at the objective budget (drill 20261106, Dominion lane).
  @scan_attempt_ms 40_000
  @scan_budget_cap_ms 600_000

  @doc false
  def scan_budget_ms(base_ms, scans, candidates) do
    attempts = scans + 3 * candidates
    min(max(base_ms, attempts * @scan_attempt_ms), @scan_budget_cap_ms)
  end

  # A creature whose scans gave no credit this many times is not a target of the mission (the derived
  # list names a creature the server does not count), and the next candidate is scanned instead.
  @scan_creature_misses 3

  @doc false
  # The candidate creatures a scan may still try: those with fewer than `limit` scans that gave no credit.
  def scan_candidates(ids, misses, limit) do
    for id <- ids, Map.get(misses, id, 0) < limit, do: id
  end

  defp scan_loop(s, m, ids, deadline, used, misses) do
    candidates = scan_candidates(ids, misses, @scan_creature_misses)

    cond do
      path_completed?(s, m.id) ->
        s

      now_ms() > deadline or slice_spent?(s) ->
        note(s, "path mission #{m.id}: out of time for scans")

      candidates == [] ->
        note(s, "path mission #{m.id}: no derived target creature gave credit (#{Enum.join(ids, ", ")})")

      true ->
        case usable_target(s, %{id: {:path, m.id}}, %{id: m.id}, candidates, used) do
          {:error, s} ->
            s

          {:ok, s, c} ->
            s = s |> await_alive() |> clear_scan_site(ids) |> approach(c, @scan_reach)
            before = path_flags(s, m.id)
            s = send_msg(s, :client_entity_select, Wire.entity_select(c.entity.guid))
            {s, gained?} = await_scan(s, m.id, before, now_ms() + @scan_wait_ms)
            used = Map.put(used, c.entity.guid, {now_ms(), c.entity.creature_id, 0})

            s =
              note(
                s,
                "scan of unit #{c.entity.guid} (creature #{c.entity.creature_id}) at #{Float.round(Knowledge.distance(s.position, c.entity.position), 1)} m: " <>
                  if(gained?, do: "credited", else: "no credit")
              )

            misses =
              if gained?,
                do: misses,
                else: Map.update(misses, c.entity.creature_id, 1, &(&1 + 1))

            scan_loop(s, m, ids, deadline, used, misses)
        end
    end
  end

  # The scanbot the player summons (PathScientist profile 1, Creature2 12664) is the player's own tool, not a
  # unit to clear: the bot fought it for ten seconds at a time (futile) on each scan (drill 20261105T171827).
  @scanbot_creature 12_664

  @doc false
  def clearable_site_unit?(creature_id), do: creature_id != @scanbot_creature

  # A scan takes seconds beside whatever lives there: kill what can attack us within reach first (at most
  # two), as a player would, then collect the loot. The scan targets themselves are left alone.
  defp clear_scan_site(s, ids) do
    set = MapSet.new(ids)

    s
    |> creatures_near(s.position, @scan_reach + 5)
    |> Enum.filter(
      &(alive?(&1) and attackable_by_me?(s, &1) and not MapSet.member?(set, &1.entity.creature_id) and
          clearable_site_unit?(&1.entity.creature_id))
    )
    |> Enum.sort_by(&Knowledge.distance(&1.entity.position, s.position))
    |> Enum.take(2)
    |> Enum.reduce(s, fn c, s -> if alive?(creature(s, c.entity.guid)), do: s |> fight(c) |> vacuum(), else: s end)
  end

  # -- Scientist experimentation (Experimentation 22) -----------------------------------------
  #
  # The server completes it on the first attempt whatever the choices are (a placeholder: the pattern
  # rules are unknown), so the bot reports the gap with the experiment's unit and does not play it.
  defp path_experiment(s, m) do
    units = ScientistPlan.experiment_units(m, Knowledge.spawns(s.world))
    path_gap(s, m, ScientistPlan.describe_gap(m.id, {:experiment, units}))
  end

  # -- Scientist datacube discovery (Datacube 24) --------------------------------------------
  #
  # Activating a creature that holds one of the zone's datacubes (Creature2.datacubeId) counts that
  # cube once (`PathHooks.datacube/5`). The bot goes to the nearest holder of a cube it has not found,
  # presses it and reads the count; a second holder of a found cube adds nothing, so it is not visited.
  @datacube_budget_ms 15 * 60_000

  defp path_datacube(s, m) do
    case ScientistPlan.datacube_plan(
           m,
           path_flags(s, m.id),
           Knowledge.spawns(s.world),
           s.config.faction
         ) do
      {:error, :done} ->
        s

      {:error, reason} ->
        path_gap(s, m, ScientistPlan.describe_gap(m.id, reason))

      {:ok, plan} ->
        s =
          note(
            s,
            "path mission #{m.id}: #{plan.left} of #{plan.needed} datacube(s) to find, " <>
              "#{map_size(plan.holders)} with a live holder in the world"
          )

        deadline = PathInterleave.cap(now_ms() + @datacube_budget_ms, s.slice_until_ms)
        datacube_loop(s, m, plan.holders, MapSet.new(), deadline, %{}, 0)
    end
  end

  defp datacube_loop(s, m, holders, found, deadline, used, misses) do
    ids = for {cube, creatures} <- holders, not MapSet.member?(found, cube), c <- creatures, do: c

    cond do
      path_completed?(s, m.id) ->
        s

      now_ms() > deadline or slice_spent?(s) ->
        note(s, "path mission #{m.id}: out of time, #{MapSet.size(found)} datacube(s) found")

      misses >= @scan_misses ->
        note(s, "path mission #{m.id}: #{misses} presses in a row found no datacube")

      true ->
        case usable_target(s, %{id: {:path, m.id}}, %{id: m.id}, ids, used) do
          {:error, s} ->
            s

          {:ok, s, c} ->
            before = path_flags(s, m.id)
            s = s |> await_alive() |> clear_scan_site(ids) |> approach(c)
            s = use_unit(s, c, :activate)
            {s, _} = pump(s, 700)
            gained? = path_completed?(s, m.id) or path_flags(s, m.id) > before
            cube = BezgelorData.Paths.datacube_for_creature(c.entity.creature_id)
            found = if gained?, do: MapSet.put(found, cube), else: found
            used = Map.put(used, c.entity.guid, {now_ms(), c.entity.creature_id, if(gained?, do: 0, else: 1)})

            s =
              note(
                s,
                "datacube #{cube} (creature #{c.entity.creature_id}): #{if gained?, do: "found", else: "no credit"}"
              )

            datacube_loop(s, m, holders, found, deadline, used, if(gained?, do: 0, else: misses + 1))
        end
    end
  end

  # Press the Scan key and wait for the scan to be credited: the mission's flags change, or it completes.
  # The key is pressed again each half second, as a player would while the bot cools down (a press
  # during a scan or the cooldown does nothing).
  defp await_scan(s, id, before, until) do
    s = send_msg(s, :client_path_scientist_dismiss_scanbot_path_action, <<>>)
    {s, _} = pump(s, 500)

    cond do
      path_completed?(s, id) or path_flags(s, id) != before -> {s, true}
      now_ms() >= until -> {s, false}
      true -> await_scan(s, id, before, until)
    end
  end

  defp node_reached?(s, id, index),
    do: path_completed?(s, id) or Bitwise.band(path_flags(s, id), Bitwise.bsl(1, index)) != 0

  defp path_unsupported?(s, m),
    do: match?(%{result: :unsupported}, Map.get(s.report.paths.missions, m.id))

  # A path mission ruled out by its plan (a gap in the data or the server, named): counted as unsupported
  # and recorded as that blocker, with the reason, so the report says what is missing and not only that
  # the bot did not play it.
  defp path_gap(s, m, detail) do
    s
    |> Map.update!(:report, &Report.path_result(&1, m, :unsupported))
    |> blocker(:path_mission_unsupported, detail: detail)
  end

  # A settler resource that is a crafting material goes to the supply satchel first
  # (`PlayerPaths.give_items/2`), so a gathered item is counted wherever it sits.
  defp item_count(s, item_id) do
    BezgelorWorld.Inventory.item_count(BezgelorWorld.Inventory.load(s.character_id), item_id) +
      BezgelorWorld.SupplySatchel.count(BezgelorWorld.SupplySatchel.load(s.character_id), item_id)
  end

  # -- Settler hub (Expansion 19) -----------------------------------------------------------
  #
  # The server places gatherable nodes for the hub's resource items (`Settler.node_items/1`); activating
  # one gives one item. A first-tier improvement costs items and, built at a depot of the hub (the
  # depot's window opens on activating it, the client then asks for the group's tier), adds its
  # contribution to the mission until the hub's count, as far as the improvement's bar has room for it. The
  # plan (`SettlerPlan.hub_plan/4`), made again after each build, names the cheapest improvement the zone's
  # nodes can pay for whose bar is not full; a hub with none is a gap, reported as one.
  defp path_hub(s, m) do
    hub = BezgelorData.Paths.row(:settler_hub, m.objectId)
    remaining = hub.missionCount - path_flags(s, m.id)

    case path_hub_plan(s, m, hub) do
      {:error, :done} ->
        s

      {:error, reason} ->
        path_gap(s, m, SettlerPlan.describe_gap(m.id, reason))

      {:ok, plan} ->
        budget = max(objective_budget(s), ceil(remaining / plan.contribution) * 60_000)
        deadline = min(PathInterleave.cap(now_ms() + budget, s.slice_until_ms), s.deadline_ms)

        s =
          note(
            s,
            "path mission #{m.id}: hub #{hub.id} needs #{remaining} more, #{plan.builds} build(s) of group #{plan.group.id} costing #{inspect(plan.costs)}"
          )

        path_hub_loop(s, m, hub, plan, deadline)
    end
  end

  defp path_hub_plan(s, m, hub) do
    spawns = Knowledge.spawns(s.world)
    progress = path_progress(s, m.id)
    remaining = hub.missionCount - path_flags(s, m.id)
    room = SettlerPlan.hub_room(hub, progress)

    with {:ok, plan} <- SettlerPlan.hub_plan(hub, remaining, &Map.has_key?(spawns, &1), room) do
      depot_pos =
        spawns
        |> Map.fetch!(plan.depot)
        |> Enum.map(& &1.position)
        |> Enum.min_by(&Knowledge.distance(&1, s.position))

      {:ok, Map.put(plan, :depot_pos, depot_pos)}
    end
  end

  # -- Settler public safety (Sheriff 26) ----------------------------------------------------
  #
  # Nothing to drive: the server sets a task when its quest is completed while the mission is open. The
  # quests are mostly "[GROUP 2+]" ones, which the bot never takes. Reported as unsupported with the
  # quests named (all group: needs a group; some solo: left to the levelling loop, which may do them).
  defp path_sheriff(s, m) do
    log = quest_log(s)

    %{quests: quests, solo: solo} =
      SettlerPlan.sheriff_quests(m, &(quest_state(log, &1) == 3), &group_quest?/1)

    cond do
      quests == [] -> s
      solo == [] -> path_gap(s, m, SettlerPlan.describe_gap(m.id, {:group_quests, quests}))
      true -> path_gap(s, m, "path mission #{m.id}: public safety quest(s) #{inspect(solo)} are solo and left to the quest loop; it is not driven from here")
    end
  end

  # -- Settler project (Infrastructure 21) ---------------------------------------------------
  #
  # The project's resource creatures stand around its depot (builder). Activating one adds a stack (up to
  # its maximum) and casts its carry spell; activating the depot turns the stacks in and adds them to the
  # mission. The depot is used once before: that starts the project, and the client offers most units only
  # then. A round is one pass over the resources and one turn-in (`SettlerPlan.project_plan/3`). A project
  # with no known resource creature is a gap in the data, reported as one.
  defp path_project(s, m) do
    spawns = Knowledge.spawns(s.world)

    case SettlerPlan.project_plan(m, path_flags(s, m.id), &Map.has_key?(spawns, &1)) do
      {:error, :done} ->
        s

      {:error, :no_depot} ->
        path_gap(s, m, "path mission #{m.id}: no depot (creature) of the project stands in world #{s.world}")

      {:error, reason} ->
        path_gap(s, m, SettlerPlan.describe_gap(m.id, reason))

      {:ok, plan} ->
        depot_pos =
          spawns |> Map.fetch!(plan.depot) |> Enum.map(& &1.position) |> Enum.min_by(&Knowledge.distance(&1, s.position))

        deadline = min(PathInterleave.cap(now_ms() + max(objective_budget(s), plan.rounds * 60_000), s.slice_until_ms), s.deadline_ms)
        s = note(s, "path mission #{m.id}: #{plan.rounds} round(s) of #{plan.per_round} unit(s) to depot #{plan.depot}")
        case project_turn_in(s, plan, depot_pos) do
          {:ok, s} -> path_project_loop(s, m, plan, depot_pos, deadline, 0)
          {:error, s} -> s
        end
    end
  end

  defp path_project_loop(s, m, plan, depot_pos, deadline, idle) do
    cond do
      path_completed?(s, m.id) ->
        s

      now_ms() >= deadline ->
        note(s, "path mission #{m.id}: out of time at #{path_flags(s, m.id)}")

      idle >= 2 ->
        note(s, "path mission #{m.id}: two turn-ins added nothing, giving up at #{path_flags(s, m.id)}")

      true ->
        before = path_flags(s, m.id)

        with {:ok, s} <- project_collect(s, plan, depot_pos),
             {:ok, s} <- project_turn_in(s, plan, depot_pos) do
          {s, _} = pump(s, 500)
          idle = if path_flags(s, m.id) > before, do: 0, else: idle + 1
          path_project_loop(s, m, plan, depot_pos, deadline, idle)
        else
          {:error, s} -> s
        end
    end
  end

  # One activation per stack of every resource, on the nearest unit of the resource's creature.
  defp project_collect(s, plan, depot_pos) do
    Enum.reduce_while(plan.resources, {:ok, s}, fn res, {:ok, s} ->
      Enum.reduce_while(1..res.max, {:ok, s}, fn _, {:ok, s} ->
        case nearest_node(s, res.creatures, depot_pos, MapSet.new()) do
          nil ->
            {:halt,
             {:error,
              blocker(s, :no_spawn,
                detail:
                  "project resource creature #{inspect(res.creatures)} not near depot #{inspect(round_pos(depot_pos))}"
              )}}

          c ->
            {:cont, {:ok, s |> approach(c) |> use_unit(c, :activate)}}
        end
      end)
      |> case do
        {:ok, s} -> {:cont, {:ok, s}}
        error -> {:halt, error}
      end
    end)
  end

  defp project_turn_in(s, plan, depot_pos) do
    s = travel(s, s.world, near(depot_pos, s.position, 3.0))

    case find_unit(s, plan.depot, depot_pos, 40.0) do
      nil ->
        {:error, blocker(s, :no_spawn, detail: "project depot #{plan.depot} not found live near #{inspect(round_pos(depot_pos))}")}

      depot ->
        {:ok, s |> approach(depot) |> use_unit(depot, :activate)}
    end
  end

  # -- Settler civil service (Mayor 25) -----------------------------------------------------
  #
  # A task is done by a build at a depot beside its place (`Settler.mayor_bits/2`), whichever improvement it
  # is. The plan (`SettlerPlan.mayor_plan/4`) is the builds that set every missing task bit; with a task no
  # affordable build reaches it is a gap, reported as one. Each step gathers and builds as a hub's does.
  defp path_mayor(s, m) do
    hubs =
      for h <- BezgelorData.Paths.episode_missions(m.pathEpisodeId, s.config.faction),
          h.pathMissionTypeEnum == 19,
          do: h.objectId

    case SettlerPlan.mayor_plan(m, path_flags(s, m.id), Knowledge.spawns(s.world), hubs) do
      {:error, :done} ->
        s

      {:error, reason} ->
        path_gap(s, m, SettlerPlan.describe_gap(m.id, reason))

      {:ok, steps} ->
        deadline = min(PathInterleave.cap(now_ms() + max(objective_budget(s), length(steps) * 120_000), s.slice_until_ms), s.deadline_ms)
        s = note(s, "path mission #{m.id}: #{length(steps)} build(s) for the tasks #{inspect(Enum.flat_map(steps, & &1.bits))}")

        Enum.reduce_while(steps, s, fn step, s ->
          cond do
            path_completed?(s, m.id) ->
              {:halt, s}

            now_ms() >= deadline ->
              {:halt, note(s, "path mission #{m.id}: out of time")}

            true ->
              with {:ok, s} <- path_gather(s, step, step.position, deadline),
                   {:ok, s} <- path_build(s, step, step.position) do
                {:cont, s}
              else
                {:error, s} -> {:halt, s}
              end
          end
        end)
    end
  end

  defp path_hub_loop(s, m, hub, plan, deadline) do
    cond do
      path_completed?(s, m.id) ->
        s

      now_ms() >= deadline ->
        note(s, "path mission #{m.id}: out of time with #{path_flags(s, m.id)} built")

      true ->
        with {:ok, s} <- path_gather(s, plan, plan.depot_pos, deadline),
             {:ok, s} <- path_build(s, plan, plan.depot_pos) do
          # The bar it filled may be full now.
          case path_hub_plan(s, m, hub) do
            {:ok, plan} -> path_hub_loop(s, m, hub, plan, deadline)
            {:error, _} -> s
          end
        else
          {:error, s} -> s
        end
    end
  end

  # Gather what one build costs, item by item.
  defp path_gather(s, plan, depot_pos, deadline) do
    Enum.reduce_while(plan.costs, {:ok, s}, fn {item, need}, {:ok, s} ->
      case gather_item(s, item, plan.node_creatures[item], need, depot_pos, deadline, 0, MapSet.new()) do
        {:ok, s} -> {:cont, {:ok, s}}
        {:error, s} -> {:halt, {:error, s}}
      end
    end)
  end

  @gather_failures 3

  defp gather_item(s, item, node, need, depot_pos, deadline, fails, tried) do
    cond do
      item_count(s, item) >= need ->
        {:ok, s}

      now_ms() >= deadline ->
        {:error, note(s, "gathering item #{item}: out of time with #{item_count(s, item)} of #{need}")}

      fails >= @gather_failures ->
        {:error,
         blocker(s, :no_target,
           detail: "settler resource node #{node} (item #{item}): #{fails} activations gave nothing"
         )}

      true ->
        case nearest_node(s, node, depot_pos, tried) do
          # Every node near is gathered: they come back after a while.
          nil ->
            {s, _} = pump(s, 3_000)
            gather_item(s, item, node, need, depot_pos, deadline, fails, tried)

          c ->
            before = item_count(s, item)
            s = s |> approach(c) |> use_unit(c, :activate)
            {s, _} = pump(s, 300)
            tried = MapSet.put(tried, c.entity.guid)

            if item_count(s, item) > before,
              do: gather_item(s, item, node, need, depot_pos, deadline, 0, tried),
              else: gather_item(s, item, node, need, depot_pos, deadline, fails + 1, tried)
        end
    end
  end

  defp nearest_node(s, node, depot_pos, tried) do
    nodes = List.wrap(node)

    s
    |> creatures_near(depot_pos, 400.0)
    |> Enum.filter(
      &(&1.entity.creature_id in nodes and not MapSet.member?(tried, &1.entity.guid))
    )
    |> Enum.min_by(&Knowledge.distance(&1.entity.position, s.position), fn -> nil end)
  end

  # One build: stand at the depot, activate it (the server answers with the build window), ask for the
  # group's tier, read the result (0 built).
  defp path_build(s, plan, depot_pos) do
    s = travel(s, s.world, near(depot_pos, s.position, 3.0))

    case find_unit(s, plan.depot, depot_pos, 40.0) do
      nil ->
        {:error,
         blocker(s, :no_spawn,
           detail: "settler depot #{plan.depot} not found live near #{inspect(round_pos(depot_pos))}"
         )}

      depot ->
        since = s.pkt_seq
        s = s |> approach(depot) |> use_unit(depot, :activate)

        case await_since(s, since, &match?({:server_path_settler_build_invoke, _}, &1), 6_000) do
          {s, nil} ->
            {:error, note(s, "settler depot #{plan.depot}: activating it opened no build window")}

          {s, _invoke} ->
            s = send_msg(s, :client_path_settler_improvement_build_tier, Wire.settler_build_tier(plan.group.id, plan.tier))

            case await_since(s, since, &match?({:server_path_settler_build_result, _}, &1), 8_000) do
              {s, {_, <<0::little-32, _::bitstring>>}} -> {:ok, s}
              {s, other} -> {:error, note(s, "settler build of group #{plan.group.id} not made: #{inspect(other)}")}
            end
        end
    end
  end

  defp path_targets(m) do
    case BezgelorData.Paths.target(m) do
      nil ->
        []

      row ->
        c = Map.get(row, :creature2Id, 0)
        tg = Map.get(row, :targetGroupId, 0)

        Enum.reject([c], &(&1 == 0)) ++
          if(tg != 0, do: BezgelorData.Paths.target_group_creatures(tg), else: [])
    end
  end

  # A Soldier mission with a beacon (Assassinate, Demolition, Rescue, SWAT) counts no kill or activation
  # until the beacon was used (`Path.Missions.awaits_beacon?/2`, the client's "F - Activate Beacon"): walk to
  # the beacon, use it, and check that the mission has started. A mission already started (a retry, an
  # earlier slice) is not pressed again.
  defp path_beacon(s, m) do
    case BezgelorData.Paths.soldier_mission(m.id) do
      %{beacons: [_ | _] = beacons} ->
        if path_started?(s, m.id), do: s, else: press_beacon(s, m, beacons)

      _ ->
        s
    end
  end

  defp press_beacon(s, m, beacons) do
    case usable_target(s, %{id: {:path, m.id}}, %{id: m.id}, beacons, %{}) do
      {:error, s} ->
        s

      {:ok, s, beacon} ->
        s = s |> await_alive() |> approach(beacon) |> use_unit(beacon, :activate)
        {s, _} = pump(s, 600)

        if path_started?(s, m.id) or path_completed?(s, m.id) do
          note(s, "path mission #{m.id}: started at its beacon #{beacon.entity.creature_id}")
        else
          blocker(s, :path_beacon_unused,
            detail: "path mission #{m.id}: using its beacon #{beacon.entity.creature_id} did not start the mission"
          )
        end
    end
  end

  # Has the mission been started (state flag bit 0: the beacon was used, or the first progress counted)?
  defp path_started?(s, id) do
    state = BezgelorWorld.Path.Store.impl().load(s.character_id, s.config.path)

    case Map.get(state.missions, id) do
      %{state_flags: flags} when is_integer(flags) -> Bitwise.band(flags, 1) == 1
      _ -> false
    end
  end

  defp path_kill(s, m) do
    ids = path_targets(m)
    deadline = PathInterleave.cap(now_ms() + objective_budget(s), s.slice_until_ms)
    path_kill_loop(s, m, ids, deadline, 0, soldier_seen(s, m))
  end

  # `seen` is the mission's progress when the time was last armed: a Soldier mission (`soldier_seen/2`) whose
  # time runs out while it is gaining goes on (`soldier_rearm/3`); nil (every other caller) stops at the time.
  defp path_kill_loop(s, m, ids, deadline, n, seen \\ nil) do
    cond do
      ids == [] ->
        blocker(s, :no_target, detail: "path mission #{m.id}: no target creatures")

      path_completed?(s, m.id) or n >= 25 ->
        s

      now_ms() > deadline ->
        case soldier_rearm(s, m, seen) do
          {:ok, s, deadline, flags} -> path_kill_loop(s, m, ids, deadline, n, flags)
          :stop -> s
        end

      true ->
        case target_for(s, %{id: {:path, m.id}}, %{id: m.id, locations: []}, ids) do
          {:error, s} -> s
          {:ok, s, c} -> path_kill_loop(s |> fight(c) |> vacuum(), m, ids, deadline, n + 1, seen)
        end
    end
  end

  # A started Soldier mission (Assassinate, Demolition, Rescue, SWAT) played inside a path-interleave slice
  # continues past the slice while it gains (`PathInterleave.continue?/4`), for at most the grace
  # (`:path_soldier_grace_s`, default 600 s): a SWAT mission wants several kills, a Rescue several units from
  # different places, and 18 of 20 ran out of their 300 s in the first Soldier round. The other paths'
  # missions, and a Soldier mission outside an interleave, stop at the slice as ever (`seen` nil).
  defp soldier_seen(s, %{pathMissionTypeEnum: type, id: id}) do
    if PathInterleave.soldier_extends?(type) and s.slice_until_ms != nil, do: path_flags(s, id)
  end

  defp soldier_rearm(_s, _m, nil), do: :stop

  defp soldier_rearm(s, m, seen) do
    flags = path_flags(s, m.id)
    grace = Map.get(s.config, :path_soldier_grace_s, PathInterleave.default_soldier_grace_s())
    until_ms = PathInterleave.extension_until(s.slice_until_ms, grace, s.deadline_ms)

    if PathInterleave.continue?(flags, seen, now_ms(), until_ms) do
      s = note(s, "path mission #{m.id}: past its slice, progress #{seen} -> #{flags}, goes on until the grace ends")
      {:ok, s, min(now_ms() + objective_budget(s), until_ms), flags}
    else
      :stop
    end
  end

  defp path_activate(s, m) do
    ids = path_targets(m)
    deadline = PathInterleave.cap(now_ms() + objective_budget(s), s.slice_until_ms)
    path_activate_loop(s, m, ids, deadline, %{}, soldier_seen(s, m))
  end

  defp path_activate_loop(s, m, ids, deadline, used, seen \\ nil) do
    cond do
      ids == [] ->
        blocker(s, :no_target, detail: "path mission #{m.id}: no target creatures")

      path_completed?(s, m.id) or map_size(used) >= 20 ->
        s

      now_ms() > deadline ->
        case soldier_rearm(s, m, seen) do
          {:ok, s, deadline, flags} -> path_activate_loop(s, m, ids, deadline, used, flags)
          :stop -> s
        end

      true ->
        case usable_target(s, %{id: {:path, m.id}}, %{id: m.id}, ids, used) do
          {:error, s} ->
            s

          {:ok, s, c} ->
            s = s |> approach(c) |> use_unit(c, :activate)
            used = Map.put(used, c.entity.guid, {now_ms(), c.entity.creature_id, 0})
            s |> behind_door(m) |> path_activate_loop(m, ids, deadline, used, seen)
        end
    end
  end

  # Behind an Explorer door whose mission is done only some steps from the arrival (`Explorer.door_walk/1`): walk them,
  # once the press's loading screen has come (it ends a walk).
  defp behind_door(s, m) do
    walk = BezgelorWorld.Path.Explorer.door_walk(m.id)

    if walk > 0 and not path_completed?(s, m.id) do
      {s, _} = pump(s, 1_000)
      {x, y, z} = adopt_server_position(s).position
      s = s |> move_to({x + 0.5, y, z}) |> move_to({x + walk + 3.0, y, z})
      elem(pump(s, 500), 0)
    else
      s
    end
  end

  # Explorer door (12): the server completes it when one of the door's creatures is activated or killed
  # (`PathHooks.activated/5`, `killed/5`), or, for some doors without targets, in the inside zone
  # (`Explorer.door_inside?/2`). The plan (`ExplorerPlan.door_plan/2`) names the ones with a spawn
  # in the world: entrances and activate targets are used, kill targets fought. A door row that names no
  # creature is a gap in the data, reported as one.
  defp path_door(s, m) do
    spawns = Knowledge.spawns(s.world)

    case ExplorerPlan.door_plan(m, &spawned_here?(spawns, &1)) do
      {:error, reason} ->
        path_gap(s, m, ExplorerPlan.describe_gap(m.id, reason))

      {:ok, plan} ->
        deadline = PathInterleave.cap(now_ms() + objective_budget(s), s.slice_until_ms)
        s = note(s, "path mission #{m.id}: door, use #{inspect(plan.activate)}, kill #{inspect(plan.kill)}")
        s = if plan.activate == [], do: s, else: path_activate_loop(s, m, plan.activate, deadline, %{})

        if path_completed?(s, m.id) or plan.kill == [],
          do: s,
          else: path_kill_loop(s, m, plan.kill, deadline, 0)
    end
  end

  # Explorer cartography (16): the server completes it when the zone map its objectId names is fully revealed
  # (`PathHooks.map_completed/4`), and walking reveals the map's hex groups around the player. The plan
  # (`ExplorerPlan.cartography_plan/3`) names, for each group not revealed yet, a spawn of the world standing at
  # which reveals it; the bot walks to the nearest, reads what is revealed now (a walk reveals what it passes) and
  # goes on until the mission completes, the slice is spent or no planned spot is left. A spot is walked to once.
  # A map with no hex groups is a gap, reported as one.
  defp path_cartography(s, m) do
    cartography_walk(s, m, ExplorerPlan.spots(s.world), MapSet.new())
  end

  defp cartography_walk(s, m, spots, tried) do
    map = BezgelorWorld.Path.Explorer.map_zone(m)

    case ExplorerPlan.cartography_plan(m, revealed_groups(s, map), spots) do
      {:error, reason} ->
        path_gap(s, m, ExplorerPlan.describe_gap(m.id, reason))

      {:ok, plan} ->
        visits = Enum.reject(plan.visits, &MapSet.member?(tried, &1.group))

        cond do
          path_completed?(s, m.id) ->
            s

          slice_spent?(s) ->
            note(s, "path mission #{m.id}: the time slice is spent")

          visits == [] ->
            left = length(plan.visits) + length(plan.unplaced)
            note(s, "path mission #{m.id}: map #{map}, #{left} groups hidden, no spot left")

          true ->
            visit = Enum.min_by(visits, &Knowledge.distance(&1.position, s.position))
            s = s |> await_alive() |> travel(s.world, visit.position)
            {s, _} = pump(s, 500)
            cartography_walk(s, m, spots, MapSet.put(tried, visit.group))
        end
    end
  end

  # The hex groups of zone map `map` the character has revealed (its progress tracker holds the map).
  defp revealed_groups(s, map) do
    case BezgelorWorld.Progress.state(s.character_id) do
      {:ok, %{lore: %{zone_map: zone_map}}} -> Map.get(zone_map, map, MapSet.new())
      _ -> MapSet.new()
    end
  end

  # Explorer scavenger hunt (13): activate the start creature, then solve each clue the plan
  # (`ExplorerPlan.hunt_plan/4`) names: activate a unit of an ActivateCreature clue, kill a unit of a
  # CreatureDrop clue, search (ClientCastPathExplorerSearching) at the place of a Dig clue. The zone counts a
  # clue when it is solved (`PathHooks.hunt_unit/7`, `search/4`); a clue or a start creature the data gives
  # nothing to play with is a gap, reported as one.
  defp path_hunt(s, m) do
    spawns = Knowledge.spawns(s.world)

    case ExplorerPlan.hunt_plan(m, path_flags(s, m.id), s.world, &spawned_here?(spawns, &1), &unit_here?(spawns, &1)) do
      {:error, reason} ->
        path_gap(s, m, ExplorerPlan.describe_gap(m.id, reason))

      {:ok, plan} ->
        deadline = min(PathInterleave.cap(now_ms() + 2 * objective_budget(s), s.slice_until_ms), s.deadline_ms)

        s =
          note(
            s,
            "path mission #{m.id}: hunt, start #{plan.start}, clues #{inspect(Enum.map(plan.clues, &{&1.index, &1.kind}))}"
          )

        s = if plan.start == 0, do: s, else: hunt_use(s, m, [plan.start], deadline, 3, fn _ -> false end)

        Enum.reduce_while(plan.clues, s, fn clue, s ->
          cond do
            path_completed?(s, m.id) or path_unsupported?(s, m) -> {:halt, s}
            slice_spent?(s) or now_ms() > deadline -> {:halt, note(s, "path mission #{m.id}: out of time at clue #{clue.index}")}
            true -> {:cont, hunt_clue(s, m, clue, deadline)}
          end
        end)
    end
  end

  # Activate units of `ids` (a different one each time, up to `tries`) until `done?.(s)`.
  defp hunt_use(s, m, ids, deadline, tries, done?), do: hunt_use(s, m, ids, deadline, tries, done?, MapSet.new())

  defp hunt_use(s, _m, _ids, _deadline, 0, _done?, _used), do: s

  defp hunt_use(s, m, ids, deadline, tries, done?, used) do
    if done?.(s) or now_ms() > deadline do
      s
    else
      case usable_target(s, %{id: {:path, m.id}}, %{id: m.id}, ids, used) do
        {:error, s} ->
          s

        {:ok, s, c} ->
          s = s |> approach(c) |> use_unit(c, :activate)
          {s, _} = pump(s, 500)
          hunt_use(s, m, ids, deadline, tries - 1, done?, MapSet.put(used, c.entity.guid))
      end
    end
  end

  defp hunt_clue(s, m, %{kind: :activate} = clue, deadline),
    do: hunt_use(s, m, clue.creatures, deadline, 8, &node_reached?(&1, m.id, clue.index))

  defp hunt_clue(s, m, %{kind: :kill} = clue, deadline), do: hunt_kill(s, m, clue, deadline, 10)

  # A dig: stand at the clue's place (alive; the walk may have ended in a fight), search there. A few tries.
  defp hunt_clue(s, m, %{kind: :dig} = clue, deadline), do: hunt_dig(s, m, clue, deadline, 3)

  defp hunt_dig(s, m, clue, _deadline, 0),
    do: note(s, "path mission #{m.id}: the search at clue #{clue.index} (#{inspect(round_pos(clue.site.position))}) solved nothing, the bot at #{inspect(round_pos(s.position))}")

  defp hunt_dig(s, m, clue, deadline, tries) do
    s = s |> await_alive() |> travel(s.world, clue.site.position)
    s = send_msg(s, :client_cast_path_explorer_searching, Wire.path_explorer_search(0, clue.clue))
    {s, _} = pump(s, 900)

    if node_reached?(s, m.id, clue.index) or now_ms() > deadline,
      do: s,
      else: hunt_dig(s, m, clue, deadline, tries - 1)
  end

  defp hunt_kill(s, _m, _clue, _deadline, 0), do: s

  defp hunt_kill(s, m, clue, deadline, tries) do
    if node_reached?(s, m.id, clue.index) or now_ms() > deadline do
      s
    else
      case target_for(s, %{id: {:path, m.id}}, %{id: m.id, locations: []}, clue.creatures) do
        {:error, s} -> s
        {:ok, s, c} -> hunt_kill(s |> fight(c) |> vacuum(), m, clue, deadline, tries - 1)
      end
    end
  end

  defp spawned_here?(spawns, creature_id),
    do: Enum.any?(Map.get(spawns, creature_id, []), & &1.live)

  # A spawn that is a unit (entity type 0), not an object (10, 32): what an attack can reach.
  defp unit_here?(spawns, creature_id),
    do: Enum.any?(Map.get(spawns, creature_id, []), &(&1.live and &1.entity_type == 0))

  # Soldier holdout: activate its beacon, fight the waves until it ends.
  # Returns `{s, result}`: `:success` when the server ends the holdout with
  # PlayerPathSoldierResult 9, `{:failed, reason}` for any other result, and
  # `:no_beacon` / `:not_started` / `:no_data` when it could not run.
  defp holdout(s, m) do
    case BezgelorData.Paths.holdout(m.id) do
      %{beacons: beacons, location: %{position: pos}} = h ->
        s = travel(s, s.world, pos)

        case nearest_any(s, beacons, 80.0) do
          nil ->
            {blocker(s, :no_spawn,
              detail:
                "holdout #{m.id}: no beacon #{inspect(beacons)} near #{inspect(round_pos(pos))}"
            ), :no_beacon}

          beacon ->
            # Heal first, as a person would: the first wave comes seconds after the press,
            # and a Soldier who just woke from the last holdout has half its health.
            s = s |> await_alive() |> approach(beacon) |> rest_up()
            since = s.pkt_seq
            s = use_unit(s, beacon, :activate)

            {s, status} =
              await_since(s, since, &match?({:server_path_soldier_holdout_status, _}, &1), 15_000)

            if status == nil do
              {blocker(s, :holdout_not_started,
                 detail:
                   "holdout #{m.id}: activating beacon #{beacon.entity.creature_id} sent no ServerPathSoldierHoldoutStatus"
               ), :not_started}
            else
              attackers =
                Enum.uniq(
                  for(w <- Map.get(h, :waves) || [], {cid, _} <- spawns_of_wave(w), do: cid) ++
                    (Map.get(h, :boss) || [])
                )

              holdout_loop(
                s,
                beacon.entity.position,
                attackers,
                now_ms() + (Map.get(h, :max_event_time) || 180_000) + 30_000,
                since
              )
            end
        end

      _ ->
        {blocker(s, :path_mission_unsupported, detail: "holdout #{m.id}: no holdout data"), :no_data}
    end
  end

  defp spawns_of_wave(w) do
    for spawn <- Map.get(w, :spawns) || [] do
      case spawn do
        [cid, n] -> {cid, n}
        {cid, n} -> {cid, n}
        %{creature_id: cid, count: n} -> {cid, n}
        %{} = m -> {Map.get(m, :creature_id) || Map.get(m, "creature_id"), Map.get(m, :count, 1)}
      end
    end
  end

  defp holdout_loop(s, pos, attackers, deadline, since) do
    {s, _packets} = pump(s, 300)

    cond do
      (ended = seen(s, since, &match?({:server_path_soldier_holdout_end, _}, &1))) != nil ->
        {_, data} = ended
        r = BezgelorProtocol.PacketReader.new(data)
        {:ok, _event, r} = BezgelorProtocol.PacketReader.read_bits(r, 14)
        {:ok, reason, _} = BezgelorProtocol.PacketReader.read_bits(r, 32)

        deaths =
          Enum.count(s.recent, fn {n, op, _} ->
            n > since and op == :server_path_soldier_holdout_death
          end)

        waves =
          Enum.count(s.recent, fn {n, op, _} ->
            n > since and op == :server_path_soldier_hold_out_next_wave
          end)

        s = %{s | report: Report.count(s.report, :holdouts_ended)}

        # PlayerPathSoldierResult: Success 9; 1 FailTimeOut, 2 FailDefenceDeath, 5 FailLeaveArea, 6 FailDeath ...
        s =
          note(
            s,
            "holdout at #{inspect(round_pos(pos))} ended: PlayerPathSoldierResult #{reason} after #{waves} waves, #{deaths} participant deaths"
          )

        # The result decides a retry (holdout_attempts/2): only Success 9 is done with it.
        {s, if(reason == 9, do: :success, else: {:failed, reason})}

      now_ms() > deadline ->
        {blocker(s, :holdout_not_finished,
           detail: "holdout at #{inspect(round_pos(pos))} didn't end"
         ), :timed_out}

      true ->
        # Heal up between waves (revision 7: fewer deaths in a holdout).
        s = holdout_rest(s)

        case nearest_live(%{s | position: pos}, attackers, 60.0) do
          nil -> holdout_loop(s, pos, attackers, deadline, since)
          c -> holdout_loop(fight(s, c), pos, attackers, deadline, since)
        end
    end
  end

  # A Soldier between waves: back to strength before the next one (the strict bot dies less).
  defp holdout_rest(s) do
    case me(s) do
      %{entity: %{health: h, max_health: m}} when is_integer(h) and is_integer(m) and m > 0 and h < m * 0.6 ->
        rest_up(s)

      _ ->
        s
    end
  end

  defp nearest_any(s, ids, range) do
    set = MapSet.new(ids)

    s
    |> creatures_near(s.position, range, true)
    |> Enum.filter(&MapSet.member?(set, &1.entity.creature_id))
    |> Enum.min_by(&Knowledge.distance(&1.entity.position, s.position), fn -> nil end)
  end

  # -- helpers ----------------------------------------------------------------------------------

  defp give_up(s, key), do: %{s | given_up: MapSet.put(s.given_up, key)}

  defp blocker(s, kind, attrs) do
    attrs = Keyword.put_new_lazy(attrs, :logs, fn -> LogCapture.problems(s.step_mark) end)

    attrs =
      Keyword.put_new(attrs, :level, current_level(s))
      |> Keyword.put_new(:world, s.world)
      |> Keyword.put_new(:at_s, Float.round(elapsed_s(s), 1))

    %{s | report: Report.blocker(s.report, kind, attrs)} |> progress()
  end

  # A live progress file for long runs (revision 9's runner asks for it): the level, the seconds
  # since the last level-up, the deaths and every blocker so far, written on each level-up, death
  # and blocker so a run in progress can be read without waiting for its report. Throttled to one
  # write per 10 s. `config[:progress_file]` is nil when the caller did not ask for one.
  defp progress(s) do
    path = Map.get(s.config, :progress_file)

    if path do
      now = now_ms()
      prev = Map.get(s, :progress_written_ms)

      # Monotonic time can be negative: compare against the previous write, defaulting to "never".
      if ProgressFile.due?(prev, now) do
        blockers =
          for b <- s.report.blockers do
            %{
              kind: b.kind,
              quest: Map.get(b, :quest),
              objective: Map.get(b, :objective),
              count: Map.get(b, :count, 1),
              at_s: Map.get(b, :at_s),
              detail: Map.get(b, :detail)
            }
          end

        data = %{
          class: s.config[:class_name],
          faction: s.config[:faction_name],
          level: s.level,
          elapsed_s: Float.round(elapsed_s(s), 1),
          last_level_at_s: s.last_level_s,
          minutes_since_level: Float.round((elapsed_s(s) - s.last_level_s) / 60.0, 1),
          deaths: s.deaths,
          blockers: blockers,
          notes: Enum.take(s.report.notes, -10),
          quests: active_quests_view(s),
          position: ProgressFile.position(s.world, s.position),
          level_history: s.report.levels,
          updated_at: DateTime.utc_now() |> DateTime.to_iso8601()
        }

        data =
          case ProgressFile.target(s.walk_quest, s.journey) do
            nil -> data
            target -> Map.put(data, :target, target)
          end

        ProgressFile.write(path, data)
        Process.put(:day_one_progress_written_ms, now)
        %{s | progress_written_ms: now}
      else
        s
      end
    else
      s
    end
  end

  # The accepted, unfinished quests for the progress file (a failed lookup gives none, never a crash).
  defp active_quests_view(s) do
    lookup = fn id ->
      case Knowledge.info(id) do
        nil ->
          nil

        info ->
          {Knowledge.title(id),
           for o <- info.objectives do
             {o.id, Knowledge.objective_text(o.id), BezgelorWorld.Quest.Info.max_progress(o)}
           end}
      end
    end

    ProgressFile.active_quests(quest_log(s).quests, @accepted, lookup)
  rescue
    _ -> []
  catch
    :exit, _ -> []
  end

  defp note(s, text),
    do: %{
      s
      | report: Report.note(s.report, "[#{round(elapsed_s(s))} s, level #{s.level}] " <> text)
    }

  # A point `d` units from `target` towards `from`.
  # The point `d` from the target on the bot's side, or the bot's own point when it already stands
  # within `d` of the target (no walk to a point it is in reach of).
  defp near({tx, ty, tz}, {fx, _fy, fz} = from, d) do
    dist = :math.sqrt((fx - tx) ** 2 + (fz - tz) ** 2)

    cond do
      dist <= d and dist >= 0.01 ->
        from

      dist < 0.01 ->
        {tx + d, ty, tz}

      true ->
        {tx + (fx - tx) / dist * d, ty, tz + (fz - tz) / dist * d}
    end
  end

  defp round_pos({x, y, z}), do: {round(x), round(y), round(z)}

  defp elapsed_s(s), do: (now_ms() - s.started_ms) / 1000
  defp now_ms, do: System.monotonic_time(:millisecond)

  defp safe(fun) do
    fun.()
  rescue
    _ -> nil
  catch
    :exit, _ -> nil
  end

  # -- handles for the coverage sweep (BezgelorWorld.Sweep.Player) ---------------------------
  #
  # The sweep drives one quest at a time through the same session code as the day-one bot
  # (connect, character creation, world entry, packet pump, GM teleport, zone reads), so the
  # wire behaviour is the same. These are thin public doors on the private functions.

  @doc false
  def sweep_new(config) do
    now = now_ms()

    Process.delete(:day_one_last)
    Clock.reset()

    %__MODULE__{
      config: config,
      report: Report.new(Map.drop(config, [:account, :session_key])),
      account: config.account,
      started_ms: now,
      deadline_ms: now + config.time_budget_s * 1000,
      last_progress_ms: now
    }
  end

  @doc false
  def sweep_connect(s), do: s |> connect() |> create_character()

  @doc false
  def sweep_enter(s), do: enter_world(s)

  @doc false
  def sweep_close(s), do: if(s.client, do: TestClient.close(s.client))

  @doc false
  def sweep_pump(s, ms), do: pump(s, ms)

  @doc false
  def sweep_await(s, pred, timeout), do: await(s, pred, timeout)

  @doc false
  def sweep_await_since(s, since, pred, timeout), do: await_since(s, since, pred, timeout)

  @doc false
  def sweep_send(s, opcode, payload), do: send_msg(s, opcode, payload)

  @doc false
  def sweep_chat(s, text), do: chat(s, text)

  # A GM command that sets a run up (its level), allowed in strict mode too: see `setup_chat/2`.
  @doc false
  def sweep_setup_chat(s, text), do: setup_chat(s, text)

  @doc false
  def sweep_teleport(s, world, position), do: teleport(s, world, position)

  @doc false
  def sweep_settle(s), do: settle_world_change(s)

  @doc false
  def sweep_move_to(s, position, face \\ nil), do: move_to(s, position, face)

  @doc false
  def sweep_zone_check(s), do: zone_check(s)

  @doc false
  def sweep_quest_log(s), do: quest_log(s)

  @doc false
  def sweep_creatures_near(s, position, range, include_dead \\ false),
    do: creatures_near(s, position, range, include_dead)

  @doc false
  def sweep_creature(s, guid), do: creature(s, guid)

  @doc false
  def sweep_find_unit(s, creature_id, position, range),
    do: find_unit(s, creature_id, position, range)

  @doc false
  def sweep_alive?(c), do: alive?(c)

  @doc false
  def sweep_level(s), do: current_level(s)

  @doc false
  def sweep_answer_csi(s, cast, spell4), do: answer_csi(s, cast, spell4)

  @doc false
  def sweep_near(target, from, d), do: near(target, from, d)

  @doc false
  def sweep_now_ms, do: now_ms()

  @doc false
  # The day-one turn-in (room for the rewards, then ClientQuestComplete), for the bag tests.
  def sweep_turn_in(s, quest_id), do: turn_in(%{s | level: current_level(s)}, %{id: quest_id})

  @doc false
  # The day-one accept: the walk to the giver at `position` and its offer.
  def sweep_accept(s, quest_id, giver, position), do: accept(s, {quest_id, giver, position, 1})

  @doc false
  def sweep_manage_bags(s), do: s |> equip_upgrades() |> manage_bags()

  @doc false
  # One step of the run on an accepted quest (its action set first, then `work_on`: the first
  # open objective), for the scenario tests.
  def sweep_work_on(s, quest_id) do
    s = maybe_level_up(s)
    log = quest_log(s)
    work_on(s, Map.fetch!(log.quests, quest_id), log)
  end

  @doc false
  # One path mission of the character's path, as the interleave plays it (`path_mission/2`), for the
  # session tests. `slice_s` bounds it as `DAY_ONE_PATH_SLICE` does.
  def sweep_path_mission(s, mission_id, slice_s \\ nil) do
    m = BezgelorData.Paths.mission(mission_id)
    until = slice_s && now_ms() + round(slice_s * 1000)
    s = path_mission(%{s | slice_until_ms: until}, m)
    %{s | slice_until_ms: nil}
  end

  @doc false
  def sweep_path_completed?(s, mission_id), do: path_completed?(s, mission_id)

  @doc false
  def sweep_path_started?(s, mission_id), do: path_started?(s, mission_id)

  @doc false
  def sweep_path_flags(s, mission_id), do: path_flags(s, mission_id)
end
