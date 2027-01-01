defmodule BezgelorBots.Session do
  @moduledoc """
  One connection of a bot program (docs/design/bot-link.md). It signs in with a token, then runs any number of its
  owner's bots; every message names its bot.

  What a token may do is read from the owner's account at sign-in and again at every heartbeat. A revoked token, a removed
  role or a suspended account closes the connection at once (`BezgelorBots.Manager`).

  How the program talks (`BezgelorBots.programs/0`) is counted here and written down at each heartbeat, not at each
  message.

  Tokens are never logged, and a refusal does not say why, nor whether the token exists.
  """

  @behaviour WebSock

  alias BezgelorBots.{Answers, Body, Config, Manager, Roster}
  alias BezgelorDb.{Accounts, Authorization, BotTokens, Bots}

  require Logger

  @protocol "botlink.v1"
  @max_list 100
  @bot_ops ~w(state subscribe trace)

  @impl true
  def init(%{address: address}) do
    Process.send_after(self(), :sign_in_over, Config.get(:sign_in_ms))
    Process.send_after(self(), :heartbeat, Config.get(:heartbeat_ms))

    {:ok,
     %{
       address: address,
       owner: nil,
       id: nil,
       bots: %{},
       client: nil,
       heard_at: now(),
       errors: {0, 0},
       # Since the last heartbeat, and since it signed in
       asked: 0,
       faults: 0,
       beat_at: now(),
       # When the ping was sent that is not answered yet, and how long the last answer took
       pinged_at: nil,
       latency_ms: nil
     }}
  end

  # -- from the program --------------------------------------------------------------------------------------

  @impl true
  def handle_in({text, opcode: :text}, state) do
    state = %{state | heard_at: now(), asked: state.asked + 1}

    case Jason.decode(text) do
      {:ok, %{"op" => op} = message} when is_binary(op) -> handle_op(op, message, state)
      _ -> error(state, "malformed", nil)
    end
  end

  def handle_in({_binary, _opcode}, state),
    do: error(%{state | heard_at: now()}, "malformed", nil)

  @impl true
  def handle_control({_payload, opcode: :pong}, %{pinged_at: at} = state) when at != nil do
    ms = now() - at
    :telemetry.execute([:bezgelor, :bot, :link], %{latency_ms: ms}, %{})
    {:ok, %{state | heard_at: now(), pinged_at: nil, latency_ms: ms}}
  end

  def handle_control(_frame, state), do: {:ok, %{state | heard_at: now()}}

  defp handle_op("hello", message, %{owner: nil} = state), do: sign_in(message, state)
  defp handle_op(_op, _message, %{owner: nil} = state), do: close(state, "sign_in_first")
  defp handle_op("hello", message, state), do: error(state, "already_signed_in", message["ref"])
  defp handle_op("ping", message, state), do: reply(state, %{op: "pong", ref: message["ref"]})

  defp handle_op("create", %{"bots" => bots} = message, state),
    do: once(message, bots, "created", state, fn spec -> created(state.owner, spec) end)

  defp handle_op("delete", %{"bots" => names} = message, state),
    do: once(message, names, "deleted", state, fn name -> deleted(state.owner, name) end)

  defp handle_op("list", message, state) do
    bots =
      for profile <- Bots.list(state.owner.id, Config.realm_id()) do
        c = profile.character

        c
        |> Roster.describe()
        |> Map.merge(%{
          character: c.name,
          level: c.level,
          online: Body.whereis(c.id) != nil,
          assigned_level: profile.assigned_level
        })
      end

    reply(state, %{op: "list", ref: message["ref"], bots: bots})
  end

  defp handle_op("attach", %{"bots" => entries} = message, state)
       when is_list(entries) and length(entries) in 1..@max_list do
    if Enum.all?(entries, &is_map/1) do
      answer = Manager.attach(state.owner, entries, message["ref"], self())
      reply(state, Map.merge(%{op: "queued", ref: message["ref"]}, answer))
    else
      error(state, "invalid", message["ref"])
    end
  end

  defp handle_op("detach", %{"bots" => ids} = message, state)
       when is_list(ids) and length(ids) <= @max_list do
    {known, unknown} = Enum.split_with(ids, &Map.has_key?(state.bots, &1))
    Manager.detach(Enum.map(known, &state.bots[&1].character_id), :asked)
    reply(state, %{op: "detaching", ref: message["ref"], bots: known, unknown: unknown})
  end

  defp handle_op("do", %{"bot" => bot} = message, state) do
    with_bot(state, bot, message, fn body -> Body.intent(body, self(), message) end)
  end

  defp handle_op(op, %{"bot" => bot} = message, state) when op in @bot_ops do
    with_bot(state, bot, message, fn body -> Body.ask(body, self(), message) end)
  end

  defp handle_op(op, message, state)
       when op in ~w(create delete attach detach do) or op in @bot_ops,
       do: error(state, "invalid", message["ref"])

  defp handle_op(_op, message, state), do: error(state, "unknown_op", message["ref"])

  defp with_bot(state, bot, message, fun) do
    case state.bots do
      %{^bot => %{pid: pid}} ->
        fun.(pid)
        {:ok, state}

      _ ->
        error(state, "no_such_bot", message["ref"] || message["id"])
    end
  end

  # -- signing in --------------------------------------------------------------------------------------------

  defp sign_in(%{"protocol" => protocol}, state) when protocol != @protocol,
    do: close(state, "unknown_protocol")

  defp sign_in(message, state) do
    with {:ok, token} <- BotTokens.verify(message["token"], Config.realm_id()),
         {:ok, owner} <- owner(token) do
      client = text(message["client"])
      program = %{owner: owner.id, token: token.id, client: client, since: DateTime.utc_now(:second)}
      Registry.register(BezgelorBots.Sessions, {:token, token.id}, program)
      Registry.register(BezgelorBots.Sessions, {:owner, owner.id}, nil)

      # A program that lost its connection names its earlier one, so that a request it repeats is known.
      id =
        text(message["session"]) ||
          "s-" <> Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false)

      Logger.info("[Bots] account #{owner.id} signed in with token #{token.id} (#{client})")
      limits = Config.get(:limits)

      limits =
        if owner.operator,
          do: %{online: limits.total, owned: nil},
          else: %{online: limits.per_owner, owned: limits.owned}

      reply(%{state | owner: owner, id: id, client: client}, %{
        op: "welcome",
        protocol: @protocol,
        session: id,
        world: BezgelorCore.Realm.name(),
        limits: Map.merge(limits, Map.take(Config.get(:limits), [:intents_per_s, :logins_per_s]))
      })
    else
      _ ->
        Manager.wrong_token(state.address)
        :telemetry.execute([:bezgelor, :bot, :sign_in_refused], %{count: 1}, %{})
        close(state, "not_accepted")
    end
  end

  defp owner(token) do
    with %{kind: "human", deleted_at: nil} = account <- Accounts.get_by_id(token.account_id),
         :ok <- Accounts.check_suspension(account),
         true <- Authorization.has_permission?(account.id, "bots.run") do
      {:ok,
       %{
         id: account.id,
         token: token.id,
         operator: Authorization.has_permission?(account.id, "bots.companions")
       }}
    else
      _ -> :error
    end
  end

  # -- making and removing bots ------------------------------------------------------------------------------

  defp created(owner, spec) do
    case Roster.create(owner, spec) do
      {:ok, %{character: c}} ->
        Map.merge(%{ok: true, character: c.name, level: c.level}, Roster.describe(c))

      {:error, reason, details} ->
        Map.merge(%{ok: false, reason: reason}, details)
    end
  end

  defp deleted(owner, name) when is_binary(name) do
    with %{} = profile <- Bots.get_owned(owner.id, Config.realm_id(), name),
         false <- online_after_leaving?(profile.character_id),
         :ok <- Bots.delete(profile) do
      %{ok: true, character: name}
    else
      nil -> %{ok: false, character: name, reason: :no_such_bot}
      true -> %{ok: false, character: name, reason: :online}
      {:error, _} -> %{ok: false, character: name, reason: :failed}
    end
  end

  defp deleted(_owner, _name), do: %{ok: false, reason: :invalid}

  # `detached` goes out when a bot starts to leave; it is online until its character is saved and it is gone. A
  # program that deletes its bot right after `detached` must not be told `online`: wait for it, a little. This runs
  # in a task (`once/5`), never in the connection.
  defp online_after_leaving?(character_id, waits \\ 25) do
    online? = Manager.online?(character_id)

    if online? and waits > 0 do
      Process.sleep(200)
      online_after_leaving?(character_id, waits - 1)
    else
      online?
    end
  end

  # A list of things to do once, each with its own result, away from the connection. The same `ref` again gets the
  # first answer (BezgelorBots.Answers).
  defp once(%{"ref" => ref}, list, op, state, fun)
       when is_list(list) and length(list) in 1..@max_list and (is_integer(ref) or is_binary(ref)) do
    key = {state.owner.id, state.id, ref}

    case Answers.claim(key) do
      :new ->
        session = self()

        {:ok, _} =
          Task.Supervisor.start_child(BezgelorBots.Tasks, fn ->
            answer = %{op: op, ref: ref, results: Enum.map(list, &safely(fun, &1))}
            Answers.put(key, answer)
            send(session, {:answer, answer})
          end)

        {:ok, state}

      :pending ->
        Process.send_after(self(), {:again, key}, 200)
        {:ok, state}

      {:answer, answer} ->
        reply(state, answer)
    end
  end

  defp once(message, _list, _op, state, _fun), do: error(state, "invalid", message["ref"])

  # One bad entry must not take the others' answers with it.
  defp safely(fun, entry) do
    fun.(entry)
  rescue
    error ->
      Logger.error("[Bots] " <> Exception.format(:error, error, __STACKTRACE__))
      %{ok: false, reason: :failed}
  catch
    :exit, reason ->
      Logger.error("[Bots] a request failed: #{inspect(reason, limit: 5)}")
      %{ok: false, reason: :failed}
  end

  # -- from the server ---------------------------------------------------------------------------------------

  @impl true
  def handle_info({:push, frame}, state), do: {:push, {:text, frame}, state}

  # A body's percepts. `:written` reaches this process after the frame has gone out.
  def handle_info({:see, body, frame}, state) do
    send(self(), {:written, body})
    {:push, {:text, frame}, state}
  end

  def handle_info({:written, body}, state) do
    Body.written(body)
    {:ok, state}
  end

  def handle_info({:answer, answer}, state), do: reply(state, answer)

  def handle_info({:again, key}, state) do
    case Answers.claim(key) do
      {:answer, answer} ->
        reply(state, answer)

      :pending ->
        Process.send_after(self(), {:again, key}, 200)
        {:ok, state}

      :new ->
        Answers.forget(key)
        {:ok, state}
    end
  end

  def handle_info({:body, character_id, pid}, state),
    do:
      {:ok,
       put_in(state.bots[Body.bot_id(character_id)], %{character_id: character_id, pid: pid})}

  def handle_info({:detached, bot, reason}, state),
    do:
      reply(%{state | bots: Map.delete(state.bots, bot)}, %{
        op: "detached",
        bot: bot,
        reason: reason
      })

  def handle_info({:not_attached, ref, name, reason}, state),
    do: reply(state, %{op: "not_attached", ref: ref, character: name, reason: reason})

  def handle_info({:close, reason}, state), do: close(state, to_string(reason))
  def handle_info(:sign_in_over, %{owner: nil} = state), do: close(state, "sign_in_first")
  def handle_info(:sign_in_over, state), do: {:ok, state}

  def handle_info(:heartbeat, state) do
    Process.send_after(self(), :heartbeat, Config.get(:heartbeat_ms))

    cond do
      now() - state.heard_at > Config.get(:silence_ms) ->
        close(state, "silent")

      state.owner != nil and not still_welcome?(state.owner) ->
        Manager.cut_off({:token, state.owner.token})
        close(state, "cut_off")

      true ->
        {:push, {:ping, ""}, state |> note_talk() |> Map.put(:pinged_at, now())}
    end
  end

  def handle_info(_message, state), do: {:ok, state}

  @impl true
  def terminate(_reason, _state), do: :ok

  # Under a key of its own: `{:token, id}`, by which a revoked token ends its sessions, is never away.
  defp note_talk(%{owner: nil} = state), do: state

  defp note_talk(state) do
    per_s = Float.round(state.asked * 1000 / max(now() - state.beat_at, 1), 1)
    talk = %{per_s: per_s, errors: state.faults, latency_ms: state.latency_ms}
    Registry.unregister(BezgelorBots.Sessions, :talk)
    {:ok, _} = Registry.register(BezgelorBots.Sessions, :talk, talk)
    %{state | asked: 0, beat_at: now()}
  end

  defp still_welcome?(owner),
    do: BotTokens.valid?(owner.token) and Authorization.has_permission?(owner.id, "bots.run")

  # -- parts -------------------------------------------------------------------------------------------------

  defp reply(state, message), do: {:push, {:text, Jason.encode_to_iodata!(message)}, state}

  # Ten a second close the connection.
  defp error(state, reason, ref) do
    {count, since} = state.errors
    {count, since} = if now() - since >= 1_000, do: {1, now()}, else: {count + 1, since}
    state = %{state | errors: {count, since}, faults: state.faults + 1}

    if count >= Config.get(:errors_per_s),
      do: close(state, "too_many_errors"),
      else: reply(state, %{op: "error", reason: reason, ref: ref})
  end

  defp close(state, reason),
    do:
      {:stop, :normal, {1008, reason}, [{:text, Jason.encode!(%{op: "error", reason: reason})}],
       state}

  defp text(value) when is_binary(value) and byte_size(value) in 1..100, do: value
  defp text(_), do: nil

  defp now, do: System.monotonic_time(:millisecond)
end
