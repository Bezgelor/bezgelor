defmodule BezgelorWorld.Group.Manager do
  @moduledoc """
  The realm's groups (parties): one process, like NexusForever's separate
  GroupServer, since members can be in different zone instances. The rules are
  `BezgelorWorld.Group.Core`; this process holds its state, delivers the
  packets it produces to the players' connections (or zone instances), runs
  the 1 s housekeeping (invite expiry, member stats and positions), and
  mirrors membership into a protected ETS table so zone instances can ask
  "who is in my group" without a call (`members/1`, `group_id/1`).

  Players are reported by their zone instance (`player_online/2` on entry,
  `report/2` every second while grouped) and their connection
  (`player_offline/1` on logout); the connection is also monitored.
  """

  use GenServer

  import Bitwise

  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorWorld.Group.Core

  require Logger

  @table __MODULE__.Members
  @tick_ms 1_000
  @loot_fields [:loot_rule, :loot_rule_threshold, :loot_threshold, :harvest_rule, :leader]

  ## Client API

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "A player entered a zone instance (login or world change); see `Core.player_online/3`."
  def player_online(cid, info), do: cast({:player_online, cid, info})

  @doc "A player left the world (logout, back to character select, disconnect)."
  def player_offline(cid), do: cast({:player_offline, cid})

  @doc "A grouped player's current level, health, world and position (from its zone)."
  def report(cid, snapshot), do: cast({:report, cid, snapshot})

  @doc "Run a client request: `Core.<fun>(state, args...)`."
  def request(fun, [cid | _] = args) when fun in [:invite, :request_join] and is_list(args) do
    # A shadow-muted player's invites and join requests go nowhere, without an answer.
    if BezgelorWorld.Social.Moderation.shadowed?(cid), do: :ok, else: cast({:request, fun, args})
  end

  def request(fun, args) when is_atom(fun) and is_list(args), do: cast({:request, fun, args})

  @doc "Group id of a character (ETS read), or nil."
  @spec group_id(non_neg_integer()) :: non_neg_integer() | nil
  def group_id(cid) do
    case :ets.lookup(@table, cid) do
      [{^cid, group_id, _members}] -> group_id
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc """
  A group's loot settings (ETS read): `%{loot_rule, loot_rule_threshold,
  loot_threshold, harvest_rule, leader}` (leader is a character id), or nil.
  """
  @spec loot_settings(non_neg_integer() | nil) :: map() | nil
  def loot_settings(nil), do: nil

  def loot_settings(group_id) do
    case :ets.lookup(@table, {:group, group_id}) do
      [{_, settings}] -> settings
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc "Is the group a raid group (ETS read)? nil and unknown give false."
  @spec raid?(non_neg_integer() | nil) :: boolean()
  def raid?(nil), do: false

  def raid?(group_id) do
    case :ets.lookup(@table, {:flags, group_id}) do
      [{_, flags}] when is_integer(flags) -> (flags &&& Core.flag(:raid)) != 0
      _ -> false
    end
  rescue
    ArgumentError -> false
  end

  @doc "Character ids in a character's group, itself included (ETS read); [] if ungrouped."
  @spec members(non_neg_integer()) :: [non_neg_integer()]
  def members(cid) do
    case :ets.lookup(@table, cid) do
      [{^cid, _group_id, members}] -> members
      [] -> []
    end
  rescue
    ArgumentError -> []
  end

  @doc "A character's group for the group finder (see `Core.group_info_of/2`), or nil."
  def group_info(cid), do: GenServer.call(__MODULE__, {:group_info, cid})

  @doc """
  Put matched players into one group (`Core.form_group/4`), each with the role
  the finder gave it (`roles`, `%{cid => role}`): `{:ok, group_id}`.
  Synchronous, because the instance for the group is made next.
  """
  def form_group(cids, leader, roles \\ %{}),
    do: GenServer.call(__MODULE__, {:form_group, cids, leader, roles})

  @doc "Add a player to an existing group (a found replacement) with its finder role. Synchronous."
  def add_to_group(group_id, cid, role \\ 0),
    do: GenServer.call(__MODULE__, {:add_to_group, group_id, cid, role})

  @doc "A player leaves the group they are in (a kick from a match). Asynchronous."
  def leave_group(cid, group_id), do: request(:leave, [cid, group_id, false])

  @doc "The current state (tests and diagnostics)."
  def state, do: GenServer.call(__MODULE__, :state)

  @doc "Wait until every earlier cast has been handled (tests)."
  def sync, do: GenServer.call(__MODULE__, :sync)

  defp cast(msg) do
    GenServer.cast(__MODULE__, msg)
  catch
    :exit, _ -> :ok
  end

  ## Server

  @impl true
  def init(_opts) do
    Logger.metadata(service: :group)
    if :ets.whereis(@table) == :undefined,
      do: :ets.new(@table, [:named_table, :protected, :set, read_concurrency: true])

    Process.send_after(self(), :tick, @tick_ms)
    {:ok, %{core: Core.new(), monitors: %{}}}
  end

  @impl true
  def handle_cast({:player_online, cid, info}, state) do
    state = monitor(state, cid, info[:connection])
    {:noreply, run(state, fn core -> Core.player_online(core, cid, info) end)}
  end

  def handle_cast({:player_offline, cid}, state),
    do: {:noreply, run(state, &Core.player_offline(&1, cid))}

  def handle_cast({:report, cid, snapshot}, state),
    do: {:noreply, run(state, &Core.report(&1, cid, snapshot))}

  def handle_cast({:request, fun, args}, state) do
    {:noreply, run(state, fn core -> apply(Core, fun, [core | args]) end)}
  rescue
    error ->
      Logger.warning("[Group] #{fun} #{inspect(args)} failed: #{Exception.message(error)}")
      {:noreply, state}
  end

  @impl true
  def handle_call({:group_info, cid}, _from, state),
    do: {:reply, Core.group_info_of(state.core, cid), state}

  def handle_call({:form_group, cids, leader, roles}, _from, state) do
    {core, group_id, out} = Core.form_group(state.core, cids, leader, roles)
    state = finish_run(state, core, out)
    {:reply, {:ok, group_id}, state}
  end

  def handle_call({:add_to_group, group_id, cid, role}, _from, state) do
    {core, out} = Core.add_to_group(state.core, group_id, cid, role)
    state = finish_run(state, core, out)
    {:reply, :ok, state}
  end

  def handle_call(:state, _from, state), do: {:reply, state.core, state}
  def handle_call(:sync, _from, state), do: {:reply, :ok, state}

  @impl true
  def handle_info(:tick, state) do
    Process.send_after(self(), :tick, @tick_ms)
    now = System.monotonic_time(:millisecond)
    state = run(state, &Core.expire(&1, now))
    {:noreply, run(state, &Core.flush/1)}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Enum.find(state.monitors, fn {_cid, {_pid, r}} -> r == ref end) do
      {cid, _} ->
        state = %{state | monitors: Map.delete(state.monitors, cid)}
        {:noreply, run(state, &Core.player_offline(&1, cid))}

      nil ->
        {:noreply, state}
    end
  end

  def handle_info(_msg, state), do: {:noreply, state}

  defp monitor(state, cid, pid) when is_pid(pid) do
    case state.monitors[cid] do
      {^pid, _ref} ->
        state

      previous ->
        if previous, do: Process.demonitor(elem(previous, 1), [:flush])
        %{state | monitors: Map.put(state.monitors, cid, {pid, Process.monitor(pid)})}
    end
  end

  defp monitor(state, _cid, _pid), do: state

  defp run(state, fun) do
    {core, out} = fun.(state.core)
    finish_run(state, core, out)
  end

  defp finish_run(state, core, out) do
    Enum.each(out, &deliver(core, &1))
    sync_table(state.core, core)

    # group.joined / group.left on the event stream; achievements count joins
    # ("You joined a group") through Progress.Feed.
    for {cid, group_id} <- core.membership, not Map.has_key?(state.core.membership, cid),
        do: Bezgelor.Events.emit(:group_joined, %{character_id: cid, group_id: group_id})

    for {cid, group_id} <- state.core.membership, not Map.has_key?(core.membership, cid),
        do: Bezgelor.Events.emit(:group_left, %{character_id: cid, group_id: group_id})

    %{state | core: core}
  end

  defp deliver(core, {:send, cid, %module{} = packet}) do
    with %{online: true, connection: pid} when is_pid(pid) <- core.players[cid] do
      {:ok, writer} = module.write(packet, PacketWriter.new())
      Connection.send_packet(pid, module.opcode(), PacketWriter.to_binary(writer))
    end
  end

  # Mentoring: the mentor's zone scales it (Zone.Instance.set_mentor_level/3).
  defp deliver(core, {:mentor_level, cid, level}) do
    with %{online: true, guid: guid, world_id: world_id} = p
         when is_integer(guid) and is_integer(world_id) <- core.players[cid] do
      BezgelorWorld.Zone.Instance.set_mentor_level({world_id, p[:instance_id] || 1}, guid, level)
    end
  catch
    :exit, _ -> :ok
  end

  defp deliver(_core, {:zone, zone, packet}) do
    BezgelorWorld.Zone.Instance.broadcast_packet(zone, packet)
  catch
    :exit, _ -> :ok
  end

  # Membership into ETS for the zones (only when it changed).
  defp sync_table(old, new) when old.membership == new.membership and old.groups == new.groups,
    do: :ok

  defp sync_table(old, new) do
    for cid <- Map.keys(old.membership),
        not Map.has_key?(new.membership, cid),
        do: :ets.delete(@table, cid)

    for {cid, group_id} <- new.membership do
      :ets.insert(@table, {cid, group_id, Core.member_ids(new, group_id)})
    end

    # Each group's loot rules and leader, for the zones' loot (Zone.Loot).
    for group_id <- Map.keys(old.groups), not Map.has_key?(new.groups, group_id) do
      :ets.delete(@table, {:group, group_id})
      :ets.delete(@table, {:flags, group_id})
    end

    for {group_id, group} <- new.groups do
      :ets.insert(@table, {{:group, group_id}, Map.take(group, @loot_fields)})
      :ets.insert(@table, {{:flags, group_id}, group.flags})
    end

    :ok
  end
end
