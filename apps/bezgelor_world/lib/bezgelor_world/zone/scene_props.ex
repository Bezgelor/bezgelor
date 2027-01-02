defmodule BezgelorWorld.Zone.SceneProps do
  @moduledoc """
  Scene props: creatures a quest scene shows as part of the scenery - the
  Stormwing Striker projected by Skywatch's Holographic Data Transmitter, the
  dead and the prisoners of a scene - that are units in the data but not
  combatants.

  What marks them (client tables; derived):

    * Creature2 `prerequisiteIdVisibility`: shown only for a quest state, a
      scene (`Zone.CreatureCombat.scene_creature?/1`);
    * Creature2 `uiFlags` with all of 0xAF, the display flags of the object
      archetype (6,934 of the 7,599 creatures with 0xAF are archetype 29
      "object"; 0x20 is "no nameplate", `Unit:ShouldShowNamePlate`); the
      Holographic Data Transmitter has 0xAF, a fighting Stormwing Striker
      (Creature2 23953) has 0;
    * an archetype other than 29 (objects are props already), or archetype 29 on a row of
      creation type 0, an ordinary unit that only has the object's archetype (see `object?/2`);
    * nothing to use: no activate spell or activate text, no activation flags,
      no interaction context, no quest given or received, no trainer, station,
      taxi, archive unlock, path mission link (`pathMissionIdSoldier`,
      datacube, experiment), and not a path mission unit at all
      (`BezgelorData.Paths.path_unit?/1`: beacons, holdout units, scan
      targets, resource nodes). This rule does not pick a unit the player uses
      or scans (2026-10-14: the first rule also caught prisoners and corpses that
      quests activate, and a scan target).

  9 creatures with 24 captured spawns matched the first rule: the Striker, Deceased
  Deadstars, Cartel outlaws, Megadroids, a Dak-Buun Relic, a Mysterious Apparition. The
  archetype 29 creation type 0 clause (#1578) adds 10 more with 42 captured spawns: the
  Chua Datacenter Interface, three Grim Slave Pen fence walls, an Auroria forge door, an
  Augmentor, a Celestion Science Bot and three Drusera Apparitions. One more is named one by one (`@listed`).

  What the server does with one (designed; docs/design/designed-values.md,
  Combat: creatures): it is not attackable (`BezgelorWorld.Spell.Unit.attackable?/1`
  is false, so it never aggroes, fights back or takes damage) and it is sent at
  its captured height (`spawn_def.keep_height`: ServerEntityCreate's explicit
  state, without the Walk state bit 0x100 that makes the client lower a unit
  onto the terrain - the Striker was captured 1.6 m above the transmitter's
  base, on the projector, and was drawn sunk into the device). Its faction is
  the captured one: retail sent it (NexusForever capture: Faction1/2 278).

  Six captured holograms of the Caretaker keep their height for the same reason and are otherwise ordinary units
  (`hologram?/2`, by model row): the bust near each console of Exo-Lab 14 was captured 0.5 m over its disc and was
  drawn half in it. The rule leaves out captured ones with another model row, 26203 in Exo-Lab A37 among them.
  """

  alias BezgelorData.Store

  @object_archetype 29
  @object_ui_flags 0xAF
  # Creature2ModelInfo of the six captured holograms that keep their height: 4576 (23836), 4745 (26213), 4746 (23479,
  # 23582, 23583, 26214). Other units have these rows too: 42570, a Falkrin hologram, has 4745.
  @hologram_models [4576, 4745, 4746]

  # Scene props the rule misses, because their row has no visibility prerequisite (designed, #2284): the Ikthian
  # Abductor Ship over each Protostar Employee of Abduction Junction (8842), a hostile object without a nameplate or
  # a selection that area attacks hit. Without the prerequisite the rule would take 173 spawned creatures.
  @listed MapSet.new([26_136])

  @interaction_fields [
                        :spell4IdActivate00,
                        :spell4IdActivate01,
                        :spell4IdActivate02,
                        :spell4IdActivate03,
                        :localizedTextIdActivateSpellText,
                        :activationFlags,
                        :genericStringGroupsIdInteractContext,
                        :pathMissionIdSoldier,
                        :datacubeId,
                        :pathScientistExperimentationId,
                        :tradeSkillIdStation,
                        :trainerClassIdMask,
                        :taxiNodeId,
                        :archiveArticleIdInteractUnlock
                      ] ++
                        for(
                          i <- 0..24,
                          do: String.to_atom("questIdGiven" <> String.pad_leading("#{i}", 2, "0"))
                        ) ++
                        for(
                          i <- 0..24,
                          do:
                            String.to_atom("questIdReceive" <> String.pad_leading("#{i}", 2, "0"))
                        )

  @doc "Is Creature2 `creature_id` a scene prop (see the moduledoc), by the rule or by name?"
  @spec scene_prop?(non_neg_integer() | nil) :: boolean()
  def scene_prop?(creature_id) when is_integer(creature_id) do
    MapSet.member?(@listed, creature_id) or by_rule?(creature_id)
  end

  def scene_prop?(_creature_id), do: false

  defp by_rule?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, row} -> row_scene_prop?(row) and not BezgelorData.Paths.path_unit?(creature_id)
      _ -> false
    end
  rescue
    ArgumentError -> false
  end

  @doc "The rule on a Creature2 row (atom keys, as the data store holds it), without the path unit check."
  @spec row_scene_prop?(map()) :: boolean()
  def row_scene_prop?(row) do
    visibility = Map.get(row, :prerequisiteIdVisibility, 0) || 0
    ui_flags = Map.get(row, :uiFlags, 0) || 0
    archetype = Map.get(row, :creature2ArcheTypeId, 0) || 0

    visibility != 0 and Bitwise.band(ui_flags, @object_ui_flags) == @object_ui_flags and
      not object?(row, archetype) and not interactive?(row)
  end

  # An object archetype (29) is a prop already when the row is an object too (CreationTypeEnum
  # not 0). 106 rows have archetype 29 and CreationTypeEnum 0, an ordinary unit that fights:
  # 13 of them are spawned (45 spawns) and pass the rest of the rule; 10 (42 spawns) become props,
  # among them the Chua Datacenter Interface, a Chua figure beside each datacenter of Disturbing
  # Data (#1578: players hit it, it dropped loot and fought back). The three Eldan floor pod
  # spawners of 4987 are path scan units and stay as they are. Designed.
  defp object?(row, archetype) do
    archetype == @object_archetype and (Map.get(row, :CreationTypeEnum, 0) || 0) != 0
  end

  @doc "Does the Creature2 row give the unit something to use (see the moduledoc)?"
  @spec interactive?(map()) :: boolean()
  def interactive?(row),
    do: Enum.any?(@interaction_fields, &((Map.get(row, &1) || 0) not in [0, 0.0]))

  # The units of an Explorer path event (designed, 2026-12-02): the Northern Wilds and Whitevale
  # avalanches ("Avalanche - Northern Wilds - Explorer Event", 12 spawns; "... - Whitevale -
  # Tract 4 - Explorer Event", 8) are shown only while their event runs, and this server runs
  # no Explorer events: spawned, they sat as never-ending avalanches whose sound drowned the
  # Landing Site's music and ambience (player report). No server code uses them.
  @unrun_event ~r/\bexplorer event\b/i

  @doc "Is Creature2 `creature_id` a unit of an event the server doesn't run (not spawned)?"
  @spec unrun_event?(non_neg_integer() | nil) :: boolean()
  def unrun_event?(creature_id) when is_integer(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, row} -> Regex.match?(@unrun_event, Map.get(row, :description) || "")
      _ -> false
    end
  rescue
    ArgumentError -> false
  end

  def unrun_event?(_creature_id), do: false

  # Corpses (designed, 2026-12-02): a "Fallen Soldier - Northern Wilds - Flavor NPC" lying dead
  # aggroed and attacked a player. The client draws a unit dead from its creation when its Creature2
  # `uiFlags` has 0x100 (#1531): ServerEntityCreate (WildStar64 0x140456960) copies the row's flag
  # words onto the unit (0x140458a40: flags +0x24, uiFlags +0x28) and, with 0x100 in the second,
  # sets the corpse flag (+0x1348) and Health 0, whatever health the create carries; the animation
  # update (0x14046cdc0) then plays the death sequence. Only ServerUnitFlags (0x0889) without the bit
  # stands it up. 345 spawned creatures (1,995 spawns) have it, among them Lieutenant Jareus
  # (25031), a body players examine, who aggroed Exiles and fought lying down. The designers' own
  # Creature2 descriptions mark corpses too: a corpse word in the name part ("[CORPSE] Rusthorn Runner", "Dead
  # Falkrin", "Fallen Trooper Corpse") and a flavor, corpse, prop or quest object label ("Flavor
  # NPC", "Flavor Corpse", "spawns ... as prop", "Quest Object"). 130 spawned creatures match
  # (1,011 spawns), 72 of them not objects (736 spawns): they could aggro.
  #
  # A plain corpse word (corpse, dead, deceased, remains, carcass, cadaver, body, slain) in that
  # name part or in the name players see is enough (2026-12-02): "Dead Crash Survivor - Northern
  # Wilds - Human" (the Landing Site's Dead Crash Victims) has no label and fought back when hit,
  # and "Murgh Smasher Corpse" and "Slain Herdsman" say so only in their shown names. 69 more
  # spawned creatures (409 spawns), every one a corpse or an object. "Fallen" still needs the
  # label: it names live units too ("Fallen Sigil of Pain - Invisible Unit").
  @corpse_word ~r/\b(corpses?|dead|bod(y|ies)|slain|deceased|remains|carcass|cadavers?)\b/i
  # Creature2 uiFlags: the client creates the unit as a corpse (see above).
  @drawn_dead 0x100
  @fallen ~r/\bfallen\b/i
  @corpse_label ~r/flavor|corpse|\bprop\b|quest object/i

  @doc "Does the Creature2 row mark or describe a corpse (see the comment above)?"
  @spec row_corpse?(map()) :: boolean()
  def row_corpse?(row) do
    description = Map.get(row, :description) || ""
    head = description |> String.split(" - ", parts: 2) |> hd()
    shown = BezgelorData.Names.text(Map.get(row, :localizedTextIdName)) || ""

    Bitwise.band(Map.get(row, :uiFlags) || 0, @drawn_dead) != 0 or
      Regex.match?(@corpse_word, head) or Regex.match?(@corpse_word, shown) or
      (Regex.match?(@fallen, head) and Regex.match?(@corpse_label, description))
  end

  # The designed passive list (docs/design/designed-values.md, Combat: creatures): units that
  # are drawn as something that does not fight, found by reading the captured spawns whose
  # appearance resolves to an attacking model (and the reports about them). They never aggro,
  # chase or swing, scripted spawns excepted (`Zone.CreatureCombat.combatant?/1`); they can
  # still be hit, used and killed. The client tables mark none of this.
  @passive MapSet.new(
             # Lying dead or fallen. Everstar Grove: the Firestorm Scouts of Bloodbloom Vale
             # (flavor and bee-stung), a dawngrazer, the alchemists a quest searches.
             [29_903, 46_163, 30_172, 28_959, 50_876] ++
               # Corpses and "dead" flavor units elsewhere.
               [17_250, 19_654, 19_721, 19_760, 23_498, 25_805, 26_656, 26_657, 26_658, 26_910] ++
               [27_059, 27_061, 33_600, 33_601, 33_603, 33_604, 39_905, 46_898, 46_899, 47_085] ++
               [48_406, 50_513, 50_564, 50_951, 52_229, 52_230, 64_827] ++
               [59_948, 59_949, 59_951, 59_952, 59_980, 59_981, 59_982, 59_983, 59_984] ++
               # The Wounded Galehorn Steers of Crosswind Fields, lying on the ground: a player heals them in the
               # challenge Frantic Field Medicine (112). Hit by an area ability, one got up and fought (#4513).
               [35_850] ++
               # Eggs.
               [17_696, 18_750, 28_317, 31_434, 47_656, 48_614] ++
               # Target dummies and holographic targets.
               [21_995, 30_006, 34_600, 40_528, 65_803, 65_805, 65_806, 75_108] ++
               # Holograms and projections.
               [28_198, 29_017, 29_056, 29_057, 29_822, 34_039, 34_040, 34_041, 34_042, 34_043] ++
               [34_044, 47_672, 52_363, 52_369, 52_370, 56_967] ++
               # Things: parked bikes and a speeder, a war drum, a bloom and a gland to destroy,
               # an ore deposit, inactive power map visuals, a spark effect, a lava field, a caged captive.
               [30_872, 32_881, 37_926, 48_894, 49_984, 51_190, 52_037, 52_988] ++
               [60_004, 60_005, 60_026, 60_027, 60_207, 60_217] ++
               # Armed civilians of one side that would count as guards (issue 1015): field medics,
               # a pub patron, a receptionist, a builder, scientists and researchers, an event's speaker.
               [31_299, 40_627, 42_178, 45_563, 45_582, 52_474, 60_260, 60_261, 62_448, 63_324]
           )

  @doc "Is Creature2 `creature_id` on the designed passive list?"
  @spec passive?(non_neg_integer() | nil) :: boolean()
  def passive?(creature_id), do: MapSet.member?(@passive, creature_id)

  @doc "The designed passive list."
  @spec passive_ids() :: [non_neg_integer()]
  def passive_ids, do: MapSet.to_list(@passive)

  # The Ultraform vulcarrions that fly their rounds over Grimvault and Blighthaven, five times their
  # size: two Ultraform Reapers and the Ultraform Swooper, 97 captured spawns, every one on a patrol path. Their
  # Creature2 flags have bit 0, with which the client refuses a unit as a target, so an area attack hit what
  # nobody could select (GitHub #2722). The bit alone does not say it: bosses a quest wants killed have it too.
  # Kill steps name the three beside others that fight, so no step needs them (scene_flyers_test.exs).
  # And two the client's tables call flavor, with the same flags and a path in the air, that nothing names:
  # the Aloft Broadwing over Wilderrun (58290, 1 spawn) and the Dominion Warblimps over Whitevale (34612, 3).
  @flyers [58_265, 58_281, 62_825, 58_290, 34_612]

  @doc "The creatures that only fly over: never attackable."
  @spec flyers() :: [pos_integer()]
  def flyers, do: @flyers

  @doc """
  A spawn definition marked by its creature: a scene prop (`scene_prop`, `keep_height`: never
  attackable, never aggroes), a corpse with nothing to use likewise but lowered onto the ground
  as before (`scene_prop` only), one of the `flyers/0` likewise (`scene_prop` only), a corpse a quest uses (`corpse`: it never starts a fight,
  `Zone.CreatureCombat.aggro_target/3`, and stays usable), and a hologram `hologram?/2` picks (`keep_height` only).
  A thing taken by touch (`Zone.SpeedPads.pickup?/1`) is marked as a scene prop is: a Pure Loftite Crystal hangs in
  the air and is no target.
  """
  @spec mark(map(), non_neg_integer() | nil) :: map()
  def mark(spawn_def, creature_id) do
    case classify(creature_id) do
      :scene_prop -> spawn_def |> Map.put(:scene_prop, true) |> Map.put(:keep_height, true)
      # Not `keep_height` (2026-12-03): a corpse's captured height is not where the client drew
      # it. Sent at that height, a Dead Crash Victim floated about 1 m above the ground (tester
      # report); the Walk state lowers it onto the ground, as it did when it was a creature.
      :corpse_prop ->
        Map.put(spawn_def, :scene_prop, true)

      :flyer ->
        Map.put(spawn_def, :scene_prop, true)

      :corpse ->
        Map.put(spawn_def, :corpse, true)

      nil ->
        if hologram?(spawn_def, creature_id),
          do: Map.put(spawn_def, :keep_height, true),
          else: spawn_def
    end
  end

  # A hologram of the Caretaker at the height it was captured at. Not a designed spawn: its height is mostly a map
  # marker's, not a captured one (an entry can say `keep_height` itself, `designed_scenery.json`). Nor an
  # object with one of these model rows: the Auxiliary Control Terminals of Star-Comm Basin (59472).
  defp hologram?(%{designed: true}, _creature_id), do: false

  defp hologram?(_spawn_def, creature_id) when is_integer(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, row} ->
        Map.get(row, :creature2ModelInfoId) in @hologram_models and
          Map.get(row, :creature2ArcheTypeId) != @object_archetype

      _ ->
        false
    end
  rescue
    ArgumentError -> false
  end

  defp hologram?(_spawn_def, _creature_id), do: false

  defp classify(creature_id) when creature_id in @flyers, do: :flyer

  defp classify(creature_id) when is_integer(creature_id) do
    with {:ok, row} <- Store.get_creature_full(creature_id) do
      path_unit? = BezgelorData.Paths.path_unit?(creature_id)

      # A corpse some quest asks players to kill stays a creature (BezgelorWorld.Faction.kill_target?/1).
      corpse? = row_corpse?(row) and not BezgelorWorld.Faction.kill_target?(creature_id)

      cond do
        MapSet.member?(@listed, creature_id) -> :scene_prop
        row_scene_prop?(row) and not path_unit? -> :scene_prop
        BezgelorWorld.Zone.SpeedPads.pickup?(creature_id) -> :scene_prop
        corpse? and (interactive?(row) or path_unit?) -> :corpse
        corpse? -> :corpse_prop
        true -> nil
      end
    else
      _ -> nil
    end
  rescue
    ArgumentError -> nil
  end

  defp classify(_creature_id), do: nil
end
