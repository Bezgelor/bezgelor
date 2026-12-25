defmodule BezgelorProtocol.PacketRegistry do
  @moduledoc """
  Registry mapping opcodes to handler modules.

  ## Overview

  The PacketRegistry maintains a mapping from packet opcodes to handler
  modules. When a packet arrives, the Connection looks up the handler
  and dispatches the packet for processing.

  ## Built-in Handlers

  Some handlers are registered by default:

  - `:client_hello_auth` -> `BezgelorProtocol.Handler.RealmAuthHandler`
  - `:client_encrypted` -> `BezgelorProtocol.Handler.EncryptedHandler`

  ## Custom Handlers

  You can register additional handlers at runtime:

      PacketRegistry.register(:my_opcode, MyHandler)

  Handler modules must implement the `BezgelorProtocol.Handler` behaviour.

  ## Storage

  The handler map lives in `:persistent_term`, so `lookup/1` (called for every
  inbound packet) is a lock-free read with no message passing. Writes are rare
  (startup registration) and are serialized through the registry process when
  it is running. Every write replaces the whole map and costs a global
  persistent_term GC pass, so register in batches with `register_many/1`.
  """

  use GenServer

  alias BezgelorProtocol.{Handler, Opcode}

  @key {__MODULE__, :handlers}

  @doc "Start the packet registry process (owns writes; reads never touch it)."
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Look up the handler for an opcode."
  @spec lookup(atom()) :: module() | nil
  def lookup(opcode) when is_atom(opcode) do
    Map.get(handlers(), Opcode.canonical(opcode))
  end

  @doc "Register a handler for an opcode."
  @spec register(atom(), module()) :: :ok
  def register(opcode, handler) when is_atom(opcode) and is_atom(handler) do
    register_many([{opcode, handler}])
  end

  @doc "Register several handlers with a single persistent_term write."
  @spec register_many([{atom(), module()}]) :: :ok
  def register_many(entries) when is_list(entries) do
    entries =
      Enum.map(entries, fn {opcode, handler} when is_atom(opcode) and is_atom(handler) ->
        {Opcode.canonical(opcode), handler}
      end)

    case Process.whereis(__MODULE__) do
      nil -> put_entries(entries)
      _pid -> GenServer.call(__MODULE__, {:register, entries})
    end
  end

  @doc "Remove the handler for an opcode (tests)."
  @spec unregister(atom()) :: :ok
  def unregister(opcode) when is_atom(opcode) do
    opcode = Opcode.canonical(opcode)

    case Process.whereis(__MODULE__) do
      nil -> delete_entry(opcode)
      _pid -> GenServer.call(__MODULE__, {:unregister, opcode})
    end
  end

  @doc "List all registered handlers."
  @spec all() :: %{atom() => module()}
  def all, do: handlers()

  @doc "The built-in handler map (canonical opcode atoms), ignoring runtime registrations."
  @spec defaults() :: %{atom() => module()}
  def defaults, do: default_handlers()

  # GenServer

  @impl true
  def init(_opts) do
    # Defaults always present; registrations made before a (re)start survive it.
    :persistent_term.put(@key, Map.merge(default_handlers(), :persistent_term.get(@key, %{})))
    {:ok, nil}
  end

  @impl true
  def handle_call({:register, entries}, _from, state) do
    {:reply, put_entries(entries), state}
  end

  def handle_call({:unregister, opcode}, _from, state) do
    {:reply, delete_entry(opcode), state}
  end

  # Private

  defp handlers do
    case :persistent_term.get(@key, nil) do
      nil -> default_handlers()
      map -> map
    end
  end

  defp put_entries(entries) do
    :persistent_term.put(@key, Map.merge(handlers(), Map.new(entries)))
    :ok
  end

  defp delete_entry(opcode) do
    :persistent_term.put(@key, Map.delete(handlers(), opcode))
    :ok
  end

  defp default_handlers do
    Map.new(raw_default_handlers(), fn {opcode, handler} ->
      {Opcode.canonical(opcode), handler}
    end)
  end

  defp raw_default_handlers do
    %{
      # Connection state (ignored, sent by client during handshake)
      client_state: Handler.StateHandler,
      client_encrypted: Handler.EncryptedHandler,
      # Realm Server handlers (port 23115)
      client_hello_auth_realm: Handler.RealmAuthHandler,
      # World Server handlers (port 24000) - protocol-layer only
      # World-layer handlers are registered at runtime by BezgelorWorld.HandlerRegistration
      client_hello_realm: Handler.WorldAuthHandler,
      client_packed_world: Handler.PackedWorldHandler,
      client_packed: Handler.PackedHandler,
      client_pregame_keep_alive: Handler.KeepAliveHandler,
      client_character_list: Handler.CharacterListHandler,
      client_character_create: Handler.CharacterCreateHandler,
      client_character_select: Handler.CharacterSelectHandler,
      client_character_delete: Handler.CharacterDeleteHandler,
      client_realm_list: Handler.RealmListHandler,
      client_realm_select: Handler.RealmSelectHandler,
      client_entered_world: Handler.EnteredWorldHandler,
      client_played_request: Handler.PlayedHandler,
      client_logout_request: Handler.LogoutHandler,
      client_logout_confirm: Handler.LogoutConfirmHandler,
      # Client statistics/telemetry
      client_statistics_connection: Handler.StatisticsConnectionHandler,
      client_statistics_framerate: Handler.StatisticsFramerateHandler,
      client_statistics_watchdog: Handler.StatisticsWatchdogHandler,
      client_statistics_window_open: Handler.StatisticsWindowOpenHandler,
      client_statistics_gfx: Handler.StatisticsGfxHandler,
      # Movement/Entity commands
      client_entity_command: Handler.EntityCommandHandler,
      # Spell casting (cast loop runs in the zone instance)
      client_cast_spell: Handler.CastSpellHandler,
      client_cast_spell_continuous: Handler.CastSpellContinuousHandler,
      client_move_to_cast: Handler.MoveToCastHandler,
      client_spell_stop_cast: Handler.SpellStopCastHandler,
      client_spell_client_side_interaction: Handler.SpellClientSideInteractionHandler,
      client_cancel_effect: Handler.CancelEffectHandler,
      client_cast_default_attack: Handler.DefaultAttackHandler,
      client_resurrect_accept: Handler.ResurrectAcceptHandler,
      client_resurrect_request: Handler.ResurrectRequestHandler,
      client_path_change_request: Handler.PathRequestHandler.Change,
      client_path_unlock_request: Handler.PathRequestHandler.Unlock,
      client_vehicle_disembark: Handler.VehicleDisembarkHandler,
      client_vehicle_board: Handler.VehicleBoardHandler,
      client_activate_unit_cast: Handler.ActivateUnitCastHandler,
      client_activate_unit: Handler.ActivateUnitHandler,
      client_emote: Handler.EmoteHandler,
      client_zone_change: Handler.ZoneChangeHandler,
      client_player_movement_speed_update: Handler.MovementSpeedUpdateHandler,
      # Sprint and dash (BezgelorWorld.Zone.Mobility)
      client_dash: Handler.DashHandler,
      client_random_roll_request: Handler.RandomRollHandler,
      client_cc_state_knockdown_break: Handler.KnockdownBreakHandler,
      client_set_sprint_state: Handler.SprintStateHandler,
      # Settings/Options
      client_options: Handler.OptionsHandler,
      # Combat options, kept in the session: all three at once (sent after every world change), and each alone
      client_combat_options: Handler.OptionsHandler.CombatOptions,
      client_combat_log_disable_others: Handler.OptionsHandler.CombatLogDisableOthers,
      client_combat_log_disables: Handler.OptionsHandler.CombatLogDisables,
      # Keybindings (bez-wk8o): request, save (BiInputKeySet from the client), choose a set
      client_request_input_key_set: Handler.InputKeySetHandler,
      bi_input_key_set: Handler.InputKeySetHandler.Save,
      client_set_input_key_set: Handler.InputKeySetHandler.Select,
      # Entity targeting/selection
      client_entity_select: Handler.EntitySelectHandler,
      # Dialog acknowledgment
      client_dialog_opened: Handler.DialogOpenedHandler,
      # Client notices that wait for no reply (the handler's moduledoc has the evidence)
      client_cinematic_camera_subject_pos_vel: Handler.ClientNoticeHandler,
      client_cinematic_camera_subject_spline: Handler.ClientNoticeHandler,
      client_cinematic_camera_subject_unit: Handler.ClientNoticeHandler,
      client_cinematic_white_out_finished: Handler.ClientNoticeHandler,
      client_fortune_notify_game: Handler.ClientNoticeHandler,
      client_fortune_notify_storefront: Handler.ClientNoticeHandler,
      state2: Handler.ClientNoticeHandler,
      # Marketplace/Auction
      client_request_owned_commodity_orders: Handler.CommodityOrdersHandler,
      client_request_owned_item_auctions: Handler.ItemAuctionsHandler,
      # Unknown opcodes (for investigation)
      client_unknown_0x0269: Handler.Unknown0x0269Handler,
      client_unknown_0x00FB: Handler.Unknown0x00FBHandler,
      client_game_camera_constrained: Handler.GameCameraConstrainedHandler,
      # The client's acknowledgement of a ServerMovementControl (named Server0635 in NexusForever)
      client_unknown_0x0635: Handler.MovementControlAckHandler
    }
  end
end
