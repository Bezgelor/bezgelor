defmodule BezgelorWorld.Zone.DuelHooks do
  @moduledoc """
  Runs `BezgelorWorld.Zone.Duels` inside the zone instance: builds the
  players' views from the zone's state, applies the effects (packets, timers,
  the duel flag, the spell pipeline's opponent marks, releasing lasting
  effects), and logs (`[Duel]`), emits telemetry (`[:bezgelor, :duel, ...]`)
  and records finished duels (`BezgelorWorld.Duel.Store`).

  The zone calls one function per event: `request/3` (client messages),
  `timer/3`, `moved/3`, `left/3` (logout, teleport, re-entry), `died/2`,
  `mounted/2`, `zone_entered/3`, `introduce/2` (a newcomer sees the flags) and,
  from its damage path, `health_after_hit/4` (the 1 HP rule). Duels live in
  `state.duels`.
  """

  import Bitwise, only: [&&&: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{Connection, PacketWriter}

  alias BezgelorProtocol.Packets.World.{
    ServerDuelFailure,
    ServerEntityCreate,
    ServerEntityDestroy
  }

  alias BezgelorWorld.Duel.Store
  alias BezgelorWorld.Zone.Duels

  require Logger

  # CharacterFlag.IgnoreDuelRequests (NexusForever).
  @flag_ignore_duels 0x0008
  # WorldZone.pvpRules: Sanctuary (GameLib.CodeEnumZonePvpRules).
  @pvp_rules_sanctuary 3
  # Who sees "X has challenged / defeated Y" (the local chat range).
  @onlooker_range 155.0
  # Creature2 CreationTypeEnum 10: a Simple entity.
  @entity_type_simple 10

  @doc "The zone's duels."
  @spec duels(map()) :: Duels.t()
  def duels(state), do: Map.get(state, :duels) || Duels.new()

  @doc "CharacterFlag bit for ignoring duel requests."
  def ignore_flag, do: @flag_ignore_duels

  # -- events -------------------------------------------------------------------

  @doc """
  A duel message from `guid`'s client: `:initiate` (its current target),
  `:accept`, `:decline`, `:forfeit` or `{:ignore, boolean}` (the setting, kept
  on the character the zone holds).
  """
  @spec request(map(), non_neg_integer(), term()) :: map()
  def request(state, guid, :initiate) do
    with %{} = info <- state.player_info[guid] do
      target_guid = info[:target]
      challenger = view(state, guid)

      target =
        if target_guid && Map.has_key?(state.player_info, target_guid),
          do: view(state, target_guid)

      case Duels.initiate(duels(state), challenger, target, now()) do
        {:ok, ds, effects} ->
          apply_effects(state, ds, effects)

        {:error, reason} ->
          code = Map.fetch!(Duels.failures(), reason)

          Logger.warning(
            "[Duel] #{challenger.name} can't challenge #{inspect(target && target.name)}: #{reason}",
            character_id: challenger.character_id,
            zone_id: state.zone_id
          )

          :telemetry.execute([:bezgelor, :duel, :refused], %{count: 1}, %{
            reason: reason,
            zone_id: state.zone_id
          })

          send_packet(state, guid, %ServerDuelFailure{reason: code})
          state
      end
    else
      _ -> state
    end
  end

  def request(state, guid, :accept) do
    ds = duels(state)

    positions =
      case Duels.duel_of(ds, guid) do
        %{challenger: c, opponent: o} -> %{c => position(state, c), o => position(state, o)}
        nil -> %{}
      end

    run(state, Duels.accept(ds, guid, positions, now()), guid, :accept)
  end

  def request(state, guid, :decline),
    do: run(state, Duels.decline(duels(state), guid, now()), guid, :decline)

  def request(state, guid, :forfeit),
    do: run(state, Duels.forfeit(duels(state), guid, now()), guid, :forfeit)

  def request(state, guid, {:ignore, ignore?}) do
    case state.player_info[guid] do
      %{character: character} = info ->
        flags = Map.get(character, :flags) || 0

        flags =
          if ignore?,
            do: Bitwise.bor(flags, @flag_ignore_duels),
            else: Bitwise.band(flags, Bitwise.bnot(@flag_ignore_duels))

        put_in(state.player_info[guid], %{info | character: Map.put(character, :flags, flags)})

      nil ->
        state
    end
  end

  def request(state, _guid, _other), do: state

  @doc "A duel timer fired (`{:duel_timer, id, kind}`)."
  def timer(state, id, kind),
    do: run(state, Duels.timer(duels(state), id, kind, now()), nil, :timer)

  @doc "`guid` moved: the duel area check."
  def moved(state, guid, position) do
    ds = duels(state)

    if Duels.duel_of(ds, guid),
      do: run(state, Duels.moved(ds, guid, position, now()), guid, :moved),
      else: state
  end

  @doc "`guid` is leaving the zone (logout, teleport, re-entry): its duel ends."
  def left(state, guid, cause) do
    ds = duels(state)

    state =
      if Duels.duel_of(ds, guid),
        do: run(state, Duels.left(ds, guid, cause, now()), guid, cause),
        else: state

    Map.put(state, :duels, %{duels(state) | zones: Map.delete(duels(state).zones, guid)})
  end

  @doc "`guid` died (not by its opponent's hand: that ends at 1 HP): it forfeits."
  def died(state, guid), do: left_in_place(state, guid, :death)

  @doc "`guid` summoned a mount: a duellist forfeits (see the research doc)."
  def mounted(state, guid), do: left_in_place(state, guid, :mount)

  @doc "Is `guid` in a duel that is counting down or on?"
  def fighting?(state, guid), do: match?(%{phase: phase} when phase in [:countdown, :active], Duels.duel_of(duels(state), guid))

  @doc "`guid` entered world zone `zone_id`: a sanctuary ends its duel or declines its challenge."
  def zone_entered(state, guid, zone_id) do
    state = Map.put(state, :duels, Duels.put_world_zone(duels(state), guid, zone_id))
    if sanctuary?(zone_id), do: left_in_place(state, guid, :sanctuary), else: state
  end

  defp left_in_place(state, guid, cause) do
    ds = duels(state)

    if Duels.duel_of(ds, guid),
      do: run(state, Duels.left(ds, guid, cause, now()), guid, cause),
      else: state
  end

  @doc "Send a newcomer the duel flags standing in the zone."
  def introduce(state, connection) do
    for %{flag: flag, center: center, faction: faction} <- Duels.list(duels(state)),
        flag != nil do
      {opcode, data} = flag_create(flag, center, flag_creature(faction))
      Connection.send_packet(connection, opcode, data)
    end

    :ok
  end

  @doc """
  The 1 HP rule, from the zone's player damage path: `victim` is about to be
  left at `health` by `attacker`. Returns:

  - `{:ok, health}`: apply it;
  - `{:defeated, 1}`: the duel opponent's blow would have killed: leave 1 HP
    and call `defeated/3` after sending it;
  - `:drop`: a player hitting a player outside an active duel between them
    (a hit computed before the duel ended): no damage.
  """
  @spec health_after_hit(map(), non_neg_integer(), non_neg_integer() | nil, integer()) ::
          {:ok, integer()} | {:defeated, 1} | :drop
  def health_after_hit(state, victim, attacker, health) do
    ds = duels(state)

    cond do
      attacker == nil or attacker == victim -> {:ok, health}
      not EntityId.player?(attacker) -> {:ok, health}
      # Members of opposite teams of a running battleground (Zone.PvpHooks).
      BezgelorWorld.Zone.PvpHooks.hit_allowed?(state, victim, attacker) -> {:ok, health}
      Duels.opponent(ds, victim) != attacker -> :drop
      health <= 0 and Duels.lethal_duel_blow?(ds, victim, attacker) -> {:defeated, 1}
      true -> {:ok, health}
    end
  end

  @doc "`winner` brought `loser` to 1 HP."
  def defeated(state, loser, winner),
    do: run(state, Duels.defeated(duels(state), loser, winner, now()), loser, :defeated)

  @doc "Players in an active duel (in combat for regeneration and the client)."
  def in_combat(state), do: Duels.active_duelists(duels(state))

  # -- admin --------------------------------------------------------------------

  @doc "The zone's duels for the portal."
  def list(state) do
    for d <- Duels.list(duels(state)) do
      %{
        id: d.id,
        zone_id: state.zone_id,
        instance_id: state.instance_id,
        phase: d.phase,
        challenger: Map.get(d.names, d.challenger),
        opponent: Map.get(d.names, d.opponent),
        challenger_id: Map.get(d.character_ids, d.challenger),
        opponent_id: Map.get(d.character_ids, d.opponent),
        seconds: div(now() - (d.started_at || d.accepted_at || d.requested_at), 1000)
      }
    end
  end

  @doc "A GM ends duel `id` (cancelled, no winner). `{:ok | :error, state}`."
  def gm_end(state, id) do
    case Duels.cancel(duels(state), id, :gm, now()) do
      :ignore -> {:error, state}
      {ds, effects} -> {:ok, apply_effects(state, ds, effects)}
    end
  end

  # -- applying effects ---------------------------------------------------------------

  defp run(state, :ignore, guid, what) do
    if what in [:accept, :decline, :forfeit],
      do:
        Logger.debug("[Duel] #{what} from #{inspect(guid)} with no duel to act on",
          zone_id: state.zone_id
        )

    state
  end

  defp run(state, {ds, effects}, _guid, _what), do: apply_effects(state, ds, effects)

  defp apply_effects(state, ds, effects) do
    Enum.reduce(effects, Map.put(state, :duels, ds), &effect(&2, &1))
  end

  defp effect(state, {:send, guid, packet}) do
    send_packet(state, guid, packet)
    state
  end

  # Encoded once for all onlookers.
  defp effect(state, {:onlookers, {a, b}, %module{} = packet}) do
    around = Enum.flat_map([a, b], &List.wrap(position(state, &1)))

    receivers =
      for {guid, %{connection: c}} <- state.player_info,
          guid != a and guid != b,
          %Entity{position: p} <- [state.entities[guid]],
          Enum.any?(around, &(Duels.distance(&1, p) <= @onlooker_range)),
          do: c

    if receivers != [] do
      data = encode(packet)
      Enum.each(receivers, &Connection.send_packet(&1, module.opcode(), data))
    end

    state
  end

  defp effect(state, {:timer, id, kind, ms}) do
    ref = Process.send_after(self(), {:duel_timer, id, kind}, ms)
    Map.put(state, :duels, Duels.put_timer(duels(state), id, kind, ref))
  end

  defp effect(state, {:cancel_timer, ref}) do
    Process.cancel_timer(ref)
    state
  end

  # The zone's own dismount (a cast to itself, handled right after this message).
  defp effect(state, {:dismount, guid}) do
    if state.player_info[guid] && state.player_info[guid][:mount],
      do: GenServer.cast(self(), {:take_off_ride, guid})

    state
  end

  defp effect(state, {:opponent, guid, other}) do
    case state.player_info[guid] do
      nil -> state
      info -> put_in(state.player_info[guid], Map.put(info, :duel_opponent, other))
    end
  end

  # Lasting effects the opponent and its pets left, also a pet that is gone: expire them now (no further ticks); the
  # zone tick removes them and tells everyone (CC and buff removed, properties).
  defp effect(state, {:release, guid, from}) do
    case state.player_info[guid] do
      %{auras: auras} = info when map_size(auras) > 0 ->
        now = now()

        auras =
          Map.new(auras, fn {id, a} ->
            # (damage over time keeps its caster's unit instead of `caster_owner`)
            if from in [
                 a[:caster_guid],
                 a[:caster_owner],
                 get_in(a, [:periodic, :caster, :owner_guid])
               ],
               do: {id, a |> Map.delete(:periodic) |> Map.put(:expires_at, now)},
               else: {id, a}
          end)

        put_in(state.player_info[guid], %{info | auras: auras})

      _ ->
        state
    end
  end

  defp effect(state, {:flag, :spawn, id, center, creature_id}) do
    guid = BezgelorWorld.WorldManager.generate_guid(:object)
    {opcode, data} = flag_create(guid, center, creature_id)

    Enum.each(state.player_info, fn {_g, %{connection: c}} ->
      Connection.send_packet(c, opcode, data)
    end)

    Map.put(state, :duels, Duels.put_flag(duels(state), id, guid))
  end

  defp effect(state, {:flag, :destroy, guid}) do
    data = encode(%ServerEntityDestroy{guid: guid})

    Enum.each(state.player_info, fn {_g, %{connection: c}} ->
      Connection.send_packet(c, :server_entity_destroy, data)
    end)

    state
  end

  defp effect(state, {:check_position, guid}) do
    case position(state, guid) do
      nil -> state
      p -> moved(state, guid, p)
    end
  end

  defp effect(state, {:event, name, summary}) do
    event(state, name, summary)
    state
  end

  # -- logging, telemetry, history -------------------------------------------------------

  defp event(state, :requested, s) do
    log(:info, "#{s.challenger_name} challenged #{s.opponent_name}", s, state)
    telemetry(:requested, %{count: 1}, s, state)
  end

  defp event(state, :accepted, s) do
    log(
      :info,
      "#{s.opponent_name} accepted #{s.challenger_name}'s challenge; countdown",
      s,
      state
    )

    telemetry(:accepted, %{count: 1}, s, state)
  end

  defp event(state, :started, s) do
    log(:info, "#{s.challenger_name} vs #{s.opponent_name}: fight", s, state)

    Bezgelor.Events.emit(:duel_started, %{
      character_id: s.challenger_id,
      participant_character_ids: [s.opponent_id],
      duel_id: s.id,
      world_id: state.zone_id,
      instance_id: state.instance_id
    })
  end

  defp event(state, :left_area, s) do
    log(:info, "#{name(s, s.guid)} left the duel area", s, state)
    telemetry(:left_area, %{count: 1}, s, state)
  end

  defp event(state, :finished, s) do
    text =
      case s.reason do
        :cancelled -> "#{s.challenger_name} vs #{s.opponent_name} cancelled (#{s.cause})"
        :declined -> "#{name(s, s.loser)} declined #{name(s, s.winner)}'s challenge (#{s.cause})"
        reason -> "#{name(s, s.winner)} beat #{name(s, s.loser)} (#{reason}, #{s.cause})"
      end

    log(:info, text, s, state)
    duel_finished(state, s)

    # A quest's form waits for the end of a duel. By a message: one of the two may be just leaving.
    for guid <- [s.challenger, s.opponent], do: send(self(), {:step_forms, guid})

    # Duels that got as far as the countdown go in the history.
    if s.phase in [:countdown, :active], do: record(state, s)
  end

  # duel.finished on the event stream: the winner is the actor (none when cancelled).
  defp duel_finished(state, s) do
    ids = %{s.challenger => s.challenger_id, s.opponent => s.opponent_id}
    winner = s.winner && Map.get(ids, s.winner)
    loser = s.loser && Map.get(ids, s.loser)

    Bezgelor.Events.emit(:duel_finished, %{
      character_id: winner,
      participant_character_ids: [s.challenger_id, s.opponent_id],
      loser_character_id: loser,
      duel_id: s.id,
      reason: s.reason,
      cause: s.cause,
      phase: s.phase,
      duration_ms: s.duration_ms,
      world_id: state.zone_id,
      instance_id: state.instance_id
    })
  end

  defp record(state, s) do
    char = fn guid ->
      if guid, do: Map.get(%{s.challenger => s.challenger_id, s.opponent => s.opponent_id}, guid)
    end

    ended_at = DateTime.utc_now()
    started_ms = s.started_at || s.accepted_at || s.now

    Store.impl().record(%{
      challenger_id: s.challenger_id,
      opponent_id: s.opponent_id,
      challenger_name: s.challenger_name,
      opponent_name: s.opponent_name,
      winner_id: char.(s.winner),
      loser_id: char.(s.loser),
      reason: Atom.to_string(s.reason),
      cause: Atom.to_string(s.cause),
      world_id: state.zone_id,
      started_at: DateTime.add(ended_at, started_ms - s.now, :millisecond),
      ended_at: ended_at,
      duration_ms: s.duration_ms
    })
  rescue
    error -> Logger.warning("[Duel] recording duel #{s.id} failed: #{Exception.message(error)}")
  end

  defp name(s, guid), do: if(guid == s.challenger, do: s.challenger_name, else: s.opponent_name)

  defp log(level, text, s, state) do
    Logger.log(level, "[Duel] " <> text,
      duel_id: s.id,
      character_id: s.challenger_id,
      zone_id: state.zone_id
    )
  end

  defp telemetry(name, measurements, s, state) do
    :telemetry.execute([:bezgelor, :duel, name], measurements, %{
      zone_id: state.zone_id,
      duel_id: s.id,
      reason: Map.get(s, :reason),
      cause: Map.get(s, :cause)
    })
  end

  # -- views and helpers ----------------------------------------------------------------

  defp view(state, guid) do
    info = state.player_info[guid]
    entity = state.entities[guid] || %{}
    character = info.character
    zone_id = Duels.world_zone(duels(state), guid) || Map.get(character, :world_zone_id)

    %{
      guid: guid,
      character_id: Map.get(character, :id),
      name: Map.get(character, :name) || "Unknown",
      faction: Map.get(character, :faction_id) || 166,
      position: Map.get(entity, :position),
      alive?: info[:ghost] == nil and (Map.get(entity, :health) || 0) > 0,
      in_combat?: MapSet.member?(Map.get(state, :players_in_combat, MapSet.new()), guid),
      ignoring_duels?: ((Map.get(character, :flags) || 0) &&& @flag_ignore_duels) != 0,
      sanctuary?: sanctuary?(zone_id),
      # The ignore list (failure 11) comes with the friends and ignore port.
      ignoring?: fn _character_id -> false end
    }
  end

  defp position(state, guid) do
    case state.entities[guid] do
      %Entity{position: p} -> p
      _ -> nil
    end
  end

  @doc """
  Is world zone `zone_id` a sanctuary? As the client's
  `GetCurrentZonePvpRules`: the first non-zero WorldZone.pvpRules up the
  parent chain.
  """
  @spec sanctuary?(non_neg_integer() | nil) :: boolean()
  def sanctuary?(zone_id), do: pvp_rules(zone_id, 8) == @pvp_rules_sanctuary

  defp pvp_rules(nil, _), do: 0
  defp pvp_rules(_, 0), do: 0

  defp pvp_rules(zone_id, depth) do
    case BezgelorData.Store.get(:zones, zone_id) do
      {:ok, %{pvp_rules: rules}} when is_integer(rules) and rules > 0 ->
        rules

      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
        pvp_rules(parent, depth - 1)

      _ ->
        0
    end
  rescue
    _ -> 0
  end

  defp flag_creature(166), do: 47130
  defp flag_creature(_), do: 47128

  # The flag: a Simple entity (Creature2 CreationTypeEnum 10) at the centre.
  defp flag_create(guid, position, creature_id) do
    display_info =
      case BezgelorData.get_creature(creature_id) do
        {:ok, c} -> BezgelorData.Store.display_info_for_group(Map.get(c, :display_group_id, 0))
        _ -> 0
      end

    entity = %Entity{
      guid: guid,
      type: :creature,
      creature_id: creature_id,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      level: 1,
      health: 1,
      max_health: 1,
      faction: 219,
      display_info: display_info
    }

    create =
      ServerEntityCreate.from_creature(%{
        entity: entity,
        template: %{id: creature_id, display_info: display_info, max_health: 1, level: 1},
        spawn_def: %{entity_type: @entity_type_simple}
      })

    {:server_entity_create, encode(create)}
  end

  defp send_packet(state, guid, packet) do
    with %{connection: connection} <- state.player_info[guid] do
      Connection.send_packet(connection, packet.__struct__.opcode(), encode(packet))
    end
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp now, do: System.monotonic_time(:millisecond)
end
