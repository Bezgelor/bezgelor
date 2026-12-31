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
  platform, the default state and movement, the place where the mount was, and the speed of a fall, `dismount/2`),
  ServerVehiclePassengerRemove, ServerMovementControl back to the pilot, then
  the mount's ServerEntityDestroy (later for a wreck, `dismount/2`): off the platform before the platform goes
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
    ServerEntityDeathState,
    ServerEntityFaction,
    ServerEntityHealthUpdate,
    ServerEntityVisualUpdate,
    ServerMovementControl,
    ServerMovementControlRemove,
    ServerUnitInUse
  }

  alias BezgelorWorld.CreatureProperties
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

  # Spell4Base.spellClass and spell4SpellTypesIdSpellType of the spells that summon a player's mount. Three other
  # rides' spells have the class too, with types of their own (72 and 93: the Cargo Racers 88620 and 88621, 84405).
  @mount_class 36
  @mount_types [30, 7]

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
  # Set 259 holds one button, Spell4 32565 "Rocket Missile - Q6181", that of the starship 27757 on its flight ("Light the
  # Sky", 6181 and 6518; `BezgelorWorld.Scripts.LightTheSky`). Recordings show the bar.
  # Sets 265 and 271 are the bars of the two projectionbots (`BezgelorWorld.Quest.RemoteProbes`): set 265 holds the
  # spells tagged Q6346 (Clone 32888, Detonate 32900) and set 271 the one tagged Q6440 (33665), each with "Sever
  # Connection" (77161), whose tooltip names the probe; the vehicles 28230 and 29059 carry the same quest tags, and a
  # recording of the retail quests shows both bars.
  # Sets 364 and 446 are the bars of the two Flank Tanks (`BezgelorWorld.Quest.FlankTanks`): each holds the Tank Wave
  # tagged with its quest (40918 "Q7664", 47598 "Q8054") beside Ring of Fire 41118 and Propane Blast 57794, and Spell4 61052 "Tank
  # Attacks Action Bar - Q7664/8054" has an ActionBarSet row for each. Recordings of both quests show them.
  # Set 469 is the bar of the two drones (`BezgelorWorld.Quest.PsiDrones`): its three spells are tagged Q9062 and Q9121, and a
  # recording of 9121 shows it.
  # Set 217 is the bar of the two Corpse Rider hoverbikes (`BezgelorWorld.Zone.RunOver`): Turbocharge 30761, tagged Q5535, and a
  # GameCommand, the exit. Recordings of 5535 and 5722 show both buttons.
  # Set 294 is the bar of the Fire Suppressor (`BezgelorWorld.Scripts.Firefighting`), a taxi as the blimp is: its two spells
  # are tagged Q6673, and recordings of 6673 show both.
  # Set 335 is Runt's, the ravenok of "Ravenok Racer" (`BezgelorWorld.Scripts.RavenokRacer`): its one button is Spell4 36826
  # "Dismount - Ch511". A recording shows it.
  # Set 358 holds one button, Spell4 40527 "Tear Gas - Bombing Run - Whitevale - Q5489": the Deadrock Patrol
  # Copter 37464's, for "Drop Tear Gas onto Hostile Inmates from the Deadrock Patrol Copter" (QuestObjective
  # 13904; "Tear Gas: the patrol copter's bombing run").
  @vehicle_slot 0
  # Rage Logic's three speeders (world 1627, objective 781): sets 311, 398 and 399 are alike but for the
  # third button, Spell4 43281 "w1627 - Rocket Barrage", 43766 "W1627 - Speeder - Electromagnetic Pulse" and
  # 43699 "W1627 - Speeder - Rail Gun", which are the weapons the Creature2 rows are named for.
  # Hycrest's Securitybot ("Clearance", public event 429) 48438: sets 440 and 1572 are alike, and the only ones with
  # Spell4 46792 "Security Clearance - PE429 Merciful 4", the scan (which of the two: guess).
  @vehicle_bars %{22_404 => 320, 26_359 => 249, 37_464 => 358, 30_875 => 294, 48_438 => 440, 28_230 => 265, 29_059 => 271, 38_378 => 364, 40_233 => 446, 33_486 => 335, 54_444 => 469, 52_717 => 469, 32_249 => 311, 43_809 => 398, 43_810 => 399, 24_340 => 217, 46_129 => 217, 27_757 => 259}

  # The look a quest puts its player in for a step (`BezgelorWorld.Quest.StepForms`): the Spirit Vind of Sylvan Test of
  # Spirit (7023). The client's tables have it as a Vehicle (Creature2 33217: CreationTypeEnum 3, UnitVehicle 417, one
  # pilot), and a recording shows it as one: bar 333, which the form's spell 36424 names, stands in the class bar's place
  # with "Dismount" as its fourth button, and "You're dismounted" is in the chat as the form ends.
  @forms %{33_217 => 333}

  # Vehicles whose pilot idle creatures leave alone until the ride ends. The Securitybot's own spell does it:
  # "Piloting Security Bot" 49814, an AggroImmune (77) row until removed. The projectionbots have no such spell: a
  # recording has one among the fighting Blackhearts at Gildgrass Manor's gate and in their village, and none turns to
  # it (the bot's faction and that of the detonator's look, 219, is nobody's foe).
  # The drones fly over the swamp's creatures, and in the recording none of them looks up.
  @aggro_immune_vehicles [48_438, 28_230, 29_059, 54_444, 52_717]

  # Vehicles that fight as a unit of their own, and the spells their quest's script puts on them: what hits the pilot
  # hits the vehicle until its health is gone (the shield of a rented one's pilot can take a share first, `as_fighter/2`),
  # and it fights with its own stats, those of its Creature2 row at its own
  # level. Recordings of the Flank Tanks show the first: the pilot's own health does not move during the ride. The stats
  # are derived: the damage of the tank's own spells is a share of the target's health, whoever casts them. Add a vehicle
  # here with a recording or a table that says so (docs/design/designed-values.md, "Flank Tanks (7664, 8054)").
  # The Corpse Riders are two more (their aura, and Bike Damage 45009: the client shows a hit in red over the bike, as a
  # recording has it, when the packets name the unit the player controls, FloatText.lua): the player's frame in a recording has the bike's name, level and health bar (5037: Datacube).
  @fighting_vehicles %{38_378 => [42_050, 40_961], 40_233 => [42_050, 40_961], 24_340 => [30_831, 45_009], 46_129 => [30_831, 45_009]}

  # Fighting vehicles whose bar has an exit, and that are simply gone when their health is: the Corpse Riders.
  @rented_vehicles [24_340, 46_129]

  # UnitProperty2: the share of a hit the shield takes.
  @shield_mitigation_max 175

  # Spells whose own visuals the client moves to the vehicle of the unit the packets name (Spell4Visual targetTypeFlags 0x20,
  # which only spells of vehicles, hoverboards and disguises have), so they name the pilot: named itself, the vehicle has
  # none, and nothing is drawn. Tank Wave's two and Ring of Fire; the drones' Deploy Psi-Pository, Drone
  # Glide, Self-Destruct and Speed Boost. Propane Blast 57794 is not one: its flames have the plain
  # flag for the caster (0x1). The server does not load that table, so the spells are listed.
  @moved_to_vehicle [40_918, 47_598, 41_118, 55_368, 55_659, 55_703, 57_291]

  # Spells of a vehicle's bar that name the pilot although the client draws them on the vehicle either way: Turbocharge's
  # shell (VisualEffect 12678) is sized by the unit named. Round the bike's own size the camera is inside it; named with the
  # pilot it closes round the bike, as recordings have it.
  @sized_by_pilot [30_761]

  # Vehicle => the spells its script holds it with, while its rider is seen on it: Runt's "Ch511 - Disable" (36772), the
  # countdown of Ravenok Racer. On the rider alone it does not stop the ravenok, which the client moves.
  @held_vehicles %{33_486 => [36_772]}

  # Vehicles that fly, and the spell their pilot is under for the ride: "Rocket Surgery" (9121 and 9062), whose rows name it
  # "Drone Glide" 55659. Its ForcedMove (kind 11, an arc of 10 m) is a jump the client makes with the unit its player
  # controls, up at 25 m/s, and its GravityMultiplier 0 lets nothing but the air slow it: some 100 m up the drone stays, at
  # the height a recording shows (docs/design/designed-values.md, "Psi-pository drones (9062, 9121)"). The client counts the
  # pilot's own GravityMultiplier as well as the vehicle's (WildStar64 0x1403a4658).
  @flying_vehicles %{54_444 => 55_659, 52_717 => 55_659}

  # Taxis with a bar whose rider is not seen: the starship of "Light the Sky". The client looks for the points a rocket
  # leaves from (Spell4ClientMissile) on the unit the packets name.
  @closed_taxis [27_757]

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
          flairs: [non_neg_integer()],
          return_to: {{float(), float(), float()}, {float(), float(), float()}} | nil,
          look: {pos_integer(), pos_integer()} | nil,
          level: pos_integer() | nil,
          health: non_neg_integer() | nil,
          max_health: pos_integer() | nil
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
  key, not with the mount. A hoverboard keeps it with its riding spells (its tests pin that). A vehicle that fights
  or flies and a quest's form have no Mount Sprint (`vehicle?/1`).
  """
  def sprint_follows_mode?(%{} = mount), do: not trail?(mount) and not vehicle?(mount)

  def sprint_follows_mode?(_mount), do: false

  @doc """
  The riding spells cast with the mount: none for a vehicle that is its pilot's body (`vehicle?/1`), else those of `riding_spells/1`,
  less the mode's own sprint when it follows the mode.
  """
  def summon_spells(mount, learned \\ []) do
    cond do
      # No riding spells on a vehicle that fights or flies: a fighting one has the pace of its own row, not that of its
      # pilot's riding skill (a recording: 9 m/s).
      vehicle?(mount) -> []
      sprint_follows_mode?(mount) -> riding_spells(learned) -- [@mount_sprint]
      true -> riding_spells(learned)
    end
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

  @doc """
  Is `mount` the player's own, one of those a player collects or rents, hoverboards among them? The client's
  spells that summon them share a class and two types (`Spell4Base`: spellClass 36, spell type 30 or 7). A ride whose
  spell is of another type (the Cargo Racers 88620 and 88621), one a script gives (no spell) and a vehicle with a
  bar or that fights or flies are not.
  """
  @spec own?(map() | nil) :: boolean()
  def own?(%{spell4_id: spell4_id} = mount) when is_integer(spell4_id) and spell4_id > 0 do
    with false <- vehicle?(mount),
         nil <- vehicle_bar(mount),
         {:ok, %{base_spell_id: base_id}} <- Store.get(:spells, spell4_id),
         {:ok, %{spellClass: @mount_class, spell4SpellTypesIdSpellType: type}} <-
           Store.get_spell4_base(base_id) do
      type in @mount_types
    else
      _ -> false
    end
  end

  def own?(_mount), do: false

  @doc "Is `spell4_id` a spell whose UnitPropertyModifier changes the MountSpeedMultiplier (191)?"
  def mount_speed_spell?(spell4_id) do
    Enum.any?(
      Store.get_spell4_effects(spell4_id),
      &(Map.get(&1, :effectType) == 0x0B and Map.get(&1, :dataBits00) == @mount_speed_multiplier)
    )
  end

  @doc """
  The ActionBarShortcutSet the pilot of `mount` sees in the vehicle bar slot, or nil: that of a
  vehicle in `@vehicle_bars` or of a quest's form in `@forms`. Nil for no mount and for any other ride.
  """
  @spec vehicle_bar(map() | nil) :: non_neg_integer() | nil
  def vehicle_bar(%{creature_id: creature_id}), do: Map.get(@vehicle_bars, creature_id) || Map.get(@forms, creature_id)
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
  def ride_spells(%{spell4_id: spell4_id}) when is_integer(spell4_id) and spell4_id > 0 do
    for row <- Store.get_spell4_effects(spell4_id),
        Map.get(row, :effectType) == @effect_proxy and Map.get(row, :targetFlags) == 1,
        id = Map.get(row, :dataBits00, 0),
        is_integer(id) and id > 0,
        do: id
  end

  def ride_spells(_mount), do: []

  @doc """
  The spells on the bar of `mount` (`vehicle_bar/1`), [] for one without. What they left on the pilot ends with the ride:
  the detonator's look a projectionbot's Clone gives (Spell4 32888) lasts until it is removed.
  """
  @spec bar_spells(map() | nil) :: [non_neg_integer()]
  def bar_spells(mount), do: set_spells(vehicle_bar(mount))

  @doc "Does `mount` fight as a unit of its own (`@fighting_vehicles`)?"
  @spec fights?(map() | nil) :: boolean()
  def fights?(%{creature_id: creature_id}), do: is_map_key(@fighting_vehicles, creature_id)
  def fights?(_mount), do: false

  @doc "Does the pilot of `mount` fly it (`@flying_vehicles`)?"
  @spec flies?(map() | nil) :: boolean()
  def flies?(%{creature_id: creature_id}), do: is_map_key(@flying_vehicles, creature_id)
  def flies?(_mount), do: false

  @doc "The spell the pilot of `mount` flies under (`@flying_vehicles`), or nil."
  @spec flight_spell(map()) :: pos_integer() | nil
  def flight_spell(%{creature_id: creature_id}), do: Map.get(@flying_vehicles, creature_id)

  @doc "Is Spell4 `spell4_id` one a pilot is under while they fly (`@flying_vehicles`)?"
  @spec flight_spell?(non_neg_integer() | nil) :: boolean()
  def flight_spell?(spell4_id), do: spell4_id in Map.values(@flying_vehicles)

  @doc "Is `mount` the look a quest puts its player in (`@forms`)? It moves at its pilot's own pace, sprint included."
  @spec form?(map() | nil) :: boolean()
  def form?(%{creature_id: creature_id}), do: is_map_key(@forms, creature_id)
  def form?(_mount), do: false

  @doc """
  Is `mount` its pilot's body for the time: one that fights or flies, or a quest's form? The client is told of it as a Vehicle, and as one that
  is in use, and names it as the target of the spells its pilot casts on themselves.
  """
  @spec vehicle?(map() | nil) :: boolean()
  def vehicle?(mount), do: fights?(mount) or flies?(mount) or form?(mount)

  @doc """
  Can the client leave this ride by disembarking or toggling the mount key?
  A fighting vehicle keeps its pilot aboard, but for a rented one (`rented?/1`). In the Flank Tank recordings Call in
  Flank Tank (61038) stays barred where a client free to leave gets out to cast it.
  """
  @spec can_disembark?(map() | nil) :: boolean()
  def can_disembark?(mount), do: not fights?(mount) or rented?(mount)

  @doc "Does `mount` lie there as a wreck when its health is gone? The Flank Tanks do; the hoverbikes of Road Kill are gone at once."
  @spec wreck?(map() | nil) :: boolean()
  def wreck?(mount), do: fights?(mount) and not rented?(mount)

  @doc "Is `mount` one its script holds for a while (`@held_vehicles`)? It starts from where the parked one stands, turned as that is."
  @spec held?(map() | nil) :: boolean()
  def held?(%{creature_id: creature_id}), do: is_map_key(@held_vehicles, creature_id)
  def held?(_mount), do: false

  @doc "Is `mount` one that stands parked for the next player: it leaves from there, and its place is empty until it is back?"
  @spec rented?(map() | nil) :: boolean()
  def rented?(%{creature_id: creature_id}), do: creature_id in @rented_vehicles
  def rented?(_mount), do: false

  @doc """
  The spells of `mount` the client is to play on it and not on its pilot, who sits inside and is not drawn
  (`Spell.Caster` `as_shown/3`): those of its bar and those its script puts on it. nil for a ride whose pilot is seen, but
  for the hold of one its script stops (`@held_vehicles`).
  """
  @spec shown_spells(map() | nil) :: [non_neg_integer()] | nil
  def shown_spells(mount), do: with(spells when is_list(spells) <- vehicle_spells(mount), do: spells -- (@moved_to_vehicle ++ @sized_by_pilot))

  @doc """
  What the client is to play on the ride of a player (its `info`) and not on them: `{the vehicle's guid, spells}`, or nil.
  A taxi has it too when its rider sits unseen in it (`@closed_taxis`): the rockets of a starship leave from its wings.
  """
  @spec shown_as(map() | nil) :: {non_neg_integer(), [non_neg_integer()]} | nil
  def shown_as(%{taxi: %{guid: guid, creature_id: creature_id} = taxi}) when creature_id in @closed_taxis, do: {guid, bar_spells(taxi)}

  def shown_as(info),
    do: with(spells when is_list(spells) <- shown_spells(info[:mount]), do: {info.mount.guid, spells})

  # The spells of a vehicle whose pilot is not seen, the hold of one its script stops (`@held_vehicles`), or nil.
  defp vehicle_spells(%{creature_id: creature_id} = mount) when is_map_key(@fighting_vehicles, creature_id),
    do: bar_spells(mount) ++ @fighting_vehicles[creature_id]

  defp vehicle_spells(%{creature_id: creature_id} = mount) when is_map_key(@flying_vehicles, creature_id),
    do: [@flying_vehicles[creature_id] | bar_spells(mount)]

  defp vehicle_spells(%{creature_id: creature_id}) when is_map_key(@held_vehicles, creature_id), do: @held_vehicles[creature_id]
  defp vehicle_spells(%{return_to: {_, _}} = mount), do: bar_spells(mount)
  defp vehicle_spells(%{creature_id: creature_id} = mount) when is_map_key(@forms, creature_id), do: bar_spells(mount)
  defp vehicle_spells(_mount), do: nil

  @doc "The spells that end with the ride: of a held vehicle (`@held_vehicles`) the hold, else those of the bar, what a script put on a fighting vehicle, and the flight's."
  @spec ending_spells(map() | nil) :: [non_neg_integer()]
  def ending_spells(mount), do: vehicle_spells(mount) || bar_spells(mount)

  @doc """
  The pilot's spell unit as it fights in `mount`: with the health, the level and the properties of a fighting vehicle,
  and without a shield or an absorption, which are the pilot's. Unchanged on any other ride.
  """
  @spec as_fighter(map(), map() | nil) :: map()
  # But for a rented one: there the pilot's shield still takes its share (UnitProperty2 175, ShieldMitigationMax): in two recordings of
  # the Corpse Riders a zombie's strike shows as "57 (244)" or "42 (177)", in brackets what a shield took, 81 % each time, a
  # share that some of the players' shield items have.
  def as_fighter(%{shield: shield, properties: %{@shield_mitigation_max => share}} = pilot, %{creature_id: creature_id, max_health: max} = mount)
      when creature_id in @rented_vehicles and is_integer(max) do
    fighter = pilot |> Map.delete(:shield) |> as_fighter(mount)
    properties = Map.put(fighter.properties, @shield_mitigation_max, share)
    Map.merge(fighter, %{shield: shield, max_shield: Map.get(pilot, :max_shield, 0), properties: properties})
  end

  def as_fighter(unit, %{health: health, max_health: max, level: level, creature_id: creature_id})
      when is_integer(max) do
    Map.merge(unit, %{
      level: level,
      combat_level: nil,
      health: health,
      max_health: max,
      shield: 0,
      max_shield: 0,
      absorb: 0,
      absorb_pools: [],
      properties: CreatureProperties.properties(creature_id, level)
    })
  end

  def as_fighter(unit, _mount), do: unit

  @doc "`mount` after a hit of `amount`: `{:ok, mount}` with what is left, or `:other` for one that is not hit in its pilot's place."
  @spec hit(map() | nil, non_neg_integer()) :: {:ok, mount()} | :other
  def hit(%{health: health, max_health: max} = mount, amount) when is_integer(max),
    do: {:ok, %{mount | health: max(health - amount, 0)}}

  def hit(_mount, _amount), do: :other

  @doc "`mount` after a heal of `amount`, as `hit/2`: a fighting vehicle takes the heals its pilot is given as it takes the hits."
  @spec heal(map() | nil, non_neg_integer()) :: {:ok, mount()} | :other
  def heal(%{health: health, max_health: max} = mount, amount) when is_integer(max),
    do: {:ok, %{mount | health: min(health + amount, max)}}

  def heal(_mount, _amount), do: :other

  @doc "The health and maximum that a share of the pilot's health is taken of: the fighting vehicle's, else `{health, max}`."
  @spec health(map() | nil, {number(), number()}) :: {number(), number()}
  def health(%{health: health, max_health: max}, _own) when is_integer(max), do: {health, max}
  def health(_mount, own), do: own

  @doc "Is `spell4_id` on the bar of some vehicle (`vehicle_bar/1`)?"
  @spec vehicle_bar_spell?(non_neg_integer()) :: boolean()
  def vehicle_bar_spell?(spell4_id), do: Enum.any?(Map.values(@vehicle_bars) ++ Map.values(@forms), &(spell4_id in set_spells(&1)))

  defp set_spells(nil), do: []

  defp set_spells(set) do
    for index <- 0..11, {type, id} when type in [6, 7, 10] <- [Store.action_bar_shortcut(set, index)], id > 0, do: id
  end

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

  @doc """
  Does damage by `attacker` take the rider off `mount`? As `damage_dismounts?/1` for a hit; no for a
  fall (`:falling`): the rule stands in for the Daze of a creature's abilities, which a landing is
  not (#2201). A fall that kills still ends the ride, as any death does.
  """
  @spec damage_dismounts?(map() | nil, non_neg_integer() | atom()) :: boolean()
  def damage_dismounts?(_mount, :falling), do: false
  def damage_dismounts?(mount, _attacker), do: damage_dismounts?(mount)

  @doc """
  The set the ride of a player (its `info`: a mount, a taxi or the world vehicle they sit in, `Zone.VehicleSeats.bar/1`)
  shows in ShortcutSet slot `slot`, or nil.
  """
  @spec ride_bar(map() | nil, non_neg_integer()) :: non_neg_integer() | nil
  def ride_bar(info, slot) do
    shown_bar(info[:mount], slot) || shown_bar(info[:taxi], slot) ||
      BezgelorWorld.Zone.VehicleSeats.shown_bar(info, slot)
  end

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
  seat the pilot. `return_to` in the effect, `{position, rotation}`, is kept with the mount for
  `return_pilot/4` of the zone (a remote-controlled probe, `BezgelorWorld.Quest.RemoteProbes`); without it they
  stay where the mount was.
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
      flairs: [],
      return_to: Map.get(effect, :return_to),
      look: nil,
      level: nil,
      health: nil,
      max_health: nil
    }

    mount = if fights?(mount), do: with_own_health(mount), else: mount

    mount = %{mount | flairs: chosen_flairs(mount, Map.get(player, :character_id))}

    # Created before the pilot boards: no faction, no passengers.
    # (one that flies stands where the parked one did, with the same look, and is sent without the birth sequence; so is a
    # rented one: with it the bike falls from the air, where recordings show it on the ground from the first frame)
    create = create_packet(%{mount | faction: 0}, [], if(flies?(mount) or rented?(mount), do: 0x02, else: 0x01))

    {mount, [{:all, create} | board(mount)] ++ for(p <- in_use(mount), do: {:all, p})}
  end

  defp with_own_health(%{creature_id: creature_id} = mount) do
    level = CreatureProperties.level(creature_id) || 1
    health = CreatureProperties.max_health(creature_id, level)
    %{mount | level: level, health: health, max_health: health}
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
  vehicle). With `dismounted_by_damage: true`, and for a quest's form however it ends (a recording has
  "You're dismounted" in the chat then), a CombatLogMount (dismounted)
  entry tells everyone.

  With `wreck: true` the vehicle is not removed: it dies where it stands (ServerEntityDeathState), and its model's
  death, the Flank Tank's explosion and wreck, plays; the zone takes the wreck away later.

  With `falling: metres_per_second` (the pilot left the mount in the middle of a fall) the command that puts the pilot
  down also gives its unit that speed downwards, so that it goes on falling. Without it the pilot's client has it
  stand still in the air first and begin the fall again. A pilot who is put back where they boarded (`return_to`)
  gets no speed.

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
      if Keyword.get(opts, :dismounted_by_damage, false) or form?(mount),
        do: [{:all, combat_log(mount, true)}],
        else: []

    {control, control_taken} =
      if Keyword.get(opts, :control_back, true),
        do:
          {[{:player, %ServerMovementControl{ticket: 1, immediate: true, unit_id: player}}], []},
        else: {[], [{:player, %ServerMovementControlRemove{}}]}

    now = BezgelorCore.EntityClock.now()

    off_platform =
      {:all,
       %ServerEntityCommand{
         guid: player,
         time: now,
         server_controlled: true,
         commands: TaxiFlight.off_vehicle_commands(mount.position, mount.rotation) ++ fall_on(mount, opts[:falling], now)
       }}

    vehicle =
      if Keyword.get(opts, :wreck, false),
        do: [
          {:all, %ServerEntityHealthUpdate{unit_id: mount.guid, health: 0}},
          {:all, %ServerEntityDeathState{unit_id: mount.guid, dead: true, rez_health: 0}}
        ],
        else: [Vehicles.destroy(mount.guid)]

    Vehicles.off_vehicle(mount.guid, player, off_platform) ++
      control ++ vehicle ++ control_taken ++ log
  end

  # The unit that fell is the vehicle: its pilot goes back to where they boarded.
  defp fall_on(%{return_to: {_, _}}, _speed, _now), do: []

  defp fall_on(_mount, speed, now) when is_number(speed) and speed > 0,
    do: [%{type: :set_velocity_keys, keys: [{now, {0.0, -speed / 1, 0.0}}], blend: false}]

  defp fall_on(_mount, _not_falling, _now), do: []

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
    ] ++ in_use(mount)
  end

  # The client takes a Flank Tank for something to get into while the quest is on its steps (Creature2
  # `prerequisiteIdAnimState` 28413), with somebody in it too: it pulsed with the light of a usable object round its own
  # pilot, and its wreck offered "Activate". One that is in use offers nothing.
  defp in_use(mount), do: if(vehicle?(mount) or held?(mount), do: [%ServerUnitInUse{unit_id: mount.guid, in_use: true}], else: [])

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

  @doc """
  A remote-controlled probe (`Quest.RemoteProbes`) with the look of its pilot's Disguise (`Zone.DisguiseAuras.look/1`), or
  its own for nil: the pilot is not seen, the probe is, and in a recording it is the probe that becomes the hologram.
  """
  @spec dress(mount(), {pos_integer(), pos_integer()} | nil) :: mount()
  def dress(mount, look), do: Map.put(mount, :look, look)

  @doc "ServerEntityVisualUpdate for a mount that is out: its creature, model and flair as they are now."
  @spec visual_update(mount()) :: ServerEntityVisualUpdate.t()
  def visual_update(%{look: {creature_id, display_info}} = mount) do
    %ServerEntityVisualUpdate{unit_id: mount.guid, creature_id: creature_id, display_info: display_info, item_visuals: []}
  end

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
    display_info = with(%{look: {_creature_id, look}} <- mount, do: look, else: (_ -> mount.display_info))

    ServerEntityCreate.mount(%{
      guid: mount.guid,
      # (with a mount the pilot's frame shows the pilot's health, where recordings show the tank's)
      vehicle: vehicle?(mount),
      creature_id: mount.creature_id,
      vehicle_id: mount.vehicle_id,
      owner_id: mount.owner,
      display_info: display_info,
      position: mount.position,
      rotation: mount.rotation,
      passengers: passengers,
      faction: mount.faction,
      visible_items: mount_visuals(mount),
      create_flags: flags,
      level: Map.get(mount, :level),
      health: Map.get(mount, :health),
      max_health: Map.get(mount, :max_health)
    })
  end
end
