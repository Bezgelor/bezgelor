defmodule BezgelorProtocol.MapEntry do
  @moduledoc """
  What the client is sent when the player is added to a map: on login (after
  character select) and again on every teleport.

  NexusForever `Player.OnAddToMap` + `AddVisible(self)` +
  `SendPacketsAfterAddToMap`: ServerChangeWorld (the client starts loading the
  world; on the Game screen it reinitialises its player data managers),
  character flags (before the entity: the client UI initialises the Holomark
  checkboxes from them), the player's own entity with its path type and
  ServerPlayerChanged, then path, time of day, housing, instance settings,
  movement control, ServerPlayerCreate (inventory, currencies, xp) and the
  spell packets. The client then loads and sends ClientEnteredWorld
  (`BezgelorProtocol.Handler.WorldEntryHandler`).

  Runs in the connection process.
  """

  @compile {:no_warn_undefined,
            [
              BezgelorWorld.Bank.Slots,
              BezgelorWorld.Recall,
              BezgelorWorld.Housing.Login,
              BezgelorWorld.LiveEvents.Plugs,
              BezgelorWorld.Account.Login,
              BezgelorWorld.Spell.PlayerProperties,
              BezgelorWorld.SupplySatchel,
              BezgelorWorld.Tradeskills,
              BezgelorWorld.Crafting,
              BezgelorWorld.Account.TwoStepReward,
              BezgelorWorld.Harvest.StarterTools,
              BezgelorWorld.Quest.QuestLog,
              BezgelorWorld.Zone.PlayerQuests
            ]}

  alias BezgelorProtocol.AbilityPackets
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.PathPackets

  alias BezgelorProtocol.Packets.World.{
    NetworkItem,
    ServerCharacterFlagsUpdated,
    ServerEntityCreate,
    ServerInstanceSettings,
    ServerMovementControl,
    ServerPlayerChanged,
    ServerPlayerCreate,
    ServerSetUnitPathType,
    ServerTimeOfDay,
    ServerTitles,
    ServerWorldEnter
  }

  alias BezgelorDb.{Inventory, Reputations, Titles}

  @typedoc """
  `%{world_id, zone_id, position: {x, y, z}, rotation: {yaw, pitch, roll}}`,
  optionally with `instance_id` (the zone instance of the world, 1 for the open
  world; BezgelorWorld.Instances) and `instance` (its settings: `difficulty`,
  `prime_level`, `flags` for ServerInstanceSettings).
  """
  @type spawn :: map()

  @doc """
  The add-to-map packets for `character` at `spawn`, and the session with the
  character, spawn and ability order recorded for world entry. `cooldowns`
  (`%{spell4_id => remaining_ms}`) are spell cooldowns still running (carried
  over by a teleport). A teleport supplies absolute timers in the
  `cooldown_deadlines` and `shared_cooldown_deadlines` options.

  `opts`: `player_create: false` leaves out ServerPlayerCreate, for a world change
  after login (`BezgelorProtocol.Teleport`). The client keeps what it carries across
  ServerChangeWorld: the change world handler (0x1403b6de0) clears only world-bound
  state (the Ability items, location 4, via 0x1403b7f50; combat pets; the action bar
  shortcuts), not the inventory, money, experience, reputations or entitlements that
  ServerPlayerCreate sets. And the client fires the Lua event `CharacterCreated` on
  every ServerPlayerCreate (0x1403b5f80), which opens the Welcome window and runs the
  first-entry code of 25 addons: retail showed the window at login only. The loading
  screen waits for ServerInstanceSettings (0x1403b67e0 sets +0x6420), not for
  ServerPlayerCreate. The Ability items are re-sent with ServerItemAdd
  (`AbilityPackets.initial_packets/4`) on every entry. NexusForever sends
  ServerPlayerCreate only when the player has no previous map, too.
  (docs/research/2026-10-14-teleport-arrival-and-welcome.md)
  """
  @spec add_to_map(map(), map(), spawn(), map(), keyword()) :: {[{atom(), binary()}], map()}
  def add_to_map(state, character, spawn, cooldowns \\ %{}, opts \\ []) do
    player_create? = Keyword.get(opts, :player_create, true)
    player_guid = BezgelorCore.EntityId.player(character.id)
    now = System.monotonic_time(:millisecond)
    carried = Keyword.get(opts, :cooldown_deadlines, state.session_data[:carried_cooldowns] || %{})
    deadlines = carried_deadlines(carried, recall_cooldowns(character, cooldowns), now)

    cooldowns = for {id, at} <- deadlines, at > now, into: %{}, do: {id, at - now}

    shared_cooldowns =
      for {id, {source, at}} <- Keyword.get(opts, :shared_cooldown_deadlines, %{}),
          at > now,
          into: %{},
          do: {id, {source, at - now}}

    # The 2-Step Verification reward (entitlement 9 and its title) follows the account's
    # 2FA state; synced before the entitlements and titles below are read (#119).
    BezgelorWorld.Account.TwoStepReward.sync(character)

    # A gatherer who owns no tool for its tradeskill gets the Novice one before the items are read.
    BezgelorWorld.Harvest.StarterTools.backfill(character.id)

    # The active title can change during a session (ClientTitleSet, GM commands);
    # the stored one is what the entity shows.
    character = Map.put(character, :title, Titles.active(character.id))

    # The action sets are saved as they change in the zone; the session's copy of
    # the character may be older (a teleport re-enters with it).
    spec = AbilityPackets.spec_state(character)
    character = Map.merge(character, %{active_spec: spec.active, innate_index: spec.innate})

    # Stored items are already at NexusForever locations (EquippedItem index /
    # flat Inventory index); the guid is the database id.
    #
    # World entry also opens the character's session cache: this read (after the writes
    # queued by the last session) is what the zone's `BezgelorWorld.Inventory.load/1`
    # serves until logout (BezgelorDb.WriteBehind, "The session cache").
    # A second selection must leave the existing owner's cache in place.
    # Read the same flushed rows now and take ownership only on admission.
    deferred_inventory = player_create? and BezgelorDb.WriteBehind.session?(character.id)

    items =
      if deferred_inventory,
        do: Inventory.get_items(character.id),
        else: Inventory.seed_session(character.id)

    items = Enum.filter(items, &(&1.container_type in [:equipped, :bag, :bank]))

    inventory = Enum.map(items, &NetworkItem.from_db/1)

    # The player's own entity carries its real health from the first packet:
    # BaseHealth from its class, level and equipment (the zone computes the
    # same properties when the player enters).
    entity_spawn =
      entity_spawn(character, spawn, Enum.filter(items, &(&1.container_type == :equipped)))
    settings = Map.get(spawn, :instance) || %{}
    # ServerHousingBasics and ServerHousingNeighbours; in a residence, its
    # residences, plots, decor and the housing bar (BezgelorWorld.Housing.Login).
    housing = BezgelorWorld.Housing.Login.packets(character, spawn)

    # The decoration the live events that are on put on an open world (BezgelorWorld.LiveEvents.Plugs).
    {live_plug_packets, live_plugs} = BezgelorWorld.LiveEvents.Plugs.map_entry(spawn)

    # The number the client draws the day's rotating quests from: sent at login, and kept with the session
    # because the client keeps it until the next one, or a new quest day (Quest.DayReset).
    daily_seed =
      if player_create?,
        do: BezgelorWorld.Quest.QuestLog.daily_seed(),
        else: state.session_data[:daily_seed]

    packets =
      [
        {:server_world_enter, encode(ServerWorldEnter.from_spawn(spawn))},
        # The character's flags (NexusForever sends Player.Flags): holomark
        # settings, IgnoreDuelRequests (GameLib.IsIgnoringDuelRequests).
        {:server_character_flags_updated,
         encode(%ServerCharacterFlagsUpdated{flags: Map.get(character, :flags) || 0})},
        {:server_entity_create, encode(ServerEntityCreate.from_character(character, Map.put(entity_spawn, :cluster_id, cluster_id(character))))},
        {:server_set_unit_path_type,
         encode(%ServerSetUnitPathType{unit_id: player_guid, path: character.active_path || 0})},
        {:server_player_changed, encode(%ServerPlayerChanged{guid: player_guid, unknown1: 1})},
        # SendPacketsAfterAddToMap: SendInGameTime, then PathManager.SendInitialPackets.
        {:server_time_of_day, encode(ServerTimeOfDay.now())},
        {:server_path_initialise, encode(PathPackets.initialise(character))}
      ] ++
        housing.basics ++
        [
        # The instance's difficulty, prime level and flags (level scaling);
        # zeros in the open world (NexusForever always sends zeros).
        {:server_instance_settings,
         encode(%ServerInstanceSettings{
           difficulty: Map.get(settings, :difficulty, 0),
           prime_level: Map.get(settings, :prime_level, 0),
           flags: Map.get(settings, :flags, 0),
           client_entity_send_update_interval: 125
         })},
        {:server_movement_control,
         encode(%ServerMovementControl{ticket: 1, immediate: true, unit_id: player_guid})}
      ] ++
        # The costumes and the account's unlocked costume items come before ServerPlayerCreate.
        account_packets(BezgelorWorld.Account.Login.before_player_create(character)) ++
        player_create(player_create?, character, inventory) ++
        # NexusForever sends TitleManager.SendTitles right after ServerPlayerCreate.
        [{:server_titles, encode(titles(character.id))}] ++
        AbilityPackets.initial_packets(character, cooldowns, spec, shared_cooldowns) ++
        # Pet flair, account currencies, reward properties and the account inventory follow.
        account_packets(BezgelorWorld.Account.Login.after_player_create(character)) ++
        # The quest log with the map entry (NexusForever QuestManager.SendInitialPackets in
        # SendPacketsAfterAddToMap), before the client evaluates its communicator calls.
        quest_init(player_create?, Map.put(character, :daily_seed, daily_seed)) ++
        [
          # The bank bag slots the bank window unlocks (GameLib.GetNumBankBagSlots). Last, so
          # the count with the character's own slots wins over the account reward table's property 13.
          {:server_reward_property_set, encode(BezgelorWorld.Bank.Slots.packet(character.id))}
        ] ++
        # Tradeskills (ServerProfessionsLoad) and a craft in progress (BezgelorWorld.Tradeskills, Crafting).
        account_packets(tradeskill_packets(character)) ++
        # A residence's state goes with the map entry: the client keeps a housing
        # world's loading screen until it has it (NexusForever ResidenceMapInstance.AddEntity).
        housing.residence ++
        # Likewise the live events' plugs: they carry the ground the player stands on.
        live_plug_packets

    session_data =
      Map.merge(state.session_data, %{
        character_id: character.id,
        character_name: character.name,
        character: character,
        spawn_location: spawn,
        deferred_inventory: deferred_inventory,
        player_guid: player_guid,
        zone_id: spawn.zone_id,
        # The zone instance world entry joins (BezgelorWorld.Instances picked it).
        instance_id: Map.get(spawn, :instance_id) || 1,
        # Its settings (difficulty, prime level, flags): a teleport within it keeps them.
        instance_settings: Map.get(spawn, :instance),
        # Spell cooldowns the zone instance's caster starts with (deadlines):
        # the Recall cooldown survives a logout.
        carried_cooldowns: deadlines,
        daily_seed: daily_seed,
        # The plugs this entry sent, for the zone (Zone.LiveEventPlugs).
        live_plugs: live_plugs,
        # Every inventory rebuild starts a new slot layout, even on the same map.
        map_entry_ref: make_ref(),
        # The action bar slots this entry shows a bar in (the house's), which a late message of the zone left
        # behind must not touch (`BezgelorProtocol.Connection`).
        entry_bars: bar_slots(housing.residence),
        # Ability inventory order: a cast's BagIndex indexes this list.
        abilities: AbilityPackets.abilities(character, AbilityPackets.active_amp_ids(spec)),
        # Unlocked mount spells, from Ability slot AbilityPackets.mount_slot_base().
        mount_abilities: AbilityPackets.mount_abilities(character)
      })

    {packets, %{state | session_data: session_data}}
  end

  # The ShortcutSet slot of each ServerShowActionBar: its first 4 bits.
  defp bar_slots(packets),
    do: for({:server_show_action_bar, <<_::4, slot::4, _::bitstring>>} <- packets, uniq: true, do: slot)

  # ServerQuestInit: at login only, in the same burst as ServerPlayerCreate. The client
  # indexes its communicator calls from the quest states it has: rows 2187 and 7423
  # ("quest not in the log") ring while the log is empty, so with the log arriving after
  # ClientEnteredWorld it rang calls for quests the player had completed (5312, 9763; dev
  # log 2026-10-14 21:22) and then could not answer them. After a world change the client
  # keeps its quest log (ServerChangeWorld never reaches the quest manager), and a second
  # ServerQuestInit would toast "Episode Unlocked" again (docs/research/2026-10-14-teleport-arrival-and-welcome.md).
  defp quest_init(false, _character), do: []

  defp quest_init(true, character) do
    log = BezgelorWorld.Zone.PlayerQuests.load(character)
    [{:server_quest_list, encode(BezgelorWorld.Quest.QuestLog.init_packet(log))}]
  end

  # ServerPlayerCreate: at login only (see add_to_map/5).
  defp player_create(false, _character, _inventory), do: []

  defp player_create(true, character, inventory) do
    [
      {:server_player_create,
       encode(
         ServerPlayerCreate.from_character(
           character,
           inventory,
           Inventory.money(character.id),
           reputations(character.id),
           BezgelorWorld.Account.Login.character_entitlements(character.id)
         )
         |> Map.put(:tradeskill_materials, satchel_slots(character.id))
       )}
    ]
  end

  @doc """
  `spawn` with the player's vitals for its own ServerEntityCreate: full health
  at its maximum, BaseHealth from PlayerProperties (class, level and the
  `equipped` items), so the first packet is already right.
  """
  @spec entity_spawn(map(), spawn(), [map()]) :: map()
  def entity_spawn(character, spawn, equipped) do
    case properties(character, equipped) do
      nil ->
        spawn

      properties ->
        max_health = BezgelorWorld.Spell.PlayerProperties.max_health(properties)

        # Endurance and Dash start full: ResourceMax_0 (9) and ResourceMax_7 (38).
        Map.merge(spawn, %{
          max_health: max_health,
          health: max_health,
          endurance: Map.get(properties, 9),
          dash: Map.get(properties, 38)
        })
    end
  end

  @doc """
  The cluster of the player's own unit on their own client: its guid for the classes whose pets have a frame, the
  Engineer (2) and the Esper (3), which `BezgelorWorld.Zone.Pets` creates in the same cluster; else 0, none. A unit
  frame can then draw the player's pets (Lua Unit:GetClusterUnits). The client chooses the death animation of a unit by its
  having a cluster, so the other classes are left out.
  """
  @spec cluster_id(map()) :: non_neg_integer()
  def cluster_id(%{class: class, id: id}) when class in [2, 3], do: BezgelorCore.EntityId.player(id)
  def cluster_id(_character), do: 0

  defp properties(character, equipped) do
    BezgelorWorld.Spell.PlayerProperties.for_character(character, equipped)
  rescue
    _ -> nil
  end

  # The Recall cooldown outlives a logout (`characters.recall_ready_at`):
  # carried-over cooldowns win when they are longer.
  defp recall_cooldowns(character, cooldowns) do
    Map.merge(BezgelorWorld.Recall.persisted_cooldowns(character), cooldowns, fn _spell, a, b ->
      max(a, b)
    end)
  end

  defp carried_deadlines(carried, cooldowns, now) do
    Enum.reduce(cooldowns, carried, fn {id, ms}, acc ->
      Map.update(acc, id, now + ms, &max(&1, now + ms))
    end)
  end

  # [{Faction2 id, amount}] (NexusForever Player.SendPacketsAfterAddToMap)
  defp reputations(character_id) do
    character_id |> Reputations.list() |> Enum.map(&{&1.faction_id, &1.amount})
  end

  # Every title row, revoked ones flagged (NexusForever TitleManager.SendTitles).
  defp titles(character_id) do
    %ServerTitles{
      titles:
        for t <- Titles.list(character_id) do
          %{title_id: t.title_id, revoked: t.revoked, time_remaining: t.time_remaining}
        end
    }
  end

  # Packet structs as `{opcode, payload}`.
  defp satchel_slots(character_id) do
    character_id |> BezgelorWorld.SupplySatchel.load() |> BezgelorWorld.SupplySatchel.slots()
  rescue
    _ -> []
  end

  defp tradeskill_packets(%{id: id} = character),
    do: BezgelorWorld.Tradeskills.enter_world(id, Map.get(character, :level) || 1) ++ BezgelorWorld.Crafting.resume(id)

  defp account_packets(packets), do: Enum.map(packets, &{&1.__struct__.opcode(), encode(&1)})

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
