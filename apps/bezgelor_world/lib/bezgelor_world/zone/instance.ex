defmodule BezgelorWorld.Zone.Instance do
  @moduledoc """
  Zone instance GenServer.

  Each instance represents an active shard of a zone containing:
  - Entities (players, creatures, objects)
  - Zone-specific state
  - Spatial index for range queries

  ## Instance Types

  - **Open World**: Shared instances (e.g., main world zones)
  - **Dungeon**: Private instances per group
  - **Housing**: Private instances per player/guild

  ## Player ownership

  The instance is the authority for its players' world state: the entity
  (position, rotation, health, ...), the player's connection process, and the
  data needed to describe the player to others. Connections register with
  `enter/4`, forward movement with `player_moved/4` and leave with `leave/2`
  (which returns the final entity for persistence). The instance monitors each
  connection, so a dropped connection is cleaned up even if it never calls
  `leave/2`. Packets to players go straight to their connections - no
  WorldManager lookup per broadcast.

  ## Usage

      # Add a player to the zone
      Zone.Instance.add_entity(instance, player_entity)

      # Find entities in range
      Zone.Instance.entities_in_range(instance, {x, y, z}, 100.0)

      # Broadcast to all entities
      Zone.Instance.broadcast(instance, {:chat, sender, message})
  """

  use GenServer

  @harvest_spell_bases [13852, 19770, 21373]

  alias BezgelorCore.{AI, Entity, SpatialGrid}
  alias BezgelorProtocol.{AbilityPackets, Connection, PacketWriter, StandingSpells}

  alias BezgelorProtocol.Packets.World.{
    ServerQuestSpellShortcut,
    ServerReputationOverrideAdd,
    ServerReputationOverrideRemove,
    ServerEmote,
    ServerEntityCreate,
    ServerEntityDeathState,
    ServerEntityDestroy,
    ServerEntityHealthUpdate,
    ServerEntityPropertiesUpdate,
    ServerEntityStatUpdateInteger,
    ServerMovementControl,
    ServerPlayerHealthUpdate,
    ServerResurrectionState,
    ServerSetUnitPathType,
    ServerSpellCastResult,
    ServerSpellInterrupted1,
    ServerStoryPanelCustomShow,
    ServerUnitEnteredCombat
  }

  alias BezgelorWorld.Inventory
  alias BezgelorWorld.{ItemUse, KillExperience, ObjectiveTeleports, Progress, VehicleRoutes, WorldManager}
  alias BezgelorWorld.{LevelScaling, Planes}
  alias BezgelorWorld.Zone.{
    GroupExperience,
    GroupRenown,
    Harvest,
    KillChains,
    Loot,
    QuestCrystals
  }

  alias BezgelorWorld.Zone.StepBars
  alias BezgelorWorld.Zone.HealThreat
  alias BezgelorWorld.Group.ZoneHooks, as: GroupHooks
  alias BezgelorWorld.Social.ZoneHooks, as: SocialHooks

  alias BezgelorWorld.Zone.{
    Mounts,
    PendingSaves,
    Pets,
    PlayerAuras,
    PlayerQuests,
    PlayerResources,
    PlayerViews,
    TaxiVehicle,
    VanityPets,
    VehicleSeats
  }

  alias BezgelorWorld.Zone.Admission
  alias BezgelorWorld.Zone.EmptyZone
  alias BezgelorWorld.Zone.SlowMessages
  alias BezgelorWorld.Zone.TickPhases
  alias BezgelorWorld.Zone.BoardTrail
  alias BezgelorWorld.Zone.Mobility
  alias BezgelorWorld.Zone.PassThrough
  alias BezgelorWorld.Path.Missions
  alias BezgelorWorld.Zone.PlayerPaths
  alias BezgelorWorld.Zone.Discoveries
  alias BezgelorWorld.Zone.ReachLog
  alias BezgelorWorld.Zone.AirCircles
  alias BezgelorWorld.Zone.RunOver
  alias BezgelorWorld.Zone.Carried
  alias BezgelorWorld.Zone.SpeedPads
  alias BezgelorWorld.Zone.Summons
  alias BezgelorWorld.Zone.Traps
  alias BezgelorWorld.Zone.TremorRidgeCages
  alias BezgelorWorld.Zone.VisibilityGates
  alias BezgelorWorld.Quest.ObjectiveRules
  alias BezgelorWorld.Quest.ScanSteps
  alias BezgelorWorld.Zone.Arrival
  alias BezgelorWorld.Quest.{LiveEventGivers, PrimalLifeEnergy, QuestLog, Relations}
  alias BezgelorWorld.Zone.PathHooks
  alias BezgelorWorld.Zone.{EventFoes, KillClusters, QuestFoes}
  alias BezgelorWorld.Progress.{ReputationCache, ReputationOverrides}
  alias BezgelorWorld.Zone.DuelHooks
  alias BezgelorWorld.Zone.TradeHooks
  alias BezgelorWorld.Zone.PvpHooks
  alias BezgelorWorld.Zone.RentedMounts
  alias BezgelorWorld.Zone.ReturningPlayer
  alias BezgelorWorld.Zone.Stored
  alias BezgelorWorld.Zone.ScriptHooks
  alias BezgelorWorld.Zone.ActivityHooks
  alias BezgelorWorld.Zone.CommandHooks
  alias BezgelorWorld.Zone.UnstuckHooks
  alias BezgelorWorld.Zone.ServiceHooks
  alias BezgelorWorld.Zone.DeathHooks
  alias BezgelorWorld.Zone.SpecHooks
  alias BezgelorWorld.Zone.AppearanceHooks
  alias BezgelorWorld.Zone.LoreHooks
  alias BezgelorWorld.Zone.TeleporterHooks
  alias BezgelorWorld.Zone.HousingMicrophone
  alias BezgelorWorld.Zone.LiveEventAuras
  alias BezgelorWorld.Zone.LiveEventHooks
  alias BezgelorWorld.Zone.LiveEventPlugs
  alias BezgelorWorld.Zone.PortalPads
  alias BezgelorWorld.Zone.SubdueHooks
  alias BezgelorWorld.Zone.{TetherAnchors, Thaw}
  alias BezgelorWorld.Zone.{Lifts, Translocate}
  alias BezgelorWorld.Zone.ClientSideInteractions
  alias BezgelorWorld.Zone.ZoneAuras

  alias BezgelorWorld.Spell.{
    AuraPackets,
    Auras,
    Blind,
    CarriedBuffs,
    Caster,
    CooldownModifier,
    DefaultAttack,
    DesignedLinks,
    FieldUnit,
    PlayerProperties,
    Procs,
    SupportEffects,
    ThreatControl,
    Unit,
    UnitEffects,
    Vital
  }

  alias BezgelorWorld.Zone.Creatures
  alias BezgelorWorld.Telemetry.Observe

  require Logger

  @type instance_id :: non_neg_integer()

  @type state :: %{
          zone_id: non_neg_integer(),
          instance_id: instance_id(),
          zone_data: map(),
          entities: %{non_neg_integer() => Entity.t()},
          spatial_grid: SpatialGrid.t(),
          players: MapSet.t(non_neg_integer()),
          creatures: MapSet.t(non_neg_integer()),
          player_info: %{non_neg_integer() => player_info()},
          zone_creatures: Creatures.t(),
          creature_casters: %{non_neg_integer() => Caster.t()},
          players_in_combat: MapSet.t(non_neg_integer())
        }

  # Creature AI tick: combat every tick; idle movement (patrols, wandering)
  # every @idle_ticks ticks, the 1 s of the old shared tick.
  @creature_tick_ms 250
  # The tick message carries the monotonic microsecond it is due at, for its lateness.
  @creature_tick_us @creature_tick_ms * 1_000

  # Room for the binaries the zone keeps outside its heap, in words, before the VM cleans the zone's whole heap because
  # of them (it rounds this up to 9.6 MB). The VM's own least is 46,422 words (363 kB). The terrain cells of the zone's
  # lines of sight (`BezgelorData.Terrain.heights/2`, up to 1,024 of 578 bytes) alone are more than that, and as they
  # stay, each clean-up leads to the next: some 11 a second, 23 ms each, and after each a small one that copies the
  # whole heap again (25 ms). Together that was half the zone's time.
  @min_bin_vheap_words 1_000_000

  # A zone's first ticks after it has loaded add no lateness sample: a zone that is still settling
  # (tables built by the first message that needs them, other zones loading beside it) is warming
  # up, not late. 12 ticks are 3 s; after them the zone is measured as ever.
  @warm_ticks 12

  # The client says once that an ability key went down (ClientCastSpellContinuous with
  # ButtonPressed) and once that it came up; it does not resend a held key. So the zone
  # presses a held key again itself (`hold_cast/3`): first after `@held_first_ms` (longer
  # than a tap, so a tap casts once), then every `@held_repeat_ms`, until the release of
  # that key. With several keys down the last one pressed repeats; when it comes up, the
  # one before it goes on. Designed values.
  @held_first_ms 250
  @held_repeat_ms 100

  # The mount key's press that comes this soon after the player left the mount
  # (ClientVehicleDisembark) is the same toggle, not a new summon. Designed value.
  @mount_key_toggle_ms 1_000
  @idle_ticks 4
  # Class resources (Focus, Suit Power, Spell Power, Dash; builder drains) refill every
  # @resource_ticks ticks, 500 ms, in half-size steps: the per-second totals are unchanged and the bar
  # moves twice a second, as shields do (ShieldTickTime, property 177: 500 ms). Designed (GitHub #2012):
  # the client tables give no interval for class resources, and a once-a-second step made Suit Power
  # look slow.
  @resource_ticks 2

  # Endurance (the sprint meter) refills on its own shorter step: the client shows each value it
  # is sent and does not regenerate between them, so an update every 500 ms fills the meter
  # in jumps (GitHub #1646). The step runs only while a player's Endurance is below its maximum and not blocked
  # (`arm_endurance_tick/1`). Designed value; docs/research/2026-10-13-sprint-and-dash.md.
  @endurance_tick_ms 100

  # ResurrectionType
  @rez_spell_caster_location 0x04

  # CastResult SpellPreRequisites (0x11, Spell4CastResult "Spell prerequisites not met"): a zone
  # ability pressed with none of its units in reach (its prerequisite, "You must be near a
  # Catapult in Point Firestorm", as the server judges it; `refuse_cast/4`).
  @cast_result_spell_prerequisites 0x11
  # TargetIsNotUseable (Spell4CastResult 100, localizedTextIdDisplayText 119770).
  @cast_result_target_not_useable 0x64

  @horn 34_573
  @aggression_enhancer 30_849
  @unmodified_pumera 24_268
  @enhanced_pumera 24_266
  # (CastResult CasterMovement: what a player the server is flying is told for a cast)
  @cast_result_in_flight 0x22
  # CastResult Ok: nothing is shown, the client drops the press it names (`gather_with_tool/6`).
  @cast_result_ok 0x00

  # Per-player data the instance needs besides the entity.
  @type player_info :: %{
          connection: pid(),
          monitor: reference(),
          character: map(),
          properties: map(),
          vitals: %{non_neg_integer() => float()},
          caster: Caster.t()
        }

  # Client API

  # As in EnteredWorldHandler. All direct callers share one deadline per zone start.
  @load_timeout_ms 60_000

  @doc """
  Start a zone instance.
  """
  def start_link(opts) do
    zone_id = Keyword.fetch!(opts, :zone_id)
    instance_id = Keyword.fetch!(opts, :instance_id)
    loading = {:loading, System.monotonic_time(:millisecond) + @load_timeout_ms}

    # A message that holds the zone up too long is logged with its kind (Zone.SlowMessages).
    GenServer.start_link(__MODULE__, opts,
      name: {:via, Registry, {BezgelorWorld.ZoneRegistry, {zone_id, instance_id}, loading}},
      debug: SlowMessages.debug_options(zone_id, instance_id)
    )
  end

  @doc """
  Get the registry name for a zone instance.
  """
  def via_tuple(zone_id, instance_id) do
    {:via, Registry, {BezgelorWorld.ZoneRegistry, {zone_id, instance_id}}}
  end

  @doc """
  Add an entity to the zone.
  """
  @spec add_entity(pid() | {non_neg_integer(), instance_id()}, Entity.t()) :: :ok
  def add_entity(instance, %Entity{} = entity) when is_pid(instance) do
    GenServer.cast(instance, {:add_entity, entity})
  end

  def add_entity({zone_id, instance_id}, %Entity{} = entity) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:add_entity, entity})
  end

  @doc """
  Remove an entity from the zone.
  """
  @spec remove_entity(pid() | {non_neg_integer(), instance_id()}, non_neg_integer()) :: :ok
  def remove_entity(instance, guid) when is_pid(instance) do
    GenServer.cast(instance, {:remove_entity, guid})
  end

  def remove_entity({zone_id, instance_id}, guid) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:remove_entity, guid})
  end

  # Timeout for GenServer calls to prevent deadlocks (10 seconds)
  @call_timeout 10_000
  # Properties an inspecting client is not told (`inspected/3`), as it is not told when they change: how the unit moves
  # (MoveSpeedMultiplier 100, FrictionMax 110, JumpHeight 129, GravityMultiplier 130, SlowFallMultiplier 180,
  # MountSpeedMultiplier 191).
  @movement_properties [100, 110, 129, 130, 180, 191]
  # The properties of the client's units (UnitProperty2) that a player can have
  @player_properties 0..196
  # A boarding the zone comes to later than this after the call is not carried out: the player's flight has given up on
  # the taxi, or is about to (`board_taxi/4`).
  @board_by_ms @call_timeout - 1_000
  # When a player standing on a moving platform is shown on it again: to a viewer after its introduction, and to all
  # (the first) after it got on (a client test: two players on the Hycrest drop ship saw each other only after the jump).
  @rider_again_ms [500, 2_000, 5_000]
  # The mid-air question of the periodic position save: asked by the player's connection on the
  # movement path, and the save is optional (docs/design/designed-values.md, "Movement: position save").
  @airborne_timeout_ms 100

  @doc """
  Ask the zone to send the caller `{:zone_loaded, ref}` once it has loaded (at once when it has). Returns
  `ref`, which also monitors the zone. For world entry: a zone answers nothing before it has loaded.
  """
  @spec notify_loaded(pid()) :: reference()
  def notify_loaded(zone) do
    ref = Process.monitor(zone)
    GenServer.cast(zone, {:notify_loaded, self(), ref})
    ref
  end

  # Direct callers can arrive as soon as init returns. Only the caller waits,
  # and only while the registry still says this instance is loading. Use the
  # same PID for both calls so a restart cannot redirect a pending entry.
  defp call_when_loaded({zone_id, instance_id} = key, request) do
    case Registry.lookup(BezgelorWorld.ZoneRegistry, key) do
      [{pid, status}] ->
        await_loaded(pid, status)
        GenServer.call(pid, request, @call_timeout)

      [] ->
        server = via_tuple(zone_id, instance_id)
        exit({:noproc, {GenServer, :call, [server, request, @call_timeout]}})
    end
  end

  defp call_when_loaded(pid, request) when is_pid(pid) do
    await_loaded(pid)
    GenServer.call(pid, request, @call_timeout)
  end

  @doc "Wait for this zone's remaining startup budget before taking a world entry lock."
  @spec await_loaded(pid()) :: :ok
  def await_loaded(pid) when is_pid(pid) do
    with [key] <- Registry.keys(BezgelorWorld.ZoneRegistry, pid),
         [status] <- Registry.values(BezgelorWorld.ZoneRegistry, key, pid) do
      await_loaded(pid, status)
    end

    :ok
  end

  # A monitored call ends on death or timeout and drops any late reply.
  defp await_loaded(pid, {:loading, deadline}) do
    remaining = max(0, deadline - System.monotonic_time(:millisecond))
    :ok = GenServer.call(pid, :await_loaded, remaining)
  end

  defp await_loaded(_pid, _count), do: :ok

  @doc """
  Register a player (owned by `connection`) in the zone.

  `character` is the character record used to describe the player to others
  (name, race, class, appearance, gear). Other players are sent this player's
  ServerEntityCreate and this player is sent theirs.

  `{:error, :progress_unread}` when the database did not answer with the player's quests and paths: they are not in the
  zone then, and can try again (`BezgelorWorld.Zone.Stored`).
  """
  @spec enter({non_neg_integer(), instance_id()}, Entity.t(), map(), pid()) :: :ok | {:error, :progress_unread}
  def enter({_, _} = zone, %Entity{type: :player} = entity, character, connection) do
    await_saved(character)
    call_when_loaded(zone, {:enter, entity, character, connection})
  end

  @doc """
  Enter after a teleport, carrying spell cooldowns (`%{spell4_id =>
  remaining_ms}`) from the instance the player left (`transfer_out/4`).
  Transfers can also carry shared cooldowns and spent charge pools.
  The map entry reference scopes ability inventory changes to this visit.
  Initial entry goes through `login/6` instead.
  """
  def enter(
        zone,
        %Entity{type: :player} = entity,
        character,
        connection,
        cooldowns,
        map_entry_ref \\ nil,
        spell_state \\ %{}
      ) do
    await_saved(character)

    call_when_loaded(
      zone,
      {:enter, entity, character, connection, cooldowns, map_entry_ref, spell_state}
    )
  end

  @doc "`enter/7` from the player's own connection, once the database answers (`Stored.arrive/2`)."
  def arrive(zone, entity, character, connection, cooldowns, map_entry_ref, spell_state) do
    Stored.arrive(fn ->
      try do
        enter(zone, entity, character, connection, cooldowns, map_entry_ref, Stored.fresh(spell_state))
      catch
        # (`await_saved/1`)
        :exit, {:not_saved, _} -> {:error, :progress_unread}
      end
    end)
  end

  # The zone reads the player from the database. What is still being written (a hand-in of a visit that ended by a lost
  # connection) is waited for here, in the connection, not in the zone among everyone else. A hand-in that is still not
  # stored after that ends the connection: the zone would read the quest as ready, and take it a second time. (A login
  # is refused until then, `Zone.Admission.take?/3`.)
  defp await_saved(%{id: id}) when is_integer(id) do
    with {:error, :timeout} <- BezgelorDb.WriteBehind.flush(id, [:quests]),
         true <- BezgelorDb.WriteBehind.confirming?(id),
         do: exit({:not_saved, {__MODULE__, :enter, [id]}})

    :ok
  end

  defp await_saved(_character), do: :ok

  @doc """
  Remove a player that is teleporting: like `leave/2`, and also returns its
  running spell cooldowns (`%{spell4_id => remaining_ms}`) for the destination.
  With `:with_spec`, include the active action set, personal and shared cooldown
  deadlines, active cooldown modifiers, spent charge pools, and the public events
  the player was in (`public_events`), which the client is told of before it changes world.
  `same_instance?` tells map scripts that the client is reloading this instance.
  """
  @spec transfer_out(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          boolean() | :with_spec
        ) ::
          {:ok, Entity.t(), map()} | {:ok, Entity.t(), map(), non_neg_integer()} | :error
  def transfer_out(zone, guid, same_instance? \\ false)

  def transfer_out(zone, guid, same_instance?) when is_boolean(same_instance?) do
    with {:ok, entity, %{cooldowns: deadlines, captured_at: now}, _active_spec} <-
           transfer_out(zone, guid, :with_spec, same_instance?) do
      {:ok, entity, Map.new(deadlines, fn {id, deadline} -> {id, deadline - now} end)}
    end
  end

  def transfer_out(zone, guid, :with_spec), do: transfer_out(zone, guid, :with_spec, false)

  @spec transfer_out({non_neg_integer(), instance_id()}, non_neg_integer(), :with_spec, boolean()) ::
          {:ok, Entity.t(), map(), non_neg_integer()} | :error
  def transfer_out(zone, guid, :with_spec, same_instance?),
    do: transfer_out(zone, guid, :with_spec, same_instance?, nil)

  @doc "Transfer only the unit this connection entered, even after a fast relog."
  @spec transfer_out(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          :with_spec,
          boolean(),
          pid() | nil
        ) ::
          {:ok, Entity.t(), map(), non_neg_integer()} | :error | :stale
  def transfer_out({zone_id, instance_id}, guid, :with_spec, same_instance?, connection) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:transfer_out, guid, same_instance?, connection},
      @call_timeout
    )
  end

  @doc "Write the player's long persistent buffs (`CarriedBuffs.lasting/2`) down, for `BezgelorProtocol.PlayedTime`."
  @spec keep_buffs({non_neg_integer(), instance_id()}, non_neg_integer()) :: :ok
  def keep_buffs({zone_id, instance_id}, guid), do: GenServer.cast(via_tuple(zone_id, instance_id), {:keep_buffs, guid})

  @doc "Remove a player; returns its final entity (authoritative state for persistence)."
  @spec leave({non_neg_integer(), instance_id()}, non_neg_integer()) :: {:ok, Entity.t()} | :error
  def leave({zone_id, instance_id}, guid) do
    GenServer.call(via_tuple(zone_id, instance_id), {:leave, guid}, @call_timeout)
  end

  @doc """
  Remove a player like `leave/2`, and say which place to store for it (`Zone.FallDamage.place/3`): `:here`, the
  entity's own; the last place it stood, when the zone has it in mid-air or on a moving
  platform (`Zone.Platforms`); or nil, when the zone knows of none and what is stored
  stays. Asked in the same call, so a busy zone cannot cost a logout its place by not replying in time.
  """
  @spec leave_status({non_neg_integer(), instance_id()}, non_neg_integer()) ::
          {:ok, Entity.t(), :here | BezgelorWorld.Zone.FallDamage.place() | nil} | :error
  def leave_status({zone_id, instance_id}, guid) do
    GenServer.call(via_tuple(zone_id, instance_id), {:leave_status, guid}, @call_timeout)
  end

  @doc """
  `leave_status/2` for the player `connection` entered: `:error` when a newer
  connection has entered the zone as the same player since (the player is back in
  the game before the server saw the closed game's connection drop), which stays.
  `:handover`: the player comes back on another connection at once, and its group is told nothing.
  The zone's process may be named in place of its key: one that was started again since is not asked then.
  """
  @spec leave_status(
          {non_neg_integer(), instance_id()} | pid(),
          non_neg_integer(),
          pid(),
          :logout | :handover,
          timeout()
        ) ::
          {:ok, Entity.t(), :here | BezgelorWorld.Zone.FallDamage.place() | nil} | :error
  def leave_status(zone, guid, connection, why \\ :logout, timeout \\ @call_timeout)

  def leave_status({zone_id, instance_id}, guid, connection, why, timeout) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:leave_status, guid, connection, why},
      timeout
    )
  end

  def leave_status(zone, guid, connection, why, timeout) when is_pid(zone),
    do: GenServer.call(zone, {:leave_status, guid, connection, why}, timeout)

  @doc "Admit a login on the exact ready PID, sharing the call budget across both zones."
  def login(zone, key, entity, character, session, spells) do
    Stored.arrive(fn ->
      # What the outage has held up is written first, here and not in the zone.
      case BezgelorDb.WriteBehind.flush(Map.get(character, :id), :all, Stored.flush_ms()) do
        :ok -> Admission.enter(zone, key, entity, character, session, Stored.fresh(spells), @call_timeout)
        {:error, :timeout} -> {:error, :unavailable}
      end
    end)
  end

  @doc """
  A player cast an ability (resolved to its Spell4Base id and tier by the
  connection). Non-blocking; results go to the players as spell packets.
  """
  @spec cast_spell({non_neg_integer(), instance_id()}, non_neg_integer(), Caster.request()) :: :ok
  def cast_spell({zone_id, instance_id}, guid, request) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:cast_spell, guid, request})
  end

  @doc """
  A player used an inventory item whose ItemSpecial casts the Spell4 `request.spell4_id`
  (`BezgelorWorld.ItemUse`). Checks the special's prerequisite and casts through the
  normal path, refusing rather than queueing on the global cooldown. Returns
  `:started | :prerequisite | :refused | :in_flight (a cast of this item is still going) | :not_found`.
  `unit_extra` adds fields (achievements, titles) to the unit the prerequisite is read on.
  """
  @spec use_item(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          map(),
          non_neg_integer(),
          map()
        ) :: :started | :prerequisite | :refused | :in_flight | :not_found
  def use_item({zone_id, instance_id}, guid, request, prerequisite_id, unit_extra \\ %{}) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:use_item, guid, Map.put(request, :refuse_on_global_cooldown, true), prerequisite_id,
       unit_extra},
      @call_timeout
    )
  catch
    # The zone is gone (a transfer in progress): nothing was cast.
    :exit, _ -> :not_found
  end

  @doc """
  A player's default attack (ClientCastDefaultAttack): casts its class's
  default attack spell (`BezgelorWorld.Spell.DefaultAttack`) at its target.
  """
  @spec default_attack({non_neg_integer(), instance_id()}, non_neg_integer()) :: :ok
  def default_attack({zone_id, instance_id}, guid) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:default_attack, guid})
  end

  @doc """
  A player's equipped items changed: recompute its properties and default
  attack and show its new visuals (`BezgelorWorld.EquipmentRefresh`).
  """
  @spec refresh_equipment({non_neg_integer(), instance_id()}, non_neg_integer()) :: :ok
  def refresh_equipment({zone_id, instance_id}, guid) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:refresh_equipment, guid})
  end

  @doc """
  An appearance effect on a player outside a spell (the GM commands, a teleport
  summoning the pet again): `:learn_dye`, `:unlock_pet_flair`, `:unlock_vanity_pet`
  (a Spell4 id) or `:summon_vanity_pet` (a Creature2 id); see `BezgelorWorld.Zone.AppearanceHooks`.
  """
  @spec appearance_effect(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          atom(),
          non_neg_integer()
        ) :: :ok
  def appearance_effect({zone_id, instance_id}, guid, kind, id) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:appearance_effect, guid, kind, id})
  end

  @doc "Summon the player's vanity pet of this creature again (after a teleport)."
  @spec summon_vanity_pet(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer()
        ) :: :ok
  def summon_vanity_pet(zone, guid, creature_id),
    do: appearance_effect(zone, guid, :summon_vanity_pet, creature_id)

  @doc "The place the player saved with the Translocate Beacon: after a teleport, or when the return was refused."
  @spec translocate_place(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          Translocate.place(),
          pid()
        ) :: :ok
  def translocate_place({zone_id, instance_id}, guid, place, connection \\ self()) do
    GenServer.cast(
      via_tuple(zone_id, instance_id),
      {:translocate_place, guid, place, connection}
    )
  end

  @doc "ClientSummonVanityPet: summon the pet of this Spell4Base, or dismiss it if it is already out."
  @spec vanity_pet_request(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer()
        ) :: :ok
  def vanity_pet_request({zone_id, instance_id}, guid, spell4_base_id) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:vanity_pet_request, guid, spell4_base_id})
  end

  @doc "An order to the player's class pets: `{:button, slot, index}`, `{:stance, pet, stance}` (Zone.Pets)."
  @spec pet_order({non_neg_integer(), instance_id()}, non_neg_integer(), tuple()) :: :ok
  def pet_order({zone_id, instance_id}, guid, order) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:pet_order, guid, order})
  end

  @doc """
  ClientGameCommand on a bar the server shows: button `index` of the bar in ShortcutSet slot
  `set` (the bot bar, `Zone.Pets`; an ActionBarSet aura's, `Zone.PlayerAuras`). Casts the
  button's spell at `position` on `target` and returns `:cast`, or `:none` when no bar of the
  server's is in that slot or the button holds no spell.
  """
  @spec bar_button({non_neg_integer(), instance_id()}, non_neg_integer(), map()) :: :cast | :none
  def bar_button({zone_id, instance_id}, guid, button) do
    GenServer.call(via_tuple(zone_id, instance_id), {:bar_button, guid, button}, @call_timeout)
  end

  @doc "Dismiss the player's vanity pet."
  @spec dismiss_vanity_pet({non_neg_integer(), instance_id()}, non_neg_integer()) :: :ok
  def dismiss_vanity_pet({zone_id, instance_id}, guid) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:dismiss_vanity_pet, guid})
  end

  @doc """
  A player saved the flair of a mount (`pet`, `BezgelorDb.PetCustomisations`): if it is riding that
  mount, everyone who sees it sees the flair now.
  """
  @spec mount_flair({non_neg_integer(), instance_id()}, non_neg_integer(), map()) :: :ok
  def mount_flair({zone_id, instance_id}, guid, pet) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:mount_flair, guid, pet})
  end

  @doc """
  A player's look changed without its equipment changing (a costume was saved,
  worn or taken off): show its visuals to everyone (`BezgelorWorld.EquipmentRefresh`).
  """
  @spec refresh_visuals({non_neg_integer(), instance_id()}, non_neg_integer()) :: :ok
  def refresh_visuals({zone_id, instance_id}, guid) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:refresh_visuals, guid})
  end

  @doc """
  A player chose where its guild's holomark is shown: the holomark bits of its character flags
  (`BezgelorProtocol.Holomark.flags/1`).
  """
  @spec set_holomark({non_neg_integer(), instance_id()}, non_neg_integer(), non_neg_integer()) ::
          :ok
  def set_holomark({zone_id, instance_id}, guid, flags) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:set_holomark, guid, flags})
  end

  @doc """
  A player saved a new look at a stylist (`BezgelorWorld.Appearance.Stylist`): `character`
  is the stored character with its new race, sex and appearance.
  """
  @spec appearance_changed({non_neg_integer(), instance_id()}, non_neg_integer(), map()) :: :ok
  def appearance_changed({zone_id, instance_id}, guid, character) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:appearance_changed, guid, character})
  end

  @doc "A player selected a target (ClientEntitySelect); 0 clears it."
  @spec set_target({non_neg_integer(), instance_id()}, non_neg_integer(), non_neg_integer()) ::
          :ok
  def set_target({zone_id, instance_id}, guid, target_guid) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:set_target, guid, target_guid})
  end

  @doc """
  A player let go of an ability's key (a cast packet with ButtonPressed false):
  a charging ChargeRelease spell fires (`Spell.Caster.release/5`).
  """
  @spec release_spell({non_neg_integer(), instance_id()}, non_neg_integer(), non_neg_integer()) ::
          :ok
  def release_spell({zone_id, instance_id}, guid, spell4_base_id) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:release_spell, guid, spell4_base_id})
  end

  @doc """
  The player turned off a casting option the held keys need (ClientOptions type 0: flag
  0x8, spell.useButtonDownForAbilities, whose setter 0x1403f7580 clears the client's held
  keys without releases; or 0x2, spell.holdToContinueCasting, without which no release is
  sent), so every held key of the player is let go here.
  """
  @spec end_held_casts({non_neg_integer(), instance_id()}, non_neg_integer()) :: :ok
  def end_held_casts({zone_id, instance_id}, guid) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:end_held_casts, guid})
  end

  @doc "Change a player's class resource by `delta` (GM `/c character resource`)."
  @spec change_vital(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer(),
          number()
        ) ::
          :ok
  def change_vital({zone_id, instance_id}, guid, vital, delta) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:change_vital, guid, vital, delta})
  end

  @doc """
  Scale player `guid` to `level` (`BezgelorWorld.LevelScaling`): its properties,
  equipment and combat use that level until it leaves the zone. 0, or a level at
  or above its own, ends the scaling.
  """
  @spec set_effective_level(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer()
        ) :: :ok
  def set_effective_level({zone_id, instance_id}, guid, level) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:set_effective_level, guid, level})
  end

  @doc """
  Mentoring (BezgelorWorld.Group.Core.mentor/4): player `guid` plays at its mentee's
  `level`, or stops (nil). In a rallied run it plays at the lower of the two, and when
  the mentoring ends it goes back to the run's level.
  """
  @spec set_mentor_level(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          pos_integer() | nil
        ) ::
          :ok
  def set_mentor_level({zone_id, instance_id}, guid, level) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:set_mentor_level, guid, level})
  end

  @doc "A player cancelled one of its casts (ClientSpellStopCast)."
  @spec stop_cast({non_neg_integer(), instance_id()}, non_neg_integer(), non_neg_integer()) :: :ok
  def stop_cast({zone_id, instance_id}, guid, cast_id) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:stop_cast, guid, cast_id})
  end

  @doc """
  Sprint and dash (`BezgelorWorld.Zone.Mobility`): `{:dash, direction}`,
  `{:sprint, pressed?}` or `{:move_speed, mode}`.
  """
  @spec mobility({non_neg_integer(), instance_id()}, non_neg_integer(), term()) :: :ok
  def mobility({zone_id, instance_id}, guid, request) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:mobility, guid, request})
  end

  @doc "The player cancelled one of its buffs (ClientCancelEffect). Non-blocking."
  @spec cancel_effect({non_neg_integer(), instance_id()}, non_neg_integer(), non_neg_integer()) ::
          :ok
  def cancel_effect({zone_id, instance_id}, guid, cast_id) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:cancel_effect, guid, cast_id})
  end

  @doc "Record the stunned player's tapped and held directions."
  def stun_keys({zone_id, instance_id}, guid, pressed, held) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:stun_keys, guid, pressed, held})
  end

  @doc """
  A player's spell state for the portal: `%{auras, vitals, cooldowns,
  interrupt_armor, absorb, pets}` (auras as plain maps), or nil.
  """
  @spec spell_state({non_neg_integer(), instance_id()}, non_neg_integer()) :: map() | nil
  def spell_state({zone_id, instance_id}, guid) do
    GenServer.call(via_tuple(zone_id, instance_id), {:spell_state, guid})
  catch
    :exit, _ -> nil
  end

  @doc "Remove every aura of a player (GM / portal). Returns how many went."
  @spec clear_auras({non_neg_integer(), instance_id()}, non_neg_integer()) ::
          {:ok, non_neg_integer()} | :error
  def clear_auras({zone_id, instance_id}, guid) do
    GenServer.call(via_tuple(zone_id, instance_id), {:clear_auras, guid})
  catch
    :exit, _ -> :error
  end

  @doc "A player moved (from its decoded ClientEntityCommand). Non-blocking."
  @spec player_moved(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          Entity.position(),
          Entity.rotation() | nil
        ) ::
          :ok
  def player_moved({zone_id, instance_id}, guid, position, rotation) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:player_moved, guid, position, rotation})
  end

  @doc """
  The server set player `guid` down on the ground (a taxi's landing): the move is not a step in
  the air, so a logout straight after stores the place. Non-blocking.
  """
  @spec player_grounded({non_neg_integer(), instance_id()}, non_neg_integer()) :: :ok
  def player_grounded({zone_id, instance_id}, guid) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:player_grounded, guid})
  end

  @doc """
  A player's client says it stands on the unit `unit_id` (SetPlatform; 0: on none), the way it
  does on a lift (`BezgelorWorld.Zone.Lifts`). Non-blocking.
  """
  @spec player_platform({non_neg_integer(), instance_id()}, non_neg_integer(), non_neg_integer()) ::
          :ok
  def player_platform({zone_id, instance_id}, guid, unit_id) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:player_platform, guid, unit_id})
  end

  @doc """
  A position relative to the Platform unit `unit_id` (a lift, one on its path, one that stands still) as the
  zone's: `{:ok, position}`, or `:error` when it is none of this zone (a mount or a vehicle: the caller leaves its position alone).
  """
  @spec platform_to_world(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          Entity.position()
        ) :: {:ok, Entity.position()} | :error
  def platform_to_world({zone_id, instance_id}, unit_id, relative) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:platform_to_world, unit_id, relative},
      @call_timeout
    )
  catch
    :exit, _ -> :error
  end

  @doc """
  Where the place `point` of the zone's parked platform of Creature2 `creature_id` (its deck, as it was parked) is
  now: `{:ok, position, turned}` (how much more the platform has turned, radians), or `:error` when the zone does not
  run or has no such platform (`Zone.Platforms.carried/3`; an instance start on a flying ship).
  """
  @spec carried_point({non_neg_integer(), instance_id()}, non_neg_integer(), Entity.position()) ::
          {:ok, Entity.position(), float()} | :error
  def carried_point({zone_id, instance_id}, creature_id, point) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:carried_point, creature_id, point},
      @call_timeout
    )
  catch
    :exit, _ -> :error
  end

  @doc """
  A player turned without moving (`BezgelorProtocol.Handler.EntityCommandHandler`): a
  ClientEntityCommand whose facing came without a SetPosition. `facing` is
  `{:rotation, rotation}` (SetRotation), `{:face_unit, unit_guid}` (SetRotationFaceUnit:
  the client keeps facing that unit and sends no SetRotation while it does,
  WildStar64.exe 0x14046bb00 and 0x1403a25c0) or `{:face_position, position}`
  (SetRotationFacePosition). The position stays; nothing that watches movement runs.
  Non-blocking.
  """
  @spec player_turned(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          {:rotation, Entity.rotation()}
          | {:face_unit, non_neg_integer()}
          | {:face_position, Entity.position()}
        ) :: :ok
  def player_turned({zone_id, instance_id}, guid, facing) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:player_turned, guid, facing})
  end

  @doc """
  The client put player `guid` in movement mode `mode` (SetMode: 0 Walk, 1 Swim, 2 Slide, 3 Free;
  SetModeDefault is 0). Swimming starts the breath meter (`Zone.Breath`).
  """
  @spec player_mode(
          pid() | {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer()
        ) :: :ok
  def player_mode({zone_id, instance_id}, guid, mode) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:player_mode, guid, mode})
  end

  def player_mode(instance, guid, mode) when is_pid(instance) do
    GenServer.cast(instance, {:player_mode, guid, mode})
  end

  @doc """
  The last StateFlags the client sent for player `guid` (`ClientEntityCommand.state/1`, SetState:
  0x02 is Move in NexusForever's StateFlags). Kept in the player's info as `:move_state`, judged
  against movement on a unit use in water (`Zone.Carried`); it goes when the player leaves the
  zone, and a new zone starts without it. The flags also say whether the player is in a jump
  (0x40 jumping, 0x100 on the ground: `Zone.Jump`). Non-blocking.
  """
  @spec player_state(pid() | {non_neg_integer(), instance_id()}, non_neg_integer(), integer()) ::
          :ok
  def player_state({zone_id, instance_id}, guid, flags) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:player_state, guid, flags})
  end

  def player_state(instance, guid, flags) when is_pid(instance) do
    GenServer.cast(instance, {:player_state, guid, flags})
  end

  @doc """
  The player was carried within this zone by a teleport (`BezgelorProtocol.Teleport`,
  no world change): a move that arrives the way a world entry would (it starts
  disarmed in an Eldan Teleporter pad it lands on).
  """
  @spec player_relocated(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          Entity.position(),
          Entity.rotation() | nil
        ) :: :ok
  def player_relocated({zone_id, instance_id}, guid, position, rotation) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:player_relocated, guid, position, rotation})
  end

  @doc """
  The player asked `/c stuck` (`BezgelorWorld.Zone.CommandHooks`): `{:ok, %{wait_ms: ms}}` when the
  wait began, `{:error, reason}` when the rules refuse it. `req`: `bind` (the bind point's arrival).
  """
  @spec stuck_start({non_neg_integer(), instance_id()}, non_neg_integer(), map()) ::
          {:ok, map()} | {:error, term()}
  def stuck_start({zone_id, instance_id}, guid, req) do
    GenServer.call(via_tuple(zone_id, instance_id), {:stuck_start, guid, req}, @call_timeout)
  catch
    :exit, _ -> {:error, :not_in_world}
  end

  @doc "End a `/c stuck` wait: `:cancelled`, or `:none` when none was running."
  @spec stuck_cancel({non_neg_integer(), instance_id()}, non_neg_integer()) :: :cancelled | :none
  def stuck_cancel({zone_id, instance_id}, guid) do
    GenServer.call(via_tuple(zone_id, instance_id), {:stuck_cancel, guid}, @call_timeout)
  catch
    :exit, _ -> :none
  end

  @doc "A character's `{x, y, z}` in this zone instance (`/c where`), or nil."
  def player_position({zone_id, instance_id}, guid) do
    GenServer.call(via_tuple(zone_id, instance_id), {:player_position, guid}, @call_timeout)
  catch
    :exit, _ -> nil
  end

  @doc """
  What `/c why`, `/c progress` and `/c remember` need about a player (`BezgelorWorld.Zone.CommandHooks.snapshot/3`).
  `target_guid`: the target as the connection knows it; `count`: creature ids to count in the
  instance (the snapshot's `counts`, for `/c why quest`).
  """
  @spec command_snapshot(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer() | nil,
          [non_neg_integer()]
        ) ::
          {:ok, map()} | {:error, :not_in_world}
  def command_snapshot({zone_id, instance_id}, guid, target_guid \\ nil, count \\ []) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:command_snapshot, guid, target_guid, count},
      @call_timeout
    )
  catch
    :exit, _ -> {:error, :not_in_world}
  end

  @doc """
  Is a creature of Creature2 `creature_id` (live or a corpse) within `range` metres of `position` in
  this zone instance? Prerequisite 31 as a command snapshot's unit asks it (`:creature_near?`), from
  the process that holds the snapshot. False when the zone is gone.
  """
  @spec creature_near?(
          {non_neg_integer(), non_neg_integer()},
          integer(),
          {float(), float(), float()},
          number()
        ) ::
          boolean()
  def creature_near?({zone_id, instance_id}, creature_id, position, range) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:creature_near?, creature_id, position, range},
      @call_timeout
    )
  catch
    :exit, _ -> false
  end

  @doc "Where the units of creature `creature_id` are now (`Zone.Creatures.units_of/2`); [] when the zone is gone."
  @spec units_of({non_neg_integer(), instance_id()}, non_neg_integer()) ::
          [{{float(), float(), float()}, float()}]
  def units_of({zone_id, instance_id}, creature_id) do
    GenServer.call(via_tuple(zone_id, instance_id), {:units_of, creature_id}, @call_timeout)
  catch
    :exit, _ -> []
  end

  # Quests (NexusForever QuestManager, see BezgelorWorld.Zone.PlayerQuests).
  # Non-blocking; results go to the player as quest packets.

  @doc "ClientQuestAccept: accept `quest_id` (`location` 300 = not from an item, else the item at `location` / `bag_index`)."
  def quest_accept({zone_id, instance_id}, guid, quest_id, location \\ 300, bag_index \\ 0),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:quest_accept, guid, quest_id, location, bag_index}
      )

  @doc "ClientQuestShare: offer `quest_id` to the player's group (BezgelorWorld.Group.QuestShare)."
  def quest_share({zone_id, instance_id}, guid, quest_id),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:quest_share, guid, quest_id})

  @doc "ClientQuestShareResult: accept or decline a shared quest."
  def quest_share_result({zone_id, instance_id}, guid, quest_id, accept),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:quest_share_result, guid, quest_id, accept}
      )

  @doc """
  ClientCastObjectiveAbility: cast a quest ability (`request` has `:spell4_id`,
  `:target_id`, `:client_cast_id`); refused unless the quest log calls for it
  (`BezgelorWorld.Quest.Abilities`).
  """
  def cast_objective_ability({zone_id, instance_id}, guid, request),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:cast_objective_ability, guid, request})

  @doc "ClientQuestAbandon."
  def quest_abandon({zone_id, instance_id}, guid, quest_id),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:quest_abandon, guid, quest_id})

  @doc "ClientQuestRetry."
  def quest_retry({zone_id, instance_id}, guid, quest_id),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:quest_retry, guid, quest_id})

  @doc """
  The tester command `/c quest` (`BezgelorWorld.Zone.QuestCommands`): `request` is `{:add | :prep | :complete |
  :finish | :reset, quest_id}` or `:list`. The reply is data for `BezgelorWorld.QuestShortcuts` to word.
  """
  @spec quest_command({non_neg_integer(), instance_id()}, non_neg_integer(), term()) ::
          {:ok, tuple()} | {:error, :not_in_world}
  def quest_command({zone_id, instance_id}, guid, request) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:quest_command, guid, request},
      @call_timeout
    )
  catch
    :exit, _ -> {:error, :not_in_world}
  end

  @doc "ClientQuestComplete: turn in `quest_id` with Quest2Reward `reward` (0 = none)."
  def quest_complete({zone_id, instance_id}, guid, quest_id, reward, communicator),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:quest_complete, guid, quest_id, reward, communicator}
      )

  @doc """
  Pay `actions` (`PlayerQuests.reward/2` format: `{:xp, n, reason}`, `{:currency,
  type, n}`, `{:item, id, n}`) to character `character_id` if it is in this
  zone instance (the group finder's completion reward).
  """
  def grant_reward({zone_id, instance_id}, character_id, actions),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:grant_reward, BezgelorCore.EntityId.player(character_id), actions}
      )

  @doc """
  Pay character `character_id` the reward rotation's bonus for finishing RewardRotationContent `content` at `level`,
  once per rotation (`BezgelorWorld.Rewards.Rotations`), if it is in this zone instance.
  """
  def grant_rotation({zone_id, instance_id}, character_id, content, level),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:grant_rotation, character_id, content, level}
      )

  @doc "ClientQuestSetTracked."
  def quest_track({zone_id, instance_id}, guid, quest_id, tracked),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:quest_track, guid, quest_id, tracked})

  @doc "ClientQuestSetIgnore."
  def quest_ignore({zone_id, instance_id}, guid, quest_id, ignored),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:quest_ignore, guid, quest_id, ignored})

  @doc """
  Progress a player's objectives of QuestObjectiveType `type` with `data`
  directly, like NexusForever's `quest objective` GM command (for objective
  types the server can't detect yet, e.g. SucceedCSI).
  """
  def quest_objective({zone_id, instance_id}, guid, type, data, progress \\ 1),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:quest_objective, guid, type, data, progress}
      )

  @doc "Refresh harvesting abilities after a tradeskill is learned or dropped."
  def tradeskills_changed({zone_id, instance_id}, guid),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:tradeskills_changed, guid})

  @doc """
  ClientZoneChange: the player entered WorldZone `zone_id` (EnterZone
  objectives, server-started communicator calls).
  """
  def zone_entered({zone_id, instance_id}, guid, world_zone_id),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:quest_event, guid, {:zone_entered, world_zone_id}}
      )

  @doc "ClientCommunicatorAction: a call offered (`engaged`) or withdrew `quest_id`."
  def communicator_action({zone_id, instance_id}, guid, quest_id, engaged),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:quest_event, guid, {:communicator, quest_id, engaged}}
      )

  @doc """
  Items in the player's bags changed outside the zone (vendor, item commands,
  inventory handlers): CollectItem objectives recount `item_ids`, objectives that ask to equip
  an item look at the equipment (`PlayerQuests.equipment_changed/1`), and a supplied quest item an
  Accepted quest is missing is given if it now fits (`PlayerQuests.items_changed/2`).
  """
  def items_changed({zone_id, instance_id}, guid, item_ids),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:quest_event, guid, {:items_changed, item_ids}}
      )

  @doc """
  The player bought Item2 `item_id` from the vendor unit `unit_id` (ClientVendorPurchase): the
  VirtualCollect objectives that ask for it from that vendor.
  """
  def vendor_purchase({zone_id, instance_id}, guid, unit_id, item_id),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:quest_event, guid, {:vendor_purchase, unit_id, item_id}}
      )

  @doc """
  The player took Item2 `item_id` from the account inventory into the character (ClientAccountItemTake): the
  In-Game Store objectives that ask for it (`PlayerQuests.redeemed/2`).
  """
  def account_item_taken({zone_id, instance_id}, guid, item_id),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:quest_event, guid, {:account_item_taken, item_id}}
      )

  @doc "ClientEntityInteract: quest objectives for interacting with unit `unit_id`."
  def entity_interact({zone_id, instance_id}, guid, unit_id),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:entity_interact, guid, unit_id})

  @doc """
  ClientEmote: the player `guid` played emote `emote_id` (an Emotes id), at unit `unit_id` when it
  names one (0: none). Quest objectives that name the emote and the unit it was played at (or, with
  no unit, the nearest one in reach that would count it) are advanced: `Quest.ObjectiveRules.emote_matches?/4`.
  """
  @spec entity_emote(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer()
        ) :: :ok
  def entity_emote({zone_id, instance_id}, guid, unit_id, emote_id),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:entity_emote, guid, unit_id, emote_id})

  @doc "Make the player's target creature attack with `spell4_id` (GM command; 0 restores it)."
  @spec set_creature_attack(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer()
        ) ::
          :ok
  def set_creature_attack({zone_id, instance_id}, guid, spell4_id),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:set_creature_attack, guid, spell4_id})

  @doc "Grant a player experience (GM command; ExpReason `reason`)."
  @spec grant_xp(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          pos_integer(),
          non_neg_integer()
        ) ::
          :ok
  def grant_xp({zone_id, instance_id}, guid, amount, reason),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:grant_xp, guid, amount, reason, :add})

  @doc "Grant a player whatever experience brings its total to `total` (GM command)."
  @spec grant_xp_to(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer()
        ) ::
          :ok
  def grant_xp_to({zone_id, instance_id}, guid, total, reason),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:grant_xp, guid, total, reason, :to})

  @doc "Send a packet struct to every player in the zone except `exclude_guid`."
  @spec broadcast_packet({non_neg_integer(), instance_id()}, struct(), non_neg_integer() | nil) ::
          :ok
  def broadcast_packet({zone_id, instance_id}, packet, exclude_guid \\ nil),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:broadcast_packet, packet, exclude_guid})

  @doc """
  A player's active title changed (`BezgelorWorld.Progress`): the zone keeps it
  for players who enter later and tells everyone here (ServerTitleSet).
  """
  @spec title_changed({non_neg_integer(), instance_id()}, non_neg_integer(), non_neg_integer()) ::
          :ok
  def title_changed({zone_id, instance_id}, guid, title_id),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:title_changed, guid, title_id})

  @doc """
  The player's zone map `map_zone_id` is fully revealed (`BezgelorWorld.Progress`, when it
  becomes so and at each zone entry after): the path missions that are that map complete
  (`BezgelorWorld.Zone.PathHooks.map_completed/4`).
  """
  @spec map_completed({non_neg_integer(), instance_id()}, non_neg_integer(), non_neg_integer()) ::
          :ok
  def map_completed({zone_id, instance_id}, guid, map_zone_id),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:map_completed, guid, map_zone_id})

  @doc "The player's datacube collection changed. Refresh the models visible to them."
  def datacubes_changed({zone_id, instance_id}, guid),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:datacubes_changed, guid})

  @doc """
  The player's standing with `faction` is `amount` (a reputation change or the
  answer to a `{:reputation_sync, faction}`): reputation objectives of its
  quests follow it (`BezgelorWorld.Zone.PlayerQuests.reputation_standing/3`).
  """
  def reputation_standing({zone_id, instance_id}, guid, faction, amount),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:reputation_standing, guid, faction, amount}
      )

  @doc """
  A player said something on a local channel (Say, Yell, Emote: players within
  155 units, NexusForever GlobalChatManager) or the Zone channel (everyone in
  the zone). The speaker isn't sent its own line (it gets ServerChatAccept).
  """
  @spec chat(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer(),
          String.t(),
          String.t()
        ) ::
          :ok
  def chat({zone_id, instance_id}, guid, channel, name, text),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:chat, guid, channel, name, text})

  @doc "As `chat/5`, with the whole ServerChat line (sender identity, formats, chat id)."
  @spec chat({non_neg_integer(), instance_id()}, non_neg_integer(), non_neg_integer(), struct()) ::
          :ok
  def chat(
        {zone_id, instance_id},
        guid,
        channel,
        %BezgelorProtocol.Packets.World.Chat.ServerChat{} = line
      ),
      do: GenServer.cast(via_tuple(zone_id, instance_id), {:chat, guid, channel, line})

  @doc """
  A Limited Action Set message from a player's client (`BezgelorWorld.Zone.SpecHooks.request/3`):
  `{:changes, packet}`, `{:set_spec, index}`, `{:set_stance, index}`,
  `{:respec, packet}`, `{:commit_amps, packet}` or `{:shortcut, packet}`.
  """
  @spec spec_request({non_neg_integer(), instance_id()}, non_neg_integer(), term()) :: :ok
  def spec_request({zone_id, instance_id}, guid, request),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:spec_request, guid, request})

  @doc "A spell effect gave a player action set progress (`SpecHooks.grant/3`)."
  @spec spec_grant({non_neg_integer(), instance_id()}, non_neg_integer(), term()) :: :ok
  def spec_grant({zone_id, instance_id}, guid, grant),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:spec_grant, guid, grant})

  @doc "An administrator's change to a player's action sets (`SpecHooks.admin/4`)."
  @spec spec_admin(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          term(),
          pos_integer() | nil
        ) ::
          :ok | {:error, term()}
  def spec_admin({zone_id, instance_id}, guid, action, stored_level \\ nil) do
    # The queue timeout and the zone compete to claim the pending request (0).
    # Once the zone has started (1), wait for the result so a committed edit is audited.
    claim = :atomics.new(1, [])

    request =
      :gen_server.send_request(
        via_tuple(zone_id, instance_id),
        {:spec_admin, guid, action, stored_level, claim}
      )

    case :gen_server.wait_response(request, @call_timeout) do
      :timeout ->
        case :atomics.compare_exchange(claim, 1, 0, 2) do
          :ok ->
            # Cancelled before the zone started. Discard any eventual reply.
            :gen_server.receive_response(request, 0)
            {:error, :zone_unavailable}

          1 ->
            spec_admin_reply(:gen_server.receive_response(request, :infinity))
        end

      response ->
        spec_admin_reply(response)
    end
  end

  defp spec_admin_reply({:reply, reply}), do: reply
  defp spec_admin_reply({:error, _}), do: {:error, :zone_unavailable}

  @doc """
  A player activated (used) a unit: ClientActivateUnitCast (`:cast`, credits
  quest and path objectives and lore) or ClientActivateUnit (`:plain`: lore, the
  objectives of units without an activate spell, and path missions such as holdouts).

  A `:cast` activation starts the unit's activate spell as the player's cast and counts
  when that spell succeeds on the unit (`unit_activated/3`, from the spell's Activate
  effect), not when the packet arrives. `client_cast_id` is the packet's
  ClientSpellCastUniqueId, so a refusal reaches the client's own spell object.
  """
  @spec activate_unit(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer(),
          :cast | :plain,
          non_neg_integer()
        ) ::
          :ok
  def activate_unit({zone_id, instance_id}, guid, unit_id, mode \\ :cast, client_cast_id \\ 0),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:activate_unit, guid, unit_id, mode, client_cast_id}
      )

  @doc """
  The player used unit `unit_id` by a message of its own rather than an activation: a bind to a
  Transmat Terminal (ClientCastBindPointSpell, `BezgelorWorld.Handler.BindHandler`). The quest
  objectives that count the unit's activation count it, once per unit, as for an activation
  (`PlayerQuests.activated/4`); nothing else an activation does (lore, paths, scripts, hiding a
  spent unit) happens.
  """
  @spec credit_activation(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer()
        ) ::
          :ok
  def credit_activation({zone_id, instance_id}, guid, unit_id),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:credit_activation, guid, unit_id})

  @doc """
  The player bound their recall point to bind point `bind_point_id` at the terminal `unit_id`
  (ClientCastBindPointSpell, `BezgelorWorld.Handler.BindHandler`): the bind is credited as the
  terminal's activation (`credit_activation/3`), and the zone's copy of the character takes the
  new bind point, so a step that asks for this terminal and is still waiting on the steps before
  it counts once they are done (`PlayerQuests.bound/2`).
  """
  @spec bound(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer()
        ) :: :ok
  def bound({zone_id, instance_id}, guid, unit_id, bind_point_id),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:bound, guid, unit_id, bind_point_id})

  @doc """
  ClientSpellClientSideInteraction: the player answered the client-side
  interaction of cast `cast_id` (the CSIResponse: 3 started, then 1 success,
  0 failure or 2 cancelled before the start; `ClientSideInteractions.answer/1`).
  """
  @spec client_side_interaction(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer()
        ) :: :ok
  def client_side_interaction({zone_id, instance_id}, guid, cast_id, response),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:client_side_interaction, guid, cast_id, response}
      )

  @doc """
  A path request for a player (`BezgelorWorld.Zone.PlayerPaths`):
  `{:change, path, use_tokens}`, `{:unlock, path}`, `{:zone, world_zone_id}`,
  and the GM commands `{:add_xp, amount}`, `{:complete_mission, id}`,
  `{:force_change, path}`, `{:force_unlock, path}`, `{:describe, reply_to}`.
  """
  @spec path({non_neg_integer(), instance_id()}, non_neg_integer(), tuple()) :: :ok
  def path({zone_id, instance_id}, guid, request),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:path, guid, request})

  @doc "A path mission request (`BezgelorWorld.Zone.PathHooks.client/4`): client messages and GM commands."
  @spec path_mission({non_neg_integer(), instance_id()}, non_neg_integer(), term()) :: :ok
  def path_mission({zone_id, instance_id}, guid, request),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:path_mission, guid, request})

  @doc "Zone-wide path state for the portal (`PathHooks.summary/1`)."
  def path_summary({zone_id, instance_id}),
    do: GenServer.call(via_tuple(zone_id, instance_id), :path_summary)

  @doc "Admin path request for an online character in this zone (`:state`, `{:complete_mission, id}`, `{:reset_mission, id}`)."
  def path_admin({zone_id, instance_id}, character_id, request),
    do: GenServer.call(via_tuple(zone_id, instance_id), {:path_admin, character_id, request})

  @doc """
  Get an entity by GUID.
  """
  @spec get_entity(pid() | {non_neg_integer(), instance_id()}, non_neg_integer()) ::
          {:ok, Entity.t()} | :error
  def get_entity(instance, guid) when is_pid(instance) do
    GenServer.call(instance, {:get_entity, guid}, @call_timeout)
  end

  def get_entity({zone_id, instance_id}, guid) do
    GenServer.call(via_tuple(zone_id, instance_id), {:get_entity, guid}, @call_timeout)
  end

  @doc """
  Get the creature_id (template ID) for an entity by GUID.

  Returns {:ok, creature_id} if the entity exists and is a creature,
  or :error if not found or not a creature.
  """
  @spec get_entity_creature_id(pid() | {non_neg_integer(), instance_id()}, non_neg_integer()) ::
          {:ok, non_neg_integer()} | :error
  def get_entity_creature_id(instance, guid) when is_pid(instance) do
    GenServer.call(instance, {:get_entity_creature_id, guid}, @call_timeout)
  end

  def get_entity_creature_id({zone_id, instance_id}, guid) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:get_entity_creature_id, guid},
      @call_timeout
    )
  end

  @doc """
  Update an entity's state.
  """
  @spec update_entity(
          pid() | {non_neg_integer(), instance_id()},
          non_neg_integer(),
          (Entity.t() -> Entity.t())
        ) ::
          :ok | :error
  def update_entity(instance, guid, update_fn) when is_pid(instance) do
    GenServer.call(instance, {:update_entity, guid, update_fn}, @call_timeout)
  end

  def update_entity({zone_id, instance_id}, guid, update_fn) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:update_entity, guid, update_fn},
      @call_timeout
    )
  end

  @doc """
  Update an entity's position efficiently.

  This is more efficient than update_entity when only the position changes,
  as it avoids the overhead of a full entity update.
  """
  @spec update_entity_position(
          pid() | {non_neg_integer(), instance_id()},
          non_neg_integer(),
          Entity.position()
        ) ::
          :ok | :error
  def update_entity_position(instance, guid, position) when is_pid(instance) do
    GenServer.call(instance, {:update_entity_position, guid, position}, @call_timeout)
  end

  def update_entity_position({zone_id, instance_id}, guid, position) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:update_entity_position, guid, position},
      @call_timeout
    )
  end

  @doc """
  Find entities within range of a position.
  """
  @spec entities_in_range(pid() | {non_neg_integer(), instance_id()}, Entity.position(), float()) ::
          [Entity.t()]
  def entities_in_range(instance, position, radius) when is_pid(instance) do
    GenServer.call(instance, {:entities_in_range, position, radius}, @call_timeout)
  end

  def entities_in_range({zone_id, instance_id}, position, radius) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:entities_in_range, position, radius},
      @call_timeout
    )
  end

  @doc """
  Get all players in the zone.
  """
  @spec list_players(pid() | {non_neg_integer(), instance_id()}) :: [Entity.t()]
  def list_players(instance) when is_pid(instance) do
    GenServer.call(instance, :list_players, @call_timeout)
  end

  def list_players({zone_id, instance_id}) do
    GenServer.call(via_tuple(zone_id, instance_id), :list_players, @call_timeout)
  end

  @doc """
  Get player count in the zone.
  """
  @spec player_count(pid() | {non_neg_integer(), instance_id()}) :: non_neg_integer()
  def player_count(instance) when is_pid(instance) do
    GenServer.call(instance, :player_count, @call_timeout)
  end

  def player_count({zone_id, instance_id}) do
    GenServer.call(via_tuple(zone_id, instance_id), :player_count, @call_timeout)
  end

  @doc """
  Broadcast a message to all player entities in the zone.
  """
  @spec broadcast(pid() | {non_neg_integer(), instance_id()}, term()) :: :ok
  def broadcast(instance, message) when is_pid(instance) do
    GenServer.cast(instance, {:broadcast, message})
  end

  def broadcast({zone_id, instance_id}, message) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:broadcast, message})
  end

  @doc """
  Relay a packet about player `guid` (its movement) to the players who have it, not to the player itself. With no
  view range (`Zone.PlayerViews`) that is everyone else in the zone, as `broadcast/2` with the player excluded.

  An entity command goes out only for a unit `guid` moves now (`moves_unit?/3`): one from a player who has left the
  zone, or for a mount that is gone, is dropped. The client reports an error for a command for a unit it does not have.
  """
  @spec relay_from_player({non_neg_integer(), instance_id()}, non_neg_integer(), atom(), binary()) ::
          :ok
  def relay_from_player({zone_id, instance_id}, guid, opcode, data),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:relay_from_player, guid, opcode, data})

  @doc """
  An entity command of `guid`'s taxi flight: as `relay_from_player/4`, and to the player itself too. The taxi is created
  for the players who have its passenger, so its commands go to the same ones.
  """
  @spec relay_flight({non_neg_integer(), instance_id()}, non_neg_integer(), binary()) :: :ok
  def relay_flight({zone_id, instance_id}, guid, data),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:relay_flight, guid, data})

  @doc """
  Bring which player has which up to date now (the zone does it once a second, and when a player enters or
  leaves): players that came within the view range are created for each other, those that went beyond the forget
  range destroyed. Nothing with no view range.
  """
  @spec sync_player_views({non_neg_integer(), instance_id()}) :: :ok
  def sync_player_views({zone_id, instance_id}),
    do: GenServer.call(via_tuple(zone_id, instance_id), :sync_player_views, @call_timeout)

  @doc "A live event went on or off (`BezgelorWorld.LiveEvents`): put up or take down its units."
  @spec live_events_changed(pid()) :: :ok
  def live_events_changed(instance), do: GenServer.cast(instance, :live_events_changed)

  @doc "The day's quest number and the repeat periods that began with it (`BezgelorWorld.Quest.DayReset`)."
  @spec quest_day(pid(), non_neg_integer(), 0..15) :: :ok
  def quest_day(instance, seed, flags), do: GenServer.cast(instance, {:quest_day, seed, flags})

  @doc """
  A public event or challenge message from a player (`{:vote, msg}`,
  `{:scoreboard, msg}`, `{:challenge, msg}`; `BezgelorWorld.Zone.ActivityHooks`).
  """
  def activity({zone_id, instance_id}, guid, request),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:activity, guid, request})

  @doc """
  Public events and challenges for the portal, GM commands and tests
  (`BezgelorWorld.Zone.ActivityHooks.call/3`).
  """
  def activity(instance, request) when is_pid(instance),
    do: GenServer.call(instance, {:activity, request}, @call_timeout)

  def activity({zone_id, instance_id}, request),
    do: GenServer.call(via_tuple(zone_id, instance_id), {:activity, request}, @call_timeout)

  @doc "A duel message from a player (`BezgelorWorld.Zone.DuelHooks.request/3`)."
  def duel({zone_id, instance_id}, guid, request),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:duel, guid, request})

  @doc """
  The instance's scripts, for the portal and tests (`BezgelorWorld.Zone.ScriptHooks.call/3`):
  `:list`, `:errors`, `:log`, `:public_events`, `{:state, key_id}`, `{:trigger, key_id, hook, args}`.
  """
  def scripts(instance, request) when is_pid(instance),
    do: GenServer.call(instance, {:scripts, request}, @call_timeout)

  def scripts({zone_id, instance_id}, request),
    do: GenServer.call(via_tuple(zone_id, instance_id), {:scripts, request}, @call_timeout)

  @doc """
  ClientReplayLevelRequest: the player asks for the level-up effect of `level` again. Only a level
  from 2 up to the player's own plays.
  """
  @spec replay_level_up({non_neg_integer(), instance_id()}, non_neg_integer(), non_neg_integer()) ::
          :ok
  def replay_level_up({zone_id, instance_id}, guid, level),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:replay_level_up, guid, level})

  @doc "ClientCinematicState from a player's client (the cinematic queue, `Zone.ScriptHooks`)."
  def cinematic_state({zone_id, instance_id}, guid, client_state),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:cinematic_state, guid, client_state})

  @doc "How the given players are doing, for a trade between them (`BezgelorWorld.Zone.TradeHooks`)."
  def trade_probe({zone_id, instance_id}, guids),
    do: GenServer.call(via_tuple(zone_id, instance_id), {:trade_probe, guids}, @call_timeout)

  @doc """
  Player `guid` for player `by`, who inspects them: the character's id, and the properties (`{id, base, value}`) their
  own client has, less those that move the unit. The other clients in range know only a player's two maxima
  (`send_shown_maxima/3`). One the player does not have is told with its default: the client keeps what it was told at
  an earlier look. `:error` for one who is not friendly to `by`, for whom the client opens no window.
  """
  @spec inspected({non_neg_integer(), instance_id()}, non_neg_integer(), non_neg_integer()) ::
          {:ok, integer(), [{non_neg_integer(), number(), number()}]} | :error
  def inspected({zone_id, instance_id}, guid, by),
    do: GenServer.call(via_tuple(zone_id, instance_id), {:inspected, guid, by}, @call_timeout)

  @doc "The instance's duels (`:list`) or a GM ending one (`{:end, duel_id}`), for the portal."
  def duels(instance, request) when is_pid(instance),
    do: GenServer.call(instance, {:duels, request}, @call_timeout)

  @doc "A loot message from a player (`BezgelorWorld.Zone.Loot.request/3`)."
  def loot({zone_id, instance_id}, guid, request),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:loot, guid, request})

  @doc "GM loot test aids (`BezgelorWorld.Loot.Commands`): `{:pinata, copper, mode}`. Returns the reply text."
  def loot_gm({zone_id, instance_id}, guid, request),
    do: GenServer.call(via_tuple(zone_id, instance_id), {:loot_gm, guid, request}, @call_timeout)

  @doc "The instance's loot pinatas and corpse tags, for the portal (`BezgelorWorld.Zone.Loot.list/1`)."
  def loot_list(instance) when is_pid(instance),
    do: GenServer.call(instance, :loot_list, @call_timeout)

  @doc """
  A dead player accepted a resurrection option (ClientResurrectAccept's
  ResurrectionType).
  """
  @spec resurrect({non_neg_integer(), instance_id()}, non_neg_integer(), non_neg_integer()) :: :ok
  def resurrect({zone_id, instance_id}, guid, rez_type) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:resurrect, guid, rez_type})
  end

  @doc """
  GM and portal death tools for a player in the instance (`Zone.DeathHooks.admin/4`):
  `:status`, `:kill`, `:revive`, `:clear_cooldown`.
  """
  def death_admin({zone_id, instance_id}, guid, action),
    do:
      GenServer.call(via_tuple(zone_id, instance_id), {:death_admin, guid, action}, @call_timeout)

  @doc """
  Is player `guid` in mid-air as the zone knows it (a fall under way, or a vertical move of more
  than a metre since its last step; `BezgelorWorld.Zone.FallDamage.airborne?/2`)? Also true when
  the zone is not there to say, or does not answer within `@airborne_timeout_ms`: a place is not
  stored then.
  """
  @spec airborne?({non_neg_integer(), instance_id()}, non_neg_integer()) :: boolean()
  def airborne?({zone_id, instance_id}, guid) do
    GenServer.call(via_tuple(zone_id, instance_id), {:airborne?, guid}, @airborne_timeout_ms)
  catch
    :exit, _ -> true
  end

  @doc """
  Player `guid` landed from a fall of `drop` metres where it stands: what the fall
  detector does on a landing (`Zone.FallDamage.landed/5`), through the damage
  pipeline of any hit, the cause `:falling`.
  """
  @spec fall_landed({non_neg_integer(), instance_id()}, non_neg_integer(), number()) :: :ok
  def fall_landed({zone_id, instance_id}, guid, drop),
    do: GenServer.call(via_tuple(zone_id, instance_id), {:fall_landed, guid, drop}, @call_timeout)

  @doc "ClientResurrectRequest: the player resurrects its dead target (`Zone.DeathHooks.resurrect_other/3`)."
  @spec resurrect_other({non_neg_integer(), instance_id()}, non_neg_integer()) :: :ok
  def resurrect_other({zone_id, instance_id}, guid),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:resurrect_other, guid})

  @doc """
  The group finder's message about a battleground running in this instance
  (`BezgelorWorld.Zone.PvpHooks.message/3`): `{:setup, setup}`, `{:state, s}`,
  `{:time_expired}`, `{:finish, winner, reason}`, or `{:finish, winner, reason, :unpaid}`
  when the match pays nobody.
  """
  @spec pvp({non_neg_integer(), instance_id()}, term()) :: :ok
  def pvp({zone_id, instance_id}, message) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:pvp, message})
  end

  @doc "The battleground running here (teams, state, stats; `Zone.PvpHooks.info/1`), or nil."
  @spec pvp_info({non_neg_integer(), instance_id()}) :: map() | nil
  def pvp_info({zone_id, instance_id}),
    do: GenServer.call(via_tuple(zone_id, instance_id), {:pvp, :info}, @call_timeout)

  @doc """
  A taxi flight starts (`BezgelorProtocol.TaxiFlight`): the taxi `vehicle`
  (`BezgelorWorld.Taxi.vehicle/1`) appears on the pad `at` (`%{position,
  rotation}`, the origin node's; nil: at the player), and the player boards
  it as its passenger (a mounted player dismounts first) and gets the
  vehicle's passenger spell. Returns the taxi's unit id, or `:error` when the
  player isn't here or already rides a taxi (`BezgelorWorld.Zone.TaxiVehicle`).
  A zone that gets to it only after the caller has stopped waiting boards nobody: that taxi would have no flight, and
  would stand there with its seat taken until the player left the zone.
  """
  @spec board_taxi({non_neg_integer(), instance_id()}, non_neg_integer(), map(), map() | nil) ::
          {:ok, non_neg_integer()} | :error
  def board_taxi({zone_id, instance_id}, guid, vehicle, at \\ nil),
    do:
      GenServer.call(
        via_tuple(zone_id, instance_id),
        {:board_taxi, guid, vehicle, at, System.monotonic_time(:millisecond) + @board_by_ms},
        @call_timeout
      )

  @doc """
  The taxi flight is coming down onto its destination, a descent of
  `descent_ms` (0: it is there): the driver's goodbye now, the taxi's landing
  animation timed to end as it touches down; once both are done the player
  leaves its taxi at `position` facing `rotation` and gets its movement
  control back, and the taxi goes after its exit
  (`BezgelorWorld.Zone.TaxiVehicle`). A second call while landing does nothing.
  `ground`: where the body of a rider who died on the way comes to lie, when `position` is in the air.
  """
  @spec land_taxi(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          tuple(),
          tuple() | nil,
          non_neg_integer(),
          tuple() | nil
        ) :: :ok
  def land_taxi({zone_id, instance_id}, guid, position, rotation, descent_ms \\ 0, ground \\ nil),
    do:
      GenServer.call(
        via_tuple(zone_id, instance_id),
        {:land_taxi, guid, position, rotation, descent_ms, ground || position},
        @call_timeout
      )

  @doc """
  ClientVehicleBoard: the player boards the world vehicle `unit_id` in a seat of `seat_type`
  (3: any) at `seat_position` (`BezgelorWorld.Zone.VehicleSeats`).
  """
  @spec board_vehicle(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer()
        ) :: :ok
  def board_vehicle({zone_id, instance_id}, guid, unit_id, seat_type \\ 3, seat_position \\ 0),
    do:
      GenServer.cast(
        via_tuple(zone_id, instance_id),
        {:board_vehicle, guid, unit_id, seat_type, seat_position}
      )

  @doc """
  ClientVehicleDisembark: the player leaves its mount or world vehicle (ignored when in neither). `falling` is the speed
  its client falls at (m/s, `BezgelorProtocol.Falling`): off a mount it can go on falling, in place of stopping in the
  air first.
  """
  @spec dismount({non_neg_integer(), instance_id()}, non_neg_integer(), float() | nil) :: :ok
  def dismount({zone_id, instance_id}, guid, falling \\ nil),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:dismount, guid, falling})

  @doc "Take the player off its mount or out of its vehicle, also one its pilot cannot leave (`dismount/2`)."
  @spec take_off_ride({non_neg_integer(), instance_id()}, non_neg_integer()) :: :ok
  def take_off_ride({zone_id, instance_id}, guid),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:take_off_ride, guid})

  @doc """
  The player unlocks the mount summoned by `spell4_id` (an UnlockMount effect,
  or the GM command): it joins the player's spells and mount list.
  """
  @spec unlock_mount({non_neg_integer(), instance_id()}, non_neg_integer(), non_neg_integer()) ::
          :ok
  def unlock_mount({zone_id, instance_id}, guid, spell4_id),
    do: GenServer.cast(via_tuple(zone_id, instance_id), {:unlock_mount, guid, spell4_id})

  @doc "Spawn a creature from a CreatureTemplate (test templates, encounter adds)."
  @spec spawn_creature({non_neg_integer(), instance_id()}, non_neg_integer(), tuple()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def spawn_creature({_, _} = zone, template_id, position) do
    call_when_loaded(zone, {:spawn_creature, template_id, position})
  end

  @doc "Creatures within range of a position (`include_dead`: corpses too)."
  @spec creatures_in_range({non_neg_integer(), instance_id()}, tuple(), float(), boolean()) ::
          [map()]
  def creatures_in_range({_, _} = zone, position, range, include_dead \\ false) do
    call_when_loaded(zone, {:creatures_in_range, position, range, include_dead})
  end

  @doc """
  `creatures_in_range/4` as a player's view needs them (`Zone.Creatures.view_state/1`): without
  their patrols' waypoint lists, which the reply would copy into the connection.
  """
  @spec creatures_in_view(pid() | {non_neg_integer(), instance_id()}, tuple(), float(), boolean()) ::
          [map()]
  def creatures_in_view(zone, position, range, include_dead \\ false) do
    GenServer.call(
      view_target(zone),
      {:creatures_in_view, position, range, include_dead},
      @call_timeout
    )
  end

  @doc """
  What changes in a player's view at `position` (`Zone.Creatures.view_diff/7`): `{entering, leaving}`.
  The viewer sees their own private units and keeps their seat in view. A nil viewer sees only public units.
  A viewer in the Void has only the units they share a plane with (`BezgelorWorld.Planes`): the others leave.
  With a `limit`, no more than that many enter, the nearest ones.
  """
  @spec view_diff(
          {non_neg_integer(), instance_id()},
          tuple(),
          float(),
          float(),
          MapSet.t(),
          MapSet.t(),
          non_neg_integer() | nil,
          pos_integer() | nil
        ) ::
          {[{non_neg_integer(), map()}], [non_neg_integer()]}
  def view_diff(
        zone,
        position,
        view_range,
        forget_range,
        known,
        hidden,
        viewer \\ nil,
        limit \\ nil
      )

  def view_diff(
        {zone_id, instance_id},
        position,
        view_range,
        forget_range,
        known,
        hidden,
        viewer,
        limit
      ) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:view_diff, position, view_range, forget_range, known, hidden, viewer, limit},
      @call_timeout
    )
  end

  @doc """
  The units the player `guid` does not see in this instance: those their quest state does
  not show (`Zone.VisibilityGates`) and those they used up. Empty when the instance isn't
  running or the player isn't in it.
  """
  @spec hidden_units(pid() | {non_neg_integer(), instance_id()}, non_neg_integer()) :: MapSet.t()
  def hidden_units(zone, guid) do
    GenServer.call(view_target(zone), {:hidden_units, guid}, @call_timeout)
  catch
    :exit, _ -> MapSet.new()
  end

  defp view_target(pid) when is_pid(pid), do: pid
  defp view_target({zone_id, instance_id}), do: via_tuple(zone_id, instance_id)

  @doc "A creature of this instance, or nil (also nil if the instance isn't running)."
  @spec get_creature({non_neg_integer(), instance_id()}, non_neg_integer()) :: map() | nil
  def get_creature({zone_id, instance_id}, guid) do
    GenServer.call(via_tuple(zone_id, instance_id), {:get_creature, guid}, @call_timeout)
  catch
    :exit, {:noproc, _} -> nil
  end

  @doc """
  A creature of this instance as a caller on a player's path reads it, or nil: `Zone.Creatures.unit_state/1`,
  small whatever the creature has collected in play. `get_creature/2` copies the whole state, which for a unit
  that many players have been near was over a connection's heap limit (#2551).
  """
  @spec get_unit({non_neg_integer(), instance_id()}, non_neg_integer()) :: map() | nil
  def get_unit({zone_id, instance_id}, guid) do
    GenServer.call(via_tuple(zone_id, instance_id), {:get_unit, guid}, @call_timeout)
  catch
    :exit, {:noproc, _} -> nil
  end

  @doc "Damage a creature (threat, combat, death); see `Zone.Creatures.damage/5`."
  @spec damage_creature(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer()
        ) :: {:ok, :damaged | :killed, map()} | {:error, term()}
  def damage_creature({zone_id, instance_id}, guid, attacker_guid, amount) do
    GenServer.call(
      via_tuple(zone_id, instance_id),
      {:damage_creature, guid, attacker_guid, amount},
      @call_timeout
    )
  end

  @doc "Put a creature in combat with a target."
  @spec creature_enter_combat(
          {non_neg_integer(), instance_id()},
          non_neg_integer(),
          non_neg_integer()
        ) ::
          :ok
  def creature_enter_combat({zone_id, instance_id}, guid, target_guid) do
    GenServer.cast(via_tuple(zone_id, instance_id), {:creature_enter_combat, guid, target_guid})
  end

  @doc "Replace a creature's state with `fun.(state)` (tests, scripted encounters)."
  @spec update_creature({non_neg_integer(), instance_id()}, non_neg_integer(), (map() -> map())) ::
          :ok
  def update_creature({zone_id, instance_id}, guid, fun) do
    GenServer.call(via_tuple(zone_id, instance_id), {:update_creature, guid, fun}, @call_timeout)
  end

  @doc """
  Get zone info.
  """
  @spec info(pid() | {non_neg_integer(), instance_id()}) :: map()
  def info(instance), do: call_when_loaded(instance, :info)

  # Server Callbacks

  @impl true
  def init(opts) do
    # Only a process itself can set this (as a spawn option alone the VM ignores it).
    Process.flag(:min_bin_vheap_size, @min_bin_vheap_words)
    zone_id = Keyword.fetch!(opts, :zone_id)
    instance_id = Keyword.fetch!(opts, :instance_id)
    zone_data = Keyword.get(opts, :zone_data, %{})

    state = %{
      zone_id: zone_id,
      instance_id: instance_id,
      zone_data: zone_data,
      entities: %{},
      spatial_grid: SpatialGrid.new(50.0),
      players: MapSet.new(),
      creatures: MapSet.new(),
      player_info: %{},
      zone_creatures: Creatures.new(zone_id),
      creature_casters: %{},
      players_in_combat: MapSet.new(),
      # The players with a write under way that they are told of once it is stored (Zone.PendingSaves).
      saving: %{},
      # Whether the Endurance step's timer is running (`arm_endurance_tick/1`).
      endurance_tick: false,
      # The units that carry a proc of an ally's passive (Zone.AllyListeners).
      ally_listeners: MapSet.new(),
      # The zone's hoverboard speed pads and holorings (Zone.SpeedPads), indexed
      # once its spawns are loaded.
      speed_pads: [],
      speed_pad_grid: nil,
      # The instance portals a player walks into (Zone.PortalPads), indexed likewise.
      portal_pads: [],
      duels: BezgelorWorld.Zone.Duels.new(),
      services: ServiceHooks.new(),
      loot: Loot.new(),
      # Which players have which others (Zone.PlayerViews); only filled with a view range set.
      player_views: %{},
      # A tick this long or longer (µs) is logged with its parts (Zone.TickPhases); nil when off.
      slow_tick_us: TickPhases.threshold_us(),
      # At most one such line this often (µs); when the last was, how many slow ticks since had none
      # and when the last of those ended (Zone.TickPhases).
      slow_tick_log_us: TickPhases.log_every_us(),
      slow_tick_logged_us: nil,
      slow_ticks_unlogged: 0,
      slow_tick_unlogged_us: nil
    }

    Logger.metadata(zone_id: zone_id, instance_id: instance_id)
    # Each message's time by kind, for a slow tick's line (Zone.SlowMessages, Zone.TickPhases).
    SlowMessages.count_messages()
    Logger.info("Zone instance started: #{zone_data[:name] || zone_id} (instance #{instance_id})")
    BezgelorWorld.Zone.EventHooks.zone_started(state)

    # Load creature spawns asynchronously after init completes
    {:ok, state, {:continue, :load_spawns}}
  end

  @impl true
  def handle_continue(:load_spawns, state) do
    # Started by a player while the server still builds the tables every zone reads: they come first.
    BezgelorWorld.StartUp.await_tables()

    # Creatures are this instance's own.
    loading_started_ms = System.monotonic_time(:millisecond)
    {_count, zone_creatures} = BezgelorWorld.Zone.InstanceHooks.load_spawns(state)
    spawns_done_ms = System.monotonic_time(:millisecond)

    # Zone scripts (map, creature, quest, spell, player): BezgelorWorld.Script.
    state = index_inert_units(%{state | zone_creatures: zone_creatures})
    # Creatures that only some quest states show (Zone.VisibilityGates).
    state = Map.put(state, :visibility_gates, VisibilityGates.index(zone_creatures))
    state = Map.put(state, :unit_gates, VisibilityGates.unit_index(zone_creatures))
    datacubes = VisibilityGates.datacube_index(state.zone_id, zone_creatures)
    state = Map.put(state, :datacube_gates, datacubes)
    captives = TremorRidgeCages.index(state.zone_id, zone_creatures)
    state = Map.put(state, :tremor_ridge_captives, captives)

    # And units a player no longer sees once their own checklist bit is set (a freed scanbot).
    state = Map.put(state, :checklist_gates, VisibilityGates.checklist_index(zone_creatures))

    # Units only one faction sees: the derived returns of the one-way ships, and the Soldier beacons
    # with visibility prerequisite 18 or 19.
    state = Map.put(state, :faction_limited, VisibilityGates.faction_limited(zone_creatures))
    # Units shown by the bits of a path mission.
    state = Map.put(state, :path_gates, VisibilityGates.path_index(zone_creatures))
    # Units shown while a challenge runs, or while it does not.
    state = Map.put(state, :challenge_gates, VisibilityGates.challenge_index(zone_creatures))

    state = SpeedPads.install(state, SpeedPads.index(zone_creatures))

    state = %{
      state
      | portal_pads: PortalPads.index(zone_creatures),
        # Staged fights: the creatures placed squaring off spar while idle (Zone.Sparring). People who face each other
        # take turns with their gestures (Zone.CreatureTalks). The others notice who walks up to them (Zone.CreatureGreetings).
        zone_creatures:
          state.zone_creatures
          |> BezgelorWorld.Zone.Sparring.mark()
          |> BezgelorWorld.Zone.CreatureTalks.mark()
          |> BezgelorWorld.Zone.CreatureGreetings.mark()
    }

    # The lifts players ride (Zone.Lifts).
    state = Map.put(state, :lifts, Lifts.index(zone_creatures))
    # The captured platforms start along their paths (Zone.Platforms).
    {with_platforms, platforms} = BezgelorWorld.Zone.Platforms.index(state.zone_creatures, now())
    state = state |> Map.put(:platforms, platforms) |> Map.put(:zone_creatures, with_platforms)

    # The units of the live events that are on (Zone.LiveEventHooks).
    {state, _added} = LiveEventHooks.sync(state)
    state = ActivityHooks.zone_loaded(state)
    # A residence's instance loads its residence (BezgelorWorld.Zone.HousingHooks).
    state = BezgelorWorld.Zone.HousingHooks.zone_loaded(state)
    indexes_done_ms = System.monotonic_time(:millisecond)
    state = ScriptHooks.zone_loaded(state, &script_effect/2)
    loaded_ms = System.monotonic_time(:millisecond)

    # The first tick is armed once the zone has loaded, not before: its due time was one period after
    # the spawns were read, so every second the indexes and scripts below took showed as that tick's
    # lateness (a small zone's first tick was 5 s late at every start, with nobody in it).
    Process.send_after(
      self(),
      {:creature_tick, 0, System.monotonic_time(:microsecond) + @creature_tick_us},
      @creature_tick_ms
    )

    Logger.info(
      "[Zone] #{state.zone_id}/#{state.instance_id} loaded in #{loaded_ms - loading_started_ms} ms " <>
        "(spawns #{spawns_done_ms - loading_started_ms}, indexes #{indexes_done_ms - spawns_done_ms}, " <>
        "scripts #{loaded_ms - indexes_done_ms})"
    )

    # Replace :loading with the initial count only after all indexes and scripts are ready.
    {:noreply, publish_player_count(state)}
  end

  # Handled after `:load_spawns`, like every message.
  @impl true
  def handle_cast({:notify_loaded, pid, ref}, state) do
    send(pid, {:zone_loaded, ref})
    {:noreply, state}
  end

  @impl true
  def handle_cast(:live_events_changed, state) do
    # A home's caroling microphone.
    {state, microphone} = HousingMicrophone.sync(state)
    Enum.each(microphone, &introduce_creature(state, &1))
    {state, added} = LiveEventHooks.sync(state, &script_effect/2)
    # The units it leaves for a hand-in go from the view of everyone else, before any is sent.
    state = state.player_info |> Map.keys() |> Enum.reduce(state, &refresh_gates(&2, &1))
    Enum.each(added, &introduce_creature(state, &1))
    state = LiveEventPlugs.sync(state)

    # Everyone here: the calls that come and go with an event, the givers of its quests that stand all
    # year (`VisibilityGates`; a giver that goes takes its offer mark with it), and the event's world
    # auras (Winterfest's skies).
    state =
      for guid <- Map.keys(state.player_info), reduce: state do
        state ->
          state
          |> update_quests(guid, &PlayerQuests.live_events_changed/1)
          |> refresh_gates(guid)
          |> live_event_auras(guid)
      end

    {:noreply, state}
  end

  # What a player asks for while a save of theirs is under way and that needs its outcome, or would wait for it in the
  # database (Zone.PendingSaves): done when it is over. The rest (moving, fighting) goes on; the quest credit, the
  # experience and the loot it brings wait one by one (`update_quests/3`, `Zone.Loot`).
  @held_casts ~w(quest_accept quest_share_result quest_abandon quest_retry quest_complete quest_track quest_ignore
                 path path_mission housing spec_request spec_grant remove_entity resurrect)a

  @impl true
  def handle_cast(message, %{saving: saving} = state)
      when map_size(saving) > 0 and elem(message, 0) in @held_casts and is_map_key(saving, elem(message, 1)),
      do: {:noreply, hold_cast(state, message)}

  # (A roll or an assignment concerns the others too: `Loot` holds what this player gets of it.)
  def handle_cast({:loot, guid, request} = message, %{saving: saving} = state)
      when is_map_key(saving, guid) and (request == :vacuum or elem(request, 0) == :loot_item),
      do: {:noreply, hold_cast(state, message)}

  # Who draws from another day's number gets this one; the session keeps it for the next map entry.
  def handle_cast({:quest_day, seed, flags}, state) do
    behind = for {guid, %{quests: %{seed: old}}} <- state.player_info, is_integer(old) and old != seed, do: guid

    state =
      for guid <- behind, reduce: state do
        state ->
          connection = get_in(state.player_info, [guid, :connection])
          if is_pid(connection), do: send(connection, {:daily_seed, seed})

          state
          |> update_quests(guid, &PlayerQuests.quest_day(&1, seed, flags))
          |> refresh_gates(guid)
      end

    {:noreply, state}
  end

  @impl true
  def handle_cast({:add_entity, entity}, state) do
    entities = Map.put(state.entities, entity.guid, entity)
    spatial_grid = SpatialGrid.insert(state.spatial_grid, entity.guid, entity.position)

    # Track by type
    state =
      case entity.type do
        :player ->
          %{
            state
            | entities: entities,
              spatial_grid: spatial_grid,
              players: MapSet.put(state.players, entity.guid)
          }

        :creature ->
          %{
            state
            | entities: entities,
              spatial_grid: spatial_grid,
              creatures: MapSet.put(state.creatures, entity.guid)
          }

        _ ->
          %{state | entities: entities, spatial_grid: spatial_grid}
      end

    Logger.debug("Entity #{entity.guid} (#{entity.type}) added to zone #{state.zone_id}")
    {:noreply, publish_player_count(state)}
  end

  @impl true
  def handle_cast({:remove_entity, guid}, state) when is_map_key(state.player_info, guid) do
    {:noreply, drop_player(state, guid, :disconnect)}
  end

  def handle_cast({:remove_entity, guid}, state) do
    entity = Map.get(state.entities, guid)
    entities = Map.delete(state.entities, guid)
    spatial_grid = SpatialGrid.remove(state.spatial_grid, guid)

    state =
      if entity do
        case entity.type do
          :player ->
            %{
              state
              | entities: entities,
                spatial_grid: spatial_grid,
                players: MapSet.delete(state.players, guid)
            }

          :creature ->
            %{
              state
              | entities: entities,
                spatial_grid: spatial_grid,
                creatures: MapSet.delete(state.creatures, guid)
            }

          _ ->
            %{state | entities: entities, spatial_grid: spatial_grid}
        end
      else
        %{state | entities: entities, spatial_grid: spatial_grid}
      end

    Logger.debug("Entity #{guid} removed from zone #{state.zone_id}")
    {:noreply, publish_player_count(state)}
  end

  @impl true
  def handle_cast({:broadcast, message}, state) do
    case message do
      # Packet broadcast: {opcode, packet_data}
      {opcode, packet_data} when is_atom(opcode) and is_binary(packet_data) ->
        send_to_players(state, opcode, packet_data, nil)

      # Packet broadcast with exclusion: {opcode, packet_data, exclude_guid}
      {opcode, packet_data, exclude_guid} when is_atom(opcode) and is_binary(packet_data) ->
        send_to_players(state, opcode, packet_data, exclude_guid)

      # Legacy/debug message format
      _ ->
        Logger.debug(
          "Zone #{state.zone_id} broadcast: #{inspect(message)} to #{map_size(state.player_info)} players"
        )
    end

    {:noreply, state}
  end

  def handle_cast({:relay_from_player, guid, opcode, data}, state) do
    if opcode != :server_entity_command or moves_unit?(state, guid, data),
      do: send_near_player(state, guid, opcode, data, guid)

    {:noreply, state}
  end

  def handle_cast({:relay_flight, guid, data}, state) do
    if moves_unit?(state, guid, data),
      do: send_near_player(state, guid, :server_entity_command, data, nil)

    {:noreply, state}
  end

  # A ClientCastSpell with ButtonPressed false: a press made while no action bar button
  # is down (the client's cast function 0x14039a040 sets the bit when the cvar
  # spell.useButtonDownForAbilities is off or a bar button is held, +0x6364). The
  # client's mount key sends its cast this way (seen 2026-12-02: Ability slot 256, a new
  # ClientSpellCastUniqueId, the bit clear, once per press). It is cast, except:
  #
  #   * a charging ChargeRelease spell of that Spell4Base takes it as its release;
  #   * the mount key's press while mounted, or within `@mount_key_toggle_ms` of the
  #     player leaving the mount (ClientVehicleDisembark), only dismounts. The key is
  #     a toggle; whether the client also sends the disembark is not known, so either
  #     order of the two packets leaves the player on foot instead of mounting again.
  #     A vehicle that refuses disembark keeps the pilot aboard in either order.
  #
  # `released` comes only from ClientCastSpell, never with a held key's `hold`.
  @impl true
  def handle_cast({:cast_spell, guid, %{released: true} = request}, state) do
    base = request.spell4_base_id
    {mount_slot?, request} = Map.pop(request, :mount_slot, false)
    {falling, request} = Map.pop(request, :falling)

    case state.player_info[guid] do
      %{caster: %Caster{} = caster} = info ->
        cond do
          Caster.charging?(caster, base) ->
            handle_cast({:release_spell, guid, base, request.client_cast_id}, state)

          mount_slot? and not Mounts.can_disembark?(info[:mount]) ->
            {:noreply, state}

          mount_slot? and mount_key_dismounts?(info) ->
            {:noreply, get_out(state, guid, falling: falling)}

          true ->
            handle_cast({:cast_spell, guid, Map.delete(request, :released)}, state)
        end

      _ ->
        {:noreply, state}
    end
  end

  def handle_cast({:keep_buffs, guid}, state) do
    lasting? = fn info -> CarriedBuffs.lasting(Map.get(info, :auras) || %{}, now()) != [] end
    if is_map_key(state.player_info, guid) and lasting?.(state.player_info[guid]), do: write_buffs(state, guid)
    {:noreply, state}
  end

  def handle_cast({:cast_spell, guid, request}, state) do
    now = System.monotonic_time(:millisecond)
    state = hold_wander(state, Map.get(request, :target_id), now)
    # A cast can move its caster (a leap): no fall costs anything for a while.
    state = BezgelorWorld.Zone.FallDamage.exempt(state, guid, now)

    # A player the server is flying (a launcher's throw, `carry/4` with `flight:`) casts nothing
    # until the flight is over: the throw's spell restricts the abilities for as long (Spell4
    # 77524's AbilityRestriction effect, which the pipeline does not apply).
    # Nor does a player in a quest's form start an ability of the class (`other_bar?/3`).
    if Map.get(request, :user_initiated, true) and (in_flight?(state, guid, now) or other_bar?(state, guid, request)) do
      if is_map_key(request, :spell4_id),
        do: refuse_cast(state, guid, request, @cast_result_in_flight)

      # A key that goes down during the flight is still held when it is over: its repeats begin then
      # (the client sends the press once, `hold_cast/3`).
      {:noreply,
       if(Map.get(request, :hold, false),
         do: hold_cast(state, guid, Map.delete(request, :hold)),
         else: state
       )}
    else
      {hold?, request} = Map.pop(request, :hold, false)
      # NexusForever UnitEntity.CastSpell: a user-initiated cast dismounts first, except from a
      # vehicle whose bar is how its pilot acts (Mounts.cast_dismounts?/1), and except a cast the
      # rider's own state refuses, which starts nothing (the tutorial hoverboard's AbilityRestriction).
      # The Translocate Beacon does not work on a mount either: the client asks the player to get off.
      mount = get_in(state.player_info, [guid, :mount])

      state =
        if Map.get(request, :user_initiated, true) and Mounts.cast_dismounts?(mount) and
             not Translocate.press?(request) and
             not cast_refused_by_state?(state, guid, request),
           do: dismount_player(state, guid),
           else: state

      case UnstuckHooks.gate(state, guid, request) do
        :ok ->
          state =
            update_caster(state, guid, fn caster, unit, info ->
              traced_cast(
                state,
                caster,
                SpecHooks.with_tier(unstuck_spell(request, caster, now), info),
                unit,
                now
              )
            end)

          {:noreply, if(hold?, do: hold_cast(state, guid, request), else: state)}

        {:error, reason} ->
          {:noreply, UnstuckHooks.refused(state, guid, reason)}
      end
    end
  end

  @impl true
  def handle_cast({:duel, guid, request}, state),
    do: {:noreply, duel_hook(state, &DuelHooks.request(&1, guid, request))}

  def handle_cast({:activity, guid, request}, state),
    do: {:noreply, ActivityHooks.request(state, guid, request, &script_effect/2)}

  # A loot request that names no drop but a creature is a use of that creature, told to its scripts as an
  # activation of kind :loot. The client sends ClientLootItem naming the unit itself, and neither activation
  # packet, for a unit it offers to "Collect": the Celestial Lily (Creature2 34558, GitHub #1862), seen in the
  # real client by its server trace. That is the press of every unit of its kind without an activate spell
  # (`ObjectiveRules.collected_unit?/1`: a Singed Page, an Anti-Primal Nodule), so it is taken as a plain activation. For any
  # other unit, quest, harvest and map-script activation are not run.
  def handle_cast({:loot, guid, {:loot_item, unit_id} = request}, state) do
    # (A unit with no creature script is left alone by ScriptHooks.unit_used/5.)
    collect? = not Loot.drop?(state, unit_id)
    state = Loot.request(state, guid, request)

    cond do
      not collect? -> {:noreply, state}
      collected_unit?(state, unit_id) -> handle_cast({:activate_unit, guid, unit_id, :plain, 0}, state)
      true -> {:noreply, ScriptHooks.unit_used(state, guid, :loot, unit_id, &script_effect/2)}
    end
  end

  def handle_cast({:loot, guid, request}, state),
    do: {:noreply, Loot.request(state, guid, request)}

  # Housing (a residence's decor, remodel, privacy, plugs): BezgelorWorld.Zone.HousingHooks.
  def handle_cast({:housing, guid, request}, state),
    do: {:noreply, BezgelorWorld.Zone.HousingHooks.cast(state, guid, request)}

  @impl true
  def handle_cast({:replay_level_up, guid, level}, state) do
    case state.entities[guid] do
      %{level: own} when is_integer(own) and level >= 2 and level <= own ->
        {:noreply, level_up_visual(state, guid, level)}

      _ ->
        {:noreply, state}
    end
  end

  @impl true
  def handle_cast({:cinematic_state, guid, client_state}, state),
    do: {:noreply, ScriptHooks.cinematic_state(state, guid, client_state, &script_effect/2)}

  @impl true
  def handle_cast({:pvp, message}, state),
    do: {:noreply, PvpHooks.message(state, message, &script_effect/2)}

  @impl true
  def handle_cast({:resurrect, guid, rez_type}, state) do
    # An arena's Wake Here is its respawn (Zone.PvpHooks).
    case PvpHooks.resurrect(state, guid, rez_type, &script_effect/2) do
      {:handled, state} -> {:noreply, state}
      :pass -> {:noreply, DeathHooks.resurrect(state, guid, rez_type, &revive_fraction/4)}
    end
  end

  def handle_cast({:resurrect_other, guid}, state),
    do:
      {:noreply,
       DeathHooks.resurrect_other(state, guid, fn s, g, request ->
         elem(handle_cast({:cast_spell, g, request}, s), 1)
       end)}

  @impl true
  def handle_cast({:creature_enter_combat, guid, target_guid}, state) do
    {:noreply,
     %{
       state
       | zone_creatures: Creatures.enter_combat(state.zone_creatures, guid, target_guid, now())
     }}
  end

  @impl true
  def handle_cast({:default_attack, guid}, state) do
    now = System.monotonic_time(:millisecond)
    # (as a cast: the pilot of a vehicle with a bar stays aboard, `Mounts.cast_dismounts?/1`)
    state =
      if Mounts.cast_dismounts?(get_in(state.player_info, [guid, :mount])),
        do: dismount_player(state, guid),
        else: state

    {:noreply,
     update_caster(state, guid, fn caster, unit, info ->
       case DefaultAttack.for_cast(info.default_attack, unit) do
         nil ->
           {caster, []}

         spell4_id ->
           request = %{
             spell4_id: spell4_id,
             default_attack: info.default_attack,
             target_id: info.target || 0
           }

           traced_cast(state, caster, request, unit, now)
       end
     end)}
  end

  @impl true
  def handle_cast({:dismount, guid}, state), do: handle_cast({:dismount, guid, nil}, state)

  def handle_cast({:dismount, guid, falling}, state) do
    if Mounts.can_disembark?(get_in(state.player_info, [guid, :mount])),
      do: handle_cast({:take_off_ride, guid, falling}, state),
      else: {:noreply, state}
  end

  def handle_cast({:take_off_ride, guid}, state), do: handle_cast({:take_off_ride, guid, nil}, state)

  def handle_cast({:take_off_ride, guid, falling}, state) do
    # The vehicle's exit (ClientVehicleDisembark) leaves a world vehicle as well as a mount.
    state =
      if get_in(state.player_info, [guid, :vehicle]), do: leave_vehicle(state, guid), else: state

    # When the player left a mount: the mount key's press that may follow is no summon
    # (`mount_key_dismounts?/1`).
    state =
      case state.player_info[guid] do
        %{mount: %{}} = info ->
          put_in(state.player_info[guid], Map.put(info, :left_mount_at, now()))

        _ ->
          state
      end

    {:noreply, get_out(state, guid, falling: falling)}
  end

  def handle_cast({:board_vehicle, guid, unit_id, seat_type, seat_position}, state),
    do: {:noreply, seat_on_vehicle(state, guid, unit_id, seat_type, seat_position)}

  @impl true
  def handle_cast({:unlock_mount, guid, spell4_id}, state),
    do: {:noreply, unlock_player_mount(state, guid, spell4_id)}

  @impl true
  def handle_cast({:set_target, guid, target_guid}, state) do
    # Retest A1: whether a click selects a gathering node at all (no target frame was seen).
    if target_guid > 0 and harvest_node?(state, target_guid),
      do: Logger.info("[Harvest] #{guid} selected node #{target_guid}", zone_id: state.zone_id)

    case Map.get(state.player_info, guid) do
      nil ->
        {:noreply, state}

      info ->
        target =
          if target_guid > 0 and not kept_from?(state, guid, target_guid), do: target_guid

        # A creature in a fight: its threat list now, which the client did not keep while it
        # was not the target.
        with %{} = creature <- Map.get(state.zone_creatures.creatures, target),
             do: BezgelorWorld.Zone.CreatureCombat.show_threat_list(creature, info.connection)

        state = hold_wander(state, target, now())
        {:noreply, put_in(state.player_info[guid], %{info | target: target})}
    end
  end

  @impl true
  def handle_cast({:refresh_equipment, guid}, state) do
    previous_info = state.player_info[guid]
    state = BezgelorWorld.EquipmentRefresh.refresh(state, guid)
    {:noreply, push_equipment_stats(state, guid, previous_info)}
  end

  @impl true
  def handle_cast({:set_effective_level, guid, level}, state),
    do: {:noreply, apply_effective_level(state, guid, level)}

  def handle_cast({:set_mentor_level, guid, level}, state) do
    case Map.get(state.player_info, guid) do
      %{} = info ->
        state = put_in(state.player_info[guid], Map.put(info, :mentor_level, level))
        rally = LevelScaling.rally_level(Map.get(state.zone_data, :instance), state.zone_id)
        effective = [level, rally] |> Enum.filter(&is_integer/1) |> Enum.min(fn -> 0 end)
        {:noreply, apply_effective_level(state, guid, effective)}

      nil ->
        {:noreply, state}
    end
  end

  @impl true
  def handle_cast({:appearance_effect, guid, kind, id}, state),
    do: {:noreply, AppearanceHooks.effect(state, guid, kind, id)}

  @impl true
  def handle_cast({:translocate_place, guid, place, connection}, state),
    do:
      {:noreply, state |> Translocate.restored(guid, place, connection) |> run_translocate(guid)}

  @impl true
  def handle_cast({:vanity_pet_request, guid, spell4_base_id}, state) do
    case AppearanceHooks.request(state, guid, spell4_base_id) do
      {{:cast, spell4_id}, state} ->
        handle_cast({:cast_spell, guid, %{spell4_id: spell4_id}}, state)

      {_dismissed_or_refused, state} ->
        {:noreply, state}
    end
  end

  @impl true
  def handle_cast({:pet_order, guid, order}, state),
    do: {:noreply, Pets.order(state, guid, order, now())}

  @impl true
  def handle_cast({:dismiss_vanity_pet, guid}, state),
    do: {:noreply, AppearanceHooks.dismiss(state, guid)}

  @impl true
  def handle_cast({:mount_flair, guid, pet}, state),
    do: {:noreply, change_mount_flair(state, guid, pet)}

  @impl true
  def handle_cast({:refresh_visuals, guid}, state),
    do: {:noreply, BezgelorWorld.EquipmentRefresh.refresh_visuals(state, guid)}

  @impl true
  def handle_cast({:set_holomark, guid, flags}, state),
    do: {:noreply, BezgelorWorld.EquipmentRefresh.set_holomark(state, guid, flags)}

  @impl true
  def handle_cast({:appearance_changed, guid, character}, state),
    do: {:noreply, BezgelorWorld.EquipmentRefresh.appearance_changed(state, guid, character)}

  @impl true
  def handle_cast({:change_vital, guid, vital, delta}, state),
    do: {:noreply, modify_vital(state, guid, vital, delta)}

  @impl true
  def handle_cast({:stun_keys, guid, pressed, held}, state) do
    case state.player_info[guid] do
      %{stun_breakout: _} = info ->
        now = now()
        updated = PlayerAuras.stun_keys(info, pressed, held, now)
        state = put_in(state.player_info[guid], updated)

        # A short Stun can expire before the next zone sweep. Break from
        # confirmed input now, but let persistence see the still-active Stun.
        if info != updated and PlayerAuras.stun_ready?(updated, now) do
          state = check_player_aura_persistence(state, guid, now)
          {:noreply, change_player_auras(state, guid, &PlayerAuras.stun_tick(&1, guid, now))}
        else
          {:noreply, state}
        end

      _ ->
        {:noreply, state}
    end
  end

  @impl true
  def handle_cast({:cancel_effect, guid, cast_id}, state) do
    cancellable = fn a ->
      Map.get(a, :cast_id) == cast_id and BezgelorWorld.Spell.Auras.cancellable?(a)
    end

    if Enum.any?(Map.values(get_in(state.player_info, [guid, :auras]) || %{}), cancellable) do
      Logger.info("[Auras] #{guid} cancelled its buff (cast #{cast_id})")

      {:noreply,
       change_player_auras(state, guid, &PlayerAuras.remove(&1, guid, cancellable, :cancelled))}
    else
      Logger.warning("[Auras] #{guid}: cancel of cast #{cast_id} refused (no cancellable buff)")
      {:noreply, state}
    end
  end

  def handle_cast({:release_spell, guid, base_id}, state),
    do: handle_cast({:release_spell, guid, base_id, 0}, state)

  def handle_cast({:release_spell, guid, base_id, client_cast_id}, state) do
    now = System.monotonic_time(:millisecond)
    state = release_held_cast(state, guid, base_id)

    {:noreply,
     update_caster(state, guid, fn caster, unit ->
       Caster.release(caster, base_id, unit, now, client_cast_id)
     end)}
  end

  def handle_cast({:end_held_casts, guid}, state), do: {:noreply, let_go_held_keys(state, guid)}

  @impl true
  def handle_cast({:stop_cast, guid, cast_id}, state) do
    state = run_mobility(state, guid, {:stop_cast, cast_id})

    {:noreply,
     update_caster(state, guid, fn caster, unit -> Caster.stop(caster, cast_id, unit, now()) end)}
  end

  def handle_cast({:mobility, guid, request}, state),
    do: {:noreply, run_mobility(state, guid, request)}

  @impl true
  def handle_cast({:player_relocated, guid, position, rotation}, state) do
    state = seat_left_behind(state, guid, &VehicleSeats.moved_out/2)

    # Behind the loading screen of an in-world teleport (Zone.Arrival). A jump ends where it was left.
    state =
      if state.player_info[guid],
        do: update_in(state.player_info[guid], &Arrival.arrived(Map.delete(&1, :jump))),
        else: state

    {:noreply, state} =
      handle_cast(
        {:player_moved, guid, position, rotation},
        state
        |> BezgelorWorld.Zone.FallDamage.forget_ground(guid)
        |> BezgelorWorld.Zone.Platforms.relocated(guid, position, now())
        |> TeleporterHooks.arrived(guid)
        |> PortalPads.arrived(guid)
        |> SpeedPads.arrived(guid)
        |> BezgelorWorld.Zone.PlayerChallenges.door_landed(guid)
      )

    # (A relocation onto the place the zone already had moves nothing, and leaves no mark behind.)
    state = SpeedPads.landed(state, guid)
    {:noreply, TeleporterHooks.landed(state, guid, &teleporter_cast(&1, guid, &2))}
  end

  def handle_cast({:player_platform, guid, unit_id}, state) do
    # (a platform may give a spell to a player stepping off it: the Hycrest drop ship's rocket pack)
    leave_spell = BezgelorWorld.Zone.FallDamage.leave_spell(state, guid, unit_id)

    state =
      state
      |> Lifts.platform_changed(guid, unit_id)
      |> BezgelorWorld.Zone.Platforms.platform_changed(guid, unit_id, now())
      |> BezgelorWorld.Zone.FallDamage.platform(guid, unit_id)

    # (getting on a moving platform: the others are told so by the server too, a moment later when the zone knows
    # where on it the player stands, since the client's own SetPlatform reaches only those who saw it then)
    if unit_id != 0 and BezgelorWorld.Zone.Platforms.moving?(state, unit_id),
      do: Process.send_after(self(), {:show_rider, guid}, @rider_again_ms |> hd())

    # (after a delay: the rocket pack fires a second into the fall)
    case leave_spell do
      {spell, delay_ms} ->
        Process.send_after(self(), {:platform_leave_spell, guid, spell}, delay_ms)

      nil ->
        :ok
    end

    {:noreply, state}
  end

  def handle_cast({:player_grounded, guid}, state),
    do: {:noreply, state |> BezgelorWorld.Zone.Platforms.platform_changed(guid, 0, now()) |> BezgelorWorld.Zone.FallDamage.grounded(guid)}

  def handle_cast({:player_moved, guid, position, rotation}, state) do
    ghost = get_in(state.player_info, [guid, :ghost])

    case Map.get(state.entities, guid) do
      # A dead player's movement moves its ghost; its body stays where it died, but in a taxi, whose seat it keeps.
      %Entity{type: :player} when ghost != nil ->
        ghost = %{ghost | position: position, rotation: rotation || ghost.rotation}
        state = put_in(state.player_info[guid].ghost, ghost)
        {:noreply, if(state.player_info[guid].taxi, do: body_carried(state, guid, position, rotation), else: state)}

      %Entity{type: :player} = entity ->
        # A SetRotation ends a facing lock on a unit; without one, a locked player
        # keeps facing its unit from where it is now.
        state = if rotation, do: set_face_unit(state, guid, nil), else: state
        rotation = rotation || locked_rotation(state, guid, position) || entity.rotation
        updated = %{entity | position: position, rotation: rotation}

        state = %{
          state
          | entities: Map.put(state.entities, guid, updated),
            spatial_grid: SpatialGrid.update(state.spatial_grid, guid, position)
        }

        before = state
        state = BezgelorWorld.Zone.Platforms.rider_moved(state, guid, position, now())

        {step_from, step_to} =
          BezgelorWorld.Zone.Platforms.own_step(before, state, guid, entity.position, position)

        # A pilot's movement is its mount's (the client moves the mount).
        state = move_mount(state, guid, position, rotation)
        # A taxi passenger's is its taxi's (the flight moves both).
        state = move_taxi(state, guid, position, rotation)

        # Its vanity pet follows.
        state = AppearanceHooks.moved(state, guid, position)
        # In a residence, a fall below every house ends at the house's door.
        state = BezgelorWorld.Zone.HousingDoors.moved(state, guid, position)
        state = BezgelorWorld.Zone.FallDamage.note_step(state, guid, position)
        state = BezgelorWorld.Zone.Jump.moved(state, guid, position)
        # A step onto a pad is a move of the server's: its fall does not count.
        state =
          if position != entity.position,
            do: TeleporterHooks.fall_exempt(state, guid, position),
            else: state

        # (where it stands on a flying platform, for players who come later: `introduce_player_to/3`)
        state = BezgelorWorld.Zone.Platforms.note_rider(state, guid, position, now())

        state =
          BezgelorWorld.Zone.FallDamage.moved(
            state,
            guid,
            position,
            System.monotonic_time(:millisecond),
            nil,
            &fall_hit/3
          )

        state = BezgelorWorld.Zone.FallDamage.note_ground(state, guid, entity.position)

        # Only an actual change of position interrupts casts (rotation alone doesn't).
        state =
          if position != entity.position,
            do:
              state
              # (A player who walks is past their loading screen: Zone.Arrival.)
              |> update_in(
                [Access.key(:player_info), guid],
                &if(&1, do: Arrival.moved(&1, position), else: &1)
              )
              |> update_player_info(guid, fn
                %{character: %{class: 7}} = info -> info |> BoardTrail.stepped(now()) |> Map.put(:runic_moved_at, now())
                info -> BoardTrail.stepped(info, now())
              end)
              |> update_caster(guid, fn caster ->
                motion = movement_motion(state, guid, step_from, step_to)
                Caster.moved(caster, guid, motion)
              end)
              |> quest_event(guid, {:moved, position})
              |> step_bars(guid)
              |> duel_hook(&DuelHooks.moved(&1, guid, position))
              |> board_rider_moved(guid)
              |> PathHooks.moved(guid, position, &script_effect/2)
              |> LoreHooks.moved(guid, position)
              |> CommandHooks.moved(guid, position)
              |> TeleporterHooks.moved(guid, position, &teleporter_cast(&1, guid, &2))
              |> PortalPads.moved(guid, entity.position, position, &path_unit/3)
              |> SubdueHooks.moved(guid, position, &recover_weapon/2)
              |> SpeedPads.moved(
                guid,
                entity.position,
                position,
                &speed_pad_cast(&1, guid, &2, &3),
                &apply_state_action(&1, guid, {:despawn_unit, &2, 0}),
                &launched_by_spout(&1, guid, &2),
                &ScriptHooks.touched(&1, &2.guid, guid, fn s, e -> script_effect(s, e) end)
              )
              |> inert_units_moved(guid, entity.position, position)
              # (a scripted unit touched in passing: `sweep: true`, a Whirlwind's crystal)
              |> ScriptHooks.player_moved(guid, entity.position, position, &script_effect/2)
              |> RunOver.moved(guid, entity.position, position, now(), &script_effect/2)
              |> primal_energy_moved(guid, entity.position, position)
              |> motion_procs_moved(guid, entity.position, position),
            else: state

        {:noreply, state}

      _ ->
        {:noreply, state}
    end
  end

  def handle_cast({:player_mode, guid, mode}, state),
    do: {:noreply, BezgelorWorld.Zone.Breath.mode(state, guid, mode)}

  def handle_cast({:player_state, guid, flags}, state),
    do:
      {:noreply,
       state
       |> update_player_info(guid, &Map.put(&1, :move_state, flags))
       |> BezgelorWorld.Zone.Jump.reported(guid, flags)}

  def handle_cast({:player_turned, guid, facing}, state) do
    ghost = get_in(state.player_info, [guid, :ghost])

    case {Map.get(state.entities, guid), facing} do
      {%Entity{type: :player}, {:rotation, rotation}} when ghost != nil ->
        {:noreply, put_in(state.player_info[guid].ghost, %{ghost | rotation: rotation})}

      {%Entity{type: :player}, _} when ghost != nil ->
        {:noreply, state}

      {%Entity{type: :player} = entity, facing} ->
        # SetRotationFaceUnit locks the facing on its unit; any other facing ends the lock.
        unit = with {:face_unit, unit} <- facing, do: unit, else: (_ -> nil)
        state = set_face_unit(state, guid, unit)

        case facing_rotation(state, entity.position, facing) do
          nil ->
            {:noreply, state}

          rotation ->
            state = put_in(state.entities[guid], %{entity | rotation: rotation})
            # A pilot turns its mount (the client steers the mount).
            {:noreply, move_mount(state, guid, entity.position, rotation)}
        end

      _ ->
        {:noreply, state}
    end
  end

  @impl true
  def handle_cast({:quest_accept, guid, quest_id, location, bag_index}, state) do
    before = quest_state_of(state, guid, quest_id)

    state =
      update_quests(state, guid, fn info, entity ->
        PlayerQuests.accept(info, quest_id, location, quest_ctx(state, entity, info), bag_index)
      end)

    {:noreply, count_giver(state, guid, quest_id, before)}
  end

  def handle_cast({:quest_share, guid, quest_id}, state) do
    {state, out} = BezgelorWorld.Group.QuestShare.share(state, guid, quest_id, now())
    Enum.each(out, fn {recipient, packet} -> send_packet_to_player(state, recipient, packet) end)
    {:noreply, state}
  end

  def handle_cast({:quest_share_result, guid, quest_id, accept}, state) do
    case BezgelorWorld.Group.QuestShare.answer(state, guid, quest_id, accept, now()) do
      {:accept, quest_id, sharer, state} ->
        state =
          update_quests(state, guid, fn info, entity ->
            ctx = Map.put(quest_ctx(state, entity, info), :shared, true)
            PlayerQuests.accept(info, quest_id, PlayerQuests.no_item(), ctx)
          end)

        state
        |> BezgelorWorld.Group.QuestShare.accepted(sharer, guid, quest_id)
        |> Enum.each(fn {to, packet} -> send_packet_to_player(state, to, packet) end)

        {:noreply, state}

      {:reject, quest_id, sharer, state} ->
        state
        |> BezgelorWorld.Group.QuestShare.rejected(sharer, guid, quest_id)
        |> Enum.each(fn {to, packet} -> send_packet_to_player(state, to, packet) end)

        {:noreply, state}

      {:ignore, state} ->
        {:noreply, state}
    end
  end

  def handle_cast({:cast_objective_ability, guid, %{spell4_id: spell4_id} = request}, state) do
    info = state.player_info[guid]

    # A quest objective's spell, a started path mission's tool (a SWAT gun on the path tracker) or a
    # running Ability challenge's spell (the challenge tracker's button, `Challenge.ability_spell/1`)
    source = info && PlayerQuests.quest_cast_source(info, spell4_id)

    challenge? =
      info != nil and BezgelorWorld.Zone.PlayerChallenges.ability_cast?(state, guid, spell4_id)

    # ... or a public event objective's ability: one a script put on the tracker (`{:event_ability, ...}`), or
    # one the engine put there for the definition's `abilities` (`Zone.PublicEvents.ability_cast?/3`)
    event_ability? =
      info != nil and
        (MapSet.member?(Map.get(info, :event_abilities, MapSet.new()), spell4_id) or
           BezgelorWorld.Zone.PublicEvents.ability_cast?(state, guid, spell4_id))

    own_ability? =
      info != nil and
        (source != nil or PlayerPaths.mission_ability?(info, spell4_id) or event_ability?)

    allowed = own_ability? or challenge?

    # A challenge's ability is for the units of its challenge (the EMP Pistol's for the turrets), as in the client.
    target_id = Map.get(request, :target_id)

    for_challenge? =
      challenge? and
        BezgelorWorld.Zone.PlayerChallenges.ability_aimed?(state, guid, spell4_id, target_id)

    aimed? = own_ability? or not challenge? or for_challenge?

    # A running challenge can lend the same spell as a quest. Its own target must be in
    # reach even if a different quest unit is nearby. The horn checks its area separately.
    in_reach =
      cond do
        not allowed or BezgelorWorld.Quest.ZoneAbilities.anywhere?(spell4_id) ->
          true

        for_challenge? and spell4_id != @horn ->
          challenge_unit_in_reach?(state, guid, spell4_id, target_id)

        true ->
          zone_ability_in_reach?(state, guid, spell4_id, target_id)
      end

    Bezgelor.Events.emit(:quest_ability_cast, %{
      character_id: info && Map.get(info.character, :id),
      spell4_id: spell4_id,
      allowed: allowed,
      in_reach: in_reach,
      target_creature_id:
        state.zone_creatures |> Creatures.creature_ids(List.wrap(Map.get(request, :target_id))) |> List.first()
    })

    cond do
      # (barred to the pilot of a vehicle that fights, as Call in Flank Tank 61038 is in recordings)
      allowed and Mounts.fights?(info[:mount]) ->
        refuse_cast(state, guid, request, @cast_result_spell_prerequisites)
        {:noreply, state}

      # (a quest's blaster fires in its quest's zone only)
      allowed and not fires_here?(state, guid, info, spell4_id) ->
        refuse_cast(state, guid, request, @cast_result_spell_prerequisites)
        {:noreply, state}

      not aimed? ->
        refuse_cast(state, guid, request, @cast_result_spell_prerequisites)
        {:noreply, state}

      in_reach and match?({:item, _}, source) ->
        {:item, item_ids} = source
        {:noreply, cast_quest_item(state, guid, info.character, Map.put(request, :objective_ability, true), item_ids)}

      allowed and in_reach ->
        request =
          state
          |> at_step_unit(guid, request)
          |> Map.put(:objective_ability, true)
          |> Map.put(:skip_proxies, BezgelorWorld.Quest.ZoneAbilities.scripted_proxies(spell4_id))

        handle_cast({:cast_spell, guid, request}, state)

      allowed and spell4_id == @aggression_enhancer ->
        refuse_cast(state, guid, request, @cast_result_spell_prerequisites)
        {:noreply, state}

      allowed ->
        Logger.info(
          "[Quest] Player #{guid}'s quest ability #{spell4_id} refused: none of its units within " <>
            "#{BezgelorWorld.Quest.ZoneAbilities.radius(spell4_id)} m; " <>
            zone_ability_diagnosis(state, guid, spell4_id, Map.get(request, :target_id))
        )

        hint_where_to_look(state, guid, spell4_id)
        refuse_cast(state, guid, request, @cast_result_spell_prerequisites)
        {:noreply, state}

      true ->
        Logger.warning(
          "[Quest] Player #{guid} cast #{spell4_id} as a quest ability but no objective, path mission or challenge calls for it"
        )

        {:noreply, state}
    end
  end

  def handle_cast({:quest_abandon, guid, quest_id}, state),
    do:
      {:noreply,
       state |> update_quests(guid, &PlayerQuests.abandon(&1, quest_id)) |> step_bars(guid)}

  def handle_cast({:quest_retry, guid, quest_id}, state) do
    {:noreply,
     update_quests(state, guid, fn info, entity ->
       PlayerQuests.retry(info, quest_id, quest_ctx(state, entity, info))
     end)}
  end

  def handle_cast({:quest_complete, guid, quest_id, reward, communicator}, state) do
    with %{} = info <- state.player_info[guid],
         %Entity{} = entity <- state.entities[guid] do
      answer = PlayerQuests.hand_in(info, quest_id, reward, communicator, quest_ctx(state, entity, info))
      {:noreply, turned_in(state, guid, quest_id, :player, info, answer)}
    else
      _ -> {:noreply, state}
    end
  end

  def handle_cast({:grant_reward, guid, actions}, state),
    do: {:noreply, script_effect(state, {:reward, guid, actions})}

  def handle_cast({:grant_rotation, character_id, content, level}, state) do
    with %{character: %{account_id: account_id}, connection: conn} when is_integer(account_id) <-
           state.player_info[BezgelorCore.EntityId.player(character_id)] do
      told = fn packets ->
        for %module{} = packet <- packets do
          {:ok, writer} = module.write(packet, PacketWriter.new())
          Connection.send_packet(conn, module.opcode(), PacketWriter.to_binary(writer))
        end
      end

      BezgelorWorld.Rewards.Rotations.claim_content_behind(
        character_id,
        account_id,
        content,
        level,
        told
      )
    end

    {:noreply, state}
  end

  def handle_cast({:quest_track, guid, quest_id, tracked}, state),
    do: {:noreply, update_quests(state, guid, &PlayerQuests.track(&1, quest_id, tracked))}

  def handle_cast({:quest_ignore, guid, quest_id, ignored}, state),
    do: {:noreply, update_quests(state, guid, &PlayerQuests.set_ignored(&1, quest_id, ignored))}

  def handle_cast({:quest_objective, guid, type, data, progress}, state),
    do: {:noreply, update_quests(state, guid, &PlayerQuests.objective(&1, type, data, progress))}

  def handle_cast({:tradeskills_changed, guid}, state),
    do: {:noreply, sync_tradeskill_abilities(state, guid)}

  def handle_cast({:quest_event, guid, event}, state),
    do: {:noreply, quest_event(state, guid, event)}

  # NexusForever ClientEntityInteractionHandler: objectives for a visible unit.
  def handle_cast({:entity_interact, guid, unit_id}, state) do
    state = hold_wander(state, unit_id, now())
    log_reach(state, guid, unit_id, :interact)

    # (Not one kept from the player, nor one a player in the Void does not see, BezgelorWorld.Planes.)
    if kept_from?(state, guid, unit_id) or not plane_reaches?(state, guid, unit_id),
      do: {:noreply, state},
      else: handle_cast({:interact_with, guid, unit_id}, state)
  end

  def handle_cast({:interact_with, guid, unit_id}, state) do
    {:noreply,
     update_quests(state, guid, fn info, entity ->
       case visible_creature_id(state, entity, unit_id) do
         nil ->
           {info, []}

         creature_id ->
           PlayerQuests.interacted(
             info,
             creature_id,
             unit_key(state, unit_id, creature_id),
             checklist_bit(state, unit_id)
           )
       end
     end)
     |> activity_used(guid, :interact, unit_id)
     |> ScriptHooks.unit_used(guid, :interact, unit_id, &script_effect/2)
     |> path_unit(guid, unit_id)
     |> virtual_item_deposited(guid, unit_id)
     |> BezgelorWorld.Zone.Harvest.used(guid, unit_id, &unit_activated/3)}
  end

  # A played emote: objectives that name it and the unit it was aimed at (`emote_unit/4`), and
  # the spells it casts near a unit (`emote_spells/3`).
  def handle_cast({:entity_emote, guid, unit_id, emote_id}, state) do
    state =
      update_quests(state, guid, fn info, entity ->
        case emote_unit(state, info, entity, unit_id, emote_id) do
          nil ->
            {info, []}

          {unit_id, creature_id} ->
            PlayerQuests.emoted(
              info,
              creature_id,
              emote_id,
              unit_key(state, unit_id, creature_id),
              checklist_bit(state, unit_id)
            )
        end
      end)

    {:noreply, emote_spells(state, guid, emote_id)}
  end

  @impl true
  def handle_cast({:set_creature_attack, guid, spell4_id}, state) do
    case get_in(state.player_info, [guid, :target]) do
      nil ->
        {:noreply, state}

      target ->
        override = if spell4_id > 0, do: spell4_id
        Logger.info("[GM] Creature #{target} attacks with #{inspect(override)}")

        {:noreply,
         %{
           state
           | zone_creatures:
               Creatures.update(
                 state.zone_creatures,
                 target,
                 &Map.put(&1, :attack_override, override)
               )
         }}
    end
  end

  @impl true
  def handle_cast({:grant_xp, guid, amount, reason, mode}, state) do
    {:noreply,
     update_quests(state, guid, fn info ->
       amount =
         case mode do
           :add -> amount
           :to -> max(amount - (Map.get(info.character, :total_xp) || 0), 0)
         end

       PlayerQuests.grant_xp(info, amount, reason)
     end)}
  end

  @impl true
  def handle_cast({:broadcast_packet, packet, exclude_guid}, state) do
    send_packet_to_players(state, packet, exclude_guid)
    {:noreply, state}
  end

  def handle_cast({:datacubes_changed, guid}, %{datacube_gates: gates} = state)
      when map_size(gates) > 0,
      do: {:noreply, refresh_gates(state, guid)}

  def handle_cast({:datacubes_changed, _guid}, state), do: {:noreply, state}

  # A challenge of the player's began or ended (`Zone.PlayerChallenges`), in a zone with units that show it.
  def handle_cast({:challenges_changed, guid}, state), do: {:noreply, refresh_gates(state, guid)}

  def handle_cast({:reputation_standing, guid, faction, amount}, state) do
    # A standing the reputation window does not track goes to the client as an override
    # (`Progress.ReputationOverrides`: the Coldburrow Skeech after the Xenobreeder).
    if ReputationOverrides.override?(faction),
      do:
        Enum.each(
          ReputationOverrides.packets(guid, %{faction => amount}),
          &send_packet_to_player(state, guid, &1)
        )

    {:noreply, update_quests(state, guid, &PlayerQuests.reputation_standing(&1, faction, amount))}
  end

  def handle_cast({:map_completed, guid, map_zone_id}, state),
    do: {:noreply, PathHooks.map_completed(state, guid, map_zone_id, &script_effect/2)}

  def handle_cast({:title_changed, guid, title_id}, state) do
    case state.player_info do
      %{^guid => info} ->
        info = put_in(info.character, Map.put(info.character, :title, title_id))
        state = %{state | player_info: Map.put(state.player_info, guid, info)}

        send_packet_to_players(state, %BezgelorProtocol.Packets.World.ServerTitleSet{
          guid: guid,
          title: title_id
        })

        {:noreply, state}

      _ ->
        {:noreply, state}
    end
  end

  @impl true
  def handle_cast(
        {:chat, guid, channel, %BezgelorProtocol.Packets.World.Chat.ServerChat{} = line},
        state
      ) do
    SocialHooks.chat(state, guid, channel, line)
    {:noreply, state}
  end

  @impl true
  def handle_cast({:chat, guid, channel, name, text}, state) do
    line = %BezgelorProtocol.Packets.World.Chat.ServerChat{
      channel_type: channel,
      from_name: name,
      text: text,
      unit_id: guid
    }

    SocialHooks.chat(state, guid, channel, line)
    {:noreply, state}
  end

  @impl true
  def handle_cast({:spec_request, guid, request}, state),
    do: {:noreply, SpecHooks.request(state, guid, request)}

  @impl true
  def handle_cast({:spec_grant, guid, grant}, state),
    do: {:noreply, SpecHooks.grant(state, guid, grant)}

  # A world vehicle pressed with the activation (the right click sends ClientActivateUnit, F the
  # board) is boarded as F does: the board counts the objective and keeps the unit in view. Counting
  # it as a plain activation spent the unit for the player (`hide_spent_unit/4`), so the board
  # that followed was refused ("the unit is spent for this player").
  @impl true
  def handle_cast({:activate_unit, guid, unit_id, mode, client_cast_id}, state) do
    creature = Creatures.get(state.zone_creatures, unit_id, now())

    cond do
      # A unit taken by touch alone (a Golden Plushie) has no key: a press counts for nothing.
      touch_only_unit?(creature) ->
        {:noreply, state}

      # Nor does one on a unit the player, in the Void, does not see (BezgelorWorld.Planes).
      not plane_reaches?(state, guid, unit_id) ->
        {:noreply, state}

      match?(%{spawn_def: _}, creature) ->
        %{spawn_def: spawn_def} = creature

        cond do
          not VehicleSeats.vehicle_spawn?(spawn_def) ->
            handle_cast({:use_unit, guid, unit_id, mode, client_cast_id}, state)

          # (one that is gone, as with F: the player who was quicker rides it, and a press counts for nothing)
          AI.dead?(creature.ai) ->
            {:noreply, state}

          true ->
            {:noreply, seat_on_vehicle(state, guid, unit_id, 3, 0)}
        end

      true ->
        handle_cast({:use_unit, guid, unit_id, mode, client_cast_id}, state)
    end
  end

  def handle_cast({:use_unit, guid, unit_id, :plain, _client_cast_id}, state) do
    state = hold_wander(state, unit_id, now())
    log_reach(state, guid, unit_id, :activate)
    log_press(state, guid, unit_id, :plain)

    if hidden_datacube?(state, guid, unit_id) or kept_from?(state, guid, unit_id) do
      {:noreply, state}
    else
      quests = quests_before_use(state, guid)

      {:noreply,
       state
       |> LoreHooks.activated(guid, unit_id, :plain)
       |> plain_activation_credit(guid, unit_id)
       |> BezgelorWorld.Zone.HousingDoors.used(guid, unit_id)
       |> BezgelorWorld.Zone.HousingProps.used(unit_id)
       # Path missions started by using a unit (a Soldier holdout's beacon: "Press F
       # to activate") arrive as ClientActivateUnit too; the client sends one or the
       # other for a unit, never both, so this can't start a mission twice.
       |> path_unit(guid, unit_id)
       |> ScriptHooks.unit_used(guid, :plain, unit_id, &script_effect/2)
       |> BezgelorWorld.Zone.Harvest.used(guid, unit_id, &plain_harvest_credit/3)
       |> virtual_item_deposited(guid, unit_id)
       |> portal_activated(guid, unit_id)
       |> BezgelorWorld.Zone.OreWurms.tunnel_used(guid, unit_id)
       |> BezgelorWorld.Zone.RelicLabs.teleporter_used(guid, unit_id)
       |> plain_exit_unit(guid, unit_id, quests)}
    end
  end

  # ClientActivateUnitCast. The unit's activate spell is cast as the player's own cast and the
  # activation counts when it succeeds on the unit (its Activate effect, Spell.Caster ->
  # `unit_activated/3`): a cast that is refused (cooldown, range), interrupted by moving or
  # cancelled by a re-press credits nothing. A ClientSideInteraction spell additionally waits
  # for the client's answer (ServerSpellStart opens its window, Zone.ClientSideInteractions).
  def handle_cast({:use_unit, guid, unit_id, :cast, client_cast_id}, state) do
    state = hold_wander(state, unit_id, now())
    log_reach(state, guid, unit_id, :activate)
    log_press(state, guid, unit_id, :cast)

    cond do
      hidden_datacube?(state, guid, unit_id) or kept_from?(state, guid, unit_id) ->
        {:noreply, state}

      held_by_other?(state, guid, unit_id) ->
        # SetBusy (Spell.UnitEffects): another player is using the unit. The client says "Can't do that to this target".
        Logger.debug("[Quest] #{guid} pressed busy unit #{unit_id}")

        refuse_cast(
          state,
          guid,
          %{
            spell4_id: unit_activate_spell(state, unit_id),
            client_cast_id: client_cast_id
          },
          @cast_result_target_not_useable
        )

        {:noreply, state}

      uncovered?(state, guid, unit_id) ->
        # Spent for the player and out of their view (Zone.Discoveries): its spell is not cast.
        Logger.debug("[Discovery] #{guid} pressed uncovered indicator #{unit_id}")
        {:noreply, state}

      refused_by_script?(state, guid, unit_id) or spent_in_view?(state, guid, unit_id) ->
        # Refused before its cast: a press on a spent unit that `PlayerQuests.kept_when_used?/1` keeps in view
        # (`spent_in_view?/3`), or one that a script refuses (a Shop gift the shopper has no room for).
        refuse_cast(
          state,
          guid,
          %{
            spell4_id: unit_activate_spell(state, unit_id),
            client_cast_id: client_cast_id
          },
          @cast_result_spell_prerequisites
        )

        {:noreply, state}

      not_ready?(state, guid, unit_id) ->
        refuse_cast(
          state,
          guid,
          %{
            spell4_id: unit_activate_spell(state, unit_id),
            client_cast_id: client_cast_id
          },
          @cast_result_spell_prerequisites
        )

        {:noreply, state}

      spell = blocked_lab_spell(state, guid, unit_id) ->
        refuse_cast(
          state,
          guid,
          %{spell4_id: spell, client_cast_id: client_cast_id},
          @cast_result_spell_prerequisites
        )

        {:noreply, state}

      big_bang_panel_spent?(state, guid, unit_id) ->
        refuse_cast(
          state,
          guid,
          %{spell4_id: 38_392, client_cast_id: client_cast_id},
          @cast_result_spell_prerequisites
        )

        {:noreply, state}

      true ->
        activate_unit_cast(state, guid, unit_id, client_cast_id)
    end
  end

  def handle_cast({:credit_activation, guid, unit_id}, state),
    do: {:noreply, use_unit(state, guid, unit_id)}

  def handle_cast({:bound, guid, unit_id, bind_point_id}, state) do
    state = use_unit(state, guid, unit_id)
    {:noreply, update_quests(state, guid, &PlayerQuests.bound(&1, bind_point_id))}
  end

  def handle_cast({:client_side_interaction, guid, cast_id, response}, state) do
    answer = ClientSideInteractions.answer(response)
    # Read the cast's unit before the update runs it (an instant cast leaves
    # the pending table when it executes).
    failed = if answer == :failed, do: pending_interaction(state, guid, cast_id)
    asked = if answer != :started, do: waiting_interaction(state, guid, cast_id)

    # The player can enter combat while the Housing Model's question is open.
    # Cancel that cast before its teleport runs. The exhibit already credited the step.
    answer =
      if answer == :succeeded and BezgelorWorld.Scripts.HousingModel.question?(asked) and
           MapSet.member?(state.players_in_combat, guid) do
        message = BezgelorWorld.Zone.HousingExit.combat_message()

        send_packet_to_player(
          state,
          guid,
          BezgelorProtocol.Packets.World.Chat.ServerChat.system(message)
        )

        :cancelled
      else
        answer
      end

    unit_id = if answer == :succeeded, do: pending_activation_unit(state, guid, cast_id)

    state =
      update_caster(state, guid, fn caster, unit ->
        Caster.client_side_interaction(caster, cast_id, answer, unit, now(), spell_world(state))
      end)

    # A failed window: the unit's scripts hear it (`on_interaction_failed`), once the cast is gone.
    state =
      case failed do
        {target, spell4_id} when is_integer(target) ->
          ScriptHooks.interaction_failed(state, guid, target, spell4_id, &script_effect/2)

        _ ->
          state
      end

    # A yes to a unit's window is followed by the unit's OTHER activate spell's
    # cast - the Bramble Trap's break (56669, a 4 s cast whose property-modifier
    # effect is the animation the client plays; bez-nek): the window spell
    # decides, the second spell shows. Not user-initiated (no client cast id to
    # confirm), and its own Activate effect credits nothing new (the unit is
    # already used - once per player).
    state =
      case follow_up_spell_for(unit_id, state) do
        nil ->
          state

        {unit_id, spell4_id} ->
          update_caster(state, guid, fn caster, unit ->
            Caster.cast(
              caster,
              ClientSideInteractions.request(spell4_id, unit_id, 0, state.zone_creatures),
              unit,
              now()
            )
          end)
      end

    state =
      if asked,
        do: ScriptHooks.interaction_answered(state, guid, asked, answer, &script_effect/2),
        else: state

    {:noreply, state}
  end

  @impl true
  def handle_cast({:path, guid, request}, state) do
    state = update_quests(state, guid, &PlayerPaths.request(&1, request))

    # The zone's path spawns (a Settler's resource nodes and depots) are made when the player enters
    # the zone, and again when it takes up a path in the zone it is standing in: a Settler who picks
    # the path (or a tester who runs `/c path activate settler`) has its nodes at once, not after the
    # next zone change. `PathHooks.entered/3` skips what stands already.
    state =
      if match?({:zone, _}, request) or match?({:change, _, _}, request) or
           match?({:force_change, _}, request),
         do: PathHooks.entered(state, guid, &script_effect/2),
         else: state

    {:noreply, state}
  end

  def handle_cast({:path_mission, guid, request}, state),
    do: {:noreply, PathHooks.client(state, guid, request, &script_effect/2)}

  # The unit's follow-up spell after a yes to its window, or nil.
  defp follow_up_spell_for(unit_id, state) when is_integer(unit_id) do
    case ClientSideInteractions.follow_up_spell(state.zone_creatures, unit_id) do
      nil -> nil
      spell4_id -> {unit_id, spell4_id}
    end
  end

  defp follow_up_spell_for(_, _), do: nil

  # The Spell4 id of the cast whose window waits for this answer, or nil (a late or repeated answer).
  defp waiting_interaction(state, guid, cast_id) do
    with %{caster: caster} <- Map.get(state.player_info, guid),
         %{csi: :waiting, spell4: %{id: spell4_id}} <- Map.get(caster.pending, cast_id) do
      spell4_id
    else
      _ -> nil
    end
  end

  # The unit a pending cast was started from (`activate_unit` in its request):
  # the follow-up spell after a ClientSideInteraction answer is cast on it.
  defp pending_activation_unit(state, guid, cast_id) do
    with %{caster: caster} <- Map.get(state.player_info, guid),
         cast when is_map(cast) <- Map.get(caster.pending, cast_id),
         unit_id when is_integer(unit_id) <- Map.get(cast, :activate_unit) do
      unit_id
    else
      _ -> nil
    end
  end

  # The unit a pending ClientSideInteraction cast is on (the unit it activates, else its target)
  # and its spell, while it still waits for the client's answer; nil otherwise.
  defp pending_interaction(state, guid, cast_id) do
    with %{caster: caster} <- Map.get(state.player_info, guid),
         %{csi: :waiting, spell4: %{id: spell4_id}} = cast <- Map.get(caster.pending, cast_id),
         unit_id when is_integer(unit_id) <-
           Map.get(cast, :activate_unit) || Map.get(cast, :target_id) do
      {unit_id, spell4_id}
    else
      _ -> nil
    end
  end

  # Leaving, and a tester's quest command, wait for the player's save (Zone.PendingSaves).
  @held_calls ~w(leave leave_status leave_for_move leave_visit transfer_out quest_command death_admin)a

  @impl true
  def handle_call(message, from, %{saving: saving} = state)
      when map_size(saving) > 0 and elem(message, 0) in @held_calls and is_map_key(saving, elem(message, 1)),
      do: {:noreply, hold_call(state, elem(message, 1), message, from)}

  # Like :notify_loaded, this cannot reply until :load_spawns returns.
  @impl true
  def handle_call(:await_loaded, _from, state), do: {:reply, :ok, state}

  # A player uses an item whose ItemSpecial casts `request` (BezgelorWorld.Handler.ItemUseHandler):
  # the item special's prerequisite is checked on the player's spell unit, then the
  # cast goes through the normal path (cooldowns, costs, global cooldown). Replies
  # `:started`, `:prerequisite` (nothing cast, nothing sent), `:refused` (the caster
  # sent its ServerSpellCastResult) or `:not_found`.
  @impl true
  def handle_call({:use_item, guid, request, prerequisite_id, unit_extra}, _from, state) do
    {result, state} = cast_inventory_item(state, guid, request, prerequisite_id, unit_extra)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:spec_admin, guid, action, stored_level, claim}, _from, state) do
    case :atomics.compare_exchange(claim, 1, 0, 1) do
      :ok ->
        {reply, state} = SpecHooks.admin(state, guid, action, stored_level)
        {:reply, reply, state}

      2 ->
        {:reply, {:error, :zone_unavailable}, state}
    end
  end

  @impl true
  def handle_call({:enter, entity, character, connection}, from, state),
    do: handle_call({:enter, entity, character, connection, %{}, nil, %{}}, from, state)

  def handle_call({:fall_landed, guid, drop}, _from, state) do
    position =
      case state.entities[guid] do
        %Entity{position: position} -> position
        _ -> {0.0, 0.0, 0.0}
      end

    {:reply, :ok, BezgelorWorld.Zone.FallDamage.landed(state, guid, drop, position, &fall_hit/3)}
  end

  def handle_call({:airborne?, guid}, _from, state),
    do: {:reply, BezgelorWorld.Zone.FallDamage.airborne?(state, guid), state}

  def handle_call({:death_admin, guid, action}, _from, state) do
    kill = fn s ->
      apply_player_damage(s, guid, (s.entities[guid] && s.entities[guid].health) || 0, nil)
    end

    {reply, state} = DeathHooks.admin(state, guid, action, kill, &revive_fraction/4)
    {:reply, reply, state}
  end

  def handle_call({:transfer_out, guid, same_instance?, connection}, from, state) do
    case state.player_info[guid] do
      %{connection: other} when connection != nil and connection != other ->
        {:reply, :stale, state}

      nil when connection != nil ->
        # The player may already be back under the other id.
        if ReturningPlayer.still_here(state, guid),
          do: {:reply, :stale, state},
          else: {:reply, :error, state}

      _ ->
        handle_call({:transfer_out, guid, same_instance?}, from, state)
    end
  end

  def handle_call({:transfer_out, guid, same_instance?}, _from, state) do
    case {Map.get(state.entities, guid), Map.get(state.player_info, guid)} do
      {%Entity{type: :player} = entity, %{caster: _caster, spec: spec} = info} ->
        now = now()
        # Cancelling a charge window can start its cooldown before the handoff.
        state = end_casts_on_leave(state, entity, info, now)
        %{caster: caster} = info = state.player_info[guid]

        spell_state = %{
          captured_at: now,
          cooldowns: Map.filter(caster.cooldowns, fn {_, deadline} -> deadline > now end),
          shared_cooldowns:
            Map.filter(caster.shared_cooldowns, fn {_, {_, deadline}} -> deadline > now end),
          shared_cooldown_resets:
            Map.filter(caster.shared_cooldown_resets, fn {_, deadline} -> deadline > now end),
          cooldown_auras: CooldownModifier.active_effects(Map.get(info, :auras, %{}), guid, now),
          cooldown_windows: CooldownModifier.windows(Map.get(info, :auras, %{}), guid, now),
          charges: caster.charges,
          carried_buffs: carried_buffs(info, now),
          buffs_unread: Map.get(info, :buffs_unread, false),
          public_events: BezgelorWorld.Zone.PublicEvents.joined(state, guid)
        }

        state = duel_hook(state, &DuelHooks.left(&1, guid, :teleport))
        transition = if same_instance?, do: :reload, else: :leave

        {:reply, {:ok, entity, spell_state, spec.active},
         drop_player(state, guid, :disconnect, transition)}

      _ ->
        {:reply, :error, state}
    end
  end

  # The character is still here with a save under way (its connection was lost, or this one asks to enter again): that
  # unit goes first, and it goes when the save is over.
  def handle_call({:enter, _, %{id: id}, _, _, _, _} = message, from, %{saving: saving} = state)
      when map_size(saving) > 0 do
    case Enum.find(saving, fn {guid, _} -> get_in(state.player_info, [guid, :character, Access.key(:id)]) == id end) do
      {guid, _} -> {:noreply, hold_call(state, guid, message, from)}
      nil -> handle_call(put_elem(message, 0, :enter_now), from, state)
    end
  end

  # Answer the login on this PID without displacing its current player.
  def handle_call({:enter, _, %{prepare_login: timer}, _, _, _, _}, _from, state) do
    reply = if Admission.current?(timer), do: :ready, else: {:error, :ability_entry_expired}
    {:reply, reply, state}
  end

  def handle_call({:check_visit, guid, connection, ref}, _from, state) do
    case state.player_info[guid] do
      %{connection: ^connection, map_entry_ref: ^ref} -> {:reply, :present, state}
      _ -> {:reply, :absent, state}
    end
  end

  # The old zone may now commit this entry. We will not check the
  # selection timer again after it has removed the incumbent.
  def handle_call(
        {:enter, _, _, connection, _, _, _, %{handover: true} = guard},
        {connection, _},
        state
      ) do
    reply = if Admission.live?(guard, connection), do: :drain, else: {:error, :login_cancelled}
    {:reply, reply, state}
  end

  def handle_call(
        {:enter, entity, character, connection, cooldowns, ref, spells, guard},
        {connection, _} = from,
        state
      ) do
    if Admission.take?(guard, connection, character.id) do
      request = {:enter, entity, character, connection, cooldowns, ref, spells}
      handle_call({:install_login, request, guard}, from, state)
    else
      {:reply, {:error, :login_cancelled}, state}
    end
  end

  def handle_call(
        {:install_login, {:enter, entity, character, connection, cooldowns, ref, spells}, guard},
        {connection, _} = from,
        state
      ) do
    if guard.zone == self() and :atomics.get(guard.gate, 1) == 1 and
         Process.alive?(connection) and Process.alive?(guard.tracker) do
      check_replacement(state.player_info[entity.guid], connection)
      character = Map.put(character, :login_tracker, {guard.tracker, guard.gate})
      handle_call({:enter, entity, character, connection, cooldowns, ref, spells}, from, state)
    else
      {:reply, {:error, :login_cancelled}, state}
    end
  end

  def handle_call({enter, entity, character, connection, _, _, _} = request, from, state) when enter in [:enter, :enter_now] do
    # The unit the character still has here goes for the new one only when the new one can come in. Else it stays until
    # its own connection ends, and leaves the zone as at any other logout.
    here? = is_map_key(state.player_info, entity.guid) or ReturningPlayer.still_here(state, entity.guid) != nil

    cond do
      # (gave up while the request waited in the queue)
      not Process.alive?(connection) -> {:reply, {:error, :login_cancelled}, state}
      not here? or match?({:ok, _}, stored_progress(character, [])) -> handle_call({:replace_player, request}, from, state)
      true -> {:reply, {:error, :progress_unread}, state}
    end
  end

  def handle_call(
        {:replace_player, {_enter, entity, character, connection, cooldowns, map_entry_ref, spell_state}},
        from,
        state
      ) do
    {login_calls, character} = Map.pop(character, :login_calls)
    {tracker, character} = Map.pop(character, :login_tracker)

    spell_state = buffs_of_standing_unit(state, entity.guid, character, spell_state)

    # A login's come from the database, a world change's from the zone before; from both when a read had failed.
    spell_state =
      case Map.get(spell_state, :stored_buffs, []) do
        none when none in [[], :unread] ->
          spell_state

        stored ->
          Map.update(spell_state, :carried_buffs, CarriedBuffs.stored(stored, now()), fn carried ->
            on = MapSet.new(carried, & &1.spell4_id)
            Enum.reject(CarriedBuffs.stored(stored, now()), &(&1.spell4_id in on)) ++ carried
          end)
      end

    # The character's unit on another connection (one that is lost and not timed out yet, or a second client)
    # goes, for the other players too: a character has one unit in a zone.
    state =
      case ReturningPlayer.still_here(state, entity.guid) do
        nil -> state
        other -> drop_player(state, other, :disconnect, :reload)
      end

    # What the zone kept for the player under the unit id they left with.
    state = state |> handover_done(entity.guid) |> ReturningPlayer.returned(entity.guid)
    # Re-entering (e.g. back to character select and in again on the same
    # connection) replaces the previous registration.
    state = end_casts_on_reenter(state, entity.guid)
    state = drop_player(state, entity.guid, :reenter, :reload)
    # Whatever changed its equipment while it was away is read again.
    BezgelorDb.WornCache.invalidate(Map.get(character, :id))

    # The timer has passed its check. Only now apply the communicator
    # actions sent during login, to the very log the entry hooks will use.
    case stored_progress(character, login_calls || []) do
      {:ok, {path, quests}} ->
        PlayerQuests.report_unread(elem(quests, 0), Map.get(character, :id))
        character = if login_calls, do: Map.put(character, :login_tracker, tracker), else: character
        entry = {entity, character, connection, cooldowns, map_entry_ref, spell_state}
        handle_call({:install_player, entry, path, quests}, from, state)

      # (An entry has the saved log, or is refused.)
      # What the zone keeps for the player is under this id by now (`returned/2`), for their next try.
      {:error, :unavailable} ->
        {:reply, {:error, :progress_unread}, ReturningPlayer.left(state, entity.guid)}
    end
  end

  # The rest of `:enter`, with the player's paths and quests read.
  def handle_call({:install_player, entry, path, {quests, changes}}, _from, state) do
    {entity, character, connection, cooldowns, map_entry_ref, spell_state} = entry
    # (Only a login has one.)
    {tracker, character} = Map.pop(character, :login_tracker)

    others = Map.to_list(state.player_info)
    {spec, spec_spells} = SpecHooks.enter(character)
    now = System.monotonic_time(:millisecond)

    caster = Caster.with_cooldowns(Caster.new(), cooldowns, now)

    caster = %{
      caster
      | cooldowns: Map.merge(caster.cooldowns, Map.get(spell_state, :cooldowns, %{})),
        shared_cooldowns: Map.get(spell_state, :shared_cooldowns, %{}),
        shared_cooldown_resets:
          spell_state
          |> Map.get(:shared_cooldown_resets, %{})
          |> Map.filter(fn {_, deadline} -> deadline > now end)
    }

    equipped = PlayerProperties.equipped_items(character)
    properties = PlayerProperties.for_character(character, equipped)

    # Health from the player's properties (BaseHealth), full on entry, as
    # NexusForever's MaxHealth. The client is sent the properties and health
    # below; ServerEntityCreate only had a placeholder.
    max_health = player_max_health(properties, entity)
    entity = %{entity | health: max_health, max_health: max_health}

    info = %{
      connection: connection,
      map_entry_ref: map_entry_ref,
      # The table has persistent buffs that could not be read: nothing is written over them (`buffs_owner/1`).
      buffs_unread: Map.get(spell_state, :stored_buffs) == :unread,
      monitor: Process.monitor(connection),
      character: character,
      # Base + equipment properties for spell damage, and the default attack
      # (which depends on the equipped weapon); refreshed on re-entry.
      properties: properties,
      default_attack: DefaultAttack.spell4_id(character, equipped),
      # Known abilities, the active Limited Action Set (Spell4Base ids) and the
      # augment spells of its AMPs, for spell prerequisites; `spec` is the
      # character's action sets, tiers, AMPs and stance (Zone.SpecHooks).
      spells:
        Map.merge(
          %{abilities: AbilityPackets.abilities(character, spec_spells.amp_ids)},
          spec_spells
        ),
      spec: spec,
      target: nil,
      # Class resources (Kinetic Energy, ...), from 0 on each entry; the client
      # starts at 0 too.
      vitals: %{},
      caster: caster,
      # While dead: %{guid, position, rotation}; guid is the ghost unit it controls,
      # nil when it stays its corpse (the default, `ghost_unit?/0`).
      ghost: nil,
      # While riding: its mount (BezgelorWorld.Zone.Mounts).
      mount: nil,
      # Spell4 ids an AddSpell effect taught it (the Riding Skill passives), from its collection.
      learned_spells: learned_spells(character),
      # On a taxi flight: the taxi it rides (BezgelorWorld.Zone.TaxiVehicle).
      taxi: nil,
      # Seated in a world vehicle: %{guid, seat_type, seat_position, ride, from, at, drives, boarded_at}
      # (Zone.VehicleSeats; ride: the ref of the timer that ends the ride).
      vehicle: nil,
      # Its vanity pet (BezgelorWorld.Zone.VanityPets), if one is out.
      vanity_pet: nil,
      guid: entity.guid,
      # When it entered (the resource decay clock's start, Vital.decay/5).
      entered_at: System.monotonic_time(:millisecond),
      # The quest log (NexusForever QuestManager), from the quest store.
      quests: quests,
      # Paths, path XP and path missions (PlayerPaths), from the path store.
      path: path
    }

    # A client that just loaded the world (`:arriving`, from the world entry) is left alone
    # for a moment (Zone.Arrival).
    info = if Map.get(character, :arriving), do: Arrival.arrived(info), else: info
    info = hide_uncovered(info, state, entity.guid)

    # Settle elapsed recharge periods just before reporting charges for this visit.
    {caster, recharge_actions} =
      Caster.resume_charges(
        caster,
        Map.get(spell_state, :charges, %{}),
        ability_tiers(info),
        now()
      )

    # Resources that start full and abilities with charges (Zone.PlayerResources).
    {info, resource_packets} = PlayerResources.enter(%{info | caster: caster}, entity.guid)

    info =
      CooldownModifier.restore_windows(info, Map.get(spell_state, :cooldown_windows, %{}), now())

    state = %{
      state
      | entities: Map.put(state.entities, entity.guid, entity),
        spatial_grid: SpatialGrid.insert(state.spatial_grid, entity.guid, entity.position),
        players: MapSet.put(state.players, entity.guid),
        player_info: Map.put(state.player_info, entity.guid, info)
    }

    # A login follows the new connection only once the unit is installed.
    # Entry hooks below publish progress and read its reputation cache.
    # Transfers already have a tracker and direct zone calls have none.
    reply =
      if tracker do
        {pid, gate} = tracker
        Progress.follow_login(pid, connection, gate)
        Progress.send_initial(character.id)
        Progress.attach_zone(character.id, {state.zone_id, state.instance_id}, entity.guid)

        {:ok, map_size(quests.quests),
         changes ++ BezgelorWorld.Quest.Abilities.entry_packets(quests)}
      else
        :ok
      end

    Enum.each(recharge_actions, &perform_spell_action(state, entity.guid, info, &1))
    state = publish_player_count(state)

    # Players see each other zone-wide: describe the newcomer to the others and
    # the others to the newcomer, from their current (authoritative) entities. With a view range
    # set (Zone.PlayerViews) only to those within it.
    state = sync_player_view(state, entity.guid)

    if others != [] and PlayerViews.settings() == nil do
      case player_create_packet(entity, character, info) do
        {:ok, data} ->
          Enum.each(others, fn {_guid, other} ->
            send_player_create(other.connection, entity.guid, character, data)
          end)

        :error ->
          :ok
      end

      Enum.each(others, fn {guid, other} ->
        with %Entity{} = other_entity <- Map.get(state.entities, guid),
             {:ok, data} <- player_create_packet(other_entity, other.character, other) do
          send_player_create(connection, guid, other.character, data)
          introduce_effective_level(connection, guid, other)

          # One already in stealth stays stealthed for the newcomer (the client takes the state
          # from this message, or a create flag, not from the aura).
          if PlayerAuras.stealthed?(other) do
            {:to_all, opcode, bin} = PlayerAuras.stealth_packet(guid, true)
            Connection.send_packet(connection, opcode, bin)
          end

          for {:to_all, opcode, bin} <- PlayerAuras.armor_shown(other, guid),
              do: Connection.send_packet(connection, opcode, bin)
        end
      end)

      # Their mounts and taxis, with them aboard.
      mounts = for {_guid, %{mount: %{} = mount}} <- others, do: Mounts.introduce(mount)
      taxis = for {_guid, %{taxi: %{} = taxi}} <- others, do: TaxiVehicle.introduce(taxi)
      riding = List.flatten(mounts ++ taxis)

      for packet <- riding do
        {:ok, writer} = packet.__struct__.write(packet, PacketWriter.new())

        Connection.send_packet(
          connection,
          packet.__struct__.opcode(),
          PacketWriter.to_binary(writer)
        )
      end

      for {_guid, %{mount: %{} = mount} = other} <- others do
        introduce_vehicle_holds(connection, mount, other)
      end
    end

    send_player_stats(entity, character, properties, connection, true)
    # The client keeps the plane of a Void it left by changing world or logging out
    # (ServerPlaneVisibility): it enters in the world's plane.
    {:to_player, opcode, data} = PlayerAuras.planes_packet(PlayerAuras.planes(info))
    Connection.send_packet(connection, opcode, data)
    DuelHooks.introduce(state, connection)
    state = Loot.introduce(state, entity.guid, connection)
    AppearanceHooks.introduce(state, connection)
    GroupHooks.entered({state.zone_id, state.instance_id}, entity, info, connection)
    SocialHooks.entered({state.zone_id, state.instance_id}, entity, character, connection)
    state = BezgelorWorld.Zone.HousingHooks.entered(state, entity.guid, connection)
    # The live events' plugs its map entry did not send (Zone.LiveEventPlugs).
    state = LiveEventPlugs.entered(state, entity.guid)
    # Entitlement buffs (the 2-Step Verification reward) and the XP bonus they give.
    state = BezgelorWorld.Zone.EntitlementHooks.entered(state, entity.guid)
    # The world auras of a live event and of the zone (Zone.LiveEventAuras, Zone.ZoneAuras), after the
    # entry as the buffs above.
    send(self(), {:live_event_auras, entity.guid})

    # The path episodes of the player's zone (the map entry's ServerChangeWorld
    # cleared the client's).
    # With them, what every change of the quest log credits, credited now: a log saved short
    # of it (a terminal step of a player bound there already, PlayerQuests.credit_bound_terminal)
    # mends.
    state =
      update_quests(state, entity.guid, fn info ->
        {info, paths} = PlayerPaths.entered(info, Map.get(character, :world_zone_id))
        {info, quests} = PlayerQuests.entered(info)
        {info, paths ++ quests}
      end)

    state = PathHooks.entered(state, entity.guid, &script_effect/2)

    deliver(state, entity.guid, resource_packets)
    state = PvpHooks.entered(state, entity.guid, &script_effect/2)

    state =
      ScriptHooks.player_entered(
        state,
        entity.guid,
        Map.get(character, :login, true),
        &script_effect/2
      )

    state = ActivityHooks.entered(state, entity.guid, &script_effect/2)
    # The units the group used up before the player came (`spent_for_group/4`).
    state = Enum.reduce(Map.get(state, :group_units, []), state, &take_from_group(&2, nil, &1))
    # Quest foes the player's log already needs turned (Quest.Foes).
    state = QuestFoes.sync(state, entity.guid)

    # The quest form the log calls for at the place the player entered (Quest.StepForms): put on again
    # on entry, and only where the quest's own step before it is done.
    state = step_forms(state, entity.guid)

    # Standings the client holds as overrides (Progress.ReputationOverrides), at every entry.
    for packet <-
          ReputationOverrides.packets(entity.guid, ReputationCache.get(Map.get(character, :id))),
        do: send_packet_to_player(state, entity.guid, packet)

    # The class's innate passives (stances), right after entry
    # (Spell.AuraEffects: lasting-until-removed auras).
    if Application.get_env(:bezgelor_world, :innate_passives, true) do
      entry_auras = {info.monitor, Map.get(spell_state, :cooldown_auras, %{})}
      send(self(), {:innate_passives, entity.guid, entry_auras})
    end

    # The persistent buffs the player came with (Spell.CarriedBuffs).
    case Map.get(spell_state, :carried_buffs, []) do
      [] ->
        :ok

      carried ->
        kind = BezgelorData.Instances.kind(BezgelorData.Instances.for_world(state.zone_id))
        send(self(), {:carried_buffs, entity.guid, info.monitor, CarriedBuffs.admitted(carried, kind)})
    end

    # The book the client got names every mount: a rented one without a licence goes out of it (Zone.RentedMounts).
    # After the buffs: a licence may have run out while the client loaded.
    rented = Map.get(spell_state, :rented_mounts, [])
    if rented != [], do: send(self(), {:rented_mounts, entity.guid, info.monitor, rented})

    state = rally_on_entry(state, entity.guid, connection)

    Logger.debug(
      "Player #{entity.guid} entered zone #{state.zone_id} (#{MapSet.size(state.players)} players)"
    )

    {:reply, reply, state}
  end

  @impl true
  def handle_call({:leave, guid}, from, state) do
    case handle_call({:leave_for_move, guid}, from, state) do
      {:reply, {:ok, entity, _place}, state} -> {:reply, {:ok, entity}, state}
      other -> other
    end
  end

  def handle_call({:leave_visit, guid, connection, ref, guard}, {caller, _}, state) do
    case state.player_info[guid] do
      %{connection: ^connection, map_entry_ref: ^ref, character: character} ->
        if Admission.take?(guard, caller, character.id) do
          check_replacement(state.player_info[guid], caller)
          # Its persistent buffs go with the login, which read the last write before this unit went.
          buffs = standing_buffs(state.player_info[guid])
          {:reply, _, state} = leave_player(state, guid, :replaced)
          {:reply, {:retired, buffs}, state}
        else
          {:reply, {:error, :login_cancelled}, state}
        end

      _ ->
        {:reply, :absent, state}
    end
  end

  def handle_call({:leave_status, guid, connection, why}, _from, state) do
    case state.player_info[guid] do
      %{connection: other} when other != connection -> {:reply, :error, state}
      _ -> leave_player(state, guid, why)
    end
  end

  def handle_call({:leave_status, guid}, _from, state), do: leave_player(state, guid, :logout)
  def handle_call({:leave_for_move, guid}, _from, state), do: leave_player(state, guid, :move)

  @impl true
  def handle_call({:bar_button, guid, %{target: target} = b}, _from, state) do
    info = Map.get(state.player_info, guid)

    # ponytail: with a bot out and an aura's bar in the same slot the press is read as the bot
    # bar's, whichever the client showed last; keep the shown set per slot if that ever matters.
    with set_id when is_integer(set_id) <-
           shown_bar_set(info, b.set) || shown_bar_set(info, floating_for(info, b.set)),
         {type, spell4_id} when type in [6, 7, 10] and spell4_id > 0 <-
           BezgelorData.Store.action_bar_shortcut(set_id, b.index) do
      request = %{
        spell4_id: BezgelorWorld.Spell.AuraEffects.bar_spell(info[:auras], spell4_id),
        # (the pilot: when the client names the vehicle they fight or fly, or the one that flies them along its route,
        # and for a spell of its bar for "yourself or an ally")
        target_id:
          if(
            (Mounts.vehicle?(info[:mount]) and
               (b.target == info.mount.guid or
                  (spell4_id in Mounts.bar_spells(info.mount) and
                     Caster.self_or_ally_spell?(spell4_id)))) or
              match?(%{guid: ^target}, info[:taxi]),
            do: guid,
            else: target
          ),
        ground_position: b.position,
        client_cast_id: b.client_cast_id,
        bar_button: true
      }

      Logger.info(
        "[ActionBar] #{guid} pressed button #{b.index} of bar #{set_id} (slot #{b.set}): spell4 #{spell4_id}"
      )

      {:noreply, state} = handle_cast({:cast_spell, guid, request}, state)
      {:reply, :cast, state}
    else
      _ ->
        Logger.info(
          "[ActionBar] #{guid} pressed button #{b.index} of slot #{b.set}: no bar shown there"
        )

        {:reply, :none, state}
    end
  end

  def handle_call({:spell_state, guid}, _from, state) do
    reply =
      with %{} = info <- state.player_info[guid] do
        now = now()

        %{
          auras:
            info
            |> Map.get(:auras, %{})
            |> Map.values()
            |> Enum.map(fn a ->
              a
              |> Map.take([
                :effect_unique_id,
                :effect_id,
                :spell4_id,
                :type,
                :cast_id,
                :caster_guid,
                :stacks,
                :cc_state,
                :stealth,
                :interrupt_armor,
                :absorb
              ])
              |> Map.put(
                :remaining_ms,
                if(is_integer(a.expires_at), do: max(a.expires_at - now, 0))
              )
              # (Damage over time carries no kind: `Caster.periodic_tick/3`.)
              |> Map.put(:periodic, if(a[:periodic], do: Map.get(a.periodic, :kind, :damage)))
              |> Map.put(:proc_trigger, if(a[:proc], do: a.proc.trigger))
            end),
          vitals: Map.get(info, :vitals, %{}),
          mobility: Mobility.mobility(info),
          cooldowns: Caster.remaining_cooldowns(info.caster, now),
          interrupt_armor: PlayerAuras.interrupt_armor(info),
          absorb: PlayerResources.absorb_left(info, now),
          pets: info |> Map.get(:pets, %{}) |> Map.keys()
        }
      end

    {:reply, reply, state}
  end

  def handle_call({:clear_auras, guid}, _from, state) do
    case state.player_info[guid] do
      nil ->
        {:reply, :error, state}

      info ->
        count = map_size(Map.get(info, :auras) || %{})
        {:reply, {:ok, count}, clear_player_auras(state, guid)}
    end
  end

  def handle_call(:get_state, _from, state) do
    {:reply, state, state}
  end

  @impl true
  def handle_call({:get_entity, guid}, _from, state) do
    result =
      case Map.get(state.entities, guid) do
        nil -> :error
        entity -> {:ok, entity}
      end

    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_entity_creature_id, guid}, _from, state) do
    result =
      case Map.get(state.entities, guid) do
        nil ->
          :error

        %{type: :creature, creature_id: creature_id} when not is_nil(creature_id) ->
          {:ok, creature_id}

        _ ->
          :error
      end

    {:reply, result, state}
  end

  @impl true
  def handle_call({:update_entity, guid, update_fn}, _from, state) do
    case Map.get(state.entities, guid) do
      nil ->
        {:reply, :error, state}

      entity ->
        updated_entity = update_fn.(entity)
        entities = Map.put(state.entities, guid, updated_entity)

        # Update spatial grid if position changed
        spatial_grid =
          if entity.position != updated_entity.position do
            SpatialGrid.update(state.spatial_grid, guid, updated_entity.position)
          else
            state.spatial_grid
          end

        {:reply, :ok, %{state | entities: entities, spatial_grid: spatial_grid}}
    end
  end

  @impl true
  def handle_call(:sync_player_views, _from, state),
    do: {:reply, :ok, sync_all_player_views(state)}

  @impl true
  def handle_call({:update_entity_position, guid, new_position}, _from, state) do
    case Map.get(state.entities, guid) do
      nil ->
        {:reply, :error, state}

      entity ->
        updated_entity = %{entity | position: new_position}
        entities = Map.put(state.entities, guid, updated_entity)
        spatial_grid = SpatialGrid.update(state.spatial_grid, guid, new_position)
        {:reply, :ok, %{state | entities: entities, spatial_grid: spatial_grid}}
    end
  end

  @impl true
  def handle_call({:entities_in_range, position, radius}, _from, state) do
    # Use spatial grid for O(k) lookup instead of O(n) iteration
    guids = SpatialGrid.entities_in_range(state.spatial_grid, position, radius)

    entities =
      guids
      |> Enum.map(&Map.get(state.entities, &1))
      |> Enum.reject(&is_nil/1)

    {:reply, entities, state}
  end

  @impl true
  def handle_call(:list_players, _from, state) do
    players =
      state.players
      |> MapSet.to_list()
      |> Enum.map(&Map.get(state.entities, &1))
      |> Enum.reject(&is_nil/1)

    {:reply, players, state}
  end

  @impl true
  def handle_call({:spawn_creature, template_id, position}, _from, state) do
    {result, zone_creatures} = Creatures.spawn(state.zone_creatures, template_id, position)
    {:reply, result, %{state | zone_creatures: zone_creatures}}
  end

  def handle_call({:creatures_in_range, position, range, include_dead}, _from, state) do
    {:reply, Creatures.in_range(state.zone_creatures, position, range, include_dead, now()),
     state}
  end

  def handle_call({:creatures_in_view, position, range, include_dead}, _from, state) do
    creatures = Creatures.in_range(state.zone_creatures, position, range, include_dead, now())
    {:reply, Enum.map(creatures, &Creatures.view_state/1), state}
  end

  def handle_call(
        {:view_diff, position, view_range, forget_range, known, hidden, viewer, limit},
        _from,
        state
      ) do
    {entering, leaving} =
      Creatures.view_diff(
        state.zone_creatures,
        position,
        view_range,
        forget_range,
        known,
        hidden,
        now()
      )

    # A viewer in the Void has only the units they share a plane with (BezgelorWorld.Planes): the rest leave their
    # view, theirs alone, and come back with the plane.
    planes = viewer_planes(state, viewer)

    # Filter private units before copying their states to the viewer's connection, and copy only
    # what the view needs (`Creatures.view_state/1`). `hidden` is what the connection knew as it asked: a unit whose gate
    # has kept it from the player since is left out here.
    viewer_info = state.player_info[viewer] || %{}

    entering =
      entering
      |> Enum.filter(fn {guid, unit} ->
        BezgelorProtocol.CreatureView.shown_to?(unit, viewer) and not gated?(viewer_info, guid) and
          not kept_from?(state, viewer, guid) and Planes.shows?(planes, unit)
      end)
      |> nearest_units(position, limit)
      |> Enum.map(fn {guid, unit} ->
        {guid, unit |> Creatures.view_state() |> caught_up(state, unit, limit)}
      end)
      |> with_effects(state, known, limit)

    leaving = leaving ++ out_of_plane(state, planes, known, leaving)

    # The vehicle a player sits in stays in their view: the client keeps the seat until the server
    # unseats them, and sends its exit only while the vehicle is known to it (`release_riders/2`).
    # So does a parked bike that they, or a player they see, ride by now (`keep_ridden/3`).
    leaving =
      case get_in(state.player_info, [viewer, :vehicle]) do
        %{guid: unit_id} -> List.delete(leaving, unit_id)
        _ -> leaving
      end

    {:reply, {entering, keep_ridden(state, viewer, leaving)}, state}
  end

  def handle_call({:get_unit, guid}, _from, state) do
    {:reply, Creatures.unit_state(Creatures.get(state.zone_creatures, guid, now())), state}
  end

  def handle_call({:get_creature, guid}, _from, state) do
    {:reply, Creatures.get(state.zone_creatures, guid, now()), state}
  end

  def handle_call({:hidden_units, guid}, _from, state) do
    info = Map.get(state.player_info, guid) || %{}

    # The other faction's units are out of view from the start, before the quest log sets `gated_units`.
    faction = Map.get(Map.get(info, :character) || %{}, :faction_id)
    limited = VisibilityGates.faction_hidden(Map.get(state, :faction_limited, %{}), faction)
    unseen = info |> unseen_units() |> MapSet.union(limited) |> MapSet.union(RunOver.hidden(state.zone_creatures, info))
    {:reply, unseen, state}
  end

  def handle_call({:damage_creature, guid, attacker_guid, amount}, _from, state) do
    {result, state} = damage_creature_in_zone(state, guid, attacker_guid, amount)
    {:reply, result, state}
  end

  def handle_call({:update_creature, guid, fun}, _from, state) do
    {:reply, :ok, %{state | zone_creatures: Creatures.update(state.zone_creatures, guid, fun)}}
  end

  def handle_call({:duels, :list}, _from, state), do: {:reply, DuelHooks.list(state), state}
  def handle_call({:pvp, :info}, _from, state), do: {:reply, PvpHooks.info(state), state}

  def handle_call({:board_taxi, guid, vehicle, at, by}, _from, state) do
    {reply, state} =
      if System.monotonic_time(:millisecond) <= by,
        do: board_taxi_vehicle(state, guid, vehicle, at),
        else: {:error, state}

    {:reply, reply, state}
  end

  def handle_call({:land_taxi, guid, position, rotation, descent_ms, ground}, _from, state),
    do: {:reply, :ok, land_taxi_vehicle(state, guid, position, rotation, descent_ms, ground)}

  # The chat commands every player can use (BezgelorWorld.Zone.CommandHooks).
  def handle_call({:stuck_start, guid, req}, _from, state) do
    {reply, state} = CommandHooks.stuck_start(state, guid, req)
    {:reply, reply, state}
  end

  def handle_call({:stuck_cancel, guid}, _from, state) do
    if CommandHooks.waiting?(state, guid),
      do: {:reply, :cancelled, CommandHooks.cancel(state, guid, :cancelled)},
      else: {:reply, :none, state}
  end

  def handle_call({:player_position, guid}, _from, state) do
    case state.entities[guid] do
      %Entity{position: position} -> {:reply, position, state}
      _ -> {:reply, nil, state}
    end
  end

  # The snapshot leaves the zone: its unit asks the zone about nearby creatures by a call, instead of
  # carrying a closure over `state.zone_creatures`, which the reply would copy whole into the caller
  # (82 MB in Southern Wilderrun, past a connection's heap limit: #2489).
  def handle_call({:command_snapshot, guid, target_guid, count}, _from, state) do
    reply =
      case CommandHooks.snapshot(state, guid,
             target_guid: target_guid,
             quest_ctx: &quest_ctx/3,
             count: count
           ) do
        {:ok, snap} -> {:ok, put_in(snap.unit[:creature_near?], remote_creature_near(state))}
        other -> other
      end

    {:reply, reply, state}
  end

  def handle_call({:creature_near?, creature_id, position, range}, _from, state),
    do: {:reply, creature_near_fun(state).(creature_id, position, range), state}

  def handle_call({:units_of, creature_id}, _from, state),
    do: {:reply, Creatures.units_of(state.zone_creatures, creature_id), state}

  def handle_call({:quest_command, guid, request}, _from, state) do
    with {:ok, snap} <- CommandHooks.snapshot(state, guid, quest_ctx: &quest_ctx/3),
         %{} = info <- state.player_info[guid] do
      {info, outbound, reply} = BezgelorWorld.Zone.QuestCommands.run(request, snap, info)
      state = update_quests(state, guid, fn _info, _entity -> {info, outbound} end)
      {:reply, {:ok, reply}, state}
    else
      _ -> {:reply, {:error, :not_in_world}, state}
    end
  end

  def handle_call({:trade_probe, guids}, _from, state),
    do: {:reply, TradeHooks.probe(state, guids), state}

  def handle_call({:inspected, guid, by}, _from, state) do
    with %{character: %{id: id} = character} = info when is_integer(id) <- state.player_info[guid],
         %Entity{} = entity <- state.entities[guid],
         %{} = viewer <- state.player_info[by],
         :friendly <-
           BezgelorWorld.Faction.disposition(player_faction(info), player_faction(viewer)) do
      defaults =
        Map.new(@player_properties, &{&1, BezgelorData.Store.unit_property_default(&1)})

      values =
        for {property, _, _} = value <-
              property_values(
                entity,
                character,
                Map.merge(defaults, shown_properties(entity, info))
              ),
            property not in @movement_properties,
            do: value

      {:reply, {:ok, id, values}, state}
    else
      _ -> {:reply, :error, state}
    end
  end

  def handle_call({:activity, request}, _from, state) do
    {reply, state} = ActivityHooks.call(state, request, &script_effect/2)
    {:reply, reply, state}
  end

  # `/c script interrupt` (GM): the target's cast stops as if an interrupt got through its armor, whatever
  # armor it has: the Moment of Opportunity, and a boss script hears it (a Protogames shield breaks).
  def handle_call({:scripts, {:interrupt_target, guid}}, _from, state) do
    with target when is_integer(target) <- get_in(state.player_info, [guid, :target]),
         true <- Map.has_key?(state.zone_creatures.creatures, target) do
      before = Map.get(state.creature_casters, target)
      state = interrupt_creature_cast(state, target)

      if Map.get(state.creature_casters, target) == before,
        do: {:reply, {:error, :not_casting}, state},
        else: {:reply, :ok, state}
    else
      _ -> {:reply, {:error, :no_target}, state}
    end
  end

  def handle_call({:scripts, request}, _from, state) do
    {reply, state} = ScriptHooks.call(state, request, &script_effect/2)
    {:reply, reply, state}
  end

  def handle_call(:loot_list, _from, state), do: {:reply, Loot.list(state), state}

  def handle_call({:loot_gm, guid, {:pinata, amount, mode}}, _from, state) do
    {reply, state} = Loot.gm_pinata(state, guid, amount, mode)
    {:reply, reply, state}
  end

  def handle_call({:housing, request}, _from, state) do
    {reply, state} = BezgelorWorld.Zone.HousingHooks.call(state, request)
    {:reply, reply, state}
  end

  def handle_call(:path_summary, _from, state), do: {:reply, PathHooks.summary(state), state}

  # A player's path state for the portal, and admin mission changes (online characters).
  def handle_call({:path_admin, character_id, request}, _from, state) do
    case Enum.find(state.player_info, fn {_g, i} -> Map.get(i.character, :id) == character_id end) do
      nil ->
        {:reply, {:error, :not_here}, state}

      {guid, info} ->
        case request do
          :state ->
            {:reply, {:ok, info.path}, state}

          other ->
            state = update_quests(state, guid, &PlayerPaths.request(&1, other))
            {:reply, {:ok, get_in(state.player_info, [guid, :path])}, state}
        end
    end
  end

  def handle_call({:duels, {:end, id}}, _from, state) do
    {result, state} =
      with_duel_result(state, &DuelHooks.gm_end(&1, id))

    {:reply, result, state}
  end

  @impl true
  def handle_call(:player_count, _from, state) do
    {:reply, MapSet.size(state.players), state}
  end

  @impl true
  def handle_call({:carried_point, creature_id, point}, _from, state) do
    reply =
      Enum.find_value(Map.get(state, :platforms) || %{}, :error, fn {guid, platform} ->
        case state.zone_creatures.creatures[guid] do
          %{entity: %{creature_id: ^creature_id}} ->
            %{position: position, turned: turned} =
              BezgelorWorld.Zone.Platforms.carried(platform, now(), point)

            {:ok, position, turned}

          _ ->
            nil
        end
      end)

    {:reply, reply, state}
  end

  def handle_call({:platform_to_world, unit_id, relative}, _from, state) do
    reply =
      cond do
        lift = Lifts.get(state, unit_id) ->
          {:ok, Lifts.to_world(lift, now(), relative)}

        platform = BezgelorWorld.Zone.Platforms.get(state, unit_id) ->
          {:ok, BezgelorWorld.Zone.Platforms.to_world(platform, now(), relative)}

        carrier = BezgelorWorld.Zone.Platforms.carrier(state, unit_id) ->
          {:ok, BezgelorWorld.Zone.Platforms.carrier_to_world(carrier, now(), relative)}

        true ->
          BezgelorWorld.Zone.Platforms.still_to_world(state, unit_id, relative)
      end

    {:reply, reply, state}
  end

  def handle_call(:info, _from, state) do
    info = %{
      zone_id: state.zone_id,
      instance_id: state.instance_id,
      zone_name: Map.get(state.zone_data, :name, "Unknown"),
      player_count: MapSet.size(state.players),
      creature_count: MapSet.size(state.creatures) + Creatures.count(state.zone_creatures),
      total_entities: map_size(state.entities)
    }

    {:reply, Map.merge(info, BezgelorWorld.Zone.InstanceHooks.info(state)), state}
  end

  # The global cooldown a queued cast was waiting for ended.
  @impl true
  def handle_info({:recheck_hidden, guid}, state), do: {:noreply, refresh_hidden(state, guid)}

  # A player on a moving platform shown again to one viewer (`introduce_player_to/3`), or to all who see it (it got
  # on: `handle_cast({:player_platform, ...})`), while it still stands on it.
  def handle_info({:show_rider, guid, viewer}, state) do
    with {_, _} = place <- BezgelorWorld.Zone.Platforms.standing_on(state, guid),
         true <- MapSet.member?(PlayerViews.seen(player_views(state), viewer), guid),
         %{connection: connection} <- state.player_info[viewer] do
      Connection.send_packet(connection, :server_entity_command, rider_command(guid, place))
    end

    {:noreply, state}
  end

  def handle_info({:show_rider, guid}, state) do
    with {_, _} = place <- BezgelorWorld.Zone.Platforms.standing_on(state, guid),
         do: send_near_player(state, guid, :server_entity_command, rider_command(guid, place), guid)

    {:noreply, state}
  end

  # A platform of a round has stood long enough at the end of a spline (`Zone.Platforms`).
  def handle_info({:platform_leaves, guid}, state),
    do: {:noreply, BezgelorWorld.Zone.Platforms.leave(state, guid, now())}

  # A platform's leave spell, due now (`handle_cast({:player_platform, ...})`): only for a player still in the zone,
  # not back on a platform and not carried off it by a script (`carry/4`'s `off_platform`).
  def handle_info({:platform_leave_spell, guid, spell4_id}, state) do
    case state.player_info do
      %{^guid => %{no_leave_spell: true}} ->
        {:noreply, update_in(state.player_info[guid], &Map.delete(&1, :no_leave_spell))}

      %{^guid => info} ->
        if Map.get(info, :fall_platform, false),
          do: {:noreply, state},
          else:
            {:noreply,
             script_effect(
               state,
               {:player_cast, guid,
                %{spell4_id: spell4_id, target_id: guid, user_initiated: false}}
             )}

      _ ->
        {:noreply, state}
    end
  end

  # The wreck of a destroyed vehicle goes (`clear_wreck_later/1`).
  def handle_info({:clear_wreck, vehicle}, state) do
    send_packet_to_players(state, %ServerEntityDestroy{guid: vehicle})
    {:noreply, state}
  end

  # No change of the player's position since `stamp`: it stands still again (Spell.EsperProcs).
  def handle_info({:player_still, guid, stamp}, state) do
    case get_in(state.player_info, [guid, :moved_at]) do
      ^stamp -> {:noreply, fire_player_procs(state, guid, :stopped, nil)}
      _ -> {:noreply, state}
    end
  end

  # The visual of a unit's use is over: the rest of the group sees the unit no more (`spent_for_group/4`).
  def handle_info({:take_from_group, guid, unit_id}, state),
    do: {:noreply, take_from_group(state, guid, unit_id)}

  # Removing the target sooner would stop its attached spell visual on that client.
  def handle_info({:hide_spent_after_visual, guid, unit_id, connection, incarnation}, state) do
    with %{connection: ^connection} <- state.player_info[guid],
         %{incarnation: ^incarnation} <- Creatures.get(state.zone_creatures, unit_id, now()) do
      state = update_in(state.player_info[guid], &Map.delete(&1, :used_look))
      {:noreply, state |> hide_spent_unit(guid, unit_id) |> hide_gated_unit(guid, unit_id)}
    else
      _ -> {:noreply, state}
    end
  end

  # A step that came too soon after the last look at the player's hidden units (`nudge_hidden/2`).
  def handle_info({:nudge_hidden, guid}, state) do
    case Map.get(state.player_info, guid) do
      %{} = info ->
        state = put_in(state.player_info[guid], Map.delete(info, :hidden_nudge_due))
        {:noreply, refresh_hidden(state, guid)}

      nil ->
        {:noreply, state}
    end
  end

  # Finish this mode 2 hold with the original killing blow's attribution.
  def handle_info({:delayed_death, guid, ref}, state) do
    case {state.player_info[guid], state.entities[guid]} do
      {%{pending_death: {^ref, attacker, source}, ghost: nil} = info, %Entity{health: health}}
      when is_integer(health) and health > 0 ->
        info = info |> Map.drop([:pending_death, :death_held_until]) |> Map.put(:death_due, true)
        state = put_in(state.player_info[guid], info)
        # (their own death, also in a vehicle they have boarded since)
        state =
          if BezgelorWorld.GodMode.on?(guid),
            do: state,
            else: apply_player_damage(state, guid, health, attacker, 0, source)

        {:noreply,
         update_in(state.player_info[guid], fn
           nil -> nil
           info -> Map.delete(info, :death_due)
         end)}

      {%{pending_death: {^ref, _, _}} = info, _} ->
        {:noreply,
         put_in(state.player_info[guid], Map.drop(info, [:pending_death, :death_held_until]))}

      _ ->
        {:noreply, state}
    end
  end

  # The end of a pet's mode 2 hold (`hold_pet_death/3`); a pet dismissed meanwhile is gone.
  def handle_info({:delayed_pet_death, guid, ref}, state) do
    case Creatures.get(state.zone_creatures, guid, now()) do
      %{pending_death: %{ref: ^ref} = pending} ->
        {:noreply, finish_pet_death(state, guid, pending)}

      _ ->
        {:noreply, state}
    end
  end

  # A pet's life is over (`DesignedLinks.life_end_ms/1`): it dies, by nobody's hand.
  def handle_info({:pet_life_end, guid}, state) do
    with owner when is_integer(owner) <- Pets.owner(state, guid),
         %{ai: %{state: ai_state}} when ai_state != :dead <-
           Creatures.get(state.zone_creatures, guid, now()),
         {:dies, state} <- hold_pet_death(state, guid, nil) do
      {:noreply, pet_dies_alone(state, guid)}
    else
      {:held, state} -> {:noreply, state}
      _ -> {:noreply, state}
    end
  end

  # A discovery's stash goes when its time is up, unless it was opened (Zone.Discoveries).
  def handle_info({:discovery_stash_expired, stash}, state),
    do: {:noreply, remove_discovery_stash(state, stash)}

  # A freed captive's cheer is over (`passed_unit_spent/5`).
  def handle_info({:captive_freed, guid, captive_id, traps}, state),
    do: {:noreply, captive_freed(state, guid, captive_id, traps)}

  def handle_info({:tremor_ridge_escape, guid, captive, escape}, state) do
    state =
      if get_in(state.player_info, [guid, :tremor_ridge_escapes, captive]) == escape do
        update_in(state.player_info[guid].tremor_ridge_escapes, &Map.delete(&1, captive))
        |> refresh_gates(guid)
      else
        state
      end

    {:noreply, state}
  end

  # The look of a unit done for a checklist has played: its bit goes to the hidden tally (`tally_later/3`).
  def handle_info({:quest_tally, guid}, state),
    do: {:noreply, update_quests(state, guid, &PlayerQuests.tally/1)}

  # A done unit's look has played (`hide_spent_unit/4`, `show_gate_changes/5`): it goes if it is
  # still spent, or still out by its gate.
  def handle_info({:done_look_over, guid, unit_id}, state),
    do:
      {:noreply,
       state
       |> clear_thaw(guid, unit_id)
       |> hide_spent_unit(guid, unit_id, true)
       |> hide_gated_unit(guid, unit_id)}

  def handle_info({:spell_queued, guid, channel}, state) do
    now = System.monotonic_time(:millisecond)

    {:noreply,
     update_caster(state, guid, fn caster, unit ->
       Caster.cast_queued(caster, channel, unit, now, spell_world(state))
     end)}
  end

  # A held ability key (`hold_cast/3`): press the last key held again, and again after
  # `@held_repeat_ms`. The repeats go the way of any press (ignored while the spell is
  # still cast, queued behind the global cooldown, the next tap of a RapidTap spell), but
  # a refused one is not reported to the client: the first press was. A repeat waits
  # while another of the player's casts is under way or a press of the player's own is
  # queued (`Caster.held_repeat_waits?/3`), so a click or a second key is not undone by
  # it. Riding (a mount, a taxi, a vehicle seat) or dying ends the hold: a repeat would
  # cast from the saddle, or right after resurrection.
  @impl true
  def handle_info({:held_cast, guid, token}, state) do
    case state.player_info do
      %{^guid => %{held_cast: %{token: ^token, keys: [request | _]}} = info} ->
        if riding_or_dead?(info) do
          {:noreply, let_go_held_keys(state, guid)}
        else
          now = System.monotonic_time(:millisecond)
          # The press named the target of its moment; a repeat aims at the player's target of
          # its own (ClientEntitySelect), or the press's when none is selected.
          request =
            request
            |> Map.put(:held_resend, true)
            |> Map.put(:target_id, Map.get(info, :target) || request.target_id)

          # (a repeat waits for a flight to end, as a press does)
          state =
            if in_flight?(state, guid, now) or
                 Caster.held_repeat_waits?(info.caster, request.spell4_base_id, now),
               do: state,
               else:
                 update_caster(state, guid, fn caster, unit, info ->
                   {caster, actions} =
                     traced_cast(state, caster, SpecHooks.with_tier(request, info), unit, now)

                   {caster,
                    Enum.reject(actions, &match?({:to_caster, :server_spell_cast_result, _}, &1))}
                 end)

          Process.send_after(self(), {:held_cast, guid, token}, @held_repeat_ms)
          {:noreply, state}
        end

      _ ->
        {:noreply, state}
    end
  end

  # A threshold spell's window may have expired.
  @impl true
  def handle_info({:spell_threshold, guid, spell4_id}, state) do
    now = System.monotonic_time(:millisecond)

    {:noreply,
     update_caster(state, guid, fn caster, unit ->
       Caster.threshold_expired(caster, spell4_id, unit, now)
     end)}
  end

  # A ghost gets another chance to recharge a second later. Ignore timers from
  # before a full refill or from a previous visit to this instance.
  @recharge_retry_ms 1000

  @impl true
  def handle_info({:spell_recharge, guid, base, visit_ref, recharge_ref} = message, state) do
    case Map.get(state.player_info, guid) do
      %{
        monitor: ^visit_ref,
        caster: %Caster{charges: %{^base => %{recharge_ref: ^recharge_ref}}}
      } = info ->
        if info.ghost != nil do
          Process.send_after(self(), message, @recharge_retry_ms)
          {:noreply, state}
        else
          now = System.monotonic_time(:millisecond)

          {:noreply,
           update_caster(state, guid, fn caster, unit ->
             Caster.recharge(caster, base, now, ability_tiers(info), unit)
           end)}
        end

      _ ->
        {:noreply, state}
    end
  end

  # A cast's cast time elapsed.
  @impl true
  def handle_info({:spell_execute, guid, cast_id}, state) do
    now = System.monotonic_time(:millisecond)

    execute = fn state ->
      update_caster(state, guid, fn caster, unit ->
        Caster.execute(caster, cast_id, unit, now, spell_world(state))
      end)
    end

    case state.player_info[guid] do
      %{caster: %{pending: %{^cast_id => %{spell4: %{id: @horn}}}}} ->
        # Share one live query between the cone and the 12 m awakening circle for this pulse.
        # TelegraphDamage 2520 reaches 13 m with a 1 m offset, plus Caster's 20 m search margin.
        state = state |> horn_area(guid, 35.0) |> execute.()
        {:noreply, Map.delete(state, :horn_area)}

      _ ->
        {:noreply, execute.(state)}
    end
  end

  # The player's bags could not be read when a spell gave them something: now.
  def handle_info({:give_item, guid, action}, state), do: {:noreply, apply_state_action(state, guid, action)}

  # The player's bags could not be read when they changed (PlayerQuests): count them now.
  def handle_info({:recount_items, guid}, state),
    do: handle_cast({:quest_event, guid, {:items_changed, :all}}, state)

  # A cast's effects ran their course: ServerSpellFinish once its auras are gone (Zone.SpellFinish).
  def handle_info({:spell_finish, guid, cast_id}, state),
    do:
      {:noreply,
       update_finishing_caster(
         state,
         guid,
         &BezgelorWorld.Zone.SpellFinish.due(state, &1, guid, cast_id)
       )}

  # A duel is over: the quest's form that waited for its end (`sync_step_forms/4`).
  def handle_info({:step_forms, guid}, state), do: {:noreply, step_forms(state, guid)}

  # A quest's form ridden out of its place goes now, unless its player came back (`form_leaving/3`).
  def handle_info({:step_form_leaves, guid, mark}, state) do
    case state.player_info[guid] do
      %{form_leaving: ^mark, mount: mount} = info ->
        state = put_in(state.player_info[guid], Map.delete(info, :form_leaving))

        # (a step back in that no zone report has told of counts too)
        back? =
          with %Entity{position: position} <- state.entities[guid],
               place = step_form_place(state, info, position),
               do: MapSet.size(BezgelorWorld.Quest.StepForms.wanted(info[:quests], place)) > 0

        {:noreply, if(Mounts.form?(mount) and back? != true, do: dismount_player(state, guid), else: state)}

      _ ->
        {:noreply, state}
    end
  end

  # A player's delayed Proxy (Spell.Caster `{:delayed_cast, ...}`): cast from where the player
  # is now (Leap's landing). A player who left or logged out meanwhile casts nothing; nor does one who is dead, whose
  # parent cast still finishes. A returning player can have the same guid, but has a new monitor.
  # Remove an old shot's field unit without touching the new visit's caster.
  def handle_info({:spell_delayed_cast, guid, visit_ref, request}, state) do
    now = System.monotonic_time(:millisecond)
    spell4 = Map.get(request, :spell4_id) || Map.get(request, :spell4_base_id)

    Logger.debug(
      "[Cast] #{guid} delayed proxy #{spell4} (parent #{Map.get(request, :parent_spell4_id)})",
      zone_id: state.zone_id
    )

    :telemetry.execute([:bezgelor, :spell, :delayed_proxy], %{count: 1}, %{
      spell4_id: spell4,
      parent_spell4_id: Map.get(request, :parent_spell4_id)
    })

    case {state.player_info[guid], request} do
      {%{monitor: ^visit_ref} = info, _} ->
        # The same player may have boarded a different drone before a flight's timer fires.
        if info.ghost != nil or
             Map.get(request, :ride) not in [nil, get_in(info, [:mount, :guid])] do
          {:noreply, update_finishing_caster(state, guid, &Caster.drop_delayed(&1, request))}
        else
          {:noreply, update_caster(state, guid, &Caster.cast(&1, request, &2, now))}
        end

      {_, %{places_field_unit: true, field_unit: %{guid: unit}}} ->
        {:noreply, despawn_field_unit(state, unit)}

      # (a Fusion Probe whose Medic left goes when it would have detonated: Spell.FusionProbe)
      {_, %{probe: unit}} ->
        {:noreply, despawn_field_unit(state, unit)}

      _ ->
        {:noreply, state}
    end
  end

  # A player's missile reached its target (Spell.Caster `{:impact, ...}`): the hit lands now on a
  # target still in the zone and alive (the client shows it on a unit it still has, 0x1405d79f0;
  # a dead one takes nothing, designed). A caster who left the zone lands nothing. A targeted hit
  # the terrain now keeps from its target does not land (`impact_actions/5`).
  def handle_info({:spell_impact, guid, target, landed, blocked}, state),
    do: handle_info({:spell_impact, guid, target, landed, blocked, nil}, state)

  def handle_info({:spell_impact, guid, target, landed, blocked, ride}, state),
    do: handle_info({:spell_impact, guid, target, landed, blocked, ride, get_in(state.player_info, [guid, :monitor])}, state)

  # (`visit`: the caster's monitor as the hit set out. One who left and came back has another, and none of the casts.)
  def handle_info({:spell_impact, guid, target, landed, blocked, ride, visit}, state) do
    {state, actions} = take_closing_row(state, landed)

    state =
      with true <- actions != nil and impact_target?(state, target),
           %{} = info <- Map.get(state.player_info, guid) do
        actions = if info.monitor == visit, do: actions, else: Caster.landing_results(:gone, actions)

        landed =
          state |> impact_actions(guid, target, actions, blocked) |> still_piloting(info, ride)

        {state_actions, actions} = Enum.split_with(landed, &state_action?/1)
        Enum.each(actions, &perform_spell_action(state, guid, info, &1))
        Enum.reduce(state_actions, state, &apply_state_action(&2, guid, &1))
      else
        _ -> state
      end

    {:noreply, complete_impact_results(state, guid, landed, &update_finishing_caster/3)}
  end

  # A creature's missile reached its target: as for a player's, from a creature still in the zone.
  def handle_info({:creature_spell_impact, guid, target, landed, blocked}, state) do
    {state, actions} = take_closing_row(state, landed)

    state =
      if actions != nil and impact_target?(state, target) and
           is_map_key(state.zone_creatures.creatures, guid) do
        actions = impact_actions(state, guid, target, actions, blocked)
        perform_creature_actions(state, guid, actions)
      else
        state
      end

    {:noreply, complete_impact_results(state, guid, landed, &update_creature_caster/3)}
  end

  # The lasting spells of a player's action sets: the augment spells of the
  # active set's AMPs and the chosen stance's passive (Class
  # spell4IdInnateAbilityPassive00..02: the Stalker's Nano Skin, the
  # Engineer's Eradicate mode). Designed: NexusForever casts none; the client
  # shows them as passive buffs (Zone.SpecHooks).
  # The spells of its rune set bonuses go on with them (BezgelorWorld.EquipmentRefresh).
  def handle_info({:innate_passives, guid, {visit, _} = entry}, state) do
    case state.player_info[guid] do
      %{monitor: ^visit} ->
        {:noreply,
         state
         |> SpecHooks.entered(guid, entry)
         |> BezgelorWorld.EquipmentRefresh.sync_set_spells(guid, nil, entry)}

      _ ->
        {:noreply, state}
    end
  end

  # Spells leaving and joining a player's action sets (SpecHooks).
  def handle_info({:spec_auras, guid, remove, cast}, state),
    do: {:noreply, apply_spec_auras(state, guid, remove, cast)}

  def handle_info({:spec_auras, guid, remove, cast, {visit, cooldown_auras}}, state) do
    case state.player_info[guid] do
      %{monitor: ^visit} ->
        {:noreply, apply_spec_auras(state, guid, remove, cast, cooldown_auras)}

      _ ->
        {:noreply, state}
    end
  end

  def handle_info({:live_event_auras, guid}, state),
    do: {:noreply, state |> live_event_auras(guid) |> zone_auras(guid)}

  def handle_info({:player_woke, guid}, state),
    do: {:noreply, state |> step_forms(guid) |> ScriptHooks.player_woke(guid, &script_effect/2)}

  # The persistent buffs a player came with through a change of world, for the time each has left.
  def handle_info({:carried_buffs, guid, visit, carried}, state) do
    case state.player_info[guid] do
      %{monitor: ^visit} ->
        # Written down is what came, and a second later what is on: a buff may be refused here.
        now = now()
        CarriedBuffs.store(buffs_owner(state.player_info[guid]), CarriedBuffs.long(carried, now), now)
        Process.send_after(self(), {:carried_buffs_on, guid, visit}, 1_000)
        {:noreply, Enum.reduce(carried, state, &put_carried(&2, guid, &1, now))}

      _ -> {:noreply, state}
    end
  end

  def handle_info({:rented_mounts, guid, visit, mounts}, state) do
    info = state.player_info[guid]
    if match?(%{monitor: ^visit}, info), do: RentedMounts.entered(info, mounts)
    {:noreply, state}
  end

  def handle_info({:carried_buffs_on, guid, visit}, state) do
    if match?(%{monitor: ^visit}, state.player_info[guid]), do: write_buffs(state, guid)
    {:noreply, state}
  end

  # Creature AI: combat every tick, idle movement and aggro every @idle_ticks.
  # The message carries the monotonic microsecond it was due at: the tick's
  # lateness (start minus due) is the time it waited in the mailbox behind
  # other work, which the tick's own duration does not show. One clock read.
  def handle_info({:creature_tick, n, due_us}, state) do
    started_us = System.monotonic_time(:microsecond)

    # The first @warm_ticks ticks of a zone add no lateness sample (see @warm_ticks).
    lateness_us = if n < @warm_ticks, do: nil, else: started_us - due_us

    Observe.zone_tick(state, lateness_us, fn ->
      handle_info({:creature_tick_run, n, started_us}, state)
    end)
  end

  # The old form (tests send it): it ticks, with the lateness unknown.
  def handle_info({:creature_tick, n}, state),
    do:
      Observe.zone_tick(state, fn ->
        handle_info({:creature_tick_run, n, System.monotonic_time(:microsecond)}, state)
      end)

  def handle_info({:creature_tick_run, n, started_us}, state) do
    # Re-armed at the start of the tick, as before; due one period after this start.
    Process.send_after(
      self(),
      {:creature_tick, n + 1, started_us + @creature_tick_us},
      @creature_tick_ms
    )

    # An empty, quiet zone rests between its idle ticks (Zone.EmptyZone).
    if EmptyZone.rest?(state, n),
      do: {:noreply, state},
      else: run_creature_tick(n, started_us, state)
  end

  # The Endurance step, due at monotonic millisecond `due`: the players whose sprint meter is
  # refilling gain @endurance_tick_ms of it. The next step is due one period after this one was
  # (not after it ran), so the steps keep their rate; a step that is a whole period late is not
  # made up. With nobody left refilling the timer stops, until the creature tick starts it again.
  def handle_info({:endurance_tick, due}, state) do
    {state, more?} = regenerate_endurance(state)

    if more? do
      next = max(due + @endurance_tick_ms, now())
      Process.send_after(self(), {:endurance_tick, next}, next, abs: true)
      {:noreply, state}
    else
      {:noreply, Map.put(state, :endurance_tick, false)}
    end
  end

  # A Warrior's Kinetic Energy takes its next drain step (`arm_kinetic_step/3`). A gain since it was
  # armed moves the step back: nothing drains, and it is armed again for the new time.
  def handle_info({:kinetic_step, guid, due}, state) do
    case state.player_info[guid] do
      %{kinetic_step: ^due} = info ->
        info = Map.delete(info, :kinetic_step)
        {:noreply, state |> put_in([Access.key(:player_info), guid], info) |> kinetic_step(guid, info, now())}

      _ ->
        {:noreply, state}
    end
  end

  # A creature's cast time elapsed.
  def handle_info({:creature_spell_execute, guid, cast_id}, state) do
    now = now()
    state = stop_unseen_hazard(state, guid)

    {:noreply,
     update_creature_caster(
       state,
       guid,
       &Caster.execute(&1, cast_id, &2, now, spell_world(state))
     )}
  end

  # A creature's cast's effects ran their course (Zone.SpellFinish).
  def handle_info({:creature_spell_finish, guid, cast_id}, state),
    do:
      {:noreply,
       update_creature_caster(state, guid, fn caster, _unit ->
         BezgelorWorld.Zone.SpellFinish.due(state, caster, guid, cast_id)
       end)}

  # ... and its delay elapsed: the proxied spell is cast (if the creature is still there). An ore
  # wurm's ProxyLinearAE point is cast by a helper standing at the point, shown to the players
  # first, so the client draws its circle there (Zone.OreWurms.spew_helper/3).
  def handle_info({:creature_delayed_cast, guid, %{proxy_point: _} = request}, state) do
    now = now()

    case BezgelorWorld.Zone.OreWurms.spew_helper(state, guid, request) do
      {state, helper, point} ->
        introduce_creature(state, helper)

        request =
          request
          |> Map.drop([:proxy_point, :parent_cast_id])
          |> Map.put(:ground_position, point)

        {:noreply, update_creature_caster(state, helper, &Caster.cast(&1, request, &2, now))}

      nil ->
        {:noreply, update_creature_caster(state, guid, &Caster.cast(&1, request, &2, now))}
    end
  end

  # A creature that died, gave up the fight (evading) or has reset since does not start it, nor does one that is
  # already in its next fight.
  def handle_info({:creature_delayed_cast, guid, request}, state) do
    now = now()
    {fight, request} = Map.pop(request, :fight)
    fight_over? = fight != nil and fight != current_fight(state, guid)

    {:noreply,
     update_creature_caster(state, guid, fn caster, unit ->
       if fight_over? or not unit.alive? or unit.evading?,
         do: Caster.drop_delayed(caster, request),
         else: Caster.cast(caster, request, unit, now)
     end)}
  end

  # A pet's buff left its owner (Zone.Pets): the owner's client is told what the properties are now.
  def handle_info({:pet_buff_ended, guid, properties}, state) do
    Enum.each(properties, &send_modified_property(state, guid, &1))
    # The Diminisherbot's Boost: health above the lowered maximum comes down to it.
    {:noreply, if(7 in properties, do: aura_max_health(state, guid), else: state)}
  end

  # A unit of a kill cluster comes back with the others of it (Zone.KillClusters).
  def handle_info({:respawn_creature, guid}, state) do
    case KillClusters.hold_respawn(state, guid) do
      nil -> {:noreply, respawn_creature(state, guid)}
      held -> {:noreply, held}
    end
  end

  # How long a due DespawnUnit waits at most for the unit's own casts to end, and how often it
  # looks (`despawn_after_casts/4`).
  @despawn_cast_wait_ms 5_000
  @despawn_recheck_ms 100

  # A while after its last heal a unit there to be healed is wounded again (`Creatures.heal/3`).
  def handle_info({:wounded_again, guid, ref}, state),
    do:
      {:noreply,
       %{state | zone_creatures: Creatures.wounded_again(state.zone_creatures, guid, ref)}}

  # The timers of SetBusy and DespawnUnit (Spell.UnitEffects): they apply to the life they were
  # set in, never to the creature's next incarnation.
  def handle_info({:clear_busy, guid, incarnation}, state) do
    case Creatures.get(state.zone_creatures, guid, now()) do
      %{incarnation: ^incarnation} ->
        {:noreply,
         %{state | zone_creatures: Creatures.set_busy(state.zone_creatures, guid, false)}}

      %{} = creature when incarnation == 0 and not is_map_key(creature, :incarnation) ->
        {:noreply,
         %{state | zone_creatures: Creatures.set_busy(state.zone_creatures, guid, false)}}

      _ ->
        {:noreply, state}
    end
  end

  def handle_info({:despawn_unit, guid, incarnation}, state),
    do: handle_info({:despawn_unit, guid, incarnation, now() + @despawn_cast_wait_ms}, state)

  def handle_info({:despawn_unit, guid, incarnation, deadline}, state) do
    case Creatures.get(state.zone_creatures, guid, now()) do
      %{} = creature ->
        if Map.get(creature, :incarnation, 0) == incarnation,
          do: {:noreply, despawn_after_casts(state, guid, incarnation, deadline)},
          else: {:noreply, state}

      nil ->
        {:noreply, state}
    end
  end

  # A field unit's longest stay is up (Spell.FieldUnit.max_lifetime_ms/0): its cast's end was missed.
  def handle_info({:despawn_field_unit, guid}, state),
    do: {:noreply, despawn_field_unit(state, guid)}

  # A corpse's time is up (Zone.Creatures.despawn_corpse/2).
  def handle_info({:despawn_corpse, guid}, state) do
    state = release_riders(state, guid)
    {:noreply, %{state | zone_creatures: Creatures.despawn_corpse(state.zone_creatures, guid)}}
  end

  # A unit is back in its own look: its lasting effects again (Zone.Creatures.show_lasting_effects/2).
  def handle_info({:lasting_effects, guid}, state) do
    Creatures.show_lasting_effects(state.zone_creatures, guid)
    {:noreply, state}
  end

  # The writer's answer to a player's save (Zone.PendingSaves).
  def handle_info({:saved, guid, ref, answer}, state),
    do: {:noreply, PendingSaves.saved(state, guid, ref, answer)}

  def handle_info({:check_save, guid, ref, character_id}, state),
    do: {:noreply, PendingSaves.check(state, guid, ref, character_id)}

  # A player's connection died without calling leave/2.
  def handle_info({:DOWN, ref, :process, _pid, _reason} = message, state) do
    case Enum.find(state.player_info, fn {_guid, info} -> info.monitor == ref end) do
      # The player goes once what they handed in is stored, with what they earned meanwhile.
      {guid, _info} when is_map_key(state.saving, guid) ->
        {:noreply,
         PendingSaves.hold(state, guid, fn state ->
           {:noreply, state} = handle_info(message, state)
           state
         end)}

      {guid, _info} ->
        Logger.debug("Player #{guid} connection went down; removing from zone #{state.zone_id}")
        state = ScriptHooks.player_logout(state, guid, &script_effect/2)
        carried_buffs(state.player_info[guid], now())
        {:noreply, drop_player(state, guid, :disconnect, :logout)}

      nil ->
        {:noreply, handover_failed(state, ref)}
    end
  end

  def handle_info({:duel_timer, id, kind}, state),
    do: {:noreply, duel_hook(state, &DuelHooks.timer(&1, id, kind))}

  def handle_info({:pvp, :wave}, state), do: {:noreply, PvpHooks.wave(state, &script_effect/2)}

  def handle_info({:pvp, {:respawn, cid}}, state),
    do: {:noreply, PvpHooks.respawn_timer(state, cid, &script_effect/2)}

  def handle_info({:script_timer, key, name, token, data}, state),
    do: {:noreply, ScriptHooks.timer(state, key, name, token, data, &script_effect/2)}

  # (A caster who has died, left or got off or on a ride since signals nothing.)
  def handle_info({:area_signal, guid, ride, spell4_id, signals}, state) do
    with %{health: health} when health > 0 <- state.entities[guid],
         ^ride <- get_in(state.player_info, [guid, :mount, :guid]) do
      {:noreply, ScriptHooks.area_signal(state, guid, spell4_id, signals, &script_effect/2)}
    else
      _ -> {:noreply, state}
    end
  end

  # The wear held back for a dash's end (`Zone.RunOver.hit/5`) is due, if they still ride that vehicle.
  def handle_info({:worn_out, guid, ride, wear}, state) do
    if rides_as_mount?(state.player_info[guid], ride),
      do: {:noreply, state |> RunOver.dash_over(guid) |> script_effect({:player_cast, guid, wear})},
      else: {:noreply, state}
  end

  def handle_info(:scripts_reloaded, state),
    do: {:noreply, ScriptHooks.reloaded(state, &script_effect/2)}

  # Public events and challenges (BezgelorWorld.Zone.ActivityHooks).
  def handle_info(:activity_tick, state),
    do: {:noreply, ActivityHooks.tick(state, &script_effect/2)}

  def handle_info({:stuck_fire, guid, token}, state),
    do: {:noreply, CommandHooks.stuck_fire(state, guid, token)}

  def handle_info({:housing_plant_grown, key}, state),
    do: {:noreply, BezgelorWorld.Zone.HousingPlugs.grown(state, key)}

  def handle_info({:housing, msg}, state),
    do: {:noreply, BezgelorWorld.Zone.HousingHooks.info(state, msg)}

  # The plots with plug challenges changed: their units are spawned or removed with their scripts.
  def handle_info(:housing_challenge_units, state),
    do: {:noreply, BezgelorWorld.Zone.HousingPlugs.sync_challenge_units(state, &script_effect/2)}

  # A plug with units only some steps of a quest show came or went. (A player whose quests are still loading
  # gets theirs with them.)
  def handle_info(:housing_plug_gates, state) do
    guids = for {guid, %{gated_units: _}} <- state.player_info, do: guid
    {:noreply, Enum.reduce(guids, state, &refresh_gates(&2, &1))}
  end

  def handle_info({:harvest_respawn, spawn_def}, state),
    do: {:noreply, BezgelorWorld.Zone.Harvest.respawn(state, spawn_def)}

  # An active relic node's warning, or an active node's or a probe's time is up (Zone.ActiveRelicNodes).
  def handle_info({:active_relic, msg}, state),
    do: {:noreply, BezgelorWorld.Zone.ActiveRelicNodes.info(state, msg)}

  # A dug-in node that dug itself out starts running (Zone.Creatures.maybe_scurry/3).
  # It runs away from the nearest player (the one mining it, as a rule).
  def handle_info({:node_scurry_run, guid}, state) do
    now = now()

    away =
      case Map.get(state.zone_creatures.creatures, guid) do
        nil ->
          nil

        c ->
          at = BezgelorWorld.Zone.CreatureCombat.current_position(c, now)

          state.player_info
          |> Map.keys()
          |> Enum.flat_map(fn g -> List.wrap(Map.get(state.entities, g)) end)
          |> Enum.map(& &1.position)
          |> Enum.min_by(&distance(&1, at), fn -> nil end)
      end

    {:noreply,
     %{state | zone_creatures: Creatures.scurry_run(state.zone_creatures, guid, now, away)}}
  end

  # An ore wurm's or a Wurm Tunnel's time is up (Zone.OreWurms).
  def handle_info({:ore_wurm, msg}, state),
    do: {:noreply, BezgelorWorld.Zone.OreWurms.info(state, msg)}

  # A unit Zone.OreWurms spawned (the wurm, its tunnel): shown to the players in view now, not at
  # their next view sync, so the wurm comes up as the node goes.
  def handle_info({:introduce_creature, guid}, state) do
    introduce_creature(state, guid)
    {:noreply, state}
  end

  # The death dialog's auto-release timer (Zone.DeathHooks).
  def handle_info({:death, msg}, state),
    do: {:noreply, DeathHooks.info(state, msg, &revive_fraction/4)}

  def handle_info({:taxi_set_down, guid, taxi_guid}, state),
    do: {:noreply, taxi_set_down(state, guid, taxi_guid)}

  def handle_info({:taxi_off, guid, taxi_guid}, state),
    do: {:noreply, taxi_off(state, guid, taxi_guid)}

  # A world vehicle's ride is over (`seat_on_vehicle/5`): its rider gets down, unless they
  # already left it (logout, another ride).
  def handle_info({:vehicle_ride_over, guid, unit_id, ride}, state) do
    case state.player_info[guid] do
      %{vehicle: %{guid: ^unit_id, ride: ^ride}} -> {:noreply, leave_vehicle(state, guid)}
      _ -> {:noreply, state}
    end
  end

  def handle_info({:taxi_vanish, taxi_guid}, state) do
    send_mount_outbound(state, nil, TaxiVehicle.vanish(taxi_guid))
    {:noreply, state}
  end

  def handle_info(_msg, state), do: {:noreply, state}

  # The paths and quests an arriving player has saved, with the communicator actions of its login applied.
  defp stored_progress(character, login_calls) do
    read = fn ->
      path = PlayerPaths.load(character)
      {path, PlayerQuests.load(character, login_calls)}
    end

    # (its connection asked the database just before: `Stored.arrive/2`)
    Stored.read("quests and paths", Map.get(character, :id), read, pause: false)
  end

  # Once retired, the incumbent can no longer play. Let its own connection
  # check the outcome after the account lock is released, even on caller death.
  defp check_replacement(%{connection: pid, map_entry_ref: ref}, caller)
       when is_pid(pid) and pid != caller and is_reference(ref) do
    send(pid, {:visit_retired, ref})
  end

  defp check_replacement(_, _), do: :ok

  defp leave_player(state, guid, reason) do
    case Map.get(state.entities, guid) do
      %Entity{type: :player} = entity ->
        {entity, place} =
          leaving_place(state, guid, entity, BezgelorWorld.Zone.FallDamage.place(state, guid))

        # A replacement stays online across the handover.
        unless reason in [:replaced, :handover],
          do: GroupHooks.left(get_in(state.player_info, [guid, :character]))

        state = ScriptHooks.player_logout(state, guid, &script_effect/2)
        # The persistent buffs wait for the next login.
        carried_buffs(state.player_info[guid] || %{}, now())
        # What a script keeps for a player who reloads the instance, it keeps over a handover. The old connection lives
        # until the new one is in or gave up; if the player is not back here by then, the scripts are told of a logout.
        state = if reason == :handover, do: await_handover(state, guid), else: state
        transition = if reason == :handover, do: :reload, else: :logout
        state = drop_player(state, guid, :disconnect, transition)
        # God mode holds across a move but ends on logout and replacement.
        unless reason == :move, do: BezgelorWorld.GodMode.set(guid, false)
        {:reply, {:ok, entity, place}, state}

      _ ->
        {:reply, :error, state}
    end
  end

  defp await_handover(state, guid) do
    case {ScriptHooks.player_view(state, guid), state.player_info[guid]} do
      {%{} = player, %{connection: connection}} ->
        waiting = {Process.monitor(connection), player}
        character_id = BezgelorCore.EntityId.character_id(guid)

        state
        |> handover_done(guid)
        |> Map.update(:handovers, %{character_id => waiting}, &Map.put(&1, character_id, waiting))

      _ ->
        state
    end
  end

  # The player is back in this zone (under whichever of their unit ids).
  defp handover_done(state, guid) do
    case Map.pop(Map.get(state, :handovers, %{}), BezgelorCore.EntityId.character_id(guid)) do
      {nil, _} ->
        state

      {{monitor, _player}, handovers} ->
        Process.demonitor(monitor, [:flush])
        Map.put(state, :handovers, handovers)
    end
  end

  # The old connection ended. Whoever took the character over from it is not here.
  defp handover_failed(state, monitor) do
    case Enum.find(Map.get(state, :handovers, %{}), &match?({_, {^monitor, _}}, &1)) do
      {character_id, {_, player}} ->
        state
        |> Map.update!(:handovers, &Map.delete(&1, character_id))
        |> ScriptHooks.player_gone(player, &script_effect/2)

      nil ->
        state
    end
  end

  # Remove a player and tell the remaining players it's gone.
  defp drop_player(state, guid, reason, transition \\ :leave) do
    # First, so that no bar taken off on the way out brings the house's back.
    state = update_player_info(state, guid, &BezgelorWorld.Zone.HouseBar.left/1)
    # (the same guid may come back before the next tick, which would put it on the platform the old unit rode)
    state = BezgelorWorld.Zone.Platforms.platform_changed(state, guid, 0, now())
    state = PvpHooks.left(state, guid)

    state =
      duel_hook(
        state,
        &DuelHooks.left(&1, guid, if(reason == :reenter, do: :reenter, else: :logout))
      )

    state = Pets.dismiss_all(state, guid)
    state = SubdueHooks.left(state, guid, subdue_ops())
    state = Traps.left(state, guid)
    state = TetherAnchors.left(state, guid)
    state = Summons.left(state, guid)
    state = ScriptHooks.player_removed(state, guid, transition, &script_effect/2)
    state = ActivityHooks.removed(state, guid, reason, &script_effect/2)
    state = ServiceHooks.left(state, guid)
    state = DeathHooks.left(state, guid)
    state = CommandHooks.left(state, guid)
    state = BezgelorWorld.Zone.HousingHooks.left(state, guid)
    state = PathHooks.left(state, guid)
    state = Loot.left(state, guid)
    state = bars_left(state, guid)

    case Map.pop(state.player_info, guid) do
      {nil, _} ->
        state

      {info, player_info} ->
        state = ReturningPlayer.left(state, guid)
        Process.demonitor(info.monitor, [:flush])
        BezgelorDb.WornCache.invalidate(Map.get(info.character, :id))

        state = %{
          state
          | entities: Map.delete(state.entities, guid),
            spatial_grid: SpatialGrid.remove(state.spatial_grid, guid),
            players: MapSet.delete(state.players, guid),
            player_info: player_info
        }

        # (A ghost whose create packet failed has no guid: nothing to destroy.
        # Leaving dead with one crashed the zone; found by the combat soak.)
        if info.ghost && info.ghost.guid,
          do: send_packet_to_players(state, %ServerEntityDestroy{guid: info.ghost.guid}, guid)

        # NexusForever Player.OnRemoveFromMap -> Dismount: its mount goes too.
        if info[:mount], do: send_leaving_outbound(state, guid, Mounts.dismount(info.mount))
        # So does its taxi (a logout mid-flight lands it at the destination).
        if info[:taxi], do: send_leaving_outbound(state, guid, TaxiVehicle.removed(info.taxi))
        # A world vehicle stays, with its seat free again.
        state =
          case info[:vehicle] do
            %{guid: unit_id} ->
              send_leaving_outbound(state, guid, VehicleSeats.removed(unit_id, guid))
              free_vehicle_seat(state, unit_id, guid)

            _ ->
              state
          end

        # ... and its vanity pet (DestroyDependents).
        AppearanceHooks.left(state, guid, info)

        if reason != :reenter,
          do:
            send_leaving_outbound(state, guid, [
              {:others, %ServerEntityDestroy{guid: guid, reason: reason}}
            ])

        state = put_player_views(state, elem(PlayerViews.drop(player_views(state), guid), 0))
        publish_player_count(state)
    end
  end

  # The packets about a player who has just left `state.player_info`: to the players who still have it (to all with the
  # view range off). Not `send_near_player/5`, which no longer knows the player when nobody had it, and would send the
  # packets to the whole zone (the ride's end is an entity command for the player, GitHub #2445).
  defp send_leaving_outbound(state, guid, outbound) do
    viewers =
      if PlayerViews.settings() == nil,
        do: Map.keys(state.player_info),
        else: PlayerViews.seen(player_views(state), guid)

    for {to, %module{} = packet} when to != :player <- outbound do
      {:ok, writer} = module.write(packet, PacketWriter.new())
      data = PacketWriter.to_binary(writer)

      for viewer <- viewers,
          %{connection: connection} <- [state.player_info[viewer]],
          do: Connection.send_packet(connection, module.opcode(), data)
    end

    :ok
  end

  # The zone's player count, kept in its ZoneRegistry value so that other
  # processes (InstanceSupervisor.list_zones_with_players) can read it without
  # calling the zone.
  defp publish_player_count(state) do
    Registry.update_value(
      BezgelorWorld.ZoneRegistry,
      {state.zone_id, state.instance_id},
      fn _ -> MapSet.size(state.players) end
    )

    state
  end

  defp send_to_players(state, opcode, data, exclude_guid) do
    Enum.each(state.player_info, fn {guid, info} ->
      if guid != exclude_guid, do: Connection.send_packet(info.connection, opcode, data)
    end)
  end

  # -- who has whom (Zone.PlayerViews) ----------------------------------------------------------------
  #
  # With a view range set, a packet that is about one unit goes to the players who have that unit, not to the whole
  # zone (200 m, the default); with none (range 0) these are `send_to_players/4`. What is sent where:
  #
  #   about one player, to it and the players who see it (`send_near_player/5`):
  #     the movement relay (`relay_from_player/4`: VisibilityBroadcaster, Teleport), a taxi flight's commands
  #     (`relay_flight/3`), a player's spell packets
  #     (`perform_spell_action` to_all and to_others), the resource packets it sends (`deliver/3`), a periodic tick
  #     on it, its vanity pet (`AppearanceHooks`), its health, combat state, death state and faction
  #     (`send_packet_to_players/3`), its forced move,
  #     relocation and mount or taxi packets (`send_mount_outbound/3`), its destroy when it leaves.
  #   about one creature, to the connections that have it (`CreatureViewers`, `send_near_creature/4`):
  #     the actions of a creature's casts (`perform_creature_actions`), the casts it stops or has interrupted.
  #   everyone in the zone, as before: chat (its own range), zone, group and guild messages, emotes, titles,
  #     public events and scoreboards, notices, world and zone-wide state, the ghost unit,
  #     and any packet a module sends itself to every player of `state.player_info`.
  defp player_views(state), do: Map.get(state, :player_views, %{})

  defp send_near_player(state, guid, opcode, data, exclude_guid) do
    views = player_views(state)

    if PlayerViews.settings() != nil and
         (Map.has_key?(state.player_info, guid) or Map.has_key?(views, guid)) do
      for target <- [guid | MapSet.to_list(PlayerViews.seen(views, guid))],
          target != exclude_guid,
          %{connection: connection} <- [state.player_info[target]] do
        Connection.send_packet(connection, opcode, data)
      end

      :ok
    else
      send_to_players(state, opcode, data, exclude_guid)
    end
  end

  # Whether an entity command (its first field is the unit's guid) is for a unit player `guid` moves now: itself, its
  # mount, its ghost or its taxi. The connection stamps the guid, and may still name a mount the zone has removed
  # (`{:control_unit, nil}` is on its way to it).
  defp moves_unit?(state, guid, <<unit::little-32, _::bitstring>>) do
    case state.player_info[guid] do
      nil -> false
      _info when unit == guid -> true
      info -> Enum.any?([info[:mount], info[:ghost], info[:taxi]], &match?(%{guid: ^unit}, &1))
    end
  end

  defp moves_unit?(_state, _guid, _data), do: false

  # A creature's packets go to the connections that have it.
  defp send_near_creature(state, guid, opcode, data) do
    if PlayerViews.settings() != nil and Map.has_key?(state.zone_creatures.creatures, guid) do
      for connection <- BezgelorWorld.CreatureViewers.viewers(guid),
          do: Connection.send_packet(connection, opcode, data)

      :ok
    else
      send_to_players(state, opcode, data, nil)
    end
  end

  # A packet about a unit that may be a player or a creature.
  defp send_near_unit(state, guid, opcode, data) do
    if Map.has_key?(state.player_info, guid),
      do: send_near_player(state, guid, opcode, data, nil),
      else: send_near_creature(state, guid, opcode, data)
  end

  defp player_positions(state) do
    for guid <- state.players, %Entity{position: position} <- [state.entities[guid]], into: %{} do
      {guid, position}
    end
  end

  # Bring every player's view up to date: the zone's once-a-second sync, and the `sync_player_views/1` call.
  defp sync_all_player_views(state) do
    case PlayerViews.settings() do
      nil ->
        state

      %{view: view, forget: forget} ->
        positions = player_positions(state)

        Enum.reduce(
          Enum.sort(Map.keys(positions)),
          state,
          &sync_player_view(&2, &1, positions, view, forget)
        )
    end
  end

  # One player's view, from where it is now (on entering).
  defp sync_player_view(state, guid) do
    case PlayerViews.settings() do
      nil ->
        state

      %{view: view, forget: forget} ->
        sync_player_view(state, guid, player_positions(state), view, forget)
    end
  end

  # The pairs `guid` is in: those that came into its range are created both ways, those that went out of it
  # destroyed both ways, and the links kept in pairs.
  defp sync_player_view(state, guid, positions, view, forget) do
    {entering, leaving} =
      PlayerViews.plan(positions, guid, PlayerViews.seen(player_views(state), guid), view, forget)

    state =
      Enum.reduce(leaving, state, fn other, state ->
        dismiss_player_from(state, guid, other)
        dismiss_player_from(state, other, guid)
        put_player_views(state, PlayerViews.unlink(player_views(state), guid, other))
      end)

    Enum.reduce(entering, state, fn other, state ->
      introduce_player_to(state, guid, other)
      introduce_player_to(state, other, guid)
      put_player_views(state, PlayerViews.link(player_views(state), guid, other))
    end)
  end

  defp put_player_views(state, views), do: Map.put(state, :player_views, views)

  # Where a player stands on a moving platform, as a command for the others (`Zone.Platforms.standing_on/2`).
  defp rider_command(guid, {unit, relative}) do
    BezgelorProtocol.CreatureMovement.encode(guid, [
      %{type: :set_platform, unit_id: unit},
      %{type: :set_position, position: relative, blend: false}
    ])
  end

  # `subject` is created for `viewer`: its create packet, its stealth, and what it rides (as a newcomer is shown
  # those of the players already here) and its vanity pet.
  defp introduce_player_to(state, subject, viewer) do
    with %{connection: connection} <- state.player_info[viewer],
         %{character: character} = info <- state.player_info[subject],
         %Entity{} = entity <- state.entities[subject],
         {:ok, data} <- player_create_packet(entity, character, info) do
      send_player_create(connection, subject, character, data)
      introduce_effective_level(connection, subject, info)

      if PlayerAuras.stealthed?(info) do
        {:to_all, opcode, bin} = PlayerAuras.stealth_packet(subject, true)
        Connection.send_packet(connection, opcode, bin)
      end

      # (standing on a moving platform: shown on it, where it stands on it, as its own client said it last; and
      # again a little later, since a client that has not yet created the platform drops what stands on it, and a
      # newcomer gets the platform with its creature view, which may come after the players)
      case BezgelorWorld.Zone.Platforms.standing_on(state, subject) do
        {_unit, _relative} = place ->
          Connection.send_packet(connection, :server_entity_command, rider_command(subject, place))
          for ms <- @rider_again_ms, do: Process.send_after(self(), {:show_rider, subject, viewer}, ms)

        _ ->
          :ok
      end

      for {:to_all, opcode, bin} <- PlayerAuras.armor_shown(info, subject),
          do: Connection.send_packet(connection, opcode, bin)

      riding =
        List.flatten([
          if(info[:mount], do: Mounts.introduce(info.mount), else: []),
          if(info[:taxi], do: TaxiVehicle.introduce(info.taxi), else: []),
          if(info[:vanity_pet], do: VanityPets.introduce(info.vanity_pet, now()), else: [])
        ])

      for packet <- riding do
        {:ok, writer} = packet.__struct__.write(packet, PacketWriter.new())

        Connection.send_packet(
          connection,
          packet.__struct__.opcode(),
          PacketWriter.to_binary(writer)
        )
      end

      if info[:mount], do: introduce_vehicle_holds(connection, info.mount, info)
    end

    :ok
  end

  # A player who first sees a vehicle during a hold missed the original Set.
  # Send the same active effects after its create, to this connection alone.
  defp introduce_vehicle_holds(connection, mount, info) do
    at = now()

    holds =
      for {_id, %{cc_state: cc} = aura} <- info[:auras] || %{},
          is_integer(cc),
          not Auras.expired?(aura, at),
          do: {:added, aura}

    for {:to_all, opcode, data} <- vehicle_hold(mount, holds) do
      Connection.send_packet(connection, opcode, data)
    end
  end

  # A player's unit for another player: its create packet, then its path, which the create packet doesn't
  # carry (NexusForever `Player.AddVisible` sends the two together). The client draws a player's path icon
  # from it.
  defp send_player_create(connection, guid, character, data) do
    Connection.send_packet(connection, :server_entity_create, data)

    packet = %ServerSetUnitPathType{unit_id: guid, path: Map.get(character, :active_path) || 0}
    {:ok, writer} = ServerSetUnitPathType.write(packet, PacketWriter.new())

    Connection.send_packet(
      connection,
      ServerSetUnitPathType.opcode(),
      PacketWriter.to_binary(writer)
    )
  end

  # The level a scaled or boosted player plays at (Stat 11): its create packet doesn't carry it.
  defp introduce_effective_level(connection, guid, info) do
    with level when is_integer(level) <- LevelScaling.effective_level(info),
         do: send_stat(connection, guid, ServerEntityStatUpdateInteger.stat_mentor_level(), level)
  end

  # `subject` is destroyed for `viewer`, with its mount, taxi and vanity pet (if the zone still has it).
  defp dismiss_player_from(state, subject, viewer) do
    with %{connection: connection} <- state.player_info[viewer] do
      info = state.player_info[subject] || %{}

      for unit <-
            Enum.reject([info[:mount], info[:taxi], info[:vanity_pet]], &is_nil/1) ++
              [%{guid: subject}] do
        {:ok, writer} =
          ServerEntityDestroy.write(%ServerEntityDestroy{guid: unit.guid}, PacketWriter.new())

        Connection.send_packet(connection, :server_entity_destroy, PacketWriter.to_binary(writer))
      end
    end

    :ok
  end

  # ServerEntityCreate for a player as other players see it, at its current position.
  # A dead one is created dead (health 0), so a player who arrives later sees the
  # corpse lying, not standing. A DisguiseOutfit it wears is worn in the create too (Zone.OutfitAuras).
  # The player's create for a viewer, with the visuals it has in the zone now: a rider's hoverboard is its item
  # visual in ItemSlot.Mount, its flair in the slots after it (`Mounts.pilot_visuals/1`), kept in the player's visual set while it rides (NexusForever
  # MountEntity.OnPassengerAdd, AddVisual; WorldEntity.BuildEntityCreatePacket sends the set), so a player who
  # comes into view of a rider sees the board under them (issue 1817).
  # A DisguiseOutfit it wears is worn in the create too (Zone.OutfitAuras), and a Disguise it is under is
  # its display (Zone.DisguiseAuras).
  defp player_create_packet(entity, character, info) do
    {shield, max_shield} = PlayerResources.shield_values(info)

    packet =
      character
      |> ServerEntityCreate.from_character(%{
        position: entity.position,
        rotation: entity.rotation,
        health: entity.health,
        max_health: entity.max_health,
        shield: shield,
        max_shield: max_shield,
        absorb: PlayerResources.absorb_left(info, now()),
        dead: entity.health == 0
      })
      |> Map.put(:group_id, GroupHooks.group_id(character))
      |> Map.update!(:visible_items, &BezgelorWorld.Zone.OutfitAuras.overlay(&1, info))
      |> BezgelorWorld.Zone.DisguiseAuras.dress_create(info)

    packet = %{
      packet
      | visible_items: packet.visible_items ++ Mounts.pilot_visuals(Map.get(info, :mount))
    }

    {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
    {:ok, PacketWriter.to_binary(writer)}
  rescue
    error ->
      Logger.warning(
        "Could not build player create packet for #{entity.guid}: #{Exception.message(error)}"
      )

      :error
  end

  # A held key goes down: it is the one repeated from now (its first repeat after
  # `@held_first_ms`), ahead of the keys already held, whose repeats still queued behind
  # the global cooldown are dropped. A new token stops the old timer. A toggle's key
  # (`Caster.toggle?/1`: Augmented Blade, Spell Surge, Stealth) is not repeated: its
  # repeat after the cooldown would turn it off again. Nor is a ChargeRelease spell's
  # (Charged Shot): its key charges it, and "Hold down a key to continuously cast an
  # ability" does not apply to it. Keys held before it go on.
  defp hold_cast(state, guid, request) do
    case Map.get(state.player_info, guid) do
      %{caster: caster} = info ->
        press = SpecHooks.with_tier(request, info)

        if Caster.toggle?(press) or Caster.charge_ability?(press) do
          state
        else
          token = make_ref()
          base_id = request.spell4_base_id
          held = for %{spell4_base_id: id} = r <- held_keys(info), id != base_id, do: r
          caster = Enum.reduce(held, caster, &Caster.drop_held_resends(&2, &1.spell4_base_id))
          Process.send_after(self(), {:held_cast, guid, token}, @held_first_ms)
          put_held(state, guid, Map.put(info, :caster, caster), [request | held], token)
        end

      _ ->
        state
    end
  end

  # The key of `base_id` came up: it is not repeated any more, and a repeat of it still
  # waiting for the global cooldown is not cast. A key held before it goes on.
  defp release_held_cast(state, guid, base_id) do
    case Map.get(state.player_info, guid) do
      %{held_cast: %{token: token, keys: keys}, caster: caster} = info ->
        info = Map.put(info, :caster, Caster.drop_held_resends(caster, base_id))
        put_held(state, guid, info, Enum.reject(keys, &(&1.spell4_base_id == base_id)), token)

      _ ->
        state
    end
  end

  # Every held key of the player is let go (`end_held_casts/2`, riding, death).
  defp let_go_held_keys(state, guid) do
    # The sprint key goes up with the others (Zone.Mobility's `key`).
    state = update_player_info(state, guid, &Mobility.release_key/1)

    case Map.get(state.player_info, guid) do
      %{held_cast: %{keys: keys}, caster: caster} = info ->
        caster = Enum.reduce(keys, caster, &Caster.drop_held_resends(&2, &1.spell4_base_id))
        put_held(state, guid, Map.put(info, :caster, caster), [], nil)

      _ ->
        state
    end
  end

  defp held_keys(%{held_cast: %{keys: keys}}), do: keys
  defp held_keys(_info), do: []

  defp put_held(state, guid, info, [], _token),
    do: %{state | player_info: Map.put(state.player_info, guid, Map.delete(info, :held_cast))}

  defp put_held(state, guid, info, keys, token),
    do: %{
      state
      | player_info:
          Map.put(state.player_info, guid, Map.put(info, :held_cast, %{token: token, keys: keys}))
    }

  # The motion `Caster.moved/3` is given on this movement packet. A player with a pending use of
  # a unit gets the carried-by-water check (`Zone.Carried`) and what the log says of it; every
  # other player (and every movement packet) keeps the plain tuple.
  defp movement_motion(state, guid, from, to) do
    now = System.monotonic_time(:millisecond)
    info = Map.get(state.player_info, guid, %{})

    if pending_unit_use?(info) do
      depth = Map.get(Map.get(state, :zone_data) || %{}, :water_depth, &BezgelorData.Water.depth/2)
      carried = &Carried.carried?(state, guid, &1, depth)
      context = %{swimming: Map.has_key?(info, :swim), flags: Map.get(info, :move_state)}
      {now, from, to, carried, context}
    else
      {now, from, to}
    end
  end

  defp pending_unit_use?(%{caster: %{pending: pending}}) when is_map(pending) do
    Enum.any?(pending, fn {_id, cast} ->
      match?(%{activate_unit: unit_id} when is_integer(unit_id) and unit_id > 0, cast)
    end)
  end

  defp pending_unit_use?(_info), do: false

  defp riding_or_dead?(info),
    do:
      Map.get(info, :mount) != nil or Map.get(info, :taxi) != nil or
        Map.get(info, :vehicle) != nil or Map.get(info, :ghost) != nil

  # Run a Caster function for a player (given its caster, and optionally its
  # spell unit and player info) and perform the resulting actions.
  defp update_caster(state, guid, fun), do: state |> update_caster_actions(guid, fun) |> elem(0)

  # A missile already in flight still owes the client its Finish if its caster dies.
  defp update_finishing_caster(state, guid, fun),
    do: state |> update_caster_actions(guid, fun, :finishing) |> elem(0)

  # Return the actions as well. Only completion callbacks may run for a ghost.
  defp update_caster_actions(state, guid, fun, mode \\ :casting) do
    with %{caster: caster, ghost: ghost} = info when is_nil(ghost) or mode == :finishing <-
           Map.get(state.player_info, guid),
         %Entity{} = entity <- Map.get(state.entities, guid) do
      # The player's spell unit is built only for a function that takes it: every movement packet comes
      # here with one that does not (`Caster.moved/3`).
      {caster, actions} =
        case Function.info(fun, :arity) do
          {:arity, 1} -> fun.(caster)
          {:arity, 2} -> fun.(caster, spell_unit(state, entity, info))
          {:arity, 3} -> fun.(caster, spell_unit(state, entity, info), info)
        end

      {caster, actions} = item_first(state, entity, info, caster, actions)
      all_actions = actions
      {state, actions} = complete_progression_item(state, guid, actions)

      # A ground cast's field unit (Spell.FieldUnit) is in the world before its ServerSpellStart.
      {spawns, actions} = Enum.split_with(actions, &match?({:spawn_field_unit, _}, &1))

      state =
        Enum.reduce(spawns, state, fn {:spawn_field_unit, field}, state ->
          spawn_field_unit(state, field)
        end)

      {state_actions, actions} = Enum.split_with(actions, &state_action?/1)
      Enum.each(actions, &perform_spell_action(state, guid, info, &1))
      state = put_in(state.player_info[guid].caster, caster)
      {Enum.reduce(state_actions, state, &apply_state_action(&2, guid, &1)), all_actions}
    else
      _ -> {state, nil}
    end
  end

  # Unlike an ordinary consumable, a progression item has not executed
  # successfully until both the inventory and the ability state are saved.
  defp complete_progression_item(state, guid, actions) do
    case List.keytake(actions, :progression_item_used, 0) do
      {{:progression_item_used, use, grant, request}, actions} ->
        case SpecHooks.grant_from_item(state, guid, use, grant) do
          {:ok, state} ->
            {state, actions}

          {:error, reason} ->
            Logger.warning(
              "[ItemUse] progression item #{use.item_id} refused: #{inspect(reason)}"
            )

            refuse_cast(state, guid, request, Caster.cast_results().spell_unknown)

            # Keep its normal cast cleanup, but do not report an executed spell.
            actions =
              Enum.reject(actions, fn
                {:to_all, :server_spell_go, _} -> true
                {:spell_success, _, _} -> true
                {:cast_executed, _} -> true
                _ -> false
              end)

            {state, actions}
        end

      nil ->
        {state, actions}
    end
  end

  # An item that gives something to keep (a recipe, a mount, a title, another item) is used up before its cast's first
  # execution, which runs then; without the item the cast ends there.
  defp item_first(state, entity, info, caster, [{:item_used_first, use, cast_id}]) do
    case ItemUse.consume_first(use, info.connection) do
      :ok ->
        caster
        |> Caster.item_used(cast_id)
        |> Caster.execute(cast_id, spell_unit(state, entity, info), now(), spell_world(state))

      {:error, reason} ->
        Logger.warning("[ItemUse] item #{use.item_id} refused: #{inspect(reason)}")
        Caster.item_missing(caster, cast_id, entity.guid)
    end
  end

  defp item_first(_state, _entity, _info, caster, actions), do: {caster, actions}

  # Spell.AuraEffects / Spell.Caster actions handled by aura_action/3.
  @aura_actions [
    :remove_auras,
    :interrupt_armor_hit,
    :threat,
    :summon_pet,
    :pets_go_to,
    :proxy_tick,
    :proxy_pulse,
    :avoided,
    :spend_deflect,
    :glanced,
    :took_crit,
    :cast_started,
    :consume_shield,
    :heal_shield,
    :reboot_shield,
    :resolve_shield_heal,
    :interrupt_cast,
    :stop_casts
  ]

  # Caster actions that change the zone's state (applied in order after the
  # caster is stored) rather than only sending packets or scheduling.
  defp state_action?({:execute_cast, _}), do: true
  defp state_action?({:modify_vital, _, _, _}), do: true
  defp state_action?({:vital_share, _, _, _}), do: true
  defp state_action?({:rescue_heal, _, _, _}), do: true
  defp state_action?({:reputation_gain, _, _, _, _}), do: true
  defp state_action?({:pet_cast, _, _, _, _}), do: true
  defp state_action?({:modify_cooldown_of, _, _, _, _, _}), do: true
  defp state_action?({:dealt_crit, _, _, _}), do: true
  defp state_action?({:recent_event, _, _}), do: true
  defp state_action?({:dealt_heal, _, _, _}), do: true
  defp state_action?({:heal_landed, _, _, _}), do: true
  defp state_action?({:purge_landed, _, _, _}), do: true
  defp state_action?({:heal_crit, _, _, _}), do: true
  defp state_action?({:damage, _, _, _}), do: true
  defp state_action?({:on_hit, _, _}), do: true
  defp state_action?({:node_refused, _, _, _}), do: true
  defp state_action?({:dealt_multi_hit, _, _, _}), do: true
  defp state_action?({:dealt_multi_heal, _, _, _}), do: true
  defp state_action?({:sap_vital, _, _, _}), do: true
  defp state_action?({:drain_shield, _, _}), do: true
  defp state_action?({:apply_aura, _, _}), do: true
  defp state_action?({:spell_success, _, _}), do: true
  defp state_action?({:cast_executed, _}), do: true
  defp state_action?({:cast_landed, _, _}), do: true
  defp state_action?({:area_signal, _, _, _}), do: true
  defp state_action?({:actuators_spent, _}), do: true
  defp state_action?({:actuators_consumed, _}), do: true
  defp state_action?({:quest_advance_step, _, _, _, _}), do: true
  defp state_action?({:summon_mount, _, _}), do: true
  defp state_action?({:unlock_mount, _, _}), do: true
  defp state_action?({:give_schematic, _, _}), do: true
  defp state_action?({:spec_grant, _, _}), do: true
  defp state_action?({:title_grant, _, _}), do: true
  defp state_action?({:achievement_advance, _, _, _}), do: true
  defp state_action?({:give_item, _, _, _}), do: true
  defp state_action?({:give_item, _, _, _, :item_used}), do: true
  defp state_action?({:learn_spell, _, _}), do: true
  defp state_action?({:dismount, _}), do: true
  defp state_action?({:path_xp, _, _}), do: true
  defp state_action?({:rested_xp, _, _}), do: true
  defp state_action?({:resurrect_request, _, _, _, _}), do: true
  defp state_action?({:appearance_effect, _, _, _}), do: true
  defp state_action?({:heal, _, _}), do: true
  defp state_action?({:heal_threat, _, _, _}), do: true
  defp state_action?({:consume_absorb, _, _}), do: true
  defp state_action?({:absorb_hit, _, _, _}), do: true
  defp state_action?({:forced_move, _, _}), do: true
  defp state_action?({:forced_move, _, _, _}), do: true
  defp state_action?({:thrown, _, _, _}), do: true
  defp state_action?({:teleport_unit, _, _}), do: true
  defp state_action?({:swap_positions, _, _}), do: true
  defp state_action?({:unit_activated, _, _}), do: true
  defp state_action?({:fuel_tank_blast, _}), do: true
  defp state_action?({:fly_field_unit, _, _, _}), do: true

  defp state_action?({:unit_activated, _, _, _}), do: true
  defp state_action?({:set_busy, _, _, _}), do: true
  defp state_action?({:despawn_unit, _, _}), do: true
  defp state_action?({:quest_advance_by_unit, _, _, _, _, _}), do: true
  defp state_action?({:despawn_field_unit, _}), do: true
  defp state_action?({:move_field_unit, _, _, _}), do: true
  defp state_action?({:summon_trap, _, _}), do: true
  defp state_action?({:summon_creature, _, _}), do: true
  defp state_action?({:translocate, _}), do: true
  defp state_action?({:housing_plant, _, _, _}), do: true
  defp state_action?({:support_stuck, _, _}), do: true
  defp state_action?({:recall, _}), do: true
  defp state_action?(action) when is_tuple(action), do: elem(action, 0) in @aura_actions

  # ReputationModify's "Add Reputation" rows (Spell.AuraEffects): the tracker applies the gain.
  defp apply_state_action(state, _guid, {:reputation_gain, target, faction, amount, spell4_id}) do
    publish_progress(state, target, {:reputation_gain, faction, amount, {:spell, spell4_id}})
    state
  end

  # The field unit of a bot's channel is in the world this long before the channel begins, as an empty-point shot's is
  # before its area (Spell.Caster `@field_unit_lead_ms`): the client dropped a first cast made in the same instant.
  @pet_field_lead_ms 100

  # PetCastSpell (Spell.Caster): the owner's pets of that summon spell cast the spell, at the
  # owner's target when they may be sent at it (`pet_cast_target/5`), else at the unit the owner's
  # cast took (`taken`), else at themselves. A spell that takes its targets round its caster (the
  # Companion's heal 42223, for the ally missing the most health) is cast at the pet whatever the
  # owner has targeted, and one that calls the pet back at the owner (`DesignedLinks.owner_command?/1`).
  # A pet that is gone or dead does nothing.
  defp apply_state_action(state, _guid, {:pet_cast, owner, summon_spell4_id, spell4_id, taken}) do
    case state.player_info[owner] do
      %{} = info ->
        target =
          cond do
            Caster.round_caster_spell?(spell4_id) -> 0
            # Shield Boost: "return to you".
            DesignedLinks.owner_command?(spell4_id) -> owner
            true -> pet_cast_target(state, owner, info, summon_spell4_id, taken)
          end

        info
        |> Map.get(:pets, %{})
        |> Enum.filter(fn {_pet, p} -> p.spell4_id == summon_spell4_id end)
        |> Enum.reduce(state, fn {pet, _}, state ->
          Logger.debug("[Pets] #{pet} of #{owner} casts #{spell4_id}")

          request = %{
            spell4_id: spell4_id,
            target_id: if(target > 0, do: target, else: pet),
            user_initiated: false
          }

          case pet_cast_field(state, pet, request) do
            nil ->
              update_creature_caster(state, pet, &Caster.cast(&1, with_aim(state, pet, request), &2, now()))

            field ->
              request = Map.merge(request, %{target_id: field.guid, field_unit: field, places_field_unit: true, field_spawned: true})
              actions = [{:spawn_field_unit, field}, {:delayed_cast, @pet_field_lead_ms, request}]
              perform_creature_actions(state, pet, actions)
          end
        end)

      _ ->
        state
    end
  end

  defp apply_state_action(state, _guid, {:translocate, target}),
    do: state |> Translocate.press(target) |> run_translocate(target)

  # ModifySpellCooldown on another unit (Spell.SupportEffects): its running cooldowns change; a
  # player's client is sent the new times (ServerSpellCooldownStart).
  defp apply_state_action(state, _guid, {:modify_cooldown_of, target, selector, id, mode, value}) do
    mod = {selector, id, mode, value}

    cond do
      Map.has_key?(state.player_info, target) ->
        update_caster(state, target, fn caster -> Caster.modify_cooldown(caster, mod, now()) end)

      caster = Map.get(state.creature_casters, target) ->
        {caster, _packets} = Caster.modify_cooldown(caster, mod, now())
        %{state | creature_casters: Map.put(state.creature_casters, target, caster)}

      true ->
        state
    end
  end

  defp apply_state_action(state, _guid, {:modify_vital, target, vital, delta}) do
    before = state.player_info |> Map.get(target, %{}) |> Map.get(:vitals, %{})
    state = modify_vital(state, target, vital, delta)
    after_ = state.player_info |> Map.get(target, %{}) |> Map.get(:vitals, %{})

    # A spell gave a Resource1 point (True Sight, Spell.EsperProcs).
    state =
      if BezgelorWorld.Spell.EsperProcs.resource_gained?(before, after_),
        do: fire_player_procs(state, target, :resource_gained, target),
        else: state

    # A vital changed (Proc trigger 87): Augmented Blade turns itself off below 250 Kinetic Energy (#2142).
    if before != after_, do: fire_player_procs(state, target, :vital_changed, nil), else: state
  end

  # SapVital (Spell.Caster): a share of the vital's maximum given (> 0) or taken (< 0). Health
  # (vital 1) goes through the heal and damage paths; the other vitals are the player's resources.
  @vital_health 1

  defp apply_state_action(state, guid, {:sap_vital, target, @vital_health, share}) do
    max_health =
      case Map.get(state.entities, target) do
        %Entity{max_health: max} when is_integer(max) ->
          # (what is taken is a hit, a share of the vehicle that fights for its pilot; what is given is the pilot's)
          if share > 0,
            do: max,
            else: elem(Mounts.health(get_in(state.player_info, [target, :mount]), {0, max}), 1)

        _ ->
          case Creatures.get(state.zone_creatures, target, now()) do
            %{entity: %Entity{max_health: max}} when is_integer(max) -> max
            _ -> 0
          end
      end

    amount = round(max_health * abs(share))

    cond do
      amount == 0 ->
        state

      share > 0 and is_map_key(state.player_info, target) ->
        heal_player(state, target, amount, guid)

      share > 0 ->
        apply_state_action(state, guid, {:heal, target, amount})

      true ->
        apply_state_action(state, guid, {:damage, target, amount, nil})
    end
  end

  defp apply_state_action(state, _guid, {:sap_vital, target, vital, share}) do
    case Map.get(state.player_info, target) do
      %{vitals: _} = info ->
        properties = PlayerResources.effective_properties(info)

        case BezgelorWorld.Spell.Vital.resource(vital, PlayerResources.player_class(info)) do
          {:ok, _v, _stat, max_property} ->
            modify_vital(
              state,
              target,
              vital,
              (Map.get(properties, max_property, 0.0) || 0.0) * share
            )

          :error ->
            state
        end

      _ ->
        state
    end
  end

  # DamageShields (Spell.Caster): what a shield's item special costs its wearer. It is no one's hit on the player (no PvP
  # credit, no "shields destroyed"), but the shield's reboot time starts again, as after any loss of it.
  defp apply_state_action(state, _guid, {:drain_shield, target, amount}) do
    state
    |> change_player_resources(target, &PlayerResources.consume_shield(&1, target, amount, now()))
    |> shield_procs(target)
  end

  # A VitalModifier's share of the vital's maximum (Spell.Vital.max_share/1), players only as
  # {:modify_vital, ...}. The maximum is the one the player has now, its auras included. A health
  # drain (To the Pain, 41137) is not a hit: it sets off no damage procs, and apply_player_damage/6
  # leaves out what a hit does (the source :vital_drain).
  @vital_shield 3
  defp apply_state_action(state, guid, {:vital_share, target, vital, share}) do
    with %{vitals: _} = info <- Map.get(state.player_info, target),
         %Entity{} = entity <- Map.get(state.entities, target),
         {_current, max} when is_number(max) and max > 0 <-
           Vital.current_and_max(player_unit(entity, info), vital) do
      amount = max * share

      case vital do
        @vital_health when share > 0 ->
          heal_player(state, target, round(amount), guid)

        @vital_health ->
          damage_player(state, target, round(-amount), guid, 0, :vital_drain)

        # No player spell takes a share of the shield, and what a loss does to the shield's
        # reboot time is not known.
        @vital_shield when share > 0 ->
          apply_state_action(state, guid, {:heal_shield, target, round(amount)})

        @vital_shield ->
          state

        _resource ->
          apply_state_action(state, guid, {:modify_vital, target, vital, amount})
      end
    else
      _ -> state
    end
  end

  # The health a death save gives (`Spell.Caster` `rescue_heal/3`): a share of the player's maximum, as for
  # `:vital_share`, with a heal entry of what it restored and what was over the maximum. Retail logged To the Pain's
  # so (a heal of 41133). The client writes the entry in its combat log; it draws no floating number for it.
  @effect_heal 0x0A
  @combat_result_hit 2
  defp apply_state_action(state, guid, {:rescue_heal, target, share, spell4_id}) do
    case Map.get(state.entities, target) do
      %Entity{health: health, max_health: max}
      when is_integer(health) and health > 0 and is_integer(max) and is_map_key(state.player_info, target) ->
        amount = round(max * share)
        restored = min(amount, max(max - health, 0))

        {:ok, writer} =
          BezgelorProtocol.Packets.World.ServerCombatLog.write(
            %BezgelorProtocol.Packets.World.ServerCombatLog{
              entry:
                {:heal,
                 %{
                   amount: restored,
                   overheal: amount - restored,
                   effect_type: @effect_heal,
                   cast_data: %{caster_id: guid, target_id: target, spell4_id: spell4_id, combat_result: @combat_result_hit}
                 }}
            },
            PacketWriter.new()
          )

        deliver(state, target, [{:to_all, :server_combat_log, PacketWriter.to_binary(writer)}])
        heal_player(state, target, amount, guid)

      _ ->
        state
    end
  end

  defp apply_state_action(state, guid, {:spell_success, spell4_id, hit}) do
    state
    |> release_saved_critter(guid, spell4_id)
    |> path_tool_used(guid, spell4_id)
    |> credit_spell_success(guid, spell4_id, hit)
    |> spell_cast_hooks(guid, spell4_id, hit)
    |> ActivityHooks.cast(guid, spell4_id, hit, &script_effect/2)
    |> cast_procs(guid, spell4_id)
  end

  # A cast that reached a foe, for a player holding a proc that asks for one (Flame Burst's Tier 4).
  defp apply_state_action(state, guid, {:cast_landed, spell4_id, launcher}),
    do:
      fire_player_procs(state, guid, :cast_landed, guid,
        source: %{spell4_id: spell4_id, root_spell4_id: launcher}
      )

  # Once a cast, where `:spell_success` can come with every pulse and phase: a proc that counts casts
  # ("Each cast of Discharge ...", Menacing Strike's one roll for Rive) counts Discharge's three pulses once.
  defp apply_state_action(state, guid, {:cast_executed, spell4_id}) do
    source = %{spell4_id: spell4_id, root_spell4_id: spell4_id}

    state
    |> fire_player_procs(guid, :cast_any, guid, source: source)
    |> fire_player_procs(guid, :spell_used, guid, source: source)
    |> fire_player_procs(guid, :ability_used, guid, source: source)
    |> tap(&count_cast(&1, guid, spell4_id))
  end

  # A player's spell signals the units of its area to its scripts, as late as its rows say.
  defp apply_state_action(state, guid, {:area_signal, spell4_id, delay, signals}) do
    Process.send_after(self(), {:area_signal, guid, get_in(state.player_info, [guid, :mount, :guid]), spell4_id, signals}, delay)
    state
  end

  # Recharge took its Actuators by an effect row. Fissure's refund stays with the paid costs below.
  defp apply_state_action(state, guid, {:actuators_consumed, spell4_id}) do
    source = %{spell4_id: spell4_id, root_spell4_id: spell4_id}
    fire_player_procs(state, guid, :actuators_consumed, guid, source: source)
  end

  defp apply_state_action(state, guid, {:actuators_spent, spell4_id}) do
    source = %{spell4_id: spell4_id, root_spell4_id: spell4_id}

    # The Medic's AMPs on consuming an Actuator (proc trigger 103, `Spell.Procs` `@actuators_consumed_amps`).
    state = fire_player_procs(state, guid, :actuators_consumed, guid, source: source)

    # Fissure's helper persists in combat only. Do not spend it between combat exit
    # and the next aura-persistence sweep.
    if MapSet.member?(state.players_in_combat, guid),
      do: fire_player_procs(state, guid, :actuators_spent, guid, source: source),
      else: state
  end

  defp apply_state_action(state, _guid, {:quest_advance_step, target, quest_id, index, amount}) do
    # A throw of the effigy torch is counted by the effigy it was for, not a second time by its
    # own advance (ZoneAbilities.counted_by_unit?/2).
    if BezgelorWorld.Quest.ZoneAbilities.counted_by_unit?(quest_id, index),
      do: state,
      else:
        update_quests(
          state,
          target,
          &PlayerQuests.objective_advanced(&1, quest_id, index, amount)
        )
  end

  defp apply_state_action(state, _guid, {:summon_mount, target, effect}),
    do: summon_mount(state, target, effect)

  defp apply_state_action(state, _guid, {:support_stuck, target, free?}),
    do: unstuck_death(state, target, free?)

  # The Recall spell's Teleport effect (no WorldLocation): to the bind point. A recall that went nowhere because the
  # bind point could not be read costs no cooldown (ModifySpellCooldown's selector 3, a SpellCoolDown, and mode 3, set).
  defp apply_state_action(state, guid, {:recall, target}) do
    case ServiceHooks.recall(state, target) do
      {:error, :unavailable} ->
        ended = {:modify_cooldown_of, target, 3, BezgelorWorld.Recall.cooldown_group(), 3, 0.0}
        apply_state_action(state, guid, ended)

      _ ->
        state
    end
  end

  defp apply_state_action(state, _guid, {:unlock_mount, target, spell4_id}),
    do: unlock_player_mount(state, target, spell4_id)

  defp apply_state_action(state, _guid, {:give_schematic, target, schematic_id}),
    do: BezgelorWorld.Zone.TradeskillHooks.give_schematic(state, target, schematic_id)

  # UnlockActionBar, UnlockInlaidAugment and GiveAbilityPointsToPlayer effects.
  defp apply_state_action(state, _guid, {:spec_grant, target, grant}),
    do: SpecHooks.grant(state, target, grant)

  # LearnDyeColor, UnlockPetFlair, UnlockVanityPet, SummonVanityPet.
  defp apply_state_action(state, _guid, {:appearance_effect, target, kind, id}),
    do: AppearanceHooks.effect(state, target, kind, id)

  # Resurrect effect: the dead player may accept (Zone.DeathHooks).
  defp apply_state_action(
         state,
         _guid,
         {:resurrect_request, target, caster, fraction, spell4_id}
       ),
       do: DeathHooks.rez_request(state, target, caster, fraction, spell4_id)

  # AchievementAdvance: the player's tracker advances the achievement.
  defp apply_state_action(state, _guid, {:achievement_advance, target, achievement_id, amount}) do
    publish_progress(state, target, {:achievement_advance, achievement_id, amount})
    state
  end

  # GiveItemToPlayer: the items go into the player's bags, with their charges full (an item is
  # created without stored charges: `BezgelorWorld.Inventory`). While the bags cannot be read the items wait.
  defp apply_state_action(state, guid, {:give_item, target, item_id, count}),
    do: apply_state_action(state, guid, {:give_item, target, item_id, count, :spell})

  defp apply_state_action(state, guid, {:give_item, target, _, _, _} = action) when is_map_key(state.saving, target),
    do: PendingSaves.hold(state, target, &apply_state_action(&1, guid, action))

  # (`from`: `:item_used` is the use spell of an item, for its user: with the bags full what it gives goes by mail, as
  # the used item is gone. Every such item of the client's is used up; one that is not would send a mail for each use.
  # Another spell's gift is refused.)
  defp apply_state_action(state, guid, {:give_item, target, item_id, count, from} = action) do
    with %{character: %{id: cid}} <- state.player_info[target],
         {:ok, packets} <- Loot.add_to_bags(cid, item_id, count, :spell, %{}, item_reason: :spell) do
      Enum.each(packets, &send_packet_to_player(state, target, &1))
      GenServer.cast(self(), {:quest_event, target, {:items_changed, [item_id]}})
    else
      {:error, :unavailable} ->
        Process.send_after(self(), {:give_item, guid, action}, Stored.retry_ms())

      {:error, :item_inventory_full} ->
        unless from == :item_used and
                 mail_item(state.player_info[target].character.id, item_id, count) do
          error = %BezgelorProtocol.Packets.World.ServerItemError{
            error_code: :item_inventory_full
          }

          send_packet_to_player(state, target, error)
        end

      other ->
        Logger.warning(
          "[Spell] item #{item_id} for player #{target} not given: #{inspect(other, limit: 3)}"
        )
    end

    state
  rescue
    error ->
      Logger.warning("[Spell] item #{item_id} for player #{target} not given: #{Exception.message(error)}")
      state
  end

  # AddSpell: the spell joins the character's taught spells (its collection), for good; a Riding
  # Skill passive counts at the next mount (`Zone.Mounts.riding_spells/1`).
  defp apply_state_action(state, _guid, {:learn_spell, target, spell4_id}) do
    with %{character: %{id: cid}} = info <- state.player_info[target],
         true <- is_integer(cid),
         learned = Map.get(info, :learned_spells, []),
         false <- spell4_id in learned,
         {:ok, _} <- BezgelorDb.Collections.learn_character_spell(cid, spell4_id, "spell") do
      Logger.info("[Spell] player #{target} learned spell #{spell4_id}")
      send_transmat_unlock(state, target, spell4_id)
      put_in(state.player_info[target][:learned_spells], learned ++ [spell4_id])
    else
      _ -> state
    end
  rescue
    error ->
      Logger.warning(
        "[Spell] spell #{spell4_id} for #{target} not learned: #{Exception.message(error)}"
      )

      state
  end

  # Disembark: the player leaves its mount.
  defp apply_state_action(state, _guid, {:dismount, target}), do: dismount_player(state, target)

  # PathXpModify: path experience on the player's active path (Zone.PlayerPaths).
  defp apply_state_action(state, _guid, {:path_xp, target, amount}),
    do: update_quests(state, target, &PlayerPaths.add_xp(&1, amount))

  # ModifyRestedXP: rest experience for the player's pool (Zone.PlayerQuests).
  defp apply_state_action(state, _guid, {:rested_xp, target, levels}),
    do: update_quests(state, target, &PlayerQuests.modify_rested_xp(&1, levels))

  # TitleGrant: the player's tracker adds the title (and tells the client).
  defp apply_state_action(state, _guid, {:title_grant, target, title_id}) do
    publish_progress(state, target, {:title_grant, title_id})
    state
  end

  defp apply_state_action(state, guid, {:heal, target, amount}) do
    if Map.has_key?(state.player_info, target) do
      heal_pilot(state, target, amount, guid)
    else
      # A friendly creature (the Combat Training Room's M.A.C.).
      {_health, creatures} = Creatures.heal(state.zone_creatures, target, amount)
      %{state | zone_creatures: creatures}
    end
  end

  # Threat from a heal or absorb, split among the creatures that list the target (Zone.HealThreat).
  defp apply_state_action(state, _guid, {:heal_threat, healer, target, threat}),
    do: HealThreat.apply(state, healer, target, threat)

  defp apply_state_action(state, guid, {:consume_absorb, target, {:at, at, damage}}),
    do: apply_absorb_spend(state, guid, target, damage, at)

  defp apply_state_action(state, guid, {:consume_absorb, target, damage}),
    do: apply_absorb_spend(state, guid, target, damage, now())

  # A player's absorb is about to take a hit (`Spell.Caster`, just before the pool is spent): the
  # holder's absorb procs, 131 when the hit destroys the pool and 130 when it holds (`Spell.Procs`).
  defp apply_state_action(state, attacker, {:absorb_hit, target, amount, source}) do
    case state.player_info[target] do
      %{auras: auras} = info when map_size(auras) > 0 ->
        event =
          case PlayerResources.active_absorb(info, now()) do
            %{amount: left} when amount >= left -> :absorb_broken
            %{} -> :absorb_hit
            nil -> nil
          end

        if event && Procs.watches?(auras, event),
          do: fire_player_procs(state, target, event, attacker, source: source),
          else: state

      _ ->
        state
    end
  end

  # The player's activate spell succeeded on a unit (an Activate effect, or the cast of a
  # ClientSideInteraction answered yes): the activation counts.
  defp apply_state_action(state, _guid, {:unit_activated, player, unit_id}),
    do: unit_activated(state, player, unit_id)

  @fuel_tank 31_125
  @fuel_explosion 34_729

  # A Soldier with the mission started sets off the tank once per spawn. The same
  # player also cannot re-arm it during the fuse (no owner on this busy flag).
  # The native spell supplies the fuse, damage, telegraph and ground visual.
  defp apply_state_action(state, player, {:fuel_tank_blast, tank}) do
    with false <- Creatures.busy?(state.zone_creatures, tank),
         %{entity: %{creature_id: @fuel_tank, position: at}} = creature <-
           Creatures.get(state.zone_creatures, tank, now()),
         false <- Map.get(creature, :despawned, false),
         %{} = info <- state.player_info[player],
         true <-
           Enum.any?(PlayerPaths.open_missions(info, [5]), fn {row, progress} ->
             row.id == 1712 and Missions.started?(progress)
           end) do
      request = %{
        spell4_id: @fuel_explosion,
        ground_position: at,
        place_field_unit: true,
        user_initiated: false
      }

      state
      |> apply_state_action(nil, {:set_busy, tank, true, 0})
      |> update_creature_caster(tank, &Caster.cast(&1, request, &2, now()))
      |> unit_activated(player, tank)
    else
      _ -> state
    end
  end

  defp apply_state_action(state, _guid, {:unit_activated, player, unit_id, hide_delay}),
    do: unit_activated(state, player, unit_id, hide_delay)

  # SetBusy: other players cannot activate the creature until the row's duration is over (or the
  # default window, Spell.UnitEffects). The timer names the incarnation it was set for.
  # A unit whose use sends an escort off is free for the next player: each gets an escort of their own.
  defp apply_state_action(state, guid, {:set_busy, unit_id, busy?, duration_ms}) do
    case Creatures.get(state.zone_creatures, unit_id, now()) do
      %{entity: %{creature_id: creature_id}} = creature ->
        busy? = busy? and not BezgelorWorld.Escorts.starts_on_use?(creature_id)

        if busy? do
          ms = if duration_ms > 0, do: duration_ms, else: UnitEffects.default_busy_ms()

          Process.send_after(
            self(),
            {:clear_busy, unit_id, Map.get(creature, :incarnation, 0)},
            ms
          )
        end

        %{state | zone_creatures: Creatures.set_busy(state.zone_creatures, unit_id, busy?, guid)}

      nil ->
        state
    end
  end

  # A Fusion Probe sets off (Spell.FusionProbe): straight to `to` at an even speed, looking ahead.
  defp apply_state_action(state, _guid, {:fly_field_unit, unit_id, {tx, ty, tz} = to, ms}) do
    fly = fn %{entity: %{position: {x, y, z} = from}} = unit ->
      ahead = {2 * tx - x, 2 * ty - y, 2 * tz - z}
      samples = [{0, from, ahead}, {ms, to, ahead}]
      BezgelorWorld.Zone.CreatureCombat.script_pose(unit, samples, now(), still: true)
    end

    %{state | zone_creatures: Creatures.update(state.zone_creatures, unit_id, fly)}
  end

  # DespawnUnit: the creature leaves `delay_ms` after the cast (its leaving animation).
  # The cast that placed a field unit ended (Spell.FieldUnit).
  defp apply_state_action(state, _guid, {:despawn_field_unit, unit_id}),
    do: despawn_field_unit(state, unit_id)

  # A field that moves (Spell.TravellingField): its unit goes along its path, for everyone in view.
  defp apply_state_action(state, _guid, {:move_field_unit, unit_id, points, speed}) do
    move = &BezgelorWorld.Zone.CreatureCombat.script_path(&1, points, speed, now())
    %{state | zone_creatures: Creatures.update(state.zone_creatures, unit_id, move)}
  end

  # A SummonTrap effect (Spell.Traps): the trap appears for every player in view.
  defp apply_state_action(state, _guid, {:summon_trap, owner, trap}) do
    {faction, level} =
      case {Map.get(state.player_info, owner), Map.get(state.entities, owner)} do
        {%{character: character}, %Entity{} = entity} ->
          {Map.get(character, :faction_id), entity.level}

        _ ->
          {nil, nil}
      end

    case Traps.summon(state, owner, trap, now: now(), faction: faction, level: level) do
      {state, nil} ->
        state

      {state, guid} ->
        introduce_creature(state, guid)
        state
    end
  end

  # A SummonCreature effect (Spell.Summons): the creatures appear for every player in view, on
  # their summoner's faction and level; a creature's join its fight. A creature with a creature
  # script (an encounter) places its own adds: its rows are left to the script (Zone.Summons).
  # A seed sown in garden ground (HousingPlantSeed): it grows there (Zone.HousingPlugs).
  defp apply_state_action(state, _guid, {:housing_plant, planter, ground, plant}),
    do: BezgelorWorld.Zone.HousingPlugs.plant(state, planter, ground, plant)

  defp apply_state_action(state, _guid, {:summon_creature, owner, summon}) do
    cond do
      # (the scripts that only listen, to a quest holdout's attacker and to a "Check on" fight, place nothing)
      Enum.any?(
        BezgelorWorld.Zone.Scripts.creature_keys(ScriptHooks.scripts(state), owner),
        fn {:creature, _owner, module} ->
          module not in [
            BezgelorWorld.Scripts.PathHoldout.Attacker,
            BezgelorWorld.Scripts.FightStep
          ]
        end
      ) ->
        Logger.debug(
          "[Summons] #{owner} is scripted: creature #{summon.creature_id} is left to its script"
        )

        state

      skipped_summon?(state, summon.creature_id) ->
        Logger.debug(
          "[Summons] creature #{summon.creature_id} is not summoned at this difficulty (skip_summons)"
        )

        state

      true ->
        summon_creatures(state, owner, summon)
    end
  end

  defp apply_state_action(state, _guid, {:despawn_unit, unit_id, delay_ms}) do
    case Creatures.get(state.zone_creatures, unit_id, now()) do
      # A script's `no_despawn_unit` flag: the script removes the unit itself, when it is done with it (Kel Voreth's
      # fireball marks: Fireball 51976 despawns its target 1 s on, and the fireball still in the air vanished with it).
      %{script_flags: %{no_despawn_unit: true}} ->
        state

      # A Wurm Tunnel's activate spell (Spelunker 39229) despawns it before its Activate effect,
      # which would find no unit and take nobody in: the tunnel goes when it takes its owner in
      # (`OreWurms.tunnel_used/3`).
      %{spawn_def: %{wurm_tunnel: _}} ->
        state

      # The same for an Omni-Plasm Laboratory Teleporter (Relic Hunter Buff 78355,
      # `RelicLabs.teleporter_used/3`).
      %{spawn_def: %{relic_lab: _}} ->
        state

      %{} = creature when delay_ms > 0 ->
        Process.send_after(
          self(),
          {:despawn_unit, unit_id, Map.get(creature, :incarnation, 0)},
          delay_ms
        )

        state

      %{} = creature ->
        despawn_after_casts(
          state,
          unit_id,
          Map.get(creature, :incarnation, 0),
          now() + @despawn_cast_wait_ms
        )

      nil ->
        state
    end
  end

  # A QuestAdvanceObjective step of an activation cast: counts the unit once.
  defp apply_state_action(
         state,
         _guid,
         {:quest_advance_by_unit, target, quest_id, index, amount, unit_id}
       ) do
    update_quests(state, target, fn info, entity ->
      key =
        case visible_creature_id(state, entity, unit_id) do
          nil -> nil
          creature_id -> unit_key(state, unit_id, creature_id)
        end

      PlayerQuests.objective_advanced(
        info,
        quest_id,
        index,
        amount,
        key,
        checklist_bit(state, unit_id)
      )
    end)
    |> hide_spent_unit(target, unit_id)
  end

  # Prerequisite 92: the player's recent events, kind => time.
  defp apply_state_action(state, _guid, {:recent_event, guid, kind}) do
    case state.player_info do
      %{^guid => info} ->
        events = Map.put(info[:recent_events] || %{}, kind, System.monotonic_time(:millisecond))
        put_in(state.player_info[guid], Map.put(info, :recent_events, events))

      _ ->
        state
    end
  end

  # An instant proc or a buff restored during entry (`cast_immediate/4`).
  defp apply_state_action(state, guid, {:execute_cast, cast_id}) do
    update_caster(state, guid, fn caster, unit ->
      Caster.execute(caster, cast_id, unit, now(), spell_world(state))
    end)
  end

  # A critical hit: the attacker's procs on a critical hit (Spell.Procs).
  defp apply_state_action(state, _guid, {:dealt_crit, attacker, victim, source}),
    do: attacker_procs(state, attacker, :dealt_crit, victim, source)

  # A heal landed: the healer's procs on a heal (Spell.Procs trigger 20) and the healed unit's on taking
  # one (trigger 21), unless one of the healer's procs cast it.
  defp apply_state_action(state, _guid, {:dealt_heal, healer, target, source}) do
    state = attacker_procs(state, healer, :dealt_heal, target, source)

    if hit_from_proc?(state, healer, source),
      do: state,
      else: fire_unit_procs(state, target, :took_heal, healer, source: source)
  end

  # A direct heal or shield heal landed: the healer's procs on its spell landing (Spell.Procs trigger 27).
  defp apply_state_action(state, _guid, {:heal_landed, healer, target, source}) do
    if hit_from_proc?(state, healer, source),
      do: state,
      else: fire_unit_procs(state, healer, :heal_landed, target, source: source)
  end

  # A player's purge took a buff off a unit: the player's procs on that spell landing (Spell.Procs trigger 27).
  defp apply_state_action(state, _guid, {:purge_landed, caster, target, source}) do
    if hit_from_proc?(state, caster, source),
      do: state,
      else: fire_unit_procs(state, caster, :purge_landed, target, source: source)
  end

  # A critical direct heal: the healer's procs on a critical heal (Spell.Procs trigger 147).
  defp apply_state_action(state, _guid, {:heal_crit, healer, target, source}) do
    if hit_from_proc?(state, healer, source),
      do: state,
      else: fire_unit_procs(state, healer, :heal_crit, target, source: source)
  end

  # A Multi-Hit: the attacker's procs on it (Spell.Procs trigger 251) and the victim's (252).
  defp apply_state_action(state, _guid, {:dealt_multi_hit, attacker, victim, source}) do
    state
    |> attacker_procs(attacker, :dealt_multi_hit, victim, source)
    |> multi_hit_taken_procs(attacker, victim, source)
  end

  defp apply_state_action(state, _guid, {:dealt_multi_heal, healer, target, source}),
    do: attacker_procs(state, healer, :dealt_multi_heal, target, source)

  # (A wurm under the ground bursts up where it is moved to: Zone.OreWurms.surfaced/2. The rider of a hoverbike sits on
  # its platform and the pilot's client moves the bike, a Turbocharge 30761 too: a place in the world is not the rider's,
  # and where the bike went is what the client reports.)
  defp apply_state_action(state, _guid, {:forced_move, target, position}) do
    if Mounts.rented?(get_in(state.player_info, [target, :mount])),
      do: state,
      else: state |> forced_move(target, position) |> BezgelorWorld.Zone.OreWurms.surfaced(target)
  end

  # A creature's own move that takes its row's time (`Spell.SupportEffects`).
  defp apply_state_action(state, _guid, {:forced_move, target, position, ms}) do
    %{state | zone_creatures: Creatures.forced_move(state.zone_creatures, target, position, now(), over_ms: ms)}
  end

  # A move the player's own client flies (`Spell.SupportEffects.thrown/2`): its landing costs nothing.
  defp apply_state_action(state, _guid, {:thrown, target, delay_ms, ms}),
    do: BezgelorWorld.Zone.FallDamage.thrown(state, target, delay_ms, ms)

  # A Teleport on a creature (`Spell.Caster`): placed where the location is at once (not blended: its
  # viewers would see it slide across), and stopped as a ForcedMove stops it.
  defp apply_state_action(state, _guid, {:teleport_unit, target, position}) do
    if Map.has_key?(state.player_info, target),
      do: forced_move(state, target, position),
      else: %{
        state
        | zone_creatures:
            Creatures.forced_move(state.zone_creatures, target, position, now(), blend: false)
      }
  end

  defp apply_state_action(state, guid, {:on_hit, cast_id, {:damage, target, _, _} = damage})
       when is_map_key(state.player_info, target) do
    state |> apply_state_action(guid, damage) |> grant_hit(guid, cast_id)
  end

  defp apply_state_action(state, guid, {:on_hit, cast_id, damage}),
    do: apply_creature_damage(state, guid, damage, cast_id)

  # A PositionSwitch (Spatial Shift): the caster and its target change places, from where both stand
  # now. Both or neither: a target that died, left or cannot be moved (aboard a platform, stood in
  # place by its script) keeps the caster where it is.
  defp apply_state_action(state, _guid, {:swap_positions, caster, target}) do
    with true <- impact_target?(state, caster) and impact_target?(state, target),
         {_, _, _} = from <- unit_position(state, caster),
         {_, _, _} = to <- unit_position(state, target),
         {:ok, state} <- put_in_place(state, target, from) do
      carry(state, caster, to, [])
    else
      _ -> state
    end
  end

  defp apply_state_action(state, guid, {:damage, target_guid, amount, source})
       when is_map_key(state.player_info, target_guid) do
    state = damage_player(state, target_guid, amount, guid, 0, source)

    cond do
      amount > 0 ->
        damage_procs(state, guid, target_guid, source)

      match?(%{defense_only?: true}, source) ->
        attacker_procs(state, guid, :dealt_defense_damage, target_guid, source)

      true ->
        state
    end
  end

  # A lasting effect on a player: kept in its info until it expires; crowd
  # control is shown to everyone (ServerEntityCCStateSet).
  defp apply_state_action(state, guid, {:apply_aura, target_guid, aura})
       when is_map_key(state.player_info, target_guid) do
    # A creature's Tether that names its anchor unit, or a player's: the unit is placed where it lands,
    # and the Tether is anchored on it (Zone.TetherAnchors).
    case place_tether_anchor(state, guid, target_guid, aura) do
      {state, nil} ->
        state

      {state, aura} ->
        # Reapplying the summon proxy reports the live bot count, including after a failed spawn.
        # One that came with the player through a change of world has the stacks it had.
        stack_count =
          if aura.spell4_id == Pets.bot_limiter(),
            do: Pets.live_bot_count(state, target_guid),
            else: aura[:carried]

        state =
          change_player_auras(state, target_guid, fn info ->
            PlayerAuras.apply(info, target_guid, aura, now(), stack_count)
          end)

        # (and is no buff newly gained)
        if aura[:carried],
          do: state,
          else:
            state
            |> track_closing_row(target_guid, aura)
            |> psi_charge_landed(guid, target_guid, aura)
            |> buff_procs(guid, target_guid, aura)
            |> aura_gained_procs(guid, target_guid, aura, :aura_gained)
            # (Affinity links its Spellslinger to the ally this way, Spell.Procs trigger 76)
            |> aura_gained_procs(guid, target_guid, aura, :spell_received)
    end
  end

  # CC state 0, a stun (`Spell.InterruptArmor`).
  @cc_stun 0

  # A player's Tether on a creature: its anchor is placed first, and shown once the Tether took.
  defp apply_state_action(state, guid, {:apply_aura, target_guid, %{tether: %{place: _}} = aura})
       when is_map_key(state.player_info, guid) do
    case place_tether_anchor(state, guid, target_guid, aura) do
      {state, nil} ->
        state

      {state, aura} ->
        {state, held?} =
          state
          |> apply_state_action(guid, {:apply_aura, target_guid, aura})
          |> TetherAnchors.settle(target_guid, aura)

        if held?, do: introduce_creature(state, aura.tether.anchor_id)
        state
    end
  end

  defp apply_state_action(state, _guid, {:apply_aura, target_guid, aura}) do
    eligible_threat? = &living_player?(state, &1)
    zone_creatures = Creatures.apply_aura(state.zone_creatures, target_guid, aura, now(), eligible_threat?)
    state = track_closing_row(%{state | zone_creatures: zone_creatures}, target_guid, aura)
    state = taunt_landed(state, target_guid, aura)

    state =
      case BezgelorWorld.Zone.CreatureFactions.aura_applied(state, target_guid, aura, &player_spell_unit(state, &1), now()) do
        {:stood_down, state} -> cancel_creature_casts(state, target_guid)
        state -> state
      end

    by = Map.get(aura, :caster_guid)
    state = path_tool_landed(state, by, target_guid, aura)

    # An interrupting CC that got through stops the creature's cast.
    state =
      if is_integer(aura[:cc_state]) and
           BezgelorWorld.Spell.InterruptArmor.interrupt?(aura.cc_state),
         do: interrupt_creature_cast(state, target_guid, by, aura[:spell4_id]),
         else: state

    # A stun that landed: its caster's procs on stunning a foe (proc trigger 156).
    if aura[:cc_state] == @cc_stun and creature_holds?(state, target_guid, aura),
      do: foe_proc(state, by, target_guid, :stunned_foe, aura_source(aura)),
      else: state
  end

  # Spell.AuraEffects actions: aura removal, interrupt armor, threat, pets,
  # periodic proxies, cast starts and avoided attacks (Zone.AuraHooks).
  defp apply_state_action(state, guid, action) when elem(action, 0) in @aura_actions,
    do: aura_action(state, guid, action)

  # A spell's hit on a gathering node its caster may not gather (Spell.Caster).
  defp apply_state_action(state, _guid, {:node_refused, attacker, target, reason}),
    do: BezgelorWorld.Zone.Harvest.refused(state, attacker, target, reason)

  # Damage to a creature: health, threat, combat and death, told to its viewers.
  defp apply_state_action(state, guid, {:damage, _, _, _} = damage),
    do: apply_creature_damage(state, guid, damage, nil)

  # An item the bags have no room for, sent by mail: true when it went. (`Mail.send_system/2` logs its failure.)
  defp mail_item(character_id, item_id, count) do
    sent =
      BezgelorWorld.Mail.send_system(character_id,
        sender: {:name, "Item Delivery"},
        subject: "Your new item",
        message: "Your bags were full, so your new item was sent to you by mail.",
        items: [{item_id, count}],
        source: "item_use_overflow"
      )

    match?({:ok, _mail}, sent)
  end

  defp grant_hit(state, _guid, nil), do: state

  defp grant_hit(state, guid, cast_id),
    do: update_caster(state, guid, &Caster.cast_on_hit(&1, cast_id, &2, now()))

  defp apply_creature_damage(state, guid, {:damage, target_guid, amount, source}, cast_id) do
    # (read before the hit: a destroyed anchor is gone after it)
    no_foe? =
      BezgelorWorld.Zone.Harvest.node?(state, target_guid) or TetherAnchors.owner(state, target_guid) != nil

    case damage_creature_in_zone(state, target_guid, guid, amount) do
      {{:error, reason}, state} ->
        Logger.debug("Spell damage to #{target_guid} not applied: #{inspect(reason)}")
        state

      {{:ok, :killed, info}, state} ->
        state =
          state
          |> creature_killed(guid, source, info)
          |> attacker_procs(guid, :dealt_damage, target_guid, source)

        state =
          if hit_from_proc?(state, guid, source),
            do: state,
            else: dealt_damage_type_procs(state, guid, target_guid, source)

        # "Killing a foe ..." (proc trigger 1): a broken gathering node is no foe, nor is a Warrior's Tether Anchor.
        state =
          if no_foe?,
            do: state,
            else: state |> fire_unit_procs(guid, :killed_foe, target_guid, source: source) |> kill_links(guid, source)

        grant_hit(state, guid, cast_id)

      {{:ok, :damaged, _}, state} ->
        state
        |> pending_source(target_guid, source)
        |> damage_procs(guid, target_guid, source)
        |> ServiceHooks.dealt_hit(guid)
        |> grant_hit(guid, cast_id)
    end
  end

  defp respawn_creature(state, guid) do
    state = release_riders(state, guid)
    players = fn -> state |> player_positions() |> Map.values() end
    state = %{state | zone_creatures: Creatures.respawn(state.zone_creatures, guid, players)}

    # Its next life starts with no caster: the last life's cooldowns, charges and casts go with it, and the
    # zone does not keep a caster for every creature that ever cast. (A dead creature keeps its own until
    # now, for its casts still waiting for their finish. Casts not gone off yet were interrupted at death.)
    state = %{state | creature_casters: Map.delete(state.creature_casters, guid)}
    state = state |> QuestFoes.respawned(guid) |> EventFoes.placed(guid)
    state = ScriptHooks.creature_respawned(state, guid)
    state = PathHooks.respawned(state, guid)

    # Its next life: a player who had used it up sees it again unless it is still spent for them
    # (`unit_done?/4`: an uncovered discovery); one it is kept from by a gate or a script does not
    # (`introduce_creature/2`).
    state =
      for {player_guid, %{hidden_units: hidden}} <- state.player_info,
          MapSet.member?(hidden, guid),
          reduce: state,
          do: (state -> refresh_hidden(state, player_guid))

    introduce_creature(state, guid)
    state
  end

  # A creature's death: the killing blow's charges, and its death procs (a player's debuff on it).
  defp creature_killed(state, attacker, source, info) do
    state = award_killing_blow_charges(state, attacker, source)

    Enum.reduce(Map.get(info, :procs, []), state, fn {caster, request}, state ->
      cast_for(state, caster, request, now())
    end)
  end

  # A killing blow earns its charges even if the attacker died before credit.
  # Apply the reward rather than submitting a new cast that a ghost cannot make.
  defp award_killing_blow_charges(state, guid, source) do
    with spell4_id when is_integer(spell4_id) <- DesignedLinks.on_killing_blow(source),
         %{caster: caster} = info <- state.player_info[guid] do
      {caster, actions} = Caster.apply_charge_reward(caster, spell4_id, ability_tiers(info))
      Enum.each(actions, &perform_spell_action(state, guid, info, &1))
      put_in(state.player_info[guid].caster, caster)
    else
      _ -> state
    end
  end

  # What an ability casts on its player when it kills a foe (`DesignedLinks.on_kill/1`: Tier 8 Impale's
  # Suit Power), once for each press: `press` is the cast the hit came from (`Spell.Caster`).
  defp kill_links(state, guid, source) do
    with [_ | _] = ids <- DesignedLinks.on_kill(source),
         %{press: press} <- source,
         %{} = info <- state.player_info[guid],
         true <- Map.get(info, :kill_press) != press do
      state = put_in(state.player_info[guid][:kill_press], press)
      Enum.reduce(ids, state, &cast_for(&2, guid, %{spell4_id: &1, target_id: guid}, now()))
    else
      _ -> state
    end
  end

  # A primary and its Multi-Hit use one impact time and report engagement
  # together, but a depleted application is removed before spending the extra strike.
  defp apply_absorb_spend(state, guid, target, strikes, at) when is_list(strikes) do
    {state, spent} =
      Enum.reduce(strikes, {state, 0}, fn amount, {state, total} ->
        {state, spent, depleted} = debit_absorb(state, target, amount, at)
        {remove_spent_absorb(state, target, depleted), total + spent}
      end)

    absorbed_pvp_hit(state, target, guid, spent)
  end

  defp apply_absorb_spend(state, guid, target, amount, at) do
    {state, spent, depleted} = debit_absorb(state, target, amount, at)

    state
    |> absorbed_pvp_hit(target, guid, spent)
    |> remove_spent_absorb(target, depleted)
  end

  defp debit_absorb(state, target, amount, at) do
    case PlayerResources.active_absorb(Map.get(state.player_info, target, %{}), at) do
      %{amount: left, effect_unique_id: owner} ->
        spent = pvp_pool_spent(state, target, amount, fn _info -> left end)
        state = update_player_info(state, target, &PlayerResources.consume_absorb(&1, amount, at))

        # A depleted pool's aura goes next (`remove_spent_absorb/3`), which shows what is left after it.
        if amount >= left,
          do: {state, spent, owner},
          else: {change_player_resources(state, target, &PlayerResources.show_absorb(&1, target, at)), spent, nil}

      nil ->
        {state, 0, nil}
    end
  end

  defp remove_spent_absorb(state, _target, nil), do: state

  defp remove_spent_absorb(state, target, owner) do
    change_player_auras(state, target, fn info ->
      PlayerAuras.remove(info, target, {:effect_unique_id, owner}, :consumed)
    end)
  end

  # A creature takes damage; if it dies, its killers get quest credit. A gathering node is
  # damaged only by a player who may gather it, and one broken is gathered (Zone.Harvest).
  defp damage_creature_in_zone(state, target_guid, attacker_guid, amount) do
    case BezgelorWorld.Zone.Harvest.gate(state, target_guid, attacker_guid) do
      :ok ->
        before = get_in(state.zone_creatures.creatures, [target_guid, :entity, Access.key(:health)]) || 0
        crystal = QuestCrystals.before_hit(state, attacker_guid, target_guid)

        case hurt_creature(state, target_guid, attacker_guid, amount) do
          {{:ok, :killed, _} = result, state} ->
            state = QuestCrystals.hit(state, crystal)
            {result, Harvest.destroyed(state, attacker_guid, target_guid, &broken_credit/3)}

          # A node mined past a health step drops a chunk now (Zone.Harvest.damaged/4), as a quest's crystal or ore does.
          {{:ok, _, _} = result, state} ->
            state = QuestCrystals.hit(state, crystal)
            {result, Harvest.damaged(state, attacker_guid, target_guid, before)}

          other ->
            other
        end

      {:error, reason} ->
        {{:error, {:cannot_gather, reason}},
         BezgelorWorld.Zone.Harvest.refused(state, attacker_guid, target_guid, reason)}
    end
  end

  # A pet that dies goes as a dismissed one does; nobody is credited with a class pet's death (Zone.Pets). A quest's
  # companion (no power owner) falls as any creature does, and leaves its body.
  defp hurt_creature(state, target_guid, attacker_guid, amount) do
    {state, amount} = spare_held_pet(state, target_guid, attacker_guid, amount)

    case Pets.power_owner(state, target_guid) do
      nil -> hurt_other_creature(state, target_guid, attacker_guid, amount)
      owner -> hurt_pet(state, owner, target_guid, attacker_guid, amount)
    end
  end

  defp hurt_pet(state, owner, target_guid, attacker_guid, amount) do
    {result, zone_creatures} =
      Creatures.damage(state.zone_creatures, target_guid, attacker_guid, amount, now())

    state = %{state | zone_creatures: zone_creatures}

    case result do
      {:ok, :killed, _} -> {result, pet_killed(state, owner, target_guid)}
      _ -> {result, state}
    end
  end

  # A killed bot or Geist (`Pets.hurtable?/1`) is gone at once, and its button summons it again. Another class pet,
  # which takes no attack in play, lies where it fell until it is dismissed (a Phantom of Spectral Swarm).
  defp pet_killed(state, owner, guid) do
    if Pets.hurtable?(get_in(state.zone_creatures.creatures, [guid, :spawn_def, :pet])),
      do: Pets.died(state, owner, guid),
      else: stop_dead_creature_casts(state, guid)
  end

  defp hurt_other_creature(state, target_guid, attacker_guid, amount) do
    before =
      get_in(state.zone_creatures.creatures, [target_guid, :entity, Access.key(:health)]) || 0

    # A hit on a Warrior's Tether Anchor counts for nothing, as one on a class pet does.
    anchor? = TetherAnchors.owner(state, target_guid) != nil

    {result, state} =
      case Creatures.damage(state.zone_creatures, target_guid, attacker_guid, amount, now()) do
        {{:ok, :killed, info} = result, zone_creatures} ->
          # Loot.damaged: the first player to hit a creature tags it.
          state = tag(%{state | zone_creatures: zone_creatures}, target_guid, attacker_guid)

          creature = get_in(state.zone_creatures.creatures, [target_guid, :entity])
          state = stop_dead_creature_casts(state, target_guid)
          state = release_riders(state, target_guid)
          # Its threat list is gone, and a dead creature is not ticked again.
          BezgelorWorld.Zone.CreatureCombat.clear_threat_list(target_guid, state.player_info)

          # (a script's spawn that says `credit: false` counts for nothing)
          if match?(%{spawn_def: %{credit: false}}, state.zone_creatures.creatures[target_guid]),
            do: {result, Loot.forget(state, target_guid)},
            else:
              {result,
               credit_kill(
                 state,
                 Enum.reject([attacker_guid | info.participants], &is_nil/1),
                 creature,
                 attacker_guid
               )}

        # (it gave up: what it was casting stops; no kill, so nothing is earned with it)
        {{:ok, _, %{yielded: true}} = result, zone_creatures} ->
          state = stop_dead_creature_casts(%{state | zone_creatures: zone_creatures}, target_guid)
          BezgelorWorld.Zone.CreatureCombat.clear_threat_list(target_guid, state.player_info)
          {result, state}

        {{:ok, _, _} = result, zone_creatures} ->
          {result, tag(%{state | zone_creatures: zone_creatures}, target_guid, attacker_guid)}

        {result, zone_creatures} ->
          {result, %{state | zone_creatures: zone_creatures}}
      end

    if match?({:ok, _, _}, result) and not anchor?,
      do:
        BezgelorWorld.Zone.EventHooks.creature_damaged(
          state,
          attacker_guid,
          target_guid,
          min(amount, before)
        )

    state =
      if anchor?,
        do: state,
        else: ActivityHooks.damaged(state, target_guid, attacker_guid, amount, &script_effect/2)

    {result,
     ScriptHooks.creature_damaged(
       state,
       target_guid,
       attacker_guid,
       amount,
       result,
       &script_effect/2
     )}
  end

  # A gathering node is not tagged: whoever breaks it gathers it (Zone.Harvest.destroyed/3). Nor is a
  # player's Tether anchor, which has nothing to loot (`credit_kill/3`).
  defp tag(state, target_guid, attacker_guid) do
    if BezgelorWorld.Zone.Harvest.node?(state, target_guid) or
         TetherAnchors.owner(state, target_guid) != nil,
      do: state,
      else: Loot.damaged(state, target_guid, attacker_guid)
  end

  # ExpReason.KillCreature
  @xp_reason_kill_creature 2

  # Kill rewards for every player on the creature's threat list, and the
  # killer: loot (BezgelorWorld.Zone.Loot: pinatas for the tagger or every
  # contributor's party), quest kill credit (NexusForever
  # UnitEntity.RewardKiller) and experience (BezgelorWorld.KillExperience; a
  # TODO in NexusForever). `struck_by` is whose blow it was: nil for a script's, whose kill is credited to
  # those on the threat list and is nobody's multi-kill.
  #
  # Nobody is credited with a player's Tether anchor, as with a class pet (`hurt_creature/4`): it is part
  # of that player's ability, and a duel would pay for each one broken.
  defp credit_kill(state, guids, %Entity{guid: guid} = creature, struck_by) do
    if TetherAnchors.owner(state, guid), do: state, else: reward_kill(state, guids, creature, struck_by)
  end

  defp credit_kill(state, _guids, _creature, _struck_by), do: state

  defp reward_kill(state, [killer | _] = guids, %Entity{creature_id: creature_id} = creature, struck_by)
       when is_integer(creature_id) do
    BezgelorWorld.Zone.InstanceHooks.killed(state, creature)
    # A gathering node pays no monster loot or experience (Zone.Harvest.destroyed/3 yields it).
    node? = BezgelorWorld.Zone.Harvest.node?(state, creature.guid)
    state = if node?, do: state, else: Loot.killed(state, killer, guids, creature)
    # A Relic Security Probe gives its Omni-Plasm (Zone.ActiveRelicNodes).
    state = BezgelorWorld.Zone.ActiveRelicNodes.killed(state, killer, creature)
    state = ActivityHooks.killed(state, guids, creature, &script_effect/2)

    # Group members near the kill share it (BezgelorWorld.Group.ZoneHooks). In an instance the
    # whole party there takes its quest credit; its experience stays with `credited`.
    credited =
      state
      |> GroupHooks.credited(Enum.uniq(guids), creature)
      |> Enum.filter(&Map.has_key?(state.player_info, &1))

    quest_credited =
      state
      |> GroupHooks.quest_credited(Enum.uniq(guids), creature)
      |> Enum.filter(&Map.has_key?(state.player_info, &1))

    # combat.kill on the event stream; achievements count it for every credited player (Progress.Feed).
    BezgelorWorld.Zone.EventHooks.killed(state, killer, credited, creature)

    standing = KillClusters.standing(state, creature.guid, creature_id)
    # An instance boss's add gives no experience, or only the first few of a run do.
    {add_pays?, state} = Loot.add_experience(state, creature)
    bit = checklist_bit(state, creature.guid)

    pays? =
      not node? and not Loot.rewardless?(state, creature_id) and not experienceless?(state, creature.guid) and
        not Loot.no_experience?(state, creature.guid) and add_pays?

    # As they stood before the kill moved their quests or reached the next level.
    before = state

    # Double Kill, Triple Kill and so on, for whoever struck the blow: the kills experience is given for.
    state = if pays?, do: KillChains.killed(state, struck_by, creature, now(), &script_effect/2), else: state

    state =
      Enum.reduce(quest_credited, state, fn guid, state ->
        key = unit_key(state, creature.guid, creature_id)

        # What it leaves for their collecting steps, read before the kill moves their quests: a step this kill opens
        # wants the next one.
        bags = PlayerQuests.kill_drops(state.player_info[guid], creature_id, key)
        state = update_quests(state, guid, &PlayerQuests.creature_killed(&1, creature_id, key, standing, bit))
        state = Loot.virtual_killed(state, guid, creature, bags)
        state = update_quests(state, guid, &PlayerPaths.creature_killed(&1, creature_id))
        state = PathHooks.killed(state, guid, creature.guid, creature_id, &script_effect/2)

        # (a kit unit with `"loot": "none"` gives no experience, and so no OmniBits: `Loot.rewardless?/2`)
        # (nor does one its script flags `no_experience`: `Loot.no_experience?/2`)
        # (nor does one that a group member far above the player fought with them: `GroupExperience.withheld?/4`)
        cond do
          # (a boosted player earns none either way: `grant_kill_experience/3`)
          not pays? or guid not in credited or match?(%{boost: true}, state.player_info[guid]) ->
            state

          GroupExperience.withheld?(before, guid, guids, creature.guid) ->
            tell_withheld(state, guid, creature)

          true ->
            grant_kill_experience(state, guid, creature)
        end
      end)

    if pays?,
      do: GroupRenown.killed(before, killer, credited, creature)

    state
  end

  # Nobody is credited: an event that asks to keep the creature alive has lost it all the same.
  defp reward_kill(state, [], %Entity{} = creature, _struck_by),
    do: ActivityHooks.lost(state, creature, &script_effect/2)

  defp reward_kill(state, _guids, _creature, _struck_by), do: state

  # Said once for each group and zone, and only for a kill that is worth something at the player's level.
  defp tell_withheld(state, guid, creature) do
    info = state.player_info[guid]
    level = state.entities[guid].level || 1
    group = BezgelorWorld.Group.Manager.group_id(info.character.id)

    if info[:withheld_told] == group or
         KillExperience.for_kill(creature.creature_id, creature.level || 1, level, state.zone_id) ==
           0 do
      state
    else
      line = BezgelorProtocol.Packets.World.Chat.ServerChat.system(GroupExperience.message())
      send_packet_to_player(state, guid, line)

      %{
        state
        | player_info: Map.put(state.player_info, guid, Map.put(info, :withheld_told, group))
      }
    end
  end

  # A script's spawn that says `experience: false` (Script.Actions): a Steamglider of Steamglider Flurry.
  defp experienceless?(state, guid),
    do: match?(%{spawn_def: %{experience: false}}, Map.get(state.zone_creatures.creatures, guid))

  # A boosted player (LevelScaling.boost_level/2) earns no kill experience: the mall's units are
  # level 50 and would otherwise be a levelling shortcut. Quest and event rewards are unchanged.
  defp grant_kill_experience(state, guid, creature) do
    update_quests(state, guid, fn info, entity ->
      if info[:boost] == true do
        {info, []}
      else
        level = entity.level || 1
        {id, creature_level, world} = {creature.creature_id, creature.level || 1, state.zone_id}

        # At the level cap a kill gives the player nothing, and counts for the guild only.
        if KillExperience.capped?(level) do
          worth = KillExperience.for_guild(id, creature_level, level)
          PlayerQuests.guild_experience(info, worth, @xp_reason_kill_creature)
        else
          PlayerQuests.grant_xp(info, KillExperience.for_kill(id, creature_level, level, world), @xp_reason_kill_creature)
        end
      end
    end)
  end

  # A cast of a spell that an achievement counts (AchievementTypes type 26: the Geyser Gully's leap).
  defp count_cast(state, guid, spell4_id) do
    if BezgelorData.AchievementIndex.lookup(:spell_cast, spell4_id) != [],
      do: publish_progress(state, guid, {:spell_cast, spell4_id})
  end

  # Achievements, titles and reputation (BezgelorWorld.Progress): a message to
  # the player's tracker, never a wait.
  defp publish_progress(state, guid, event) do
    case state.player_info do
      %{^guid => %{character: %{id: id}}} -> Progress.publish(id, event)
      _ -> :ok
    end
  end

  # Property 7 (BaseHealth).
  defp player_max_health(properties, entity),
    do: PlayerProperties.max_health(properties, entity.max_health || 100)

  # The player's properties (base: class and level; value: with equipment) and
  # health, after the zone has computed them.
  # Equipment changed: the player's character sheet shows the new properties (every property, as at
  # world entry and on a level-up: ServerEntityPropertiesUpdate). Current health and shield
  # stay within their new capacities.
  defp push_equipment_stats(state, guid, previous_info) do
    with %{properties: _, character: character, connection: connection} = info <-
           Map.get(state.player_info, guid),
         %Entity{} = entity <- Map.get(state.entities, guid) do
      # The values the client is sent carry the auras (a stance's Max Health), as the maximum
      # the server keeps does; the base stays the class and level base.
      effective = PlayerResources.effective_properties(info)
      max_health = player_max_health(effective, entity)
      health = if entity.health == 0, do: 0, else: min(entity.health || max_health, max_health)
      entity = %{entity | max_health: max_health, health: health}

      {info, shield_updates} =
        PlayerResources.clamp_equipment_shield(info, guid, previous_info, effective)

      send_player_stats(entity, character, shown_properties(entity, info), connection)
      send_shown_maxima(state, entity, info)

      send_packet_to_players(
        state,
        %ServerEntityHealthUpdate{unit_id: guid, health: health},
        guid
      )

      deliver(state, guid, shield_updates)

      %{
        state
        | entities: Map.put(state.entities, guid, entity),
          player_info: Map.put(state.player_info, guid, info)
      }
    else
      _ -> state
    end
  end

  # Scale player `guid` to `level` (BezgelorWorld.LevelScaling) or end its scaling (nil after
  # `LevelScaling.normalize/2`).
  defp apply_effective_level(state, guid, level) do
    rescale(state, guid, fn info ->
      Map.put(
        info,
        :effective_level,
        LevelScaling.normalize(level, Map.get(info.character, :level) || 1)
      )
    end)
  end

  # The level boost of a world with flag 8 (LevelScaling.boost_level/2): on while the player is
  # alive in the world, off while it is dead (its corpse, its release and the Holo-Crypt).
  defp apply_boost(state, guid, false) do
    case Map.get(state.player_info, guid) do
      %{boost: true} -> rescale(state, guid, &Map.put(&1, :boost, false))
      _ -> state
    end
  end

  defp apply_boost(state, guid, true) do
    real = get_in(state.player_info, [guid, :character, Access.key(:level)]) || 1

    case Map.get(state.player_info, guid) do
      %{boost: true} ->
        state

      %{} ->
        if LevelScaling.boost_level(state.zone_id, real),
          do: rescale(state, guid, &Map.put(&1, :boost, true)),
          else: state

      nil ->
        state
    end
  end

  # Re-derive a player's level after `change` (its properties, equipment, shield and the zone's
  # Stat 11): its properties are computed again as on an equipment change, its health and shield
  # keep their fraction of the new maximum (a corpse stays at 0), and the zone's players are told
  # its effective level in Stat 11 (0: none). Nobody is killed by a change.
  defp rescale(state, guid, change) do
    with %{character: character} = info0 <- Map.get(state.player_info, guid),
         %Entity{} = entity <- Map.get(state.entities, guid) do
      old_shield = PlayerResources.shield(info0)
      old_shield_max = PlayerResources.shield_max(info0)
      info = change.(info0)
      effective = LevelScaling.effective_level(info)
      state = put_in(state.player_info[guid], info)
      state = BezgelorWorld.EquipmentRefresh.refresh(state, guid)

      # Health keeps its fraction of the maximum (a corpse stays at 0).
      info = state.player_info[guid]
      max_health = player_max_health(PlayerResources.effective_properties(info), entity)
      old_max = max(entity.max_health || max_health, 1)

      health =
        if entity.health == 0,
          do: 0,
          else: max(div((entity.health || 0) * max_health, old_max), 1)

      state = put_in(state.entities[guid], %{entity | health: health})

      Logger.info(
        "[LevelScaling] #{guid} effective level #{inspect(effective)} (level #{character.level})"
      )

      send_packet_to_players(state, %ServerEntityStatUpdateInteger{
        unit_id: guid,
        stat: ServerEntityStatUpdateInteger.stat_mentor_level(),
        value: effective || 0
      })

      # The new maximums first. The shield then keeps its fraction of its own: no clamp against
      # the old gear.
      state = push_equipment_stats(state, guid, state.player_info[guid])

      change_player_resources(
        state,
        guid,
        &PlayerResources.rescale_shield(&1, guid, old_shield, old_shield_max)
      )
    else
      _ -> state
    end
  end

  # Rally (BezgelorWorld.LevelScaling.rally_level/2): a rallied run scales a player above its
  # level down to it on entry. Anywhere else the newcomer's own Stat 11 is cleared, for a
  # client coming out of a rallied run.
  defp rally_on_entry(state, guid, connection) do
    real = get_in(state.player_info, [guid, :character, Access.key(:level)]) || 1
    rally = LevelScaling.rally_level(Map.get(state.zone_data, :instance), state.zone_id)

    case rally && LevelScaling.normalize(rally, real) do
      level when is_integer(level) ->
        apply_effective_level(state, guid, level)

      _ ->
        # Not rallied: a level 50 world (flag 8) boosts a player below the cap while alive.
        case rally == nil && LevelScaling.boost_level(state.zone_id, real) do
          level when is_integer(level) ->
            alive? = (get_in(state.entities, [guid, Access.key(:health)]) || 0) > 0
            apply_boost(state, guid, alive?)

          _ ->
            send_stat(connection, guid, ServerEntityStatUpdateInteger.stat_mentor_level(), 0)
            state
        end
    end
  end

  defp send_stat(connection, guid, stat, value) do
    packet = %ServerEntityStatUpdateInteger{unit_id: guid, stat: stat, value: value}
    {:ok, writer} = ServerEntityStatUpdateInteger.write(packet, PacketWriter.new())

    Connection.send_packet(
      connection,
      ServerEntityStatUpdateInteger.opcode(),
      PacketWriter.to_binary(writer)
    )
  end

  # The properties the client is shown: the player's own with its auras' modifiers (a
  # sprint's MoveSpeedMultiplier, the riding spells' MountSpeedMultiplier), as
  # `send_modified_property/3` sends each one. A full update without them would put the
  # client back at its base speed while the auras last.
  defp shown_properties(entity, info), do: player_unit(entity, info).properties

  # The maximums a player's nameplate and target frame are drawn against: BaseHealth (7) and
  # ShieldCapacityMax (41). The other players are told them whenever they change; every other
  # property goes to the player alone.
  @shown_maxima [7, 41]

  defp send_shown_maxima(state, entity, info) do
    max_health = (entity.max_health || 0) / 1
    max_shield = PlayerResources.shield_max(info) / 1

    send_packet_to_players(
      state,
      %ServerEntityPropertiesUpdate{
        unit_id: entity.guid,
        properties: [{7, max_health, max_health}, {41, max_shield, max_shield}]
      },
      entity.guid
    )
  end

  defp player_faction(info),
    do: PlayerAuras.faction(info) || Map.get(info.character, :faction_id) || 166

  # The properties of a player as the client takes them: `{id, base, value}`, by id.
  defp property_values(entity, character, properties) do
    base = PlayerProperties.base(Map.get(character, :class), entity.level || 1)

    properties
    |> Enum.filter(fn {id, value} -> is_integer(id) and id in 0..255 and is_number(value) end)
    |> Enum.sort()
    |> Enum.map(fn {id, value} -> {id, Map.get(base, id, value), value} end)
  end

  defp send_player_stats(entity, character, properties, connection, entering? \\ false) do
    values = property_values(entity, character, properties)

    # On entry also: may resurrect others (NexusForever
    # ResurrectionManager.SendInitialPackets).
    initial =
      if entering?, do: [%ServerResurrectionState{rez_type: @rez_spell_caster_location}], else: []

    for packet <-
          [
            %ServerEntityPropertiesUpdate{unit_id: entity.guid, properties: values},
            %ServerPlayerHealthUpdate{unit_id: entity.guid, health: entity.health}
          ] ++ initial do
      {:ok, writer} = packet.__struct__.write(packet, PacketWriter.new())

      Connection.send_packet(
        connection,
        packet.__struct__.opcode(),
        PacketWriter.to_binary(writer)
      )
    end
  end

  # A player's view is looked at as they move, so who stands still was not sent a ship that comes by on its round
  # (`Creatures`, `far_view`), and kept one that had flown on: once a second the units seen from afar are sent to the
  # players in range who do not have them, and taken from those out of range, as a move does (`Creatures.view_diff/7`), but not
  # from who stands on one: a move spares only who sits in it.
  defp show_far_units(%{player_info: players}, _now) when map_size(players) == 0, do: :ok

  defp show_far_units(state, now) do
    for guid <- Creatures.far_units(state.zone_creatures),
        %{entity: %{position: at}} = unit <- [Creatures.get(state.zone_creatures, guid, now)],
        not Map.get(unit, :despawned, false) do
      viewers = BezgelorWorld.CreatureViewers.viewers(guid)

      for {player, %{connection: connection} = info} <- state.player_info,
          %Entity{position: position} <- [state.entities[player]] do
        if connection in viewers do
          unless Creatures.kept_from_afar?(unit, at, position) or rides?(info, guid), do: take_unit(guid, connection)
        else
          if Creatures.seen_from_afar?(unit, at, position) and not unseen?(info, guid) and
               BezgelorProtocol.CreatureView.shown_to?(unit, player),
             do: show_unit(unit, connection)
        end
      end
    end

    :ok
  end

  # Sits in the unit, or stands on it by what its client last said (its place is then relative to the unit).
  defp rides?(%{vehicle: %{guid: guid}}, guid), do: true
  defp rides?(info, guid), do: match?(%{fall_platform: true, fall_platform_unit: ^guid}, info)

  defp show_unit(%{entity: %{guid: guid}} = unit, connection) do
    BezgelorWorld.CreatureViewers.add(guid, connection)
    send(connection, {:remember_creature, guid})

    for {opcode, data} <- BezgelorProtocol.CreatureView.packets_for(unit),
        do: Connection.send_packet(connection, opcode, data)
  end

  defp take_unit(guid, connection) do
    {:ok, writer} = ServerEntityDestroy.write(%ServerEntityDestroy{guid: guid}, PacketWriter.new())
    Connection.send_packet(connection, :server_entity_destroy, PacketWriter.to_binary(writer))
    send(connection, {:forget_creature, guid})
    BezgelorWorld.CreatureViewers.remove(guid, connection)
  end

  # A creature (re)appeared, e.g. respawned after its corpse despawned: players
  # in view range that don't know it get its ServerEntityCreate now rather than
  # at their next view sync (which only runs as they move).
  @view_range 200.0
  defp introduce_creature(state, guid), do: introduce_creature(state, guid, state.player_info)

  # (`as`: how the creature is sent this once)
  defp introduce_creature(state, guid, players, as \\ & &1) do
    with %{entity: %{position: position}} = creature <-
           Creatures.get(state.zone_creatures, guid, now()),
         false <- Map.get(creature, :despawned, false) do
      viewers = BezgelorWorld.CreatureViewers.viewers(guid)
      packets = creature |> as.() |> BezgelorProtocol.CreatureView.packets_for()

      seen? = fn player_position ->
        from = BezgelorWorld.Zone.Platforms.seen_from(creature, position)

        if Map.get(creature, :spawn_def)[:far_view],
          do: Creatures.seen_from_afar?(creature, from, player_position),
          else: distance(player_position, from) <= @view_range
      end

      # (Not to a player it is kept from, `unseen_units/1`: an uncovered discovery that respawned
      # came back into the view of the player who uncovered it. Not to another player than the one a
      # unit is for, `CreatureView.shown_to?/2`. Nor to one in the Void it is not in: the view sync brings it when
      # they are back.)
      for {player_guid, %{connection: connection} = info} <- players,
          BezgelorProtocol.CreatureView.shown_to?(creature, player_guid),
          connection not in viewers,
          not unseen?(info, guid),
          %Entity{position: player_position} <- [state.entities[player_guid]],
          seen?.(player_position),
          Planes.shows?(PlayerAuras.planes(info), creature) do
        BezgelorWorld.CreatureViewers.add(guid, connection)
        send(connection, {:remember_creature, guid})

        Enum.each(packets, fn {opcode, data} ->
          Connection.send_packet(connection, opcode, data)
        end)
      end
    end

    :ok
  end

  # A ground cast's field unit (Spell.FieldUnit): created now (it has the guid the cast named as
  # its primary target) for every player in view, and taken away at the latest after its longest
  # stay.
  defp spawn_field_unit(state, field) do
    case Creatures.spawn_dynamic(state.zone_creatures, FieldUnit.spawn_def(field)) do
      {{:ok, guid}, zone_creatures} ->
        state = %{state | zone_creatures: zone_creatures}
        introduce_creature(state, guid)
        Process.send_after(self(), {:despawn_field_unit, guid}, FieldUnit.max_lifetime_ms())
        state

      {{:error, reason}, _} ->
        Logger.warning("[Spell] field unit #{field.creature_id} not spawned: #{inspect(reason)}")
        state
    end
  end

  defp despawn_field_unit(state, guid) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{spawn_def: %{field_unit: _}} ->
        state = release_riders(state, guid)
        %{state | zone_creatures: Creatures.remove(state.zone_creatures, guid)}

      _ ->
        state
    end
  end

  # Is a summoner still in its fight (Zone.Summons)? A player always (its creatures go with it,
  # Summons.left/2); a creature while it is in combat.
  defp summoner_fighting?(state, owner, now) do
    is_map_key(state.player_info, owner) or
      match?(%{ai: %{state: :combat}}, Creatures.get(state.zone_creatures, owner, now))
  end

  # The nearest unit within `radius` of a trap at `position` that its owner may hurt and that
  # meets the trap's prerequisite (Zone.Traps).
  @doc false
  # (Public for the test that holds it to the search over whole units.)
  def trap_foe(state, owner, position, radius, prerequisite) do
    with %{} = info <- Map.get(state.player_info, owner),
         %Entity{} = entity <- Map.get(state.entities, owner),
         # Every armed trap asks four times a second: only the units within its reach are built, and its
         # owner's only when there is one.
         [_ | _] = reached <-
           spell_world(state).units_near_where.(position, radius + 2.0, fn u ->
             u.guid != owner and not FieldUnit.field_unit?(u) and
               distance(u.position, position) <= radius + (Map.get(u, :hit_radius) || 1.0)
           end) do
      owner_unit = spell_unit(state, entity, info)

      reached
      |> Enum.filter(fn u ->
        Unit.shown_to_caster?(u, owner_unit) and Caster.damageable?(u, owner_unit) and
          BezgelorWorld.Spell.Prerequisite.met?(prerequisite, u)
      end)
      |> Enum.min_by(&distance(&1.position, position), fn -> nil end)
      |> case do
        nil -> nil
        u -> u.guid
      end
    else
      _ -> nil
    end
  end

  # The field unit (Spell.FieldUnit) a bot's channel is cast at, where the channel's target stands now, for one whose
  # area stays on the ground (`DesignedLinks.field_hit/1`: Barrage); nil for any other cast, or at no target.
  defp pet_cast_field(_state, pet, %{target_id: pet}), do: nil

  defp pet_cast_field(state, pet, %{target_id: target, spell4_id: spell4_id}) do
    with %{} = hit <- DesignedLinks.field_hit(spell4_id),
         %{position: {_, _, _} = point} <- spell_world(state).unit.(target),
         %{} = caster <- spell_world(state).unit.(pet) do
      FieldUnit.new(hit, point, caster)
    else
      _ -> nil
    end
  end

  # The unit `owner`'s pets of a summon spell are sent at: its target, when it may hurt that and the summon's button
  # reaches it (`Spell.Caster.bot_target?/4`), else the unit its cast took. A friend, a corpse or a foe out of reach
  # may be selected while the button finds a foe in its lane.
  defp pet_cast_target(state, owner, info, summon_spell4_id, taken) do
    selected = Map.get(info, :target) || 0

    with true <- selected not in [0, taken],
         %Entity{} = entity <- state.entities[owner],
         %{} = unit <- spell_world(state).unit.(selected),
         button = Caster.pet_button(summon_spell4_id),
         true <- Caster.bot_target?(unit, player_unit(entity, info), button, state.zone_id) do
      selected
    else
      _ -> taken
    end
  end

  # A pickup's owner, when it lives, stands within `radius` of it and meets its prerequisite
  # (Zone.Traps); else nil. Its reach is measured as a foe's is (`trap_foe/5`).
  @doc false
  def trap_collector(state, owner, position, radius, prerequisite) do
    with true <- living_player?(state, owner),
         entity = Map.fetch!(state.entities, owner),
         # Asked four times a second: the owner's unit is built only when it is near.
         true <- distance(entity.position, position) <= radius + 1.0,
         unit = spell_unit(state, entity, Map.fetch!(state.player_info, owner)),
         true <- BezgelorWorld.Spell.Prerequisite.met?(prerequisite, unit) do
      owner
    else
      _ -> nil
    end
  end

  # The nearest unit within `radius` of a trap at `position` that its owner may heal, the owner included,
  # and that meets the trap's prerequisite with the owner as the other unit (Zone.Traps). Never a trap: it is
  # a unit of its owner's faction, so one without a prerequisite (42837, 37079) would set itself off. A dead owner
  # casts nothing, so the trap waits for its owner to live again (or to run out).
  defp trap_ally(state, owner, position, radius, prerequisite) do
    traps = Traps.traps(state)

    with true <- living_player?(state, owner),
         %{} = info <- Map.get(state.player_info, owner),
         %Entity{} = entity <- Map.get(state.entities, owner),
         [_ | _] = reached <-
           spell_world(state).units_near_where.(position, radius + 2.0, fn u ->
             not FieldUnit.field_unit?(u) and not is_map_key(traps, u.guid) and
               distance(u.position, position) <= radius + (Map.get(u, :hit_radius) || 1.0)
           end) do
      owner_unit = spell_unit(state, entity, info)

      reached
      |> Enum.filter(fn u ->
        BezgelorWorld.Spell.SupportEffects.healable?(u, owner_unit) and
          BezgelorWorld.Spell.Prerequisite.met?(prerequisite, u, owner_unit)
      end)
      |> Enum.min_by(&distance(&1.position, position), fn -> nil end)
      |> case do
        nil -> nil
        u -> u.guid
      end
    else
      _ -> nil
    end
  end

  # None of the traps that a player's cast placed waits any more (Zone.Traps): the cast is over, and its ServerSpellFinish
  # goes out. What the spell put on the player for the traps' time (it lets a Medic without a party use the activator) goes
  # with the last trap of that spell: a second press only renews it, so it may bear the id of either cast.
  defp end_placing_cast({owner, cast_id, spell4_id}, state) do
    case state.player_info[owner] do
      %{caster: %{finishing: %{^cast_id => _}}} ->
        finish = &BezgelorWorld.Zone.SpellFinish.traps_gone(state, &1, owner, cast_id)
        state = update_finishing_caster(state, owner, finish)

        if Enum.any?(Traps.waiting_casts(state), &match?({^owner, _, ^spell4_id}, &1)),
          do: state,
          else: aura_action(state, owner, {:remove_auras, owner, {:spell4, spell4_id}, :removed, []})

      _ ->
        state
    end
  end

  # What a timed hit does as it lands: `landed`, or for a targeted hit (`blocked` not nil,
  # `Spell.Caster.targeted_hit?/2`) whose line from the caster to the target the terrain now
  # covers (BezgelorWorld.Sight.clear?/3, where both stand now), `blocked` instead: the hit
  # misses. Telegraph hits have no check. A unit no longer found counts as clear.
  #
  # A row that asks for a jump (`{:if_jumping, guid, jumping?}`, `Spell.Caster` `lands/5`) is asked it now.
  #
  # Nor does a hit in flight reach a player who slipped into the Void meanwhile (`plane_reaches?/3`).
  defp impact_actions(state, caster, target, landed, blocked) do
    {asked, landed} = Enum.split_with(landed, &match?({:if_jumping, _, _}, &1))
    landed = Caster.landing_results(caster_of(state, caster), landed)

    if Enum.all?(asked, &jump_as_asked?(state, &1)) and plane_reaches?(state, caster, target) and
         hostile_impact_allowed?(state, caster, target, landed),
      do: impact_in_sight(state, caster, target, landed, blocked),
      else: []
  end

  defp jump_as_asked?(state, {:if_jumping, guid, jumping?}),
    do: BezgelorWorld.Zone.Jump.jumping?(get_in(state.player_info, [guid, :jump])) == jumping?

  # The planes a view is asked for in: the world's for a viewer who is not in the zone.
  defp viewer_planes(state, viewer) do
    case Map.get(state.player_info, viewer) do
      nil -> Planes.world()
      info -> PlayerAuras.planes(info)
    end
  end

  # The units a viewer knows that are in no plane they see. (In the world's plane there are none, and nothing is asked.)
  defp out_of_plane(state, planes, known, leaving) do
    if planes == Planes.world() do
      []
    else
      for guid <- MapSet.difference(known, MapSet.new(leaving)),
          %{} = unit <- [Map.get(state.zone_creatures.creatures, guid)],
          not Planes.shows?(planes, unit),
          do: guid
    end
  end

  # A viewer who is out of the Void again (a question with a `limit`) is told of the fight and the interrupt armor the
  # unit has with its create (`CreatureView.packets_for/1`), and of the rest after the last create.
  defp caught_up(view, _state, _unit, nil), do: view

  defp caught_up(view, state, unit, _limit) do
    caster = Map.get(state.creature_casters, unit.entity.guid)
    starts = if caster, do: Caster.running_starts(caster), else: []

    for {key, [_ | _] = packets} <- [
          catch_up:
            Creatures.armor_catch_up(unit) ++
              BezgelorWorld.Zone.CreatureCombat.catch_up(unit, now()),
          catch_up_after: BezgelorWorld.Zone.CreatureCombat.catch_up_after(unit, starts, now())
        ],
        into: view,
        do: {key, packets}
  end

  # ... and of the lasting effects of all the units that enter in one message (`AuraPackets.running/3`), which one of
  # them carries: each cast with every unit that holds it, among those the viewer knows and the players.
  defp with_effects([{first, view} | rest] = entering, state, known, limit) when limit != nil do
    now = now()

    auras = fn guid ->
      case Map.get(state.zone_creatures.creatures, guid) do
        %{ai: %{state: at}, auras: %{} = auras} when at != :dead -> auras
        _ -> %{}
      end
    end

    held = for {guid, _} <- entering, do: {guid, auras.(guid)}

    casts =
      for {_, a} <- held, cast <- AuraPackets.running_casts(a, now), into: MapSet.new(), do: cast

    if MapSet.size(casts) == 0 do
      entering
    else
      others =
        for(guid <- known, do: {guid, auras.(guid)}) ++
          for {guid, info} <- state.player_info, do: {guid, Map.get(info, :auras) || %{}}

      [
        {first, Map.put(view, :effects_list, AuraPackets.running(held ++ others, casts, now))}
        | rest
      ]
    end
  end

  defp with_effects(entering, _state, _known, _limit), do: entering

  # At most `limit` of the units entering a view, the nearest first; all of them without one.
  defp nearest_units(entering, _position, nil), do: entering

  defp nearest_units(entering, position, limit) do
    entering
    |> Enum.sort_by(fn {_guid, unit} -> distance(unit.entity.position, position) end)
    |> Enum.take(limit)
  end

  # Does what unit `caster` does reach unit `target` in the planes they are in now (BezgelorWorld.Planes)? True when
  # either is no unit of the zone. (`stored`: the caster as an effect it left behind has it, for one that is gone.)
  defp plane_reaches?(state, caster, target, stored \\ nil) do
    with %{} = caster <- plane_unit(state, caster) || stored,
         %{} = target <- plane_unit(state, target) do
      Planes.reaches?(caster, target)
    else
      _ -> true
    end
  end

  defp plane_unit(state, guid) do
    case {Map.get(state.player_info, guid), Map.get(state.zone_creatures.creatures, guid)} do
      {%{} = info, _} -> %{type: :player, planes: PlayerAuras.planes(info)}
      {nil, %{} = creature} -> %{type: :creature, planes: Planes.of_creature(creature)}
      _ -> nil
    end
  end

  # A lasting effect's tick (`run_periodic_auras/2`) between a player in the Void and a creature does nothing, except
  # one of the very spell that holds the player there (Avatus's Dimensional Rift 70511).
  defp tick_reaches?(state, guid, aura) do
    plane_reaches?(state, aura.caster_guid, guid, get_in(aura, [:periodic, :caster])) or
      Enum.any?(Map.values(Map.get(state.player_info[guid] || %{}, :auras, %{})), fn a ->
        is_map_key(a, :planes) and a.spell4_id == aura.spell4_id
      end)
  end

  defp caster_of(state, guid) do
    case Map.get(state.player_info, guid) do
      %{caster: caster} -> caster
      _ -> Map.get(state.creature_casters, guid)
    end
  end

  # Rejuvenator's heal over time and Nullifier's Affliction each have one slot across Medics (stack
  # groups 1763 and 1524). Only an accepted application takes over the closing heal or hit
  # (`Spell.Caster` `closing_row_delay/2`). Keep the owner through the expiry sweep so that a
  # late zone still knows which cast to close, even when several impacts are already due.
  defp track_closing_row(state, target, %{closing_row: marker, effect_unique_id: id}) do
    auras =
      case state.player_info[target] do
        nil -> Creatures.auras(state.zone_creatures, target)
        info -> Map.get(info, :auras, %{})
      end

    if match?(%{closing_row: ^marker}, auras[id]) do
      {:closing_row, slot, application} = marker
      pending = Map.get(state, :closing_rows, %{})
      Map.put(state, :closing_rows, Map.put(pending, slot, application))
    else
      state
    end
  end

  defp track_closing_row(state, _target, _aura), do: state

  # Retire the winning marker even if either unit left or died. A superseded impact still releases
  # its cast's finish hold through complete_impact_results/4, without touching the current owner.
  defp take_closing_row(state, landed) do
    case List.keytake(landed, :closing_row, 0) do
      nil ->
        {state, landed}

      {{:closing_row, slot, application}, actions} ->
        case Map.get(state, :closing_rows, %{}) do
          %{^slot => ^application} = pending ->
            {Map.put(state, :closing_rows, Map.delete(pending, slot)), actions}

          _ ->
            {state, nil}
        end
    end
  end

  @cc_root 2

  # Admission at launch does not protect an in-flight attack from a truce,
  # team change, or ended duel. Use the same gate as the player's health debit
  # before settling the hit, announcing it, or spending either defense.
  # A pet counts as its owner (`Pets.with_owner_side/2`), a player's Tether anchor as its caster.
  defp hostile_impact_allowed?(state, caster, target, landed) do
    hostile_hit? =
      Enum.any?(landed, fn
        # A pull's delayed Root lands separately, without a damage row of its own.
        {:apply_aura, ^target, %{cc_state: @cc_root}} -> true
        {:swap_positions, ^caster, ^target} -> true
        {:resolve_hit, ^target, _hit} -> true
        {:damage, ^target, _amount, _source} -> true
        {:avoided, ^target, _attacker, _source} -> true
        _ -> false
      end)

    victim = side_owner(state, target) || target

    case {hostile_hit?, Map.get(state.player_info, victim), Map.get(state.entities, victim)} do
      {true, %{}, %Entity{health: health}} ->
        attacker = Pets.owner(state, caster) || caster
        DuelHooks.health_after_hit(state, victim, attacker, health) != :drop

      _ ->
        true
    end
  end

  defp impact_in_sight(state, _caster, _target, landed, nil),
    do: resolve_impact_actions(state, landed)

  defp impact_in_sight(state, caster, target, landed, blocked) do
    with {_, _, _} = from <- unit_position(state, caster),
         {_, _, _} = to <- unit_position(state, target),
         false <- BezgelorWorld.Sight.clear?(state.zone_id, from, to) do
      Logger.debug("[Spell] #{caster}'s hit on #{target} did not land: no line of sight",
        zone_id: state.zone_id
      )

      blocked
    else
      _ -> resolve_impact_actions(state, landed)
    end
  end

  # The player a landing Transference (effect type 5) restores, with its health and shield as they are now: other hits
  # may have come in since the cast.
  defp drain_to(state, %{effect: %{effectType: 5}, caster: %{guid: guid} = caster}) do
    with %{} = info <- state.player_info[guid], %Entity{} = entity <- state.entities[guid] do
      {shield, max_shield} = PlayerResources.shield_values(info)
      Map.merge(caster, %{health: entity.health, max_health: entity.max_health, shield: shield, max_shield: max_shield})
    else
      _ -> nil
    end
  end

  defp drain_to(_state, _hit), do: nil

  # A forced deflect leaves :avoided. Even after the roll, a creature can refuse
  # damage, so keep the grant with the hit until the zone accepts it.
  defp resolve_impact_actions(state, [{:on_hit, cast_id} | landed]) do
    Enum.map(resolve_impact_actions(state, landed), fn
      {:damage, _, _, _} = damage -> {:on_hit, cast_id, damage}
      action -> action
    end)
  end

  defp resolve_impact_actions(state, landed) do
    Enum.flat_map(landed, fn
      {:resolve_hit, target, hit} ->
        at = now()

        case damage_impact_unit(state, target, at) do
          nil ->
            []

          victim ->
            opts = [now: at, drain_to: drain_to(state, hit)] ++ live_damage_auras(state, hit.caster.guid)

            victim
            |> Caster.resolve_hit(hit, opts)
            |> Enum.map(fn
              {:consume_absorb, guid, damage} -> {:consume_absorb, guid, {:at, at, damage}}
              action -> action
            end)
        end

      {:resolve_health_heal, target, heal} ->
        at = now()

        case heal_impact_unit(state, target, at) do
          nil -> []
          unit -> Caster.resolve_health_heal(unit, heal, at)
        end

      action ->
        [action]
    end)
  end

  # A unit as a heal that was on its way finds it: a creature (a pet, an escort) as well as a player.
  defp heal_impact_unit(state, guid, at) do
    case state.player_info[guid] do
      nil ->
        with %{} = creature <- state.zone_creatures.creatures[guid] do
          creature
          |> Unit.from_creature()
          |> Map.put(:personal_damage_modifiers, Auras.personal_damage_modifiers(Map.get(creature, :auras, %{})))
        end

      info ->
        with %Entity{} = entity <- state.entities[guid] do
          own = entity.health || 0

          # (the shield and the properties for the part of a heal that goes to the shield)
          {_own, _active_own, _active_auras, properties, shield, max_shield} =
            player_combat_properties(entity, info, at)

          %{
            type: :player,
            guid: entity.guid,
            health: own,
            max_health: entity.max_health || own,
            shield: shield,
            max_shield: max_shield,
            properties: Map.merge(properties, Map.get(entity, :properties) || %{}),
            personal_damage_modifiers: Auras.personal_damage_modifiers(Map.get(info, :auras, %{}))
          }
          |> Mounts.as_fighter(info[:mount])
        end
    end
  end

  # An impact must release its hold even if the target died, left, or was
  # blocked. If it landed, its result packet has already been queued.
  defp complete_impact_results(state, guid, landed, update) do
    Enum.reduce(Caster.impact_result_ids(landed), state, fn cast_id, state ->
      update.(state, guid, fn caster -> Caster.finish_impact_result(caster, cast_id) end)
    end)
  end

  # A missile's target is still there to be hit: a player of the zone with health, or a creature
  # of the zone that is not dead.
  defp impact_target?(state, guid) do
    if is_map_key(state.player_info, guid) do
      match?(
        %Entity{health: health} when is_integer(health) and health > 0,
        Map.get(state.entities, guid)
      )
    else
      case Map.get(state.zone_creatures.creatures, guid) do
        nil -> false
        %{ai: %{state: :dead}} -> false
        _ -> true
      end
    end
  end

  # The units a hazard's blast spares (`Hazards.blast/3`: players, here with their pets), the players it catches
  # marked with their respite from the next one. (A hazard that earlier work of the tick took away casts nothing.)
  defp hazard_blast(state, guid, now) do
    with %{} = creature <- Map.get(state.zone_creatures.creatures, guid) do
      {spared, caught} = BezgelorWorld.Zone.Hazards.blast(creature, combat_players(state), now)
      pets = for player <- spared, {pet, _} <- state.player_info[player][:pets] || %{}, do: pet

      {spared ++ pets,
       Enum.reduce(caught, state, fn {player, until}, state ->
         update_player_info(state, player, &Map.put(&1, :blast_respite_until, until))
       end)}
    else
      nil -> {[], state}
    end
  end

  # An idle creature on a walk stops when a player turns to it (`Creatures.hold_wander/3`).
  defp hold_wander(state, unit_id, now) do
    case Creatures.hold_wander(state.zone_creatures, unit_id, now) do
      same when same === state.zone_creatures -> state
      zone_creatures -> %{state | zone_creatures: zone_creatures}
    end
  end

  # The zone's players as creature combat sees them.
  # The work of creature tick `n` (`{:creature_tick_run, n, started_us}`). The clock is read between
  # its parts; a slow tick is logged with each part's time (Zone.TickPhases).
  defp run_creature_tick(n, started_us, state) do
    now = now()
    t0 = TickPhases.now_us()

    {zone_creatures, casts} =
      Observe.creature_tick(state.zone_id, fn ->
        Creatures.tick(state.zone_creatures, combat_players(state), now,
          idle: rem(n, @idle_ticks) == 0
        )
      end)

    state = %{state | zone_creatures: zone_creatures}
    t1 = TickPhases.now_us()

    # Class pets follow or attack (Zone.Pets).
    {state, pet_casts} = Pets.tick(state, now)

    # Players' traps go off (Zone.Traps): their owners cast the traps' spells.
    placing = Traps.waiting_casts(state)

    {state, trap_casts} =
      Traps.tick(
        state,
        now,
        &trap_foe(state, &1, &2, &3, &4),
        &trap_collector(state, &1, &2, &3, &4),
        &trap_ally(state, &1, &2, &3, &4)
      )

    # Summoned creatures whose time is up, or whose summoner's fight ended, go (Zone.Summons).
    state = Summons.tick(state, now, &summoner_fighting?(state, &1, now))
    # Tether anchors whose unit, caster or player is gone end (Zone.TetherAnchors).
    state = TetherAnchors.tick(state, tether_anchor_ops(now))
    # A platform that comes to players who stand still, whose views nothing else looks over, is shown to them.
    {coming, state} = BezgelorWorld.Zone.Platforms.coming(state, now, @view_range)
    Enum.each(coming, &introduce_creature(state, &1))
    # The lifts go where the players on them want (Zone.Lifts).
    state = Lifts.tick(state, now)
    state = BezgelorWorld.Zone.Platforms.tick(state, now)
    if rem(n, @idle_ticks) == 0, do: show_far_units(state, now)
    t2 = TickPhases.now_us()

    state =
      Enum.reduce(trap_casts, state, fn {owner, request}, state ->
        update_caster(state, owner, &Caster.cast(&1, request, &2, now))
      end)

    state = Enum.reduce(placing -- Traps.waiting_casts(state), state, &end_placing_cast/2)

    state =
      Enum.reduce(casts ++ pet_casts, state, fn
        {guid, %{cancel_casts: true}}, state ->
          state |> cancel_creature_casts(guid) |> clear_creature_cooldowns(guid)

        {guid, %{pull_to: position} = request}, state ->
          state = pull_onto(state, request.target_id, position)
          request = with_aim(state, guid, Map.delete(request, :pull_to))
          update_creature_caster(state, guid, &Caster.cast(&1, request, &2, now))

        # A mine's blast, but for whom it is not meant and who has just been caught by another (Zone.Hazards).
        {guid, %{blast: true} = request}, state ->
          {spared, state} = hazard_blast(state, guid, now)
          request = with_aim(state, guid, request |> Map.delete(:blast) |> Map.put(:spared, spared))
          update_creature_caster(state, guid, &Caster.cast(&1, request, &2, now))

        {guid, request}, state ->
          state
          |> aim_creature_cast(guid, request, now)
          |> update_creature_caster(guid, &Caster.cast(&1, with_aim(state, guid, request), &2, now))
      end)

    t3 = TickPhases.now_us()
    state = ScriptHooks.creatures_ticked(state, @creature_tick_ms, now, &script_effect/2)
    # The paths' once-a-second work, a look round for every scanbot that is out, keeps out of the idle tick: every idle
    # creature has its turn in that one. Both began with the zone's first tick and would stay together, so the tick
    # that was the longest anyway would do both. Due then, it runs on the next tick and stays there. With no
    # player in the zone the idle tick may be the only one (Zone.EmptyZone), and does it.
    state =
      if rem(n, @idle_ticks) == 0 and MapSet.size(state.players) > 0,
        do: state,
        else: PathHooks.tick(state, now, &script_effect/2)

    t4 = TickPhases.now_us()

    state =
      state
      |> run_periodic_auras(now)
      |> then(&%{&1 | zone_creatures: Creatures.expire_auras(&1.zone_creatures, now)})
      # (its own side first: what an ended aura casts at its holder asks who is a foe)
      |> BezgelorWorld.Zone.CreatureFactions.tick(now)
      |> creature_auras_ended()

    t5 = TickPhases.now_us()

    state =
      state
      # Before the persistence check, which takes a stopped rider's trail.
      |> settle_board_riders()
      # Before it too: a buff that lasts in combat (903), put on by the hit that began the fight, stays.
      |> update_players_in_combat()
      |> expire_player_auras(now)
      |> BezgelorWorld.Zone.AllyListeners.tick(now, ally_listener_ops(now))
      |> regenerate_players()
      |> regenerate_shields(now)
      |> arm_endurance_tick()
      |> then(&%{&1 | zone_creatures: Creatures.regen_shields(&1.zone_creatures, now, @creature_tick_ms)})

    if rem(n, @idle_ticks) == 0, do: GroupHooks.report(state)
    state = if rem(n, @resource_ticks) == 0, do: regenerate_resources(state), else: state
    # Swimmers who come into a circle of air or leave one (Zone.AirCircles), before their breath is looked at.
    state = AirCircles.tick(state, now, air_circle_ops(now))
    # Swimmers' breath, once a second (Zone.Breath): only players in the water or with a meter.
    state =
      if rem(n, @idle_ticks) == 0,
        do: BezgelorWorld.Zone.Breath.tick(state, &damage_player(&1, &2, &3, nil, &4)),
        else: state

    # Vanity pets catch up with owners who stand still, once a second.
    state = if rem(n, @idle_ticks) == 0, do: AppearanceHooks.follow_owners(state), else: state
    t6 = TickPhases.now_us()
    state = if rem(n, @idle_ticks) == 0, do: Loot.tick(state, now), else: state
    t7 = TickPhases.now_us()
    # Who has whom, once a second (Zone.PlayerViews).
    state = if rem(n, @idle_ticks) == 0, do: sync_all_player_views(state), else: state
    t8 = TickPhases.now_us()
    # The live events' plugs for whoever came near, once a second (Zone.LiveEventPlugs).
    state = if rem(n, @idle_ticks) == 0, do: LiveEventPlugs.sync(state), else: state
    # Whether the zone is empty and quiet, looked at once a second (Zone.EmptyZone); the slow-tick
    # threshold read again (Zone.TickPhases).
    state =
      if rem(n, @idle_ticks) == 0,
        do: state |> EmptyZone.looked() |> TickPhases.refresh(),
        else: state

    state = TickPhases.finish(state, started_us, t0, t1, t2, t3, t4, t5, t6, t7, t8)
    {:noreply, state}
  end

  defp air_circle_ops(now),
    do: %{
      cast: fn state, unit, request ->
        update_creature_caster(state, unit, &Caster.cast(&1, request, &2, now))
      end,
      remove: fn state, guid, cast_id ->
        aura_action(state, guid, {:remove_auras, guid, {:cast_id, cast_id}, :removed, []})
      end,
      show: fn state, guid, %module{} = packet ->
        with %{connection: connection} <- state.player_info[guid] do
          {:ok, writer} = module.write(packet, PacketWriter.new())
          Connection.send_packet(connection, module.opcode(), PacketWriter.to_binary(writer))
        end
      end
    }

  @doc "The players of a zone's state as the creatures' fight rules read them (`Zone.CreatureCombat`)."
  @spec combat_players(map()) :: BezgelorWorld.Zone.CreatureCombat.players()
  def combat_players(state) do
    for {guid, info} <- state.player_info,
        %Entity{} = entity <- [Map.get(state.entities, guid)],
        into: %{} do
      {guid,
       %{
         position: entity.position,
         hit_radius: 1.0,
         faction: player_faction(info),
         alive?: (entity.health || 0) > 0,
         level: entity.level || 1,
         connection: info.connection,
         target: info.target,
         # The unit whose activate spell it is casting, and its respite from mines (Zone.Hazards).
         activating: activating(info),
         blast_respite_until: Map.get(info, :blast_respite_until),
         stealthed?: PlayerAuras.stealthed?(info),
         arriving?: Arrival.arriving?(info),
         aggro_immune?:
           PlayerAuras.aggro_immune?(info) or Mounts.aggro_immune?(Map.get(info, :mount)),
         reputation: ReputationCache.get(Map.get(info.character, :id)),
         # The standings its ReputationModify auras give (Zone.CreatureCombat: no aggro from a
         # creature of a faction they make it friendly or neutral with).
         reputation_overrides: PlayerAuras.reputation_overrides(info),
         # What its client is not shown, and the world for line of sight (BezgelorWorld.Sight).
         unseen: out_of_sight(info),
         # The planes it is seen in and sees (BezgelorWorld.Planes).
         planes: PlayerAuras.planes(info),
         world_id: state.zone_id
       }}
    end
  end

  # The unit a player is using: the one its pending ClientActivateUnitCast names, or nil.
  defp activating(%{caster: %{pending: pending}}) when map_size(pending) > 0,
    do: Enum.find_value(pending, fn {_id, cast} -> Map.get(cast, :activate_unit) end)

  defp activating(_info), do: nil

  # The units this player's client is not sent (`hidden_units/2`): kept out by a visibility gate,
  # used up or held back by the zone, or taken out of their view by a script (`{:hide_from, ...}`:
  # the landed transport of Levian Bay until the arrival cinematic ends). The zone-entry sync reads
  # this set, so a unit a script hid as the player entered is not sent with the rest.
  defp unseen_units(info),
    do:
      [:gated_units, :hidden_units, :script_hidden]
      |> Enum.map(&(Map.get(info, &1) || MapSet.new()))
      |> Enum.reduce(&MapSet.union/2)

  # The units this player does not see, for a fight: those their client is not sent, but for one a script keeps before
  # them once used (`{:keep_used, ...}`: a longhorn that was tipped over and gets up angry). That one is in sight while
  # the client still has it: once out of range it is not sent again (`unseen_units/1`), so it does not fight either.
  defp out_of_sight(info),
    do:
      info
      |> Map.get(:hidden_units, MapSet.new())
      |> MapSet.difference(
        MapSet.filter(Map.get(info, :kept_units, MapSet.new()), &has?(info, &1))
      )
      |> MapSet.union(Map.get(info, :gated_units) || MapSet.new())
      |> MapSet.union(Map.get(info, :script_hidden) || MapSet.new())

  defp has?(info, unit_id),
    do: Map.get(info, :connection) in BezgelorWorld.CreatureViewers.viewers(unit_id)

  @doc """
  Whether a unit is one this player's client is not sent (`unseen_units/1`). A script's say or yell
  does not reach such a player either (`Zone.ScriptHooks`).
  """
  def unseen?(info, unit_id),
    do:
      Enum.any?(
        [:gated_units, :hidden_units, :script_hidden],
        &MapSet.member?(Map.get(info, &1) || MapSet.new(), unit_id)
      )

  # Run a Caster function for a creature (given its caster and spell unit) and
  # perform the actions: packets to the zone's players, scheduled execution and
  # damage. Its own cast results and cooldowns have no one to go to.
  defp update_creature_caster(state, guid, fun) do
    case Creatures.get(state.zone_creatures, guid, now()) do
      %{entity: _} = creature ->
        had = Map.get(state.creature_casters, guid)
        caster = had || Caster.new()

        {caster, actions} =
          case Function.info(fun, :arity) do
            {:arity, 1} ->
              fun.(caster)

            {:arity, 2} ->
              fun.(caster, state |> spell_creature(creature) |> with_owner_power(state, guid))
          end

        # What a cast is aimed at is noted now, before its hits can take that unit away. (A player's pet casts as its
        # owner does: its casts end with their target.)
        caster = if Pets.owner(state, guid), do: caster, else: Caster.note_targets(caster, &player_side?(state, &1))

        # A creature with no caster gets none for nothing (a late execute or finish of its last life's cast,
        # a cast that was refused): a blank one would only stay in the map.
        state =
          if had == nil and caster == Caster.new(),
            do: state,
            else: put_creature_caster(state, guid, caster)

        perform_creature_actions(state, guid, actions)

      nil ->
        state
    end
  end

  # A player in the zone, or the pet of one.
  defp player_side?(state, guid),
    do: is_map_key(state.player_info, guid) or is_map_key(state.player_info, Pets.owner(state, guid))

  # Is creature `guid` in a fight with a unit that is here and alive?
  defp fights_on?(state, guid) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{ai: %{state: :combat, threat_table: threat}} ->
        Enum.any?(threat, fn {foe, _} ->
          entity = Map.get(state.entities, foe) || get_in(state.zone_creatures.creatures, [foe, :entity])
          entity != nil and (entity.health || 0) > 0
        end)

      _ ->
        false
    end
  end

  # A creature's cast state, and with the creature what its held casts show who comes into view later
  # (`Caster.held_view/1`, read by `BezgelorProtocol.CreatureView.packets_for/1`).
  defp put_creature_caster(state, guid, caster) do
    state = %{state | creature_casters: Map.put(state.creature_casters, guid, caster)}
    creature = Map.get(state.zone_creatures.creatures, guid) || %{}

    case {Caster.held_view(caster), Map.get(creature, :held_casts, [])} do
      {same, same} ->
        state

      {[], _} ->
        %{
          state
          | zone_creatures:
              Creatures.update(state.zone_creatures, guid, &Map.delete(&1, :held_casts))
        }

      {held, _} ->
        %{
          state
          | zone_creatures:
              Creatures.update(state.zone_creatures, guid, &Map.put(&1, :held_casts, held))
        }
    end
  end

  # A creature as spells see it; a player's pet with its owner's duel and match (Zone.Pets.with_owner_side/2).
  defp spell_creature(state, creature),
    do: creature |> Unit.from_creature() |> Pets.with_owner_side(state.player_info)

  # The mark of the fight a creature is in, when it began; nil outside one.
  defp current_fight(state, guid) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{ai: %{} = ai} -> if AI.in_combat?(ai), do: ai.combat_start_time
      _ -> nil
    end
  end

  # A hazard that holds its spell on (Zone.Hazards) lets go of it when nobody has it in view any more; it starts
  # again for the next one who does.
  defp stop_unseen_hazard(state, guid) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{held_casts: _} = creature ->
        if BezgelorWorld.Zone.Hazards.unseen?(creature),
          do: cancel_creature_casts(state, guid),
          else: state

      _ ->
        state
    end
  end

  # A pet casts with its owner's power (Zone.Pets.with_owner_power/2); other creatures with their own.
  defp with_owner_power(unit, state, guid) do
    case Pets.power_owner(state, guid) do
      nil -> unit
      owner -> Pets.with_owner_power(unit, unit_of(state, owner, now()))
    end
  end

  # A creature's attack with a telegraph (a script's auto-attack list, a GM's override) is placed
  # facing its target, as a script's cast is (`ScriptHooks`' creature_cast): its rotation is turned
  # to the target first. Before, the telegraph was placed along whatever rotation the creature had
  # last been given (its spawn facing, or a cast before), while its model faced the target.
  defp aim_creature_cast(state, guid, %{spell4_id: spell4_id, target_id: target}, now)
       when is_integer(target) and target > 0 and target != guid do
    with [_ | _] <- BezgelorData.Store.get_spell4_telegraphs(spell4_id),
         %{entity: _} = c <- Creatures.get(state.zone_creatures, guid, now),
         %{position: {_, _, _} = at} <- unit_of(state, target, now) do
      yaw =
        BezgelorCore.Telegraph.angle_to(
          BezgelorWorld.Zone.CreatureCombat.current_position(c, now),
          at
        )

      %{
        state
        | zone_creatures:
            Creatures.update(
              state.zone_creatures,
              guid,
              &put_in(&1, [:entity, Access.key(:rotation)], {yaw, 0.0, 0.0})
            )
      }
    else
      _ -> state
    end
  end

  defp aim_creature_cast(state, _guid, _request, _now), do: state

  # The actions of a creature's cast (update_creature_caster/3), and the hits its missiles land
  # later (`{:creature_spell_impact, ...}`).
  defp perform_creature_actions(state, guid, actions) do
    Enum.reduce(actions, state, fn
      {:spawn_field_unit, field}, state ->
        spawn_field_unit(state, field)

      {:despawn_field_unit, unit_id}, state ->
        despawn_field_unit(state, unit_id)

      {:despawn_field_unit, unit_id, delay_ms}, state ->
        Process.send_after(self(), {:despawn_field_unit, unit_id}, delay_ms)
        state

      # (its cast was over before: `{:cast_over, id}`)
      {:late_finish, data}, state ->
        send_near_creature(state, guid, :server_spell_finish, data)
        state

      # A multiphase cast is over and its Finish waits for its auras: its facing goes as if that had gone out.
      {:cast_over, _cast_id}, state ->
        %{
          state
          | zone_creatures:
              Creatures.update(
                state.zone_creatures,
                guid,
                &BezgelorWorld.Zone.CreatureCombat.cast_finished(&1, now())
              )
        }

      # A cast finished: a facing held for it goes shortly after (CreatureCombat.cast_finished/2).
      {:to_all, :server_spell_finish, data}, state ->
        send_near_creature(state, guid, :server_spell_finish, data)

        %{
          state
          | zone_creatures:
              Creatures.update(
                state.zone_creatures,
                guid,
                &BezgelorWorld.Zone.CreatureCombat.cast_finished(&1, now())
              )
        }

      # ... and so it does when the field its cast laid took nobody, whose Finish comes with the field's end.
      {:cast_settled, _cast_id}, state ->
        creatures =
          Creatures.update(state.zone_creatures, guid, &BezgelorWorld.Zone.CreatureCombat.cast_finished(&1, now()))

        %{state | zone_creatures: creatures}

      {:to_all, opcode, data}, state ->
        send_near_creature(state, guid, opcode, data)
        state

      {:schedule, delay_ms, cast_id}, state ->
        Process.send_after(self(), {:creature_spell_execute, guid, cast_id}, max(delay_ms, 0))
        state

      # A telegraphed cast: the creature turns to its telegraphs' facing and holds it.
      {:hold_facing, yaw}, state ->
        %{
          state
          | zone_creatures:
              Creatures.update(
                state.zone_creatures,
                guid,
                &BezgelorWorld.Zone.CreatureCombat.hold_facing(&1, yaw)
              )
        }

      {:schedule_finish, delay_ms, cast_id}, state ->
        Process.send_after(self(), {:creature_spell_finish, guid, cast_id}, max(delay_ms, 0))
        state

      # A proxied spell with its own delay.
      {:delayed_cast, delay_ms, request}, state ->
        request = Map.put(request, :fight, current_fight(state, guid))
        Process.send_after(self(), {:creature_delayed_cast, guid, request}, max(delay_ms, 0))
        state

      # A hit timed by the spell's missile (Spell.Missile): it lands when the missile arrives.
      {:impact, delay_ms, target, landed, blocked}, state ->
        Process.send_after(
          self(),
          {:creature_spell_impact, guid, target, landed, blocked},
          max(delay_ms, 0)
        )

        state

      {:damage, _target, _amount, _source} = action, state ->
        # A pet's damage is its owner's (threat, kill credit; Zone.Pets).
        apply_state_action(state, Pets.owner(state, guid) || guid, action)

      {:apply_aura, _target, _aura} = action, state ->
        apply_state_action(state, guid, action)

      {:consume_absorb, _target, _amount} = action, state ->
        apply_state_action(state, guid, action)

      {:absorb_hit, _target, _amount, _source} = action, state ->
        apply_state_action(state, guid, action)

      # A creature's or pet's hit on a gathering node lands nothing, and there is nobody to tell.
      {:node_refused, _attacker, _target, _reason}, state ->
        state

      # Encounter scripts and the simulator: which units a creature's spell hit.
      {:spell_success, spell4_id, hit}, state ->
        ScriptHooks.creature_spell(state, guid, spell4_id, hit, &script_effect/2)

      # Its RavelSignal rows reached units (`Spell.Caster`): the creature's scripts' on_ravel_signal.
      {:ravel_signal, spell4_id, signals}, state ->
        ScriptHooks.ravel_signal(state, guid, spell4_id, signals, &script_effect/2)

      # The cast ran to its end, not interrupted: the creature's scripts' on_cast_completed.
      {:spell_completed, spell4_id, hit}, state ->
        # A held facing is let go a moment after the cast has gone off (CreatureCombat.cast_done/2).
        state = %{
          state
          | zone_creatures:
              Creatures.update(
                state.zone_creatures,
                guid,
                &BezgelorWorld.Zone.CreatureCombat.cast_done(&1, now())
              )
        }

        state = ScriptHooks.creature_cast_completed(state, guid, spell4_id, hit, &script_effect/2)

        # No retail DespawnUnit row: spend this tank after SpellFinish, using the
        # normal despawn so that the captured unit returns on its spawn timer.
        if spell4_id == @fuel_explosion and
             match?(
               %{entity: %{creature_id: @fuel_tank}},
               Creatures.get(state.zone_creatures, guid, now())
             ) do
          apply_state_action(state, guid, {:despawn_unit, guid, 1})
        else
          state
        end

      action, state when elem(action, 0) in @aura_actions ->
        apply_state_action(state, guid, action)

      {:set_busy, _, _, _} = action, state ->
        apply_state_action(state, guid, action)

      {:despawn_unit, _, _} = action, state ->
        apply_state_action(state, guid, action)

      {:summon_creature, _, _} = action, state ->
        apply_state_action(state, guid, action)

      {:housing_plant, _, _, _} = action, state ->
        apply_state_action(state, guid, action)

      # Its own Teleport (Gromka's ends of the room): it is moved within the zone.
      {:teleport_unit, _, _} = action, state ->
        apply_state_action(state, guid, action)

      # A ForcedMove row that moves the creature itself (Pounce, a charge, a blink to its
      # target: Spell.SupportEffects), as a player's cast does.
      {:forced_move, _, _} = action, state ->
        apply_state_action(state, guid, action)

      {:forced_move, _, _, _} = action, state ->
        apply_state_action(state, guid, action)

      # A trampoline's launch: the thrown player's landing costs nothing.
      {:thrown, _, _, _} = action, state ->
        apply_state_action(state, guid, action)

      # A cooldown change its cast puts on another unit (CooldownReset, ModifySpellCooldown on a target: the
      # Academy's first bosses reset the group's cooldowns as each Shield and Destroy begins).
      {:modify_cooldown_of, _, _, _, _, _} = action, state ->
        apply_state_action(state, guid, action)

      # A creature's heal (an Enslaved Augmentor's Rejuvenate on its Slaver): it was dropped here, so the channel ran,
      # the icon showed and no health came back (a community tester, in game). The heal lands as a player's does
      # (`apply_state_action/3`: a player's health, or the friendly creature's). A pet's heal is its owner's, as its
      # damage is (the Esper's Companion).
      {:heal, _target, _amount} = action, state ->
        apply_state_action(state, Pets.owner(state, guid) || guid, action)

      # That heal's procs, as a tick of its heal over time sets them off (run_periodic_auras/2).
      {:dealt_heal, _healer, _target, _source} = action, state ->
        apply_state_action(state, guid, action)

      _other, state ->
        state
    end)
  end

  # -- auras (Spell.Auras, Zone.PlayerAuras, Zone.Creatures) -------------------

  # Periodic auras due a tick on creatures and players (DoTs, HoTs, periodic
  # proxies): combat logs to the zone, damage and heals through the normal
  # paths (threat, death, kill credit), proxies cast by the aura's caster.
  # O(units holding auras).
  defp run_periodic_auras(state, now) do
    {zone_creatures, creature_ticks} = Creatures.due_ticks(state.zone_creatures, now)
    state = %{state | zone_creatures: zone_creatures}

    {state, player_ticks} =
      Enum.reduce(state.player_info, {state, []}, fn {guid, info}, {state, ticks} ->
        case PlayerAuras.advance_ticks(info, now) do
          {_info, []} ->
            {state, ticks}

          {info, due} ->
            {put_in(state.player_info[guid], info), ticks ++ Enum.map(due, &{guid, &1})}
        end
      end)

    Enum.reduce(creature_ticks ++ player_ticks, state, fn {guid, aura}, state ->
      victim = unit_of(state, guid, now)
      holds = victim && field_holds(state, victim, aura, now)

      case if(holds == :inside and not tick_reaches?(state, guid, aura),
             do: :other_plane,
             else: holds
           ) do
        # (In another plane than its caster: this tick does nothing. The field is asked first, so that one that is over goes.)
        :other_plane ->
          state

        nil ->
          state

        :left ->
          state

        :gone ->
          aura_action(state, guid, {:remove_auras, guid, {:cast_id, aura.cast_id}, :removed, []})

        :inside ->
          # A damage tick is announced to the clients only while its caster is in the zone
          # (they drop the cast with the unit): `Caster.periodic_tick/3`. A periodic Proxy's caster
          # prerequisite reads the player as its own casts do, in combat or not: Sprint's Kinetic
          # Drive row (73046, prerequisite 24579) never ticked while that was missing.
          caster_unit =
            if match?(%{kind: :proxy}, aura.periodic),
              do: proc_unit(state, aura.caster_guid, now),
              else: unit_of(state, aura.caster_guid, now)

          present? = Map.has_key?(state.player_info, aura.caster_guid) or caster_unit != nil

          attacker = periodic_attacker(state, victim, aura)

          # Only untagged periodic damage needs eligibility and live threat controls.
          opts =
            cond do
              is_map_key(aura.periodic, :kind) ->
                [caster_present: present?, now: now, caster_unit: caster_unit]

              victim.type == :player and
                  DuelHooks.health_after_hit(state, guid, attacker, victim.health) == :drop ->
                [damage_allowed?: false]

              true ->
                [caster_present: present?, now: now, caster_unit: caster_unit] ++
                  live_damage_auras(state, aura.caster_guid)
            end

          # An evading creature rejects damage even if the tick rolled a result.
          evading? = Map.get(victim, :evading?, false)

          ticked = with_live_creature_lookup(aura, state)

          Enum.reduce(Caster.periodic_tick(ticked, victim, opts), state, fn
            {:to_all, opcode, data}, state ->
              send_near_unit(state, guid, opcode, data)
              state

            {:damage, _target, _amount, _source} = damage, state ->
              apply_state_action(state, attacker, damage)

            # The untagged periodic snapshot deals damage. HoTs do not fire critical-hit procs.
            {:dealt_crit, caster, target, source}, state
            when not evading? and not is_map_key(aura.periodic, :kind) ->
              attacker_procs(
                state,
                caster,
                :dealt_periodic_crit,
                target,
                periodic_proc_source(aura, source)
              )

            # A deflected tick can fire defender procs without opening creature combat.
            {:avoided, defender, caster, source}, state when not evading? ->
              avoidance_procs(state, defender, caster, periodic_proc_source(aura, source))

            # A player or a friendly creature (a HoT on M.A.C. of the Combat Training Room).
            {:heal, _target, _amount} = heal, state ->
              apply_state_action(state, aura.caster_guid, heal)

            # The healer's procs on a heal (a tick lands as a heal too).
            {:dealt_heal, _healer, _target, _source} = landed, state ->
              apply_state_action(state, aura.caster_guid, landed)

            {:heal_threat, healer, target, threat}, state ->
              HealThreat.apply(state, healer, target, threat)

            {:modify_vital, target, vital, delta}, state ->
              modify_vital(state, target, vital, delta)

            {:vital_share, _target, _vital, _share} = action, state ->
              apply_state_action(state, aura.caster_guid, action)

            # The health a player's own spell takes is no hit, as a drain is not.
            {:health_cost, target, amount}, state ->
              damage_player(state, target, amount, target, 0, :vital_drain)

            {:heal_shield, _target, _amount} = action, state ->
              aura_action(state, aura.caster_guid, action)

            {:reboot_shield, _target} = action, state ->
              aura_action(state, aura.caster_guid, action)

            {:consume_shield, _target, _amount} = action, state ->
              aura_action(state, aura.caster_guid, action)

            # A tick on a player's absorb: its procs, before the pool is spent (triggers 130 and 131).
            {:absorb_hit, _target, _amount, _source} = action, state ->
              apply_state_action(state, attacker, action)

            {:consume_absorb, target, amount}, state ->
              apply_state_action(state, attacker, {:consume_absorb, target, {:at, now, amount}})

            {:threat, _creature, _attacker, _change} = threat, state ->
              aura_action(state, aura.caster_guid, threat)

            # A tick that wakes a sleeper (`Caster` `cc_breaks/2`).
            {:remove_auras, _target, _selector, _reason, _opts} = action, state ->
              aura_action(state, aura.caster_guid, action)

            {:proxy_tick, caster_guid, request}, state ->
              cast_for(state, caster_guid, request, now)

            {:proxy_pulse, caster_guid, pulse}, state ->
              proxy_pulse(state, caster_guid, pulse, now)

            _other, state ->
              state
          end)
      end
    end)
  end

  # A periodic aura's caster is stored without the creature lookup (`Spell.Unit.storable/1`): it gets a
  # current one for this tick.
  defp with_live_creature_lookup(%{periodic: %{caster: %{} = caster}} = aura, state) do
    live = Map.put(caster, :creature_near?, creature_near_fun(state))
    put_in(aura.periodic.caster, live)
  end

  defp with_live_creature_lookup(aura, _state), do: aura

  # Retain proc ancestry for these tick events without changing ordinary damage procs.
  defp periodic_proc_source(%{periodic: periodic}, source),
    do: %{source | root_spell4_id: Map.get(periodic, :root_spell4_id, source.root_spell4_id)}

  # Against a player, a lingering pet aura still uses the owner's damage rules after despawn.
  defp periodic_attacker(state, %{type: :player}, aura) do
    case Pets.owner(state, aura.caster_guid) || get_in(aura, [:periodic, :caster, :owner_guid]) do
      owner when is_integer(owner) and owner > 0 -> owner
      _ -> aura.caster_guid
    end
  end

  defp periodic_attacker(_state, _victim, aura), do: aura.caster_guid

  # Already-launched hits and periodic damage keep their original roll or stats
  # but use the source's current control auras, including any removals.
  defp live_damage_auras(state, guid) do
    auras =
      case state.player_info[guid] do
        nil -> Creatures.auras(state.zone_creatures, guid)
        info -> Map.get(info, :auras, %{})
      end

    [
      threat_control: ThreatControl.damage_auras(auras),
      blinds: Blind.auras(auras),
      attacker_personal_modifiers: Auras.personal_damage_modifiers(auras)
    ]
  end

  # A creature's spell unit for ending its casts (Caster.interrupt/4): its properties and
  # cooldown modifiers, so a cooldown started by a closed ChargeRelease window keeps them;
  # only the guid when the creature is no longer on the map.
  defp creature_unit(_state, guid, %{thresholds: thresholds}) when map_size(thresholds) == 0,
    do: %{guid: guid}

  defp creature_unit(state, guid, _caster),
    do: state.zone_creatures |> Creatures.get(guid, now()) |> creature_unit_of() || %{guid: guid}

  defp creature_unit_of(%{entity: _} = creature), do: Unit.from_creature(creature)
  defp creature_unit_of(_creature), do: nil

  # Is the one who holds an aura of a creature's field still in it at its tick (GitHub #2304)? `:gone` once its creature is no
  # longer on the map or knows the field no more. (What the field puts on the creature itself is nothing to step out of.)
  defp field_holds(
         state,
         %{guid: guid} = victim,
         %{caster_guid: caster_guid, cast_id: cast_id} = aura,
         now
       )
       when caster_guid != guid and cast_id != nil do
    caster = Map.get(state.creature_casters, caster_guid)
    until = Map.get(aura, :field_until)

    cond do
      caster != nil and Caster.field_stands?(caster, cast_id) ->
        case unit_of(state, caster_guid, now) do
          nil ->
            :gone

          unit ->
            if Caster.left_field?(caster, cast_id, victim, unit, now), do: :left, else: :inside
        end

      until != nil and (caster == nil or Caster.field_gone?(until, now)) ->
        :gone

      true ->
        :inside
    end
  end

  defp field_holds(_state, _victim, _aura, _now), do: :inside

  # A unit (player or creature) as spells see it, or nil.
  defp unit_of(state, guid, now) do
    case Map.get(state.player_info, guid) do
      nil ->
        with %{entity: _} = c <- Creatures.get(state.zone_creatures, guid, now),
             do: spell_creature(state, c)

      info ->
        with %Entity{} = entity <- state.entities[guid], do: combat_unit(entity, info, now)
    end
  end

  # Put spells on a player and take others off (Zone.SpecHooks): the ones that
  # left have their auras removed, the new ones are cast by the player as
  # lasting passives (not user initiated).
  defp apply_spec_auras(state, guid, remove, cast, cooldown_auras \\ %{}) do
    state =
      Enum.reduce(remove, state, fn spell4_id, state ->
        change_player_auras(
          state,
          guid,
          &PlayerAuras.remove(&1, guid, {:spell4, spell4_id}, :removed)
        )
      end)

    state = end_amp_buffs(state, guid, SpecHooks.amp_buffs_ended(state, guid, remove))
    now = now()

    cast
    |> Enum.reduce(state, fn spell4_id, state ->
      update_caster(state, guid, fn caster, unit ->
        request = %{
          spell4_id: spell4_id,
          user_initiated: false,
          restore_cooldown_auras: cooldown_auras
        }

        Caster.cast(caster, request, unit, now)
      end)
    end)
    |> sync_pet_death_effects(guid)
  end

  # The lasting buffs AMPs that left had cast on the player (`SpecHooks.amp_buffs_ended/3`) come off, and
  # a cast under way that would still put one on is stopped (Tactician's 77183 waits 1 s for its row's delay).
  defp end_amp_buffs(state, _guid, %{casts: []}), do: state

  defp end_amp_buffs(state, guid, %{buffs: buffs, casts: casts}) do
    Logger.debug("[Ability] #{guid}: AMP buffs #{inspect(buffs)} end with their AMPs", zone_id: state.zone_id)
    cancelled = Caster.cast_results().spell_cancelled

    state
    |> update_caster(guid, fn caster ->
      {caster, actions, _stopped} = Caster.interrupt_matching(caster, &(&1.id in casts), cancelled, guid)
      {caster, actions}
    end)
    |> change_player_auras(
      guid,
      &PlayerAuras.remove(&1, guid, fn aura -> aura.spell4_id in buffs end, :removed, caster_guid: guid)
    )
  end

  # The player's long persistent buffs (`CarriedBuffs.lasting/2`), written down for the next login while they are in
  # the game.
  defp write_buffs(state, guid) do
    info = state.player_info[guid]
    now = now()
    if info, do: CarriedBuffs.store(buffs_owner(info), CarriedBuffs.lasting(info[:auras] || %{}, now), now)
  end

  # Whose buffs are written: nobody's while the table has some that could not be read. They wait for the next entry.
  # (A character is a struct, or a plain map.)
  defp buffs_owner(%{buffs_unread: true}), do: nil
  defp buffs_owner(info), do: Map.get(Map.get(info, :character) || %{}, :id)

  # The persistent buffs of a player who leaves, to another world or out of the game, written down for the next login
  # (which may come before any other world: a logout on the loading screen). An empty list too, when the last of them
  # is in its last second. Of a player without one nothing is written: the table has none, or
  # rows that are still needed, such as what a login failed to read or what came with the player and is not on yet.
  defp carried_buffs(info, now) do
    auras = Map.get(info, :auras) || %{}
    buffs = CarriedBuffs.of(auras, now)
    if CarriedBuffs.any?(auras), do: CarriedBuffs.store(buffs_owner(info), buffs, now)
    buffs
  end

  # A login while the character's unit still stands here (a lost connection's, a second client's): its buffs count, not
  # those of the last write, which would give time back at every such login.
  defp buffs_of_standing_unit(state, guid, %{login: true}, spell_state) do
    case standing_buffs(state.player_info[ReturningPlayer.still_here(state, guid) || guid]) do
      nil -> spell_state
      buffs -> spell_state |> Map.delete(:stored_buffs) |> Map.put(:carried_buffs, buffs)
    end
  end

  defp buffs_of_standing_unit(_state, _guid, _character, spell_state), do: spell_state

  # The persistent buffs of a unit a login takes the place of (written down, too); nil when it has none, or not all.
  defp standing_buffs(%{buffs_unread: true}), do: nil

  defp standing_buffs(info) do
    if info && CarriedBuffs.any?(Map.get(info, :auras) || %{}), do: carried_buffs(info, now())
  end

  defp put_carried(state, guid, carried, now) do
    case CarriedBuffs.request(carried, guid, now) do
      nil -> state
      request -> cast_immediate(state, guid, request, now)
    end
  end

  # Put on the world auras of the live events that are on (Winterfest's skies) which the player
  # should have in its zone and has not (Zone.LiveEventAuras). Their rows aim at the spell's target
  # (targetFlags 2), so the cast names the player as its target.
  defp live_event_auras(state, guid) do
    state.player_info[guid]
    |> LiveEventAuras.missing()
    |> Enum.reduce(state, &cast_for(&2, guid, %{spell4_id: &1, target_id: guid}, now()))
  end

  # Put on the auras of the place the player is in (low gravity, the space helmet: Zone.ZoneAuras).
  defp zone_auras(state, guid) do
    state.player_info[guid]
    |> ZoneAuras.missing(state.zone_id)
    |> Enum.reduce(state, &cast_for(&2, guid, %{spell4_id: &1, target_id: guid}, now()))
  end

  # A pulse's tick (`Caster.periodic_tick/3`, Danger Zone): its spell is cast at each unit round the
  # caster that the pulse takes now (`Caster.pulse_targets/4`), and the spells its tooltip says
  # come with it on the caster (`Spell.DesignedLinks.pulse_links/1`: the Empower).
  defp proxy_pulse(state, caster_guid, %{spell4_id: id, effect: effect, spell4: spell4}, now) do
    case unit_of(state, caster_guid, now) do
      nil ->
        state

      caster ->
        effect
        |> Caster.pulse_targets(spell4, caster, spell_world(state))
        |> Enum.reduce(state, fn target, state ->
          state = cast_for(state, caster_guid, %{spell4_id: id, target_id: target.guid}, now)

          Enum.reduce(
            BezgelorWorld.Spell.DesignedLinks.pulse_links(id),
            state,
            &cast_for(&2, caster_guid, %{spell4_id: &1}, now)
          )
        end)
    end
  end

  # A creature's cast at another unit, with where that unit stands (`target_position`), for the telegraphs and effects
  # placed on it (`Spell.Caster`). A place the request has already is kept. The rows at that unit face as the creature
  # does: which facing the original server sent is open (docs/design/designed-values.md).
  defp with_aim(state, caster_guid, %{target_id: target} = request)
       when is_integer(target) and target > 0 and target != caster_guid do
    entity =
      case Map.get(state.entities, target) do
        nil ->
          case Creatures.get(state.zone_creatures, target, now()) do
            %{entity: entity} -> entity
            _ -> nil
          end

        entity ->
          entity
      end

    case entity do
      %{position: {_, _, _} = position} ->
        Map.put_new(request, :target_position, position)

      _ ->
        request
    end
  end

  defp with_aim(_state, _caster_guid, request), do: request

  # A cast by a player or a creature that isn't the one acting now (a
  # periodic proxy, a proc): through its own caster.
  defp cast_for(state, caster_guid, request, now) do
    request = Map.put_new(request, :user_initiated, false)

    if Map.has_key?(state.player_info, caster_guid),
      # With the world, for a proc's limit per target (Cheap Shot's: `Spell.Caster`).
      do:
        update_caster(state, caster_guid, fn caster, unit, info ->
          Caster.cast(caster, SpecHooks.with_tier(request, info), unit, now, spell_world(state))
        end),
      else: update_creature_caster(state, caster_guid, &Caster.cast(&1, with_aim(state, caster_guid, request), &2, now))
  end

  # Expire player auras, check persistence prerequisites (Spell Surge's buff below 25 Spell
  # Power), then sample stun breakout on the 250 ms creature tick.
  defp expire_player_auras(state, now) do
    Enum.reduce(state.player_info, state, fn {guid, info}, state ->
      if map_size(Map.get(info, :auras) || %{}) == 0 do
        state
      else
        state = change_player_auras(state, guid, &PlayerAuras.expire(&1, guid, now))

        state = check_player_aura_persistence(state, guid, now)

        if get_in(state.player_info, [guid, :stun_breakout]),
          do: change_player_auras(state, guid, &PlayerAuras.stun_tick(&1, guid, now)),
          else: state
      end
    end)
  end

  defp check_player_aura_persistence(state, guid, now) do
    case {state.player_info[guid], state.entities[guid]} do
      {%{auras: auras} = info, %Entity{} = entity} when map_size(auras) > 0 ->
        if Enum.any?(Map.values(auras), &PlayerAuras.conditional?/1) do
          # (a buff that lasts while its holder's own health or shield is high is judged on those, in a tank too)
          own =
            if Mounts.fights?(info[:mount]),
              do:
                Map.take(player_unit(entity, info, now), [
                  :health,
                  :max_health,
                  :shield,
                  :max_shield,
                  :properties,
                  :level,
                  :combat_level
                ]),
              else: %{}

          unit = state |> spell_unit(entity, info, now) |> Map.merge(own) |> BoardTrail.on_foot(info, now)
          change_player_auras(state, guid, &PlayerAuras.check_persistence(&1, guid, unit))
        else
          state
        end

      _ ->
        state
    end
  end

  # Run a Zone.PlayerAuras change on a player's info: store it, send its
  # packets and act on what changed (properties, interrupt armor, stealth,
  # crowd control).
  defp change_player_auras(state, guid, fun) do
    case Map.get(state.player_info, guid) do
      nil ->
        state

      previous_info ->
        {info, outbound, changes} = fun.(previous_info)
        state = put_in(state.player_info[guid], info)

        deliver(
          state,
          guid,
          outbound ++ vehicle_hold(previous_info[:mount], Map.get(changes, :events, []))
        )

        player_aura_changes(state, guid, changes, previous_info)
    end
  end

  # A crowd control of a spell shown on the pilot's vehicle (`Mounts.shown_spells/1`: Tank Root 40961) holds that vehicle,
  # the unit the pilot's client moves: its state is sent for the vehicle too.
  defp vehicle_hold(mount, events) do
    with [_ | _] = holds <- Enum.flat_map(events, &hold_change/1),
         spells when is_list(spells) <- Mounts.shown_spells(mount) do
      for {aura, set?} <- holds, aura.spell4_id in spells do
        {opcode, data} =
          if set?,
            do: AuraPackets.cc_set(mount.guid, aura),
            else: AuraPackets.cc_remove(mount.guid, aura)

        {:to_all, opcode, data}
      end
    else
      _ -> []
    end
  end

  defp hold_change({:added, %{cc_state: cc} = aura}) when is_integer(cc), do: [{aura, true}]

  defp hold_change({:removed, %{cc_state: cc} = aura, _reason}) when is_integer(cc),
    do: [{aura, false}]

  defp hold_change(_event), do: []

  defp player_aura_changes(state, guid, changes, previous_info) do
    properties = Map.get(changes, :properties, [])
    Enum.each(properties, &send_modified_property(state, guid, &1))

    # A resource maximum may have dropped (a carrier's Dash maximum).
    state =
      if properties != [],
        do: change_player_resources(state, guid, &PlayerResources.clamp(&1, guid)),
        else: state

    state = if 7 in properties, do: aura_max_health(state, guid), else: state

    state =
      if 41 in properties do
        previous_shield = PlayerResources.shield(previous_info)

        change_player_resources(
          state,
          guid,
          &PlayerResources.clamp_shield(&1, guid, previous_shield)
        )
      else
        state
      end

    for {:added, aura} <- Map.get(changes, :events, []) do
      :telemetry.execute([:bezgelor, :spell, :aura], %{count: 1}, %{
        spell4_id: aura.spell4_id,
        type: aura.type
      })
    end

    state =
      case Map.get(changes, :stealth) do
        :entered ->
          Logger.info("[Stealth] #{guid} entered stealth")

          fire_player_procs(state, guid, :entered_stealth, nil)

        :left ->
          Logger.info("[Stealth] #{guid} left stealth")
          fire_player_procs(state, guid, :left_stealth, nil)

        nil ->
          state
      end

    # A flask, a licence or a depot's buff went on or off: written down for the next login (Spell.CarriedBuffs).
    lasting? = &(elem(&1, 0) in [:added, :removed] and CarriedBuffs.lasting?(elem(&1, 1)))
    if Enum.any?(Map.get(changes, :events, []), lasting?), do: write_buffs(state, guid)

    # A mount licence began or ran out: the client knows the rented mount, or no longer (Zone.RentedMounts).
    RentedMounts.aura_events(state.player_info[guid], Map.get(changes, :events, []))

    # A Subdue drops the weapon; the last one gone gives it back (Zone.SubdueHooks).
    state = SubdueHooks.aura_events(state, guid, Map.get(changes, :events, []), subdue_ops())
    # A DisguiseOutfit came or went: the zone sees the player's visuals again (Zone.OutfitAuras).
    state = BezgelorWorld.Zone.OutfitAuras.aura_events(state, guid, Map.get(changes, :events, []))
    # A Disguise came or went: the zone sees the player's look again (Zone.DisguiseAuras).
    state =
      BezgelorWorld.Zone.DisguiseAuras.aura_events(state, guid, Map.get(changes, :events, []))

    state = dress_probe(state, guid, Map.get(changes, :events, []))
    # A Tether that ended takes its placed anchor away (Zone.TetherAnchors).
    state = TetherAnchors.aura_events(state, guid, Map.get(changes, :events, []))

    # A Tether anchored on a unit other than its caster (a trap, a spawned anchor): the unit targets
    # the player, as a dropped weapon does (SubdueHooks.target_link/3), and a spawned anchor casts the
    # line at the player (TetherAnchors.beam_spell/0); the line goes with the tether.
    state =
      Enum.reduce(Map.get(changes, :events, []), state, fn
        {:added, %{tether: %{anchor_id: anchor}} = aura}, state ->
          if anchor != Map.get(aura, :caster_guid) and
               Map.has_key?(state.zone_creatures.creatures, anchor) do
            SubdueHooks.target_link(state, anchor, guid)
            tether_line(state, anchor, guid)
          else
            state
          end

        {:removed, %{tether: %{anchor_id: anchor}} = aura, _reason}, state ->
          if anchor != Map.get(aura, :caster_guid),
            do: end_tether_line(state, anchor, guid),
            else: state

        _event, state ->
          state
      end)

    # A crowd control taken off early ends the cast that is still running it.
    state = Enum.reduce(Map.get(changes, :events, []), state, &stop_cc_cast(&2, guid, &1))
    # A ReputationModify aura landed or went: the player's client reads the standing it gives.
    case Map.get(changes, :reputation_overrides) do
      nil ->
        :ok

      {set, removed} ->
        Logger.info("[Reputation] #{guid}: overrides #{inspect(set)}, ended #{inspect(removed)}")

        for {faction, amount} <- set,
            do:
              send_packet_to_player(state, guid, %ServerReputationOverrideAdd{
                unit_id: guid,
                faction_id: faction,
                value: amount
              })

        for faction <- removed,
            do:
              send_packet_to_player(state, guid, %ServerReputationOverrideRemove{
                unit_id: guid,
                faction_id: faction
              })
    end

    # A FactionSet aura landed or went: everyone sees the player's faction change.
    case Map.get(changes, :faction) do
      nil ->
        :ok

      change ->
        info = state.player_info[guid]
        base = Map.get(info.character, :faction_id) || 166
        faction = with {:set, f} <- change, do: f, else: (_ -> base)
        Logger.info("[Faction] #{guid} is of faction #{faction} (#{inspect(change)})")

        packet = %BezgelorProtocol.Packets.World.ServerEntityFaction{
          unit_id: guid,
          faction: faction
        }

        send_packet_to_players(state, packet)
    end

    # An interrupting CC that got through stops the player's cast.
    state =
      if Enum.any?(Map.get(changes, :cc, []), &BezgelorWorld.Spell.InterruptArmor.interrupt?/1) do
        {by, spell4_id} = cc_source(Map.get(changes, :events, []))
        interrupt_player_cast(state, guid, by, spell4_id)
      else
        state
      end

    # Crowd control from another unit landed or ended: the AMPs that act on it (proc triggers 41, 46, 159,
    # 197). After the interrupt above, which would otherwise stop the casts these procs start.
    state = Enum.reduce(Map.get(changes, :events, []), state, &cc_procs(&2, guid, &1))
    state = Enum.reduce(Map.get(changes, :events, []), state, &expiry_casts(&2, guid, &1))
    state = Enum.reduce(Map.get(changes, :events, []), state, &end_casts(&2, guid, &1))
    state = absorbs_ended(state, guid, Map.get(changes, :events, []))
    aura_ended_procs(state, guid, Map.get(changes, :events, []))
  end

  # Absorbs on `guid` ended: spent by a hit, run out, or taken off (a dispel, a cancel, another
  # caster's spell in its place). What their casters' passives give the holder
  # (`Spell.DesignedLinks.on_absorb_end/1`, Enhanced Shields) is cast at it, once for each
  # application. A recast by the same caster renews the absorb and ends nothing; a dead holder gets
  # nothing.
  defp absorbs_ended(state, guid, events) do
    ended =
      for {:removed, %{absorb: amount} = aura, reason} when amount > 0 <- events,
          not (reason == :replaced and renewed?(aura, events)),
          uniq: true,
          do: {aura.cast_key, aura.spell4_id}

    if ended != [] and living_player?(state, guid),
      do: Enum.reduce(ended, state, &absorb_ended(&2, guid, &1)),
      else: state
  end

  defp absorb_ended(state, guid, {{caster, _cast_id} = cast_key, spell4_id}) do
    held = get_in(state.player_info, [guid, :auras]) || %{}

    # A sibling absorb row of the same application still holds.
    still? =
      Enum.any?(held, fn {_id, aura} ->
        Map.has_key?(aura, :absorb) and aura.cast_key == cast_key and aura.spell4_id == spell4_id
      end)

    case state.player_info[caster] do
      %{auras: auras} when not still? ->
        auras
        |> Auras.spell_ids()
        |> DesignedLinks.on_absorb_end()
        |> Enum.reduce(state, &cast_for(&2, caster, %{spell4_id: &1, target_id: guid}, now()))

      _ ->
        state
    end
  end

  # Its caster's own spell took its place: the same absorb again, or another of its stack group (Runes
  # of Protection's normal and Spell Surged absorbs are two Spell4Bases in group 1838, cap 1).
  defp renewed?(%{caster_guid: caster}, events),
    do: Enum.any?(events, &match?({:added, %{caster_guid: ^caster}}, &1))

  # An aura of a living player ran out: the spells its tooltip promises "on expiration"
  # (`DesignedLinks.on_expire/1`). One a recast replaced after its deadline, before the zone's sweep
  # saw it, had run out too; one taken off early (crowd control, a cancel, death) had not.
  defp expiry_casts(state, guid, {:removed, aura, reason}) when reason in [:expired, :replaced] do
    now = now()

    if (reason == :expired or BezgelorWorld.Spell.Auras.expired?(aura, now)) and
         living_player?(state, guid),
       do:
         aura
         |> DesignedLinks.on_expire()
         |> Enum.reduce(state, &cast_for(&2, guid, %{spell4_id: &1, target_id: guid}, now)),
       else: state
  end

  defp expiry_casts(state, _guid, _event), do: state

  # An aura on `guid` ended, by its time or taken off early: its caster casts what the tooltip promises
  # "when" it "ends" at the unit that held it (`DesignedLinks.on_end/1`, Tier 8 Flash Freeze's Snare). One
  # its caster renewed has not ended, and a dead holder gets nothing. A caster who is dead or gone casts
  # nothing.
  defp end_casts(state, guid, {:removed, aura, reason}) when reason not in [:replaced, :death] do
    case DesignedLinks.on_end(aura) do
      [] ->
        state

      spells ->
        if living_player?(state, guid),
          do: cast_at_holder(state, guid, aura, spells),
          else: state
    end
  end

  defp end_casts(state, _guid, _event), do: state

  # The same for creatures, whose aura changes `Creatures` makes.
  defp creature_auras_ended(state) do
    {ended, creatures} = Creatures.take_ended_auras(state.zone_creatures)

    Enum.reduce(ended, %{state | zone_creatures: creatures}, fn {guid, aura}, state ->
      case state.zone_creatures.creatures[guid] do
        %{ai: %{state: ai}} when ai not in [:dead, :evade] ->
          cast_at_holder(state, guid, aura, DesignedLinks.on_end(aura))

        _ ->
          state
      end
    end)
  end

  defp cast_at_holder(state, guid, aura, spells) do
    Enum.reduce(spells, state, fn spell4_id, state ->
      cast_for(state, aura.caster_guid, %{spell4_id: spell4_id, target_id: guid}, now())
    end)
  end

  # A crowd control on `guid` was taken off before its time (a Tether's anchor destroyed, a Subdue's
  # weapon recovered, a script's release): the cast that applied it stops when it is still running and
  # is that CC's own spell at this player (Invulnotron's Tether 76110 runs 15 s of phases). Without
  # that, its later phases list the player again and the client shows the debuff once more.
  defp stop_cc_cast(
         state,
         guid,
         {:removed, %{cc_state: cc, cast_key: {caster, cast_id}} = aura, reason}
       )
       when is_integer(cc) and reason not in [:expired, :replaced] do
    player = state.player_info[caster]
    current = if player, do: player.caster, else: state.creature_casters[caster]

    with %{pending: pending, thresholds: thresholds} <- current,
         %{spell4: %{id: id}, target_id: ^guid} when id == aura.spell4_id <- pending[cast_id] do
      # Only closing a charge window needs the unit's cooldown modifiers.
      stop =
        if map_size(thresholds) == 0,
          do: fn c -> Caster.stop(c, cast_id, caster) end,
          else: fn c, unit -> Caster.stop(c, cast_id, unit, now()) end

      if player,
        do: update_caster(state, caster, stop),
        else: update_creature_caster(state, caster, stop)
    else
      _ -> state
    end
  end

  defp stop_cc_cast(state, _guid, _event), do: state

  # The player reached their dropped weapon: every Subdue on them ends (Zone.SubdueHooks).
  defp recover_weapon(state, guid) do
    mask = Bitwise.bsl(1, SubdueHooks.cc_state())
    change_player_auras(state, guid, &PlayerAuras.remove(&1, guid, {:cc_mask, mask}, :removed))
  end

  # Zone.AllyListeners' view of the zone.
  defp ally_listener_ops(now) do
    %{
      unit: &unit_of(&1, &2, now),
      world: &spell_world/1,
      add: fn state, guid, aura ->
        apply_state_action(state, aura.caster_guid, {:apply_aura, guid, aura})
      end,
      remove: fn state, guid, aura ->
        selector = {:effect_unique_id, aura.effect_unique_id}

        aura_action(
          state,
          guid,
          {:remove_auras, guid, selector, :removed, [whole_application: false]}
        )
      end
    }
  end

  # A Tether marked for its anchor (`tether.place`) that lands on `target`: `TetherAnchors.place/5`. A
  # player's frees the target of an earlier one first, and the players in view are shown the anchor, so
  # the held player's client knows the unit it is told it is held to. (A held creature's is shown once the
  # Tether took.)
  defp place_tether_anchor(state, guid, target, %{tether: %{place: _}} = aura)
       when is_map_key(state.player_info, guid) do
    state = TetherAnchors.release(state, target, tether_anchor_ops(now()))
    {state, placed} = TetherAnchors.place(state, guid, target, aura, unit_position(state, target))

    if placed != nil and is_map_key(state.player_info, target),
      do: introduce_creature(state, placed.tether.anchor_id)

    {state, placed}
  end

  defp place_tether_anchor(state, guid, target, aura),
    do: TetherAnchors.place(state, guid, target, aura, unit_position(state, target))

  # Zone.TetherAnchors' view of the zone: the caster still fights (a player: is still here), the held
  # unit is alive, and the end of a unit's Tether anchored on an anchor.
  defp tether_anchor_ops(now) do
    %{
      fighting?: fn state, caster ->
        is_map_key(state.player_info, caster) or
          match?(%{ai: %{state: :combat}}, Creatures.get(state.zone_creatures, caster, now))
      end,
      alive?: fn state, held ->
        if is_map_key(state.player_info, held) do
          match?(%Entity{health: h} when is_integer(h) and h > 0, state.entities[held])
        else
          creature = Creatures.get(state.zone_creatures, held, now)
          match?(%{ai: %{state: ai}} when ai != :dead, creature)
        end
      end,
      free: fn state, held, anchor ->
        selector = fn a -> match?(%{tether: %{anchor_id: ^anchor}}, a) end
        aura_action(state, held, {:remove_auras, held, selector, :removed, []})
      end
    }
  end

  # The tether's line: the anchor casts the line spell at the player it holds (TetherAnchors.beam_spell/0),
  # so the client draws the beam from the anchor to the player. Not from a trap (no table says
  # what a Tether Mine's tether is drawn with).
  defp tether_line(state, anchor, player) do
    case TetherAnchors.beam_spell() do
      0 ->
        state

      spell ->
        if Map.has_key?(Traps.traps(state), anchor),
          do: state,
          else:
            update_creature_caster(
              state,
              anchor,
              &Caster.cast(
                &1,
                %{spell4_id: spell, target_id: player, user_initiated: false},
                &2,
                now()
              )
            )
    end
  end

  # The tether went: its line (the anchor's line aura on the player) goes too.
  defp end_tether_line(state, anchor, player) do
    case TetherAnchors.beam_spell() do
      0 ->
        state

      spell ->
        change_player_auras(
          state,
          player,
          &PlayerAuras.remove(
            &1,
            player,
            fn a -> a[:spell4_id] == spell and a[:caster_guid] == anchor end,
            :removed
          )
        )
    end
  end

  # Zone.SubdueHooks' view of the zone: show a creature, take one away, a unit's position.
  defp subdue_ops do
    %{
      introduce: fn state, guid ->
        introduce_creature(state, guid)
        state
      end,
      despawn: fn state, guid ->
        state = release_riders(state, guid)

        %{
          state
          | zone_creatures: Creatures.remove(state.zone_creatures, guid),
            creature_casters: Map.delete(state.creature_casters, guid)
        }
      end,
      position: fn
        state, guid when is_integer(guid) ->
          case state.entities[guid] do
            %Entity{position: p} ->
              p

            nil ->
              case Creatures.get(state.zone_creatures, guid, now()) do
                %{entity: %{position: p}} -> p
                _ -> nil
              end
          end

        _state, _guid ->
          nil
      end
    }
  end

  # The class CC breaks' spell group (`cast_procs/3`, proc trigger 153).
  @cc_break_group 623

  # A player's cast executed (each pulse or phase of it): its procs on casting, which name their spells
  # (Spell.EsperProcs), and, when the cast had an innate cost, its procs on a paid cost (trigger 105,
  # Spell.Procs). Those that count casts (triggers 4 and 6, the class AMPs on 10) come with `:cast_executed`.
  # `:paid?` in the source is that innate cost, of any vital: a finisher's Psi Points, Warden's Focus.
  defp cast_procs(state, guid, spell4_id) do
    paid? = Enum.any?(BezgelorWorld.Spell.Vital.costs(spell4_id), &(&1.amount > 0))
    source = %{spell4_id: spell4_id, root_spell4_id: spell4_id, paid?: paid?}

    state = fire_player_procs(state, guid, :spell_cast, guid, source: source)

    state =
      if paid?,
        do: fire_player_procs(state, guid, :cost_paid, guid, source: source),
        else: state

    # "Performing a CC Break" (proc trigger 153): the cast of a class CC break (Spell4Group 623: Unstoppable Force,
    # Fade Out, Calm, Void Slip, ...), whether or not it finds a CC to break, or the dive that ends a knockdown.
    if @cc_break_group in BezgelorData.Store.get_spell4_groups(spell4_id) or Mobility.knockdown_dive?(spell4_id),
      do: fire_player_procs(state, guid, :cc_break, guid, source: source),
      else: state
  end

  # A player's Taunt or Intimidate that landed on a creature (one it refused is not among its auras): the
  # procs on landing one (Spell.Procs, trigger 182).
  @cc_taunt 13
  defp taunt_landed(
         state,
         target,
         %{cc_state: @cc_taunt, caster_guid: caster, effect_unique_id: id} = aura
       ) do
    with true <- Map.has_key?(state.player_info, caster),
         %{auras: %{^id => _}} <- Creatures.get(state.zone_creatures, target, now()) do
      source = %{spell4_id: aura.spell4_id, root_spell4_id: aura.spell4_id}
      fire_player_procs(state, caster, :taunt_landed, target, source: source)
    else
      _ -> state
    end
  end

  defp taunt_landed(state, _target, _aura), do: state

  # A stack of Psi Charge landed on its Esper: its proc is due (Spell.EsperProcs).
  defp psi_charge_landed(state, caster, target, aura) do
    if BezgelorWorld.Spell.EsperProcs.psi_charge_landed?(caster, target, aura),
      do: fire_player_procs(state, target, :spell_landed, target),
      else: state
  end

  # A player holding a motion proc (the Esper's Tactician, Spell.EsperProcs) moved: its procs on moving,
  # and a check that it stands still again after `EsperProcs.still_ms/0`.
  # A step under `EsperProcs.min_step/0` is a client's position jitter at rest, not walking.
  defp motion_procs_moved(state, guid, from, to) do
    info = Map.get(state.player_info, guid)

    if info && BezgelorWorld.Spell.EsperProcs.stepped?(from, to) &&
         BezgelorWorld.Spell.EsperProcs.motion_procs?(Map.get(info, :auras) || %{}) do
      stamp = System.unique_integer([:monotonic])

      Process.send_after(
        self(),
        {:player_still, guid, stamp},
        BezgelorWorld.Spell.EsperProcs.still_ms()
      )

      state
      |> put_in([Access.key(:player_info), guid, :moved_at], stamp)
      |> fire_player_procs(guid, :moved, nil)
    else
      state
    end
  end

  # Fire a player's procs for `trigger` (Spell.Procs, `opts` passed on: the event's `:source`)
  # and run their casts.
  defp fire_player_procs(state, guid, trigger, other, opts \\ []) do
    case Map.get(state.player_info, guid) do
      nil ->
        state

      previous_info ->
        now = now()

        {info, outbound, changes, casts} =
          PlayerAuras.fire_procs(previous_info, guid, trigger, other, now, proc_opts(state, opts))

        state = put_in(state.player_info[guid], info)
        deliver(state, guid, outbound)

        state =
          if changes == %{},
            do: state,
            else: player_aura_changes(state, guid, changes, previous_info)

        cast = if opts[:landed_hit], do: &cast_immediate/4, else: &cast_for/4

        Enum.reduce(casts, state, fn {caster, request}, state ->
          cast.(state, caster, request, now)
        end)
    end
  end

  # Restore a carried buff before another transfer can read the player's auras.
  # A proc set off by a landed hit: a player's instant cast executes with the hit, not from the
  # zone's mailbox, so the next hit's conditions see what this one did. Hits already waiting there
  # otherwise all read the old stacks: Unstable Volatility (57424) marks below 2 stacks and bursts at
  # exactly 2, and three hits together took it to 3, where it does neither. A cast with a delay
  # keeps its timer.
  defp cast_immediate(state, caster_guid, request, now)
       when is_map_key(state.player_info, caster_guid) do
    request = Map.put_new(request, :user_initiated, false)

    update_caster(state, caster_guid, fn caster, unit, info ->
      {caster, actions} =
        Caster.cast(caster, SpecHooks.with_tier(request, info), unit, now, spell_world(state))

      {caster,
       Enum.map(actions, fn
         {:schedule, 0, cast_id} -> {:execute_cast, cast_id}
         action -> action
       end)}
    end)
  end

  defp cast_immediate(state, caster_guid, request, now),
    do: cast_for(state, caster_guid, request, now)

  # The procs of a unit in a hit or heal that landed (or was avoided or glanced).
  defp fire_unit_procs(state, guid, trigger, other, opts) do
    if Map.has_key?(state.player_info, guid) do
      fire_player_procs(state, guid, trigger, other, Keyword.put(opts, :landed_hit, true))
    else
      now = now()

      {zone_creatures, casts} =
        Creatures.fire_procs(
          state.zone_creatures,
          guid,
          trigger,
          other,
          now,
          proc_opts(state, opts)
        )

      state = %{state | zone_creatures: zone_creatures}

      Enum.reduce(casts, state, fn {caster, request}, state ->
        cast_for(state, caster, request, now)
      end)
    end
  end

  # The procs' conditions (Spell.Procs `:met?`): a Prerequisite row tested on a unit of the zone,
  # with the event's other unit as the other side. A unit no longer here meets none.
  # The caster of a hit that broke its stealth is tested as the press found it (`as_opener/2`).
  defp proc_opts(state, opts) do
    source = opts[:source]

    Keyword.put_new_lazy(opts, :met?, fn ->
      now = now()

      fn
        # Decimate and Feedback only check the holder's action set and ability rank.
        prerequisite, guid, _other when prerequisite in [29_902, 36_465] ->
          with true <- proc_cooldown_met?(state, guid, prerequisite, now),
               %{spells: spells} = info <- state.player_info[guid],
               %Entity{} <- state.entities[guid] do
            unit = %{
              action_set: Map.get(spells, :action_set, []),
              ability_tiers: ability_tiers(info)
            }

            BezgelorWorld.Spell.Prerequisite.met?(prerequisite, unit)
          else
            _ -> false
          end

        # Critical Priority: not under effect 221103, the Empower's 1 s Fluff. `Spell.Prerequisite` reads
        # type 102 as "under the effect's Spell4", which the 8 s Empower of the same Spell4 would also meet.
        39_937, guid, _other ->
          case state.player_info[guid] do
            %{} = info ->
              not Enum.any?(Map.get(info, :auras) || %{}, fn {_id, aura} ->
                aura.effect_id == 221_103 and not Auras.expired?(aura, now)
              end)

            nil ->
              false
          end

        prerequisite, guid, other ->
          case proc_unit(state, guid, now) do
            nil ->
              false

            unit ->
              BezgelorWorld.Spell.Prerequisite.met?(
                prerequisite,
                as_opener(unit, source),
                other && proc_unit(state, other, now)
              )
          end
      end
    end)
  end

  # The stealth exit ran before the hit landed and took the caster's stealth-only spells with it
  # (Blood Rush's 79270 removes 79269); for this hit's procs the caster is still under them.
  defp as_opener(%{guid: guid} = unit, %{opener: %{caster: guid, spells: spells}}),
    do: Map.update(unit, :auras, spells, &Enum.uniq(&1 ++ spells))

  defp as_opener(unit, _source), do: unit

  # Feedback Tier 4 (row 204049, tooltip 491709) only procs while Feedback is cooling down.
  # An idle Glance must not use up its one-second proc window.
  defp proc_cooldown_met?(state, guid, 36_465, now) do
    case state.player_info[guid] do
      %{caster: caster} ->
        Enum.any?(caster.cooldowns, fn {spell4, until} ->
          until > now and CooldownModifier.matches?(2, 582, spell4)
        end) or
          Enum.any?(caster.shared_cooldowns, fn {_group, {spell4, until}} ->
            until > now and CooldownModifier.matches?(2, 582, spell4)
          end)

      _ ->
        false
    end
  end

  defp proc_cooldown_met?(_state, _guid, _prerequisite, _now), do: true

  defp proc_unit(state, guid, now) do
    case {Map.get(state.player_info, guid), state.entities[guid]} do
      {%{} = info, %Entity{} = entity} -> spell_unit(state, entity, info)
      {nil, _} -> unit_of(state, guid, now)
      _ -> nil
    end
  end

  # Damage landed (`attacker` hit `victim` with the spell `source`): their procs (dealt / took
  # damage). A hit from one of the attacker's own procs sets off none (Spell.Procs).
  defp damage_procs(state, attacker, victim, source) do
    if hit_from_proc?(state, attacker, source),
      do: state,
      else:
        state
        |> fire_unit_procs(attacker, :dealt_damage, victim, source: source)
        |> fire_unit_procs(victim, :took_damage, attacker, source: source)
        |> fire_unit_procs(victim, :hit_taken, attacker, source: source)
        |> damage_type_procs(attacker, victim, source)
        |> esper_hit_procs(attacker, :dealt_damage, victim, source)
  end

  # The hit's damage type (`Spell.Caster` puts it on the source): the attacker's procs on dealing damage of
  # that type (triggers 229-231, direct hits only) and the victim's on taking it (232-234, ticks too).
  @damage_type_events %{
    1 => {:dealt_physical, :took_physical},
    2 => {:dealt_tech, :took_tech},
    3 => {:dealt_magic, :took_magic}
  }

  defp damage_type_procs(state, attacker, victim, %{damage_type: type} = source)
       when type in 1..3 do
    {dealt, took} = Map.fetch!(@damage_type_events, type)

    state
    |> dealt_damage_type_procs(attacker, dealt, victim, source)
    |> fire_unit_procs(victim, took, attacker, source: source)
  end

  defp damage_type_procs(state, _attacker, _victim, _source), do: state

  # The attacker's half alone: a killing blow sets off no procs of the dead victim.
  defp dealt_damage_type_procs(state, attacker, victim, %{damage_type: type} = source)
       when type in 1..3 do
    {dealt, _took} = Map.fetch!(@damage_type_events, type)
    dealt_damage_type_procs(state, attacker, dealt, victim, source)
  end

  defp dealt_damage_type_procs(state, _attacker, _victim, _source), do: state

  defp dealt_damage_type_procs(state, _attacker, _event, _victim, %{periodic: true}), do: state

  defp dealt_damage_type_procs(state, attacker, event, victim, source),
    do: fire_unit_procs(state, attacker, event, victim, source: source)

  # A player's hit also sets off the Esper AMPs on their own triggers (Spell.EsperProcs).
  defp esper_hit_procs(state, attacker, hit, victim, source) do
    with true <- Map.has_key?(state.player_info, attacker),
         trigger when trigger != nil <- BezgelorWorld.Spell.EsperProcs.hit_trigger(hit) do
      fire_player_procs(state, attacker, trigger, victim, source: source)
    else
      _ -> state
    end
  end

  # The attacker's procs on a hit it landed, unless one of its procs cast the hit's spell.
  defp attacker_procs(state, attacker, trigger, victim, source) do
    if hit_from_proc?(state, attacker, source),
      do: state,
      else:
        state
        |> fire_unit_procs(attacker, trigger, victim, source: source)
        |> esper_hit_procs(attacker, trigger, victim, source)
  end

  # A direct attack was deflected: the attacker's procs on its attack being deflected (trigger 52).
  # A deflected tick of a damage over time sets off none (it does not come through here).
  defp deflected_procs(state, attacker, victim, source) do
    if hit_from_proc?(state, attacker, source),
      do: state,
      else: fire_unit_procs(state, attacker, :attack_deflected, victim, source: source)
  end

  # The victim's procs on a Multi-Hit it took. Critical Priority's mark answers a Multi-Hit by its owner
  # or a party member (GitHub #2911): the attacker is the owner or a player in the owner's group.
  defp multi_hit_taken_procs(state, attacker, victim, source) do
    owner_group? = fn owner -> owner == attacker or same_group?(state, owner, attacker) end

    if hit_from_proc?(state, attacker, source),
      do: state,
      else:
        fire_unit_procs(state, victim, :took_multi_hit, attacker,
          source: source,
          owner_group?: owner_group?
        )
  end

  # Are two players of the zone party members: of one group (a raid is one group too), or of one team in a
  # battleground or an arena, where a match puts its teams in no group (`Matching.Manager.match_group/2`)?
  # Between two members of a match the team decides alone. As `Spell.SupportEffects` `same_side?/2` for Extricate.
  defp same_group?(state, a, b) do
    case {state.player_info[a], state.player_info[b]} do
      {%{pvp_team: one}, %{pvp_team: other}} when one != nil and other != nil ->
        one == other

      {%{character: one}, %{character: other}} ->
        group = GroupHooks.group_id(one)
        group != 0 and group == GroupHooks.group_id(other)

      _ ->
        false
    end
  end

  defp avoidance_procs(state, victim, attacker, source) do
    if hit_from_proc?(state, attacker, source),
      do: state,
      else: fire_unit_procs(state, victim, :avoided, attacker, source: source)
  end

  defp hit_from_proc?(state, attacker, source) do
    auras =
      case Map.get(state.player_info, attacker) do
        %{} = info -> Map.get(info, :auras) || %{}
        nil -> Map.get(Map.get(state.zone_creatures.creatures, attacker) || %{}, :auras) || %{}
      end

    BezgelorWorld.Spell.Procs.from_proc?(auras, source)
  end

  # ServerSpellInterrupted1 (CastResult CCInterrupt 0x101) for every cast a
  # player has going, to it.
  @cast_result_cc_interrupt 0x101

  # `by`: the other unit whose interrupt or crowd control it was, or nil (the player's own flight). When a
  # cast stopped, the player's procs on its cast being interrupted (proc trigger 236) and the
  # interrupter's on interrupting a foe (206) go off. Only a cast with a duration counts, as for a creature
  # (`interrupt_creature_cast/4`): an instant one that waits for its execution was no cast anybody saw.
  # `spell4_id`: the spell of the crowd control that did it, when it was one (`interrupt_links/3`).
  defp interrupt_player_cast(state, guid, by \\ nil, spell4_id \\ nil) do
    seen? = Caster.under_way?(state.player_info[guid][:caster])
    foe? = is_integer(by) and by != guid

    {state, stopped} =
      update_caster_actions(state, guid, fn caster, unit ->
        Caster.interrupt_controlled(caster, @cast_result_cc_interrupt, unit, now(), foe?)
      end)

    if seen? and foe? and stopped not in [nil, []] do
      state
      |> foe_proc(guid, by, :cast_interrupted, nil)
      |> foe_proc(by, guid, :interrupted_foe, nil)
      |> interrupt_links(by, spell4_id)
    else
      state
    end
  end

  # What a player's spell casts on the player when it stopped a foe's cast (`DesignedLinks.on_interrupt/1`:
  # Tier 8 False Retreat's cooldown reduction).
  defp interrupt_links(state, by, spell4_id) when is_map_key(state.player_info, by) do
    Enum.reduce(DesignedLinks.on_interrupt(spell4_id), state, fn id, state ->
      cast_for(state, by, %{spell4_id: id, target_id: by}, now())
    end)
  end

  defp interrupt_links(state, _by, _spell4_id), do: state

  # A player's procs on an event with another unit (`other`), when it has a proc that listens.
  defp foe_proc(state, guid, other, trigger, source) do
    case state.player_info[guid] do
      %{auras: auras} when is_integer(other) and map_size(auras) > 0 ->
        if Procs.watches?(auras, trigger),
          do: fire_player_procs(state, guid, trigger, other, source: source),
          else: state

      _ ->
        state
    end
  end

  # Did the aura land on the creature (not refused: dead, evading, immune, diminished)?
  defp creature_holds?(state, guid, aura) do
    id = Map.get(aura, :effect_unique_id)

    case Map.get(state.zone_creatures.creatures, guid) do
      %{auras: auras} when is_map(auras) and not is_nil(id) ->
        Enum.any?(Map.values(auras), &(Map.get(&1, :effect_unique_id) == id))

      _ ->
        false
    end
  end

  defp aura_source(aura),
    do: %{
      spell4_id: Map.get(aura, :spell4_id, 0),
      root_spell4_id: Map.get(aura, :root_spell4_id) || 0
    }

  # Dead: cancel casts and charge windows, and drop held keys and queued casts
  # so neither a timer nor a held-key repeat fires after the wake-up.
  @cast_result_caster_dead 0x39
  defp cancel_casts_on_death(state, guid) do
    state
    |> let_go_held_keys(guid)
    |> update_caster(guid, fn caster, unit ->
      Caster.interrupt(%{caster | queued: %{}}, @cast_result_caster_dead, unit, now())
    end)
  end

  # Departure and force-removed casts bypass update_caster/3:
  # packets and timers go out as they are, and the zone state actions among them (a ground
  # cast's field unit taken away, `{:despawn_field_unit, guid}`) are applied. Handed to
  # perform_spell_action/4, a state action raised FunctionClauseError and took the zone down.
  defp perform_ended_cast_actions(state, guid, info, actions) do
    {state_actions, actions} = Enum.split_with(actions, &state_action?/1)
    Enum.each(actions, &perform_spell_action(state, guid, info, &1))
    Enum.reduce(state_actions, state, &apply_state_action(&2, guid, &1))
  end

  # A creature left combat (gave up its target, leashed): the casts it had begun
  # stop, so none lands after it has let go. Its viewers are told (ServerSpellFinish)
  # and the executes and finishes already scheduled find no cast.
  @cast_result_spell_cancelled 0x06
  defp cancel_creature_casts(state, guid) do
    case Map.get(state.creature_casters, guid) do
      %{pending: pending} = caster when map_size(pending) > 0 ->
        # (with the creature's unit, so a cooldown a closed window starts keeps its modifiers)
        {caster, _actions} =
          Caster.interrupt(
            caster,
            @cast_result_spell_cancelled,
            creature_unit(state, guid, caster),
            now()
          )

        BezgelorWorld.Zone.CombatHooks.casts_stopped(
          pending,
          &send_near_creature(state, guid, &1, &2)
        )

        state = put_creature_caster(state, guid, caster)

        %{
          state
          | zone_creatures:
              Creatures.update(state.zone_creatures, guid, &Map.put(&1, :casting_until, nil))
        }

      _ ->
        state
    end
  end

  # A creature evades: its next fight starts with every ability up (`Caster.evaded/1`), as its rotation's timers do
  # (`CreatureCombat`). After its casts were stopped, which can start a cooldown. A script that only stops a cast
  # (`{:stop_casting, who}`) keeps the cooldowns: that fight goes on.
  defp clear_creature_cooldowns(state, guid) do
    case Map.get(state.creature_casters, guid) do
      nil -> state
      caster -> %{state | creature_casters: Map.put(state.creature_casters, guid, Caster.evaded(caster))}
    end
  end

  # A creature died with casts under way: they stop at once, so no telegraph keeps filling over
  # its corpse. Its viewers get ServerSpellInterrupted1 for each with CastResult CasterMovement
  # (0x22): the client's end of a spell (0x1405a5550 -> 0x14053e1b0) ends every telegraph of the
  # spell only for that result, and otherwise only the rows flagged to end with it, leaving the
  # rest to fill to their end (as ServerSpellFinish did, and the death itself does nothing to
  # them); any other result than 8 (Finish) also stops the cast's visuals. The cast would not
  # have landed anyway (`Caster.execute/5` drops a dead creature's cast); this tells the client.
  @cast_result_caster_movement 0x22
  # A player that leaves this zone (a teleport, an instance entry) ends its casts the way a move
  # ends them (CastResult CasterMovement, 0x22). The client keeps a spell object, and its cast
  # animation, until a ServerSpellFinish or an interrupt; a teleport sends neither, and the
  # caster's removal is not sent to its own client. The viewers are told as well
  # (`Caster.interrupt/3` -> `ended_early/3`). Report 1551: a cast animation kept looping after a
  # dungeon teleport. A cast that only waits for its last hits gets its Finish (`Caster.leave/4`).
  defp end_casts_on_leave(state, entity, %{caster: caster} = info, now) do
    unit = spell_unit(state, entity, info)
    {caster, actions} = Caster.leave(caster, @cast_result_caster_movement, unit, now)
    state = put_in(state.player_info[entity.guid].caster, caster)
    perform_ended_cast_actions(state, entity.guid, info, actions)
  end

  # A player who enters again in place of its old unit: nobody is told that the old one went (`drop_player/4` with
  # `:reenter`), so the others would keep its casts. Its own client starts afresh and is told nothing.
  defp end_casts_on_reenter(state, guid) do
    case {state.entities[guid], state.player_info[guid]} do
      {%Entity{} = entity, %{caster: caster} = info} ->
        {caster, actions} = Caster.leave(caster, @cast_result_caster_movement, spell_unit(state, entity, info), now())

        actions =
          Enum.flat_map(actions, fn
            {:to_all, opcode, data} -> [{:to_others, opcode, data}]
            {:to_caster, _opcode, _data} -> []
            action -> [action]
          end)

        state = put_in(state.player_info[guid].caster, caster)
        perform_ended_cast_actions(state, guid, info, actions)

      _ ->
        state
    end
  end

  defp stop_dead_creature_casts(state, guid) do
    case Map.get(state.creature_casters, guid) do
      %{pending: pending} = caster when map_size(pending) > 0 ->
        {caster, _actions} =
          Caster.interrupt(
            caster,
            @cast_result_caster_movement,
            creature_unit(state, guid, caster),
            now()
          )

        for id <- Map.keys(pending) do
          packet = %ServerSpellInterrupted1{
            server_unique_id: id,
            cast_result: @cast_result_caster_movement,
            caster_unit_id: guid,
            cancel_cast: true
          }

          {:ok, writer} = ServerSpellInterrupted1.write(packet, PacketWriter.new())

          send_near_creature(
            state,
            guid,
            :server_spell_interrupted1,
            PacketWriter.to_binary(writer)
          )
        end

        state = put_creature_caster(state, guid, caster)

        %{
          state
          | zone_creatures:
              Creatures.update(
                state.zone_creatures,
                guid,
                &(&1 |> Map.put(:casting_until, nil) |> Map.delete(:facing_held))
              )
        }

      _ ->
        state
    end
  end

  # `by`: the unit whose interrupt it was, or nil. A player's interrupt that stopped a cast sets off its
  # procs on interrupting a foe (proc trigger 206) and the links of `spell4_id`, the spell of the crowd
  # control that did it (`interrupt_links/3`).
  defp interrupt_creature_cast(state, guid, by \\ nil, spell4_id \\ nil) do
    case Map.get(state.creature_casters, guid) do
      nil ->
        state

      # Only the casts under way stop: an instant cast waiting for its execution (the
      # Moment of Opportunity an interrupt earlier in the same execution started) goes on.
      caster ->
        case Caster.interrupt_under_way(caster, @cast_result_cc_interrupt) do
          {_caster, _actions, stopped} when map_size(stopped) == 0 ->
            aura_interrupted(state, guid)

          {caster, _actions, stopped} ->
            state
            |> creature_cast_interrupted(guid, caster, stopped)
            |> foe_proc(by, guid, :interrupted_foe, nil)
            |> interrupt_links(by, spell4_id)
        end
    end
  end

  # No cast bar under way: an ability that runs as an aura on the creature ends when its own Moment of
  # Opportunity takes that aura off (`Zone.CombatHooks.aura_interrupted/3`).
  defp aura_interrupted(state, guid) do
    creature = Map.get(state.zone_creatures.creatures, guid) || %{}
    moo_spell = get_in(creature, [Access.key(:script_flags, %{}), :moo_spell])
    held = BezgelorWorld.Spell.Auras.spell_ids(Map.get(creature, :auras) || %{})

    case BezgelorWorld.Zone.CombatHooks.aura_interrupted(guid, moo_spell, held) do
      nil -> state
      moo -> cast_for(state, guid, moo, now())
    end
  end

  defp creature_cast_interrupted(state, guid, caster, pending) do
    state = put_creature_caster(state, guid, caster)

    state = %{
      state
      | zone_creatures:
          Creatures.update(
            state.zone_creatures,
            guid,
            &BezgelorWorld.Zone.CreatureCombat.cast_interrupted(&1, now())
          )
    }

    # The cast bar stops; a Moment of Opportunity (Zone.CombatHooks).
    moo_spell =
      get_in(state.zone_creatures.creatures, [
        guid,
        Access.key(:script_flags, %{}),
        :moo_spell
      ])

    state =
      case BezgelorWorld.Zone.CombatHooks.creature_interrupted(
             guid,
             pending,
             &send_near_creature(state, guid, &1, &2),
             moo_spell
           ) do
        nil -> state
        moo -> cast_for(state, guid, moo, now())
      end

    ScriptHooks.creature_interrupted(
      state,
      guid,
      for({_id, %{spell4: s}} <- pending, do: s.id),
      &script_effect/2
    )
  end

  # Spell.AuraEffects actions.
  defp aura_action(state, _guid, {:remove_auras, target, selector, reason, opts}) do
    if Map.has_key?(state.player_info, target),
      do:
        change_player_auras(
          state,
          target,
          &PlayerAuras.remove(&1, target, selector, reason, opts)
        ),
      else:
        creature_auras_ended(%{
          state
          | zone_creatures:
              Creatures.remove_auras(state.zone_creatures, target, selector, reason, opts)
        })
  end

  # An interrupting CC met interrupt armor: its points go (as many as are left; none for a row that
  # takes none, `InterruptArmor.points/1`), the CC is blocked.
  defp aura_action(state, _guid, {:interrupt_armor_hit, target, caster, spell4_id, cc, points}) do
    Logger.debug(
      "[InterruptArmor] #{target}: CC #{cc} from #{caster} (spell #{spell4_id}) blocked"
    )

    :telemetry.execute([:bezgelor, :spell, :interrupt_armor], %{count: 1}, %{cc: cc})

    # The combat log: blocked by infinite armor (Target_InfiniteInterruptArmor, no point taken),
    # by armor that lost nothing (Target_InterruptArmorBlocked) or by armor that took points
    # (Target_InterruptArmorReduced, the points taken: the row's, at most what was left). Sent
    # where the unit's CC packets go: a player's to all, a creature's to its viewers.
    player? = Map.has_key?(state.player_info, target)

    armor =
      if player?,
        do: PlayerAuras.interrupt_armor(state.player_info[target]),
        else: elem(Creatures.interrupt_armor(state.zone_creatures, target), 0)

    infinite? = not player? and armor < 0

    {opcode, data} =
      AuraPackets.cc_log(target, caster, spell4_id, cc,
        result:
          AuraPackets.cc_result(
            cond do
              infinite? -> :target_infinite_interrupt_armor
              points == 0 -> :target_interrupt_armor_blocked
              true -> :target_interrupt_armor_reduced
            end
          ),
        interrupt_armor: if(infinite?, do: 0, else: min(points, max(armor, 1)))
      )

    if player?,
      do: send_near_player(state, target, opcode, data, nil),
      else:
        for(
          c <- BezgelorWorld.CreatureViewers.viewers(target),
          do: Connection.send_packet(c, opcode, data)
        )

    cond do
      # (nothing taken: the recharge timer does not start either)
      points == 0 ->
        state

      player? ->
        {_result, info, outbound} =
          PlayerAuras.interrupt_armor_hit(state.player_info[target], target, points)

        state = put_in(state.player_info[target], info)
        deliver(state, target, outbound)
        state

      true ->
        {_result, zone_creatures} =
          Creatures.interrupt_armor_hit(state.zone_creatures, target, points)

        %{state | zone_creatures: zone_creatures}
    end
  end

  # Into the Void (Void Slip): every creature forgets the unit.
  defp aura_action(state, _guid, {:threat, :all, unit, :drop}) do
    Logger.debug("[Threat] every creature drops #{unit}")

    %{state | zone_creatures: Creatures.forget(state.zone_creatures, unit)}
  end

  # ThreatModification "drop": the creature forgets the caster.
  defp aura_action(state, _guid, {:threat, creature, player, :drop}) do
    Logger.debug("[Threat] #{creature} drops #{player}")

    %{
      state
      | zone_creatures:
          Creatures.update(state.zone_creatures, creature, fn c ->
            put_in(c.ai.threat_table, Map.delete(c.ai.threat_table, player))
          end)
    }
  end

  # Scale current threat without creating an entry or changing combat participation.
  defp aura_action(state, _guid, {:threat, creature, caster, {:scale, factor}}) do
    %{
      state
      | zone_creatures:
          Creatures.update(state.zone_creatures, creature, fn c ->
            update_in(
              c.ai.threat_table,
              &Map.replace_lazy(&1, caster, fn current -> round(current * factor) end)
            )
          end)
    }
  end

  # Extra (or less) threat from a damage effect's threat multipliers; never
  # below 1 for a unit already on the list.
  defp aura_action(state, _guid, {:threat, creature, attacker, {:add, amount}}) do
    attacker = Pets.owner(state, attacker) || attacker

    %{
      state
      | zone_creatures:
          Creatures.update(state.zone_creatures, creature, fn c ->
            case Map.fetch(c.ai.threat_table, attacker) do
              {:ok, current} ->
                put_in(c.ai.threat_table[attacker], max(current + amount, 1))
                |> BezgelorWorld.Zone.CreatureCombat.touch(attacker, now())

              :error ->
                c
            end
          end)
    }
  end

  # Threat handed over by a ThreatTransfer aura: its caster goes onto the list
  # (as a healer does) if it is not on it. A caster who has left gets nothing.
  defp aura_action(state, _guid, {:threat, creature, to, {:transfer, amount}}) do
    if Map.has_key?(state.player_info, to) do
      %{
        state
        | zone_creatures:
            Creatures.transfer_threat(state.zone_creatures, creature, to, amount, now())
      }
    else
      state
    end
  end

  # A pet takes a share of its owner's current threat (Spell.AuraEffects, the Geist's Enrage).
  defp aura_action(state, _guid, {:threat, :all, pet, {:take, owner, share}}) do
    Logger.debug("[Threat] pet #{pet} takes #{share} of #{owner}'s threat")

    %{state | zone_creatures: Creatures.take_threat(state.zone_creatures, pet, owner, share, now())}
  end

  # A bot of displayed Tier 4 or higher comes with a buff that it and its owner each cast on
  # themselves (`Spell.DesignedLinks.bot_buff/1`); Zone.Pets ends the owner's when the bot goes.
  defp aura_action(state, _guid, {:summon_pet, owner, %{spell4_id: summon} = spec}) do
    before = pet_guids(state, owner)
    state = Pets.summon(state, owner, spec)
    new = pet_guids(state, owner) -- before

    # A pet that dies of its own accord (`DesignedLinks.life_end_ms/1`).
    if ms = DesignedLinks.life_end_ms(summon) do
      for guid <- new, do: Process.send_after(self(), {:pet_life_end, guid}, ms)
    end

    state =
      case {DesignedLinks.bot_buff(summon), new} do
        {buff, [pet | _]} when is_integer(buff) ->
          Enum.reduce([owner, pet], state, &cast_for(&2, &1, %{spell4_id: buff}, now()))

        _ ->
          state
      end

    state |> open_with_pets(owner, summon, new) |> sync_pet_death_effects(owner)
  end

  defp aura_action(state, _guid, {:pets_go_to, owner, point}),
    do: Pets.order(state, owner, {:go_to, point}, now())

  # An instant interrupting CC (Spell.AuraEffects): the target's casts stop.
  defp aura_action(state, guid, {:interrupt_cast, target}) do
    if Map.has_key?(state.player_info, target),
      do: interrupt_player_cast(state, target, guid),
      else: interrupt_creature_cast(state, target, guid)
  end

  # The unit's own SpellCounter (a dash, Sprint, "Cancel Cast"): a player's casts stop as above,
  # except the instant casts the server set off that only wait for their execution (the buff a
  # dash proc started, `Spell.Caster.counter_own/4`); a creature's as an interrupt stops them.
  defp aura_action(state, _guid, {:interrupt_cast, target, :own_cast}) do
    if Map.has_key?(state.player_info, target),
      do:
        update_caster(state, target, fn caster, unit ->
          Caster.counter_own(caster, @cast_result_cc_interrupt, unit, now())
        end),
      else: interrupt_creature_cast(state, target)
  end

  # SpellForceRemoveChanneled (Spell.AuraEffects): the target's casts under way of a Spell4 or a
  # Spell4Base stop, as retail does with CastResult 8; the spell carrying the effect goes on.
  @cast_result_force_removed 0x08

  defp aura_action(state, _guid, {:stop_casts, target, selector, except}) do
    picks = BezgelorWorld.Spell.Auras.selector(selector)
    match? = fn spell4 -> spell4.id != except and picks.(%{spell4_id: spell4.id}) end

    case {Map.get(state.player_info, target), Map.get(state.creature_casters, target)} do
      {%{caster: caster} = info, _} ->
        {caster, actions, _stopped} =
          Caster.interrupt_matching(caster, match?, @cast_result_force_removed, target)

        state = put_in(state.player_info[target].caster, caster)
        perform_ended_cast_actions(state, target, info, actions)

      {nil, nil} ->
        state

      {nil, caster} ->
        # Not an interrupt by crowd control: no Moment of Opportunity.
        case Caster.interrupt_matching(caster, match?, @cast_result_force_removed) do
          {_caster, _actions, stopped} when map_size(stopped) == 0 ->
            state

          {caster, actions, stopped} ->
            for {kind, opcode, data} <- actions,
                kind in [:to_all, :to_others],
                do: send_to_players(state, opcode, data, nil)

            state = put_creature_caster(state, target, caster)

            state = %{
              state
              | zone_creatures:
                  Creatures.update(
                    state.zone_creatures,
                    target,
                    &Map.put(&1, :casting_until, nil)
                  )
            }

            # A boss script waiting for the cast hears that it will not complete.
            ids = for {_id, %{spell4: s}} <- stopped, do: s.id
            ScriptHooks.creature_interrupted(state, target, ids, &script_effect/2)
        end
    end
  end

  # Shields (Zone.PlayerResources): damage took part of a hit from a player's
  # shield; a HealShields restored some.
  defp aura_action(state, guid, {:consume_shield, target, amount}) do
    at = now()
    state = %{state | zone_creatures: Creatures.consume_shield(state.zone_creatures, target, amount, at)}
    spent = pvp_pool_spent(state, target, amount, &PlayerResources.shield/1)

    before = player_shield(state, target)

    state
    |> change_player_resources(target, &PlayerResources.consume_shield(&1, target, amount, at))
    |> absorbed_pvp_hit(target, guid, spent)
    |> shield_procs(target)
    |> shield_depleted_procs(target, guid, before)
  end

  defp aura_action(state, _guid, {:heal_shield, target, amount}) do
    %{state | zone_creatures: Creatures.heal_shield(state.zone_creatures, target, amount)}
    |> change_player_resources(target, &PlayerResources.heal_shield(&1, target, amount))
    |> shield_procs(target)
  end

  defp aura_action(state, _guid, {:reboot_shield, target}),
    do: change_player_resources(state, target, &{PlayerResources.reboot_shield(&1), []})

  defp aura_action(state, guid, {:resolve_shield_heal, target, {effect, spell4, caster, opts}}) do
    case unit_of(state, target, now()) do
      %{type: :player} = unit ->
        actions = SupportEffects.shield_heal_actions(effect, unit, spell4, caster, opts)

        Enum.reduce(actions, state, fn
          {:to_all, opcode, data}, state ->
            send_to_players(state, opcode, data, nil)
            state

          action, state ->
            apply_state_action(state, guid, action)
        end)

      _ ->
        state
    end
  end

  defp aura_action(state, _guid, {:proxy_tick, caster, request}),
    do: cast_for(state, caster, request, now())

  defp aura_action(state, _guid, {:proxy_pulse, caster, pulse}),
    do: proxy_pulse(state, caster, pulse, now())

  # An attack was avoided (deflected): the victim's procs (51), the attacker's (52), and a creature
  # out of combat turns on the player it deflected (designed: a deflected
  # opener still starts the fight; before, the creature ignored it and the
  # player stayed out of combat, its builder resource decaying).
  defp aura_action(state, _guid, {:avoided, victim, attacker, source}) do
    state =
      with true <- Map.has_key?(state.player_info, attacker),
           %{ai: %{state: ai_state}} when ai_state in [:idle, :patrol, :wandering, :combat] <-
             Creatures.get(state.zone_creatures, victim, now()) do
        # In combat already, the deflected attack is still an exchange with the attacker
        # (the threat timeout, CreatureCombat.touch/3).
        zone_creatures =
          if ai_state == :combat,
            do:
              Creatures.update(
                state.zone_creatures,
                victim,
                &BezgelorWorld.Zone.CreatureCombat.touch(&1, attacker, now())
              ),
            else: Creatures.enter_combat(state.zone_creatures, victim, attacker, now())

        %{state | zone_creatures: zone_creatures}
      else
        _ -> state
      end

    state
    |> avoidance_procs(victim, attacker, source)
    |> deflected_procs(attacker, victim, source)
  end

  # A certain deflect took a hit (Sentinel's Guard): one is spent for the attack, the aura stays.
  defp aura_action(state, _guid, {:spend_deflect, victim, attack}) do
    update_player_info(state, victim, fn info ->
      auras = Map.get(info, :auras, %{})
      auras = BezgelorWorld.Spell.ForcedAction.spend_deflect(auras, attack, now())
      Map.put(info, :auras, auras)
    end)
  end

  # An attack glanced: the victim's glance procs (trigger 249).
  defp aura_action(state, _guid, {:glanced, victim, attacker, source}) do
    if hit_from_proc?(state, attacker, source),
      do: state,
      else: fire_unit_procs(state, victim, :glanced, attacker, source: source)
  end

  # A critical direct hit: the victim's procs on taking a critical hit (triggers 146 and 50).
  defp aura_action(state, _guid, {:took_crit, victim, attacker, source}) do
    if hit_from_proc?(state, attacker, source),
      do: state,
      else:
        state
        |> fire_unit_procs(victim, :took_crit, attacker, source: source)
        |> fire_unit_procs(victim, :took_critical_damage, attacker, source: source)
  end

  # For an eligible attack start, stealth breaks unless the spell keeps it
  # (Spell4.spellCastStealthChange 2; designed reading: 0 and 1 break it, but see
  # `Caster.breaks_stealth?/1`).
  defp aura_action(state, guid, {:cast_started, caster, spell4_id, check_stealth}) do
    with true <- check_stealth and caster == guid,
         %{} = info <- state.player_info[caster],
         true <- PlayerAuras.stealthed?(info),
         true <- Caster.breaks_stealth?(spell4_id) do
      change_player_auras(state, caster, &PlayerAuras.remove(&1, caster, :stealth, :removed))
    else
      _ -> state
    end
  end

  defp aura_action(state, _guid, _action), do: state

  # GM / portal: clear a player's auras (every one, passives included; they
  # come back on the next zone entry).
  defp clear_player_auras(state, guid) do
    Logger.info("[Auras] #{guid}: auras cleared by a GM")
    change_player_auras(state, guid, &PlayerAuras.remove(&1, guid, :all, :removed))
  end

  # An aura changed Max Health (property 7: Back in Action's x1.03): the player's maximum is the
  # value with its auras, which regeneration and heals fill up to; health above a lowered maximum
  # comes down to it.
  defp aura_max_health(state, guid) do
    with %{} = info <- state.player_info[guid],
         %Entity{health: health} = entity when is_integer(health) <- state.entities[guid] do
      max_health =
        PlayerProperties.max_health(
          PlayerResources.effective_properties(info),
          entity.max_health || 100
        )

      entity = %{entity | max_health: max_health, health: min(health, max_health)}
      state = put_in(state.entities[guid], entity)

      if entity.health < health do
        send_packet_to_player(state, guid, %ServerPlayerHealthUpdate{
          unit_id: guid,
          health: entity.health
        })

        send_packet_to_players(
          state,
          %ServerEntityHealthUpdate{unit_id: guid, health: entity.health},
          guid
        )
      end

      state
    else
      _ -> state
    end
  end

  @move_speed_multiplier 100
  @launch_ms 400

  # A property a modifier aura changed: its base and current value, to the player (a maximum its
  # nameplate shows, to everyone who has it).
  defp send_modified_property(state, guid, property) do
    with %{} = info <- state.player_info[guid],
         %Entity{} = entity <- state.entities[guid] do
      unit = player_unit(entity, info)

      base =
        Map.get(info.properties, property, BezgelorData.Store.unit_property_default(property))

      value = Map.get(unit.properties, property, base)

      packet = %ServerEntityPropertiesUpdate{
        unit_id: guid,
        properties: [{property, base / 1, value / 1}]
      }

      if property in @shown_maxima,
        do: send_packet_to_players(state, packet),
        else: send_packet_to_player(state, guid, packet)

      # The client moves the unit its player controls at that unit's own MoveSpeedMultiplier (WildStar64 0x1405b4758), so
      # what speeds the pilot of a drone up or slows them is the drone's too (Speed Boost 57291), and the rider's of Runt his
      # (Ravenok Racer's Speed Buff 36827).
      if property == @move_speed_multiplier and (Mounts.flies?(info[:mount]) or Mounts.held?(info[:mount])),
        do: send_packet_to_player(state, guid, %{packet | unit_id: info.mount.guid})

      # The movement check's allowed speed (BezgelorProtocol.MovementCheck).
      if property in BezgelorProtocol.MovementCheck.speed_properties() and
           is_pid(info[:connection]),
         do: send(info.connection, {:speed_property, property, value})

      # (a quest's form moves at its player's pace, sprint included: as a drone, above)
      if property == @move_speed_multiplier and Mounts.form?(info[:mount]),
        do: send_packet_to_player(state, guid, %{packet | unit_id: info.mount.guid})
    end
  end

  # NexusForever UnitEntity.HandleStatUpdate: every 0.25 s (this tick) a live
  # unit below full health heals MaxHealth / 200. Unlike NexusForever, only out
  # of combat (it heals in combat too, which a level 3 Warrior would out-heal a
  # same-level creature with); creatures heal fully when they evade instead.
  defp regenerate_players(state) do
    Enum.reduce(state.player_info, state, fn {guid, info}, state ->
      with nil <- info.ghost,
           false <- MapSet.member?(state.players_in_combat, guid),
           %Entity{health: health, max_health: max} = entity
           when is_integer(health) and is_integer(max) and health > 0 and health < max <-
             state.entities[guid] do
        health = min(health + max(div(max, 200), 1), max)
        state = put_in(state.entities[guid], %{entity | health: health})

        send_packet_to_player(state, guid, %ServerPlayerHealthUpdate{
          unit_id: guid,
          health: health
        })

        send_packet_to_players(
          state,
          %ServerEntityHealthUpdate{unit_id: guid, health: health},
          guid
        )

        health_procs(state, guid)
      else
        _ -> state
      end
    end)
  end

  # A duel event (DuelHooks): duellists count as in combat while their duel is
  # active, so when the event started or ended a duel the set of players in
  # combat is brought up to date now, not on the next creature tick (up to
  # 250 ms later). Otherwise a duel that had just ended still refused an
  # immediate rematch (player_in_combat), and the clients heard late.
  defp duel_hook(state, fun) do
    {_, state} = with_duel_result(state, &{nil, fun.(&1)})
    state
  end

  defp with_duel_result(state, fun) do
    before = DuelHooks.in_combat(state)
    {result, state} = fun.(state)

    {result,
     if(DuelHooks.in_combat(state) == before, do: state, else: update_players_in_combat(state))}
  end

  # A creature's threat list (NexusForever's threat is mutual), an active duel and a recent
  # battleground hit keep players in combat. A stealth does not need its own rule: a creature keeps a
  # player who stealths in its fight on its threat list (`Zone.CreatureCombat`, GitHub #2509).
  defp update_players_in_combat(state) do
    now = now()

    engaged =
      state.zone_creatures
      |> Creatures.engaged()
      |> MapSet.intersection(state.players)
      |> MapSet.union(DuelHooks.in_combat(state))
      |> MapSet.union(PvpHooks.in_combat(state, now))

    for guid <- MapSet.symmetric_difference(engaged, state.players_in_combat) do
      send_packet_to_players(state, %ServerUnitEnteredCombat{
        unit_id: guid,
        in_combat: MapSet.member?(engaged, guid)
      })
    end

    left = MapSet.difference(state.players_in_combat, engaged)
    entered = MapSet.difference(engaged, state.players_in_combat)
    state = %{state | players_in_combat: engaged}

    # Entering combat stops an out-of-combat sprint (Zone.Mobility), and sets off the AMPs that act
    # "Upon entering combat" (proc trigger 57, `Spell.Procs` `@combat_amps`), now that the player counts
    # as in combat (their buffs last while in combat, Prerequisite 903).
    state =
      Enum.reduce(entered, state, fn guid, state ->
        state
        |> run_mobility(guid, {:combat, true})
        |> fire_player_procs(guid, :entered_combat, nil)
      end)

    # Leaving combat: procs 44 (Spell.Procs), the resource decay clock and
    # Sprint mode's sprint.
    Enum.reduce(left, state, fn guid, state ->
      state
      |> update_player_info(guid, &Map.put(&1, :left_combat_at, now()))
      |> fire_player_procs(guid, :left_combat, nil)
      |> run_mobility(guid, {:combat, false})
    end)
  end

  # Sprint and dash: Zone.Mobility decides, the player casts or loses the spells.
  defp run_mobility(state, guid, request) do
    case state.player_info[guid] do
      nil ->
        state

      info ->
        ctx = %{
          in_combat?: MapSet.member?(state.players_in_combat, guid),
          # (in a quest's form a player sprints as on foot: a recording has the foot sprint's icon over the vind)
          mounted?: info[:mount] != nil and not Mounts.form?(info[:mount]),
          mount_sprint?: Mounts.sprint_follows_mode?(info[:mount]),
          board?: Mounts.trail?(info[:mount]),
          flies?: Mounts.flies?(info[:mount]),
          dead?: info.ghost != nil or match?(%Entity{health: 0}, state.entities[guid]),
          now: now()
        }

        {info, actions} = Mobility.request(info, ctx, request)
        state = put_in(state.player_info[guid], info)
        dash_input? = match?({kind, _} when kind in [:dash, :knockdown_break], request)

        {state, started?} =
          Enum.reduce(actions, {state, false}, fn
            {:cast, spell4_id}, {state, started?} ->
              # Check the dash's table conditions without treating it as an ability press.
              request = %{
                spell4_id: spell4_id,
                user_initiated: false,
                check_caster_state: dash_input?
              }

              {state, cast_actions} =
                update_caster_actions(state, guid, fn caster, unit, info ->
                  Caster.cast(caster, SpecHooks.with_tier(request, info), unit, now())
                end)

              started =
                Enum.any?(cast_actions || [], &match?({:to_all, :server_spell_start, _}, &1))

              {state, started? or started}

            {:remove, spells}, {state, started?} ->
              {change_player_auras(
                 state,
                 guid,
                 &PlayerAuras.remove(&1, guid, fn a -> a.spell4_id in spells end, :cancelled)
               ), started?}
          end)

        # A dash or knockdown dive the zone accepted (its cast started; a refused one
        # starts nothing) is allowed its distance by the connection's movement check.
        with true <- dash_input?,
             true <- started?,
             %{connection: connection} when is_pid(connection) <- state.player_info[guid] do
          send(connection, {:dash_granted})
        end

        # An accepted dash (not a knockdown dive) sets off the holder's dash procs
        # (Spell.Procs trigger 124: Speed Burst, Dash for Heals!, the Hustle item special).
        if started? and match?({:dash, _}, request),
          do: fire_player_procs(state, guid, :dashed, nil),
          else: state
    end
  end

  # A hoverboard speed pad (or holoring) the player crossed casts its boost on
  # it (`Zone.SpeedPads`): the rider casts the pad's spell on itself, through the
  # ordinary path, so its MountSpeedMultiplier modifier lands as an aura and the
  # client gets the usual property update. Not user initiated: no global
  # cooldown, and the cast itself takes nobody off a mount (the boost is the point of riding over it; a
  # Disembark row of the spell still can). `target_id` is the rider, or the
  # pad's unit when the spell has rows for it (record `targets_unit`: a swarm of Fireflies).
  defp speed_pad_cast(state, guid, spell4_id, target_id) do
    Logger.debug("[SpeedPad] #{guid} boosted by spell #{spell4_id}")

    cast_for(
      state,
      guid,
      %{spell4_id: spell4_id, target_id: target_id, user_initiated: false},
      now()
    )
  end

  # A rider a waterspout (`Zone.SpeedPads`, record `activates`) launched has activated that spout: the
  # launch is the activation of its unit, as a press of it is, so the quest credit is the same one
  # ("Use the Big Waterspout to get to the floating islands", 13659, TargetGroup 7664 = 34306).
  # Through `use_unit/3`, as a press is: the spout must be in the rider's view (`@quest_view_range`).
  # The player's challenges count the use too, as they do a unit passed through (Chasing Fireflies 493).
  # A record's `call_id` rings its communicator call too (the Pure Loftite Crystals of A Purer Form, 7434).
  defp launched_by_spout(state, guid, %{guid: unit_guid} = pad) do
    state = state |> use_unit(guid, unit_guid) |> pass_through_activity(guid, unit_guid)

    case Map.get(pad, :call_id) do
      nil ->
        state

      call_id ->
        update_quests(state, guid, fn info, entity ->
          PlayerQuests.touch_call(info, call_id, %{unit: player_unit(entity, info)})
        end)
    end
  end

  # An Eldan Teleporter's effect on the player it carries (Zone.TeleporterHooks), cast as a
  # speed pad's boost is.
  # The level-up animation, effect and sound (bez-mfde): Spell4Base 53378 "Animation, PFX and Sounds
  # displayed at level up", tiers 1-49, at tier `level - 1` (77398 at level 2, 77455 at 50). The tier
  # rule is NexusForever's ClientReplayLevelHandler (the client's GameLib.ReplayLevelUp asks the
  # server to play a level's effect again); that the server casts it on the level up itself is our
  # reading, as no other code path in the client data shows the effect (designed-values.md).
  @level_up_visual_base 53_378
  # "Level-Up": two SapVital effects that give all of Health and all of Endurance.
  @level_up_spell 410

  defp level_up_visual(state, guid, level) when is_integer(level) and level > 1 do
    case BezgelorData.Abilities.tier_spell4(@level_up_visual_base, level - 1) do
      nil ->
        state

      spell4_id ->
        cast_for(
          state,
          guid,
          %{spell4_id: spell4_id, target_id: guid, user_initiated: false},
          now()
        )
    end
  end

  defp level_up_visual(state, _guid, _level), do: state

  defp teleporter_cast(state, guid, spell4_id) do
    Logger.debug("[Teleporter] #{guid}: effect spell #{spell4_id}")
    cast_for(state, guid, %{spell4_id: spell4_id, target_id: guid, user_initiated: false}, now())
  end

  defp send_packet_to_players(state, %module{} = packet, exclude_guid \\ nil) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    data = PacketWriter.to_binary(writer)

    case packet_subject(packet) do
      nil -> send_to_players(state, module.opcode(), data, exclude_guid)
      guid -> send_near_player(state, guid, module.opcode(), data, exclude_guid)
    end
  end

  # The unit a packet is about, for the packets that say something about one entity and nothing else (they go to
  # the players who have it: `send_near_player/5`, which sends a creature's to everyone as before).
  defp packet_subject(%ServerEntityHealthUpdate{unit_id: guid}), do: guid
  defp packet_subject(%ServerEntityPropertiesUpdate{unit_id: guid}), do: guid
  defp packet_subject(%ServerUnitEnteredCombat{unit_id: guid}), do: guid
  defp packet_subject(%ServerEntityDeathState{unit_id: guid}), do: guid

  defp packet_subject(%BezgelorProtocol.Packets.World.ServerEntityFaction{unit_id: guid}),
    do: guid

  defp packet_subject(_packet), do: nil

  # A packet about player `guid` (its mount's, its taxi's) to those who have it.
  defp send_packet_near_player(state, guid, %module{} = packet, exclude_guid) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    send_near_player(state, guid, module.opcode(), PacketWriter.to_binary(writer), exclude_guid)
  end

  defp send_packet_to_player(state, guid, %module{} = packet) do
    with %{connection: connection} <- Map.get(state.player_info, guid) do
      {:ok, writer} = module.write(packet, PacketWriter.new())
      Connection.send_packet(connection, module.opcode(), PacketWriter.to_binary(writer))
    end
  end

  # Damage to a player: its health goes down, it is told
  # (ServerPlayerHealthUpdate) and so is everyone else (ServerEntityHealthUpdate);
  # at 0 it dies (NexusForever Player.ModifyHealth / OnDeath).
  # A duel opponent's blow stops at 1 HP and wins the duel. Other player hits
  # require opposing teams in an active battleground (Zone.DuelHooks.health_after_hit/4).
  # `attacker` is a unit, nil (nothing known) or `:falling` (`fall_hit/3`); `mask` is the
  # player's health update's UpdateHealthMask.
  # A fall (Zone.FallDamage, the cause :falling): the same pipeline as any hit, with the
  # health update's FallDamage flag.
  defp fall_hit(state, guid, amount),
    do: damage_player(state, guid, amount, :falling, BezgelorWorld.Zone.FallDamage.health_mask())

  # A player in god mode (`/c death god`, BezgelorWorld.GodMode) keeps its health whatever
  # hits it: spells, swings, falls and scripted wipes. A GM's own `/c death kill` and the
  # unstuck death go to apply_player_damage/6 and so still kill.
  defp damage_player(state, guid, amount, attacker, mask \\ 0, source \\ nil) do
    if BezgelorWorld.GodMode.on?(guid) do
      Logger.debug("[GodMode] #{guid} ignored #{amount} damage from #{inspect(attacker)}")
      state
    else
      # (a drain, the source :vital_drain, is no hit: the pilot pays their own)
      case source != :vital_drain && Mounts.hit(get_in(state.player_info, [guid, :mount]), amount) do
        {:ok, mount} -> state |> shield_struck(guid, mount, amount, attacker) |> damage_vehicle(guid, mount, attacker)
        _ -> apply_player_damage(state, guid, amount, attacker, mask, source)
      end
    end
  end

  # A hit on the pilot of a vehicle that fights as a unit of its own (`Mounts.fights?/1`): `mount` is the vehicle after
  # it. The pilot's health is not touched (a rented one's pilot can have paid with the shield, `Mounts.as_fighter/2`). With
  # no health left the vehicle goes (`Mounts.wreck?/1`) and the pilot stands where it was.
  defp damage_vehicle(state, guid, mount, attacker) do
    state = put_in(state.player_info[guid].mount, mount)
    state = creature_hit_player(state, attacker, guid)

    if mount.health == 0 do
      Logger.info(
        "Player #{guid}'s vehicle #{mount.guid} (creature #{mount.creature_id}) is destroyed"
      )

      dismount_player(state, guid, wreck: Mounts.wreck?(mount))
    else
      send_mount_outbound(state, guid, [
        {:all, %ServerEntityHealthUpdate{unit_id: mount.guid, health: mount.health}}
      ])

      state
    end
  end

  # The shield of a rented vehicle's pilot takes a share of its hits, so it waits for the last of them before it fills up
  # again, as on foot (`PlayerResources.damaged/2`); not for the vehicle's wear, which its pilot casts and no shield takes.
  defp shield_struck(state, guid, mount, amount, attacker) do
    if amount > 0 and attacker != guid and Mounts.rented?(mount),
      do: update_player_info(state, guid, &PlayerResources.damaged(&1, now())),
      else: state
  end

  # How long the wreck of a destroyed vehicle lies there: the Flank Tanks' are gone 6 to 8 s after the explosion in
  # three recordings.
  @wreck_ms 7_000

  defp clear_wreck_later(vehicle),
    do: Process.send_after(self(), {:clear_wreck, vehicle}, @wreck_ms)

  # A player (or its pet) killed another player: the killer's procs on killing a player (proc trigger 2,
  # `Spell.Procs` `@killed_player_amps`). A duel's defeat is no kill.
  defp killed_player_procs(state, attacker, victim, source) when is_integer(attacker) do
    killer = Pets.owner(state, attacker) || attacker

    if killer != victim and Map.has_key?(state.player_info, killer),
      do: fire_player_procs(state, killer, :killed_player, victim, source: source),
      else: state
  end

  defp killed_player_procs(state, _attacker, _victim, _source), do: state

  # The source :vital_drain ({:vital_share, ...}) is a loss of health that is no hit: it does not
  # dismount, restart the shield's reboot time, wear armor or count as an exchange with a creature.
  defp apply_player_damage(state, guid, amount, attacker, mask \\ 0, source \\ nil) do
    hit? = source != :vital_drain

    case Map.get(state.entities, guid) do
      %Entity{health: health} = entity when is_integer(health) and health > 0 ->
        case DuelHooks.health_after_hit(state, guid, attacker, max(health - amount, 0)) do
          :drop ->
            state

          {outcome, health} ->
            {state, health} =
              if outcome == :defeated,
                do: {state, health},
                else: delay_death(state, guid, health, attacker, source)

            # A hit takes an ordinary rider off its mount, not the pilot of a vehicle whose bar is
            # how it acts, and no rider for a fall (Mounts.damage_dismounts?/2).
            state =
              if hit? and Mounts.damage_dismounts?(get_in(state.player_info, [guid, :mount]), attacker),
                do: dismount_player(state, guid, dismounted_by_damage: true),
                else: state

            state = put_in(state.entities[guid], %{entity | health: health})

            # An empty shield waits for the last hit too, not for the one that emptied it.
            state =
              if hit? and amount > 0,
                do: update_player_info(state, guid, &PlayerResources.damaged(&1, now())),
                else: state

            # A creature's hit (its swing, a boss's area attack) is an exchange with the player
            # it hit: the player stays on its threat list and in combat (the threat timeout,
            # CreatureCombat.touch/3).
            state =
              if hit?,
                do: state |> creature_hit_player(attacker, guid) |> ServiceHooks.took_hit(guid),
                else: state

            state =
              if health < entity.health do
                state
                |> CommandHooks.damaged(guid)
                |> cancel_unstuck(guid)
                |> ActivityHooks.player_damaged(guid, attacker, &script_effect/2)
              else
                state
              end

            BezgelorWorld.Zone.EventHooks.player_damaged(
              state,
              guid,
              attacker,
              entity.health - health
            )

            {state, pvp_hit?} = PvpHooks.damaged(state, guid, attacker, entity.health - health)

            send_packet_to_player(state, guid, %ServerPlayerHealthUpdate{
              unit_id: guid,
              health: health,
              mask: mask
            })

            send_packet_to_players(
              state,
              %ServerEntityHealthUpdate{unit_id: guid, health: health},
              guid
            )

            state =
              cond do
                outcome == :defeated ->
                  duel_hook(state, &DuelHooks.defeated(&1, guid, attacker))

                health == 0 ->
                  state
                  |> player_died(guid, attacker)
                  |> award_killing_blow_charges(attacker, source)
                  |> killed_player_procs(attacker, guid, source)
                  |> kill_links(attacker, source)

                health != entity.health ->
                  health_procs(state, guid)

                true ->
                  state
              end

            {state, pvp_hit?}
            |> sync_pvp_combat(guid, attacker)
            |> break_stealth_on_hit(guid, attacker, if(hit?, do: entity.health - health, else: 0))
        end

      _ ->
        state
    end
  end

  # A unit's hit that took health ends the Stealth auras damage breaks (Spell.AuraEffects,
  # Stealth dataBits02 0). A fall and damage by no unit (drowning) do not: no source says they do.
  # Nor does a vital drain, which is no hit (`apply_player_damage/6`).
  defp break_stealth_on_hit(state, guid, attacker, lost) when is_integer(attacker) and lost > 0 do
    if PlayerAuras.stealthed?(state.player_info[guid] || %{}),
      do:
        change_player_auras(
          state,
          guid,
          &PlayerAuras.remove(&1, guid, :breaks_on_damage, :removed)
        ),
      else: state
  end

  defp break_stealth_on_hit(state, _guid, _attacker, _lost), do: state

  # DelayDeath (Spell.AuraEffects): a hit that would kill a player holding one does not while its
  # hold lasts. On the fatal hit, the first held DelayDeath whose Prerequisite the player meets
  # casts its spell and the DelayDeath combat log goes out; the player stays at 1 health and nothing
  # kills it for the hold time. Mode 2 is an "on death" effect (Spell.AuraEffects): after its hold
  # the player dies ({:delayed_death, guid, ref}), at once when the hold is 0. Before, every mode kept
  # the player alive, so a permanent mode 2 AMP or rune (Self-Destruct, From the Grave, Final
  # Salvo...) went off on every fatal hit and its holder never died.

  defp delay_death(state, guid, 0, attacker, source) do
    now = now()

    with %{} = info <- Map.get(state.player_info, guid),
         %Entity{} = entity <- Map.get(state.entities, guid) do
      cond do
        # A forced death must bypass even an active hold, before any save spends its cooldown.
        Map.get(info, :death_due, false) or Map.get(info, :stuck_death, false) ->
          {state, 0}

        # While a mode 2 death is pending, only its callback may finish it.
        # Other holds expire by time and are genuine death saves.
        Map.has_key?(info, :pending_death) or held?(info, now) ->
          {state, 1}

        true ->
          save_or_hold(state, guid, info, entity, now, attacker, source)
      end
    else
      _ -> {state, 0}
    end
  end

  defp delay_death(state, _guid, health, _attacker, _source), do: {state, health}

  defp held?(%{death_held_until: until}, now), do: until > now
  defp held?(_info, _now), do: false

  defp save_or_hold(state, guid, info, entity, now, attacker, source) do
    unit = spell_unit(state, entity, info)

    info
    |> Map.get(:auras, %{})
    |> BezgelorWorld.Spell.Auras.delay_deaths()
    |> Enum.find(&BezgelorWorld.Spell.Prerequisite.met?(&1.delay_death.prerequisite, unit))
    |> case do
      nil ->
        {state, 0}

      %{delay_death: d} = aura ->
        state = cast_delay_death(state, guid, aura, now)

        cond do
          d.mode == 2 and d.hold_ms <= 0 ->
            {state, 0}

          d.mode == 2 ->
            ref = make_ref()
            Process.send_after(self(), {:delayed_death, guid, ref}, d.hold_ms)
            {put_in(state.player_info[guid][:pending_death], {ref, attacker, source}), 1}

          true ->
            {put_in(state.player_info[guid][:death_held_until], now + d.hold_ms), 1}
        end
    end
  end

  # A DelayDeath goes off on `guid`: the aura's caster casts the spell on it (a Medic's Mending
  # Probes casts its heal on the ally), and the combat log names the holder. `placed` puts the
  # cast at a point.
  defp cast_delay_death(state, guid, %{delay_death: d} = aura, now, placed \\ %{}) do
    # (`death_save`: the health its spell gives is told as a heal, `Spell.Caster` `rescue_heal/3`)
    request =
      Map.merge(%{spell4_id: d.spell4_id, target_id: guid, user_initiated: false, death_save: d.mode != 2}, placed)

    state =
      cond do
        d.spell4_id <= 0 ->
          state

        # A player who dies at once, with no hold.
        d.mode == 2 and d.hold_ms <= 0 and aura.caster_guid == guid and
            is_map_key(state.player_info, guid) ->
          last_cast(state, guid, request, now)

        true ->
          cast_for(state, aura.caster_guid, request, now)
      end

    send_packet_to_players(state, %BezgelorProtocol.Packets.World.ServerCombatLog{
      entry:
        {:delay_death,
         %{
           cast_data: %{
             caster_id: guid,
             target_id: 0,
             spell4_id: aura.spell4_id,
             combat_result: 8
           }
         }}
    })

    state
  end

  # The on-death spell of a player who dies at once (a mode 2 DelayDeath with no hold: Final Salvo 56710). An
  # instant cast executes on its own message, and the death that follows here ends every cast in progress, so
  # the spell started and did nothing (GitHub #2911): what is due now executes now. The hit is not taken yet, so
  # the caster is alive; a pending death meanwhile keeps the spell's own damage from starting another.
  defp last_cast(state, guid, request, now) do
    state = put_in(state.player_info[guid][:pending_death], {make_ref(), nil, nil})

    {state, actions} =
      update_caster_actions(state, guid, fn caster, unit, info ->
        Caster.cast(caster, SpecHooks.with_tier(request, info), unit, now)
      end)

    state =
      for {:schedule, ms, cast_id} when ms <= 0 <- actions || [], reduce: state do
        state ->
          update_caster(state, guid, &Caster.execute(&1, cast_id, &2, now, spell_world(state)))
      end

    update_player_info(state, guid, &Map.delete(&1, :pending_death))
  end

  # A pet's on-death effects (Zone.Pets). It stays in the zone at 1 health for the hold, so its
  # spell goes off where it stands, as its owner's; then it dies by the blow that would have
  # killed it. Only a death comes here: a dismissal removes the pet (Pets.dismiss_where).

  # The damage a hit does to `guid`: one that would kill a pet whose death is held leaves it 1 health.
  defp spare_held_pet(state, guid, attacker, amount) do
    with owner when is_integer(owner) <- Pets.owner(state, guid),
         %{entity: %{health: health}} = creature when is_integer(health) and amount >= health <-
           Creatures.get(state.zone_creatures, guid, now()),
         nil <- Creatures.refusal(creature),
         {:held, state} <- hold_pet_death(state, guid, attacker) do
      {state, max(health - 1, 0)}
    else
      _ -> {state, amount}
    end
  end

  # Cast each on-death effect (mode 2 DelayDeath) the pet holds, once per spell (both of a
  # Phantom's bites put 55715 on it), and hold its death for the longest of their times.
  defp hold_pet_death(state, guid, attacker) do
    now = now()
    creature = Creatures.get(state.zone_creatures, guid, now)

    case Map.get(creature, :pending_death) do
      :due ->
        {:dies, state}

      %{} ->
        {:held, state}

      nil ->
        unit = Unit.from_creature(creature)

        effects =
          creature
          |> Map.get(:auras, %{})
          |> Auras.delay_deaths()
          |> Enum.filter(
            &(&1.delay_death.mode == 2 and
                BezgelorWorld.Spell.Prerequisite.met?(&1.delay_death.prerequisite, unit))
          )
          |> Enum.uniq_by(& &1.delay_death.spell4_id)

        # The explosions have no telegraph: their foes are those round the point they are cast at.
        placed = %{ground_position: creature.entity.position}

        case effects |> Enum.map(& &1.delay_death.hold_ms) |> Enum.max(fn -> 0 end) do
          hold_ms when hold_ms > 0 ->
            ref = make_ref()
            Process.send_after(self(), {:delayed_pet_death, guid, ref}, hold_ms)
            # Before the casts: a hit they bring back on the pet finds its death already held.
            state = put_pending_death(state, guid, %{ref: ref, attacker: attacker, source: nil})
            {:held, Enum.reduce(effects, state, &cast_delay_death(&2, guid, &1, now, placed))}

          _ ->
            {:dies, Enum.reduce(effects, state, &cast_delay_death(&2, guid, &1, now, placed))}
        end
    end
  end

  defp put_pending_death(state, guid, pending),
    do: update_pet(state, guid, &Map.put(&1, :pending_death, pending))

  defp update_pet(state, guid, fun),
    do: %{state | zone_creatures: Creatures.update(state.zone_creatures, guid, fun)}

  # The spell of the blow that a held pet will die by (its killing blow's charges).
  defp pending_source(state, guid, source) do
    case state.zone_creatures.creatures[guid] do
      %{pending_death: %{source: nil} = pending} ->
        put_pending_death(state, guid, %{pending | source: source})

      _ ->
        state
    end
  end

  defp finish_pet_death(state, guid, %{attacker: nil}), do: pet_dies_alone(state, guid)

  defp finish_pet_death(state, guid, %{attacker: attacker, source: source}) do
    state = put_pending_death(state, guid, :due)
    health = state.zone_creatures.creatures[guid].entity.health

    state =
      case damage_creature_in_zone(state, guid, attacker, health) do
        {{:ok, :killed, info}, state} -> state |> creature_killed(attacker, source, info) |> kill_links(attacker, source)
        {_result, state} -> state
      end

    clear_pending_death(state, guid)
  end

  defp pet_dies_alone(state, guid) do
    state = stop_dead_creature_casts(state, guid)
    state = %{state | zone_creatures: Creatures.die(state.zone_creatures, guid, now())}
    clear_pending_death(state, guid)
  end

  defp clear_pending_death(state, guid),
    do: update_pet(state, guid, &Map.delete(&1, :pending_death))

  defp pet_guids(state, owner), do: Map.keys(get_in(state.player_info, [owner, :pets]) || %{})

  # The spell a new pet casts at its owner as it appears (`DesignedLinks.pet_opener/1`).
  defp open_with_pets(state, owner, summon, pets) do
    case DesignedLinks.pet_opener(summon) do
      nil ->
        state

      opener ->
        Enum.reduce(pets, state, &cast_for(&2, &1, %{spell4_id: opener, target_id: owner}, now()))
    end
  end

  # The on-death effects an owner's AMPs give its pets (Pets.death_effects/1): each living pet
  # casts on itself the ones whose prerequisite the owner meets, and loses the others.
  defp sync_pet_death_effects(state, owner) do
    effects =
      for {guid, pet} <- get_in(state.player_info, [owner, :pets]) || %{},
          {spell4_id, prerequisite} <- Pets.death_effects(pet.spell4_id),
          %{entity: %{health: health}} when is_integer(health) and health > 0 <-
            [state.zone_creatures.creatures[guid]],
          do: {guid, spell4_id, prerequisite}

    with [_ | _] <- effects,
         %Entity{} = entity <- Map.get(state.entities, owner) do
      unit = spell_unit(state, entity, state.player_info[owner])

      Enum.reduce(effects, state, fn {guid, spell4_id, prerequisite}, state ->
        met? = BezgelorWorld.Spell.Prerequisite.met?(prerequisite, unit)

        held? =
          state.zone_creatures
          |> Creatures.auras(guid)
          |> Enum.any?(fn {_id, aura} -> aura.spell4_id == spell4_id end)

        cond do
          met? and not held? ->
            cast_for(state, guid, %{spell4_id: spell4_id, target_id: guid}, now())

          held? and not met? ->
            %{
              state
              | zone_creatures:
                  Creatures.remove_auras(
                    state.zone_creatures,
                    guid,
                    {:spell4, spell4_id},
                    :removed
                  )
            }

          true ->
            state
        end
      end)
    else
      _ -> state
    end
  end

  # A zero-health-damage hit may still drain a shield or absorb pool. Count
  # only damage the pool can take at impact, not the raw amount in the action.
  defp pvp_pool_spent(state, target, amount, left) do
    with %{} = info <- state.player_info[target],
         true <- PvpHooks.active?(state) or info[:duel_opponent] != nil do
      min(amount, left.(info))
    else
      _ -> 0
    end
  end

  defp absorbed_pvp_hit(state, victim, source, spent) when spent > 0 do
    attacker = Pets.owner(state, source) || source

    state
    |> PvpHooks.absorbed(victim, attacker, spent)
    |> sync_pvp_combat(victim, attacker)
  end

  defp absorbed_pvp_hit(state, _victim, _source, _spent), do: state

  # The next cast can arrive before the creature tick. Repeated hits have
  # already refreshed the timestamps, so don't resync if both are in combat.
  defp sync_pvp_combat({state, true}, victim, attacker) do
    if not impact_target?(state, victim) or not MapSet.member?(state.players_in_combat, victim) or
         not MapSet.member?(state.players_in_combat, attacker),
       do: update_players_in_combat(state),
       else: state
  end

  defp sync_pvp_combat({state, false}, _victim, _attacker), do: state

  defp creature_hit_player(state, attacker, guid) do
    case state.zone_creatures.creatures do
      %{^attacker => %{ai: %{state: :combat}}} ->
        %{
          state
          | zone_creatures:
              Creatures.update(
                state.zone_creatures,
                attacker,
                &BezgelorWorld.Zone.CreatureCombat.touch(&1, guid, now())
              )
        }

      _ ->
        state
    end
  end

  defp living_player?(state, guid) do
    is_map_key(state.player_info, guid) and
      match?(%Entity{health: health} when is_number(health) and health > 0, state.entities[guid])
  end

  # Dead (NexusForever Player.OnDeath): everyone sees it fall (ServerEntityDeathState),
  # and it is offered resurrection (Zone.DeathHooks: the countdown, Wake Here with
  # its cost and cooldown, Holo-Crypt, Exit Instance, the auto-release timer). It
  # stays in control of its corpse, which lies until it wakes (`ghost_unit?/0`).
  # Creatures drop it from their threat lists on their next tick.
  defp player_died(state, guid, attacker) do
    Logger.info(
      "Player #{guid} died in zone #{state.zone_id}#{if attacker == :falling, do: " (a fall)", else: ""}"
    )

    # A dead player is at its own level (the boost of LevelScaling ends with life; the corpse
    # keeps its health at 0, so nothing is killed by the change).
    state = apply_boost(state, guid, false)

    # The event stream records a fall (killer_type :falling) and the kill board shows it
    # (PvpHooks: death reason Falling); scripts get no killer, as for any death by no unit.
    killer = if attacker == :falling, do: nil, else: attacker
    # Only live Analyze Weakness marks dispatch on player death, before aura cleanup.
    state =
      fire_player_procs(state, guid, :death, killer,
        player_death_caster_alive?: &living_player?(state, &1)
      )

    BezgelorWorld.Zone.EventHooks.died(state, guid, attacker)
    state = duel_hook(state, &DuelHooks.died(&1, guid))
    state = PvpHooks.died(state, guid, attacker, &script_effect/2)
    state = ScriptHooks.player_died(state, guid, killer, &script_effect/2)
    state = ActivityHooks.died(state, guid)
    # Equipment durability loss (BezgelorWorld.Zone.ServiceHooks).
    state = ServiceHooks.died(state, guid)
    state = CommandHooks.cancel(state, guid, :died)
    # NexusForever Player.OnDeath: Dismount first.
    state = dismount_player(state, guid)
    # Its Dismount leaves any vehicle (IVehicleEntity.PassengerRemove), so a world vehicle's
    # seat comes free too; otherwise the corpse held it until the player left the zone.
    state =
      if get_in(state.player_info, [guid, :vehicle]), do: leave_vehicle(state, guid), else: state

    # A cast in progress dies with its caster (CastResult CasterCannotBeDead).
    state = cancel_casts_on_death(state, guid)
    # The sprint key is no longer held (Zone.Mobility), so no sprint resumes after the fight.
    state = update_player_info(state, guid, &Mobility.release_key/1)

    # Death ends its timed auras and dismisses every pet, including its limiter stack (designed:
    # lasting-until-removed auras, stance passives, stay, and so do mount licences and reward bonuses
    # such as a Flask of Experience, `Spell.Auras.ending_at_death/1`; NexusForever keeps no auras).
    state =
      state
      |> change_player_auras(
        guid,
        &PlayerAuras.remove(
          &1,
          guid,
          BezgelorWorld.Spell.Auras.ending_at_death(Map.get(&1, :auras) || %{}),
          :death
        )
      )
      |> Pets.dismiss_all(guid)
      # What reads Kinetic Energy (Augmented Blade's cutoff) checks again on the first resource step after the
      # revival: the dead cast nothing.
      |> change_player_resources(guid, &PlayerResources.empty_kinetic(&1, guid))

    send_packet_to_players(state, %ServerEntityDeathState{
      unit_id: guid,
      dead: true,
      rez_health: 0
    })

    with %{character: character, connection: connection} <- state.player_info[guid],
         %Entity{} = entity <- state.entities[guid] do
      # The dead player stays its corpse (`ghost_unit?/0`); with a ghost unit, one
      # whose create packet failed leaves it without one, and it can still wake up.
      ghost_guid =
        with true <- ghost_unit?(),
             {:ok, ghost_guid, create} <-
               ghost_create_packet(entity, character, WorldManager.generate_guid(:object)) do
          send_to_players(state, :server_entity_create, create, nil)
          set_control(state, guid, connection, ghost_guid)
          ghost_guid
        else
          _ -> nil
        end

      # The death record every "is it dead?" check reads; its position follows any
      # movement the client sends while dead (which leaves the body where it is; a taxi carries it on: `body_carried/4`).
      ghost = %{guid: ghost_guid, position: entity.position, rotation: entity.rotation}
      state = put_in(state.player_info[guid].ghost, ghost)

      # The dialog, its timers and the Death tutorial (Zone.DeathHooks).
      DeathHooks.died(state, guid, ghost_guid || 0)
    else
      _ -> state
    end
  end

  # A battleground's respawn wave: back with full health (Zone.PvpHooks).
  defp resurrect_player(state, guid, :pvp_wave),
    do: revive(state, guid, :pvp_wave, fn entity -> max(entity.max_health || 1, 1) end)

  # Zone.DeathHooks brings the player back where it lies with a fraction of its
  # health (NexusForever ResurrectionManager.Resurrect: Wake Here at half): the
  # alive death state stands the corpse up; a ghost unit goes and control returns.
  defp revive_fraction(state, guid, method, fraction),
    do:
      revive(state, guid, method, fn entity ->
        max(round((entity.max_health || 1) * fraction), 1)
      end)

  # How long the blasts of mines and mists spare a player who just woke up (designed).
  @wake_respite_ms 5_000

  # The death record (`ghost`) says the player is dead, not its health: a corpse something
  # healed (a level up while dead did, E6) is still woken rather than left dead while the
  # wake is logged.
  defp revive(state, guid, method, health_fun) do
    with %{ghost: %{guid: ghost_guid}, connection: connection} <- state.player_info[guid],
         %Entity{} <- state.entities[guid] do
      # Alive again in the world: the level boost (LevelScaling.boost_level/2) comes back first,
      # so the health the wake sets is a fraction of the boosted maximum.
      state = apply_boost(state, guid, true)
      %{} = info = state.player_info[guid]
      %Entity{} = entity = state.entities[guid]
      health = health_fun.(entity)
      state = put_in(state.entities[guid], %{entity | health: health})
      Logger.info("Player #{guid} woke up in zone #{state.zone_id} (#{method})")
      BezgelorWorld.Zone.EventHooks.resurrected(state, guid, method)

      send_packet_to_player(state, guid, %ServerPlayerHealthUpdate{unit_id: guid, health: health})

      send_packet_to_players(
        state,
        %ServerEntityHealthUpdate{unit_id: guid, health: health},
        guid
      )

      # WildStar: Reloaded (2015-09-29): at least half Focus, or full in PvP instances.
      pvp? =
        method == :pvp_wave or
          BezgelorWorld.Instances.Rules.kind(state.zone_id) in [:pvp, :warplot]

      {info, outbound} = PlayerResources.restore_focus(info, guid, if(pvp?, do: 1.0, else: 0.5))
      state = put_in(state.player_info[guid], info)
      deliver(state, guid, outbound)

      send_packet_to_players(state, %ServerEntityDeathState{
        unit_id: guid,
        dead: false,
        rez_health: health
      })

      # Control back to the body before the ghost goes: the client's movement
      # control handler (0x14057a630) reads the unit it controls, so it must
      # never be one already destroyed. The alive dialog state comes first.
      DeathHooks.send_alive(state, guid)

      if ghost_guid do
        set_control(state, guid, connection, guid)
        send_packet_to_players(state, %ServerEntityDestroy{guid: ghost_guid})
      end

      # What the worn items give and a change while dead did not (an imbuement finished by the party's kill).
      state =
        BezgelorWorld.EquipmentRefresh.sync_set_spells(
          put_in(state.player_info[guid].ghost, nil),
          guid
        )

      # Wake Here wakes the player where they fell, maybe in a mist or beside a mine: time to walk out (Zone.Hazards `blast/3`).
      state = update_player_info(state, guid, &Map.put(&1, :blast_respite_until, now() + @wake_respite_ms))

      # The auras of the event and of the place, and the scripts': a dead player who changed zone could cast none.
      send(self(), {:live_event_auras, guid})
      send(self(), {:player_woke, guid})

      # Out of combat, the movement mode's sprint comes back (Zone.Mobility): a player who died in a fight lost it when
      # the fight began, and the fight's end, while dead, gave none (GitHub #2169).
      if MapSet.member?(state.players_in_combat, guid),
        do: state,
        else: run_mobility(state, guid, {:combat, false})
    else
      _ -> state
    end
  end

  # The unit the player's movement controls (NexusForever Player.SetControl).
  defp set_control(state, guid, connection, unit_guid) do
    send_packet_to_player(state, guid, %ServerMovementControl{
      ticket: 1,
      immediate: true,
      unit_id: unit_guid
    })

    send(connection, {:control_unit, if(unit_guid == guid, do: nil, else: unit_guid)})
  end

  # Whether a dead player gets a ghost unit to control (NexusForever's GhostEntity:
  # EntityType Ghost, the owner's name, race, sex and gear, at the body, made the
  # controlled unit). Designed: no (`config :bezgelor_world, :death_ghost`,
  # docs/design/designed-values.md "Death: the corpse"). The client builds a ghost's
  # model as a player's (create 0x140456960, case 0x17) and never gives it the dead
  # pose (0x14045ec90 skips the types of mask 0x1042ce5d12, Ghost among them), so it
  # stood on the corpse with the camera on it: the "zombie" of the owner's report
  # (2026-10-21). The body alone keeps the dead pose from ServerEntityDeathState
  # until the alive one (docs/research/2026-10-21-dead-pose.md).
  defp ghost_unit?, do: Application.get_env(:bezgelor_world, :death_ghost, false) == true

  defp ghost_create_packet(entity, character, ghost_guid) do
    packet =
      character
      |> ServerEntityCreate.from_character(%{
        position: entity.position,
        rotation: entity.rotation
      })
      |> ServerEntityCreate.ghost(ghost_guid, entity.position, entity.rotation)

    {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
    {:ok, ghost_guid, PacketWriter.to_binary(writer)}
  rescue
    error ->
      Logger.warning("Could not build ghost for #{entity.guid}: #{Exception.message(error)}")
      :error
  end

  # A player's spell unit by guid, or nil.
  defp player_spell_unit(state, guid) do
    with %{} = info <- Map.get(state.player_info, guid),
         %Entity{} = entity <- Map.get(state.entities, guid),
         do: spell_unit(state, entity, info)
  end

  # The player as its casts and persistence checks see it: in combat (Spell.Prerequisite
  # type 28) and the public events it is in (types 117, 118 and 120, #312).
  defp spell_unit(state, entity, info, at \\ now()) do
    # A bot can already be alive while its limiter proxy is still casting.
    bot_families = Pets.live_bot_families(state, entity.guid)

    entity
    |> combat_unit(info, at)
    |> with_instance_difficulty(state)
    |> Map.update!(:aura_stacks, &Map.put(&1, Pets.bot_limiter(), length(bot_families)))
    |> Map.put(:live_bot_families, bot_families)
    |> Map.put(:in_combat?, MapSet.member?(state.players_in_combat, entity.guid))
    # Holding the combat sprint, which most abilities may not be cast in (Spell4Conditions 0x400).
    |> Map.put(:combat_sprinting?, Mobility.combat_sprinting?(info))
    |> Map.put(:world_id, state.zone_id)
    # When the Esper's newest Illusion stack came (`Spell.Illusion`).
    |> Map.put(
      :illusion_at,
      info |> Map.get(:auras, %{}) |> Map.values() |> BezgelorWorld.Spell.Illusion.stacked_at()
    )
    # In an active duel (prerequisite 204).
    |> Map.put(:dueling?, BezgelorWorld.Zone.Duels.opponent(state.duels, entity.guid) != nil)
    # A housing zone's residence (prerequisites 182, 186, 260).
    |> Map.put(:zone_residence, BezgelorWorld.Zone.HousingHooks.residence(state))
    # The clue units of its started scavenger hunts (prerequisite 171).
    |> Map.put(:hunt_units, BezgelorWorld.Zone.PathHooks.hunt_units(state, entity.guid))
    |> Map.merge(BezgelorWorld.Zone.PublicEvents.unit_view(state, entity.guid))
    # Its challenges (prerequisites 69, 74).
    |> Map.merge(BezgelorWorld.Zone.PlayerChallenges.unit_view(state, entity.guid))
    # Its path level and current episode's missions (prerequisites 54, 67, 91, 155).
    |> Map.merge(BezgelorWorld.Zone.PlayerPaths.unit_view(info))
    # Is a creature of a Creature2 id within a range of a point (prerequisite 31)?
    |> Map.put(:creature_near?, creature_near_fun(state))
    # Does it sit in a vehicle or ride a mount (prerequisites 83, 84)?
    |> Map.put(:riding, %{vehicle: info[:vehicle] != nil, mount: info[:mount] != nil})
    # The vehicle it sits unseen in (a remote-controlled probe, a tank) and the spells the client is to play on that
    # vehicle (Spell.Caster.as_shown/3).
    |> Map.put(:shown_as, Mounts.shown_as(info))
  end

  defp run_translocate({state, actions}, guid),
    do: Enum.reduce(actions, state, &apply_state_action(&2, guid, &1))

  defp summon_creatures(state, owner, summon) do
    now = now()

    opts =
      case {Map.get(state.player_info, owner), Map.get(state.entities, owner)} do
        {%{character: character}, %Entity{} = entity} ->
          [faction: Map.get(character, :faction_id), level: entity.level, passive: true]

        _ ->
          case Creatures.get(state.zone_creatures, owner, now) do
            %{entity: entity, ai: ai} = creature ->
              {faction, _} = ServerEntityCreate.creature_factions(creature)
              target = if ai.state == :combat, do: Creatures.tank(state.zone_creatures, owner, state.player_info)
              [faction: faction, level: entity.level, target: target]

            _ ->
              []
          end
      end

    {state, guids} = Summons.summon(state, owner, summon, [now: now] ++ opts)

    # (one taken by touch: a vent's Aquaplasm Sample)
    state =
      Enum.reduce(guids, state, fn guid, state ->
        at = Creatures.get(state.zone_creatures, guid, now).entity.position
        PassThrough.index_spawned(state, guid, summon.creature_id, at)
      end)

    Enum.each(guids, &introduce_creature(state, &1))
    state
  end

  # (an instance's `skip_summons`: `Spell.Summons.skipped?/3`)
  defp skipped_summon?(state, creature_id) do
    case state |> Map.get(:zone_data, %{}) |> Kernel.||(%{}) |> Map.get(:instance) do
      %{difficulty: d} when is_integer(d) ->
        BezgelorWorld.Spell.Summons.skipped?(state.zone_id, d, creature_id)

      _ ->
        false
    end
  end

  # The difficulty of the instance the player is in (0 normal, 1 veteran), for Prerequisite type 143 when
  # neither unit of a check has an encounter's difficulty: a spell a script puts on a player in an instance
  # (Infestation's Bio Contamination, 42376, whose damage rows are gated by 143 = 0 and 143 = 1).
  defp with_instance_difficulty(unit, state) do
    case state |> Map.get(:zone_data, %{}) |> Kernel.||(%{}) |> Map.get(:instance) do
      %{difficulty: d} when is_integer(d) -> Map.put(unit, :instance_difficulty, d)
      _ -> unit
    end
  end

  # The units the client lists include the dead (it keeps a corpse until it respawns).
  # `creature_near_fun/1` for a process other than the zone: it captures only the zone's key.
  defp remote_creature_near(state) do
    zone = {state.zone_id, state.instance_id}
    fn creature_id, position, range -> creature_near?(zone, creature_id, position, range) end
  end

  defp creature_near_fun(state) do
    creatures = state.zone_creatures
    now = now()

    fn creature_id, position, range ->
      creatures
      |> Creatures.in_range(position, range * 1.0, true, now)
      |> Enum.any?(&(creature_id_of(&1) == creature_id))
    end
  end

  # The player a creature stands for between players (`Spell.Unit` `owner_guid`): a pet's owner, or
  # whose Tether an anchor holds. nil for any other.
  defp side_owner(state, guid), do: Pets.owner(state, guid) || TetherAnchors.owner(state, guid)

  # Resolving a rolled hit needs live defenses, not quest, achievement or spell prerequisites.
  defp damage_impact_unit(state, guid, at) do
    case state.player_info[guid] do
      nil ->
        case state.zone_creatures.creatures[guid] do
          nil ->
            nil

          # (a pet, or a player's Tether anchor, with its owner's match, by which a hit between two
          # sides of it is scaled)
          creature ->
            creature
            |> Unit.damage_impact_fields()
            |> Map.put(:owner_guid, side_owner(state, guid))
            |> Pets.with_owner_side(state.player_info)
        end

      info ->
        with %Entity{} = entity <- state.entities[guid] do
          {_own, _active_own, active_auras, properties, shield, _max_shield} =
            player_combat_properties(entity, info, at)

          pools = PlayerResources.absorb_pools(info, at)

          %{
            type: :player,
            guid: guid,
            health: entity.health || 0,
            max_health: entity.max_health || entity.health || 0,
            properties: Map.merge(properties, Map.get(entity, :properties) || %{}),
            shield: shield,
            shield_overloaded?: shield_overloaded?(active_auras),
            absorb: List.first(pools, 0),
            absorb_pools: pools,
            cc_states: Auras.cc_states(Map.get(info, :auras, %{}), at),
            personal_mods: Auras.personal_mods(Map.get(info, :auras, %{})),
            personal_damage_modifiers:
              Auras.personal_damage_modifiers(Map.get(info, :auras, %{})),
            forced_deflects:
              BezgelorWorld.Spell.ForcedAction.deflects(Map.get(info, :auras, %{}), at)
          }
          |> Map.merge(PvpHooks.unit_fields_of(info))
          |> Mounts.as_fighter(info[:mount])
        end
    end
  end

  defp player_combat_properties(entity, info, at) do
    own = info |> Map.get(:auras, %{}) |> Map.values()
    held = MapSet.new(own, & &1.spell4_id)
    # The riding modifiers count once (as auras once their casts landed).
    riding =
      Enum.reject(
        Mounts.speed_auras(info[:mount], Map.get(info, :learned_spells, [])),
        &MapSet.member?(held, &1.spell4_id)
      )

    # A scaled player's modifiers scale with its effective level (BezgelorWorld.LevelScaling).
    level = if info[:effective_level], do: LevelScaling.level(info), else: entity.level || 1
    # Presence, stack admission and property modifiers use the deadline, even
    # before periodic cleanup removes the aura from storage.
    active_own = Enum.reject(own, &Auras.expired?(&1, at))
    active_auras = active_own ++ Enum.reject(riding, &Auras.expired?(&1, at))

    properties =
      BezgelorWorld.Spell.PropertyModifiers.apply(
        info.properties,
        active_auras,
        level,
        &BezgelorData.Store.unit_property_default/1
      )

    # The resource cap follows the player's scaled level and real auras.
    {shield, max_shield} =
      if level == LevelScaling.level(info) and
           not Enum.any?(riding, &match?(%{modifier: %{property: 41}}, &1)) do
        PlayerResources.shield_values(info, properties)
      else
        PlayerResources.shield_values(info)
      end

    {own, active_own, active_auras, properties, shield, max_shield}
  end

  # The player as spells take it and as it casts: in a vehicle that fights as a unit of its own, with that vehicle's
  # health and stats (`Mounts.as_fighter/2`). What the client is shown of the player, and its quests, read `player_unit/3`.
  defp combat_unit(entity, info, at \\ now()),
    do: entity |> player_unit(info, at) |> Mounts.as_fighter(info[:mount])

  defp player_unit(entity, info, at \\ now()) do
    {own, active_own, active_auras, properties, shield, max_shield} =
      player_combat_properties(entity, info, at)

    own_auras = Map.get(info, :auras, %{})
    caster_stacks = Auras.caster_stacks(active_own)
    stealthed? = PlayerAuras.stealthed?(info)

    forced_actions =
      if stealthed?, do: BezgelorWorld.Spell.ForcedAction.auras(own_auras), else: %{}

    # The quest log (QuestState and objective prerequisites) and the zone the client last reported
    # (InSubZone, 26): the zone's own data, which the character record doesn't carry.
    extra =
      %{
        quests: Map.get(info, :quests) || QuestLog.new(),
        recent_events: info[:recent_events],
        world_zone_id: info[:world_zone_id] || Map.get(info.character, :world_zone_id),
        # A hoverboard rider's movement (prerequisite 87, Zone.BoardTrail); nil for anyone else.
        moving?: info[:board_moving?],
        # The jump the client reported (prerequisite 86, Zone.Jump); nil for a player who has not jumped here.
        jump: info[:jump],
        # The level the damage, rating and CC formulas use; nil when not scaled.
        combat_level: LevelScaling.effective_level(info),
        ability_tiers: ability_tiers(info)
      }

    absorb_pools = PlayerResources.absorb_pools(info, at)

    entity
    |> Unit.from_player(info.character, properties, info.spells, info.vitals, extra)
    |> then(fn unit ->
      case PlayerAuras.faction(info) do
        nil -> unit
        faction -> Map.put(unit, :faction, faction)
      end
    end)
    |> Map.update(:reputation, %{}, &PlayerAuras.with_overrides(&1, info))
    |> Map.put(:cooldown_modifier_auras, CooldownModifier.auras(own))
    # The cast under way, for prerequisite type 191 (0: none).
    |> Map.put(:casting_spell4_id, Caster.casting_spell4_id(info[:caster]))
    |> Map.put(:auras, Enum.map(active_auras, & &1.spell4_id))
    # The summoning Spell4 of each of the player's pets (a summon's pet switch, Spell.Caster).
    |> Map.put(
      :pet_spells,
      info |> Map.get(:pets, %{}) |> Map.values() |> Enum.map(& &1.spell4_id)
    )
    |> Map.put(:aura_stacks, Auras.stack_totals(caster_stacks))
    |> Map.put(:aura_casters, BezgelorWorld.Spell.Auras.casters(Map.get(info, :auras, %{})))
    |> Map.put(:personal_mods, Auras.personal_mods(own_auras))
    |> Map.put(:cooldown_mods, Auras.cooldown_mods(own_auras))
    # Its ModifySpell auras: other spells' cast time, cooldown and costs (Spell.SpellModification).
    |> Map.put(:spell_mods, BezgelorWorld.Spell.SpellModification.auras(active_own))
    |> Map.put(:aura_caster_stacks, caster_stacks)
    |> Map.put(:cc_states, Auras.cc_states(Map.get(info, :auras, %{}), at))
    |> Map.put(:cc_ending, Auras.cc_ending(Map.get(info, :auras, %{}), at))
    |> Map.put(:threat_control, ThreatControl.damage_auras(Map.get(info, :auras, %{})))
    # The Blinds that lower its Hit Chance (Spell.DamageCalculator).
    |> Map.put(:blinds, Blind.auras(own_auras))
    # The spells its ride's summoning spell casts on it (Mounts.ride_spells/1, Spell.AuraEffects).
    |> Map.put(:ride_spells, Mounts.ride_spells(info[:mount]))
    # The spell that summoned its ride: it is under it until the ride ends (UnderSpell, Spell.Prerequisite).
    |> Map.put(:ride_summon, get_in(info, [:mount, :spell4_id]))
    |> Map.put(:personal_damage_modifiers, Auras.personal_damage_modifiers(own_auras))
    |> Map.put(:forced_actions, forced_actions)
    # The Preparation buff's additional crit and deflect rolls (Spell.DamageCalculator).
    |> Map.put(:extra_rolls, BezgelorWorld.Spell.ForcedAction.extra_rolls(own_auras, at))
    # The attacks it is certain to deflect (Sentinel's Guard, Spell.Caster).
    |> Map.put(:forced_deflects, BezgelorWorld.Spell.ForcedAction.deflects(own_auras, at))
    # "Your next Rive is a guaranteed critical hit" (`Spell.Caster` `execute/5`).
    |> Map.put(:next_crits, BezgelorWorld.Spell.ForcedAction.next_crits(own_auras, at))
    # The spell groups that crit while Surgical's Empower or Fusion Probe's marker lasts.
    |> Map.put(:group_crits, BezgelorWorld.Spell.ForcedAction.group_crits(own_auras, at))
    |> Map.put(
      :runic_stationary?,
      BezgelorWorld.Spell.RunicHealing.stationary?(info[:runic_moved_at], at)
    )
    |> Map.put(
      :threat_transfers,
      BezgelorWorld.Spell.Auras.threat_transfers(Map.get(info, :auras, %{}))
    )
    |> Map.put(
      :effect_immunities,
      BezgelorWorld.Spell.Auras.effect_immunities(Map.get(info, :auras, %{}))
    )
    |> Map.put(
      :spell_immunities,
      BezgelorWorld.Spell.Auras.spell_immunities(Map.get(info, :auras, %{}))
    )
    # The spells that leave it alone for a while after they controlled it (a snowball).
    |> Map.put(
      :cc_rests,
      BezgelorWorld.Spell.DiminishingReturns.resting(Map.get(info, :cc_dr, %{}), at)
    )
    # The share of its time the next Taunt and Detaunt on it keep (what their ServerSpellGo states).
    |> Map.put(:cc_next, BezgelorWorld.Spell.DiminishingReturns.next(Map.get(info, :cc_dr, %{}), at))
    |> Map.put(:absorb, List.first(absorb_pools, 0))
    |> Map.put(:absorb_pools, absorb_pools)
    |> Map.put(:duel_opponent, info[:duel_opponent])
    # The creatures its client is not shown (BezgelorWorld.Sight.in_view?/3).
    |> Map.put(:unseen, out_of_sight(info))
    # The planes it is seen in and sees (BezgelorWorld.Planes).
    |> Map.put(:planes, PlayerAuras.planes(info))
    |> Map.merge(PvpHooks.unit_fields_of(info))
    |> Map.put(:interrupt_armor, PlayerAuras.interrupt_armor(info))
    |> Map.merge(%{shield: shield, max_shield: max_shield})
    |> Map.put(:shield_overloaded?, shield_overloaded?(active_auras))
    |> Map.put(:stealthed?, stealthed?)
    # What it holds only while stealthed, for the cast that breaks it (`Caster` `opener/4`).
    |> Map.put(:stealth_spells, if(stealthed?, do: Procs.stealth_spells(own_auras, at), else: []))
  end

  defp shield_overloaded?(auras), do: Enum.any?(auras, &match?(%{type: 0x40}, &1))

  defp ability_tiers(info), do: SpecHooks.tiers(info)

  # A VitalModifier on a player: store the new value and tell everyone (the
  # client shows a Warrior's Kinetic Energy from Stat Resource1). Creatures have
  # no class resources.
  @kinetic_energy 6
  defp modify_vital(state, guid, vital, delta) do
    case Map.get(state.player_info, guid) do
      %{vitals: _} = info ->
        class = Map.get(info.character, :class)
        before = Vital.value(info, @kinetic_energy)
        focus_before = Vital.value(info, Vital.focus())
        {info, outbound} = PlayerResources.modify_vital(info, guid, vital, delta, class)
        deliver(state, guid, outbound)
        state = put_in(state.player_info[guid], info)

        state =
          if Vital.value(info, @kinetic_energy) != before,
            do: check_builder_watchers(state, guid, info),
            else: state

        focus_procs(state, guid, focus_before, Vital.value(info, Vital.focus()))

      nil ->
        state
    end
  end

  # Focus changed (a paid cost, a spell, regeneration): the holder's procs on it, trigger 150 on any change and
  # 152 when it went down (`Spell.Procs`: Fury, Desperation). Only for a player whose auras listen, so the
  # regeneration tick costs one scan of the auras.
  #
  # The regeneration tick (`recheck: true`) also fires 150 when Focus did not change: a player at full Focus
  # who has just chosen Fury, logged in or been revived holds neither of its buffs until Focus moves, and
  # Focus does not move for a class that spends none (designed). A buff already on is not cast again
  # (`Spell.Procs` casts on 150 only what changes something).
  defp focus_procs(state, guid, before, after_, opts \\ [])

  defp focus_procs(state, guid, same, same, opts) do
    with true <- Keyword.get(opts, :recheck, false),
         %{auras: auras} when map_size(auras) > 0 <- state.player_info[guid],
         true <- Procs.watches?(auras, :focus_changed) do
      fire_player_procs(state, guid, :focus_changed, nil)
    else
      _ -> state
    end
  end

  defp focus_procs(state, guid, before, after_, _opts) do
    case state.player_info[guid] do
      %{auras: auras} when map_size(auras) > 0 ->
        state =
          if Procs.watches?(auras, :focus_changed),
            do: fire_player_procs(state, guid, :focus_changed, nil),
            else: state

        if after_ < before and Procs.watches?(state.player_info[guid].auras, :focus_spent),
          do: fire_player_procs(state, guid, :focus_spent, nil),
          else: state

      _ ->
        state
    end
  end

  # The Warrior's Kinetic Energy, the Engineer's Volatility and the Medic's Actuators (In Flux) also change
  # outside a spell (drain, regeneration): their range buffs follow them here.
  defp check_builder_watchers(state, guid, %{character: %{class: class}, auras: auras} = info)
       when class in [1, 2, 4] and map_size(auras) > 0 do
    if Procs.watches_vital_changes?(auras) do
      # Augmented Blade (210339) only checks Kinetic Energy and active Overdrive; the range buffs
      # check the resource and their own buff.
      # The max properties too: a percent condition (prerequisite 71, Radiate at full Kinetic
      # Energy) divides by the resource's max property. The action set and its ranks for the class
      # tier rows (Bio Shell and Ricochet, "now instant" at tier 5).
      properties =
        case state.entities[guid] do
          %Entity{} = entity -> entity |> player_combat_properties(info, now()) |> elem(3)
          _ -> %{}
        end

      met? = fn prerequisite, holder, _other ->
        at = now()
        active = for {_id, aura} <- auras, not Auras.expired?(aura, at), do: aura.spell4_id

        unit = %{
          guid: guid,
          class: class,
          vitals: info.vitals,
          auras: active,
          properties: properties,
          action_set: Map.get(info[:spells] || %{}, :action_set, []),
          ability_tiers: ability_tiers(info)
        }

        holder == guid and BezgelorWorld.Spell.Prerequisite.met?(prerequisite, unit)
      end

      fire_player_procs(state, guid, :vital_changed, nil, met?: met?)
    else
      state
    end
  end

  defp check_builder_watchers(state, _guid, _info), do: state

  # -- class resources, heals, absorbs, forced movement (other classes) -------

  # Run a Zone.PlayerResources change on a player's info and send its output.
  defp change_player_resources(state, guid, fun) do
    case Map.get(state.player_info, guid) do
      nil ->
        state

      info ->
        {info, outbound} = fun.(info)
        deliver(state, guid, outbound)
        put_in(state.player_info[guid], info)
    end
  end

  # Shields refill (Zone.PlayerResources.regen_shield/4), every tick.
  defp regenerate_shields(state, now) do
    Enum.reduce(state.player_info, state, fn
      {guid, %{ghost: nil} = info}, state ->
        case PlayerResources.regen_shield(info, guid, now, @creature_tick_ms) do
          {^info, []} ->
            state

          {info, outbound} ->
            deliver(state, guid, outbound)
            state |> put_in([Access.key(:player_info), guid], info) |> shield_procs(guid)
        end

      _, state ->
        state
    end)
  end

  # The player's shield changed (a hit on it, a shield heal, its regeneration): the AMPs that hold a
  # buff while the shield is up check it again (proc trigger 154, `Spell.Procs` `@shield_amps`).
  defp shield_procs(state, guid) do
    case state.player_info[guid] do
      %{auras: auras} when map_size(auras) > 0 ->
        if Procs.watches_shield_changes?(auras),
          do: fire_player_procs(state, guid, :shield_changed, nil),
          else: state

      _ ->
        state
    end
  end

  # A hit took the player's last shield: its procs on the shield breaking (proc trigger 115, `Spell.Procs`
  # `@shield_depleted_amps`); the other unit is the attacker.
  defp shield_depleted_procs(state, target, attacker, before) when before > 0 do
    if player_shield(state, target) == 0,
      do: fire_player_procs(state, target, :shield_depleted, attacker),
      else: state
  end

  defp shield_depleted_procs(state, _target, _attacker, _before), do: state

  defp player_shield(state, guid) do
    case state.player_info[guid] do
      %{} = info -> PlayerResources.shield(info)
      _ -> 0
    end
  end

  # A player's cast put a lasting effect on a player (itself included): the caster's procs on trigger
  # 23, which name the effect's spell (Flame Armor and Frost Armor on the Spellslinger's absorbs,
  # `Spell.Procs` `@buff_amps`). Only once the aura is really on the target.
  defp buff_procs(state, caster, target, aura) do
    with %{auras: auras} when map_size(auras) > 0 <- state.player_info[caster],
         true <- Procs.watches?(auras, :buffed),
         %{auras: held} <- state.player_info[target],
         true <- Map.has_key?(held, aura.effect_unique_id) do
      fire_player_procs(state, caster, :buffed, target,
        source: %{spell4_id: aura.spell4_id, root_spell4_id: Map.get(aura, :root_spell4_id, 0)}
      )
    else
      _ -> state
    end
  end

  # The player gained an aura (any caster, itself too): its procs on that (`Spell.Procs` trigger 29, the aura's
  # spell as the source; Void Stone on the Void Slip and Gather Focus buffs), or on receiving a spell
  # (`:spell_received`, trigger 76; Affinity's cast on the carrier it puts there).
  defp aura_gained_procs(state, caster, target, aura, trigger) do
    with %{auras: held} when map_size(held) > 0 <- state.player_info[target],
         true <- Map.has_key?(held, aura.effect_unique_id),
         true <- Procs.watches?(held, trigger) do
      fire_player_procs(state, target, trigger, caster,
        source: %{spell4_id: aura.spell4_id, root_spell4_id: Map.get(aura, :root_spell4_id, 0)}
      )
    else
      _ -> state
    end
  end

  # Spells' auras on the player ended, however they did (switched off, a failed persistence condition, their
  # time): its procs on that (`Spell.Procs` trigger 69, the ended spell as the source; Readiness on Spell
  # Surge's buff). A dead player casts nothing (`update_caster_actions/4`).
  defp aura_ended_procs(state, _guid, []), do: state

  defp aura_ended_procs(state, guid, events) do
    with %{auras: held} when map_size(held) > 0 <- state.player_info[guid],
         true <- Procs.watches?(held, :aura_ended) do
      events
      |> PlayerAuras.ended_spells(held)
      |> Enum.reduce(state, fn spell4_id, state ->
        fire_player_procs(state, guid, :aura_ended, nil,
          source: %{spell4_id: spell4_id, root_spell4_id: 0}
        )
      end)
    else
      _ -> state
    end
  end

  # Crowd control from another unit on the player (`Spell.Procs` triggers 41 and 46 for the states that
  # interrupt, 159 for a Root, 197 for a Snare; the other unit is the CC's caster). A state the player
  # put on itself (a vehicle's Disable) is not crowd control done to it.
  @cc_snare 21

  # The unit whose interrupting crowd control just landed (`player_aura_changes/4` events) and the
  # Spell4 it came from, or nils.
  defp cc_source(events) do
    Enum.find_value(events, {nil, nil}, fn
      {:added, %{cc_state: cc, caster_guid: caster} = aura} when is_integer(cc) ->
        if BezgelorWorld.Spell.InterruptArmor.interrupt?(cc),
          do: {caster, Map.get(aura, :spell4_id)}

      _ ->
        nil
    end)
  end

  defp cc_procs(state, guid, {:added, %{cc_state: cc, caster_guid: caster} = aura})
       when is_integer(cc) and caster != guid do
    state
    |> cc_proc(BezgelorWorld.Spell.InterruptArmor.interrupt?(cc), guid, :crowd_controlled, caster)
    |> cc_proc(cc == @cc_root, guid, :rooted, caster)
    |> cc_proc(cc == @cc_snare, guid, :snared, caster)
    |> then(
      &if(cc == @cc_stun,
        do: foe_proc(&1, caster, guid, :stunned_foe, aura_source(aura)),
        else: &1
      )
    )
  end

  defp cc_procs(state, guid, {:removed, %{cc_state: cc, caster_guid: caster}, _reason})
       when is_integer(cc) and caster != guid,
       do:
         cc_proc(
           state,
           BezgelorWorld.Spell.InterruptArmor.interrupt?(cc),
           guid,
           :crowd_control_ended,
           caster
         )

  defp cc_procs(state, _guid, _event), do: state

  defp cc_proc(state, true, guid, trigger, caster) do
    case state.player_info[guid] do
      %{auras: auras} when map_size(auras) > 0 ->
        if Procs.watches?(auras, trigger),
          do: fire_player_procs(state, guid, trigger, caster),
          else: state

      _ ->
        state
    end
  end

  defp cc_proc(state, false, _guid, _trigger, _caster), do: state

  # The player's health changed (a hit, a heal, its regeneration) and it is still alive: the AMPs that
  # act on a health threshold check it again (proc trigger 40, `Spell.Procs` `@health_amps`).
  defp health_procs(state, guid) do
    case state.player_info[guid] do
      %{auras: auras} when map_size(auras) > 0 ->
        if Procs.watches_health_changes?(auras),
          do: fire_player_procs(state, guid, :health_changed, nil),
          else: state

      _ ->
        state
    end
  end

  # Send zone output to all players, the holder, or all other players.
  defp deliver(state, guid, outbound) do
    Enum.each(outbound, fn
      {:to_all, opcode, data} ->
        send_near_player(state, guid, opcode, data, nil)

      {:to_others, opcode, data} ->
        send_near_player(state, guid, opcode, data, guid)

      {:to_player, opcode, data} ->
        with %{connection: c} <- state.player_info[guid],
             do: Connection.send_packet(c, opcode, data)
    end)
  end

  defp update_player_info(state, guid, fun) do
    case Map.get(state.player_info, guid) do
      nil -> state
      info -> put_in(state.player_info[guid], fun.(info))
    end
  end

  # Start the Endurance step (`{:endurance_tick, due}`) when a player's sprint meter has something
  # to regain and the timer is not running. Looked at every creature tick, so a refill starts up
  # to @creature_tick_ms after it may.
  defp arm_endurance_tick(%{endurance_tick: true} = state), do: state

  defp arm_endurance_tick(state) do
    if Enum.any?(state.player_info, fn {_guid, info} -> endurance_regenerating?(info) end) do
      due = now() + @endurance_tick_ms
      Process.send_after(self(), {:endurance_tick, due}, due, abs: true)
      Map.put(state, :endurance_tick, true)
    else
      state
    end
  end

  defp endurance_regenerating?(info),
    do: info.ghost == nil and PlayerResources.endurance_regenerating?(info)

  # One Endurance step for every player whose meter is refilling, sent to that player only.
  # `{state, whether any of them has more to regain}`.
  defp regenerate_endurance(state) do
    Enum.reduce(state.player_info, {state, false}, fn {guid, info}, {state, more?} ->
      if endurance_regenerating?(info) do
        {info, outbound} = PlayerResources.regen_endurance(info, guid, @endurance_tick_ms)
        deliver(state, guid, outbound)
        {put_in(state.player_info[guid], info), more? or endurance_regenerating?(info)}
      else
        {state, more?}
      end
    end)
  end

  # Arm a Warrior's next Kinetic Energy step (`{:kinetic_step, guid, due}`), when it has some and none is armed.
  # Looked at with the other resources every 500 ms, well within the 1.5 s before a first step, and after
  # every step. One timer for each Warrior with Kinetic Energy, none for anyone else.
  defp arm_kinetic_step(state, guid, now) do
    with %{ghost: nil} = info when not is_map_key(info, :kinetic_step) <- state.player_info[guid],
         {info, due} when is_integer(due) <- PlayerResources.kinetic_due(info, now) do
      Process.send_after(self(), {:kinetic_step, guid, due}, due, abs: true)
      put_in(state.player_info[guid], Map.put(info, :kinetic_step, due))
    else
      _ -> state
    end
  end

  defp kinetic_step(state, guid, info, now) do
    {info, outbound} = PlayerResources.drain_kinetic(info, guid, now)
    deliver(state, guid, outbound)
    state = put_in(state.player_info[guid], info)
    # The drain can cross a cutoff (Augmented Blade's 250).
    state = if outbound == [], do: state, else: check_builder_watchers(state, guid, info)
    arm_kinetic_step(state, guid, now)
  end

  # Focus, Suit Power, Spell Power and Dash refill, Volatility and Psi Points drain out of
  # combat (every @resource_ticks ticks, 500 ms). Endurance (`regenerate_endurance/1`) and Kinetic
  # Energy (`kinetic_step/4`) have their own steps.
  defp regenerate_resources(state) do
    now = now()

    Enum.reduce(state.player_info, state, fn {guid, info}, state ->
      if info.ghost do
        state
      else
        in_combat? = MapSet.member?(state.players_in_combat, guid)
        focus_before = Vital.value(info, Vital.focus())

        {info, outbound} =
          PlayerResources.regen(
            info,
            guid,
            in_combat?,
            @creature_tick_ms * @resource_ticks,
            now,
            [BezgelorWorld.Spell.Vital.endurance()]
          )

        deliver(state, guid, outbound)
        state = put_in(state.player_info[guid], info)
        # Recheck even without a delta: Overdrive may just have ended at zero energy.
        state
        |> arm_kinetic_step(guid, now)
        |> check_builder_watchers(guid, info)
        |> focus_procs(guid, focus_before, Vital.value(info, Vital.focus()), recheck: true)
      end
    end)
  end

  # A spell's heal on a player: in a vehicle that fights as a unit of its own it is the vehicle's, as the hits are.
  defp heal_pilot(state, guid, amount, healer) do
    case Mounts.heal(get_in(state.player_info, [guid, :mount]), amount) do
      {:ok, mount} ->
        send_mount_outbound(state, guid, [
          {:all, %ServerEntityHealthUpdate{unit_id: mount.guid, health: mount.health}}
        ])

        put_in(state.player_info[guid].mount, mount)

      :other ->
        heal_player(state, guid, amount, healer)
    end
  end

  # A heal on a player: its health goes up and everyone is told (as damage_player).
  defp heal_player(state, guid, amount, healer) do
    case Map.get(state.entities, guid) do
      %Entity{health: health, max_health: max} = entity
      when is_integer(health) and health > 0 and is_integer(max) ->
        BezgelorWorld.Zone.EventHooks.player_healed(
          state,
          guid,
          min(health + amount, max) - health
        )

        state = PvpHooks.healed(state, healer, guid, min(health + amount, max) - health)
        health = min(health + amount, max)
        state = put_in(state.entities[guid], %{entity | health: health})

        send_packet_to_player(state, guid, %ServerPlayerHealthUpdate{
          unit_id: guid,
          health: health
        })

        send_packet_to_players(
          state,
          %ServerEntityHealthUpdate{unit_id: guid, health: health},
          guid
        )

        if health != entity.health, do: health_procs(state, guid), else: state

      _ ->
        state
    end
  end

  # A ForcedMove (Gate's blink): the unit's new position, and a SetPosition
  # entity command to everyone (the caster's own client included: its
  # movement is its own, so the command isn't server controlled).
  defp forced_move(state, guid, position) do
    case Map.get(state.entities, guid) do
      %Entity{type: :player} = entity ->
        data =
          BezgelorProtocol.CreatureMovement.encode_unit_command(guid, [
            %{type: :set_position, position: position, blend: true}
          ])

        send_near_player(state, guid, :server_entity_command, data, nil)

        # The connection's copy of the position, which its movement check measures from.
        with %{connection: connection} when is_pid(connection) <- state.player_info[guid],
             do: send(connection, {:server_moved, position})

        state = BezgelorWorld.Zone.FallDamage.exempt(state, guid)
        # (aboard a moving platform the ride goes on from there)
        state = BezgelorWorld.Zone.Platforms.rider_moved(state, guid, position, now())

        %{
          state
          | entities: Map.put(state.entities, guid, %{entity | position: position}),
            spatial_grid: SpatialGrid.update(state.spatial_grid, guid, position)
        }

      # A knockback or pull on a creature (Spell.SupportEffects ForcedMove).
      _ ->
        %{
          state
          | zone_creatures: Creatures.forced_move(state.zone_creatures, guid, position, now())
        }
    end
  end

  # A trap's cast puts the player it catches onto it (`Zone.Hazards`, `pulls`). Not one who rides a
  # taxi or sits in a world vehicle: the ride moves them.
  defp pull_onto(state, guid, position) do
    case state.player_info[guid] do
      %{ghost: nil, taxi: nil, vehicle: nil} -> carry(state, guid, position, [])
      _ -> state
    end
  end

  # A script carries a player to a position of the zone (`{:push, who, position}`). Unlike a
  # ForcedMove, which the player's own client performs itself, nothing on the client makes this
  # move, and the client drops an entity command for a unit it controls
  # (docs/research/2026-10-13-leap-landing.md). So the connection takes the unit's control, places
  # it and gives the control back (`BezgelorProtocol.Teleport.carried/3`); the other players get
  # the position as a command for a unit they do not control. A dead player's body is put there
  # too (it is nobody's to control), and its ghost with it.
  defp carry(state, guid, position, opts) do
    # (`off_platform: true`: a player carried off a platform that gives a leave spell does not get it, the Hycrest
    # group that skips the drop ship's flight)
    state =
      if Keyword.get(opts, :off_platform) && Map.has_key?(state.player_info, guid),
        do: put_in(state.player_info[guid][:no_leave_spell], true),
        else: state

    case {Map.get(state.entities, guid), state.player_info[guid]} do
      {%Entity{type: :player} = entity, %{} = info} ->
        # (`yaw:` the way the player faces on arrival; without it, as before)
        facing =
          if is_number(Keyword.get(opts, :yaw)),
            do: {Keyword.get(opts, :yaw) / 1, 0.0, 0.0},
            else: nil

        # (a living player may fly there: `flight: %{ms: ms, height: metres}`, a launcher's throw)
        commands =
          case {info[:ghost], Keyword.get(opts, :flight)} do
            {nil, %{ms: _, height: _} = flight} when entity.position != position ->
              BezgelorProtocol.Teleport.flight_commands(
                entity.position,
                position,
                flight
                |> Map.put(:clock, BezgelorCore.EntityClock.now())
                |> Map.put_new(:facing, elem(entity.rotation || {0.0, 0.0, 0.0}, 0) / 1)
              )

            _ ->
              BezgelorProtocol.Teleport.relocate_commands(position, facing || entity.rotation)
          end

        data = BezgelorProtocol.CreatureMovement.encode(guid, commands)

        # (out of a seat before the connection moves the unit: a flight keeps its control until it lands)
        state = seat_left_behind(state, guid, &VehicleSeats.carried_out/2)
        send_near_player(state, guid, :server_entity_command, data, guid)
        if is_pid(info[:connection]), do: send(info.connection, {:server_carried, position, opts})

        case info[:ghost] do
          nil ->
            {:noreply, state} = handle_cast({:player_relocated, guid, position, facing}, state)
            grounded(state, guid, Keyword.get(opts, :flight))

          ghost ->
            %{
              state
              | entities: Map.put(state.entities, guid, %{entity | position: position}),
                spatial_grid: SpatialGrid.update(state.spatial_grid, guid, position),
                player_info:
                  Map.put(state.player_info, guid, %{info | ghost: %{ghost | position: position}})
            }
        end

      _ ->
        state
    end
  end

  # The target of a position swap put at `position` at once: `{:ok, state}`, or `:stays` for a
  # creature that is not moved. A player is carried: nothing is known to make its own client follow.
  defp put_in_place(state, guid, position) when is_map_key(state.player_info, guid),
    do: {:ok, carry(state, guid, position, [])}

  defp put_in_place(state, guid, position) do
    moved = Creatures.forced_move(state.zone_creatures, guid, position, now(), blend: false)

    case Map.get(moved.creatures, guid) do
      %{entity: %{position: ^position}} -> {:ok, %{state | zone_creatures: moved}}
      _ -> :stays
    end
  end

  # A flown player: what they were casting stops, and they cast nothing until they have landed
  # (`handle_cast({:cast_spell, ...})`).
  defp grounded(state, guid, %{ms: ms})
       when is_number(ms) and is_map_key(state.player_info, guid) do
    state = interrupt_player_cast(state, guid)
    until = System.monotonic_time(:millisecond) + round(ms)

    %{
      state
      | player_info: Map.update!(state.player_info, guid, &Map.put(&1, :flight_until, until))
    }
  end

  defp grounded(state, _guid, _flight), do: state

  defp in_flight?(state, guid, now) do
    case state.player_info[guid] do
      %{flight_until: until} when is_integer(until) -> now < until
      _ -> false
    end
  end

  # A player's cast, logged (debug) with whether it started and the cooldown
  # state it met, for diagnosing casts the client thinks should have worked.
  defp traced_cast(state, caster, request, unit, now) do
    {new_caster, actions} = Caster.cast(caster, request, unit, now, spell_world(state))

    spell =
      case request do
        %{spell4_id: id} -> "spell4 #{id}"
        %{spell4_base_id: id} -> "base #{id}"
      end

    gcd_left = max((Caster.global_cooldown_until(caster) || now) - now, 0)

    # (the caster keeps a ChargeRelease press with how its key stands)
    press = &Map.drop(&1, [:charge_key, :key_down])
    queued? = press.(request) in Enum.map(Map.values(new_caster.queued), press)

    # A press the caster takes no action on (a resent press of a spell still being
    # cast, a held ChargeRelease key) starts nothing: it was logged as "started".
    outcome =
      case for({:to_caster, :server_spell_cast_result, bin} <- actions, do: bin) do
        [] when queued? -> "queued"
        [] when actions == [] -> "ignored (already casting or charging it)"
        [] -> "started"
        [bin | _] -> "rejected (ServerSpellCastResult #{Base.encode16(bin)})"
      end

    # The client's ground point, when it sent one (the caster uses it only for a ground-targeted spell).
    ground =
      case Map.get(request, :ground_position) do
        {x, y, z} ->
          ", ground point (#{Float.round(x / 1, 1)}, #{Float.round(y / 1, 1)}, #{Float.round(z / 1, 1)})"

        _ ->
          ""
      end

    Logger.debug(
      "[Cast] #{unit.guid} #{spell} #{outcome}; global cooldown left #{gcd_left}ms, " <>
        "target #{Map.get(request, :target_id, 0)}#{ground}"
    )

    {new_caster, actions}
  end

  defp perform_spell_action(_state, _guid, info, {:to_caster, opcode, data}),
    do: Connection.send_packet(info.connection, opcode, data)

  # An item's cast executed: use the item up (off the zone's process; it reads and writes the database).
  defp perform_spell_action(_state, _guid, info, {:item_used, use}) do
    connection = info.connection
    Task.start(fn -> ItemUse.consume(use, connection) end)
    :ok
  end

  defp perform_spell_action(state, guid, _info, {:to_all, opcode, data}),
    do: send_near_player(state, guid, opcode, data, nil)

  defp perform_spell_action(state, guid, _info, {:late_finish, data}),
    do: send_near_player(state, guid, :server_spell_finish, data, nil)

  # (what waits for a player's cast is the caster's own business)
  defp perform_spell_action(_state, _guid, _info, {:cast_over, _cast_id}), do: :ok

  # Everyone but the caster (ServerSpellStart beside the caster's ServerSpellConfirmCast).
  defp perform_spell_action(state, guid, _info, {:to_others, opcode, data}),
    do: send_near_player(state, guid, opcode, data, guid)

  defp perform_spell_action(_state, guid, _info, {:schedule_finish, delay_ms, cast_id}),
    do: Process.send_after(self(), {:spell_finish, guid, cast_id}, max(delay_ms, 0))

  defp perform_spell_action(_state, guid, _info, {:schedule, delay_ms, cast_id}),
    do: Process.send_after(self(), {:spell_execute, guid, cast_id}, max(delay_ms, 0))

  # A field unit whose cast is over, with a proxied cast still to come or a circle still drawn at it
  # (`Caster.field_circle_ms/2`).
  defp perform_spell_action(_state, _guid, _info, {:despawn_field_unit, unit_id, delay_ms}),
    do: Process.send_after(self(), {:despawn_field_unit, unit_id}, delay_ms)

  # A Proxy effect that waits (its own delay, as Leap's landing hit, or its spell's missile): cast when that runs out.
  defp perform_spell_action(_state, guid, info, {:delayed_cast, delay_ms, request}) do
    request =
      if Mounts.flight_spell?(Map.get(request, :parent_spell4_id)),
        do: Map.put(request, :ride, get_in(info, [:mount, :guid]) || 0),
        else: request

    Process.send_after(
      self(),
      {:spell_delayed_cast, guid, info.monitor, request},
      max(delay_ms, 0)
    )
  end

  # A hit timed by the spell's missile (Spell.Missile): it lands when the missile arrives.
  defp perform_spell_action(_state, guid, info, {:impact, delay_ms, target, landed, blocked}) do
    ride = get_in(info, [:mount, :guid])

    Process.send_after(
      self(),
      {:spell_impact, guid, target, landed, blocked, ride, info.monitor},
      max(delay_ms, 0)
    )
  end

  defp perform_spell_action(_state, guid, _info, {:schedule_queued, delay_ms, channel}),
    do: Process.send_after(self(), {:spell_queued, guid, channel}, max(delay_ms, 0))

  defp perform_spell_action(_state, guid, _info, {:schedule_threshold, delay_ms, spell4_id}),
    do: Process.send_after(self(), {:spell_threshold, guid, spell4_id}, max(delay_ms, 0))

  defp perform_spell_action(_state, guid, info, {:schedule_recharge, delay_ms, base, ref}) do
    Process.send_after(self(), {:spell_recharge, guid, base, info.monitor, ref}, max(delay_ms, 0))
  end

  # Teleport / RapidTransport effects: the target player's connection runs the
  # teleport (BezgelorProtocol.Teleport), which takes the player out of this zone.
  # A Rapid Transport's teleport (`taxi_node`) also carries its fare, priced from where the player
  # stands now. The connection takes it as it makes the trip (`BezgelorWorld.RapidTransport.ride/2`):
  # the zone writes nothing, so a failed write cannot take it down.
  defp perform_spell_action(state, _guid, _info, {:teleport, target, location}) do
    case Map.get(state.player_info, target) do
      %{connection: connection} = info ->
        location = with_fare(location, state, target, info)
        send(connection, {:teleport_to, Map.put(location, :source, :spell)})

      nil ->
        :ok
    end
  end

  # Recall - House's HousingTeleport effect: to the residence.
  defp perform_spell_action(state, _guid, _info, {:house_recall, target}),
    do: BezgelorWorld.Zone.HousingHooks.recall(state, target)

  # EscapeHouse's HousingEscape effect: out of the residence.
  defp perform_spell_action(state, _guid, _info, {:housing_escape, target}),
    do: BezgelorWorld.Zone.HousingHooks.escape(state, target)

  # An action with no clause here (a state action that reached this path, or a new one) is
  # logged and dropped: raising in the zone process took every player in the zone with it.
  defp perform_spell_action(_state, guid, _info, action) do
    Logger.warning(
      "[Spell] no handler for caster action #{inspect(action_kind(action))} of #{guid}; dropped"
    )
  end

  defp action_kind(action) when is_tuple(action) and tuple_size(action) > 0, do: elem(action, 0)
  defp action_kind(action), do: action

  defp with_fare(%{taxi_node: node_id} = location, state, target, %{
         character: %{id: character_id}
       }) do
    with %Entity{position: position} <- Map.get(state.entities, target),
         {:ok, price} when price > 0 <-
           BezgelorWorld.RapidTransport.price(node_id, state.zone_id, position) do
      Map.put(location, :fare, %{character_id: character_id, copper: price})
    else
      _ -> location
    end
  end

  defp with_fare(location, _state, _target, _info), do: location

  # The unstuck casts its free spell, or its paid variant while the free one cools down.
  defp unstuck_spell(%{on_cooldown_spell4_id: paid, spell4_id: free} = request, caster, now) do
    request = Map.delete(request, :on_cooldown_spell4_id)

    if Map.get(Caster.remaining_cooldowns(caster, now), free, 0) > 0,
      do: %{request | spell4_id: paid},
      else: request
  end

  defp unstuck_spell(request, _caster, _now), do: request

  # The unstuck's SupportStuck effect (a state action, `apply_state_action/3`): the player dies where
  # it stands, and its death screen offers only ways that move it (`Death.way_out_options/1`); the
  # free one spares its equipment the death's durability loss.
  defp unstuck_death(state, target, free?) do
    with %{health: health} when is_integer(health) and health > 0 <- state.entities[target],
         :ok <- UnstuckHooks.check(state, target) do
      if free? do
        with %{character: %{id: character_id}} when is_integer(character_id) <- state.player_info[target] do
          started = DateTime.utc_now()

          Stored.write("stuck cooldown", character_id, fn ->
            BezgelorWorld.Recall.unstuck_started(character_id, started)
          end)
        end
      end

      state =
        if free?,
          do: update_player_info(state, target, &Map.put(&1, :no_death_loss, true)),
          else: state

      # A way out: the death (Zone.DeathHooks.died/3 reads the mark) offers no Wake Here, which
      # would leave the player where it was stuck. The mark goes again at once, so a blow that
      # did not kill leaves nothing behind.
      state
      |> update_player_info(target, &Map.put(&1, :stuck_death, true))
      |> apply_player_damage(target, health, nil)
      |> update_player_info(target, &Map.delete(&1, :stuck_death))
    else
      {:error, reason} -> UnstuckHooks.refused(state, target, reason, landed: true)
      _ -> state
    end
  end

  # A hit during the unstuck's cast cancels it: the cooldown is not spent (casts that were
  # cancelled never execute).
  defp cancel_unstuck(state, guid) do
    with %{caster: caster} <- state.player_info[guid],
         [_ | _] = ids <- UnstuckHooks.pending(caster) do
      state
      |> UnstuckHooks.refused(guid, :hit)
      |> update_caster(guid, fn caster, unit ->
        Enum.reduce(ids, {caster, []}, fn id, {caster, actions} ->
          {caster, more} = Caster.stop(caster, id, unit, now())
          {caster, actions ++ more}
        end)
      end)
    else
      _ -> state
    end
  end

  # What a cast executing in this zone can hit: its creatures and its players,
  # as they are now.
  @doc false
  # (Public for the tests that hold `units_near_where` to `units_near` filtered.)
  def spell_world(state) do
    now = now()

    nearby_players = fn position, radius ->
      for {guid, info} <- state.player_info,
          %Entity{} = entity <- [Map.get(state.entities, guid)],
          distance(entity.position, position) <= radius,
          do: {entity, info}
    end

    players_near = fn position, radius ->
      for {entity, info} <- nearby_players.(position, radius),
          do: entity |> combat_unit(info) |> with_instance_difficulty(state)
    end

    %{
      # (Line of sight over its terrain: BezgelorWorld.Sight.)
      world_id: state.zone_id,
      # Is a player in mid-air, swimming, or carried by a unit (Spell.Traps.point_ahead/4)?
      footing: &BezgelorWorld.Zone.FallDamage.footing(state, &1),
      # The players that have creature `unit`, standing there, in view (`introduce_creature/3`), but for those a taxi or
      # another vehicle carries: the field a creature lays takes in only who walks into it (`Spell.Caster`,
      # `stand_field/10`).
      in_view: fn unit, position ->
        creature = Map.get(state.zone_creatures.creatures, unit, %{})

        for {guid, info} <- state.player_info,
            info[:taxi] == nil and info[:vehicle] == nil,
            %Entity{position: at} <- [Map.get(state.entities, guid)],
            distance(at, position) <= @view_range,
            BezgelorProtocol.CreatureView.shown_to?(creature, guid),
            not MapSet.member?(out_of_sight(info), unit),
            # (in the Void the client lost the creature, and its field with it)
            Planes.shows?(PlayerAuras.planes(info), creature),
            into: MapSet.new(),
            do: guid
      end,
      # The casts a unit's auras of a spell come from, those that one from `caster` would take off, and whether they tick.
      aura_casts: fn guid, spell4_id, caster ->
        auras =
          case Map.get(state.player_info, guid) || Map.get(state.zone_creatures.creatures, guid) do
            %{auras: %{} = auras} -> auras
            _ -> %{}
          end

        for {_, %{spell4_id: ^spell4_id} = aura} <- auras,
            BezgelorWorld.Spell.Auras.one_place?(spell4_id, aura.caster_guid, caster),
            # (one whose time is over is gone, as for a unit's prerequisites: the tick that takes it off may come later)
            not BezgelorWorld.Spell.Auras.expired?(aura, now),
            do: %{cast_id: Map.get(aura, :cast_id), ticks?: is_map(Map.get(aura, :periodic))}
      end,
      # Every player in the instance (a script's `all_players` cast).
      players: fn ->
        for {guid, info} <- state.player_info,
            %Entity{} = entity <- [Map.get(state.entities, guid)],
            do: combat_unit(entity, info)
      end,
      # Does a creature still fight someone (a cast whose target is gone: Spell.Caster)?
      fights_on?: &fights_on?(state, &1),
      # Are two players of the zone in one group, or on one team of a match (`Spell.Unit.party_member?/3`)?
      same_group?: &same_group?(state, &1, &2),
      units_near: fn position, radius ->
        creatures =
          state.zone_creatures
          |> Creatures.in_range(position, radius, false, now)
          |> Enum.map(&spell_creature(state, &1))

        creatures ++ players_near.(position, radius)
      end,
      # Is a spell script of the zone bound to this spell?
      area_signals: &ScriptHooks.spell_scripted?(state, &1),
      # `units_near` filtered by `keep?`, which a unit answers from its guid, position, hit radius and
      # field-unit flag and whom it is there for (`Unit.light_from_creature/2`, `Unit.light_from_player/1`): only the units it
      # keeps are built in full (`Unit.from_creature/1` works out every property, 0.1 to 0.5 ms a
      # creature; `player_unit/2` applies every aura's property modifiers; a telegraph keeps few of
      # the units near it). The same units in the same order.
      units_near_where: fn position, radius, keep? ->
        {creatures, _radii} =
          state
          |> spell_creatures(position, radius, now)
          |> Enum.flat_map_reduce(%{}, fn creature, radii ->
            id = creature.entity.creature_id
            {hit_radius, radii} = kept_hit_radius(radii, id)

            if keep?.(Unit.light_from_creature(creature, hit_radius)),
              do: {[spell_creature(state, creature)], radii},
              else: {[], radii}
          end)

        players =
          for {entity, info} <- nearby_players.(position, radius),
              keep?.(Unit.light_from_player(entity)),
              do: entity |> combat_unit(info) |> with_instance_difficulty(state)

        creatures ++ players
      end,
      # The nearest of `units_near` that `accept?` takes, or nil: the creatures and the players are each
      # tried from the nearest, so only the units up to the one found are built (the zero-target debug
      # note, Spell.Caster). A creature wins a tie with a player, and the player listed first a tie
      # between players (the sorts keep the order of equals).
      nearest_where: fn position, radius, accept? ->
        distance_to = &BezgelorCore.Telegraph.distance(position, &1)

        creature =
          state.zone_creatures
          |> Creatures.in_range(position, radius, false, now)
          |> Enum.sort_by(&distance_to.(&1.entity.position))
          |> Enum.find_value(fn creature ->
            unit = spell_creature(state, creature)
            if accept?.(unit), do: unit
          end)

        player =
          nearby_players.(position, radius)
          |> Enum.sort_by(fn {entity, _info} -> distance_to.(entity.position) end)
          |> Enum.find_value(fn {entity, info} ->
            unit = combat_unit(entity, info)
            if accept?.(unit), do: unit
          end)

        [creature, player]
        |> Enum.reject(&is_nil/1)
        |> Enum.min_by(&distance_to.(&1.position), fn -> nil end)
      end,
      unit: fn guid ->
        case Map.get(state.player_info, guid) do
          %{character: _} = info ->
            state.entities
            |> Map.fetch!(guid)
            |> combat_unit(info)
            |> with_instance_difficulty(state)

          nil ->
            # A despawned creature (DespawnUnit, waiting for its respawn) is not in the world.
            case Creatures.get(state.zone_creatures, guid, now) do
              %{despawned: true} -> nil
              %{entity: _} = creature -> spell_creature(state, creature)
              nil -> nil
            end
        end
      end
    }
  end

  # A Creature2 id's hit radius (`Unit.hit_radius/1`, client data), worked out once per id.
  defp kept_hit_radius(radii, id) do
    case radii do
      %{^id => hit_radius} ->
        {hit_radius, radii}

      _ ->
        hit_radius = Unit.hit_radius(id)
        {hit_radius, Map.put(radii, id, hit_radius)}
    end
  end

  defp now, do: System.monotonic_time(:millisecond)

  # An imbuement was done (PlayerQuests marks the player): the item's new bonus applies.
  defp refresh_imbued(state, guid) do
    case Map.get(state.player_info, guid) do
      %{imbued: true} = info ->
        info = Map.delete(info, :imbued)

        state =
          BezgelorWorld.EquipmentRefresh.refresh(put_in(state.player_info[guid], info), guid)

        push_equipment_stats(state, guid, info)

      _ ->
        state
    end
  end

  # Keep live harvesting abilities synchronized with the character's active
  # tradeskills. Only harvesting Spell4Base ids are eligible for removal here.
  defp sync_tradeskill_abilities(state, guid) do
    case Map.get(state.player_info, guid) do
      %{character: character, connection: connection, spells: spells, spec: spec} = info
      when is_pid(connection) ->
        known = spells.abilities

        active_harvest =
          character
          |> AbilityPackets.abilities(Map.get(spells, :amp_ids))
          |> Enum.filter(&(&1 in @harvest_spell_bases))
          |> Enum.uniq()

        gone =
          Enum.filter(@harvest_spell_bases, fn base ->
            base in known and base not in active_harvest
          end)

        kept = AbilityPackets.drop_abilities(known, gone)
        {slots, added, grants} = AbilityPackets.grant_abilities(character, kept, active_harvest)

        if gone == [] and added == [] do
          state
        else
          removed = for {base, index} <- Enum.with_index(known), base in gone, do: {index, base}
          removals = AbilityPackets.removal_packets(character, removed)
          book = AbilityPackets.book_packet(character, AbilityPackets.present(slots), spec)

          bars =
            if gone == [] do
              []
            else
              for index <- 0..(BezgelorData.Abilities.max_specs() - 1) do
                spec
                |> AbilityPackets.action_set_packet(index, character.level || 1)
                |> AbilityPackets.encode()
              end
            end

          packets = removals ++ grants ++ [AbilityPackets.encode(book)] ++ bars
          Connection.update_ability_slots(connection, info[:map_entry_ref], slots, packets)

          put_in(state.player_info[guid].spells.abilities, slots)
        end

      _ ->
        state
    end
  end

  # Nothing for the quest change chain in a step: nothing to send, nothing of the player's changed
  # (`location_watch` is a cache), the log, character, WorldZone and path are those the chain last saw
  # (whoever changed them), the level is the entity's and the visibility gates have been worked out.
  defp settled?(info, moved, entity, []) do
    Map.get(moved, :chain_seen) == chain_inputs(moved) and
      Map.has_key?(moved, :gated_units) and
      (Map.get(moved.character, :level) || entity.level) == entity.level and
      Map.delete(moved, :location_watch) == Map.delete(info, :location_watch)
  end

  defp settled?(_info, _moved, _entity, _outbound), do: false

  # What the quest change chain reads of the player, apart from the units hidden from them.
  defp chain_inputs(info),
    do:
      {Map.get(info, :quests), info.character, Map.get(info, :world_zone_id),
       get_in(info, [:path, :active])}

  # Hidden units also come back for reasons no quest update announces (a record running out, the
  # unit's next life, an event objective starting): movement looks again, at most once in
  # @hidden_nudge_ms, and a step that comes sooner is looked at when that time is up, so the last
  # step before standing still is not lost.
  @hidden_nudge_ms 1_000

  defp nudge_hidden(state, guid) do
    with %{hidden_units: hidden} = info <- Map.get(state.player_info, guid),
         true <- MapSet.size(hidden) > 0,
         false <- Map.get(info, :hidden_nudge_due, false) do
      wait =
        case Map.get(info, :hidden_checked_at) do
          nil -> 0
          at -> at + @hidden_nudge_ms - now()
        end

      if wait > 0 do
        Process.send_after(self(), {:nudge_hidden, guid}, wait)
        put_in(state.player_info[guid], Map.put(info, :hidden_nudge_due, true))
      else
        refresh_hidden(state, guid)
      end
    else
      _ -> state
    end
  end

  # Save the pickup in this zone operation. A cast to ourselves can land behind a
  # departure already in the mailbox, leaving the player without the bag or its credit.
  @doc false
  def virtual_looted(state, guid, virtual_id, count, source),
    do: update_quests(state, guid, &PlayerQuests.virtual_looted(&1, virtual_id, count, source))

  # Run a PlayerQuests function for a player and send what it produced. Its
  # level (which experience can raise) is kept on the entity too. An activation can
  # start a visual after its progress packet but before quest visibility changes.
  # Whatever finished an imbuement, a kill, a pickup or a use, its bonus applies at once.
  # While a save of the player is under way nothing may change their quests or experience: it waits
  # (Zone.PendingSaves). `fun` must work from the player it is given, not from one read earlier.
  defp update_quests(state, guid, fun, after_credit \\ nil) do
    if PendingSaves.saving?(state, guid),
      do: PendingSaves.hold(state, guid, &update_quests(&1, guid, fun, after_credit)),
      else: state |> run_quests(guid, fun, after_credit) |> refresh_imbued(guid)
  end

  defp run_quests(state, guid, fun, after_credit) do
    with %{} = info <- Map.get(state.player_info, guid),
         %Entity{} = entity <- Map.get(state.entities, guid) do
      beside? = PlayerQuests.beside?(info)
      info = if beside?, do: Map.put(info, :due, []), else: info

      {info, outbound} =
        case Function.info(fun, :arity) do
          {:arity, 1} -> fun.(info)
          {:arity, 2} -> fun.(info, entity)
        end

      old_quests = get_in(state.player_info, [guid, :quests])
      old_path = get_in(state.player_info, [guid, :path])
      old_run = get_in(state.player_info, [guid, :power_map_running])

      # (Some of `fun` give a player they worked out before.)
      info = if beside?, do: Map.put_new(info, :due, []), else: info

      # A quest just Achieved that the client cannot hand in.
      {info, handed} =
        if info[:quests] == old_quests,
          do: {info, []},
          else: PlayerQuests.hand_in_unreceived(info)

      outbound = outbound ++ handed

      # Designed calls: the zone, the level or a quest changed.
      {info, designed} = PlayerQuests.designed_calls(info)
      outbound = outbound ++ designed

      # Server-started calls of the zone the player is in, when a quest's state changed
      # (`PlayerQuests.quest_changed/3`): a call whose prerequisites a state change just met rings now,
      # not at the next zone entry. A ring does not change the log, so it does not touch `chain_seen`.
      {info, zone_calls} = PlayerQuests.quest_changed(info, old_quests)
      outbound = outbound ++ zone_calls

      # (A designed call changed the log the records read: the next step runs the chain once more.)
      info =
        if designed == [],
          do: Map.put(info, :chain_seen, chain_inputs(info)),
          else: Map.delete(info, :chain_seen)

      # What the server hands in itself: started below, once this change is done with.
      {due, info} = Map.pop(info, :due, [])
      level = Map.get(info.character, :level) || entity.level

      state = %{
        state
        | player_info: Map.put(state.player_info, guid, info),
          entities: Map.put(state.entities, guid, %{entity | level: level})
      }

      Enum.each(outbound, fn
        {:player, opcode, data} ->
          Connection.send_packet(info.connection, opcode, data)

        {:all, opcode, data} ->
          send_to_players(state, opcode, data, nil)

        {:ability_slots, slots, packets} ->
          Connection.update_ability_slots(info.connection, info[:map_entry_ref], slots, packets)
      end)

      state = if after_credit, do: after_credit.(state, old_quests, info[:quests]), else: state
      state = ScriptHooks.quests_changed(state, guid, old_quests, info[:quests], &script_effect/2)
      state = objective_teleports(state, guid, old_quests, info[:quests])
      state = PathHooks.quests_changed(state, guid, old_quests, info[:quests], &script_effect/2)

      state =
        PathHooks.path_changed(
          state,
          guid,
          old_path[:active],
          info[:path][:active],
          &script_effect/2
        )

      state = QuestFoes.quests_changed(state, guid, old_quests, info[:quests])
      state = step_forms(state, guid)
      tally_later(guid, old_quests, info[:quests])
      state = refresh_hidden(state, guid)

      state =
        if info[:quests] != old_quests or not Map.has_key?(info, :gated_units) or
             path_gates_changed?(state, old_path, info[:path]) or
             info[:power_map_running] != old_run,
           do: refresh_gates(state, guid),
           else: state

      state = if level > (entity.level || level), do: leveled_up(state, guid, entity.level), else: state
      Enum.reduce(due, state, &hand_in_by_server(&2, guid, &1))
    else
      _ -> state
    end
  end

  defp hand_in_by_server(state, guid, quest_id) do
    if PendingSaves.saving?(state, guid) do
      PendingSaves.hold(state, guid, &hand_in_by_server(&1, guid, quest_id))
    else
      case state.player_info[guid] do
        %{} = info -> turned_in(state, guid, quest_id, :server, info, PlayerQuests.hand_in_by_server(info, quest_id))
        _ -> state
      end
    end
  end

  # A hand-in as `PlayerQuests.hand_in/5` answers: done, or to be stored first.
  defp turned_in(state, guid, _quest_id, _by, _info, {:now, changed}),
    do: state |> update_quests(guid, fn _info -> changed end) |> step_bars(guid)

  defp turned_in(state, guid, quest_id, by, info, {:save, work}) do
    finish = &handed_in(&1, guid, quest_id, by, info, &2)
    PendingSaves.start(state, guid, info.character.id, "hand-in of quest #{quest_id}", work, finish)
  end

  # NexusForever Player.Level / XpManager.GrantLevel: properties recalculated
  # for the new level (with equipment), sent to the player; health keeps its
  # fraction of the new maximum until the full restore below; the new level's abilities are granted
  # (SpellManager.GrantSpells: ability items and ServerSpellUpdate).
  defp leveled_up(state, guid, old_level) do
    with %{character: character, connection: connection} = info <- state.player_info[guid],
         %Entity{} = entity <- state.entities[guid] do
      {slots, _added, ability_packets} =
        AbilityPackets.grant_level_up_abilities(
          character,
          old_level,
          Map.get(info.spells, :amp_ids),
          info.spells.abilities
        )

      packets = ability_packets ++ locked_book(info, character, old_level, slots)

      if packets != [],
        do: Connection.update_ability_slots(connection, info[:map_entry_ref], slots, packets)

      # The connection's copy of the character is from world entry: its level checks (instance
      # portals) read the new level from here on.
      if is_pid(connection), do: send(connection, {:level_changed, character.level})
      info = put_in(info.spells.abilities, slots)

      properties = PlayerProperties.for_character(character, nil, LevelScaling.level(info))
      # With the auras, as on an equipment change: the maximum kept and the values sent agree.
      effective = PlayerResources.effective_properties(%{info | properties: properties})
      max_health = player_max_health(effective, entity)

      health = div((entity.health || 0) * max_health, max(entity.max_health || max_health, 1))

      # A corpse stays at 0: a level gained while dead (kill XP, a GM grant) must not stand
      # it up at 1, or no wake finds it dead (`revive/4`) and the player stays dead (E6).
      dead? = Map.get(info, :ghost) != nil or entity.health == 0
      health = if dead?, do: 0, else: min(max(health, 1), max_health)
      entity = %{entity | max_health: max_health, health: health}

      state = %{
        state
        | entities: Map.put(state.entities, guid, entity),
          player_info: Map.put(state.player_info, guid, %{info | properties: properties})
      }

      send_player_stats(
        entity,
        character,
        shown_properties(entity, %{info | properties: properties}),
        connection
      )

      send_shown_maxima(state, entity, %{info | properties: properties})

      send_packet_to_players(
        state,
        %ServerEntityHealthUpdate{unit_id: guid, health: entity.health},
        guid
      )

      state = level_up_visual(state, guid, character.level)
      # The full restore of a level up, after the new maximum is in place.
      state =
        cast_for(
          state,
          guid,
          %{spell4_id: @level_up_spell, target_id: guid, user_initiated: false},
          now()
        )

      SocialHooks.level_changed(character)

      # Farming at level 10, Runecrafting at 15 (BezgelorWorld.Tradeskills.Rules.granted/1)
      for packet <- BezgelorWorld.Tradeskills.level_up(character.id, old_level, character.level),
          do: send_packet_to_player(state, guid, packet)

      SpecHooks.leveled_up(state, guid, old_level)
    else
      _ -> state
    end
  end

  # A level that brings AMP abilities within reach (level 16) lists them in the Action Set
  # Builder, locked: the book again, with them at tier 0 (AbilityPackets.locked_abilities/2).
  defp locked_book(%{spec: %{} = spec}, character, old_level, slots) do
    granted = AbilityPackets.present(slots)
    locked = AbilityPackets.locked_abilities(character, granted)

    if locked -- AbilityPackets.locked_abilities(%{character | level: old_level}, granted) == [],
      do: [],
      else: [AbilityPackets.encode(AbilityPackets.book_packet(character, granted, spec))]
  end

  defp locked_book(_info, _character, _old_level, _slots), do: []

  # The action bar a quest step shows its player near the step's unit (Zone.StepBars): planned on each
  # move, after each cast and after a quest is abandoned or completed, and sent only when it changes.
  defp step_bars(state, guid) do
    with %{} = info <- Map.get(state.player_info, guid),
         %Entity{position: position} <- Map.get(state.entities, guid) do
      t = now()

      near? = fn creature_id, reach ->
        state.zone_creatures
        |> Creatures.in_range(position, reach, false, t)
        |> Enum.any?(&(&1.entity.creature_id == creature_id))
      end

      {bar, outbound} = StepBars.plan(guid, info, near?, &bar_occupied?(info, &1))
      deliver(state, guid, outbound)

      if bar == Map.get(info, :step_bar),
        do: state,
        else: update_player_info(state, guid, &Map.put(&1, :step_bar, bar))
    else
      _ -> state
    end
  end

  # A quest step done in a form (Quest.StepForms: Sylvan Test of Spirit's Spirit Vind, 36424, after the
  # talk with Yaenna): the player is put in the form while the log calls for it here (a ridden form as a mount,
  # any other as a cast on themselves), and out of it when the log no longer does or the player is no longer
  # where the quest's step before it is done; a ridden form lasts `StepForms.leave_ms/0` longer out of that place. What is
  # eligible is compared with what the player actually holds (the form ridden, the auras worn and the casts still
  # under way), so a form that did not land is put on at the next change and one already on is not put on again.
  # Runs at entry, after every quest change and zone change, including one that leaves the log alone, when a dead
  # player wakes, and when a taxi ride or a duel ends.
  defp step_forms(state, guid) do
    with %{} = info <- Map.get(state.player_info, guid),
         %Entity{position: position} <- Map.get(state.entities, guid) do
      ridden = BezgelorWorld.Quest.StepForms.rule_of(info[:mount][:creature_id])
      held = MapSet.intersection(held_forms(info), form_spells())
      held = if ridden, do: MapSet.put(held, ridden.spell4_id), else: held

      # (the many players with no form: nothing to look up, no map read)
      if MapSet.size(held) == 0 and
           MapSet.size(BezgelorWorld.Quest.StepForms.wanted(info[:quests])) == 0 do
        state
      else
        place = step_form_place(state, info, position)
        wanted = BezgelorWorld.Quest.StepForms.wanted(info[:quests], place, held)

        # A form that is ridden lasts a little longer out of its place, while the quest still asks for it.
        if ridden != nil and ridden.spell4_id not in wanted and place.open and
             ridden.spell4_id in BezgelorWorld.Quest.StepForms.wanted(info[:quests]) do
          form_leaving(state, guid, ridden)
        else
          state
          |> update_player_info(guid, &Map.delete(&1, :form_leaving))
          |> sync_step_forms(guid, held, wanted)
        end
      end
    else
      _ -> state
    end
  end

  # The player rides a quest's form out of its place: they are warned, and it goes in a while (`:step_form_leaves`).
  defp form_leaving(state, guid, rule) do
    case state.player_info[guid] do
      %{form_leaving: _} ->
        state

      info ->
        mark = make_ref()
        Process.send_after(self(), {:step_form_leaves, guid, mark}, BezgelorWorld.Quest.StepForms.leave_ms())
        form_text(state, guid, rule, :leaving)
        put_in(state.player_info[guid], Map.put(info, :form_leaving, mark))
    end
  end

  defp form_text(state, guid, rule, which) do
    if text = BezgelorWorld.Quest.StepForms.text(rule.spell4_id, which),
      do: send_packet_to_player(state, guid, ServerStoryPanelCustomShow.new(:center, text))
  end

  # A press that names a Spell4Base (a class ability, a recall, a mount's button) by a player in a quest's form: it starts
  # nothing (the mount key is served before this and gets them out). The buttons of the form's own bar name their Spell4
  # (`bar_button`).
  defp other_bar?(state, guid, request),
    do: is_map_key(request, :spell4_base_id) and Mounts.form?(get_in(state.player_info, [guid, :mount]))

  # A player gets out of their ride (its exit button, the mount key, the start of a duel). A quest's form has to be asked for
  # again then: the step it came with is undone (`Quest.StepForms`).
  defp get_out(state, guid, opts) do
    rule = BezgelorWorld.Quest.StepForms.rule_of(get_in(state.player_info, [guid, :mount])[:creature_id])
    state = dismount_player(state, guid, opts)

    if rule do
      form_text(state, guid, rule, :lost)
      update_quests(state, guid, &PlayerQuests.objective_reset(&1, rule.quest, rule.index - 1))
    else
      state
    end
  end

  defp sync_step_forms(state, guid, held, wanted) do
    state =
      Enum.reduce(MapSet.difference(held, wanted), state, fn spell4_id, state ->
        # (a cast of the form that has not landed yet stops too: it would land after the player left)
        state
        |> aura_action(guid, {:stop_casts, guid, {:spell4, spell4_id}, nil})
        |> change_player_auras(
          guid,
          &PlayerAuras.remove(&1, guid, {:spell4, spell4_id}, :removed)
        )
        |> form_ride_over(guid, spell4_id)
      end)

    # Without the spell's 2 s cast: movement interrupts it (propertyFlags 0x200), and a player who comes
    # back to the place is on the move.
    Enum.reduce(MapSet.difference(wanted, held), state, fn spell4_id, state ->
      case Enum.find(BezgelorWorld.Quest.StepForms.rules(), &(&1.spell4_id == spell4_id)) do
        %{vehicle: vehicle} when is_integer(vehicle) ->
          # (a taxi's passenger is on it to its end, and a duel is lost by mounting: asked again as either is over,
          # `taxi_off/3` and `DuelHooks`)
          if state.player_info[guid][:taxi] || DuelHooks.fighting?(state, guid),
            do: state,
            else:
              state
              |> dismount_player(guid)
              |> script_effect({:mount, guid, vehicle})
              |> tap(&send_modified_property(&1, guid, @move_speed_multiplier))

        _ ->
          script_effect(
            state,
            {:player_cast, guid,
             %{spell4_id: spell4_id, target_id: guid, user_initiated: false, instant: true}}
          )
      end
    end)
  end

  defp form_ride_over(state, guid, spell4_id) do
    rule = BezgelorWorld.Quest.StepForms.rule_of(get_in(state.player_info, [guid, :mount])[:creature_id])
    if rule != nil and rule.spell4_id == spell4_id, do: dismount_player(state, guid), else: state
  end

  # The spells of the quest forms (Quest.StepForms.rules/0), already built from the client tables.
  defp form_spells do
    for %{spell4_id: spell} <- BezgelorWorld.Quest.StepForms.rules(),
        into: MapSet.new(),
        do: spell
  end

  # The Spell4 ids of the auras the player wears and of the casts it has under way.
  defp held_forms(info) do
    worn = for {_key, aura} <- Map.get(info, :auras) || %{}, do: aura.spell4_id

    casting =
      case Map.get(info, :caster) do
        %Caster{pending: pending} -> for {_id, cast} <- pending, do: cast.spell4.id
        _ -> []
      end

    MapSet.new(worn ++ casting)
  end

  # Whether quest spell `spell4_id` can be cast where the player stands (`Quest.Abilities.fires_in?/2`). On ground the
  # client's map has no area for (30 m of the Grimhold are such a gap) it is the zone the player came from, as for
  # everything else that goes by the player's zone (`BezgelorProtocol.WorldZone.moved/2` keeps it there).
  defp fires_here?(state, guid, info, spell4_id) do
    case Map.get(state.entities, guid) do
      %Entity{position: position} ->
        area =
          step_form_place(state, info, position).area || info[:world_zone_id] || Map.get(info.character, :world_zone_id)

        BezgelorWorld.Quest.Abilities.fires_in?(spell4_id, area)

      _ ->
        true
    end
  end

  # Where a player is, for a quest's form (Quest.StepForms.place/0): the world this zone is, the position
  # the zone has for the player, the area the client's map file gives at that position (without the file the
  # one the client reports), and whether this zone is the world's own open map rather than a residence's or another
  # instance's (a form is for the open world).
  defp step_form_place(state, info, position) do
    %{
      world_id: state.zone_id,
      position: position,
      area:
        BezgelorWorld.Quest.StepForms.area(
          BezgelorData.ZoneMap.zone_at(state.zone_id, position),
          info[:world_zone_id] || Map.get(info.character, :world_zone_id)
        ),
      open: open_world?(state)
    }
  end

  # A zone's own map for a world, not an instance of one (a dungeon, an expedition, a residence):
  # `zone_data.instance` is set for those (Zone.HousingHooks.residence_id/1, Zone.GroupHooks).
  defp open_world?(state),
    do: get_in(state, [:zone_data, :instance]) == nil and Map.get(state, :housing) == nil

  # A player leaving the zone: the bars their auras show go (a suit's aura is not persistent, so it is
  # not carried from a zone, and its bar stands in the action bar's place), their ride's (the rocket bike's, the blimp's: the ride stays behind, and its
  # dismount is told only to the others), and their step bar, unless another source holds its slot now. Each slot
  # is hidden once: a suit under a ride has the ride's slot.
  defp bars_left(state, guid) do
    info = Map.get(state.player_info, guid) || %{}

    step =
      case info do
        %{step_bar: %{shortcut_set: slot}} -> if bar_occupied?(info, slot), do: [], else: [slot]
        _ -> []
      end

    slots = Enum.uniq(PlayerAuras.bar_slots(info) ++ Mounts.bar_slots(info) ++ step)
    deliver(state, guid, Enum.map(slots, &PlayerAuras.action_bar(guid, &1, 0)))
    state
  end

  # The bar shown in `slot`, whichever source shows it (the slot is nil for none). A ride's goes before an aura's
  # (a suit's), as `PlayerAuras` shows them in the VehicleBar.
  defp shown_bar_set(_info, nil), do: nil

  defp shown_bar_set(info, slot) do
    Mounts.ride_bar(info, slot) || Pets.shown_bar(info, slot) || PlayerAuras.shown_bar(info, slot) ||
      StepBars.shown_bar(info, slot)
  end

  # The client numbered the press of a button of the form bar of a quest step (Sylvan Test of Spirit's
  # vind bar, 23:24 on the 1.2.4 candidate: set 0, index 0 to 2) 0, the vehicle slot, when the server
  # showed that bar in the floating slot (7), where the press of a challenge's bar arrives as 7. The vind's bar stands in slot 0.
  # With no bar in the vehicle slot, a press numbered 0 is read against the floating bar.
  @vehicle_bar_slot 0
  @floating_bar_slot 7
  defp floating_for(_info, @vehicle_bar_slot), do: @floating_bar_slot
  defp floating_for(_info, _slot), do: nil

  # Another source holds bar slot `slot`: a pet's bar, an ActionBarSet aura's or a vehicle's.
  defp bar_occupied?(info, slot) do
    Pets.shown_bar(info, slot) != nil or PlayerAuras.shown_bar(info, slot) != nil or
      Mounts.ride_bar(info, slot) != nil
  end

  # The hand-in is stored, or could not be: only now the player has it and is told (Zone.PendingSaves).
  defp handed_in(state, guid, quest_id, by, before, answer) do
    state
    |> update_quests(guid, fn info ->
      case answer do
        {:ok, {after_, outbound}} -> {PlayerQuests.saved(info, before, after_), outbound}
        {:error, reason} -> PlayerQuests.not_saved(info, quest_id, reason, by)
      end
    end)
    |> step_bars(guid)
  end

  defp hold_cast(state, message) do
    PendingSaves.hold(state, elem(message, 1), fn state ->
      {:noreply, state} = handle_cast(message, state)
      state
    end)
  end

  # The caller waits for its answer meanwhile, as it would behind anything else in the zone's queue.
  defp hold_call(state, guid, message, from) do
    PendingSaves.hold(state, guid, fn state ->
      case handle_call(message, from, state) do
        {:reply, reply, state} ->
          GenServer.reply(from, reply)
          state

        {:noreply, state} ->
          state
      end
    end)
  end

  # Quest events that only need the player (see the quest_event casts).
  # Movement is by far the most frequent quest event and almost never changes anything: what a quest
  # change runs (`update_quests/3`) is run only when this step counted something, or when something
  # that chain reads has changed since it last ran (`settled?/4`).
  defp quest_event(state, guid, {:moved, position}) do
    with %{} = info <- Map.get(state.player_info, guid),
         %Entity{} = entity <- Map.get(state.entities, guid) do
      {moved, outbound} = PlayerQuests.moved(info, state.zone_id, position)

      cond do
        settled?(info, moved, entity, outbound) ->
          state = %{state | player_info: Map.put(state.player_info, guid, moved)}
          nudge_hidden(state, guid)

        # Looked at again when the save is over: what was worked out here is of the player before it.
        PendingSaves.saving?(state, guid) ->
          PendingSaves.hold(state, guid, &quest_event(&1, guid, {:moved, position}))

        true ->
          update_quests(state, guid, fn _info -> {moved, outbound} end)
      end
    else
      _ -> state
    end
  end

  defp quest_event(state, guid, {:zone_entered, world_zone_id}) do
    # The player unit's zone is the one the client reports (a unit that entered the world by a
    # teleport without a zone kept 0 until the next login: report 45's "zone 0").
    state =
      case Map.get(state.entities, guid) do
        %Entity{type: :player} = entity when world_zone_id > 0 ->
          put_in(state.entities[guid], %{entity | zone_id: world_zone_id})

        _ ->
          state
      end

    state
    |> BezgelorWorld.Zone.FallDamage.zone_entered(guid, world_zone_id)
    |> DuelHooks.zone_entered(guid, world_zone_id)
    |> ScriptHooks.zone_entered(guid, world_zone_id, &script_effect/2)
    |> ActivityHooks.zone_entered(guid, world_zone_id, &script_effect/2)
    |> PathHooks.zone_entered(guid)
    |> update_quests(guid, fn info, entity ->
      info = Map.put(info, :world_zone_id, world_zone_id)

      PlayerQuests.zone_entered(info, state.zone_id, world_zone_id, %{
        unit: player_unit(entity, info)
      })
    end)
    # (the log may not have changed: a form's own place is where the player stands, which the new area
    # has just moved)
    |> step_forms(guid)
    |> live_event_auras(guid)
    |> zone_auras(guid)
  end

  defp quest_event(state, guid, {:communicator, quest_id, engaged}),
    do: update_quests(state, guid, &PlayerQuests.communicator_action(&1, quest_id, engaged))

  # An inventory operation may also have equipped an item an objective asks for ("Equip the $(item=...)").
  defp quest_event(state, guid, {:items_changed, item_ids}) do
    update_quests(state, guid, fn info ->
      {info, out} = PlayerQuests.items_changed(info, item_ids)
      {info, equipped} = PlayerQuests.equipment_changed(info)
      {info, imbued} = PlayerQuests.imbuements_changed(info)
      {info, out ++ equipped ++ imbued}
    end)
  end

  defp quest_event(state, guid, {:account_item_taken, item_id}),
    do: update_quests(state, guid, &PlayerQuests.redeemed(&1, item_id))

  # The player bought `item_id` from the vendor unit it has open (VirtualCollect "Buy a bottle of ...").
  defp quest_event(state, guid, {:vendor_purchase, unit_id, item_id}) do
    with %Entity{} = entity <- state.entities[guid],
         creature_id when is_integer(creature_id) <- visible_creature_id(state, entity, unit_id) do
      update_quests(state, guid, fn info, _entity ->
        PlayerQuests.purchased(info, creature_id, item_id)
      end)
    else
      _ -> state
    end
  end

  # The unit that gave the player the quest just now counts for its step (`Quest.GiverCounts`). The accept does not name
  # the unit: it is the nearest giver of the quest in the reach of the client's dialog (6 m, `Quest.ClientActivation`,
  # and 2 m for a player who moved on since).
  @giver_reach 8.0
  defp count_giver(state, guid, quest_id, before) do
    accepted = QuestLog.state(:accepted)

    with true <- BezgelorWorld.Quest.GiverCounts.counts?(quest_id),
         true <- before != accepted and quest_state_of(state, guid, quest_id) == accepted,
         %Entity{position: position} <- state.entities[guid],
         [_ | _] = givers <-
           state.zone_creatures
           |> Creatures.in_range(position, @giver_reach, false, now())
           |> Enum.filter(&(quest_id in Relations.given_by(creature_id_of(&1) || 0))) do
      nearest = Enum.min_by(givers, &distance(&1.entity.position, position))
      use_unit(state, guid, nearest.entity.guid)
    else
      _ -> state
    end
  end

  defp quest_state_of(state, guid, quest_id) do
    case state.player_info[guid] do
      %{quests: %QuestLog{} = log} -> QuestLog.quest_state(log, quest_id)
      _ -> nil
    end
  end

  # Visibility range for quest givers/receivers and interactions (CreatureView).
  @quest_view_range 200.0

  # What quest checks need about a player: the creatures it can see (NexusForever
  # GetVisibleCreature) and the player as a spell unit (Prerequisite.tbl).
  defp quest_ctx(state, entity, info) do
    visible =
      state.zone_creatures
      |> Creatures.in_range(entity.position, @quest_view_range, true, now())
      |> Enum.reject(&kept_from?(state, entity.guid, &1.entity.guid))
      |> Enum.map(&creature_id_of/1)
      |> Enum.reject(&is_nil/1)

    # (Prerequisite types 117/118 read the public events the player is in.)
    unit =
      Map.merge(
        player_unit(entity, info),
        BezgelorWorld.Zone.PublicEvents.unit_view(state, entity.guid)
      )
      |> Map.merge(BezgelorWorld.Zone.PlayerChallenges.unit_view(state, entity.guid))
      |> Map.merge(BezgelorWorld.Zone.PlayerPaths.unit_view(info))
      |> Map.put(:creature_near?, creature_near_fun(state))

    %{visible_creatures: visible, unit: unit}
  end

  # A press of F on a node casts the gathering tool's own channel on it (`Harvest.tool_channel/4`, GitHub
  # #3226), as retail did: its pulses mine the node, which is gathered when it breaks (`Harvest.destroyed/4`).
  # The press is checked first (`Harvest.can_gather/4`), so one that would be refused casts nothing and says
  # why. A tradeskill without tools (farming) is gathered at once. An ore wurm, which is fought, keeps the
  # node's tradeskill spell (Spell4 451 Rocks, 453 Wood, 455 Artifact; a 2 s cast, 5 m), gathered when it
  # completes (`harvest_cast_done/3`).
  @harvest_cast_wait_ms 10_000

  defp start_harvest_cast(state, guid, unit_id, client_cast_id) do
    with %{spawn_def: spawn_def, entity: %Entity{} = node} <- Harvest.target(state, unit_id) do
      case Harvest.can_gather(state, guid, node, spawn_def) do
        {:ok, info} ->
          # A dug-in node may dig itself out and run instead (Zone.Creatures.maybe_scurry/3): then it is
          # fought, not pressed.
          {scurried?, zone_creatures} =
            Creatures.maybe_scurry(state.zone_creatures, node.guid, now())

          state = %{state | zone_creatures: zone_creatures}

          tool_channel = Harvest.tool_channel(state, guid, spawn_def, info)

          case info && Harvest.harvest_spell(info.tradeskill_id) do
            _ when scurried? ->
              state

            _ when is_integer(tool_channel) ->
              gather_with_tool(state, guid, unit_id, node.guid, tool_channel, client_cast_id)

            spell4_id when is_integer(spell4_id) ->
              request =
                ClientSideInteractions.request(
                  spell4_id,
                  unit_id,
                  client_cast_id,
                  state.zone_creatures
                )

              state
              |> update_caster(guid, &Caster.cast(&1, request, &2, now()))
              |> Map.update(
                :harvest_cast_unit,
                %{guid => {unit_id, now()}},
                &Map.put(&1, guid, {unit_id, now()})
              )
              |> pressed_node_stage(node)

            _ ->
              Harvest.used(state, guid, unit_id, &unit_activated/3)
          end

        {:error, reason} ->
          Harvest.press_refused(state, guid, node, reason)
      end
    else
      _ -> state
    end
  end

  # The tool's channel is another spell than the one the client made its object for (the companion's activate
  # spell), so it starts with ServerSpellStart, which draws the tool's animation; ServerSpellConfirmCast would
  # start the client's own object, and no tool. That object is dropped first: ServerSpellCastResult with result 0
  # takes it off the client's pending list without a message (WildStar64.exe 0x1405a5010 -> 0x140561ad0; the
  # failure display 0x1403a12a0 returns at once for 0). One channel at a time: a second press on the node goes on
  # with the one that runs, a press on another node ends it. The channel's own conditions hold, as for any press
  # of it (Spell4Conditions 7: not in combat).
  defp gather_with_tool(state, guid, unit_id, node_guid, spell4_id, client_cast_id) do
    if client_cast_id > 0 do
      pressed = %{spell4_id: unit_activate_spell(state, unit_id), client_cast_id: client_cast_id}
      refuse_cast(state, guid, pressed, @cast_result_ok)
    end

    request = %{
      spell4_id: spell4_id,
      target_id: node_guid,
      client_cast_id: client_cast_id,
      user_initiated: false,
      check_caster_state: true
    }

    case Caster.gathering(state.player_info[guid].caster) do
      ^node_guid ->
        state

      other ->
        state = if other, do: stop_gathering(state, guid), else: state
        update_caster(state, guid, &traced_cast(state, &1, request, &2, now()))
    end
  end

  defp stop_gathering(state, guid) do
    update_caster(state, guid, fn caster ->
      {caster, actions, _stopped} =
        Caster.interrupt_matching(
          caster,
          &BezgelorWorld.Harvest.Tools.tool_spell?(&1.id),
          @cast_result_spell_cancelled,
          guid
        )

      {caster, actions}
    end)
  end

  # A dug-in node pressed for gathering shows its next, smaller stone while the cast runs (retail: the
  # stone gets smaller once, then the node goes; BezgelorData.BurrowedNodes). One already hit down to a
  # stage keeps it.
  defp pressed_node_stage(state, %Entity{
         guid: node_guid,
         creature_id: creature_id,
         max_health: max
       }) do
    shown = get_in(state.zone_creatures.creatures, [node_guid, :node_display])

    case BezgelorData.BurrowedNodes.next_display(creature_id, max) do
      display when is_integer(display) and is_nil(shown) ->
        %{
          state
          | zone_creatures: Creatures.show_node_stage(state.zone_creatures, node_guid, display)
        }

      _ ->
        state
    end
  end

  # A node broken by damage counts as used (`unit_activated/3`). Any gathering cast the player had
  # waiting on this node is dropped first, or its completion would gather the node a second time.
  defp broken_credit(state, guid, unit_id) do
    state
    |> Map.update(:harvest_cast_unit, %{}, &Map.delete(&1, guid))
    |> unit_activated(guid, unit_id)
  end

  # A gathering cast ran to its end: the node is gathered now. Only for the press that started it
  # (`harvest_cast_unit`, kept for `@harvest_cast_wait_ms`), so the spell's own Activate effect on any
  # other unit, or a cast cancelled long ago, gathers nothing.
  defp harvest_cast_done(state, guid, unit_id) do
    case get_in(state, [:harvest_cast_unit, guid]) do
      nil ->
        state

      {cast_unit, started} ->
        state = Map.update!(state, :harvest_cast_unit, &Map.delete(&1, guid))

        if cast_unit == unit_id and now() - started <= @harvest_cast_wait_ms,
          do: Harvest.used(state, guid, cast_unit, &unit_activated/3),
          else: state
    end
  end

  # A cast on a unit that stays in view once used (`PlayerQuests.kept_when_used?/1`) is refused while the unit is spent for
  # the player (`PlayerQuests.unit_spent?/3`): a further cast on Corporal Maxog (5530) would show his panel again. A unit
  # that an unfinished step can still use is not spent: the Eldan Power Controller of "Terminated!" (5696) starts its fight
  # again after a lost one.
  defp spent_in_view?(state, guid, unit_id) do
    with %{} = info <- Map.get(state.player_info, guid),
         %{entity: %{creature_id: creature_id}} when is_integer(creature_id) <-
           Creatures.get(state.zone_creatures, unit_id, now()),
         true <- PlayerQuests.kept_when_used?(creature_id) do
      PlayerQuests.unit_spent?(info, creature_id, unit_key(state, unit_id, creature_id)) or
        burned?(info, creature_id, checklist_bit(state, unit_id))
    else
      _ -> false
    end
  end

  # Is the unit's checklist bit set for the player (`Quest.BurnedUnits`), in a quest that is accepted or achieved? The
  # record of its use lasts some minutes only.
  defp burned?(info, creature_id, bit),
    do: creature_id in BezgelorWorld.Quest.BurnedUnits.units() and PlayerQuests.checklist_shown?(info, creature_id, bit)

  defp refused_by_script?(state, guid, unit_id) do
    case Creatures.get(state.zone_creatures, unit_id, now()) do
      %{entity: %{creature_id: creature_id}} when is_integer(creature_id) ->
        ScriptHooks.use_refused?(state, guid, creature_id, unit_id)

      _ ->
        false
    end
  end

  # A unit a public event counts at every use (`each_use`: the artillery of Sterling Lake), pressed without what its
  # own prerequisite asks for (a Primal Water Core in hand). Other units still count such a press
  # (`ClientSideInteractions.activate_spells/2`): each of them is good for one.
  defp not_ready?(state, guid, unit_id) do
    with %{entity: %{creature_id: creature_id}} when is_integer(creature_id) <-
           Creatures.get(state.zone_creatures, unit_id, now()),
         objectives = ActivityHooks.crediting(state, guid, :activate, creature_id),
         [_ | _] <- BezgelorWorld.Zone.PublicEvents.each_use(state, objectives) do
      ClientSideInteractions.refused?(
        state.zone_creatures,
        unit_id,
        activator_unit(state, guid, unit_id)
      )
    else
      _ -> false
    end
  end

  defp unit_activate_spell(state, unit_id) do
    ClientSideInteractions.spell(state.zone_creatures, unit_id) ||
      ClientSideInteractions.any_spell(state.zone_creatures, unit_id) || 0
  end

  # A player can press again before the client removes a spent control.
  # Reject the activation before the spell starts or marks the unit busy.
  defp blocked_lab_spell(%{zone_id: 2173} = state, guid, unit_id) do
    alias BezgelorWorld.Scripts.OpeningDoors

    with %{entity: %{creature_id: id}} <- Creatures.get(state.zone_creatures, unit_id, now()),
         %{state: runs} when is_map(runs) <-
           BezgelorWorld.Zone.Scripts.get(ScriptHooks.scripts(state), {:map, OpeningDoors, nil}),
         true <- OpeningDoors.Controls.blocked?(runs, guid, id, unit_id) do
      ClientSideInteractions.spell(state.zone_creatures, unit_id) ||
        ClientSideInteractions.any_spell(state.zone_creatures, unit_id) || 0
    else
      _ -> nil
    end
  end

  defp blocked_lab_spell(_state, _guid, _unit_id), do: nil

  # Fuel Control Panel 19232's AnimState prerequisite 6683 disables its press for
  # The Big Bang once objective 6691 has this panel's bit set. Enforce the same
  # per-player check before starting 38392, which can otherwise proxy the blast
  # again even though the checklist already prevents another objective credit.
  defp big_bang_panel_spent?(state, guid, unit_id) do
    with %{entity: %{creature_id: 19_232}} <- Creatures.get(state.zone_creatures, unit_id, now()),
         %QuestLog{quests: %{4812 => %{state: quest_state} = quest}} <-
           get_in(state.player_info, [guid, :quests]),
         true <- quest_state in [QuestLog.state(:accepted), QuestLog.state(:achieved)],
         {:ok, %{objectives: [%{id: 6691} = objective | _]}} <-
           BezgelorWorld.Quest.Info.get(4812) do
      QuestLog.checklist_bit?(quest, objective, 0, checklist_bit(state, unit_id))
    else
      _ -> false
    end
  end

  # Is the unit busy (SetBusy) with someone `guid` has to wait for? A groupmate's use holds nobody of the
  # group back (#1425), except at a unit that counts for a running public event objective: that count is
  # the group's, not each member's, so there everyone waits.
  defp held_by_other?(state, guid, unit_id) do
    Creatures.busy?(state.zone_creatures, unit_id, guid) and
      (not GroupHooks.mates?(state, guid, Creatures.busy_by(state.zone_creatures, unit_id)) or
         counts_for_event?(state, unit_id))
  end

  defp counts_for_event?(state, unit_id) do
    with %{} = creature <- Creatures.get(state.zone_creatures, unit_id, now()),
         creature_id when is_integer(creature_id) <- creature_id_of(creature) do
      BezgelorWorld.Zone.PublicEvents.crediting(state, :activate, creature_id) != []
    else
      _ -> false
    end
  end

  defp hidden_datacube?(%{datacube_gates: gates} = state, guid, unit_id)
       when is_map_key(gates, unit_id),
       do: gated?(state.player_info[guid] || %{}, unit_id)

  defp hidden_datacube?(_state, _guid, _unit_id), do: false

  defp activate_unit_cast(state, guid, unit_id, client_cast_id) do
    cond do
      harvest_node?(state, unit_id) ->
        {:noreply, start_harvest_cast(state, guid, unit_id, client_cast_id)}

      true ->
        unit = activator_unit(state, guid, unit_id)

        case ClientSideInteractions.spell(state.zone_creatures, unit_id, unit) do
          nil ->
            case ClientSideInteractions.any_spell(state.zone_creatures, unit_id, unit) do
              nil ->
                {:noreply,
                 state
                 |> unit_activated(guid, unit_id)
                 |> BezgelorWorld.Zone.Harvest.used(guid, unit_id)}

              spell4_id ->
                request =
                  ClientSideInteractions.request(
                    spell4_id,
                    unit_id,
                    client_cast_id,
                    state.zone_creatures
                  )

                {:noreply, update_caster(state, guid, &Caster.cast(&1, request, &2, now()))}
            end

          spell4_id ->
            request =
              ClientSideInteractions.request(
                spell4_id,
                unit_id,
                client_cast_id,
                state.zone_creatures
              )

            {:noreply, update_caster(state, guid, &Caster.cast(&1, request, &2, now()))}
        end
    end
  end

  # The player as the spell unit the activate spell's prerequisite is read on, or nil.
  # Built only for a unit with a slot prerequisite to read.
  defp activator_unit(state, guid, unit_id) do
    with true <- ClientSideInteractions.gated?(state.zone_creatures, unit_id),
         %{ghost: nil} = info <- Map.get(state.player_info, guid),
         %Entity{} = entity <- Map.get(state.entities, guid) do
      spell_unit(state, entity, info)
    else
      _ -> nil
    end
  end

  # The activation of a unit counts: the unit's activate spell succeeded on it (the Caster's
  # `{:unit_activated, ...}` from the spell's Activate effect; a ClientSideInteraction answered
  # yes is the same spell succeeding), or the unit has no activate spell. Lore, quests, paths,
  # activities, scripts.
  defp unit_activated(state, guid, unit_id, hide_delay \\ 0) do
    # The player's collection can change while an activation is casting.
    if hidden_datacube?(state, guid, unit_id),
      do: state,
      else: apply_activation(state, guid, unit_id, hide_delay)
  end

  defp apply_activation(state, guid, unit_id, hide_delay) do
    log_activation(state, guid, unit_id)
    quests = quests_before_use(state, guid)
    state = used_look(state, guid, unit_id, hide_delay)
    state = harvest_cast_done(state, guid, unit_id)
    state = LoreHooks.activated(state, guid, unit_id, :cast)

    activated = fn credit ->
      fn info, entity ->
        case visible_creature_id(state, entity, unit_id) do
          nil -> {info, []}
          creature_id -> credit.(info, creature_id)
        end
      end
    end

    bit = checklist_bit(state, unit_id)

    state
    |> update_quests(
      guid,
      activated.(fn info, creature_id ->
        # An open Marauder Cage stays visible even after its usual used-unit timer expires, and so does what burns.
        if (TremorRidgeCages.cage?(state.zone_id, creature_id) and
              TremorRidgeCages.checked?(info.quests, creature_id, bit)) or burned?(info, creature_id, bit) do
          {info, []}
        else
          PlayerQuests.activated(
            info,
            creature_id,
            unit_key(state, unit_id, creature_id),
            bit,
            unit_id
          )
        end
      end),
      &release_tremor_ridge_captive(&1, guid, unit_id, bit, &2, &3)
    )
    # A home's quest step (Commercial Caroling, Trick or Treat): the home the prop stands in counts it
    # (`PlayerQuests.residence_acted/3`), not the prop's use, which `PlayerQuests.activated/5` leaves
    # out for such a step (`ObjectiveRules.matches?/3`).
    |> credit_residence_step(guid, unit_id)
    # Paths: Demolition / Rescue / ActivateChecklist missions. This is the credit for
    # units with an activate spell; spell-less units get it in plain_activation_credit.
    |> update_quests(
      guid,
      activated.(&PlayerPaths.activated(&1, &2, unit_key(state, unit_id, &2), bit))
    )
    |> activity_used(guid, :activate, unit_id)
    |> challenge_given(guid, unit_id)
    |> virtual_item_drops(guid, unit_id)
    |> ScriptHooks.unit_used(guid, :activate, unit_id, &script_effect/2)
    |> lift_control_used(unit_id)
    # (After the scripts: a unit its script set casting, such as an armed mine going off, stays.)
    |> hide_after_activation(guid, unit_id, hide_delay)
    |> spent_for_group(guid, unit_id, hide_delay)
    # Check visibility before standing credit so the bowl stays visible as it does on walk-in.
    |> credit_lit_flames(guid, unit_id, quests)
    |> BezgelorWorld.Zone.HousingExit.used(guid, unit_id)
    |> BezgelorWorld.Zone.HousingDoors.used(guid, unit_id)
    |> BezgelorWorld.Zone.HousingProps.used(unit_id)
    |> path_unit(guid, unit_id)
    |> portal_cast(guid, unit_id)
    |> BezgelorWorld.Zone.OreWurms.tunnel_used(guid, unit_id)
    |> BezgelorWorld.Zone.RelicLabs.teleporter_used(guid, unit_id)
    |> exit_unit_activated(guid, unit_id, quests)
    |> twin_vehicle_used(guid, unit_id, quests)
    |> discovery_uncovered(guid, unit_id)
    |> tag_auras(guid, unit_id, quests)
    |> discovery_stash_opened(guid, unit_id)
  end

  # The home whose placed prop the player used (BezgelorWorld.Quest.ResidenceSteps): a residence's
  # active prop carries `spawn_def.housing` (`Zone.HousingProps`), and the house it stands in is the
  # residence the zone instance runs. A prop outside a residence instance (a GM's test spawn) credits
  # the home it names, or, with none, the unit itself as a plain one.
  defp credit_residence_step(state, guid, unit_id) do
    with %Entity{} = entity <- state.entities[guid],
         creature_id when is_integer(creature_id) <- visible_creature_id(state, entity, unit_id),
         true <- BezgelorWorld.Quest.ResidenceSteps.prop?(creature_id),
         residence when is_map(residence) or is_nil(residence) <- residence_of(state, unit_id) do
      update_quests(state, guid, fn info, _entity ->
        PlayerQuests.residence_acted(info, creature_id, residence)
      end)
    else
      _ -> state
    end
  end

  defp residence_of(state, unit_id) do
    case get_in(state, [:housing, :residence]) do
      %{id: _} = residence ->
        residence

      _ ->
        case get_in(state, [:zone_creatures, :creatures, unit_id, :spawn_def, :housing]) do
          %{residence_id: id} when is_integer(id) -> %{id: id}
          _ -> nil
        end
    end
  end

  # A panel that moves a lift (Zone.Lifts, a record's `controls`): the Elder Vault's Platform Control Panel.
  defp lift_control_used(state, unit_id) do
    case creature_id_of(Creatures.get(state.zone_creatures, unit_id, now())) do
      nil -> state
      creature_id -> Lifts.control_used(state, creature_id, now())
    end
  end

  # The quest update opens this client's cage. Play the co-located captive's escape before its
  # new quest visibility gate takes effect. Neither the move nor the gate changes the shared NPC.
  defp release_tremor_ridge_captive(state, guid, cage, bit, old_log, new_log) do
    with %{entity: %{creature_id: creature_id, rotation: rotation}} <-
           state.zone_creatures.creatures[cage],
         true <- TremorRidgeCages.cage?(state.zone_id, creature_id),
         false <- TremorRidgeCages.checked?(old_log, creature_id, bit),
         true <- TremorRidgeCages.checked?(new_log, creature_id, bit),
         captive when is_integer(captive) <-
           TremorRidgeCages.captive(state.tremor_ridge_captives, creature_id, bit),
         %{entity: %{position: position}} <- state.zone_creatures.creatures[captive] do
      {packet, duration} = TremorRidgeCages.escape(captive, position, rotation)
      escape = make_ref()
      info = state.player_info[guid]
      escapes = Map.put(Map.get(info, :tremor_ridge_escapes, %{}), captive, escape)

      Connection.send_packet(info.connection, :server_entity_command, packet)
      Process.send_after(self(), {:tremor_ridge_escape, guid, captive, escape}, duration)

      put_in(state.player_info[guid], Map.put(info, :tremor_ridge_escapes, escapes))
    else
      _ -> state
    end
  end

  # A quest unit that puts the player under a spell when it is used (Quest.TagAuras; for example the AI
  # Module Generator of Quarantine 5646 and Spell4 30972): the player casts the spell on itself, as a
  # script's `{:apply_aura, player, spell}` does. `quests`: the log before the use.
  defp tag_auras(state, guid, unit_id, quests) do
    with %Entity{} = entity <- state.entities[guid],
         creature_id when is_integer(creature_id) <- visible_creature_id(state, entity, unit_id),
         [_ | _] = spells <- BezgelorWorld.Quest.TagAuras.for_activation(creature_id, quests) do
      Enum.reduce(spells, state, fn spell4_id, state ->
        script_effect(
          state,
          {:player_cast, guid, %{spell4_id: spell4_id, target_id: guid, user_initiated: false}}
        )
      end)
    else
      _ -> state
    end
  end

  # The virtual items the used unit drops for the player to loot: the quest's (PlayerQuests.virtual_drops/2:
  # the Clothesline's Pantaloons of "So, Ye Wanna Be a Pirate") and the event's
  # (Zone.PublicEvents.virtual_yields/3: a VirtualCollect or VirtualItemDeposit objective's unit), and,
  # when the unit is a virtual item depot, the deposit of what the player holds
  # (Zone.PublicEvents.virtual_deposited/4). The pickups go through Zone.Loot.virtual_dropped/4, the
  # deposit does not depend on them (a depot that drops nothing still takes a deposit).
  defp virtual_item_drops(state, guid, unit_id) do
    with %Entity{} = entity <- state.entities[guid],
         %{} = info <- state.player_info[guid],
         creature_id when is_integer(creature_id) <- visible_creature_id(state, entity, unit_id) do
      state
      |> virtual_item_pickups(guid, info, creature_id, unit_id)
      |> BezgelorWorld.Zone.PublicEvents.virtual_deposited(guid, creature_id, &script_effect/2)
    else
      _ -> state
    end
  end

  # The deposit of a depot creature the player interacts with (`ClientEntityInteraction`), not only one
  # they activate: either use of the depot takes what the player holds.
  #
  # A depot is used by one path and one only, so it cannot be deposited twice: an activation with an
  # activate spell arrives through `virtual_item_drops/3` (`apply_activation/4`), a plain activation
  # and an interaction through this function (`:use_unit, :plain` and `:entity_interact`).
  defp virtual_item_deposited(state, guid, unit_id) do
    with %Entity{} = entity <- state.entities[guid],
         creature_id when is_integer(creature_id) <- visible_creature_id(state, entity, unit_id) do
      BezgelorWorld.Zone.PublicEvents.virtual_deposited(
        state,
        guid,
        creature_id,
        &script_effect/2
      )
    else
      _ -> state
    end
  end

  defp virtual_item_pickups(state, guid, info, creature_id, unit_id) do
    with %{entity: %Entity{} = unit} <- Creatures.get(state.zone_creatures, unit_id, now()) do
      state
      |> virtual_pickups(guid, unit, PlayerQuests.virtual_drops(info, creature_id), :quest)
      |> use_drops(guid, info, unit, unit_key(state, unit_id, creature_id))
      |> virtual_pickups(
        guid,
        unit,
        BezgelorWorld.Zone.PublicEvents.virtual_yields(state, creature_id),
        :event
      )
    else
      _ -> state
    end
  end

  # The bag a used quest object leaves (PlayerQuests.use_drops/3: the crates of "Frozen Dinners"), as a kill leaves its
  # own; the use is recorded, so the object goes from the player's view until it is back.
  defp use_drops(state, guid, info, %Entity{creature_id: creature_id} = unit, key) do
    case PlayerQuests.use_drops(info, creature_id, key) do
      [] ->
        state

      bags ->
        state
        |> update_quests(guid, &PlayerQuests.use_dropped(&1, creature_id, key))
        |> Loot.virtual_killed(guid, unit, bags)
    end
  end

  defp virtual_pickups(state, _guid, _unit, [], _source), do: state

  defp virtual_pickups(state, guid, unit, ids, source),
    do: Loot.virtual_dropped(state, guid, unit, ids, source)

  # A discovery indicator uncovered (Zone.Discoveries, bez-wb66): a Discovery Stash for the player
  # to open, and path XP for an Explorer; once per indicator per player. `state.discovery_stashes`
  # keeps each stash's owner and tier until it is opened or its time is up.
  defp discovery_uncovered(state, guid, unit_id) do
    with %{} = info <- state.player_info[guid],
         %{entity: %Entity{position: position} = indicator} = creature <-
           Creatures.get(state.zone_creatures, unit_id, now()),
         creature_id when is_integer(creature_id) <- creature_id_of(creature),
         tier when is_integer(tier) <- Discoveries.tier(creature_id),
         false <- uncovered?(state, guid, unit_id) do
      character = Map.get(info, :character) || %{}
      {yaw, _, _} = indicator.rotation || {0.0, 0.0, 0.0}
      # (What is no longer spent goes from the record, every player's: `Discoveries.prune/2`.)
      record = Discoveries.uncover(uncovered(state, guid), unit_id, now())
      by_player = Discoveries.prune(Map.get(state, :uncovered_discoveries), now())
      by_player = Map.put(by_player, guid, record)
      state = Map.put(state, :uncovered_discoveries, by_player)

      # The stash is the uncovering player's alone (`only_for`): no other player is sent it.
      {state, stash} =
        ScriptHooks.spawn_unit(
          state,
          Discoveries.stash(Map.get(character, :level)),
          position,
          %{yaw: yaw, entity_type: Discoveries.entity_type(), only_for: guid},
          &script_effect/2
        )

      Logger.info(
        "[Discovery] #{Map.get(character, :name) || guid} uncovers a tier #{tier} discovery (unit #{unit_id}): stash #{inspect(stash)}"
      )

      state =
        if stash do
          Process.send_after(self(), {:discovery_stash_expired, stash}, Discoveries.chest_ms())
          stashes = Map.get(state, :discovery_stashes, %{})
          Map.put(state, :discovery_stashes, Map.put(stashes, stash, %{owner: guid, tier: tier}))
        else
          state
        end

      state =
        if Discoveries.explorer?(Map.get(character, :active_path)),
          do: update_quests(state, guid, &PlayerPaths.add_xp(&1, Discoveries.path_xp(tier))),
          else: state

      # Spent for the player: out of their view as the stash appears (`unit_done?/4`).
      hide_spent_unit(state, guid, unit_id)
    else
      _ -> state
    end
  end

  # The indicators each character uncovered (Zone.Discoveries), `%{unit_id => expires_at}` by player
  # guid: the character's, so the record outlasts a logout or a trip to another zone.
  defp uncovered(state, guid), do: Map.get(Map.get(state, :uncovered_discoveries, %{}), guid)

  defp uncovered?(state, guid, unit_id),
    do: Discoveries.uncovered?(uncovered(state, guid), unit_id, now())

  # A player who comes back while indicators they uncovered are still spent: those are out of
  # their view from the start (the zone entry sync reads `hidden_units`), and looked at again when
  # their hour is up (`refresh_hidden/2`).
  defp hide_uncovered(info, state, guid) do
    t = now()
    spent = for {unit_id, at} <- uncovered(state, guid) || %{}, at > t, do: {unit_id, at - t}

    Enum.each(spent, fn {_, left} ->
      Process.send_after(self(), {:recheck_hidden, guid}, left + 100)
    end)

    Map.put(info, :hidden_units, MapSet.new(spent, &elem(&1, 0)))
  end

  # A Discovery Stash opened ("Opening Chest" succeeded on it): the player who uncovered it gets their
  # loot, dropped at it as a creature's is, and the stash goes. Another player's opening gives nothing.
  defp discovery_stash_opened(state, guid, unit_id) do
    with %{owner: ^guid, tier: tier} <- Map.get(Map.get(state, :discovery_stashes, %{}), unit_id),
         %{} = info <- state.player_info[guid],
         %{entity: %Entity{} = stash} <- Creatures.get(state.zone_creatures, unit_id, now()) do
      character = Map.get(info, :character) || %{}

      drops =
        Discoveries.roll(
          tier,
          Map.get(character, :level) || 1,
          BezgelorWorld.Loot.Roller.looter(character)
        )

      Logger.info(
        "[Discovery] #{Map.get(character, :name) || guid} opens stash #{unit_id}: #{length(drops)} drops"
      )

      state
      |> Loot.harvested(guid, stash, drops)
      |> remove_discovery_stash(unit_id)
    else
      _ -> state
    end
  end

  defp remove_discovery_stash(state, stash) do
    case Map.pop(Map.get(state, :discovery_stashes, %{}), stash) do
      {nil, _} ->
        state

      {_, stashes} ->
        state
        |> Map.put(:discovery_stashes, stashes)
        |> ScriptHooks.despawn_unit(stash, &script_effect/2)
    end
  end

  # A quest step that moves the player where nothing in the client data does
  # (BezgelorWorld.ObjectiveTeleports, bez-8ta3): its objective completed. A map script may keep the
  # player for a cinematic first and send them on itself (`{:objective_teleport, ...}`).
  defp objective_teleports(state, _guid, same, same), do: state

  defp objective_teleports(state, guid, old_log, new_log) do
    old_log
    |> ObjectiveTeleports.completed(new_log)
    |> Enum.reduce(state, fn entry, state ->
      case ScriptHooks.objective_teleport(state, guid, entry.objective, &script_effect/2) do
        {:leave, state} -> carry_to(state, guid, entry)
        {:held, state} -> state
      end
    end)
  end

  # The player's quest log as the use found it: an exit unit's move is decided on it, not on the
  # log the use's own credit left (a step this use did moves the player by itself; one done before
  # leaves the unit's exit for anyone, ObjectiveTeleports.exit_unit/2).
  defp quests_before_use(state, guid), do: get_in(state.player_info, [guid, :quests])

  # An exit unit (the Portal to Celestion) used while its quest is in the log (`quests`: the log
  # before the use).
  defp exit_unit_activated(state, guid, unit_id, quests) do
    with %{} = info <- state.player_info[guid],
         # (a portal the player has yet to open)
         false <- MapSet.member?(Map.get(info, :gated_units, MapSet.new()), unit_id),
         creature when not is_nil(creature) <- Creatures.get(state.zone_creatures, unit_id, now()),
         creature_id when is_integer(creature_id) <- creature_id_of(creature),
         %{} = entry <-
           ObjectiveTeleports.placed(creature_id, state.zone_id, creature.entity.position) ||
             ObjectiveTeleports.exit_unit(creature_id, quests),
         # (an agent strikes the player down first: the script takes them to the entry's place)
         false <- BezgelorWorld.Scripts.AvrasLair.agent?(creature_id),
         false <- BezgelorWorld.Zone.PlayerChallenges.active?(state, guid, entry.challenge) do
      faction = Map.get(info[:character] || %{}, :faction_id)

      state
      |> BezgelorWorld.Zone.PlayerChallenges.by_door(guid, entry.challenge)
      |> carry_to(guid, ObjectiveTeleports.for_faction(entry, faction))
    else
      _ -> state
    end
  end

  # An exit unit with no activate spell but an activation prompt (the Prosperity Caverns 'Tunnel',
  # Creature2 45987): the client uses it with ClientActivateUnit, so its move runs here. A unit with
  # an activate spell moves the player from exit_unit_activated/3 on its cast, never twice. An Explorer door's
  # entrance without a prompt (the hatch 23183) gets the path's own click: it does what walking in does.
  defp plain_exit_unit(state, guid, unit_id, quests) do
    with %Entity{} = entity <- state.entities[guid],
         creature_id when is_integer(creature_id) <- visible_creature_id(state, entity, unit_id),
         true <-
           BezgelorWorld.Quest.ObjectiveRules.spell_less?(creature_id) or
             (BezgelorWorld.Path.Explorer.entrance?(creature_id) and PortalPads.walk_in_door?(creature_id)) do
      exit_unit_activated(state, guid, unit_id, quests)
    else
      _ -> state
    end
  end

  defp carry_to(state, guid, entry) do
    case state.player_info[guid] do
      %{connection: connection} = info when is_pid(connection) ->
        name = Map.get(info[:character] || %{}, :name) || guid

        key =
          if entry.creature, do: "unit #{entry.creature}", else: "objective #{entry.objective}"

        Logger.info(
          "[Teleport] #{name}: #{key} of quest #{entry.quest} moves them to world #{entry.to.world_id} (#{entry.label})"
        )

        send(connection, {:teleport_to, Map.put(entry.to, :source, :objective)})

        # The player is on its way: a pad the same movement update reached (checked after the
        # quests) is disarmed, as at an arrival, instead of moving the player a second time. Enter
        # the Station's move (9206) fires at the edge of its 15 m area, the Star-Comm surface pad
        # 4 m from the same marker. Later updates are the connection's: it ignores the client's
        # movement until the client acknowledges the move.
        state |> TeleporterHooks.arrived(guid) |> PortalPads.arrived(guid)

      _ ->
        state
    end
  end

  # The same for a unit used with its activate spell: where that spell teleports by itself (Farside's six
  # ships, Creature2 43985 among them) it is the whole trip. The portal would be used from where the player
  # landed, out of reach, and answer a good trip with "instance not found".
  defp portal_cast(state, guid, unit_id) do
    creature_id = creature_id_of(Creatures.get(state.zone_creatures, unit_id, now()))

    if is_integer(creature_id) and ObjectiveTeleports.teleport_spell?(creature_id),
      do: state,
      else: portal_activated(state, guid, unit_id)
  end

  # A clickable instance portal (InstancePortal type 1 or 3) the player used, with its activate
  # spell or without one: the connection takes the player through (Zone.PortalPads.activated/6).
  defp portal_activated(state, guid, unit_id) do
    with %Entity{} = entity <- state.entities[guid],
         %{entity: %{position: position}} = creature <-
           Creatures.get(state.zone_creatures, unit_id, now()),
         creature_id when is_integer(creature_id) <- creature_id_of(creature) do
      PortalPads.activated(state, guid, unit_id, creature_id, position, entity.position)
    else
      _ -> state
    end
  end

  # A player whose movement went through a pass-through unit (inert scenery
  # that an objective says to move through; `ObjectiveRules.pass_through_unit?/1`)
  # passed through it: "Jump through stasis fields to free the Dominion
  # soldiers" (8855, the soldiers 47687/47688 inside Exile Stasis Fields 47684),
  # "Jump through Primal Manifestations" (10520/10523) are the client's mechanic:
  # the client sends no message for it, so the movement between two position
  # updates is checked against the unit's trigger, a column or a sphere
  # (`inert_unit_trigger/1`, `Zone.PassThrough`, player report 60). Credited like
  # an activation, once per unit per player (bez-6t8;
  # a designed reading, docs/design/designed-values.md, Quests). Other inert
  # units (emote targets, tour guides, escorts, combatants with no auto attack)
  # are not credited by coming near them (bez-ie6), but for the few units whose
  # step is done by coming up to them (`ObjectiveRules.approach_radius/1`: the
  # brawling Cadet Catian of "Vigilance", 11553), whose column has that radius.
  defp inert_units_moved(state, guid, from, to) do
    # Cheap exit: most zones have no inert scenery at all.
    if Map.get(state, :inert_units) in [nil, []],
      do: state,
      else: inert_units_credit(state, guid, from, to)
  end

  @algoroc_loftite_crystal 13_120

  defp inert_units_credit(state, guid, from, to) do
    state = with_inert_unit_squares(state)
    # A unit hidden from the player is spent for them: nothing to credit (bez-g3x).
    hidden = get_in(state.player_info, [guid, :hidden_units]) || MapSet.new()

    # Only the units near the movement can be crossed (`PassThrough.near/4`); the rest of the zone's
    # are left out before any test.
    state
    |> Map.get(:inert_unit_squares)
    |> PassThrough.near(state.inert_units, from, to)
    |> Enum.filter(fn {unit_position, {unit_id, creature_id, trigger}} ->
      # After the crossing test, which is cheap and false for nearly every unit at every step.
      not PrimalLifeEnergy.anomaly?(creature_id) and
        not MapSet.member?(hidden, unit_id) and
        touch_open?(creature_id) and
        stand_in_open?(state, guid, creature_id) and
        crossed_inert_unit?(
          state,
          unit_id,
          unit_position,
          trigger,
          from,
          to
        ) and
        touch_credited?(state, guid, unit_id, creature_id) and
        not inert_unit_spent?(state, guid, unit_id, creature_id)
    end)
    |> Enum.reduce(state, fn {unit_position, {unit_id, creature_id, _}}, state ->
      state =
        state
        |> used_look(guid, unit_id, burst_ms(creature_id))
        |> update_quests(
          guid,
          &PlayerQuests.activated(
            &1,
            creature_id,
            unit_key(state, unit_id, creature_id),
            checklist_bit(state, unit_id),
            unit_id
          )
        )
        |> update_quests(
          guid,
          &PlayerPaths.activated(
            &1,
            creature_id,
            unit_key(state, unit_id, creature_id),
            checklist_bit(state, unit_id)
          )
        )
        |> touched(guid, unit_id, creature_id)
        |> pass_through_activity(guid, unit_id)

      cond do
        # A unit taken by touch (`PassThrough.taken_by_touch?/1`) is taken for everybody. The
        # crystal grants its boost before this step. Consume the spawn after quest and
        # challenge credit so another movement packet cannot collect the same fragment.
        PassThrough.taken_by_touch?(creature_id) ->
          state = apply_state_action(state, guid, {:despawn_unit, unit_id, 0})

          # A plushie is taken for good (an instance's unit does not come back): no later step looks at it.
          if PassThrough.gated?(creature_id), do: PassThrough.drop(state, unit_id), else: state

        unit_done?(state, guid, unit_id, creature_id) ->
          Logger.debug(
            "[Quest] #{guid} passed through the inert unit #{unit_id} (creature #{creature_id}): spent"
          )

          passed_unit_spent(state, guid, unit_position, unit_id, creature_id)

        true ->
          no_used_look(state, guid, unit_id)
      end
    end)
  end

  # A creature (`Creatures.get/3`, or nil) that is taken by touch alone: a press of it counts for nothing.
  defp touch_only_unit?(%{entity: %{creature_id: creature_id}}) when is_integer(creature_id),
    do: PassThrough.touch_only?(creature_id)

  defp touch_only_unit?(_creature), do: false

  # The scripts hear a touch of a unit taken only by touch (`on_activate(player, unit, :touch, ctx)`): the
  # Golden Plushie renews the gravity device's effect on the player who takes it.
  defp touched(state, guid, unit_id, creature_id) do
    if PassThrough.touch_only?(creature_id),
      do: ScriptHooks.unit_used(state, guid, :touch, unit_id, &script_effect/2),
      else: state
  end

  # A unit taken by touch that is `PassThrough.gated?/1` counts only while a public event objective
  # or a challenge credits it for the player (the Golden Plushies of the Bargain Basement, while
  # their count is open), or an open step of their quests (the Aquaplasm Sample of "Aqua Hysteria"); every other
  # unit is not asked.
  defp touch_credited?(state, guid, unit_id, creature_id) do
    not PassThrough.gated?(creature_id) or
      ActivityHooks.crediting(state, guid, :activate, creature_id) != [] or
      PlayerQuests.unit_usable?(state.player_info[guid], creature_id, unit_key(state, unit_id, creature_id))
  end

  # The square index of the zone's pass-through units (`PassThrough.index/1`), built with the list at load.
  # A zone with none, or with one built from another list (a zone started by code from before the index and
  # kept running through a code load), builds it at its first step instead.
  defp with_inert_unit_squares(%{inert_units: units} = state) do
    case Map.get(state, :inert_unit_squares) do
      %{units: ^units} -> state
      _ -> Map.put(state, :inert_unit_squares, PassThrough.index(units))
    end
  end

  # A unit with nothing left to credit for the player (`unit_done?/4`: its quest, path and public
  # event records are spent and no open step wants it) or one already despawned is never credited
  # again by a movement packet crossing it. The Algoroc Loftite Crystal's removal waits for its own
  # casts (`despawn_after_casts/4`), and a packet crossing it again in that window gave a second
  # Pure Loftite Fragment (GitHub #928).
  defp inert_unit_spent?(state, guid, unit_id, creature_id) do
    unit_done?(state, guid, unit_id, creature_id) or
      case Creatures.get(state.zone_creatures, unit_id, now()) do
        %{} = creature -> Map.get(creature, :despawned, false)
        # Gone from the zone (a despawn with no respawn): nothing left to credit.
        nil -> true
      end
  end

  # Sylvan Test of Heart (7025, `Quest.PrimalLifeEnergy`; invented, needs confirmation): moving through a
  # Primal Life Anomaly puts the energy (Spell4 36774) on the player and does the collection step, every
  # time while the quest wants energy, as the anomaly is never spent; standing at the roots with it delivers
  # it, once, and it is gone.
  defp primal_energy_moved(state, guid, from, to) do
    case Map.get(state.player_info, guid) do
      %{} = info ->
        if PrimalLifeEnergy.wanted?(Map.get(info, :quests)),
          do:
            state |> primal_energy_collected(guid, from, to) |> primal_energy_delivered(guid, to),
          else: state

      _ ->
        state
    end
  end

  defp primal_energy_collected(state, guid, from, to) do
    crossed? =
      Enum.any?(Map.get(state, :inert_units) || [], fn {position, {unit_id, creature_id, trigger}} ->
        PrimalLifeEnergy.anomaly?(creature_id) and
          crossed_inert_unit?(state, unit_id, position, trigger, from, to)
      end)

    if crossed? do
      Logger.debug("[Quest] #{guid} collected Primal Life Energy")

      state
      |> primal_energy_cast(guid)
      |> update_quests(guid, &PlayerQuests.energy_collected/1)
    else
      state
    end
  end

  # Not while the player holds it: every step inside an anomaly would cast it again, the global cooldown
  # holds such a cast back, and one that lands after the delivery is energy nobody collected.
  defp primal_energy_cast(state, guid) do
    if PrimalLifeEnergy.carrying?(state.player_info[guid]),
      do: state,
      else:
        cast_for(
          state,
          guid,
          %{spell4_id: PrimalLifeEnergy.energy(), target_id: guid, user_initiated: false},
          now()
        )
  end

  defp primal_energy_delivered(state, guid, position) do
    with %{} = info <- Map.get(state.player_info, guid),
         true <- PrimalLifeEnergy.carrying?(info),
         true <- PrimalLifeEnergy.at_roots?(state.zone_id, position) do
      Logger.debug("[Quest] #{guid} delivered Primal Life Energy")

      state
      |> change_player_auras(
        guid,
        &PlayerAuras.remove(&1, guid, {:spell4, PrimalLifeEnergy.energy()}, :consumed)
      )
      |> update_quests(guid, &PlayerQuests.energy_delivered/1)
    else
      _ -> state
    end
  end

  defp crossed_inert_unit?(state, unit_id, position, {:sphere, radius}, from, to) do
    SpeedPads.crossed_sphere?(PassThrough.movement_start(from, to), to, position, radius) and
      case Creatures.get(state.zone_creatures, unit_id, now()) do
        %{ai: ai} = creature -> not Map.get(creature, :despawned, false) and not AI.dead?(ai)
        nil -> false
      end
  end

  defp crossed_inert_unit?(_state, _unit_id, position, {radius, height}, from, to),
    do: PassThrough.crossed?(from, to, position, radius, height)

  # The player's running challenges and public events count a unit passed through as a use of it
  # (Loftite Collector 40: its crystals are collected by jumping through them; `activity_used/4`
  # keeps the once-per-unit rule).
  defp pass_through_activity(state, guid, unit_id) do
    activity_used(state, guid, :activate, unit_id)
  end

  # bez-jcf (player report 44, "the NPCs don't animate ... they still appear trapped"): a
  # unit the player has just used up by passing through it goes, as an activated unit
  # does (`hide_spent_unit/3`). A scenery object (`ObjectiveRules.scenery_object?/1`: a
  # Whimfiber of "Out on a Whim", the Protective Weaves of 9073) goes at once. A quest
  # target that is not one but has scenery objects at its own spot is their captive: the
  # Dominion Soldiers 47687/47688 of "Stasis, Interrupted" (8855/8856) each float 3-6 m
  # above an Exile Stasis Field projector (47684) inside an Exile Abduction Beam (47714,
  # Creature2ActionSet 2259 "Exile Stasis Field - Crimson Isle", a blue hologram column,
  # VisualEffect 15260), captured within 0.6 m of the soldier. The freed captive cheers for
  # the player (Emotes 28, /cheer) and, a moment later, it and its trap leave the player's
  # view; the projector, further below, stays. The client tables hold no freeing script:
  # the soldiers and the beams share the visibility prerequisite 19523 (shown while the
  # freeing objective is active), so retail took them away together; the cheer and the
  # delay are designed (docs/design/designed-values.md, Quests).
  #
  # A unit that bursts (`ObjectiveRules.bursting_unit?/1`: the Eldan Energy Shards) is dead for the player's client alone,
  # and leaves their view when the burst has played: a shard's model plays its death (Default_Death) in 667 ms. The
  # shard that ends its step closes its own gate; `used_look/4` keeps it in view for that long.
  @trap_radius 1.5
  @freed_emote 28
  @freed_captive_ms 2_000
  @burst_ms 1_000

  defp burst_ms(creature_id),
    do: if(ObjectiveRules.bursting_unit?(creature_id), do: @burst_ms, else: 0)

  defp passed_unit_spent(state, guid, position, unit_id, creature_id) do
    cond do
      ObjectiveRules.bursting_unit?(creature_id) ->
        send_packet_to_player(state, guid, %ServerEntityDeathState{unit_id: unit_id, dead: true})
        hide_after_activation(state, guid, unit_id, @burst_ms)

      ObjectiveRules.scenery_object?(creature_id) or
        ObjectiveRules.touch_collectable?(creature_id) or
        ObjectiveRules.gathered_unit?(creature_id) or
        ObjectiveRules.jump_crystal?(creature_id) or
          ObjectiveRules.stand_in_pickup?(creature_id) ->
        hide_spent_unit(state, guid, unit_id)

      (traps = trap_units(state, position, unit_id)) != [] ->
        Logger.debug(
          "[Quest] #{guid} freed the captive #{unit_id} (creature #{creature_id}) from #{inspect(traps)}"
        )

        send_packet_to_player(state, guid, %ServerEmote{
          emotes_id: @freed_emote,
          source_unit_id: unit_id
        })

        Process.send_after(self(), {:captive_freed, guid, unit_id, traps}, @freed_captive_ms)
        state

      true ->
        state
    end
  end

  # The scenery objects at a captive's spot (its spawn position), and the abduction beam it floats in
  # (`ObjectiveRules.abduction_beam?/1`): the Protostar Employees 26138 of "Abduction Junction" (5833) hang
  # 5 m above the foot of theirs, or stand at it (GitHub #3162).
  @beam_height 6.0
  defp trap_units(state, {x, y, z} = position, captive_id) do
    for c <-
          Creatures.in_range(
            state.zone_creatures,
            position,
            @beam_height + @trap_radius,
            false,
            now()
          ),
        %Entity{guid: unit_id, creature_id: creature_id, position: {tx, ty, tz} = at} = c.entity,
        unit_id != captive_id,
        is_integer(creature_id),
        (ObjectiveRules.scenery_object?(creature_id) and AI.distance(position, at) <= @trap_radius) or
          (ObjectiveRules.abduction_beam?(creature_id) and
             :math.sqrt((tx - x) ** 2 + (tz - z) ** 2) <= @trap_radius and
             y - ty >= -@trap_radius and y - ty <= @beam_height),
        do: unit_id
  end

  # The captive goes from the player's view when it is spent (`hide_spent_unit/3`), and
  # its trap with it: the trap stays hidden as long as the captive does (`refresh_hidden/2`).
  defp captive_freed(state, guid, captive_id, traps) do
    # (The cheer was the wait: no second one for a look of its own.)
    state = hide_spent_unit(state, guid, captive_id, true)

    with %{connection: connection, hidden_units: hidden} = info <-
           Map.get(state.player_info, guid),
         true <- MapSet.member?(hidden, captive_id) do
      traps = Enum.reject(traps, &holds_another?(state, hidden, &1, captive_id))

      for unit_id <- traps, connection in BezgelorWorld.CreatureViewers.viewers(unit_id) do
        {:ok, writer} =
          ServerEntityDestroy.write(%ServerEntityDestroy{guid: unit_id}, PacketWriter.new())

        Connection.send_packet(connection, :server_entity_destroy, PacketWriter.to_binary(writer))
        BezgelorWorld.CreatureViewers.remove(unit_id, connection)
      end

      Enum.each(traps, &send(connection, {:hide_creature, &1}))
      held = Enum.reduce(traps, Map.get(info, :held_units, %{}), &Map.put(&2, &1, captive_id))
      info = %{info | hidden_units: Enum.into(traps, hidden)} |> Map.put(:held_units, held)
      %{state | player_info: Map.put(state.player_info, guid, info)}
    else
      _ -> state
    end
  end

  # Does the trap still hold a captive of the same kind that the player sees? (Two employees float in the beam
  # near (3113, -1053, 1174): it goes with the second.)
  defp holds_another?(state, hidden, trap, captive_id) do
    with %{entity: %{position: at}} <- Creatures.get(state.zone_creatures, trap, now()),
         %{entity: %{creature_id: kind}} <- Creatures.get(state.zone_creatures, captive_id, now()) do
      state.zone_creatures
      |> Creatures.in_range(at, @beam_height + @trap_radius, false, now())
      |> Enum.any?(fn %{entity: %{guid: id} = other} ->
        id != captive_id and other.creature_id == kind and not MapSet.member?(hidden, id) and
          trap in trap_units(state, other.position, id)
      end)
    else
      _ -> false
    end
  end

  # Catch and Release (6674): Spell4 34448 "Q6674 Releasing Critters" lets a caught Singed critter go, and
  # the Saved critter of its kind appears at the player for a while. Retail's server script gave the
  # release its Saved critter (the client signals are all the spell has); the kind, the spot, the
  # duration and the choice of safe-zone version are ours (docs/design/designed-values.md, "Quests").
  # Saved critters: Creature2 30791-30793 (Saved Jabbit, Splorg, Vind), the Singed kinds' twins of
  # the same display group (creatures.json: 24089, 31425, 23920).
  @release_critters 34_448
  @release_saved_ms 15_000
  @saved_critters %{30_654 => 30_791, 30_664 => 30_792, 30_666 => 30_793}
  @saved_critter_default 30_791

  defp release_saved_critter(state, guid, @release_critters) do
    with %{} = info <- state.player_info[guid],
         %Entity{position: position, rotation: {yaw, _, _}} <- state.entities[guid],
         true <- PlayerQuests.quest_ability?(info, @release_critters) do
      summon = %{
        creature_id: saved_critter_for(state, info),
        source_spell4_id: @release_critters,
        count: 1,
        position: position,
        yaw: yaw / 1,
        angle: 0.0,
        min_distance: 1.0,
        max_distance: 2.0,
        duration_ms: @release_saved_ms
      }

      apply_state_action(state, guid, {:summon_creature, guid, summon})
    else
      _ -> state
    end
  end

  defp release_saved_critter(state, _guid, _spell4_id), do: state

  # The kind of the caught critter the player holds first (lowest guid among their hidden units);
  # no caught critter known, the Saved Jabbit.
  defp saved_critter_for(state, info) do
    info
    |> Map.get(:hidden_units, MapSet.new())
    |> Enum.sort()
    |> Enum.find_value(fn unit_id ->
      state.zone_creatures
      |> Creatures.get(unit_id, now())
      |> creature_id_of()
      |> then(&Map.get(@saved_critters, &1))
    end) || @saved_critter_default
  end

  # The tool of a path mission that counts what it lands on (`Paths.counted_by_tool/0`: the probebots of "SWAT: Eyes and
  # Ears Everywhere", 2424) took hold of a unit: it counts for the player who threw it. Here and not at `:spell_success`,
  # which also names a selected unit that the tool did not reach or mark.
  defp path_tool_landed(state, by, target_guid, %{spell4_id: spell4_id} = aura)
       when is_map_key(state.player_info, by) do
    with true <- BezgelorData.Paths.counting_tool?(spell4_id),
         true <- creature_holds?(state, target_guid, aura),
         creature_id when is_integer(creature_id) <-
           creature_id_of(Creatures.get(state.zone_creatures, target_guid, now())) do
      update_quests(state, by, &PlayerPaths.tool_landed(&1, spell4_id, creature_id))
    else
      _ -> state
    end
  end

  defp path_tool_landed(state, _by, _target_guid, _aura), do: state

  # The tool of a path mission that counts its uses went off (the stimpack of "SWAT: Stimulus Pack-Age!", 3256).
  defp path_tool_used(state, guid, spell4_id) do
    if is_map_key(state.player_info, guid) and BezgelorData.Paths.swat_tool_spell?(spell4_id),
      do: update_quests(state, guid, &PlayerPaths.tool_used(&1, spell4_id)),
      else: state
  end

  # Spell4 30849 only sends RavelSignal 8806 on the targeted Unmodified Pumera.
  # The quest asks the player to fight the Enhanced Pumera that takes its place.
  defp credit_spell_success(state, guid, @aggression_enhancer, [target]) do
    with %{entity: %{position: position, rotation: {yaw, _, _}}} <-
           enhancement_target(state, guid, target),
         true <- PlayerQuests.quest_ability?(state.player_info[guid], @aggression_enhancer) do
      summon = %{
        creature_id: @enhanced_pumera,
        source_spell4_id: @aggression_enhancer,
        count: 1,
        position: position,
        yaw: yaw,
        angle: 0.0,
        min_distance: 0.0,
        max_distance: 0.0,
        duration_ms: BezgelorWorld.Spell.Summons.undated_ms()
      }

      opts = [
        now: now(),
        level: BezgelorWorld.CreatureProperties.level(@enhanced_pumera),
        target: guid
      ]

      case Summons.summon(state, guid, summon, opts) do
        {state, [replacement]} ->
          targets = [
            {@unmodified_pumera, unit_key(state, target, @unmodified_pumera),
             checklist_bit(state, target)}
          ]

          state = %{state | zone_creatures: Creatures.despawn_unit(state.zone_creatures, target)}
          introduce_creature(state, replacement)

          update_quests(
            state,
            guid,
            &PlayerQuests.spell_succeeded(&1, @aggression_enhancer, targets)
          )

        {state, []} ->
          state
      end
    else
      _ -> state
    end
  end

  defp credit_spell_success(state, _guid, @aggression_enhancer, _hit), do: state

  # A unit hit counts once per player for a SpellSuccess objective with a TargetGroup, and
  # can be taken out of their view when it has nothing left for them, as a used unit is
  # (`hide_spent_unit/3`). A unit the player can fight is not (`foe?/4`), nor one the spell's own damage destroys a
  # moment later, for everybody (`Spell.Caster.destroys_friend?/1`: the Suspicious Bush of "Flush the Ambush" 6625).
  defp credit_spell_success(state, guid, spell4_id, hit) do
    units =
      for target <- hit,
          id = creature_id_of(Creatures.get(state.zone_creatures, target, now())),
          id != nil,
          do: {target, id}

    targets =
      for {target, id} <- units,
          do: {id, unit_key(state, target, id), checklist_bit(state, target)}

    info = Map.get(state.player_info, guid)
    quest_spell? = is_map(info) and PlayerQuests.has_spell_objective?(info, spell4_id)

    state =
      update_quests(state, guid, &PlayerQuests.spell_succeeded(&1, spell4_id, targets))

    # (Only a quest spell can have spent a unit: an ordinary ability hit hides nothing.)
    if(quest_spell?, do: units, else: [])
    |> Enum.reject(fn {target, _id} ->
      foe?(state, guid, target, spell4_id) or takes_target_away?(spell4_id) or
        BezgelorWorld.Spell.Caster.destroys_friend?(spell4_id)
    end)
    |> Enum.reduce(state, fn {target, _id}, state -> hide_spent_unit(state, guid, target) end)
  end

  # Can the player fight the unit? The hit of a quest spell does not spend such a unit: the spell's effects and the
  # fight decide what becomes of it. The GOOP Cannon ("GOOPed!" 6975, Spell4 69964) puts a Moment of Opportunity
  # (CCState 9) on an N22 construct for 3 s and takes 5% of its maximum health a second for 8 s, Migisi's Stinkbomb
  # (5576) has a second cast to come (38442), and Bloodbane Toxoid (6624) takes 18% of the target's maximum health
  # every 0.5 s for 4 s.
  # No foe: a hazard (`Hazards.hazard?/1`: the Strain Mine 39679 of "Minefields and Mischief", 8939 and 8940); a unit
  # that is dead at the hit when neither the spell nor the ability that casts it does damage (the Augmented a sample is
  # taken from, 7090 and 7091, Spell4 38090); and one the spell turns to another faction for good (the Defiled
  # Protector of 8604, Spell4 43164): the zone does not apply a row with no duration to a creature, so it would fight on.
  defp foe?(state, guid, unit_id, spell4_id) do
    with %Entity{} = player <- state.entities[guid],
         %{} = info <- state.player_info[guid],
         %{} = creature <- Creatures.get(state.zone_creatures, unit_id, now()) do
      # (by the side it was on before the spell: a Stray Canimid the Capture Device made friendly is a foe caught)
      unit = Unit.from_creature(BezgelorWorld.Zone.CreatureFactions.with_own_faction(state, creature))

      Unit.attackable?(unit) and not BezgelorWorld.Zone.Hazards.hazard?(creature) and
        not turns_for_good?(spell4_id) and
        (get_in(creature, [:ai, Access.key(:state)]) != :dead or hurts?(spell4_id)) and
        BezgelorWorld.Faction.units_hostile?(spell_unit(state, player, info), unit)
    else
      _ -> false
    end
  end

  # Does the spell itself take the unit it hits away, a moment later (a DespawnUnit row on its primary target with a delay)?
  # Then the unit stays until that moment, for the player who hit it too: the Soulrot Canister stands while the Lopp
  # Grenade flies and goes 1.2 s on, in the blast ("Soulrot Survivor" 7907, Spell4 69084; seen in a retail recording,
  # https://www.youtube.com/watch?v=TgZX9iYvPZw&t=1763). Taken out of view at the hit, it was gone before the grenade came.
  @despawn_effect 0x61
  @primary_target 0x2
  defp takes_target_away?(spell4_id) do
    spell_row?(spell4_id, fn row ->
      Map.get(row, :effectType) == @despawn_effect and (Map.get(row, :delayTime) || 0) > 0 and
        Bitwise.band(Map.get(row, :targetFlags) || 0, @primary_target) != 0
    end)
  end

  # Does the quest's spell do damage (Spell4Effects effectType 8), or the ability the player casts for it? Tinder
  # (6904) names 39992, which 39991 casts with every pulse of its damage.
  @damage_effect 0x08
  defp hurts?(spell4_id) do
    [spell4_id, BezgelorWorld.Quest.Abilities.tracked_spell(spell4_id)]
    |> Enum.uniq()
    |> Enum.any?(&spell_row?(&1, fn row -> Map.get(row, :effectType) == @damage_effect end))
  end

  # A FactionSet row (effectType 9) with no duration.
  @faction_set_effect 0x09
  defp turns_for_good?(spell4_id) do
    spell_row?(
      spell4_id,
      &(Map.get(&1, :effectType) == @faction_set_effect and (Map.get(&1, :durationTime) || 0) == 0)
    )
  end

  defp spell_row?(spell4_id, fun),
    do: Enum.any?(BezgelorData.Store.get_spell4_effects(spell4_id), fun)

  defp enhancement_target(state, guid, target) do
    with %Entity{} = player <- state.entities[guid],
         %{} = info <- state.player_info[guid],
         %{entity: %{creature_id: @unmodified_pumera}, ai: %{state: ai}} = creature
         when ai != :dead <- Creatures.get(state.zone_creatures, target, now()),
         {:ok, spell} <- BezgelorData.Store.get(:spells, @aggression_enhancer),
         :ok <-
           BezgelorWorld.Sight.reaches(
             spell_unit(state, player, info),
             Unit.from_creature(creature),
             spell,
             state.zone_id
           ) do
      creature
    else
      _ -> nil
    end
  end

  # A player's cast executed: the spell's scripts' on_cast (ScriptHooks.spell_cast) with the units
  # it hit. A quest's zone ability (BezgelorWorld.Quest.ZoneAbilities: "Call a Greenbough Guardian
  # in Point Firestorm to destroy Firestorm Flingatron catapults", 6672, Spell4 34493, whose only
  # effect is a RavelSignal to retail's script) is for the nearest unit in its reach
  # (`zone_ability_unit/3`). With a script bound to the spell, the script hears that unit as the
  # cast's target and uses it when its own sequence says (`{:use_unit, player, unit}`:
  # BezgelorWorld.Scripts.CallOfTheGuardian, the guardian's smash); without one, it is used now
  # and goes from the player's view (`ZoneAbilities.leaves_after_ms/1`) unless the client shows it done. Designed,
  # docs/design/designed-values.md, "Quest abilities".
  #
  # A zone ability with an Activate effect of its own (Rowsdower Roundup 36312, cast at a Rowsdower of
  # Rowsdower at Stake 7000) used the unit it hit through that effect (`{:unit_activated, ...}`, applied
  # before this): that is the cast's unit, and no other is used for it.
  defp spell_cast_hooks(state, guid, spell4_id, hit) do
    state
    |> spell_cast_hook(guid, spell4_id, hit)
    |> step_bars(guid)
  end

  defp spell_cast_hook(state, guid, spell4_id, hit) do
    # (A spell of `ZoneAbilities.anywhere?/1` has no such unit: its script picks the units.)
    unit =
      if BezgelorWorld.Quest.ZoneAbilities.anywhere?(spell4_id) or activated_own_unit?(state, guid, spell4_id, hit),
        do: nil,
        else: zone_ability_unit(state, guid, spell4_id, hit)

    case unit do
      {unit_id, creature_id} ->
        Logger.debug(
          "[Quest] #{guid}'s quest ability #{spell4_id} is for unit #{unit_id} (creature #{creature_id})"
        )

        cond do
          ScriptHooks.spell_scripted?(state, spell4_id) ->
            ScriptHooks.spell_cast(state, guid, spell4_id, [unit_id], &script_effect/2)

          # Aimed at, not used up (the ball of Hearts To Grow 6594): the unit stays in view.
          not BezgelorWorld.Quest.ZoneAbilities.spends_unit?(spell4_id) ->
            state |> use_unit(guid, unit_id) |> use_units_hit(guid, spell4_id, hit)

          # (It goes when the spell's own DespawnUnit would take it, so the player sees it frozen or blown up.)
          true ->
            state
            |> use_unit(guid, unit_id)
            |> hide_after_activation(
              guid,
              unit_id,
              BezgelorWorld.Quest.ZoneAbilities.leaves_after_ms(spell4_id)
            )
        end

      nil ->
        ScriptHooks.spell_cast(state, guid, spell4_id, hit, &script_effect/2)
    end
  end

  # A cast for an area counts each unit it hit (ZoneAbilities.every_unit?/1), the first of them above and the others
  # here, until the step is full.
  defp use_units_hit(state, guid, spell4_id, hit) do
    if BezgelorWorld.Quest.ZoneAbilities.every_unit?(spell4_id) do
      Enum.reduce_while(hit, state, fn _unit, state ->
        case zone_ability_unit(state, guid, spell4_id, hit) do
          {unit_id, _creature_id} ->
            if unit_id in hit,
              do: {:cont, use_unit(state, guid, unit_id)},
              else: {:halt, state}

          nil ->
            {:halt, state}
        end
      end)
    else
      state
    end
  end

  # The unit a cast of zone ability `spell4_id` by `guid` is for: the nearest within its reach
  # (ZoneAbilities.radius/1, the ring the unit wears) that an activation would advance one of the
  # spell's unfinished objectives with and that the player has not used up, as
  # `{unit_id, creature_id}`; nil when there is none or the spell is no zone ability. Such a unit
  # the cast hit (`hit`: the one the player aimed at) comes before a nearer one.
  defp zone_ability_unit(state, guid, spell4_id, hit \\ []) do
    with [_ | _] = objective_ids <- BezgelorWorld.Quest.ZoneAbilities.objectives_of(spell4_id),
         %{} = info <- state.player_info[guid],
         %Entity{position: position} <- state.entities[guid],
         log = Map.get(info, :quests) || QuestLog.new(),
         linked = BezgelorWorld.Quest.ZoneAbilities.link_spell(spell4_id),
         wanted =
           for(
             {^linked, id} <- BezgelorWorld.Quest.Abilities.wanted(log),
             id in objective_ids,
             do: id
           ),
         [_ | _] = objectives <- objective_infos(log, wanted) do
      radius = BezgelorWorld.Quest.ZoneAbilities.radius(spell4_id)
      targets = BezgelorWorld.Quest.ZoneAbilities.targets(spell4_id)

      nearest_zone_ability_unit(
        state,
        guid,
        spell4_id,
        position,
        radius,
        objectives,
        targets,
        hit
      )
    else
      _ -> nil
    end
  end

  # Did the cast of zone ability `spell4_id` use a unit of its objectives by its own Activate effect
  # (0x07): does the spell have one, and would an activation of a unit it hit count for them?
  @activate_effect 0x07

  defp activated_own_unit?(_state, _guid, _spell4_id, []), do: false

  defp activated_own_unit?(state, guid, spell4_id, hit) do
    with [_ | _] = objective_ids <- BezgelorWorld.Quest.ZoneAbilities.objectives_of(spell4_id),
         true <-
           Enum.any?(
             BezgelorData.Store.get_spell4_effects(spell4_id),
             &(Map.get(&1, :effectType) == @activate_effect)
           ),
         %{} = info <- state.player_info[guid],
         [_ | _] = objectives <- objective_infos(info_log(info), objective_ids) do
      # Only a unit the effect did use counts: the Activate row may be aimed at the units of a
      # telegraph the cast had none in (targetFlags 4: the Cosmoling Cryoflash 33426, cast at a
      # Cosmoling, hit it as its primary target), and then the cast's unit is the nearest one.
      Enum.any?(hit, fn unit_id ->
        creature_id = creature_id_of(Creatures.get(state.zone_creatures, unit_id, now()))

        is_integer(creature_id) and activation_counts?(objectives, creature_id) and
          PlayerQuests.unit_spent?(info, creature_id, unit_key(state, unit_id, creature_id))
      end)
    else
      _ -> false
    end
  end

  defp info_log(info), do: Map.get(info, :quests) || QuestLog.new()

  # Would an activation of Creature2 `creature_id` advance one of `objectives`?
  defp activation_counts?(objectives, creature_id) do
    groups = Relations.target_groups(creature_id)
    Enum.any?(objectives, &ObjectiveRules.matches?(&1, {:activate, creature_id}, groups))
  end

  # May `guid` press zone ability `spell4_id` here, aimed at `target_id`? True for any other spell.
  # Not at a unit of its objectives the player has used already: Rowsdower Roundup's target
  # prerequisite 12467 "That rowsdower has already been rounded up!".
  defp zone_ability_in_reach?(state, guid, @horn, target_id) do
    state = horn_area(state, guid, BezgelorWorld.Quest.ZoneAbilities.radius(@horn))

    not spent_target?(state, guid, @horn, target_id) and
      (zone_ability_unit(state, guid, @horn) != nil or horn_challenge_in_reach?(state, guid))
  end

  defp zone_ability_in_reach?(state, guid, @aggression_enhancer, target_id),
    do: enhancement_target(state, guid, target_id) != nil

  defp zone_ability_in_reach?(state, guid, spell4_id, target_id) do
    BezgelorWorld.Quest.ZoneAbilities.objectives_of(spell4_id) == [] or
      ((BezgelorWorld.Quest.ZoneAbilities.every_unit?(spell4_id) or
          not spent_target?(state, guid, spell4_id, target_id)) and
         not friendly_target?(state, guid, spell4_id, target_id) and
         zone_ability_unit(state, guid, spell4_id) != nil)
  end

  # A quest step's ability can be a running challenge's own as well (the Knockout Punch of Last Man Standing 5026 is
  # Breakneck Bouncing's, 701): the challenge tracker has a button for it, which needs no open step. It is for a unit the
  # challenge counts, in the same reach; the Fire Extinguisher of Cooling Down (154) is aimed at no unit.
  defp challenge_unit_in_reach?(state, guid, spell4_id, target_id) do
    BezgelorWorld.Quest.ZoneAbilities.objectives_of(spell4_id) == [] or
      not aimed_at_unit?(spell4_id) or
      state
      |> spell_creatures(
        state.entities[guid].position,
        BezgelorWorld.Quest.ZoneAbilities.radius(spell4_id),
        now()
      )
      |> Enum.any?(&(&1.entity.guid == target_id))
  end

  # Spell4TargetMechanics `targetType` 1: the spell is cast at one unit.
  defp aimed_at_unit?(spell4_id) do
    case BezgelorData.Store.get(:spells, spell4_id) do
      {:ok, spell} -> BezgelorData.Store.spell4_target_type(spell) == 1
      _ -> false
    end
  end

  # A unit already friendly to the player is one Rowsdower Roundup has done (`ZoneAbilities.friendly_spent?/1`).
  defp friendly_spent?(state, guid, spell4_id, %{entity: %Entity{} = unit}) do
    with true <- BezgelorWorld.Quest.ZoneAbilities.friendly_spent?(spell4_id),
         %{character: character} <- state.player_info[guid] do
      BezgelorWorld.Faction.at_peace?(
        Map.get(character, :faction_id) || 0,
        ReputationCache.get(Map.get(character, :id)),
        %{faction: unit.faction, creature_id: unit.creature_id}
      )
    else
      _ -> false
    end
  end

  defp friendly_spent?(_state, _guid, _spell4_id, _unit), do: false

  # Is the pressed unit such a one? Another friendly creature is none: the press is for the nearest unit then.
  defp friendly_target?(state, guid, spell4_id, target_id) do
    friendly_spent?(
      state,
      guid,
      spell4_id,
      Creatures.get(state.zone_creatures, target_id, now())
    ) and step_unit?(state, guid, spell4_id, target_id)
  end

  # The tracker still requires an open awakening step. During challenge 480 a Dazeroot
  # alone is also a reason to blow the horn. Its proxy checks the actual cone hit.
  defp horn_challenge_in_reach?(state, guid) do
    {_position, _radius, nearby} = state.horn_area
    hidden = Map.get(state.player_info[guid], :hidden_units) || MapSet.new()

    player = BezgelorWorld.Zone.PlayerChallenges.get(state, guid)

    match?(%{challenges: %{active: %{480 => _}}}, player) and
      Enum.any?(nearby, fn %{entity: unit} ->
        not MapSet.member?(hidden, unit.guid) and
          BezgelorWorld.Spell.Prerequisite.met?(11_463, unit)
      end)
  end

  defp horn_area(state, guid, radius) do
    position = state.entities[guid].position
    nearby = Creatures.in_range(state.zone_creatures, position, radius, false, now())
    Map.put(state, :horn_area, {position, radius, nearby})
  end

  defp spell_creatures(state, position, radius, now) do
    with %{horn_area: {origin, reach, nearby}} <- state,
         true <- distance(origin, position) + radius <= reach do
      Enum.filter(nearby, &(distance(&1.entity.position, position) <= radius))
    else
      _ -> Creatures.in_range(state.zone_creatures, position, radius, false, now)
    end
  end

  defp spent_target?(state, guid, spell4_id, target_id)
       when is_integer(target_id) and target_id > 0 do
    with creature_id when is_integer(creature_id) <-
           creature_id_of(Creatures.get(state.zone_creatures, target_id, now())),
         %{} = info <- state.player_info[guid],
         objective_ids = BezgelorWorld.Quest.ZoneAbilities.objectives_of(spell4_id),
         [_ | _] = objectives <- objective_infos(info_log(info), objective_ids) do
      activation_counts?(objectives, creature_id) and
        PlayerQuests.unit_spent?(info, creature_id, unit_key(state, target_id, creature_id))
    else
      _ -> false
    end
  end

  defp spent_target?(_state, _guid, _spell4_id, _target_id), do: false

  # A zone ability whose Activate effect uses the unit it is cast at (targetFlags 2: 36312, 36403, 41170, 42715),
  # pressed with none of its step's units targeted, is cast at the nearest one in reach: so the unit's use is the same
  # either way (its scripts, the spell's other effects on the target). Designed.
  defp at_step_unit(state, guid, %{spell4_id: spell4_id} = request) do
    with true <- uses_its_target?(spell4_id),
         false <- step_unit?(state, guid, spell4_id, Map.get(request, :target_id)),
         {unit_id, _creature_id} <- zone_ability_unit(state, guid, spell4_id) do
      Map.put(request, :target_id, unit_id)
    else
      _ -> request
    end
  end

  defp uses_its_target?(spell4_id) do
    BezgelorWorld.Quest.ZoneAbilities.objectives_of(spell4_id) != [] and
      Enum.any?(
        BezgelorData.Store.get_spell4_effects(spell4_id),
        &(Map.get(&1, :effectType) == @activate_effect and Map.get(&1, :targetFlags) == 2)
      )
  end

  defp step_unit?(state, guid, spell4_id, target_id) do
    with creature_id when is_integer(creature_id) <-
           creature_id_of(Creatures.get(state.zone_creatures, target_id, now())),
         %{} = info <- state.player_info[guid],
         objective_ids = BezgelorWorld.Quest.ZoneAbilities.objectives_of(spell4_id),
         [_ | _] = objectives <- objective_infos(info_log(info), objective_ids) do
      zone_ability_wants?(
        objectives,
        BezgelorWorld.Quest.ZoneAbilities.targets(spell4_id),
        creature_id
      )
    else
      _ -> false
    end
  end

  # The player used unit `unit_id` as an activation would: the objectives that count its
  # activation count it, once per unit (PlayerQuests.activated/4). The script action `:use_unit`.
  defp use_unit(state, guid, unit_id) do
    with %Entity{} = entity <- state.entities[guid],
         creature_id when is_integer(creature_id) <- visible_creature_id(state, entity, unit_id) do
      update_quests(state, guid, fn info, _entity ->
        PlayerQuests.activated(
          info,
          creature_id,
          unit_key(state, unit_id, creature_id),
          checklist_bit(state, unit_id),
          unit_id
        )
      end)
    else
      _ -> state
    end
  end

  defp credit_scan(state, guid, unit_id) do
    with %{entity: %Entity{creature_id: creature_id}} when is_integer(creature_id) <-
           Creatures.get(state.zone_creatures, unit_id, now()),
         true <- ScanSteps.unit?(creature_id) do
      update_quests(state, guid, fn info, _entity ->
        PlayerQuests.scanned(
          info,
          creature_id,
          unit_key(state, unit_id, creature_id),
          checklist_bit(state, unit_id)
        )
      end)
    else
      _ -> state
    end
  end

  # An item shortcut uses the same zone cast path as a click from the bags.
  defp cast_quest_item(state, guid, character, request, item_ids) do
    {result, state} =
      case quest_item_request(state, guid, character, request, item_ids) do
        {:ok, cast} -> cast_inventory_item(state, guid, cast, 0, %{})
        :error -> {:not_found, state}
      end

    case result do
      :prerequisite ->
        refuse_cast(state, guid, request, @cast_result_spell_prerequisites)

      :in_flight ->
        refuse_cast(state, guid, request, Map.fetch!(Caster.cast_results(), :spell_cooldown))

      :not_found ->
        refuse_cast(state, guid, request, Map.fetch!(Caster.cast_results(), :spell_unknown))

      _ ->
        :ok
    end

    state
  end

  defp quest_item_request(state, guid, character, request, item_ids) do
    with %{id: character_id} when is_integer(character_id) <- character,
         model = Inventory.load(character_id),
         %{} = item <- usable_quest_item(model, item_ids) do
      # The caster uses this to credit the activation and to spend the item only on execution.
      item_use = %{
        guid: item.id,
        item_id: item.item_id,
        character_id: character_id,
        zone: {state.zone_id, state.instance_id},
        entity_guid: guid
      }

      {:ok, Map.merge(request, %{tier: 1, item_use: item_use})}
    else
      _ -> :error
    end
  rescue
    error ->
      Logger.warning(
        "[Quest] Cannot load shortcut items #{inspect(item_ids)} for player #{guid}: #{Exception.message(error)}"
      )

      :error
  end

  defp usable_quest_item(model, item_ids) do
    Enum.find_value(item_ids, fn id ->
      with %{} = item <- Inventory.find_bag_item(model, id),
           {:ok, _} <- Inventory.use_item(model, item) do
        item
      else
        _ -> nil
      end
    end)
  end

  defp cast_inventory_item(state, guid, request, prerequisite_id, unit_extra) do
    with %{ghost: nil} = info <- Map.get(state.player_info, guid),
         %Entity{} = entity <- Map.get(state.entities, guid) do
      # spell_unit carries every field the prerequisite reads (the player's
      # path, quests, achievements, titles and the zone's world); unit_extra is
      # anything the caller knows on top.
      unit = Map.merge(spell_unit(state, entity, info), unit_extra)

      cond do
        # A cast for this item is still going: a second press would cancel and restart it.
        Caster.item_use_pending?(info.caster, get_in(request, [:item_use, :guid])) ->
          {:in_flight, state}

        not BezgelorWorld.Spell.Prerequisite.met?(prerequisite_id, unit) ->
          {:prerequisite, state}

        not SpecHooks.item_point_cap_met?(Map.get(info, :spec), Map.get(request, :spell4_id)) ->
          refuse_cast(state, guid, request, @cast_result_spell_prerequisites)
          {:refused, state}

        # (before the cast takes its user off the mount)
        result = Summons.station_refused(state, info, Map.get(request, :spell4_id)) ->
          refuse_cast(state, guid, request, result)
          {:refused, state}

        true ->
          now = System.monotonic_time(:millisecond)

          # (as a cast: `Mounts.cast_dismounts?/1`)
          state =
            if Mounts.cast_dismounts?(info[:mount]), do: dismount_player(state, guid), else: state

          {state, actions} =
            update_caster_actions(state, guid, fn caster, unit, info ->
              traced_cast(state, caster, SpecHooks.with_tier(request, info), unit, now)
            end)

          refused? =
            Enum.any?(actions || [], &match?({:to_caster, :server_spell_cast_result, _}, &1))

          {if(refused?, do: :refused, else: :started), state}
      end
    else
      _ -> {:not_found, state}
    end
  end

  # A refused press: ServerSpellCastResult `result` to the player (the client drops its cast).
  defp refuse_cast(state, guid, request, result) do
    with %{connection: connection} <- state.player_info[guid] do
      {:ok, writer} =
        ServerSpellCastResult.write(
          %ServerSpellCastResult{
            client_spell_cast_unique_id: Map.get(request, :client_cast_id, 0) || 0,
            spell4_id: request.spell4_id,
            cast_result: result
          },
          PacketWriter.new()
        )

      Connection.send_packet(
        connection,
        :server_spell_cast_result,
        PacketWriter.to_binary(writer)
      )
    end

    :ok
  end

  # The objectives (BezgelorWorld.Quest.Info) of the log's quests with these ids.
  defp objective_infos(_log, []), do: []

  defp objective_infos(log, ids) do
    for quest <- QuestLog.active(log),
        {:ok, info} <- [BezgelorWorld.Quest.Info.get(quest.id)],
        o <- info.objectives,
        o.id in ids,
        do: o
  end

  # Spells an emote casts on the player near a unit (`Progress.ScriptedAwards.for_emote/1`: /kneel
  # before the Thayd cheese casts Cheesy Goodness, which advances "The Big Cheese"): each one whose
  # unit is within the spell's own range (Spell4 `max_range`) of the player, once per emote.
  defp emote_spells(state, guid, emote_id) do
    with [_ | _] = rules <- BezgelorWorld.Progress.ScriptedAwards.for_emote(emote_id),
         %Entity{position: position} <- state.entities[guid] do
      now = now()

      rules
      |> Enum.filter(fn {creature_id, spell4_id} ->
        with {:ok, %{max_range: range}} when is_number(range) and range > 0 <-
               BezgelorData.Store.get(:spells, spell4_id) do
          state.zone_creatures
          |> Creatures.in_range(position, range / 1, false, now)
          |> Enum.any?(&(&1.entity.creature_id == creature_id))
        else
          _ -> false
        end
      end)
      |> Enum.map(&elem(&1, 1))
      |> Enum.uniq()
      |> Enum.reduce(state, fn spell4_id, state ->
        request = %{spell4_id: spell4_id, target_id: guid, user_initiated: false}
        elem(handle_cast({:cast_spell, guid, request}, state), 1)
      end)
    else
      _ -> state
    end
  end

  # An emote is meant for a unit within this reach (m) of the player (designed: the client's own
  # range for a targeted emote is not in its tables).
  @emote_reach 20.0

  # The unit an emote of the player is for, as `{unit_id, creature_id}`, or nil: the unit it was
  # aimed at when it is in reach and in view; with none (the player had no target, or the target
  # is no creature), the nearest creature in reach that it would be credited for.
  defp emote_unit(state, info, %Entity{position: position}, target_id, emote_id) do
    hidden = Map.get(info, :hidden_units) || MapSet.new()

    candidates =
      state.zone_creatures
      |> Creatures.in_range(position, @emote_reach, false, now())
      |> Enum.filter(fn %{entity: %Entity{guid: unit_id, creature_id: creature_id}} ->
        is_integer(creature_id) and creature_id > 0 and not MapSet.member?(hidden, unit_id) and
          not kept_from?(state, info.guid, unit_id)
      end)

    targeted = Enum.find(candidates, &(&1.entity.guid == target_id))

    cond do
      targeted != nil ->
        {targeted.entity.guid, targeted.entity.creature_id}

      target_id != 0 and Creatures.get(state.zone_creatures, target_id, now()) != nil ->
        # Aimed at a creature out of reach: the emote is not for the units around.
        nil

      true ->
        candidates
        |> Enum.filter(fn %{entity: %Entity{guid: unit_id, creature_id: creature_id}} ->
          PlayerQuests.emote_credits?(
            info,
            creature_id,
            emote_id,
            unit_key(state, unit_id, creature_id)
          )
        end)
        |> Enum.min_by(&distance(&1.entity.position, position), fn -> nil end)
        |> case do
          %{entity: %Entity{guid: unit_id, creature_id: creature_id}} -> {unit_id, creature_id}
          nil -> nil
        end
    end
  end

  # Where a refused press stood, for the log (guids and numbers only): the player's place and the nearest
  # unit of the ability's open objectives that is not spent, within `@diagnosis_radius` m.
  @diagnosis_radius 200.0
  defp zone_ability_diagnosis(state, guid, spell4_id, target_id) do
    with %Entity{position: {x, y, z} = position} <- state.entities[guid],
         %{} = info <- state.player_info[guid] do
      where =
        "player at {#{Float.round(x / 1, 1)}, #{Float.round(y / 1, 1)}, #{Float.round(z / 1, 1)}}"

      log = Map.get(info, :quests) || QuestLog.new()

      wanted =
        for {^spell4_id, id} <- BezgelorWorld.Quest.Abilities.wanted(log), do: id

      objectives = objective_infos(log, wanted)

      cond do
        spent_target?(state, guid, spell4_id, target_id) ->
          "#{where}; the pressed unit #{target_id} is already used"

        friendly_target?(state, guid, spell4_id, target_id) ->
          "#{where}; the pressed unit #{target_id} is already friendly"

        objectives == [] ->
          "#{where}; no open objective calls for it"

        true ->
          case nearest_zone_ability_unit(
                 state,
                 guid,
                 spell4_id,
                 position,
                 @diagnosis_radius,
                 objectives,
                 BezgelorWorld.Quest.ZoneAbilities.targets(spell4_id)
               ) do
            {unit_id, creature_id} ->
              %{entity: %Entity{position: at}} =
                Creatures.get(state.zone_creatures, unit_id, now())

              "#{where}; nearest candidate unit #{unit_id} (creature #{creature_id}) " <>
                "#{Float.round(distance(at, position) / 1, 1)} m away"

            nil ->
              "#{where}; no candidate unit within #{@diagnosis_radius} m"
          end
      end
    else
      _ -> "player position unknown"
    end
  end

  # A device that looks for something hidden says where to look when none was in reach (`ZoneAbilities.hint/1`: the Bomb
  # Beacon), to a player whose quest wants its use. Nothing for any other spell.
  defp hint_where_to_look(state, guid, spell4_id) do
    with text when is_binary(text) <- BezgelorWorld.Quest.ZoneAbilities.hint(spell4_id),
         %{} = info <- state.player_info[guid],
         wanted = BezgelorWorld.Quest.Abilities.wanted(info_log(info)),
         true <- Enum.any?(wanted, &match?({^spell4_id, _}, &1)) do
      line = BezgelorProtocol.Packets.World.Chat.ServerChat.system(text)
      BezgelorWorld.Social.send_to_connection(info.connection, line)
    end

    :ok
  end

  defp nearest_zone_ability_unit(
         state,
         guid,
         spell4_id,
         position,
         radius,
         objectives,
         targets,
         hit \\ []
       ) do
    info = state.player_info[guid]
    hidden = Map.get(info, :hidden_units) || MapSet.new()

    # (A unit the cast itself killed is dead by now and still the cast's: the grenade 27392 of Weapons of War 4951
    # does damage.)
    struck_dead =
      for unit_id <- hit,
          %{entity: %{position: _}, ai: %{state: :dead}} = creature <- [
            Creatures.get(state.zone_creatures, unit_id, now())
          ],
          do: creature

    (spell_creatures(state, position, radius, now()) ++ struck_dead)
    |> Enum.filter(fn %{entity: %Entity{guid: unit_id, creature_id: creature_id}} = creature ->
      is_integer(creature_id) and not MapSet.member?(hidden, unit_id) and
        not script_hidden?(info, unit_id) and
        get_in(creature, [Access.key(:script_flags, %{}), :untargetable]) != true and
        not match?(%{spawn_def: %{credit: false}}, creature) and
        zone_ability_wants?(objectives, targets, creature_id) and
        not PlayerQuests.unit_spent?(info, creature_id, unit_key(state, unit_id, creature_id)) and
        not friendly_spent?(state, guid, spell4_id, creature)
    end)
    |> Enum.min_by(
      &{&1.entity.guid not in hit, distance(&1.entity.position, position)},
      fn -> nil end
    )
    |> case do
      %{entity: %Entity{guid: unit_id, creature_id: creature_id}} -> {unit_id, creature_id}
      nil -> nil
    end
  end

  # The units a zone ability's cast is for: its rule's `targets` (a grenade's cast group, which the
  # kill objective does not count), else the units an activation would advance one of the objectives with.
  defp zone_ability_wants?(_objectives, targets, creature_id) when is_list(targets),
    do: creature_id in targets

  defp zone_ability_wants?(objectives, nil, creature_id) do
    Enum.any?(
      objectives,
      &ObjectiveRules.matches?(&1, {:activate, creature_id}, Relations.target_groups(creature_id))
    )
  end

  # A touch collectable is indexed whatever its switch says: read at each move, so that it can be
  # turned off in a running zone.
  defp touch_open?(creature_id) do
    not MapSet.member?(ObjectiveRules.touch_collectables(), creature_id) or
      ObjectiveRules.touch_collectable?(creature_id)
  end

  # Lighting the Flames of the Righteous can open the standing step while the player is
  # already inside. Check that step alone at cast completion, without replaying the activation.
  defp credit_lit_flames(state, guid, unit_id, quests_before) do
    with %{entity: %{creature_id: 40_448 = id}, spawn_position: center} <-
           state.zone_creatures.creatures[unit_id],
         {quest_id, index} <- ObjectiveRules.stand_in_step(id),
         true <- stand_in_open?(state, guid, id),
         false <- QuestLog.objective_active?(quests_before, quest_id, index),
         %{position: position} <- state.entities[guid],
         true <- PassThrough.crossed?(position, position, center, PassThrough.radius(id)) do
      key = unit_key(state, unit_id, id)
      update_quests(state, guid, &PlayerQuests.objective_advanced(&1, quest_id, index, 1, key))
    else
      _ -> state
    end
  end

  # A unit used to board its twin vehicle (`VehicleRoutes.boarded_from/3`: Lukov's Speeder 32821 of
  # "The Reaper's Harvest" 6901 seats its rider in 33812): while the route's boarding step or a step its
  # ride ends is open (`quests`: the log before the use; a ride of no quest is always open, `ride_open?/2`),
  # the rider flies the twin's route from the unit,
  # as boarding a routed vehicle does (`ride_route/5`); the use itself has counted already. An optional
  # such step is filled without the player (`QuestLog.add/2`: "Ride Far-Trader Jo's kurg", 8437, is the
  # only step of "Convoy to Wigwalli" 5669, which is Achieved as it is taken), so its ride stays open
  # until the quest is handed in. A script's `{:ride_from, player, unit}` comes here too: its unit is no twin.
  # A ride that is due and does not start leaves the player standing with the use counted, so it is logged with
  # its reason (never with the player's name).
  defp twin_vehicle_ride(state, guid, unit_id, quests) do
    with %{} = info <- state.player_info[guid],
         %{entity: %Entity{creature_id: creature_id} = unit} <-
           Creatures.get(state.zone_creatures, unit_id, now()),
         {:ok, route} <- VehicleRoutes.boarded_from(creature_id, state.zone_id, unit.position),
         true <- ride_open?(quests, route) do
      case ride_from(state, info, unit, route) do
        {:ok, connection, flight} ->
          send(connection, {:vehicle_route, flight})

          Logger.info(
            "Player #{guid} used #{unit_id} (creature #{creature_id}): flying the route of #{route.creature_id}"
          )

        {:error, reason} ->
          Logger.warning(
            "[Ride] zone #{state.zone_id}/#{state.instance_id}: the ride of #{route.creature_id} from creature " <>
              "#{creature_id} (spell #{unit_activate_spell(state, unit_id) || "none"}) did not start: #{reason}",
            zone_id: state.zone_id
          )
      end
    end

    state
  end

  defp ride_from(_state, %{ghost: ghost}, _unit, _route) when ghost != nil,
    do: {:error, "the player is dead"}

  defp ride_from(_state, %{taxi: taxi}, _unit, _route) when taxi != nil,
    do: {:error, "the player is on a taxi"}

  defp ride_from(_state, %{vehicle: vehicle}, _unit, _route) when vehicle != nil,
    do: {:error, "the player is on a vehicle"}

  defp ride_from(state, %{connection: connection} = info, unit, %{creature_id: creature_id})
       when is_pid(connection) do
    with %{unit_vehicle_id: vehicle_id} <- VehicleSeats.vehicle(creature_id),
         %{} = flight <-
           VehicleRoutes.flight(
             state.zone_id,
             creature_id,
             vehicle_id,
             VehicleRoutes.own_look(unit, creature_id)
           ) do
      flight = Map.put(flight, :map_entry_ref, info[:map_entry_ref])

      {:ok, connection, flight}
    else
      _ -> {:error, "no route starts where the unit stands"}
    end
  end

  defp ride_from(_state, _info, _unit, _route), do: {:error, "the player has no connection"}

  # The use of a unit starts its vehicle's route, but not one that waits for a yes to the unit's question (`asked_by`):
  # a script sends the rider off then (`{:ride_from, ...}`).
  defp twin_vehicle_used(state, guid, unit_id, quests) do
    with %{entity: %Entity{creature_id: creature_id, position: position}} <-
           Creatures.get(state.zone_creatures, unit_id, now()),
         {:ok, %{asked_by: _question}} <-
           VehicleRoutes.boarded_from(creature_id, state.zone_id, position) do
      state
    else
      _ -> twin_vehicle_ride(state, guid, unit_id, quests)
    end
  end

  # (one of no quest is for everybody who is asked: Rio's ravenok, `Scripts.RavenokRacer`, and the hoverbikes 20136 and
  # 60247, whose use is the yes)
  defp ride_open?(_quests, route) when not is_map_key(route, :quest_id), do: true

  defp ride_open?(%QuestLog{} = quests, %{quest_id: quest_id, objective_id: boarding} = route) do
    rides = BezgelorWorld.Escorts.rides(route.creature_id)
    steps = [boarding | Enum.map(rides, &elem(&1, 1))]

    case BezgelorWorld.Quest.Info.get(quest_id) do
      {:ok, info} ->
        info.objectives
        |> Enum.with_index()
        |> Enum.any?(fn {o, index} ->
          o.id in steps and
            (QuestLog.objective_active?(quests, quest_id, index) or
               (BezgelorWorld.Quest.Info.optional?(o) and
                  QuestLog.quest_state(quests, quest_id) in [
                    QuestLog.state(:accepted),
                    QuestLog.state(:achieved)
                  ]))
        end)

      _ ->
        false
    end
  end

  defp ride_open?(_quests, _route), do: false

  # A unit stood in for one step (`ObjectiveRules.stand_in_step/1`) counts movement only while that step
  # is the player's open one: before it, the same unit's use is another step.
  defp stand_in_open?(state, guid, creature_id) do
    case ObjectiveRules.stand_in_step(creature_id) do
      nil ->
        true

      {quest_id, index} ->
        QuestLog.objective_active?(
          get_in(state.player_info, [guid, :quests]) || QuestLog.new(),
          quest_id,
          index
        )
    end
  end

  # The zone's pass-through units (spawn position + the unit they belong to and
  # its trigger: the radius and height of a column, or the radius of a sphere,
  # `inert_unit_trigger/1`), built at zone load.
  # These units never move (no AI, no auto attack), and the units a step is done at by
  # coming up to them (`ObjectiveRules.approach_radius/1` and `approach_height/1`) are
  # read at their spawn.
  defp index_inert_units(state) do
    inert =
      for {_guid, c} <- state.zone_creatures.creatures,
          %Entity{creature_id: creature_id, guid: unit_id, position: position} = c.entity,
          trigger = inert_unit_trigger(creature_id),
          trigger != nil,
          spawn_position = Map.get(c, :spawn_position) || position,
          do: {spawn_position, {unit_id, creature_id, trigger}}

    # Set together, so that the squares never describe another list.
    Map.merge(state, %{inert_units: inert, inert_unit_squares: PassThrough.index(inert)})
  end

  # Collect the Algoroc crystal at the same distance that grants its jump boost.
  defp inert_unit_trigger(@algoroc_loftite_crystal),
    do: {:sphere, SpeedPads.radius(@algoroc_loftite_crystal)}

  defp inert_unit_trigger(creature_id) do
    cond do
      trigger = PassThrough.touch_trigger(creature_id) ->
        trigger

      ObjectiveRules.stand_in_pickup?(creature_id) ->
        # The supply rows' 1 m activation reach past the unit and a ground-level height.
        {PassThrough.hit_radius(creature_id) + 1.0, 1.5}

      # A Ripe Bingberry high in its tree: touched, not passed above or below.
      ObjectiveRules.pass_through_unit?(creature_id) and
          ObjectiveRules.means_target?(creature_id) ->
        {:sphere, PassThrough.radius(creature_id)}

      # An Eldan Energy Shard: two of them hang 2.7 m apart, and a jump over one takes that one.
      ObjectiveRules.bursting_unit?(creature_id) ->
        {PassThrough.hit_radius(creature_id), PassThrough.height()}

      ObjectiveRules.pass_through_unit?(creature_id) or
        PrimalLifeEnergy.anomaly?(creature_id) or
        ObjectiveRules.stand_in_step(creature_id) != nil or
          MapSet.member?(ObjectiveRules.touch_collectables(), creature_id) ->
        {PassThrough.radius(creature_id), PassThrough.height()}

      radius = ObjectiveRules.approach_radius(creature_id) ->
        {radius, ObjectiveRules.approach_height(creature_id)}

      true ->
        nil
    end
  end

  # A harvest node pressed with ClientActivateUnit: a spell-less node was credited by
  # `plain_activation_credit/3` already, any other counts when it is gathered.
  defp plain_harvest_credit(state, guid, unit_id) do
    with %Entity{} = entity <- state.entities[guid],
         creature_id when is_integer(creature_id) <- visible_creature_id(state, entity, unit_id),
         true <- BezgelorWorld.Quest.ObjectiveRules.spell_less?(creature_id) do
      state
    else
      _ -> unit_activated(state, guid, unit_id)
    end
  end

  # ClientActivateUnit (press F) is how a unit with no activate spell is used
  # ("Collecting" on a Murdered Aurin, Stitched Together 6623): its quest and
  # path objectives count, as an activation does. Units that have an activate
  # spell are credited by ClientActivateUnitCast instead, never twice.
  # (The "Collect" of a unit without an activate spell comes as ClientLootItem and is credited here too: `collected_unit?/2`.)
  defp plain_activation_credit(state, guid, unit_id) do
    with %Entity{} = entity <- state.entities[guid],
         creature_id when is_integer(creature_id) <- visible_creature_id(state, entity, unit_id),
         true <-
           BezgelorWorld.Quest.ObjectiveRules.spell_less?(creature_id) or
             BezgelorWorld.Quest.ObjectiveRules.press_collectable?(creature_id) or
             BezgelorWorld.Quest.ObjectiveRules.touch_collectable?(creature_id) do
      Logger.debug("[Quest] plain activation of creature #{creature_id} by #{guid}")

      state
      |> update_quests(guid, fn info, _entity ->
        PlayerQuests.activated(
          info,
          creature_id,
          unit_key(state, unit_id, creature_id),
          checklist_bit(state, unit_id),
          unit_id
        )
      end)
      |> update_quests(guid, fn info, _entity ->
        PlayerPaths.activated(
          info,
          creature_id,
          unit_key(state, unit_id, creature_id),
          checklist_bit(state, unit_id)
        )
      end)
      # (public events and challenges count it too, as for an activation by spell: Zone.PublicEvents;
      # before the hiding, which weighs what the events counted)
      |> activity_used(guid, :activate, unit_id)
      |> hide_spent_unit(guid, unit_id)
      |> spent_for_group(guid, unit_id, 0)
    else
      _ -> state
    end
  end

  # The unit a player has just used whose spell's visual still plays on it (`hide_delay`): its gate, which the use itself
  # may close, takes it from view with the use (`{:hide_spent_after_visual, ...}`), not before (`show_gate_changes/5`).
  defp used_look(state, guid, unit_id, delay)
       when delay > 0 and is_map_key(state.player_info, guid),
       do: update_in(state.player_info[guid], &Map.put(&1, :used_look, unit_id))

  defp used_look(state, _guid, _unit_id, _delay), do: state

  # The use counted for nothing: the unit has no look to wait for.
  defp no_used_look(state, guid, unit_id) do
    case state.player_info[guid] do
      %{used_look: ^unit_id} -> update_in(state.player_info[guid], &Map.delete(&1, :used_look))
      _ -> state
    end
  end

  defp hide_after_activation(state, guid, unit_id, 0), do: hide_spent_unit(state, guid, unit_id)

  defp hide_after_activation(state, guid, unit_id, delay) do
    with %{connection: connection} <- state.player_info[guid],
         %{incarnation: incarnation} <- Creatures.get(state.zone_creatures, unit_id, now()) do
      Process.send_after(
        self(),
        {:hide_spent_after_visual, guid, unit_id, connection, incarnation},
        delay
      )
    end

    state
  end

  # bez-g3x: a unit the player activated and that has nothing left for them is no
  # longer interactive: it is removed from their view (ServerEntityDestroy, what a
  # corpse despawn sends) and from the viewers, and the connection keeps it in its
  # hidden set (`{:hide_creature, guid}`) so the view sync does not bring it back.
  # Other players still see it (per player, not global). An NPC credited by talking to
  # it stays. A script asks for it too (`{:spent, player, unit}`). `refresh_hidden/2`
  # shows it again when something can use it once more (a quest taken again, a path
  # mission, a quest it gives) or when its next life begins (`unit_key/3`).
  #
  # A unit the client gives a look of its own for done (`PlayerQuests.done_look?/1`: the freed
  # Trapped Scanbot stands up and the freeing spell renames it) goes @done_look_ms later, so the
  # player sees it (`now?` false; `{:done_look_over, ...}` checks it again and hides it). Designed
  # (docs/design/designed-values.md, "A spent unit stays hidden for that player").
  @done_look_ms 2_000

  defp hide_spent_unit(state, guid, unit_id, now? \\ false) do
    with %{connection: _} = info <- Map.get(state.player_info, guid),
         # A vehicle the player sits in stays until they get off (`leave_vehicle/2`), and so does a parked one they ride.
         false <- match?(%{guid: ^unit_id}, Map.get(info, :vehicle)) or rides_as_mount?(info, unit_id),
         %Entity{} = entity <- Map.get(state.entities, guid),
         creature_id when is_integer(creature_id) <-
           spent_creature_id(state, entity, unit_id, now?),
         true <- unit_done?(state, guid, unit_id, creature_id),
         :idle <- own_cast_left(state, unit_id),
         :now <-
           if(
             now? or
               not (PlayerQuests.done_look?(creature_id) or StandingSpells.thaws?(creature_id)),
             do: :now,
             else: :later
           ) do
      take_from_view(state, guid, unit_id, creature_id)
    else
      :later ->
        state |> thaw_started(guid, unit_id) |> done_look_later(guid, unit_id, @done_look_ms)

      # Its own cast plays out first; the unit goes from the player's view as it ends.
      {:casting, ms} ->
        with %{connection: connection} <- state.player_info[guid],
             %{incarnation: incarnation} <- Creatures.get(state.zone_creatures, unit_id, now()) do
          Process.send_after(
            self(),
            {:hide_spent_after_visual, guid, unit_id, connection, incarnation},
            ms
          )
        end

        state

      _ ->
        state
    end
  end

  # The unit goes from the player's view in `ms`, if it is still spent then (`{:done_look_over, ...}`).
  defp done_look_later(state, guid, unit_id, ms) do
    with %{} = info <- Map.get(state.player_info, guid),
         false <- MapSet.member?(Map.get(info, :thaw_pending, MapSet.new()), unit_id) do
      Process.send_after(self(), {:done_look_over, guid, unit_id}, ms)
      pending = info |> Map.get(:thaw_pending, MapSet.new()) |> MapSet.put(unit_id)
      put_in(state.player_info[guid], Map.put(info, :thaw_pending, pending))
    else
      _ -> state
    end
  end

  # A spent unit that dies of its use (`{:spent, player, who, :dies}`), for that player's connection alone as a thawed
  # animal runs for one alone (`thaw_started/4`). Its body stays as long as any other's; once out of range it is kept
  # out, as the living unit it is for the zone would come back.
  defp spent_unit_dies(state, guid, unit_id) do
    with %{connection: connection} <- Map.get(state.player_info, guid),
         %{} = creature <- Creatures.get(state.zone_creatures, unit_id, now()),
         creature_id when is_integer(creature_id) <- creature_id_of(creature),
         true <- unit_done?(state, guid, unit_id, creature_id) do
      state = thaw_started(state, guid, unit_id, false)

      for {opcode, data} <- Creatures.death_packets(unit_id),
          do: Connection.send_packet(connection, opcode, data)

      send(connection, {:hide_creature_later, unit_id})
      done_look_later(state, guid, unit_id, Creatures.body_ms(creature))
    else
      _ -> state
    end
  end

  # A frozen animal thaws for everybody (`{:thaw, who}`: it is about to fight). Who had thawed it before, and for whom it
  # was gone, ran or lay dead, is sent it anew: a foe they do not see would attack them.
  defp thaw_for_all(state, unit_id) do
    state = %{state | zone_creatures: Creatures.thaw(state.zone_creatures, unit_id)}

    Enum.reduce(state.player_info, state, fn {guid, info}, state ->
      if MapSet.member?(Map.get(info, :thaw_pending, MapSet.new()), unit_id) do
        hide_from_view(info.connection, unit_id)

        state
        |> clear_thaw(guid, unit_id)
        |> update_player_info(guid, fn info ->
          Map.update(info, :hidden_units, MapSet.new([unit_id]), &MapSet.put(&1, unit_id))
        end)
        |> refresh_hidden(guid)
      else
        if MapSet.member?(Map.get(info, :hidden_units, MapSet.new()), unit_id),
          do: refresh_hidden(state, guid),
          else: state
      end
    end)
  end

  # The unit goes from the player's view, and is looked at again when its next life begins.
  defp take_from_view(state, guid, unit_id, creature_id) do
    %{connection: connection} = info = state.player_info[guid]

    # A unit its script keeps (`{:keep_used, ...}`: an opened cage) stays before the player who used it; once out of
    # range it is kept out like any spent unit, so it is not offered again while its use counts nothing.
    if MapSet.member?(Map.get(info, :kept_units, MapSet.new()), unit_id),
      do: send(connection, {:hide_creature_later, unit_id}),
      else: hide_from_view(connection, unit_id)

    # (Shown again when its earliest quest record runs out: used_at + the respawn period; with a
    # public event's record as well, when the later of the two does.)
    ref = unit_key(state, unit_id, creature_id)

    expires =
      case {PlayerQuests.unit_expires_in(info, ref), event_unit_expires_in(state, guid, ref)} do
        {nil, nil} -> ms_to_next_life(state, unit_id)
        {quest, nil} -> quest
        {nil, event} -> event
        {quest, event} -> max(quest, event)
      end

    # (An uncovered discovery: when its hour is up.)
    expires = max(expires, Discoveries.left_ms(uncovered(state, guid), unit_id, now()))

    Process.send_after(self(), {:recheck_hidden, guid}, expires + 100)
    hidden = info |> Map.get(:hidden_units, MapSet.new()) |> MapSet.put(unit_id)

    %{
      state
      | player_info: Map.put(state.player_info, guid, Map.put(info, :hidden_units, hidden))
    }
  end

  # The thaw is over: the animal may be thawed again on its next life.
  defp clear_thaw(state, guid, unit_id) do
    case Map.get(state.player_info, guid) do
      %{} = info ->
        info =
          info
          |> Map.update(:thawed_units, MapSet.new(), &MapSet.delete(&1, unit_id))
          |> Map.update(:thaw_pending, MapSet.new(), &MapSet.delete(&1, unit_id))

        put_in(state.player_info[guid], info)

      _ ->
        state
    end
  end

  # A frozen animal the player has just thawed (`hide_spent_unit/4`'s :later): for that player's
  # connection alone the ice ends and the animal runs off on the terrain (Zone.Thaw); the zone
  # state of the creature is not touched, so for everybody else it stays frozen where it is. Once
  # only, however many times it is cast on within the 2 s. (`runs?`: false for one that dies of it.)
  defp thaw_started(state, guid, unit_id, runs? \\ true) do
    with %{connection: connection} = info <- Map.get(state.player_info, guid),
         false <- MapSet.member?(Map.get(info, :thawed_units, MapSet.new()), unit_id),
         %Entity{} = entity <- Map.get(state.entities, guid),
         creature_id when is_integer(creature_id) <- visible_creature_id(state, entity, unit_id),
         true <- StandingSpells.thaws?(creature_id),
         %{entity: %{position: from}} = creature <-
           Creatures.get(state.zone_creatures, unit_id, now()) do
      {opcode, remove} = Creatures.thaw_packet(unit_id)
      Connection.send_packet(connection, opcode, remove)

      if way = runs? && Thaw.way(state.zone_id, from, entity.position) do
        commands =
          BezgelorProtocol.CreatureMovement.path_commands(
            [from | way],
            Thaw.speed(),
            ServerEntityCreate.movement_mode(creature)
          )

        data = BezgelorProtocol.CreatureMovement.encode(unit_id, commands)
        Connection.send_packet(connection, :server_entity_command, data)
      end

      thawed = info |> Map.get(:thawed_units, MapSet.new()) |> MapSet.put(unit_id)
      put_in(state.player_info[guid], Map.put(info, :thawed_units, thawed))
    else
      _ -> state
    end
  end

  # A used unit that gives a challenge (`Challenge.given_by/1`: Turret Short Circuit's EMP Pistol) unlocks and
  # starts it, for a player the client offers the unit to: its `prerequisiteIdAnimState` holds (the pistol's: an
  # Exile of level 14 on, with the challenge not unlocked).
  defp challenge_given(state, guid, unit_id) do
    with %{} = creature <- Creatures.get(state.zone_creatures, unit_id, now()),
         creature_id when is_integer(creature_id) <- creature_id_of(creature),
         challenge when is_integer(challenge) <- BezgelorWorld.Challenge.given_by(creature_id),
         true <- unit_offered(state, guid, creature_id) do
      BezgelorWorld.Zone.PlayerChallenges.given(state, guid, challenge, &script_effect/2)
    else
      _ -> state
    end
  end

  # Does the client offer a unit of `creature_id` to the player for use (its `prerequisiteIdAnimState`)? `:unknown` when it
  # names a condition with no rule here.
  defp unit_offered(state, guid, creature_id) do
    with {:ok, row} <- BezgelorData.Store.get_creature_full(creature_id),
         %{} = info <- Map.get(state.player_info, guid),
         %Entity{} = entity <- Map.get(state.entities, guid) do
      BezgelorWorld.Spell.Prerequisite.decide(
        row.prerequisiteIdAnimState,
        spell_unit(state, entity, info)
      )
    else
      _ -> false
    end
  end

  # `[:not_offered]` for a unit that starts a challenge (`Challenge.starters/1`) and that the client does not offer to
  # this player: another faction's, or one for a higher level.
  defp not_offered(state, guid, creature_id) do
    if BezgelorWorld.Challenge.started_by(creature_id) != [] and
         unit_offered(state, guid, creature_id) == false,
       do: [:not_offered],
       else: []
  end

  # A checklist with a hidden tally beside it (`Quest.Info.tally?/1`: the Chua Tunnel Entrances of "Defense
  # Breach"): the tally takes the unit's bit once the look the first bit starts has played (@done_look_ms),
  # and the unit's visibility gate then keeps it from the player for good.
  defp tally_later(_guid, quests, quests), do: :ok

  defp tally_later(guid, _old, %QuestLog{} = quests) do
    if QuestLog.tally_due?(quests),
      do: Process.send_after(self(), {:quest_tally, guid}, @done_look_ms)

    :ok
  end

  defp tally_later(_guid, _old, _quests), do: :ok

  # A player used a unit for the open-world activities (public events, challenges:
  # `ActivityHooks.used/6`). A public event objective or a challenge counts a unit once per
  # player, as a quest objective does (`quest.used_units`): one Cargo Crate of They Came from
  # Fragment Zero! is one of the ten of "Collect Cargo Crates" (4431), not ten. The zone keeps
  # `{what, key, expires_at}` (`what`: an objective id or `{:challenge, id}`, as
  # `ActivityHooks.crediting/4` gives them) per player guid in `state.event_units` until the unit's
  # next life (`unit_key/3`: its respawn period after the use, or a new incarnation); a player who
  # comes back under their other guid finds them renamed (`Zone.ReturningPlayer`), so leaving and
  # coming back keeps them. Such a unit is then spent for
  # the player (`unit_done?/4`) and an activation takes it out of their view.
  # A unit that counts once for the whole group (`PublicEvents.once_for_group/3`: a Crew Log of Evil from the Ether)
  # is kept under `:group` too, which every player's records hold.
  defp activity_used(state, guid, kind, unit_id) do
    with %{} = creature <- Creatures.get(state.zone_creatures, unit_id, now()),
         creature_id when is_integer(creature_id) <- creature_id_of(creature),
         {key, period} <- unit_key(state, unit_id, creature_id) do
      counted = event_unit_objectives(state, guid, key)
      before = ActivityHooks.crediting(state, guid, kind, creature_id)
      # (an objective that counts every use keeps no record: the unit is never spent for it)
      each_use = BezgelorWorld.Zone.PublicEvents.each_use(state, before)
      entry = get_in(creature, [:spawn_def, :quest_checklist_idx])

      once =
        if kind == :activate,
          do:
            BezgelorWorld.Zone.PublicEvents.once_for_group(
              state,
              before -- (counted ++ each_use),
              entry
            ),
          else: []

      state =
        ActivityHooks.used(
          state,
          guid,
          kind,
          unit_id,
          &script_effect/2,
          not_offered(state, guid, creature_id) ++ counted
        )

      # A challenge the use itself started (`Challenge.maybe_auto_start/4`) counted it too: it
      # credits the unit only now, and is recorded as well, so the unit is spent for it. (Only
      # challenges: a public event objective opened by the use did not count it.)
      started =
        for {:challenge, _} = c <- ActivityHooks.crediting(state, guid, kind, creature_id), do: c

      fresh = Enum.uniq(before ++ started) -- (counted ++ each_use)

      state
      |> record_event_unit(guid, fresh, key, period)
      |> record_event_unit(:group, once, key, period)
    else
      _ -> ActivityHooks.used(state, guid, kind, unit_id, &script_effect/2)
    end
  end

  defp event_unit_records(state, guid) do
    t = now()

    for {_objective, _key, expires_at} = record <-
          own_event_unit_records(state, guid) ++ own_event_unit_records(state, :group),
        expires_at > t,
        do: record
  end

  defp own_event_unit_records(state, whose),
    do: Map.get(Map.get(state, :event_units, %{}), whose, [])

  # The public event objectives the unit (`key`, its `unit_key/3` without the period) has
  # counted for, for this player, in its present life.
  defp event_unit_objectives(state, guid, key),
    do: for({objective, ^key, _} <- event_unit_records(state, guid), do: objective)

  # ms until the player's latest event record of the unit runs out (nil: none).
  defp event_unit_expires_in(state, guid, {key, _period}) do
    t = now()

    case for({_o, ^key, expires_at} <- event_unit_records(state, guid), do: expires_at - t) do
      [] -> nil
      left -> Enum.max(left)
    end
  end

  defp event_unit_expires_in(_state, _guid, nil), do: nil

  defp record_event_unit(state, _guid, [], _key, _period), do: state

  defp record_event_unit(state, guid, objectives, key, period) do
    t = now()

    kept =
      for {_objective, _key, expires_at} = record <- own_event_unit_records(state, guid),
          expires_at > t,
          do: record

    records = kept ++ for(o <- objectives, do: {o, key, t + period})
    Map.put(state, :event_units, Map.put(Map.get(state, :event_units, %{}), guid, records))
  end

  # A unit `guid` has used that counts once for the whole group is used up for everybody: it goes from the view of the
  # others as well, once the visual of its use is over (`delay`). One the client draws done by its own entry of the
  # checklist (an Asteroid Thruster of Rage Logic) stays before them, shut. Designed
  # (docs/design/designed-values.md, "A unit of an expedition's step counts once for the group").
  defp spent_for_group(state, guid, unit_id, delay) do
    with %{spawn_def: spawn_def} = creature <- Creatures.get(state.zone_creatures, unit_id, now()),
         creature_id when is_integer(creature_id) <- creature_id_of(creature),
         {key, _period} <- unit_key(state, unit_id, creature_id),
         true <- for({_, ^key, _} <- own_event_unit_records(state, :group), do: key) != [],
         false <- BezgelorWorld.Quest.ChecklistIndex.drawn_done?(spawn_def) do
      state = Map.update(state, :group_units, MapSet.new([unit_id]), &MapSet.put(&1, unit_id))

      if delay > 0 do
        Process.send_after(self(), {:take_from_group, guid, unit_id}, delay)
        state
      else
        take_from_group(state, guid, unit_id)
      end
    else
      _ -> state
    end
  end

  # Each player but `user` (`hide_spent_unit/4` is theirs) who has nothing left to do with the unit sees it no more,
  # however far they are from it; the unit's own cast plays out first.
  defp take_from_group(state, user, unit_id) do
    creature_id = state.zone_creatures |> Creatures.get(unit_id, now()) |> creature_id_of()

    case own_cast_left(state, unit_id) do
      {:casting, ms} ->
        Process.send_after(self(), {:take_from_group, user, unit_id}, ms)
        state

      _ ->
        for {guid, %{connection: _} = info} <- state.player_info,
            guid != user,
            is_integer(creature_id),
            not MapSet.member?(Map.get(info, :hidden_units, MapSet.new()), unit_id),
            not match?(%{guid: ^unit_id}, Map.get(info, :vehicle)),
            unit_done?(state, guid, unit_id, creature_id),
            reduce: state do
          state -> take_from_view(state, guid, unit_id, creature_id)
        end
    end
  end

  # A script takes a unit out of one player's view (`{:hide_from, ...}`: the world's Calidor while the
  # copy of him that player escorts walks, BezgelorWorld.Scripts.Escorts) and brings it back
  # (`{:show_to, ...}`). Kept in `script_hidden`, apart from the used units (`hidden_units`) and the
  # gates, whose refreshes leave it out of view until the script shows it.
  defp hide_unit_for(state, guid, unit_id) do
    state = release_rider(state, guid, unit_id)

    with %{connection: connection} = info <- Map.get(state.player_info, guid) do
      if connection in BezgelorWorld.CreatureViewers.viewers(unit_id) do
        {:ok, writer} =
          ServerEntityDestroy.write(%ServerEntityDestroy{guid: unit_id}, PacketWriter.new())

        Connection.send_packet(connection, :server_entity_destroy, PacketWriter.to_binary(writer))
        BezgelorWorld.CreatureViewers.remove(unit_id, connection)
      end

      send(connection, {:hide_creature, unit_id})
      info = Map.update(info, :script_hidden, MapSet.new([unit_id]), &MapSet.put(&1, unit_id))
      %{state | player_info: Map.put(state.player_info, guid, info)}
    else
      _ -> state
    end
  end

  defp show_unit_to(state, guid, unit_id) do
    # A unit a script kept in view once used (`{:keep_used, ...}`) and now shows is as any other again.
    state =
      update_player_info(state, guid, fn info ->
        Map.replace_lazy(info, :kept_units, &MapSet.delete(&1, unit_id))
      end)

    with %{connection: _} = info <- Map.get(state.player_info, guid),
         true <- script_hidden?(info, unit_id) do
      info = Map.update!(info, :script_hidden, &MapSet.delete(&1, unit_id))

      unless MapSet.member?(Map.get(info, :hidden_units, MapSet.new()), unit_id) or
               gated?(info, unit_id),
             do: unhide_for(state, guid, info, unit_id)

      %{state | player_info: Map.put(state.player_info, guid, info)}
    else
      _ -> state
    end
  end

  # A DespawnUnit takes the creature out of view only once its own casts have ended on the
  # clients (their ServerSpellFinish sent, `Spell.Caster.finishing/1` empty), at most
  # @despawn_cast_wait_ms after it was due. An Exile Mine (24251) casts the explosion 30675 whose
  # DespawnUnit row goes 100 ms after it goes off, while that cast's Finish waits 3 s for its
  # knockback (`Spell.Caster.finish_hold/1`), and the player's disarm (42303) on the mine waits 6 s
  # for its Activate row: the mine was destroyed on the client before either spell ended there,
  # and the camera stayed on it (test report N20, 2026-12-05; the probable cause, not confirmed
  # in the client). A cast that only an aura on another creature keeps open is finished here
  # (`SpellFinish.leave/3`): a Land Mine (34807) stood there for the 5 s its blast stuns a Rockshell Skitter
  # (GitHub #3709). One a player's aura keeps open holds the creature, a multiphase cast that is over for the server too:
  # its Finish would drop that player's buff early.
  defp despawn_after_casts(state, guid, incarnation, deadline) do
    state =
      if open_casts?(state, guid),
        do: update_creature_caster(state, guid, &BezgelorWorld.Zone.SpellFinish.leave(state, &1, guid)),
        else: state

    if open_casts?(state, guid) and now() < deadline do
      Process.send_after(
        self(),
        {:despawn_unit, guid, incarnation, deadline},
        @despawn_recheck_ms
      )

      state
    else
      # (the wait ran out: a cast that waits only for its auras ends on the clients before its unit goes)
      state = if state.creature_casters[guid], do: finish_over_casts(state, guid), else: state
      state = release_riders(state, guid)
      %{state | zone_creatures: Creatures.despawn_unit(state.zone_creatures, guid)}
    end
  end

  defp finish_over_casts(state, guid), do: update_creature_caster(state, guid, &Caster.finish_over/1)

  # (a used unit's hiding does not wait for the auras of a multiphase cast, this does: `cast_open?/2`)
  defp open_casts?(state, guid) do
    case Map.get(state.creature_casters, guid) do
      nil -> false
      caster -> Caster.holds_unit?(caster)
    end
  end

  defp script_hidden?(info, unit_id),
    do: MapSet.member?(Map.get(info, :script_hidden, MapSet.new()), unit_id)

  # A unit busy with a cast of its own (`casting_until`, set by a script's cast) is not hidden
  # when its use is spent: its cast plays out where the player can see it (an Explosive
  # Sim-Mine of the New Player Experience goes off once armed, then despawns itself). It is
  # hidden when the cast has ended on the clients (its ServerSpellFinish sent, as a due
  # DespawnUnit waits for, `despawn_after_casts/4`): a detonated Marauder Mine of Sweep and
  # Clear (16718) shows its 2 s explosion, then leaves the player's view (GitHub #999).
  # The wait for the Finish ends @despawn_cast_wait_ms after the cast bar, as a DespawnUnit's
  # does. `{:casting, ms}`: look again in `ms`.
  defp own_cast_left(state, unit_id) do
    t = now()

    case state.zone_creatures.creatures[unit_id] do
      %{casting_until: until} when is_integer(until) and until > t ->
        {:casting, until - t + @despawn_recheck_ms}

      %{casting_until: until} when is_integer(until) ->
        if t < until + @despawn_cast_wait_ms and cast_open?(state, unit_id),
          do: {:casting, @despawn_recheck_ms},
          else: :idle

      _ ->
        :idle
    end
  end

  # A cast of the unit still waiting to go off (the execution follows the cast bar, plus the
  # spell's effect delay) or for its Finish.
  defp cast_open?(state, unit_id) do
    case Map.get(state.creature_casters, unit_id) do
      nil -> false
      caster -> Caster.open_casts?(caster)
    end
  end

  # Nothing left for this player in the unit: it served all it can in their quest log
  # (`PlayerQuests.unit_spent?/3`), no open path mission targets it, and it does not
  # give a quest they could take. A unit the client already shows as done for the player
  # is not hidden either, when its own interaction gate reads the checklist bit set in their
  # progress, so the client draws it done and stops offering it (`PlayerQuests.checklist_shown?/3`
  # and `interaction_shut_by_bit?/3`, the lit Signal Flare of "Lighting the Way"); a
  # unit whose gate does not read the bit goes (a freed Trapped Scanbot of 5697, #1324). Nor is a door: a unit that still moves the
  # player (`ObjectiveTeleports.exit_unit/2`) is the way back in after they left before the
  # quest was done (the Deadrock trap door of 5387, whose "Enter the Hideout" it credits), and so is
  # one whose own activate spell moves the player (`ObjectiveTeleports.teleport_spell?/1`: the Hull Door
  # of Fortune's Fool, 24438, of 5578; report 2757). Nor are
  # the Explorer Door's levers of First Strike Mine (`Scripts.ExplorerDoor.lever?/1`, 3930): the door shuts
  # again and they open it. Nor is the Housing Model (`Scripts.HousingModel.unit?/1`), which offers the player the
  # trip home, after the quest step it counts for too.
  # Nor is the Sticky Ball that swings the player up to the Queen's Den (`Scripts.EightLeggedHeelTurn.ball?/1`,
  # 9188 and 9191).
  # Nor is a unit a quest's tool is only aimed at (`tool_target?/2`): it is alive and may be fighting the player.
  # Nor is the Eldan Terminal of the Water Temple
  # (`Scripts.SunkenTemple.terminal?/1`, 6794), the way to the circuits after a first try.
  # And a Secret Rock (`Scripts.SecretRock.rock?/1`, 7176 and 7180), each use of which brings its pathway.
  # Nor is a vehicle with a bar of its own (`VehicleSeats.bar/1`): Cannonball's cannons fire again.
  # Nor is the Game Show Host of "The Intern" (`Scripts.TheIntern.host?/1`, 5832): he asks a question at each talk, and
  # the quest's hidden count of talks records the first.
  # A unit counted for a public event objective is used as one a quest recorded
  # (`event_unit_objectives/3`), and a running event objective it has not counted for keeps
  # it, as a quest objective does: a Cargo Crate of They Came from Fragment Zero!, counted
  # for "Collect Cargo Crates" (4431), goes.
  # A unit the client closes and draws done from the quest log stays, whatever it is
  # (`PlayerQuests.done_look_shown?/2`: the wounded Weavers of 5796, #1434, a console gone dark).
  # Marauder Cages stay in view because the client animates them from the quest checklist.
  # A unit a quest step scans stays too: the client draws it done by its bit (the powered-up Eldan
  # Pylon 63094, `Quest.ScanSteps`). So do the two consoles of "Terminated!" (`PlayerQuests.kept_when_used?/1`)
  # and the switch of a pad (`PortalPads.switch?/2`: the Exit Teleporter Panel of "Blinding Light").
  # A discovery indicator the player uncovered is spent for them for its hour (Zone.Discoveries),
  # whatever its quests. A parked vehicle that left with the player in it (`ride_route/5`) is away for the ride.
  defp unit_done?(state, guid, unit_id, creature_id),
    do:
      match?(%{taxi: %{boarded_unit: ^unit_id}}, state.player_info[guid]) or
        uncovered?(state, guid, unit_id) or used_unit_done?(state, guid, unit_id, creature_id)

  defp used_unit_done?(state, guid, unit_id, creature_id) do
    with %{} = info <- Map.get(state.player_info, guid),
         # An animal that thawed for everybody fights: it is in view of who used it too (`thaw_for_all/2`).
         false <- Creatures.thawed?(state.zone_creatures, unit_id),
         {event_key, _period} = key <- unit_key(state, unit_id, creature_id) do
      counted = event_unit_objectives(state, guid, event_key)

      used? = PlayerQuests.unit_recorded?(info, key) or counted != []

      usable? =
        PlayerQuests.unit_usable?(info, creature_id, key) or
          ActivityHooks.crediting(state, guid, :activate, creature_id) -- counted != []

      used? and not usable? and
        not BezgelorWorld.Scripts.RiggedCankertails.body?(creature_id) and
        not TremorRidgeCages.cage?(state.zone_id, creature_id) and
        not ScanSteps.unit?(creature_id) and
        not PlayerQuests.kept_when_used?(creature_id) and
        not PlayerPaths.uses_unit?(info, creature_id) and
        not gives_quest?(info, creature_id) and
        not BezgelorWorld.Scripts.ExplorerDoor.lever?(creature_id) and
        not BezgelorWorld.Scripts.HousingModel.unit?(creature_id) and
        not BezgelorWorld.Scripts.EightLeggedHeelTurn.ball?(creature_id) and
        not BezgelorWorld.Scripts.SecretRock.rock?(creature_id) and
        not BezgelorWorld.Scripts.SunkenTemple.terminal?(creature_id) and
        VehicleSeats.bar(creature_id) == nil and
        not BezgelorWorld.Scripts.TheIntern.host?(creature_id) and
        not PortalPads.switch?(Map.get(state, :portal_pads, []), creature_id) and
        not PlayerQuests.done_look_shown?(info, creature_id) and
        not (PlayerQuests.checklist_shown?(info, creature_id, checklist_bit(state, unit_id)) and
               PlayerQuests.interaction_shut_by_bit?(info, creature_id, checklist_bit(state, unit_id))) and
        ObjectiveTeleports.exit_unit(creature_id, Map.get(info, :quests)) == nil and
        not ObjectiveTeleports.teleport_spell?(creature_id) and
        not tool_target?(info, creature_id)
    else
      _ -> false
    end
  end

  # A unit a held quest's tool is only aimed at (`ObjectiveRules.keeps_unit?/1`), whatever counted the use: the tool's
  # own Activate effect (32748 on a Blackheart Detonator, 6332) as well as `spell_cast_hook/4`.
  defp tool_target?(info, creature_id) do
    kept =
      for quest <- QuestLog.active(info_log(info)),
          {:ok, quest_info} <- [BezgelorWorld.Quest.Info.get(quest.id)],
          o <- quest_info.objectives,
          BezgelorWorld.Quest.ObjectiveRules.keeps_unit?(o),
          do: o

    kept != [] and activation_counts?(kept, creature_id)
  end

  # The unit's QuestChecklistIdx as ServerEntityCreate sends it (its spawn's, 0 when the
  # spawn has none) and the client reads it: the unit's bit in a checklist objective's
  # progress. nil for 32 and up (the data's 255 is "none") or no such unit.
  defp checklist_bit(state, unit_id) do
    case Creatures.get(state.zone_creatures, unit_id, now()) do
      %{} = creature ->
        case Map.get(Map.get(creature, :spawn_def) || %{}, :quest_checklist_idx) || 0 do
          idx when is_integer(idx) and idx >= 0 and idx < 32 -> idx
          _ -> nil
        end

      nil ->
        nil
    end
  end

  # A quest the creature gives that the player has not taken (or was only told of).
  defp gives_quest?(info, creature_id) do
    case Map.get(info, :quests) do
      %QuestLog{} = log ->
        Enum.any?(Relations.given_by(creature_id), fn quest_id ->
          QuestLog.quest_state(log, quest_id) in [nil, QuestLog.state(:mentioned)] and
            LiveEventGivers.offerable?(quest_id)
        end)

      _ ->
        false
    end
  end

  # Show the player's hidden units that are no longer done with: their quest log or
  # path changed (accept, abandon, complete) or the unit's next life began.
  defp refresh_hidden(state, guid) do
    with %{connection: _, hidden_units: hidden} = info <-
           Map.get(state.player_info, guid),
         true <- MapSet.size(hidden) > 0 do
      # A captive's trap (`captive_freed/4`) is decided by its captive, after it.
      held = Map.get(info, :held_units, %{})
      {traps, units} = Enum.split_with(hidden, &Map.has_key?(held, &1))

      still =
        Enum.filter(units, fn unit_id ->
          done? =
            case Creatures.get(state.zone_creatures, unit_id, now()) do
              %{} = creature ->
                creature_id = creature_id_of(creature)
                creature_id != nil and unit_done?(state, guid, unit_id, creature_id)

              nil ->
                false
            end

          unless done? or gated?(info, unit_id) or script_hidden?(info, unit_id),
            do: unhide_for(state, guid, unused(info, unit_id), unit_id)

          done?
        end)

      still_traps =
        Enum.filter(traps, fn unit_id ->
          done? =
            held[unit_id] in still and
              not holds_another?(state, MapSet.new(still), unit_id, held[unit_id])

          unless done? or gated?(info, unit_id),
            do: unhide_for(state, guid, unused(info, unit_id), unit_id)

          done?
        end)

      info =
        %{info | hidden_units: MapSet.new(still ++ still_traps)}
        |> Map.put(:held_units, Map.take(held, still_traps))
        |> Map.put(:hidden_checked_at, now())

      %{state | player_info: Map.put(state.player_info, guid, info)}
    else
      _ -> state
    end
  end

  # Units the player's quest state does not show (`Zone.VisibilityGates`): out of their view
  # while their quest log does not meet the unit's gate, back in it once it does. The first
  # time (on entry) the set is only kept: the connection reads it before it is sent the
  # creatures around it (`hidden_units/2`, `BezgelorProtocol.CreatureView.enter_world/3`).
  defp refresh_gates(state, guid) do
    with %{connection: connection} = info <- Map.get(state.player_info, guid) do
      old = Map.get(info, :gated_units)

      character = Map.get(info, :character) || %{}
      faction = Map.get(character, :faction_id)

      log = Map.get(info, :quests) || QuestLog.new()

      new =
        VisibilityGates.hidden(
          state.zone_creatures,
          Map.get(state, :visibility_gates, %{}),
          log
        )
        |> MapSet.union(
          VisibilityGates.checklist_hidden(
            state.zone_creatures,
            Map.get(state, :checklist_gates, %{}),
            log
          )
        )
        |> MapSet.union(
          VisibilityGates.faction_hidden(Map.get(state, :faction_limited, %{}), faction)
        )
        |> MapSet.union(VisibilityGates.unit_hidden(Map.get(state, :unit_gates, %{}), log))
        |> MapSet.union(VisibilityGates.hand_in_hidden(Map.get(state, :event_hand_ins, %{}), log))
        |> MapSet.union(path_hidden(state, info))
        |> MapSet.union(challenge_hidden(state, guid))
        |> MapSet.union(
          VisibilityGates.datacube_hidden(
            Map.get(state, :datacube_gates, %{}),
            Map.get(character, :id)
          )
        )
        |> MapSet.union(
          TremorRidgeCages.hidden(
            Map.get(state, :tremor_ridge_captives, %{}),
            info[:quests],
            Map.get(info, :tremor_ridge_escapes, %{})
          )
        )
        |> MapSet.union(HousingMicrophone.hidden(state, info))
        |> MapSet.union(RunOver.hidden(state.zone_creatures, info))

      info = Map.put(info, :gated_units, new)
      state = put_in(state.player_info[guid], info)

      # (A vehicle the gate takes from them goes from under its rider first.)
      state =
        if old != nil and new != old,
          do:
            for(
              unit_id <- MapSet.difference(new, old),
              reduce: state,
              do: (state -> release_rider(state, guid, unit_id))
            ),
          else: state

      if old != nil and new != old, do: show_gate_changes(state, info, connection, old, new)

      state
    else
      _ -> state
    end
  end

  defp path_hidden(state, info) do
    case Map.get(state, :path_gates, %{}) do
      gates when map_size(gates) == 0 ->
        MapSet.new()

      gates ->
        view =
          info
          |> PlayerPaths.unit_view()
          |> Map.put(:path, get_in(info, [:path, :active]))
          |> Map.put(:base_faction, get_in(info, [:character, Access.key(:faction_id)]))

        VisibilityGates.path_hidden(gates, view)
    end
  end

  defp challenge_hidden(state, guid) do
    case Map.get(state, :challenge_gates, %{}) do
      gates when map_size(gates) == 0 ->
        MapSet.new()

      gates ->
        VisibilityGates.challenge_hidden(
          gates,
          BezgelorWorld.Zone.PlayerChallenges.unit_view(state, guid)
        )
    end
  end

  # What a path gate reads changed: the missions' progress, the episode or the active path.
  defp path_gates_changed?(state, old_path, new_path) do
    map_size(Map.get(state, :path_gates, %{})) > 0 and
      Map.take(old_path || %{}, [:active, :episode, :missions]) !=
        Map.take(new_path || %{}, [:active, :episode, :missions])
  end

  defp show_gate_changes(state, info, connection, old, new) do
    gone = MapSet.difference(new, old)
    back = MapSet.difference(old, new)
    spent = Map.get(info, :hidden_units, MapSet.new())

    # A unit out by its own checklist bit with a look of its own for done (the freed scanbot) goes
    # once that look has played, as a spent one does (`hide_spent_unit/4`). Another goes now.
    # (The unit whose use closed the gate goes when its spell's visual is over: `used_look/4`.)
    for unit_id <- gone, unit_id != Map.get(info, :used_look) do
      if done_look_gate?(state, unit_id),
        do: Process.send_after(self(), {:done_look_over, info.guid, unit_id}, @done_look_ms),
        else: hide_from_view(connection, unit_id)
    end

    # A unit that comes back is sent at once when it is in view (`unhide_for/4`), without waiting
    # for the player to move: a live swap (the museum's exhibits), a lit hut's flames, Horizon's
    # construction.
    for unit_id <- back,
        not MapSet.member?(spent, unit_id),
        not script_hidden?(info, unit_id),
        do: unhide_for(state, info.guid, info, unit_id)

    if MapSet.size(gone) + MapSet.size(back) > 0 do
      Logger.debug(
        "[Quest] #{info.guid} visibility gates: #{MapSet.size(gone)} units hidden, #{MapSet.size(back)} shown (zone #{state.zone_id})"
      )
    end
  end

  defp hide_from_view(connection, unit_id) do
    if connection in BezgelorWorld.CreatureViewers.viewers(unit_id) do
      {:ok, writer} =
        ServerEntityDestroy.write(%ServerEntityDestroy{guid: unit_id}, PacketWriter.new())

      Connection.send_packet(connection, :server_entity_destroy, PacketWriter.to_binary(writer))
      BezgelorWorld.CreatureViewers.remove(unit_id, connection)
    end

    send(connection, {:hide_creature, unit_id})
  end

  defp done_look_gate?(state, unit_id) do
    case Creatures.get(state.zone_creatures, unit_id, now()) do
      %{entity: %Entity{creature_id: creature_id}} when is_integer(creature_id) ->
        HousingMicrophone.unit?(state, unit_id) or
          (Map.has_key?(Map.get(state, :checklist_gates, %{}), creature_id) and
             PlayerQuests.done_look?(creature_id))

      _ ->
        false
    end
  end

  # The delayed hide of a unit out by its gate (`show_gate_changes/5`), if it still is.
  defp hide_gated_unit(state, guid, unit_id) do
    with %{connection: connection} = info <- Map.get(state.player_info, guid),
         true <- gated?(info, unit_id) do
      hide_from_view(connection, unit_id)
    end

    state
  end

  defp gated?(info, unit_id),
    do: MapSet.member?(Map.get(info, :gated_units, MapSet.new()), unit_id)

  # A unit a live event that is off leaves standing for a hand-in (`Zone.LiveEventHooks`) and that this
  # player does not see: whatever their client asks of it, nothing comes of it.
  defp kept_from?(state, guid, unit_id) do
    is_map_key(Map.get(state, :event_hand_ins, %{}), unit_id) and
      case state.player_info[guid] do
        %{gated_units: hidden} -> MapSet.member?(hidden, unit_id)
        _ -> true
      end
  end

  # A unit is the player's to see again (its gate opened, a script showed it, its use no longer keeps
  # it from them): when it is in their view it is sent to them now (`introduce_creature/3`), not at
  # their next view sync, which only runs as they move; then it leaves their connection's hidden set.
  # The introduction is queued first, so the view sync does not find it again. `info` is the player's
  # record as it stands once the unit is theirs to see.
  defp unhide_for(state, player_guid, %{connection: connection} = info, unit_id) do
    introduce_creature(state, unit_id, [{player_guid, info}], &VisibilityGates.appearing/1)
    send(connection, {:unhide_creature, unit_id})
  end

  defp unused(info, unit_id),
    do: Map.update(info, :hidden_units, MapSet.new(), &MapSet.delete(&1, unit_id))

  defp ms_to_next_life(state, unit_id) do
    case Creatures.get(state.zone_creatures, unit_id, now()) do
      %{} = creature -> Creatures.life_ms(creature)
      nil -> Creatures.life_ms(%{})
    end
  end

  defp harvest_node?(state, unit_id) do
    BezgelorWorld.Zone.Harvest.harvestable?(state.zone_creatures, unit_id)
  end

  # `Creatures.unit_ref/2` of a unit: what the quest log's used-unit record and the path missions' checked units
  # keep. nil when the creature is not there.
  defp unit_key(state, unit_id, creature_id) do
    case Creatures.get(state.zone_creatures, unit_id, now()) do
      %{} = creature -> Creatures.unit_ref(creature, creature_id)
      nil -> nil
    end
  end

  # A unit activated or interacted with, for the path mission systems (PathHooks).
  defp path_unit(state, guid, unit_id) do
    with %Entity{} = entity <- state.entities[guid],
         creature_id when is_integer(creature_id) <- visible_creature_id(state, entity, unit_id) do
      PathHooks.activated(state, guid, unit_id, creature_id, &script_effect/2)
    else
      _ -> state
    end
  end

  # The Creature2 id of a creature unit the player can see, or nil.
  # Log-only (bez-8ta3, `Zone.ReachLog`): a use from farther than the client would offer it is
  # written as a [Reach] warning; nothing is refused and the state is not touched.
  # A unit the client pressed that is not in this zone (a client-side prop, a unit that
  # despawned, another instance's guid): nothing can credit it, so the press would otherwise
  # vanish without a trace (the Pilfering Pearls clams, 2026-11-30).
  # A press of a unit that is there names how the client pressed it: with the unit's spell (`cast`) or
  # without (`plain`), which take different ways through the server.
  defp log_press(state, guid, unit_id, mode) do
    # (a bug report keeps the lines that carry its reporter's id)
    presser = [character_id: character_id_of(state, guid)]

    case Creatures.get(state.zone_creatures, unit_id, now()) do
      nil ->
        Logger.info(
          "[Activate] #{guid} pressed unit #{unit_id} (#{mode}), which is not in zone #{inspect(state.zone_id)}: ignored",
          presser
        )

      creature ->
        Logger.info(
          "[Activate] #{guid} pressed unit #{unit_id} (#{mode}, creature #{creature_id_of(creature)})",
          presser
        )
    end

    :ok
  rescue
    _ -> :ok
  end

  defp log_reach(state, guid, unit_id, kind) do
    with %Entity{position: player_at} when not is_nil(player_at) <- Map.get(state.entities, guid),
         %{entity: %{position: unit_at} = unit} when not is_nil(unit_at) <-
           Creatures.get(state.zone_creatures, unit_id, now()) do
      character_id =
        case Map.get(state.player_info, guid) do
          %{character: %{id: id}} -> id
          _ -> nil
        end

      ReachLog.check(kind, player_at, unit_at, Map.get(unit, :creature_id), unit_id, character_id)
    end

    :ok
  rescue
    _ -> :ok
  end

  # One line per activation that reaches the zone: which unit (and creature) a player used. A unit
  # nothing is wired to (the Barrier Control Panel of Camp Icefury, 12653, whose fence door has no
  # spawn) is otherwise silent, and the tester's click is all there is to go on.
  defp log_activation(state, guid, unit_id) do
    creature_id = state.zone_creatures |> Creatures.get(unit_id, now()) |> creature_id_of()

    Logger.info(
      "[Activate] player #{guid} used unit #{unit_id} (creature #{creature_id || "unknown"})",
      character_id: character_id_of(state, guid)
    )
  end

  defp character_id_of(state, guid),
    do: get_in(state, [:player_info, guid, :character, Access.key(:id)])

  # (A thawed animal goes at the end of its 2 s wherever the player is by then: after a teleport out of
  # range in between it would stand there frozen again, and using it would count nothing.)
  defp spent_creature_id(state, entity, unit_id, now?) do
    id = state.zone_creatures |> Creatures.get(unit_id, now()) |> creature_id_of()

    if now? and is_integer(id) and StandingSpells.thaws?(id),
      do: id,
      else: visible_creature_id(state, entity, unit_id)
  end

  defp visible_creature_id(state, entity, unit_id) do
    case Creatures.get(state.zone_creatures, unit_id, now()) do
      %{entity: %{position: position}} = creature ->
        if distance(position, entity.position) <= @quest_view_range,
          do: creature_id_of(creature)

      nil ->
        nil
    end
  end

  defp collected_unit?(state, unit_id) do
    creature = Creatures.get(state.zone_creatures, unit_id, now())
    ObjectiveRules.collected_unit?(creature_id_of(creature) || 0)
  end

  defp creature_id_of(%{entity: %{creature_id: id}}) when is_integer(id) and id > 0, do: id
  defp creature_id_of(_), do: nil

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))

  # -- zone scripts (BezgelorWorld.Zone.ScriptHooks) ----------------------------------

  @doc false
  # For the zone's modules that credit an event without being handed the effects (`Zone.Loot`'s pick-ups).
  def script_effects(state, effect), do: script_effect(state, effect)

  # What script actions need from the zone's own machinery, applied in order.
  defp script_effect(state, {:creature_cast, guid, request}),
    do: update_creature_caster(state, guid, &Caster.cast(&1, with_aim(state, guid, request), &2, now()))

  defp script_effect(state, {:player_cast, guid, request}),
    do:
      update_caster(state, guid, fn caster, unit -> Caster.cast(caster, request, unit, now()) end)

  # A battleground: the dead come back at their team's start with the wave
  # (Zone.PvpHooks.wave/2); the player is resurrected where it died, then
  # teleported (in the same instance) by its connection.
  defp script_effect(state, {:pvp_respawn, guid, team}) do
    state = resurrect_player(state, guid, :pvp_wave)

    with %{connection: connection} <- state.player_info[guid],
         %{position: position, yaw: yaw} <- PvpHooks.start_of(state, team) do
      send(
        connection,
        {:teleport_to,
         %{world_id: state.zone_id, position: position, rotation: {yaw, 0.0, 0.0}, source: :pvp}}
      )
    end

    state
  end

  # The end of a battleground: the dead are brought back where they fell, with no teleport (Zone.PvpHooks).
  defp script_effect(state, {:pvp_revive, guid}), do: resurrect_player(state, guid, :pvp_wave)

  # A script's despawn of a unit a player may sit in (`ScriptHooks.despawn/3`): the rider gets down first.
  defp script_effect(state, {:release_riders, unit_id}), do: release_riders(state, unit_id)

  # A script's push (Halls of the Bloodsworn's ejector panels, the Protogames launchers): the player is
  # carried there, its own client included.
  defp script_effect(state, {:carry, guid, position, opts}),
    do: carry(state, guid, position, opts)

  defp script_effect(state, {:forced_move, guid, position}),
    do: forced_move(state, guid, position)

  # A vehicle with a health of its own is whole again (`Zone.RunOver`: a Health Boost), and a red heart bursts over it, for
  # everybody who sees it.
  @mended_visual 17_469
  defp script_effect(state, {:mend_vehicle, guid}) do
    case get_in(state.player_info, [guid, :mount]) do
      %{max_health: max, guid: vehicle} when is_integer(max) ->
        send_mount_outbound(state, guid, for(packet <- ScriptHooks.visual_effect_packets(vehicle, @mended_visual), do: {:all, packet}))
        heal_pilot(state, guid, max, guid)

      _ -> state
    end
  end

  # What a dash of the player's vehicle hit (`{:run_over, player, units}`).
  defp script_effect(state, {:run_over, guid, units}), do: RunOver.hit(state, guid, units, now(), &script_effect/2)

  # A unit taken by touch (`Zone.RunOver`) leaves its viewers at once, until its spawn comes back.
  defp script_effect(state, {:despawn_unit, unit_id}), do: apply_state_action(state, unit_id, {:despawn_unit, unit_id, 0})

  # A script puts a player on the vehicle a unit stands for (`{:ride_from, player, unit}`).
  defp script_effect(state, {:ride_from, guid, unit_id}),
    do: twin_vehicle_ride(state, guid, unit_id, get_in(state.player_info, [guid, :quests]))

  # A script takes a player out of the world vehicle it sits in (`{:leave_vehicle, who}`).
  defp script_effect(state, {:leave_vehicle, guid}), do: leave_vehicle(state, guid)

  # A script puts a player in a vehicle that takes its rider in the air (`{:ride_route, player, creature_id}`,
  # `VehicleRoutes.taken_in_air/2`): the player's connection flies the route, as one boarded from a unit
  # (`ride_route/5`); a mount is left as the flight boards (`board_taxi_vehicle/4`).
  defp script_effect(state, {:ride_route, guid, creature_id}) do
    with %{ghost: nil, taxi: nil, connection: connection} = info when is_pid(connection) <-
           state.player_info[guid],
         nil <- Map.get(info, :vehicle),
         %{} = flight <- VehicleRoutes.taken_in_air(state.zone_id, creature_id) do
      send(connection, {:vehicle_route, Map.put(flight, :map_entry_ref, info[:map_entry_ref])})
      Logger.info("Player #{guid} is taken in the air by creature #{creature_id}: flying its route")
      # The fall under way ends in the vehicle, not on the ground.
      BezgelorWorld.Zone.FallDamage.exempt(state, guid)
    else
      _ -> state
    end
  end

  # A script puts a player on a mount of its own (`{:ride, who, creature_id}`), summoned by no spell.
  # The vehicle is the creature's. A seat in a world vehicle is left first, as a mount is.
  defp script_effect(state, {:ride, guid, creature_id}) do
    vehicle_id =
      case BezgelorData.Store.get_creature_full(creature_id) do
        {:ok, creature} -> Map.get(creature, :unitVehicleId) || 0
        :error -> 0
      end

    state
    |> leave_vehicle(guid)
    |> dismount_player(guid)
    |> summon_mount(guid, %{spell4_id: 0, creature_id: creature_id, vehicle_id: vehicle_id})
  end

  # ... and takes it off that mount again, wherever it stands (`{:end_ride, who, creature_id}`).
  defp script_effect(state, {:end_ride, guid, creature_id}) do
    case state.player_info[guid] do
      %{mount: %{creature_id: ^creature_id}} -> dismount_player(state, guid)
      _ -> state
    end
  end

  # A script stops a creature's casts (`{:stop_casting, who}`): as when it leaves combat, its viewers are told. A player's end
  # as a move ends them.
  defp script_effect(%{player_info: players} = state, {:stop_casting, guid}) when is_map_key(players, guid) do
    update_caster(state, guid, fn caster, unit ->
      Caster.interrupt(%{caster | queued: %{}}, @cast_result_caster_movement, unit, now())
    end)
  end

  defp script_effect(state, {:stop_casting, guid}), do: cancel_creature_casts(state, guid)

  # Take an aura off a player (a mask carrier who scored or died) or a creature (a
  # Channeler's barrier a strike broke).
  defp script_effect(state, {:remove_aura, guid, spell4_id}),
    do: aura_action(state, guid, {:remove_auras, guid, {:spell4, spell4_id}, :script, []})

  # A public event objective's ability (Infestation's Administering Medicine for "Heal Contaminated
  # Shiphands"): ServerQuestSpellShortcut with reason 3, whose source is the objective id. The client
  # files it under that key and PublicEventObjective:GetSpell reads it (0x14068dc10 asks its
  # shortcut store, 0x1403ba420, for reason 3 and the objective id). The player may then cast the
  # spell with the quest ability key (`cast_objective_ability`).
  defp script_effect(state, {:event_ability, guid, spell4_id, objective_id, add?}) do
    case state.player_info[guid] do
      nil ->
        state

      info ->
        abilities = Map.get(info, :event_abilities, MapSet.new())

        abilities =
          if add?, do: MapSet.put(abilities, spell4_id), else: MapSet.delete(abilities, spell4_id)

        send_packet_to_player(state, guid, %ServerQuestSpellShortcut{
          spell4_id: spell4_id,
          reason: ServerQuestSpellShortcut.reason_public_event_objective(),
          source_id: objective_id,
          add: add?
        })

        put_in(state.player_info[guid], Map.put(info, :event_abilities, abilities))
    end
  end

  # A scripted achievement a script awards (`{:award, player, id}`).
  defp script_effect(state, {:award, guid, achievement_id}) do
    publish_progress(state, guid, {:scripted_grant, achievement_id})
    state
  end

  defp script_effect(state, {:award, guid, achievement_id, bit}) do
    publish_progress(state, guid, {:scripted_bit, achievement_id, bit})
    state
  end

  # A unit a script spawned with `gated: true`: its creature's gate counts in this zone from now on (`refresh_gates/2`),
  # and the players it does not show the unit to are not sent it (`introduce_creature/2`, `:view_diff`).
  defp script_effect(state, {:gate_spawned, unit_id, creature_id}) do
    case VisibilityGates.gate(creature_id) do
      nil ->
        state

      gate ->
        gates = Map.put(Map.get(state, :visibility_gates, %{}), creature_id, gate)

        for {guid, %{gated_units: %MapSet{} = hidden} = info} <- state.player_info,
            not VisibilityGates.shown?(gate, Map.get(info, :quests) || QuestLog.new()),
            reduce: Map.put(state, :visibility_gates, gates) do
          state -> put_in(state.player_info[guid][:gated_units], MapSet.put(hidden, unit_id))
        end
    end
  end

  defp script_effect(state, {:introduce_creature, guid}) do
    introduce_creature(state, guid)
    state
  end

  # The move of a quest step a script kept back for a cinematic.
  defp script_effect(state, {:objective_teleport, guid, objective_id}) do
    case ObjectiveTeleports.for_objective(objective_id) do
      nil -> state
      entry -> carry_to(state, guid, entry)
    end
  end

  defp script_effect(state, {:use_unit, player, unit_id}), do: use_unit(state, player, unit_id)

  # A Scientist's scanbot finished a scan of `unit_id` (`PathHooks`): the quest steps done by scanning
  # it count it (`Quest.ScanSteps`) and the unit's scripts hear it.
  defp script_effect(state, {:unit_scanned, player, unit_id}) do
    state
    |> credit_scan(player, unit_id)
    |> ScriptHooks.unit_used(player, :scan, unit_id, &script_effect/2)
  end

  # A player touched a unit (`{:touch, player, who}` of a script, a caught flitterfly): its
  # challenges count it (`PlayerChallenges.touched/4`) and so do the scripted counters it steps
  # (`Progress.ScriptedAwards.for_touch/1`).
  defp script_effect(state, {:unit_touched, player, unit_id}) do
    case state.zone_creatures.creatures[unit_id] do
      %{entity: %{creature_id: cid}} when is_integer(cid) ->
        for id <- BezgelorWorld.Progress.ScriptedAwards.for_touch(cid),
            do: publish_progress(state, player, {:scripted_step, id})

        BezgelorWorld.Zone.PlayerChallenges.touched(state, player, cid, &script_effect/2)

      _ ->
        state
    end
  end

  # A script started, advanced or failed a player's challenge (`{:challenge, player, op, id}`: a
  # housing plug's minigame).
  defp script_effect(state, {:challenge, player, op, id}),
    do: BezgelorWorld.Zone.PlayerChallenges.scripted(state, player, op, id, &script_effect/2)

  defp script_effect(state, {:hide_unit, player, unit_id}),
    do: hide_unit_for(state, player, unit_id)

  defp script_effect(state, {:keep_unit, player, unit_id}),
    do:
      update_player_info(state, player, fn info ->
        Map.update(info, :kept_units, MapSet.new([unit_id]), &MapSet.put(&1, unit_id))
      end)

  defp script_effect(state, {:unit_spent, player, unit_id}),
    do: hide_spent_unit(state, player, unit_id)

  defp script_effect(state, {:unit_spent_dies, player, unit_id}),
    do: spent_unit_dies(state, player, unit_id)

  defp script_effect(state, {:thaw_unit, unit_id}), do: thaw_for_all(state, unit_id)

  defp script_effect(state, {:show_unit, player, unit_id}),
    do: show_unit_to(state, player, unit_id)

  # A script's `{:mount, player, creature_id}`: a mount no spell summoned, on its creature's UnitVehicle
  # (the mount table holds only the creatures a spell summons; on UnitVehicle 0, which has no seat, the client
  # shows the rider standing in the model).
  defp script_effect(state, {:mount, guid, creature_id}),
    do: script_effect(state, {:mount, guid, creature_id, []})

  # With `returns: true` the mount keeps where the rider is now (`return_to`), for `return_pilot/4`; `at: position` has it
  # stand there and not at the rider, `facing: rotation` (with `at`) turned as given. `takes: unit` makes that parked unit
  # the mount (`ride_parked/3`).
  defp script_effect(state, {:mount, guid, creature_id, opts}) do
    back =
      with true <- Keyword.get(opts, :returns, false),
           %Entity{} = entity <- state.entities[guid],
           do: {entity.position, entity.rotation || {0.0, 0.0, 0.0}},
           else: (_ -> nil)

    state
    |> script_effect({:leave_vehicle, guid})
    |> mount_at(guid, Keyword.get(opts, :at), Keyword.get(opts, :facing))
    |> summon_mount(guid, %{
      spell4_id: 0,
      creature_id: creature_id,
      vehicle_id: unit_vehicle(creature_id),
      item_display_id: 0,
      return_to: back,
      takes: Keyword.get(opts, :takes)
    })
  end

  defp script_effect(state, {:dismount, guid}), do: script_effect(state, {:dismount, guid, []})

  defp script_effect(state, {:dismount, guid, opts}),
    do: state |> script_effect({:leave_vehicle, guid}) |> dismount_player(guid, opts)

  defp script_effect(state, {:quest_advance, player, objective_id, amount}),
    do: update_quests(state, player, &PlayerQuests.objective_advanced(&1, objective_id, amount))

  # A unit leaves loot for one player (`{:leave_loot, player, unit, drops}`), where it now is.
  defp script_effect(state, {:leave_loot, player, unit_id, drops}) do
    case Creatures.get(state.zone_creatures, unit_id, now()) do
      %{entity: entity} = unit ->
        at = BezgelorWorld.Zone.CreatureCombat.current_position(unit, now())
        Loot.left(state, player, %{entity | position: at}, drops)

      nil ->
        state
    end
  end

  # A script gives a player an item (`{:give_item, player, item_id, count}`), as GiveItemToPlayer does.
  defp script_effect(state, {:give_item, player, item_id, count}),
    do: apply_state_action(state, player, {:give_item, player, item_id, count})

  defp script_effect(state, {:quest_objective, player, type, data, amount}),
    do: update_quests(state, player, &PlayerQuests.objective(&1, type, data, amount))

  defp script_effect(state, {:reward, player, actions}),
    do: update_quests(state, player, &PlayerQuests.reward(&1, actions))

  defp script_effect(state, {:path_mission, player, mission_id, step}),
    do: update_quests(state, player, &PlayerPaths.advance(&1, mission_id, step))

  defp script_effect(state, {:path_update, player, fun}), do: update_quests(state, player, fun)
  defp script_effect(state, {:player_quests, player, fun}), do: update_quests(state, player, fun)

  defp script_effect(state, {:damage, target, amount, source}) do
    cond do
      not Map.has_key?(state.player_info, target) ->
        elem(damage_creature_in_zone(state, target, source, amount), 1)

      # (A creature's hit does not reach a player in the Void.)
      plane_reaches?(state, source, target) ->
        damage_player(state, target, amount, source)

      true ->
        state
    end
  end

  # A hit nothing saves a player from (a script's `unpreventable: true`, Wrathbone's Inevitable Destruction): no
  # DelayDeath holds it (the mark the end of a hold uses, `death_due`, taken away again at once).
  defp script_effect(state, {:damage, target, amount, source, :unpreventable}) do
    if Map.has_key?(state.player_info, target) do
      state
      |> update_player_info(target, &Map.put(&1, :death_due, true))
      |> damage_player(target, amount, source)
      |> update_player_info(target, &Map.delete(&1, :death_due))
    else
      script_effect(state, {:damage, target, amount, source})
    end
  end

  # -- mounts (BezgelorWorld.Zone.Mounts) ------------------------------------------

  # SummonMount on a living player without a mount (NexusForever
  # Player.CanMount): the mount appears, the player boards and controls it,
  # and the riding skill and mount sprint are cast on it (their
  # MountSpeedMultiplier modifiers last while it rides).
  defp summon_mount(state, guid, effect) do
    with %{mount: nil, ghost: nil, connection: connection, character: character} = info <-
           state.player_info[guid],
         %Entity{health: health} = entity when health > 0 <- state.entities[guid] do
      player = %{
        guid: guid,
        position: entity.position,
        rotation: entity.rotation,
        faction: Map.get(character, :faction_id) || 166,
        character_id: Map.get(character, :id)
      }

      {mount, outbound} = Mounts.summon(player, effect, effect[:takes] || WorldManager.generate_guid(:vehicle))
      outbound = if effect[:takes], do: take_parked(state, guid, mount.guid, outbound), else: outbound
      send_mount_outbound(state, guid, outbound)
      send(connection, {:control_unit, mount.guid, :mount})
      state = put_in(state.player_info[guid].mount, mount)
      deliver(state, guid, Mounts.bar_packets(mount, guid, :mount))
      state = if RunOver.vehicle?(mount.creature_id), do: refresh_gates(state, guid), else: state
      state = DuelHooks.mounted(state, guid)
      send_pilot_visuals(state, guid, mount, true)
      Logger.info("Player #{guid} mounted #{mount.guid} (spell #{mount.spell4_id})")
      BezgelorWorld.Zone.EventHooks.mount(state, :mount_summoned, guid, mount.spell4_id)

      summon = Mounts.summon_spells(mount, Map.get(info, :learned_spells, []))

      Logger.debug(
        "[Mount] #{guid} summon casts spell4 #{inspect(summon)} " <>
          "(mount sprint follows mode: #{Mounts.sprint_follows_mode?(mount)})"
      )

      state =
        summon
        |> Enum.reduce(state, fn spell4_id, state ->
          request = %{spell4_id: spell4_id, user_initiated: false}
          update_caster(state, guid, &Caster.cast(&1, request, &2, now()))
        end)
        # A ground mount sprints as the movement mode says (Zone.Mobility, report 1560).
        |> run_mobility(guid, {:mount, true})

      send_modified_property(state, guid, Mounts.mount_speed_property())
      # (a held vehicle too is moved at its own speed: what already changes the rider's counts from the start)
      if Mounts.held?(mount), do: send_modified_property(state, guid, @move_speed_multiplier)

      if flight = Mounts.flight_spell(mount) do
        # What already changes the pilot's speed counts from the start: the drone was created without it. The flight's
        # spell comes when the client has the drone (a recording: half a second after the boarding).
        send_modified_property(state, guid, @move_speed_multiplier)
        launch = %{spell4_id: flight, user_initiated: false, ride: mount.guid}
        Process.send_after(self(), {:spell_delayed_cast, guid, info.monitor, launch}, @launch_ms)
      end

      state
    else
      _ -> state
    end
  end

  # The parked unit is the mount from now on: who has it is sent no create (a new unit fades in, and in recordings the
  # rider sits on the bike that stood there). Who sees the rider and has it not is; who has it and does not see the rider
  # loses it.
  defp take_parked(state, guid, unit_id, [{:all, create} | boarding]) do
    viewers = BezgelorWorld.CreatureViewers.viewers(unit_id)
    seen = [guid | MapSet.to_list(PlayerViews.seen(player_views(state), guid))]
    near? = fn player -> PlayerViews.settings() == nil or player in seen end

    for {player, %{connection: connection}} <- state.player_info do
      case {near?.(player), connection in viewers} do
        {true, false} -> send_packet_to_player(state, player, create)
        {false, true} -> take_unit(unit_id, connection)
        _ -> :ok
      end
    end

    boarding
  end

  # A view sync that was under way as a parked unit became somebody's mount (`take_parked/4`) still counts it among the
  # creatures its client has. It is no creature any more, and the client keeps it as long as it sees the rider: it leaves
  # the connection's creatures, not the view.
  defp keep_ridden(_state, _viewer, []), do: []

  defp keep_ridden(state, viewer, leaving) do
    seen = if PlayerViews.settings(), do: [viewer | MapSet.to_list(PlayerViews.seen(player_views(state), viewer))], else: Map.keys(state.player_info)
    rides = for player <- seen, %{mount: %{guid: guid}} <- [state.player_info[player]], into: MapSet.new(), do: guid
    {ridden, leaving} = Enum.split_with(leaving, &(&1 in rides))

    with [_ | _] <- ridden, %{connection: connection} <- state.player_info[viewer] do
      for guid <- ridden do
        BezgelorWorld.CreatureViewers.remove(guid, connection)
        send(connection, {:forget_creature, guid})
      end
    end

    leaving
  end

  # The mount key toggles: its press while mounted, or just after the player left the
  # mount (ClientVehicleDisembark, `left_mount_at`), dismounts and summons nothing.
  defp mount_key_dismounts?(%{mount: %{}}), do: true

  defp mount_key_dismounts?(%{left_mount_at: at}) when is_integer(at),
    do: now() - at < @mount_key_toggle_ms

  defp mount_key_dismounts?(_info), do: false

  # The spells an AddSpell effect taught the character (its collection of type "spell").
  defp learned_spells(%{id: id}) when is_integer(id) do
    BezgelorDb.Collections.get_character_spells(id)
  rescue
    _ -> []
  end

  defp learned_spells(_character), do: []

  # Caster.refused_by_state?/2 for the player `guid` as its casts see it.
  defp cast_refused_by_state?(state, guid, request) do
    with %{} = info <- state.player_info[guid],
         %Entity{} = entity <- state.entities[guid] do
      Caster.refused_by_state?(request, spell_unit(state, entity, info))
    else
      _ -> false
    end
  end

  # NexusForever Player.Dismount: the pilot leaves, the mount goes, control
  # returns to the player, who stands where the mount was.
  defp dismount_player(state, guid, opts \\ []) do
    case state.player_info[guid] do
      %{mount: %{} = mount, connection: connection} ->
        # The pilot keeps their caster. End the vehicle's spells before its bar goes away,
        # even if another vehicle with the same bar takes its place in this turn.
        ending = Mounts.ending_spells(mount)

        state =
          if Mounts.fights?(mount),
            do: update_caster(state, guid, &Caster.cancel_vehicle_spells(&1, mount.guid, ending)),
            else: state

        send_mount_outbound(state, guid, Mounts.dismount(mount, opts))

        deliver(
          state,
          guid,
          Mounts.bar_packets(
            mount,
            guid,
            :dismount,
            PlayerAuras.shown_bar(state.player_info[guid], 0)
          )
        )

        send(connection, {:control_unit, nil})
        if Keyword.get(opts, :wreck, false), do: clear_wreck_later(mount.guid)
        state = put_in(state.player_info[guid].mount, nil)
        # A licence that ran out during the ride: the client keeps the mount until here (Zone.RentedMounts).
        RentedMounts.dismounted(state.player_info[guid], mount)

        # The riding spells' lasting modifiers (Spell.AuraEffects keeps them
        # as until-removed auras) end with the ride, as do the spells the ride's
        # summoning spell cast on the rider (Mounts.ride_spells/1: the tutorial
        # hoverboard's Ability Disable) and those of the vehicle itself (Mounts.ending_spells/1).
        state =
          change_player_auras(state, guid, fn info ->
            riding =
              Mounts.riding_spells(Map.get(info, :learned_spells, [])) ++
                Mounts.ride_spells(mount) ++ ending

            PlayerAuras.remove(info, guid, &(&1.spell4_id in riding), :removed)
          end)

        state = state |> remove_board_trail(guid) |> update_player_info(guid, &BoardTrail.clear/1)
        # The ride's end runs the movement mode's sprint again (Zone.Mobility, report 1312).
        state = run_mobility(state, guid, {:mount, false})
        send_pilot_visuals(state, guid, mount, false)
        send_modified_property(state, guid, Mounts.mount_speed_property())
        Logger.info("Player #{guid} dismounted #{mount.guid}")
        state = if RunOver.vehicle?(mount.creature_id), do: refresh_gates(state, guid), else: state
        return_pilot(state, guid, mount, opts)

      _ ->
        state
    end
  end

  # A look a vehicle's bar gives its pilot some time after the cast (Clone 32888: 4 s) does not land on one who is out of
  # it by then: the end of the ride has taken off what was there, and nothing would take this off.
  # A new vehicle can have the very same bar. Only the one that cast the spell can take its look.
  defp still_piloting(landed, info, ride) do
    Enum.reject(landed, fn
      {:apply_aura, _guid, %{disguise: look, spell4_id: spell4_id}} when is_integer(look) ->
        Mounts.vehicle_bar_spell?(spell4_id) and
          (not match?(%{guid: ^ride}, info[:mount]) or
             spell4_id not in Mounts.bar_spells(info[:mount]))

      _ ->
        false
    end)
  end

  # A Disguise of the pilot of a remote-controlled probe came or went: the probe shows it (`Mounts.dress/2`).
  defp dress_probe(state, guid, events) do
    with true <- Enum.any?(events, &BezgelorWorld.Zone.DisguiseAuras.disguise_event?/1),
         %{mount: %{return_to: {_, _}} = mount} = info <- state.player_info[guid] do
      mount = Mounts.dress(mount, BezgelorWorld.Zone.DisguiseAuras.look(info))
      send_mount_outbound(state, guid, [{:all, Mounts.visual_update(mount)}])
      put_in(state.player_info[guid].mount, mount)
    else
      _ -> state
    end
  end

  # Puts the pilot of a remote-controlled probe (`Quest.RemoteProbes`) or a drone (`Quest.PsiDrones`) back where they took
  # it over. Not a dead one of a probe, whose body lies where it fell (a drone's would lie in the air), nor one a taxi takes away (`control_back: false`).
  defp return_pilot(state, guid, %{return_to: {position, {yaw, _, _}}} = mount, opts) do
    with %Entity{health: health} when health > 0 <- state.entities[guid] || :gone do
      if Keyword.get(opts, :control_back, true),
        do: carry(state, guid, position, yaw: yaw),
        else: state
    else
      %Entity{} ->
        if Mounts.flies?(mount), do: carry(state, guid, position, yaw: yaw), else: state

      :gone ->
        state
    end
  end

  defp return_pilot(state, _guid, _mount, _opts), do: state

  defp mount_at(%{entities: entities} = state, guid, {_, _, _} = at, facing) when is_map_key(entities, guid) do
    entity = entities[guid]
    put_in(state.entities[guid], %{entity | position: at, rotation: facing || entity.rotation})
  end

  defp mount_at(state, _guid, _at, _facing), do: state

  # A player's facing lock on a unit (SetRotationFaceUnit), until its next SetRotation.
  defp set_face_unit(state, guid, unit) do
    case state.player_info[guid] do
      %{} = info when unit == nil and not is_map_key(info, :face_unit) -> state
      %{} = info -> put_in(state.player_info[guid], Map.put(info, :face_unit, unit))
      nil -> state
    end
  end

  # The rotation of a player locked on a unit, from `position`; nil without a lock or
  # when the unit is gone.
  defp locked_rotation(state, guid, position) do
    case get_in(state.player_info, [guid, :face_unit]) do
      nil -> nil
      unit -> facing_rotation(state, position, {:face_unit, unit})
    end
  end

  # A facing resolved to a rotation (yaw first, as `BezgelorCore.Telegraph` reads it)
  # for a unit standing at `position`.
  defp facing_rotation(_state, _position, {:rotation, rotation}), do: rotation

  defp facing_rotation(state, position, {:face_unit, unit}) do
    case unit_position(state, unit) do
      nil -> nil
      at -> facing_rotation(state, position, {:face_position, at})
    end
  end

  defp facing_rotation(_state, position, {:face_position, {_, _, _} = at}) do
    if BezgelorCore.Telegraph.distance(position, at) > 0.0,
      do: {BezgelorCore.Telegraph.angle_to(position, at), 0.0, 0.0},
      else: nil
  end

  defp facing_rotation(_state, _position, _facing), do: nil

  # Where a unit of the zone is now (a creature at its current point of its path).
  defp unit_position(state, guid) do
    case Creatures.get(state.zone_creatures, guid, now()) do
      %{entity: %{position: position}} ->
        position

      _ ->
        case Map.get(state.entities, guid) do
          %Entity{position: position} -> position
          _ -> nil
        end
    end
  end

  # A hoverboard rider changed position: its flame trail starts, or ends when the
  # client would no longer be sprinting (Zone.BoardTrail).
  defp board_rider_moved(state, guid) do
    with %{mount: %{} = mount} = info <- state.player_info[guid],
         true <- Mounts.trail?(mount) do
      info = BoardTrail.moved(info, now())
      state = put_in(state.player_info[guid], info)
      wanted? = BoardTrail.wanted?(info, MapSet.member?(state.players_in_combat, guid))

      case {wanted?, BoardTrail.trailing?(info)} do
        {true, false} ->
          request = %{spell4_id: BoardTrail.trail_spell(), target_id: guid, user_initiated: false}
          cast_for(state, guid, request, now())

        {false, true} ->
          remove_board_trail(state, guid)

        _ ->
          state
      end
    else
      _ -> state
    end
  end

  defp remove_board_trail(state, guid) do
    trail = BoardTrail.trail_spell()

    change_player_auras(
      state,
      guid,
      &PlayerAuras.remove(&1, guid, fn a -> a.spell4_id == trail end, :removed)
    )
  end

  defp settle_board_riders(state) do
    Enum.reduce(state.player_info, state, fn
      {guid, %{board_moving?: true}}, state ->
        update_player_info(state, guid, &BoardTrail.settle(&1, now()))

      _, state ->
        state
    end)
  end

  defp move_mount(state, guid, position, rotation) do
    case state.player_info[guid] do
      %{mount: %{} = mount} ->
        put_in(state.player_info[guid].mount, Mounts.moved(mount, position, rotation))

      _ ->
        state
    end
  end

  # -- taxis (BezgelorWorld.Zone.TaxiVehicle) ----------------------------------------

  # A taxi flight's vehicle appears on its pad (else at the player), and the
  # player boards it as its passenger; a mount is left first (the client takes
  # one vehicle at a time), without control of its own unit back: the flight
  # has taken it, and a client moving the unit would ignore the SetPlatform
  # onto the taxi (Mounts.dismount/2). The passenger spell (the ride's random
  # driver lines) lasts until the landing.
  defp board_taxi_vehicle(state, guid, vehicle, at) do
    state = dismount_player(state, guid, control_back: false)

    with %{taxi: nil, ghost: nil} <- state.player_info[guid],
         %Entity{} = entity <- state.entities[guid] do
      at = at || %{}

      player = %{
        guid: guid,
        position: Map.get(at, :position) || entity.position,
        rotation: Map.get(at, :rotation) || entity.rotation
      }

      {taxi, outbound} = TaxiVehicle.board(player, vehicle, WorldManager.generate_guid(:vehicle))
      send_mount_outbound(state, guid, outbound)
      state = put_in(state.player_info[guid].taxi, taxi)

      state =
        if taxi.boarded_unit,
          do: hide_spent_unit(state, guid, taxi.boarded_unit, true),
          else: state

      # A vehicle with an ability shows its bar to its rider (the blimp's Plushie Cannon).
      deliver(state, guid, Mounts.bar_packets(taxi, guid, :mount))
      Logger.info("Player #{guid} boarded taxi #{taxi.guid} (creature #{taxi.creature_id})")

      state =
        case taxi.passenger_spell4_id do
          spell4_id when is_integer(spell4_id) and spell4_id > 0 ->
            # Its effect aims at the primary target (targetFlags 2): the passenger.
            request = %{spell4_id: spell4_id, target_id: guid, user_initiated: false}
            update_caster(state, guid, &Caster.cast(&1, request, &2, now()))

          _ ->
            state
        end

      {{:ok, taxi.guid}, state}
    else
      _ -> {:error, state}
    end
  end

  # The flight comes down onto its destination (a descent of `descent_ms`): the
  # goodbye now, the landing animation so that it ends at the touchdown
  # (:taxi_set_down); the passenger gets off once both are done (:taxi_off),
  # and the taxi goes after its exit (:taxi_vanish). A quest vehicle: set down
  # at the touchdown, the passenger off a beat later, removed once it has
  # stood parked (TaxiVehicle.landing_waits/2, vanish_ms/1).
  defp land_taxi_vehicle(state, guid, position, rotation, descent_ms, ground) do
    case state.player_info[guid] do
      %{taxi: %{} = taxi} ->
        if TaxiVehicle.landing?(taxi) do
          state
        else
          {taxi, outbound} = TaxiVehicle.touchdown(taxi, position, rotation)
          {set_down_ms, off_ms} = TaxiVehicle.landing_waits(taxi, descent_ms)

          {taxi, outbound} =
            if set_down_ms == 0 do
              {taxi, set_down} = TaxiVehicle.set_down(taxi)
              {taxi, outbound ++ set_down}
            else
              Process.send_after(self(), {:taxi_set_down, guid, taxi.guid}, set_down_ms)
              {taxi, outbound}
            end

          send_mount_outbound(state, guid, outbound)
          Process.send_after(self(), {:taxi_off, guid, taxi.guid}, off_ms)
          put_in(state.player_info[guid].taxi, put_in(taxi.landing[:ground], ground))
        end

      _ ->
        state
    end
  end

  # The landing animation, part-way down the descent.
  defp taxi_set_down(state, guid, taxi_guid) do
    case state.player_info[guid] do
      %{taxi: %{guid: ^taxi_guid} = taxi} ->
        {taxi, outbound} = TaxiVehicle.set_down(taxi)
        send_mount_outbound(state, guid, outbound)
        put_in(state.player_info[guid].taxi, taxi)

      _ ->
        state
    end
  end

  defp taxi_off(state, guid, taxi_guid) do
    case state.player_info[guid] do
      %{taxi: %{guid: ^taxi_guid} = taxi} ->
        # (a dead rider's last move can come once it is off, when nothing carries it, and one let off in the air has no
        # way down of its own: `body_carried/4`)
        %{rotation: rotation} = landing = Map.get(taxi, :landing, taxi)
        lies_at = landing[:ground] || landing.position
        state = if state.player_info[guid].ghost, do: body_carried(state, guid, lies_at, rotation), else: state
        send_mount_outbound(state, guid, TaxiVehicle.land(taxi))
        Process.send_after(self(), {:taxi_vanish, taxi_guid}, TaxiVehicle.vanish_ms(taxi))
        state = put_in(state.player_info[guid].taxi, nil)

        deliver(
          state,
          guid,
          Mounts.bar_packets(
            taxi,
            guid,
            :dismount,
            PlayerAuras.shown_bar(state.player_info[guid], 0)
          )
        )

        spell4_id = taxi.passenger_spell4_id

        state =
          if is_integer(spell4_id),
            do:
              change_player_auras(state, guid, fn info ->
                PlayerAuras.remove(info, guid, &(&1.spell4_id == spell4_id), :removed)
              end),
            else: state

        Logger.info("Player #{guid} left taxi #{taxi.guid}")
        state |> ride_over(guid, taxi) |> step_forms(guid)

      _ ->
        state
    end
  end

  # A quest vehicle set its rider down at the end of its route: the rides it ends are done
  # ("Take the first tour of Thayd" 18896, "Ride the Hoverbike to your destination" 12984:
  # BezgelorWorld.Escorts.rides/1, bez-yvb). A flight-path taxi ends none.
  defp ride_over(state, guid, %{kind: :quest_vehicle, creature_id: creature_id}) do
    Enum.reduce(BezgelorWorld.Escorts.rides(creature_id), state, fn {_quest_id, objective_id},
                                                                    state ->
      update_quests(state, guid, &PlayerQuests.objective_advanced(&1, objective_id, 1))
    end)
  end

  defp ride_over(state, _guid, _taxi), do: state

  # -- world vehicles (BezgelorWorld.Zone.VehicleSeats) -------------------------------

  # ClientVehicleBoard: a living player not on a taxi or in another vehicle, within the
  # boarding range of a vehicle unit with the seat it asks for free, sits in it (a mount is
  # left first: the client lets a mounted player board). Boarding uses the unit: its quest
  # and path objectives count as an activation's do (SucceedCSI 6972 "Get in the Stinger"),
  # while the unit stays in the player's view until they get off. A Taxi with a route
  # (BezgelorWorld.VehicleRoutes) flies it instead (`ride_route/5`).
  # Each check carries the words a refusal is logged with (at info: a tester who cannot get in must
  # leave something in the log; guids only).
  defp seat_on_vehicle(state, guid, unit_id, seat_type, seat_position) do
    with {_, %{ghost: nil, taxi: nil} = info} <-
           {"dead, flying or not in the zone", state.player_info[guid]},
         {_, nil} <- {"already in a vehicle", Map.get(info, :vehicle)},
         {_, %Entity{health: health} = entity} when health > 0 <-
           {"no health", state.entities[guid]},
         {_, false} <-
           {"the unit is spent for this player",
            MapSet.member?(Map.get(info, :hidden_units, MapSet.new()), unit_id)},
         {_,
          %{
            entity: %{creature_id: creature_id, position: at} = vehicle_entity,
            spawn_def: spawn_def
          } = creature} <- {"no such unit", Creatures.get(state.zone_creatures, unit_id, now())},
         {_, true} <-
           {"reserved for another player",
            BezgelorProtocol.CreatureView.shown_to?(creature, guid)},
         {_, true} <-
           {"not a vehicle, or destroyed",
            VehicleSeats.vehicle_spawn?(spawn_def) and not AI.dead?(creature.ai)},
         {_, true} <-
           {"out of range",
            distance(entity.position, at) <= VehicleSeats.board_range(creature_id)},
         {_, %{} = vehicle} <- {"no vehicle data", VehicleSeats.vehicle(creature_id)},
         passengers = Map.get(creature, :passengers) || [],
         {_, {_seat_type, _seat_position} = seat} <-
           {"no free seat", VehicleSeats.seat(vehicle, passengers, seat_type, seat_position)} do
      flight =
        VehicleSeats.taxi?(vehicle) &&
          VehicleRoutes.flight(
            state.zone_id,
            creature_id,
            vehicle.unit_vehicle_id,
            vehicle_entity
          )

      cond do
        flight ->
          ride_route(state, guid, unit_id, creature_id, flight)

        VehicleSeats.taxi?(vehicle) or Mounts.vehicle_bar(vehicle_entity) == nil ->
          seat_in_vehicle(state, guid, creature, vehicle, seat)

        true ->
          ride_parked(state, guid, vehicle_entity)
      end
    else
      {reason, _} ->
        Logger.info("[Vehicle] #{guid} can't board #{unit_id}: #{reason}")
        state
    end
  end

  # A Taxi with a route: the player's connection flies it (BezgelorProtocol.TaxiFlight) in a copy
  # of the vehicle that `board_taxi_vehicle/4` creates where it stands, and sets the rider down at
  # the route's end (`land_taxi_vehicle/5`). Boarding uses the unit as a seat does; the vehicle,
  # a world unit, stays for the others and leaves the rider's view once nothing is left for them
  # in it (they ride its copy). One that is under way at once (`VehicleRoutes.as_recorded/2`: the Stinger of 4930) is
  # the parked one itself to its rider: out of their view from when its copy is there until they are set down.
  defp ride_route(state, guid, unit_id, creature_id, flight) do
    flight =
      if flight.taken_in_air, do: put_in(flight, [:vehicle, :boarded_unit], unit_id), else: flight

    with %{connection: connection} = info when is_pid(connection) <- state.player_info[guid] do
      send(connection, {:vehicle_route, Map.put(flight, :map_entry_ref, info[:map_entry_ref])})
    end

    Logger.info(
      "Player #{guid} boarded vehicle #{unit_id} (creature #{creature_id}): flying its route"
    )

    state |> unit_activated(guid, unit_id) |> hide_spent_unit(guid, unit_id)
  end

  # A parked Vehicle whose bar is how its pilot acts (`Mounts.vehicle_bar/1`: Hycrest's Securitybots, Rage Logic's
  # speeders): the player rides one of its own of that kind at once, and has used the parked one. It is not seated in the
  # parked one first: the ride is its own unit, which the client moves. (A rented one is that unit: `takes`.)
  defp ride_parked(state, guid, %{guid: unit_id, creature_id: creature_id} = parked) do
    Logger.info("Player #{guid} rides off on vehicle #{unit_id} (creature #{creature_id})")

    # (one that flies starts where the parked one hangs; `returns: true` keeps the place its pilot boarded from)
    # (one of Road Kill's hoverbikes leaves from where the parked one stood, too, and so does the ravenok of Ravenok Racer)
    opts =
      cond do
        Mounts.flies?(parked) -> [returns: true, at: parked.position]
        Mounts.rented?(parked) -> [at: parked.position, facing: parked.rotation, takes: unit_id]
        Mounts.held?(parked) -> [at: parked.position, facing: parked.rotation]
        true -> []
      end

    state
    |> dismount_player(guid)
    |> script_effect({:mount, guid, creature_id, opts})
    |> unit_activated(guid, unit_id)
    |> then(&if(rides_as_mount?(&1.player_info[guid], unit_id), do: %{&1 | zone_creatures: Creatures.hand_over(&1.zone_creatures, unit_id)}, else: &1))
  end

  defp rides_as_mount?(info, unit_id), do: match?(%{mount: %{guid: ^unit_id}}, info)

  defp unit_vehicle(creature_id) do
    case VehicleSeats.vehicle(creature_id) do
      %{unit_vehicle_id: id} -> id
      nil -> 0
    end
  end

  defp seat_in_vehicle(state, guid, creature, vehicle, {seat_type, seat_position} = seat) do
    %{entity: %{guid: unit_id, creature_id: creature_id, position: at} = vehicle_entity} =
      creature

    passengers = Map.get(creature, :passengers) || []
    entity = state.entities[guid]

    state = dismount_player(state, guid)
    send_mount_outbound(state, guid, VehicleSeats.board(vehicle, unit_id, guid, seat))
    passenger = %{seat_type: seat_type, seat_position: seat_position, unit_id: guid}
    seated = %{entity | position: at, rotation: vehicle_entity.rotation || entity.rotation}

    state = %{
      state
      | zone_creatures:
          Creatures.update(
            state.zone_creatures,
            unit_id,
            &Map.put(&1, :passengers, passengers ++ [passenger])
          ),
        entities: Map.put(state.entities, guid, seated)
    }

    # A Taxi's client has no exit (0x14039e400), and a tester on the Road Kill hoverbike (a Vehicle)
    # found none either and sat there: the server ends every world vehicle ride after
    # `VehicleSeats.ride_ms/0` (:vehicle_ride_over). ClientVehicleDisembark still ends it sooner.
    ride = make_ref()

    Process.send_after(
      self(),
      {:vehicle_ride_over, guid, unit_id, ride},
      VehicleSeats.ride_ms(creature_id)
    )

    bar = VehicleSeats.bar(creature_id)

    # `from` and `at`: where the player stood and where the vehicle stands (`VehicleSeats.set_down/3`).
    seat_info = %{
      guid: unit_id,
      seat_type: seat_type,
      seat_position: seat_position,
      ride: ride,
      bar: bar,
      from: {entity.position, entity.rotation},
      at: at,
      drives: VehicleSeats.drives?(vehicle, seat_type),
      boarded_at: System.monotonic_time(:millisecond)
    }

    state = put_in(state.player_info[guid], Map.put(state.player_info[guid], :vehicle, seat_info))
    if bar, do: deliver(state, guid, [PlayerAuras.action_bar(guid, @vehicle_bar_slot, bar)])

    Logger.info(
      "Player #{guid} boarded vehicle #{unit_id} (creature #{creature_id}, seat #{seat_type}/#{seat_position})"
    )

    unit_activated(state, guid, unit_id)
  end

  # ClientVehicleDisembark in a world vehicle (a Vehicle's exit; a Taxi's client never sends it)
  # or the end of a Taxi ride (:vehicle_ride_over): the player gets down where they boarded it from
  # or drove it to (`VehicleSeats.set_down/3`) and has its movement back; the vehicle stays, and a vehicle that has
  # nothing left for them goes from their view as a used unit does.
  defp leave_vehicle(state, guid) do
    with %{vehicle: %{guid: unit_id} = seat} <- state.player_info[guid] do
      {position, rotation} = vehicle_set_down(state, guid, seat)

      send_mount_outbound(state, guid, VehicleSeats.leave(unit_id, guid, position, rotation))
      state = empty_seat(state, guid)

      # The player stands where the client has just been told, not at the vehicle nor where a movement packet from
      # before the seat may have moved them.
      state = stand_at(state, guid, position, rotation)

      Logger.info("Player #{guid} left vehicle #{unit_id}")
      hide_spent_unit(state, guid, unit_id)
    else
      _ -> state
    end
  end

  defp vehicle_set_down(state, guid, %{guid: unit_id} = seat) do
    vehicle = Creatures.get(state.zone_creatures, unit_id, now())
    VehicleSeats.set_down(seat, vehicle && vehicle.entity, state.entities[guid])
  end

  # Where a player who leaves the zone is saved: the unit, and its place (`Zone.FallDamage.place/3`). A seated rider's
  # unit is at the vehicle, which may stand in a prop (GitHub #2963): saved is where they would get down.
  defp leaving_place(state, guid, entity, place) do
    case state.player_info[guid] do
      %{vehicle: %{from: from} = seat} ->
        # (A delivery cannon sets its rider down at itself for the shot; who comes back later stands beside it.)
        {position, rotation} = down = if seat[:bar], do: from, else: vehicle_set_down(state, guid, seat)
        entity = %{entity | position: position, rotation: rotation || entity.rotation}
        {entity, if(down == from, do: :here, else: place)}

      _ ->
        {entity, place}
    end
  end

  # A seated player is moved elsewhere in the zone (a teleport in the same world, a script's push): the ride ends with
  # it, or its end would put them back at the vehicle. Not `leave_vehicle/2`, which places them there; `packets` are
  # what the client is told instead.
  defp seat_left_behind(state, guid, packets) do
    case state.player_info[guid] do
      %{vehicle: %{guid: unit_id}} ->
        send_mount_outbound(state, guid, packets.(unit_id, guid))
        Logger.info("Player #{guid} was moved out of vehicle #{unit_id}")
        state |> empty_seat(guid) |> hide_spent_unit(guid, unit_id)

      _ ->
        state
    end
  end

  # The player's seat is free again, and its bar goes, back to that of an aura the player still has (a suit's).
  defp empty_seat(state, guid) do
    %{vehicle: %{guid: unit_id} = seat} = info = state.player_info[guid]
    state = put_in(state.player_info[guid], %{info | vehicle: nil})

    if seat[:bar] do
      under = PlayerAuras.shown_bar(state.player_info[guid], @vehicle_bar_slot) || 0
      deliver(state, guid, [PlayerAuras.action_bar(guid, @vehicle_bar_slot, under)])
    end

    free_vehicle_seat(state, unit_id, guid)
  end

  defp stand_at(state, guid, position, rotation) do
    case state.entities[guid] do
      %Entity{} = entity ->
        stood = %{entity | position: position, rotation: rotation || entity.rotation}

        %{
          state
          | entities: Map.put(state.entities, guid, stood),
            spatial_grid: SpatialGrid.update(state.spatial_grid, guid, position)
        }

      _ ->
        state
    end
  end

  # The riders of world vehicle `unit_id` get down (`leave_vehicle/2`) before the unit goes from the zone's
  # view or from the world: it dies, despawns, respawns or is hidden from them. The client keeps a rider's
  # seat until ServerVehiclePassengerRemove (0x1403ed5f9 -> 0x14047bac0); destroying the vehicle entity
  # (0x1403d98f0 -> 0x1403d9590) leaves it, and the client sends ClientVehicleDisembark (0x14039e400) only
  # while the vehicle is in its entity table, so a rider whose vehicle went could never get out (report 2423).
  # A Taxi's ride end (`:vehicle_ride_over`) finds no seat after this and does nothing.
  defp release_rider(state, guid, unit_id) do
    case state.player_info[guid] do
      %{vehicle: %{guid: ^unit_id}} -> leave_vehicle(state, guid)
      _ -> state
    end
  end

  defp release_riders(state, unit_id) do
    for {guid, %{vehicle: %{guid: ^unit_id}}} <- state.player_info, reduce: state do
      state -> leave_vehicle(state, guid)
    end
  end

  defp free_vehicle_seat(state, unit_id, guid) do
    update = fn creature ->
      Map.put(
        creature,
        :passengers,
        Enum.reject(Map.get(creature, :passengers) || [], &(&1.unit_id == guid))
      )
    end

    %{state | zone_creatures: Creatures.update(state.zone_creatures, unit_id, update)}
  end

  # The body of a player who died in a taxi rides on to its end, where the client lays it down. Only its place: this
  # sets off nothing else (no quest's area, trap or pad).
  defp body_carried(state, guid, position, rotation) do
    %Entity{} = entity = state.entities[guid]
    body = %{entity | position: position, rotation: rotation || entity.rotation}

    %{
      state
      | entities: Map.put(state.entities, guid, body),
        spatial_grid: SpatialGrid.update(state.spatial_grid, guid, position)
    }
    |> move_taxi(guid, position, rotation)
  end

  defp move_taxi(state, guid, position, rotation) do
    case state.player_info[guid] do
      %{taxi: %{} = taxi} ->
        put_in(state.player_info[guid].taxi, TaxiVehicle.moved(taxi, position, rotation))

      _ ->
        state
    end
  end

  # The rider `guid` changed the flair of the mount it is on: a ground mount's is shown on the mount, a
  # hoverboard's on its pilot. A change to a mount that is not out shows when it is next summoned.
  defp change_mount_flair(state, guid, pet) do
    with %{mount: %{} = mount} <- state.player_info[guid],
         {:ok, mount} <- Mounts.put_flairs(mount, pet) do
      state = put_in(state.player_info[guid].mount, mount)

      if Mounts.trail?(mount) do
        BezgelorWorld.EquipmentRefresh.refresh_visuals(state, guid)
      else
        send_mount_outbound(state, guid, [{:all, Mounts.visual_update(mount)}])
        state
      end
    else
      _ -> state
    end
  end

  # A hoverboard's board is the pilot's item visual while it rides
  # (NexusForever MountEntity.OnPassengerAdd/Remove).
  defp send_pilot_visuals(state, guid, mount, riding?) do
    with [_ | _] = visuals <- Mounts.pilot_visuals(mount),
         %{character: character} = info <- state.player_info[guid] do
      # (a DisguiseOutfit the player wears and a Disguise it is under stay its look: Zone.OutfitAuras, Zone.DisguiseAuras)
      update = BezgelorWorld.EquipmentRefresh.visual_update(guid, character)

      update =
        %{update | item_visuals: BezgelorWorld.Zone.OutfitAuras.overlay(update.item_visuals, info)}
        |> BezgelorWorld.Zone.DisguiseAuras.dress(info)

      update =
        if riding?, do: %{update | item_visuals: update.item_visuals ++ visuals}, else: update

      send_packet_to_players(state, update)
    end

    :ok
  rescue
    error -> Logger.debug("Pilot visuals for #{guid} not sent: #{Exception.message(error)}")
  end

  # A Transmat Coordinates item taught a teleport (AbilityPackets.transmat_unlock_packets/2): its
  # ability item and ServerSpellUpdate go to the player now, as a mount unlock's do, so the
  # Recall list shows it without a relog. The login book carries it from the collection.
  defp send_transmat_unlock(state, guid, spell4_id) do
    case state.player_info[guid] do
      %{character: character, connection: connection} ->
        for {opcode, data} <- AbilityPackets.transmat_unlock_packets(character, spell4_id),
            do: Connection.send_packet(connection, opcode, data)

      _ ->
        :ok
    end

    state
  rescue
    error ->
      Logger.warning(
        "Transmat #{spell4_id} unlock for #{guid} failed: #{Exception.message(error)}"
      )

      state
  end

  # UnlockMount (NexusForever HandleEffectUnlockMount): the mount spell joins
  # the character's spells (saved in its collection) with its ability item,
  # ServerSpellUpdate and ServerUnlockMount. Already known: nothing (AddSpell
  # refuses a known spell).
  defp unlock_player_mount(state, guid, spell4_id) do
    with %{character: %{id: character_id} = character, connection: connection} <-
           state.player_info[guid],
         true <- is_integer(character_id),
         known = AbilityPackets.mount_abilities(character),
         {:ok, %{base_spell_id: base}} <- BezgelorData.Store.get(:spells, spell4_id),
         false <- base in known,
         {:ok, _} <-
           BezgelorDb.Collections.unlock_character_mount(character_id, spell4_id, "spell") do
      for {opcode, data} <-
            AbilityPackets.mount_unlock_packets(character, spell4_id, length(known)),
          do: Connection.send_packet(connection, opcode, data)

      send(connection, {:mounts_added, [base]})
      Logger.info("Player #{guid} unlocked mount spell #{spell4_id}")
      BezgelorWorld.Zone.EventHooks.mount(state, :mount_unlocked, guid, spell4_id)
      state
    else
      other ->
        Logger.debug("Mount #{spell4_id} not unlocked for #{guid}: #{inspect(other)}")
        state
    end
  rescue
    error ->
      Logger.warning("Mount #{spell4_id} unlock for #{guid} failed: #{Exception.message(error)}")
      state
  end

  defp send_mount_outbound(state, guid, outbound) do
    Enum.each(outbound, fn
      {:player, packet} -> send_packet_to_player(state, guid, packet)
      {:all, packet} -> send_packet_near_player(state, guid, packet, nil)
      {:others, packet} -> send_packet_near_player(state, guid, packet, guid)
    end)
  end
end
