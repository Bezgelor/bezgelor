defmodule BezgelorWorld.Zone.PlayerChallenges do
  @moduledoc """
  The challenges of the players in one zone instance (kept in its state as
  `player_challenges`: guid => `%{challenges: BezgelorWorld.Challenge, character_id,
  zones}`): loads a player's records at world entry and sends every unlocked
  challenge (the client must know them all), unlocks challenges as the player
  enters their areas, feeds kills, activations and casts, ticks timers and
  areas once a second, handles ClientChallengeChoice and share offers, and
  carries out what `BezgelorWorld.Challenge` returns (packets, records written
  off the zone process, rewards, achievements).

  A run of a housing plug's challenge belongs to the plot it began on (the entry's `plots`: challenge id => plot
  index). A residence can have two plugs of one kind, with the same challenges: on the other one's plot the player has
  left their run's area, nothing there counts for it, and its units do not know of the run (`running/4`).

  Logging is tagged `[Challenge]`; telemetry is `[:bezgelor, :challenge,
  :activated | :completed | :medal | :failed | :unlocked]`.
  """

  require Logger

  alias BezgelorCore.{Entity, EntityId, Fall}
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerChallengeShareTimeout, ServerQuestSpellShortcut}
  alias BezgelorWorld.{Challenge, CreatureProperties}
  alias BezgelorWorld.Challenge.QuestCredit
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Loot.DecorFinds
  alias BezgelorWorld.PublicEvent.Rewards
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Zone.{Creatures, HousingPlugs, ScriptHooks}

  @share_range 60.0
  # UnitProperty2 131 (XpMultiplier).
  @xp_multiplier 131

  defp players(state), do: Map.get(state, :player_challenges) || %{}

  # The zone looks again at which units it shows a player whose challenges began or ended, where it has any that show it.
  defp put_players(state, players) do
    if map_size(Map.get(state, :challenge_gates) || %{}) > 0 do
      for {guid, entry} <- players,
          running(entry) != running(players(state)[guid]),
          do: GenServer.cast(self(), {:challenges_changed, guid})
    end

    Map.put(state, :player_challenges, players)
  end

  defp running(%{challenges: %{active: active}}), do: Map.keys(active)
  defp running(_entry), do: []

  @doc "A player's challenge state (nil when not in this zone)."
  def get(state, guid), do: players(state)[guid]

  @doc """
  What prerequisite types 69, 74 and 125 read about a player: `:challenges_activated`,
  `:challenges_unlocked` and `:challenges_on_cooldown`, as ServerChallengeUpdate tells the client (an active
  challenge counts as unlocked). Empty for a player whose state isn't loaded.
  """
  @spec unit_view(map(), non_neg_integer()) :: %{
          challenges_activated: MapSet.t(),
          challenges_unlocked: MapSet.t(),
          challenges_on_cooldown: MapSet.t()
        }
  def unit_view(state, guid) do
    case get(state, guid) do
      %{challenges: s} ->
        Challenge.unit_view(s, now())

      _ ->
        %{challenges_activated: MapSet.new(), challenges_unlocked: MapSet.new(), challenges_on_cooldown: MapSet.new()}
    end
  end

  @doc "Does challenge `challenge_id` run for the player? False for nil."
  def active?(_state, _guid, nil), do: false
  def active?(state, guid, challenge_id), do: challenge_id in unit_view(state, guid).challenges_activated

  @doc """
  A quest door whose entry names challenge `challenge_id` (`BezgelorWorld.ObjectiveTeleports`) takes the player away:
  `door_landed/2` counts them as already inside its start place when they arrive, since they did not walk in. Walking
  out and in again starts it as ever. Nothing for a door that names none.
  """
  def by_door(state, _guid, nil), do: state

  def by_door(state, guid, challenge_id) do
    case get(state, guid) do
      nil -> state
      entry -> put_players(state, Map.put(players(state), guid, Map.put(entry, :door, challenge_id)))
    end
  end

  @doc """
  The player arrived where they were moved to (see `by_door/3`). The challenge stays in `inside` until the next check.
  A group member's open offer of it ends here: an accepted offer has no start-place check, and the door may land beside
  the finish. So does a run of it begun while the move waited (`BezgelorProtocol.Teleport.wait_ms/1`), as given up but
  no try of it (`Challenge.take_back/3`): the door carries nobody while it runs.
  """
  def door_landed(state, guid) do
    case get(state, guid) do
      %{door: id, challenges: s} = entry ->
        # (nil: no check has run yet, and the first one only records)
        s = if s.inside, do: %{s | inside: MapSet.put(s.inside, id)}, else: s
        {offer, shares} = Map.pop(s.shares, id)
        {s, given_up} = Challenge.take_back(%{s | shares: shares}, id, now())
        entry = %{Map.delete(entry, :door) | challenges: s}
        state = put_players(state, Map.put(players(state), guid, entry))
        state = apply_out(state, guid, given_up, nil)

        if offer,
          do: apply_item(state, guid, {:send, %ServerChallengeShareTimeout{challenge_id: id}}, nil),
          else: state

      _ ->
        state
    end
  end

  # -- players -------------------------------------------------------------------------------

  @doc "A player entered the zone: its records load and every unlocked challenge is sent."
  def entered(state, guid, effect) do
    with %{character: character} <- state.player_info[guid] do
      character_id = Map.get(character, :id)
      records = load_records(character_id)
      # (The login packet says what is on cooldown now: nothing more to tell of the older ones.)
      {s, _told} = records |> Challenge.load() |> Challenge.cooldowns_over(now())
      entry = %{challenges: s, character_id: character_id, zones: nil}
      state = put_players(state, Map.put(players(state), guid, entry))
      # A race ends when its racer leaves the zone, and no race runs yet in this one: its spell comes off.
      left = for spell <- Challenge.race_spells(), do: {:race_spell, spell, false}
      login = {:send, Challenge.login_packet(s, now())}
      state = apply_out(state, guid, [login | left], effect)

      case Map.get(character, :world_zone_id) do
        z when is_integer(z) and z > 0 -> zone_entered(state, guid, z, effect)
        _ -> state
      end
    else
      _ -> state
    end
  end

  defp load_records(character_id) when is_integer(character_id) do
    BezgelorDb.Challenges.load(character_id)
  rescue
    error ->
      Logger.warning(
        "[Challenge] Records of #{character_id} not loaded: #{Exception.message(error)}"
      )

      %{}
  end

  defp load_records(_), do: %{}

  @doc "A player left the zone (logout, teleport): its active challenges end quietly. Their medals are saved already."
  def removed(state, guid) do
    case players(state)[guid] do
      nil ->
        state

      %{challenges: s} = p ->
        if map_size(s.active) > 0,
          do:
            Logger.info(
              "[Challenge] Character #{p.character_id} left the zone: #{inspect(Map.keys(s.active))} ended",
              zone_id: state.zone_id
            )

        put_players(state, Map.delete(players(state), guid))
    end
  end

  @doc "ClientZoneChange: the player's zones (unlocks, area checks)."
  def zone_entered(state, guid, world_zone_id, effect) do
    update(state, guid, effect, fn p, now ->
      zones = zone_and_parents(world_zone_id)
      {s, out} = Challenge.zones_entered(p.challenges, zones, now)
      {%{p | challenges: s, zones: zones}, out}
    end)
  end

  # -- client -----------------------------------------------------------------------------------

  @doc """
  ClientChallengeChoice. A housing plug's challenge that begins this way has its plot's units told
  (`HousingPlugs.challenge_started/4`): their scripts bring its minigame. One that a map script plays
  (`Challenge.played_by_script?/1`) is told to the zone's map scripts, with the same signal.
  """
  def choice(state, guid, %{challenge_id: id} = msg, effect) do
    ran? = running(state, guid, id) != nil
    state = chosen(state, guid, msg, effect)

    cond do
      ran? or running(state, guid, id) == nil ->
        state

      Challenge.played_by_script?(id) ->
        ScriptHooks.signal_maps(state, :challenge_started, %{player: guid, challenge: id}, effect)

      true ->
        HousingPlugs.challenge_started(state, guid, id, effect)
    end
  end

  defp chosen(state, guid, %{challenge_id: id, choice: choice}, effect) do
    update(state, guid, effect, fn p, now ->
      ctx = ctx(state, guid, p)

      {s, out} =
        case choice do
          :activate ->
            Challenge.activate(p.challenges, id, now, ctx)

          :abandon ->
            Challenge.abandon(p.challenges, id, now)

          :accept_shared ->
            Challenge.accept_shared(p.challenges, id, now, ctx)

          :reject_shared ->
            Challenge.reject_shared(p.challenges, id)

          other ->
            {p.challenges, [{:log, :warning, "unknown choice #{inspect(other)} for #{id}"}]}
        end

      {%{p | challenges: s}, out}
    end)
  end

  # -- zone events --------------------------------------------------------------------------------

  @doc """
  The player ran a creature over with a vehicle (`Zone.RunOver`): `spell4_id` is the target of the challenge that counts it
  (Road Rage 263: 30768 "Mount Speeder"). The first one starts the challenge, and has it at 2 of 20 at once: two
  recordings show it, with the quest beside it at 1 of 25.
  """
  def ran_over(state, guid, spell4_id, effect) do
    if Map.has_key?(players(state), guid) do
      update(state, guid, effect, fn p, now ->
        ctx = ctx(state, guid, p)
        before = Map.keys(p.challenges.active)
        {s, out} = Challenge.event(p.challenges, {:run_over, spell4_id}, now, ctx, ctx.elsewhere)

        {s, out} =
          Enum.reduce(Map.keys(s.active) -- before, {s, out}, fn id, {s, out} ->
            {s, more} = Challenge.progress(s, id, 1, now)
            {s, out ++ more}
          end)

        {%{p | challenges: s}, out}
      end)
    else
      state
    end
  end

  @doc "A creature died: every credited player's challenges (kills; Combat auto-starts)."
  def killed(state, credited, %Entity{creature_id: cid} = creature, effect)
      when is_integer(cid) do
    # A kill also belongs to the FactionIdGroups (TargetGroup type 3) of the creature's faction and the
    # factions above it, as kill objectives and achievements read them: 32 Combat challenges target one
    # ("Firestorm Fighter" 449: group 3619 = faction 170 "Dominion NPC"), and none had ever counted a kill
    # (production reports 538 and 608: 151 records, 0 completions). Looked up only when a credited player
    # is here: creatures that kill each other (scripted fights) credit nobody.
    here =
      credited |> List.wrap() |> Enum.uniq() |> Enum.filter(&Map.has_key?(players(state), &1))

    case here do
      [] -> state
      guids -> credit_kill(state, guids, cid, kill_weight(cid, creature.level), effect)
    end
  end

  def killed(state, _credited, _creature, _effect), do: state

  @doc """
  The weight of a kill of `creature_id` at `level` for a Combat challenge: the creature's XpMultiplier
  (UnitProperty2 131: Fodder 0.2, Minion 0.3, Grunt 0.5, Challenger 1.0, Superior 1.75, Prime 3.2, from
  its Creature2Difficulty, Tier and ArcheType), or its own value in Creature2OverrideProperties: a
  Vishal-Dagh Alpha, a Superior with 0.4 of its own, weighed 0.4 in a retail recording of Bleeder of the
  Pack (docs/design/designed-values.md). `Challenge.weight_per_count/1` is the challenge's scale and
  `Challenge`, `step/4`, says what it counts. nil when the creature is unknown, has difficulty 0 (no
  Creature2Difficulty row) or an XpMultiplier of 0 (Creature2ArcheType 3, critters, and 27, or its own
  value).
  """
  @spec kill_weight(non_neg_integer(), pos_integer() | nil) :: float() | nil
  def kill_weight(creature_id, level) do
    # (Difficulty 0 has no Creature2Difficulty row: the property would fall back to its plain
    # default, so such a creature, mostly an object such as the Ancient Eldan Chest 258, has no weight.)
    with {:ok, %{difficulty_id: d}} when is_integer(d) and d > 0 <-
           BezgelorData.Store.get(:creatures, creature_id),
         weight when weight > 0 <- CreatureProperties.property(creature_id, level || 1, @xp_multiplier) do
      weight
    else
      _ -> nil
    end
  end

  @doc """
  The cluster contribution of a creature's rank (Creature2Difficulty.clusterContributionValueDifficulty: Fodder 0.2,
  Minion 0.3, Grunt 0.5, Challenger 0.8, Superior 1.25, Prime 1.8), nil without a rank. A recorded run of Get Off My
  Ship! 693 follows it and not the XpMultiplier (`Challenge`, `step/4`).
  """
  @spec cluster_weight(non_neg_integer()) :: float() | nil
  def cluster_weight(creature_id) do
    with {:ok, %{difficulty_id: d}} when is_integer(d) and d > 0 <-
           BezgelorData.Store.get(:creatures, creature_id),
         weight when weight > 0 <- BezgelorWorld.Loot.Profile.weight(d) do
      weight
    else
      _ -> nil
    end
  end

  defp credit_kill(state, guids, cid, weight, effect) do
    cluster = cluster_weight(cid)

    groups =
      Enum.uniq(
        Relations.target_groups(cid) ++
          Relations.faction_groups(cid) ++ Challenge.creature_groups(cid)
      )

    Enum.reduce(guids, state, fn guid, state ->
      update(state, guid, effect, fn p, now ->
        ctx =
          state |> ctx(guid, p) |> Map.merge(%{kill_weight: weight, cluster_weight: cluster})

        {s, out} = Challenge.event(p.challenges, {:kill, cid, groups}, now, ctx, ctx.elsewhere)
        {%{p | challenges: s}, out}
      end)
    end)
  end

  @doc """
  A player activated (used) a creature: ChecklistActivate, General, and Item/Collect challenge
  objects. The challenges in `except` are not advanced: the unit already counted for them for
  this player (`Zone.Instance`, one count per unit). With `:not_offered` among them the client does not offer
  the unit to the player, and it starts no challenge (`Challenge.starters/1`).
  """
  def activated(state, guid, creature_id, effect, except \\ [])

  def activated(state, guid, creature_id, effect, except) when is_integer(creature_id) do
    update(state, guid, effect, fn p, now ->
      ctx = state |> ctx(guid, p) |> Map.put(:offered?, :not_offered not in except)
      except = ctx.elsewhere ++ except
      {s, out} = Challenge.event(p.challenges, activation(creature_id), now, ctx, except)

      {%{p | challenges: s}, out}
    end)
  end

  def activated(state, _guid, _creature_id, _effect, _except), do: state

  @doc """
  A player used a unit that gives a challenge (`Challenge.given_by/1`): it unlocks and starts. The caller
  has checked that the unit is offered to the player (`Zone.Instance`).
  """
  def given(state, guid, challenge_id, effect) do
    update(state, guid, effect, fn p, now ->
      {s, out} = Challenge.given(p.challenges, challenge_id, now, ctx(state, guid, p))
      {%{p | challenges: s}, out}
    end)
  end

  @doc """
  A player touched a unit (caught a challenge NPC, `{:touch, player, unit}` from a script): a
  General challenge whose challenge NPCs include `creature_id` counts it, and starts on it
  (`Challenge.touch_creatures/1`).
  """
  def touched(state, guid, creature_id, effect) when is_integer(creature_id) do
    update(state, guid, effect, fn p, now ->
      ctx = ctx(state, guid, p)
      {s, out} = Challenge.event(p.challenges, {:touch, creature_id}, now, ctx, ctx.elsewhere)
      {%{p | challenges: s}, out}
    end)
  end

  def touched(state, _guid, _creature_id, _effect), do: state

  @doc "The ids of the player's running challenges that activating a unit of `creature_id` would advance."
  @spec crediting(map(), non_neg_integer(), non_neg_integer()) :: [non_neg_integer()]
  def crediting(state, guid, creature_id) do
    case players(state)[guid] do
      %{challenges: s} -> Challenge.crediting(s, activation(creature_id))
      _ -> []
    end
  end

  defp activation(creature_id), do: {:activate, creature_id, groups(creature_id)}

  defp groups(creature_id),
    do: Enum.uniq(Relations.target_groups(creature_id) ++ Challenge.creature_groups(creature_id))

  @doc """
  Is `spell4_id` the spell of one of the player's running Ability challenges? The challenge tracker's
  spell button casts it with ClientCastObjectiveAbility, and only while the challenge runs.
  """
  @spec ability_cast?(map(), non_neg_integer(), non_neg_integer()) :: boolean()
  def ability_cast?(state, guid, spell4_id) do
    case players(state)[guid] do
      %{challenges: s} -> Challenge.ability_cast?(s, spell4_id)
      _ -> false
    end
  end

  @doc """
  May the player's running challenge have `spell4_id` cast at unit `target_id`, 0 or nil for none
  (`Challenge.ability_aimed?/3`)?
  """
  @spec ability_aimed?(map(), non_neg_integer(), non_neg_integer(), non_neg_integer() | nil) ::
          boolean()
  def ability_aimed?(state, guid, spell4_id, target_id) do
    creature_id =
      state.zone_creatures |> Creatures.creature_ids(List.wrap(target_id)) |> List.first()

    case players(state)[guid] do
      %{challenges: s} -> Challenge.ability_aimed?(s, spell4_id, creature_id)
      _ -> false
    end
  end

  @doc """
  A player's spell executed (Ability, General) on the units `hit_guids`. Each of them is an event of its own for a
  running challenge that counts the units hit (`Challenge.counts_hits?/2`).
  """
  def cast(state, guid, spell4_id, hit_guids, effect) do
    if Map.has_key?(players(state), guid) and map_size(players(state)[guid].challenges.active) > 0 do
      update(state, guid, effect, fn p, now ->
        ctx = state |> ctx(guid, p) |> Map.put(:hit, Creatures.creature_ids(state.zone_creatures, hit_guids))

        hits =
          if Challenge.counts_hits?(p.challenges, spell4_id),
            do: for(id <- ctx.hit, do: {:spell_hit, spell4_id, id, groups(id)}),
            else: []

        {s, out} =
          Enum.reduce([{:cast, spell4_id} | hits], {p.challenges, []}, fn what, {s, out} ->
            {s, more} = Challenge.event(s, what, now, ctx, ctx.elsewhere)
            {s, out ++ more}
          end)

        {%{p | challenges: s}, out}
      end)
    else
      state
    end
  end

  @doc "A player lost health from falling."
  def fall_damaged(state, guid, effect) do
    update(state, guid, effect, fn p, now ->
      {s, out} = Challenge.fall_damaged(p.challenges, now)
      {%{p | challenges: s}, out}
    end)
  end

  @doc """
  Once a second: cooldowns that ran out are told (`Challenge.cooldowns_over/2`), challenges whose
  start place a player walked into start (`Challenge.arrived/3`),
  then timers, areas and share offers of players with something active.
  """
  def tick(state, effect) do
    clocks(state)

    state =
      Enum.reduce(players(state), state, fn {guid, _p}, state ->
        update(state, guid, effect, fn p, now ->
          ctx = ctx(state, guid, p)
          {s, unlocked} = Challenge.plots_entered(p.challenges, ctx.plug_areas, now)
          {s, ready} = Challenge.cooldowns_over(s, now)
          {s, out} = Challenge.arrived(s, now, ctx)
          {%{p | challenges: s}, unlocked ++ ready ++ out}
        end)
      end)

    Enum.reduce(players(state), state, fn
      {guid, %{challenges: %{active: a, shares: sh}}}, state
      when map_size(a) > 0 or map_size(sh) > 0 ->
        tick_player(state, guid, 0, effect)

      _, state ->
        state
    end)
  end

  # A run ends at its moment, not at the tick after it: the client's clock would go below zero meanwhile (it then reads
  # "1193:2:47"). A little before it: the end can take longer to the client
  # than the update its clock counts from.
  @clock_lead_ms 100
  defp clocks(state) do
    for {guid, %{challenges: s}} <- players(state), at <- Challenge.ends_within(s, now(), 2 * BezgelorWorld.Zone.PublicEvents.tick_ms()),
        do: Process.send_after(self(), {:challenge_clock, guid, at}, max(at - now() - @clock_lead_ms, 0))
  end

  @doc "`{:challenge_clock, guid, at}`: a tick for the run whose clock ends at `at`; none when it is over or has another clock."
  def clock(state, guid, at, effect) do
    with %{challenges: s} <- players(state)[guid], true <- at in Challenge.ends_within(s, at - 1, 1),
         do: tick_player(state, guid, at, effect),
         else: (_ -> state)
  end

  defp tick_player(state, guid, at, effect) do
    update(state, guid, effect, fn p, now ->
      fall = Fall.pending?(state.player_info[guid][:fall], System.monotonic_time(:millisecond))
      {s, out} = Challenge.tick(p.challenges, max(now, at), Map.put(ctx(state, guid, p), :fall_pending?, fall))
      {%{p | challenges: s}, out}
    end)
  end

  # -- scripts --------------------------------------------------------------------------------------

  @doc """
  (`:fail` after a medal: the medal stays and its cooldown begins, `Challenge.abandon/3`.)

  A script's `{:challenge, player, op, challenge_id}` (a housing plug's minigame,
  `BezgelorWorld.Scripts.Housing`): `:start` starts it as the client's Activate would, on its area's
  terms (unlocked there first: the player may act before the next tick unlocks it), with its cooldown
  and its completion limit; `:offer` does so too, but never in place of another running challenge of its type
  (`Challenge.offer/4`); `:give` unlocks and starts one the player does not know yet, as the use of a
  giver does (`Challenge.given/4`); `{:advance, n}` adds `n` to a running one; `:restart` begins its row again
  (`Challenge.restart/3`); `:fail` ends a running one as failed (Result Abandon, no cooldown). Nothing for a
  player without challenges here.
  """
  def scripted(state, guid, op, id, effect) do
    if Challenge.info(id) == nil do
      state
    else
      update(state, guid, effect, fn p, now ->
        ctx = ctx(state, guid, p)

        {s, out} =
          case op do
            :start ->
              {s, unlocked} = Challenge.plots_entered(p.challenges, ctx.plug_areas, now)
              # (One that stays locked until its unit is used is unlocked with the start.)
              {s, started} = Challenge.start_scripted(s, id, now, ctx)
              {s, unlocked ++ started}

            :offer ->
              Challenge.offer(p.challenges, id, now, Map.put(ctx, :auto, true))

            :give ->
              Challenge.given(p.challenges, id, now, ctx)

            {:advance, n} when is_integer(n) and n > 0 ->
              Challenge.progress(p.challenges, id, n, now)

            :restart ->
              Challenge.restart(p.challenges, id, now)

            :fail ->
              Challenge.abandon(p.challenges, id, now)

            other ->
              {p.challenges,
               [{:log, :warning, "unknown scripted op #{inspect(other)} for #{id}"}]}
          end

        {%{p | challenges: s}, out}
      end)
    end
  end

  @doc """
  A player's running challenge as a script sees it: `%{count, tier, ends_at}` (system ms), or nil. For a unit of
  housing plot `plot`, nil too when the run belongs to another plot.
  """
  @spec running(map(), non_neg_integer(), non_neg_integer(), non_neg_integer() | nil) ::
          map() | nil
  def running(state, guid, id, plot \\ nil) do
    with %{challenges: %{active: %{^id => run}}} <- players(state)[guid],
         true <- of_plot?(state, guid, id, plot) do
      %{count: run.count, tier: run.tier, ends_at: run.deadline}
    else
      _ -> nil
    end
  end

  @doc "May a unit of housing plot `plot` (nil: of none) act on the player's run of challenge `id`: not on another plot's."
  @spec of_plot?(map(), non_neg_integer(), non_neg_integer(), non_neg_integer() | nil) ::
          boolean()
  def of_plot?(_state, _guid, _id, nil), do: true

  def of_plot?(state, guid, id, plot) do
    case players(state)[guid] do
      %{plots: %{^id => began}} when is_integer(began) -> began == plot
      _ -> true
    end
  end

  @doc "The ids of the challenges the player runs."
  @spec running_ids(map(), non_neg_integer()) :: [non_neg_integer()]
  def running_ids(state, guid) do
    case players(state)[guid] do
      %{challenges: %{active: active}} -> Map.keys(active)
      _ -> []
    end
  end

  @doc "The players who run one of the challenges `ids`, as `player_info` has them (guid => info)."
  @spec runners(map(), [non_neg_integer()]) :: map()
  def runners(state, ids) do
    for {guid, %{challenges: %{active: active}}} when map_size(active) > 0 <- players(state),
        Enum.any?(ids, &Map.has_key?(active, &1)),
        %{} = info <- [state.player_info[guid]],
        into: %{},
        do: {guid, info}
  end

  # -- GM and portal --------------------------------------------------------------------------------

  @doc """
  A GM or portal operation on a player's challenge: `:unlock`, `:activate`
  (no area or cooldown checks), `:advance` (by `n`), `:abandon`,
  `:clear_cooldown`. `{state, :ok | {:error, reason}}`.
  """
  def gm(state, guid, op, id, n \\ 1, effect) do
    case players(state)[guid] do
      nil ->
        {state, {:error, :not_in_zone}}

      _ ->
        if Challenge.info(id) == nil do
          {state, {:error, :unknown_challenge}}
        else
          state =
            update(state, guid, effect, fn p, now ->
              {s, out} =
                case op do
                  :unlock -> Challenge.unlock(p.challenges, id, now)
                  :activate -> Challenge.activate(p.challenges, id, now, %{force: true})
                  # (never back: a medal below the count again would be paid again)
                  :advance -> Challenge.progress(p.challenges, id, max(n, 0), now)
                  :abandon -> Challenge.abandon(p.challenges, id, now)
                  :clear_cooldown -> Challenge.clear_cooldown(p.challenges, id, now)
                end

              {%{p | challenges: s}, out}
            end)

          {state, :ok}
        end
    end
  end

  @doc "Every player's challenges in this zone, for the portal."
  def list(state) do
    now = now()

    for {guid, p} <- players(state) do
      Map.merge(Challenge.summary(p.challenges, now), %{guid: guid, character_id: p.character_id})
    end
  end

  # -- out -------------------------------------------------------------------------------------------

  defp update(state, guid, effect, fun) do
    case players(state)[guid] do
      nil ->
        state

      p ->
        {p, out} = fun.(p, now())
        {p, out} = sync_ability_shortcuts(p, out)
        {p, out} = sync_race_spells(p, out)
        state = put_players(state, Map.put(players(state), guid, settle(state, guid, p)))
        apply_out(state, guid, out, effect)
    end
  end

  # An Ability challenge gives the player the spell it counts while it runs, and takes it back when
  # it ends (completed, failed or abandoned): ServerQuestSpellShortcut, reason 4, source the
  # challenge id, which is what the challenge tracker's button looks up (`Challenge.ability_shortcuts/1`).
  # Never reason 0: that is a path mission's, and the client then fires PlayerPathMissionUpdate
  # with no mission, on which four add-ons raise Lua errors. The removals go before the change's
  # own packets, as a quest's do (#1954).
  defp sync_ability_shortcuts(p, out) do
    shown = Map.get(p, :shortcuts) || MapSet.new()
    wanted = Challenge.ability_shortcuts(p.challenges)

    if MapSet.equal?(shown, wanted) do
      {p, out}
    else
      removals =
        shown |> MapSet.difference(wanted) |> Enum.sort() |> Enum.map(&shortcut(&1, false))

      additions =
        wanted |> MapSet.difference(shown) |> Enum.sort() |> Enum.map(&shortcut(&1, true))

      {Map.put(p, :shortcuts, wanted), removals ++ out ++ additions}
    end
  end

  # A race's own spell goes on the racer when the race starts and comes off when it ends, however it ends
  # (`Challenge.race_spells/1`).
  defp sync_race_spells(p, out) do
    worn = Map.get(p, :race_spells) || MapSet.new()
    wanted = Challenge.race_spells(p.challenges)

    if MapSet.equal?(worn, wanted) do
      {p, out}
    else
      off = for spell <- MapSet.difference(worn, wanted), do: {:race_spell, spell, false}
      on = for spell <- MapSet.difference(wanted, worn), do: {:race_spell, spell, true}
      {Map.put(p, :race_spells, wanted), out ++ off ++ on}
    end
  end

  defp shortcut({spell4_id, challenge_id}, add) do
    {:send,
     %ServerQuestSpellShortcut{
       spell4_id: spell4_id,
       reason: ServerQuestSpellShortcut.reason_challenge(),
       source_id: challenge_id,
       add: add
     }}
  end

  defp apply_out(state, guid, out, effect),
    do: Enum.reduce(out, state, &apply_item(&2, guid, &1, effect))

  defp apply_item(state, guid, {:send, %module{} = packet}, _effect) do
    with %{connection: conn} <- state.player_info[guid] do
      {:ok, writer} = module.write(packet, PacketWriter.new())
      Connection.send_packet(conn, module.opcode(), PacketWriter.to_binary(writer))
    end

    state
  end

  defp apply_item(state, guid, {:save, id, attrs}, _effect) do
    p = players(state)[guid]
    character_id = p && p.character_id

    if is_integer(character_id) do
      # A run saves its record with each medal and at its end: in that order.
      before = Map.get(p, :saving)

      {:ok, saving} = Task.start(fn ->
        await_save(before)

        try do
          case BezgelorDb.Challenges.upsert(character_id, id, attrs) do
            {:ok, _} ->
              :ok

            error ->
              Logger.warning(
                "[Challenge] Record #{character_id}/#{id} not saved: #{inspect(error, limit: 5)}"
              )
          end
        rescue
          error ->
            Logger.warning(
              "[Challenge] Record #{character_id}/#{id} not saved: #{Exception.message(error)}"
            )
        catch
          kind, reason ->
            Logger.warning(
              "[Challenge] Record #{character_id}/#{id} not saved: #{inspect({kind, reason}, limit: 5)}"
            )
        end
      end)

      put_players(state, Map.put(players(state), guid, Map.put(p, :saving, saving)))
    else
      state
    end
  end

  # A medal of a run, paid when it is reached (`Challenge`): its own amounts. What a run does once comes with its first
  # medal, and what asks for a higher one with that.
  defp apply_item(state, guid, {:reward, id, tier, first_gold?}, effect) do
    p = players(state)[guid]
    level = (state.entities[guid] && state.entities[guid].level) || 1
    character = state.player_info |> Map.get(guid, %{}) |> Map.get(:character, %{})
    class = Map.get(character, :class)
    info = Challenge.info(id)
    first? = info.time_tiered or tier == 1

    # The medals this one pays for: a time-tiered challenge has one medal, for all up to it.
    medals = if first?, do: 1..tier, else: tier..tier

    gear =
      Enum.flat_map(medals, fn medal ->
        Rewards.loot(
          :challenge,
          medal,
          level,
          BezgelorWorld.Loot.Roller.looter(character),
          BezgelorWorld.Loot.Seed.rand({:challenge_reward, id, class}),
          BezgelorWorld.Loot.Place.of_reward(Map.get(state, :zone_id), get_in(state, [:zone_data, :instance]))
        )
      end)

    # What the challenge gave in retail: housing decor or a dye collection (Loot.DecorFinds).
    decor =
      DecorFinds.challenge_medal(
        id,
        tier,
        first?,
        BezgelorWorld.Loot.Seed.rand({:challenge_decor, id, class})
      )

    actions = Rewards.for_medal(info, tier, level) ++ gear ++ decor

    # One `challenge.completed` a run, with its first medal; the later ones are `challenge.medal`.
    if p,
      do:
        Bezgelor.Events.emit(if(first?, do: :challenge_completed, else: :challenge_medal), %{
          character_id: p.character_id,
          challenge_id: id,
          tiers: tier,
          first_gold: first_gold?,
          world_id: state.zone_id
        })

    state = effect.(state, {:reward, guid, actions})

    # Points on the reward track the challenge names (Zone.Rewards: off the zone process), told
    # after the money and the experience.
    if p,
      do:
        BezgelorWorld.Rewards.Tracks.challenge_completed(
          p.character_id,
          Map.get(info, :reward_track),
          id,
          Enum.count(medals)
        )

    # The quest steps that ask for it ("Complete the Resonance Runner challenge").
    Enum.reduce(QuestCredit.medal_objectives(id, tier, first?), state, fn objective_id, state ->
      effect.(state, {:quest_advance, guid, objective_id, 1})
    end)
  end

  defp apply_item(state, guid, {:race_spell, spell4_id, true}, effect),
    do:
      effect.(
        state,
        {:player_cast, guid, %{spell4_id: spell4_id, target_id: guid, user_initiated: false}}
      )

  defp apply_item(state, guid, {:race_spell, spell4_id, false}, effect),
    do: effect.(state, {:remove_aura, guid, spell4_id})

  defp apply_item(state, guid, {:share, id}, effect), do: share(state, guid, id, effect)

  defp apply_item(state, guid, {:log, level, message}, _effect) do
    character_id = players(state)[guid] && players(state)[guid].character_id

    Logger.log(level, "[Challenge] Character #{character_id} #{message}",
      zone_id: state.zone_id,
      character_id: character_id
    )

    event =
      cond do
        String.starts_with?(message, "activated") -> :activated
        String.starts_with?(message, "failed") -> :failed
        String.starts_with?(message, "unlocked") -> :unlocked
        true -> nil
      end

    if event,
      do:
        :telemetry.execute([:bezgelor, :challenge, event], %{count: 1}, %{zone_id: state.zone_id})

    state
  end

  # Until the save before it is done; not for ever, should the database hang.
  @save_wait_ms 15_000
  defp await_save(nil), do: :ok

  defp await_save(pid) do
    ref = Process.monitor(pid)

    receive do
      {:DOWN, ^ref, :process, ^pid, _reason} -> :ok
    after
      @save_wait_ms -> Process.demonitor(ref, [:flush])
    end
  end

  # Group members in this zone near the sharer who have nothing of the type active get the offer.
  defp share(state, guid, id, effect) do
    with %{character_id: cid} when is_integer(cid) <- players(state)[guid],
         %Entity{position: pos} <- state.entities[guid],
         %{type: type} <- Challenge.info(id) do
      for member <- Groups.members(cid),
          member != cid,
          mguid = EntityId.player(member),
          %{challenges: s} <- [players(state)[mguid]],
          Challenge.active_of_type(s, type) == nil,
          %Entity{position: mp} <- [state.entities[mguid]],
          distance(pos, mp) <= @share_range,
          reduce: state do
        state ->
          update(state, mguid, effect, fn p, now ->
            {s, out} = Challenge.offered(p.challenges, id, guid, now)
            {%{p | challenges: s}, out}
          end)
      end
    else
      _ -> state
    end
  rescue
    _ -> state
  end

  # -- helpers ----------------------------------------------------------------------------------------

  # A housing plug's challenge that runs now and did not before: its plot is the one the player is on (nil for a run
  # begun off its plots, by a GM: any plot's).
  defp settle(_state, _guid, %{challenges: %{active: active}} = p) when map_size(active) == 0,
    do: Map.delete(p, :plots)

  defp settle(state, guid, %{challenges: %{active: active}} = p) do
    known = Map.take(Map.get(p, :plots, %{}), Map.keys(active))

    plots =
      for {id, _run} <- active,
          not is_map_key(known, id),
          %{plug: plug} when is_integer(plug) <- [Challenge.info(id)],
          into: known,
          do: {id, List.first(HousingPlugs.plots_at(state, position(state, guid), id))}

    Map.put(p, :plots, plots)
  end

  # The running challenges of another plot than the one the player is on, whose plug has them too.
  defp elsewhere(state, p, position) do
    for {id, began} when is_integer(began) <- Map.get(p, :plots, %{}),
        [_ | _] = here <- [HousingPlugs.plots_at(state, position, id)],
        began not in here,
        do: id
  end

  defp position(state, guid), do: state.entities[guid] && state.entities[guid].position

  defp ctx(state, guid, p) do
    position = position(state, guid)
    elsewhere = elsewhere(state, p, position)

    %{
      position: position,
      zones: p.zones,
      world_id: state.zone_id,
      # (Some challenges are started by a unit that only one faction is offered: `Challenge.starters/2`.)
      faction: faction(state.player_info[guid]),
      # The Spell4 ids the player is under: some challenges forbid one (`Challenge`, `@barred_by`).
      spells:
        for(
          {_id, %{spell4_id: spell}} <- (state.player_info[guid] || %{})[:auras] || %{},
          do: spell
        ),
      # The housing plug challenges whose plot the player stands on (their area), without the runs of another plot.
      plug_areas:
        MapSet.difference(HousingPlugs.challenges_at(state, position), MapSet.new(elsewhere)),
      elsewhere: elsewhere
    }
  end

  defp faction(%{character: %{faction_id: faction}}), do: faction
  defp faction(_info), do: nil

  defp zone_and_parents(zone_id, depth \\ 0)
  defp zone_and_parents(0, _), do: []
  defp zone_and_parents(_zone_id, 16), do: []

  defp zone_and_parents(zone_id, depth) do
    case BezgelorData.Store.get(:zones, zone_id) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
        [zone_id | zone_and_parents(parent, depth + 1)]

      _ ->
        [zone_id]
    end
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))

  defp distance(_, _), do: :infinity

  defp now, do: System.system_time(:millisecond)
end
