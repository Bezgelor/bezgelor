defmodule BezgelorWorld.Guild.Manager do
  @moduledoc """
  The realm's guilds, circles, communities, war parties and arena teams: one
  supervised process, like `Group.Manager` (and NexusForever's
  `GlobalGuildManager`), since members are in different zones and a guild
  outlives its members' sessions.

  The rules are `BezgelorWorld.Guild.Core` (pure); this process holds the
  state, **persists every change before adopting it** (all the changes of one
  request in one transaction, `BezgelorDb.Guilds.apply_ops/1`: a failure keeps
  the old state and tells the requester), delivers the packets (each encoded
  once per broadcast), and mirrors what the hot paths read into ETS:

    * `{{:guild, id}, %{id, type, name, leader_id, members, chat, officer, permissions}}` -
      the members, those who may use the guild and officer chat, and, of a
      warparty, each member's permission mask (what it may do in the warplot)
    * `{{:member, character_id}, [guild_id]}`
    * `{{:plate, character_id}, guild_id}` - the nameplate guild

  Players are reported by their connection (`login/2` at world entry,
  `logout/2`; the connection is also monitored). Everything is loaded from
  the database on first use (and at start, unless `config :bezgelor_world,
  guild_autoload: false`, which tests set because a test's sandbox cannot
  cover the process).

  The bank's money, items and a member's withdrawals live in the database and
  change in `BezgelorWorld.Guild.Bank` under row locks; this process learns of
  a change with `bank_changed/2` and tells the guild.

  Influence is earned by experience, so with every kill, and the guild tax comes with every
  looted coin. Both are only counted here (`earned_experience/2`, `collect_tax/2`, messages from
  the zone) and paid every ten seconds: one change to the database and one packet a guild for
  each, however many kills. A clean stop pays what is counted; a crash loses the last ten seconds.
  """

  use GenServer

  import Bitwise, only: [&&&: 2]

  alias BezgelorDb.Guilds
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Guild.Messages, as: P
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Guild.{Core, Operations, Result, Store, Types, View}
  alias BezgelorWorld.Social.Presence

  require Logger

  @table __MODULE__.Mirror
  @tick_ms 10_000
  # The guild type of a warparty.
  @warparty 3

  ## Client API

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  A character entered the world on this connection: send the guild init and
  tell the guilds. Safe to call again for the same connection (a teleport).
  `character` is the database record (or a map with `id`, `name`, `sex`,
  `class`, `level`, `faction_id`, `active_path`).
  """
  def login(character, connection), do: cast({:login, character, connection})

  @doc "The character left the world (logout, back to character select)."
  def logout(cid, connection \\ nil), do: cast({:logout, cid, connection})

  @doc "The character reached a level."
  def level_changed(cid, level), do: cast({:char_updated, cid, %{level: level}})

  @doc "Run a decoded `ClientGuildOperation` (or perk activation / bank tab rename)."
  def operation(cid, op), do: cast({:operation, cid, op})

  @doc """
  Register a new guild (`ClientGuildRegister`, after the handler's checks of
  level, registrar and funds). `req`: `%{type, name, master_title, council_title,
  member_title, standard, alternate_cost, fee}`; `fee` is taken from the
  founder's credits in the database transaction that creates the guild.
  """
  def register(cid, req), do: cast({:register, cid, req})

  @doc "Answer to a guild invitation."
  def invite_response(cid, accepted?), do: cast({:invite_response, cid, accepted?})

  @doc "`ClientGuildStandardModify` / `ClientGuildSetStandard`."
  def set_standard(cid, gid, standard), do: cast({:set_standard, cid, gid, standard})

  @doc "The bank changed (`BezgelorWorld.Guild.Bank`, `BezgelorWorld.Warplots`): `%{money: n, war_coins: n, member: {cid, withdrawal}}`."
  def bank_changed(gid, change), do: cast({:bank_changed, gid, change})

  @doc """
  A member's progression event (`BezgelorWorld.Progress`): it advances the guild
  achievements of the member's guild. Does nothing for a player in no guild.
  """
  def member_event(cid, event) do
    if guild_of_type(cid, 1), do: cast({:member_event, cid, event}), else: :ok
  end

  @doc "A character was deleted: it leaves every guild it was in (a leader cannot be deleted)."
  def character_deleted(cid), do: cast({:character_deleted, cid})

  @doc "A member opened a bank tab (so the manager sends it later changes)."
  def tab_opened(cid, gid, tab), do: cast({:tab_opened, cid, gid, tab})

  @doc """
  A character earned experience: grouped with another member of its guild, a share becomes the
  guild's influence. Called by the zone with every gain: two ETS reads, and a message only for a
  guild member in a group.
  """
  @spec earned_experience(integer(), non_neg_integer()) :: :ok
  def earned_experience(cid, xp) do
    with true <- xp > 0,
         [_, _ | _] = party <- Groups.members(cid),
         [_ | _] <- guild_ids(cid) do
      cast({:earned_experience, cid, xp, party})
    else
      _ -> :ok
    end
  end

  @doc """
  The guild tax on `amount` copper a character looted: `{tax, guild_id}`, `{0, nil}` without a
  guild that has taxes on. Rounded down: nothing under 20 copper. Read from ETS, by the zone.
  """
  @spec loot_tax(integer(), non_neg_integer()) :: {non_neg_integer(), integer() | nil}
  def loot_tax(cid, amount) do
    with tax when tax > 0 <- div(amount * Types.tax_percent(), 100),
         gid when gid != nil <- Enum.find(guild_ids(cid), &taxed?/1) do
      {tax, gid}
    else
      _ -> {0, nil}
    end
  end

  # Only the flags are read: the mirror's member lists are not copied out with every coin.
  defp taxed?(gid) do
    case :ets.select(@table, [{{{:guild, gid}, %{type: Types.guild(), flags: :"$1"}}, [], [:"$1"]}]) do
      [flags] -> (flags &&& Types.flag(:taxes)) != 0
      [] -> false
    end
  rescue
    ArgumentError -> false
  end

  @doc "Tax kept back from a member's loot (`loot_tax/2`): it goes to the guild's bank."
  @spec collect_tax(integer(), pos_integer()) :: :ok
  def collect_tax(gid, amount), do: cast({:collect_tax, gid, amount})

  @doc "Pay the influence and taxes counted so far now, not at the next tick (tests)."
  def pay_earned, do: GenServer.call(__MODULE__, :pay_earned)

  @doc "Add influence to a guild as if earned: the day's allowance and the cap hold."
  def add_influence(gid, amount), do: cast({:add_influence, gid, amount})

  @doc "`RequestBankLog` / `RequestEventLog`: send the log the client asked for."
  def request_log(cid, gid, kind), do: cast({:request_log, cid, gid, kind})

  @doc "`ClientRecruitmentGuildSubscribe`."
  def recruitment_subscribe(cid, subscribe?), do: cast({:recruitment_subscribe, cid, subscribe?})

  @doc "The holomark display options (`ClientGuildHolomarkUpdate`)."
  def holomark_options(cid, options), do: cast({:holomark_options, cid, options})

  @doc "Wait until every earlier cast has been handled (tests)."
  def sync, do: GenServer.call(__MODULE__, :sync)

  @doc "Forget everything and load from the database again (tests, admin)."
  def reload, do: GenServer.call(__MODULE__, :reload, 30_000)

  @doc "The core state (tests, diagnostics)."
  def state, do: GenServer.call(__MODULE__, :state)

  ## Admin API (calls)

  @doc "Disband a guild as a game master. `by` is for the log."
  def admin_disband(gid, by), do: GenServer.call(__MODULE__, {:admin, :disband, gid, by}, 30_000)

  @doc "Rename a guild as a game master."
  def admin_rename(gid, name, by), do: GenServer.call(__MODULE__, {:admin, :rename, gid, name, by}, 30_000)

  @doc "Make a member the leader as a game master."
  def admin_set_leader(gid, cid, by), do: GenServer.call(__MODULE__, {:admin, :leader, gid, cid, by}, 30_000)

  @doc "Remove a member as a game master."
  def admin_kick(gid, cid, by), do: GenServer.call(__MODULE__, {:admin, :kick, gid, cid, by}, 30_000)

  @doc "Unlock a perk as a game master (no cost, no prerequisites)."
  def admin_perk(gid, perk_id, by), do: GenServer.call(__MODULE__, {:admin, :perk, gid, perk_id, by}, 30_000)

  @doc "Flag a guild for a forced rename (the leader is asked for a new name)."
  def admin_force_rename(gid, by), do: GenServer.call(__MODULE__, {:admin, :force_rename, gid, by}, 30_000)

  @doc "Add influence as a game master (negative takes it)."
  def admin_influence(gid, amount, by), do: GenServer.call(__MODULE__, {:admin, :influence, gid, amount, by}, 30_000)

  @doc "A guild's live view for the portal: the guild map and who is online."
  def admin_guild(gid), do: GenServer.call(__MODULE__, {:admin_guild, gid}, 30_000)

  ## Reads (ETS)

  @doc "A guild's mirror: `%{id, type, name, leader_id, members, chat, officer}` or nil."
  @spec guild(integer()) :: map() | nil
  def guild(gid) do
    case :ets.lookup(@table, {:guild, gid}) do
      [{_, view}] -> view
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc "The guild ids a character belongs to."
  @spec guild_ids(integer()) :: [integer()]
  def guild_ids(cid) do
    case :ets.lookup(@table, {:member, cid}) do
      [{_, ids}] -> ids
      [] -> []
    end
  rescue
    ArgumentError -> []
  end

  @doc "The guild of a type a character belongs to (the first for circles), mirror view or nil."
  @spec guild_of_type(integer(), integer()) :: map() | nil
  def guild_of_type(cid, type) do
    cid |> guild_ids() |> Enum.map(&guild/1) |> Enum.find(&(&1 && &1.type == type))
  end

  @doc "The nameplate guild id of a character, or nil."
  @spec nameplate(integer()) :: integer() | nil
  def nameplate(cid) do
    case :ets.lookup(@table, {:plate, cid}) do
      [{_, gid}] -> gid
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc "The nameplate guild's name and type, `{\"\", 0}` when there is none."
  @spec nameplate_info(integer()) :: {String.t(), non_neg_integer()}
  def nameplate_info(cid) do
    with gid when is_integer(gid) <- nameplate(cid),
         %{name: name, type: type} <- guild(gid) do
      {name, type}
    else
      _ -> {"", 0}
    end
  end

  @doc "The ids of all the guilds of a character, for the entity's nameplate data."
  def entity_guild_ids(cid), do: guild_ids(cid)

  defp cast(message) do
    GenServer.cast(__MODULE__, message)
  catch
    :exit, _ -> :ok
  end

  ## Server

  @impl true
  def init(_opts) do
    if :ets.whereis(@table) == :undefined,
      do: :ets.new(@table, [:named_table, :protected, :set, read_concurrency: true])

    # So that terminate/2 runs at a clean stop.
    Process.flag(:trap_exit, true)
    Process.send_after(self(), :tick, @tick_ms)
    state = %{
      core: Core.new(),
      conns: %{},
      monitors: %{},
      loaded: false,
      subscribers: MapSet.new(),
      views: %{},
      # Experience not yet paid as influence, by guild id.
      earned: %{},
      # Copper of guild tax not yet in the bank, by guild id.
      taxes: %{}
    }

    if Application.get_env(:bezgelor_world, :guild_autoload, true),
      do: {:ok, state, {:continue, :load}},
      else: {:ok, state}
  end

  @impl true
  def handle_continue(:load, state), do: {:noreply, load(state)}

  @impl true
  def handle_call(:sync, _from, state), do: {:reply, :ok, state}
  def handle_call(:state, _from, state), do: {:reply, state.core, state}
  def handle_call(:pay_earned, _from, state), do: {:reply, :ok, pay_earned(state)}

  def handle_call(:reload, _from, state) do
    :ets.delete_all_objects(@table)
    state = %{state | core: Core.new(), loaded: false, earned: %{}, taxes: %{}}
    state = load(state)
    # Players already online get their guilds again.
    state =
      Enum.reduce(state.conns, state, fn {cid, _pid}, st -> run(st, cid, &Core.login(&1, cid, &2)) end)

    {:reply, :ok, state}
  end

  def handle_call({:admin_guild, gid}, _from, state) do
    state = ensure_loaded(state)
    {:reply, Core.guild(state.core, gid) && admin_view(state.core, gid), state}
  end

  def handle_call({:admin, what, gid, a, b}, from, state) when what in [:rename, :leader, :kick, :influence, :perk],
    do: admin(state, from, what, gid, {a, b})

  def handle_call({:admin, what, gid, by}, from, state) when what in [:disband, :force_rename],
    do: admin(state, from, what, gid, by)

  @impl true
  def handle_cast({:login, character, connection}, state) do
    state = ensure_loaded(state)
    cid = character.id

    if state.conns[cid] == connection do
      {:noreply, state}
    else
      facts = %{
        name: character.name,
        sex: Map.get(character, :sex) || 0,
        class: Map.get(character, :class) || 1,
        path: Map.get(character, :active_path) || 0,
        level: Map.get(character, :level) || 1,
        faction: Map.get(character, :faction_id),
        last_online: nil
      }

      state =
        BezgelorWorld.LogPlayer.during([character_id: cid, character: character.name], fn ->
          state
          |> put_core(&Core.put_chars(&1, %{cid => facts}))
          |> monitor(cid, connection)
          |> run(cid, &Core.login(&1, cid, &2))
        end)

      {:noreply, state}
    end
  end

  def handle_cast({:logout, cid, connection}, state) do
    if connection == nil or state.conns[cid] == connection do
      {:noreply, state |> unmonitor(cid) |> run(nil, &Core.logout(&1, cid, &2))}
    else
      {:noreply, state}
    end
  end

  def handle_cast({:char_updated, cid, facts}, state) do
    {:noreply, run(ensure_loaded(state), nil, &Core.char_updated(&1, cid, facts, &2))}
  end

  def handle_cast({:operation, cid, op}, state) do
    state = ensure_loaded(state)
    {:noreply, operation(state, cid, op)}
  rescue
    error ->
      Logger.error("[Guild] operation #{inspect(op[:operation])} for #{cid} crashed: #{Exception.format(:error, error, __STACKTRACE__)}")
      {:noreply, state}
  end

  def handle_cast({:register, cid, req}, state), do: {:noreply, register_guild(ensure_loaded(state), cid, req)}

  def handle_cast({:invite_response, cid, accepted?}, state),
    do: {:noreply, run(ensure_loaded(state), cid, &Core.respond_invite(&1, cid, accepted?, &2))}

  def handle_cast({:set_standard, cid, gid, standard}, state),
    do: {:noreply, run(ensure_loaded(state), cid, &Core.set_standard(&1, cid, gid, standard, &2))}

  def handle_cast({:member_event, cid, event}, state) do
    state = ensure_loaded(state)

    case Core.guild_of_type(state.core, cid, 1) do
      nil ->
        {:noreply, state}

      guild ->
        probes = BezgelorWorld.Progress.Engine.probes(event)
        {:noreply, if(probes == [], do: state, else: run(state, nil, &Core.member_probes(&1, guild.id, probes, &2)))}
    end
  end

  def handle_cast({:character_deleted, cid}, state) do
    state = ensure_loaded(state)

    state =
      Enum.reduce(Core.guild_ids(state.core, cid), state, fn gid, acc ->
        run(acc, nil, &Core.quit(&1, cid, gid, &2))
      end)

    {:noreply, state}
  end

  def handle_cast({:tab_opened, cid, gid, tab}, state) do
    views = Map.update(state.views, cid, MapSet.new([{gid, tab}]), &MapSet.put(&1, {gid, tab}))
    {:noreply, %{state | views: views}}
  end

  def handle_cast({:bank_changed, gid, change}, state) do
    state = ensure_loaded(state)
    deliver_tab_packets(state, gid, Map.get(change, :tab_packets, []))
    {:noreply, run(state, nil, &Core.bank_changed(&1, gid, change, &2))}
  end

  def handle_cast({:add_influence, gid, amount}, state),
    do: {:noreply, run(ensure_loaded(state), nil, &Core.add_influence(&1, gid, amount, &2))}

  def handle_cast({:earned_experience, cid, xp, party}, state) do
    state = ensure_loaded(state)

    with %{} = guild <- Core.guild_of_type(state.core, cid, 1),
         true <- Core.guild_party?(state.core, guild, cid, party) do
      {:noreply, %{state | earned: Map.update(state.earned, guild.id, xp, &(&1 + xp))}}
    else
      _ -> {:noreply, state}
    end
  end

  def handle_cast({:collect_tax, gid, amount}, state),
    do: {:noreply, %{state | taxes: Map.update(state.taxes, gid, amount, &(&1 + amount))}}

  def handle_cast({:request_log, cid, gid, kind}, state) do
    state = ensure_loaded(state)
    send_log(state, cid, gid, kind)
    {:noreply, state}
  end

  def handle_cast({:recruitment_subscribe, cid, subscribe?}, state) do
    state = ensure_loaded(state)
    subscribers = if subscribe?, do: MapSet.put(state.subscribers, cid), else: MapSet.delete(state.subscribers, cid)
    state = %{state | subscribers: subscribers}
    if subscribe?, do: deliver(state, [{:send, cid, recruiting_list(state.core)}])
    {:noreply, state}
  end

  def handle_cast({:holomark_options, cid, options}, state) do
    Logger.debug("[Guild] #{cid} holomark options #{inspect(options)}")
    {:noreply, state}
  end

  @impl true
  def handle_info(:tick, state) do
    Process.send_after(self(), :tick, @tick_ms)

    state =
      if state.loaded do
        state
        |> run(nil, &Core.expire_invites/2)
        |> run(nil, &Core.expire_perks/2)
        |> pay_earned()
      else
        state
      end

    {:noreply, state}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Enum.find(state.monitors, fn {_cid, {_pid, r}} -> r == ref end) do
      {cid, _} ->
        state = %{
          state
          | monitors: Map.delete(state.monitors, cid),
            conns: Map.delete(state.conns, cid),
            views: Map.delete(state.views, cid)
        }
        {:noreply, run(state, nil, &Core.logout(&1, cid, &2))}

      nil ->
        {:noreply, state}
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  # Only a clean stop pays. After a crash the state is the one before the failed message: what that message had paid
  # already would be paid again.
  @impl true
  def terminate(reason, state) when reason in [:normal, :shutdown], do: pay_earned(state)
  def terminate({:shutdown, _}, state), do: pay_earned(state)
  def terminate(_reason, _state), do: :ok

  ## Loading

  defp ensure_loaded(%{loaded: true} = state), do: state
  defp ensure_loaded(state), do: load(state)

  defp load(state) do
    {guilds, chars, affiliation} = Store.load()

    core =
      state.core
      |> Core.put_chars(chars)
      |> then(fn core -> Enum.reduce(guilds, core, &Core.add_guild(&2, &1)) end)
      |> then(fn core -> Enum.reduce(affiliation, core, fn {cid, gid}, c -> Core.put_affiliation(c, cid, gid) end) end)

    sync_mirror(state.core, core)
    Logger.info("[Guild] loaded #{length(guilds)} guild(s)")
    %{state | core: core, loaded: true}
  rescue
    error ->
      Logger.warning("[Guild] could not load guilds: #{Exception.message(error)}")
      state
  catch
    :exit, reason ->
      Logger.warning("[Guild] could not load guilds: #{inspect(reason)}")
      state
  end

  ## Operations that need more than the core

  defp operation(state, cid, %{operation: :request_bank_log} = op) do
    {_, gid} = op.guild
    send_log(state, cid, gid, {:bank_log, op.data})
    state
  end

  defp operation(state, cid, %{operation: :request_event_log} = op) do
    {_, gid} = op.guild
    send_log(state, cid, gid, :news)
    state
  end

  # A guild with anything in its bank can't be disbanded by its leader: the
  # items and credits would be lost (designed; a game master may). Taxes on their way are in it. A warparty can: nothing
  # comes out of its bank anyway, and what is in it goes with it.
  defp operation(state, cid, %{operation: :disband, guild: {_, gid}} = op) do
    state = pay_taxes(state)

    with %{leader_id: ^cid} <- Core.guild(state.core, gid),
         false <- bank_in_use?(Core.guild(state.core, gid)) do
      run_op(state, cid, op)
    else
      true ->
        deliver(state, [
          {:send, cid, %P.Result{id: gid, result: Result.code(:unable_to_process), target_name: "bank not empty"}}
        ])

        BezgelorWorld.Social.system_message(cid, "Empty the guild bank before you disband the guild.")
        state

      _ ->
        run_op(state, cid, op)
    end
  end

  defp operation(state, cid, op), do: run_op(state, cid, op)

  defp run_op(state, cid, op) do
    run(state, cid, &Operations.dispatch(&1, cid, op, &2))
  end

  defp bank_in_use?(%{type: 3}), do: false

  defp bank_in_use?(%{id: gid}) do
    not Guilds.bank_empty?(gid)
  rescue
    _ -> false
  end

  defp send_log(state, cid, gid, kind) do
    now = DateTime.utc_now()

    with %{} = guild <- Core.guild(state.core, gid),
         true <- Map.has_key?(guild.members, cid) do
      case kind do
        :news ->
          rows = Guilds.events(gid, :news)

          deliver(state, [
            {:send, cid, %P.EventLog{id: gid, bank_log: false, entries: Enum.map(rows, &View.event_entry(&1, now))}}
          ])

        {:bank_log, data} ->
          if Core.can?(guild, cid, :bank_tab_log) do
            rows = Guilds.events(gid, bank_kind(data))

            deliver(state, [
              {:send, cid, %P.EventLog{id: gid, bank_log: true, entries: Enum.map(rows, &View.event_entry(&1, now))}}
            ])
          else
            deliver(state, [{:send, cid, %P.Result{id: gid, result: Result.code(:rank_lacks_sufficient_permissions)}}])
          end
      end
    end

    :ok
  end

  # RequestBankLog data: 1000 money, 2000 repairs, 100000 + 1000 * tab for a tab.
  defp bank_kind(1000), do: :money
  defp bank_kind(2000), do: :repair
  defp bank_kind(data) when data >= 100_000, do: {:tab, div(data - 100_000, 1000)}
  defp bank_kind(_), do: :money

  ## Registering

  defp register_guild(state, cid, req) do
    now = DateTime.utc_now()

    case Core.check_register(state.core, cid, req) do
      {:error, reason, name} ->
        deliver(state, [{:send, cid, %P.Result{id: 0, target_name: name, result: Result.code(reason)}}])
        state

      :ok ->
        attrs = %{
          type: req.type,
          name: req.name,
          flags: 0,
          leader_id: cid,
          fee: Map.get(req, :fee, 0),
          data: Map.merge(standard_attrs(req), BezgelorWorld.Warplots.Rules.founding(req.type)),
          ranks: BezgelorWorld.Guild.Permissions.default_ranks(req.type, req.master_title, req.council_title, req.member_title)
        }

        # The founder's queued write-behind credits land first, before the fee's transaction.
        BezgelorDb.WriteBehind.flush(cid)

        case Guilds.create(attrs) do
          {:ok, row} ->
            guild = Store.from_row(row)
            chars = Store.load_chars([cid])
            tell_purse(state, cid, attrs.fee)
            run(state, cid, fn core, _ -> Core.created(core, guild, chars, now) end)

          {:error, :name_taken} ->
            deliver(state, [{:send, cid, %P.Result{id: 0, target_name: req.name, result: Result.code(:guild_name_unavailable)}}])
            state

          {:error, :insufficient_funds} ->
            deliver(state, [{:send, cid, %P.Result{id: 0, result: Result.code(:not_enough_credits)}}])
            state

          {:error, reason} ->
            Logger.warning("[Guild] registering #{inspect(req.name)} for #{cid} failed: #{inspect(reason)}")
            deliver(state, [{:send, cid, %P.Result{id: 0, result: Result.code(:unable_to_process)}}])
            state
        end
    end
  end

  # The registration fee left the founder's purse in the guild's transaction (Guilds.create/1):
  # the client is told the new total (ServerCombatReward, as after any purchase), or its purse
  # kept showing the money until another change refreshed it. The fee is an economy sink.
  @currency_credits 1

  defp tell_purse(state, cid, fee) when is_integer(fee) and fee > 0 do
    credits = BezgelorDb.Inventory.get_currency(cid, :gold)
    BezgelorWorld.EconomyEvents.currency(cid, @currency_credits, -fee, credits, :guild_register)

    deliver(state, [
      {:send, cid, BezgelorProtocol.Packets.World.ServerCombatReward.currency(@currency_credits, credits)}
    ])
  end

  defp tell_purse(_state, _cid, _fee), do: :ok

  defp standard_attrs(%{type: 1, standard: %{background: bg, foreground: fg, scan_lines: sl}}),
    do: %{background_part_id: bg.id, foreground_part_id: fg.id, scan_lines_part_id: sl.id}

  defp standard_attrs(_), do: %{}

  ## Admin

  defp admin(state, from, what, gid, args) do
    state = ensure_loaded(state)

    case Core.guild(state.core, gid) do
      nil ->
        {:reply, {:error, :not_found}, state}

      guild ->
        {state, reply} = admin_action(state, guild, what, args)
        GenServer.reply(from, reply)
        {:noreply, state}
    end
  end

  defp admin_action(state, guild, :disband, by) do
    run_checked(state, fn core, now -> Core.disband_guild(core, guild, by, now) end)
  end

  defp admin_action(state, guild, :rename, {name, by}) do
    cond do
      not BezgelorWorld.Guild.Rules.valid_name?(name) -> {state, {:error, :invalid_name}}
      Map.get(state.core.names, {guild.type, String.downcase(name)}, guild.id) != guild.id -> {state, {:error, :name_taken}}
      true -> run_checked(state, fn core, _now -> Core.rename_guild(core, guild, name, by) end)
    end
  end

  defp admin_action(state, guild, :leader, {cid, by}) do
    if Map.has_key?(guild.members, cid) and guild.leader_id != cid do
      run_checked(state, fn core, now -> Core.transfer_leadership(core, guild, cid, by, now) end)
    else
      {state, {:error, :not_a_member}}
    end
  end

  defp admin_action(state, guild, :kick, {cid, by}) do
    cond do
      not Map.has_key?(guild.members, cid) -> {state, {:error, :not_a_member}}
      guild.leader_id == cid -> {state, {:error, :is_leader}}
      true -> run_checked(state, fn core, now -> Core.remove_by_admin(core, guild, cid, by, now) end)
    end
  end

  defp admin_action(state, guild, :perk, {perk_id, by}) do
    run_checked(state, fn core, now -> Core.admin_unlock_perk(core, guild, perk_id, by, now) end)
  end

  defp admin_action(state, guild, :force_rename, by) do
    run_checked(state, fn core, _now -> Core.force_rename(core, guild, by) end)
  end

  defp admin_action(state, guild, :influence, {amount, by}) do
    run_checked(state, fn core, now -> Core.admin_influence(core, guild, amount, by, now) end)
  end

  # Run a core function whose effects must all persist; `:ok` or `{:error, reason}`.
  defp run_checked(state, fun) do
    before = state.core
    new = run(state, nil, fun)
    if new.core == before, do: {new, {:error, :unchanged}}, else: {new, :ok}
  end

  defp admin_view(core, gid) do
    guild = Core.guild(core, gid)

    members =
      for {cid, m} <- guild.members do
        facts = Map.get(core.chars, cid, %{})

        %{
          character_id: cid,
          name: Map.get(facts, :name, "?"),
          level: Map.get(facts, :level, 0),
          class: Map.get(facts, :class, 0),
          rank: m.rank,
          note: m.note,
          online: MapSet.member?(core.online, cid),
          joined_at: m.joined_at
        }
      end
      |> Enum.sort_by(&{&1.rank, String.downcase(&1.name)})

    Map.put(guild, :members_view, members)
  end

  ## Running core functions

  # Run `fun.(core, now)`; persist its operations in one transaction; on success
  # adopt the state and deliver the effects, otherwise keep the old state and
  # tell `actor`.
  defp run(state, actor, fun), do: state |> try_run(actor, fun) |> elem(1)

  # The same, and whether the change was saved: `{:ok | :error, state}`.
  defp try_run(state, actor, fun) do
    now = DateTime.utc_now()
    {core, effects} = fun.(state.core, now)

    {ops, rest} = split_ops(effects)

    case persist(ops) do
      {:ok, results} ->
        events = for {{:event, gid, _}, row} <- Enum.zip(ops, results), is_struct(row), do: {gid, row}
        sync_mirror(state.core, core)
        state = %{state | core: core}
        deliver(state, rest)
        deliver_events(state, events, now)
        track_disbands(rest)
        {:ok, state}

      {:error, reason} ->
        Logger.warning("[Guild] a change could not be saved and was dropped: #{inspect(reason)}")
        if actor, do: deliver(state, [{:send, actor, %P.Result{id: 0, result: Result.code(:unable_to_process)}}])
        {:error, state}
    end
  end

  defp split_ops(effects) do
    {ops, rest} =
      Enum.split_with(effects, fn
        {:persist, _} -> true
        {:event, _, _} -> true
        _ -> false
      end)

    {Enum.map(ops, fn
       {:persist, op} -> op
       {:event, _gid, _attrs} = op -> op
     end), rest}
  end

  defp persist([]), do: {:ok, []}
  defp persist(ops), do: Guilds.apply_ops(ops)

  defp put_core(state, fun), do: %{state | core: fun.(state.core)}

  defp monitor(state, cid, pid) when is_pid(pid) do
    case state.monitors[cid] do
      {^pid, _ref} ->
        %{state | conns: Map.put(state.conns, cid, pid)}

      previous ->
        if previous, do: Process.demonitor(elem(previous, 1), [:flush])

        %{
          state
          | conns: Map.put(state.conns, cid, pid),
            monitors: Map.put(state.monitors, cid, {pid, Process.monitor(pid)})
        }
    end
  end

  defp monitor(state, _cid, _pid), do: state

  # Item changes in a tab go to the members who opened it.
  defp deliver_tab_packets(state, gid, tab_packets) do
    for {tab, packet} <- tab_packets do
      {opcode, payload} = encode(packet)

      for {cid, views} <- state.views,
          MapSet.member?(views, {gid, tab}),
          pid = state.conns[cid],
          is_pid(pid) do
        Connection.send_packet(pid, opcode, payload)
      end
    end

    :ok
  end

  defp unmonitor(state, cid) do
    case state.monitors[cid] do
      {_pid, ref} -> Process.demonitor(ref, [:flush])
      nil -> :ok
    end

    %{state | conns: Map.delete(state.conns, cid), monitors: Map.delete(state.monitors, cid), views: Map.delete(state.views, cid)}
  end

  ## Delivery

  defp deliver(state, effects), do: Enum.each(effects, &deliver_one(state, &1))

  defp deliver_one(state, {:send, cid, packet}) do
    case state.conns[cid] do
      pid when is_pid(pid) -> send_packet(pid, packet)
      _ -> :ok
    end
  end

  defp deliver_one(state, {:guild, gid, packet}) do
    case state.core.guilds[gid] do
      nil ->
        :ok

      guild ->
        pids = for cid <- Map.keys(guild.members), pid = state.conns[cid], is_pid(pid), do: pid

        if pids != [] do
          {opcode, payload} = encode(packet)
          Enum.each(pids, &Connection.send_packet(&1, opcode, payload))
        end
    end
  end

  defp deliver_one(state, {:nameplate, cid}), do: nameplate(state.core, cid)

  defp deliver_one(state, {:nameplates, gid}) do
    case state.core.guilds[gid] do
      nil -> :ok
      guild -> Enum.each(Map.keys(guild.members), &nameplate(state.core, &1))
    end
  end

  defp deliver_one(_state, {:holomark, gid}),
    do: Logger.debug("[Guild] holomark of #{gid} changed (visuals follow the next login)")

  defp deliver_one(_state, {:perk_buff, gid, perk, onoff}),
    do: Logger.debug("[Guild] perk #{perk} of #{gid} is #{onoff} (its buff spell is not applied)")

  # Joining, leaving, founding and disbanding are event stream facts (F12); the
  # stream's guild.joined reaches achievements through Progress.Feed.
  defp deliver_one(_state, {:progress, cid, {:guild_joined, type}}),
    do: Bezgelor.Events.emit(:guild_joined, %{character_id: cid, type: type})

  defp deliver_one(_state, {:progress, cid, event}), do: publish_progress(cid, event)

  # (guild.joined above fires this telemetry event.)
  defp deliver_one(_state, {:telemetry, [:bezgelor, :guild, :joined], _measurements, _metadata}), do: :ok

  defp deliver_one(_state, {:telemetry, [:bezgelor, :guild, event], measurements, metadata})
       when event in [:created, :left, :disbanded] do
    Bezgelor.Events.emit(:"guild_#{event}", measurements |> Map.delete(:count) |> Map.merge(metadata))
  end

  defp deliver_one(_state, {:disbanded, _guild}), do: :ok
  defp deliver_one(_state, {:telemetry, name, measurements, metadata}), do: :telemetry.execute(name, measurements, metadata)

  defp deliver_one(_state, {:log, level, text}) do
    case level do
      :info -> Logger.info(text)
      :warning -> Logger.warning(text)
      :debug -> Logger.debug(text)
    end
  end

  defp deliver_one(_state, other), do: Logger.debug("[Guild] unhandled effect #{inspect(other, limit: 5)}")

  # New log lines: told to the whole guild as ServerGuildEventLogChange (news
  # only: bank lines go to whoever opens the log).
  defp deliver_events(state, events, now) do
    for {gid, row} <- events, row.type in 0..6 do
      deliver_one(state, {:guild, gid, %P.EventLogChange{id: gid, entry: View.event_entry(row, now)}})
    end

    :ok
  end

  defp track_disbands(effects) do
    for {:disbanded, guild} <- effects do
      :ets.delete(@table, {:guild, guild.id})
    end

    :ok
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    {module.opcode(), PacketWriter.to_binary(writer)}
  end

  defp send_packet(pid, packet) do
    {opcode, payload} = encode(packet)
    Connection.send_packet(pid, opcode, payload)
  end

  ## Nameplate and presence

  defp nameplate(core, cid) do
    guild = (gid = core.affiliation[cid]) && core.guilds[gid]
    {name, type} = if guild, do: {guild.name, guild.type}, else: {"", 0}
    ids = Core.guild_ids(core, cid)

    Presence.update(cid, guild_name: name)

    case Presence.get(cid) do
      %{guid: guid, world_id: world, instance_id: instance} when is_integer(guid) ->
        zone = {world, instance}

        for packet <- [
              %P.UnitNameplateChanged{unit_id: guid, name: name, type: type},
              %P.UnitMemberOfGuildChange{unit_id: guid, guild_ids: ids}
            ] do
          BezgelorWorld.Zone.Instance.broadcast_packet(zone, packet)
        end

      _ ->
        :ok
    end
  catch
    :exit, _ -> :ok
  end

  ## Recruitment

  defp recruiting_list(core) do
    guilds =
      for {_, g} <- core.guilds, View.recruiting?(g) do
        Map.put(View.recruit_info(g, core.chars), :recruiters, recruiters(core, g))
      end

    %P.RecruitmentGuildsList{guilds: guilds}
  end

  defp recruiters(core, guild) do
    for {cid, _} <- guild.members, Core.can?(guild, cid, :invite), do: Core.name_of(core, cid)
  end

  ## Influence

  # What was counted since the last payment. What the database refuses waits for the next one.
  defp pay_earned(state), do: state |> pay_influence() |> pay_taxes()

  # One influence for every 10 experience (designed, `:guild_xp_per_influence`), the rest left over.
  defp pay_influence(state) do
    rate = Application.get_env(:bezgelor_world, :guild_xp_per_influence, 10)

    Enum.reduce(state.earned, state, fn {gid, xp}, state ->
      with amount when amount > 0 <- div(xp, rate),
           {:ok, state} <- try_run(state, nil, &Core.add_influence(&1, gid, amount, &2)) do
        %{state | earned: put_left(state.earned, gid, rem(xp, rate))}
      else
        {:error, state} -> state
        _ -> state
      end
    end)
  end

  defp put_left(earned, gid, 0), do: Map.delete(earned, gid)
  defp put_left(earned, gid, left), do: Map.put(earned, gid, left)

  # As a deposit (`Guild.Bank`), but no log line: they would push the members' own out of the log.
  defp pay_taxes(state) do
    Enum.reduce(state.taxes, state, fn {gid, amount}, state ->
      case deposit_tax(gid, amount) do
        {:ok, total} ->
          %{state | taxes: Map.delete(state.taxes, gid)}
          |> run(nil, &Core.bank_changed(&1, gid, %{money: total}, &2))

        # No such guild any more.
        {:error, :insufficient} ->
          Logger.warning("[Guild] #{amount} copper of taxes for guild #{gid} dropped: it has no bank")
          %{state | taxes: Map.delete(state.taxes, gid)}

        {:error, reason} ->
          Logger.warning("[Guild] #{amount} copper of taxes for guild #{gid} wait: #{inspect(reason)}")
          state
      end
    end)
  end

  defp deposit_tax(gid, amount) do
    Guilds.adjust_money(gid, amount)
  rescue
    error -> {:error, error}
  end

  ## Progress

  defp publish_progress(cid, event) do
    BezgelorWorld.Progress.publish(cid, event)
  rescue
    _ -> :ok
  end

  ## The ETS mirror

  # Write the guilds and memberships that differ between two core states.
  defp sync_mirror(old, new) do
    warparties =
      for {gid, guild} <- new.guilds, Map.get(old.guilds, gid) != guild do
        view = mirror(guild)
        known = :ets.lookup(@table, {:guild, gid})
        :ets.insert(@table, {{:guild, gid}, view})
        if guild.type == @warparty and known != [{{:guild, gid}, view}], do: gid
      end

    disbanded =
      for {gid, guild} <- old.guilds, not Map.has_key?(new.guilds, gid) do
        :ets.delete(@table, {:guild, gid})
        if guild.type == @warparty, do: gid
      end

    # (After the mirror: the warplot reads it.)
    for gid <- warparties ++ disbanded, gid, do: BezgelorWorld.Warplots.warparty_changed(gid)

    for {cid, ids} <- new.by_char, Map.get(old.by_char, cid) != ids do
      if ids == [], do: :ets.delete(@table, {:member, cid}), else: :ets.insert(@table, {{:member, cid}, ids})
    end

    for {cid, gid} <- new.affiliation, Map.get(old.affiliation, cid) != gid do
      :ets.insert(@table, {{:plate, cid}, gid})
    end

    for {cid, _} <- old.affiliation, not Map.has_key?(new.affiliation, cid) do
      :ets.delete(@table, {:plate, cid})
    end

    :ok
  end

  defp mirror(guild) do
    members = Map.keys(guild.members)

    %{
      id: guild.id,
      type: guild.type,
      name: guild.name,
      leader_id: guild.leader_id,
      flags: guild.flags,
      members: members,
      chat: for(cid <- members, Core.can?(guild, cid, :member_chat), do: cid),
      officer: for(cid <- members, Core.can?(guild, cid, :officer_chat), do: cid),
      permissions: if(guild.type == @warparty, do: permissions(guild), else: %{})
    }
  end

  defp permissions(guild) do
    for {cid, _member} <- guild.members, rank = Core.rank_of(guild, cid), into: %{}, do: {cid, rank.permissions}
  end
end
