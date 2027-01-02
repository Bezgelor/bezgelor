defmodule BezgelorWorld.PublicEvent do
  @moduledoc """
  One running public event: its objectives, members, stats, units and vote.
  Pure: every function takes the event (and the time, monotonic ms) and returns
  `{event, out}`, where `out` is what the zone must do
  (`BezgelorWorld.Zone.PublicEvents` carries it out):

    * `{:send, guid, packet}` - to one player
    * `{:members, packet}` - to every member (encoded once)
    * `{:transition, t}` - for the scripts and logs: `{:started}`,
      `{:objective, id, status, count}`, `{:phase, n}`, `{:finished, result}`
    * `{:spawn, objective_id | nil, spec}` - spawn event units (`spec` from the
      definition: creature id, count, position, radius)
    * `{:despawn_units, guids}` - remove the event's spawned units
    * `{:reward, guid, character_id, tier, contribution}` - the end-of-event reward
    * `{:music, guid, spell4_id, on?}` - the event's music (the definition's `music`, an aura) for one member, on or off
    * `{:vote_finished, vote_id, winner}`

  The design follows NexusForever's `PublicEvent`, `PublicEventTeam`,
  `PublicEventObjective` and `PublicEventVote` (teams, objectives activated by
  flag or script, failure timers, votes with a default choice, stats by mask),
  with what open-world events need and NF lacks (NF only runs instanced events
  from scripts):

    * objectives progress from kills, activations, interactions, collection
      and presence (`credit/5`, `unit_killed/6`, `tick/3`), matching the
      objective types the way quest objectives match theirs (TargetGroups via
      `BezgelorWorld.Quest.Relations`);
    * NF's `UpdateObjective(type, objectId, count)` tests `type != t && objectId
      != id` (so any objective of the type, or with the id, advances); here
      both must match;
    * an objective with flag 0x10 completes the event when it succeeds; failing
      a Main objective fails the event; TimedWin (13) succeeds when its timer
      runs out; the definition's `sequence` activates the next objectives
      (designed: docs/design/designed-values.md, "Public events");
    * contribution (medal points) and a reward tier per member at the end.

  Statuses: `:inactive | :active | :succeeded | :failed` (PublicEventStatus).
  """

  import Bitwise

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.PublicEvent.Run

  # PublicEventRemoveReason
  @reason_logout 0
  @reason_success 1
  @reason_failure 2
  @reason_left_area 3

  # PublicEventOperationType
  @op_add_event 0
  @op_add_objective 2

  @flag_completes 0x10
  @flag_optional_progress 0x04
  # PublicEventTarget: the client marks the objective's units on its maps.
  @flag_target 0x1000
  @type_flag_health_bar 0x02

  # Reward type Individual (contribution medals); PublicEventRewardTier 0-3.
  @reward_type_individual 1

  # Contribution (designed): per objective credit (unless the objective has
  # medal points), per event unit killed, and per percent of an event unit's
  # health dealt.
  @credit_points 10
  @kill_points 10
  @default_thresholds [25, 50, 100]
  # The one medal of an event with `medal: :took_part`.
  @took_part_medal 3

  @kill_types [:kill_target_group, :kill_cluster_target_group]
  @health_bar_types [
    :kill_event_unit,
    :kill_event_objective_unit,
    :defend_objective_unit,
    :kill_cluster_event_unit,
    :kill_cluster_event_objective_unit,
    :exterminate
  ]

  defstruct id: 0,
            template: nil,
            definition: %{},
            status: :active,
            phase: 0,
            started_at: 0,
            finished_at: nil,
            busy: false,
            objectives: %{},
            members: %{},
            participants: %{},
            run_paid: false,
            # has a member killed anything, or done a part of it? (`touched?/1`)
            fought: false,
            # who is rewarded, %{character_id => unit id}, when a script names them (`reward_only/2`)
            rewarded: nil,
            # who took part in the kill of the event's unit, %{character_id => unit id} (`took_part_in_kill/2`)
            fighters: %{},
            # those of them the kill is paid to (one of each account), the same map as `fighters` unless told otherwise
            paid: %{},
            # the medal each character was given at the end, %{character_id => tier} (the 0 of who was given none is not kept)
            medals: %{},
            units: %{},
            ability_units: %{},
            virtual_items: %{},
            vote: nil,
            thresholds: @default_thresholds,
            reward_type: @reward_type_individual,
            dirty: MapSet.new(),
            log: []

  @type t :: %__MODULE__{}
  @type out :: [tuple()]

  # -- lifecycle ---------------------------------------------------------------------

  @doc """
  A new event from its template (`BezgelorData.PublicEvents.template/1`) and
  definition (`BezgelorWorld.PublicEvent.Definitions`): initial objectives
  active (flag 0x01), the definition's event spawns and the initial
  objectives' spawns requested.
  """
  @spec new(map(), map(), integer()) :: {t(), out()}
  def new(template, definition, now) do
    template = without_omitted(template, definition)

    objectives =
      Map.new(template.objectives, fn o ->
        {o.id,
         %{
           id: o.id,
           def: o |> with_points(definition) |> with_location(definition) |> with_pool_type(definition),
           status: :inactive,
           count: 0,
           dynamic_max: 0,
           ratio: 0.0,
           activated_at: nil,
           finished_at: nil,
           busy: false,
           mode: 0,
           health: nil,
           owner: nil
         }}
      end)

    event = %__MODULE__{
      id: template.id,
      template: template,
      definition: definition || %{},
      started_at: now,
      objectives: objectives,
      thresholds: Map.get(definition || %{}, :thresholds, @default_thresholds)
    }

    event = %{event | thresholds: run_thresholds(event)}

    # The client's initial objectives, but not those a script opens itself (`script_activates`: Outpost
    # M-13's gold timer and shard defence open with the cargo hold, not on the bridge).
    held = Map.get(event.definition, :script_activates, [])

    initial =
      for o <- template.objectives, o.initial?, o.id not in held, do: o.id

    initial =
      initial ++
        List.first(Map.get(event.definition, :sequence, []), []) ++
        Map.get(event.definition, :bonus, [])

    event_spawns = for spec <- Map.get(event.definition, :spawns, []), do: {:spawn, nil, spec}

    {event, out} =
      Enum.reduce(Enum.uniq(initial), {event, [{:transition, {:started}} | event_spawns]}, fn id,
                                                                                              acc ->
        then_activate(acc, id, now)
      end)

    # Phases that begin with the event (the expeditions' first rooms).
    event_phases(event, out, :start)
  end

  # The objectives the definition's `omit` lists are not built: the event has none of them, so no packet names them.
  defp without_omitted(template, definition) do
    case definition && Map.get(definition, :omit, []) do
      [_ | _] = omitted ->
        %{template | objectives: Enum.reject(template.objectives, &(&1.id in omitted))}

      _ ->
        template
    end
  end

  # A dungeon whose client objectives carry no medal points (Ultimate Protogames: every `medalPointValue` is 0)
  # scores them from the definition's `points` map (`objective id => points`, designed).
  defp with_points(o, definition) do
    case definition && Map.get(definition, :points, %{}) do
      %{} = points when map_size(points) > 0 ->
        if Map.has_key?(points, o.id), do: %{o | medal_points: points[o.id]}, else: o

      _ ->
        o
    end
  end

  # An objective a definition lists in `resource_pool` is read as the client's ResourcePool (type 21) whatever the
  # row's own type: a meter the event fills or drains, drawn as the tracker's bar. The Snowtron Smash's pilot
  # objective is the client's ScriptWithoutCount (9) but is the Snowtron's health to the player, so its definition
  # says so (docs/design/designed-values.md, "Public events").
  defp with_pool_type(o, definition) do
    if o.id in Map.get(definition || %{}, :resource_pool, []), do: %{o | type: :resource_pool}, else: o
  end

  # An objective the client table leaves without a WorldLocation2 gets the definition's (`locations`: objective id => WorldLocation2
  # id): the Hycrest Insurrection's "Go into the Basement" is a gather objective with no anchor of its own.
  defp with_location(o, definition) do
    case definition && Map.get(definition, :locations, %{}) do
      %{} = locations when map_size(locations) > 0 ->
        if Map.has_key?(locations, o.id), do: %{o | location: locations[o.id]}, else: o

      _ ->
        o
    end
  end

  # The definition's `phase_on` list: a phase begins when the event starts,
  # when an objective becomes active or when it succeeds (the instanced
  # expeditions spawn their rooms this way; NexusForever's retail scripts
  # called SetPhase from the same moments).
  defp event_phases(e, out, trigger) do
    phases =
      for %{phase: phase, on: on} <- Map.get(e.definition, :phase_on, []),
          on == trigger,
          do: phase

    Enum.reduce(phases, {e, out}, fn phase, {e, out} ->
      {e, more} = set_phase(e, phase)
      {e, out ++ more}
    end)
  end

  @doc """
  A stand-in template for an event the client tables don't have (a script's
  test event): no objectives until a script advances one, no location.
  """
  def synthetic_template(id) do
    %{
      id: id,
      world_id: 0,
      world_zone_id: 0,
      type: 0,
      name_text_id: 0,
      failure_ms: 0,
      location: 0,
      parent: 0,
      min_level: 0,
      flags: 0,
      objectives: [],
      teams: [1],
      custom_stats: [],
      synthetic: true
    }
  end

  defp synthetic?(e), do: Map.get(e.template, :synthetic, false)

  defp ad_hoc_objective(e, id) do
    def = %{
      id: id,
      event_id: e.id,
      type: :script,
      type_id: 5,
      category: :main,
      flags: 0,
      type_flags: 0,
      team: 1,
      count: 0,
      object_id: 0,
      failure_ms: 0,
      location: 0,
      parent: 0,
      medal_points: 0,
      display_order: id,
      text_id: 0,
      other_team_text_id: 0,
      start_text_id: 0,
      initial?: false,
      dynamic_max?: false
    }

    o = %{
      id: id,
      def: def,
      status: :active,
      count: 0,
      dynamic_max: 0,
      ratio: 0.0,
      activated_at: e.started_at,
      finished_at: nil,
      busy: false,
      mode: 0,
      health: nil
    }

    %{e | objectives: Map.put(e.objectives, id, o)}
  end

  @doc "Elapsed time of the event."
  def elapsed(%__MODULE__{started_at: s, finished_at: nil}, now), do: max(now - s, 0)
  def elapsed(%__MODULE__{started_at: s, finished_at: f}, _now), do: max(f - s, 0)

  @doc "Is the event still running?"
  def active?(%__MODULE__{status: s}), do: s == :active

  # -- members ----------------------------------------------------------------------

  @doc """
  A player joins (NF `JoinEvent`): ServerPublicEventStart with the team's
  objectives (and the other team's shared ones), then the event units' markers.
  `player`: `%{guid, character_id, name, class, path, level}`; team 1
  (PublicTeam) unless the definition maps factions to teams.
  """
  @spec join(t(), map(), integer()) :: {t(), out()}
  def join(%__MODULE__{} = e, player, now) do
    cond do
      e.status != :active ->
        {e, []}

      Map.has_key?(e.members, player.guid) ->
        {e, []}

      true ->
        team = team_for(e, player)

        participant =
          Map.get(e.participants, player.character_id, %{
            character_id: player.character_id,
            name: Map.get(player, :name),
            class: Map.get(player, :class, 0),
            path: Map.get(player, :path, 0),
            level: Map.get(player, :level, 1),
            team: team,
            stats: %{},
            unit_id: player.guid,
            joined_at: now
          })

        participant = %{participant | unit_id: player.guid, team: team}

        participant =
          Map.put(
            participant,
            :rookie,
            Map.get(player, :rookie, Map.get(participant, :rookie, false))
          )

        e = %{
          e
          | members: Map.put(e.members, player.guid, player.character_id),
            participants: Map.put(e.participants, player.character_id, participant)
        }

        {e, rookie_out} = guide_the_rookie({e, []}, now)

        {e,
         [{:send, player.guid, start_packet(e, team, now)} | unit_markers(e, player.guid)] ++
           Enum.map(medal_points_packets(e), &{:send, player.guid, &1}) ++
           ability_shortcuts(e, player.guid, true) ++ music(e, player.guid, true) ++ rookie_out}
    end
  end

  # The objectives' abilities (`abilities`: objective id => %{spell4_id, creatures}): a member is sent
  # ServerQuestSpellShortcut with reason 3 (a public event objective) and the objective's id as its source while the
  # objective is active, and the shortcut leaves with it. The client keys its shortcuts by (spell, reason, source).
  defp ability_shortcut(id, %{spell4_id: spell4_id}, add),
    do: %World.ServerQuestSpellShortcut{
      spell4_id: spell4_id,
      reason: World.ServerQuestSpellShortcut.reason_public_event_objective(),
      source_id: id,
      add: add
    }

  # Every active objective's ability, for a member who joins (`add`) or leaves (its own packets).
  defp ability_shortcuts(e, guid, add) do
    for {id, ability} <- Map.get(e.definition, :abilities, %{}),
        match?(%{status: :active}, e.objectives[id]),
        do: {:send, guid, ability_shortcut(id, ability, add)}
  end

  # The event's music for a member: from the joining to the leaving, or to the end. Nobody else hears it: a zone is a
  # whole continent.
  defp music(e, guid, on?) do
    case Map.get(e.definition, :music) do
      nil -> []
      spell4_id -> [{:music, guid, spell4_id, on?}]
    end
  end

  # One objective's ability, added or removed, for every member (nil: the objective has no ability).
  defp ability_shortcut_change(e, id, add?) do
    case Map.get(e.definition, :abilities, %{}) |> Map.get(id) do
      nil -> []
      ability -> [{:members, ability_shortcut(id, ability, add?)}]
    end
  end

  @doc """
  A member's cast of `spell4_id` executed, on the creatures it hit (`creature_ids`: the Creature2 ids of the units
  it reached, `Zone.Creatures.creature_ids/2`): an objective's ability (`abilities`) credits the objective when the
  cast was the ability's own spell and reached one of the creatures it lists, once per such creature. Only an
  active objective counts, and only for a member.
  """
  @spec ability_cast(
          t(),
          non_neg_integer() | nil,
          non_neg_integer(),
          [non_neg_integer()],
          integer(),
          [{non_neg_integer(), non_neg_integer()}]
        ) :: {t(), out()}
  def ability_cast(e, guid, spell4_id, creature_ids, now, units \\ [])

  def ability_cast(%__MODULE__{status: :active} = e, guid, spell4_id, creature_ids, now, units) do
    if is_integer(guid) and member?(e, guid) do
      abilities =
        for {id, %{spell4_id: ^spell4_id} = ability} <- Map.get(e.definition, :abilities, %{}),
            match?(%{status: :active, busy: false}, e.objectives[id]),
            do: {id, ability}

      Enum.reduce(abilities, {e, []}, fn {id, ability}, {e_acc, out} ->
        case ability_credits(e_acc, id, ability, creature_ids, units) do
          {e_acc, 0} ->
            {e_acc, out}

          {e_acc, n} ->
            Enum.reduce(1..n, {e_acc, out}, fn _, acc ->
              then_progress(acc, id, 1, guid, now)
            end)
        end
      end)
    else
      {e, []}
    end
  end

  def ability_cast(e, _guid, _spell4_id, _creature_ids, _now, _units), do: {e, []}

  # How many credits an ability gives for a cast that reached `creature_ids` (Creature2 ids) and the
  # units `units` (`{guid, creature_id}`). An ability with `once_per_unit` credits each unit once for
  # the objective: the units it has credited are kept in `ability_units`.
  defp ability_credits(e, id, %{once_per_unit: true} = ability, _creature_ids, units) do
    seen = Map.get(e.ability_units, id, MapSet.new())

    fresh =
      for {guid, cid} <- units,
          cid in ability.creatures,
          not MapSet.member?(seen, guid),
          uniq: true,
          do: guid

    {%{e | ability_units: Map.put(e.ability_units, id, MapSet.union(seen, MapSet.new(fresh)))},
     length(fresh)}
  end

  defp ability_credits(e, _id, ability, creature_ids, _units),
    do: {e, Enum.count(creature_ids, &(&1 in ability.creatures))}

  @doc """
  Is an objective of this event whose ability (`abilities`) is Spell4 `spell4_id` active, so that the cast of that
  spell may be made with the quest ability key while the objective is on the tracker? Every active objective with
  the spell counts: one spell may be given to two objectives that are active together, and each is credited.
  """
  @spec ability_cast?(t(), non_neg_integer()) :: boolean()
  def ability_cast?(%__MODULE__{} = e, spell4_id) do
    Enum.any?(Map.get(e.definition, :abilities, %{}), fn
      {id, %{spell4_id: ^spell4_id}} -> match?(%{status: :active}, e.objectives[id])
      _ -> false
    end)
  end

  @doc """
  A member leaves (NF `LeaveEvent`): the abilities it has on the tracker go (`abilities`) and the event's music
  (`music`), then ServerPublicEventLeave with the reason (`:left_area`, `:logout`).
  """
  @spec leave(t(), non_neg_integer(), atom()) :: {t(), out()}
  def leave(%__MODULE__{} = e, guid, reason) do
    case Map.pop(e.members, guid) do
      {nil, _} ->
        {e, []}

      {_character_id, members} ->
        code = if reason == :logout, do: @reason_logout, else: @reason_left_area

        {%{e | members: members},
         ability_shortcuts(e, guid, false) ++
           music(e, guid, false) ++
           [{:send, guid, %World.ServerPublicEventLeave{event_id: e.id, reason: code}}]}
    end
  end

  @doc "Is `guid` a member?"
  def member?(%__MODULE__{members: m}, guid), do: Map.has_key?(m, guid)

  # -- who takes part -----------------------------------------------------------------

  @doc """
  Has member `guid` taken part in the event? With `takes_part: :by_deed` in its definition: one who hit a unit the event
  asks for (`fought/5`), helped somebody who did (`helped/3`), did what its script calls a deed (`deed/2`) or earned a
  contribution. Those are the ones the end pays.
  """
  @spec took_part?(t(), non_neg_integer()) :: boolean()
  def took_part?(%__MODULE__{definition: %{takes_part: :by_deed}} = e, guid) do
    case participant(e, guid) do
      nil -> false
      p -> did_something?(e, p)
    end
  end

  def took_part?(%__MODULE__{} = e, guid), do: member?(e, guid)

  @doc "Did anybody do anything in the event: a kill while they were in it, or a contribution to it?"
  @spec touched?(t()) :: boolean()
  def touched?(%__MODULE__{} = e),
    do:
      e.fought or
        Enum.any?(e.participants, fn {_cid, p} -> Map.get(p.stats, :contributions, 0) > 0 end)

  defp did_something?(%__MODULE__{definition: %{takes_part: :by_deed}}, p),
    do: Map.get(p, :deed, false) or Map.get(p.stats, :contributions, 0) > 0

  defp did_something?(_e, _p), do: true

  @doc "Is somebody there who takes part, or who began it (`began/2`)? With nobody the event runs out its idle time."
  @spec attended?(t()) :: boolean()
  def attended?(%__MODULE__{definition: %{takes_part: :by_deed}} = e) do
    Enum.any?(e.members, fn {guid, _} ->
      took_part?(e, guid) or match?(%{began: true}, participant(e, guid))
    end)
  end

  def attended?(%__MODULE__{members: members}), do: map_size(members) > 0

  @doc "Member `guid` began the event (Toric's yes): somebody to wait for, though not yet somebody to pay."
  @spec began(t(), non_neg_integer()) :: t()
  def began(%__MODULE__{} = e, guid), do: note(e, guid, :began)

  @doc "Member `guid` did something for the event that only its script knows of (picked up a Warbot Part)."
  @spec deed(t(), non_neg_integer()) :: t()
  def deed(%__MODULE__{} = e, guid), do: note(e, guid, :deed)

  @doc """
  Member `guid` hit `unit_guid` (Creature2 `creature_id` of the TargetGroups `groups`). Noted for an event with
  `takes_part: :by_deed`, and only when one of its objectives asks for the unit. Whether that objective is open does not
  matter: who fights on when a count is full, or on the way to the next step, takes part as well.
  """
  @spec fought(t(), non_neg_integer(), non_neg_integer(), non_neg_integer(), [non_neg_integer()]) ::
          t()
  def fought(
        %__MODULE__{status: :active, definition: %{takes_part: :by_deed}} = e,
        guid,
        unit_guid,
        creature_id,
        groups
      ) do
    unit = Map.get(e.units, unit_guid)
    group_set = MapSet.new(groups)

    asked? =
      Enum.any?(e.objectives, fn {_id, o} ->
        kill_matches?(e, o, unit, creature_id, group_set)
      end)

    if asked?, do: note(e, guid, :deed), else: e
  end

  def fought(e, _guid, _unit_guid, _creature_id, _groups), do: e

  @doc "Member `guid` healed or shielded member `other` in a fight: with one who takes part, that is taking part."
  @spec helped(t(), non_neg_integer(), non_neg_integer()) :: t()
  def helped(
        %__MODULE__{status: :active, definition: %{takes_part: :by_deed}} = e,
        guid,
        other
      )
      when guid != other,
      do: if(took_part?(e, other), do: note(e, guid, :deed), else: e)

  def helped(e, _guid, _other), do: e

  defp participant(e, guid) do
    with cid when not is_nil(cid) <- Map.get(e.members, guid), do: e.participants[cid]
  end

  defp note(e, guid, what) do
    case Map.get(e.members, guid) do
      nil -> e
      cid -> update_participant(e, cid, &Map.put(&1, what, true))
    end
  end

  @doc "The team member `guid` joined (sent in its ServerPublicEventStart), nil for a non-member."
  @spec team_of(t(), non_neg_integer()) :: non_neg_integer() | nil
  def team_of(%__MODULE__{members: m, participants: p}, guid) do
    with cid when not is_nil(cid) <- Map.get(m, guid),
         %{team: team} <- Map.get(p, cid),
         do: team,
         else: (_ -> nil)
  end

  defp team_for(e, player) do
    teams = e.template.teams

    case Map.get(e.definition, :faction_teams) do
      %{} = map -> Map.get(map, Map.get(player, :faction), hd(teams))
      _ -> hd(teams)
    end
  end

  # -- units ------------------------------------------------------------------------

  @doc """
  Register an event unit (a spawned creature, or a static one the definition
  names) for `objective_id` (nil: the event itself), with its health for a
  health bar. Members see a marker (ServerPublicEventUnitUpdate).
  """
  @spec add_unit(t(), non_neg_integer(), non_neg_integer() | nil, map()) :: {t(), out()}
  def add_unit(%__MODULE__{} = e, guid, objective_id, unit \\ %{}) do
    e = %{
      e
      | units:
          Map.put(e.units, guid, %{
            objective: objective_id,
            creature_id: unit[:creature_id],
            spawned: unit[:spawned] || false
          })
    }

    e =
      case objective_id && e.objectives[objective_id] do
        %{def: %{type: type, type_flags: tf}} = o when type in @health_bar_types ->
          o = %{o | dynamic_max: dynamic_units(e, objective_id, o)}

          # A defend objective counts the units still alive, from the first one placed: the client's tracker writes
          # what may still be lost from it ("Remaining", GetCount - needed + 1).
          o =
            if type == :defend_objective_unit,
              do: %{o | count: standing(e, objective_id)},
              else: o

          # Only an objective whose type flag says "health bar" shows a unit's health (as in `damaged/5`): without
          # the flag the client's counter is the kills (The Last Resistance read 594/594, a Contractor's health,
          # where it should read 0/5).
          o =
            if unit[:max_health] && (tf &&& @type_flag_health_bar) != 0,
              do: %{o | health: {unit[:health] || unit[:max_health], unit[:max_health]}},
              else: o

          mark(%{e | objectives: Map.put(e.objectives, objective_id, o)}, objective_id)

        # A ResourcePool (type 21) whose unit stands for a meter (a Snowtron's health): the pool is that unit's
        # health, so the tracker's bar follows the unit hit by hit (`drain/5`).
        %{def: %{type: :resource_pool}} = o ->
          case unit[:max_health] do
            max when is_integer(max) and max > 0 ->
              hp = unit[:health] || max
              o = %{o | health: {hp, max}, count: hp, dynamic_max: max, ratio: hp / max}
              mark(%{e | objectives: Map.put(e.objectives, objective_id, o)}, objective_id)

            _ ->
              e
          end

        _ ->
          e
      end

    ops =
      [
        {:members,
         %World.ServerPublicEventUnitUpdate{
           unit_id: guid,
           object_id: e.id,
           operation: @op_add_event
         }}
      ] ++
        if objective_id,
          do: [
            {:members,
             %World.ServerPublicEventUnitUpdate{
               unit_id: guid,
               object_id: objective_id,
               operation: @op_add_objective
             }}
          ],
          else: []

    {e, ops}
  end

  @doc "Units that left the map without dying are not the event's any more (their marker went with them)."
  @spec forget_units(t(), [non_neg_integer()]) :: t()
  def forget_units(%__MODULE__{} = e, guids), do: %{e | units: Map.drop(e.units, guids)}

  # Exterminate and the event-unit kill objectives without a table count count
  # their units: the dynamic max.
  defp dynamic_units(e, objective_id, o) do
    if o.def.count == 0 do
      killed = Map.get(o, :killed, 0)
      standing(e, objective_id) + killed
    else
      o.dynamic_max
    end
  end

  defp unit_markers(e, guid) do
    case Enum.to_list(e.units) do
      [] ->
        []

      units ->
        for {unit, u} <- units do
          ops =
            [{e.id, @op_add_event}] ++
              if(u.objective, do: [{u.objective, @op_add_objective}], else: [])

          {:send, guid, %World.ServerPublicEventUnitAdd{unit_id: unit, operations: ops}}
        end
    end
  end

  @doc """
  The open objectives whose units the client marks on its maps (the client table's flag 0x1000). The zone tells the
  members which units those are (`Zone.EventTargets`): `{:targets_opened, id}` comes before the packet that opens such an
  objective, `{:targets_closed, id}` before the one that closes it.
  """
  @spec open_targets(t()) :: [non_neg_integer()]
  def open_targets(%__MODULE__{status: :active} = e),
    do: for({id, %{status: :active} = o} <- e.objectives, marks_units?(o), do: id)

  def open_targets(_e), do: []

  @doc """
  Is unit `guid`, of creature `creature_id` in the TargetGroups `groups`, one that objective `id` asks for? It was
  registered for it (`add_unit/4`), or any unit of its creature is (`target_creature?/4`).
  """
  @spec target?(t(), non_neg_integer(), non_neg_integer(), non_neg_integer() | nil, [non_neg_integer()]) ::
          boolean()
  def target?(e, id, guid, creature_id, groups) do
    unit = e.units[guid]

    (unit != nil and
       (unit.objective == id or kill_matches?(e, e.objectives[id], unit, creature_id, MapSet.new(groups)))) or
      target_creature?(e, id, creature_id, groups)
  end

  @doc """
  Does objective `id` ask for units of this creature, whoever placed them? Killing, using or talking to one counts for it
  (`credit/6`, `unit_killed/7`), its items come from them, or the definition names the creature (`targets`, for an
  objective only a script counts).
  """
  @spec target_creature?(t(), non_neg_integer(), non_neg_integer() | nil, [non_neg_integer()]) :: boolean()
  def target_creature?(e, id, creature_id, groups) do
    %{def: d} = o = e.objectives[id]

    creature_id in Map.get(Map.get(e.definition, :targets, %{}), id, []) or
      credit_amount(e, d, {:activate, creature_id, groups}) > 0 or
      credit_amount(e, d, {:interact, creature_id, groups}) > 0 or
      kill_matches?(e, o, nil, creature_id, MapSet.new(groups)) or
      creature_id in relied_units(d)
  end

  defp marks_units?(o), do: (Map.get(o.def, :flags, 0) &&& @flag_target) != 0

  defp targets_change(o, change), do: if(marks_units?(o), do: [{change, o.id}], else: [])

  @doc "The event's units (guid => %{objective, creature_id, spawned})."
  def units(%__MODULE__{units: u}), do: u

  # -- credit -----------------------------------------------------------------------

  @doc """
  A creature died: event units of unit-kill objectives count (and leave the
  event), TargetGroup kill objectives count the creature's groups. `killer`
  (a member's guid or nil) gets the contribution. `groups`: the creature's
  TargetGroups. `called_by`: the creature whose script called this one into its
  fight; an objective that credits the caller does not count its helpers (Cap'n
  Barugh's troopers are the creature his crew is, and he himself is wanted).
  """
  @spec unit_killed(
          t(),
          non_neg_integer(),
          non_neg_integer(),
          [non_neg_integer()],
          non_neg_integer() | nil,
          integer(),
          non_neg_integer() | nil
        ) ::
          {t(), out()}
  def unit_killed(e, unit_guid, creature_id, groups, killer, now, called_by \\ nil)

  def unit_killed(
        %__MODULE__{status: :active} = e,
        unit_guid,
        creature_id,
        groups,
        killer,
        now,
        called_by
      ) do
    {unit, units} = Map.pop(e.units, unit_guid)
    e = %{e | units: units, fought: e.fought or is_map_key(e.members, killer)}

    e =
      if unit,
        do: add_stat(e, killer, :kills, 1) |> add_contribution(killer, @kill_points),
        else: e

    group_set = MapSet.new(groups)

    matches =
      for {id, o} <- e.objectives,
          o.status == :active,
          kill_matches?(e, o, unit, creature_id, group_set),
          called_by not in definition_credit(e, id, :kill) do
        {id, kill_amount(e, id, creature_id)}
      end

    e =
      if unit && unit.objective do
        update_objective(e, unit.objective, &Map.update(&1, :killed, 1, fn k -> k + 1 end))
      else
        e
      end

    e = keep_early_kills(e, unit, creature_id, group_set)

    {e, out} =
      Enum.reduce(matches, {e, []}, fn {id, n}, acc -> then_progress(acc, id, n, killer, now) end)

    # A defend objective loses a unit.
    {e, out} =
      if unit && unit.objective && e.objectives[unit.objective].def.type == :defend_objective_unit do
        defend_lost(e, out, unit.objective, now)
      else
        {e, out}
      end

    {e, out}
  end

  def unit_killed(e, _unit_guid, _creature_id, _groups, _killer, _now, _called_by), do: {e, []}

  @doc """
  A creature died and nobody killed it (a script took its last health, or damage without a source did). No kill
  counts, but a unit the players were to keep alive (a DefendObjectiveUnit objective) is lost all the same.
  """
  @spec unit_lost(t(), non_neg_integer(), integer()) :: {t(), out()}
  def unit_lost(%__MODULE__{status: :active} = e, unit_guid, now) do
    with %{objective: id} when not is_nil(id) <- e.units[unit_guid],
         %{def: %{type: :defend_objective_unit}} <- e.objectives[id] do
      %{e | units: Map.delete(e.units, unit_guid)}
      |> update_objective(id, &Map.update(&1, :killed, 1, fn k -> k + 1 end))
      |> defend_lost([], id, now)
    else
      _ -> {e, []}
    end
  end

  def unit_lost(e, _unit_guid, _now), do: {e, []}

  # A kill of an `early_kills` objective's unit while the objective is still closed is kept (`:early` on the
  # objective) and counted when it opens (`apply_early/3`): the unit does not come back (Fragment Zero's prototypes).
  defp keep_early_kills(e, unit, creature_id, groups) do
    early = Map.get(e.definition, :early_kills, [])

    if early == [] do
      e
    else
      Enum.reduce(early, e, fn id, e ->
        case e.objectives[id] do
          %{status: :inactive} = o ->
            if kill_matches?(e, o, unit, creature_id, groups),
              do: %{
                e
                | objectives: Map.put(e.objectives, id, Map.update(o, :early, 1, &(&1 + 1)))
              },
              else: e

          _ ->
            e
        end
      end)
    end
  end

  defp apply_early({e, out}, id, now) do
    case e.objectives[id] do
      %{status: :active, early: n} = o when n > 0 ->
        e = %{e | objectives: Map.put(e.objectives, id, Map.delete(o, :early))}
        then_progress({e, out}, id, n, nil, now)

      _ ->
        {e, out}
    end
  end

  defp kill_matches?(e, o, unit, creature_id, groups) do
    d = o.def
    extra = definition_credit(e, d.id, :kill)

    cond do
      creature_id in extra ->
        true

      d.type in @kill_types ->
        d.object_id != 0 and MapSet.member?(groups, d.object_id)

      d.type in [:kill_event_objective_unit, :kill_cluster_event_objective_unit] ->
        unit != nil and unit.objective == d.id

      d.type in [:kill_event_unit, :kill_cluster_event_unit, :exterminate] ->
        unit != nil and
          (unit.objective == d.id or
             (unit.objective == nil and (d.object_id == 0 or MapSet.member?(groups, d.object_id))))

      true ->
        false
    end
  end

  @doc "The creatures whose kill the event's definition credits to an open objective (`credit`), by objective id."
  @spec wanted_kills(t()) :: %{non_neg_integer() => [non_neg_integer()]}
  def wanted_kills(%__MODULE__{status: :active} = e) do
    for {id, %{status: :active}} <- e.objectives,
        [_ | _] = ids <- [definition_credit(e, id, :kill)],
        into: %{},
        do: {id, ids}
  end

  def wanted_kills(_e), do: %{}

  # Extra credit rules from the definition: `credit: %{objective_id => %{kill: [ids], activate: [ids], interact: [ids]}}`.
  defp definition_credit(e, objective_id, kind) do
    e.definition |> Map.get(:credit, %{}) |> Map.get(objective_id, %{}) |> Map.get(kind, [])
  end

  defp credit_multiplier(e, objective_id),
    do: e.definition |> Map.get(:credit, %{}) |> Map.get(objective_id, %{}) |> Map.get(:amount, 1)

  # What a kill of `creature_id` adds to the objective: its own amount where the definition weighs the
  # objective's creatures (`credit: %{id => %{amounts: %{creature_id => n}}}`: Outpost M-13's hive, where a
  # Hive Pod is 10 % and a Hive Infector 17 % of the 30), else the objective's `amount` for the extra kills
  # it names, else 1.
  defp kill_amount(e, objective_id, creature_id) do
    amounts =
      e.definition
      |> Map.get(:credit, %{})
      |> Map.get(objective_id, %{})
      |> Map.get(:amounts, %{})

    cond do
      is_integer(amounts[creature_id]) ->
        amounts[creature_id]

      creature_id in definition_credit(e, objective_id, :kill) ->
        credit_multiplier(e, objective_id)

      true ->
        1
    end
  end

  @doc """
  A member did something that may count: `{:activate, creature_id, groups}`
  (activated a unit), `{:interact, creature_id, groups}` (talked to or
  interacted with it), `{:loot, item_id, creature_id, groups, count}` (looted
  an item off a creature), `{:depot, creature_id}` (used a depot),
  `{:virtual_item, virtual_item_id, count}` (picked up a virtual item the event
  yields) and `{:virtual_deposit, depot_id}` (used a virtual item depot). The
  objectives in `except` are left alone (a unit that already counted for them,
  `Zone.Instance`). `entry`: the used unit's own checklist entry (0 to 31, its
  QuestChecklistIdx), or nil.

  A virtual item (`{:virtual_item, ...}`) is held by the player for the event
  (`held_virtual_items/2`) and counts for the VirtualCollect (22) objectives
  whose item it is, and for a VirtualItemDeposit (28) objective only when the
  player deposits it (`{:virtual_deposit, ...}`).

  A checklist objective (types 4 and 18) is a bitmask on the client, one bit per entry, and a unit
  whose Creature2 asks about its own entry (PrerequisiteType 119, `Quest.ChecklistIndex`) is drawn by
  that bit: Infestation's three vents (22493, prerequisite 7393) stand open while objective 228 is
  active and their bit is clear, and close when it is set. When the unit that counted has an entry, the
  objective keeps the bits of the entries done (`:entries`) and the client is sent those
  (`status_view/1`); without one it is sent as many low bits as entries done, as before.
  """
  @spec credit(t(), non_neg_integer() | nil, tuple(), integer(), [non_neg_integer()], 0..31 | nil) ::
          {t(), out()}
  def credit(e, guid, what, now, except \\ [], entry \\ nil)

  def credit(%__MODULE__{status: :active} = e, guid, what, now, except, entry) do
    # A virtual item picked up is the player's for the event before it counts, and a deposit takes it
    # out of their hands: both are read from the state before the objective moves.
    {e, what, held_out} = hold(e, guid, what)
    deposits = deposit_amounts(e, what, guid)

    matches =
      for {id, o} <- e.objectives,
          o.status == :active,
          id not in except,
          not script_counts?(e, id),
          not script_only?(e, id, what),
          not entry_done?(o, entry),
          n = credit_amount_for(e, o.def, what, guid),
          n > 0,
          do: {id, n}

    {e, out} =
      Enum.reduce(matches, {e, []}, fn {id, n}, {e, out} ->
        then_progress({mark_entry(e, id, entry), out}, id, n, guid, now)
      end)

    e = record_deposit(e, what, deposits)
    {release(e, guid, what, out), held_out ++ out}
  end

  def credit(e, _guid, _what, _now, _except, _entry), do: {e, []}

  # The entry's bit in a checklist objective (before its progress, so the transition sent carries it).
  defp mark_entry(e, id, entry) when is_integer(entry) and entry in 0..31 do
    case e.objectives[id] do
      %{status: :active, busy: false, def: %{type: type}} = o
      when type in [:activate_target_group_checklist, :talk_to_checklist] ->
        o = Map.put(o, :entries, bor(Map.get(o, :entries, 0), 1 <<< entry))
        %{e | objectives: Map.put(e.objectives, id, o)}

      _ ->
        e
    end
  end

  defp mark_entry(e, _id, _entry), do: e

  # A use of a unit doesn't advance an objective the definition leaves to its script (`script_only`).
  defp script_only?(e, id, {kind, _creature_id, _groups}) when kind in [:activate, :interact],
    do: id in Map.get(e.definition, :script_only, [])

  defp script_only?(_e, _id, _what), do: false

  # An entry already done counts once for the whole group: the second player at a closed vent adds nothing.
  defp entry_done?(o, entry) when is_integer(entry) and entry in 0..31,
    do: (Map.get(o, :entries, 0) &&& 1 <<< entry) != 0

  defp entry_done?(_o, _entry), do: false

  @doc "The ids of the active objectives that `what` (as for `credit/5`) would advance."
  @spec crediting(t(), tuple()) :: [non_neg_integer()]
  def crediting(%__MODULE__{status: :active} = e, what),
    do:
      for(
        {id, o} <- e.objectives,
        o.status == :active,
        not script_counts?(e, id),
        not script_only?(e, id, what),
        credit_amount(e, o.def, what) > 0,
        do: id
      )

  def crediting(_e, _what), do: []

  # An objective of the definition's `script_counts`: a member's use of its unit adds nothing, its script counts.
  defp script_counts?(e, id), do: id in Map.get(e.definition || %{}, :script_counts, [])

  defp credit_amount(e, d, {:activate, creature_id, groups}) do
    cond do
      creature_id in definition_credit(e, d.id, :activate) ->
        1

      d.type in [:activate_target_group, :activate_target_group_checklist] and
          d.object_id in groups ->
        1

      true ->
        0
    end
  end

  defp credit_amount(e, d, {:interact, creature_id, groups}) do
    cond do
      creature_id in definition_credit(e, d.id, :interact) ->
        1

      d.type in [:talk_to, :talk_to_checklist] and
          (d.object_id in groups or d.object_id == creature_id) ->
        1

      true ->
        0
    end
  end

  # CollectItem (2): `objectId` is a TargetGroup of the creatures that yield the pickups (all three
  # non-zero rows of the client table; the semantic registry's `values[2]`), so an item looted off a
  # creature of that group counts. The definition's `collect` list adds item ids.
  defp credit_amount(
         _e,
         %{type: :collect_item, object_id: group},
         {:loot, _item, _creature_id, groups, count}
       )
       when group not in [0, nil] do
    if group in groups, do: count, else: 0
  end

  defp credit_amount(e, %{type: :collect_item} = d, {:loot, item, _creature_id, _groups, count}),
    do: if(item in definition_credit(e, d.id, :collect), do: count, else: 0)

  # VirtualCollect (22): `objectId` is the VirtualItem the objective collects.
  defp credit_amount(
         _e,
         %{type: :virtual_collect, object_id: item},
         {:virtual_item, item, count}
       ),
       do: count

  # VirtualItemDeposit (28): `objectId` is a PublicEventVirtualItemDepot row. Depositing is what counts,
  # and a deposit is the amount the player held of the depot's items (see `held/3`).
  defp credit_amount(
         _e,
         %{type: :virtual_item_deposit, object_id: depot},
         {:virtual_deposit, depot}
       ),
       do: 1

  defp credit_amount(_e, %{type: :interact_depot} = d, {:depot, depot_id})
       when depot_id == d.object_id, do: 1

  defp credit_amount(_e, _d, _what), do: 0

  # -- virtual items (types 22 and 28) -----------------------------------------------

  @doc """
  The units an objective's virtual items come from: the creatures of a VirtualCollect (22) or
  VirtualItemDeposit (28) objective's TargetGroup, or the creatures its text names where the group
  names none, and for a deposit the depot creature itself. `[]` for any other objective.
  """
  @spec relied_units(map()) :: [non_neg_integer()]
  def relied_units(%{type: :virtual_item_deposit} = d) do
    depot = if d.object_id > 0, do: Data.virtual_item_depot(d.object_id), else: nil
    creature = if depot, do: Map.get(depot, :creature2Id, 0), else: 0

    Enum.uniq(Data.virtual_source_units(d) ++ if(creature > 0, do: [creature], else: []))
  end

  def relied_units(%{type: :virtual_collect} = d), do: Data.virtual_source_units(d)

  def relied_units(%{type: :collect_item, object_id: group}) when group > 0,
    do: BezgelorData.Paths.target_group_creatures(group)

  def relied_units(_objective), do: []

  @doc "The units a virtual objective's item comes from (`relied_units/1`); `[]` for any other objective."
  @spec virtual_source_units(map()) :: [non_neg_integer()]
  def virtual_source_units(objective), do: Data.virtual_source_units(objective)

  @doc """
  The virtual items a unit of `creature_id` yields to the event when it is killed or used: the items
  of the active objectives whose units it is (`relied_units/1`), or one of whose TargetGroups it is a
  member of (`groups`, `BezgelorWorld.Quest.Relations`). The pick-up is the progress; the item itself
  is only a name and an icon (`BezgelorData.PublicEvents.virtual_item/1`).
  """
  @spec virtual_yields(t(), non_neg_integer(), [non_neg_integer()]) :: [non_neg_integer()]
  def virtual_yields(%__MODULE__{status: :active} = e, creature_id, groups) do
    group_set = MapSet.new(List.wrap(groups))

    for {_id, o} <- Enum.sort(e.objectives),
        o.status == :active,
        o.def.type in [:virtual_collect, :virtual_item_deposit],
        yields?(o.def, creature_id, group_set),
        item <- yield_items(o.def),
        item > 0,
        uniq: true,
        do: item
  end

  def virtual_yields(_e, _creature_id, _groups), do: []

  # The depot of a VirtualItemDeposit takes the items, it does not yield them (the Star-Comm Depot is a
  # member of its objective's TargetGroup beside the scouts the codes come off). Any other unit of the
  # group yields what its depot takes: the two are the same for a one-item depot, and a depot's other
  # items are still the event's.
  defp yields?(%{type: :virtual_item_deposit, object_id: depot} = d, creature_id, groups) do
    depot > 0 and creature_id != depot_creature(depot) and yield_from_group?(d, groups)
  end

  defp yields?(d, creature_id, groups) do
    creature_id in reliant_units(d) or
      (d.target_group not in [0, nil] and MapSet.member?(groups, d.target_group))
  end

  defp yield_from_group?(d, groups),
    do: d.target_group not in [0, nil] and MapSet.member?(groups, d.target_group)

  defp depot_creature(depot) do
    case Data.virtual_item_depot(depot) do
      nil -> nil
      row -> Map.get(row, :creature2Id)
    end
  end

  defp reliant_units(d), do: relied_units(d)

  # The items a unit of a virtual objective yields: the objective's own item (22), or the items its depot
  # takes (28).
  defp yield_items(%{type: :virtual_collect, object_id: item}), do: [item]

  defp yield_items(%{type: :virtual_item_deposit, object_id: depot}),
    do: Data.virtual_item_depot_items(depot)

  defp yield_items(_d), do: []

  @doc "The virtual items a player holds for the event (`guid`), by VirtualItem id."
  @spec held_virtual_items(t(), non_neg_integer()) :: %{non_neg_integer() => non_neg_integer()}
  def held_virtual_items(%__MODULE__{virtual_items: held}, guid), do: Map.get(held, guid, %{})
  def held_virtual_items(_e, _guid), do: %{}

  # A picked-up virtual item goes into the player's hands for the event; a deposit takes it out. Only
  # items the event collects are held (an objective's item, or one a depot it has takes). A pickup sends
  # nothing to the members: it moves no objective's count (only a deposit does), and the player's hold is
  # not part of the status (`status_view/1`).
  defp hold(e, guid, {:virtual_item, item, count})
       when is_integer(guid) and is_integer(count) and count > 0 do
    if collectable?(e, item) do
      held = Map.update(held_virtual_items(e, guid), item, count, &(&1 + count))

      {%{e | virtual_items: Map.put(e.virtual_items, guid, held)}, {:virtual_item, item, count},
       []}
    else
      {e, {:virtual_item, item, count}, []}
    end
  end

  defp hold(e, _guid, what), do: {e, what, []}

  defp collectable?(e, item) do
    Enum.any?(e.objectives, fn {_id, o} ->
      o.status == :active and o.def.type in [:virtual_collect, :virtual_item_deposit] and
        item in yield_items(o.def)
    end)
  end

  # A deposit takes what the player held of the depot's items, and the objective's amount is that many.
  defp credit_amount_for(e, d, {:virtual_deposit, depot}, guid)
       when d.type == :virtual_item_deposit do
    if d.object_id == depot, do: deposit_amount(e, d, guid), else: 0
  end

  defp credit_amount_for(e, d, what, _guid), do: credit_amount(e, d, what)

  defp deposit_amount(e, d, guid),
    do: e |> deposit_amounts({:virtual_deposit, d.object_id}, guid) |> Map.values() |> Enum.sum()

  defp deposit_amounts(e, {:virtual_deposit, depot}, guid) do
    held = held_virtual_items(e, guid)

    for item <- Data.virtual_item_depot_items(depot),
        n = Map.get(held, item, 0),
        n > 0,
        into: %{},
        do: {item, n}
  end

  defp deposit_amounts(_e, _what, _guid), do: %{}

  # What the player deposited counts on the objective's own status (`status_view/1`, data type 3).
  defp record_deposit(e, {:virtual_deposit, depot}, deposits) do
    Enum.reduce(e.objectives, e, fn
      {id, %{def: %{type: :virtual_item_deposit, object_id: ^depot}} = o}, e ->
        totals =
          Enum.reduce(deposits, Map.get(o, :deposited, %{}), fn {item, n}, acc ->
            Map.put(acc, item, Map.get(acc, item, 0) + n)
          end)

        %{e | objectives: Map.put(e.objectives, id, Map.put(o, :deposited, totals))}

      _, e ->
        e
    end)
  end

  defp record_deposit(e, _what, _deposits), do: e

  # The deposited items leave the player's hands.
  defp release(e, guid, {:virtual_deposit, depot}, _out) do
    items = Data.virtual_item_depot_items(depot)

    case held_virtual_items(e, guid) do
      %{} = held when map_size(held) > 0 ->
        held = Map.drop(held, items)
        held = if map_size(held) == 0, do: nil, else: held

        %{
          e
          | virtual_items:
              if(held,
                do: Map.put(e.virtual_items, guid, held),
                else: Map.delete(e.virtual_items, guid)
              )
        }

      _ ->
        e
    end
  end

  defp release(e, _guid, _what, _out), do: e

  @doc "A script, GM or the portal advances an objective (NF `UpdateObjective(id, count)`)."
  @spec advance(t(), non_neg_integer(), integer(), integer(), non_neg_integer() | nil) ::
          {t(), out()}
  def advance(event, objective_id, amount, now, guid \\ nil)

  def advance(%__MODULE__{status: :active} = e, objective_id, amount, now, guid) do
    e =
      if e.objectives[objective_id] == nil and synthetic?(e),
        do: ad_hoc_objective(e, objective_id),
        else: e

    case e.objectives[objective_id] do
      %{status: :active} ->
        then_progress({e, []}, objective_id, amount, guid, now)

      %{status: :inactive} ->
        {e, out} = then_activate({e, []}, objective_id, now)
        then_progress({e, out}, objective_id, amount, guid, now)

      _ ->
        {e, []}
    end
  end

  def advance(e, _objective_id, _amount, _now, _guid), do: {e, []}

  @doc """
  A script sets an active objective's count (a battleground's victory points,
  which start again every round) without the success check `advance/5` makes:
  the objective stays active at or past its required count.
  """
  @spec set_count(t(), non_neg_integer(), non_neg_integer(), integer()) :: {t(), out()}
  def set_count(%__MODULE__{status: :active} = e, objective_id, count, _now) do
    case e.objectives[objective_id] do
      %{status: :active} = o when o.count != count ->
        e = update_objective(e, objective_id, &%{&1 | count: count, ratio: ratio(&1, count)})
        {mark(e, objective_id), []}

      _ ->
        {e, []}
    end
  end

  def set_count(e, _objective_id, _count, _now), do: {e, []}

  @doc """
  A script names the team that owns an active objective (the client's
  `GetOwningTeam`: a round's winner, a captured point). `team` is a public
  event team (6 Red, 7 Blue), or 0 for nobody. Capture point objectives send it
  as their status data.
  """
  @spec set_owner(t(), non_neg_integer(), non_neg_integer(), integer()) :: {t(), out()}
  def set_owner(%__MODULE__{status: :active} = e, objective_id, team, _now) do
    case e.objectives[objective_id] do
      %{status: :active} = o ->
        if Map.get(o, :owner) == team do
          {e, []}
        else
          e = update_objective(e, objective_id, &Map.put(&1, :owner, team))
          {mark(e, objective_id), []}
        end

      _ ->
        {e, []}
    end
  end

  def set_owner(e, _objective_id, _team, _now), do: {e, []}

  @doc "Activate an objective (NF `ActivateObjective`), with a dynamic max (0: the table's count)."
  @spec activate(t(), non_neg_integer(), integer(), non_neg_integer()) :: {t(), out()}
  def activate(event, objective_id, now, max \\ 0)

  def activate(%__MODULE__{status: :active} = e, objective_id, now, max) do
    e = if max > 0, do: update_objective(e, objective_id, &%{&1 | dynamic_max: max}), else: e

    # A ResourcePool opened at a maximum (the Snowtron Smash's pilot objective, at the Snowtron's health) opens
    # full at it, whether the maximum came with this call or from the definition's `counts`.
    e =
      case {e.objectives[objective_id], max} do
        {%{def: %{type: :resource_pool}} = o, m} when m > 0 ->
          update_objective(e, objective_id, fn _ -> %{o | count: m, ratio: 1.0, health: {m, m}} end)

        _ ->
          e
      end

    then_activate({e, []}, objective_id, now)
  end

  def activate(e, _objective_id, _now, _max), do: {e, []}

  @doc """
  A script takes an active objective off the tracker again (back to inactive, its count kept): Infestation's "Find the
  Medical Bay" (1438) while the hull breaches hold the group in the Cargo Bay. `activate/4` brings it back. The
  sequence moves on only from successes, so an inactive objective of an earlier step waits for that.
  """
  @spec deactivate(t(), non_neg_integer(), integer()) :: {t(), out()}
  def deactivate(%__MODULE__{status: :active} = e, objective_id, _now) do
    case e.objectives[objective_id] do
      %{status: :active} = o ->
        o = %{o | status: :inactive}

        e = %{
          e
          | objectives: Map.put(e.objectives, objective_id, o),
            dirty: MapSet.delete(e.dirty, objective_id)
        }

        {e,
         targets_change(o, :targets_closed) ++
           [
             {:members,
              %World.ServerPublicEventObjectiveStatusUpdate{
                objective_id: objective_id,
                status: status_view(o)
              }}
             | ability_shortcut_change(e, objective_id, false)
           ] ++ [{:transition, {:objective, objective_id, :inactive, o.count}}]}

      _ ->
        {e, []}
    end
  end

  def deactivate(e, _objective_id, _now), do: {e, []}

  @doc """
  An objective succeeds whatever it counts (a tester starting an instance at a later boss,
  `BezgelorWorld.Instances.BossStart`): from active or inactive, without being activated first, so
  the units an objective brings when it opens do not appear. What follows a success follows: the
  event's phases, the next step of the sequence, the event's end.
  """
  @spec succeed(t(), non_neg_integer(), integer()) :: {t(), out()}
  def succeed(%__MODULE__{status: :active} = e, objective_id, now) do
    case e.objectives[objective_id] do
      %{status: status} when status in [:active, :inactive] ->
        then_status({e, []}, objective_id, :succeeded, now)

      _ ->
        {e, []}
    end
  end

  def succeed(e, _objective_id, _now), do: {e, []}

  @doc "A script fails an objective (\"don't get hit\": an optional medal lost)."
  @spec fail(t(), non_neg_integer(), integer()) :: {t(), out()}
  def fail(%__MODULE__{status: :active} = e, objective_id, now) do
    case e.objectives[objective_id] do
      %{status: status} when status in [:active, :inactive] ->
        then_status({e, []}, objective_id, :failed, now)

      _ ->
        {e, []}
    end
  end

  def fail(e, _objective_id, _now), do: {e, []}

  @doc "Set the event's phase (NF `SetPhase`): the definition's phase spawns."
  def set_phase(%__MODULE__{} = e, phase) do
    spawns =
      for spec <- e.definition |> Map.get(:phase_spawns, %{}) |> Map.get(phase, []),
          do: {:spawn, nil, spec}

    {%{e | phase: phase}, [{:transition, {:phase, phase}} | spawns]}
  end

  # -- damage, stats ----------------------------------------------------------------

  @doc """
  A member hit a creature: damage stat, contribution for event units (1 point
  per percent of the unit's health), and the health of health-bar objectives.
  """
  @spec damaged(
          t(),
          non_neg_integer() | nil,
          non_neg_integer(),
          non_neg_integer(),
          {integer(), integer()} | nil
        ) :: t()
  def damaged(%__MODULE__{status: :active} = e, attacker, unit_guid, amount, health) do
    e = if member?(e, attacker), do: add_stat(e, attacker, :damage, amount), else: e

    case Map.get(e.units, unit_guid) do
      nil ->
        e

      unit ->
        e =
          case health do
            {_hp, max} when max > 0 -> add_contribution(e, attacker, amount * 100 / max)
            _ -> e
          end

        cond do
          # A ResourcePool (type 21) whose objective names the unit: the unit's health is the meter, so the pool
          # follows every hit it takes (the general rule behind `drain/5`, which a script uses for a unit the
          # client itself does not damage).
          match?(%{def: %{type: :resource_pool}}, e.objectives[unit.objective]) and is_integer(unit.objective) ->
            with {hp, max} <- health, true <- max > 0 do
              id = unit.objective
              hp = max(hp, 0)

              e
              |> update_objective(id, &%{&1 | health: {hp, max}, count: hp, dynamic_max: max, ratio: hp / max})
              |> mark(id)
            else
              _ -> e
            end

          true ->
            with id when is_integer(id) <- unit.objective,
                 %{def: %{type: t, type_flags: tf}} when t in @health_bar_types <- e.objectives[id],
                 true <- (tf &&& @type_flag_health_bar) != 0,
                 {hp, max} <- health do
              e |> update_objective(id, &%{&1 | health: {max(hp, 0), max}}) |> mark(id)
            else
              _ -> e
            end
        end
    end
  end

  def damaged(e, _attacker, _unit, _amount, _health), do: e

  @doc """
  Drain a ResourcePool (type 21) objective: the meter the event fills or drains (`count` is its maximum, and the
  client's `PublicEventTracker` draws GetCount as the bar). `amount` comes off what is left, never below 0; the
  objective succeeds when the pool is empty, as an objective does at its maximum.

  The pool opens full (`then_activate/3`), and a definition's `counts` or an `activate` with a maximum sets how big
  it is (Winterfest's Snowtron Smash opens its pilot objective at the Snowtron's health); `raise_pool/4` makes a
  running one bigger. A script drains it with `{:public_event, :drain, event_id, {objective_id, n, attacker}}`;
  `Zone.PublicEvents.script_op/5` reaches it. `attacker` (a member's guid) is credited the contribution of the
  hit, as one objective credit.
  """
  @spec drain(t(), non_neg_integer(), integer(), integer(), non_neg_integer() | nil) :: {t(), out()}
  def drain(event, objective_id, amount, now, attacker \\ nil)

  def drain(%__MODULE__{status: :active} = e, objective_id, amount, now, attacker) do
    case e.objectives[objective_id] do
      %{status: :active, def: %{type: :resource_pool}} = o ->
        max = required(o)
        left = max(o.count - max(amount, 0), 0)

        e =
          e
          |> update_objective(objective_id, fn o ->
            %{
              o
              | count: left,
                ratio: if(max > 0, do: left / max, else: 0.0),
                health: if(max > 0, do: {left, max}, else: nil)
            }
          end)
          |> mark(objective_id)

        # The contribution of a hit goes to the member who threw it: the medal at the end is the share of the work.
        e = if attacker, do: add_contribution(e, attacker, @credit_points), else: e

        if left == 0, do: then_status({e, []}, objective_id, :succeeded, now), else: {e, []}

      _ ->
        {e, []}
    end
  end

  def drain(e, _objective_id, _amount, _now, _attacker), do: {e, []}

  @doc """
  Make a running ResourcePool (type 21) objective `amount` bigger: its maximum and what is left of it grow alike, so
  the points already taken off stay off (`activate/4` with a maximum would open it full again). Winterfest's Snowtron
  Smash does it for each player who joins the throwing; its script's action is
  `{:public_event, :raise, event_id, {objective_id, amount}}`. A pool that isn't active, and any other objective, stays
  as it is.
  """
  @spec raise_pool(t(), non_neg_integer(), integer(), integer()) :: {t(), out()}
  def raise_pool(%__MODULE__{status: :active} = e, objective_id, amount, _now) when amount > 0 do
    case e.objectives[objective_id] do
      %{status: :active, def: %{type: :resource_pool}} = o ->
        max = required(o) + amount
        left = o.count + amount

        e =
          e
          |> update_objective(objective_id, fn o ->
            %{o | count: left, dynamic_max: max, ratio: left / max, health: {left, max}}
          end)
          |> mark(objective_id)

        {e, []}

      _ ->
        {e, []}
    end
  end

  def raise_pool(e, _objective_id, _amount, _now), do: {e, []}

  @doc "A member died: the deaths stat."
  def died(%__MODULE__{} = e, guid), do: add_stat(e, guid, :deaths, 1)

  @doc "A member healed: the healed stat."
  def healed(%__MODULE__{} = e, guid, amount), do: add_stat(e, guid, :healed, amount)

  @doc "Add `amount` to a member's stat (a battleground's kills, assists, masks placed)."
  def stat(%__MODULE__{} = e, guid, stat, amount), do: add_stat(e, guid, stat, amount)

  defp add_stat(e, guid, stat, amount) when is_integer(guid) do
    case Map.get(e.members, guid) do
      nil ->
        e

      cid ->
        update_participant(e, cid, fn p ->
          %{p | stats: Map.update(p.stats, stat, amount, &(&1 + amount))}
        end)
    end
  end

  defp add_stat(e, _guid, _stat, _amount), do: e

  defp add_contribution(e, guid, points) when is_integer(guid) and points > 0 do
    e
    |> add_stat(guid, :contributions, points)
    |> add_stat(guid, :medal_points, points)
  end

  defp add_contribution(e, _guid, _points), do: e

  defp update_participant(e, cid, fun) do
    case e.participants[cid] do
      nil -> e
      p -> %{e | participants: Map.put(e.participants, cid, fun.(p))}
    end
  end

  @doc """
  A fight of the event was lost and its unit healed: nothing anybody did in the event so far counts any more, for those
  who left it neither. The members stay in it.
  """
  @spec start_over(t()) :: t()
  def start_over(%__MODULE__{status: :active} = e) do
    forget = fn p -> p |> Map.put(:stats, %{}) |> Map.delete(:deed) end
    %{e | participants: Map.new(e.participants, fn {cid, p} -> {cid, forget.(p)} end)}
  end

  def start_over(e), do: e

  @doc "A member's contribution so far."
  def contribution(%__MODULE__{} = e, character_id) do
    case e.participants[character_id] do
      nil -> 0
      p -> trunc(Map.get(p.stats, :contributions, 0))
    end
  end

  @doc """
  The medal a member earns on success. By default their contribution; for an
  expedition (`medal: :bonus` in the definition) the medal objectives: bronze
  for finishing, silver for at least half of the bonus objectives, gold for
  all of them (designed: the client's "dungeon medals" window lists the
  Optional and Challenge objectives as passed or failed; the tier itself is
  the server's). For a dungeon (`medal: :points`) the group's medal points
  (`medal_points/1`) against the definition's thresholds.
  """
  def medal_tier(%__MODULE__{} = e, contribution) do
    case Map.get(e.definition, :medal) do
      :points -> tier(e, medal_points(e))
      :bonus -> bonus_tier(e)
      _ -> tier(e, contribution)
    end
  end

  @doc """
  The medal of character `cid`. For a world boss (`medal: :took_part`) everybody who took part in the kill has the same
  one, whatever their share, and nobody else has any: "Reward bags will be given to all players of the appropriate level
  that participate in the event" (patch notes of 2015-10-21, about the world bosses). That it is gold is designed.
  """
  @spec medal_of(t(), non_neg_integer()) :: 0..3
  def medal_of(%__MODULE__{definition: %{medal: :took_part}} = e, cid),
    do: if(is_map_key(e.fighters, cid), do: @took_part_medal, else: 0)

  def medal_of(%__MODULE__{} = e, cid), do: medal_tier(e, contribution(e, cid))

  @doc """
  The event's unit is being killed, and `characters` (`%{character_id => unit id}`) took part: they hit it, or healed or
  shielded somebody it fought. Only an event with `medal: :took_part` asks. Those of them who are not members at the end
  (they died and are on their way back) are rewarded too. `keep` says who of all who took part in its kills so far is
  paid for it; the medal is every fighter's own.
  """
  @spec took_part_in_kill(t(), fighters, (fighters -> fighters)) :: t()
        when fighters: %{non_neg_integer() => non_neg_integer()}
  def took_part_in_kill(e, characters, keep \\ & &1)

  def took_part_in_kill(
        %__MODULE__{status: :active, definition: %{medal: :took_part}} = e,
        characters,
        keep
      ) do
    fighters = Map.merge(e.fighters, characters)
    %{e | fighters: fighters, paid: keep.(fighters)}
  end

  def took_part_in_kill(e, _characters, _keep), do: e

  @doc """
  The group's medal points: the `medalPointValue` of every objective that
  succeeded (a dungeon's medal, `medal: :points`; the 2014-17 client tables
  score every objective, the bronze/silver/gold thresholds are designed).
  """
  def medal_points(%__MODULE__{objectives: objectives}) do
    objectives
    |> Map.values()
    |> Enum.filter(&(&1.status == :succeeded))
    |> Enum.map(&(&1.def.medal_points || 0))
    |> Enum.sum()
  end

  @doc """
  A script names who is rewarded when the event is won, `%{character_id => unit id}`: members it leaves out get no
  medal and nothing else, and one it names is rewarded wherever they are in the zone, a member still or not. Without
  it every member is rewarded.
  """
  @spec reward_only(t(), %{non_neg_integer() => non_neg_integer()}) :: {t(), out()}
  def reward_only(%__MODULE__{} = e, %{} = characters), do: {%{e | rewarded: characters}, []}

  defp rewarded?(%{rewarded: nil}, _character_id), do: true

  defp rewarded?(%{rewarded: characters}, character_id),
    do: Map.has_key?(characters, character_id)

  # Those a script named who are not members any more (`reward_only/2`): no end window, the same reward.
  # So are those who took part in the kill (`took_part_in_kill/2`).
  defp rewarded_outside(e) do
    members = Map.values(e.members)

    for {cid, guid} <- Enum.sort(e.rewarded || e.paid),
        cid not in members,
        do: {:reward, guid, cid, medal_of(e, cid), contribution(e, cid)}
  end

  # Took part in the kill, which is paid to another character of the account.
  defp unpaid?(e, cid), do: is_map_key(e.fighters, cid) and not is_map_key(e.paid, cid)

  defp bonus_tier(e) do
    bonus =
      Enum.filter(
        Map.values(e.objectives),
        &(&1.def.category in [:optional, :challenge] and &1.status != :inactive)
      )

    passed = Enum.count(bonus, &(&1.status == :succeeded))

    cond do
      bonus != [] and passed == length(bonus) -> 3
      bonus != [] and passed * 2 >= length(bonus) -> 2
      true -> 1
    end
  end

  @doc """
  The medal thresholds of a run whose definition has `threshold_shares` (bronze, silver, gold, in
  percent): the Main Event's own points (`run.main_event_objective`, earned by finishing) plus that
  share of the bonus points the run offers on top of them, so finishing alone is no medal in a run
  of one station or of five, and gold is every point the run can score. What a run offers is what its
  steps, the objectives that open beside them and its bonuses are worth (designed, see
  docs/design/designed-values.md). A definition without shares keeps its fixed `thresholds`.
  """
  @spec run_thresholds(t()) :: [non_neg_integer()]
  def run_thresholds(%__MODULE__{definition: definition, objectives: objectives} = e) do
    case Map.get(definition, :threshold_shares) do
      [_, _, _] = shares ->
        # What the run can score: its opening, its finished drawn stations and its Main Event, and the
        # objectives that open beside those steps or are offered by them (not the static sequence, and
        # not the event's top-level bonus list, which this event does not use).
        ids = Run.scoring_ids(definition)

        main = get_in(definition, [:run, :main_event_objective])

        points = fn id ->
          case objectives[id] do
            %{def: %{medal_points: n}} when is_integer(n) -> n
            _ -> 0
          end
        end

        base = points.(main)
        bonus = ids |> Enum.uniq() |> Enum.reject(&(&1 == main)) |> Enum.map(points) |> Enum.sum()
        for share <- shares, do: base + div(bonus * share + 99, 100)

      _ ->
        e.thresholds
    end
  end

  @doc "The reward tier for a contribution: 0 none, 1 bronze, 2 silver, 3 gold."
  def tier(%__MODULE__{thresholds: [b, s, g]}, contribution) do
    cond do
      contribution >= g -> 3
      contribution >= s -> 2
      contribution >= b -> 1
      true -> 0
    end
  end

  # -- tick -------------------------------------------------------------------------

  @doc """
  Once a second: objective failure timers and timed wins, the event's own
  failure timer, presence objectives (`presence`: objective id => members in
  its area), health bars and changed counts.
  """
  @spec tick(t(), integer(), map()) :: {t(), out()}
  def tick(event, now, presence \\ %{})

  def tick(%__MODULE__{status: :active} = e, now, presence) do
    {e, out} =
      Enum.reduce(Map.values(e.objectives), {e, []}, fn o, {e, out} ->
        o = e.objectives[o.id]

        cond do
          o.status != :active or o.busy or e.status != :active ->
            {e, out}

          o.def.type == :timed_win and o.def.failure_ms > 0 and
              now - o.activated_at >= o.def.failure_ms ->
            then_status({e, out}, o.id, :succeeded, now)

          # (the definition's `retry`: the clock starts again instead, with nothing counted)
          o.def.failure_ms > 0 and o.def.type != :timed_win and
            now - o.activated_at >= o.def.failure_ms and o.id in Map.get(e.definition, :retry, []) ->
            again = %{o | count: 0, ratio: 0.0, activated_at: now}
            tried = if o.count > 0, do: [{:transition, {:objective, o.id, :retry, o.count}}], else: []
            update = {:members, %World.ServerPublicEventObjectiveUpdate{objective: objective_view(e, again, now)}}
            {update_objective(e, o.id, fn _ -> again end), out ++ [update | tried]}

          o.def.failure_ms > 0 and o.def.type != :timed_win and
              now - o.activated_at >= o.def.failure_ms ->
            then_status({e, out}, o.id, :failed, now)

          o.def.type == :participants_in_trigger_volume ->
            n = Map.get(presence, o.id, 0)
            # A gather objective without a count wants every member in its area
            # (the client shows it as a percent bar: flag 0x80, dynamic max).
            need = gather_required(e, o)

            e =
              if o.dynamic_max != need,
                do: update_objective(e, o.id, &%{&1 | dynamic_max: need}) |> mark(o.id),
                else: e

            if n != o.count or o.dynamic_max != need do
              e =
                update_objective(
                  e,
                  o.id,
                  &%{&1 | count: n, ratio: if(need > 0, do: min(n / need, 1.0), else: 0.0)}
                )
                |> mark(o.id)

              if need > 0 and n >= need,
                do: then_status({e, out}, o.id, :succeeded, now),
                else: {e, out}
            else
              {e, out}
            end

          # A script objective completed by being somewhere (`enter` in the
          # definition: "Enter the Crew Quarters"): any member in its area counts.
          o.id in Map.get(e.definition, :enter, []) and Map.get(presence, o.id, 0) > 0 ->
            then_progress({e, out}, o.id, max(required(o) - o.count, 1), nil, now)

          true ->
            {e, out}
        end
      end)

    {e, out} =
      if e.status == :active and e.template.failure_ms > 0 and
           now - e.started_at >= e.template.failure_ms,
         do: finish_out({e, out}, :failure, now),
         else: {e, out}

    flush({e, out})
  end

  def tick(e, _now, _presence), do: {e, []}

  defp gather_required(e, o) do
    cond do
      o.def.count > 0 -> o.def.count
      map_size(e.members) > 0 -> map_size(e.members)
      true -> 0
    end
  end

  # Changed objectives (counts, health bars): one ServerPublicEventObjectiveUpdate each.
  defp flush({e, out}) do
    updates =
      for id <- e.dirty, o = e.objectives[id], o.status == :active do
        {:members, %World.ServerPublicEventObjectiveUpdate{objective: objective_view(e, o, nil)}}
      end

    {%{e | dirty: MapSet.new()}, out ++ updates}
  end

  defp mark(e, id), do: %{e | dirty: MapSet.put(e.dirty, id)}

  # -- objective state machine ----------------------------------------------------------

  defp update_objective(e, id, fun) do
    case e.objectives[id] do
      nil -> e
      o -> %{e | objectives: Map.put(e.objectives, id, fun.(o))}
    end
  end

  @doc "The count at which an objective succeeds (dynamic max when set, else the table's)."
  def required(%{dynamic_max: d}) when d > 0, do: d
  def required(%{def: %{count: c}}), do: c

  # How close (metres) an objective's spawned unit must stand to a unit of the same creature the zone already has to be
  # that unit rather than a second copy of it: at that distance the client draws the two on top of each other
  # (#2358).
  @twin_radius 3.0

  @doc """
  The radius (metres) within which an objective's spawn is a unit the zone already has (`twin/3`): it becomes the
  objective's unit instead of another one standing on it.
  """
  @spec twin_radius() :: float()
  def twin_radius, do: @twin_radius

  @doc """
  The unit among `already` that the spawn `spec` at `position` would duplicate: the guid of a living unit of the
  same creature within `twin_radius/0`, or nil when the event has to spawn its own. `already` is
  `[{guid, creature_id, position}]` for the units standing in the zone, without the ones the event already holds.
  """
  @spec twin([tuple()], map(), {number(), number(), number()}) :: non_neg_integer() | nil
  def twin(already, spec, position) do
    Enum.find_value(already, fn
      {guid, creature_id, at} ->
        if creature_id == spec.creature_id and distance(at, position) <= @twin_radius, do: guid

      _ ->
        nil
    end)
  end

  # When the time of an objective began: now, or with the definition's `same_clock` when that of the other one did.
  defp clock_start(e, id, now) do
    with other when is_integer(other) <- Map.get(Map.get(e.definition, :same_clock, %{}), id),
         %{activated_at: at} when is_integer(at) <- e.objectives[other],
         do: at,
         else: (_ -> now)
  end

  defp then_activate({e, out}, id, now) do
    case e.objectives[id] do
      %{status: :inactive} = o ->
        o = %{o | status: :active, activated_at: clock_start(e, id, now)}
        o = %{o | dynamic_max: if(o.dynamic_max == 0, do: dynamic_units(e, id, o), else: o.dynamic_max)}
        o = case Map.get(Map.get(e.definition, :counts, %{}), id) do
          n when is_integer(n) -> %{o | dynamic_max: n}
          _ -> o
        end

        # A meter a definition lists in `resource_pool` opens full: what it holds is its maximum, whether the table's
        # count, the definition's `counts` or the maximum a script activated it with. A ResourcePool (type 21) the
        # table itself types, and the definition does not list, keeps counting up from nought (the Ultimate Protogames'
        # crates and waves).
        o =
          if o.def.type == :resource_pool and required(o) > 0 and
               id in Map.get(e.definition, :resource_pool, []),
            do: %{o | count: required(o), ratio: 1.0, health: {required(o), required(o)}},
            else: o

        e = %{e | objectives: Map.put(e.objectives, id, o)}

        # A spec with `if_missing` spawns only when no unit of the objective is standing (the final boss a player
        # already killed while the earlier steps ran, which would leave the step unwinnable). One with `at_count` waits
        # for the count (`reinforcements/4`).
        spawns =
          for spec <- e.definition |> Map.get(:objective_spawns, %{}) |> Map.get(id, []),
              Map.get(spec, :at_count) == nil,
              not (Map.get(spec, :if_missing, false) and
                     Enum.any?(e.units, fn {_g, u} -> u.objective == id end)),
              do: {:spawn, id, spec}

        # The client shows the start message only when the objective has one.
        start =
          if Map.get(o.def, :start_text_id, 0) != 0,
            do: [{:members, %World.ServerPublicEventObjectiveStart{objective_id: id}}],
            else: []

        event_phases(
          e,
          out ++
            targets_change(o, :targets_opened) ++
            [
              {:members,
               %World.ServerPublicEventObjectiveUpdate{objective: objective_view(e, o, now)}}
              | start
            ] ++
            spawns ++
            stage_line(e, id) ++
            foes_wanted(e, id) ++ [{:transition, {:objective, id, :active, o.count}}],
          {:active, id}
        )
        |> apply_early(id, now)
        |> then_alongside(id, now)
        |> then_ability_shortcut(id)

      _ ->
        {e, out}
    end
  end

  # The zone turns the units whose kill the objective credits and nobody can fight (`BezgelorWorld.Zone.EventFoes`).
  defp foes_wanted(e, id),
    do: if(definition_credit(e, id, :kill) == [], do: [], else: [{:foes_wanted, id}])

  # A Main Event stage that opens is announced with the line the client's data gives it
  # (`run.main_event_data`, `BezgelorData.LiveEventStages.line/2`), and so is the showroom gather the
  # finale opens with (`LiveEventStages.gather_line/1`): ServerStoryTextUnit carries the LocalizedText
  # id, whose voice-over and visual the client plays itself.
  defp stage_line(e, id) do
    line =
      Run.stage_line(e.definition, e.id, id) ||
        if(id == gather_objective(e.definition), do: Run.gather_line(e.definition, e.id))

    case line do
      nil ->
        []

      line ->
        [{:members, %World.ServerStoryTextUnit{text_id: line, unit_id: 0, text_bubble: false}}]
    end
  end

  # The step a run's showroom gather is, its finale's first step (`Run.main_event_section/2`), or nil.
  defp gather_objective(definition) do
    case Map.get(definition, :run) do
      nil -> nil
      _run -> definition |> Run.main_event_section() |> Map.get(:gather)
    end
  end

  # An objective that opens sends its ability to the members (`abilities`).
  defp then_ability_shortcut({e, out}, id), do: {e, out ++ ability_shortcut_change(e, id, true)}

  # The definition's `alongside` (`objective id => [ids]`): objectives that open with another one, outside the
  # sequence, and are done on their own (a goal beside a step). An objective it names that has already opened, or
  # has succeeded, is left alone; one that opens may name further ones.
  defp then_alongside({e, out}, id, now) do
    e.definition
    |> Map.get(:alongside, %{})
    |> Map.get(id, [])
    |> Enum.reduce({e, out}, fn other, {e, out} ->
      case e.objectives[other] do
        %{status: :inactive} -> then_activate({e, out}, other, now)
        _ -> {e, out}
      end
    end)
  end

  defp then_progress({e, out}, id, amount, guid, now) do
    case e.objectives[id] do
      %{status: :active, busy: false, count: before} = o ->
        count = max(before + amount, 0)
        o = %{o | count: count, ratio: ratio(o, count)}
        e = %{e | objectives: Map.put(e.objectives, id, o)}

        e =
          if amount > 0,
            do:
              add_contribution(
                e,
                guid,
                if(o.def.medal_points > 0,
                  do: o.def.medal_points * amount,
                  else: @credit_points * amount
                )
              ),
            else: e

        e = mark(e, id)
        out = out ++ [{:transition, {:objective, id, :active, count}}]
        req = required(o)

        if req > 0 and count >= req,
          do: then_status({e, out}, id, :succeeded, now),
          else: {e, out ++ reinforcements(e, id, before, count)}

      _ ->
        {e, out}
    end
  end

  # The units that come only when the objective has counted so many (`at_count`): the count has just passed it.
  defp reinforcements(e, id, before, count) do
    for %{at_count: at} = spec when is_integer(at) and at > before and at <= count <- e.definition |> Map.get(:objective_spawns, %{}) |> Map.get(id, []),
        do: {:spawn, id, spec}
  end

  defp ratio(o, count) do
    case required(o) do
      0 -> 0.0
      req -> min(count / req, 1.0)
    end
  end

  defp then_status({e, out}, id, status, now) do
    o = %{e.objectives[id] | status: status, finished_at: now}
    o = if status == :succeeded, do: %{o | ratio: 1.0}, else: o
    e = %{e | objectives: Map.put(e.objectives, id, o), dirty: MapSet.delete(e.dirty, id)}

    out =
      out ++
        targets_change(o, :targets_closed) ++
        [
          {:members,
           %World.ServerPublicEventObjectiveStatusUpdate{objective_id: id, status: status_view(o)}},
          {:transition, {:objective, id, status, o.count}}
        ]

    # (the group's medal points went up: the client's dungeon bar)
    out =
      if status == :succeeded and (o.def.medal_points || 0) > 0,
        do: out ++ Enum.map(medal_points_packets(e), &{:members, &1}),
        else: out

    {e, out} = if status == :succeeded, do: then_succeed_with({e, out}, id, now), else: {e, out}
    out = out ++ ability_shortcut_change(e, id, false)

    after_status({e, out}, o, status, now)
  end

  # The definition's `succeed_with` (`objective id => [ids]`): the objectives it names succeed with it while they
  # are still active, and are left alone otherwise (an objective that already succeeded is not sent a second
  # time, and an inactive one is not opened).
  defp then_succeed_with({e, out}, id, now) do
    e.definition
    |> Map.get(:succeed_with, %{})
    |> Map.get(id, [])
    |> Enum.reduce({e, out}, fn other, {e, out} ->
      case e.objectives[other] do
        %{status: :active} -> then_status({e, out}, other, :succeeded, now)
        _ -> {e, out}
      end
    end)
  end

  defp after_status({e, out}, o, :succeeded, now) do
    {e, out} = event_phases(e, out, {:succeeded, o.id})

    cond do
      e.status != :active ->
        {e, out}

      completes?(e, o) ->
        finish_out({e, out}, :success, now)

      true ->
        {e, out} = advance_with({e, out}, o.id, now)
        {e, out} = next_step({e, out}, now)
        if all_required_done?(e), do: finish_out({e, out}, :success, now), else: {e, out}
    end
  end

  defp after_status({e, out}, o, :failed, now) do
    if e.status == :active and o.def.category == :main and
         o.id not in Map.get(e.definition, :may_fail, []),
       do: finish_out({e, out}, :failure, now),
       else: {e, out}
  end

  # The definition's `run` (`BezgelorWorld.PublicEvent.Run`) pays once, when the event finishes with success (see
  # `finish_out/3`): `{:run_pay, guid, character_id, actions}` for each member, where `actions` is the medal's pay
  # (`Run.payout/2`: ColdCash, an OmniBit and the medal's bag). Nothing is recorded per station or per step; a
  # station's win is read from its objectives (`Run.station_done?/3`). What the zone does with the pay is its
  # business: this module stays pure.

  defp run_completed({%{run_paid: true} = e, out}), do: {e, out}

  defp run_completed({e, out}) do
    # (the run's medal is the group's: every member is paid the amount of the same medal)
    medal = medal_tier(e, 0)

    actions = Run.payout(e.definition, medal)

    pays =
      if actions == [],
        do: [],
        else: for({guid, cid} <- e.members, is_integer(cid), do: {:run_pay, guid, cid, actions})

    {%{e | run_paid: true}, out ++ pays}
  end

  # The definition's `advance_with` (`objective id => %{other id => n}`): objectives that count `n` each time
  # the objective that feeds them succeeds (the SuperMall's Main Event counts one for each of its stages).
  defp advance_with({e, out}, id, now) do
    e.definition
    |> Map.get(:advance_with, %{})
    |> Enum.filter(fn {_target, from} -> Map.has_key?(from, id) end)
    |> Enum.reduce({e, out}, fn {target, from}, {e, out} ->
      case e.objectives[target] do
        %{status: :active} -> then_progress({e, out}, target, Map.fetch!(from, id), nil, now)
        _ -> {e, out}
      end
    end)
  end

  # The definition's sequence: when every objective of a step has succeeded,
  # the next step's objectives activate.
  defp next_step({e, out}, now) do
    sequence = Map.get(e.definition, :sequence, [])

    case Enum.find(sequence, fn step ->
           Enum.any?(step, &(e.objectives[&1] && e.objectives[&1].status == :inactive))
         end) do
      nil ->
        {e, out}

      step ->
        index = Enum.find_index(sequence, &(&1 == step))
        previous = if index > 0, do: Enum.at(sequence, index - 1), else: []

        # (an objective a script activates, `script_activates`, waits for it)
        held = Map.get(e.definition, :script_activates, [])

        if Enum.all?(previous, &(e.objectives[&1] && e.objectives[&1].status == :succeeded)),
          do: Enum.reduce(step -- held, {e, out}, &then_activate(&2, &1, now)),
          else: {e, out}
    end
  end

  # Without an 0x10 objective: every Main objective without the 0x04 flag
  # succeeded (NF `RequiredObjectivesCompleted`, which counts every Main one).
  defp all_required_done?(e) do
    objectives = Map.values(e.objectives)

    # (an event whose script plays it as a chain of steps, `no_complete`, ends it when its chain does: the steps' objectives that the client marks
    # as optional progress would otherwise let the first steps' success end it, as the Bay of Betrayal's Trial of Will showed)
    if Enum.any?(objectives, &completes?(e, &1)) or Map.get(e.definition, :no_complete, []) != [] do
      false
    else
      skipped = Map.get(e.definition, :not_required, [])

      required =
        Enum.filter(
          objectives,
          &(&1.def.category == :main and (&1.def.flags &&& @flag_optional_progress) == 0 and
              &1.id not in skipped)
        )

      required != [] and Enum.all?(required, &(&1.status == :succeeded))
    end
  end

  # An objective with the flag 0x10 wins the event when it succeeds, unless the definition's `no_complete` lists it (a script that
  # plays the event as a chain of steps ends it when the chain does: the Crimelords of Whitevale sub-events).
  defp completes?(e, o),
    do:
      (o.def.flags &&& @flag_completes) != 0 and o.def.category == :main and
        o.id not in Map.get(e.definition, :no_complete, [])

  # A defend objective whose table names a count is lost when fewer than that many of its units are left ("Keep at least
  # 5 of the 8 Combat Medics alive": objective 679, count 5). One that never had that many units (a single one, a count
  # of 0) is lost with its last unit.
  defp defend_lost(e, out, id, now) do
    o = e.objectives[id]
    alive = standing(e, id)
    placed = alive + Map.get(o, :killed, 0)
    needed = if placed >= o.def.count, do: max(o.def.count, 1), else: 1
    e = e |> update_objective(id, &%{&1 | count: alive}) |> mark(id)

    if alive < needed and o.status == :active,
      do: then_status({e, out}, id, :failed, now),
      else: {e, out}
  end

  # The units of the objective the event still has.
  defp standing(e, objective_id),
    do: Enum.count(e.units, fn {_guid, u} -> u.objective == objective_id end)

  # -- finishing ----------------------------------------------------------------------

  @doc """
  Finish the event (NF `Finish`): `:success` or `:failure`. Each member gets
  ServerPublicEventEnd with its own stats, every participant's stats and the
  objectives, and (on success) a reward by its contribution tier; spawned
  units are removed. A member who did not take part (`took_part?/2`) gets the end, no reward.
  """
  @spec finish(t(), :success | :failure, integer()) :: {t(), out()}
  def finish(%__MODULE__{status: :active} = e, result, now), do: finish_out({e, []}, result, now)
  def finish(e, _result, _now), do: {e, []}

  defp finish_out({%__MODULE__{status: :active} = e, out}, result, now) do
    # An objective still active keeps its ability on the tracker only while the event runs: the shortcut goes with
    # the end, as the scripted `{:event_ability, ...}` ones are taken off on `on_public_event_finish`.
    out =
      out ++
        for(
          {id, o} <- Enum.sort(e.objectives),
          o.status == :active,
          change <- ability_shortcut_change(e, id, false),
          do: change
        )

    # Bonus "complete within N minutes" objectives succeed with the event.
    {e, out} =
      if result == :success do
        Enum.reduce(Map.values(e.objectives), {e, out}, fn o, acc ->
          cond do
            # (timed bonus: "complete within N minutes")
            o.status == :active and o.def.category != :main and
              o.def.type in [:script, :script_without_count, :script_without_max] and
              o.def.failure_ms > 0 and o.count == 0 ->
              bonus_succeeded(acc, o.id, now)

            # "Don't ..." / "defend ..." medals (an expedition's optionals, a
            # dungeon's challenges) hold unless a script failed them.
            o.status == :active and o.id in Map.get(e.definition, :hold_unless_failed, []) ->
              bonus_succeeded(acc, o.id, now)

            # Hidden challenges: never opened (not drawn), they succeed with the event unless a script failed them.
            o.status == :inactive and o.id in Map.get(e.definition, :hidden_challenges, []) ->
              bonus_succeeded(acc, o.id, now)

            # "Guide the rookie through the dungeon": succeeds with the event once active
            # (`guide_the_rookie/2`).
            o.status == :active and rookie_objective?(o.def) ->
              bonus_succeeded(acc, o.id, now)

            true ->
              acc
          end
        end)
      else
        {e, out}
      end

    e = %{e | status: result, finished_at: now}

    # A run pays once, when it finishes with success: after the held goals above have succeeded, so the medal
    # is the one the run ends with (`run_completed/1`, once per event by `run_paid`).
    {e, out} = if result == :success, do: run_completed({e, out}), else: {e, out}
    reason = if result == :success, do: @reason_success, else: @reason_failure
    team_stats = team_stats(e)
    participants = participant_stats(e)
    statuses = for {id, o} <- Enum.sort(e.objectives), o.status != :inactive, do: {id, o.status}

    ends =
      for {guid, cid} <- e.members do
        p = e.participants[cid]
        contribution = trunc(Map.get(p.stats, :contributions, 0))
        # (who did nothing for a `takes_part: :by_deed` event sees no medal either)
        rewarded? = result == :success and took_part?(e, guid) and rewarded?(e, cid)
        tier = if rewarded?, do: medal_of(e, cid), else: 0

        end_packet = %World.ServerPublicEventEnd{
          event_id: e.id,
          reason: reason,
          elapsed_ms: elapsed(e, now),
          personal_stats: shown_stats(e, p),
          team_stats: team_stats,
          participants: participants,
          objective_statuses: statuses,
          reward_tier: tier,
          reward_type: e.reward_type,
          reward_thresholds: e.thresholds
        }

        [{:send, guid, end_packet} | music(e, guid, false)] ++
          if(rewarded? and not unpaid?(e, cid),
            do: [{:reward, guid, cid, tier, contribution}],
            else: []
          )
      end

    ends = List.flatten(ends)
    outside = if result == :success, do: rewarded_outside(e), else: []

    medals =
      for {:reward, _guid, cid, tier, _contribution} <- ends ++ outside,
          into: %{},
          do: {cid, tier}

    medals =
      if result == :success,
        do:
          for({cid, _} <- e.fighters, unpaid?(e, cid), into: medals, do: {cid, medal_of(e, cid)}),
        else: medals

    spawned = for {guid, %{spawned: true}} <- e.units, do: guid

    # The units stay in the event until it is taken out of the zone (`Zone.PublicEvents.finished/3`):
    # their own scripts hear the end through the event the end names, and a unit the event did not
    # spawn (the festival's Snowtron) is left standing. A player's virtual items belong to the
    # event: they go when it ends.
    {%{e | virtual_items: %{}, medals: medals},
     out ++
       ends ++
       outside ++ [{:despawn_units, spawned}, {:transition, {:finished, result}}]}
  end

  defp finish_out({e, out}, _result, _now), do: {e, out}

  # The rookie challenge ("Guide the rookie through the dungeon / adventure for extra rewards!",
  # 15 Script objectives 5177-5197 of the dungeons and adventures: optional, challenge category,
  # not initial). The client's tables say nothing about who a rookie is. Designed: a member who
  # has never finished this event successfully (`rookie` in the player map, from the event
  # history); the objective becomes active once the event has a rookie and a member who is not
  # one, and succeeds with the event. The bonus experience and renown of the client's text
  # 743521 are not paid.
  @rookie_text "Guide the rookie through the"

  @doc "Is the objective definition a rookie challenge (its text: \"Guide the rookie through the ...\")?"
  @spec rookie_objective?(map()) :: boolean()
  def rookie_objective?(%{text_id: id}) when is_integer(id) and id > 0 do
    key = {__MODULE__, :rookie_text, id}

    case :persistent_term.get(key, :none) do
      :none ->
        rookie? =
          case BezgelorData.get_text(id) do
            {:ok, text} when is_binary(text) -> String.starts_with?(text, @rookie_text)
            _ -> false
          end

        :persistent_term.put(key, rookie?)
        rookie?

      rookie? ->
        rookie?
    end
  end

  def rookie_objective?(_def), do: false

  defp guide_the_rookie({%__MODULE__{status: :active} = e, out}, now) do
    rookies = e.participants |> Map.values() |> Enum.map(&Map.get(&1, :rookie, false))

    if true in rookies and false in rookies do
      e.objectives
      |> Map.values()
      |> Enum.filter(&(&1.status == :inactive and rookie_objective?(&1.def)))
      |> Enum.reduce({e, out}, fn o, acc -> then_activate(acc, o.id, now) end)
    else
      {e, out}
    end
  end

  defp guide_the_rookie(acc, _now), do: acc

  defp bonus_succeeded({e, out}, id, now) do
    o = %{e.objectives[id] | status: :succeeded, finished_at: now, ratio: 1.0}
    e = %{e | objectives: Map.put(e.objectives, id, o)}

    {e,
     out ++
       [
         {:members,
          %World.ServerPublicEventObjectiveStatusUpdate{objective_id: id, status: status_view(o)}},
         {:transition, {:objective, id, :succeeded, o.count}}
       ]}
  end

  defp int_stats(stats), do: Map.new(stats, fn {k, v} -> {k, trunc(v)} end)

  # A member's stats as the client is told them. In an event whose medal comes from the group's points the medal points
  # are the group's total, not the member's own credit: the client's dungeon bar and end window hold them against
  # the medal thresholds.
  defp shown_stats(e, p), do: p.stats |> int_stats() |> with_group_points(e)

  defp with_group_points(stats, %{definition: %{medal: :points}} = e),
    do: Map.put(stats, :medal_points, medal_points(e))

  defp with_group_points(stats, _e), do: stats

  # The group's medal points for the client's dungeon bar (the addon DungeonMedals). It reads the member's own stat
  # (`GetStat`), which ServerPublicEventStatsUpdate (the scoreboard) does not fill. Empty for the other events.
  defp medal_points_packets(%{definition: %{medal: :points}} = e),
    do: [
      %World.ServerPublicEventPersonalStatUpdate{
        event_id: e.id,
        stat: :medal_points,
        value: medal_points(e)
      }
    ]

  defp medal_points_packets(_e), do: []

  defp team_stats(e) do
    e.participants
    |> Map.values()
    |> Enum.group_by(& &1.team)
    |> Enum.map(fn {team, ps} ->
      stats =
        Enum.reduce(ps, %{}, fn p, acc ->
          Map.merge(acc, int_stats(p.stats), fn _k, a, b -> a + b end)
        end)

      # (the group's points once, not once for each member)
      %{team: team, stats: with_group_points(stats, e)}
    end)
  end

  @doc "Team stats now (ServerPublicEventStatsUpdate, the scoreboard)."
  def summary_team_stats(e), do: team_stats(e)

  @doc "Every member's stats now (ServerPublicEventStatsUpdate, the scoreboard)."
  def summary_participants(e), do: participant_stats(e)

  defp participant_stats(e) do
    for {_guid, cid} <- e.members, p = e.participants[cid] do
      %{
        team: p.team,
        unit_id: p.unit_id,
        character_id: cid,
        class: p.class,
        path: p.path,
        stats: shown_stats(e, p)
      }
    end
  end

  @doc """
  End without a result or rewards (the zone stops, or nobody stayed): the members leave, with their abilities, and the
  units go.
  """
  def reset(%__MODULE__{} = e, now) do
    spawned = for {guid, %{spawned: true}} <- e.units, do: guid
    leaves = Enum.flat_map(e.members, fn {guid, _} -> elem(leave(e, guid, :left_area), 1) end)
    # (the units stay until the event leaves the zone, as in `finish/3`: their scripts hear the end)
    {%{e | status: :failure, finished_at: now, members: %{}, virtual_items: %{}},
     leaves ++ [{:despawn_units, spawned}, {:transition, {:finished, :reset}}]}
  end

  # -- votes ---------------------------------------------------------------------------

  @doc """
  Start a vote (NF `PublicEventVote`): `vote` = `BezgelorData.PublicEvents.vote/1`
  (duration, options); the default choice wins when nobody votes.
  """
  def start_vote(%__MODULE__{vote: nil} = e, vote, default_choice, now) do
    v = %{
      id: vote.id,
      options: vote.options,
      duration_ms: vote.duration_ms,
      started_at: now,
      default: default_choice,
      choices: %{}
    }

    e = %{e | vote: v}
    team = hd(e.template.teams)

    {e,
     [
       {:members,
        %World.ServerPublicEventDetailedVoteInitiate{
          event_id: e.id,
          vote_id: v.id,
          team: team,
          tallies: [],
          can_vote: true,
          elapsed_ms: 0
        }}
     ]}
  end

  def start_vote(e, _vote, _default, _now), do: {e, []}

  @doc "A member votes (ClientPublicEventVote): one ServerPublicEventVoteTally per vote; all voted ends it."
  def vote(%__MODULE__{vote: %{} = v} = e, guid, vote_id, choice, now) do
    cond do
      vote_id != v.id or not member?(e, guid) or choice not in v.options or
          Map.has_key?(v.choices, guid) ->
        {e, []}

      true ->
        v = %{v | choices: Map.put(v.choices, guid, choice)}
        e = %{e | vote: v}

        out = [
          {:members,
           %World.ServerPublicEventVoteTally{event_id: e.id, vote_id: v.id, choice: choice}}
        ]

        if map_size(v.choices) >= map_size(e.members) do
          {e, more} = end_vote(e, now)
          {e, out ++ more}
        else
          {e, out}
        end
    end
  end

  def vote(e, _guid, _vote_id, _choice, _now), do: {e, []}

  @doc "Expire the vote when its time is up."
  def vote_tick(%__MODULE__{vote: %{} = v} = e, now) do
    if now - v.started_at >= v.duration_ms, do: end_vote(e, now), else: {e, []}
  end

  def vote_tick(e, _now), do: {e, []}

  defp end_vote(%__MODULE__{vote: v} = e, _now) do
    tally = v.choices |> Map.values() |> Enum.frequencies()

    winner =
      case Enum.max_by(tally, fn {_c, n} -> n end, fn -> nil end) do
        nil -> v.default
        {choice, _} -> choice
      end

    {%{e | vote: nil},
     [
       {:members, %World.ServerPublicEventVoteEnd{event_id: e.id, vote_id: v.id, winner: winner}},
       {:vote_finished, v.id, winner}
     ]}
  end

  @doc "A vote in progress, for a member who joins late (DetailedVoteInitiate with the tallies)."
  def vote_packet(%__MODULE__{vote: nil}, _guid, _now), do: nil

  def vote_packet(%__MODULE__{vote: v} = e, guid, now) do
    tallies = v.choices |> Map.values() |> Enum.frequencies() |> Enum.sort()

    %World.ServerPublicEventDetailedVoteInitiate{
      event_id: e.id,
      vote_id: v.id,
      team: hd(e.template.teams),
      tallies: tallies,
      can_vote: not Map.has_key?(v.choices, guid),
      elapsed_ms: max(now - v.started_at, 0)
    }
  end

  # -- views ---------------------------------------------------------------------------

  @doc "ServerPublicEventStart for a member of `team`."
  def start_packet(%__MODULE__{} = e, team, now) do
    objectives =
      for o <- Map.values(e.objectives),
          o.def.team == team or o.def.other_team_text_id != 0 do
        objective_view(e, o, now)
      end
      |> Enum.sort_by(& &1.id)

    %World.ServerPublicEventStart{
      event_id: e.id,
      team: team,
      elapsed_ms: elapsed(e, now),
      busy: e.busy,
      objectives: objectives,
      locations: if(e.template.location > 0, do: [e.template.location], else: []),
      reward_type: e.reward_type,
      reward_thresholds: e.thresholds,
      world_socket_id: 0
    }
  end

  @doc "The client view of an objective (Struct_14007b490)."
  def objective_view(_e, o, now) do
    elapsed =
      case {o.activated_at, o.finished_at, now} do
        {nil, _, _} -> 0
        {a, f, _} when is_integer(f) -> max(f - a, 0)
        {a, nil, n} when is_integer(n) -> max(n - a, 0)
        {_a, nil, nil} -> 0
      end

    %{
      id: o.id,
      status: status_view(o),
      busy: o.busy,
      elapsed_ms: elapsed,
      notification_mode: o.mode,
      locations: if(o.def.location > 0, do: [o.def.location], else: []),
      map_regions: []
    }
  end

  # The client's objective status: a health bar shows Count / DynamicMax as
  # the unit's health; otherwise the count, the dynamic max and the ratio.
  defp status_view(%{health: {hp, max}} = o) when max > 0,
    do: %{status: o.status, count: hp, dynamic_max: max, ratio: hp / max}

  # A capture point objective carries its owning team as status data (type 2,
  # `PublicEventData`): 0 nobody, 6 Red, 7 Blue (Warplots.lua, MatchTracker.lua).
  defp status_view(%{def: %{type: type}} = o)
       when type in [:capture_point, :capture_point_defend],
       do: %{
         status: o.status,
         count: o.count,
         dynamic_max: o.dynamic_max,
         ratio: o.ratio,
         data_type: if(type == :capture_point, do: 2, else: 1),
         team: Map.get(o, :owner) || 0
       }

  # A checklist objective (types 4 and 18) carries a bitmask of the entries done: the
  # client's GetCount counts its set bits (WildStar64.exe 1.7.8.16042, objective vtable
  # +0x98 = 0x1405F76F0, for types 4 and 18 only). The engine counts the entries done, so
  # send that many low bits; a plain count of 3 would read as 2 entries, 4 as 1.
  # Where the units that counted had their own entries (`credit/6`), those entries' bits.
  defp status_view(%{def: %{type: type}} = o)
       when type in [:activate_target_group_checklist, :talk_to_checklist],
       do: %{status: o.status, count: entries_mask(o), dynamic_max: o.dynamic_max, ratio: o.ratio}

  # A VirtualItemDeposit objective carries the depot's virtual items and how many of each the event has
  # been given (client data type 3 VirtualItemDepot: `count u32` then `ItemId 14, Count u32` per entry),
  # which the client's PublicEventObjective:GetVirtualDepotItems draws (`hold` on the objective, below).
  defp status_view(%{def: %{type: :virtual_item_deposit} = d} = o) do
    deposited = Map.get(o, :deposited, %{})

    %{
      status: o.status,
      count: o.count,
      dynamic_max: o.dynamic_max,
      ratio: o.ratio,
      data_type: 3,
      # (the event's copy of each item, not the player's: nothing of the hold is sent here)
      virtual_items: for(item <- deposit_items(d), do: {item, Map.get(deposited, item, 0)})
    }
  end

  defp status_view(o), do: %{status: o.status, count: o.count, dynamic_max: o.dynamic_max, ratio: o.ratio}

  defp deposit_items(%{type: :virtual_item_deposit, object_id: depot}),
    do: Data.virtual_item_depot_items(depot)

  defp deposit_items(_d), do: []

  # `n` entries done as a bitmask (at most 32 bits: the status field is a u32).
  @doc false
  def checklist_mask(n) when n <= 0, do: 0
  def checklist_mask(n), do: (1 <<< min(n, 32)) - 1

  # The bits of the entries done: the units' own entries where they had them, low bits for the rest
  # (a script's advance, a unit with no entry), so the client counts the same number.
  defp entries_mask(o) do
    entries = Map.get(o, :entries, 0)
    missing = max(o.count - popcount(entries), 0)
    fill_low(entries, missing, 0)
  end

  defp fill_low(mask, 0, _bit), do: mask
  defp fill_low(mask, _left, 32), do: mask

  defp fill_low(mask, left, bit) do
    if (mask &&& 1 <<< bit) == 0,
      do: fill_low(mask ||| 1 <<< bit, left - 1, bit + 1),
      else: fill_low(mask, left, bit + 1)
  end

  defp popcount(0), do: 0
  defp popcount(n), do: (n &&& 1) + popcount(n >>> 1)

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))

  defp distance(_, _), do: :infinity

  @doc "A summary for the portal and tests."
  def summary(%__MODULE__{} = e, now) do
    %{
      id: e.id,
      status: e.status,
      phase: e.phase,
      run: run_view(e),
      elapsed_ms: elapsed(e, now),
      # (the medal by points: what the objectives done so far are worth, against the thresholds)
      thresholds: e.thresholds,
      medal_points: medal_points(e),
      members: map_size(e.members),
      participants: map_size(e.participants),
      units: map_size(e.units),
      objectives: Map.new(e.objectives, fn {id, o} -> {id, o.count} end),
      objective_states:
        e.objectives
        |> Map.values()
        |> Enum.sort_by(&{&1.def.display_order, &1.id})
        |> Enum.map(
          &%{
            id: &1.id,
            status: &1.status,
            count: &1.count,
            required: required(&1),
            owner: Map.get(&1, :owner),
            type: &1.def.type,
            category: &1.def.category,
            # a checklist objective's entries done, by their own bits (`credit/6`): 0 where none had one
            entries: Map.get(&1, :entries, 0)
          }
        ),
      contributions:
        Map.new(e.participants, fn {cid, p} ->
          {cid, trunc(Map.get(p.stats, :contributions, 0))}
        end),
      # (as given at the end: who had left by then was given none)
      medals:
        if(e.status == :success,
          do: Map.merge(Map.new(e.participants, fn {cid, _p} -> {cid, 0} end), e.medals),
          else: %{}
        ),
      bonus:
        e.objectives
        |> Map.values()
        |> Enum.filter(&(&1.def.category in [:optional, :challenge]))
        |> Map.new(&{&1.id, &1.status}),
      run_medal: run_medal(e),
      vote: e.vote && %{id: e.vote.id, votes: map_size(e.vote.choices)}
    }
  end

  # A run's medal as the summary shows it: its points, its thresholds and its tier (nil for an event with no run).
  defp run_medal(%__MODULE__{definition: d} = e) do
    if Map.get(d, :run) && Map.get(d, :threshold_shares) do
      %{points: medal_points(e), thresholds: e.thresholds, tier: medal_tier(e, 0)}
    end
  end

  # The run the event plays (`BezgelorWorld.PublicEvent.Run.draw/2`): its seed, the stations it drew
  # (each a list of steps) and the sequence they make. Nil for an event without a run.
  defp run_view(e) do
    case Map.get(e.definition, :seed) do
      seed when is_integer(seed) ->
        %{seed: seed, stations: Run.stations(e.definition), sequence: e.definition.sequence}

      _ ->
        nil
    end
  end
end
