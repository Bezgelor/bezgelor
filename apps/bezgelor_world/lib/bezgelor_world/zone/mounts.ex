defmodule BezgelorWorld.Zone.Mounts do
  @moduledoc """
  A player's mount in a zone instance, ported from NexusForever's
  `SpellHandler.HandleEffectSummonMount`, `MountEntity`, `VehicleEntity`
  (PassengerAdd / PassengerRemove, shared with taxis in
  `BezgelorWorld.Zone.Vehicles`) and `Player.Dismount`.

  The zone keeps the mount in the pilot's player info (`info.mount`); these
  functions build it and the packets, which the instance sends. Outbound items
  are `{:player, packet}` (the pilot), `{:all, packet}` (everyone in the zone,
  the pilot included) and `{:others, packet}` (everyone but the pilot); players
  see each other zone-wide, so NexusForever's "visible" is the zone here.

  Summoning (SummonMount effect: dataBits00 Creature2, dataBits01 UnitVehicle,
  used only when the creature names none (`vehicle_id/2`), dataBits04 the
  pilot's ItemDisplay, used by hoverboards):

    1. the mount appears at the pilot (ServerEntityCreate, entity type 7, no
       faction yet, UseDefaultBirthSequence);
    2. the pilot boards it (NexusForever delays this a world tick so the mount
       exists at the client; our packets arrive in order):
       ServerPathScientistUnitScanParameters, ServerInteractionChange and
       Server089B to the pilot, ServerVehiclePassengerAdd to everyone,
       ServerMovementControl for the mount to the pilot (it now moves the
       mount), ServerEntityFaction (the pilot's) for the mount to everyone,
       and the pilot's entity commands to everyone: SetPlatform(mount) with
       its position and rotation reset (now relative to the mount).

  Dismounting follows a taxi's landing (`Zone.TaxiVehicle.land/1`): the
  pilot's commands off the mount to everyone, its own client included (no
  platform, the default state and movement, standing where the mount was),
  ServerVehiclePassengerRemove, ServerMovementControl back to the pilot, then
  the mount's ServerEntityDestroy: off the platform before the platform goes
  (`Zone.Vehicles`). Sent to the others only, the pilot's own client was still
  on the mount when it went, and the pilot faded out with it until it moved.

  While mounted the client moves the mount (ClientEntityCommand, relayed as the
  mount's movement); the pilot's position follows it.

  The flair the player chose for the mount (`BezgelorWorld.Appearance.Pets`) is
  shown as item visuals in ItemSlots 66 to 69 (NexusForever
  MountEntity.OnPassengerAdd): the mount's own on a ground mount
  (`mount_visuals/1`), the pilot's on a hoverboard, whose board is the pilot's
  visual too (`pilot_visuals/1`).
  """

  alias BezgelorData.Store
  alias BezgelorDb.PetCustomisations
  alias BezgelorProtocol.TaxiFlight

  alias BezgelorProtocol.Packets.World.{
    ServerCombatLog,
    ServerEntityCommand,
    ServerEntityCreate,
    ServerEntityFaction,
    ServerEntityVisualUpdate,
    ServerMovementControl,
    ServerMovementControlRemove
  }

  alias BezgelorWorld.Zone.Vehicles

  require Logger

  # VehicleSeatType.Pilot, seat 0.
  @pilot 0

  # ItemSlot.Mount: the pilot's hoverboard visual.
  @item_slot_mount 65
  # The ItemSlots of the four flair slots, in the order the client numbers them: MountFront, MountBack,
  # MountLeft, MountRight. The client's data says the same: the Item2Type of every flair display
  # (PetFlair.itemDisplayId00 and 01) has one of these slots.
  @flair_item_slots [66, 67, 68, 69]
  @item_slot_mount_right 69
  # PetType: 1 GroundMount, 2 HoverBoard (BezgelorWorld.Appearance.Pets).
  @pet_type_ground 1
  @pet_type_board 2

  # SummonMount also casts the riding skill and mount sprint (NexusForever
  # "FIXME: also cast"): UnitPropertyModifier effects on MountSpeedMultiplier.
  @riding_spells [52539, 80530]
  # Mount Sprint - Tier 2, GameFormula 1227 column 3.
  @mount_sprint 80530
  @mount_speed_multiplier 191
  # UnitVehicle.vehicleTypeEnum of a hoverboard.
  @hoverboard_type 4

  @combat_result_hit 2
  @effect_proxy 0x1A

  # The vehicle action bar (ActionSetLib.CodeEnumShortcutSet 0) of a quest vehicle: Creature2 => the
  # ActionBarShortcutSet its pilot's client shows. No client table links them (no ActionBarSet effect
  # names set 320, the vehicle has no Creature2ActionSet); the link is ours, read from the names:
  # set 320 holds one button, Spell4 36177 "Q4670 - Rocket Barrage" (a ground-aimed barrage whose rows
  # hit the Mudraker units and the Murgh huts' script units of "Storm the Gates"), and the quest's
  # text says the Mark IX Rocket Bike's rockets do the killing and the destroying
  # (docs/design/designed-values.md, "Storm the Gates: the rocket bike's bar").
  # Set 249 holds one button, Spell4 31757 "Q5835 - Plushie Cannon", the `data` of "Use the Protostar
  # B.L.I.M.P. ... to airdrop promotional plushies" (QuestObjective 8930): the blimp 26359's, whose rider
  # is a passenger on its tour (`info.taxi`; "Creative Marketing: the blimp's plushie cannon").
  @vehicle_slot 0
  # Hycrest's Securitybot ("Clearance", public event 429) 48438: sets 440 and 1572 are alike, and the only ones with
  # Spell4 46792 "Security Clearance - PE429 Merciful 4", the scan (which of the two: guess).
  @vehicle_bars %{22_404 => 320, 26_359 => 249, 48_438 => 440}

  # Vehicles whose own spell keeps creatures off the pilot until the ride ends: the Securitybot's "Piloting Security
  # Bot" 49814, an AggroImmune (77) row until removed.
  @aggro_immune_vehicles [48_438]

  @type mount :: %{
          guid: non_neg_integer(),
          owner: non_neg_integer(),
          spell4_id: non_neg_integer(),
          creature_id: non_neg_integer(),
          vehicle_id: non_neg_integer(),
          item_display_id: non_neg_integer(),
          display_info: non_neg_integer(),
          position: {float(), float(), float()},
          rotation: {float(), float(), float()},
          faction: non_neg_integer(),
          flairs: [non_neg_integer()]
        }

  @typedoc "An item visual as the packets take it: ItemSlot, ItemDisplay, colour set, dye."
  @type item_visual :: {non_neg_integer(), non_neg_integer(), 0, 0}

  @type outbound :: [{:player | :all | :others, struct()}]

  @doc """
  Spells cast on the pilot when its mount is summoned (NexusForever): the riding skill and mount
  sprint, and the Riding Skill passives the character learned (`learned`, Spell4 ids an AddSpell
  taught it: the Advanced and Expert Riding Licenses' 75441 and 75442) that modify the
  MountSpeedMultiplier.
  """
  def riding_spells(learned \\ []),
    do: @riding_spells ++ Enum.filter(learned, &mount_speed_spell?/1)

  @doc """
  Does `mount`'s sprint follow the movement mode (#1560)? A ground mount's does, as the foot sprint
  does (`Zone.Mobility`); its Mount Sprint - Tier 2 (80530) is then cast by the mode and the sprint
  key, not with the mount. A hoverboard keeps it with its riding spells (its tests pin that).
  """
  def sprint_follows_mode?(%{} = mount), do: not trail?(mount)

  def sprint_follows_mode?(_mount), do: false

  @doc "The riding spells cast with the mount: those of `riding_spells/1`, less the mode's own sprint when it follows the mode."
  def summon_spells(mount, learned \\ []) do
    if sprint_follows_mode?(mount),
      do: riding_spells(learned) -- [@mount_sprint],
      else: riding_spells(learned)
  end

  @doc """
  Does `mount` have the flame trail (`Zone.BoardTrail`)? A hoverboard as the
  client tells one (UnitVehicle type 4, 0x14047be40). Its riding spells,
  and so its speed, are those of any mount.
  """
  def trail?(%{vehicle_id: id}) do
    match?({:ok, %{vehicleTypeEnum: @hoverboard_type}}, Store.get_unit_vehicle(id))
  end

  def trail?(_mount), do: false

  @doc "Is `spell4_id` a spell whose UnitPropertyModifier changes the MountSpeedMultiplier (191)?"
  def mount_speed_spell?(spell4_id) do
    Enum.any?(
      Store.get_spell4_effects(spell4_id),
      &(Map.get(&1, :effectType) == 0x0B and Map.get(&1, :dataBits00) == @mount_speed_multiplier)
    )
  end

  @doc """
  The ActionBarShortcutSet the pilot of `mount` sees in the vehicle bar slot, or nil: the rocket
  bike's (`@vehicle_bars`). Nil for no mount and for any other ride.
  """
  @spec vehicle_bar(map() | nil) :: non_neg_integer() | nil
  def vehicle_bar(%{creature_id: creature_id}), do: Map.get(@vehicle_bars, creature_id)
  def vehicle_bar(_mount), do: nil

  @doc """
  The spells the summoning spell of `mount` casts on its rider (its Proxy rows aimed at the caster,
  Spell4Effects targetFlags 1): they belong to the ride, so their until-removed rows land on the
  rider (`BezgelorWorld.Spell.AuraEffects`) and end with the ride. Of the 244 spells with a
  SummonMount effect only the tutorial's hoverboard, "Hoverboard Equip - NPEU - Part 1" (85562),
  has one: "Ability Disable - NPEU - Part 1" (85563), AbilityRestriction and a
  FallingDamageMultiplier modifier on the rider. [] for no mount.
  """
  @spec ride_spells(map() | nil) :: [non_neg_integer()]
  def ride_spells(%{spell4_id: spell4_id}) when is_integer(spell4_id) do
    for row <- Store.get_spell4_effects(spell4_id),
        Map.get(row, :effectType) == @effect_proxy and Map.get(row, :targetFlags) == 1,
        id = Map.get(row, :dataBits00, 0),
        is_integer(id) and id > 0,
        do: id
  end

  def ride_spells(_mount), do: []

  @doc """
  Does a cast the rider starts take them off `mount`? Yes for an ordinary ride (NexusForever
  UnitEntity.CastSpell dismounts first); no for a vehicle whose bar is how its pilot acts
  (`vehicle_bar/1`): the rocket bike's barrage is fired from the saddle.
  """
  @spec cast_dismounts?(map() | nil) :: boolean()
  def cast_dismounts?(mount), do: vehicle_bar(mount) == nil

  @doc """
  Does a hit on the rider take them off `mount`? Yes for an ordinary ride (the ride's combat log
  entry says so); no for a vehicle whose bar is how its pilot acts (`vehicle_bar/1`): the pilot
  fights from the saddle, and its bar's abilities are its only actions, as `cast_dismounts?/1`.
  """
  @spec damage_dismounts?(map() | nil) :: boolean()
  def damage_dismounts?(mount), do: vehicle_bar(mount) == nil

  @doc "The set the ride of a player (its `info`: a mount or a taxi) shows in ShortcutSet slot `slot`, or nil."
  @spec ride_bar(map() | nil, non_neg_integer()) :: non_neg_integer() | nil
  def ride_bar(info, slot), do: shown_bar(info[:mount], slot) || shown_bar(info[:taxi], slot)

  @doc "The ShortcutSet slots the player's own ride shows a bar in (`ride_bar/2`)."
  @spec bar_slots(map() | nil) :: [non_neg_integer()]
  def bar_slots(info), do: if(ride_bar(info, @vehicle_slot), do: [@vehicle_slot], else: [])

  @doc "Do idle creatures leave the pilot of `mount` alone (`@aggro_immune_vehicles`)?"
  @spec aggro_immune?(map() | nil) :: boolean()
  def aggro_immune?(%{creature_id: creature_id}), do: creature_id in @aggro_immune_vehicles
  def aggro_immune?(_mount), do: false

  @doc "The set `mount` shows in ShortcutSet slot `slot` (`vehicle_bar/1` in the vehicle slot, 0), or nil."
  @spec shown_bar(map() | nil, non_neg_integer()) :: non_neg_integer() | nil
  def shown_bar(mount, @vehicle_slot), do: vehicle_bar(mount)
  def shown_bar(_mount, _slot), do: nil

  @doc """
  The packets that show (or, on `dismount`, take away) the bar of `mount` to its pilot `guid`:
  `{:to_player, opcode, binary}`. `under` is the set the slot goes back to, that of an ActionBarSet aura the
  pilot still has (a suit's), or nil to hide it.
  """
  @spec bar_packets(map(), non_neg_integer(), :mount | :dismount, non_neg_integer() | nil) :: [tuple()]
  def bar_packets(mount, guid, which, under \\ nil) do
    case vehicle_bar(mount) do
      nil -> []
      set when which == :mount -> [BezgelorWorld.Zone.PlayerAuras.action_bar(guid, @vehicle_slot, set)]
      _set -> [BezgelorWorld.Zone.PlayerAuras.action_bar(guid, @vehicle_slot, under || 0)]
    end
  end

  @doc "The MountSpeedMultiplier property the riding spells modify."
  def mount_speed_property, do: @mount_speed_multiplier

  @doc """
  A new mount for `player` (`%{guid, position, rotation, faction}` and, for the
  flair it chose, `character_id`) from a SummonMount effect (`%{spell4_id,
  creature_id, vehicle_id, item_display_id}`), and the packets that summon it and
  seat the pilot.
  """
  @spec summon(map(), map(), non_neg_integer()) :: {mount(), outbound()}
  def summon(player, effect, mount_guid) do
    creature =
      case Store.get_mount_creature(effect.creature_id) do
        {:ok, c} -> c
        :error -> %{}
      end

    mount = %{
      guid: mount_guid,
      owner: player.guid,
      spell4_id: effect.spell4_id,
      creature_id: effect.creature_id,
      vehicle_id: vehicle_id(creature, effect),
      item_display_id: Map.get(effect, :item_display_id) || 0,
      display_info: Map.get(creature, :displayInfo, 0),
      position: player.position,
      rotation: player.rotation || {0.0, 0.0, 0.0},
      faction: player.faction,
      flairs: []
    }

    mount = %{mount | flairs: chosen_flairs(mount, Map.get(player, :character_id))}

    # Created before the pilot boards: no faction, no passengers.
    create = create_packet(%{mount | faction: 0}, [], 0x01)

    {mount, [{:all, create} | board(mount)]}
  end

  # The UnitVehicle of a mount: its creature's, else the summoning effect's. The client poses the rider by the
  # vehicle's posture (UnitVehicle.pilotPosture00: 3 on a bike, 4 on a board), and the effect's vehicle is
  # often not this mount's: 53 spells of bikes, hoverbikes and spider-riders (the Grinder's 18990) name
  # vehicle 1, a saddle with no posture, and three animals' (84083, 84093, 84100) name 167, a bike's, while
  # the creature names the right one (docs/design/designed-values.md, "A mount's vehicle").
  defp vehicle_id(creature, effect) do
    case Map.get(creature, :unitVehicleId, 0) do
      id when is_integer(id) and id > 0 -> id
      _ -> Map.get(effect, :vehicle_id, 0) || 0
    end
  end

  # The four PetFlair ids the character chose for this mount, kept by its Spell4 id (the object id the client
  # sends in ClientPetCustomisation); [] when it chose none.
  defp chosen_flairs(mount, character_id) when is_integer(character_id) do
    case PetCustomisations.customisation(character_id, pet_type(mount), mount.spell4_id) do
      %{flairs: flairs} -> flairs
      nil -> []
    end
  rescue
    error ->
      Logger.warning("[Mount] flair of character #{character_id} not read: #{Exception.message(error)}")
      []
  catch
    :exit, _ -> []
  end

  defp chosen_flairs(_mount, _character_id), do: []

  defp pet_type(mount), do: if(trail?(mount), do: @pet_type_board, else: @pet_type_ground)

  @doc """
  `mount` with the flair of `pet` (a customisation that was just saved, `%{type, object_id, flairs}`), or
  `:other` when `pet` is not this mount.
  """
  @spec put_flairs(mount(), map()) :: {:ok, mount()} | :other
  def put_flairs(mount, %{type: type, object_id: object_id, flairs: flairs}) do
    if type == pet_type(mount) and object_id == mount.spell4_id,
      do: {:ok, Map.put(mount, :flairs, flairs)},
      else: :other
  end

  # NexusForever VehicleEntity.PassengerAdd for the pilot (Zone.Vehicles), with
  # the pilot's movement control of the mount and its faction.
  defp board(mount) do
    Vehicles.board(mount.guid, mount.owner, @pilot, 0, [
      {:player, %ServerMovementControl{ticket: 1, immediate: true, unit_id: mount.guid}},
      {:all, %ServerEntityFaction{unit_id: mount.guid, faction: mount.faction}}
    ])
  end

  # The pilot's entity commands while it rides: on the mount.
  defp on_mount_command(mount), do: Vehicles.on_vehicle_command(mount.guid, mount.owner)

  @doc """
  The packets that take the pilot off `mount` and remove it (NexusForever
  VehicleEntity.PassengerRemove: the last passenger leaving removes the
  vehicle). With `dismounted_by_damage: true`, a CombatLogMount (dismounted)
  entry tells everyone.

  With `control_back: false` the pilot is not given its own unit to move: a
  taxi flight has taken movement control (TaxiFlight's
  ServerMovementControlRemove) and seats the player next. A client that moves
  its unit ignores the server's SetPlatform onto the taxi, so the taxi would
  fly off without it. That earlier ServerMovementControlRemove reached the
  mount, the unit the client moved then: the client clears the "control
  granted" flag (+0xd54) of its controlled unit only (WildStar64 0x14057a790).
  The mount's destroy makes the pilot's own unit the controlled one again
  (0x1403d965e) with its flag still set from before the ride, and the check
  the client runs after each server command for a unit (0x1405b9140) then
  takes control of it by itself. So a second ServerMovementControlRemove
  follows the destroy, for the pilot's own unit now.
  """
  @spec dismount(mount(), keyword()) :: outbound()
  def dismount(mount, opts \\ []) do
    player = mount.owner

    log =
      if Keyword.get(opts, :dismounted_by_damage, false),
        do: [{:all, combat_log(mount, true)}],
        else: []

    {control, control_taken} =
      if Keyword.get(opts, :control_back, true),
        do:
          {[{:player, %ServerMovementControl{ticket: 1, immediate: true, unit_id: player}}], []},
        else: {[], [{:player, %ServerMovementControlRemove{}}]}

    off_platform =
      {:all,
       %ServerEntityCommand{
         guid: player,
         time: BezgelorCore.EntityClock.now(),
         server_controlled: true,
         commands: TaxiFlight.off_vehicle_commands(mount.position, mount.rotation)
       }}

    Vehicles.off_vehicle(mount.guid, player, off_platform) ++
      control ++ [Vehicles.destroy(mount.guid)] ++ control_taken ++ log
  end

  @doc """
  The packets for a player who arrives while `mount` is out: the mount with its
  pilot (NexusForever's create for a later viewer: Immediate, the pilot's
  faction, the passenger list).
  """
  @spec introduce(mount()) :: [struct()]
  def introduce(mount) do
    [
      create_packet(mount, [%{seat_type: @pilot, seat_position: 0, unit_id: mount.owner}], 0x02),
      # The pilot's own commands (NexusForever's create for the pilot carries
      # them): on the mount.
      on_mount_command(mount)
    ]
  end

  @doc "The mount moved with its pilot."
  @spec moved(mount(), tuple(), tuple() | nil) :: mount()
  def moved(mount, position, rotation),
    do: %{mount | position: position, rotation: rotation || mount.rotation}

  @doc """
  The pilot's item visuals while riding: the display the effect names
  (NexusForever MountEntity.PilotDisplayInfo in ItemSlot.Mount: the board of a
  hoverboard) and a hoverboard's flair. [] for a ground mount and for no mount.
  """
  @spec pilot_visuals(mount() | nil) :: [item_visual()]
  def pilot_visuals(%{item_display_id: display} = mount) do
    board = if is_integer(display) and display > 0, do: [{@item_slot_mount, display, 0, 0}], else: []
    if trail?(mount), do: board ++ flair_visuals(mount), else: board
  end

  def pilot_visuals(_mount), do: []

  @doc "The mount's own item visuals: a ground mount's flair (a hoverboard's is its pilot's, `pilot_visuals/1`)."
  @spec mount_visuals(mount()) :: [item_visual()]
  def mount_visuals(mount), do: if(trail?(mount), do: [], else: flair_visuals(mount))

  # The right side has its own model (itemDisplayId01); the other slots take itemDisplayId00.
  defp flair_visuals(mount) do
    for {slot, flair_id} <- Enum.zip(@flair_item_slots, Map.get(mount, :flairs, [])),
        flair_id > 0,
        {:ok, flair} <- [Store.get_pet_flair(flair_id)],
        display = if(slot == @item_slot_mount_right, do: flair.itemDisplayId01, else: flair.itemDisplayId00),
        display > 0,
        do: {slot, display, 0, 0}
  end

  @doc "ServerEntityVisualUpdate for a mount that is out: its creature, model and flair as they are now."
  @spec visual_update(mount()) :: ServerEntityVisualUpdate.t()
  def visual_update(mount) do
    %ServerEntityVisualUpdate{
      unit_id: mount.guid,
      creature_id: mount.creature_id,
      display_info: mount.display_info,
      item_visuals: mount_visuals(mount)
    }
  end

  @doc """
  The riding spells' MountSpeedMultiplier modifiers, as auras the player's
  properties include while mounted (NexusForever applies them for good: its
  modifier removal is a TODO).
  """
  @spec speed_auras(mount() | nil, [non_neg_integer()]) :: [map()]
  def speed_auras(mount, learned \\ [])
  def speed_auras(nil, _learned), do: []

  def speed_auras(mount, learned) do
    for spell4_id <- summon_spells(mount, learned),
        effect <- Store.get_spell4_effects(spell4_id),
        Map.get(effect, :effectType) == 0x0B,
        do: %{
          spell4_id: spell4_id,
          modifier: BezgelorWorld.Spell.PropertyModifiers.from_effect(effect)
        }
  end

  defp combat_log(mount, dismounted) do
    %ServerCombatLog{
      entry:
        {:mount,
         %{
           dismounted: dismounted,
           cast_data: %{
             caster_id: mount.owner,
             target_id: mount.owner,
             spell4_id: mount.spell4_id,
             combat_result: @combat_result_hit
           }
         }}
    }
  end

  defp create_packet(mount, passengers, flags) do
    ServerEntityCreate.mount(%{
      guid: mount.guid,
      creature_id: mount.creature_id,
      vehicle_id: mount.vehicle_id,
      owner_id: mount.owner,
      display_info: mount.display_info,
      position: mount.position,
      rotation: mount.rotation,
      passengers: passengers,
      faction: mount.faction,
      visible_items: mount_visuals(mount),
      create_flags: flags
    })
  end
end
