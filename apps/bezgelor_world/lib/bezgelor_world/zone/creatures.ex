defmodule BezgelorWorld.Zone.Creatures do
  @moduledoc """
  The creatures of one zone instance: spawns, health, AI and respawns.

  Owned by `BezgelorWorld.Zone.Instance` and only used inside its process, so
  a cast, the creatures it hits and the players they fight are one consistent
  snapshot (NexusForever's per-map ownership). This replaces the global
  CreatureManager process; `BezgelorWorld.CreatureManager` remains as a thin
  API that finds a world's zone instance.

  Side effects stay where the old manager had them: packets go straight to the
  creature's viewers (`BezgelorWorld.CreatureViewers`), and respawn timers are
  messages to the calling process (`{:respawn_creature, guid}`), which is the
  zone instance.
  """

  require Logger

  alias BezgelorCore.{AI, CreatureTemplate, Entity, Spline}
  alias BezgelorData.Store
  alias BezgelorProtocol.{CreatureMovement, CreatureView, ShownHealth, StandingSpells}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorProtocol.Packets.World.ServerEntityStatUpdateInteger, as: StatUpdate
  alias BezgelorWorld.{CreatureViewers, WorldManager}

  alias BezgelorWorld.Spell.{
    AuraPackets,
    Auras,
    DesignedLinks,
    DiminishingReturns,
    InterruptArmor,
    PlayerProperties,
    PropertyModifiers,
    Tether,
    Unit
  }

  alias BezgelorWorld.Zone.{
    CorpseFall,
    CreatureActivity,
    CreatureCombat,
    CreatureGreetings,
    CreatureIndex,
    CreatureRest,
    CreatureShield,
    CreatureTalks,
    CreatureWander,
    Hazards,
    PlayerResources,
    SingleUnits,
    SpawnOverlap,
    Sparring
  }

  @type creature_state :: %{
          entity: Entity.t(),
          template: CreatureTemplate.t(),
          ai: AI.t(),
          spawn_position: {float(), float(), float()},
          respawn_timer: reference() | nil,
          world_id: non_neg_integer() | nil
        }

  @type t :: %__MODULE__{
          world_id: non_neg_integer() | nil,
          creatures: %{non_neg_integer() => creature_state()},
          loaded: boolean()
        }

  # `grid` is a spatial index for in_range/5: cell {cx, cz} => %{guid => true}.
  # `grid_cells` is guid => the cells it is filed in, or :mobile for a creature
  # whose position can't be bounded from its stored state (a patrol spline),
  # which every query checks (`grid_mobile`). nil (a struct not made by new/1):
  # no index, in_range/5 scans every creature. Kept by put/2 and the two deletes.
  #
  # `active` is the set of fighters (combat or evade) and `autonomous` the creatures that can act with no player
  # near (`autonomous?/1`); the tick (`tick/4`) reads them, put/2 and drop/2 keep them. Both are maps
  # guid => true, or nil in a struct that predates them: the first tick rebuilds them (`ensure_indexes/1`).
  # `awake_cells` files the autonomous ones by the cell they are awake or asleep by (`CreatureActivity`), cell =>
  # %{guid => whether it acts between two idle ticks too (`acts_between?/1`)}, and `awake_cell` is each one's
  # {cell, that}. The tick takes the cells round the players and leaves the others alone. `awake_at` is the clock of
  # the last tick with players: after a gap (`ensure_awake/3`) the two are filed anew.
  #
  # `wanderers` is the idle creatures that walk about, by the cell of their home, with the time each may walk next
  # (`CreatureWander.file/3`), kept by put/2 and drop/2.
  # `by_creature` is the units of each creature, creature_id => %{guid => true} (`units_by_creature/1`), kept by
  # put/2 and drop/2 from the first spawn on, or nil in a struct not made by new/1.
  #
  # `ended_auras` are the auras whose end casts a spell (`DesignedLinks.on_end/1`), newest first, until the zone
  # takes them (`take_ended_auras/1`): `{guid, aura}`.
  defstruct world_id: nil,
            creatures: %{},
            loaded: false,
            aura_holders: MapSet.new(),
            ended_auras: [],
            shields_down: MapSet.new(),
            grid: nil,
            grid_cells: %{},
            grid_mobile: %{},
            active: nil,
            autonomous: nil,
            awake_cells: nil,
            awake_cell: nil,
            awake_at: nil,
            by_creature: nil,
            far_view: MapSet.new(),
            # player guid => the last ability of a kit cast at it (`CreatureCombat.t:pack/0`)
            kit_casts: %{},
            wanderers: %{},
            # who notices a player that walks up to them (`CreatureGreetings.t()`), nil before `CreatureGreetings.mark/1`
            greetings: nil

  # Grid cell edge (metres, x/z) and the most cells one query may visit before
  # a full scan is cheaper (a 1 km radius is ~2,600 cells of 40 m).
  @grid_cell 40.0
  # Edge of the cells `awake_cells` files by: `CreatureActivity`'s for this activity range. A tick with another range
  # looks at every autonomous creature.
  @awake_range 200.0
  @awake_cell @awake_range / 2
  # A zone with players uses `awake_cells` four times a second. One that has not for this long (ms) may have run code
  # that did not keep them in the meantime (a version put back by a hot load).
  @awake_gap_ms 10_000
  # The aggro reach of a creature that is not fighting yet: `CreatureCombat` notices a player at 15 m at most, and
  # the prefilter adds the player's hit radius and 2 m (`aggro_candidates/4`).
  @aggro_reach 15.0 + 2.0
  # Metres added to that reach by the spatial prefilter of the tick, over the grid's cells.
  @aggro_margin 4.0
  @grid_max_cells 1024
  # The most cells one creature is filed in; a leg or path whose box covers more is filed as :mobile. A pet's
  # leg can be kilometres long (it leads its owner by the owner's velocity, and a teleport reads as an
  # enormous one): filed cell by cell that was 100,000 cells and a stalled zone, with the index off too.
  @grid_max_box_cells 64

  # How long a unit's used record holds, when it is not killed: a unit that is used up
  # comes back for the player after its respawn time (retail: it is gone for everyone and
  # returns), designed default 5 minutes when the spawn has none.
  @unit_life_ms 300_000

  # The least time a use holds: a used unit may stand on until its own spell takes it away (a construct bay of "Station
  # Optimization" for 9.5 s, and the next one is there 0.3 s later), and it must not count again in that time.
  @least_use_ms 15_000

  @doc """
  How long (ms) a use of the unit holds for the player who used it: its respawn time, else five minutes. A creature
  listed in `creature_respawns.json` whose spawn has the importer's placeholder is back after its own delay, as after
  its death (`Respawn.for_creature/4`), but not before #{@least_use_ms} ms.
  """
  @spec life_ms(map()) :: non_neg_integer()
  def life_ms(creature) do
    ms =
      get_in(creature, [:spawn_def, :respawn_time_ms]) ||
        Map.get(Map.get(creature, :template, %{}), :respawn_time)

    ms =
      if ms == BezgelorWorld.Zone.Respawn.placeholder_ms(),
        do: own_use_ms(creature) || ms,
        else: ms

    if is_integer(ms) and ms > 0,
      do: BezgelorCore.TimeScale.scale_ms(:respawn, ms),
      else: BezgelorCore.TimeScale.scale_ms(:respawn, @unit_life_ms)
  end

  defp own_use_ms(creature) do
    ms = BezgelorData.CreatureRespawns.get(get_in(creature, [:entity, Access.key(:creature_id)]))
    ms && max(ms, @least_use_ms)
  end

  @doc """
  What identifies a unit for the quest log's used-unit record (`quest.used_units`) and
  the path missions' checked units: its Creature2, where it spawns, which life of it this
  is (`incarnation`, new at every spawn and respawn): `{key, period_ms}`. A killed unit
  counts again at once; a used-up one when its respawn period has passed since the use
  (the record's own time, `QuestLog`), as in retail where it is gone and comes back.
  Guids are minted per zone instance and a respawn keeps the guid, so the guid is no
  key. A server restart gives new incarnations (records no longer match: the units
  count again).
  """
  @spec unit_ref(map(), non_neg_integer()) :: {term(), non_neg_integer()} | nil
  def unit_ref(creature, creature_id) do
    case Map.get(creature, :spawn_position) || get_in(creature, [:entity, :position]) do
      {x, y, z} ->
        place = Enum.map([x, y, z], &Float.round(&1 / 1, 1))
        {{creature_id, place ++ [Map.get(creature, :incarnation, 0)]}, life_ms(creature)}

      _ ->
        nil
    end
  end

  @doc "No creatures yet, for `world_id`."
  @spec new(non_neg_integer() | nil) :: t()
  def new(world_id),
    do: %__MODULE__{
      world_id: world_id,
      grid: %{},
      active: %{},
      autonomous: %{},
      awake_cells: %{},
      awake_cell: %{},
      by_creature: %{}
    }

  # -- spawning -------------------------------------------------------------------

  @doc """
  Spawn the world's static creature spawns (once). Returns how many spawned.

  Options (instanced maps, BezgelorWorld.Instances): `spawns:` a list of spawn
  definitions to use instead of the world's (an instance's own spawns),
  `exclude:` Creature2 ids not to spawn (encounters already defeated in a
  saved instance), `entity_types:` `%{creature_id => entity_type}` to send those creatures as
  instead of their spawns' (`InstanceHooks`' NPE turret workaround).
  """
  @spec load_spawns(t(), keyword()) :: {non_neg_integer(), t()}
  def load_spawns(cs, opts \\ [])
  def load_spawns(%__MODULE__{loaded: true} = cs, _opts), do: {0, cs}

  def load_spawns(%__MODULE__{} = cs, opts) when is_list(opts) do
    case Keyword.fetch(opts, :spawns) do
      {:ok, spawns} ->
        spawns = BezgelorWorld.Quest.ChecklistIndex.assign(spawns)
        spawns = spawns |> mark_harvest_units() |> excluding(opts[:exclude]) |> with_entity_types(opts[:entity_types])
        {count, cs} = spawn_from_definitions(cs, spawns)
        Logger.info("Loaded #{count} instance spawns for world #{cs.world_id}")
        {count, %{cs | loaded: true}}

      :error ->
        load_world_spawns(cs, opts[:exclude], opts[:entity_types])
    end
  end

  defp excluding(spawns, nil), do: spawns

  defp excluding(spawns, exclude),
    do: Enum.reject(spawns, &MapSet.member?(exclude, &1.creature_id))

  @doc false
  # The spawns of the creatures in `types` (`%{creature_id => entity_type}`) given that entity type.
  def with_entity_types(spawns, nil), do: spawns
  def with_entity_types(spawns, types) when map_size(types) == 0, do: spawns

  def with_entity_types(spawns, types) do
    Enum.map(spawns, fn s ->
      case Map.fetch(types, s.creature_id) do
        {:ok, type} -> Map.put(s, :entity_type, type)
        :error -> s
      end
    end)
  end

  # The world's spawn list stored for this node (Zone.SpawnDefs), shared by its zones, or, when there is
  # none, built here. The stored list has the `entity_types:` applied (they change a definition before
  # VehicleSeats.mark/2 reads it), so each set of them has its own list.
  defp load_world_spawns(%__MODULE__{world_id: world_id} = cs, exclude, entity_types) do
    case BezgelorWorld.Zone.SpawnDefs.fetch(world_id, entity_types) do
      {:ok, %{defs: defs, designed: designed}} ->
        spawns = excluding(defs, exclude)

        {count, cs} = spawn_from_definitions(cs, spawns)
        cs = spawn_harvest_companions(cs, spawns)

        Logger.info(
          "Loaded #{count} creature spawns for world #{world_id} (#{designed} designed)"
        )

        {count, %{cs | loaded: true}}

      :uncached ->
        load_world_spawns_here(cs, exclude, entity_types)
    end
  end

  defp load_world_spawns_here(%__MODULE__{world_id: world_id} = cs, exclude, entity_types) do
    case world_spawn_defs(world_id) do
      {:ok, defs, designed} ->
        # A designed spawn on a captured one of its creature, or a capture twice, would be two
        # units in one place (SpawnOverlap): the data test keeps the files clean, this is the net.
        defs = reject_overlapping(world_id, defs)

        spawns = defs |> excluding(exclude) |> with_entity_types(entity_types)

        {count, cs} = spawn_from_definitions(cs, spawns)
        cs = spawn_harvest_companions(cs, spawns)

        Logger.info(
          "Loaded #{count} creature spawns for world #{world_id} (#{length(designed)} designed)"
        )

        {count, %{cs | loaded: true}}

      :error ->
        Logger.debug("No spawn data found for world #{world_id}")
        {0, %{cs | loaded: true}}
    end
  end

  @doc false
  # `defs` without the spawns SpawnOverlap drops, which are logged: copies of one NPC as one info
  # line, any other overlap as a warning each. Zone.SpawnDefs builds its stored list with it too.
  def reject_overlapping(world_id, defs) do
    {defs, overlaps} = SpawnOverlap.reject_overlapping(defs, variant_lookup(defs))
    {variants, overlaps} = Enum.split_with(overlaps, &variant_pair?/1)

    if variants != [] do
      dropped =
        variants |> Enum.map(&elem(&1, 1).creature_id) |> Enum.uniq() |> Enum.join(", ")

      Logger.info(
        "[Spawns] world #{world_id}: #{length(variants)} captured spawn point(s) held " <>
          "two copies of one NPC (#{dropped} dropped, one kept)"
      )
    end

    for {kept, dropped, distance} <- overlaps do
      Logger.warning(
        "[Spawns] world #{world_id}: creature #{dropped.creature_id} spawned twice " <>
          "(#{Float.round(distance, 3)} m apart, #{if(dropped[:designed], do: "designed", else: "captured")} one dropped)",
        creature_id: kept.creature_id
      )
    end

    defs
  end

  defp variant_pair?({kept, dropped, _distance}), do: kept.creature_id != dropped.creature_id

  @doc "`variant_key/1` of each creature of the spawns `defs`, looked up once per creature."
  @spec variant_lookup([map()]) :: (non_neg_integer() -> String.t() | tuple() | nil)
  def variant_lookup(defs) do
    keys =
      defs
      |> Enum.map(& &1.creature_id)
      |> Enum.uniq()
      |> Map.new(&{&1, variant_key(&1)})

    &Map.get(keys, &1)
  end

  @giver_receiver_keys for kind <- ["questIdGiven", "questIdReceive"],
                           i <- 0..24,
                           do: :"#{kind}#{String.pad_leading(Integer.to_string(i), 2, "0")}"
  @activate_keys [
    :spell4IdActivate00,
    :spell4IdActivate01,
    :spell4IdActivate02,
    :spell4IdActivate03
  ]
  @activate_prerequisite_keys [
    :prerequisiteIdActivateSpell00,
    :prerequisiteIdActivateSpell01,
    :prerequisiteIdActivateSpell02,
    :prerequisiteIdActivateSpell03
  ]

  @doc """
  The key under which captured spawns of different creatures at one spot are copies of one NPC
  (`BezgelorWorld.Zone.SpawnOverlap`), or nil for a creature that is never merged with another.

    * A creature with no part of its own (no visibility gate, no quest it gives or takes in, no
      activate spell): its name. The Levian Bay soldiers of "Q5865 - Moving Dominion Soldier",
      Human 47165 and Mechari 47167, are captured three times on one spot and one patrol path
      each (report 2003, #1300): both are "Levian Expedition Soldier".
    * A creature shown by a prerequisite (Creature2 `prerequisiteIdVisibility`) or used through an
      activate spell: its name with that prerequisite, those spells and their prerequisites, and the
      TargetGroups it is in. Only a copy the client shows to the same players, that is used the same
      way and counts for the same steps has the same key: the Lowborn Citizens of Quarantine (5646),
      male 24501 and female 24503 (#3027). Quest-state copies differ in the prerequisite, a marker
      and its helper unit in the spell.
    * nil: a unit without a name from the client's text, one that gives or takes in a quest, one with
      a server gate of another kind (`Zone.VisibilityGates`), and a Discovery (`Zone.Discoveries`: the
      tiers share a name and a spell, and turn up different loot).
  """
  @spec variant_key(non_neg_integer()) :: String.t() | tuple() | nil
  def variant_key(creature_id) do
    with {:ok, row} <- Store.get_creature_full(creature_id),
         visibility = Map.get(row, :prerequisiteIdVisibility) || 0,
         # (the gate of its own prerequisite is part of the key)
         gate when gate in [nil, visibility] <-
           BezgelorWorld.Zone.VisibilityGates.gate(creature_id),
         nil <- BezgelorWorld.Zone.Discoveries.tier(creature_id),
         [] <- used_ids(row, @giver_receiver_keys),
         text_id when is_integer(text_id) and text_id > 0 <- Map.get(row, :localizedTextIdName),
         name when is_binary(name) and name != "" <- BezgelorData.Names.text(text_id) do
      case used_ids(row, @activate_keys) do
        [] when visibility == 0 ->
          name

        spells ->
          {name, visibility, spells, used_ids(row, @activate_prerequisite_keys),
           creature_id |> BezgelorWorld.Quest.Relations.target_groups() |> Enum.sort()}
      end
    else
      _ -> nil
    end
  end

  # The columns of `keys` that are set, with their ids.
  defp used_ids(row, keys), do: for(key <- keys, id = Map.get(row, key), id > 0, do: {key, id})

  @doc """
  Every spawn definition of the open world `world_id` as the zone spawns it, before the
  overlap check: the captured creatures, the object spawns that become units
  (collectables, mailboxes, Transmat Terminals, portals, nodes, crafting stations) and the
  designed spawns, with the datacubes the capture lacks (`BezgelorWorld.Lore.DatacubeSpawns`).
  `{:ok, defs, designed}` (`designed` is the designed ones alone), or
  `:error` when the world has no spawn data.

  A world with no captured units still spawns its designed ones: Arcterra (3335), the Northern
  Wastes (1658) and the Crimson Badlands (2997) have no capture, only the derived returns of the
  one-way ships (`designed_scenery.json`), which the zone otherwise never spawned.
  """
  @spec world_spawn_defs(non_neg_integer()) :: {:ok, [map()], [map()]} | :error
  def world_spawn_defs(world_id) do
    designed =
      BezgelorWorld.DesignedSpawns.for_world(world_id) ++
        BezgelorWorld.PropBindings.designed_spawns(world_id) ++
        BezgelorWorld.Zone.Lifts.spawn_defs(world_id) ++
        BezgelorWorld.Lore.DatacubeSpawns.spawn_defs(world_id)

    case captured_or_empty(world_id, designed) do
      {:ok, zone_data} ->
        # The captured platforms that move along a captured path (Zone.Platforms).
        platforms = BezgelorWorld.Zone.Platforms.spawn_defs(world_id, zone_data)

        # Checklist units without a captured QuestChecklistIdx get distinct ones.
        defs =
          (zone_data.creature_spawns ++ collectables(zone_data) ++ platforms ++ designed)
          |> mark_harvest_units()
          |> BezgelorWorld.Quest.ChecklistIndex.assign()
          # Captured units moved where a player can reach them (bez-in1x).
          |> BezgelorWorld.DesignedSpawns.apply_moves(world_id)

        occupants = BezgelorWorld.Quest.Decontamination.spawn_defs(world_id, defs)

        # Captured units on a world prop the capture didn't bind them to (BezgelorWorld.PropBindings).
        defs = BezgelorWorld.PropBindings.apply(defs ++ occupants, world_id)
        scenery = checklist_scenery(defs, world_id) ++ fires(defs)
        # A rare or a quest boss the data holds in several places is one unit (Zone.SingleUnits).
        {:ok, SingleUnits.one_each(defs ++ scenery, world_id), designed ++ occupants ++ scenery}

      :error ->
        :error
    end
  end

  # Fiery Distraction (3886): the capture has the huts (13623) but not their flame
  # model (16726, DisplayInfo 25428). The fire uses the hut's position and captured
  # checklist index; its Creature2 visibility prerequisite 8589 reads that bit.
  defp checklist_scenery(defs, 426), do: checklist_scenery(defs, 13_623, 16_726)

  # Defense Breach (4753, report 2272): the Groundswell Drill's animation reads the
  # checklist bit assigned to its Chua Tunnel Entrance (prerequisite 26533).
  defp checklist_scenery(defs, 51), do: checklist_scenery(defs, 17_549, 20_414)
  defp checklist_scenery(_defs, _world_id), do: []

  defp checklist_scenery(defs, target_id, scenery_id),
    do: stand_on(defs, fn creature_id -> if creature_id == target_id, do: scenery_id end)

  # The fire on each unit a quest has the player burn (`Quest.BurnedUnits`).
  defp fires(defs), do: stand_on(defs, &BezgelorWorld.Quest.BurnedUnits.fire/1)

  # A unit of `scenery.(creature_id)` on the spot of each unit that has one, with its checklist index.
  defp stand_on(defs, scenery) do
    for %{creature_id: target_id, quest_checklist_idx: bit} = target <- defs,
        bit in 0..31,
        scenery_id = scenery.(target_id) do
      target
      |> Map.take([:position, :rotation, :quest_checklist_idx])
      # Like every spawn def it names its factions, here none: the unit's own come from its creature row.
      |> Map.merge(%{
        creature_id: scenery_id,
        entity_type: 10,
        designed: true,
        faction1: nil,
        faction2: nil
      })
    end
  end

  # The world's captured spawn data; a world without any but with designed spawns gets empty data.
  defp captured_or_empty(world_id, designed) do
    case Store.get_creature_spawns(world_id) do
      {:ok, zone_data} ->
        {:ok, zone_data}

      :error when designed != [] ->
        {:ok, %{world_id: world_id, creature_spawns: [], object_spawns: [], resource_spawns: []}}

      :error ->
        :error
    end
  end

  # CollectableUnit (entity type 8) object spawns that aren't creature spawns
  # too: quest objects to gather from, such as the 23 Exile Supply Crates
  # (12919) of "Scattered Supplies" in Northern Wilds. They share the creature
  # entity model (NexusForever CollectableUnitEntityModel) and are activated
  # like any quest object. MailBox objects (entity type 12) are spawned the same
  # way: the player interacts with them (mail, `BezgelorWorld.Mail`), and
  # ServerEntityCreate writes them with their own model (just the creature id).
  # BindPoint objects (entity type 19, the Transmat Terminals) are spawned the
  # same way: the player binds to them (`BezgelorWorld.BindPoint`).
  # Other object-only types (portals) have models of their own and stay unspawned.
  # Platforms are spawned only where the zone moves them (BezgelorWorld.Zone.Lifts, and every one
  # with a captured path, BezgelorWorld.Zone.Platforms), except the
  # open-state props (`@open_state_props`), the exit pads (`@exit_pads`), the ones that stand still
  # (`@standing_platforms`) and those with a record in `speed_pads.json`.
  # Doors stay unspawned too, except the ones a script opens (`@scripted_doors`): a door is
  # shut on spawn (StandState State0) and the client blocks the way where the door's world
  # prop stands (its ActivePropId) until a unit of the door says open, so a door nothing
  # opens would close its place for good.
  @collectable_unit 8
  # Destructible objects (entity type 2): things to shoot to pieces, the Broken Fuselages that lie on the injured of
  # "Edge of Twilight" (BezgelorWorld.Scripts.EdgeOfTwilight).
  @destructible 2
  @mailbox 12
  @bind_point 19
  # HarvestUnit objects (entity type 5): gathering nodes (mining, survivalist,
  # relic hunter, farming) and quest objects to destroy, such as the Fallen
  # Trees of "A Fiery Escape" (BezgelorWorld.Zone.Harvest).
  @harvest_unit 5
  # InstancePortal objects (entity type 14): the way into an instanced map
  # (Stormtalon's Lair's in Galeras) or out of it (BezgelorWorld.Instances).
  @instance_portal 14
  @door 4
  # Door units a script opens: the Icefury Fence Door (16799), opened by the Barrier Control
  # Panel (BezgelorWorld.Scripts.CampIcefuryBarrier), and the Cage Doors of Grimveil Enclave
  # (31974, "Information Extraction" 6660), opened by their own activation
  # (BezgelorWorld.Scripts.GrimveilCageDoors), and the Barkblight Scientist Door of the Everstar
  # Grove's Blighted Tunnel (59086), opened by its two Eldan Security Panels
  # (BezgelorWorld.Scripts.BlightedTunnelPuzzle), and the two doors of the Northern Wilds'
  # Exo-Lab 729: its entrance (11276, BezgelorWorld.Scripts.ExoLab729Entrance) and the Scientist
  # door (18671, BezgelorWorld.Scripts.ExoLab729Puzzle), and First Strike Mine's Explorer Door (17462,
  # BezgelorWorld.Scripts.ExplorerDoor), and the Explorer door of Celestion's Nanite
  # Repository (33455, opened by its controller, BezgelorWorld.Scripts.NaniteRepositoryDoor), Whitevale's
  # Botcave Door (20359, opened by its two Door Control Panels, BezgelorWorld.Scripts.BotcaveDoor), the Deradune
  # Rock Doors (10772: Witchrock Passage and Bloodtalon Perch, opened by their switches,
  # BezgelorWorld.Scripts.DeraduneRockDoors), the Star-Comm Station Door of Levian Bay's Elder Vault (48216,
  # opened by the Platform Control Panel, BezgelorWorld.Scripts.ElderVaultDoor), and Crimson Isle's Exo-Lab 22
  # Dreg Room Door (33410, opened by its keypad and inner panel, BezgelorWorld.Scripts.ExoLab22Door), and the
  # Unstable Ground of Flamedancer Enclave (36236, "A Great Discovery", opened by its own activation,
  # BezgelorWorld.Scripts.UnstableGround), and the cracked floors of Deradune's Lost Caverns (23263, 23715, 23716,
  # 23717: the Explorer door entrances of type 2 that are Door units, opened by an Explorer's use,
  # BezgelorWorld.Scripts.ExplorerSurfaceDoors), the Eldan Door of Blighthaven's Nursery Tower (54035, "Scorched
  # Wings" 9229), opened by its own activation (BezgelorWorld.Scripts.NurseryTowerDoor), the Garden Gate of Thayd's
  # Arborian Gardens (47494), opened by who comes near (BezgelorWorld.Scripts.GardenGate), the Crumbling Floor above the
  # Nursery (52496, "The Never-Ending Corruption" 9013), which breaks under who steps on it
  # (BezgelorWorld.Scripts.CrumblingFloor), and eight kinds of doors a
  # panel or switch beside them opens (16927, 28556, 30039, 31244, 31746, 36981, 39765, 65769,
  # BezgelorWorld.Scripts.PanelDoors), and the force fields of Western Grimvault (51768 and 51770, "Power Corrupts"
  # 8600; 51713 and 51827 to 51829, "Big Game Hunters" 8583), lowered by their switches (BezgelorWorld.Scripts.ContainmentFields).
  # The Eldan Door on the bed of Lake Larallen (31358, the Water Temple's, "Boon of Hydris" 6785) opens by itself for who
  # has something to do inside (BezgelorWorld.Scripts.WaterTempleDoor).
  # The switches in the ships also control the paddock fields (42455, 46982, BezgelorWorld.Scripts.ShipDepartments).
  # The Sinkhole over Grimbone Tomb (37377, "Corrupted Reconnaissance" 7616) is a hole a player climbs into, not a way
  # that opens: it moves its user as an exit unit of `objective_teleports.json` does.
  # So do the three ladders out of Cragroach Cavern (37802 to 37804, "Secret Tunnel Micro Exit").
  @scripted_doors [
    10_772,
    11_276,
    16_799,
    16_927,
    17_462,
    18_671,
    20_359,
    23_263,
    23_715,
    23_716,
    23_717,
    28_556,
    30_039,
    31_244,
    31_358,
    31_746,
    31_974,
    33_410,
    33_455,
    36_236,
    36_981,
    37_377,
    37_802,
    37_803,
    37_804,
    39_765,
    42_455,
    46_982,
    47_494,
    48_216,
    51_713,
    51_768,
    51_770,
    51_827,
    51_828,
    51_829,
    52_496,
    54_035,
    59_086,
    65_769
  ]
  # A door nothing opens but a quest: no activate spell, no script, and a Creature2 AnimState
  # prerequisite that reads the quest log only (`VisibilityGates.quest_gate?/1`). The client's data
  # says the door is open for a player in that quest state; a door's StandState is one for all who
  # see it, so the door is spawned open (`quest_door?/1`). The Eldan Door of Research Station
  # Tideborn (30885, prerequisite 13048: Knock Knock 6734 taken), in front of the quest's teleporter
  # into the tower (#996), is the one such door of the captures. Designed
  # (docs/design/designed-values.md, "Research Station Tideborn").
  # Doors that stand open until their script shuts them: the Granok Drop Pod Doors of the Landing Site (13867,
  # "Granok Drop Pod Doors - Northern Wilds"), four units on four map props of an unseen model
  # (PRP_DropPod_GenericBlueOrangeCollider_000), the solid body of a landed pod. The client asks a door's prop for
  # its collision only while the door unit's StandState is State0 (0x14046e3c4, 0x14038d520); without the unit the
  # prop is solid all the time. Shut while a pod stands there (BezgelorWorld.Scripts.LandingSiteDropPods).
  # Crimson Isle has one more (25768, prop 1118721) by the holdout "Battlebot Brawl", where no pod is placed: open.
  @pod_doors [13_867, 25_768]
  @platform 11
  # Platform units that are a world prop's open look: Creature2 26859 "Q5866 - Gate - Levian Bay -
  # ACT III", the gate in front of the Exile transport ship of "A Daring Escape" (5866). The unit
  # stands on the gate's map prop (ActivePropId 1156734) and its Creature2 row puts
  # AP_State1_Idle (ModelSequence 1120) first in its animation priority with no prerequisite, so
  # the client plays the gate model's open frames for it (WildStar64.exe 0x14046c700 picks that
  # sequence, 0x14046e720 plays it); without the unit the client keeps the map's own prop, shut.
  # Who sees it is a quest gate (`BezgelorWorld.Zone.VisibilityGates`): the unit is the gate open.
  @open_state_props [26_859]
  # Platform units a player leaves by walking onto (`BezgelorWorld.Zone.PortalPads.walk_in_door?/1`): Creature2
  # 33884 "Exit Teleporter - Ellevar - T2E3 - Q6882 Obj2 - Active Prop", the one Platform among the captures that
  # `objective_teleports.json` names as an exit. Unspawned, the pad would neither light nor move anyone.
  @exit_pads [33_884]
  # A Platform unit that the client sets down on what is under it, as it does a creature: the captured height of the
  # interrogation table of "The Truth Comes Out" (25328, quest 3753) is inside the map's own trestle, and a recording
  # of the quest shows it standing on the trestle's planks, with the prisoner on it.
  @settled_platforms [25_328]
  # Platform units that stand still, with no path and no map prop of their own: where the capture has it, the Eldan
  # platform in the chamber behind the glass of Exo-Lab 79's Broodlab (33300), which the Terminite Queen of
  # "Terminated!" (5696) stands on in a recording of the quest; and the Dominion Holotable under Varonia Cazalon's
  # hologram (48939, "Q6340 Trial of Strength", `designed_scenery.json`); and the empty cage of the XAS Forward Camp
  # (16853, "Cage - Q4510 - Empty"), which the cage with the captive (16838) takes the place of (`VisibilityGates`).
  # The nine Pumera Training Pens of Wilderrun (39795), scan targets of the Scientist's "Torine Culture" (2341), are
  # Platforms in the capture too, most of them bound to the map's own pen.
  # And Kendra Fellrock's cage in the Noxbane Prison Camp (17917, "Leave No Man Behind" 4799), bound to the map's own cage.
  # And the two transporters of the Water Temple (31897, "The Sunken Temple" 6794): the map has a pad of its own only
  # under the one beside the Bohemoth, the one in the main room is this unit alone.
  @standing_platforms [33_300, 48_939, 16_853, 39_795, 17_917, 31_897]
  @plain_object_types [@mailbox, @bind_point, @instance_portal, @harvest_unit]
  # A harvest node's creature has no activate spell in the client's tables
  # (Creature2 spell4IdActivate00 = 0), so the client builds no "F" entry for it.
  # An invisible unit carrying the generic Activate spell (1817) is spawned on
  # the node, as the house door and the exit pad are (creature 6153).
  @harvest_companion 6_153
  @invisible_display 21_780

  # Creature spawns can carry the same Creature2 harvesting metadata as object
  # spawns. The harvesting table is authoritative: send those units to the
  # client as HarvestUnit (5), otherwise the client treats ore/relic nodes as
  # ordinary attackable NonPlayer creatures and the gather interaction never
  # becomes available. This also covers duplicate object spawns filtered by
  # collectables/1 because their creature-spawn counterpart is retained.
  defp mark_harvest_units(spawns) do
    Enum.map(spawns, fn spawn ->
      if BezgelorData.Tradeskills.harvest_node(spawn.creature_id) do
        Map.put(spawn, :entity_type, @harvest_unit)
      else
        spawn
      end
    end)
  end

  @doc """
  The captured Platform units of a world's spawns (`zone_data`) that the zone places by name (`placed_platform?/1`),
  for whoever asks where a creature stands (`BezgelorWorld.TeleportShortcuts`).
  """
  @spec placed_platforms(map()) :: [map()]
  def placed_platforms(zone_data),
    do: Enum.filter(Map.get(zone_data, :object_spawns, []), &placed_platform?/1)

  defp collectables(zone_data) do
    known =
      MapSet.new(zone_data.creature_spawns, fn s -> {s.creature_id, rounded(s.position)} end)

    for s <- Map.get(zone_data, :object_spawns, []),
        Map.get(s, :entity_type) in [
          @destructible,
          @collectable_unit,
          @mailbox,
          @bind_point,
          @instance_portal,
          @harvest_unit
        ] or
          scripted_door?(s) or quest_door?(s) or pod_door?(s) or crafting_station?(s) or
          placed_platform?(s),
        not MapSet.member?(known, {s.creature_id, rounded(s.position)}),
        do: plain(s)
  end

  defp plain(s) do
    cond do
      crafting_station?(s) -> Map.put(s, :plain, true)
      Map.get(s, :entity_type) == @platform and s.creature_id in @settled_platforms -> Map.put(s, :plain, true)
      # On recordings of the live game its attacker is in no fight and gets no experience or loot for it. That whoever
      # hit it has a share in the kill is ours, as for a unit that fights.
      Map.get(s, :entity_type) == @destructible -> Map.merge(s, %{plain: true, no_loot: true, no_experience: true, shared_kill: true})
      # Kept where the map's prop stands, as the lifts are: not lowered onto the terrain.
      placed_platform?(s) -> Map.merge(s, %{plain: true, keep_height: true})
      quest_door?(s) -> Map.put(s, :door_open, true)
      pod_door?(s) -> Map.put(s, :door_open, true)
      true -> s
    end
  end

  defp scripted_door?(%{entity_type: @door, creature_id: id}), do: id in @scripted_doors
  defp scripted_door?(_), do: false

  defp quest_door?(%{entity_type: @door, creature_id: id}) when id not in @scripted_doors do
    case Store.get_creature_full(id) do
      {:ok, creature} ->
        Enum.all?(0..3, &((Map.get(creature, :"spell4IdActivate0#{&1}") || 0) == 0)) and
          BezgelorWorld.Zone.VisibilityGates.quest_gate?(
            Map.get(creature, :prerequisiteIdAnimState) || 0
          )

      _ ->
        false
    end
  end

  defp quest_door?(_), do: false

  defp pod_door?(%{entity_type: @door, creature_id: id}), do: id in @pod_doors
  defp pod_door?(_), do: false

  # One with a record in `speed_pads.json` too: the Airshrooms of Wilderrun (28047, 28417), which launch whoever
  # jumps on them (`Zone.SpeedPads`).
  defp placed_platform?(%{entity_type: @platform, creature_id: id}),
    do:
      id in @open_state_props or id in @exit_pads or id in @standing_platforms or
        id in @settled_platforms or match?({:ok, _}, Store.get_speed_pad(id))

  defp placed_platform?(_), do: false

  # Crafting stations (Simple objects, entity type 10, whose creature has a
  # Creature2.tradeSkillIdStation: the Crafting Stations and Cooking Grills of the
  # cities and hubs): the client opens its crafting windows near one and names it
  # in its craft messages (BezgelorWorld.Crafting).
  defp crafting_station?(%{entity_type: 10, creature_id: id}),
    do: BezgelorData.Tradeskills.station(id) != nil

  defp crafting_station?(_), do: false

  defp rounded(position), do: Enum.map(position, &Float.round(&1 / 1, 1))

  @doc "Spawn the creatures of one area of the world."
  @spec load_area_spawns(t(), non_neg_integer()) :: {non_neg_integer(), t()}
  def load_area_spawns(%__MODULE__{} = cs, area_id) do
    cs.world_id
    |> Store.get_spawns_in_area(area_id)
    |> then(&spawn_from_definitions(cs, &1))
  end

  @doc "Spawn a creature from a CreatureTemplate (test templates, encounter adds)."
  @spec spawn(t(), non_neg_integer(), {float(), float(), float()}) ::
          {{:ok, non_neg_integer()} | {:error, term()}, t()}
  def spawn(%__MODULE__{} = cs, template_id, position) do
    case CreatureTemplate.get(template_id) do
      nil ->
        {{:error, :template_not_found}, cs}

      template ->
        guid = WorldManager.generate_guid(:creature)

        entity = %Entity{
          guid: guid,
          type: :creature,
          name: template.name,
          display_info: template.display_info,
          faction: faction_to_int(template.faction),
          level: template.level,
          position: position,
          creature_id: template_id,
          health: template.max_health,
          max_health: template.max_health
        }

        creature_state = %{
          entity: entity,
          template: template,
          ai: AI.new(position),
          spawn_position: position,
          incarnation: System.unique_integer([:positive, :monotonic]),
          respawn_timer: nil,
          world_id: cs.world_id
        }

        Logger.debug("Spawned creature #{template.name} (#{guid}) at #{inspect(position)}")
        {{:ok, guid}, put(cs, creature_state)}
    end
  end

  @doc """
  Spawn a creature of Creature2 `spawn_def.creature_id` at `spawn_def.position`
  (`[x, y, z]`), built from the game data like the world's static spawns
  (scripted adds, world bosses). `respawn_time_ms` 0 (the default) means it
  doesn't come back after death. Other spawn_def keys as static spawns:
  `faction1`, `faction2`, `entity_type`, `stat_overrides`, `rotation`.

  A spawn that names no `entity_type` is a NonPlayer unit (0), except a creature whose
  Creature2 is a CollectableUnit (CreationTypeEnum 8), which is created as one, as the
  captured CollectableUnits are (`dynamic_entity_type/1`).
  """
  @spec spawn_dynamic(t(), map()) :: {{:ok, non_neg_integer()} | {:error, term()}, t()}
  def spawn_dynamic(%__MODULE__{} = cs, spawn_def) do
    spawn_def =
      Map.merge(
        %{respawn_time_ms: 0, entity_type: dynamic_entity_type(spawn_def[:creature_id])},
        spawn_def
      )

    case spawn_creature_from_def(spawn_def, cs.world_id) do
      {:ok, creature_state} ->
        # Static entities (doors, objects) don't wander; scripted units stand
        # still until their script moves them.
        creature_state = %{
          Map.drop(creature_state, [:wander, :wander_at])
          | ai: AI.new(creature_state.spawn_position, wander_enabled: false)
        }

        {{:ok, creature_state.entity.guid}, put(cs, creature_state)}

      {:error, reason} ->
        {{:error, reason}, cs}
    end
  end

  @doc """
  Remove a creature for good (a script despawn, a dismissed pet): its viewers are sent
  ServerEntityDestroy and forget it, its respawn timer is cancelled.
  """
  @spec remove(t(), non_neg_integer()) :: t()
  def remove(%__MODULE__{} = cs, guid) do
    case Map.get(cs.creatures, guid) do
      nil ->
        cs

      creature_state ->
        if creature_state.respawn_timer, do: Process.cancel_timer(creature_state.respawn_timer)

        data = encode_packet(%BezgelorProtocol.Packets.World.ServerEntityDestroy{guid: guid})

        for pid <- CreatureViewers.viewers(guid) do
          BezgelorProtocol.Connection.send_packet(pid, :server_entity_destroy, data)
          send(pid, {:forget_creature, guid})
          CreatureViewers.remove(guid, pid)
        end

        drop(cs, guid)
    end
  end

  # -- reads ----------------------------------------------------------------------

  @doc "A creature, at where it is now, or nil."
  @spec get(t(), non_neg_integer(), integer()) :: creature_state() | nil
  def get(%__MODULE__{} = cs, guid, now) do
    case Map.get(cs.creatures, guid) do
      nil -> nil
      creature_state -> at_current_position(creature_state, now)
    end
  end

  @doc """
  The Creature2 ids of the units among `guids` that stand in this zone (`nil` for a unit that is not a
  creature of it): a spell's hit list as Creature2 ids, for rules that name creatures rather than units.
  """
  @spec creature_ids(t(), [non_neg_integer()]) :: [non_neg_integer()]
  def creature_ids(%__MODULE__{} = cs, guids) do
    for guid <- guids,
        id = creature_id(Map.get(cs.creatures, guid)),
        is_integer(id) and id > 0,
        do: id
  end

  @doc "Every creature (as stored)."
  @spec list(t()) :: [creature_state()]
  def list(%__MODULE__{} = cs), do: Map.values(cs.creatures)

  @doc "How many creatures."
  @spec count(t()) :: non_neg_integer()
  def count(%__MODULE__{} = cs), do: map_size(cs.creatures)

  @doc """
  The units of each creature in the map (dead ones included): `%{creature_id => %{guid => true}}`, without the
  creatures that have none. Read from the index; a map without one (a fixture) is walked.
  """
  @spec units_by_creature(t() | map()) :: %{non_neg_integer() => %{non_neg_integer() => true}}
  def units_by_creature(%{by_creature: index}) when is_map(index), do: index

  def units_by_creature(%{creatures: creatures}),
    do:
      Enum.reduce(creatures, %{}, fn {guid, c}, index ->
        file_unit(index, guid, creature_id(c))
      end)

  @doc """
  The units of the creatures `creature_ids` (dead ones included), `[{guid, creature}]` in ascending guid, each unit
  once however often its creature is listed. Only those units are looked at, not every creature of the map.
  """
  @spec units_among(t() | map(), [non_neg_integer()]) :: [{non_neg_integer(), creature_state()}]
  def units_among(%{creatures: creatures} = cs, creature_ids) do
    index = units_by_creature(cs)
    guids = for id <- Enum.uniq(creature_ids), {guid, true} <- Map.get(index, id, %{}), do: guid
    for guid <- Enum.sort(guids), %{} = c <- [Map.get(creatures, guid)], do: {guid, c}
  end

  @doc "Where the units of creature `creature_id` are now, each with its yaw (a dead one: where it fell)."
  @spec units_of(t(), non_neg_integer()) :: [{{number(), number(), number()}, number()}]
  def units_of(%__MODULE__{} = cs, creature_id) do
    for {guid, true} <- cs |> units_by_creature() |> Map.get(creature_id, %{}),
        %{entity: %{position: position, rotation: {yaw, _, _}}} <- [Map.get(cs.creatures, guid)],
        do: {position, yaw}
  end

  @doc """
  Live creatures within range of a position, where they are now. With
  `include_dead`, corpses too: a dead creature stays visible until it respawns
  (NexusForever keeps dead units on the map), so player views want them while
  spells don't.
  """
  @spec in_range(t(), {float(), float(), float()}, float(), boolean(), integer()) ::
          [creature_state()]
  def in_range(%__MODULE__{} = cs, position, range, include_dead, now) do
    %{use: use?, check_every: every} = CreatureIndex.settings()

    cond do
      every > 0 and CreatureIndex.sample?(every) ->
        # The check: both ways, the full walk's answer is given (see Zone.CreatureIndex).
        walked = in_range_walk(cs, position, range, include_dead, now)
        indexed = in_range_index(cs, position, range, include_dead, now)
        CreatureIndex.check(cs.world_id, walked, indexed)
        walked

      use? ->
        in_range_index(cs, position, range, include_dead, now)

      true ->
        in_range_walk(cs, position, range, include_dead, now)
    end
  end

  @doc """
  The units `in_range/5` gives (corpses left out) that are of one of the creatures `creature_ids`, found
  through `units_by_creature/1`: only those creatures' units are looked at, not the zone's.
  """
  @spec in_range_of(t(), [non_neg_integer()], {float(), float(), float()}, float(), integer()) ::
          [creature_state()]
  def in_range_of(%__MODULE__{} = cs, creature_ids, position, range, now) do
    index = units_by_creature(cs)

    for creature_id <- Enum.uniq(creature_ids),
        {guid, _} <- Map.get(index, creature_id, %{}),
        creature_state =
          in_range_check(Map.get(cs.creatures, guid), position, range, false, now),
        do: creature_state
  end

  @doc """
  `in_range/5` as a full walk of every creature (the answer before the index). The creatures come in map
  order. Exposed for the equality tests and the check; `in_range/5` chooses between the two.
  """
  @spec in_range_walk(t(), {float(), float(), float()}, float(), boolean(), integer()) :: [
          creature_state()
        ]
  def in_range_walk(%__MODULE__{} = cs, {qx, qy, qz} = position, range, include_dead, now) do
    # Every spell cast asks this over the whole zone (28,000 creatures on world 51), so the work per
    # creature is kept small: a creature that is not moving is where it is stored (no current position
    # to work out), and one clearly out of range on an axis is passed over before the distance. The
    # answer is the same as working out every creature's current position and distance: the axis test
    # only passes over creatures whose distance is certainly over the range (the margin covers rounding),
    # and the rest go through `AI.distance/2` as before.
    reach = range * (1 + 1.0e-9) + 1.0e-9

    # (`:maps.fold/3` walks the map in the same order as a comprehension over it.)
    near =
      fn _guid, creature_state, acc ->
        {x, y, z} = current = position_now(creature_state, now)

        if abs(qx - x) <= reach and abs(qz - z) <= reach and abs(qy - y) <= reach and
             (include_dead or not AI.dead?(creature_state.ai)) and
             not Map.get(creature_state, :despawned, false) and
             AI.distance(current, position) <= range,
           do: [put_in(creature_state.entity.position, current) | acc],
           else: acc
      end

    near |> :maps.fold([], cs.creatures) |> :lists.reverse()
  end

  @doc """
  `in_range/5` from the spatial index: only the creatures filed in the cells the range touches are tested,
  with the same test as the walk. The creatures come in no particular order. A range so wide that the walk
  is cheaper, or a struct without an index, walks.
  """
  @spec in_range_index(t(), {float(), float(), float()}, float(), boolean(), integer()) :: [
          creature_state()
        ]
  def in_range_index(%__MODULE__{} = cs, position, range, include_dead, now) do
    case grid_candidates(cs, position, range) do
      :all ->
        in_range_walk(cs, position, range, include_dead, now)

      guids ->
        for guid <- guids,
            creature_state = Map.get(cs.creatures, guid),
            creature_state = in_range_check(creature_state, position, range, include_dead, now),
            do: creature_state
    end
  end

  # The creature where it is now if in_range/5 takes it, else nil.
  defp in_range_check(nil, _position, _range, _include_dead, _now), do: nil

  defp in_range_check(creature_state, position, range, include_dead, now) do
    if (include_dead or not AI.dead?(creature_state.ai)) and
         not Map.get(creature_state, :despawned, false) do
      current = position_now(creature_state, now)

      if AI.distance(current, position) <= range,
        do: put_in(creature_state.entity.position, current)
    end
  end

  # What `BezgelorProtocol.CreatureView` reads of a creature (`packets_for/1`, `shown_to?/2`, and the guid of
  # `enter_world/3`), listed here so that nothing else goes to a connection. A field the view starts to read
  # must be added to the list (`BoundedZoneRepliesTest` builds creatures with state of every kind and
  # compares the packets).
  @view_keys [
    :announced_target,
    :burrowed_display,
    :entity,
    :template,
    :ai,
    :move,
    :spawn_def,
    :tag,
    :node_display,
    :mimic,
    :scurried,
    :pose,
    :held_stand,
    :still,
    :door_open,
    :platform,
    :aboard,
    :passengers,
    :creature_row,
    :max_shield,
    :shield,
    :held_casts,
    :thawed,
    :spawn_position
  ]
  @view_entity_keys [
    :guid,
    :name,
    :account_id,
    :creature_id,
    :display_info,
    :outfit_info,
    :faction,
    :level,
    :health,
    :max_health,
    :position,
    :rotation
  ]
  @view_ai_keys [
    :state,
    :movement_path,
    :movement_start_time,
    :movement_duration,
    :patrol_speed,
    :wander_speed,
    :patrol_spline
  ]
  @view_spawn_keys [
    :active_prop_id,
    :birth,
    :display_info,
    :entity_type,
    :faction1,
    :faction2,
    :health,
    :interrupt_armor_max,
    :keep_height,
    :mode,
    :only_for,
    :pet,
    :outfit_info,
    :owner,
    :quest_checklist_idx,
    :raised,
    :riding,
    :scale,
    :socket_id,
    :stat_overrides,
    :swims,
    :unit_vehicle_id,
    :vendor,
    :visible_items,
    :wears
  ]

  @doc """
  A creature's state as a player's connection needs it to create the creature
  (`BezgelorProtocol.CreatureView.packets_for/1`): only what the view reads, and of the entity, the AI and
  the spawn definition only the fields it reads. A reply leaves the zone by copy, and the copy does not
  share: whatever a creature's state points at (auras, a script's context, a caster, a patrol's waypoint
  list) arrives whole, once for every place that holds it. A view of a populated zone multiplied past a
  connection's heap limit (134,217,728 words, 1 GiB) in #2490 and again in #2551. The packets are the same:
  `BoundedZoneRepliesTest` compares them byte for byte.
  """
  @spec view_state(creature_state()) :: creature_state()
  def view_state(%{} = creature_state) do
    view = Map.take(creature_state, @view_keys)

    view
    |> project(:entity, @view_entity_keys)
    |> project(:ai, @view_ai_keys)
    |> project_route()
    |> project_move()
    |> project(:spawn_def, @view_spawn_keys)
    |> project_pet()
    |> project_look(Map.get(creature_state, :auras))
  end

  # Of its auras only those that change its look (`CreatureView.look/1`) or that it wears an outfit by.
  defp project_look(view, %{} = auras) when map_size(auras) > 0 do
    case for {id, aura} <- auras,
             is_map_key(aura, :look) or outfit?(aura),
             into: %{},
             do: {id, Map.take(aura, [:look, :outfit_info, :weapon_display, :applied_at])} do
      looks when map_size(looks) > 0 -> Map.put(view, :auras, looks)
      _ -> view
    end
  end

  defp project_look(view, _auras), do: view

  defp outfit?(aura),
    do: (Map.get(aura, :outfit_info) || 0) > 0 or (Map.get(aura, :weapon_display) || 0) > 0

  @unit_entity_keys [
    :guid,
    :type,
    :name,
    :creature_id,
    :level,
    :health,
    :max_health,
    :is_dead,
    :faction,
    :position
  ]

  @doc """
  A creature's state as the connection-side callers of `Zone.Instance.get_unit/2` read it: its position,
  its creature id, its health, its AI state and the three it has most threat against, whether it is
  despawned or holds a leash point, the entity type of its spawn, and the player it is there for alone
  (`only_for`). A unit the whole state of which would be copied to a connection is a unit whose state a
  player's long play has grown (#2551).
  """
  @spec unit_state(creature_state() | nil) :: map() | nil
  def unit_state(nil), do: nil

  def unit_state(%{} = creature_state) do
    ai = Map.get(creature_state, :ai)

    top_threat =
      case ai do
        %{threat_table: %{} = table} ->
          table |> Enum.sort_by(fn {_guid, threat} -> -threat end) |> Enum.take(3) |> Map.new()

        _ ->
          %{}
      end

    %{
      entity: project_part(Map.get(creature_state, :entity), @unit_entity_keys),
      ai: project_part(ai, [:state, :target_guid]) |> put_threat(top_threat),
      spawn_def: Map.take(Map.get(creature_state, :spawn_def) || %{}, [:entity_type, :only_for]),
      despawned: Map.get(creature_state, :despawned, false),
      leash_position: Map.get(creature_state, :leash_position)
    }
  end

  defp put_threat(%{} = ai, top), do: Map.put(ai, :threat_table, top)
  defp put_threat(ai, _top), do: ai

  defp project_part(%{__struct__: module} = part, keys),
    do: Map.merge(struct(module), Map.take(part, keys))
  defp project_part(%{} = part, keys), do: Map.take(part, keys)
  defp project_part(other, _keys), do: other

  # A struct keeps its type (the view matches on `%AI{}`); the fields left out take their defaults.
  defp project(view, key, keys) do
    case Map.get(view, key) do
      %{__struct__: module} = part ->
        Map.put(view, key, Map.merge(struct(module), Map.take(part, keys)))

      %{} = part ->
        Map.put(view, key, Map.take(part, keys))

      _ ->
        view
    end
  end

  # Of a route of the client's table the packets name the number, the speed, the mode and the time along it
  # (`CreatureMovement.spline_commands/2`): its points stay here, up to 24,000 words for one ship.
  defp project_route(%{ai: %{patrol_spline: %Spline{} = route} = ai} = view),
    do: %{view | ai: %{ai | patrol_spline: %{route | points: [], tangents: [], arrive: [], depart: []}}}

  defp project_route(view), do: view

  # A scene's motion is not sent to who comes into view during it, and it may have many points.
  defp project_move(%{move: %{posed: true}} = view), do: Map.delete(view, :move)
  defp project_move(view), do: view

  # The spawn's `:pet` is read for its owner only (`get_in(spawn_def, [:pet, :owner])`).
  defp project_pet(%{spawn_def: %{pet: %{} = pet} = spawn_def} = view),
    do: %{view | spawn_def: %{spawn_def | pet: Map.take(pet, [:owner])}}

  defp project_pet(view), do: view

  @doc """
  What changes in a player's view at `position`: `{entering, leaving}`. `entering` holds `{guid, creature}` (where
  the creature is now) for each creature within `view_range` that is neither in `known` (the player has it) nor in
  `hidden` (kept from this player); `leaving` the guids of `known` with no creature within `forget_range` any more.
  Corpses count, despawned creatures do not (`in_range/5` with `include_dead`).

  A moving player asks about once a second, so only the newcomers' states are in the answer: the rest are not
  copied to the connection.

  With the creature index on (`Zone.CreatureIndex`) only the creatures filed in the cells the forget range touches
  are looked at, not all of the zone's (28,000 on world 51); off, every creature is. The sampled check runs both
  and logs a difference, and the walk's answer is the one given.
  """
  @spec view_diff(t(), {float(), float(), float()}, float(), float(), MapSet.t(), MapSet.t(), integer()) ::
          {[{non_neg_integer(), creature_state()}], [non_neg_integer()]}
  def view_diff(%__MODULE__{} = cs, position, view_range, forget_range, known, hidden, now) do
    cs
    |> near_view_diff(position, view_range, forget_range, known, hidden, now)
    |> with_far_view(cs, position, known, hidden, now)
  end

  # A unit spawned with `far_view` (Scripts.RuinsOfKelVoreth's door units, the attackships of `mark_flight/1`) is seen
  # from up to @far_view_range. For a door unit bound to a map prop: beyond the view range the client knew no unit for
  # the prop and drew it as the map has it, a wall standing (a community tester saw Drokk's walls from 210 m and more,
  # in game). Opt-in; designed.
  @far_view_range 500.0

  defp with_far_view(result, %__MODULE__{far_view: far} = cs, position, known, hidden, now) do
    if MapSet.size(far) == 0 do
      result
    else
      Enum.reduce(far, result, fn guid, {entering, leaving} = acc ->
        case Map.get(cs.creatures, guid) do
          %{} = creature_state ->
            current = position_now(creature_state, now)

            cond do
              Map.get(creature_state, :despawned, false) or not kept_from_afar?(creature_state, current, position) ->
                acc

              MapSet.member?(known, guid) ->
                {entering, List.delete(leaving, guid)}

              not seen_from_afar?(creature_state, current, position) or MapSet.member?(hidden, guid) or
                  List.keymember?(entering, guid, 0) ->
                acc

              true ->
                {entering ++ [{guid, put_in(creature_state.entity.position, current)}], leaving}
            end

          nil ->
            acc
        end
      end)
    end
  end

  defp near_view_diff(%__MODULE__{} = cs, position, view_range, forget_range, known, hidden, now) do
    %{use: use?, check_every: every} = CreatureIndex.settings()

    cond do
      every > 0 and CreatureIndex.sample?(every) ->
        walked = view_diff_walk(cs, position, view_range, forget_range, known, hidden, now)
        indexed = view_diff_index(cs, position, view_range, forget_range, known, hidden, now)
        CreatureIndex.check(cs.world_id, view_diff_key(walked), view_diff_key(indexed))
        walked

      use? ->
        view_diff_index(cs, position, view_range, forget_range, known, hidden, now)

      true ->
        view_diff_walk(cs, position, view_range, forget_range, known, hidden, now)
    end
  end

  @doc """
  `view_diff/7` as a full walk of every creature (the answer before the index). Exposed for the equality tests and the
  check; `view_diff/7` chooses between the two.
  """
  @spec view_diff_walk(t(), {float(), float(), float()}, float(), float(), MapSet.t(), MapSet.t(), integer()) ::
          {[{non_neg_integer(), creature_state()}], [non_neg_integer()]}
  def view_diff_walk(%__MODULE__{} = cs, position, view_range, forget_range, known, hidden, now) do
    step = view_step(position, view_range, forget_range, known, hidden, now)
    acc = :maps.fold(fn _guid, creature_state, acc -> step.(creature_state, acc) end, {%{}, %{}}, cs.creatures)
    view_result(acc, known)
  end

  @doc """
  `view_diff/7` from the spatial index: only the creatures filed in the cells the forget range touches are tested,
  with the same test as the walk, and the answer is the walk's, newcomers in the same order. A range so wide that
  the walk is cheaper, or a struct without an index, walks.
  """
  @spec view_diff_index(t(), {float(), float(), float()}, float(), float(), MapSet.t(), MapSet.t(), integer()) ::
          {[{non_neg_integer(), creature_state()}], [non_neg_integer()]}
  def view_diff_index(%__MODULE__{} = cs, position, view_range, forget_range, known, hidden, now) do
    case grid_candidates(cs, position, forget_range) do
      :all ->
        view_diff_walk(cs, position, view_range, forget_range, known, hidden, now)

      guids ->
        step = view_step(position, view_range, forget_range, known, hidden, now)

        acc =
          Enum.reduce(guids, {%{}, %{}}, fn guid, acc ->
            case Map.get(cs.creatures, guid) do
              nil -> acc
              creature_state -> step.(creature_state, acc)
            end
          end)

        view_result(acc, known)
    end
  end

  # One creature's part of the view, as a function of the accumulator `{near, kept}`. `near`: every creature within
  # the view range (its newcomer's state, or nil), so the newcomers come out in the order a map of all of them gives
  # (the same set of keys gives the same order, whichever order they were put in: the walk and the index agree).
  # `kept`: the known guids still within the forget range. Creatures out of the forget range, and despawned ones,
  # change nothing. Nor does a unit seen from afar: `with_far_view/6` looks at each of them.
  defp view_step({qx, qy, qz} = position, view_range, forget_range, known, hidden, now) do
    reach = forget_range * (1 + 1.0e-9) + 1.0e-9

    step = fn creature_state, {near, kept} = acc ->
      current = position_now(creature_state, now)
      {x, y, z} = from = BezgelorWorld.Zone.Platforms.seen_from(creature_state, current)

      if abs(qx - x) <= reach and abs(qz - z) <= reach and abs(qy - y) <= reach and
           not Map.get(creature_state, :despawned, false) and
           AI.distance(from, position) <= forget_range do
        guid = creature_state.entity.guid
        known? = MapSet.member?(known, guid)
        kept = if known?, do: Map.put(kept, guid, true), else: kept

        if AI.distance(from, position) <= view_range do
          new =
            unless known? or MapSet.member?(hidden, guid),
              do: put_in(creature_state.entity.position, current)

          {Map.put(near, guid, new), kept}
        else
          {near, kept}
        end
      else
        acc
      end
    end

    fn
      %{spawn_def: %{far_view: far}}, acc when far != false -> acc
      creature_state, acc -> step.(creature_state, acc)
    end
  end

  defp view_result({near, kept}, known) do
    entering = for {_guid, creature_state} = new <- near, creature_state != nil, do: new
    # (what is aboard a platform after it: `Zone.Platforms.seen_from/2`)
    {aboard, entering} = Enum.split_with(entering, fn {_guid, creature_state} -> Map.has_key?(creature_state, :aboard) end)
    entering = entering ++ aboard
    {entering, Enum.reject(known, &Map.has_key?(kept, &1))}
  end

  # The creature index check compares lists of creatures by guid and position: a view's newcomers are creatures, its
  # leavers are guids (marked, so a guid that is a newcomer in one answer and a leaver in the other differs).
  defp view_diff_key({entering, leaving}),
    do: Enum.map(entering, &elem(&1, 1)) ++ Enum.map(leaving, &%{entity: %{guid: &1, position: :leaving}})

  # `CreatureCombat.current_position/2` without its work for a creature that isn't moving: no combat
  # move, and no wander, patrol or spline leg under way (`AI.current_position/2` needs a start time for
  # every one of them), so it is where it is stored.
  defp position_now(
         %{ai: %AI{movement_start_time: start}, entity: %{position: position}} = creature_state,
         now
       )
       when not is_integer(start) do
    if Map.has_key?(creature_state, :move),
      do: CreatureCombat.current_position(creature_state, now),
      else: position
  end

  defp position_now(creature_state, now), do: CreatureCombat.current_position(creature_state, now)

  @doc "Guids of the creatures in combat or evading."
  @spec fighters(t()) :: [non_neg_integer()]
  def fighters(%__MODULE__{active: active}) when is_map(active), do: Map.keys(active)
  def fighters(%__MODULE__{creatures: creatures}), do: for({guid, %{ai: ai}} <- creatures, active?(ai), do: guid)

  @doc "Guids on the threat list of a creature in combat (players in combat)."
  @spec engaged(t()) :: MapSet.t(non_neg_integer())
  def engaged(%__MODULE__{active: active, creatures: creatures}) when is_map(active) do
    for {guid, _} <- active,
        %{ai: %{state: :combat, threat_table: threat}} <- [Map.get(creatures, guid)],
        {target, _} <- threat,
        into: MapSet.new(),
        do: target
  end

  def engaged(%__MODULE__{} = cs), do: engaged_walk(cs)

  @doc false
  # The original: every creature (kept to check the fighters' index against).
  def engaged_walk(%__MODULE__{} = cs) do
    for {_guid, %{ai: %{state: :combat, threat_table: threat}}} <- cs.creatures,
        {target, _} <- threat,
        into: MapSet.new(),
        do: target
  end

  @doc """
  Every creature takes `unit` off its threat list (Void Slip). Only a fighter has one (combat, or an evade on its
  way home), so only the fighters are asked; a set without their index is walked.
  """
  @spec forget(t(), non_neg_integer()) :: t()
  def forget(%__MODULE__{creatures: creatures} = cs, unit) do
    for guid <- Map.keys(Map.get(cs, :active) || creatures),
        %{ai: %{threat_table: %{^unit => _}}} <- [Map.get(creatures, guid)],
        reduce: cs do
      cs -> update(cs, guid, fn c -> update_in(c.ai.threat_table, &Map.delete(&1, unit)) end)
    end
  end

  @doc """
  Threat handed over by a ThreatTransfer aura: `unit` goes onto the creature's list (as a healer does) if it is
  not on it. Only while the creature fights: one killed by the hit, or one that never fights, has no list.
  """
  @spec transfer_threat(t(), non_neg_integer(), non_neg_integer(), non_neg_integer(), integer()) ::
          t()
  def transfer_threat(%__MODULE__{} = cs, guid, unit, amount, now) do
    update(cs, guid, fn
      %{ai: %{state: :combat}} = c ->
        c
        |> update_in([Access.key(:ai), Access.key(:threat_table)], fn list ->
          Map.update(list, unit, amount, &(&1 + amount))
        end)
        |> CreatureCombat.touch(unit, now)

      c ->
        c
    end)
  end

  @doc """
  Pet `pet` takes `share` of the threat its `owner` has now (the Geist's Enrage), on every creature that fights
  the owner: what the pet gains the owner loses. The owner keeps at least 1, so it stays in the fight. A
  creature that has no threat on the owner is left alone.
  """
  @spec take_threat(t(), non_neg_integer(), non_neg_integer(), float(), integer()) :: t()
  def take_threat(%__MODULE__{creatures: creatures} = cs, pet, owner, share, now) do
    for guid <- Map.keys(Map.get(cs, :active) || creatures),
        %{ai: %{state: :combat, threat_table: %{^owner => current}}} <- [Map.get(creatures, guid)],
        amount = min(round(current * share), current - 1),
        amount > 0,
        reduce: cs do
      cs ->
        cs
        |> update(guid, &put_in(&1.ai.threat_table[owner], current - amount))
        |> transfer_threat(guid, pet, amount, now)
    end
  end

  @doc """
  The unit that tanks creature `guid`, or nil: its target, and while that is a pet (a Tier 8 Geist, a bot whose
  Taunt holds it) or gone, the one of `players` (a map by unit id) with the highest threat on it. For whoever picks
  or spares the tank, and for the adds that join the creature's fight: a pet leaves in seconds, and an add with
  nobody else on its list would give up the fight.
  """
  @spec tank(t(), non_neg_integer() | nil, map()) :: non_neg_integer() | nil
  def tank(%__MODULE__{creatures: creatures}, guid, players) do
    with %{ai: %{target_guid: target, threat_table: threat}} when is_integer(target) <- creatures[guid] do
      cond do
        is_map_key(players, target) ->
          target

        match?(%{spawn_def: %{pet: _}}, creatures[target]) or not is_map_key(creatures, target) ->
          threat
          |> Map.take(Map.keys(players))
          |> Enum.max_by(&elem(&1, 1), fn -> {nil, 0} end)
          |> elem(0)

        true ->
          target
      end
    else
      _ -> nil
    end
  end

  @doc "Is the creature alive (targetable)?"
  @spec targetable?(t(), non_neg_integer()) :: boolean()
  def targetable?(%__MODULE__{} = cs, guid) do
    case Map.get(cs.creatures, guid) do
      nil -> false
      %{ai: ai} -> AI.targetable?(ai)
    end
  end

  @doc "Replace a creature's state with `fun.(state)` (no-op for unknown guids)."
  @spec update(t(), non_neg_integer(), (creature_state() -> creature_state())) :: t()
  def update(%__MODULE__{} = cs, guid, fun) do
    case Map.fetch(cs.creatures, guid) do
      {:ok, creature_state} -> put(cs, fun.(creature_state))
      :error -> cs
    end
  end

  # -- damage and death -------------------------------------------------------------

  @doc """
  Heal a living creature by `amount` (a Heal effect on a friendly unit: the
  Combat Training Room's M.A.C.), up to its maximum, and tell its viewers
  (ServerEntityHealthUpdate). Returns `{new_health, creatures}`; a dead or
  unknown creature is left alone (`nil`). A unit there to be healed is wounded again
  a while after its last heal, for the next player: the zone is sent `{:wounded_again, guid, ref}`
  (`wounded_again/3`, `WoundedUnits`).
  """
  @spec heal(t(), non_neg_integer(), non_neg_integer()) :: {non_neg_integer() | nil, t()}
  def heal(%__MODULE__{} = cs, guid, amount) do
    case Map.get(cs.creatures, guid) do
      %{entity: %{health: health, max_health: max}, ai: %{state: state}} = creature
      when state != :dead and is_integer(health) and health > 0 and is_integer(max) ->
        new = min(health + max(amount, 0), max)

        if new != health,
          do: broadcast_to_viewers(guid, health_update(guid, ShownHealth.of(new, max)))

        {new, put(cs, creature |> put_in([:entity, Access.key!(:health)], new) |> healed())}

      _ ->
        {nil, cs}
    end
  end

  @doc "A hit took `amount` of a creature's shield (`Zone.CreatureShield`): its viewers are told what is left."
  @spec consume_shield(t(), non_neg_integer(), non_neg_integer(), integer()) :: t()
  def consume_shield(%__MODULE__{} = cs, guid, amount, now),
    do: change_shield(cs, guid, &if(refusal(&1), do: &1, else: CreatureShield.consume(&1, amount, now)))

  @doc "A HealShields effect restored `amount` of a creature's shield."
  @spec heal_shield(t(), non_neg_integer(), non_neg_integer()) :: t()
  def heal_shield(%__MODULE__{} = cs, guid, amount), do: change_shield(cs, guid, &CreatureShield.heal(&1, amount))

  @doc "Shields refill over `ms`: only the creatures whose shield is not full are visited."
  @spec regen_shields(t(), integer(), non_neg_integer()) :: t()
  def regen_shields(%__MODULE__{shields_down: down} = cs, now, ms) do
    Enum.reduce(down, cs, fn guid, cs ->
      case Map.get(cs.creatures, guid) do
        nil ->
          %{cs | shields_down: MapSet.delete(cs.shields_down, guid)}

        c ->
          if CreatureShield.down?(c),
            do: change_shield(cs, guid, &CreatureShield.regen(&1, now, ms)),
            else: %{cs | shields_down: MapSet.delete(cs.shields_down, guid)}
      end
    end)
  end

  # A dead or unknown creature is left alone.
  defp change_shield(cs, guid, fun) do
    case Map.get(cs.creatures, guid) do
      %{ai: %{state: state}} = c when state != :dead ->
        {before, _max} = CreatureShield.values(c)
        changed = fun.(c)
        {shield, _max} = CreatureShield.values(changed)
        if shield != before, do: broadcast_to_viewers(guid, PlayerResources.shield_packet(guid, shield))

        cs = if changed == c, do: cs, else: put(cs, changed)
        if CreatureShield.down?(changed), do: %{cs | shields_down: MapSet.put(cs.shields_down, guid)}, else: cs

      _ ->
        cs
    end
  end

  defp healed(%{wounded_health: wounded, entity: %{health: health, guid: guid}} = creature)
       when is_integer(wounded) and health > wounded do
    ref = make_ref()

    Process.send_after(
      self(),
      {:wounded_again, guid, ref},
      BezgelorWorld.Zone.WoundedUnits.again_ms()
    )

    Map.put(creature, :healed_ref, ref)
  end

  defp healed(creature), do: creature

  @doc """
  The unit there to be healed goes back to its wounded health and its viewers are told, unless it was
  healed again since `ref` or is dead.
  """
  @spec wounded_again(t(), non_neg_integer(), reference()) :: t()
  def wounded_again(%__MODULE__{} = cs, guid, ref) do
    case Map.get(cs.creatures, guid) do
      %{
        healed_ref: ^ref,
        wounded_health: wounded,
        entity: %{health: health} = entity,
        ai: %{state: state}
      } =
          creature
      when state != :dead and is_integer(wounded) and health > wounded ->
        broadcast_to_viewers(guid, health_update(guid, ShownHealth.of(wounded, entity.max_health)))

        put(
          cs,
          creature |> put_in([:entity, Access.key!(:health)], wounded) |> Map.delete(:healed_ref)
        )

      _ ->
        cs
    end
  end

  @doc """
  Take `amount` health from a creature and tell its viewers
  (ServerEntityHealthUpdate, and ServerEntityDeathState when it dies). The
  attacker gains threat and the creature enters combat with it. A dead creature
  stops moving and respawns after its respawn time.

  Returns `{:ok, :damaged | :killed, info}` or `{:error, reason}`.
  """
  @spec damage(t(), non_neg_integer(), non_neg_integer(), non_neg_integer(), integer()) ::
          {{:ok, :damaged | :killed, map()} | {:error, term()}, t()}
  def damage(%__MODULE__{} = cs, guid, attacker_guid, amount, now) do
    case Map.get(cs.creatures, guid) do
      nil ->
        {{:error, :creature_not_found}, cs}

      creature_state ->
        case refusal(creature_state) do
          nil -> do_damage(cs, guid, creature_state, attacker_guid, amount, now)
          reason -> {{:error, reason}, cs}
        end
    end
  end

  @doc """
  Why a creature takes no damage right now, or `nil` when it does: `:creature_dead`, `:evading` (leashed and
  running home: immune, and damage does not pull it back into combat; retail: "you can't keep them on you with
  damage", docs/research/2026-10-11-combat-audit.md) or `:invulnerable` (a script made it so, a boss's shield
  phase). `damage/5` refuses with the same reasons.
  """
  @spec refusal(map()) :: :creature_dead | :evading | :invulnerable | nil
  def refusal(%{ai: %{state: :dead}}), do: :creature_dead
  def refusal(%{ai: %{state: :evade}}), do: :evading
  def refusal(%{script_flags: %{invulnerable: true}}), do: :invulnerable
  def refusal(_creature_state), do: nil

  @doc """
  Note that `who` took part in the fight of the creature that called creature `guid` into it (its spawn def's `add_of` or
  `summon`), or of the one a script says it belongs to (`fight_of`, of its spawn def or its flags), while that fight
  lasts: whoever keeps a boss's adds off the others fights the boss as well. Only a world boss's reward and a dungeon
  boss's own item ask for it (`CreatureCombat.took_part_with_adds?/2`).
  """
  @spec part_in_callers_fight(t(), non_neg_integer(), non_neg_integer() | nil) :: t()
  def part_in_callers_fight(%__MODULE__{} = cs, guid, who) when is_integer(who) do
    with %{} = unit <- cs.creatures[guid],
         caller when is_integer(caller) <- whose_fight(unit),
         %{ai: %{state: :combat}} = c <- cs.creatures[caller],
         false <- CreatureCombat.took_part_with_adds?(c, who) do
      put(cs, CreatureCombat.fought_adds(c, who))
    else
      _ -> cs
    end
  end

  def part_in_callers_fight(cs, _guid, _who), do: cs

  defp whose_fight(unit) do
    def = Map.get(unit, :spawn_def) || %{}
    flags = Map.get(unit, :script_flags) || %{}
    flags[:fight_of] || def[:fight_of] || def[:add_of] || def[:summon]
  end

  defp do_damage(cs, guid, creature_state, attacker_guid, amount, now) do
    all = amount + earlier_blows(creature_state, attacker_guid, now)

    cond do
      not creatures_blow?(cs, creature_state, attacker_guid, all) ->
        # (a blow that kills with the ones before it: they come off with it)
        amount =
          if creatures_blow?(cs, creature_state, attacker_guid, amount), do: all, else: amount

        take_damage(cs, guid, creature_state, attacker_guid, amount, now)

      amount > 0 ->
        blows = {attacker_guid, now, all}

        {{:ok, :damaged, blow_info(creature_state)},
         put(cs, Map.put(creature_state, :creature_blows, blows))}

      true ->
        {{:ok, :damaged, blow_info(creature_state)}, cs}
    end
  end

  # What a creature's blows of this moment that left it at peace would have taken: the damage rows of one cast come one
  # by one and count together (a Hot Drop pod's landing, Spell4 40828: 40 % of the health, then four times the health).
  @one_cast_ms 100
  defp earlier_blows(%{creature_blows: {attacker_guid, at, amount}}, attacker_guid, now)
       when now - at <= @one_cast_ms,
       do: amount

  defp earlier_blows(_creature_state, _attacker_guid, _now), do: 0

  # A blow of another creature that leaves a creature at peace alive, and no staged fight of either's script
  # (`scripted_duel?/3`): the AI fights players only, so it went into combat, found no player to fight, went home on its
  # next tick and was at full health again. The outcome is the same without the fight that never was: the Skeech of
  # Fragment Zero under a security beam (Spell4 78327, every 250 ms) went in and out of combat four times a second.
  # (Blows of one cast count together, `earlier_blows/3`. One that `keeps_wounds` does fight on as before: its wound stays.
  # One in a fight takes the blow as any other.)
  defp creatures_blow?(_cs, %{spawn_def: %{keeps_wounds: true}}, _attacker_guid, _amount),
    do: false

  defp creatures_blow?(_cs, %{spawn_def: %{yields_at: pct}}, _attacker_guid, _amount)
       when is_number(pct), do: false

  defp creatures_blow?(cs, creature_state, attacker_guid, amount) do
    creature_of_its_own?(cs, attacker_guid) and
      not AI.in_combat?(creature_state.ai) and (creature_state.entity.health || 0) > amount and
      fights?(creature_state) and not scripted_duel?(cs, creature_state, attacker_guid)
  end

  # (not a player's pet, nor the unit a player's ground cast placed)
  defp creature_of_its_own?(cs, guid) do
    case Map.get(cs.creatures, guid) do
      nil -> false
      %{spawn_def: %{pet: %{}}} -> false
      %{spawn_def: %{field_unit: owner}} when owner != nil -> false
      _ -> true
    end
  end

  defp blow_info(%{entity: entity, ai: ai}),
    do: %{
      remaining_health: entity.health,
      max_health: entity.max_health,
      participants: AI.get_combat_participants(ai)
    }

  defp take_damage(cs, guid, creature_state, attacker_guid, amount, now) do
    cs =
      cs
      |> part_in_callers_fight(guid, attacker_guid)
      |> part_in_callers_fight(guid, pet_owner(cs, attacker_guid))

    # Threat and combat for creatures that fight on their own (fights?/1). A hit is an exchange
    # with the attacker, and with the owner of an attacking pet (the threat timeout,
    # CreatureCombat.touch/3).
    creature_state =
      cond do
        # (a unit that does not fight back but whose kill is shared: a script's running Blackheart Detonator, a Destructible)
        match?(%{script_flags: %{never_fights: true, shared_kill: true}}, creature_state) or
            match?(%{spawn_def: %{plain: true, shared_kill: true}}, creature_state) ->
          hitters = Enum.reject([attacker_guid, pet_owner(cs, attacker_guid)], &is_nil/1)
          update_in(creature_state.ai.combat_participants, &MapSet.union(&1, MapSet.new(hitters)))

        not fights?(creature_state) ->
          creature_state

        scripted_duel?(cs, creature_state, attacker_guid) ->
          creature_state

        AI.in_combat?(creature_state.ai) ->
          %{creature_state | ai: AI.add_threat(creature_state.ai, attacker_guid, amount)}
          |> CreatureCombat.touch(attacker_guid, now)
          |> CreatureCombat.touch(pet_owner(cs, attacker_guid), now)
          |> CreatureCombat.hit(attacker_guid, now)
          |> CreatureCombat.hit(pet_owner(cs, attacker_guid), now)

        true ->
          ai = AI.add_threat(creature_state.ai, attacker_guid, amount)

          enter_combat_state(%{creature_state | ai: ai}, attacker_guid, now)
          |> CreatureCombat.touch(pet_owner(cs, attacker_guid), now)
          |> CreatureCombat.hit(attacker_guid, now)
          |> CreatureCombat.hit(pet_owner(cs, attacker_guid), now)
      end

    entity = creature_state.entity
    health = max((entity.health || 0) - amount, 0)
    yields? = yields?(creature_state, health)
    health = if yields? or undying?(creature_state), do: max(health, 1), else: health
    creature_state = %{creature_state | entity: %{entity | health: health}}
    creature_state = if amount > 0, do: CreatureShield.damaged(creature_state, now), else: creature_state

    # A dug-in node's stone steps down as it is hit, and its last hit shows no 0 (the client would play
    # the crab's Default_Death): it is gathered and goes (`node_stage/2`, `quiet_death?/1`).
    creature_state = creature_state |> node_stage(health) |> scurry_roll(health, now)

    unless health == 0 and quiet_death?(creature_state),
      do: broadcast_to_viewers(guid, health_update(guid, ShownHealth.of(health, entity.max_health)))

    info = %{
      remaining_health: health,
      max_health: entity.max_health,
      participants: AI.get_combat_participants(creature_state.ai)
    }

    {creature_state, info} =
      if yields?,
        do: {CreatureCombat.yield(creature_state, now), Map.put(info, :yielded, true)},
        else: {creature_state, info}

    # (its auras end and its armor is whole again, as on an evade)
    cs = if yields?, do: cs |> put(creature_state) |> evaded(creature_state), else: cs
    creature_state = if yields?, do: cs.creatures[guid], else: creature_state

    if health == 0 do
      # Procs on its death (a player's debuff such as Analyze Weakness),
      # read before kill/2 clears its auras.
      {_auras, _events, procs} =
        BezgelorWorld.Spell.Procs.fire(
          Map.get(creature_state, :auras, %{}),
          :death,
          guid,
          attacker_guid,
          now
        )

      {{:ok, :killed, Map.put(info, :procs, procs)},
       put(cs, kill(creature_state, cs.world_id, now))}
    else
      {{:ok, :damaged, info}, put(cs, creature_state)}
    end
  end

  # Does the hit that leaves it `health` make it give up (a script spawned it with `yields_at:`)? A hit that would
  # have killed it does too.
  defp yields?(%{spawn_def: %{yields_at: pct}, entity: %{max_health: max}}, health) when is_number(pct) and is_integer(max),
    do: health * 100 < max * pct

  defp yields?(_creature_state, _health), do: false

  # Is it hit as any other and never killed (a script spawned it with `undying: true`)?
  defp undying?(creature_state), do: match?(%{spawn_def: %{undying: true}}, creature_state)

  # (Hits and kills go on the event stream from the zone, which knows the
  # attacker's character: Zone.EventHooks, combat.damage_dealt and combat.kill.)

  @doc "A living creature dies with nobody to credit (a pet whose life ran out; no-op if dead or unknown)."
  @spec die(t(), non_neg_integer(), integer()) :: t()
  def die(%__MODULE__{} = cs, guid, now) do
    case Map.get(cs.creatures, guid) do
      %{ai: %{state: state}} = creature_state when state != :dead ->
        broadcast_to_viewers(guid, health_update(guid, 0))
        creature_state = put_in(creature_state, [:entity, Access.key(:health)], 0)
        put(cs, kill(creature_state, cs.world_id, now))

      _ ->
        cs
    end
  end

  @doc "Put a creature in combat with `target_guid` (no-op if dead or unknown)."
  @spec enter_combat(t(), non_neg_integer(), non_neg_integer(), integer()) :: t()
  def enter_combat(%__MODULE__{} = cs, guid, target_guid, now) do
    case Map.get(cs.creatures, guid) do
      nil ->
        cs

      %{ai: %{state: :dead}} ->
        cs

      # (it gave up: nothing brings it back into the fight)
      %{script_flags: %{yielded: true}} ->
        cs

      # Its script says it never fights: a hit it deflected doesn't draw it off its way either.
      %{script_flags: %{never_fights: true}} ->
        cs

      creature_state ->
        # (A scripted unit fights as its script says, whatever its model.)
        if (fights?(creature_state) or
              (Map.has_key?(creature_state, :script_flags) and not plain_object?(creature_state))) and
             not scripted_duel?(cs, creature_state, target_guid),
           do: put(cs, enter_combat_state(creature_state, target_guid, now)),
           else: cs
    end
  end

  # The units a creature may fight: the players, and while a pet's Taunt holds it (the Bruiser Bot's
  # Blitz) that pet, which it attacks as its taunter (`CreatureCombat.taunter/3`). A bot is not put on the
  # threat list, so the creature goes back to its highest threat when the Taunt ends or the pet is gone.
  # And a pet that took threat of its owner's (`take_threat/5`): on the list while it lives.
  defp with_fought_pets(cs, c, players, now) do
    taunters =
      for {_id, %{cc_state: 13, caster_guid: guid} = aura} <- Map.get(c, :auras, %{}),
          not Auras.expired?(aura, now),
          do: guid

    listed = for {guid, _threat} <- c.ai.threat_table, not is_map_key(players, guid), do: guid

    for guid <- taunters ++ listed,
        %{spawn_def: %{pet: _}, ai: %{state: state}, entity: entity} = pet when state != :dead <-
          [Map.get(cs.creatures, guid)],
        into: players do
      {guid,
       %{
         owner: pet.spawn_def.pet.owner,
         position: CreatureCombat.current_position(pet, now),
         hit_radius: 1.0,
         faction: pet.spawn_def.faction1,
         alive?: (entity.health || 0) > 0,
         level: entity.level || 1,
         connection: nil,
         target: nil,
         aggro_immune?: true,
         reputation: %{},
         world_id: cs.world_id
       }}
    end
  end

  # Blows between a creature its script has fight other creatures (`{:set_flags, who, %{fights_creatures: true}}`)
  # and one of those: they take health, but neither gets the other on its threat list. The AI fights players only:
  # a creature whose list held no player gave the fight up on its next tick, went home and was at full health
  # again, so the blows of Rage Logic's hacked Drillers did nothing on either side.
  defp scripted_duel?(cs, creature_state, other_guid) do
    case Map.get(cs.creatures, other_guid) do
      nil -> false
      other -> fights_creatures?(creature_state) or fights_creatures?(other)
    end
  end

  defp fights_creatures?(%{script_flags: %{fights_creatures: true}}), do: true
  defp fights_creatures?(_creature_state), do: false

  @doc """
  Does a hit put it in combat? Not an object spawned as a creature, nor a pet or a companion
  (CreatureCombat.combatant?/1), and not a plain world object (mailbox, bind point, portal,
  harvest node), which has no AI tick: one put in combat (a hit, a deflected hit) stayed in
  combat for good, and so did every player on its threat list, with no out-of-combat regeneration.
  """
  @spec fights?(map()) :: boolean()
  def fights?(creature_state),
    do: CreatureCombat.combatant?(creature_state) and not plain_object?(creature_state)

  @doc """
  The respawn timer of a dead creature fired: back to life at its spawn point,
  for anyone who saw it die (NexusForever DeathState = null).

  A unit with several places (`Zone.SingleUnits`) comes back at another of them; `players` gives the
  positions of the zone's players, since it keeps away from them.
  """
  @spec respawn(t(), non_neg_integer(), (-> [{number(), number(), number()}])) :: t()
  def respawn(%__MODULE__{} = cs, guid, players \\ fn -> [] end) do
    case Map.get(cs.creatures, guid) do
      nil ->
        cs

      %{spawn_def: %{places: [_ | _]} = spawn_def} ->
        respawn_elsewhere(cs, guid, SingleUnits.next(spawn_def, players.()))

      creature_state ->
        new_entity = %{
          creature_state.entity
          | health: BezgelorWorld.Zone.WoundedUnits.rest_health(creature_state),
            position: creature_state.spawn_position,
            rotation: respawn_rotation(creature_state)
        }

        # One that walks about comes back facing as it was captured, not along its last walk.
        new_entity =
          if Map.has_key?(creature_state, :wander),
            do: %{new_entity | rotation: spawn_rotation(creature_state.spawn_def[:rotation])},
            else: new_entity

        broadcast_entity_commands(
          guid,
          CreatureMovement.stop_commands(
            new_entity.position,
            ServerEntityCreate.walk_mode(creature_state)
          ) ++
            CreatureCombat.facing_commands(%{creature_state | entity: new_entity}, false)
        )

        shown = ShownHealth.of(new_entity.health, new_entity.max_health)
        broadcast_to_viewers(guid, death_state(guid, false, shown))
        broadcast_to_viewers(guid, health_update(guid, shown))

        if CreatureShield.down?(creature_state) do
          {_shield, max_shield} = CreatureShield.values(creature_state)
          broadcast_to_viewers(guid, PlayerResources.shield_packet(guid, max_shield))
        end

        Logger.debug("Respawned creature #{new_entity.name} (#{guid})")
        send_route(guid, AI.respawn(creature_state.ai), mode(creature_state))

        put(
          cs,
          Map.merge(
            %{
              creature_state
              | entity: new_entity,
                ai: respawned_ai(creature_state),
                respawn_timer: nil
            },
            %{
              move: nil,
              leash_position: nil,
              announced_target: nil,
              next_attack_at: nil,
              despawned: false,
              busy: false,
              busy_by: nil,
              incarnation: System.unique_integer([:positive, :monotonic]),
              casting_until: nil,
              fixate: nil,
              threat_sent: nil,
              # A pose a script carried it in is over (`CreatureCombat.script_pose/4`, `still: true`).
              still: nil,
              # Its abilities' timers start again (Zone.CreatureAbilityRotation).
              ability_ready: nil,
              ability_last_at: nil,
              # A node comes back with its whole stone (`node_stage/2`).
              node_display: nil,
              scurry_rolled: nil,
              scurried: nil
            }
          )
          # (its standing spell is on it again: `thaw/2`)
          |> Map.drop([:hit_at, :helped, :fought_adds, :taunted_by, :thawed])
          |> CreatureShield.reset()
          # A resting creature comes back standing and lies down (Zone.CreatureRest).
          |> CreatureRest.disturbed()
        )
    end
  end

  # A round flight (`mark_flight/1`) sets out again at once, whether or not anybody is near.
  @round_flights [20_431]
  defp respawned_ai(%{ai: ai, entity: %{creature_id: id, guid: guid}} = creature_state) when id in @round_flights do
    now = System.monotonic_time(:millisecond)
    ai = ai |> AI.respawn() |> AI.under_way(now)

    with {_elapsed, t} <- AI.spline_progress(ai, now),
         do: broadcast_entity_commands(guid, CreatureMovement.spline_commands(ai.patrol_spline, t, mode(creature_state)))

    ai
  end

  defp respawned_ai(%{ai: ai}), do: AI.respawn(ai)

  # A unit that sets out again with its respawn (a far round): who still has it is told its way after the stop.
  defp send_route(guid, ai, mode) do
    with {_elapsed, t} <- AI.spline_progress(ai, System.monotonic_time(:millisecond)),
         do: broadcast_entity_commands(guid, CreatureMovement.spline_commands(ai.patrol_spline, t, mode))
  end

  # Under its old unit id, as a zone spawns it. (Its corpse has gone by now; a client that still has it
  # is told so first, or it would draw the corpse sliding over.)
  defp respawn_elsewhere(cs, guid, place) do
    {:ok, creature_state} = spawn_creature_from_def(Map.put(place, :guid, guid), cs.world_id)
    cs |> despawn_corpse(guid) |> put(creature_state)
  end

  # It stands as it was placed, not as its last fight or a script's `{:face, ...}` left it.
  defp respawn_rotation(%{spawn_def: %{rotation: rotation}}) when rotation != nil,
    do: spawn_rotation(rotation)

  defp respawn_rotation(creature_state), do: creature_state.entity.rotation

  @doc """
  A DespawnUnit effect (`Spell.UnitEffects`): a living creature leaves. Its viewers are sent
  ServerEntityDestroy and forget it, it drops out of every range query and it is dead to the AI
  and to targeting; it comes back as a new incarnation (`respawn/2`) when its spawn's respawn
  period has passed (`Zone.Respawn`, like a killed creature of its rank), and a spawn with no
  respawn (a script's) is removed for good. Its auras end with this life, as at a death. A dead, despawned or
  unknown creature is left alone. A thing taken by touch (`Zone.SpeedPads.pickup?/1`) breaks first: it dies and
  leaves its viewers 2 s later.
  """
  @spec despawn_unit(t(), non_neg_integer()) :: t()
  def despawn_unit(%__MODULE__{} = cs, guid) do
    case Map.get(cs.creatures, guid) do
      %{} = creature_state ->
        if AI.dead?(creature_state.ai) or Map.get(creature_state, :despawned, false),
          do: cs,
          else: do_despawn_unit(cs, guid, creature_state)

      nil ->
        cs
    end
  end

  # How long the break of a thing taken by touch is left to play (a Pure Loftite Crystal's takes about 1.3 s).
  @break_ms 2_000

  defp do_despawn_unit(cs, guid, creature_state) do
    spawn_def = Map.get(creature_state, :spawn_def) || %{}

    if spawn_def[:respawn_time_ms] == 0 do
      remove(cs, guid)
    else
      if creature_state.respawn_timer, do: Process.cancel_timer(creature_state.respawn_timer)

      respawn_ms =
        BezgelorCore.TimeScale.scale_ms(
          :respawn,
          BezgelorWorld.Zone.Respawn.for_creature(
            spawn_def[:respawn_time_ms] || creature_state.template.respawn_time,
            creature_difficulty(creature_state),
            creature_id(creature_state)
          )
        )

      timer =
        if is_integer(respawn_ms) and respawn_ms > 0,
          do: Process.send_after(self(), {:respawn_creature, guid}, respawn_ms)

      gone =
        Map.merge(creature_state, %{
          ai: AI.set_dead(creature_state.ai),
          respawn_timer: timer,
          move: nil,
          busy: false,
          # Its auras go with it, as at a death (`kill/3`), or its next life would carry the ones that last until
          # they are removed: a probe reset once (35436, a Knockdown without an end) could not be reset again, as
          # the spell wants a target without it (#2762). Its viewers lose the unit with it.
          auras: %{}
        })

      if BezgelorWorld.Zone.SpeedPads.pickup?(creature_id(creature_state)) do
        # Taken by touch: it breaks. The client plays that for a unit that dies, not for one that is removed, so it
        # dies and its remains leave when the break is over (`despawn_corpse/2`).
        broadcast_to_viewers(guid, death_state(guid, true, 0))
        Process.send_after(self(), {:despawn_corpse, guid}, @break_ms)
        put(cs, gone)
      else
        data = encode_packet(%BezgelorProtocol.Packets.World.ServerEntityDestroy{guid: guid})

        for pid <- CreatureViewers.viewers(guid) do
          BezgelorProtocol.Connection.send_packet(pid, :server_entity_destroy, data)
          send(pid, {:forget_creature, guid})
          CreatureViewers.remove(guid, pid)
        end

        put(cs, Map.put(gone, :despawned, true))
      end
    end
  end

  @doc "A SetBusy effect: mark a creature busy with `by` (a player guid), or clear it."
  @spec set_busy(t(), non_neg_integer(), boolean(), non_neg_integer() | nil) :: t()
  def set_busy(%__MODULE__{} = cs, guid, busy?, by \\ nil),
    do: update(cs, guid, &Map.merge(&1, %{busy: busy?, busy_by: if(busy?, do: by)}))

  @doc """
  Is the creature busy (SetBusy) with someone other than `player`? The player who set it can
  press the unit again (their own use records decide what that counts), and so can their group,
  except at a public event's unit (`Zone.Instance`); anyone else waits.
  """
  @spec busy?(t(), non_neg_integer(), non_neg_integer() | nil) :: boolean()
  def busy?(%__MODULE__{} = cs, guid, player \\ nil) do
    case Map.get(cs.creatures, guid) do
      %{busy: true} = c -> player == nil or Map.get(c, :busy_by) != player
      _ -> false
    end
  end

  @doc "The player a creature is busy with (`set_busy/4`), or nil."
  @spec busy_by(t(), non_neg_integer()) :: non_neg_integer() | nil
  def busy_by(%__MODULE__{} = cs, guid) do
    case Map.get(cs.creatures, guid) do
      %{busy: true} = c -> Map.get(c, :busy_by)
      _ -> nil
    end
  end

  @doc "Cancel every respawn timer (the zone is going away)."
  @spec cancel_timers(t()) :: :ok
  def cancel_timers(%__MODULE__{} = cs) do
    for {_guid, %{respawn_timer: timer}} <- cs.creatures, timer != nil do
      Process.cancel_timer(timer)
    end

    :ok
  end

  # A creature killed: dead AI (no more patrol or wandering), stopped where it
  # is (a flyer falls to the floor or the terrain below, Zone.CorpseFall),
  # ServerEntityDeathState to its viewers, respawn timer.
  defp kill(creature_state, world_id, now) do
    guid = creature_state.entity.guid
    died_at = CreatureCombat.current_position(creature_state, now)
    creature_state = CreatureCombat.facing_its_way(creature_state, now)
    # The way it faced as it died, which its body keeps: for who comes into view later, and for a unit that takes its
    # place (`Scripts.RiggedCankertails`).
    rotation = CreatureCombat.death_rotation(creature_state, died_at)
    end_auras_on_death(creature_state)

    landing =
      CorpseFall.landing(
        world_id,
        creature_state.entity.creature_id,
        died_at,
        own_floor(creature_state),
        ServerEntityCreate.movement_mode(creature_state)
      )

    position =
      case landing do
        {:fall, landing, fall_ms, surface} ->
          fall_corpse(creature_state, world_id, died_at, landing, fall_ms, surface)

        :stay ->
          # Stop it, and stop it turning to face its target (a corpse would keep following the player round): it
          # keeps the rotation it last had alive. Not SetRotationDefaults, which faces a unit along its movement: a
          # stopped one has none, and the client turned the corpse toward the world's origin (a tester on the
          # client, 2026-12-08: Invulnotron, Gromka and Iruki).
          if moving?(creature_state, now) or Map.get(creature_state, :announced_target) do
            broadcast_entity_commands(
              guid,
              CreatureMovement.stop_commands(died_at, corpse_mode(creature_state, died_at)) ++
                CreatureMovement.face_commands(
                  CreatureCombat.death_rotation(creature_state, died_at),
                  false
                )
            )
          end

          died_at
      end

    # Its auras end with it, on its viewers' clients too: a crowd control still on it held the corpse in that state's
    # pose (Wrathbone killed in his Moment of Opportunity stood in its pose, legs running, with no death animation: a
    # tester, 2026-12-10).
    ended = for {_, aura} <- Map.get(creature_state, :auras, %{}), do: {:removed, aura, :death}
    for packet <- BezgelorWorld.Spell.AuraPackets.for_events(guid, ended, %{}), do: broadcast_to_viewers(guid, packet)

    wore? = CreatureView.worn(Map.put(creature_state, :auras, %{})) != []

    creature_state =
      creature_state
      |> CreatureCombat.clear_hostility()
      |> then(&%{&1 | entity: %{&1.entity | position: position, rotation: rotation}})
      |> Map.merge(%{move: nil, leash_position: nil, announced_target: nil, auras: %{}})
      |> Map.drop([:threat_seen, :threat_sent])

    # Its threat list is cleared, so it leaves combat (NexusForever OnDeath), before it dies, and with no stance: the
    # out-of-combat StandState (State0) sent after ServerEntityDeathState took the corpse out of its death pose (Wrathbone
    # sat up in it: a tester, 2026-12-10).
    if AI.in_combat?(creature_state.ai), do: broadcast_to_viewers(guid, combat_state(guid, false))

    unless quiet_death?(creature_state), do: broadcast_to_viewers(guid, death_state(guid, true, 0))

    # What its spawn brought it in wearing (`wears`) goes too; an outfit by an aura went with the aura
    # (`end_auras_on_death/1`).
    if wore?,
      do:
        %{creature_state | ai: AI.set_dead(creature_state.ai)}
        |> CreatureView.look_packets()
        |> Enum.each(&broadcast_to_viewers(guid, &1))

    spawn_def = Map.get(creature_state, :spawn_def) || %{}
    # The importer's 300 s placeholder becomes a random time by rank (Zone.Respawn).
    respawn_ms =
      BezgelorCore.TimeScale.scale_ms(
        :respawn,
        BezgelorWorld.Zone.Respawn.for_creature(
          spawn_def[:respawn_time_ms] || creature_state.template.respawn_time,
          creature_difficulty(creature_state),
          creature_id(creature_state)
        )
      )

    timer =
      if is_integer(respawn_ms) and respawn_ms > 0,
        do: Process.send_after(self(), {:respawn_creature, guid}, respawn_ms)

    # The corpse goes well before the respawn, so nobody sees it stand up. A HarvestUnit leaves
    # none: its model has no death animation, so its corpse stood as it was alive (A Fiery
    # Escape's Fallen Trees kept blocking the Embertrees' entrances, #1022). It goes at once, as a
    # pressed or gathered one does (Zone.Harvest), and comes back on its respawn timer. So does a Destructible.
    corpse_ms = if spawn_def[:entity_type] in [@harvest_unit, @destructible], do: 0, else: spawn_def[:corpse_ms] || corpse_ms(respawn_ms)

    Process.send_after(self(), {:despawn_corpse, guid}, corpse_ms)

    %{creature_state | ai: AI.set_dead(creature_state.ai), respawn_timer: timer}
  end

  # Its auras die with it (kill/3 drops them), and its viewers are told first, before its death
  # state, as a player's are (`Zone.Instance` player_died): crowd control removed
  # (ServerEntityCCStateRemove), buffs ended (ServerSpellBuffRemove). Dropped without a word, a crowd
  # control state stayed on the client's unit: a Honeyhive Harvester killed during its Moment of
  # Opportunity (CCState 9 Vulnerability) stayed up in its pose with no death animation until its
  # corpse went (a tester on the client, 2026-12-13).
  defp end_auras_on_death(creature_state) do
    case Map.get(creature_state, :auras, %{}) do
      auras when map_size(auras) > 0 ->
        {auras, events} = Auras.remove(auras, :all, :death)
        announce(creature_state, events, auras)

      _ ->
        :ok
    end
  end

  # One that a script holds (`CreatureCombat.script_pose/4`, `still: true`) dies held, in no state. Stopped in its default
  # state, the client took it down: a data node (`Scripts.DataMining`) burst more than a metre below its ring.
  defp corpse_mode(%{still: true}, _died_at), do: :raised

  defp corpse_mode(creature_state, died_at),
    do: ServerEntityCreate.rest_mode(creature_state, died_at)

  # The floor its script spawned it on (`floor`), for a place the floors' files do not know.
  defp own_floor(%{spawn_def: %{floor: y}}) when is_number(y), do: y
  defp own_floor(_creature_state), do: nil

  # A flyer's corpse comes down to the surface below (Zone.CorpseFall); returns where it lands.
  defp fall_corpse(%{entity: entity} = creature_state, world_id, died_at, landing, fall_ms, surface) do
    drop = elem(died_at, 1) - elem(landing, 1)

    broadcast_entity_commands(
      entity.guid,
      CorpseFall.commands(
        died_at,
        landing,
        fall_ms,
        CreatureCombat.death_rotation(creature_state, died_at),
        surface,
        ServerEntityCreate.movement_mode(creature_state)
      )
    )

    Logger.debug(
      "[CorpseFall] #{entity.name} (#{entity.guid}) falls #{Float.round(drop, 1)} m in #{fall_ms} ms to #{inspect(landing)}"
    )

    :telemetry.execute([:bezgelor, :corpse_fall, :fall], %{drop: drop, ms: fall_ms}, %{
      creature_id: entity.creature_id,
      world_id: world_id
    })

    landing
  end

  defp creature_difficulty(%{entity: %{creature_id: id}}) when is_integer(id) do
    case BezgelorData.Store.get(:creatures, id) do
      {:ok, creature} -> Map.get(creature, :difficulty_id)
      :error -> nil
    end
  end

  defp creature_difficulty(_creature_state), do: nil

  defp creature_id(%{entity: %{creature_id: id}}) when is_integer(id), do: id
  defp creature_id(_creature_state), do: nil

  # -- auras (lasting effects) ---------------------------------------------------

  @doc """
  A lasting effect lands on a creature (see `BezgelorWorld.Spell.Caster`
  `{:apply_aura, ...}`), by the stacking rules of `BezgelorWorld.Spell.Auras`;
  its viewers are told (`BezgelorWorld.Spell.AuraPackets`: crowd control,
  replaced applications, stack counts), and crowd control stops a moving
  creature.
  """
  @spec apply_aura(t(), non_neg_integer(), map(), integer(), (non_neg_integer() -> boolean())) :: t()
  def apply_aura(%__MODULE__{} = cs, guid, aura, now, eligible_threat? \\ fn _ -> false end) do
    case {Map.get(cs.creatures, guid), aura} do
      {%{ai: %{state: state}, script_flags: %{taunt_immune: true}}, %{cc_state: 13}}
      when state not in [:dead, :evade] ->
        refuse_cc(guid, aura, AuraPackets.cc_result(:target_immune))
        cs

      # (it gave up: the finishing spell's own crowd control does not land either)
      {%{script_flags: %{yielded: true}}, _aura} ->
        cs

      {%{ai: %{state: state}} = c, _aura} when state not in [:dead, :evade] ->
        apply_diminished(cs, c, guid, aura, now, eligible_threat?)

      _ ->
        cs
    end
  end

  # Taunt and Pacify diminish (Spell.DiminishingReturns).
  defp apply_diminished(cs, c, guid, aura, now, eligible_threat?) do
    case DiminishingReturns.apply_aura(Map.get(c, :cc_dr, %{}), aura, now) do
      {:immune, dr} ->
        refuse_cc(guid, aura, AuraPackets.cc_result(:diminishing_returns_trigger_cap))
        put(cs, Map.put(c, :cc_dr, dr))

      {:ok, aura, dr} ->
        add_aura(cs, Map.put(c, :cc_dr, dr), guid, aura, now, eligible_threat?)
    end
  end

  # Its viewers' combat log says why it did not land.
  defp refuse_cc(guid, %{cc_state: cc} = aura, result) when is_integer(cc),
    do: broadcast_to_viewers(guid, AuraPackets.cc_log(guid, Map.get(aura, :caster_guid) || 0, Map.get(aura, :spell4_id) || 0, cc, result: result))

  defp refuse_cc(_guid, _aura, _result), do: :ok

  defp add_aura(cs, c, guid, aura, now, eligible_threat?) do
    {auras, events} = Auras.add(Map.get(c, :auras, %{}), aura, now)
    announce(c, events, auras)

    # (Held with its new auras: an incapacitating state also stops it turning.)
    c = put_auras(c, auras)

    c =
      if Enum.any?(events, &match?({:added, %{cc_state: cc}} when is_integer(cc), &1)) and
           not walks_on?(c, events),
        do: CreatureCombat.held(c, now),
        else: c

    listed? = &(eligible_threat?.(&1) or living_pet?(cs, &1))
    c = Enum.reduce(events, c, &match_threat(&1, &2, now, eligible_threat?, listed?))
    c = Enum.reduce(events, c, &draw_aggro(&1, &2, now, eligible_threat?))
    %{put(cs, c) | aura_holders: MapSet.put(cs.aura_holders, guid)}
  end

  # A creature with its auras after a change. A pet whose health is its owner's (`Zone.Pets`, `:pet_base_health`) has
  # the maximum its auras make of it (property 7: the Diminisherbot's Boost, 56022), as a player has: a higher one is
  # not filled at once, health above a lower one comes down to it, and its viewers are told. Other creatures keep
  # the maximum of their table row or script.
  @property_base_health 7
  defp put_auras(%{pet_base_health: base, entity: %{health: health, max_health: old} = entity} = c, auras) do
    c = Map.put(c, :auras, auras)

    max =
      %{@property_base_health => base / 1}
      |> PropertyModifiers.apply(Map.values(auras), entity.level || 1)
      |> PlayerProperties.max_health(base)

    if max == old do
      c
    else
      broadcast_to_viewers(
        entity.guid,
        {:server_entity_properties_update,
         encode_packet(%BezgelorProtocol.Packets.World.ServerEntityPropertiesUpdate{
           unit_id: entity.guid,
           properties: [{@property_base_health, base / 1, max / 1}]
         })}
      )

      if health > max, do: broadcast_to_viewers(entity.guid, health_update(entity.guid, max))
      %{c | entity: %{entity | max_health: max, health: min(health, max)}}
    end
  end

  defp put_auras(c, auras), do: Map.put(c, :auras, auras)

  # A creature that never fights (`script_flags`) has no chase to plan its way again after a Snare lands: it goes on
  # along its script's path, whose script sets its pace (Scripts.Housing.Osun). Stopped by each pulse of a Frost Tower,
  # it stood still until the script saw its pace change.
  @cc_snare 21
  defp walks_on?(%{script_flags: %{never_fights: true}}, events),
    do: Enum.all?(events, &(not match?({:added, %{cc_state: cc}} when is_integer(cc) and cc != @cc_snare, &1)))

  defp walks_on?(_c, _events), do: false

  # A pet on a creature's list: the Geist that took its owner's threat (`take_threat/5`).
  defp living_pet?(cs, guid),
    do: match?(%{spawn_def: %{pet: _}, ai: %{state: state}} when state != :dead, cs.creatures[guid])

  # `caster` gets the highest threat of those on the list that `listed?` lets count.
  defp match_threat({:added, %{threat_match: true, caster_guid: caster}}, c, now, eligible_threat?, listed?) do
    # Dead or departed players may still be listed until the next creature tick.
    if caster != c.entity.guid and eligible_threat?.(caster) do
      highest =
        Enum.reduce(c.ai.threat_table, 0, fn {guid, threat}, highest ->
          if threat > highest and listed?.(guid), do: threat, else: highest
        end)

      if highest > 0 do
        # A match changes aggro, not the creature's list of players who dealt damage.
        c = put_in(c.ai.threat_table[caster], highest)
        CreatureCombat.touch(c, caster, now)
      else
        c
      end
    else
      c
    end
  end

  defp match_threat(_event, c, _now, _eligible_threat?, _listed?), do: c

  # Spell4 effects that deal damage every tick: Damage (8) and Transference (5, the damage heals its caster).
  @ticking_damage [8, 5]

  # A Taunt puts its caster on the threat list: Code Red deals no damage, so the Engineer was not on it, an idle
  # creature ignored the Taunt, and a fighting one forgot them as it ended. In a fight the caster joins at the
  # bottom (a Taunt does not match threat); an idle creature starts one, as a hit would make it. Not for a
  # creature that takes no damage now or does not fight.
  defp draw_aggro({:added, %{cc_state: 13, caster_guid: caster}}, c, now, eligible_threat?) do
    c = join_fight(c, caster, now, eligible_threat?)

    if AI.in_combat?(c.ai) and is_map_key(c.ai.threat_table, caster),
      do: CreatureCombat.taunted(c, caster),
      else: c
  end

  # So does damage over time that landed, before its first tick: Pyrokinetic Flame hits nobody as it lands and deals its
  # first damage a second later, and until then the creature took no notice of who had burned it.
  defp draw_aggro(
         {:added, %{type: type, periodic: %{tick_ms: _}, caster_guid: caster}},
         c,
         now,
         eligible_threat?
       )
       when type in @ticking_damage,
       do: join_fight(c, caster, now, eligible_threat?)

  defp draw_aggro(_event, c, _now, _eligible_threat?), do: c

  defp join_fight(c, caster, now, eligible_threat?) do
    cond do
      caster == c.entity.guid or not eligible_threat?.(caster) ->
        c

      not fights?(c) or refusal(c) != nil ->
        c

      not AI.in_combat?(c.ai) ->
        enter_combat_state(c, caster, now)

      Map.has_key?(c.ai.threat_table, caster) ->
        CreatureCombat.touch(c, caster, now)

      true ->
        c
        |> put_in([Access.key(:ai), Access.key(:threat_table), caster], 1)
        |> CreatureCombat.touch(caster, now)
    end
  end

  @doc """
  Remove a creature's auras that `selector` picks (`Spell.Auras.selector/1`:
  SpellForceRemove, dispel, CCStateBreak), telling its viewers.
  """
  @spec remove_auras(t(), non_neg_integer(), term(), atom(), keyword()) :: t()
  def remove_auras(%__MODULE__{} = cs, guid, selector, reason, opts \\ []) do
    cs = end_standing_spell(cs, guid, selector)

    case Map.get(cs.creatures, guid) do
      %{auras: auras} = c when map_size(auras) > 0 ->
        {auras, events} = Auras.remove(auras, selector, reason, opts)
        announce(c, events, auras)

        put(cs, put_auras(c, auras))
        |> recharge_armor_after_cc(guid, events)
        |> note_ended(guid, events)

      _ ->
        cs
    end
  end

  # The spell a unit wears from its create (`StandingSpells`) is no aura of `:auras`: named by its Spell4, it is over for
  # this life of the unit (`thaw/2`).
  defp end_standing_spell(cs, guid, {:spell4, spell4_id}) do
    with %{entity: %{creature_id: creature_id}} <- Map.get(cs.creatures, guid),
         {^spell4_id, _effect_id} <- StandingSpells.of(creature_id) do
      thaw(cs, guid)
    else
      _ -> cs
    end
  end

  defp end_standing_spell(cs, _guid, _selector), do: cs

  @doc """
  The auras that ended on creatures, by their time or taken off, since the last call and whose end casts
  a spell (`Spell.DesignedLinks.on_end/1`), oldest first: `{[{creature_guid, aura}], creatures}`. Not
  one its caster renewed, nor one that ended with its holder's death, nor one cleared as its holder
  evaded or gave up the fight (`evaded/2`).
  """
  @spec take_ended_auras(t()) :: {[{non_neg_integer(), map()}], t()}
  def take_ended_auras(%__MODULE__{ended_auras: []} = cs), do: {[], cs}

  def take_ended_auras(%__MODULE__{ended_auras: ended} = cs),
    do: {Enum.reverse(ended), %{cs | ended_auras: []}}

  defp note_ended(cs, guid, events) do
    Enum.reduce(events, cs, fn
      {:removed, aura, _reason}, cs ->
        if DesignedLinks.on_end(aura) == [],
          do: cs,
          else: %{cs | ended_auras: [{guid, aura} | cs.ended_auras]}

      _event, cs ->
        cs
    end)
  end

  @doc "A creature's auras (a `Spell.Auras` container)."
  @spec auras(t(), non_neg_integer()) :: map()
  def auras(%__MODULE__{} = cs, guid),
    do: cs.creatures |> Map.get(guid, %{}) |> Map.get(:auras, %{})

  @doc """
  Periodic auras due a tick: returns them as `{creature_guid, aura}` (for the
  zone to run through `Caster.periodic_tick/3`) with their next tick
  scheduled. O(creatures holding auras).
  """
  @spec due_ticks(t(), integer()) :: {t(), [{non_neg_integer(), map()}]}
  def due_ticks(%__MODULE__{aura_holders: holders} = cs, now) do
    Enum.reduce(holders, {cs, []}, fn guid, {cs, due} ->
      case Map.get(cs.creatures, guid) do
        %{auras: auras} = c when map_size(auras) > 0 ->
          {auras, ticks} = Auras.advance_ticks(auras, now)
          {put(cs, %{c | auras: auras}), due ++ Enum.map(ticks, &{guid, &1})}

        _ ->
          {cs, due}
      end
    end)
  end

  @doc "Drop expired auras, telling viewers (CC removed, buff removed)."
  @spec expire_auras(t(), integer()) :: t()
  def expire_auras(%__MODULE__{aura_holders: holders} = cs, now) do
    Enum.reduce(holders, cs, fn guid, cs ->
      case Map.get(cs.creatures, guid) do
        nil ->
          %{cs | aura_holders: MapSet.delete(cs.aura_holders, guid)}

        c ->
          {auras, events} = Auras.expire(Map.get(c, :auras, %{}), now)

          cs =
            if events == [] do
              cs
            else
              announce(c, events, auras)

              cs
              |> put(put_auras(c, auras))
              |> recharge_armor_after_cc(guid, events)
              |> note_ended(guid, events)
            end

          if auras == %{},
            do: %{cs | aura_holders: MapSet.delete(cs.aura_holders, guid)},
            else: cs
      end
    end)
  end

  # A unit back in its own look gets its lasting effects again this long after its display: sent together, the client
  # drops them with the old model; 250 ms were enough (seen in the client, the Drunkard's Zs).
  @effects_after_look_ms 500

  @doc "Send a unit's lasting effects to its viewers again (`{:lasting_effects, guid}`, after its look changed back)."
  @spec show_lasting_effects(t(), non_neg_integer()) :: :ok
  def show_lasting_effects(%__MODULE__{creatures: creatures}, guid) do
    with %{} = c <- Map.get(creatures, guid),
         false <- Map.get(c, :despawned) == true,
         do: c |> CreatureView.lasting_effects_packets() |> Enum.each(&broadcast_to_viewers(guid, &1))

    :ok
  end

  # `c` is the creature as it was before `events`, `auras` its auras after them.
  defp announce(%{entity: %{guid: guid}} = c, events, auras) do
    log_aura_events(guid, events)

    guid
    |> AuraPackets.for_events(events, auras)
    |> Enum.each(&broadcast_to_viewers(guid, &1))

    # A look that came or went (a timed Disguise row on a used unit, `AuraEffects`), or an outfit (a DisguiseOutfit).
    if Enum.any?(events, &look_event?/1) do
      c = Map.put(c, :auras, auras)
      c |> CreatureView.look_packets() |> Enum.each(&broadcast_to_viewers(guid, &1))

      # (seen for a new display; nothing shows that an item over the same one drops them)
      if Enum.any?(events, &display_event?/1) and CreatureView.look(c) == nil,
        do: Process.send_after(self(), {:lasting_effects, guid}, @effects_after_look_ms)
    end

    :ok
  end

  defp look_event?({:added, aura}), do: is_map_key(aura, :look) or outfit?(aura)
  defp look_event?({:removed, aura, _reason}), do: is_map_key(aura, :look) or outfit?(aura)
  defp look_event?(_event), do: false

  defp display_event?({:added, %{look: _}}), do: true
  defp display_event?({:removed, %{look: _}, _reason}), do: true
  defp display_event?(_event), do: false

  # A creature gaining or losing an immunity (SpellEffectImmunity: an NPE Sim-Turret's Turret
  # Immune) or a crowd-control state (a stun, a Moment of Opportunity's Vulnerability and
  # Disable), at debug, so a report of a creature that can't be hurt or keeps acting shows why.
  defp log_aura_events(guid, events) do
    Enum.each(events, fn
      {:added, aura} ->
        if logged_aura?(aura),
          do: Logger.debug("[Auras] creature #{guid} gains #{describe_aura(aura)}")

      {:removed, aura, reason} ->
        if logged_aura?(aura),
          do: Logger.debug("[Auras] creature #{guid} loses #{describe_aura(aura)} (#{reason})")

      _ ->
        :ok
    end)
  end

  defp logged_aura?(aura), do: is_integer(aura[:effect_immunity]) or is_integer(aura[:cc_state])

  defp describe_aura(aura) do
    what =
      cond do
        is_integer(aura[:effect_immunity]) -> "immunity to effect type #{aura.effect_immunity}"
        true -> "CC state #{aura.cc_state}"
      end

    "spell4 #{aura[:spell4_id]} (#{what}, cast #{aura[:cast_id]} by #{aura[:caster_guid]})"
  end

  # -- interrupt armor (Spell.InterruptArmor) --------------------------------------

  @stat_interrupt_armor 21

  @doc """
  A creature's interrupt armor: `{current, max}`. The base is its spawn's
  stat 21 (captured, or the client tables': `with_table_armor/3`; also sent in
  its ServerEntityCreate; -1 is infinite); its ModifyInterruptArmor auras add to the current.
  """
  @spec interrupt_armor(t(), non_neg_integer()) :: {non_neg_integer(), non_neg_integer()}
  def interrupt_armor(%__MODULE__{} = cs, guid) do
    case Map.get(cs.creatures, guid) do
      nil -> {0, 0}
      c -> {InterruptArmor.with_auras(base_armor(c), Map.get(c, :auras, %{})), max_armor(c)}
    end
  end

  @doc """
  The Stat 21 a client that is given creature `c` back has to have after its create, `[{opcode, data}]`: the create
  says the armor the creature started with, not the points a crowd control took or an aura added since.
  """
  @spec armor_catch_up(creature_state()) :: [{atom(), binary()}]
  def armor_catch_up(%{ai: %{state: :dead}}), do: []

  def armor_catch_up(c) do
    now = base_armor(c) + Auras.interrupt_armor(Map.get(c, :auras) || %{})
    if now == max_armor(c), do: [], else: [armor_stat(c.entity.guid, now)]
  end

  @doc """
  An interrupting CC that destroys `points` armor (`InterruptArmor.points/1`) hit a creature:
  up to that many points go (`:blocked`; its viewers get Stat 21) or it had none (`:applies`).
  """
  @spec interrupt_armor_hit(t(), non_neg_integer(), pos_integer()) :: {:blocked | :applies, t()}
  def interrupt_armor_hit(%__MODULE__{} = cs, guid, points \\ 1) do
    case Map.get(cs.creatures, guid) do
      nil ->
        {:applies, cs}

      c ->
        case InterruptArmor.hit(base_armor(c), Map.get(c, :auras, %{}), points) do
          {:blocked, base, auras} ->
            c =
              c
              |> Map.put(:interrupt_armor, base)
              |> Map.put(:auras, auras)
              |> Map.put(:armor_hit_at, System.monotonic_time(:millisecond))

            broadcast_to_viewers(guid, armor_stat(guid, InterruptArmor.with_auras(base, auras)))
            {:blocked, put(cs, c)}

          {:applies, _base, _auras} ->
            {:applies, cs}
        end
    end
  end

  # Interrupt armor taken by CC that didn't get through comes back
  # InterruptArmor_RechargeCount (46) points every InterruptArmor_RechargeTime
  # (45) ms after the last point went: the client's unit properties
  # (UnitProperty2 1000 ms / 1; CreatureLevel x Creature2Difficulty, Primes
  # slower). Retail players: "IA regenerates very quickly; dump your CC all at
  # once" (docs/research/2026-10-11-combat-audit.md).
  @recharge_time 45
  @recharge_count 46

  @doc false
  # A creature whose script says its armor does not come back (script flag
  # `armor_recharge: false`, an encounter's `"interrupt_armor_recharge": false`)
  # keeps the points it lost until its script sets the armor again or it evades.
  def recharge_armor(%{script_flags: %{armor_recharge: false}} = c, _now), do: c

  def recharge_armor(%{armor_hit_at: hit_at} = c, now) when is_integer(hit_at) do
    max = max_armor(c)
    base = base_armor(c)
    {interval, count} = armor_recharge(c)

    cond do
      base >= max ->
        Map.put(c, :armor_hit_at, nil)

      now - hit_at >= interval ->
        base = min(base + count, max)

        broadcast_to_viewers(
          c.entity.guid,
          armor_stat(c.entity.guid, base + Auras.interrupt_armor(Map.get(c, :auras, %{})))
        )

        c |> Map.put(:interrupt_armor, base) |> Map.put(:armor_hit_at, if(base < max, do: now))

      true ->
        c
    end
  end

  def recharge_armor(c, _now), do: c

  # RechargeTime and RechargeCount are the creature's own (Creature2OverrideProperties)
  # or its rows' (3 or 5 s and as many points as the rows give it armor). A time of 0
  # (rows that give no armor) counts as 5 s, and a recharge brings back at least a
  # point (own counts of 0 or -1 stand almost only with armor 0 or -1).
  @default_recharge_ms 5_000

  defp armor_recharge(%{entity: %{creature_id: id, level: level}}) when is_integer(id) do
    interval = BezgelorWorld.CreatureProperties.property(id, level || 1, @recharge_time)
    count = BezgelorWorld.CreatureProperties.property(id, level || 1, @recharge_count)
    {if(interval > 0, do: trunc(interval), else: @default_recharge_ms), max(trunc(count), 1)}
  end

  defp armor_recharge(_c), do: {@default_recharge_ms, 1}

  # Base armor comes back to full when the last crowd control on the creature
  # ends (designed; see Spell.InterruptArmor).
  defp recharge_armor_after_cc(cs, guid, events) do
    cc_ended? = Enum.any?(events, &match?({:removed, %{cc_state: cc}, _} when is_integer(cc), &1))

    with true <- cc_ended?,
         %{} = c <- Map.get(cs.creatures, guid),
         false <- match?(%{script_flags: %{armor_recharge: false}}, c),
         [] <- Auras.cc_states(Map.get(c, :auras, %{})),
         max when max > 0 <- max_armor(c),
         base when base < max <- base_armor(c) do
      broadcast_to_viewers(guid, armor_stat(guid, max + Auras.interrupt_armor(c.auras)))
      put(cs, Map.put(c, :interrupt_armor, max))
    else
      _ -> cs
    end
  end

  defp base_armor(c), do: Map.get(c, :interrupt_armor) || max_armor(c)

  defp max_armor(c) do
    (Map.get(c, :spawn_def) || %{})
    |> Map.get(:stat_overrides, [])
    |> Kernel.||([])
    |> Enum.find_value(0, fn
      # -1: infinite (a boss outside its interrupt windows).
      %{stat_id: @stat_interrupt_armor, value: v} when is_number(v) and v != 0 -> trunc(v)
      _ -> nil
    end)
  end

  defp armor_stat(guid, value),
    do:
      {:server_entity_stat_update_integer,
       encode_packet(%BezgelorProtocol.Packets.World.ServerEntityStatUpdateInteger{
         unit_id: guid,
         stat: @stat_interrupt_armor,
         value: value
       })}

  @doc """
  Fire a creature's procs for `trigger` (`Spell.Procs`; e.g. a player's
  debuff on it that procs when it dies; `opts` passed on): `{cs, casts}`.
  """
  @spec fire_procs(t(), non_neg_integer(), atom(), non_neg_integer() | nil, integer(), keyword()) ::
          {t(), [{non_neg_integer(), map()}]}
  def fire_procs(%__MODULE__{} = cs, guid, trigger, other, now, opts \\ []) do
    case Map.get(cs.creatures, guid) do
      %{auras: auras} = c when map_size(auras) > 0 ->
        {auras, events, casts} = BezgelorWorld.Spell.Procs.fire(auras, trigger, guid, other, now, opts)
        announce(c, events, auras)
        {put(cs, Map.put(c, :auras, auras)), casts}

      _ ->
        {cs, []}
    end
  end

  @doc """
  The spell the creature was created in (`BezgelorProtocol.StandingSpells`) ends for everybody, until its next life: a
  frozen animal that attacks, a unit whose spell another spell takes off (`remove_auras/5`). For one player alone the
  zone ends it on their connection (`{:spent, player, unit}`).
  """
  @spec thaw(t(), non_neg_integer()) :: t()
  def thaw(%__MODULE__{} = cs, guid) do
    if thawed?(cs, guid) do
      cs
    else
      broadcast_to_viewers(guid, thaw_packet(guid))
      update(cs, guid, &Map.put(&1, :thawed, true))
    end
  end

  @doc "Has `thaw/2` ended the unit's standing spell?"
  @spec thawed?(t(), non_neg_integer()) :: boolean()
  def thawed?(%__MODULE__{} = cs, guid), do: match?(%{thawed: true}, cs.creatures[guid])

  @doc "The standing spell of unit `guid` ends on a client."
  @spec thaw_packet(non_neg_integer()) :: {atom(), binary()}
  def thaw_packet(guid),
    do: BezgelorWorld.Spell.AuraPackets.buff_remove(guid, %{cast_id: BezgelorProtocol.StandingSpells.cast_id(guid)})

  @doc "What a client is told of a unit's death."
  @spec death_packets(non_neg_integer()) :: [{atom(), binary()}]
  def death_packets(guid), do: [health_update(guid, 0), death_state(guid, true, 0)]

  @doc "How long the body of a unit that dies of its use lies before the player who used it: as long as a corpse, by `life_ms/1`."
  @spec body_ms(map()) :: non_neg_integer()
  def body_ms(creature), do: creature |> life_ms() |> corpse_ms()

  # How long a corpse stays: 30 s, or half the respawn time if that's shorter.
  @corpse_ms 30_000
  # The corpse's time follows the respawn's: the scaled one (BezgelorCore.TimeScale), so it
  # still goes well before the respawn.
  defp corpse_ms(respawn_ms) when is_integer(respawn_ms) and respawn_ms > 0,
    do: min(corpse_budget(), div(respawn_ms, 2))

  defp corpse_ms(_respawn_ms), do: corpse_budget()

  defp corpse_budget, do: BezgelorCore.TimeScale.scale_ms(:respawn, @corpse_ms)

  @doc """
  A corpse's time is up: it leaves its viewers' clients (ServerEntityDestroy)
  and their views, and range queries for views stop returning it until it
  respawns.
  """
  @spec despawn_corpse(t(), non_neg_integer()) :: t()
  def despawn_corpse(%__MODULE__{} = cs, guid) do
    case Map.get(cs.creatures, guid) do
      %{ai: %{state: :dead}} = creature_state ->
        {:ok, writer} =
          BezgelorProtocol.Packets.World.ServerEntityDestroy.write(
            %BezgelorProtocol.Packets.World.ServerEntityDestroy{guid: guid},
            BezgelorProtocol.PacketWriter.new()
          )

        data = BezgelorProtocol.PacketWriter.to_binary(writer)

        for pid <- CreatureViewers.viewers(guid) do
          BezgelorProtocol.Connection.send_packet(pid, :server_entity_destroy, data)
          send(pid, {:forget_creature, guid})
          CreatureViewers.remove(guid, pid)
        end

        # A script's spawn (no respawn) is gone for good once its corpse is.
        if get_in(creature_state, [:spawn_def, :respawn_time_ms]) == 0,
          do: drop(cs, guid),
          else: put(cs, Map.put(creature_state, :despawned, true))

      _ ->
        cs
    end
  end

  @entity_type_pet 24

  @doc """
  Spawn a class pet or a quest's companion (`BezgelorWorld.Zone.Pets`): Creature2
  `creature_id` at `position`, entity type Pet (24, NexusForever PetEntityModel with
  its owner) for a pet and 0 for a companion, on its owner's faction, never wandering
  or aggroing on its own.
  `pet` (`%{owner, spell4_id, expires_at}`) is kept in its spawn definition.
  It faces `rotation` (`{yaw, pitch, roll}`).
  """
  @spec spawn_pet(
          t(),
          non_neg_integer(),
          tuple(),
          non_neg_integer(),
          non_neg_integer(),
          map(),
          tuple()
        ) :: {{:ok, non_neg_integer()} | {:error, term()}, t()}
  def spawn_pet(%__MODULE__{} = cs, creature_id, {x, y, z}, level, faction, pet, rotation \\ {0.0, 0.0, 0.0}) do
    spawn_def = %{
      creature_id: creature_id,
      position: [x, y, z],
      rotation: rotation,
      # (a quest's companion is an ordinary creature to the client, not a pet: `Zone.Pets.companion/4`)
      entity_type: if(is_map_key(pet, :companion), do: 0, else: @entity_type_pet),
      faction1: faction,
      faction2: faction,
      pet: pet,
      stat_overrides: [%{stat_id: 10, value: level / 1}],
      respawn_time_ms: 0
    }

    case spawn_creature_from_def(spawn_def, cs.world_id) do
      {:ok, creature_state} -> {{:ok, creature_state.entity.guid}, put(cs, creature_state)}
      {:error, reason} -> {{:error, reason}, cs}
    end
  end

  @doc """
  A knockback or pull (ForcedMove) moves a living creature to `position`: it
  stops any movement and its viewers see it placed there (ServerEntityCommand
  SetPosition, blended). `blend: false` (a Teleport) places it there at once:
  a blended SetPosition is drawn as the unit sliding across. A creature a script stands in place for a
  cast (`stand_until`, the cast's `stand_ms:`) is not moved until then: Grond's Thrash holds a
  ForcedMove kind 9 on its caster, read elsewhere as a lunge to the target, which in retail he did not make
  (GitHub #2518).

  `over_ms:` (a creature's own ForcedMove row with a time, `Spell.SupportEffects`): it gets there in that many
  milliseconds, along the line (`CreatureCombat.carried/4`), instead of at once.
  """
  @spec forced_move(t(), non_neg_integer(), tuple(), integer(), keyword()) :: t()
  def forced_move(%__MODULE__{} = cs, guid, position, now, opts \\ []) do
    case Map.get(cs.creatures, guid) do
      # Aboard a platform it stays where it is on it (`Zone.Platforms.board/5`).
      %{aboard: _} ->
        cs

      %{stand_until: until} when is_integer(until) and until > now ->
        cs

      %{ai: %{state: state}} = c when state != :dead ->
        # (in its fight: one on its way home is put where the move ends, as before)
        ms = if AI.in_combat?(c.ai), do: Keyword.get(opts, :over_ms, 0), else: 0

        case if(ms > 0, do: CreatureCombat.carried(c, position, ms, now), else: :at_once) do
          :at_once -> place_at(cs, c, position, now, opts)
          carried -> put(cs, carried)
        end

      _ ->
        cs
    end
  end

  defp place_at(cs, c, position, now, opts) do
    c = CreatureCombat.held(c, now)
    mode = ServerEntityCreate.rest_mode(c, position)

    commands =
      if Keyword.get(opts, :blend, true),
        do: CreatureMovement.stop_commands(position, mode),
        else:
          CreatureMovement.mode_commands(mode) ++
            [
              %{type: :set_state_default},
              %{type: :set_move_defaults, blend: false},
              %{type: :set_position, position: position, blend: false}
            ]

    broadcast_entity_commands(c.entity.guid, commands)
    put(cs, %{c | entity: %{c.entity | position: position}})
  end

  @doc "A pet creature's owner, or nil."
  @spec pet_owner(t(), non_neg_integer()) :: non_neg_integer() | nil
  def pet_owner(%__MODULE__{} = cs, guid),
    do: get_in(cs.creatures, [guid, :spawn_def, :pet, :owner])

  # Entering combat while patrolling or wandering: the client would keep the
  # creature walking, so stop it where the server thinks it is, facing the way it
  # walked until it turns to its target. The AI
  # remembers a spline patrol's spot and resumes from there once idle again.
  defp enter_combat_state(creature_state, target_guid, now) do
    position = CreatureCombat.current_position(creature_state, now)
    creature_state = CreatureCombat.facing_its_way(creature_state, now)

    if moving?(creature_state, now),
      do:
        broadcast_entity_commands(
          creature_state.entity.guid,
          CreatureMovement.stop_commands(
            position,
            ServerEntityCreate.idle_mode(creature_state, position)
          )
        )

    %{
      creature_state
      | ai: AI.enter_combat(creature_state.ai, target_guid),
        entity: %{creature_state.entity | position: position}
    }
    |> CreatureCombat.touch(target_guid, now)
    |> CreatureCombat.entered_combat(position)
  end

  defp moving?(creature_state, now),
    do:
      Map.get(creature_state, :move) != nil or AI.current_position(creature_state.ai, now) != nil

  # -- AI ---------------------------------------------------------------------------

  @doc """
  One AI tick. Creatures in combat or evading are processed every tick
  (`BezgelorWorld.Zone.CreatureCombat`); with `idle: true` the others too
  (patrols, wandering, and aggro on nearby players). `players` is the zone's
  players as CreatureCombat sees them. Returns the creatures' casts for the
  zone to run, as `{creature_guid, request}`.

  Only the creatures that can do something this tick are looked at, found through the indexes (`active`,
  `autonomous`) and the grid (the creatures near a player). Every other creature would do nothing, so it is not
  visited; zone/creature_tick_modes_test.exs holds the tick against one that visits them all.

  `opts` may set `idle:`, `activity_range:` and, for the tests only, `seed:`
  (each creature's turn on the tick's clock and its own random stream) and `near_margin:` (metres added to the
  aggro reach of the spatial prefilter; the default is safe, a smaller value is a deliberate mutation), and `every:`
  (look at every creature of the map and ask no list for them; a function that finds the walks that are due,
  `fun.(creatures, players, range, now)`).
  """
  @spec tick(t(), map(), integer(), keyword()) :: {t(), [{non_neg_integer(), map()}]}
  def tick(%__MODULE__{} = cs, players, now, opts \\ []) do
    cs = cs |> ensure_indexes() |> ensure_awake(now, map_size(players) > 0)
    ctx = with_near(cs, players |> tick_ctx(opts) |> Map.put(:fighters, fight_counts(cs)))

    # Creatures are ticked in ascending guid order (`candidates/2`): a creature's turn can read another's current
    # state (a sparring partner's position and readiness), so the order must not depend on which are visited.
    {cs, casts} =
      cs
      |> candidates(ctx)
      |> Enum.reduce({cs, []}, fn {guid, creature_state}, acc ->
        tick_one(acc, guid, creature_state, ctx, now)
      end)

    {cs |> wander(ctx, now) |> greet(ctx, now), casts}
  end

  # People notice a player who walks up to them (`Zone.CreatureGreetings`).
  defp greet(%{greetings: %{turned: _}} = cs, %{idle?: true, players?: true} = ctx, now) do
    cs = turn_back(cs, now)
    person = &Map.get(cs.creatures, &1)
    {greetings, met} = CreatureGreetings.step(cs.greetings, ctx.players, {person, &greets?(&1, &2, ctx, now)}, now)

    Enum.reduce(met, %{cs | greetings: greetings}, fn {player, c}, cs ->
      if ctx.seed?, do: :rand.seed(:exsss, {c.entity.guid, now, 12})
      greeting(cs, c, player, ctx.players, now)
    end)
  end

  defp greet(cs, _ctx, _now), do: cs

  # It stands there with nothing else to do, and the player has it in view, is in no fight, and is one it would greet: it is no enemy
  # of theirs, and they could not attack it (neutral people a quest sends them to kill, say).
  defp greets?(c, guid, ctx, now) do
    player = Map.fetch!(ctx.players, guid)
    {faction, _} = ServerEntityCreate.creature_factions(c)
    pid = Map.get(player, :connection)
    attacker = %{type: :player, faction: player.faction, reputation: Map.get(player, :reputation) || %{}}

    stands?(c, now) and may_emote?(c, now) and is_pid(pid) and Map.get(player, :alive?, true) and
      not Map.get(player, :stealthed?, false) and not Map.has_key?(ctx.fighters, guid) and
      pid in CreatureViewers.viewers(c.entity.guid) and
      BezgelorWorld.Faction.client_disposition(faction, player.faction) != :hostile and
      not BezgelorWorld.Faction.units_hostile?(attacker, Unit.target_fields(c))
  end

  defp greeting(cs, %{entity: %{guid: guid, creature_id: id, position: at}} = c, player, players, now) do
    entry = BezgelorData.AmbientEmotes.get(id)
    watchers = watchers(%{within: CreatureGreetings.shown()}, c, players)

    cs =
      if CreatureGreetings.turns?(c) do
        yaw = CreatureGreetings.yaw(at, players[player].position)
        send_facing(guid, {yaw, 0.0, 0.0}, watchers)
        put_in(cs.greetings.turned[guid], {now + CreatureGreetings.turned_ms(), watchers})
      else
        cs
      end

    play_emote(guid, BezgelorCore.AmbientEmotes.pick(CreatureGreetings.gestures(entry)), watchers)

    put(
      cs,
      Map.merge(c, %{
        greeted_at: now,
        emote_ends_at: now + BezgelorCore.AmbientEmotes.hold_ms(entry.gap_ms),
        emote_for: watchers,
        next_emote_at: now + entry.gap_ms
      })
    )
  end

  # Who turned to a player looks where it looked before. (The server's own facing of it never changed. After a fight it is turned
  # back anyway, and one that is busy waits until it is done.)
  defp turn_back(cs, now) do
    Enum.reduce(cs.greetings.turned, cs, fn {guid, {until, watchers}}, cs ->
      c = Map.get(cs.creatures, guid)

      cond do
        until > now ->
          cs

        c != nil and c.ai.state == :idle and not stands?(c, now) ->
          cs

        true ->
          if c != nil and c.ai.state == :idle, do: send_facing(guid, c.entity.rotation, watchers)
          update_in(cs.greetings.turned, &Map.delete(&1, guid))
      end
    end)
  end

  defp send_facing(guid, rotation, watchers) do
    data = CreatureMovement.encode(guid, CreatureMovement.face_commands(rotation))

    for pid <- watching(guid, watchers),
        do: BezgelorProtocol.Connection.send_packet(pid, :server_entity_command, data)

    :ok
  end

  # How many creatures fight each player (the one each is turned to since its last tick).
  defp fight_counts(%{creatures: creatures} = cs) do
    guids = if is_map(cs.active), do: Map.keys(cs.active), else: Map.keys(creatures)

    for guid <- guids,
        %{ai: %{state: :combat}, announced_target: target} when target != nil <- [Map.get(creatures, guid)],
        reduce: %{},
        do: (counts -> Map.update(counts, target, 1, &(&1 + 1)))
  end

  @kit_casts_kept_ms 300_000
  defp note_kit_cast(cs, creature_state, players, now) do
    with target when target != nil <- CreatureCombat.kit_cast_at(creature_state, now),
         %{position: position} <- Map.get(players, target) do
      recent =
        Map.filter(kit_casts(cs), fn {_player, {at, _caster, _place}} ->
          now - at < @kit_casts_kept_ms
        end)

      Map.put(
        cs,
        :kit_casts,
        Map.put(recent, target, {now, creature_state.entity.guid, position})
      )
    else
      _ -> cs
    end
  end

  # (a zone that was running when the field came has none)
  defp kit_casts(cs), do: Map.get(cs, :kit_casts, %{})

  # The idle creatures round the players that walk about (Zone.CreatureWander), once a second. The tick does not
  # find them by looking at creatures: their index holds the time of each one's next walk, and only those whose time
  # has come are fetched. With no player nothing is read. A walk starts only with a player within 100 m
  # (`CreatureWander.walk_range/0`), which is narrower than the activity range a zone keeps creatures awake in.
  defp wander(%{wanderers: index} = cs, %{idle?: true, players?: true, every: every} = ctx, now)
       when map_size(index) > 0 or every != nil do
    players = for {_guid, %{position: position}} <- ctx.players, do: position
    range = min(ctx.range, CreatureWander.walk_range())
    near = CreatureWander.near(players, range)

    {cs, _starts} =
      cs
      |> due_walks(ctx, players, range, near, now)
      |> Enum.reduce({cs, CreatureWander.no_starts()}, fn {_at, guid}, {cs, starts} ->
        cs = wake_on_street(cs, Map.fetch!(cs.creatures, guid), ctx, now)
        c = Map.fetch!(cs.creatures, guid)
        if ctx.seed?, do: :rand.seed(:exsss, {guid, now, 11})

        case CreatureWander.step(
               c,
               may_roam?(c, now),
               CreatureWander.near_home(near, c),
               range,
               starts,
               now
             ) do
          {:walk, path, c, starts} ->
            broadcast_entity_commands(
              guid,
              CreatureMovement.path_commands(
                path,
                c.ai.wander_speed,
                ServerEntityCreate.idle_mode(c, hd(path))
              )
            )

            {put(cs, %{c | entity: path_end(c.entity, path)}), starts}

          {:wait, c} ->
            {put(cs, c), starts}

          :stay ->
            {cs, starts}
        end
      end)

    cs
  end

  defp wander(cs, _ctx, _now), do: cs

  # Who walks a street can be due for a player near its other end while it is too far from everybody to be awake
  # (`CreatureActivity`). Its walk there, or an emote, has not been ended then, and it would stand there until somebody comes: it
  # has the idle tick it missed.
  defp wake_on_street(cs, %{wander: %{street: true}, ai: %{state: state}, entity: %{position: position}} = c, ctx, now)
       when state in [:idle, :wandering] do
    if CreatureActivity.awake?(ctx.cells, position, ctx.range) do
      cs
    else
      if ctx.seed?, do: Process.put(:ai_clock, now)
      idle_tick(cs, c, now, ctx)
    end
  end

  defp wake_on_street(cs, _c, _ctx, _now), do: cs

  defp due_walks(cs, %{every: nil}, _players, _range, near, now),
    do: CreatureWander.due(cs.wanderers, near, now)

  defp due_walks(cs, %{every: due}, players, range, _near, now),
    do: due.(cs.creatures, players, range, now)

  @doc "A creature on a stroll (`wander`) stops where it is; its next one starts as after any other. Any other unit is left alone."
  @spec end_stroll(t(), term(), integer()) :: t()
  def end_stroll(%__MODULE__{} = cs, guid, now) do
    case Map.get(cs.creatures, guid) do
      %{wander: _, ai: %{state: :wandering}} = c ->
        {_, c} = stand_where_it_is(c, now)
        put(cs, c)

      _ ->
        cs
    end
  end

  @doc """
  A player turned to a creature (a click, a talk, a use, a cast at it): one that walks about, unless it is `restless`, stops where it is and stands
  for a while (`CreatureWander.hold/2`). Any other unit is left alone.
  """
  @spec hold_wander(t(), term(), integer()) :: t()
  def hold_wander(%__MODULE__{} = cs, guid, now) do
    case Map.get(cs.creatures, guid) do
      %{wander: %{restless: true}} ->
        cs

      %{wander: _, ai: %{state: :wandering}} = c ->
        {:updated, c} = stand_where_it_is(c, now)
        put(cs, CreatureWander.hold(c, now))

      %{wander: _, ai: %{state: :idle}} = c ->
        put(cs, CreatureWander.hold(c, now))

      _ ->
        cs
    end
  end

  defp tick_ctx(players, opts) do
    range = Keyword.get(opts, :activity_range, CreatureActivity.default_range())
    players? = map_size(players) > 0

    %{
      idle?: Keyword.get(opts, :idle, true),
      seed?: Keyword.get(opts, :seed, false),
      near_margin: Keyword.get(opts, :near_margin, @aggro_margin),
      every: Keyword.get(opts, :every),
      near: %{},
      by_cell: nil,
      players?: players?,
      players: players,
      range: range,
      cells: if(players?, do: CreatureActivity.awake_cells(players, range), else: MapSet.new())
    }
  end

  # A zone whose struct has no grid or predates the indexes (hot-loaded state, a struct built by hand) gets them
  # rebuilt from its creatures on its first tick, so a tick never reads a missing field.
  defp ensure_indexes(%__MODULE__{} = cs) do
    cs =
      Map.merge(
        %{active: nil, autonomous: nil, awake_cells: nil, awake_cell: nil, awake_at: nil},
        cs
      )

    if is_map(cs.grid) and is_map(cs.active) and is_map(cs.autonomous),
      do: cs,
      else: reindex(%{cs | grid: %{}})
  end

  # `awake_cells` made from the autonomous creatures when the struct has none or its last tick with players is too long
  # ago. A tick without players does not read them and leaves the struct as it is.
  defp ensure_awake(%{awake_cells: cells, awake_cell: filed} = cs, _now, false)
       when is_map(cells) and is_map(filed),
       do: cs

  defp ensure_awake(%{awake_cells: cells, awake_cell: filed, awake_at: at} = cs, now, true)
       when is_map(cells) and is_map(filed) and (at == nil or now - at < @awake_gap_ms),
       do: %{cs | awake_at: now}

  defp ensure_awake(cs, now, _players?) do
    Enum.reduce(
      cs.autonomous,
      %{cs | awake_cells: %{}, awake_cell: %{}, awake_at: now},
      fn {guid, _}, cs ->
        case cs.creatures do
          %{^guid => c} -> file_awake(cs, guid, awake_entry(c))
          _ -> cs
        end
      end
    )
  end

  # The `{guid, state}` pairs `tick_one/5` could act on: the fighters, the autonomous creatures (patrol, wander,
  # scripted, sparring, hazards, ambient emotes) in the cells round the players (`with_awake/3`) and the creatures
  # within aggro reach of a player (`ctx.near`).
  # With no player only the fighters among them do anything. (`every:`, tests only: the whole map.)
  defp candidates(cs, %{every: every}) when every != nil,
    do: Enum.sort_by(cs.creatures, &elem(&1, 0))

  defp candidates(cs, ctx) do
    ctx.near
    |> Map.merge(cs.active)
    |> with_awake(cs, ctx)
    |> Map.keys()
    |> Enum.sort()
    |> Enum.flat_map(fn guid ->
      case Map.fetch(cs.creatures, guid) do
        {:ok, c} -> [{guid, c}]
        :error -> []
      end
    end)
  end

  # The autonomous creatures that are awake; in an idle tick all of them, between two only those that act then too.
  defp with_awake(found, _cs, %{players?: false}), do: found

  defp with_awake(found, cs, %{range: range}) when range != @awake_range,
    do: Map.merge(found, cs.autonomous)

  defp with_awake(found, cs, %{idle?: idle?, cells: cells}) do
    Enum.reduce(cells, found, fn cell, found ->
      case cs.awake_cells do
        %{^cell => members} when idle? ->
          Map.merge(found, members)

        %{^cell => members} ->
          for {guid, true} <- members, reduce: found, do: (found -> Map.put(found, guid, true))

        _ ->
          found
      end
    end)
  end

  # The creatures filed within the aggro reach of a player: `ctx.near`. Only these can find anyone to attack, so
  # only these look at the players (`idle_ai_tick/4`), and each at the players filed for its own cells
  # (`ctx.by_cell`, `seen_players/4`). Without players there are none, and between two idle ticks nobody looks.
  defp with_near(cs, %{players?: true, every: every} = ctx) when every != nil,
    do: %{ctx | near: Map.new(cs.creatures, fn {guid, _} -> {guid, true} end)}

  defp with_near(cs, %{players?: true, idle?: true} = ctx) do
    by_cell = Enum.reduce(ctx.players, %{}, &reach_cells(&1, &2, ctx.near_margin))

    near =
      Enum.reduce(by_cell, cs.grid_mobile, fn {cell, _players}, near ->
        case cs.grid do
          %{^cell => members} -> Map.merge(near, members)
          _ -> near
        end
      end)

    %{ctx | near: near, by_cell: by_cell}
  end

  defp with_near(_cs, ctx), do: ctx

  # A player, filed in every grid cell within the aggro reach of it. `CreatureCombat` notices a player at
  # most 15 m from the creature, plus the player's hit radius and 2 m (`aggro_candidates/4`); the grid's cells
  # are wider than that, and `@aggro_margin` adds more on top. A scripted unit with an `aggro_range` is
  # `autonomous?/1`, so it never depends on this box.
  defp reach_cells({guid, %{position: {x, _y, z}} = p}, by_cell, margin) do
    r = @aggro_reach + Map.get(p, :hit_radius, 1.0) + margin
    {cx0, cx1} = {grid_cell(x - r), grid_cell(x + r)}
    {cz0, cz1} = {grid_cell(z - r), grid_cell(z + r)}

    for cx <- cx0..cx1//1, cz <- cz0..cz1//1, reduce: by_cell do
      by_cell -> Map.update(by_cell, {cx, cz}, %{guid => p}, &Map.put(&1, guid, p))
    end
  end

  # The players a creature looks at in this idle tick: those within reach of the cells it is filed in. All of them for
  # a unit whose script gives it a range of its own (`script_flags`), one filed as :mobile, one on a way with bends
  # (it is filed by the way's two ends), and the reference tick.
  defp seen_players(%{by_cell: by_cell} = ctx, cs, guid, c)
       when is_map(by_cell) and not is_map_key(c, :script_flags) do
    case cs.grid_cells do
      _ when is_map_key(c, :move) and is_map_key(c.move, :points) ->
        ctx.players

      %{^guid => [cell]} ->
        Map.get(by_cell, cell, %{})

      %{^guid => [_ | _] = cells} ->
        Enum.reduce(cells, %{}, &Map.merge(&2, Map.get(by_cell, &1, %{})))

      _ ->
        ctx.players
    end
  end

  defp seen_players(ctx, _cs, _guid, _c), do: ctx.players

  # One creature's turn in a tick, `{cs, casts}` in and out.
  defp tick_one({cs, casts}, guid, creature_state, ctx, now) do
    %{idle?: idle?, players?: players?, players: players, range: range, cells: cells} = ctx

    # Test seam: each creature's turn on the given clock and its own random stream, so two ways of ticking the
    # same creatures compare whatever order they meet them in (`seed: true`; `BezgelorCore.AI` reads `:ai_clock`).
    if ctx.seed? do
      Process.put(:ai_clock, now)
      :rand.seed(:exsss, {guid, now, 7})
    end

    cond do
      # Plain world objects (mailboxes, bind points, harvest nodes, portals)
      # have no AI: nothing to tick, no aggro scan.
      plain_object?(creature_state) ->
        {cs, casts}

      active?(creature_state.ai) ->
        before = creature_state.ai.state
        creature_state =
          creature_state
          |> Map.drop([:next_emote_at, :emote_ends_at, :emote_for, :reply])
          |> CreatureRest.disturbed()
          |> recharge_armor(now)

        fought = with_fought_pets(cs, creature_state, players, now)
        pack = %{fighters: ctx.fighters, kit_casts: kit_casts(cs)}
        {creature_state, new_casts} = CreatureCombat.tick(creature_state, fought, now, pack)
        cs = cs |> put(creature_state) |> note_kit_cast(creature_state, fought, now)

        # (one that stands at its place already is home in the same tick: idle, without an evade in between)
        cs =
          if before == :combat and creature_state.ai.state in [:evade, :idle],
            do: evaded(cs, creature_state),
            else: cs

        {cs, new_casts ++ casts}

      not players? ->
        {cs, casts}

      # A hazard casts at a player in reach (Zone.Hazards), looked at every tick: a moving
      # beam is past in less than the idle tick's second.
      Hazards.hazard?(creature_state) ->
        if CreatureActivity.awake?(cells, creature_state.entity.position, range),
          do: hazard_tick(cs, guid, players, now, casts, ctx),
          else: {cs, casts}

      # Creatures far from every player sleep (Zone.CreatureActivity, #93).
      idle? ->
        if CreatureActivity.awake?(cells, creature_state.entity.position, range) and
             not quiet_idle?(creature_state, scan?(ctx, guid, creature_state), now),
           do: {idle_tick(cs, creature_state, now, ctx), casts},
           else: {cs, casts}

      # Between idle ticks, creatures already patrolling or wandering still
      # get their next leg as soon as one ends (aggro scans stay on idle
      # ticks); waiting up to a second made them stop and start.
      creature_state.ai.state in [:patrol, :wandering] and
          CreatureActivity.awake?(cells, creature_state.entity.position, range) ->
        {move_tick(cs, creature_state, now), casts}

      true ->
        {cs, casts}
    end
  end

  defp active?(%{state: state}), do: state in [:combat, :evade]
  defp active?(_), do: false

  # An idle hazard: its patrol as any other creature's, then its cast.
  defp hazard_tick(cs, guid, players, now, casts, ctx) do
    creature_state = Map.fetch!(cs.creatures, guid)

    cs =
      cond do
        ctx.idle? -> idle_tick(cs, creature_state, now, ctx)
        creature_state.ai.state in [:patrol, :wandering] -> move_tick(cs, creature_state, now)
        true -> cs
      end

    {creature_state, new_casts} = Hazards.cast(Map.fetch!(cs.creatures, guid), players, now)
    {put(cs, creature_state), new_casts ++ casts}
  end

  defp plain_object?(%{spawn_def: %{plain: true}}), do: true

  # An ore wurm (Zone.OreWurms) is a HarvestUnit that fights back: it has the AI tick.
  defp plain_object?(%{spawn_def: %{ore_wurm: _}}), do: false

  defp plain_object?(%{spawn_def: %{entity_type: type}}) when type in @plain_object_types,
    do: true

  defp plain_object?(_), do: false

  # A creature that just gave up its fight resets: its auras go (debuffs, crowd
  # control and DoTs from the fight, told to its viewers) and its base
  # interrupt armor comes back, as it heals to full when it gets home
  # (CreatureCombat). Designed: retail evade is a full reset (health,
  # cooldowns; docs/research/2026-10-11-combat-audit.md).
  defp evaded(cs, %{entity: %{guid: guid}} = c) do
    cs =
      case Map.get(c, :auras, %{}) do
        auras when map_size(auras) > 0 ->
          {auras, events} = Auras.remove(auras, :all, :removed)
          announce(c, events, auras)
          put(cs, Map.put(c, :auras, auras))

        _ ->
          cs
      end

    restore_armor(cs, guid)
  end

  # Base interrupt armor back to full (evade), told to its viewers if it changed.
  defp restore_armor(cs, guid) do
    case Map.get(cs.creatures, guid) do
      %{} = c ->
        max = max_armor(c)

        if base_armor(c) < max do
          broadcast_to_viewers(
            guid,
            armor_stat(guid, max + Auras.interrupt_armor(Map.get(c, :auras, %{})))
          )
        end

        put(cs, c |> Map.put(:interrupt_armor, nil) |> Map.put(:armor_hit_at, nil))

      nil ->
        cs
    end
  end

  # An idle creature (standing, patrolling or wandering): aggro on a hostile
  # player in range, else carry on.
  defp idle_tick(cs, creature_state, now, ctx) do
    cs
    |> idle_ai_tick(creature_state, now, ctx)
    |> ambient_emote(creature_state.entity.guid, ctx.players, now)
    |> rest(creature_state.entity.guid, now)
  end

  # An idle tick would leave this creature as it is: it stands (or is dead), does not look at the players, is
  # not sparring, has no emote due and none to end (`idle_ai_tick/4` and `ambient_emote/4` would both do nothing).
  defp quiet_idle?(%{ai: %{state: :dead}}, _scan?, _now), do: true

  defp quiet_idle?(%{ai: %{state: :idle} = ai} = c, scan?, now) do
    not scan? and not ai.patrol_enabled and not ai.wander_enabled and not Map.has_key?(c, :spar_partner) and
      not CreatureRest.rests?(c) and
      not Map.has_key?(c, :emote_ends_at) and
      ((is_integer(Map.get(c, :next_emote_at)) and c.next_emote_at > now) or
         ambient_entry(c.entity.creature_id, c) == nil)
  end

  defp quiet_idle?(_c, _scan?, _now), do: false

  # Whether a creature looks at the players this tick: those within reach of one do (`with_near/2`); a scripted
  # unit's `aggro_range` may be wider, so it always does.
  defp scan?(%{near: near}, guid, c), do: Map.has_key?(near, guid) or Map.has_key?(c, :script_flags)

  defp idle_ai_tick(
         cs,
         %{ai: ai, entity: %{guid: guid}} = creature_state,
         now,
         %{players: players} = ctx
       ) do
    # What the scan learns of the creature is kept with it (CreatureCombat.aggro_scan_target/3).
    {target, cs, creature_state} =
      if ai.state in [:idle, :patrol, :wandering] and scan?(ctx, guid, creature_state) do
        position = CreatureCombat.current_position(creature_state, now)

        case CreatureCombat.aggro_scan_target(
               creature_state,
               seen_players(ctx, cs, guid, creature_state),
               position
             ) do
          {target, ^creature_state} -> {target, cs, creature_state}
          {target, kept} -> {target, put(cs, kept), kept}
        end
      else
        {nil, cs, creature_state}
      end

    cond do
      target != nil ->
        put(cs, enter_combat_state(creature_state, target, now))

      # A staged fighter stays put and spars with its partner (Zone.Sparring).
      Sparring.staged?(creature_state) ->
        Sparring.tick(cs, creature_state, now, players)

      needs_ai_processing?(creature_state, now) ->
        case process_creature_ai(creature_state, now) do
          {:no_change, _} -> cs
          {:updated, new_creature_state} -> put_moved(cs, new_creature_state)
        end

      true ->
        cs
    end
  end

  # A creature out of combat plays its ambient emotes (BezgelorData.AmbientEmotes, scheduled by
  # BezgelorCore.AmbientEmotes) to whoever sees it. Not a scripted unit without the
  # `ambient_emotes` flag, a busy unit, one under crowd control, or a quest scene's that holds a pose (`posed?/2`).
  # A gesture of our choice (an entry with `within`) is for the players that near, and only while the creature stands.
  defp ambient_emote(cs, guid, players, now) do
    cs |> end_emote(guid, now) |> play_ambient_emote(guid, players, now)
  end

  # The client holds an emote that changes the stand state until the stand state changes again: the creature is put
  # back to its own one when the emote's hold is over (`BezgelorCore.AmbientEmotes.hold_ms/1`).
  defp end_emote(cs, guid, now) do
    case Map.get(cs.creatures, guid) do
      # It began to fight this very tick: its combat stance has ended the emote, and the idle one would undo that.
      %{ai: %{state: :combat}} ->
        cs

      %{emote_ends_at: ends_at} = c when ends_at <= now ->
        watchers = Map.get(c, :emote_for, :all)
        idle_stand_state(guid, spawn_stand_state(Map.get(c, :spawn_def)), watchers)

        # Only after a gesture of our choice: many who hold something were recorded emoting every ten seconds or so, and
        # a weapon that goes and comes back so often looks wrong.
        if ours?(c) and stands?(c, now) and weapon_out?(c),
          do: draw_weapon(guid, watchers)

        put(cs, Map.drop(c, [:emote_ends_at, :emote_for]))

      _ ->
        cs
    end
  end

  # Scrab.m3 lacks /eat and its fallback. Emotes 71 and 72 play the same swings as
  # the Scrab's non-combat attacks (Spell4 35868 and 35869).
  defp ambient_entry(25_029, %{feeding_on: _}),
    do: %{gap_ms: 4_000, within: 40, emotes: [{71, 1}, {72, 1}]}

  defp ambient_entry(id, _c), do: BezgelorData.AmbientEmotes.get(id)

  # Are its gestures our choice?
  defp ours?(%{entity: %{creature_id: id}} = c),
    do: match?(%{within: _}, ambient_entry(id, c))

  defp play_ambient_emote(cs, guid, players, now) do
    with %{ai: %{state: state}, entity: %{creature_id: creature_id}} = c when state in [:idle, :patrol, :wandering] <-
           Map.get(cs.creatures, guid),
         # Not due yet: `AmbientEmotes.step/3` waits and keeps the time, whoever may emote.
         false <- emote_not_due?(c, now),
         %{gap_ms: gap} = entry <- ambient_entry(creature_id, c),
         true <- may_emote?(c, now) and not posed?(entry, c),
         # One that walks about emotes when it stands: an emote sets its stand state, and it would slide along.
         false <- state == :wandering and Map.has_key?(c, :wander),
         true <- not Map.has_key?(entry, :within) or stands?(c, now) do
      step = BezgelorCore.AmbientEmotes.step(Map.get(c, :next_emote_at), gap, now)
      {what, next_at, entry, cs} = take_turn(step, entry, c, cs, now)

      watchers =
        case what do
          :play when is_map_key(c, :feeding_on) ->
            entry |> watchers(c, players) |> who_have(c.feeding_on)

          :play ->
            watchers(entry, c, players)

          {:answer, other} ->
            entry |> watchers(c, players) |> who_have(other)

          :wait ->
            %{}
        end

      c = Map.delete(c, :reply)

      c =
        if watchers == %{} do
          c
        else
          play_emote(guid, BezgelorCore.AmbientEmotes.pick(entry), watchers)
          c = Map.put(c, :emote_ends_at, now + BezgelorCore.AmbientEmotes.hold_ms(gap))
          if watchers == :all, do: c, else: Map.put(c, :emote_for, watchers)
        end

      if next_at == Map.get(c, :next_emote_at) and what == :wait,
        do: cs,
        else: put(cs, Map.put(c, :next_emote_at, next_at))
    else
      _ -> cs
    end
  end

  # Two who talk (`Zone.CreatureTalks`) take turns: whose gesture comes first opens, and the other answers as it ends. While one
  # of them has something else to do, the other gestures at its own pace, and an answer to somebody who is gone is left out.
  # A player who doesn't have the one it answers (hidden for them by a quest's state, say) isn't shown the answer (`who_have/2`).
  @late_answer_ms 2_000
  defp take_turn({:play, alone_at}, entry, %{talk: %{gap: gap, with: other} = talk} = c, cs, now) do
    partner = Map.get(cs.creatures, other)
    # (One that was busy when it was to answer lets it be.)
    reply = if now - c.next_emote_at <= @late_answer_ms, do: Map.get(c, :reply)
    free? = &(&1 != nil and stands?(&1, now) and may_emote?(&1, now))

    cond do
      not (free?.(c) and free?.(partner) and CreatureTalks.near?(c, partner)) ->
        {if(reply, do: :wait, else: :play), alone_at, entry, cs}

      reply != nil ->
        next_at = if reply > now, do: reply, else: alone_at
        {{:answer, other}, next_at, CreatureTalks.part(entry, talk, :answers), cs}

      true ->
        {answer_at, mine, theirs} = BezgelorCore.AmbientEmotes.exchange(gap, now)
        partner = Map.merge(partner, %{next_emote_at: answer_at, reply: theirs})
        {:play, mine, CreatureTalks.part(entry, talk, :opens), put(cs, partner)}
    end
  end

  defp take_turn({what, next_at}, entry, _c, cs, _now), do: {what, next_at, entry, cs}

  # Does it stand, with nothing else to do: no walk, no patrol, no move, no pose a script holds it in, no cast, and nobody
  # who fought it (the loot tag)?
  defp stands?(%{ai: %{state: :idle, patrol_enabled: false}} = c, now),
    do:
      Enum.all?([:move, :held_stand, :tag], &(Map.get(c, &1) == nil)) and
        (Map.get(c, :casting_until) || now) <= now

  defp stands?(_c, _now), do: false

  # Who is shown an emote: everybody who has the creature, or for a gesture of our choice only the players near it (a map of their
  # connections: in a crowd each viewer is looked up in it).
  defp watchers(%{within: within}, %{entity: %{position: {x, y, z}}}, players) do
    for {_guid, %{position: {px, py, pz}, connection: pid}} <- players,
        is_pid(pid),
        (px - x) ** 2 + (py - y) ** 2 + (pz - z) ** 2 <= within * within,
        into: %{},
        do: {pid, true}
  end

  defp watchers(_entry, _c, _players), do: :all

  # Those of them who have creature `guid` too.
  defp who_have(watchers, guid) do
    have = CreatureViewers.viewers(guid)
    if watchers == :all, do: Map.new(have, &{&1, true}), else: Map.take(watchers, have)
  end

  defp watching(guid, :all), do: CreatureViewers.viewers(guid)
  defp watching(guid, pids), do: Enum.filter(CreatureViewers.viewers(guid), &is_map_key(pids, &1))

  # The mode a creature takes its idle ways in (`CreatureMovement.path_commands/3`, `spline_commands/3`).
  defp mode(creature_state), do: ServerEntityCreate.route_mode(creature_state)

  # A resting creature's cycle (Zone.CreatureRest): lie, get up, walk a few metres, lie down.
  defp rest(cs, guid, now) do
    with %{rest: _} = c <- Map.get(cs.creatures, guid),
         {action, c} <- CreatureRest.step(c, now, may_roam?(c, now)) do
      c =
        case action do
          {:walk, path} ->
            broadcast_entity_commands(
              guid,
              CreatureMovement.path_commands(path, c.ai.wander_speed, mode(c))
            )

            %{c | entity: path_end(c.entity, path)}

          _ ->
            c
        end

      put(cs, c)
    else
      _ -> cs
    end
  end

  defp emote_not_due?(c, now) do
    case Map.get(c, :next_emote_at) do
      next_at when is_integer(next_at) -> next_at > now
      _ -> false
    end
  end

  @doc false
  # Public for the tests.
  def may_emote?(c, now) do
    match?(%{ambient_emotes: true}, Map.get(c, :script_flags, %{ambient_emotes: true})) and
      Map.get(c, :busy) != true and not Sparring.in_bout?(c) and
      not CreatureCombat.incapacitated?(c, now)
  end

  # Who may walk about or lie down and get up: who may emote, but nobody of a quest scene, which has a place for each.
  defp may_roam?(c, now), do: may_emote?(c, now) and not CreatureCombat.scene_creature?(c)

  # Is it one of a quest scene (only some players see it) that was recorded in a pose, not at a gesture: standing (Emotes 50),
  # a gun or a fist at the ready (39, 43), cowering (92), hurt on the ground or on its feet (98, 101), a prisoner on the knees (102)? An
  # emote of ours ends after 3 s, and the captive would stand up, or the gun go down, each time.
  @poses [39, 43, 50, 92, 98, 101, 102]

  defp posed?(%{emotes: emotes}, c),
    do: Enum.any?(emotes, fn {emote, _} -> emote in @poses end) and CreatureCombat.scene_creature?(c)

  # Silent: no chat line for the emote.
  defp play_emote(guid, emote_id, watchers) do
    packet = %BezgelorProtocol.Packets.World.ServerEmote{
      emotes_id: emote_id,
      seed: :rand.uniform(0xFFFFFFFF),
      source_unit_id: guid,
      targeted: true,
      silent: true
    }

    {:ok, writer} = BezgelorProtocol.Packets.World.ServerEmote.write(packet, BezgelorProtocol.PacketWriter.new())
    data = BezgelorProtocol.PacketWriter.to_binary(writer)

    for pid <- watching(guid, watchers),
        do: BezgelorProtocol.Connection.send_packet(pid, :server_emote, data)

    :ok
  end

  # Back to its own stand state (`spawn_stand_state/1`) and no emote.
  defp idle_stand_state(guid, stand_state, watchers) do
    alias BezgelorProtocol.Packets.World.ServerEntityStandState

    packet = %ServerEntityStandState{unit_id: guid, stand_state: stand_state, emote_id: 0}
    {:ok, writer} = ServerEntityStandState.write(packet, BezgelorProtocol.PacketWriter.new())
    data = BezgelorProtocol.PacketWriter.to_binary(writer)

    for pid <- watching(guid, watchers),
        do: BezgelorProtocol.Connection.send_packet(pid, :server_entity_stand_state, data)

    :ok
  end

  # Its weapon or tool goes back in the hand. For an emote with SheathWeapons (Emotes) the client puts it away by itself
  # (WildStar64.exe 0x1404739b0) and leaves it there; stat Sheathed 0 draws it again, for the client compares the stat with what it
  # shows (0x140470650), not with the last value it was sent.
  defp draw_weapon(guid, watchers) do
    data =
      encode_packet(%StatUpdate{unit_id: guid, stat: StatUpdate.stat_sheathed(), value: 0})

    for pid <- watching(guid, watchers),
        do: BezgelorProtocol.Connection.send_packet(pid, StatUpdate.opcode(), data)

    :ok
  end

  # Whether a player is sent the creature with something in its hand: it holds an item (Creature2.itemIdDisplayItemRight), and its spawn
  # doesn't say Sheathed.
  @doc false
  def weapon_out?(%{entity: %{creature_id: creature_id}} = c) do
    sheathed = StatUpdate.stat_sheathed()

    held? =
      match?(
        {:ok, %{itemIdDisplayItemRight: item}} when is_integer(item) and item > 0,
        Store.get_creature_full(creature_id)
      )

    stats = (Map.get(c, :spawn_def) || %{})[:stat_overrides] || []
    held? and not Enum.any?(stats, &match?(%{stat_id: ^sheathed, value: v} when v != 0, &1))
  end

  defp move_tick(cs, creature_state, now) do
    case process_creature_ai(creature_state, now) do
      {:no_change, _} -> cs
      {:updated, new_creature_state} -> put_moved(cs, new_creature_state)
    end
  end

  # A hazard whose one-way path has run its course (an avalanche at the bottom of its slope)
  # leaves, and comes back to run it again after its spawn's respawn time: at the end of its
  # path it sat playing forever, its sound drowning the zone's music and ambience (player
  # report, 2026-12-02). Designed. Only the units listed: others on one-way paths are
  # walkers, quest givers and props, which stay where their path ends.
  # 26621: Avalanche (Whitevale).
  # 9659: Game Hunter Joresh - Pathing (Deradune, reports 1065, 1082, 3333; #1330). His walk to the
  # Bloodfire Clanhall ends on the spot where the captured Joresh who gives 3177 (9661) stands: once he
  # had arrived, two of him stood there for good.
  # 35988: Raging Rapids - Avalanche Environmental Hazard (Malgrave).
  @leaves_at_path_end [26_621, 9_659, 35_988]

  defp put_moved(cs, %{path_finished: true} = c),
    do: cs |> put(Map.delete(c, :path_finished)) |> despawn_unit(c.entity.guid)

  defp put_moved(cs, c), do: put(cs, c)

  # Idle creatures that move (or may start to)
  defp needs_ai_processing?(%{ai: ai}, now) do
    ai.state == :wandering or
      ai.state == :patrol or
      (ai.state == :idle and ai.patrol_enabled) or
      (ai.state == :idle and AI.can_wander?(ai, now))
  end

  # Patrols and wandering (combat and evade are CreatureCombat's). A creature under crowd control that stops it
  # acting (Stun, Sleep, Hold, Knockdown, Disable, ...: `CreatureCombat.incapacitated?/2`) does not walk, as it
  # does not in a fight: the leg it is on ends where it has got to, and the next one starts when the crowd
  # control is over (a creature that is held lies where it was caught). One that is rooted or tethered stops too: a
  # stroll goes to a place chosen before, which may lie beyond the tether's length. A creature on a table spline is
  # the client's to move and is left to it.
  defp process_creature_ai(%{ai: %{patrol_spline: nil, state: state}} = creature_state, now)
       when state in [:idle, :patrol, :wandering] do
    if CreatureCombat.incapacitated?(creature_state, now) or CreatureCombat.rooted?(creature_state, now) or
         Tether.active(Map.get(creature_state, :auras), now) != nil,
       do: stand_where_it_is(creature_state, now),
       else: walk_creature_ai(creature_state, now)
  end

  defp process_creature_ai(creature_state, now), do: walk_creature_ai(creature_state, now)

  defp stand_where_it_is(%{ai: ai} = creature_state, now) do
    if is_integer(ai.movement_start_time) and ai.state in [:patrol, :wandering] do
      position = CreatureCombat.current_position(creature_state, now)
      # (it stands the way it was walking, not the way its path ends)
      %{entity: entity} = creature_state = CreatureCombat.facing_its_way(creature_state, now)
      mode = ServerEntityCreate.idle_mode(creature_state, position)
      broadcast_entity_commands(entity.guid, CreatureMovement.stop_commands(position, mode))

      # A patrol stays a patrol with no leg under way (its next leg starts from here, to the waypoint it was
      # walking to); a wander is over.
      ai =
        if ai.state == :patrol,
          do: AI.stop_patrol_leg(ai, now),
          else: %{ai | state: :idle, movement_path: [], movement_start_time: nil}

      {:updated, %{creature_state | ai: ai, entity: %{entity | position: position}}}
    else
      {:no_change, creature_state}
    end
  end

  defp walk_creature_ai(%{ai: ai, template: template, entity: entity} = creature_state, now) do
    context = %{attack_speed: template.attack_speed, position: entity.position}

    case AI.tick(ai, context) do
      :none ->
        {:no_change, creature_state}

      {:start_wander, new_ai} ->
        broadcast_entity_commands(
          entity.guid,
          CreatureMovement.path_commands(
            new_ai.movement_path,
            new_ai.wander_speed,
            mode(creature_state)
          )
        )

        # The client animates the path; the entity's position is where it ends.
        {:updated, %{creature_state | ai: new_ai, entity: path_end(entity, new_ai.movement_path)}}

      {:wander_complete, new_ai} ->
        {:updated, at_post(%{creature_state | ai: new_ai})}

      {:start_patrol, new_ai} ->
        broadcast_entity_commands(
          entity.guid,
          CreatureMovement.path_commands(
            new_ai.movement_path,
            new_ai.patrol_speed,
            mode(creature_state)
          )
        )

        {:updated, %{creature_state | ai: new_ai, entity: path_end(entity, new_ai.movement_path)}}

      {:patrol_segment_complete, new_ai} ->
        {:updated, %{creature_state | ai: new_ai}}

      {:start_spline_patrol, new_ai, position} ->
        # One command; the client follows the whole spline from here on.
        {_elapsed, t} = AI.spline_progress(new_ai, now)
        mode = mode(creature_state)

        broadcast_entity_commands(
          entity.guid,
          CreatureMovement.spline_commands(new_ai.patrol_spline, t, mode)
        )

        {:updated, %{creature_state | ai: new_ai, entity: %{entity | position: position}}}

      {:spline_patrol_moved, new_ai, position} ->
        {:updated, %{creature_state | ai: new_ai, entity: %{entity | position: position}}}

      {:spline_patrol_complete, new_ai, position} ->
        c = %{creature_state | ai: new_ai, entity: %{entity | position: position}}

        # A one-way path's end: a listed unit has done its run (`put_moved/2`). It walks only while idle, so
        # one that could fight is not in a fight here.
        {:updated,
         if(c.entity.creature_id in @leaves_at_path_end,
           do: Map.put(c, :path_finished, true),
           else: c
         )}
    end
  end

  # A guard back at its post looks where it was captured looking (`CreatureWander.at_post?/1`).
  defp at_post(%{entity: entity} = c) do
    if CreatureWander.at_post?(c) do
      rotation = spawn_rotation(c.spawn_def[:rotation])
      broadcast_entity_commands(entity.guid, CreatureMovement.face_commands(rotation))
      %{c | entity: %{entity | rotation: rotation}}
    else
      c
    end
  end

  # Where a creature ends a wander or patrol path, facing as its clients draw it there (along its
  # last leg, `CreatureMovement.path_end_rotation/3`): the facing positional prerequisites read
  # (Impale's and Stagger's behind cone, `Spell.Prerequisite` type 108). With the spawn facing kept,
  # a creature that had walked off was "behind" where its back was not.
  defp path_end(entity, path) do
    %{
      entity
      | position: List.last(path) || entity.position,
        rotation: CreatureMovement.path_end_rotation(path, entity.position, entity.rotation)
    }
  end

  # -- spawning from static data ----------------------------------------------------

  # The creatures of one call share their data-built templates (`data_template/3`): one per
  # Creature2 id and level, which nothing changes after spawn.
  defp spawn_from_definitions(cs, spawn_defs) do
    {count, cs, _templates} =
      spawn_defs
      # Units of an event the server doesn't run (Zone.SceneProps.unrun_event?/1) aren't spawned.
      |> Enum.reject(&BezgelorWorld.Zone.SceneProps.unrun_event?(Map.get(&1, :creature_id)))
      |> Enum.reduce({0, cs, %{}}, fn spawn_def, {count, cs, templates} ->
        case spawn_creature_from_def(SingleUnits.start(spawn_def), cs.world_id, templates) do
          {:ok, creature_state, templates} ->
            {count + 1, put(cs, creature_state), templates}

          {:error, reason} ->
            Logger.warning(
              "Failed to spawn creature #{spawn_def.creature_id} at #{inspect(spawn_def.position)}: #{inspect(reason)}"
            )

            {count, cs, templates}
        end
      end)

    {count, mark_feeders(cs)}
  end

  # Ordnance Recovery: three Scrab Corpse Feeders face a fallen expert 3.3 to 4.9 m away.
  # Keep the expert's guid because searching it hides it from just that player.
  defp mark_feeders(%{world_id: 870} = cs) do
    units = units_by_creature(cs)

    for {scrab, _} <- Map.get(units, 25_029, %{}),
        position = cs.creatures[scrab].entity.position,
        {expert, _} <- Map.get(units, 24_703, %{}),
        AI.distance(position, cs.creatures[expert].entity.position) <= 5.0,
        reduce: cs do
      cs -> update(cs, scrab, &Map.put(&1, :feeding_on, expert))
    end
  end

  defp mark_feeders(cs), do: cs

  defp spawn_creature_from_def(spawn_def, world_id) do
    with {:ok, creature_state, _templates} <- spawn_creature_from_def(spawn_def, world_id, %{}),
         do: {:ok, creature_state}
  end

  defp spawn_creature_from_def(spawn_def, world_id, templates) do
    creature_id = spawn_def.creature_id
    # A vehicle (the Exile Stinger) is created as one, so the client offers to board it.
    spawn_def = BezgelorWorld.Zone.VehicleSeats.mark(spawn_def, creature_id)
    spawn_def = mark_far_round(spawn_def)
    # A public event's unit with no QuestChecklistIdx is sent with none, not bit 0.
    spawn_def = BezgelorWorld.Quest.ChecklistIndex.event_unit(spawn_def)
    [x, y, z] = spawn_def.position
    position = {x, y, z}

    case get_creature_template(creature_id, spawn_def, templates) do
      {:error, reason} ->
        {:error, reason}

      {:ok, template, display_info, outfit_info, templates} ->
        # A unit whose guid its spawner already named (a ground cast's field unit, Spell.FieldUnit).
        guid = spawn_def[:guid] || WorldManager.generate_guid(:creature)

        # The level the client is told (the spawn's captured Level stat, else
        # the template's) and the max health it derives from it.
        level = spawn_level(spawn_def, template.level)
        spawn_def = with_table_armor(spawn_def, creature_id, level)
        max_health = BezgelorWorld.CreatureProperties.max_health(creature_id, level)
        max_health = if max_health > 0, do: max_health, else: template.max_health
        # A gathering node has the health captured with it.
        max_health = node_health(spawn_def) || max_health
        # A unit there to be healed (A Healing Hand's Injured Radiant Guards) stands wounded.
        wounded_health =
          BezgelorWorld.Zone.WoundedUnits.health(creature_id, max_health, spawn_def)

        entity = %Entity{
          guid: guid,
          type: :creature,
          name: template.name,
          display_info: display_info,
          outfit_info: outfit_info,
          faction:
            spawn_def[:faction1] || creature2_faction(creature_id) ||
              faction_to_int(template.faction),
          level: level,
          position: position,
          rotation: spawn_rotation(spawn_def[:rotation]),
          creature_id: creature_id,
          health: wounded_health || max_health,
          max_health: max_health
        }

        ai_opts =
          if static_entity?(spawn_def),
            do: [wander_enabled: false],
            else: build_ai_options(spawn_def, world_id, position)

        # Movement starts on the AI tick once the zone has players, which keeps
        # server and client timing in sync. A round flight is under way from
        # here (`patrol_opts/4`).
        creature_state = %{
          entity: entity,
          template: template,
          ai: AI.new(position, ai_opts),
          spawn_position: position,
          incarnation: System.unique_integer([:positive, :monotonic]),
          respawn_timer: nil,
          wounded_health: wounded_health,
          spawn_def:
            spawn_def
            |> Map.put(:vendor, vendor?(creature_id))
            |> BezgelorWorld.Zone.SceneProps.mark(creature_id)
            |> mark_flight(),
          world_id: world_id
        }

        # A door spawned open (an instance document's `open`: Fragment Zero's iris doors) is
        # created with StandState State1, as a script's `{:door, _, :open}` leaves it.
        creature_state =
          if spawn_def[:door_open] == true,
            do: Map.put(creature_state, :door_open, true),
            else: creature_state

        # Its rest cycle and its walks (Zone.CreatureWander), round the place it appears at: every unit made from
        # a spawn definition is made here, wherever it stands.
        {:ok,
         creature_state
         |> CreatureShield.spawned()
         |> CreatureRest.spawned()
         |> CreatureWander.spawned(), templates}
    end
  end

  # A ship on a closed round (spline mode 2) timed by the client's table, whose way takes it out of sight of where it
  # starts: with nobody near its start it would sleep there (`Zone.CreatureActivity`), and whoever stands under its way would
  # never see it pass. It is under way from the zone's load on (`patrol_opts/4`), and seen from afar (`far_view`).
  # How far: on a recording of Illium (2017) such a ship (45564 on 20284) fades in on the open sky over a player who
  # stands still, about 300 m away (its place in the picture, compared with ours from the same spot).
  @far_round_range 300.0

  defp mark_far_round(%{far_view: _} = spawn_def), do: spawn_def

  defp mark_far_round(%{spline_config: %{spline_id: spline_id, mode: 2, speed: speed}} = spawn_def)
       when is_number(speed) and speed < 0 do
    with {:ok, %{nodes: nodes}} <- Store.get_spline(spline_id),
         [start | way] <- nodes |> Enum.slice(1..-2//1) |> Enum.map(&{&1.position0, &1.position1, &1.position2}),
         true <- Enum.any?(way, &(AI.distance(start, &1) > BezgelorProtocol.CreatureView.view_range())) do
      Map.put(spawn_def, :far_view, @far_round_range)
    else
      _ -> spawn_def
    end
  end

  defp mark_far_round(spawn_def), do: spawn_def

  @doc "The units (guids) spawned with `far_view`."
  @spec far_units(t()) :: MapSet.t(non_neg_integer())
  def far_units(%__MODULE__{far_view: far}), do: far

  @doc """
  Is a unit spawned with `far_view`, now at `at`, seen from `position`? The flag is a range in metres, or true for the
  widest, 500 m.
  """
  @spec seen_from_afar?(creature_state(), {float(), float(), float()}, {float(), float(), float()}) :: boolean()
  def seen_from_afar?(creature_state, at, position), do: AI.distance(at, position) <= (far_range(creature_state) || @far_view_range)

  @doc """
  Does a client that has the unit keep it? Up to a tenth farther than it is first seen, as the other units are kept
  (200 and 220 m), so that one at the edge does not come and go.
  """
  @spec kept_from_afar?(creature_state(), {float(), float(), float()}, {float(), float(), float()}) :: boolean()
  def kept_from_afar?(creature_state, at, position),
    do: AI.distance(at, position) <= (far_range(creature_state) || @far_view_range) * 1.1

  @doc "How far off a unit spawned with `far_view` is first seen, nil for any other."
  @spec far_range(map()) :: number() | nil
  def far_range(%{spawn_def: %{far_view: range}}) when is_number(range), do: range
  def far_range(%{spawn_def: %{far_view: true}}), do: @far_view_range
  def far_range(_creature), do: nil

  @doc false
  # A spawn definition with the steps of spawn_creature_from_def/2 that read only the definition and the
  # data, in its order: the vehicle mark, the event unit's checklist index, the interrupt armor when the
  # spawn names its own level (otherwise the level is the unit's draw, and the armor waits for it), the
  # vendor flag and the scene prop marks. Zone.SpawnDefs stores definitions this way; on one of them each
  # step in spawn_creature_from_def/2 puts what is already there and returns the definition itself.
  def prepare_def(%{creature_id: creature_id} = spawn_def) do
    spawn_def = BezgelorWorld.Zone.VehicleSeats.mark(spawn_def, creature_id)
    spawn_def = mark_far_round(spawn_def)
    spawn_def = BezgelorWorld.Quest.ChecklistIndex.event_unit(spawn_def)

    spawn_def =
      case spawn_level(spawn_def, nil) do
        nil -> spawn_def
        level -> with_table_armor(spawn_def, creature_id, level)
      end

    spawn_def
    |> Map.put(:vendor, vendor?(creature_id))
    |> BezgelorWorld.Zone.SceneProps.mark(creature_id)
    |> mark_flight()
  end

  # The two Crimson Attackships of Galeras (20431, "Q4761 - Crimson Attack Ship - Galeras - Flavor") fly a round of
  # more than 2 km in 32 s, past players who are never near its start: they are under way from the zone's load on (a
  # creature far from every player sleeps, `Zone.CreatureActivity`; `patrol_opts/4`, `respawned_ai/1`) and seen from afar
  # (`far_view`).
  defp mark_flight(%{creature_id: id} = spawn_def) when id in @round_flights, do: Map.put(spawn_def, :far_view, true)

  # The two Exile mortars of Crimson Isle (25683, 25685, `Scripts.CrimsonIsleSentryLights`) shell lights up to 223 m away: a
  # client without the unit of the gun would be shown no shell and no blast.
  @far_guns [25_683, 25_685]
  @far_gun_range 250.0
  defp mark_flight(%{creature_id: id} = spawn_def) when id in @far_guns, do: Map.put(spawn_def, :far_view, @far_gun_range)
  defp mark_flight(spawn_def), do: spawn_def

  # The facing a spawn was captured with (NexusForever creature.Rotation: yaw,
  # pitch, roll in radians; yaw first), as the entity's rotation. It is what
  # ServerEntityCreate's SetRotation sends and what a creature returns to when
  # it leaves a fight (`CreatureCombat`). Spawn definitions carry a list (the
  # static data) or a tuple (scripts); none means north (0, 0, 0).
  @doc false
  def spawn_rotation([x, y, z]) when is_number(x) and is_number(y) and is_number(z),
    do: {x / 1, y / 1, z / 1}

  def spawn_rotation({x, y, z}) when is_number(x) and is_number(y) and is_number(z),
    do: {x / 1, y / 1, z / 1}

  def spawn_rotation(_), do: {0.0, 0.0, 0.0}

  # NexusForever entity_stats Health (stat 0) of a HarvestUnit spawn, or nil.
  defp node_health(%{entity_type: @harvest_unit} = spawn_def) do
    Enum.find_value(spawn_def[:stat_overrides] || [], fn
      %{stat_id: 0, value: health} when health >= 1 -> trunc(health)
      _ -> nil
    end)
  end

  defp node_health(_spawn_def), do: nil

  # NexusForever entity_stats Level (stat 10), as sent in ServerEntityCreate.
  defp spawn_level(spawn_def, default) do
    Enum.find_value(spawn_def[:stat_overrides] || [], default, fn
      %{stat_id: 10, value: level} when level > 0 -> trunc(level)
      _ -> nil
    end)
  end

  # The StandState (stat 12) a spawn is created in, as sent in ServerEntityCreate: Stand unless the spawn says another.
  # Not State0, which some models draw as another look: the Caretaker's hologram is off in it (#2482).
  defp spawn_stand_state(spawn_def) do
    Enum.find_value(spawn_def[:stat_overrides] || [], 0, fn
      %{stat_id: 12, value: state} -> trunc(state)
      _ -> nil
    end)
  end

  # Interrupt armor (stat 21) from the client tables. In this order:
  #
  #   * An instance encounter whose data states an armor is left to its script
  #     (`encounter_armor_ids/0`).
  #   * A creature whose own value (Creature2OverrideProperties) for InterruptArmor_Threshold (44) is
  #     negative can't be interrupted, also when its spawn was captured with 0: the capture is the
  #     points it had, the archived Jabbithole pages show the same creatures (Buzzbing Hive, the
  #     Clones of the Halls, Access Guardian Y-83) with -1.
  #   * A captured spawn keeps its captured armor (it equals the own value whenever that is 0 or more).
  #   * Any other spawn (designed spawns, instance and script adds) gets the creature's own value, 0
  #     included, or without one CreatureLevel x Creature2Difficulty x ArcheType x Tier, which gives the
  #     captured value for 99.8% of the 48,270 captured spawns. That formula counts only for creatures
  #     with a difficulty: the bare table default (1) would arm props and world objects.
  @property_interrupt_armor 44

  @doc false
  def with_table_armor(spawn_def, creature_id, level) do
    captured = Enum.find_value(spawn_def[:stat_overrides] || [], &(&1.stat_id == @stat_interrupt_armor && &1.value))
    own = BezgelorWorld.CreatureProperties.own_value(creature_id, @property_interrupt_armor)

    cond do
      captured != nil and not (captured == 0 and is_number(own) and own < 0) -> spawn_def
      MapSet.member?(encounter_armor_ids(), creature_id) -> spawn_def
      is_nil(own) and not difficulty?(creature_id) -> spawn_def
      true -> put_armor(spawn_def, table_armor(creature_id, level))
    end
  end

  defp table_armor(creature_id, level),
    do: trunc(BezgelorWorld.CreatureProperties.property(creature_id, level, @property_interrupt_armor))

  defp difficulty?(creature_id) do
    case BezgelorData.Store.get(:creatures, creature_id) do
      {:ok, %{difficulty_id: d}} when is_integer(d) and d > 0 -> true
      _ -> false
    end
  end

  defp put_armor(spawn_def, 0), do: spawn_def

  defp put_armor(spawn_def, armor) do
    stats = Enum.reject(spawn_def[:stat_overrides] || [], &match?(%{stat_id: @stat_interrupt_armor}, &1))
    Map.put(spawn_def, :stat_overrides, stats ++ [%{stat_id: @stat_interrupt_armor, value: armor / 1}])
  end

  @doc """
  The Creature2 ids of the instance encounters (encounters, trash and units) whose script data
  states an `interrupt_armor` (for any difficulty): their encounter decides their armor (its
  script sets it, and a difficulty it names none for has none, as Grond the Corpsemaker on
  normal), so `with_table_armor/3` does not fill it. Designed (2026-12-07). Read once.
  """
  @spec encounter_armor_ids() :: MapSet.t()
  def encounter_armor_ids do
    case :persistent_term.get({__MODULE__, :encounter_armor_ids}, nil) do
      nil ->
        ids =
          for instance <- BezgelorData.Instances.all(),
              encounter <-
                List.wrap(instance["encounters"]) ++
                  List.wrap(instance["trash"]) ++ List.wrap(instance["units"]),
              is_map(encounter),
              %{"script" => %{"encounter" => %{"interrupt_armor" => _}}} <- [encounter],
              id <- encounter_ids(encounter["creature_id"]),
              into: MapSet.new(),
              do: id

        :persistent_term.put({__MODULE__, :encounter_armor_ids}, ids)
        ids

      ids ->
        ids
    end
  end

  defp encounter_ids(id) when is_integer(id), do: [id]
  defp encounter_ids(%{} = ids), do: ids |> Map.values() |> Enum.filter(&is_integer/1)
  defp encounter_ids(ids) when is_list(ids), do: Enum.filter(ids, &is_integer/1)
  defp encounter_ids(_), do: []

  # World objects spawned through the creature pipeline (NexusForever entity types
  # Simple 10, AiTurret 13, SimpleCollidable 32: arrows, pads, barriers, holograms)
  # never wander or auto-patrol; only NonPlayer (0) units move.
  defp static_entity?(spawn_def), do: (spawn_def[:entity_type] || 0) != 0

  # Vendors are created with HasInteractionPrereq, which is what makes the client
  # show them as vendors (and give them a nameplate). Not a banker, auctioneer or
  # other service NPC with nothing to sell (`BezgelorWorld.Vendor.offered?/1`).
  defp vendor?(creature_id), do: BezgelorWorld.Vendor.offered?(creature_id)

  # AI options from the spawn definition:
  #   - patrol_waypoints: [...] - pre-enriched patrol waypoints from entity_spline matching
  #   - patrol_path: "path_name" - named patrol path from patrol_paths.json
  #   - patrol_path_id: 123 - NexusForever entity_spline (Spline2 id + mode + speed)
  #   - spline_id: 123 - numeric spline ID from client Spline2.tbl data
  #   - auto_spline: true - opt-in: guess the nearest spline within 15 units
  #   - wander: true - opt-in random wandering; a number is how far from its place it goes (metres)
  # With none of these the creature stands still, like NexusForever spawns
  # without an entity_spline.
  # A creature walks (patrol, wander) at its model's walkLand speed unless its spawn says otherwise.
  defp build_ai_options(spawn_def, world_id, position) do
    walk = model_walk_speed(Map.get(spawn_def, :creature_id))

    wander = Map.get(spawn_def, :wander, false)

    patrol_opts(spawn_def, world_id, position, walk) ++
      [wander_enabled: wander not in [false, nil]] ++
      if(is_number(wander), do: [wander_range: wander / 1], else: []) ++
      if(walk, do: [wander_speed: walk], else: [])
  end

  defp model_walk_speed(creature_id) when is_integer(creature_id) do
    with {:ok, %{model_info_id: id}} when is_integer(id) and id > 0 <- BezgelorData.Store.get(:creatures, creature_id) do
      BezgelorData.Store.get_model_walk_speed(id)
    else
      _ -> nil
    end
  end

  defp model_walk_speed(_creature_id), do: nil

  # A captured spline of speed -1 is timed by the client's own table (its nodes' frameTime). The
  # enriched waypoint list includes off-route spline control points and turns
  # frame-timed flight into walking. Use the captured config retained in the cache.
  # A far round (`mark_far_round/1`) is under way from its spawn on.
  defp patrol_opts(
         %{spline_config: %{spline_id: spline_id, mode: mode, speed: speed}} = spawn_def,
         _world_id,
         position,
         _walk
       )
       when is_number(speed) and speed < 0 do
    set_out = if spawn_def[:far_view], do: [patrol_started_at: System.monotonic_time(:millisecond)], else: []
    set_out ++ table_spline_opts(spline_id, position, mode, speed)
  end

  # A round flight (`mark_flight/1`) goes along its captured route for the same reason, and is under way at once.
  defp patrol_opts(
         %{creature_id: id, spline_config: %{spline_id: spline_id, mode: mode, speed: speed}},
         _world_id,
         position,
         _walk
       )
       when id in @round_flights do
    case table_spline_opts(spline_id, position, mode, speed) do
      [] -> []
      opts -> [{:patrol_started_at, System.monotonic_time(:millisecond)} | opts]
    end
  end

  # A captured patrol (a spawn the data load matched to a NexusForever entity_spline) follows the
  # client's Spline2 spline with its captured mode and speed, which the client animates itself. The
  # load also enriches such a spawn with the spline's nodes as cyclic waypoints at 3 m/s; walked as
  # straight legs, those include the off-route end control points, flatten the curves, and turn an
  # out-and-back (mode 8, the most common) into a loop whose closing leg cuts straight back across
  # the map: the Highland Hunter (61534) at Larallen Highlands' lake walked over it 10 m above the
  # lake bed, the Deradune Exile Patrolships (23417) lost their flight paths. The waypoints stay as
  # the fallback for a spline the client could not follow either.
  defp patrol_opts(
         %{spline_config: %{spline_id: spline_id, mode: mode, speed: speed}} = spawn_def,
         world_id,
         position,
         walk
       )
       when is_integer(spline_id) and spline_id > 0 do
    case table_spline_opts(spline_id, position, mode, speed) do
      [] -> patrol_opts(Map.delete(spawn_def, :spline_config), world_id, position, walk)
      opts -> opts
    end
  end

  defp patrol_opts(spawn_def, world_id, position, walk) do
    waypoints = Map.get(spawn_def, :patrol_waypoints)

    cond do
      is_list(waypoints) and length(waypoints) > 1 ->
        [
          patrol_waypoints: waypoints,
          patrol_speed: Map.get(spawn_def, :patrol_speed) || walk || 3.0,
          patrol_mode: Map.get(spawn_def, :patrol_mode, :cyclic)
        ]

      # NexusForever entity_spline: the client follows the Spline2 table spline
      # itself (SetPositionSpline with the spline id, mode and speed).
      spline_id = Map.get(spawn_def, :patrol_path_id) ->
        mode = Map.get(spawn_def, :patrol_mode) || 0
        speed = Map.get(spawn_def, :patrol_speed) || -1.0
        table_spline_opts(spline_id, position, mode, speed)

      spline_id = Map.get(spawn_def, :spline_id) ->
        case Store.get_spline_as_patrol(spline_id) do
          {:ok, patrol_data} ->
            [
              patrol_waypoints: patrol_data.waypoints,
              patrol_speed: Map.get(spawn_def, :spline_speed, patrol_data.speed),
              patrol_mode: Map.get(spawn_def, :spline_mode, patrol_data.mode)
            ]

          :error ->
            Logger.warning("Spline #{spline_id} not found for creature spawn")
            []
        end

      path_name = Map.get(spawn_def, :patrol_path) ->
        case Store.get_patrol_path(path_name) do
          {:ok, patrol_data} ->
            [
              patrol_waypoints: patrol_data.waypoints,
              patrol_speed: patrol_data.speed,
              patrol_mode: patrol_data.mode
            ]

          :error ->
            Logger.warning("Patrol path '#{path_name}' not found for creature spawn")
            []
        end

      Map.get(spawn_def, :auto_spline, false) ->
        find_auto_spline(world_id, position)

      true ->
        []
    end
  end

  @doc """
  Sends a creature along client spline `spline_id` once, at `speed` (m/s), from the spline's point nearest to where it
  stands (a script's `{:follow_spline, ...}`): at once, not at the next idle tick, which can be a second away. A spline
  the client's tables do not have changes nothing.
  """
  @spec launch_spline(map(), non_neg_integer(), number()) :: map()
  def launch_spline(%{entity: entity} = creature_state, spline_id, speed) do
    # (one already on its way, as one that changes its speed on the same spline, goes on from where it is now)
    at = position_now(creature_state, System.monotonic_time(:millisecond))

    with [_ | _] = opts <- table_spline_opts(spline_id, at, 0, speed),
         # (a one-shot spline starts at its first node by itself)
         opts = Keyword.put(opts, :patrol_spline_elapsed, Spline.elapsed_beside(opts[:patrol_spline], at)),
         {:start_spline_patrol, ai, position} <- AI.tick(AI.new(at, [wander_enabled: false] ++ opts), %{}) do
      {_elapsed, t} = AI.spline_progress(ai, System.monotonic_time(:millisecond))
      broadcast_entity_commands(entity.guid, CreatureMovement.spline_commands(ai.patrol_spline, t))
      %{creature_state | ai: ai, entity: %{entity | position: position}} |> Map.put(:move, nil)
    else
      _ -> creature_state
    end
  end

  # entity_spline Mode is the client's spline mode (0-10, all implemented by the
  # client; 8, the most common, is an out-and-back patrol pausing once at each
  # end). Speed -1 means the client times the spline from the nodes' frameTime.
  # The creature starts at the point of its first pass nearest its spawn
  # position (NexusForever captured spawns part-way along their patrols).
  defp table_spline_opts(spline_id, position, mode, speed) do
    with {:ok, spline} <- Store.get_spline(spline_id),
         nodes =
           Enum.map(spline.nodes, fn node ->
             %{
               position: {node.position0, node.position1, node.position2},
               delay: node.delay || 0.0,
               frame_time: node.frame_time || 0.0
             }
           end),
         {:ok, patrol_spline} <-
           Spline.new(spline_id, nodes, spline.spline_type || 1, mode, speed) do
      [
        patrol_spline: patrol_spline,
        patrol_spline_elapsed: Spline.elapsed_nearest(patrol_spline, position)
      ]
    else
      :error ->
        Logger.warning("Spline #{spline_id} not found for creature spawn")
        []

      {:error, reason} ->
        Logger.warning("Spline #{spline_id} unusable for creature spawn: #{inspect(reason)}")
        []
    end
  end

  # Opt-in: the nearest spline to the spawn position (15 units balances coverage
  # with accuracy). The spatial index is built once, on first use.
  defp find_auto_spline(world_id, position) do
    case Store.find_nearest_spline_indexed(spline_index(), world_id, position, max_distance: 15.0) do
      {:ok, spline_id, _distance} ->
        case Store.get_spline_as_patrol(spline_id) do
          {:ok, patrol_data} ->
            [
              patrol_waypoints: patrol_data.waypoints,
              patrol_speed: patrol_data.speed,
              patrol_mode: patrol_data.mode
            ]

          :error ->
            Logger.warning("Spline #{spline_id} found but get_spline_as_patrol failed")
            []
        end

      :none ->
        []
    end
  end

  defp spline_index do
    case :persistent_term.get({__MODULE__, :spline_index}, nil) do
      nil ->
        index = Store.build_spline_spatial_index()
        :persistent_term.put({__MODULE__, :spline_index}, index)
        index

      index ->
        index
    end
  end

  # Creature template: a hardcoded test template, else built from BezgelorData.
  # Returns {:ok, template, display_info, outfit_info, templates} or {:error, reason}; `templates`
  # holds the data-built templates made so far, by {creature_id, level} (`data_template/3`).
  defp get_creature_template(creature_id, spawn_def, templates) do
    case CreatureTemplate.get(creature_id) do
      nil ->
        case BezgelorData.get_creature(creature_id) do
          {:ok, creature_data} ->
            build_template_from_data(creature_id, creature_data, spawn_def, templates)

          :error ->
            {:error, :template_not_found}
        end

      template ->
        display_info =
          if spawn_def[:display_info] && spawn_def.display_info > 0,
            do: spawn_def.display_info,
            else: template.display_info

        {:ok, template, display_info, spawn_def[:outfit_info] || 0, templates}
    end
  end

  # The spawn's draws, then its template. The level (a Creature2 row's range, else the tier's
  # band), the display (one of the display group's) and the outfit are drawn per spawn, in
  # that order, as when each creature built its own template; the display and outfit go to the
  # entity only. The template is the one made for this creature id and level, if any.
  defp build_template_from_data(creature_id, creature_data, spawn_def, templates) do
    tier_id = Map.get(creature_data, :tier_id, 1)
    level = BezgelorWorld.CreatureProperties.level(creature_id) || tier_to_level(tier_id)

    # Creature2 names a display *group*; the entity packet carries one of its
    # Creature2DisplayInfo ids (by weight). Sending the group id drew script
    # spawns as the client's placeholder symbol (2026-10-12).
    group_display_info =
      BezgelorData.Store.display_info_for_group(
        Map.get(creature_data, :display_group_id, 0),
        :rand.uniform()
      )

    display_info =
      if spawn_def[:display_info] && spawn_def.display_info > 0,
        do: spawn_def.display_info,
        else: group_display_info

    # outfit_group_id names the creature's clothing group; the packet carries
    # one of its Creature2OutfitInfo ids
    outfit_info =
      if spawn_def[:outfit_info] && spawn_def.outfit_info > 0,
        do: spawn_def.outfit_info,
        else:
          BezgelorData.Store.outfit_info_for_group(
            Map.get(creature_data, :outfit_group_id, 0),
            :rand.uniform()
          )

    {template, templates} =
      case Map.fetch(templates, {creature_id, level}) do
        {:ok, template} ->
          {template, templates}

        :error ->
          template = data_template(creature_id, creature_data, level)
          {template, Map.put(templates, {creature_id, level}, template)}
      end

    {:ok, template, display_info, outfit_info, templates}
  end

  # A CreatureTemplate-compatible struct from BezgelorData. Its health and
  # damage are placeholders: the spawn's level and CreatureLevel-based
  # properties are what the client sees and spells use. Its level is what a
  # spawn without a captured Level stat gets: the Creature2 row's
  # minLevel..maxLevel (`CreatureProperties.level/1`), the tier's band only for
  # a row that names none. The band alone made a level 5 holdout's attackers
  # level 9 and 10 (bez-450).
  #
  # It depends only on the creature id and the level, so the creatures of one id and level share
  # it. Its display_info stays 0: the display drawn for a spawn is the entity's.
  defp data_template(creature_id, creature_data, level) do
    tier_id = Map.get(creature_data, :tier_id, 1)
    difficulty_id = Map.get(creature_data, :difficulty_id, 1)
    {damage_min, damage_max} = calculate_damage(level, difficulty_id)
    ai_type = archetype_to_ai_type(Map.get(creature_data, :archetype_id, 0))

    %CreatureTemplate{
      id: creature_id,
      name: get_creature_name(creature_data),
      level: level,
      max_health: calculate_max_health(tier_id, difficulty_id, level),
      faction: :hostile,
      display_info: 0,
      ai_type: ai_type,
      aggro_range: if(ai_type == :aggressive, do: 15.0, else: 0.0),
      leash_range: 40.0,
      respawn_time: 60_000,
      xp_reward: level * 10,
      loot_table_id: nil,
      damage_min: damage_min,
      damage_max: damage_max,
      attack_speed: 2000
    }
  end

  # Without the client's plural markup ("Lopp Groomsman{p:Lopp Groomsmen}"): the name goes out as text as the speaker of
  # a chat line. An empty name stays empty.
  defp get_creature_name(creature_data) do
    text_id = Map.get(creature_data, :name_text_id, 0)

    case BezgelorData.get_text(text_id) do
      {:ok, text} -> BezgelorData.Names.text(text_id) || text
      :error -> "Creature #{Map.get(creature_data, :id, 0)}"
    end
  end

  defp tier_to_level(tier_id) do
    case tier_id do
      1 -> Enum.random(1..10)
      2 -> Enum.random(10..20)
      3 -> Enum.random(20..35)
      4 -> Enum.random(35..50)
      _ -> Enum.random(1..50)
    end
  end

  defp calculate_max_health(tier_id, difficulty_id, level) do
    tier_mult =
      case tier_id do
        2 -> 1.5
        3 -> 2.0
        4 -> 3.0
        _ -> 1.0
      end

    difficulty_mult =
      case difficulty_id do
        2 -> 2.0
        3 -> 5.0
        4 -> 10.0
        _ -> 1.0
      end

    round((50 + level * 20) * tier_mult * difficulty_mult)
  end

  defp calculate_damage(level, difficulty_id) do
    mult =
      case difficulty_id do
        2 -> 1.5
        3 -> 2.0
        4 -> 3.0
        _ -> 1.0
      end

    {round((5 + level) * mult), round((10 + level * 2) * mult)}
  end

  defp archetype_to_ai_type(30), do: :passive
  defp archetype_to_ai_type(31), do: :defensive
  defp archetype_to_ai_type(_), do: :aggressive

  # The entity type of a dynamic spawn that names none. The client gives a unit whose Creature2
  # CreationTypeEnum is 8 its Collect activation (WildStar64.exe 0x140479560; also a Settler's
  # activationFlags 0x40), and that activation's handler (0x14039d640 -> 0x14039d0f0) casts the
  # unit's activate spell only when the unit is a Chest or a CollectableUnit (0x1403a6440, the
  # unit's EntityType 1 or 8) or has loot. Sent as a NonPlayer unit, it did nothing: the Settler
  # resource nodes (Salvaged Machine Parts 25492 and the other 24 "Common Settler Resource"
  # creatures, all CreationTypeEnum 8) were walked to and never used.
  defp dynamic_entity_type(creature_id) when is_integer(creature_id) do
    case BezgelorData.Store.get_creature_full(creature_id) do
      # A mailbox is one for the client and the mail handler by its entity type (a Settler's, put up when built).
      {:ok, %{CreationTypeEnum: type}} when type in [@collectable_unit, @mailbox] -> type
      _ -> 0
    end
  end

  defp dynamic_entity_type(_creature_id), do: 0

  # The Faction2 of the creature's own Creature2 row, for a spawn that names none
  # (a script's wave, an event's units): without it the entity had faction 0, which
  # `ServerEntityCreate.creature_factions/1` turns into 219, friendly to everyone:
  # the Soldier holdouts' attackers and the public events' units could not be hurt
  # (the first day-one run: 20 to 30 fights a run that did no damage for 60 s).
  defp creature2_faction(creature_id) do
    case BezgelorData.Store.get_creature_full(creature_id) do
      {:ok, %{factionId: faction}} when is_integer(faction) and faction > 0 -> faction
      _ -> nil
    end
  end

  defp faction_to_int(:hostile), do: 0
  defp faction_to_int(:neutral), do: 1
  defp faction_to_int(:friendly), do: 2
  defp faction_to_int(_), do: 0

  # -- helpers ----------------------------------------------------------------------

  # The two writers of the creature map: put/2 stores a creature, drop/2 removes one, and both keep the
  # spatial index in step. Nothing else writes `creatures` (test/creatures_index_test.exs checks it);
  # a bulk change made outside them is followed by reindex/1.
  defp put(cs, creature_state) do
    guid = creature_state.entity.guid
    old = Map.get(cs.creatures, guid)
    cs = refile_unit(cs, guid, creature_id(old), creature_id(creature_state))

    grid_index(
      index_entries(%{cs | creatures: Map.put(cs.creatures, guid, creature_state)}, guid, creature_state),
      old,
      creature_state
    )
    |> far_entry(guid, creature_state)
    |> wander_entry(old, creature_state)
  end

  # (when each creature that walks about may walk next, `wander/3`)
  defp wander_entry(cs, old, new) when is_map_key(old, :wander) when is_map_key(new, :wander) do
    case CreatureWander.file(cs.wanderers, old, new) do
      index when index === cs.wanderers -> cs
      index -> %{cs | wanderers: index}
    end
  end

  defp wander_entry(cs, _old, _new), do: cs

  # (the units seen from afar, `with_far_view/5`)
  defp far_entry(cs, guid, %{spawn_def: %{far_view: far}}) when far != false, do: %{cs | far_view: MapSet.put(cs.far_view, guid)}
  defp far_entry(cs, _guid, _creature_state), do: cs

  defp drop(cs, guid) do
    cs = wander_entry(cs, Map.get(cs.creatures, guid), nil)
    cs = refile_unit(cs, guid, creature_id(Map.get(cs.creatures, guid)), nil)

    cs = %{
      cs
      | creatures: Map.delete(cs.creatures, guid),
        aura_holders: MapSet.delete(cs.aura_holders, guid),
        far_view: MapSet.delete(cs.far_view, guid)
    }

    grid_delete(drop_entries(cs, guid), guid)
  end

  # `by_creature`: unit `guid` was of creature `old` and is of `new` now (nil: not in the map, or no creature id).
  defp refile_unit(cs, _guid, same, same), do: cs

  defp refile_unit(cs, guid, old, new) do
    case Map.get(cs, :by_creature) do
      index when is_map(index) ->
        %{cs | by_creature: index |> unfile_unit(guid, old) |> file_unit(guid, new)}

      _ ->
        cs
    end
  end

  defp file_unit(index, _guid, nil), do: index

  defp file_unit(index, guid, creature_id),
    do: Map.update(index, creature_id, %{guid => true}, &Map.put(&1, guid, true))

  defp unfile_unit(index, guid, creature_id) do
    case index do
      %{^creature_id => units} when is_map_key(units, guid) and map_size(units) == 1 ->
        Map.delete(index, creature_id)

      %{^creature_id => units} ->
        Map.put(index, creature_id, Map.delete(units, guid))

      _ ->
        index
    end
  end

  defp drop_entries(cs, guid) do
    case {Map.get(cs, :active), Map.get(cs, :autonomous)} do
      {active, autonomous} when is_map(active) and is_map(autonomous) ->
        file_awake(
          %{cs | active: Map.delete(active, guid), autonomous: Map.delete(autonomous, guid)},
          guid,
          nil
        )

      _ ->
        cs
    end
  end

  # The fighters (`active?/1`) and the autonomous creatures (`autonomous?/1`), kept in step by put/2 and drop/2 so
  # a tick finds them without walking every creature. A struct without the indexes (`nil`) keeps none until
  # `ensure_indexes/1` rebuilds them on the next tick.
  defp index_entries(cs, guid, creature_state) do
    case {Map.get(cs, :active), Map.get(cs, :autonomous)} do
      {active, autonomous} when is_map(active) and is_map(autonomous) ->
        active = set_entry(active, guid, active?(Map.get(creature_state, :ai)))
        autonomous? = autonomous?(creature_state)
        autonomous = set_entry(autonomous, guid, autonomous?)

        file_awake(
          %{cs | active: active, autonomous: autonomous},
          guid,
          if(autonomous?, do: awake_entry(creature_state))
        )

      _ ->
        cs
    end
  end

  # An autonomous creature filed by the cell of its stored position, the one `CreatureActivity.awake?/3` asks about.
  # A put that leaves the cell and `acts_between?/1` as they were (nearly all do) changes nothing.
  defp awake_entry(%{entity: %{position: {x, _y, z}}} = c) when is_number(x) and is_number(z),
    do: {{floor(x / @awake_cell), floor(z / @awake_cell)}, acts_between?(c)}

  defp awake_entry(_c), do: nil

  # Between two idle ticks only one under way (its next leg) and a hazard (its cast) do anything (`tick_one/5`).
  defp acts_between?(%{ai: %{state: state}} = c),
    do: state in [:patrol, :wandering] or Hazards.hazard?(c)

  defp acts_between?(_c), do: true

  defp file_awake(%{awake_cells: cells, awake_cell: filed} = cs, guid, entry)
       when is_map(cells) and is_map(filed) do
    case filed do
      %{^guid => ^entry} ->
        cs

      %{^guid => {cell, _}} ->
        put_awake(
          %{
            cs
            | awake_cells: unfile_awake(cells, cell, guid),
              awake_cell: Map.delete(filed, guid)
          },
          guid,
          entry
        )

      _ ->
        put_awake(cs, guid, entry)
    end
  end

  defp file_awake(cs, _guid, _entry), do: cs

  defp put_awake(cs, _guid, nil), do: cs

  defp put_awake(cs, guid, {cell, between?} = entry) do
    cells = Map.update(cs.awake_cells, cell, %{guid => between?}, &Map.put(&1, guid, between?))
    %{cs | awake_cells: cells, awake_cell: Map.put(cs.awake_cell, guid, entry)}
  end

  defp unfile_awake(cells, cell, guid) do
    case Map.get(cells, cell) do
      nil -> cells
      members when map_size(members) == 1 -> Map.delete(cells, cell)
      members -> Map.put(cells, cell, Map.delete(members, guid))
    end
  end

  defp set_entry(index, guid, value) do
    if value, do: Map.put(index, guid, true), else: Map.delete(index, guid)
  end

  @doc false
  # Could this creature do something in a tick with no player near it and nothing fighting it: the AI says it
  # moves or may start to (patrol, wander, one under way), a script owns it, it spars, it is a hazard or it
  # has ambient emotes? Everything else standing idle does nothing until a player comes within reach of it
  # (`CreatureCombat.aggro_scan_target/3`), whatever the time.
  def autonomous?(%{ai: %AI{} = ai, entity: %{creature_id: creature_id}} = c) do
    ai.state in [:patrol, :wandering] or ai.patrol_enabled or ai.wander_enabled or
      Map.has_key?(c, :script_flags) or Map.has_key?(c, :spar_partner) or Hazards.hazard?(c) or
      ambient_entry(creature_id, c) != nil or CreatureRest.rests?(c)
  end

  def autonomous?(_c), do: true

  @doc """
  Rebuild the spatial index from the creature map: after a change made outside `put/2`, or for a fixture
  that builds the map directly. A struct without an index (`grid: nil`) is returned as it is.
  """
  @spec reindex(t()) :: t()
  def reindex(%__MODULE__{grid: nil} = cs), do: cs

  def reindex(%__MODULE__{} = cs) do
    base =
      Map.merge(cs, %{
        grid: %{},
        grid_cells: %{},
        grid_mobile: %{},
        active: %{},
        autonomous: %{},
        awake_cells: %{},
        awake_cell: %{},
        by_creature: units_by_creature(%{creatures: cs.creatures}),
        far_view: MapSet.new(),
        wanderers: %{}
      })

    Enum.reduce(cs.creatures, base, fn {guid, creature_state}, acc ->
      acc
      |> index_entries(guid, creature_state)
      |> grid_index(nil, creature_state)
      |> far_entry(guid, creature_state)
      |> wander_entry(nil, creature_state)
    end)
  end

  @doc "Whether the index is exactly what `reindex/1` would build from the creature map (for tests)."
  @spec index_consistent?(t()) :: boolean()
  def index_consistent?(%__MODULE__{grid: nil}), do: true

  def index_consistent?(%__MODULE__{} = cs) do
    rebuilt = reindex(cs)

    rebuilt.grid == cs.grid and rebuilt.grid_cells == cs.grid_cells and
      rebuilt.grid_mobile == cs.grid_mobile and rebuilt.active == cs.active and
      rebuilt.autonomous == cs.autonomous and rebuilt.awake_cells == cs.awake_cells and
      rebuilt.awake_cell == cs.awake_cell and rebuilt.by_creature == cs.by_creature and
      rebuilt.wanderers == cs.wanderers
  end

  # -- spatial index (in_range/5) ---------------------------------------------------
  #
  # A creature is filed in every cell its position can be in until its stored
  # state changes (and every change goes through put/2): where it stands, or the
  # bounding box of the leg or path it is walking (CreatureCombat.current_position/2
  # only ever returns a point of it). A query visits the cells within `range`
  # (x/z) and applies the same exact test as a full scan, so it returns the same
  # creatures.

  defp grid_index(%{grid: nil} = cs, _old, _creature_state), do: cs

  defp grid_index(cs, old, creature_state) do
    guid = creature_state.entity.guid

    # Most puts (a tick, damage, an aura) leave alone where the creature can be:
    # then its cells are as they were. (=== on unchanged terms is a pointer check.)
    if old != nil and Map.has_key?(cs.grid_cells, guid) and grid_same_place?(old, creature_state) do
      cs
    else
      cells = grid_cells_of(creature_state)

      case Map.get(cs.grid_cells, guid) do
        ^cells -> cs
        previous -> cs |> grid_unfile(guid, previous) |> grid_file(guid, cells)
      end
    end
  end

  # Everything grid_cells_of/1 reads is unchanged.
  defp grid_same_place?(old, new) do
    old.entity.position === new.entity.position and
      Map.get(old, :move) === Map.get(new, :move) and
      grid_same_ai?(Map.get(old, :ai), Map.get(new, :ai))
  end

  defp grid_same_ai?(%AI{} = a, %AI{} = b),
    do:
      a.state === b.state and a.movement_start_time === b.movement_start_time and
        a.movement_path === b.movement_path and a.patrol_spline === b.patrol_spline

  defp grid_same_ai?(a, b), do: a === b

  defp grid_delete(%{grid: nil} = cs, _guid), do: cs
  defp grid_delete(cs, guid), do: grid_unfile(cs, guid, Map.get(cs.grid_cells, guid))

  defp grid_unfile(cs, _guid, nil), do: cs

  defp grid_unfile(cs, guid, :mobile),
    do: %{
      cs
      | grid_mobile: Map.delete(cs.grid_mobile, guid),
        grid_cells: Map.delete(cs.grid_cells, guid)
    }

  defp grid_unfile(cs, guid, cells) do
    grid =
      Enum.reduce(cells, cs.grid, fn cell, grid ->
        case Map.get(grid, cell) do
          nil -> grid
          members when map_size(members) == 1 -> Map.delete(grid, cell)
          members -> Map.put(grid, cell, Map.delete(members, guid))
        end
      end)

    %{cs | grid: grid, grid_cells: Map.delete(cs.grid_cells, guid)}
  end

  defp grid_file(cs, guid, :mobile),
    do: %{
      cs
      | grid_mobile: Map.put(cs.grid_mobile, guid, true),
        grid_cells: Map.put(cs.grid_cells, guid, :mobile)
    }

  defp grid_file(cs, guid, cells) do
    grid =
      Enum.reduce(cells, cs.grid, fn cell, grid ->
        Map.update(grid, cell, %{guid => true}, &Map.put(&1, guid, true))
      end)

    %{cs | grid: grid, grid_cells: Map.put(cs.grid_cells, guid, cells)}
  end

  # The cells a creature can be in (sorted, so an unchanged creature compares
  # equal), or :mobile. Mirrors CreatureCombat.current_position/2 and
  # AI.current_position/2.
  defp grid_cells_of(creature_state) do
    case Map.get(creature_state, :move) do
      # (a path can leave the box of its two ends: `CreatureCombat.script_path/4`)
      %{from: from, to: to, points: [_ | _] = points} ->
        grid_box_cells([from, to | points])

      %{from: from, to: to} ->
        grid_box_cells([from, to])

      _ ->
        case Map.get(creature_state, :ai) do
          %AI{} = ai -> grid_ai_cells(ai, creature_state.entity.position)
          _ -> :mobile
        end
    end
  end

  defp grid_ai_cells(ai, position) do
    cond do
      ai.state == :patrol and match?(%Spline{}, ai.patrol_spline) and
          is_integer(ai.movement_start_time) ->
        :mobile

      ai.state in [:wandering, :patrol] and is_integer(ai.movement_start_time) and
          ai.movement_path != [] ->
        grid_box_cells(ai.movement_path)

      true ->
        grid_box_cells([position])
    end
  end

  # Anything but a list of {x, y, z} numbers is :mobile (checked by every query).
  defp grid_box_cells(points) do
    box =
      Enum.reduce_while(points, nil, fn
        {px, _, pz}, acc when is_number(px) and is_number(pz) ->
          case acc do
            nil -> {:cont, {px, px, pz, pz}}
            {x0, x1, z0, z1} -> {:cont, {min(x0, px), max(x1, px), min(z0, pz), max(z1, pz)}}
          end

        _, _ ->
          {:halt, :mobile}
      end)

    case box do
      {x0, x1, z0, z1} ->
        {cx0, cx1} = {grid_cell(x0), grid_cell(x1)}
        {cz0, cz1} = {grid_cell(z0), grid_cell(z1)}

        if (cx1 - cx0 + 1) * (cz1 - cz0 + 1) > @grid_max_box_cells,
          do: :mobile,
          else: for(cx <- cx0..cx1//1, cz <- cz0..cz1//1, do: {cx, cz})

      _ ->
        :mobile
    end
  end

  defp grid_cell(v), do: floor(v / @grid_cell)

  # The guids worth testing for a query, or :all (no index, or a range so wide
  # that a full scan is cheaper).
  defp grid_candidates(%{grid: nil}, _position, _range), do: :all

  defp grid_candidates(cs, {x, _y, z}, range)
       when is_number(x) and is_number(z) and is_number(range) do
    {cx0, cx1} = {grid_cell(x - range), grid_cell(x + range)}
    {cz0, cz1} = {grid_cell(z - range), grid_cell(z + range)}

    if (cx1 - cx0 + 1) * (cz1 - cz0 + 1) > @grid_max_cells do
      :all
    else
      found =
        for cx <- cx0..cx1//1, cz <- cz0..cz1//1, reduce: cs.grid_mobile do
          acc ->
            case Map.get(cs.grid, {cx, cz}) do
              nil -> acc
              members -> Map.merge(acc, members)
            end
        end

      Map.keys(found)
    end
  end

  defp grid_candidates(_cs, _position, _range), do: :all

  # A moving creature's entity.position is where its current leg ends (the client
  # animates the leg from one command); spells and other readers want where it
  # is now.
  defp at_current_position(creature_state, now),
    do:
      put_in(creature_state.entity.position, CreatureCombat.current_position(creature_state, now))

  defp health_update(guid, health) do
    {:server_entity_health_update,
     encode_packet(%BezgelorProtocol.Packets.World.ServerEntityHealthUpdate{
       unit_id: guid,
       health: health
     })}
  end

  defp combat_state(guid, in_combat) do
    {:server_unit_entered_combat,
     encode_packet(%BezgelorProtocol.Packets.World.ServerUnitEnteredCombat{
       unit_id: guid,
       in_combat: in_combat
     })}
  end

  defp death_state(guid, dead, rez_health) do
    {:server_entity_death_state,
     encode_packet(%BezgelorProtocol.Packets.World.ServerEntityDeathState{
       unit_id: guid,
       dead: dead,
       rez_health: rez_health
     })}
  end

  # A mining or relic node that sits dug in (BezgelorData.BurrowedNodes). Its model has no dug-in death: the
  # client stood the crab up and let it fall over. Such a node broken by a hit is gathered and destroyed
  # (Zone.Harvest.destroyed/4), so the client is not told it died; it is only removed.
  # (One that dug itself out and ran, `scurry_roll/3`, dies as a crab: Default_Death.)
  defp quiet_death?(%{scurried: true}), do: false

  # Nor is it told of a Destructible: it hides a dead one at once, and on recordings of the live game a destroyed wreck
  # fades out, as the client has every unit do that is removed.
  defp quiet_death?(%{spawn_def: %{entity_type: @destructible}}), do: true

  defp quiet_death?(%{spawn_def: %{entity_type: @harvest_unit}, entity: %{creature_id: creature_id}}),
    do: BezgelorData.BurrowedNodes.burrowed?(creature_id)

  defp quiet_death?(_creature_state), do: false

  # A dug-in node's stone stage for its health (BezgelorData.BurrowedNodes.stage_display/3): a new one is
  # shown to its viewers (ServerEntityVisualUpdate, then its dug-in pose again, which a new model drops)
  # and kept as `:node_display`, for whoever sees it later (CreatureView.packets_for/1). Its spawn keeps
  # its own display, so it comes back whole.
  defp node_stage(%{spawn_def: %{entity_type: @harvest_unit}, entity: entity} = creature_state, health)
       when health > 0 do
    case BezgelorData.BurrowedNodes.stage_display(entity.creature_id, health, entity.max_health) do
      display when is_integer(display) ->
        # (Unchanged from the stone it shows: its own stage, or the smaller one it started with.)
        shown =
          Map.get(creature_state, :node_display) ||
            BezgelorData.BurrowedNodes.stage_display(entity.creature_id, entity.max_health, entity.max_health)

        if display == shown,
          do: creature_state,
          else: show_node_display(creature_state, display)

      _ ->
        creature_state
    end
  end

  defp node_stage(creature_state, _health), do: creature_state

  @doc """
  A unit that lay hidden under the ground (an ore wurm, `BezgelorWorld.Zone.OreWurms`) bursts up: its
  viewers see its own `display`, its nameplate back (its shown unit flags,
  `BezgelorData.UnitFlags.shown/2`) and Default_Cast_Burrow_Up (StandState 7 with Emotes 151, sequence 821, as
  a resting Shoveljaw comes up); the caller stands it (`show_stand_state/4`) once that is played. Without the
  emote the new model came up in its standing pose (a community tester, 2026-12-15).
  """
  @burst_up_pose {7, 151}

  @spec show_burst_up(t(), non_neg_integer(), non_neg_integer()) :: t()
  def show_burst_up(%__MODULE__{} = cs, guid, display) do
    case Map.get(cs.creatures, guid) do
      nil ->
        cs

      %{entity: entity} ->
        cs = show_node_stage(cs, guid, display)

        case BezgelorData.UnitFlags.shown(entity.creature_id) do
          {flags, ui_flags} ->
            broadcast_to_viewers(
              guid,
              {:server_unit_flags,
               encode_packet(%BezgelorProtocol.Packets.World.ServerUnitFlags{
                 unit_id: guid,
                 flags: flags,
                 ui_flags: ui_flags
               })}
            )

          nil ->
            :ok
        end

        {stand_state, emote} = @burst_up_pose
        show_stand_state(cs, guid, stand_state, emote)
    end
  end

  @doc """
  Give a unit other visuals (`{item_slot, display_id, colour_set_id, dye_data}`, the whole set) and show them to
  everyone who sees it (ServerEntityVisualUpdate, which names the model's `race` and `sex` too); its spawn keeps
  them, for whoever sees it later. Does nothing for an unknown unit.
  """
  @spec show_visuals(t(), non_neg_integer(), {non_neg_integer(), 0..1}, [tuple()]) :: t()
  def show_visuals(%__MODULE__{} = cs, guid, {race, sex}, visuals) do
    case Map.get(cs.creatures, guid) do
      nil ->
        cs

      %{entity: entity, spawn_def: spawn_def} = creature_state ->
        broadcast_to_viewers(
          guid,
          {:server_entity_visual_update,
           encode_packet(%BezgelorProtocol.Packets.World.ServerEntityVisualUpdate{
             unit_id: guid,
             race: race,
             sex: sex,
             creature_id: entity.creature_id,
             display_info: spawn_def[:display_info] || 0,
             item_visuals: visuals
           })}
        )

        put(cs, %{creature_state | spawn_def: Map.put(spawn_def, :visible_items, visuals)})
    end
  end

  @doc "Tell everyone who sees unit `guid` its StandState and emote (ServerEntityStandState)."
  @spec show_stand_state(t(), non_neg_integer(), non_neg_integer(), non_neg_integer()) :: t()
  def show_stand_state(%__MODULE__{} = cs, guid, stand_state, emote) do
    broadcast_to_viewers(
      guid,
      {:server_entity_stand_state,
       encode_packet(%BezgelorProtocol.Packets.World.ServerEntityStandState{
         unit_id: guid,
         stand_state: stand_state,
         emote_id: emote
       })}
    )

    cs
  end

  @doc """
  Show a dug-in node's stone at `display` (a stage of BezgelorData.BurrowedNodes) to everyone who sees it,
  and keep it as the node's `:node_display`. Does nothing for an unknown unit.
  """
  @spec show_node_stage(t(), non_neg_integer(), non_neg_integer()) :: t()
  def show_node_stage(%__MODULE__{} = cs, guid, display) do
    case Map.get(cs.creatures, guid) do
      %{node_display: ^display} -> cs
      nil -> cs
      creature_state -> put(cs, show_node_display(creature_state, display))
    end
  end

  defp show_node_display(%{entity: entity} = creature_state, display) do
    guid = entity.guid

    broadcast_to_viewers(
      guid,
      {:server_entity_visual_update,
       encode_packet(%BezgelorProtocol.Packets.World.ServerEntityVisualUpdate{
         unit_id: guid,
         creature_id: entity.creature_id,
         display_info: display
       })}
    )

    case BezgelorData.BurrowedNodes.pose(entity.creature_id) do
      {stand_state, emote} ->
        broadcast_to_viewers(
          guid,
          {:server_entity_stand_state,
           encode_packet(%BezgelorProtocol.Packets.World.ServerEntityStandState{
             unit_id: guid,
             stand_state: stand_state,
             emote_id: emote
           })}
        )

      nil ->
        :ok
    end

    Map.put(creature_state, :node_display, display)
  end

  # -- a node that runs away ---------------------------------------------------------------------------------

  # Rarely a dug-in node is a crab that digs itself out when it is first hit or pressed, and runs (retail: a
  # tester's recording, youtu.be/3bTTZ3HxRVE at 6:06-6:16; the crab stood up and was mined on where it stopped).
  # The chance is 2 % (designed, not a setting); the roll is made once per spawn.
  @scurry_chance 2
  # Emotes 165: Default_Cast_Burrow_Up (821, 1.17 s in the model), then the crab stands.
  @burrow_up_emote 165
  @burrow_up_ms 1_200
  # How far it runs (metres, designed): the first of these its way allows.
  @scurry_distances [15.0, 10.0, 6.0]
  # The directions tried (a full turn in this many steps), the nearest to straight away from the player first.
  @scurry_directions 16
  # Its way over the terrain (BezgelorData.Terrain), sampled this often (metres): a rise or drop of more than
  # @scurry_step between two samples is a wall or a cliff, and the ground may stray no more than
  # @scurry_bump from the straight line it runs (a hump it would run through). It stands on the terrain
  # when within @scurry_on_ground of it; otherwise (a cave, a structure) the terrain does not describe
  # its ground.
  @scurry_sample 1.5
  @scurry_step 1.2
  @scurry_bump 1.0
  @scurry_on_ground 2.0

  @doc "The chance (percent) that a dug-in node runs away when first hit or pressed: 2, designed."
  @spec scurry_chance() :: number()
  def scurry_chance, do: @scurry_chance

  @doc """
  The draw (0.0 to 100.0) a dug-in node's scurry roll is made with. A test fixes it with
  `put_scurry_roll/1`: 0.0 makes every dug-in node run, 100.0 none (test/test_helper.exs, so that no
  other test meets a running node by chance). Not a server setting.
  """
  @spec scurry_draw() :: float()
  def scurry_draw do
    case :persistent_term.get({__MODULE__, :scurry_roll}, nil) do
      nil -> :rand.uniform() * 100
      fixed -> fixed
    end
  end

  @doc false
  # Test seam (`scurry_draw/0`): a fixed draw, or nil for a random one again.
  def put_scurry_roll(nil), do: :persistent_term.erase({__MODULE__, :scurry_roll})
  def put_scurry_roll(roll) when is_number(roll), do: :persistent_term.put({__MODULE__, :scurry_roll}, roll * 1.0)

  @doc """
  A dug-in node `guid` is first hit or pressed: roll once whether it digs itself out and runs
  (`scurry_chance/0`). Returns `{true, cs}` when it does (its viewers see it stand up, and the zone gets
  `{:node_scurry_run, guid}` to start it running), else `{false, cs}`.
  """
  @spec maybe_scurry(t(), non_neg_integer(), integer()) :: {boolean(), t()}
  def maybe_scurry(%__MODULE__{} = cs, guid, now) do
    case Map.get(cs.creatures, guid) do
      nil ->
        {false, cs}

      creature_state ->
        creature_state = scurry_roll(creature_state, creature_state.entity.health || 1, now)
        {Map.get(creature_state, :scurried) == true, put(cs, creature_state)}
    end
  end

  defp scurry_roll(%{scurry_rolled: true} = creature_state, _health, _now), do: creature_state

  defp scurry_roll(%{spawn_def: %{entity_type: @harvest_unit}, entity: entity} = creature_state, health, _now)
       when health > 0 do
    creature_state = Map.put(creature_state, :scurry_rolled, true)

    if BezgelorData.BurrowedNodes.burrowed?(entity.creature_id) and scurry_draw() < @scurry_chance do
      broadcast_to_viewers(
        entity.guid,
        {:server_entity_stand_state,
         encode_packet(%BezgelorProtocol.Packets.World.ServerEntityStandState{
           unit_id: entity.guid,
           stand_state: 0,
           emote_id: @burrow_up_emote
         })}
      )

      Process.send_after(self(), {:node_scurry_run, entity.guid}, @burrow_up_ms)
      Map.put(creature_state, :scurried, true)
    else
      creature_state
    end
  end

  defp scurry_roll(creature_state, _health, _now), do: creature_state

  @doc """
  A node that dug itself out (`maybe_scurry/3`) runs away from `away` (the nearest player's position, or
  nil) at its run speed, and stays standing where it stops. Its way is checked over the terrain
  (`scurry_target/4`): where no way is clear, or the terrain is unknown there, it stays where it stood up.
  Nothing for a unit that is gone or dead.
  """
  @spec scurry_run(t(), non_neg_integer(), integer(), {number(), number(), number()} | nil) :: t()
  def scurry_run(%__MODULE__{} = cs, guid, now, away \\ nil) do
    case Map.get(cs.creatures, guid) do
      %{scurried: true, ai: %{state: state}} = creature_state when state != :dead ->
        from = CreatureCombat.current_position(creature_state, now)

        case scurry_target(cs.world_id, from, away, :rand.uniform() - 0.5) do
          {:ok, to} -> put(cs, CreatureCombat.script_move(creature_state, to, nil, now))
          :stay -> cs
        end

      _ ->
        cs
    end
  end

  @doc """
  Where a crab at `from` in world `world_id` runs, away from `away` (or in a direction set by `jitter`,
  -0.5..0.5 of a turn, without one): `{:ok, to}` on the terrain, or `:stay`.

  The way is tried on the terrain only (`BezgelorData.Terrain`, the client's heightmaps), not against
  buildings, props or rocks placed on it. A way is clear when every #{@scurry_sample} m of it rises or drops no more
  than #{@scurry_step} m (a wall of rock, a cliff) and the ground keeps within #{@scurry_bump} m of the
  straight line run. The directions are tried the nearest to straight away first (a turn in
  #{@scurry_directions} steps), each #{inspect(@scurry_distances)} m far. `:stay` with no terrain file,
  where the crab does not stand on the terrain (a cave, a structure), or where no way is clear.
  """
  @spec scurry_target(non_neg_integer() | nil, {number(), number(), number()}, {number(), number(), number()} | nil, float()) ::
          {:ok, {float(), float(), float()}} | :stay
  def scurry_target(world_id, {x, y, z} = from, away, jitter) do
    with map when is_binary(map) <- is_integer(world_id) && BezgelorData.Terrain.map_name(world_id),
         [ground] when is_number(ground) <- BezgelorData.Terrain.heights(map, [{x, z}]),
         true <- abs(y - ground) <= @scurry_on_ground do
      step = 2 * :math.pi() / @scurry_directions
      straight = scurry_away_angle(from, away, jitter)

      # 0, +1, -1, +2, -2, ... steps off straight away.
      offsets = [0 | Enum.flat_map(1..div(@scurry_directions, 2), &[&1, -&1])] |> Enum.uniq_by(&rem(&1 + @scurry_directions, @scurry_directions))

      Enum.find_value(offsets, :stay, fn o ->
        angle = straight + o * step
        Enum.find_value(@scurry_distances, &scurry_way(map, {x, ground, z}, angle, &1))
      end)
    else
      _ -> :stay
    end
  end

  defp scurry_away_angle({x, _, z}, {ax, _, az}, _jitter) when ax != x or az != z,
    do: :math.atan2(x - ax, z - az)

  defp scurry_away_angle(_from, _away, jitter), do: jitter * 2 * :math.pi()

  # `{:ok, to}` when the way `distance` m along `angle` (x grows with its sine, z with its cosine) is clear.
  defp scurry_way(map, {x, ground, z}, angle, distance) do
    n = max(round(distance / @scurry_sample), 1)
    {dx, dz} = {:math.sin(angle), :math.cos(angle)}
    points = for i <- 1..n, do: {x + dx * distance * i / n, z + dz * distance * i / n}
    heights = BezgelorData.Terrain.heights(map, points)

    with true <- Enum.all?(heights, &is_number/1),
         last = List.last(heights),
         true <- scurry_steps_ok?([ground | heights]),
         true <-
           heights
           |> Enum.with_index(1)
           |> Enum.all?(fn {h, i} -> abs(h - (ground + (last - ground) * i / n)) <= @scurry_bump end) do
      {tx, tz} = List.last(points)
      {:ok, {tx, last, tz}}
    else
      _ -> nil
    end
  end

  defp scurry_steps_ok?(heights),
    do: heights |> Enum.chunk_every(2, 1, :discard) |> Enum.all?(fn [a, b] -> abs(b - a) <= @scurry_step end)

  defp encode_packet(%module{} = packet) do
    {:ok, writer} = module.write(packet, BezgelorProtocol.PacketWriter.new())
    BezgelorProtocol.PacketWriter.to_binary(writer)
  end

  # Only players who were sent a creature know its unit id; anyone else would
  # report "Unhandled network message" (see BezgelorWorld.CreatureViewers).
  defp broadcast_to_viewers(creature_guid, {opcode, data}) do
    creature_guid
    |> CreatureViewers.viewers()
    |> Enum.each(&BezgelorProtocol.Connection.send_packet(&1, opcode, data))
  end

  defp broadcast_entity_commands(creature_guid, commands) do
    case CreatureViewers.viewers(creature_guid) do
      [] ->
        :ok

      viewers ->
        packet_data = CreatureMovement.encode(creature_guid, commands)

        Enum.each(
          viewers,
          &BezgelorProtocol.Connection.send_packet(&1, :server_entity_command, packet_data)
        )
    end
  end

  # One invisible NonPlayer unit per harvest node, at the node's position: it
  # carries Activate spell 1817, which is what the client builds the "F" prompt
  # from. Its spawn_def names the node's creature id (`harvest_companion`) so
  # `Zone.Harvest` finds the node it stands on.
  defp spawn_harvest_companions(cs, spawns) do
    Enum.reduce(spawns, cs, &spawn_harvest_companion(&2, &1))
  end

  @doc """
  The invisible companion of a harvest node (`spawn_def` of a node of this zone, or one that
  comes back after it was gathered): nothing for any other spawn. `extra` is merged into the
  companion's spawn definition (a residence's plug nodes mark theirs with their plot, so the
  companions go with the plot's nodes).
  """
  @spec spawn_harvest_companion(%__MODULE__{}, map(), map()) :: %__MODULE__{}
  def spawn_harvest_companion(cs, spawn_def, extra \\ %{})

  def spawn_harvest_companion(
        %__MODULE__{} = cs,
        %{entity_type: @harvest_unit, creature_id: creature_id} = s,
        extra
      )
      when is_integer(creature_id) do
    # Only a gathering node (Mining, Survivalist, Relic Hunter, Farmer) is gathered by a press; the other units
    # of this type (the Fallen Trees of "A Fiery Escape") are quest objects with their own prompt.
    if BezgelorWorld.Zone.Harvest.gathering_node(creature_id) do
      def_ = %{
        entity_type: 0,
        creature_id: @harvest_companion,
        position: s.position,
        rotation: {0.0, 0.0, 0.0},
        area_id: Map.get(s, :area_id, 0),
        display_info: @invisible_display,
        outfit_info: 0,
        faction1: 0,
        faction2: 0,
        respawn_time_ms: 0,
        designed: true,
        harvest_companion: creature_id
      }

      case spawn_dynamic(cs, Map.merge(def_, extra)) do
        {{:ok, _guid}, cs} -> cs
        {_err, cs} -> cs
      end
    else
      cs
    end
  end

  def spawn_harvest_companion(%__MODULE__{} = cs, _spawn_def, _extra), do: cs
end
