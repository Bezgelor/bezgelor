defmodule BezgelorWorld.Spell.AoeTargets do
  @moduledoc """
  How many units an area spell takes, and which: its AoE target constraints.

  Spell4 `spell4AoeTargetConstraintsId` names a Spell4AoeTargetConstraints row (690 rows: `angle`
  in degrees, `targetCount`, `minRange`, `maxRange`, `targetSelection`); 17,213 Spell4 rows name
  one. `targetCount` is the most units the spell takes in one execution (0: no limit); the
  tooltips print it as `$(spell=N.aoeTc)`: Mending Probes 41333, "Attach probes to yourself and
  $(spell=41333.aoeTc) allies", row 454, `targetCount` 4. The caster is not one of them: it is
  the rows' caster target (targetFlags 0x1), the counted units are their telegraph targets (0x4),
  so "yourself and 4 allies" is five units. Crisis Wave 41382 says the same ("yourself and
  $(spell=41382.aoeTc) allies", row 661, 4).

  Other heals count the caster among the units they choose from, marked by Spell4TargetMechanics `flags`
  0x20 (`counts_caster/2`): Triage 29888, "to yourself or an ally based on who has the lowest health" (row 735,
  `targetCount` 1), has no row for its caster, only rows for telegraph targets. Mending Banner 33345, with the same
  row, "now heals the lowest health ally (or self) within 35m" (patch notes, 2016-03-30).

  A player's cast aimed at no unit whose effects are all threat rows aimed at its telegraph targets
  and which places no telegraph is placed at the caster (`Spell.Caster` `round_caster/2`), so its
  circle is taken round them: Tactical Retreat's 34298 ("Stalker - Drop Threat for Tactical
  Retreat"), the Engineer's Code Red 41602. The press names no unit and such a spell places no
  telegraph, so without the point no unit was taken and the row landed on nobody (GitHub #2509). So is a
  cast the server makes for a player, at the player or at no unit, of a spell whose area starts at its
  caster (`starts_at_caster?/1`, GitHub #2911): From the Grave's heal 57807, My Turn's Stun 41021.

  `targetSelection` is the client's `Spell.CodeEnumAOESelectionType` (registered by
  WildStar64.exe 0x1405e8230 as Lua numbers: None 0, Closest 1, Furthest 2, Random 3,
  LowestAbsoluteHealth 4, MissingMostHealth 5; `Spell:GetAOETargetInfo` 0x1405ecf20 returns
  it as `eSelectionType`, read from the row by 0x1405698c0). The tooltips agree with the values:
  Crisis Wave (5) "prioritizing allies missing the most health", Healing Torrent 39116 (5)
  "the $(spell=39116.aoeTc) most injured allies", Collapse 39372 (2) "Pull the
  $(spell=39372.aoeTc) furthest foes", Energy Barrage 69924 (3) "$(spell=69924.aoeTc) random
  targets", the test spell 27181 (4) "lowest absolute health". Mending Probes is 1, Closest.

  Spell4 `prerequisiteIdAoePreferredTarget` (73 rows) names a prerequisite that the units to
  take first meet. Mending Probes' is type 130, NotEqual, group 743 (Devastator Probes' the same
  type, group 437):
  the client's evaluator (0x1404a2bd8 -> 0x140469a70) walks the unit's spells for one the other
  unit (the caster) cast that is in Spell4Group 743, and the probes' HoT 41334 is in it (group
  list 839), so the probes go first to allies that don't already carry this Medic's probes.

  The client only reports these values; which units the server took is not in it. **Designed**
  (docs/design/designed-values.md, "Spells: auras and effects", "An area spell takes at most its
  AoE target count"), here in one place:

    * the units counted are those the spell is for (`disposition/1`): a spell whose rows (and
      the spells they proxy) only harm takes foes (`can_hurt.(unit, caster)`), one whose rows only
      heal takes allies (`SupportEffects.healable?/2`), others by their target mechanic's flags
      (Spell4TargetMechanics `flags` 0x10 foes, else 0x8 allies), else any unit;
    * only units that meet the spell's `prerequisiteIdAoeTarget`, when every condition of it has a rule
      (`Prerequisite.handled?/1`), for a creature's cast (a player's keeps the units it took before, but
      for Magnum's void casing and Pounce's leap): Super-Invulnotron's Pillar - Damage 77139 takes players only;
    * the preferred units first, then by `targetSelection` (`order/3`); a tie goes to the nearer
      unit, then the lower guid; distances are from the cast's point, else the caster;
    * at most `targetCount` different units; a unit in two hit areas keeps both entries;
    * per execution: a channel's pulse or a multiphase step chooses again, while a heal or damage
      over time stays on the units its cast chose (an aura on each). Projected Spirit's line counts its
      allies over the whole cast (`:reached`, `Spell.Caster`).

  A spell with no row, or a count of 0, takes every unit as before.

  A spell whose base names an AoE TargetGroup (of factions, of creatures, or of groups) is for the units
  of those (`@aoe_groups`), whatever its mechanic's flags.

  A cast placed at a point with no telegraph (a ground cast, the casts it proxies at its point, a
  trap's spell: the cast's `ground_position`) takes its telegraph targets from the constraints
  alone (`select/4`): Tether Mine's tether (38861, constraints 108: 360 degrees, 1 target, 0-5 m)
  and Eldan EMP's pulse (34169: 277, 360 degrees, 3 targets, 0-5 m): the units within
  `minRange`..`maxRange` of the point (plus their hit radius) and within `angle` of the caster's
  facing when it is under 360 degrees, never the caster nor a field unit (`Spell.FieldUnit`). A
  cast without a point keeps the strict reading: no telegraph, no telegraph targets (creatures:
  their primary target, `Spell.Caster`).
  """

  import Bitwise

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{
    DesignedLinks,
    FieldUnit,
    Prerequisite,
    ProxyRow,
    SupportEffects,
    Transfusion,
    Unit
  }

  # Units are searched this far beyond the constraints' range (hit radii).
  @search_margin 20.0

  # Spell.CodeEnumAOESelectionType (0x1405e8230).
  @closest 1
  @furthest 2
  @random 3
  @lowest_absolute_health 4
  @missing_most_health 5

  # Snow Man's Land: "Snow Ball Barrage", and "Snow Fort", which gives its bar.
  @snowball 84_032
  @snow_fort 84_037

  # Spell4Effects targetFlags.
  @target_primary 0x02
  @target_telegraph 0x04

  # Effect types that harm (Damage, DistanceDependentDamage, Transference) and that heal (Heal,
  # Absorption, HealShields); Proxy rows are followed into the spell they cast.
  @harm_effects [0x08, 0x0C, 0x05]
  @effect_heal 0x0A
  @heal_effects [@effect_heal, 0x1D, 0x76]
  @effect_proxy 0x1A
  # UnitPropertyModifier and Proc, the rows of a buff (`ally_buff?/1`).
  @effect_property_modifier 0x0B
  @effect_proc 0x0E
  # ThreatTransfer (`Spell.AuraEffects`).
  @effect_threat_transfer 0x2F
  @proxy_depth 3
  # What `starts_at_caster?/1` takes: those, and CCStateSet and ShieldOverload.
  @area_effects @harm_effects ++ @heal_effects ++ [0x04, 0x40]

  # Spell4TargetMechanics flags: 0x10 on 11,187 of the 11,359 area spells whose effects only
  # harm, 0x8 on 1,269 of the 1,288 whose effects only heal (the bits' names are not in the
  # client).
  @mechanic_foes 0x10
  @mechanic_allies 0x08
  # The caster may be one of the units an ally area takes (derived; the bit's name is not in the client). Class
  # heals without a row for their caster have it when they are for the caster too (Triage, Runic Healing,
  # Regenerative Pulse, Dual Fire, Mending Banner, Warden), and not when they aren't (Extricate 42241, "Pull party
  # members"). Those with a row for their caster ("yourself and 4 allies", targetFlags 0x1) don't have it.
  @mechanic_counts_caster 0x20
  # Spell4TargetMechanics targetType: the area starts at the caster.
  @target_type_self 2

  # Spell4 => the TargetGroup its Spell4Base `targetGroupIdAoeGroup` names. The extracted Spell4Base has no
  # such column (read from the client's Spell4Base table), so the ones read here are written out. A group is
  # of Creature2 ids (type 1), of Faction2 ids (type 3) or of other groups (type 11).
  #   * Plushie Cannon 31757 ("Drop Protostar advertisement plushies on the Ascendancy", base 18088):
  #     group 2329, the Ascendancy factions; its ally mechanic would leave them out.
  #   * The Covert-A-Tron Detection Device 28343 (base 14825): group 2266, the hidden units of "Bug Sweep" (5074) and "Spy
  #     Hunter" (5075); without it the cast hit the people round the player.
  #   * Tear Gas 40527 (quest 5489's patrol copter, base 24743): group 4607, the inmates its step counts.
  #   * The SuperMall's thrown and cast objective abilities: the Ferris Wheel's catcher 77191 (group 12344, the
  #     Festive, Mall and Nest Slanks, who are neutral to a player and so were neither foes nor allies), 77323
  #     and 80254 (12373), 77692 (12434), 77822, 77992, 78059 and 80273 (1116, the players' factions), 83443
  #     (14231: a group of 14230, one creature, and of 2081, the players' factions) and 83380 (1116).
  #   * Security Clearance 46792 (base 30764): group 6786, Hycrest's two Fleeing Farmers, whom its ally
  #     mechanic would leave out.
  #   * Detonate Detonator Projection 32900 ("Q6346_YetiDetonateHuts_02", base 19109): group 3138
  #     "Q6346_DetonateHuts", the Blackheart Hut's target unit 28280.
  #   * The Flank Tanks' (7664, 8054): Tank Wave 40918 and 47598 group 6860 (Desolate Leachers and Deadly Desolate Peeps),
  #     Ring of Fire 41118 and Propane Blast 57794 group 11065 (those, Creeping Crawlers and the Monolith Mauler), Tank
  #     Stomp 42050 group 6861 (the Peeps and the Crawlers).
  #   * The area tools of quest steps, each for the units of its step: the Vortex Bomb 40913 (7925) group 4763, whose
  #     despawn row would take any foe beside them away; 41754 (7722, 7723) group 12175 and 65242 (9376) group 8865,
  #     whose ThreatTransfer rows would make them spells for allied players; 42792 (8214) group 5540.
  #   * Snow Ball Barrage 84032 (Snow Man's Land, a housing plug): group 14299, the plug's Lopp Vandals (73132), who are
  #     neutral to a player, and the players' factions. Of the players only those who throw themselves (`plays?/2`).
  #   * Focused Totality of Willpower 56427 and 60935 (9063, 9122; bases 36097 and 39221): groups 8007 and 8374, the captives
  #     of the player's own side, whom its foes' mechanic would leave out.
  #   * The fire extinguisher of "SWAT: Emberwood Extinguisher" 34673 (path mission 1711): group 3562, the burning plants it
  #     puts out, whom its ally mechanic would leave out.
  #   * The powers of world 2967 ("Power by Proxy", 9086 and 9089, GitHub #2436), whose ally mechanics (11, 7) would leave
  #     out the plain objects they are for: Grow Plants 57636 (8099: seed pod, seedling, tree), Move Exanite Pillar 57704
  #     (8139), Create Sentient Life 58856 (9007: shrub, boulder), Grow Building 58824 (8254), Voluminous Bloom 58706 and
  #     its proxy 58715 (8233), the garden's Propelling Pillar 60515 and its proxy 58857 (8259), the Wind Blast 57598 that
  #     takes the bug swarms (8086).
  #   * The Medical Grenade of the Malgrave Trail 35834 (base 21454): group 2051, of 1951 (the factions 170 and 171, the
  #     people of both sides), 2008 and 3881 (two creatures), so it cures a Caravan Member whichever side the player is on.
  # Only the spells listed are read this way; the rest keep their mechanic's disposition. What a player's spell listed here
  # controls (a CCState row) it controls hostile or not (`Spell.AuraEffects`, `group_cc?/4`).
  @aoe_groups %{
    28_343 => 2266,
    31_757 => 2329,
    35_834 => 2051,
    40_527 => 4607,
    46_792 => 6786,
    56_427 => 8007,
    60_935 => 8374,
    77_191 => 12_344,
    77_323 => 12_373,
    80_254 => 12_373,
    77_692 => 12_434,
    77_822 => 1116,
    77_992 => 1116,
    78_059 => 1116,
    80_273 => 1116,
    83_443 => 14_231,
    83_380 => 1116,
    84_032 => 14_299,
    32_900 => 3138,
    40_918 => 6860,
    47_598 => 6860,
    41_118 => 11_065,
    57_794 => 11_065,
    42_050 => 6861,
    40_913 => 4763,
    41_754 => 12_175,
    65_242 => 8865,
    42_792 => 5540,
    34_673 => 3562,
    57_598 => 8086,
    57_636 => 8099,
    57_704 => 8139,
    58_706 => 8233,
    58_715 => 8233,
    58_824 => 8254,
    58_856 => 9007,
    58_857 => 8259,
    60_515 => 8259
  }
  # A group of groups (type 11) is followed this deep.
  @group_depth 3

  # Areas for their caster alone, by Spell4Base: the Esper's Locus of Power (63010, text 766988, mechanic 69: 0x20 and
  # neither allies nor foes) and its tier 8 collapse (63239, text 768389, mechanic 29: 0x20 beside the foes' 0x10).
  # Each takes one unit, the closest, which was a foe standing in the circle (GitHub #2911).
  @caster_areas [63_010, 63_239]

  # The Spell4ValidTargets rows whose `targetBitmask` has 0x10, the caster's group: 3 (0x10) and 18 (0x114).
  @group_targets [3, 18]

  @typedoc "Whom an area spell's limit counts."
  @type disposition ::
          :foes | :allies | :any | :caster | {:group, [non_neg_integer()], [non_neg_integer()]}

  @doc """
  The units (Spell.Unit snapshots) a cast placed at a point takes by its spell's AoE target
  constraints, in the order chosen; `[]` for a cast without a point or a spell without
  constraints. `world` is the caster's (`units_near`, or `units_near_where` when it has one: the
  units are tested on their guid, position, hit radius, field-unit flag and whom they are there for
  before each is built whole), `can_hurt.(unit, caster)` the caster's hostility rule.
  """
  @spec select(map(), map(), map(), (map(), map() -> boolean())) :: [map()]
  def select(
        %{ground_position: {_, _, _} = point, spell4: spell4} = cast,
        caster,
        world,
        can_hurt
      ) do
    case Store.spell4_aoe_target_constraints(spell4.id) do
      %{maxRange: max} = constraints when is_number(max) and max > 0 ->
        min = Map.get(constraints, :minRange) || 0.0
        # (Transfusion's constraints name an angle of 0 for its circle, and so do those of `whole_circle?/1`.)
        angle =
          if Transfusion.area_spell?(spell4) or whole_circle?(spell4),
            do: 360.0,
            else: Map.get(constraints, :angle) || 360.0

        world
        |> units_near(point, max + @search_margin, fn u ->
          u.guid != caster.guid and u.guid != Map.get(cast, :excluded_from_circle) and
            not FieldUnit.field_unit?(u) and Unit.shown_to_caster?(u, caster) and
            within?(point, u, min, max) and
            in_arc?(point, u, caster, angle)
        end)
        |> Transfusion.eligible(spell4, caster, world)
        |> choose(cast, caster, can_hurt, constraints)

      _ ->
        []
    end
  end

  def select(_cast, _caster, _world, _can_hurt), do: []

  # The arc of the "Electro-Crowd Control 7000" (SWAT: Chain Lightning, path mission 1720): "Deals damage to your target,
  # and jumps to nearby targets ... Hits up to 3 targets". Its constraints (134) are 3 targets within 8 m and an angle of 0.
  @whole_circles [34_694]

  @doc "Do the spell's constraints mean a whole circle though the angle they name is 0? (Listed: others are not looked at.)"
  @spec whole_circle?(map()) :: boolean()
  def whole_circle?(%{id: id}), do: id in @whole_circles

  @doc """
  The units that `caster`'s cast of `spell4`, one with no telegraph of its own, signals to retail's script (RavelSignal rows
  for its area targets): those in its constraints' cone or circle, from the caster's place and facing at the cast, tested as
  a telegraph of that shape is (`BezgelorCore.Telegraph`: on the ground plan, whatever the height and through walls). At
  most `targetCount`, in the order chosen. Turbocharge 30761: 30 degrees, 30 m, 30 units.
  """
  @spec signalled(map(), map(), map(), (map(), map() -> boolean())) :: [map()]
  def signalled(spell4, %{position: {_, _, _} = at, rotation: {yaw, _, _}} = caster, world, can_hurt) do
    with [] <- Store.get_spell4_telegraphs(spell4.id),
         %{maxRange: max} = constraints when is_number(max) and max > 0 <-
           Store.spell4_aoe_target_constraints(spell4.id) do
      area = Telegraph.new(area_of(constraints), at, yaw)

      world
      |> units_near(at, max + @search_margin, fn u ->
        u.guid != caster.guid and not FieldUnit.field_unit?(u) and Unit.shown_to_caster?(u, caster) and
          Telegraph.inside?(area, u.position, Map.get(u, :hit_radius) || 1.0)
      end)
      |> choose(%{spell4: spell4, ground_position: at}, caster, can_hurt, constraints)
    else
      _ -> []
    end
  end

  def signalled(_spell4, _caster, _world, _can_hurt), do: []

  # (TelegraphDamage shapes: 4 a cone of `param02` degrees from `param00` to `param01` m, 0 a circle of `param00` m.)
  defp area_of(%{angle: angle, maxRange: max} = constraints) when is_number(angle) and angle > 0 and angle < 360,
    do: %{damageShapeEnum: 4, param00: Map.get(constraints, :minRange) || 0.0, param01: max, param02: angle}

  defp area_of(%{maxRange: max}), do: %{damageShapeEnum: 0, param00: max}

  @doc """
  The units of an execution's hit areas that the spell takes: `units` (Spell.Unit snapshots, a
  unit once per hit area it is in) limited by the spell's AoE target constraints, in their order;
  `units` unchanged when the spell has none or a count of 0.
  """
  @spec limit(map(), map(), [map()], (map(), map() -> boolean())) :: [map()]
  def limit(%{spell4: spell4} = cast, caster, units, can_hurt) do
    case Store.spell4_aoe_target_constraints(spell4.id) do
      %{targetCount: count} = constraints when is_integer(count) and count > 0 ->
        # (less the allies an earlier phase took, for a line that counts them over the whole cast)
        left = count - Enum.count(Map.get(cast, :reached, []), &(&1 != caster.guid))

        chosen =
          if left > 0,
            do:
              units
              |> Enum.uniq_by(& &1.guid)
              |> choose(cast, caster, can_hurt, %{constraints | targetCount: left}),
            else: []

        guids = MapSet.new(chosen, & &1.guid)
        Enum.filter(units, &MapSet.member?(guids, &1.guid))

      _ ->
        units
    end
  end

  def limit(_cast, _caster, units, _can_hurt), do: units

  # The units the spell is for, preferred first, in its selection order, at most its count.
  defp choose(units, %{spell4: spell4} = cast, caster, can_hurt, constraints) do
    count = Map.get(constraints, :targetCount) || 0
    selection = Map.get(constraints, :targetSelection) || @closest
    origin = origin(cast, caster)
    preferred = Store.spell4_aoe_preferred_target(spell4.id)

    disposition =
      cond do
        spell4.id == 34_573 -> :horn
        is_map_key(@aoe_groups, spell4.id) -> disposition(spell4)
        telegraph_effect?(spell4, [@effect_threat_transfer]) -> :threat_givers
        owner_heal?(spell4, caster) -> :owner
        true -> disposition(spell4)
      end

    named = named_targets(spell4.id)

    required = required_prerequisite(spell4, caster)

    {first, rest} =
      units
      |> Enum.filter(&(for?(disposition, &1, caster, can_hurt) or named?(named, &1)))
      |> Enum.filter(&plays?(spell4.id, &1))
      |> Enum.filter(&target_allowed?(required, &1, caster))
      |> Enum.split_with(&(preferred != nil and Prerequisite.met?(preferred, &1, caster)))

    (order(first, selection, origin) ++ order(rest, selection, origin))
    |> then(&if(count > 0, do: Enum.take(&1, count), else: &1))
  end

  # The spell's AoE target prerequisite (Spell4 `prerequisiteIdAoeTarget`): only units that meet it are
  # taken. Checked only when every condition has a rule here (`Prerequisite.handled?/1`), so a prerequisite
  # with no rule keeps the units it took before. Super-Invulnotron's Pillar - Damage 77139 hurt his own
  # Energized Generator (Protogames Academy playtest, 2026-12-09: 5,880).
  # Read for a creature's cast only, once per selection: 55 class spells name one too (Stalker Nano Field,
  # Spellslinger Affinity, Esper Mirage's heal), and a player's areas keep taking the units they took before until
  # that is tested on its own (review of 2026-12-12). Two player spells are exceptions: Pounce's leap (26865), whose
  # prerequisite 29445 leaves out eight target groups, the Esper's and the Stalker's class pets, and Magnum's
  # void casing (below).
  defp required_prerequisite(%{base_spell_id: 26_865} = spell4, _caster), do: handled_prerequisite(spell4)

  # Magnum's void casing: its prerequisite says who may catch it, a unit that carries the
  # marker a Magnum shot puts on its shooter (`DesignedLinks.casing/1`). It does not ask whose shot it was, so
  # another Spellslinger with a marker of their own may catch this casing; an ally without one may not.
  defp required_prerequisite(spell4, caster) do
    if Map.get(caster, :type) != :player or DesignedLinks.casing?(spell4),
      do: handled_prerequisite(spell4)
  end

  defp handled_prerequisite(spell4) do
    id = Store.spell4_aoe_target_prerequisite(spell4.id)
    if id && Prerequisite.handled?(id), do: id, else: nil
  end

  defp target_allowed?(nil, _unit, _caster), do: true
  defp target_allowed?(id, unit, caster), do: Prerequisite.met?(id, unit, caster)

  # A foe running home (evading) is still one: the damage rows show it immune (Spell.Caster).
  defp for?(:foes, unit, caster, can_hurt), do: can_hurt.(Map.put(unit, :evading?, false), caster)

  # Horn of Heralding has an ally mechanic, but its Buzzbing proxy (71332) also targets
  # hostile Dazeroots. Use that row's own InTargetGroup prerequisite.
  defp for?(:horn, unit, caster, _can_hurt),
    do: SupportEffects.healable?(unit, caster) or Prerequisite.met?(11_463, unit)

  # The allies whose threat an aura hands over (Code Red): only players have threat on a creature's list to
  # give. The Engineer's own bots stand nearest and would take both places.
  defp for?(:threat_givers, unit, caster, _can_hurt),
    do: Map.get(unit, :type) == :player and SupportEffects.healable?(unit, caster)

  # A class pet's lifesteal is its owner's, whoever stands nearer (`owner_heal?/2`).
  defp for?(:owner, unit, %{heals_as: %{guid: owner}} = caster, _can_hurt),
    do: unit.guid == owner and SupportEffects.healable?(unit, caster)

  defp for?(:allies, unit, caster, _can_hurt), do: SupportEffects.healable?(unit, caster)

  defp for?({:group, factions, creatures}, unit, _caster, _can_hurt),
    do: Map.get(unit, :faction) in factions or Map.get(unit, :creature_id) in creatures

  defp for?(:caster, unit, caster, _can_hurt), do: unit.guid == caster.guid

  defp for?(:any, _unit, _caster, _can_hurt), do: true

  # The Creature2 ids the spell's rows aimed at its telegraph targets name: a row whose target
  # prerequisite (`prerequisiteIdTargetApply`) is IsCreature (type 38, Equal) and nothing else. A unit
  # of one is a unit the spell is for, whatever its disposition: a row is aimed at it. Rocket Barrage
  # (36177, "Storm the Gates" 4670) only harms, so it counted foes, and the Murgh huts' script units
  # (17333, Faction2 226, not a foe) were never taken, though its row 74594 is aimed at them
  # (prerequisite 5222: IsCreature 17333) and its Activate row counts them for "destroy murgh huts"
  # (6540, GitHub #1735). Read here and not through `Prerequisite.met?/3`, which leaves IsCreature
  # unchecked but for a few prerequisites (its `@checked_is_creature`).
  defp named_targets(spell4_id) do
    for row <- Store.get_spell4_effects(spell4_id),
        band(Map.get(row, :targetFlags, 0) || 0, @target_telegraph) != 0,
        id = Map.get(row, :prerequisiteIdTargetApply) || 0,
        id > 0,
        creature_id <- named_creatures(id),
        into: MapSet.new(),
        do: creature_id
  end

  @is_creature 38
  @equal 1

  defp named_creatures(prerequisite_id) do
    case Store.get_prerequisite(prerequisite_id) do
      {:ok, row} ->
        conditions =
          for i <- 0..2,
              type = Map.get(row, :"prerequisiteTypeId#{i}") || 0,
              type != 0,
              do:
                {type, Map.get(row, :"prerequisiteComparisonId#{i}"), Map.get(row, :"value#{i}")}

        if conditions != [] and
             Enum.all?(conditions, fn {type, comparison, _} ->
               type == @is_creature and comparison == @equal
             end),
           do: for({_, _, creature_id} <- conditions, do: creature_id),
           else: []

      _ ->
        []
    end
  end

  defp named?(creature_ids, unit), do: MapSet.member?(creature_ids, Map.get(unit, :creature_id))

  @doc """
  Is the caster one of the units a spell's hit areas choose from? Only a player's spell for allies whose target
  mechanic has the flag 0x20, and none with a row that harms telegraph targets (an explosion, a damage field).
  `:always` when the area starts at the caster (Triage's shape begins 1 m before the Medic), `:inside` when it is
  elsewhere (a Warden, a field) and the caster has to stand in it, else `false`. An area for its caster alone
  (`@caster_areas`, Locus of Power) is `:inside`.
  """
  @spec counts_caster(map(), map()) :: :always | :inside | false
  def counts_caster(%{base_spell_id: base}, %{type: :player}) when base in @caster_areas,
    do: :inside

  def counts_caster(%{id: id, base_spell_id: base}, %{type: :player}) do
    with {:ok, %{spell4TargetMechanicId: mechanic_id}} <- Store.get_spell4_base(base),
         {:ok, %{flags: flags} = mechanic} <- Store.get(:spell4_target_mechanics, mechanic_id),
         true <- band(flags, @mechanic_counts_caster) != 0,
         true <- band(flags, @mechanic_allies) != 0 and band(flags, @mechanic_foes) == 0,
         false <- :harm in effect_kinds(id, @target_telegraph, 0) do
      if Map.get(mechanic, :targetType) == @target_type_self, do: :always, else: :inside
    else
      _ -> false
    end
  end

  def counts_caster(_spell4, _caster), do: false

  @doc """
  Is the spell's area for the caster's party alone? Its Spell4Base names a Spell4ValidTargets row with the bit 0x10
  (`@group_targets`) and its area starts at the caster (Spell4TargetMechanics targetType 2).

  What the bit means is the client's (reference): it copies it into its spell record (WildStar64.exe 0x140569179), tests
  it when it checks a cast (0x1403b0960), and refuses a target outside the group with cast result 286,
  TargetNotInSameGroup, "Target must be a group member" (text 418248). Its test spells 42834 and 42835 say "AE Spell
  that only hits Group Members" and "Targeted Spell that only hits group members" (390941, 390942). That code checks the
  one target of a cast; that the server holds the units of an area to the bit is derived. The tooltips of these areas
  say "party members" or "group mates": Reverie, Protection and Empowering Probes, Extricate, Transfusion, Volatile
  Injection, Bloodthirst, Void Pact, Sentinel, Power Link, Emergency Reserves from Tier 4, Explorer's Safe Fall, Bail Out.

  Bail Out moves nobody yet: its row is a RavelSignal, which the server only lists for the client.

  The bit says nothing of a member's pet. That pets are no members here rests on the retail logs, which have none of
  these areas on a pet.

  `false` for:

    * the Warrior's Defense Grid (54475), which has the bit, but whose area is a field of its own (targetType 7). Left
      alone by choice: its text says "allies", and the logs, which have no player outside the group, can't settle it;
    * areas whose text says "party member" or "your group" without the bit (Mental Boon 36562, Cellular Regeneration
      60940, Medispray 35008): they take any ally, as those of Mending Probes ("allies") do;
    * spells cast at one unit (Critical Priority's 79900, Pyrokinetic Flame's 80479): no area chooses their target.

  The caster's telegraph targets are held to it (`Spell.Caster`). Of the spells with the bit and no telegraph only
  Transfusion's is cast (`Spell.Transfusion.eligible/4`).
  """
  @spec for_party?(map()) :: boolean()
  def for_party?(%{base_spell_id: base}) do
    with {:ok, %{spell4ValidTargetId: id, spell4TargetMechanicId: mechanic_id}} when id in @group_targets <-
           Store.get_spell4_base(base),
         {:ok, %{targetType: @target_type_self}} <- Store.get(:spell4_target_mechanics, mechanic_id) do
      true
    else
      _ -> false
    end
  end

  def for_party?(_spell4), do: false

  @doc """
  Is the spell's area one round its caster? It has no Spell4Telegraph row, its target mechanic is the caster itself
  (Spell4TargetMechanics targetType 2), and every row aimed at its telegraph targets (0x4) harms, heals or controls
  them (`@area_effects`): From the Grave 57807, Final Salvo 61169, Meltdown 60796. `false` for a spell with a
  telegraph, also in a phase that has none, and for what would need a rule this module does not have for a
  player's cast:

    * a row of another type, a Proxy above all: "finders" such as False Retreat's return 39252 (100 m) look for one
      unit of the caster's, named by a Spell4Base column that is not extracted (`@aoe_groups`);
    * an AoE target prerequisite (`required_prerequisite/2` reads it for creatures and Magnum's void casing only);
    * a mechanic that counts the caster among the units taken (0x20, `counts_caster/2`).
  """
  @spec starts_at_caster?(map()) :: boolean()
  def starts_at_caster?(%{id: id, base_spell_id: base}) do
    with [] <- Store.get_spell4_telegraphs(id),
         {:ok, %{spell4TargetMechanicId: mechanic_id}} <- Store.get_spell4_base(base),
         {:ok, %{targetType: @target_type_self, flags: flags}} <-
           Store.get(:spell4_target_mechanics, mechanic_id),
         0 <- band(flags, @mechanic_counts_caster),
         nil <- Store.spell4_aoe_target_prerequisite(id) do
      rows =
        Enum.filter(
          Store.get_spell4_effects(id),
          &(band(Map.get(&1, :targetFlags, 0) || 0, @target_telegraph) != 0)
        )

      rows != [] and Enum.all?(rows, &(Map.get(&1, :effectType) in @area_effects))
    else
      _ -> false
    end
  end

  def starts_at_caster?(_spell4), do: false

  @doc """
  Does the count of a circle round the unit the spell was cast at leave that unit out? It does when a row is aimed at
  the primary target and the telegraph together (targetFlags 0x6): the primary target is hit as itself, and the count
  is of the units beside it ("the target and 4 foes": Explosive Ammo 70812, Detonation 81821, Unstable Anomaly 35272;
  Crush 42297). In retail logs such spells reach their count plus one, and almost never more: Crush and Shrapnel Rounds
  43147 show 6 once each, which two casts can do. A spell whose rows are aimed at the telegraph alone (0x4: the Burrow
  Buster Grenade 28564, Restraint's root 54550) takes that unit as one of its count.
  """
  @spec counts_others?(map()) :: boolean()
  def counts_others?(%{id: id}) do
    both = bor(@target_primary, @target_telegraph)
    Enum.any?(Store.get_spell4_effects(id), &(band(Map.get(&1, :targetFlags, 0) || 0, both) == both))
  end

  @doc """
  Is the spell a class pet's heal for its owner? The Geist's from its Tier 4 (55912 to 55916, "gains ... Lifesteal
  and that health is transferred to you") and the Phantoms' (55707 to 55711), which each strike proxies at the pet:
  an area that starts at the pet (`starts_at_caster?/1`), whose telegraph rows are all Heal and whose constraints
  take one unit. The constraints say the closest; the tooltips say whose it is. Only for a pet that heals as its
  owner (`:heals_as`, `Zone.Pets.with_owner_power/2`). The Repairbot's shield (HealShields 70622) has the same
  shape and is cast at the owner already (`Zone.Pets.pet_owner_heal/1`).
  """
  @spec owner_heal?(map(), map()) :: boolean()
  def owner_heal?(%{id: id} = spell4, %{type: :creature, heals_as: %{guid: _}}) do
    match?(%{targetCount: 1}, Store.spell4_aoe_target_constraints(id)) and
      starts_at_caster?(spell4) and
      Enum.all?(
        Store.get_spell4_effects(id),
        &(band(Map.get(&1, :targetFlags, 0) || 0, @target_telegraph) == 0 or
            Map.get(&1, :effectType) == @effect_heal)
      )
  end

  def owner_heal?(_spell4, _caster), do: false

  @doc """
  Is the spell one hit of a chain that "bounces between foes"? A Proxy row of its own casts a second spell at a
  telegraph target, and a Proxy row of that spell casts the first one back at a telegraph target: Chain Lightning
  (70410 and 80424; the weapon rune's 81816 and 81818) and the healers' Rejuvenating Bonds (81906 and 81909).
  The unit it hit is its primary target, and the next is another one (`:excluded_from_circle` in `select/4`'s cast).
  """
  @spec chain?(map()) :: boolean()
  def chain?(%{id: id}),
    do: id |> area_proxies() |> Enum.any?(&(&1 != id and id in area_proxies(&1)))

  def chain?(_spell4), do: false

  # The Spell4 ids a spell's Proxy rows aimed at its telegraph targets alone cast.
  defp area_proxies(spell4_id) do
    for row <- Store.get_spell4_effects(spell4_id),
        Map.get(row, :effectType) == @effect_proxy,
        Map.get(row, :targetFlags) == @target_telegraph,
        proxied = Map.get(row, :dataBits00) || 0,
        proxied > 0,
        do: proxied
  end

  @doc """
  `units` in a `targetSelection`'s order (Spell.CodeEnumAOESelectionType): Closest (1) and
  None (0, and any other value) nearest to `origin` first, Furthest (2) farthest first, Random
  (3) shuffled, LowestAbsoluteHealth (4) least health first, MissingMostHealth (5) most health
  missing first. Ties go to the nearer unit, then the lower guid.
  """
  @spec order([map()], non_neg_integer(), {number(), number(), number()}) :: [map()]
  def order(units, @random, _origin), do: Enum.shuffle(units)

  def order(units, selection, origin) do
    Enum.sort_by(units, fn u ->
      d = Telegraph.distance(origin, u.position)
      health = Map.get(u, :health) || 0

      case selection do
        @furthest -> {-d, u.guid}
        @lowest_absolute_health -> {health, d, u.guid}
        @missing_most_health -> {-((Map.get(u, :max_health) || health) - health), d, u.guid}
        _closest_or_none -> {d, u.guid}
      end
    end)
  end

  @doc """
  Whom a spell's AoE limit counts: `:foes` when its rows aimed at telegraph targets (and the
  rows aimed at the primary target of the spells they proxy) only harm, `:allies` when they only
  heal, else by its base's target mechanic flags (0x10 foes, 0x8 allies), else `:any`. A spell of
  `@aoe_groups` is for the units of its group (their factions or creatures), one of `@caster_areas` for
  its caster (`:caster`).
  """
  @spec disposition(map()) :: disposition()
  def disposition(%{id: id}) when is_map_key(@aoe_groups, id),
    do: {:group, aoe_factions(id), aoe_creatures(id)}

  def disposition(%{base_spell_id: base}) when base in @caster_areas, do: :caster

  def disposition(spell4) do
    case effect_kinds(spell4.id, @target_telegraph, 0) do
      [:harm] -> :foes
      [:heal] -> :allies
      _ -> mechanic_disposition(spell4)
    end
  end

  # A snowball is for the Lopp Vandals and for the players who have the snowballs' bar themselves, so for nobody beyond the
  # forts and no bystander, bot or pet; and not for a player one knocked down a moment ago (`Spell.DiminishingReturns.rests/0`).
  # Our choice: docs/design/designed-values.md, "Snow Man's Land".
  defp plays?(@snowball, %{type: :player} = unit),
    do: @snow_fort in (Map.get(unit, :auras) || []) and @snowball not in (Map.get(unit, :cc_rests) || [])

  defp plays?(@snowball, unit), do: Map.get(unit, :creature_id) in aoe_creatures(@snowball)
  defp plays?(_spell4_id, _unit), do: true

  @doc """
  Is `unit` in the AoE TargetGroup of Spell4 `spell4_id` (`@aoe_groups`), and one the spell takes? No for a spell without a
  group.
  """
  @spec in_group?(non_neg_integer() | nil, map()) :: boolean()
  def in_group?(spell4_id, unit) when is_map_key(@aoe_groups, spell4_id),
    do: for?(disposition(%{id: spell4_id}), unit, nil, nil) and plays?(spell4_id, unit)

  def in_group?(_spell4_id, _unit), do: false

  @doc "The Faction2 ids of the AoE TargetGroup of Spell4 `spell4_id` (`@aoe_groups`); `[]` for any other."
  @spec aoe_factions(non_neg_integer()) :: [non_neg_integer()]
  def aoe_factions(spell4_id), do: group_ids(spell4_id, 3)

  @doc "The Creature2 ids of the AoE TargetGroup of Spell4 `spell4_id` (`@aoe_groups`); `[]` for any other."
  @spec aoe_creatures(non_neg_integer()) :: [non_neg_integer()]
  def aoe_creatures(spell4_id), do: group_ids(spell4_id, 1)

  defp group_ids(spell4_id, type),
    do: @aoe_groups |> Map.get(spell4_id, 0) |> members(type, @group_depth) |> Enum.uniq()

  # The ids of a TargetGroup that are of `type` (1 creatures, 3 factions), through the groups of groups (11).
  defp members(_group_id, _type, depth) when depth < 0, do: []

  defp members(group_id, type, depth) do
    case Store.get_target_group(group_id) do
      {:ok, group} ->
        ids = for i <- 0..6, id = Map.get(group, :"data#{i}") || 0, id > 0, do: id

        case Map.get(group, :type) do
          ^type -> ids
          11 -> Enum.flat_map(ids, &members(&1, type, depth - 1))
          _ -> []
        end

      :error ->
        []
    end
  end

  defp telegraph_effect?(%{id: id}, types) do
    id
    |> Store.get_spell4_effects()
    |> Enum.any?(
      &(Map.get(&1, :effectType) in types and
          band(Map.get(&1, :targetFlags, 0) || 0, @target_telegraph) != 0)
    )
  end

  defp effect_kinds(_spell4_id, _flags, depth) when depth > @proxy_depth, do: []

  defp effect_kinds(spell4_id, flags, depth) do
    spell4_id
    |> Store.get_spell4_effects()
    |> Enum.filter(&(band(Map.get(&1, :targetFlags, 0) || 0, flags) != 0))
    |> Enum.flat_map(fn effect ->
      case Map.get(effect, :effectType) do
        type when type in @harm_effects -> [:harm]
        type when type in @heal_effects -> [:heal]
        @effect_proxy -> proxy_kinds(effect, depth + 1)
        _ -> []
      end
    end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  # A Proxy row that only casts a spell each tick (dataBits01, no dataBits00) and whose spell puts a buff on an ally:
  # its target mechanic is for allies, and its rows are property modifiers and procs aimed at its primary target, at
  # least one of them a modifier. Such a row neither harms nor heals, so the area is for whom its own mechanic says:
  # the friendly field of Field Probes (41404, 60454 to 60460) gives Beacon to allies. Read from dataBits00 it was
  # Spell4 0, whose rows harm, and the field took foes. Other ticks (signals, pushes, a proc alone) are read as before.
  defp ally_buff?(ticked) do
    with {:ok, spell4} <- Store.get(:spells, ticked),
         :allies <- mechanic_disposition(spell4) do
      rows = Store.get_spell4_effects(ticked)

      Enum.any?(rows, &(Map.get(&1, :effectType) == @effect_property_modifier)) and
        Enum.all?(rows, fn row ->
          Map.get(row, :effectType) in [@effect_property_modifier, @effect_proc] and
            Map.get(row, :targetFlags) == @target_primary
        end)
    else
      _ -> false
    end
  end

  # A general rule: an area may name its heal only as the spell each tick casts (dataBits01, with a tickTime and
  # no dataBits00). Read by dataBits00 alone such a row led to Spell4 0, whose rows harm, so the area took foes.
  # In the client's tables it changes 62 spells, and the target mechanic of every one says allies: Rejuvenator's
  # fields (40664, 60378-60385), Field Probes' at tier 8 (60461), the Dawngrazer heal auras, 30791, 57412, 60923
  # and 61234. For buff-only ticks below tier 8 the field's own mechanic decides.
  defp proxy_kinds(effect, depth) do
    # (0 for a row that names no spell to cast once: spell 0, whose rows harm)
    once = ProxyRow.spell(effect)
    ticked = Map.get(effect, :dataBits01) || 0

    if once == 0 and ticked > 0 and (Map.get(effect, :tickTime) || 0) > 0 do
      cond do
        ally_buff?(ticked) -> []
        effect_kinds(ticked, @target_primary, depth) == [:heal] -> [:heal]
        true -> effect_kinds(once, @target_primary, depth)
      end
    else
      effect_kinds(once, @target_primary, depth)
    end
  end

  @doc "Whom a spell's target mechanic flags say it is for: 0x10 foes, else 0x8 allies, else `:any`."
  @spec mechanic_disposition(map()) :: :foes | :allies | :any
  def mechanic_disposition(%{base_spell_id: base}) do
    with {:ok, %{spell4TargetMechanicId: id}} <- Store.get_spell4_base(base),
         {:ok, %{flags: flags}} <- Store.get(:spell4_target_mechanics, id) do
      cond do
        band(flags, @mechanic_foes) != 0 -> :foes
        band(flags, @mechanic_allies) != 0 -> :allies
        true -> :any
      end
    else
      _ -> :any
    end
  end

  def mechanic_disposition(_spell4), do: :any

  # Distances are measured from the cast's point, else from the caster.
  defp origin(%{ground_position: {_, _, _} = point}, _caster), do: point
  defp origin(_cast, caster), do: caster.position

  # Within `min`..`max` of the point, plus the unit's hit radius.
  defp within?(point, unit, min, max) do
    d = Telegraph.distance(point, unit.position)
    d >= min and d <= max + (Map.get(unit, :hit_radius) || 1.0)
  end

  defp in_arc?(_point, _unit, _caster, angle) when angle >= 360, do: true

  defp in_arc?(point, unit, caster, angle) do
    yaw =
      case Map.get(caster, :rotation) do
        {yaw, _, _} when is_number(yaw) -> yaw
        _ -> 0.0
      end

    off = Telegraph.angle_to(point, unit.position) - yaw
    abs(:math.atan2(:math.sin(off), :math.cos(off))) * 180 / :math.pi() <= angle / 2
  end

  defp units_near(world, position, radius) do
    case Map.get(world, :units_near) do
      fun when is_function(fun, 2) -> fun.(position, radius)
      _ -> []
    end
  end

  # The units near `position` that `keep?` takes. `keep?` reads only a unit's guid, position, hit
  # radius, field-unit flag and whom it is there for, so a world with `units_near_where` (the zone's) answers it before
  # building each unit whole; otherwise `units_near` filtered, the same units in the same order.
  defp units_near(world, position, radius, keep?) do
    case Map.get(world, :units_near_where) do
      fun when is_function(fun, 3) -> fun.(position, radius, keep?)
      _ -> world |> units_near(position, radius) |> Enum.filter(keep?)
    end
  end
end
