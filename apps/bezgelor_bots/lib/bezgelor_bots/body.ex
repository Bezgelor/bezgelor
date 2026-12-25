defmodule BezgelorBots.Body do
  @moduledoc """
  One bot in the world: the process that plays its game client (docs/plans/2026-12-14-player-bots-spec.md, 4.2).

  It holds a `BezgelorProtocol.Connection` without a socket. What its program asks becomes client messages
  (`BezgelorBots.Intents`), what the server sends becomes the bot's view and percepts (`BezgelorBots.View`). What a
  real client does by itself it does too: entering worlds, the ping, walking at the unit's speed, standing still
  through a cast.

  When either process stops, so does the other, and the character logs out as after a lost connection. Without a
  program the body stands where it is for the grace period, then stops.

  ## Towards a program that reads slowly

  Percepts wait here, not in the session: the body sends one frame at a time and the next once the session has
  written the last. Positions that wait are replaced by newer ones; events are all kept. A backlog over its bound
  ends the session (`too_slow`), not the bot.
  """

  use GenServer, restart: :temporary

  alias BezgelorBots.{CastResult, ChatRules, Config, Intents, View}
  alias BezgelorProtocol.{ClientMessages, Connection, Opcode, ServerMessages}

  require Logger

  # What the stock client does: a position every 125 ms, running at about 7 m/s (TrustChecks says how fast the server
  # lets a player be).
  @step_ms 125
  @run_speed 7.0
  @walk_factor 0.4
  @ping_ms 10_000
  @check_ms 2_000
  # Around a person this near a bot is always awake (designed-values.md, "Bots").
  @person_range 150.0
  @answer_ms 3_000
  @stuck_cast_ms 10_000
  @max_events 20_000
  @max_wait_ms 10_000
  @max_mailbox 10_000
  @traces 50
  @label_ms 2_000

  @tiers %{
    "hot" => %{batch: 50, intents: 1.0},
    "warm" => %{batch: 250, intents: 0.2},
    "parked" => %{batch: 1_000, intents: 0.05}
  }

  defstruct profile: nil,
            conn: nil,
            view: nil,
            # :entering until the world has the player, and again on each world change
            phase: :entering,
            session: nil,
            session_ref: nil,
            request: nil,
            grace: nil,
            tier: "warm",
            subscribed: :all,
            # percepts that wait, newest first, and the latest positions
            events: [],
            event_count: 0,
            positions: %{},
            waiting_since: nil,
            flush: nil,
            in_flight: false,
            # the walk: %{to, walk, id}
            move: nil,
            # what an intent waits for => its id
            awaited: %{},
            cast_id: 0,
            cast_since: nil,
            chat: %ChatRules{},
            # More than any rate: the first intents need not wait
            tokens: 1.0e6,
            tokens_at: 0,
            traces: [],
            started_at: nil

  # -- for the manager and the sessions ----------------------------------------------------------------------

  @doc "The name a program calls a bot in the world by."
  @spec bot_id(integer()) :: String.t()
  def bot_id(character_id), do: "b-#{character_id}"

  def start_link(profile),
    do: GenServer.start_link(__MODULE__, profile, name: via(profile.character_id))

  defp via(character_id), do: {:via, Registry, {BezgelorBots.Bodies, character_id}}

  @spec whereis(integer()) :: pid() | nil
  def whereis(character_id) do
    case Registry.lookup(BezgelorBots.Bodies, character_id) do
      [{pid, _}] -> pid
      [] -> nil
    end
  end

  @doc "Give the body to a session; `request` is the `ref` its `attached` carries."
  @spec attach(pid(), pid(), term()) :: :ok | {:error, :already_attached}
  def attach(body, session, request), do: GenServer.call(body, {:attach, session, request})

  def intent(body, session, message), do: GenServer.cast(body, {:intent, session, message})
  def ask(body, session, message), do: GenServer.cast(body, {:ask, session, message})
  @doc "The session wrote the body's last frame."
  def written(body), do: GenServer.cast(body, :written)
  def set_tier(body, tier), do: GenServer.cast(body, {:tier, tier})

  @doc "Log the bot out. Returns when it has left the world."
  @spec log_out(pid(), atom()) :: :ok
  def log_out(body, reason) do
    GenServer.call(body, {:log_out, reason}, 15_000)
  catch
    :exit, _ -> :ok
  end

  @doc "What the admin page shows of a body."
  @spec info(pid()) :: map() | nil
  def info(body) do
    GenServer.call(body, :info, 1_000)
  catch
    :exit, _ -> nil
  end

  # -- starting ----------------------------------------------------------------------------------------------

  @impl true
  def init(profile) do
    Process.flag(:trap_exit, true)
    Logger.metadata(bot: profile.character.name)

    case Connection.start_local(profile.account_id) do
      {:ok, conn} ->
        state = %__MODULE__{
          profile: profile,
          conn: conn,
          view: View.new(profile.character),
          started_at: now(),
          tokens_at: now()
        }

        send_client(state, :client_character_list, <<>>)

        send_client(
          state,
          :client_character_select,
          ClientMessages.character_select(profile.character_id)
        )

        Process.send_after(self(), :ping, @ping_ms)
        Process.send_after(self(), :check, @check_ms)
        {:ok, state}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  # -- calls -------------------------------------------------------------------------------------------------

  @impl true
  def handle_call({:attach, _session, _request}, _from, %{session: session} = state)
      when is_pid(session),
      do: {:reply, {:error, :already_attached}, state}

  def handle_call({:attach, session, request}, _from, state) do
    if state.grace, do: Process.cancel_timer(state.grace)

    state = %{
      state
      | session: session,
        session_ref: Process.monitor(session),
        request: request,
        grace: nil
    }

    state = clear_backlog(%{state | in_flight: false, subscribed: :all})

    {:reply, :ok,
     if(state.phase == :playing, do: state |> attached() |> look_around(), else: state)}
  end

  def handle_call({:log_out, reason}, _from, state),
    do: {:stop, {:shutdown, reason}, :ok, detached(state, reason)}

  def handle_call(:info, _from, state) do
    {:reply,
     %{
       self: View.self_state(state.view),
       phase: state.phase,
       tier: state.tier,
       attached: state.session != nil,
       owner: state.profile.owner_account_id,
       origin: state.profile.origin,
       assigned_level: state.profile.assigned_level,
       online_s: div(now() - state.started_at, 1000),
       traces: state.traces
     }, state}
  end

  # -- from the program --------------------------------------------------------------------------------------

  @impl true
  def handle_cast({:intent, session, message}, %{session: session} = state),
    do: {:noreply, intend(state, message)}

  def handle_cast({:ask, session, message}, %{session: session} = state),
    do: {:noreply, answer(state, message)}

  def handle_cast({kind, _session, _message}, state) when kind in [:intent, :ask],
    do: {:noreply, state}

  def handle_cast(:written, state),
    do: {:noreply, schedule(%{state | in_flight: false, waiting_since: nil})}

  def handle_cast({:tier, tier}, %{tier: tier} = state), do: {:noreply, state}

  def handle_cast({:tier, tier}, state) do
    :telemetry.execute([:bezgelor, :bot, :tier_change], %{count: 1}, %{
      from: state.tier,
      to: tier
    })

    state = %{state | tier: tier}
    {:noreply, push(state, %{op: "tier", bot: id(state), tier: tier})}
  end

  # -- from the server ---------------------------------------------------------------------------------------

  @impl true
  def handle_info({:server_message, conn, opcode, payload}, %{conn: conn} = state) do
    opcode = if is_atom(opcode), do: Opcode.to_integer(opcode), else: opcode

    case ServerMessages.name(opcode) && ServerMessages.decode(opcode, payload) do
      nil ->
        {:noreply, state}

      :error ->
        # A reader that no longer fits the server's message: a bug of ours, never the bot's end.
        Logger.warning("[Bots] could not read #{ServerMessages.name(opcode)}")

        :telemetry.execute([:bezgelor, :bot, :unreadable], %{count: 1}, %{
          message: ServerMessages.name(opcode)
        })

        {:noreply, state}

      message ->
        name = ServerMessages.name(opcode)
        before = state.view
        {view, percepts} = View.apply(before, name, message)
        state = told(%{state | view: view}, name, message)
        {:noreply, state |> moved_by_server(name, message, before) |> perceive(percepts)}
    end
  end

  def handle_info({:server_message, _other, _opcode, _payload}, state), do: {:noreply, state}

  # The connection ended: kicked, banned, refused, or the server stops.
  def handle_info({:EXIT, conn, reason}, %{conn: conn} = state) do
    {:stop, :normal,
     detached(%{state | conn: nil}, if(reason == :normal, do: :disconnected, else: :crashed))}
  end

  def handle_info({:EXIT, _other, _reason}, state), do: {:noreply, state}

  def handle_info({:DOWN, ref, :process, _pid, _reason}, %{session_ref: ref} = state),
    do: {:noreply, alone(state)}

  def handle_info({:DOWN, _ref, :process, _pid, _reason}, state), do: {:noreply, state}

  def handle_info(:grace_over, %{session: nil} = state),
    do: {:stop, {:shutdown, :grace_over}, state}

  def handle_info(:grace_over, state), do: {:noreply, state}

  def handle_info(:ping, state) do
    Connection.client_message(state.conn, 0x0000, ClientMessages.ping(1))
    Process.send_after(self(), :ping, @ping_ms)
    {:noreply, state}
  end

  def handle_info(:flush, state), do: {:noreply, flush(%{state | flush: nil})}
  def handle_info({:step, token}, %{move: %{token: token}} = state), do: {:noreply, step(state)}
  def handle_info({:step, _old}, state), do: {:noreply, state}

  def handle_info({:no_answer, key}, state) do
    case Map.pop(state.awaited, key) do
      {nil, _} ->
        {:noreply, state}

      {id, awaited} ->
        {:noreply, result(%{state | awaited: awaited}, id, false, %{reason: "no_answer"})}
    end
  end

  # Nobody answered a whisper: the server says what this is.
  def handle_info({:label, name}, state) do
    {say?, chat} = ChatRules.label(state.chat, name, now())

    if say?,
      do:
        send_client(state, :client_chat_whisper, ClientMessages.whisper(name, ChatRules.reply()))

    {:noreply, %{state | chat: chat}}
  end

  def handle_info(:check, state) do
    Process.send_after(self(), :check, @check_ms)
    {:message_queue_len, waiting} = Process.info(self(), :message_queue_len)

    if waiting > @max_mailbox do
      Logger.warning(
        "[Bots] #{state.profile.character.name} logs out: #{waiting} messages wait for it"
      )

      {:stop, {:shutdown, :overloaded}, detached(state, :overloaded)}
    else
      send(
        BezgelorBots.Manager,
        {:seen, state.profile.character_id, seen(state)}
      )

      {:noreply, state |> free_stuck_cast() |> bound_backlog()}
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  # What the manager and the pages know of a bot in the world.
  defp seen(%{view: view} = state) do
    %{
      near: View.near_person?(view, @person_range),
      world: view.world,
      level: view.level,
      doing: doing(state),
      note: List.first(state.traces),
      memory: memory(self()) + memory(state.conn),
      online_s: div(now() - state.started_at, 1000)
    }
  end

  defp doing(%{phase: :entering}), do: "entering"
  defp doing(%{view: %{dead: true}}), do: "dead"
  defp doing(%{view: %{in_combat: true}}), do: "fighting"
  defp doing(%{move: move}) when move != nil, do: "walking"
  defp doing(%{session: nil}), do: "waiting for its program"
  defp doing(_state), do: "standing"

  defp memory(pid) do
    case Process.info(pid, :memory) do
      {:memory, bytes} -> bytes
      nil -> 0
    end
  end

  @impl true
  def terminate(_reason, state) do
    # Wait for the logout, so that nobody logs the character in again while it still leaves.
    if state.conn && Process.alive?(state.conn), do: GenServer.stop(state.conn, :normal, 10_000)
  catch
    :exit, _ -> :ok
  end

  # -- what the client does by itself ------------------------------------------------------------------------

  defp told(state, :server_change_world, _m) do
    # Loading takes a bot no time. What it waited for went with the old world.
    send_client(state, :client_entered_world, ClientMessages.entered_world(0))
    %{stopped(state, "world_change") | phase: :entering}
  end

  defp told(state, :server_player_entered_world, _m) do
    # Logging in leaves up to 110 MB of garbage in a connection (measured with 20), and a quiet bot's would keep it.
    :erlang.garbage_collect(state.conn, async: make_ref())
    %{state | phase: :playing} |> attached() |> look_around()
  end

  defp told(state, :server_movement_control, m) do
    send_client(state, :client_unknown_0x0635, ClientMessages.movement_control_ack(m.ticket))
    state
  end

  defp told(state, :server_spell_confirm_cast, m),
    do: cast_began(%{state | cast_since: now()}, m.client_cast_id, m.cast_id)

  defp told(state, :server_spell_cast_result, m),
    do:
      answered(state, {:cast, m.client_cast_id}, false, %{
        reason: "cast_refused",
        why: CastResult.name(m.result),
        code: m.result
      })

  defp told(state, :server_quest_state_change, m),
    do: answered(state, {:quest, m.quest_id}, true, %{})

  # A further tap of a multi-tap ability and the shot of a charged one are other spells than the one pressed: the
  # server answers those presses with the start of the spell, without the client's number.
  defp told(state, :server_spell_start, %{pressed: true, caster_id: caster} = m)
       when caster == state.view.guid do
    state = %{state | cast_since: now()}

    case for {{:cast, id}, _} <- state.awaited, do: id do
      [] -> state
      ids -> cast_began(state, Enum.max(ids), m.cast_id)
    end
  end

  defp told(state, :server_chat, %{self: true}), do: state

  defp told(state, :server_chat, %{channel: channel} = m) when channel in [6, 34] do
    # Only a person is answered: two bots would never stop.
    if BezgelorDb.BotNames.bare(m.from) == m.from and not String.starts_with?(m.text, "!"),
      do: Process.send_after(self(), {:label, m.from}, @label_ms)

    %{state | chat: ChatRules.heard(state.chat, m.from, now())}
  end

  defp told(state, :server_entity_death_state, %{unit_id: guid, dead: true})
       when guid == state.view.guid,
       do: stopped(state, "dead")

  defp told(state, _name, _message), do: state

  # The server holds one press through the global cooldown; a later press takes its place without a word.
  defp cast_began(state, client_cast_id, cast_id) do
    earlier = for {{:cast, id} = key, _} <- state.awaited, id < client_cast_id, do: key

    earlier
    |> Enum.sort()
    |> Enum.reduce(state, &answered(&2, &1, false, %{reason: "replaced"}))
    |> answered({:cast, client_cast_id}, true, %{cast: cast_id})
  end

  # Pushed, pulled, carried: the bot is where the server says, and its walk is over.
  defp moved_by_server(state, :server_entity_command, %{guid: guid, position: {_, _, _}}, before)
       when guid == before.guid do
    if View.distance(before.position, state.view.position) > 1.0,
      do: stopped(state, "moved"),
      else: state
  end

  defp moved_by_server(state, _name, _message, _before), do: state

  defp free_stuck_cast(%{view: %{casting: nil}} = state), do: state

  defp free_stuck_cast(state) do
    if now() - (state.cast_since || 0) > @stuck_cast_ms,
      do: put_in(state.view.casting, nil),
      else: state
  end

  # -- intents -----------------------------------------------------------------------------------------------

  defp intend(state, message) do
    id = message["id"]
    :telemetry.execute([:bezgelor, :bot, :asked], %{count: 1}, %{})

    with :ok <- ready(state),
         :ok <- awake(state, message),
         {:ok, state} <- spend(state) do
      cast_id = state.cast_id + 1

      state
      |> Map.put(:cast_id, cast_id)
      |> carry_out(id, message, Intents.plan(state.view, message, cast_id))
    else
      {:refuse, reason, details} -> refused(state, id, message, reason, details)
    end
  end

  defp ready(%{phase: :playing}), do: :ok
  defp ready(_state), do: {:refuse, :loading, %{}}

  defp awake(%{tier: "parked"}, %{"intent" => intent}) when intent not in ["move_to", "stop"],
    do: {:refuse, :parked, %{}}

  defp awake(_state, _message), do: :ok

  # So many intents a second, saved up for one second.
  defp spend(state) do
    rate = max(Config.get(:limits, :intents_per_s) * @tiers[state.tier].intents, 1.0)
    tokens = min(rate, state.tokens + (now() - state.tokens_at) * rate / 1000)
    state = %{state | tokens: tokens, tokens_at: now()}

    if tokens >= 1.0,
      do: {:ok, %{state | tokens: tokens - 1.0}},
      else: {:refuse, :throttled, %{retry_ms: ceil((1.0 - tokens) * 1000 / rate)}}
  end

  defp carry_out(state, id, message, {:send, messages, opts}) do
    for {opcode, payload} <- messages, do: send_client(state, opcode, payload)
    done(message, "sent")

    case opts[:await] do
      nil -> result(state, id, true, %{state: "sent"})
      key -> await(state, key, id)
    end
  end

  defp carry_out(state, id, message, {:move, to, opts}) do
    done(message, "moving")
    state = stopped(state, "new_move")
    token = make_ref()
    speed = speed(state, opts[:walk])
    eta = round(way(state.view.position, to) / speed * 1000)
    send(self(), {:step, token})

    %{state | move: %{to: to, walk: opts[:walk], id: id, token: token}}
    |> result(id, true, %{state: "moving", eta_ms: eta})
  end

  defp carry_out(state, id, message, :stop) do
    done(message, "sent")
    state |> stopped("stop") |> result(id, true, %{state: "sent"})
  end

  defp carry_out(state, id, message, {:face, yaw}) do
    done(message, "sent")
    state = put_in(state.view.yaw, yaw)
    walk(state, state.view.position, if(state.move, do: nil, else: {0.0, 0.0, 0.0}))
    result(state, id, true, %{state: "sent"})
  end

  defp carry_out(state, id, message, {:chat, channel, what}) do
    case ChatRules.allow(state.chat, channel, what, now()) do
      {:ok, chat} ->
        {opcode, payload} =
          case {channel, what} do
            {:whisper, {to, text}} -> {:client_chat_whisper, ClientMessages.whisper(to, text)}
            {:say, text} -> {:client_chat, ClientMessages.chat(4, text)}
            {:party, text} -> {:client_chat, ClientMessages.chat(7, text)}
          end

        send_client(state, opcode, payload)
        done(message, "sent")
        result(%{state | chat: chat}, id, true, %{state: "sent"})

      {:wait, ms} ->
        refused(state, id, message, :quiet, %{retry_ms: ms})

      :no ->
        refused(state, id, message, :not_spoken_to, %{})
    end
  end

  defp carry_out(state, id, message, {:refuse, reason, details}),
    do: refused(state, id, message, reason, details)

  defp refused(state, id, message, reason, details) do
    :telemetry.execute([:bezgelor, :bot, :refused], %{count: 1}, %{
      intent: message["intent"],
      reason: reason
    })

    result(state, id, false, Map.put(details, :reason, to_string(reason)))
  end

  defp done(message, result),
    do:
      :telemetry.execute([:bezgelor, :bot, :intent], %{count: 1}, %{
        intent: message["intent"],
        result: result
      })

  defp await(state, key, id) do
    Process.send_after(self(), {:no_answer, key}, @answer_ms)
    put_in(state.awaited[key], id)
  end

  defp answered(state, key, ok?, details) do
    case Map.pop(state.awaited, key) do
      {nil, _} -> state
      {id, awaited} -> result(%{state | awaited: awaited}, id, ok?, details)
    end
  end

  defp result(state, id, ok?, details),
    do: push(state, Map.merge(%{op: "result", bot: id(state), id: id, ok: ok?}, details))

  # -- questions ---------------------------------------------------------------------------------------------

  defp answer(state, %{"op" => "state"} = m),
    do: push(state, %{op: "state", bot: id(state), ref: m["ref"], state: View.state(state.view)})

  defp answer(state, %{"op" => "subscribe", "kinds" => kinds}) when is_list(kinds),
    do: %{state | subscribed: MapSet.new(kinds)}

  defp answer(state, %{"op" => "subscribe"}), do: %{state | subscribed: :all}

  defp answer(state, %{"op" => "trace", "text" => text}) when is_binary(text),
    do: %{state | traces: Enum.take([String.slice(text, 0, 500) | state.traces], @traces)}

  defp answer(state, _message), do: state

  # -- walking -----------------------------------------------------------------------------------------------

  # A step every 125 ms. Through a cast of its own the bot stands, then walks on. The way is measured on the
  # ground: how high the program thought the place is does not matter where the terrain says it.
  defp step(%{move: move, view: view} = state) do
    Process.send_after(self(), {:step, move.token}, @step_ms)

    if view.casting do
      state
    else
      speed = speed(state, move.walk)
      {x1, y1, z1} = view.position
      {x2, y2, z2} = move.to
      left = way(view.position, move.to)
      stride = speed * @step_ms / 1000
      yaw = Intents.yaw(view.position, move.to)

      if left <= stride do
        to = ground(view.world, move.to)
        state = %{state | view: %{view | position: to, yaw: yaw}, move: nil}
        walk(state, to, {0.0, 0.0, 0.0})
        perceive(state, [["pos", view.guid, View.point(to)], ["arrived", move.id]])
      else
        part = stride / left
        velocity = {(x2 - x1) / left * speed, 0.0, (z2 - z1) / left * speed}

        to =
          ground(
            view.world,
            {x1 + (x2 - x1) * part, y1 + (y2 - y1) * part, z1 + (z2 - z1) * part}
          )

        state = %{state | view: %{view | position: to, yaw: yaw}}
        walk(state, to, velocity)
        perceive(state, [["pos", view.guid, View.point(to)]])
      end
    end
  end

  defp way({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x2 - x1) ** 2 + (z2 - z1) ** 2)

  # The terrain under the straight line, where it is near: a bridge or a floor is not the terrain.
  defp ground(world, {x, y, z}) do
    case BezgelorData.Terrain.height_at(world, x, z) do
      height when is_float(height) and abs(height - y) < 3.0 -> {x, height, z}
      _ -> {x, y, z}
    end
  end

  defp walk(state, position, velocity),
    do:
      send_client(
        state,
        :client_entity_command,
        ClientMessages.walk(now() - state.started_at, position, velocity, state.view.yaw)
      )

  defp speed(state, walk?),
    do: @run_speed * max(state.view.speed, 0.1) * if(walk?, do: @walk_factor, else: 1.0)

  defp stopped(%{move: nil} = state, _why), do: state

  defp stopped(%{move: move} = state, why) do
    if why in ["stop", "dead"], do: walk(state, state.view.position, {0.0, 0.0, 0.0})
    perceive(%{state | move: nil}, [["stopped", move.id, why]])
  end

  # -- towards the program -----------------------------------------------------------------------------------

  defp attached(%{request: nil} = state), do: state

  defp attached(state) do
    :telemetry.execute([:bezgelor, :bot, :attach], %{count: 1}, %{origin: state.profile.origin})

    push(%{state | request: nil}, %{
      op: "attached",
      ref: state.request.ref,
      bot: id(state),
      character: state.profile.character.name,
      self: View.self_state(state.view),
      tier: state.tier
    })
  end

  # What came into view while it loaded, or while another program had it, is news to this one.
  defp look_around(%{view: view} = state) do
    units = for {guid, unit} <- view.units, do: ["enter", guid, View.shown(unit)]
    # `self`: the bot's unit has another id in the next world.
    perceive(state, [
      ["world", view.world, View.point(view.position)],
      ["self", view.guid] | units
    ])
  end

  defp detached(state, reason) do
    :telemetry.execute([:bezgelor, :bot, :detach], %{count: 1}, %{reason: reason})
    if state.session, do: send(state.session, {:detached, id(state), reason})
    state
  end

  # The program is gone: stand still and wait for it.
  defp alone(state) do
    grace = Process.send_after(self(), :grace_over, Config.get(:grace_ms))
    state = stopped(%{state | session: nil, session_ref: nil, grace: grace, awaited: %{}}, "stop")
    clear_backlog(state)
  end

  defp clear_backlog(state),
    do: %{state | events: [], event_count: 0, positions: %{}, waiting_since: nil}

  defp push(%{session: nil} = state, _message), do: state

  defp push(state, message) do
    send(state.session, {:push, Jason.encode_to_iodata!(message)})
    state
  end

  defp perceive(%{session: nil} = state, _percepts), do: state
  defp perceive(%{phase: :entering} = state, _percepts), do: state
  defp perceive(state, []), do: state

  defp perceive(state, percepts) do
    Enum.reduce(percepts, state, &keep/2) |> schedule()
  end

  defp keep([kind | _] = percept, state) do
    cond do
      state.subscribed != :all and kind not in state.subscribed ->
        state

      kind == "pos" ->
        put_in(state.positions[Enum.at(percept, 1)], percept)

      kind == "leave" ->
        add(%{state | positions: Map.delete(state.positions, Enum.at(percept, 1))}, percept)

      true ->
        add(state, percept)
    end
  end

  defp add(state, percept),
    do: %{state | events: [percept | state.events], event_count: state.event_count + 1}

  defp schedule(%{flush: nil, in_flight: false} = state) do
    if state.events == [] and state.positions == %{},
      do: state,
      else: %{state | flush: Process.send_after(self(), :flush, @tiers[state.tier].batch)}
  end

  defp schedule(state), do: state

  defp flush(%{session: nil} = state), do: state
  defp flush(%{in_flight: true} = state), do: state
  defp flush(%{events: [], positions: positions} = state) when positions == %{}, do: state

  defp flush(state) do
    events = Enum.reverse(state.events, Map.values(state.positions))

    frame =
      Jason.encode_to_iodata!(%{
        op: "see",
        bot: id(state),
        t: now() - state.started_at,
        ev: events
      })

    send(state.session, {:see, self(), frame})
    %{clear_backlog(state) | in_flight: true, waiting_since: now()}
  end

  defp bound_backlog(%{in_flight: true, session: session} = state) when is_pid(session) do
    if state.event_count > @max_events or now() - state.waiting_since > @max_wait_ms do
      Logger.info("[Bots] a program reads too slowly: its connection is closed")
      send(session, {:close, :too_slow})

      # The session may be stuck writing: then its socket's send timeout ends it. The body does not wait for that.
      Process.demonitor(state.session_ref, [:flush])
      alone(%{state | in_flight: false})
    else
      state
    end
  end

  defp bound_backlog(state), do: state

  defp id(state), do: bot_id(state.profile.character_id)

  defp send_client(state, opcode, payload),
    do: Connection.client_message(state.conn, opcode, payload)

  defp now, do: System.monotonic_time(:millisecond)
end
