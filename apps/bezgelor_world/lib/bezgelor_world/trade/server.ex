defmodule BezgelorWorld.Trade.Server do
  @moduledoc """
  One player-to-player trade: a process per pair, started by
  `BezgelorWorld.Trade.initiate/2`, ended with the trade. It owns the
  `BezgelorWorld.Trade.Core` state, delivers the packets and events the core
  produces, and does what the core can't:

    * **registration**: both players are registered by character id in
      `BezgelorWorld.Trade.Registry` (a unique key), so a player is in at most
      one trade and a second invite finds them busy atomically;
    * **offers**: an added item is read from the database and must be the
      player's own, in the main bags and tradable (`BezgelorWorld.Trade.Rules`);
      money is clamped to the balance and to the client's limit;
    * **the exchange**: when both players have committed, the traders are
      checked once more (range, alive, out of combat, same zone) and the
      offers go to `BezgelorDb.Trades.execute/3`, which moves everything or
      nothing; then the inventory packets and the economy events follow;
    * **cancelling**: a monitor on each connection (logout, disconnect), a
      periodic probe of the zone (`BezgelorWorld.Zone.TradeHooks`: range,
      death, combat, leaving the zone) and two timers (an unanswered invite, an
      idle window).

  Nothing in the zone's tick or a connection's loop waits on this process:
  handlers `cast` to it.
  """

  use GenServer, restart: :temporary

  alias BezgelorDb.{Friendships, Inventory, Trades}
  alias BezgelorProtocol.{Connection, PacketWriter}

  alias BezgelorProtocol.Packets.World.{
    NetworkItem,
    ServerCombatReward,
    ServerItemAdd,
    ServerItemDelete,
    ServerP2PTradeResult
  }

  alias BezgelorWorld.EconomyEvents
  alias BezgelorWorld.LogPlayer
  alias BezgelorWorld.Trade.{Core, Rules}
  alias BezgelorWorld.Zone.Instance

  require Logger

  @registry BezgelorWorld.Trade.Registry
  # CurrencyType Credits.
  @credits 1
  # Friendship type Ignore.
  @ignore 1

  ## Client API

  @doc """
  Start a trade. `args`: `:trade_id`, `:initiator` (`%{character_id, guid, name,
  connection}`), `:target_guid`, `:world` (`{world_id, instance_id}`); optional
  `:probe` (`fn guids -> %{guid => info} end`, default the zone's) and
  `:deliver` (`fn pid, packet -> any end`, default the connection's).
  """
  def start_link(args), do: GenServer.start_link(__MODULE__, args)

  @doc "A client request for the trade `character_id` is in."
  @spec request(integer(), term()) :: :ok | :no_trade
  def request(character_id, request) do
    case whereis(character_id) do
      nil ->
        :no_trade

      pid ->
        GenServer.cast(pid, {:request, character_id, request})
    end
  end

  # How long `leave/1` waits for an exchange, less than a login waits for it (`BezgelorProtocol.EntryHandover`).
  @leave_ms 2_500

  @doc "End the character's trade as a logout does, once what it is at is done (`BezgelorWorld.Trade.leave/1`)."
  @spec leave(integer()) :: :ok
  def leave(character_id) do
    if pid = whereis(character_id), do: GenServer.call(pid, {:leave, character_id}, @leave_ms)
    :ok
  catch
    # It ended by itself, or the exchange takes longer: that one is made whole or not at all.
    :exit, _ -> :ok
  end

  @doc "The trade process of a character, or nil."
  @spec whereis(integer()) :: pid() | nil
  def whereis(character_id) do
    case Registry.lookup(@registry, {:character, character_id}) do
      [{pid, _}] -> pid
      [] -> nil
    end
  end

  @doc "Every running trade: `[%{trade_id, phase, a, b}]` (for the portal)."
  @spec list() :: [map()]
  def list do
    @registry
    |> Registry.select([{{:"$1", :"$2", :_}, [], [{{:"$1", :"$2"}}]}])
    |> Enum.map(fn {_key, pid} -> pid end)
    |> Enum.uniq()
    |> Enum.flat_map(fn pid ->
      try do
        [GenServer.call(pid, :snapshot, 1_000)]
      catch
        :exit, _ -> []
      end
    end)
  end

  ## Server

  @impl true
  def init(args) do
    initiator = args.initiator

    case Registry.register(@registry, {:character, initiator.character_id}, nil) do
      {:ok, _} ->
        Logger.metadata(trade_id: args.trade_id)

        state = %{
          args: args,
          core: nil,
          trade_id: args.trade_id,
          conns: %{a: initiator.connection, b: nil},
          refs: %{},
          timers: %{},
          probe: Map.get(args, :probe) || default_probe(args.world),
          deliver: Map.get(args, :deliver) || (&deliver/2)
        }

        {:ok, state, {:continue, :begin}}

      {:error, {:already_registered, _pid}} ->
        {:stop, :busy}
    end
  end

  # -- starting ----------------------------------------------------------------------

  @impl true
  def handle_continue(:begin, state) do
    about(state.args.initiator.character_id, fn -> begin(state) end)
  end

  # A trade has two players: the log lines of a request name the one who asked, not the one who began the trade.
  defp about(character_id, fun), do: LogPlayer.during([character_id: character_id], fun)

  defp begin(state) do
    a = state.args.initiator
    target_guid = state.args.target_guid

    with {:ok, probes} <- probe(state, [a.guid, target_guid]),
         {:ok, target} <- check_start(probes, a, target_guid),
         :ok <- register_target(target) do
      core =
        Core.new(
          state.trade_id,
          %{character_id: a.character_id, guid: a.guid, name: a.name},
          %{character_id: target.character_id, guid: target_guid, name: target.name},
          now()
        )

      state = %{state | core: core, conns: %{state.conns | b: target.connection}}
      state = monitor(state, :a) |> monitor(:b)
      state = start_timer(state, :invite, Rules.setting(:invite_timeout_ms))

      Logger.info("[Trade] #{a.name} invites #{target.name}")
      process(state, Core.invite(core))
    else
      {:refuse, code, reason} ->
        refuse_start(state, code, reason)
    end
  end

  defp check_start(probes, a, target_guid) do
    me = probes[a.guid]
    target = probes[target_guid]

    cond do
      me == nil -> {:refuse, :error_initiating, :not_in_zone}
      target == nil or target.connection == nil -> {:refuse, :missing_player, :missing}
      target.character_id == a.character_id -> {:refuse, :error_initiating, :self}
      not me.alive? -> {:refuse, :error_initiating, :dead}
      me.in_combat? -> {:refuse, :error_initiating, :combat}
      out_of_range?(me, target, Rules.setting(:invite_range)) -> {:refuse, :error_initiating, :range}
      not target.alive? -> {:refuse, :target_not_allowed_to_trade, :target_dead}
      target.in_combat? -> {:refuse, :target_not_allowed_to_trade, :target_combat}
      me.faction != target.faction -> {:refuse, :target_not_allowed_to_trade, :faction}
      ignoring?(target.character_id, a.character_id) -> {:refuse, :target_not_allowed_to_trade, :ignoring}
      true -> {:ok, target}
    end
  end

  defp ignoring?(target_character_id, character_id) do
    case Friendships.get_pair(target_character_id, character_id) do
      %{type: @ignore} -> true
      _ -> false
    end
  rescue
    _ -> false
  end

  defp register_target(target) do
    case Registry.register(@registry, {:character, target.character_id}, nil) do
      {:ok, _} -> :ok
      {:error, {:already_registered, _}} -> {:refuse, :target_busy, :busy}
    end
  end

  defp refuse_start(state, code, reason) do
    a = state.args.initiator
    Logger.warning("[Trade] #{a.name} can't start a trade: #{reason}")
    state.deliver.(state.conns.a, %ServerP2PTradeResult{result: code, cancelled: true})

    Bezgelor.Events.emit(:trade_declined, %{
      character_id: a.character_id,
      trade_id: state.trade_id,
      reason: reason,
      phase: :refused
    })

    {:stop, :normal, state}
  end

  # -- requests ----------------------------------------------------------------------

  @impl true
  def handle_cast({:request, character_id, request}, %{core: core} = state) when core != nil do
    case Core.who(core, character_id) do
      nil ->
        {:noreply, state}

      who ->
        about(character_id, fn ->
          Logger.debug("[Trade] #{who} #{inspect(request)}")
          handle_request(touch(state), who, request)
        end)
    end
  end

  def handle_cast({:request, _character_id, _request}, state), do: {:noreply, state}

  defp handle_request(state, who, :accept_invite),
    do: apply_core(state, Core.accept_invite(state.core, who, now()), who, :accept_invite)

  defp handle_request(state, who, :decline_invite),
    do: apply_core(state, Core.decline_invite(state.core, who), who, :decline_invite)

  defp handle_request(state, who, :cancel), do: cancel(state, :cancelled, who)

  defp handle_request(state, who, :commit),
    do: apply_core(state, Core.commit(state.core, who), who, :commit)

  defp handle_request(state, who, {:remove_item, guid}),
    do: apply_core(state, Core.remove_item(state.core, who, guid), who, :remove_item)

  defp handle_request(state, who, {:set_money, amount}) do
    party = Map.fetch!(state.core, who)
    balance = Inventory.get_currency(party.character_id, :gold)
    credits = amount |> min(balance) |> min(Rules.max_credits()) |> max(0)

    if credits != amount,
      do: Logger.info("[Trade] #{party.name} asked for #{amount} credits, clamped to #{credits}")

    apply_core(state, Core.set_credits(state.core, who, credits), who, :set_money)
  end

  defp handle_request(state, who, {:add_item, id}) do
    party = Map.fetch!(state.core, who)
    partner = Map.fetch!(state.core, if(who == :a, do: :b, else: :a))

    case offerable(party.character_id, id, partner.character_id) do
      {:ok, entry} ->
        apply_core(state, Core.add_item(state.core, who, entry, Rules.max_items()), who, :add_item)

      {:error, reason} ->
        refuse_request(state, who, :add_item, reason)
    end
  end

  # An item the player may offer: theirs, in the bags, tradable. The wire value is the
  # item's guid (its database id); a small number that is no item's id is read as a
  # bag slot, in case the client sends its inventory location.
  defp offerable(character_id, id, partner_character_id) do
    item = Inventory.get_item(character_id, id) || bag_slot_item(character_id, id)

    case item do
      %{container_type: :bag} = item ->
        case Rules.tradable(item, partner_character_id) do
          :ok ->
            {:ok,
             Map.merge(
               %{
                 guid: item.id,
                 item_id: item.item_id,
                 quantity: item.quantity,
                 random_circuit_data: 0,
                 random_glyph_data: 0,
                 threshold_data: 0
               },
               crafted_fields(item)
             )}

          {:error, reason} ->
            {:error, reason}
        end

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_in_bags}
    end
  end

  # An item shows its chosen stats and its rune slots in the trade window as it does in the bags: the
  # window builds its item from the entry's circuit, slots, core and multipliers with the same stat
  # calculation (WildStar64 0x14074b1d0 calls 0x14040c310). The message has no place for the runes
  # in the slots.
  defp crafted_fields(item) do
    item
    |> NetworkItem.from_db()
    |> Map.take([:random_circuit_data, :random_glyph_data, :core_item_id, :microchips])
  end

  defp bag_slot_item(character_id, slot) when slot < 1024 do
    Inventory.get_item_at(character_id, :bag, 0, slot)
  end

  defp bag_slot_item(_character_id, _value), do: nil

  # The client is told its request failed (the result code the Lua UI shows as a
  # failure line) and the trade carries on.
  defp refuse_request(state, who, what, reason) do
    party = Map.fetch!(state.core, who)
    Logger.warning("[Trade] #{party.name}: #{what} refused: #{reason}", character_id: party.character_id)
    :telemetry.execute([:bezgelor, :trade, :request_refused], %{count: 1}, %{request: what, reason: reason})
    state.deliver.(state.conns[who], %ServerP2PTradeResult{result: :error_adding_item, cancelled: false})
    {:noreply, state}
  end

  defp apply_core(state, {:ok, core, effects}, _who, _what), do: process(%{state | core: core}, effects)

  defp apply_core(state, {:error, reason}, who, what) do
    Logger.debug("[Trade] #{who} #{what} ignored: #{reason}")
    {:noreply, state}
  end

  # -- effects -----------------------------------------------------------------------

  # Deliver the core's effects in order. `:execute` runs the exchange, whose own effects
  # follow at once; `{:end, _}` stops the process after the rest are delivered.
  # Returns the GenServer reply.
  defp process(state, effects) do
    {state, ending} = apply_effects(state, effects, nil)

    cond do
      ending != nil ->
        Logger.info("[Trade] ended: #{ending}")
        {:stop, :normal, state}

      true ->
        {:noreply, schedule(state)}
    end
  end

  defp apply_effects(state, [], ending), do: {state, ending}

  defp apply_effects(state, [effect | rest], ending) do
    case effect do
      {:send, who, packet} ->
        send_to(state, who, packet)
        apply_effects(state, rest, ending)

      {:event, name, attrs} ->
        emit(state, name, attrs)
        apply_effects(state, rest, ending)

      {:end, reason} ->
        apply_effects(state, rest, reason)

      :execute ->
        {state, more} = execute(state)
        apply_effects(state, more ++ rest, ending)
    end
  end

  # An open window is probed and has an idle timer; the invite timer is for the prompt.
  defp schedule(%{core: %{phase: :open}} = state) do
    state
    |> cancel_timer(:invite)
    |> start_probe()
    |> ensure_timer(:idle, Rules.setting(:idle_timeout_ms))
  end

  defp schedule(state), do: state

  defp send_to(state, :both, packet) do
    send_to(state, :a, packet)
    send_to(state, :b, packet)
  end

  defp send_to(state, who, packet) do
    if conn = state.conns[who], do: state.deliver.(conn, packet)
    :ok
  end

  defp emit(state, name, attrs) do
    core = state.core
    {world_id, instance_id} = state.args.world

    attrs =
      Map.merge(attrs, %{
        character_id: core.a.character_id,
        participant_character_ids: [core.b.character_id],
        target_character_id: core.b.character_id,
        trade_id: core.id,
        world_id: world_id,
        instance_id: instance_id
      })

    attrs =
      case Map.pop(attrs, :by) do
        {nil, attrs} -> attrs
        {who, attrs} -> Map.put(attrs, :by_character_id, Map.fetch!(core, who).character_id)
      end

    attrs =
      if name == :trade_completed,
        do: Map.put(attrs, :amount, attrs.credits_out + attrs.credits_in),
        else: attrs

    Logger.info("[Trade] #{name} #{inspect(Map.drop(attrs, [:participant_character_ids]), limit: 12)}")
    Bezgelor.Events.emit(name, attrs)
  end

  # -- the exchange ------------------------------------------------------------------

  # Both committed. Check the traders once more (a player can have moved away since the
  # last probe), then run the exchange. Returns the state and the effects of the outcome.
  defp execute(state) do
    case probe_failure(state) do
      nil -> exchange(state)
      {reason, who} -> cancel_effects(state, reason, who)
    end
  end

  defp exchange(state) do
    core = state.core
    {offer_a, offer_b} = Core.offers(core)
    offered = Map.new(core.a.items ++ core.b.items, &{&1.guid, &1.quantity})

    # Re-run at commit, on the locked rows: still the offered stack, still tradable.
    validate = fn item ->
      partner = if item.character_id == core.a.character_id, do: core.b.character_id, else: core.a.character_id
      if Map.get(offered, item.id) == item.quantity, do: Rules.tradable(item, partner), else: {:error, :changed}
    end

    case safely(fn -> Trades.execute(offer_a, offer_b, validate_item: validate) end) do
      {:ok, %{a: sa, b: sb}} ->
        deliver_exchange(state, sa, sb)
        {:ok, core, effects} = Core.completed(core, now())
        {%{state | core: core}, effects}

      {:error, reason} ->
        Logger.warning("[Trade] exchange refused: #{inspect(reason)}")
        {:ok, core, effects} = Core.refused(core, reason)
        {%{state | core: core}, effects}
    end
  end

  defp safely(fun) do
    fun.()
  rescue
    error ->
      Logger.error("[Trade] exchange crashed: #{Exception.message(error)}")
      {:error, :db_error}
  end

  # The inventory packets, the economy events and the zone's quest-item recount.
  defp deliver_exchange(state, sa, sb) do
    for {who, side, other} <- [{:a, sa, sb}, {:b, sb, sa}] do
      for item <- side.gave, do: send_to(state, who, %ServerItemDelete{guid: item.id, reason: :trade})
      # An item traded within its group loot window does not go on again.
      for item <- side.gave, do: BezgelorWorld.Trade.GroupWindow.close(item.id)
      for item <- side.received, do: send_to(state, who, ServerItemAdd.from_db(item, :trade))

      if side.credits_out != side.credits_in do
        send_to(state, who, ServerCombatReward.currency(@credits, side.balance))
      end

      extra = %{trade_id: state.trade_id, counterparty_character_id: other.character_id}
      EconomyEvents.items(side.character_id, deltas(side.received, 1), :trade, extra)
      EconomyEvents.items(side.character_id, deltas(side.gave, -1), :trade, extra)

      EconomyEvents.currency(
        side.character_id,
        @credits,
        side.credits_in - side.credits_out,
        side.balance,
        :trade,
        extra
      )
    end

    {world_id, instance_id} = state.args.world

    for who <- [:a, :b] do
      Instance.items_changed({world_id, instance_id}, Map.fetch!(state.core, who).guid, :all)
    end

    Logger.info(
      "[Trade] #{state.core.a.name} <-> #{state.core.b.name}: " <>
        "#{length(sa.gave)} items and #{sa.credits_out} credits for " <>
        "#{length(sb.gave)} items and #{sb.credits_out} credits"
    )

    :ok
  end

  defp deltas(items, sign) do
    items
    |> Enum.group_by(& &1.item_id, & &1.quantity)
    |> Enum.map(fn {item_id, quantities} -> {item_id, sign * Enum.sum(quantities)} end)
  end

  # -- cancelling --------------------------------------------------------------------

  defp cancel(state, reason, who) do
    {state, effects} = cancel_effects(state, reason, who)
    process(state, effects)
  end

  defp cancel_effects(state, reason, who) do
    case Core.cancel(state.core, reason, who) do
      {:ok, core, effects} -> {%{state | core: core}, effects}
      {:error, :closed} -> {state, [{:end, reason}]}
    end
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Map.get(state.refs, ref) do
      nil ->
        {:noreply, state}

      who ->
        about(Map.fetch!(state.core, who).character_id, fn ->
          Logger.info("[Trade] #{who} disconnected")
          cancel(state, :logout, who)
        end)
    end
  end

  def handle_info({:timeout, kind}, state) do
    case {kind, state.core && state.core.phase} do
      {:invite, :invited} -> cancel(state, :timeout, nil)
      {:idle, :open} -> cancel(state, :timeout, nil)
      _ -> {:noreply, state}
    end
  end

  def handle_info(:probe, %{core: %{phase: :open}} = state) do
    state = %{state | timers: Map.delete(state.timers, :probe)}

    case probe_failure(state) do
      nil -> {:noreply, start_probe(state)}
      {reason, who} -> cancel(state, reason, who)
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def handle_call({:leave, character_id}, from, state) do
    who = state.core && Core.who(state.core, character_id)
    result = if who, do: cancel(state, :logout, who), else: {:noreply, state}
    GenServer.reply(from, :ok)
    result
  end

  def handle_call(:snapshot, _from, %{core: nil} = state),
    do: {:reply, %{trade_id: state.trade_id, phase: :starting}, state}

  def handle_call(:snapshot, _from, %{core: core} = state) do
    side = fn p ->
      %{
        character_id: p.character_id,
        name: p.name,
        items: Enum.map(p.items, &Map.take(&1, [:guid, :item_id, :quantity])),
        credits: p.credits,
        committed?: p.committed?
      }
    end

    {:reply,
     %{
       trade_id: core.id,
       phase: core.phase,
       a: side.(core.a),
       b: side.(core.b),
       started_ms: core.started_ms,
       world: state.args.world
     }, state}
  end

  @impl true
  def terminate(reason, %{core: core} = state)
      when core != nil and reason not in [:normal, :shutdown] do
    if core.phase != :closed do
      Logger.error("[Trade] crashed (#{inspect(reason)}): cancelling the trade for both players")
      send_to(state, :both, %ServerP2PTradeResult{result: :db_failed, cancelled: true})
    end
  end

  def terminate(_reason, _state), do: :ok

  # -- probing -----------------------------------------------------------------------

  defp probe(state, guids) do
    {:ok, state.probe.(guids)}
  catch
    :exit, reason ->
      Logger.warning("[Trade] zone probe failed: #{inspect(reason)}")
      {:refuse, :error_initiating, :zone_unavailable}
  end

  # {reason, who} when the trade can't go on, else nil.
  defp probe_failure(%{core: core} = state) do
    case probe(state, [core.a.guid, core.b.guid]) do
      {:ok, probes} -> failure(core, probes)
      _ -> {:zone_change, nil}
    end
  end

  defp failure(core, probes) do
    a = probes[core.a.guid]
    b = probes[core.b.guid]

    cond do
      a == nil -> {:zone_change, :a}
      b == nil -> {:zone_change, :b}
      not a.alive? -> {:death, :a}
      not b.alive? -> {:death, :b}
      a.in_combat? -> {:combat, :a}
      b.in_combat? -> {:combat, :b}
      out_of_range?(a, b, Rules.setting(:cancel_range)) -> {:range, nil}
      true -> nil
    end
  end

  defp out_of_range?(a, b, range) do
    case Rules.distance(a.position, b.position) do
      nil -> true
      distance -> distance > range
    end
  end

  defp default_probe(world), do: fn guids -> Instance.trade_probe(world, guids) end

  # -- timers and monitors -----------------------------------------------------------

  defp monitor(state, who) do
    ref = Process.monitor(state.conns[who])
    %{state | refs: Map.put(state.refs, ref, who)}
  end

  defp start_probe(state) do
    if Map.has_key?(state.timers, :probe) do
      state
    else
      ref = Process.send_after(self(), :probe, Rules.setting(:probe_ms))
      %{state | timers: Map.put(state.timers, :probe, ref)}
    end
  end

  defp start_timer(state, kind, ms) do
    if old = state.timers[kind], do: Process.cancel_timer(old)
    ref = Process.send_after(self(), {:timeout, kind}, ms)
    %{state | timers: Map.put(state.timers, kind, ref)}
  end

  defp ensure_timer(state, kind, ms),
    do: if(Map.has_key?(state.timers, kind), do: state, else: start_timer(state, kind, ms))

  # Activity keeps an open window alive.
  defp touch(%{core: %{phase: :open}} = state), do: start_timer(state, :idle, Rules.setting(:idle_timeout_ms))
  defp touch(state), do: state

  defp cancel_timer(state, kind) do
    if ref = state.timers[kind], do: Process.cancel_timer(ref)
    %{state | timers: Map.delete(state.timers, kind)}
  end

  # -- delivery ----------------------------------------------------------------------

  defp deliver(connection, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    Connection.send_packet(connection, module.opcode(), PacketWriter.to_binary(writer))
  end

  defp now, do: System.monotonic_time(:millisecond)
end
