defmodule BezgelorBots.Manager do
  @moduledoc """
  The server's half of population control (docs/plans/2026-12-14-player-bots-spec.md, 4.5 and 11): which bots may be
  in the world, how fast they enter, how awake each is, and the switch that sends them all home. No program can argue
  with it.

  Limits count by owner. The operator's own program is held by the total only.
  """

  use GenServer

  alias BezgelorBots.{Body, Config, Roster}
  alias BezgelorDb.Bots
  alias BezgelorWorld.BotDice
  alias BezgelorWorld.Telemetry.Store

  require Logger

  @balance_ms 2_000
  # Shares of the zone tick alert threshold (Telemetry.Alerts): no bot wakes in a zone over the first, and those awake
  # there are parked over the second. Designed values.
  @wake_under 0.6
  @park_over 0.8
  @alert_tick_ms 125.0

  defstruct on: true, queue: :queue.new(), queued: %{}, online: %{}, wrong: %{}

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  Bring an owner's bots into the world. `entries` are the request's; the answer has the refused ones at once and how
  many wait, and each `attached` follows from its body.
  """
  @spec attach(map(), [map()], term(), pid()) :: %{
          count: non_neg_integer(),
          eta_ms: non_neg_integer(),
          refused: [map()]
        }
  def attach(owner, entries, ref, session),
    do: GenServer.call(__MODULE__, {:attach, owner, entries, ref, session}, 30_000)

  @doc "Log bots of an owner out, by character id."
  @spec detach([integer()], atom()) :: :ok
  def detach(character_ids, reason),
    do: GenServer.cast(__MODULE__, {:detach, character_ids, reason})

  @doc "Whether the character is in the world or waits to enter."
  @spec online?(integer()) :: boolean()
  def online?(character_id), do: GenServer.call(__MODULE__, {:online?, character_id})

  @doc "Log out every bot of an owner, or of one token (`{:owner, id}`, `{:token, id}`): no grace."
  def cut_off(which), do: GenServer.cast(__MODULE__, {:cut_off, which})

  @doc "The kill switch: every bot logs out, and none enters until it is switched on again."
  @spec switch(boolean()) :: :ok
  def switch(on?), do: GenServer.call(__MODULE__, {:switch, on?})

  @doc "For the admin page: the switch, the queue, and a line per bot."
  @spec status() :: map()
  def status, do: GenServer.call(__MODULE__, :status)

  @doc "A wrong token came from this address."
  def wrong_token(address), do: GenServer.cast(__MODULE__, {:wrong_token, address})

  @spec blocked?(String.t()) :: boolean()
  def blocked?(address), do: GenServer.call(__MODULE__, {:blocked?, address})

  # ----------------------------------------------------------------------------------------------------------

  @impl true
  def init(_) do
    :telemetry.detach(__MODULE__)

    :ok =
      :telemetry.attach_many(
        __MODULE__,
        [
          [:bezgelor, :bot, :token_revoked],
          [:bezgelor, :account, :role_removed],
          [:bezgelor, :account, :suspended],
          [:bezgelor, :account, :closed]
        ],
        &__MODULE__.handle_event/4,
        nil
      )

    Process.send_after(self(), :balance, @balance_ms)
    {:ok, %__MODULE__{}, {:continue, :next_login}}
  end

  @doc false
  # A token, a role or an account is gone: its sessions end now, and their bots with them.
  def handle_event([:bezgelor, :bot, :token_revoked], _m, %{token_id: id}, _),
    do: cut_off({:token, id})

  def handle_event([:bezgelor, :account, :role_removed], _m, %{account_id: id}, _),
    do: cut_off({:role, id})

  def handle_event(_event, _m, %{account_id: id}, _), do: cut_off({:owner, id})

  @impl true
  def handle_continue(:next_login, state), do: {:noreply, schedule_login(state)}

  @impl true
  def handle_call({:attach, owner, entries, ref, session}, _from, state) do
    {refused, state} =
      Enum.reduce(entries, {[], state}, fn entry, {refused, state} ->
        case admit(owner, entry, ref, session, state) do
          {:ok, state} ->
            {refused, state}

          {:error, reason, details} ->
            {[Map.merge(%{character: name(entry), ok: false, reason: reason}, details) | refused],
             state}
        end
      end)

    count = length(entries) - length(refused)
    eta = round(:queue.len(state.queue) * login_ms())
    {:reply, %{count: count, eta_ms: eta, refused: Enum.reverse(refused)}, state}
  end

  def handle_call({:online?, id}, _from, state), do: {:reply, known?(state, id), state}

  def handle_call({:switch, on?}, _from, state) do
    Logger.warning("[Bots] switched #{if on?, do: "on", else: "off"}")
    state = %{state | on: on?}

    if on? do
      {:reply, :ok, state}
    else
      for {_id, bot} <- state.online, do: stop(bot.pid, :bots_off)

      for {_id, wait} <- state.queued,
          do: send(wait.session, {:not_attached, wait.ref, wait.name, :bots_off})

      {:reply, :ok, %{state | queue: :queue.new(), queued: %{}}}
    end
  end

  def handle_call(:status, _from, state) do
    online =
      for {id, bot} <- state.online,
          do:
            bot
            |> Map.take([
              :name,
              :owner,
              :tier,
              :near,
              :world,
              :token,
              :level,
              :doing,
              :note,
              :memory,
              :online_s
            ])
            |> Map.put(:character_id, id)

    {:reply,
     %{
       on: state.on,
       waiting: map_size(state.queued),
       online: online,
       limits: Config.get(:limits)
     }, state}
  end

  def handle_call({:blocked?, address}, _from, state) do
    {count, since} = Map.get(state.wrong, address, {0, 0})
    {:reply, count >= Config.get(:wrong_tokens_per_min) and now() - since < 60_000, state}
  end

  @impl true
  def handle_cast({:detach, ids, reason}, state) do
    for id <- ids, bot = state.online[id], do: stop(bot.pid, reason)
    {:noreply, %{state | queued: Map.drop(state.queued, ids)}}
  end

  # A removed role may have been another one: the permission decides.
  def handle_cast({:cut_off, {:role, account_id}}, state) do
    if BezgelorDb.Authorization.has_permission?(account_id, "bots.run"),
      do: {:noreply, state},
      else: handle_cast({:cut_off, {:owner, account_id}}, state)
  end

  def handle_cast({:cut_off, {kind, id} = which}, state) when kind in [:token, :owner] do
    Registry.dispatch(BezgelorBots.Sessions, which, fn sessions ->
      for {pid, _} <- sessions, do: send(pid, {:close, :cut_off})
    end)

    for {_id, bot} <- state.online, Map.get(bot, kind) == id, do: stop(bot.pid, :cut_off)

    {:noreply,
     %{state | queued: Map.reject(state.queued, fn {_, wait} -> Map.get(wait, kind) == id end)}}
  end

  def handle_cast({:wrong_token, address}, state) do
    {count, since} = Map.get(state.wrong, address, {0, now()})
    {count, since} = if now() - since >= 60_000, do: {0, now()}, else: {count, since}

    if count + 1 == Config.get(:wrong_tokens_per_min),
      do:
        Logger.warning(
          "[Bots] #{count + 1} wrong Bot Link tokens in a minute from #{address}: refused for a while"
        )

    {:noreply, put_in(state.wrong[address], {count + 1, since})}
  end

  @impl true
  def handle_info(:login, state) do
    state = if state.on, do: next_login(state), else: state
    {:noreply, schedule_login(state)}
  end

  # A body's look around (BezgelorBots.Body, every 2 s)
  def handle_info({:seen, id, seen}, state) do
    case state.online do
      %{^id => bot} -> {:noreply, put_in(state.online[id], Map.merge(bot, seen))}
      _ -> {:noreply, state}
    end
  end

  def handle_info(:balance, state) do
    Process.send_after(self(), :balance, @balance_ms)
    fresh = Map.filter(state.wrong, fn {_, {_, since}} -> now() - since < 60_000 end)
    {:noreply, balance(%{state | wrong: fresh})}
  end

  def handle_info({:DOWN, _ref, :process, pid, _reason}, state) do
    {gone, online} = Map.split_with(state.online, fn {_, bot} -> bot.pid == pid end)
    for {id, _bot} <- gone, do: BotDice.stop(id)
    {:noreply, %{state | online: online}}
  end

  def handle_info(_message, state), do: {:noreply, state}

  # -- entering ----------------------------------------------------------------------------------------------

  defp admit(owner, entry, ref, session, state) do
    with :ok <- if(state.on, do: :ok, else: {:error, :bots_off, %{}}),
         {:ok, seed} <- seed(entry),
         {:ok, profile} <- find(owner, entry),
         {:offline, _} <- {here(state, profile.character_id), profile},
         :ok <- room(owner, state),
         {:ok, profile} <- raised(owner, profile, entry["level"]) do
      id = profile.character_id

      wait = %{
        profile: profile,
        name: profile.character.name,
        ref: ref,
        session: session,
        owner: owner.id,
        token: owner.token,
        seed: seed
      }

      {:ok, %{state | queue: :queue.in(id, state.queue), queued: Map.put(state.queued, id, wait)}}
    else
      {{:online, bot}, profile} ->
        take_over(owner, bot, profile, entry, {ref, session}, state)

      {:queued, _} ->
        {:error, :already_attached, %{}}

      error ->
        error
    end
  end

  # What a server does not allow is said, not passed over in silence.
  defp seed(%{"seed" => seed}) when seed != nil do
    cond do
      not Config.seeds?() -> {:error, :seed_not_allowed, %{}}
      is_integer(seed) and seed in 0..0xFFFF_FFFF -> {:ok, seed}
      true -> {:error, :invalid, %{field: "seed"}}
    end
  end

  defp seed(_entry), do: {:ok, nil}

  defp find(owner, %{"character" => name}) when is_binary(name) do
    case Bots.get_owned(owner.id, Config.realm_id(), name) do
      # The same for a bot of somebody else and for none
      nil -> {:error, :no_such_bot, %{}}
      profile -> {:ok, profile}
    end
  end

  defp find(_owner, _entry), do: {:error, :invalid, %{field: "character"}}

  defp here(state, id) do
    cond do
      bot = state.online[id] -> {:online, bot}
      Map.has_key?(state.queued, id) -> :queued
      true -> :offline
    end
  end

  # After a drop the bot still stands there. Its dice go on, but for another seed.
  defp take_over(owner, bot, profile, entry, {ref, session}, state) do
    case Body.attach(bot.pid, session, %{ref: ref}) do
      :ok ->
        id = profile.character_id
        seed = entry["seed"]
        if seed != nil and seed != BotDice.seed(id), do: BotDice.start(id, seed)
        send(session, {:body, profile.character_id, bot.pid})
        {:ok, put_in(state.online[profile.character_id], %{bot | token: owner.token})}

      {:error, reason} ->
        {:error, reason, %{}}
    end
  catch
    :exit, _ -> {:error, :leaving, %{retry_ms: 1_000}}
  end

  defp room(owner, state) do
    limits = Config.get(:limits)
    all = map_size(state.online) + map_size(state.queued)

    own =
      Enum.count(state.online, fn {_, b} -> b.owner == owner.id end) +
        Enum.count(state.queued, fn {_, w} -> w.owner == owner.id end)

    cond do
      all >= limits.total ->
        {:error, :world_full, %{max: limits.total}}

      not owner.operator and own >= limits.per_owner ->
        {:error, :limit_online, %{max: limits.per_owner}}

      true ->
        :ok
    end
  end

  defp raised(_owner, profile, nil), do: {:ok, profile}

  defp raised(owner, profile, level) do
    with {:ok, _} <- Roster.set_level(owner, profile, level),
         do: {:ok, Bots.get_owned(owner.id, Config.realm_id(), profile.character.name)}
  end

  defp next_login(state) do
    case :queue.out(state.queue) do
      {:empty, _} ->
        state

      {{:value, id}, queue} ->
        state = %{state | queue: queue}

        case Map.pop(state.queued, id) do
          # Cancelled while it waited
          {nil, _} -> next_login(state)
          {wait, queued} -> log_in(wait, id, %{state | queued: queued})
        end
    end
  end

  defp log_in(wait, id, state) do
    with true <- Process.alive?(wait.session),
         :ok <- dice(id, wait.seed),
         {:ok, pid} <-
           DynamicSupervisor.start_child(BezgelorBots.BodySupervisor, {Body, wait.profile}),
         :ok <- Body.attach(pid, wait.session, %{ref: wait.ref}) do
      Process.monitor(pid)
      send(wait.session, {:body, id, pid})

      bot = %{
        pid: pid,
        name: wait.name,
        owner: wait.owner,
        token: wait.token,
        tier: "warm",
        near: false,
        world: nil,
        level: wait.profile.character.level,
        doing: "entering",
        note: nil,
        memory: 0,
        online_s: 0
      }

      put_in(state.online[id], bot)
    else
      false ->
        state

      {:error, reason} ->
        Logger.warning("[Bots] #{wait.name} did not enter: #{inspect(reason)}")
        send(wait.session, {:not_attached, wait.ref, wait.name, :login_failed})
        state
    end
  catch
    :exit, _ ->
      send(wait.session, {:not_attached, wait.ref, wait.name, :login_failed})
      state
  end

  defp dice(id, nil), do: BotDice.stop(id)
  defp dice(id, seed), do: BotDice.start(id, seed)

  defp schedule_login(state) do
    Process.send_after(self(), :login, round(login_ms()))
    state
  end

  defp login_ms, do: 1000 / max(Config.get(:limits, :logins_per_s), 0.1)

  # -- how awake each bot is ---------------------------------------------------------------------------------

  defp balance(%{online: online} = state) when online == %{}, do: state

  defp balance(state) do
    activity = Config.get(:activity)
    load = if activity.throttle, do: zone_load(), else: %{}
    tiers = tiers(state.online, activity, load)

    online =
      Map.new(state.online, fn {id, bot} ->
        if tiers[id] != bot.tier, do: Body.set_tier(bot.pid, tiers[id])
        {id, %{bot | tier: tiers[id]}}
      end)

    %{state | online: online}
  end

  @doc """
  The tier of each bot: `hot` near a person or in a group with one, `warm` as far as the share of bots that may be
  awake alone goes and the bot's zone has headroom, else `parked`. A bot that is warm stays so before another wakes.
  `load` is each world's tick time as a share of its alert threshold.
  """
  @spec tiers(map(), map(), map()) :: %{integer() => String.t()}
  def tiers(online, activity, load) do
    {near, alone} = Enum.split_with(online, fn {_, bot} -> bot.near end)
    {hot, over} = near |> Enum.sort() |> Enum.split(activity.max_hot)
    budget = max(activity.min_warm, floor(map_size(online) * activity.max_warm_share))

    {warm, parked} =
      (over ++ alone)
      |> Enum.sort_by(fn {id, bot} -> {bot.tier == "parked", id} end)
      |> Enum.split_with(fn {_, bot} ->
        share = Map.get(load, bot.world, 0.0)
        if bot.tier == "parked", do: share < @wake_under, else: share < @park_over
      end)
      |> then(fn {may, must_not} ->
        {warm, rest} = Enum.split(may, budget)
        {warm, rest ++ must_not}
      end)

    for {tier, bots} <- [{"hot", hot}, {"warm", warm}, {"parked", parked}],
        {id, _} <- bots,
        into: %{},
        do: {id, tier}
  end

  defp zone_load do
    for zone <- Store.zone_stats(), reduce: %{} do
      load ->
        Map.update(
          load,
          zone.zone_id,
          zone.p95_ms / @alert_tick_ms,
          &max(&1, zone.p95_ms / @alert_tick_ms)
        )
    end
  end

  # -- parts -------------------------------------------------------------------------------------------------

  # A logout takes a moment: not in this process.
  defp stop(pid, reason),
    do: Task.Supervisor.start_child(BezgelorBots.Tasks, fn -> Body.log_out(pid, reason) end)

  defp known?(state, id), do: Map.has_key?(state.online, id) or Map.has_key?(state.queued, id)
  defp name(%{"character" => name}) when is_binary(name), do: String.slice(name, 0, 60)
  defp name(_), do: nil
  defp now, do: System.monotonic_time(:millisecond)
end
