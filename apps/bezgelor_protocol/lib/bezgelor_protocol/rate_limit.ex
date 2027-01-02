defmodule BezgelorProtocol.RateLimit do
  @moduledoc """
  Per-connection message rate limits by family (bez-49xy): a token bucket per
  family (`BezgelorCore.TokenBucket`) in the connection's session, sized from a
  real client's traffic with a wide margin (`BezgelorProtocol.TrustChecks`).

  Families, by the message (`family/1`): **movement** (ClientEntityCommand and the
  other movement messages), **cast** (every cast and spell message), **chat**
  (chat lines, channel commands, emotes), **interaction** (selecting, talking to,
  activating and looting units, vendors, quest accept and complete) and **other**.
  The wrappers (ClientEncrypted, ClientPacked, ClientPackedWorld) are not counted; the message
  inside them is. A wrapper may hold another wrapper (the client sends
  ClientPackedWorld inside ClientEncrypted), but a message more than eight
  wrappers deep is dropped unread in every mode (`wrapper/2`): each ClientEncrypted
  layer is decrypted in full, so one frame of wrappers nested thousands deep would
  cost seconds of work without ever being counted.

  ClientHousingPlaceDecor, the client's report of the decor it attached itself (the
  house's door, outside and inside, and the Remodel panel's preview), has its own
  allowance in `:reject` (`decor/3`) and is counted in no family there: a report that
  only repeats the last one passed on, at the same place and with the same decor info
  and operation, is skipped before the soft allowance; the first report of every decor
  id always reaches the handler; a report that changes the decor info or the operation,
  or comes from another elevation, passes whatever the allowance has left, since the
  soft allowance is for motion over one floor only; and a hard bound counts the raw
  reports, repeats and id churn included. Over the soft allowance a move over the same
  floor is dropped quietly, over the hard bound as the families' over-limit messages
  are. `:off` and `:log` count it in its family, as before.

  ClientRequestCommodityInfo, which the client sends once per item in the exchange's
  lists, has its own allowance in `:reject` (`commodity_info/3`) and is counted in no
  family there: 400 a second and 2,000 at once reach the handler, what is over that is
  dropped (logged once per connection). A hard bound of 800 a second and 4,000 at once
  counts every request and drops what is over it as the families' over-limit messages
  are (telemetry family `:commodity_info`), and a flood of drops disconnects. `:off` and
  `:log` count it in its family, as before.

  Over a family's limit:

    * `:log`: logged (the first time, then a summary per period), nothing else;
    * `:reject`: logged and dropped; `flood_drops` dropped within `flood_window_ms`
      disconnect the connection (`{:disconnect, :packet_flood}` to itself, so the
      logout path runs) and everything after is dropped. The line in the log names the two
      messages dropped most in that window, with their counts.

  Each message over the limit also fires `[:bezgelor, :trust, :rate_limited]`
  (`%{count: 1}`, `%{family, opcode, mode, dropped}`).
  """

  require Logger

  alias BezgelorCore.TokenBucket
  alias BezgelorProtocol.Packets.World.ClientHousing
  alias BezgelorProtocol.TrustChecks

  @wrappers [:client_encrypted, :client_packed, :client_packed_world]

  # The decor report's own allowance, apart from the families. A report within 0.5 m
  # of the last one passed on, with the same decor info and operation, is that decor
  # still there: skipped before the soft allowance (`:reject`). The soft allowance
  # holds motion over one floor only; another decor info or operation, or another
  # elevation, passes. The hard bound counts every raw report, repeats and id churn
  # included. Both are per connection, on the monotonic clock.
  @decor_same_m 0.5
  @decor_soft_rate 60
  @decor_soft_burst 300
  @decor_hard_rate 120
  @decor_hard_burst 1_200
  # The last forwarded report per residence and decor id; a client naming ever new
  # ids starts the memory again rather than growing it (as LootHandler's does).
  @decor_last_max 256

  # ClientRequestCommodityInfo's own allowance in :reject, apart from the families.
  # A buy list holds at most 50 items and a sell list about 400 (bags and supply
  # satchel), and the client draws the whole list again after every order it is told
  # has gone through: a full sell list at a sale a second fits, with several lists at
  # once on top. Both buckets are per connection, on the monotonic clock.
  @commodity_info_soft_rate 400
  @commodity_info_soft_burst 2_000
  @commodity_info_hard_rate 800
  @commodity_info_hard_burst 4_000

  # How many wrappers deep a message may be (docs/design/designed-values.md, "Trust checks").
  @max_wrapper_depth 8
  # The wrappers the connection process is inside of while it handles one frame.
  @wrapper_depth :bezgelor_wrapper_depth

  @movement [
    :client_entity_command,
    :client_zone_change,
    :client_player_movement_speed_update,
    :client_dash,
    :client_set_sprint_state,
    :client_move_to_cast,
    :server0635
  ]

  @interaction [
    :client_entity_select,
    :client_entity_interact,
    :client_entity_interact_chair,
    :client_activate_unit,
    :client_dialog_opened,
    :client_quest_accept,
    :client_quest_complete,
    :client_vendor_purchase,
    :client_sell_item_to_vendor,
    :client_sell_junk_to_vendor,
    :client_buyback_item_from_vendor,
    :client_convert_resource,
    :client_housing_door_interaction,
    :client_item_use_loot_bag,
    :client_vehicle_board,
    :client_vehicle_disembark
  ]

  @type verdict :: {:ok, map()} | {:drop, map()} | {:disconnect, map()}

  @doc "The family a message counts in."
  @spec family(atom()) :: :movement | :cast | :chat | :interaction | :other
  def family(opcode) when opcode in @movement, do: :movement
  def family(opcode) when opcode in @interaction, do: :interaction
  # /roll writes into other players' chat.
  def family(:client_random_roll_request), do: :chat

  def family(opcode) do
    name = Atom.to_string(opcode)

    cond do
      String.starts_with?(name, ["client_chat", "client_emote"]) -> :chat
      String.contains?(name, ["cast", "spell"]) -> :cast
      String.starts_with?(name, "client_loot") -> :interaction
      true -> :other
    end
  end

  @doc """
  Give a message to its handler through `guard/3`. A repeat the handler knows
  (`BezgelorProtocol.Handler.repeat?/2`) is dropped first, so it is not counted.
  A decor report takes the decor allowance (`decor/3`), and a world entry forgets
  the decor reports passed on before it (`forget_decor/1`). A ClientHelloRealm its
  handler refuses answers `{:error, {:sign_in_refused, reason}}`, which the wrappers
  hand on, so that the connection ends however the message arrived.
  """
  @spec dispatch(map(), atom(), binary(), module()) :: term()
  def dispatch(state, opcode, payload, handler) do
    BezgelorProtocol.Inactivity.note(opcode)
    state = if opcode == :client_entered_world, do: forget_decor(state), else: state

    cond do
      opcode == :client_housing_place_decor ->
        decor(state, payload, handler)

      opcode == :client_request_commodity_info ->
        commodity_info(state, payload, handler)

      function_exported?(handler, :repeat?, 2) and handler.repeat?(payload, state) ->
        {:ok, state}

      opcode == :client_hello_realm ->
        with {:error, reason} <- guard(state, opcode, &handler.handle(payload, &1)),
             do: {:error, {:sign_in_refused, reason}}

      true ->
        guard(state, opcode, &handler.handle(payload, &1))
    end
  end

  @doc """
  Run `fun.(state)` (the message's handler) unless the message is over its
  family's limit in `:reject` mode; a dropped message answers `{:ok, state}`.
  """
  @spec guard(map(), atom(), (map() -> term())) :: term()
  def guard(state, opcode, fun) when opcode in @wrappers, do: fun.(state)

  def guard(state, opcode, fun) do
    case admit(state, opcode) do
      {:ok, state} ->
        fun.(state)

      {:drop, state} ->
        {:ok, state}

      {:disconnect, state} ->
        send(self(), {:disconnect, :packet_flood})
        {:ok, state}
    end
  end

  @doc """
  What a wrapper answers for the message inside it when that ended in an error: the
  connection stays open, and the message is counted in **other**. (Its own count is in
  the state its handler did not return.) A message nobody handles is not counted, as
  without a wrapper.
  """
  @spec failed(map(), term()) :: {:ok, map()}
  def failed(state, {kind, _opcode}) when kind in [:no_handler, :unknown_opcode], do: {:ok, state}
  def failed(state, _reason), do: guard(state, :wrapped_message_failed, &{:ok, &1})

  @doc """
  Run `fun`, a wrapper's handler opening its wrapper and handing on the message inside
  (ClientEncrypted, ClientPacked, ClientPackedWorld), unless that message would be more
  than eight wrappers deep: then the wrapper is dropped unread and answers
  `{:ok, state}`. The first one on a connection is logged, and all are counted in the
  session (`:wrapper_depth_drops`). The depth is that of the frame being handled: it is
  back at 0 when the outermost wrapper returns.
  """
  @spec wrapper(map(), (-> term())) :: term()
  def wrapper(state, fun) do
    depth = Process.get(@wrapper_depth, 0)

    if depth >= @max_wrapper_depth do
      {:ok, too_deep(state)}
    else
      Process.put(@wrapper_depth, depth + 1)

      try do
        fun.()
      after
        Process.put(@wrapper_depth, depth)
      end
    end
  end

  defp too_deep(state) do
    drops = (state.session_data || %{})[:wrapper_depth_drops] || 0

    if drops == 0 do
      Logger.warning(
        "[RateLimit] #{who(state)}: a message inside more than #{@max_wrapper_depth} wrappers; " <>
          "dropped (later ones are counted, not logged)"
      )
    end

    put_in(state.session_data[:wrapper_depth_drops], drops + 1)
  end

  @doc "Count message `opcode` against its family's limit at `now` (ms)."
  @spec admit(map(), atom(), integer()) :: verdict()
  def admit(state, opcode, now \\ System.monotonic_time(:millisecond)) do
    config = TrustChecks.rate_limit()
    session = state.session_data || %{}

    cond do
      config.mode == :off ->
        {:ok, state}

      session[:packet_flood] ->
        {:drop, state}

      true ->
        family = family(opcode)
        {rate, burst} = Map.fetch!(config.families, family)
        limits = session[:rate_limit] || %{}
        bucket = Map.get(limits, family) || TokenBucket.new(now, burst)

        case TokenBucket.take(bucket, now, rate, burst) do
          {:ok, bucket} ->
            {:ok, put_limits(state, Map.put(limits, family, bucket))}

          {:empty, bucket} ->
            state = put_limits(state, Map.put(limits, family, bucket))
            over(state, config, family, opcode, now)
        end
    end
  end

  defp put_limits(state, limits), do: put_in(state.session_data[:rate_limit], limits)

  # A decor report (ClientHousingPlaceDecor). `:off` and `:log` take the families'
  # path unchanged (nothing is dropped there). In `:reject` it is in no family: a
  # repeat of the last forwarded report is skipped before the soft allowance, every
  # decor id's first report reaches the handler, a report beyond motion over the last
  # floor passes without a token, and the raw reports are held to the hard bound. A
  # report the decoder refuses takes the families' path, as before.
  defp decor(state, payload, handler) do
    config = TrustChecks.rate_limit()
    session = state.session_data || %{}

    cond do
      config.mode != :reject ->
        guard(state, :client_housing_place_decor, &handler.handle(payload, &1))

      session[:packet_flood] ->
        {:ok, state}

      true ->
        now = System.monotonic_time(:millisecond)

        case ClientHousing.read(:client_housing_place_decor, payload) do
          {:ok, report} ->
            case decor_verdict(state, config, report, now) do
              {:forward, state} ->
                handler.handle(payload, state)

              {:drop, state} ->
                {:ok, state}

              {:disconnect, state} ->
                send(self(), {:disconnect, :packet_flood})
                {:ok, state}
            end

          # Nothing to compare or remember: the families' path it took before (the
          # handler logs the read failure as it always has).
          {:error, _reason} ->
            guard(state, :client_housing_place_decor, &handler.handle(payload, &1))
        end
    end
  end

  defp decor_verdict(state, config, report, now) do
    session = state.session_data || %{}
    hard = bucket(session[:decor_hard], now, @decor_hard_burst)
    soft = bucket(session[:decor_soft], now, @decor_soft_burst)

    # Raw input only: repeats and id churn count here too.
    case TokenBucket.take(hard, now, @decor_hard_rate, @decor_hard_burst) do
      {:empty, hard} ->
        state = put_in(state.session_data[:decor_hard], hard)
        decor_over(state, config, now)

      {:ok, hard} ->
        state = put_in(state.session_data[:decor_hard], hard)

        last =
          last_forwarded(
            session[:decor_last],
            {report.residence, report.decor_id},
            session[:map_entry_ref]
          )

        cond do
          repeat?(last, report) ->
            {:drop, state}

          # Every id's first report, and the first report after a world entry, reaches
          # the handler whatever the soft allowance has left.
          is_nil(last) ->
            {:forward, remember(state, report)}

          # Another decor info or operation, or another floor: not motion over this one,
          # so it does not spend the soft allowance. Without this a move on this floor
          # spends the tokens and the only report of the other door is dropped.
          beyond_motion?(last, report) ->
            {:forward, remember(state, report)}

          true ->
            case TokenBucket.take(soft, now, @decor_soft_rate, @decor_soft_burst) do
              {:ok, soft} ->
                {:forward, remember(put_in(state.session_data[:decor_soft], soft), report)}

              {:empty, soft} ->
                {:drop, put_in(state.session_data[:decor_soft], soft)}
            end
        end
    end
  end

  # The report last passed on for this residence and decor id, when it was passed on
  # for this map entry: a report after a world entry (a new map entry) is never
  # taken for a repeat of the one before it.
  defp last_forwarded(last, key, ref) when is_map(last) do
    case Map.get(last, key) do
      {^ref, info, operation, position} -> {info, operation, position}
      _ -> nil
    end
  end

  defp last_forwarded(_last, _key, _ref), do: nil

  # The same decor info and operation, and all three axis deltas strictly under
  # @decor_same_m: the decor still there. An operation change (back to 0 included),
  # and a move to the other side of the house, are not repeats.
  defp repeat?({info, operation, {x, y, z}}, %{
         decor_info_id: info,
         operation: operation,
         floats: [rx, ry, rz | _]
       }) do
    near?(x, rx) and near?(y, ry) and near?(z, rz)
  end

  defp repeat?(_last, _report), do: false

  # A report the soft allowance does not hold: another decor info or operation (a turn, a
  # placement back to 0, a door put down again), or another elevation. The same elevation
  # is the existing vertical tolerance, @decor_same_m, around the last forwarded height:
  # the ground varies, so a fixed height would not do, and the other side of a house is
  # hundreds of metres away. No zone geometry is read here.
  defp beyond_motion?({info, operation, {_x, y, _z}}, %{
         decor_info_id: info,
         operation: operation,
         floats: [_rx, ry, _rz | _]
       }),
       do: not near?(y, ry)

  defp beyond_motion?(_last, _report), do: true

  defp near?(a, b) when is_number(a) and is_number(b), do: abs(a - b) < @decor_same_m
  defp near?(_a, _b), do: false

  # Only a report that was passed on is remembered, so a dropped one is never compared
  # against. A client naming ever new ids starts the memory again rather than growing
  # it past @decor_last_max; a report for a key already there updates it in place, so a
  # last place at the cap never throws the other keys away.
  defp remember(state, report) do
    session = state.session_data || %{}
    key = {report.residence, report.decor_id}
    entry = {session[:map_entry_ref], report.decor_info_id, report.operation, position(report)}
    last = if is_map(session[:decor_last]), do: session[:decor_last], else: %{}

    last =
      cond do
        Map.has_key?(last, key) -> Map.put(last, key, entry)
        map_size(last) >= @decor_last_max -> %{key => entry}
        true -> Map.put(last, key, entry)
      end

    put_in(state.session_data[:decor_last], last)
  end

  defp position(%{floats: [x, y, z | _]}), do: {x, y, z}
  defp position(_report), do: nil

  # ClientRequestCommodityInfo: `:off` and `:log` take the families' path unchanged.
  # In `:reject` it is in no family. Every request is held to the hard bound; what
  # passes it is held to the soft bound. Over the soft bound it is dropped, with one
  # line in the log per connection (the client hides an item without its answer); over
  # the hard bound it is dropped as a family's over-limit message is and the same flood
  # count disconnects.
  defp commodity_info(state, payload, handler) do
    config = TrustChecks.rate_limit()
    session = state.session_data || %{}

    cond do
      config.mode != :reject ->
        guard(state, :client_request_commodity_info, &handler.handle(payload, &1))

      session[:packet_flood] ->
        {:ok, state}

      true ->
        now = System.monotonic_time(:millisecond)
        hard = bucket(session[:commodity_hard], now, @commodity_info_hard_burst)

        case TokenBucket.take(hard, now, @commodity_info_hard_rate, @commodity_info_hard_burst) do
          {:empty, hard} ->
            state = put_in(state.session_data[:commodity_hard], hard)

            case hard_over(
                   state,
                   config,
                   now,
                   :commodity_info,
                   :commodity_stats,
                   :client_request_commodity_info,
                   "commodity info requests"
                 ) do
              {:drop, state} ->
                {:ok, state}

              {:disconnect, state} ->
                send(self(), {:disconnect, :packet_flood})
                {:ok, state}
            end

          {:ok, hard} ->
            state = put_in(state.session_data[:commodity_hard], hard)
            soft = bucket(session[:commodity_soft], now, @commodity_info_soft_burst)

            case TokenBucket.take(soft, now, @commodity_info_soft_rate, @commodity_info_soft_burst) do
              {:ok, soft} ->
                handler.handle(payload, put_in(state.session_data[:commodity_soft], soft))

              {:empty, soft} ->
                {:ok, commodity_dropped(put_in(state.session_data[:commodity_soft], soft))}
            end
        end
    end
  end

  defp commodity_dropped(%{session_data: %{commodity_dropped: true}} = state), do: state

  defp commodity_dropped(state) do
    Logger.warning("[RateLimit] #{who(state)}: commodity info requests over their allowance; dropped")
    put_in(state.session_data[:commodity_dropped], true)
  end

  # A bucket left by an earlier session (or none): a full one at `now`.
  defp bucket(%{tokens: tokens, at: at} = bucket, _now, _burst)
       when is_number(tokens) and is_integer(at),
       do: bucket

  defp bucket(_missing, now, burst), do: TokenBucket.new(now, burst)

  # Over the hard bound: dropped as a family's over-limit message is, and the same
  # flood count disconnects. Nothing of the report (residence, decor id) is logged.
  defp decor_over(state, config, now),
    do: hard_over(state, config, now, :decor, :decor_stats, :client_housing_place_decor, "decor reports")

  defp hard_over(state, config, now, family, stats_key, opcode, what) do
    stats = state.session_data[stats_key] || %{total: 0, window_at: now, window: 0}

    s =
      if now - stats.window_at >= config.flood_window_ms,
        do: %{stats | window_at: now, window: 1},
        else: %{stats | window: stats.window + 1}

    s = %{s | total: s.total + 1}
    state = put_in(state.session_data[stats_key], s)

    :telemetry.execute([:bezgelor, :trust, :rate_limited], %{count: 1}, %{
      family: family,
      opcode: opcode,
      mode: config.mode,
      dropped: true
    })

    if s.window >= config.flood_drops do
      Logger.warning(
        "[RateLimit] #{who(state)}: #{s.window} #{what} dropped within " <>
          "#{config.flood_window_ms} ms; disconnecting (packet flood)"
      )

      {:disconnect, put_in(state.session_data[:packet_flood], true)}
    else
      {:drop, state}
    end
  end

  @doc """
  Forget the last forwarded decor report of every residence. A world entry or a
  residence update (`ServerHousingResidences`) can move the house's door: a report
  after it must reach the handler even where the last one was.
  """
  @spec forget_decor(map()) :: map()
  def forget_decor(%{session_data: session} = state) when is_map(session),
    do: %{state | session_data: Map.delete(session, :decor_last)}

  def forget_decor(state), do: state

  defp over(state, config, family, opcode, now) do
    reject? = config.mode == :reject
    stats = state.session_data[:rate_limit_stats] || %{}

    s =
      Map.get(stats, family) || %{total: 0, window_at: now, window: 0, pending: 0, logged_at: nil}

    # Messages over the limit in the current flood window (a fixed window from the first), and how many of each.
    s =
      if now - s.window_at >= config.flood_window_ms,
        do: Map.merge(s, %{window_at: now, window: 0, by_message: %{}}),
        else: s

    by_message = Map.update(Map.get(s, :by_message, %{}), opcode, 1, &(&1 + 1))
    s = Map.merge(s, %{window: s.window + 1, by_message: by_message})

    s = %{s | total: s.total + 1, pending: s.pending + 1}
    s = maybe_log(s, state, config, family, opcode, now, reject?)
    state = put_in(state.session_data[:rate_limit_stats], Map.put(stats, family, s))

    :telemetry.execute([:bezgelor, :trust, :rate_limited], %{count: 1}, %{
      family: family,
      opcode: opcode,
      mode: config.mode,
      dropped: reject?
    })

    cond do
      not reject? ->
        {:ok, state}

      s.window >= config.flood_drops ->
        Logger.warning(
          "[RateLimit] #{who(state)}: #{s.window} #{family} messages dropped within " <>
            "#{config.flood_window_ms} ms (#{dropped_most(s.by_message)}); disconnecting (packet flood)"
        )

        {:disconnect, put_in(state.session_data[:packet_flood], true)}

      true ->
        {:drop, state}
    end
  end

  # The two messages dropped most, by name and count alone: ":client_a 180, :client_b 20".
  defp dropped_most(by_message) do
    by_message
    |> Enum.sort_by(fn {opcode, count} -> {-count, opcode} end)
    |> Enum.take(2)
    |> Enum.map_join(", ", fn {opcode, count} -> "#{inspect(opcode)} #{count}" end)
  end

  # The first message over a family's limit is logged with its details; later ones
  # as one summary per period.
  defp maybe_log(s, state, config, family, opcode, now, reject?) do
    {rate, burst} = Map.fetch!(config.families, family)
    action = if reject?, do: "dropped", else: "allowed (log mode)"

    cond do
      s.logged_at == nil ->
        Logger.warning(
          "[RateLimit] #{who(state)}: #{family} over its limit (#{rate}/s, burst #{burst}) at " <>
            "#{inspect(opcode)}; #{action}"
        )

        %{s | logged_at: now, pending: 0}

      now - s.logged_at >= config.summary_every_ms ->
        Logger.warning(
          "[RateLimit] #{who(state)}: #{s.pending} #{family} messages over the limit in the last " <>
            "#{div(now - s.logged_at, 1000)} s (#{s.total} this session); #{action}"
        )

        %{s | logged_at: now, pending: 0}

      true ->
        s
    end
  end

  @doc "A connection's rate-limit counts: `%{family => messages over the limit}`."
  @spec totals(map()) :: %{atom() => non_neg_integer()}
  def totals(session) do
    for {family, %{total: total}} <- session[:rate_limit_stats] || %{},
        into: %{},
        do: {family, total}
  end

  defp who(state) do
    session = state.session_data || %{}
    name = session[:character_name] || get_in(session, [:character, Access.key(:name)])
    "#{name || "account #{session[:account_id] || "?"}"} (#{session[:client_addr] || "?"})"
  end
end
