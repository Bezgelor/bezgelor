defmodule BezgelorProtocol.WorldZone do
  @moduledoc """
  The WorldZone the connection's player is in, worked out by the server from
  its position and the client's map (`BezgelorData.ZoneMap`) instead of taken
  from the client's ClientZoneChange (bez-rsud), as NexusForever does
  (`WorldEntity.UpdateZone` from its map files).

  `moved/2` runs on every position the connection applies (the client's
  accepted movement, teleports, taxis, the zone's forced moves) and at world
  entry: when the zone at the position differs from the session's, the player
  enters it (`entered/2`): the session's `zone_id`, the zone's trigger volumes,
  `Zone.Instance.zone_entered/3` (EnterZone objectives for the zone and its
  parents, communicator calls, public events, challenges), the path episode
  and the friends' presence and chat channels.

  The map knows only the terrain's zones; the client also knows interiors (a
  cave, a building) that are zones of their own. So a ClientZoneChange to a zone
  on the map zone's branch is taken: a **child** of it (WorldZone parentZoneId,
  at any depth: an interior) or one of its **parents** (the player is in it too).
  A client can claim only a zone it really is in or a subzone of it. An interior
  the map cannot show at all (a chamber below the terrain, whose cells the map gives
  to the zone above it) is taken when a marker of that zone stands within 10 m of
  the player, or when the player is under the terrain inside the circle of one: the
  markers that name the parts of a cave have the cave's size as their radius
  (`inside_circle?/3`). The client reports a zone once, when it changes, which can be
  at the cave's mouth or on a ramp of Security Hub Sigma, far from its markers: a report
  that is refused, or a reported zone the server moves the player out of, is kept in the
  session (`:zone_waiting`) until the next report and taken as soon as the player is inside
  such a circle or at a marker of it. A direct child of the
  interior the session already has the player in (a room of it: the Prototype
  Recombination Wing inside Bio-Mech Complex AH47 Level Two) is taken when a marker of
  the child stands within 20 m. In a cave, more than 10 m
  below the terrain, the map's zone is only that of the land above: there an interior is
  taken, and kept, while a marker of it stands about level with the player within 100 m
  (`cave_here?/4`), and one the client reported is kept within 200 m. Any other report that
  disagrees with the map is logged and ignored.
  While the player is in a reported subzone, moving within its parent zone keeps it,
  whatever interior the markers would guess there (the client reports every change of
  its zone; the guess is for when no report came: world entry, a teleport). The same holds
  for an interior beside the map's zone under every map zone the player has been under in it:
  Security Hub Sigma (1310) below Olyssia (3030) has places over 40 m from its markers. A
  reported parent gives way to the map's zone at the next lookup. A report the client made while
  a world was loading is checked the same way at the world entry (`arrived/2`).

  Without a zone file for the world (`ZoneMap.available?/1`) or with
  `config :bezgelor_protocol, :trust_checks, zone: [source: :client]`, the
  client's report is used, as before.

  Runs in the connection process.
  """

  @compile {:no_warn_undefined,
            [
              BezgelorWorld.Zone.Instance,
              BezgelorWorld.Social.Presence
            ]}

  require Logger

  alias BezgelorData.{Store, Terrain, ZoneMap}
  alias BezgelorProtocol.{PacketReader, TrustChecks}

  # Look the zone up again after moving this far (m) from the last lookup.
  @probe_distance 2.0

  @doc "Does the server work out the zone in this session's world (the map and the config allow it)?"
  @spec server?(map()) :: boolean()
  def server?(session) do
    TrustChecks.zone().source == :server and ZoneMap.available?(session[:world_id] || -1)
  end

  @doc """
  The player is at `position`: if the map puts it in another zone than the
  session's (and not in a subzone of it), it enters that zone.
  """
  @spec moved(map(), {number(), number(), number()}) :: map()
  def moved(state, position) do
    session = state.session_data
    world_id = session[:world_id]

    with true <- TrustChecks.zone().source == :server,
         true <- is_integer(world_id) and is_tuple(position),
         true <- probe?(session[:zone_probe], world_id, position) do
      state = put_in(state.session_data[:zone_probe], {world_id, position})

      case ZoneMap.zone_at(world_id, position) do
        {:ok, zone_id} -> follow(state, zone_id, position)
        _none_or_unknown -> state
      end
    else
      _ -> state
    end
  end

  defp probe?({world_id, {px, _, pz}}, world_id, {x, _, z}),
    do: (x - px) * (x - px) + (z - pz) * (z - pz) >= @probe_distance * @probe_distance

  defp probe?(_probe, _world_id, _position), do: true

  defp follow(state, zone_id, position) do
    session = state.session_data
    current = session[:zone_id]

    # An interior the map can't show, seen from the markers alone: the client reports a zone only when
    # it changes, and after a teleport into another world its report came before the world entry (the
    # server had no world then and ignored it), so the server cannot wait for the report.
    interior =
      case interior_at(session[:world_id], position, zone_id) do
        {:ok, interior_id} -> interior_id
        :none -> nil
      end

    waiting = session[:zone_waiting]

    cond do
      # The client's last report named a cave the player was not yet under the terrain in, or not yet near a
      # marker of: now it is. (A neighbour's circle can hold the way in: Witchwake Cavern, 1369, has only small
      # markers, and they lie in the circle of the Jagged Rock Mine, 2851.)
      is_integer(waiting) and
          (inside_circle?(session[:world_id], waiting, position) or
             interior_here?(session[:world_id], waiting, position)) ->
        Logger.info(
          "[ZoneChange] #{who(session)}: a marker of zone #{waiting}, which the client " <>
            "reported before, is here: taken"
        )

        take(state, waiting, :client_marker, zone_id)

      # An interior the client reported, while the map still puts the player under it (or beside it, with
      # its markers near): the client reports every change of its zone, so it is still there. The markers
      # are only the server's guess for when no report came (world entry, a teleport), and the nearest
      # marker can be a neighbouring interior's: Darkloam Hole's upper cave (1606) has a marker of its
      # deeper chamber (2399) 8 m from its own, among the graves of "Grave Robbery" (6662), and the guess
      # moved a player the client had in 1606 into 2399, so "Enter Darkloam Hole" never counted.
      # Below the terrain the map's zone may be any the cave runs under, and a part of the cave may lie far from
      # every marker (`still_here?/3`).
      session[:zone_reported] == true and is_integer(current) and current > 0 and
          (zone_id in ancestors(current) or still_here?(session[:world_id], current, position) or
             inside_circle?(session[:world_id], current, position)) ->
        seen_over(state, zone_id)

      interior != nil and current == interior ->
        state

      # The client has already reported a zone inside the interior (the Arboretum's 2571 is inside 1477), or
      # the interior the server found lies inside an interior it is already in. A zone the map gave (the
      # interior's parent above it: Camp Viridian, 1710, over its Augmentation Chamber, 376) is not kept:
      # the player has gone down into the interior ("Making Contact" 6969, whose "Enter the Augmentation
      # Chamber" waited for the client's report).
      interior != nil and is_integer(current) and current > 0 and
          (interior in ancestors(current) or
             (session[:zone_interior] == true and current in ancestors(interior))) ->
        state

      interior != nil ->
        state |> keep_report() |> change(interior, :server_marker)

      current == zone_id ->
        state

      # A subzone (an interior the map doesn't show) inside this zone, which the client reported or the player came into
      # the world in. One the server has only from its markers ends with them (the next clause): the client was never
      # in it, or has said already that it is out, and reports nothing more.
      is_integer(current) and current > 0 and zone_id in ancestors(current) and
          not (session[:zone_interior] == true and session[:zone_reported] != true) ->
        state

      # An interior the client reported that is not under the map's zone but beside it (the Arboretum, 1477,
      # is a zone of Everstar Grove, the map says Elderoot Refuge, 1416, above it): kept while the
      # interior's markers still put the player in it, else the next step would put the map's zone back.
      session[:zone_interior] == true and is_integer(current) and current > 0 and
          interior_here?(session[:world_id], current, position) ->
        state

      # So also where no marker is near, for an interior the client reported, under a map zone the player has been
      # under in it: the client reports it when the player leaves. On the ramps of Security Hub Sigma (1310, below
      # Olyssia, 3030) the map's zone took the player out of the hub, and the challenge "Construct Crusher" counted
      # down to its failure (report 2503).
      session[:zone_reported] == true and is_integer(current) and current > 0 and
          zone_id in (session[:zone_reported_over] || []) ->
        state

      true ->
        state |> keep_report() |> change(zone_id, :server)
    end
  end

  # The server moves the player out of the zone the client reported, without a new report: that one stands. A
  # report that waits already is the client's last word and stays.
  defp keep_report(%{session_data: %{zone_waiting: waiting}} = state) when is_integer(waiting),
    do: state

  defp keep_report(%{session_data: %{zone_reported: true, zone_id: zone_id}} = state),
    do: put_in(state.session_data[:zone_waiting], zone_id)

  defp keep_report(state), do: state

  # The map gives `map_zone` where the player is in the interior the client reported. `false`, after a report
  # that was ignored (`compare/2`), stays until the next report that is taken (`take/4`).
  defp seen_over(state, map_zone) do
    case state.session_data[:zone_reported_over] do
      false ->
        state

      over ->
        over = over || []

        if map_zone == nil or map_zone in over,
          do: state,
          else: put_in(state.session_data[:zone_reported_over], [map_zone | over])
    end
  end

  @doc """
  The server puts the player at `position` in the world it is in (`BezgelorProtocol.Teleport`), before the
  position is applied: the interior the client reported where it stood is no longer its word, unless a marker of
  that interior stands at the destination or its circle reaches there (`inside_circle?/3`): a move within it, for
  which the client has no new zone to report.
  Elsewhere the player stays in it only while its markers say so (`follow/3`).
  """
  @spec teleported(map(), {number(), number(), number()}) :: map()
  def teleported(state, position) do
    session = state.session_data

    reported? =
      session[:zone_reported] == true and
        (marker_here?(session[:world_id], session[:zone_id], position) or
           inside_circle?(session[:world_id], session[:zone_id], position))

    update_in(
      state.session_data,
      &Map.merge(&1, %{zone_reported: reported?, zone_reported_over: []})
    )
  end

  @doc """
  The client's ClientZoneChange (`previous` -> `new`): used as it is where the
  server can't work the zone out; otherwise compared with the server's zone and
  taken only when it is a child or a parent of it.
  """
  @spec reported(map(), non_neg_integer(), non_neg_integer()) :: map()
  def reported(state, previous, new) do
    session = state.session_data

    state =
      update_in(
        state.session_data,
        &Map.merge(&1, %{previous_zone_id: previous, zone_waiting: nil})
      )

    if server?(session),
      do: compare(state, new),
      else: client_zone(state, previous, new)
  end

  # Where the server works the zone out: the report is checked against the map.
  defp compare(state, new) do
    session = state.session_data
    position = get_in(session, [:entity, Access.key(:position)])

    server_zone =
      case position && ZoneMap.zone_at(session[:world_id], position) do
        {:ok, zone_id} -> zone_id
        _ -> nil
      end

    cond do
      new == 0 ->
        Logger.debug(
          "[ZoneChange] #{who(session)}: client reports no zone; server zone #{inspect(server_zone)}"
        )

        state

      new == server_zone ->
        Logger.debug("[ZoneChange] #{who(session)}: client reports zone #{new}, as the server")
        if session[:zone_id] != new, do: change(state, new, :server), else: state

      server_zone != nil and server_zone in ancestors(new) ->
        Logger.info(
          "[ZoneChange] #{who(session)}: client reports zone #{new}, a subzone of the server's " <>
            "#{server_zone} (an interior the map doesn't show): taken"
        )

        take(state, new, :client_subzone, server_zone)

      server_zone != nil and new in ancestors(server_zone) ->
        Logger.debug(
          "[ZoneChange] #{who(session)}: client reports zone #{new}, a parent of the server's #{server_zone}: taken"
        )

        if session[:zone_id] != new, do: change(state, new, :client_parent), else: state

      # A room of the interior the session already has the player in (by its markers or the
      # client's word): a direct child of it, with a marker of its own within `@room_reach`. The
      # Prototype Recombination Wing (1695) inside Bio-Mech Complex AH47 Level Two (1701), both
      # under the map's 405: the client reports the wing at its door, where Level Two's marker is
      # the nearest and the wing's 25639 is 12.7 m away, and "An Eerie Eldan Glow" (6881) waited
      # on EnterZone 1695.
      room_here?(session, new, position) ->
        Logger.info(
          "[ZoneChange] #{who(session)}: client reports zone #{new}, a room of the interior " <>
            "#{session[:zone_id]} it is in: taken"
        )

        take(state, new, :client_subzone, server_zone)

      # An interior the map can't show (a chamber below the terrain, Augmentation Chamber 376 under
      # the map zone 4848 at its marker 26540): the player stands at one of its markers, or inside the
      # circle of one, or farther from them in a cave (the second room of Tanglemore Den, 1818, reported
      # 38 m from its nearest).
      position != nil and
          (interior_here?(session[:world_id], new, position) or
             inside_circle?(session[:world_id], new, position)) ->
        Logger.info(
          "[ZoneChange] #{who(session)}: client reports zone #{new}, not on the map's branch of " <>
            "the server's #{inspect(server_zone)}, but its markers stand here: taken"
        )

        take(state, new, :client_marker, server_zone)

      true ->
        Logger.warning(
          "[ZoneChange] #{who(session)}: client reports zone #{new}, the server has " <>
            "#{inspect(server_zone)} at #{inspect(position)} in world #{session[:world_id]}: ignored"
        )

        :telemetry.execute([:bezgelor, :trust, :zone_mismatch], %{count: 1}, %{
          world_id: session[:world_id],
          reported: new,
          server: server_zone
        })

        # The client is not where it last said: only the map and the markers speak for that zone now.
        # Where it says it is now waits for `follow/3`.
        update_in(
          state.session_data,
          &Map.merge(&1, %{zone_reported_over: false, zone_waiting: new})
        )
    end
  end

  # No zone map here (or source: :client): the client's report, as before.
  defp client_zone(state, previous, new) do
    session = state.session_data

    Logger.info(
      "[ZoneChange] #{who(session)} moved from zone #{previous} to zone #{new} " <>
        "(client report; no zone map for world #{inspect(session[:world_id])})"
    )

    changed? = new != session[:zone_id]
    state = put_in(state.session_data[:zone_id], new)

    cond do
      # While a world loads the session has no world yet, so nothing can be entered; the report is
      # kept for the world entry (`arrived/2`), as the client does not repeat it.
      session[:world_id] == nil and new != 0 ->
        put_in(state.session_data[:zone_reported_while_loading], new)

      changed? and new != 0 ->
        entered(state, new)

      true ->
        state
    end
  end

  @doc """
  ClientEnteredWorld's `payload`: the WorldZone the client is in (15 bits), kept for the world entry
  (`arrived/2`). The client sends no ClientZoneChange for it, then or later.
  """
  @spec client_entered(map(), binary()) :: map()
  def client_entered(state, payload) do
    case PacketReader.read_bits(PacketReader.new(payload), 15) do
      {:ok, zone_id, _reader} when zone_id > 0 ->
        put_in(state.session_data[:client_arrival_zone], zone_id)

      _ ->
        update_in(state.session_data, &Map.delete(&1, :client_arrival_zone))
    end
  end

  @doc """
  World entry in a world the server has no zone map for (`server?/1` false: the instances): the
  player enters the zone it arrives in, `zone_id` (the teleport's destination zone, such as an
  instance start's WorldLocation2 zone), or else the zone the client reported while the world was
  loading. `moved/2` does this from the map elsewhere.

  The client reports its zone when it changes, and after a world change that report came before the
  world entry, when the session had no world, and was dropped: a player who stayed in the arrival zone
  never entered it, and "Use the ship to reach Fragment Zero" (Lost in the Ring 9873, EnterZone 4618,
  the arrival 4619 is inside it) or the transport to the Steady Traveler (6426, EnterZone 1582) did not
  count.

  Then the player enters the zone the client named in ClientEnteredWorld (`client_entered/2`), when that is
  another one: a teleport to coordinates names no zone, and a wake at a Holo-Crypt of a world
  without a zone map keeps the one the player died in. The client does not report it again, so a player on Farside (world 1421) stayed in zone 0, without
  the helmet and the low gravity of the place, until they walked into another zone.
  """
  @spec arrived(map(), non_neg_integer() | nil) :: map()
  def arrived(state, zone_id) do
    session = state.session_data
    reported = session[:zone_reported_while_loading]
    client = session[:client_arrival_zone]

    state =
      update_in(
        state.session_data,
        &Map.drop(&1, [:zone_reported_while_loading, :client_arrival_zone])
      )

    zone_id =
      cond do
        is_integer(zone_id) and zone_id > 0 -> zone_id
        is_integer(reported) and reported > 0 -> reported
        true -> 0
      end

    state
    |> arrive(session, zone_id, reported)
    |> client_arrival(client)
  end

  defp arrive(state, session, zone_id, reported) do
    cond do
      zone_id > 0 and is_integer(session[:world_id]) and not server?(session) ->
        Logger.info("[ZoneChange] #{who(session)} arrived in zone #{zone_id} (world entry)")

        state
        |> put_in([Access.key(:session_data), :zone_id], zone_id)
        |> entered(zone_id)

      # Where the server works the zone out: the report made while loading is the client's word on where
      # it arrived, checked against the map as any report is (`moved/2` has put the player in the map's
      # zone, or the markers' guess of an interior, which the report may correct: the deeper chamber of
      # Darkloam Hole, 2399, for its upper cave, 1606).
      is_integer(reported) and reported > 0 and server?(session) ->
        compare(state, reported)

      true ->
        state
    end
  end

  @doc """
  A teleport within the world to a place that names its zone (`BezgelorProtocol.Teleport`): where the server
  can't work the zone out, the player enters it now. The client reports the same zone, which is no change then, so
  setting it without entering it lost the zone's auras and all that begins on entering: Farside's helmet and low
  gravity, its objectives, challenges and path steps (#3754).
  """
  @spec named(map(), non_neg_integer() | nil) :: map()
  def named(state, zone_id) when is_integer(zone_id) and zone_id > 0 do
    session = state.session_data

    if session[:zone_id] != zone_id and not server?(session),
      do: change(state, zone_id, :teleport),
      else: state
  end

  def named(state, _zone_id), do: state

  # The zone of ClientEnteredWorld, where the server can't work it out and the entry has not entered it.
  defp client_arrival(state, zone_id) when is_integer(zone_id) and zone_id > 0 do
    session = state.session_data

    if is_integer(session[:world_id]) and session[:zone_id] != zone_id and not server?(session),
      do: change(state, zone_id, :client_entry),
      else: state
  end

  defp client_arrival(state, _zone_id), do: state

  # A client report of an interior that is taken: entered when it is a change; when the server already
  # had the player there (from the markers) the zone is now the client's word all the same, which a
  # later marker guess does not overrule (`follow/3`). `map_zone` is what the map gives there.
  defp take(state, zone_id, source, map_zone) do
    state =
      if state.session_data[:zone_id] != zone_id do
        change(state, zone_id, source)
      else
        update_in(state.session_data, &Map.merge(&1, %{zone_interior: true, zone_reported: true}))
      end

    state =
      update_in(
        state.session_data,
        &Map.merge(&1, %{zone_waiting: nil, zone_reported_over: []})
      )

    seen_over(state, map_zone)
  end

  defp change(state, zone_id, source) do
    session = state.session_data

    Logger.info(
      "[ZoneChange] #{who(session)} moved from zone #{inspect(session[:zone_id])} to zone #{zone_id} " <>
        "(#{source})"
    )

    state
    |> put_in([Access.key(:session_data), :previous_zone_id], session[:zone_id])
    |> put_in([Access.key(:session_data), :zone_id], zone_id)
    |> put_in(
      [Access.key(:session_data), :zone_interior],
      source in [:client_subzone, :client_marker, :server_marker]
    )
    |> put_in(
      [Access.key(:session_data), :zone_reported],
      source in [:client_subzone, :client_marker]
    )
    |> entered(zone_id)
  end

  @doc """
  The player entered WorldZone `zone_id`: the zone instance (EnterZone objectives,
  communicator calls, public events, challenges), the path episode, the friends'
  presence and chat channels.
  """
  @spec entered(map(), pos_integer()) :: map()
  def entered(state, zone_id) do
    state = put_in(state.session_data[:entered_at_entry], true)
    session = state.session_data

    with world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      zone = {world_id, session[:instance_id] || 1}
      BezgelorWorld.Zone.Instance.zone_entered(zone, guid, zone_id)

      # Another top-level zone can have another path episode.
      BezgelorWorld.Zone.Instance.path(zone, guid, {:zone, zone_id})

      # Friends see where the player is now; the chat channels are renamed after the zone.
      with %{id: character_id} when is_integer(character_id) <- session[:character],
           do: BezgelorWorld.Social.Presence.zone_changed(character_id, zone_id)
    end

    state
  catch
    :exit, _ -> state
  end

  @doc """
  The end of a world entry (`BezgelorProtocol.Handler.WorldEntryHandler`, which clears `:entered_at_entry`
  first): when neither `moved/2` nor `arrived/2` entered a zone, the player enters the zone the session
  has. The session's zone is the spawn's, which the map agrees with, so `moved/2` sees no change, and the
  client reports nothing for a player who stands still: after `/c tp npc 54658` (world 51 to 426,
  WorldZone 595) the zone instance never rang "Ability Training 101" (8944), and a login where the
  character logged out got no zone calls either.
  """
  @spec entry_complete(map()) :: map()
  def entry_complete(state) do
    session = state.session_data
    zone_id = session[:zone_id]

    if session[:entered_at_entry] != true and is_integer(zone_id) and zone_id > 0,
      do: entered(state, zone_id),
      else: state
  end

  @doc "A WorldZone's parents (parentZoneId), nearest first, not including itself."
  @spec ancestors(non_neg_integer()) :: [pos_integer()]
  def ancestors(zone_id), do: ancestors(parent(zone_id), [], 0)

  defp ancestors(nil, acc, _depth), do: Enum.reverse(acc)
  defp ancestors(_zone_id, acc, depth) when depth > 12, do: Enum.reverse(acc)
  defp ancestors(zone_id, acc, depth), do: ancestors(parent(zone_id), [zone_id | acc], depth + 1)

  defp parent(zone_id) do
    case Store.get(:zones, zone_id) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 -> parent
      _ -> nil
    end
  rescue
    _ -> nil
  end

  # How near (m, in three dimensions) a marker of an interior must be for the player to be in it.
  @marker_reach 10.0

  # A cavern is larger than the reach of its markers: the Arboretum (Exo-Lab 71, zone 1477) has a marker
  # every 30 to 40 m and its quest giver stands 12 to 14 m from the nearest one (report 113, 148, 169:
  # "The Serum is the Life" refused as "a condition we don't fully understand yet" while the client
  # was in zone 1477 and the map said 1416). So the interior is also taken when the NEAREST zoned marker
  # in the world, within this reach, belongs to it: a marker of the terrain above is far away in
  # three dimensions (the interior lies below the terrain), so the nearest marker is the interior's own.
  @nearest_marker_reach 40.0

  @doc """
  Is the player at `position` in WorldZone `zone_id` (an interior the terrain map cannot show), going by
  the WorldLocation2 markers of world `world_id`? True when a marker of the zone (or of a zone inside it)
  stands within #{trunc(@marker_reach)} m, or when the nearest zoned marker, within #{trunc(@nearest_marker_reach)} m,
  is one of them. A marker is placed in the interior itself, so this is how the server sees it.
  """
  @spec marker_here?(term(), term(), term()) :: boolean()
  def marker_here?(world_id, zone_id, {px, py, pz})
      when is_integer(world_id) and is_integer(zone_id) do
    # Only the squares about the player: both rules below end at the 40 m reach.
    zoned =
      for {{x, y, z, world_zone_id}, order} <- around(location_grid(world_id), px, pz) do
        distance = :math.sqrt((x - px) ** 2 + (y - py) ** 2 + (z - pz) ** 2)
        {distance, world_zone_id, order}
      end

    in_zone? = fn world_zone_id ->
      world_zone_id == zone_id or zone_id in ancestors(world_zone_id)
    end

    Enum.any?(zoned, fn {distance, world_zone_id, _order} ->
      distance <= @marker_reach and in_zone?.(world_zone_id)
    end) or
      case Enum.min_by(zoned, fn {distance, _zone, order} -> {distance, order} end, fn -> nil end) do
        {distance, world_zone_id, _order} ->
          distance <= @nearest_marker_reach and in_zone?.(world_zone_id)

        nil ->
          false
      end
  end

  def marker_here?(_world_id, _zone_id, _position), do: false

  # The widest marker that stands for a cave, and how far (m) under the terrain the player and the marker must
  # be (`inside_circle?/3`; docs/design/designed-values.md).
  @widest_circle 205.0
  @under_terrain 5.0

  @doc """
  Is `position` in a cave below the terrain that a marker names interior `zone_id`?

  The client's data marks the parts of a cave with a WorldLocation2 of the cave's size: Blackheart Hollow, whose
  parts are the zones 1898 to 1900, has 27996 to 27998 and 51151, with radii of 158 to 160 m. The two reaches
  above miss most of such a cave (three of the five staffs of "Summoning Lessons", 431), so the client's report
  of it was ignored and the player stayed in the zone above. True when, all of these:

    * the position is within the radius of a marker of that very zone, in three dimensions, and the radius is at
      most #{trunc(@widest_circle)} m;
    * the position and the marker are #{trunc(@under_terrain)} m or more under the terrain: such a circle also reaches
      the ground above the cave;
    * the map shows another zone at the marker: elsewhere the map knows better.

  Without the terrain's heights it is never true. It is for the client's word only (`reported/3`, and keeping what
  it reported); the server's own guess (`interior_at/3`) stays with the nearest marker.
  """
  @spec inside_circle?(term(), term(), term()) :: boolean()
  def inside_circle?(world_id, zone_id, {px, py, pz} = position)
      when is_integer(world_id) and is_integer(zone_id) do
    around =
      for {{x, y, z} = center, radius} <- Map.get(circles(world_id), zone_id, []),
          (x - px) ** 2 + (y - py) ** 2 + (z - pz) ** 2 <= radius * radius,
          do: center

    around != [] and under_terrain?(world_id, position) and
      Enum.any?(around, fn center ->
        interior_marker?(world_id, center, zone_id) and under_terrain?(world_id, center)
      end)
  end

  def inside_circle?(_world_id, _zone_id, _position), do: false

  defp under_terrain?(world_id, {x, y, z}) do
    case Terrain.height_at(world_id, x, z) do
      ground when is_number(ground) -> y <= ground - @under_terrain
      nil -> false
    end
  end

  defp interior_marker?(world_id, center, marker_zone) do
    case ZoneMap.zone_at(world_id, center) do
      {:ok, map_zone} -> marker_zone != map_zone and marker_zone not in ancestors(map_zone)
      _ -> false
    end
  end

  # Can the player at `position` be in the interior `zone_id`: by its markers, or in a cave of it?
  defp interior_here?(world_id, zone_id, position),
    do: marker_here?(world_id, zone_id, position) or cave_here?(world_id, zone_id, position)

  # From this depth (m) below the terrain a place is a cave's or a bunker's. Of the 2,701 markers of zones
  # the map cannot show, 2,362 stand deeper than 10 m and 334 at the terrain or over it (buildings); 5
  # stand between 3 and 10 m.
  @cave_depth 10.0

  # How near a marker of the interior must stand in a cave: within this many m, and about level with the player
  # (a complex has its floors one over the other: Bio-Mech Complex AH47 Level One lies 95 m over Level Two). Of
  # the captured units below `@cave_depth` with an interior's marker within 200 m, 94% have such a one.
  @cave_reach 100.0
  @cave_level 25.0

  # The same for keeping an interior the client itself reported (`still_here?/3`): the client reports every change
  # of its zone, so while no other report fits the place it is still in that cave. The lowest room of Tanglemore Den
  # (1819) has no marker at all: the client's report of it is ignored, and the room before it (1818) is kept. The
  # Munchking (33439) stands there 157 m from the nearest of the den's markers, the farthest unit about it 173 m.
  @cave_keep_reach 200.0

  # Can the player at `position` still be in the interior `zone_id` the client reported before?
  defp still_here?(world_id, zone_id, position),
    do:
      marker_here?(world_id, zone_id, position) or
        cave_here?(world_id, zone_id, position, @cave_keep_reach)

  @doc """
  Is the player at `position` in a cave that can be WorldZone `zone_id`: more than
  #{trunc(@cave_depth)} m below the terrain of world `world_id`, with an interior's marker of the zone (or of a
  zone inside it) within `reach` (#{trunc(@cave_reach)} m) and #{trunc(@cave_level)} m of height?

  The map gives the zone of the terrain, and a cave runs on under its neighbours: Tanglemore Den (381, of
  Tanglewood Grove, 307) under The Verdant Vale (301) and a zone without a name (1429), whose own markers
  stand in it too. So down there the map's zone and the nearest marker say nothing against the interior the
  client reports. False without the world's heights (`BezgelorData.Terrain`), and on the terrain.
  """
  @spec cave_here?(term(), term(), term(), float()) :: boolean()
  def cave_here?(world_id, zone_id, position, reach \\ @cave_reach)

  def cave_here?(world_id, zone_id, {px, py, pz}, reach)
      when is_integer(world_id) and is_integer(zone_id) do
    interior_marker? = fn {{x, y, z, zone, _map_zone, hidden}, _order} ->
      hidden and abs(y - py) <= @cave_level and
        (x - px) ** 2 + (y - py) ** 2 + (z - pz) ** 2 <= reach ** 2 and
        (zone == zone_id or zone_id in ancestors(zone))
    end

    # (the markers first: they are in memory, the height is read from the world's file)
    zoned_markers(world_id)
    |> around(px, pz, ceil(reach / @nearest_marker_reach))
    |> Enum.any?(interior_marker?) and below_terrain?(world_id, {px, py, pz})
  end

  def cave_here?(_world_id, _zone_id, _position, _reach), do: false

  defp below_terrain?(world_id, {x, y, z}) do
    case Terrain.height_at(world_id, x, z) do
      height when is_float(height) -> height - y > @cave_depth
      _ -> false
    end
  end

  # The markers of the world wider than `@marker_reach` and no wider than `@widest_circle`, by their zone:
  # once per world. A world with none is not kept (the data may not be loaded yet).
  defp circles(world_id) do
    key = {__MODULE__, :circles, world_id}

    case :persistent_term.get(key, nil) do
      nil ->
        circles =
          for location <- Store.get_world_locations_for_world(world_id),
              is_integer(location.worldZoneId) and location.worldZoneId > 0,
              radius = location.radius || 0.0,
              radius > @marker_reach and radius <= @widest_circle,
              center = {location.position0, location.position1, location.position2},
              reduce: %{} do
            acc ->
              circle = {center, radius}
              Map.update(acc, location.worldZoneId, [circle], &[circle | &1])
          end

        if circles != %{}, do: :persistent_term.put(key, circles)
        circles

      circles ->
        circles
    end
  end

  # How near (m, in three dimensions) a marker of a room of the player's interior must be for the
  # client's report of the room to be taken (`room_here?/3`): wider than `@marker_reach`, as the
  # report comes at the room's door (the wing's marker 25639 is 12.7 m from it).
  @room_reach 20.0

  # Is `zone_id` a direct child of the interior the session has the player in, with a marker of it
  # (or of a zone inside it) within `@room_reach` of `position`?
  defp room_here?(session, zone_id, {px, py, pz}) do
    current = session[:zone_id]
    world_id = session[:world_id]

    session[:zone_interior] == true and is_integer(current) and current > 0 and
      is_integer(world_id) and match?([^current | _], ancestors(zone_id)) and
      Enum.any?(around(location_grid(world_id), px, pz), fn {{x, y, z, marker_zone}, _order} ->
        (marker_zone == zone_id or zone_id in ancestors(marker_zone)) and
          (x - px) ** 2 + (y - py) ** 2 + (z - pz) ** 2 <= @room_reach * @room_reach
      end)
  end

  defp room_here?(_session, _zone_id, _position), do: false

  # The interior's marker must be about level with the player: the cavern lies below the terrain, a marker of
  # a cavern 40 m under the player's feet does not put the player in it.
  @interior_height 15.0

  @doc """
  The interior zone the markers put the player in at `position`, under the map's `map_zone`, or `:none`.

  An interior is a zone the terrain map cannot show: a marker (WorldLocation2) of zone Z stands where the
  map says another zone M that Z is not a parent of (the Arboretum, 1477/2571, under Elderoot Refuge, 1416).
  The player is in Z when the nearest zoned marker in the world, within #{trunc(@nearest_marker_reach)} m and
  #{trunc(@interior_height)} m of height, is one of those, and the map puts the player in the same M as it puts
  that marker. The client's report of such a zone is taken the same way (`marker_here?/3`); this is the
  server working it out without a report, at world entry and after a teleport.
  """
  @spec interior_at(term(), term(), term()) :: {:ok, pos_integer()} | :none
  def interior_at(world_id, {px, py, pz}, map_zone)
      when is_integer(world_id) and is_integer(map_zone) do
    nearest =
      zoned_markers(world_id)
      |> around(px, pz)
      |> Enum.min_by(
        fn {{x, y, z, _zone, _map_zone, _hidden}, order} ->
          {(x - px) ** 2 + (y - py) ** 2 + (z - pz) ** 2, order}
        end,
        fn -> nil end
      )

    with {{x, y, z, zone, ^map_zone, true}, _order} <- nearest,
         true <- (x - px) ** 2 + (y - py) ** 2 + (z - pz) ** 2 <= @nearest_marker_reach ** 2,
         true <- abs(y - py) <= @interior_height do
      {:ok, zone}
    else
      _ -> :none
    end
  end

  def interior_at(_world_id, _position, _map_zone), do: :none

  # Every zoned marker of the world with the zone the map gives at it and whether it is an interior (a zone
  # the map cannot show at the marker): worked out once per world, kept by square (`bucket/1`).
  defp zoned_markers(world_id) do
    key = {__MODULE__, :zoned_markers, world_id}

    case :persistent_term.get(key, nil) do
      nil ->
        markers =
          for location <- Store.get_world_locations_for_world(world_id),
              is_integer(location.worldZoneId) and location.worldZoneId > 0,
              position = {location.position0, location.position1, location.position2},
              {:ok, map_zone} <- [ZoneMap.zone_at(world_id, position)] do
            {x, y, z} = position
            zone = location.worldZoneId
            hidden = zone != map_zone and zone not in ancestors(map_zone)
            {x, y, z, zone, map_zone, hidden}
          end

        grid = bucket(markers)
        :persistent_term.put(key, grid)
        grid

      grid ->
        grid
    end
  end

  # Every zoned marker of the world, map or no map (`marker_here?/3`): once per world, by square. A world
  # with none is not kept (the data may not be loaded yet).
  defp location_grid(world_id) do
    key = {__MODULE__, :location_grid, world_id}

    case :persistent_term.get(key, nil) do
      nil ->
        grid =
          bucket(
            for location <- Store.get_world_locations_for_world(world_id),
                is_integer(location.worldZoneId) and location.worldZoneId > 0 do
              {location.position0, location.position1, location.position2, location.worldZoneId}
            end
          )

        if grid != %{}, do: :persistent_term.put(key, grid)
        grid

      grid ->
        grid
    end
  end

  # Markers ({x, y, z, ...}) by the square of `@nearest_marker_reach` they stand in on the ground plane,
  # each with its place in the data's order (the first of two equally near wins, as in a search of the
  # list). A marker within the reach of a position stands in its square or one of the eight about it
  # (`around/4` with `squares` 1; within `squares` times the reach for more).
  defp bucket(markers) do
    markers
    |> Enum.with_index()
    |> Enum.group_by(fn {marker, _order} -> square(elem(marker, 0), elem(marker, 2)) end)
  end

  defp square(x, z),
    do: {floor(x / @nearest_marker_reach), floor(z / @nearest_marker_reach)}

  defp around(grid, x, z, squares \\ 1) do
    {cx, cz} = square(x, z)

    for dx <- -squares..squares,
        dz <- -squares..squares,
        entry <- Map.get(grid, {cx + dx, cz + dz}, []),
        do: entry
  end

  defp who(session) do
    name = session[:character_name] || get_in(session, [:character, Access.key(:name)])
    "#{name || "?"} (#{session[:entity_guid] || "?"})"
  end
end
