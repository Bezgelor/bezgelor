defmodule BezgelorWorld.Sweep.Player do
  @moduledoc """
  Part B of the coverage sweep: one quest played by a fresh headless character through the real
  listeners and handlers (the day-one bot's session code, `BezgelorWorld.DayOne.Bot.sweep_*`).

  The point is the mechanics, not navigation: the character is raised to the quest's level by GM command,
  teleported (GM) beside each thing it needs, and then does what a client does there:

    * accept: ClientEntityInteract + ClientQuestAccept at a live giver (a GM-free, realistic accept). Quests
      that need earlier quests get those written as completed before the character enters the world
      (recorded as `seeded`); a communicator quest is mentioned by ClientCommunicatorAction. No other
      shortcut exists, so a quest that cannot be accepted this way fails or is skipped, with the reason.
    * each objective, by what `DayOne.Knowledge.plan/1` says it needs: ClientActivateUnitCast /
      ClientActivateUnit on a live target unit and a wait for the cast; talk (ClientEntityInteract);
      kill (a GM kill: `Zone.Instance.damage_creature/4` by the player, so the kill credits the player as
      a fight would); the quest ability (ClientCastObjectiveAbility); a map marker or zone (a move there);
      buying from a vendor.
    * checks per objective: the progress reached the objective's total (the quest log as stored), the client
      was sent a ServerQuestObjectiveUpdate for it, and - for activations of objectives that need more than
      one - a second activation of the same unit did not count again.
    * checks per quest item with a use spell (ItemSpecial): the item arrived, ClientItemUse started its cast,
      and it was used up or went on cooldown.
    * the turn-in at a live receiver (ClientQuestComplete), checked in the log and by the client's
      ServerQuestStateChange.

  Every step has a timeout; a quest that overruns its time budget stops with what it had.
  A result is `%{checks: [%{name, status, detail}]}` with statuses `"pass"`, `"fail"` and `"skipped"`
  (with the reason); objectives and the quest roll the statuses up.
  """

  alias BezgelorDb.Accounts
  alias BezgelorWorld.DayOne.{Bot, Knowledge, LogCapture, Wire}
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Quest.Store, as: QuestStore
  alias BezgelorWorld.Sweep.{Planner, Scope}
  alias BezgelorWorld.Zone.Instance

  @accepted 1
  @achieved 2
  @completed 3

  # How close the client must stand to use a unit: the activate prompt's reach. A GM
  # teleport lands two units from the place, so this is enough to make every action.
  @reach 5.0

  # CastResult: spell cooldown / no charges (the cast is refused and the player waits).
  @cast_result_cooldown 0x0F
  @cast_result_no_charges 0xB6

  # CharacterCreation start: Nexus (veteran).
  @veteran 3

  defstruct [:quest, :s, :deadline, :mark, :plan, checks: [], objectives: [], notes: [], seeded: [], accept_method: nil, coverage_skip: nil]

  # -- one quest ---------------------------------------------------------------------------

  @doc """
  Play `quest` (a `Scope.quests/0` entry) as `faction`. `opts`: `:port`, `:oracle` (default false),
  `:budget_ms` (default 240 s).
  """
  def run(quest, faction, opts) do
    started = System.monotonic_time(:millisecond)
    mark = LogCapture.mark()
    budget = Keyword.get(opts, :budget_ms, 240_000)

    base = %{
      quest: quest.id,
      title: quest.title,
      zone: quest.zone,
      faction: Atom.to_string(faction),
      level: quest.level
    }

    result =
      case Knowledge.covered_elsewhere(quest.id) do
        nil ->
          try do
            case prepare(quest, faction, opts) do
              {:skip, reason} ->
                %{checks: [check("setup", "skipped", reason)], objectives: [], seeded: [], accept_method: nil, notes: []}

              {:cannot_plan, reason} ->
                %{checks: [check("setup", "skipped", "cannot plan: " <> reason)], objectives: [], seeded: [], accept_method: nil, notes: []}

              {:ok, p} ->
                p = %{p | deadline: started + budget, mark: mark}

                try do
                  p |> play() |> finish_result()
                after
                  Bot.sweep_close(p.s)
                end
            end
          rescue
            e ->
              %{
                checks: [check("run", "fail", "crashed: " <> String.slice(Exception.format(:error, e, __STACKTRACE__), 0, 600))],
                objectives: [],
                seeded: [],
                accept_method: nil,
                notes: []
              }
          catch
            :throw, {:sweep_budget, reason} ->
              %{checks: [check("run", "fail", reason)], objectives: [], seeded: [], accept_method: nil, notes: []}

            :throw, {:sweep_skip, reason} ->
              %{checks: [check("setup", "skipped", reason)], objectives: [], seeded: [], accept_method: nil, notes: []}

            kind, reason ->
              %{checks: [check("run", "fail", "#{kind}: #{inspect(reason) |> String.slice(0, 300)}")], objectives: [], seeded: [], accept_method: nil, notes: []}
          end

        reason ->
          %{checks: [check("setup", "skipped", reason)], objectives: [], seeded: [], accept_method: nil, notes: []}
      end

    result
    |> Map.merge(base)
    |> Map.put(:duration_s, Float.round((System.monotonic_time(:millisecond) - started) / 1000, 1))
    |> Map.put(:status, status(result))
    |> Map.put(:server_problems, LogCapture.problems(mark) |> Enum.map(&String.slice(&1, 0, 240)) |> Enum.uniq() |> Enum.take(6))
  end

  # A quest the sweep could not place (a zone objective with no place) is skipped, not failed: its objectives
  # that did run keep their checks, the reason is reported once.
  defp status(%{coverage_skip: reason} = result) when is_binary(reason) do
    if "fail" in Enum.map(result.checks ++ Enum.map(result.objectives, &%{status: &1.status}), & &1.status) do
      "fail"
    else
      "skipped"
    end
  end

  defp status(result), do: rollup(result.checks ++ Enum.map(result.objectives, &%{status: &1.status}))

  defp finish_result(p) do
    checks =
      case p.coverage_skip do
        nil -> Enum.reverse(p.checks)
        reason -> [check("coverage", "skipped", reason) | Enum.reverse(p.checks)]
      end

    %{checks: checks, objectives: Enum.reverse(p.objectives), seeded: p.seeded, accept_method: p.accept_method, notes: Enum.reverse(p.notes), coverage_skip: p.coverage_skip}
  end

  defp rollup(checks) do
    statuses = Enum.map(checks, & &1.status)

    cond do
      "fail" in statuses -> "fail"
      statuses != [] and Enum.all?(statuses, &(&1 == "skipped")) -> "skipped"
      true -> "pass"
    end
  end

  defp check(name, status, detail), do: %{name: name, status: status, detail: detail}

  defp add(p, name, status, detail), do: %{p | checks: [check(name, status, detail) | p.checks]}

  # -- character -----------------------------------------------------------------------------

  defp prepare(quest, faction, opts) do
    info = quest.info

    case Planner.plan(quest.id, faction) do
      {:cannot_plan, reason} ->
        {:cannot_plan, reason}

      {:ok, plan} ->
        race = plan.race
        class = plan.class
        faction_id = Scope.faction_id(faction)

        case creation(class, faction_id, race) do
          nil ->
            {:skip, "no CharacterCreation row for race #{race}, class #{class}, faction #{faction_id}"}

          {creation_id, race} ->
            email = "sweep#{System.unique_integer([:positive])}@test.com"
            {:ok, account} = Accounts.create_account(email, "password123")
            key = :crypto.strong_rand_bytes(16)
            {:ok, account} = Accounts.update_session_key(account, Base.encode16(key))

            config = %{
              port: Keyword.fetch!(opts, :port),
              account: account,
              email: email,
              session_key: key,
              creation_id: creation_id,
              class: class,
              class_name: "sweep",
              race: race,
              race_name: "race#{race}",
              faction: faction_id,
              faction_name: Atom.to_string(faction),
              start: @veteran,
              path: plan.path || 0,
              mode: :fast,
              target_level: 15,
              time_budget_s: 3600,
              worlds: [],
              oracle: Keyword.get(opts, :oracle, false),
              name: "Sw" <> Integer.to_string(rem(System.unique_integer([:positive]), 10_000_000_000))
            }

            s = Bot.sweep_new(config) |> Bot.sweep_connect()
            seeded = seed_plan(s.character_id, plan)
            s = Bot.sweep_enter(s)

            level = Enum.max([Info.field(info, :conLevel), Info.field(info, :preq_level), plan.level || 0, 1])
            s = Bot.sweep_chat(s, "character level #{level}")
            {s, _} = Bot.sweep_pump(s, 1_500)
            s = grant_reputations(s, plan.reputations)

            {:ok, %__MODULE__{quest: quest, s: s, seeded: seeded, plan: plan}}
        end
    end
  end

  defp creation(class, faction, race) do
    rows =
      BezgelorData.Store.list(:character_creations)
      |> Enum.filter(fn r ->
        g = &(Map.get(r, &1) || Map.get(r, String.to_atom(to_string(&1))))
        g.(:classId) == class and g.(:factionId) == faction and g.(:characterCreationStartEnum) == @veteran and g.(:sex) == 0 and g.(:enabled) != false and g.(:raceId) == race
      end)

    case rows do
      [r | _] -> {Map.get(r, :id) || Map.get(r, :ID), race}
      [] -> nil
    end
  end

  # The plan's setup, written before the character enters the world through the same stores the game
  # writes quest state and achievements: earlier quests as Accepted/Achieved/Completed with their
  # planned objective progress, achievements completed. Zone and reputation are applied after entry.
  defp seed_plan(character_id, plan) do
    seeded = seed_quests(character_id, plan)
    seed_achievements(character_id, plan.achievements)
    seeded
  end

  defp seed_quests(character_id, plan) do
    normalized =
      Map.new(plan.quest_states, fn {q, state} -> {q, %{state: state, objectives: %{}}} end)

    wanted =
      Enum.reduce(plan.objectives, normalized, fn {q, objectives}, acc ->
        Map.update(acc, q, %{state: @accepted, objectives: objectives}, fn entry ->
          Map.update(entry, :objectives, objectives, &Map.merge(&1, objectives))
        end)
      end)

    for {q, entry} <- wanted do
      state = Map.get(entry, :state, @accepted)
      objectives = write_objectives(q, Map.get(entry, :objectives, %{}), state)

      if state == @completed do
        QuestStore.impl().complete_quest(character_id, %{id: q, state: @completed, flags: 0, objectives: objectives, reset: nil})
      else
        QuestStore.impl().save_quest(character_id, %{id: q, state: state, flags: 0, objectives: objectives, reset: nil})
      end

      q
    end
  end

  # The objective vector for a quest, with the planned progress at its indexes (0 elsewhere).
  defp write_objectives(quest_id, planned, state) do
    count = if state == @completed, do: 0, else: objective_count(quest_id)

    Enum.map(0..(count - 1)//1, fn index -> Map.get(planned, index, 0) end)
  end

  defp objective_count(quest_id) do
    with {:ok, info} <- Info.get(quest_id), do: length(info.objectives), else: (_ -> 0)
  end

  defp seed_achievements(_character_id, []), do: :ok

  defp seed_achievements(character_id, ids) do
    rows = for id <- ids, do: %{achievement_id: id, data0: 0, data1: 0, date_completed: DateTime.utc_now()}
    BezgelorWorld.Progress.Store.impl().save_achievements(character_id, rows)
  end

  # Reputation objectives are the standing itself: set it by GM command (the same the reputation
  # session test uses), one per faction.
  defp grant_reputations(s, reputations) do
    Enum.reduce(reputations, s, fn {faction, amount}, s ->
      s = Bot.sweep_chat(s, "reputation set #{faction} #{amount}")
      {s, _} = Bot.sweep_pump(s, 800)
      s
    end)
  end

  # -- time ------------------------------------------------------------------------------------

  defp over?(p), do: System.monotonic_time(:millisecond) > p.deadline
  defp guard(p), do: if(over?(p), do: throw({:sweep_budget, "quest time budget used up"}), else: p)

  defp pump(p, ms) do
    {s, _} = Bot.sweep_pump(p.s, ms)
    %{p | s: s}
  end

  # -- the quest -------------------------------------------------------------------------------

  defp play(p) do
    p = accept(p)

    if accepted?(p) do
      p = p |> check_pushed_items() |> run_objectives()

      p =
        if p.coverage_skip do
          # The quest needs a place the harness cannot find; its objectives that ran keep their checks, the
          # follow-up (achieved, turn-in) is not held against it.
          add(p, "achieved", "skipped", p.coverage_skip) |> add("turn_in", "skipped", p.coverage_skip)
        else
          p = check_achieved(p)
          if state(p) == @achieved, do: turn_in(p), else: skip_turn_in(p)
        end

      item_checks(p)
    else
      p
    end
  end

  defp accepted?(p), do: state(p) in [@accepted, @achieved, @completed]

  defp state(p), do: QuestLog.quest_state(Bot.sweep_quest_log(p.s), p.quest.id)

  # -- accept ------------------------------------------------------------------------------------

  defp accept(p) do
    q = p.quest
    givers = Relations.givers(q.id)

    place =
      for cid <- givers, pl <- Scope.places(cid), do: {cid, pl}

    # A prerequisite that needs a zone (InSubZone) is met by standing in it and reporting it with a
    # real ClientZoneChange, as a client does; do that before looking for the giver.
    p = ensure_plan_zone(p)
    visible = if place == [], do: nil, else: giver_in_view(p, givers)

    cond do
      visible != nil ->
        accept_from_giver(p, visible)

      Info.communicator_received?(q.info) ->
        accept_by_communicator(p)

      place != [] ->
        # A giver with spawns in several zones (an expedition's Freight Supervisor Lola stands in
        # each zone): the one inside the prerequisite's zone, then one in this world.
        {cid, pl} = Enum.min_by(place, fn {_c, pl} -> {not in_plan_zone?(p, pl.area_id), pl.world != p.s.world} end)
        p = go(p, pl.world, pl.position)

        case live_unit(p, cid, pl.position) do
          nil ->
            add(p, "accept", "fail", "giver #{cid} (#{Knowledge.creature_name(cid)}) is not live near #{inspect(round_pos(pl.position))} in world #{pl.world}")

          unit ->
            accept_from_unit(p, cid, unit, pl)
        end

      true ->
        add(p, "accept", "skipped", "no live quest giver and not a communicator quest")
    end
  end

  defp accept_from_giver(p, {cid, unit}) do
    accept_from_unit(p, cid, unit, nil)
  end

  defp accept_from_unit(p, cid, unit, pl) do
    q = p.quest
    p = %{p | accept_method: "giver ClientEntityInteract + ClientQuestAccept"}
    since = p.s.pkt_seq
    s = Bot.sweep_send(p.s, :client_entity_interact, Wire.interact(unit.entity.guid))
    {s, _} = Bot.sweep_await(s, &match?({:server_dialog_start, _}, &1), 8_000)
    s = Bot.sweep_send(s, :client_quest_accept, Wire.quest_accept(q.id))
    {s, got} = Bot.sweep_await(s, &quest_state?(&1, q.id, [@accepted, @achieved]), 12_000)
    p = %{p | s: s}

    where = if pl, do: " (spawn #{inspect(round_pos(pl.position))})", else: ""

    if got,
      do: add(p, "accept", "pass", "accepted from #{Knowledge.creature_name(cid)} (#{cid})"),
      else: add(p, "accept", "fail", "no ServerQuestStateChange Accepted from #{Knowledge.creature_name(cid)} (#{cid}); #{refusal_reason(p)}; the giver stood at #{inspect(round_pos(unit.entity.position))}#{where}; packets since the interaction: #{ops_since(p, since)}; #{Enum.join(Enum.take(p.notes, 2), " | ")}")
  end

  defp accept_by_communicator(p) do
    q = p.quest
    p = %{p | accept_method: "communicator ClientCommunicatorAction + ClientQuestAccept"}
    s = Bot.sweep_send(p.s, :client_communicator_action, Wire.communicator_action(q.id, true))
    {s, _} = Bot.sweep_pump(s, 800)
    s = Bot.sweep_send(s, :client_quest_accept, Wire.quest_accept(q.id))
    {s, got} = Bot.sweep_await(s, &quest_state?(&1, q.id, [@accepted, @achieved]), 12_000)
    p = %{p | s: s}
    if got, do: add(p, "accept", "pass", "accepted by communicator"), else: add(p, "accept", "fail", "communicator accept refused; #{refusal_reason(p)}")
  end

  # A giver visible from where the character stands now (the plan may have placed it in a zone).
  defp giver_in_view(p, givers) do
    p.s
    |> Bot.sweep_creatures_near(p.s.position, 200.0, false)
    |> Enum.filter(&(&1.entity.creature_id in givers and Bot.sweep_alive?(&1)))
    |> Enum.min_by(&Knowledge.distance(&1.entity.position, p.s.position), fn -> nil end)
    |> case do
      nil -> nil
      unit -> {unit.entity.creature_id, unit}
    end
  end

  # Ensure the prerequisite's zone, if any: stand in it and report it with ClientZoneChange.
  defp ensure_plan_zone(%{plan: %{zone: zone}} = p) when is_integer(zone) do
    if in_zone?(p.s.world_zone, zone), do: p, else: enter_plan_zone(p, zone)
  end

  defp ensure_plan_zone(p), do: p

  defp in_plan_zone?(%{plan: %{zone: zone}}, area) when is_integer(zone), do: in_zone?(area, zone)
  defp in_plan_zone?(_p, _area), do: false

  defp in_zone?(nil, _zone), do: false
  defp in_zone?(current, zone), do: zone_inside?(current, zone, 0)
  defp zone_inside?(current, zone, _d) when current == zone, do: true
  defp zone_inside?(_current, _zone, d) when d > 16, do: false

  defp zone_inside?(current, zone, depth) do
    case BezgelorData.Store.get(:zones, current) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
        zone_inside?(parent, zone, depth + 1)

      _ ->
        false
    end
  end

  defp enter_plan_zone(p, zone) do
    case plan_zone_place(p, zone) do
      nil ->
        # The planned zone has no place the sweep can stand in (no marker, exit or live spawn):
        # the prerequisite cannot be met, so the run is skipped, not taken to a refused accept.
        throw({:sweep_skip, "cannot plan: no place in zone #{zone}"})

      {world, pos, reported} ->
        p = go(p, world, pos)
        s = Bot.sweep_send(p.s, :client_zone_change, Wire.zone_change(p.s.world_zone || 0, reported))
        pump(%{p | s: %{s | world_zone: reported}}, 800)
    end
  end

  # A place in `zone` in a world the quest's givers stand in (else any world), preferring one a giver
  # is visible from so the quest can then be taken from it.
  defp plan_zone_place(p, zone) do
    worlds =
      case for(cid <- Relations.givers(p.quest.id), pl <- Scope.places(cid), do: pl.world) do
        [] -> Scope.worlds()
        ws -> Enum.uniq(ws)
      end

    for world <- worlds,
        {pos, reported} <- [Knowledge.place_in_zone(world, zone, %{})],
        is_tuple(pos) do
      {world, pos, reported}
    end
    |> Enum.sort_by(&place_preference(p, &1))
    |> List.first()
  end

  # Nearer givers first, so a giver is visible from the place when possible.
  defp place_preference(p, {world, pos, _reported}) do
    givers =
      for cid <- Relations.givers(p.quest.id), pl <- Scope.places(cid), pl.world == world, do: pl.position

    case givers do
      [] -> 1.0e12
      _ -> givers |> Enum.map(&Knowledge.distance(&1, pos)) |> Enum.min()
    end
  end

  # What the log says about why a quest was not accepted (the same checks the server makes).
  defp refusal_reason(p) do
    info = p.quest.info
    level = Bot.sweep_level(p.s)
    log = Bot.sweep_quest_log(p.s)
    givers = Relations.givers(p.quest.id)

    character = BezgelorDb.Characters.get_character(p.s.character_id)

    unit =
      Map.merge(BezgelorWorld.Sweep.Semantics.full_unit(), %{
        level: level,
        race: character.race,
        class: character.class,
        faction: character.faction_id,
        quests: log
      })

    ctx = %{
      visible_creatures: MapSet.new(givers),
      level: level,
      race: character.race,
      class: character.class,
      faction: character.faction_id,
      meets_prerequisite: &BezgelorWorld.Spell.Prerequisite.met?(&1, unit),
      communicator_offers?: fn _ -> false end,
      item: nil,
      shared: false,
      now: DateTime.utc_now()
    }

    said =
      for {_, _level, text} <- LogCapture.since(p.mark), String.contains?(text, "[Quest]") and String.contains?(text, "refused"), do: String.slice(text, 0, 200)

    said = if said == [], do: "", else: "; the server logged: " <> hd(Enum.reverse(said))

    where =
      case Instance.get_entity({p.s.world, p.s.instance}, p.s.guid) do
        {:ok, e} -> "; the zone has the player at #{inspect(round_pos(e.position))}, the bot thinks #{inspect(round_pos(p.s.position))}, world #{p.s.world}"
        _ -> "; the player is not in zone #{inspect({p.s.world, p.s.instance})}"
      end

    near = Instance.creatures_in_range({p.s.world, p.s.instance}, p.s.position, 200.0, true)
    giver_near = Enum.filter(near, &(&1.entity.creature_id in givers))

    where =
      where <>
        "; creatures within 200: #{length(near)}, givers among them: #{inspect(Enum.map(giver_near, &{&1.entity.creature_id, round_pos(&1.entity.position), Map.get(&1, :despawned)}))}"

    said = said <> where

    case QuestLog.accept(log, p.quest.id, ctx) do
      {:error, reason} ->
        "the quest log's own check says #{inspect(reason)} (level #{level}, prerequisite quests #{inspect(info.prerequisite_quests)}, prerequisite #{Info.field(info, :prerequisiteId)})" <> said

      {:ok, _, _} ->
        "the quest log's own check passes with the giver in view; the zone refused" <> said

      other ->
        "unexpected check result #{inspect(other) |> String.slice(0, 100)}" <> said
    end
  end

  # The kinds of packets received since mark `since`, with counts (what the server did instead).
  defp ops_since(p, since) do
    p.s.recent
    |> Enum.filter(fn {n, op, _} -> n > since and op not in [:server_entity_command, :server_entity_create, :server_entity_destroy] end)
    |> Enum.map(&elem(&1, 1))
    |> Enum.frequencies()
    |> Enum.map_join(", ", fn {op, n} -> "#{op}x#{n}" end)
    |> case do
      "" -> "none"
      text -> String.slice(text, 0, 300)
    end
  end

  defp quest_state?({:server_quest_state_change, data}, quest_id, states) do
    {q, st} = Wire.quest_state(data)
    q == quest_id and st in states
  end

  defp quest_state?(_, _, _), do: false

  # -- pushed items ---------------------------------------------------------------------------------

  defp check_pushed_items(p) do
    Enum.reduce(Info.pushed_items(p.quest.info), p, fn {item_id, count}, p ->
      have = bag_items(p) |> Enum.filter(&(&1.item_id == item_id)) |> Enum.map(& &1.quantity) |> Enum.sum()

      cond do
        have >= count -> add(p, "pushed_item #{item_id}", "pass", "#{have} in the bag")
        true -> add(p, "pushed_item #{item_id}", "fail", "pushed #{count} of item #{item_id}, the bag holds #{have}")
      end
    end)
  end

  defp bag_items(p), do: for(i <- BezgelorDb.Inventory.get_items(p.s.character_id), i.container_type == :bag, do: i)

  # -- objectives -----------------------------------------------------------------------------------

  defp run_objectives(p) do
    p.quest.info.objectives
    |> Enum.with_index()
    |> Enum.reduce(p, fn {o, idx}, p ->
      p = guard(p)
      result = objective(p, o, idx)
      %{result.p | objectives: [Map.delete(result.entry, :p) | result.p.objectives]}
    end)
  end

  defp objective(p, o, idx) do
    plan = Knowledge.plan(o)
    entry = %{id: o.id, index: idx, type: o.type, text: Knowledge.objective_text(o.id), plan: plan_name(plan), count: o.count}
    max = Info.max_progress(o)

    cond do
      Info.optional?(o) ->
        skipped(p, entry, "optional objective")

      Info.undriven?(o) ->
        skipped(p, entry, "undriven objective: completes with the quest")

      done?(p, idx, max) ->
        skipped(p, entry, "already complete (credited by an earlier step)")

      true ->
        {p, checks} =
          case plan do
            # Units that count only in the order the objective's text gives
            # (ObjectiveRules.activation_order/1, Bug Zapper 6891): `plan` lists them in that order.
            {:activate, order} when order != [] ->
              if ObjectiveRules.activation_order(o) == order,
                do: drive_in_order(p, o, idx, order, max),
                else: drive(p, o, idx, plan, max)

            _ ->
              drive(p, o, idx, plan, max)
          end
        status = rollup(checks)
        %{p: p, entry: Map.merge(entry, %{checks: checks, status: status})}
    end
  end

  defp skipped(p, entry, reason),
    do: %{p: p, entry: Map.merge(entry, %{checks: [check("objective", "skipped", reason)], status: "skipped"})}

  defp kind_label({:spell, _}), do: "cast"
  defp kind_label({:item, item_id}), do: "use of item #{item_id}"
  defp kind_label(kind), do: Atom.to_string(kind)

  defp plan_name({kind, _}) when is_atom(kind), do: Atom.to_string(kind)
  defp plan_name({kind, _, _}) when is_atom(kind), do: Atom.to_string(kind)
  defp plan_name(_), do: "unknown"

  defp progress(p, idx) do
    case Map.get(Bot.sweep_quest_log(p.s).quests, p.quest.id) do
      %{objectives: objs} -> Enum.at(objs, idx, 0) || 0
      _ -> 0
    end
  end

  defp done?(p, idx, max), do: progress(p, idx) >= max

  # A ServerQuestObjectiveUpdate for this objective since packet mark `since`.
  defp update_seen?(p, since, idx) do
    Enum.any?(p.s.recent, fn {n, op, data} ->
      n > since and op == :server_quest_objective_update and
        match?({q, i, _} when q == p.quest.id and i == idx, Wire.objective_update(data))
    end)
  end

  # -- driving one objective -------------------------------------------------------------------------

  # `{player, attackers fought}`, once the step is done or the time is over.
  defp hold(p, idx, holdout, max, until, kills \\ 0) do
    p = guard(p)

    if progress(p, idx) >= max or System.monotonic_time(:millisecond) > until do
      {p, kills}
    else
      {p, kills} =
        case Enum.find_value(Knowledge.attackers(holdout), &live_unit(p, &1, holdout.position)) do
          nil -> {pump(p, 1_000), kills}
          unit -> {act(p, :kill, unit), kills + 1}
        end

      hold(p, idx, holdout, max, until, kills)
    end
  end

  defp drive(p, o, idx, {kind, ids}, max) when kind in [:kill, :activate, :talk] do
    since = p.s.pkt_seq
    {p, acted, double, stats} = loop_units(p, o, idx, kind, ids, max)
    p = pump(p, 600)
    reached = progress(p, idx)

    checks =
      [
        if(acted == 0,
          do: check("progress", "fail", "no live #{kind_label(kind)} target of #{inspect(Enum.take(ids, 4))} found near its spawn" <> " (#{stats.places} places)"),
          else:
            if(reached >= max,
              do: check("progress", "pass", "#{reached} of #{max} after #{acted} #{kind_label(kind)}s"),
              else: check("progress", "fail", "#{reached} of #{max} after #{acted} #{kind_label(kind)}s" <> stats_text(acted, stats))
            )
        )
      ] ++
        if(reached > 0,
          do: [
            if(update_seen?(p, since, idx),
              do: check("progress_update", "pass", "ServerQuestObjectiveUpdate received"),
              else: check("progress_update", "fail", "progress moved to #{reached} but the client got no ServerQuestObjectiveUpdate for it")
            )
          ],
          else: []
        ) ++ double

    {p, checks}
  end

  # The units have no activation of their own: the quest's item is used on each of them
  # (Knowledge.plan's {:use_item, item, ids}; the item a quest-gated objective gets on accept).
  defp drive(p, o, idx, {:use_item, item_id, ids}, max) do
    since = p.s.pkt_seq
    {p, acted, double, stats} = loop_units(p, o, idx, {:item, item_id}, ids, max)
    p = pump(p, 600)
    reached = progress(p, idx)

    checks =
      [
        if(acted == 0,
          do: check("progress", "fail", "no live target of #{inspect(Enum.take(ids, 4))} found near its spawn (#{stats.places} places)"),
          else:
            if(reached >= max,
              do: check("progress", "pass", "#{reached} of #{max} after #{acted} uses of item #{item_id}"),
              else: check("progress", "fail", "#{reached} of #{max} after #{acted} uses of item #{item_id}" <> stats_text(acted, stats))
            )
        )
      ] ++
        if(reached > 0,
          do: [
            if(update_seen?(p, since, idx),
              do: check("progress_update", "pass", "ServerQuestObjectiveUpdate received"),
              else: check("progress_update", "fail", "progress moved to #{reached} but the client got no ServerQuestObjectiveUpdate for it")
            )
          ],
          else: []
        ) ++ double

    {p, checks}
  end

  defp drive(p, o, idx, {:location, places}, max), do: drive_location(p, o, idx, places, max)

  # A ride (BezgelorWorld.Escorts): board the quest vehicle (ClientVehicleBoard) and stay on to the end
  # of its route, where the server sets the rider down and the objective is done.
  defp drive(p, _o, idx, {:ride, vehicle}, max) do
    since = p.s.pkt_seq

    with {:ok, %{world_id: world, at: [x, y, z]}} <- BezgelorData.Store.get_vehicle_route(vehicle),
         p = go(p, world, {x, y, z}),
         %{entity: %{guid: unit}} <-
           p.s |> Bot.sweep_creatures_near({x, y, z}, 40.0, false) |> Enum.find(&(&1.entity.creature_id == vehicle)) do
      p = pump(%{p | s: Bot.sweep_send(p.s, :client_vehicle_board, Wire.vehicle_board(unit))}, 1_000)

      p =
        Enum.reduce_while(1..600, p, fn _, p ->
          p = guard(p)
          if done?(p, idx, max), do: {:halt, p}, else: {:cont, pump(p, 1_000)}
        end)

      moved_checks(p, idx, max, since, "riding #{vehicle} to the end of its route")
    else
      _ -> {p, [check("progress", "fail", "no quest vehicle #{vehicle} to board")]}
    end
  end

  # An escort or a watch (BezgelorWorld.Escorts): at the route's start (a watch: near its end) the server
  # walks a copy of the unit for this player (the newest unit of its creature); keep beside it until it
  # arrives.
  defp drive(p, _o, idx, {:escort, route}, max) do
    since = p.s.pkt_seq
    start = if route.kind == :watch, do: List.last(route.points), else: hd(route.points)
    p = go(p, route.world_id, start)

    p =
      if route.starts_on_use,
        do: start_holdout(p, %{world: route.world_id, position: start}, route.creature_id),
        else: p

    p =
      Enum.reduce_while(1..600, p, fn _, p ->
        p = guard(p)

        if done?(p, idx, max) or p.deadline < System.monotonic_time(:millisecond) do
          {:halt, p}
        else
          # (an ambush of its scene holds the unit up until it is beaten)
          foe = Enum.find_value(BezgelorWorld.Escorts.ambushers(route), &live_unit(p, &1, p.s.position))
          p = if foe, do: act(p, :kill, foe), else: p

          copy =
            p.s
            |> Bot.sweep_creatures_near(p.s.position, 150.0, false)
            |> Enum.filter(&(&1.entity.creature_id in BezgelorWorld.Escorts.creatures(route)))
            |> Enum.max_by(& &1.entity.guid, fn -> nil end)

          s = if copy && route.kind == :escort, do: Bot.sweep_move_to(p.s, copy.entity.position), else: p.s
          {:cont, pump(%{p | s: s}, 1_000)}
        end
      end)

    moved_checks(p, idx, max, since, "#{route.kind} of #{route.creature_id}")
  end

  # A holdout (Knowledge.plan's {:holdout, holdout}): use the unit that starts it (its own step may be an
  # optional one, which the sweep skips), then stand at its place and kill each wave as it comes.
  defp drive(p, _o, idx, {:holdout, holdout}, max) do
    since = p.s.pkt_seq

    p =
      case Knowledge.holdout_start(holdout) do
        {:unit, creature} -> start_holdout(p, holdout, creature)
        {o, i} -> if progress(p, i) > 0, do: p, else: p |> drive(o, i, Knowledge.plan(o), 1) |> elem(0)
        nil -> p
      end

    until = System.monotonic_time(:millisecond) + Knowledge.holdout_budget(holdout)
    {p, kills} = p |> go(holdout.world, holdout.position) |> hold(idx, holdout, max, until)
    {p, checks} = moved_checks(p, idx, max, since, "the waves of its holdout")

    # (a step its marker did, with no wave to fight, is the bug of #1294 and #1332)
    fought =
      if kills > 0,
        do: check("waves", "pass", "#{kills} attackers fought"),
        else: check("waves", "fail", "the step was done, or its time ran out, with no attacker to fight")

    {p, checks ++ [fought]}
  end

  # VirtualCollect whose group holds both objects to use and creatures to fight: the usable ones are
  # activated, the rest fought, until the objective is full. A use counts at once or, as a kill,
  # when the loot it left is taken (a kill for a hidden step: at once too), so a mixed group works in either order.
  defp drive(p, o, idx, {:mixed, use, fight}, max) do
    {p, use_checks} = if use == [], do: {p, []}, else: drive(p, o, idx, {:activate, use}, max)

    if progress(p, idx) >= max or fight == [] do
      {p, use_checks}
    else
      {p, fight_checks} = drive(p, o, idx, {:kill, fight}, max)
      {p, use_checks ++ fight_checks}
    end
  end

  defp drive(p, o, idx, {:zone, zone_id}, max) do
    case Knowledge.place_in_zone(p.s.world, zone_id, o) do
      {pos, reported} when is_tuple(pos) ->
        since = p.s.pkt_seq
        p = go(p, p.s.world, pos)
        s = Bot.sweep_send(p.s, :client_zone_change, Wire.zone_change(p.s.world_zone || 0, reported))
        p = pump(%{p | s: %{s | world_zone: reported}}, 800)
        moved_checks(p, idx, max, since, "entering zone #{zone_id}")

      _ ->
        {coverage_skip(p, "no place in zone #{zone_id} (no marker, exit or live spawn there)"), [check("progress", "skipped", "no place found in zone #{zone_id}")]}
    end
  end

  defp drive(p, o, idx, {:spell, spell, ids}, max) do
    since = p.s.pkt_seq

    {p, acted, stats} =
      if ids == [] do
        # No target named: the quest ability is cast on nothing, as often as the objective needs.
        Enum.reduce_while(1..min(max, 12), {p, 0, %{places: 0, live: 0}}, fn _, {p, acted, stats} ->
          p = guard(p)

          if progress(p, idx) >= max,
            do: {:halt, {p, acted, stats}},
            else: {:cont, {cast_ability(p, spell, 0), acted + 1, stats}}
        end)
      else
        {p, acted, _double, stats} = loop_units(p, o, idx, {:spell, spell}, ids, max)
        {p, acted, stats}
      end

    p = pump(p, 600)
    {p, checks} = moved_checks(p, idx, max, since, "#{acted} casts of quest ability spell #{spell}")
    {p, checks ++ stats_note(acted, stats, max, progress(p, idx))}
  end

  defp drive(p, o, idx, {:buy, buys}, max) do
    {vendor, index, _item} = hd(buys)
    pl = Scope.places(vendor) |> List.first()

    if pl do
      p = go(p, pl.world, pl.position)
      s = Bot.sweep_chat(p.s, "currency character add credits 5000")
      p = pump(%{p | s: s}, 800)

      case live_unit(p, vendor, pl.position) do
        nil ->
          {p, [check("progress", "fail", "vendor #{vendor} not live near its spawn")]}

        unit ->
          since = p.s.pkt_seq
          s = Bot.sweep_send(p.s, :client_entity_interact, Wire.interact(unit.entity.guid, 0x31))
          {s, _} = Bot.sweep_pump(s, 600)
          s = Bot.sweep_send(s, :client_vendor_purchase, Wire.vendor_purchase(index, max(o.count, 1)))
          p = pump(%{p | s: s}, 1_200)
          moved_checks(p, idx, max, since, "buying from vendor #{vendor}")
      end
    else
      {p, [check("progress", "skipped", "vendor has no spawn")]}
    end
  end

  defp drive(p, _o, _idx, plan, _max), do: {p, [check("objective", "skipped", skip_reason(plan))]}

  # The unit that starts a holdout counts for no step: go to it and use it once.
  defp start_holdout(p, holdout, creature) do
    p = go(p, holdout.world, holdout.position)

    case live_unit(p, creature, holdout.position) do
      nil -> add(p, "holdout_start", "fail", "creature #{creature}, which starts the holdout, is not there")
      unit -> p |> go(holdout.world, unit.entity.position) |> act(:activate, unit)
    end
  end

  # One round uses each unit of `order` once, in order, at the spawn of it nearest the player (a unit used
  # out of order starts the server's order again); the objective counts on the last. A second round is for a
  # round a press of which went wrong (no live unit, a cast cut short).
  defp drive_in_order(p, _o, idx, order, max) do
    since = p.s.pkt_seq

    {p, acted, missing} =
      Enum.reduce_while(1..2, {p, 0, []}, fn _round, {p, acted, _missing} ->
        {p, acted, missing} = ordered_round(p, order, acted)

        if over?(p) or progress(p, idx) >= max,
          do: {:halt, {p, acted, missing}},
          else: {:cont, {p, acted, missing}}
      end)

    p = pump(p, 600)
    reached = progress(p, idx)
    what = "#{reached} of #{max} after #{acted} activations in the order #{inspect(order)}"

    checks =
      [
        cond do
          reached >= max ->
            check("progress", "pass", what)

          missing != [] ->
            check("progress", "fail", what <> "; no live unit of #{inspect(missing)}")

          true ->
            check("progress", "fail", what)
        end
      ] ++
        if(reached > 0,
          do: [
            if(update_seen?(p, since, idx),
              do: check("progress_update", "pass", "ServerQuestObjectiveUpdate received"),
              else:
                check(
                  "progress_update",
                  "fail",
                  "progress moved to #{reached} but the client got no ServerQuestObjectiveUpdate for it"
                )
            )
          ],
          else: []
        )

    {p, checks}
  end

  defp ordered_round(p, order, acted) do
    Enum.reduce(order, {p, acted, []}, fn cid, {p, acted, missing} ->
      p = guard(p)

      place =
        cid
        |> Scope.places()
        |> Enum.min_by(
          fn pl -> {pl.world != p.s.world, Knowledge.distance(pl.position, p.s.position)} end,
          fn -> nil end
        )

      case place do
        nil ->
          {p, acted, missing ++ [cid]}

        pl ->
          p = go(p, pl.world, pl.position)

          case live_unit(p, cid, pl.position) do
            nil -> {p, acted, missing ++ [cid]}
            unit -> {act(p, :activate, unit), acted + 1, missing}
          end
      end
    end)
  end

  # An objective the sweep cannot determine through data: the whole quest is reported skipped with the reason
  # rather than failing the quest at its turn-in (the objective itself is fine; the harness has no place for it).
  defp coverage_skip(p, reason), do: %{p | coverage_skip: p.coverage_skip || reason}

  defp skip_reason({:event, id}), do: "public event #{id}: the sweep does not run events (covered by the event sessions)"
  defp skip_reason({:reputation, f}), do: "reputation threshold with faction #{f}: needs standing, not an action"
  defp skip_reason({:quest, q}), do: "CompleteQuest #{q}: credited when that quest completes"
  defp skip_reason({:follows_previous, 0}), do: "completes with the step before it (designed stand-in)"
  defp skip_reason({:follows_previous, e}), do: "event #{e} completes with the step before it"
  defp skip_reason({:training_room, z}), do: "Combat Training Room #{z}: covered by training_room_session_test"
  defp skip_reason({:unsupported, why}), do: "no generic action: #{why}"
  defp skip_reason(other), do: "no generic action for #{inspect(other) |> String.slice(0, 80)}"

  # Why the loop stopped short: the spawns it could use were exhausted, or the actions did not credit.
  defp stats_text(_acted, %{places: places, waited_s: waited}) do
    if waited > 0,
      do: " (#{places} spawn places, waited #{waited} s for respawns)",
      else: " (ran out of targets: #{places} spawn places; each unit once)"
  end

  defp stats_note(_acted, %{waited_s: waited}, _max, _reached) when waited > 0,
    do: [check("respawns", "pass", "waited #{waited} s for respawns")]

  defp stats_note(_acted, _stats, _max, _reached), do: []

  defp moved_checks(p, idx, max, since, what) do
    reached = progress(p, idx)

    refused =
      p.s.recent
      |> Enum.filter(fn {n, op, _} -> n > since and op == :server_spell_cast_result end)
      |> Enum.map(fn {_, _, data} -> cast_result(data) end)
      |> Enum.frequencies()
      |> Enum.map_join(", ", fn {code, n} -> "0x#{Integer.to_string(code || 0, 16)}x#{n}" end)

    refused = if refused == "", do: "", else: "; casts refused: " <> refused

    checks =
      [
        if(reached >= max,
          do: check("progress", "pass", "#{reached} of #{max} (#{what})"),
          else: check("progress", "fail", "#{reached} of #{max} after #{what}#{refused}")
        )
      ] ++
        if(reached > 0,
          do: [
            if(update_seen?(p, since, idx),
              do: check("progress_update", "pass", "ServerQuestObjectiveUpdate received"),
              else: check("progress_update", "fail", "progress moved to #{reached} but the client got no ServerQuestObjectiveUpdate")
            )
          ],
          else: []
        )

    {p, checks}
  end

  defp drive_location(p, _o, idx, places, max) do
    since = p.s.pkt_seq

    p =
      Enum.reduce_while(places, p, fn {world, pos}, p ->
        p = go(p, world, pos)
        s = Bot.sweep_move_to(p.s, pos)
        p = pump(%{p | s: s}, 900)
        if done?(p, idx, max), do: {:halt, p}, else: {:cont, p}
      end)

    moved_checks(p, idx, max, since, "going to the map marker")
  end

  # Repeatedly act on live units of `ids`, place by place, until the objective is full or the quest budget is
  # gone. A unit a player has used is hidden and counts again after its respawn period, so when every place is
  # used the loop waits it out (bounded by the budget) and uses the respawned units, as a player would.
  # Returns {p, actions, double_count_checks, stats}.
  defp loop_units(p, o, idx, kind, ids, max) do
    places =
      for cid <- ids, pl <- Scope.places(cid), do: {cid, pl}

    places = Enum.sort_by(places, fn {_c, pl} -> {pl.world != p.s.world, Knowledge.distance(pl.position, p.s.position)} end)
    places = Enum.take(places, 40)
    total = length(places)

    # A round acts on every place once; an exhausted round waits the used units' records out and starts again.
    # Six rounds is enough for 7-of-10-spawn objectives with a minute's respawn.
    rounds = 6

    {p, acted, double, waited} =
      Enum.reduce_while(1..rounds, {p, 0, [], 0}, fn _round, {p, acted, double, waited} ->
        {p, acted, double, round_acted} = units_round(p, o, idx, kind, places, max, acted, double)

        cond do
          over?(p) or progress(p, idx) >= max ->
            {:halt, {p, acted, double, waited}}

          # Nothing was live and unused: wait out the used units' records, then try the places once more.
          round_acted == 0 ->
            case wait_for_reuse(p, ids) do
              {p, 0} -> {:halt, {p, acted, double, waited}}
              {p, secs} -> {:cont, {p, acted, double, waited + secs}}
            end

          true ->
            {:cont, {p, acted, double, waited}}
        end
      end)

    {p, acted, double, %{places: total, waited_s: waited}}
  end

  # One pass over every place: use a live unit there once, never the same guid twice in a pass.
  defp units_round(p, o, idx, kind, places, max, acted, double) do
    Enum.reduce_while(places, {p, acted, double, 0}, fn {cid, pl}, {p, acted, double, round_acted} ->
      p = guard(p)

      if progress(p, idx) >= max do
        {:halt, {p, acted, double, round_acted}}
      else
        p = p |> take_tool(kind, cid, pl) |> go(pl.world, pl.position)

        case live_unit(p, cid, pl.position) do
          nil ->
            {:cont, {p, acted, double, round_acted}}

          unit ->
            before = progress(p, idx)
            p = act(p, kind, unit)
            after1 = progress(p, idx)

            {p, double} =
              if (kind in [:activate] or match?({:item, _}, kind)) and o.count > 1 and
                   after1 > before and after1 < max and double == [] do
                p2 = act(p, kind, unit)
                after2 = progress(p2, idx)

                result =
                  if after2 > after1,
                    do: check("no_double_count", "fail", "using the same unit (#{cid}) twice counted twice: #{after1} -> #{after2} of #{max}"),
                    else: check("no_double_count", "pass", "a second use of the same unit (#{cid}) did not count (#{after1} -> #{after2})")

                {p2, [result]}
              else
                {p, double}
              end

            {:cont, {p, acted + 1, double, round_acted + 1}}
        end
      end
    end)
  end

  # What the unit's use takes, from the nearest unit that hands it over (`Knowledge.tools_for/1`): the medspray before each
  # wounded patient of 4760, for it lasts ten seconds.
  defp take_tool(p, :activate, cid, pl) do
    case Knowledge.spawns_of(pl.world, Knowledge.tools_for(cid)) do
      [] ->
        p

      spots ->
        {tool, %{position: at}} = Enum.min_by(spots, fn {_, spot} -> Knowledge.distance(spot.position, pl.position) end)
        p = go(p, pl.world, at)
        if unit = live_unit(p, tool, at), do: act(p, :activate, unit), else: p
    end
  end

  defp take_tool(p, _kind, _cid, _pl), do: p

  # Wait until the used units' records run out, capped by the quest budget and a cap of 90 s a wait. Returns
  # {p, seconds waited} (0 when there is nothing to wait for or the budget is gone).
  defp wait_for_reuse(p, ids) do
    windows = for cid <- ids, w = Knowledge.unit_reuse_window(p.s.world, cid), w > 0, do: w

    case windows do
      [] ->
        {p, 0}

      _ ->
        wait = windows |> Enum.min() |> min(90_000) |> min(max_remaining(p))

        if wait <= 1_000 do
          {p, 0}
        else
          # A shorter record may run out before the longest; a small margin makes this round act again.
          wait = max(wait - 500, 1_000)
          p = wait_pump(p, wait)
          p = %{p | notes: ["waited #{max(div(wait, 1000), 1)} s for respawns" | p.notes]}
          {p, div(wait, 1000)}
        end
    end
  end

  defp max_remaining(p), do: max(p.deadline - System.monotonic_time(:millisecond), 0)

  defp wait_pump(p, ms) do
    if ms <= 0 do
      p
    else
      step = min(ms, 3_000)
      {s, _} = Bot.sweep_pump(p.s, step)
      wait_pump(%{p | s: s}, ms - step)
    end
  end

  # Cast a quest ability: ClientCastObjectiveAbility. A refusal on cooldown or no charges (0x0F/0xB6) is
  # honoured - the refusal's cooldown is waited out and the cast retried, within the quest budget.
  defp act(p, {:spell, spell}, unit), do: cast_ability(p, spell, unit.entity.guid)

  defp act(p, :talk, unit) do
    s = Bot.sweep_send(p.s, :client_entity_interact, Wire.interact(unit.entity.guid))
    pump(%{p | s: s}, 900)
  end

  defp act(p, {:item, item_id}, unit) do
    case bag_items(p) |> Enum.find(&(&1.item_id == item_id)) do
      nil ->
        add(p, "item #{item_id}", "fail", "the quest's item #{item_id} is not in the bags")

      item ->
        since = p.s.pkt_seq
        s = Bot.sweep_send(p.s, :client_item_use, Wire.item_use(p.s.seq, item.slot, unit.entity.guid))
        p = %{p | s: %{s | seq: s.seq + 1}}
        p = pump(p, min(spell_field(Knowledge.item_use_spell(item_id), :cooldown, 0), 10_000) + 1_800)
        _ = since
        p
    end
  end

  defp act(p, :activate, unit) do
    cid = unit.entity.creature_id
    guid = unit.entity.guid

    {op, payload} =
      cond do
        # A vehicle is used by boarding it: the client's Vehicle activation comes before its others
        # (BezgelorWorld.Zone.VehicleSeats). Aexa's Tour Hot Rod counts "Hop on" only so (9902).
        BezgelorWorld.Zone.VehicleSeats.vehicle(cid) != nil -> {:client_vehicle_board, Wire.vehicle_board(guid)}
        Knowledge.activatable?(cid) -> {:client_activate_unit_cast, Wire.activate_unit(p.s.seq, guid)}
        Knowledge.usable?(cid) -> {:client_activate_unit, Wire.activate_plain(guid)}
        true -> {:client_entity_interact, Wire.interact(guid)}
      end

    since = p.s.pkt_seq
    s = Bot.sweep_send(p.s, op, payload)
    p = %{p | s: %{s | seq: s.seq + 1}}

    # A ClientActivateUnitCast is a real cast: Creature2.activateSpellCastTime is a creature's own
    # override (usually 0), the unit's activate spell (spell4IdActivate00..03) carries the time. The
    # next teleport or activation cancels an unfinished cast, so wait for the server's cast end.
    cast_time = if op == :client_activate_unit_cast, do: Knowledge.activate_cast_time(cid), else: 0
    p = await_activate_end(p, since, cast_time)
    # Some objectives are talked through rather than used.
    s = Bot.sweep_send(p.s, :client_entity_interact, Wire.interact(guid))
    # (a crate can leave its step's item as loot: BezgelorWorld.Quest.KillDrops)
    %{p | s: s} |> pump(300) |> take_loot()
  end

  # The GM kill: the player deals lethal damage in the zone (credit, loot and quest events as a fight's).
  defp act(p, :kill, unit) do
    zone = {p.s.world, p.s.instance}
    _ = Instance.damage_creature(zone, unit.entity.guid, p.s.guid, 10_000_000)
    p |> pump(900) |> take_loot()
  end

  # What the kill or the use left is picked up, as a player's Vacuum key does: a step can count at the pickup
  # (BezgelorWorld.Quest.KillDrops).
  defp take_loot(%{s: %{loot: []}} = p), do: p

  defp take_loot(p),
    do: pump(%{p | s: Bot.sweep_send(%{p.s | loot: []}, :client_loot_vacuum, <<>>)}, 300)

  # Pump until the server's cast result for the activation: a ServerSpellGo/Finish (it ran) or a
  # ServerSpellCastResult (refused, e.g. 0x0F cooldown). Bounded, so a unit whose activate spell has no
  # cast time doesn't stall the run.
  defp await_activate_end(p, since, cast_time) do
    timeout = min(max(cast_time, 0), 10_000) + 2_500
    {s, _} = Bot.sweep_await_since(p.s, since, &cast_end_since?(&1, since), timeout)
    %{p | s: s}
  end

  defp cast_end_since?({n, op, _}, since),
    do: n > since and op in [:server_spell_go, :server_spell_finish, :server_spell_cast_result, :server_spell_interrupted1]

  defp cast_end_since?(_, _), do: false
  # Cast a quest ability: ClientCastObjectiveAbility. A refusal on cooldown or no charges (0x0F/0xB6) is
  # honoured - the refusal's cooldown is waited out and the cast retried, within the quest budget.
  defp cast_ability(p, spell, target, attempt \\ 0) do
    since = p.s.pkt_seq
    # (The press is answered with ServerSpellConfirmCast; the bot answers its window by this id.)
    s = %{p.s | objective_casts: Map.put(p.s.objective_casts, p.s.seq, spell)}
    s = Bot.sweep_send(s, :client_cast_objective_ability, Wire.cast_objective_ability(s.seq, spell, target, s.position))
    cast_time = spell_field(spell, :cast_time, 0)
    p = pump(%{p | s: %{s | seq: s.seq + 1}}, min(cast_time, 10_000) + 1_500)
    refused = refusal_since(p, since)

    if refused in [@cast_result_cooldown, @cast_result_no_charges] and attempt < 5 and not over?(p) do
      # A cooldown or charge refusal names the spell (or its base); wait it out and recast once.
      cooldown = cooldown_of(spell)
      wait = min(cooldown, 12_000) + 500

      if wait <= max_remaining(p) do
        cast_ability(wait_pump(p, wait), spell, target, attempt + 1)
      else
        p
      end
    else
      p
    end
  end

  defp cooldown_of(spell) do
    case BezgelorData.Store.get(:spells, spell) do
      {:ok, sp} -> max(Map.get(sp, :cooldown) || 0, 1_500)
      _ -> 1_500
    end
  end

  defp spell_field(spell, key, default) do
    case BezgelorData.Store.get(:spells, spell) do
      {:ok, sp} -> Map.get(sp, key) || default
      _ -> default
    end
  end

  defp refusal_since(p, since) do
    Enum.find_value(p.s.recent, fn {n, op, data} -> if n > since and op == :server_spell_cast_result, do: cast_result(data) end)
  end

  # -- finding things -------------------------------------------------------------------------------------

  # Move the character beside a place: GM teleport (the sweep is about mechanics, not navigation). A place much
  # farther than the interaction reach is teleported to; one already within it is not (the teleport would cancel
  # an in-flight activation).
  defp go(p, world, {x, y, z} = pos) do
    cond do
      world == p.s.world and Knowledge.distance(p.s.position, pos) <= @reach ->
        p

      true ->
        since = p.s.pkt_seq
        s = Bot.sweep_teleport(p.s, world, {x + 2.0, y, z})

        said =
          for {n, op, data} <- s.recent, n > since, op in [:server_chat, :server_generic_error], do: if(op == :server_chat, do: Wire.chat_text(data), else: "generic error " <> Base.encode16(data))

        p = %{p | notes: ["teleport to world #{world} #{inspect(round_pos({x, y, z}))}: now at #{inspect(round_pos(s.position))}, server said #{inspect(said)}" | p.notes]}
        p = pump(%{p | s: s}, 600)
        s = p.s
        Process.delete(:day_one_relocated)
        Process.delete(:day_one_change_world)
        # A world change starts the zone unknown until the client reports it (0, the server's
        # WorldEntryHandler): reset the remembered zone so the next place reports it with a real
        # ClientZoneChange, as a client does after a teleport.
        s = %{s | world_zone: 0}
        # The client reports where it landed (ClientEntityCommand), as it does after a teleport.
        s = Bot.sweep_move_to(s, s.position)
        s = Bot.sweep_zone_check(s)
        pump(%{p | s: s}, 600)
    end
  end

  defp live_unit(p, cid, position, used \\ MapSet.new()) do
    p.s
    |> Bot.sweep_creatures_near(position, 60.0, false)
    |> Enum.filter(&(&1.entity.creature_id == cid and Bot.sweep_alive?(&1) and not MapSet.member?(used, &1.entity.guid)))
    |> Enum.min_by(&Knowledge.distance(&1.entity.position, position), fn -> nil end)
  end

  defp round_pos({x, y, z}), do: {round(x), round(y), round(z)}

  # -- after the objectives -----------------------------------------------------------------------------------

  defp check_achieved(p) do
    case state(p) do
      @achieved -> add(p, "achieved", "pass", "every objective complete: the quest is achieved")
      @completed -> add(p, "achieved", "pass", "quest already complete")
      st -> add(p, "achieved", "fail", "quest still in state #{inspect(st)} after the objectives (progress #{Enum.join(progress_all(p), ", ")})")
    end
  end

  defp progress_all(p) do
    case Map.get(Bot.sweep_quest_log(p.s).quests, p.quest.id) do
      %{objectives: o} -> o
      _ -> []
    end
  end

  defp skip_turn_in(p), do: add(p, "turn_in", "skipped", "quest not achieved")

  defp turn_in(p) do
    q = p.quest
    receivers = Relations.receivers(q.id)
    places = for cid <- receivers, pl <- Scope.places(cid), do: {cid, pl}

    cond do
      places == [] and Info.communicator_received?(q.info) ->
        complete(p, true)

      places == [] ->
        add(p, "turn_in", "skipped", "no live receiver")

      true ->
        {cid, pl} = Enum.find(places, hd(places), fn {_c, pl} -> pl.world == p.s.world end)
        p = go(p, pl.world, pl.position)

        case live_unit(p, cid, pl.position) do
          nil ->
            add(p, "turn_in", "fail", "receiver #{cid} (#{Knowledge.creature_name(cid)}) not live near #{inspect(round_pos(pl.position))}")

          unit ->
            s = Bot.sweep_send(p.s, :client_entity_interact, Wire.interact(unit.entity.guid))
            {s, _} = Bot.sweep_await(s, &match?({:server_dialog_start, _}, &1), 8_000)
            complete(%{p | s: s}, false)
        end
    end
  end

  defp complete(p, communicator) do
    q = p.quest

    reward =
      q.info.rewards
      |> Map.values()
      |> Enum.filter(&(Map.get(&1, :flags, 0) != 0))
      |> Enum.sort_by(& &1.id)
      |> List.first()
      |> then(&if(&1, do: &1.id, else: 0))

    s = Bot.sweep_send(p.s, :client_quest_complete, Wire.quest_complete(q.id, reward, communicator))
    {s, got} = Bot.sweep_await(s, &quest_state?(&1, q.id, [@completed]), 12_000)
    p = %{p | s: s}

    cond do
      got && state(p) == @completed -> add(p, "turn_in", "pass", "quest turned in")
      got -> add(p, "turn_in", "fail", "client told Completed but the stored log says #{inspect(state(p))}")
      true -> add(p, "turn_in", "fail", "no ServerQuestStateChange Completed after ClientQuestComplete")
    end
  end

  # -- quest items ------------------------------------------------------------------------------------------------

  defp item_checks(p) do
    pushed = for {id, _} <- Info.pushed_items(p.quest.info), do: id

    pushed
    |> Enum.uniq()
    |> Enum.reduce(p, fn item_id, p ->
      special = BezgelorData.Store.get_item_special(item_id)

      cond do
        special == nil or Map.get(special, :spell4IdOnActivate, 0) in [0, nil] ->
          p

        true ->
          item_use(p, item_id, special.spell4IdOnActivate)
      end
    end)
  end

  defp item_use(p, item_id, spell) do
    name = "item_use #{item_id}"
    before = bag_items(p) |> Enum.filter(&(&1.item_id == item_id))

    case before do
      [] ->
        add(p, name, "skipped", "item #{item_id} is no longer in the bag (used up by the quest)")

      [item | _] ->
        qty0 = {item.quantity, item.charges}
        since = p.s.pkt_seq
        s = Bot.sweep_send(p.s, :client_item_use, Wire.item_use(p.s.seq, item.slot, p.s.guid))
        p = %{p | s: %{s | seq: s.seq + 1}}
        cast_time = BezgelorData.Store.get(:spells, spell) |> then(fn {:ok, sp} -> sp.cast_time || 0; _ -> 0 end)
        p = pump(p, min(cast_time, 10_000) + 1_800)

        started? = Enum.any?(p.s.recent, fn {n, op, _} -> n > since and op in [:server_spell_start, :server_spell_confirm_cast] end)

        refused = Enum.find_value(p.s.recent, fn {n, op, data} -> if n > since and op == :server_spell_cast_result, do: cast_result(data) end)

        p =
          cond do
            started? -> add(p, name <> " cast", "pass", "ClientItemUse started spell #{spell}")
            refused -> add(p, name <> " cast", "fail", "ClientItemUse refused (cast result 0x#{Integer.to_string(refused, 16)})")
            true -> add(p, name <> " cast", "fail", "ClientItemUse started no cast of spell #{spell}")
          end

        after_items = bag_items(p) |> Enum.filter(&(&1.item_id == item_id))
        qty1 = case after_items do [i | _] -> {i.quantity, i.charges}; [] -> :gone end

        cond do
          qty1 != qty0 ->
            add(p, name <> " consumed", "pass", "#{inspect(qty0)} -> #{inspect(qty1)}")

          true ->
            # A clicky without charges costs nothing: a second press must meet the spell's cooldown.
            since2 = p.s.pkt_seq
            s = Bot.sweep_send(p.s, :client_item_use, Wire.item_use(p.s.seq, item.slot, p.s.guid))
            p = pump(%{p | s: %{s | seq: s.seq + 1}}, 600)
            refused2 = Enum.find_value(p.s.recent, fn {n, op, data} -> if n > since2 and op == :server_spell_cast_result, do: cast_result(data) end)

            if refused2,
              do: add(p, name <> " consumed", "pass", "not used up (no charges), the second press was refused: cast result 0x#{Integer.to_string(refused2, 16)} (cooldown)"),
              else: add(p, name <> " consumed", "fail", "the item was neither used up nor put on cooldown (#{inspect(qty0)}, second press not refused)")
        end
    end
  end

  defp cast_result(data) do
    with <<_::little-32, rest::binary>> <- data,
         {:ok, _spell, r} <- BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(rest), 18),
         {:ok, result, _} <- BezgelorProtocol.PacketReader.read_bits(r, 9) do
      result
    else
      _ -> nil
    end
  end
end
