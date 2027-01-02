defmodule BezgelorWorld.Quest.ZoneAbilities do
  @moduledoc """
  Quest abilities a zone calls for: objectives done with a spell that no client table gives the
  player, linked by `tools/quest_zone_abilities.py` (its docstring has the rule) into
  `apps/bezgelor_data/priv/data/quest_zone_abilities.json`. One across all quests: "Call a
  Greenbough Guardian in Point Firestorm to destroy Firestorm Flingatron catapults" (Greenbough
  Guardian 6672, QuestObjective 10392) with Spell4 34493 "Call of the Guardian", whose cast
  prerequisite is InSubZone Point Firestorm and whose only effect is a RavelSignal.

  `BezgelorWorld.Quest.Abilities` puts the spell on the quest tracker for the objective while it
  is unfinished, but for a spell of a quest form's own bar (`Abilities.on_the_forms_bar?/1`). A cast is for the nearest of the objective's units within `radius/1` of the
  player that they have not used up (`BezgelorWorld.Zone.Instance`): a press with none in reach is
  refused before the cast bar runs, and a cast that goes off uses that unit, or hands it to the
  spell's script (`BezgelorWorld.Scripts.CallOfTheGuardian`: the guardian smashes it, and the use
  counts when the smash lands). Designed, docs/design/designed-values.md, "Quest abilities".
  A spell of `anywhere?/1` is the exception: its press is not refused for reach, and its script alone picks the units.

  A spell whose cast group is the objective's own TargetGroup is linked too: "Round up some
  Rowsdowers" (Rowsdower at Stake 7000, QuestObjective 12751) with Spell4 36312 "Rowsdower
  Roundup", the only way an Exile can do that step (the one Rowsdower the client lets be used is
  Dominion-only). Its own Activate effect uses the Rowsdower it is cast at, so that unit is the
  cast's (`Zone.Instance.spell_cast_hooks/4`).

  Links no rule of the tool finds are designed here (`@designed`) and added to the file's: "Feed
  Famished Farmers at the Bingberry Distillery" (Vital Harvest 6215, QuestObjective 9447) with
  Spell4 32541 "bingberry toss", and the two Shade's Eve effigy quests with Spell4 72901 "Throw Torch".

  A step that asks for the use of a unit and has such an ability is done with it alone: a kill of the unit
  counts nothing (`BezgelorWorld.Quest.ObjectiveRules.tool_only?/1`, GitHub #923; "Implant Tracking Chips",
  Conservation Efforts 5881, was done by killing the animals). The ability is no item. It comes from the quest
  log, so nobody can lose or destroy it, it needs no bag space or action bar slot, and a player who took the
  quest long ago or logs in again has it as well.
  """

  require Logger

  @file_name "quest_zone_abilities.json"
  # A link whose objective unit wears no ring (none so far): the reach the first version used.
  @default_radius 25.0

  # Links no client-table rule finds, our choice (docs/design/designed-values.md, "Quest abilities"):
  # objective id => {spell4 id, reach in metres}. A file link for the same objective wins (the tool's
  # twelfth rule finds two of these by itself, 9447 and 13944, with the same spell and reach).
  #
  # "Feed Famished Farmers at the Bingberry Distillery" (Vital Harvest 6215, 9447: ActivateEntity,
  # data 0, TargetGroup 3279 = Famished Farmer 27490, 27491) names units with nothing to press.
  # Spell4 32541 "Q6215 - bingberry toss" (a player tooltip, granted by no table, effects a
  # RavelSignal and type 107, so the tool's zone rule does not take it) has the two farmers as its
  # cast group (TargetGroup 3059); the tool's cast-group rule takes SucceedCSI objectives only.
  # Reach: the spell's targetMaxRange, 5 m.
  #
  # "Use the Fire Extinguisher to extinguish fires on burning citizens and burning buildings" (Fire Brigade
  # 4757, 6619: TargetGroup 2074, citizens 20404 and 20405 with nothing to press; report 1985). Spell4 26731
  # "Q4757 - Extinguishing Fire" is granted by no table. Reach 10 m: ours (the spell's own range is 35 m).
  #
  # "Scan personnel inside the Gold Legion Listening Post" (Outing the Mole 7658, 13944: ActivateEntity,
  # data 37723, the Fort Communications Specialist, no activate spell) had nothing to scan with (report
  # 1979). Spell4 40662 "Q7658 - Reading Vitals - Quest Spell" is granted by no table, and its rows apply
  # to creature 37723 only. Reach: its targetMaxRange, 10 m. The scan does not use its unit up (`@aimed`):
  # the quest's hidden step 13958 kills the same creature (`Quest.Foes` turns it hostile to the holder),
  # so a scanned specialist must stay in view.
  #
  # "An All-Consuming Passion" (Exile 8806, Dominion 8818, Whitevale; GitHub #969): "Play the holorecording to lure
  # the Dazed Mutation back to Varill Goldwood / Fezar" (SucceedCSI 15812 / 15825, `data` the Dazed Mutation 56731 /
  # 46429, neither with an activate spell). Spell4 45251 / 45342 "Play Message - Whitevale T3 - Q8806 / Q8818" (name
  # "Play Recording", Spell4Base 29316 / 29388, zone Whitevale, one RavelSignal effect) is tagged with the quest and
  # granted by no table. The cast counts for the Dazed Mutation within reach and sends it off (`spends_unit?/1`: it
  # leaves the player's view, as if it had gone to its mate). Reach: 25 m, ours (the spell has no range of its own).
  #
  # "Use the targeting flare to mark Stormwing Catapults for artillery strikes" (In Our Sights 4675, Galeras; GitHub
  # #1789: ActivateTargetGroupChecklist 7032, TargetGroup 2347 = the catapults 17076, 17406-17408 and 18478, none with
  # an activate spell). The quest pushes the virtual item 188 "Range Marker", and its spell is Spell4 26606 "Q4675 -
  # Marking for Artillery" (2 s, 35 m, a ground target), granted by no table: its Proxy casts 38383 "Q4675 Activating",
  # an Activate whose cast group (TargetGroup 1668) is the same five catapults. Reach: 26606's targetMaxRange, 35 m. A
  # marked catapult only takes the mark (`@aimed`): it stays in the player's view and counts once.
  #
  # "Use Gambler's Glue to slow Ric Longchanks" (You Can Run... 5257, 7722) has no unit activation.
  # Its spell (29062) is granted by no table. Both the objective and the spell's cast group name
  # only Ric (21646). Reach is the spell's targetMaxRange. The cast does not use Ric up.
  # Watcher's Warning (6629) supplies the horn as VirtualItem 836. Spell4 34573 has a 12 m
  # reach and proxies 35377, whose QuestAdvanceObjective row names the awakening step.
  # "Use the Cleansing Torch on Surface Corruption in Sister's Watch" (Encroaching Corruption 7782, Wilderrun;
  # GitHub #1959: QuestObjective 13987, ActivateTargetGroupChecklist on TargetGroup 4906 = Surface Corruption
  # 39082, which has no activate spell). Taking the Cleansing Torch (40239, the step before) gives nothing to
  # use; Spell4 41170 "Cleansing Fireball - Q7782" (0.6 s, 20 m) is granted by no table, and its one row is an
  # Activate on its target 1.9 s after the cast, so the corruption it is cast at is the cast's. Reach: its
  # targetMaxRange, 20 m.
  # "Demonstrate proper weapon skills to the XAS Researchers" (Training the XAS 4621, QuestObjective 6342:
  # ActivateEntity, data 0, count 5, TargetGroup 1624 = XAS Researcher 16950, 16951, no activate spell, gossip or
  # prompt; GitHub #966). The demonstrations are the three buttons of ActionBarShortcutSet 131 (`Zone.StepBars`):
  # 26541 Cleaning, 26542 Loading, 26543 Aiming, each a RavelSignal to retail's script, range 10 m. Any of them
  # cast at a researcher counts that researcher (`@alike`); the tracker's button is Cleaning. Reach: their
  # targetMaxRange, 10 m. A researcher is not used up (`@aimed`): it stays in view and counts once.
  # "Use Radu's illusions on the Captured Crimson Airman" (Show and Tell 4766, QuestObjective 6583: ActivateEntity,
  # data 0, TargetGroup 6361 = the Captured Crimson Airman 17621, no activate spell). The objective asks the player to
  # learn the airman's greatest fear with the illusions; here the Threaten With Buzzbing button (Spell4 26720) cast
  # at him is the one that counts, and the three other illusions are only cast. The spell has no range of its own
  # (min and max range 0), so the reach is ours: the 20 m the illusions' bar is shown within (`Zone.StepBars`).
  # The airman is not used up (`@aimed`).
  #
  # Winterfest's four city dailies (Quest2 10414-10448; W5): their steps name units no client table gives the
  # player a way to use.
  #
  # Consumerism Converts (10416 Illium / 10417 Thayd, QuestObjective 21095 / 21096: ActivateEntity, data
  # 72383, TargetGroup 14184 = the Vigilant Proselytizer 72248 / 14193 = the Concerned Wood Watcher 72257,
  # count 6, flag 0x4). The `data` is Spell4 72383 "SE14 - Illium - Rotten Egg Toss - Q9591", another quest's
  # spell, and no table grants any spell to convert the proselytizer with. Spell4 83225 / 83244 "WF14 - Illium
  # / Thayd - Call Educational Hologram - Q10416 / Q10417" is tagged with the quest, is granted by no table
  # (no item, creature, action bar set or Proxy effect of another spell names it) and summons the Educational
  # Hologram (Creature2 72252 / 72259, a SummonCreature row of 7000 ms), whose own Proxy (83227 / 83245)
  # advances the quest. Reach: its targetMaxRange, 20 m.
  #
  # Rising Returns (10418 Illium / 10432 Thayd, QuestObjective 21097 / 21115: ActivateEntity, data 0,
  # TargetGroup 14202 = the Illium Failed Delivery 72269 / 14208 = Thayd's 72283, count 8, flag 0x4). Spell4
  # 83263 "Q10418/Q10419 - WF14 - Package Collection" is tagged with the quest, granted by no table and its
  # QuestAdvanceObjective rows advance both quests' steps. Reach: its targetMaxRange, 20 m.
  #
  # Plushie Panic (10414 / 10415, QuestObjective 21083 / 21094: ActivateTargetGroup on the Runaway Plushies,
  # count 8) needs no link: each plushie's own activate spell is Spell4 83219, which the client offers.
  # Skinflint Savings (10447 / 10448, 21135 / 21136) needs none either: its text names the /makeitrain emote
  # (`ObjectiveRules.emote_ids/1`).
  #
  # "Catch Escaped Ravenok using Splorg Bait at Mistymurk Shore and return them to Dio" (Raving Ravenok 6597,
  # QuestObjective 12876, GitHub #2260: ActivateEntity, data 0, TargetGroup 4305 = Escaped Ravenok 33483, no activate
  # spell). Spell4 36683 "Throw Splorg Bait - Q6597 Obj0" (1 s, tooltip "Throw Splorg Bait to lure and capture an
  # Escaped Ravenok!") is granted by no table and has the objective's own group as its cast group. Reach: its
  # targetMaxRange, 30 m. The step is its script's (`BezgelorWorld.Scripts.RavingRavenok`), so no activation of a
  # ravenok counts for it and the cast's units are named here (`@designed_targets`).
  #
  # The next three have units with nothing to press (a marker, soldiers of the player's own side), and a
  # spell that names the job and that no table grants. None has both the "Q<id>" tag of the tool's rules
  # and a cast group that is the objective's, so they are listed here.
  #
  # "Place and detonate the munitions inside the Squirg Cave" (If You Can't Beat Them, Blow Them Up, Exile 5532 and
  # Dominion 5719, 8274 / 8531; GitHub #2480): ActivateEntity, TargetGroup 7643 = the Bomb Marker 24343, which shows
  # only while the step is open. Spell4 30716 "Plant Squird Bomb - Whitevale Tract 3.2 - BB2" (5 s, tooltip "Plant the
  # bomb in the Squirg Cave.", the munitions' own icon, one RavelSignal). It has no range: the reach is the
  # radius of the step's map marker (WorldLocation2 17938), 15.4 m.
  #
  # "Encourage Dominion / Exile Soldiers fighting in the Creeping Abyss" (Rallying the Troops 7709 / 8035, 14323 /
  # 14528; GitHub #1162): TargetGroups 4893 and 5173, soldiers of the player's own side. Spell4 41204 "Rally - Q7709"
  # (2 s, tooltip "Use to encourage soldiers fighting on the battlefield.") applies to TargetGroup 5170, both quests'
  # soldiers. Reach: its targetMaxRange, 10 m, the radius of its telegraph too (TelegraphDamage 2780). A soldier is not
  # used up (`@aimed`), and a cast counts each soldier in the circle (`@circle`, GitHub #3733).
  #
  # "Use the bomb beacon to find Hidden Explosives in Fool's Hope" (Bomb Threat 8896, 15976; GitHub #1227): TargetGroup
  # 8870 = the Hidden Explosive 49672. Spell4 47427 "Wilderrun 1 - Bomb Beacon - Q8896" (3 s, "Scanning area for
  # explosives.", one RavelSignal). It has no range: 15 m is ours.
  #
  # "Use the CSP Disruptor to learn which of the XAS Staff has the Exo-Lab Key" (Spurious Logic 4850, Galeras; GitHub
  # #1644, QuestObjective 6845: ActivateEntity, count 1, TargetGroup 1775 = the nine staff 18004, 18005 and 18318 to
  # 18324, friendly, with nothing to press). Spell4 26955 "Q4850 - CSP Disruptor" (2 s, 10 m) has the same TargetGroup
  # as its cast group. Its one other home is ActionBarShortcutSet 183, which no spell shows, so the tool's rules, which
  # take a bar's spell as granted, leave it out; they also read no group of groups. Reach: its targetMaxRange. The one
  # who is hit stays in view (`@aimed`). Any of the nine has the key: the client's step names all nine alike.
  @designed %{
    21_095 => {83_225, 20.0},
    21_096 => {83_244, 20.0},
    21_097 => {83_263, 20.0},
    21_115 => {83_263, 20.0},
    6_342 => {26_541, 10.0},
    6_845 => {26_955, 10.0},
    7_032 => {26_606, 35.0},
    9_447 => {32_541, 5.0},
    10_304 => {34_573, 12.0},
    12_876 => {36_683, 30.0},
    15_812 => {45_251, 25.0},
    15_825 => {45_342, 25.0},
    6_619 => {26_731, 10.0},
    7_722 => {29_062, 32.0},
    8_274 => {30_716, 15.4},
    8_531 => {30_716, 15.4},
    13_944 => {40_662, 10.0},
    13_987 => {41_170, 20.0},
    14_323 => {41_204, 10.0},
    14_528 => {41_204, 10.0},
    15_976 => {47_427, 15.0},
    18_322 => {72_901, 20.0},
    18_324 => {72_901, 20.0},
    13_745 => {42_957, 15.0}
  }
  @aimed [40_662, 29_062, 26_606, 26_541, 41_204, 26_955]

  # Designed links whose rows are for every unit in the circle round the player (targetFlags 4).
  @circle [41_204]

  # Spells that count for a link as its own spell does (spell => the link's spell): the other buttons of a
  # step's bar that do the same step (Training the XAS: Demonstrate Loading and Aiming do what Cleaning does).
  @alike %{26_542 => 26_541, 26_543 => 26_541}

  @designed_targets %{36_683 => [33_483]}

  # The reach of a link of the file whose spell has no range and whose unit wears no ring, where the default is too
  # short (spell4 id => metres). Static Charge of Snowblower Stoppage (10034 Illium, 10035 Thayd) for the Winterfest
  # Snowblower 70903: the machines hang 10 to 34 m above the street, so at 25 m five of Thayd's ten gave a player on
  # foot nothing (GitHub #3171). The client casts it on the player and checks no distance. A guess, to be looked at
  # again when the suit's Jet Boost lifts players (docs/design/designed-values.md, "Static Charge reaches 35 m").
  @reaches %{80_406 => 35.0, 83_522 => 35.0}

  # "Roast Falkrin Eggs with the Lopp Egg Cooker" (Over Easy 7405, Malgrave, 13745: SucceedCSI on the Falkrin Egg
  # 36545, count 60; GitHub #923, report 3090). The eggs have nothing to press, and Spell4 42957 "Q7405 - Loop Egg
  # Cooker" (a 5 s channel pulsing every 500 ms, AoE TargetGroup 5637 = the egg and the brides, 15 m) is granted by
  # no table. Reach: the AoE's maxRange, 15 m; each pulse counts the nearest unused egg.

  # The Shade's Eve effigy quests (9588 Exile, 9589 Dominion: 18322, 18324) are ActivateEntity with
  # `data` Spell4 72901 "Q9588/9589 Throw Torch" on the Sinister Effigy 63228 (TargetGroup 10889), 15 of
  # them; no table grants the spell (reports 293, 1299, 1920, 1964, 1969). Reach: its targetMaxRange, 20 m.

  # `{quest id, objective index}` of the linked steps whose spell also advances them itself (72901 casts
  # Spell4 76765/76771, a QuestAdvanceObjective row each): the unit the cast was for counts, once.
  @counted_by_unit [
    {6629, 0},
    {9588, 0},
    {9589, 0},
    # Winterfest's conversion and package steps: the spell's own QuestAdvanceObjective (83227/83245
    # on the caster, 83263 on its target) would count them, but the step counts the unit
    # (`Info.counts_again?/1`), so the cast's unit is the count.
    {10_416, 0},
    {10_417, 0},
    {10_418, 0},
    {10_432, 0}
  ]

  @doc """
  Is a spell's own QuestAdvanceObjective for step `index` of `quest_id` left to the unit's count? For the
  listed steps, and for a link the file marks with the step its spell advances (`advances_step`: the subpoena
  39619 of You've Been Served! 7402, and Freebot Refuel 8166, whose Spell4 42691 both activates the freebot and
  advances the quest 3 s later).
  """
  @spec counted_by_unit?(non_neg_integer(), non_neg_integer()) :: boolean()
  def counted_by_unit?(quest_id, index),
    do:
      {quest_id, index} in @counted_by_unit or MapSet.member?(data().advancing, {quest_id, index})

  @doc """
  Does QuestObjective `objective_id` have an ability that can always do it without a kill? True for every step
  with an ability, with two exceptions, where the kill goes on counting:

    * the ability is for a dead unit (`dead_target` in the file: Incinerate Corpse 39937, Burn the Brides 7411);
      the server looks for a living unit to use;
    * the client refuses the button until the unit's health is low enough (`target_health` in the file, percent:
      Hotfix 28447 at 45, Control, Halt, Defeat 5041). A strong player kills the unit with one hit and could
      never use it.
  """
  @spec tool_only?(term()) :: boolean()
  def tool_only?(objective_id) do
    case spell_for(objective_id) do
      nil -> false
      spell4_id -> not MapSet.member?(data().kill_first, spell4_id)
    end
  end

  @doc """
  Does a cast of Spell4 `spell4_id` count every unit it reaches, not only one? The spells for an area of
  the steps on units a player fights (`every_unit` in the file: Throw Flare 34275 at the scavengers of
  Scaring the Scavengers 6616), and those of `in_circle?/1`.
  """
  @spec every_unit?(non_neg_integer()) :: boolean()
  def every_unit?(spell4_id),
    do: in_circle?(spell4_id) or MapSet.member?(data().every_unit, link_spell(spell4_id))

  @doc """
  Does a cast of Spell4 `spell4_id` count every unit of its step within `radius/1` of the player, whichever its
  rows hit? Rally 41204, for soldiers of the player's own side (Rallying the Troops 7709 and 8035).
  """
  @spec in_circle?(non_neg_integer()) :: boolean()
  def in_circle?(spell4_id), do: link_spell(spell4_id) in @circle

  # A device that may be used anywhere: its script does what the cast does, and says so when nothing is near (the
  # Covert-A-Tron Detection Device, `BezgelorWorld.Scripts.CovertATron`; recorded, hVUE_kVAb2I 9:37). The vind's Dig (`BezgelorWorld.Scripts.SylvanTestOfSpirit.Bar`): the last of its rows
  # is for a dig beyond 5 m of all three Dig Spots, so it went off anywhere.
  #
  # And Focused Totality of Willpower ("Psychic Rescue in Progress" 9063 and 9122): it is aimed, a strip before the player,
  # and frees whom the strip takes, by its own Activate row (`BezgelorWorld.Scripts.PsychicRescue`).
  @anywhere [28_343, 38_040, 56_427, 60_935]

  @doc """
  May Spell4 `spell4_id` be cast with none of its units in reach? Such a cast is its script's alone
  (`on_cast` hears the units it hit), and the zone uses no unit for it.
  """
  @spec anywhere?(non_neg_integer()) :: boolean()
  def anywhere?(spell4_id), do: spell4_id in @anywhere

  # The Covert-A-Tron's flag and signal: its script knows itself what was near. The flag (43713, 10 s) showed the device's icon on the
  # player for all that time; the recordings have it for half a second.
  @scripted_proxies %{28_343 => [43_713, 43_720]}

  @doc "The spells Spell4 `spell4_id` would cast by its Proxy rows, whose work its script does instead."
  @spec scripted_proxies(non_neg_integer()) :: [non_neg_integer()]
  def scripted_proxies(spell4_id), do: Map.get(@scripted_proxies, spell4_id, [])

  # A device that looks for something hidden, and the line its user gets when none of its units is in reach (the Bomb
  # Beacon, GitHub #1227: the step's marker covers 187 m round its middle, a scan 15 m, and nothing on the client says
  # where to look). Designed.
  @hints %{47_427 => "The scan finds nothing here: search near the middle of the marked area."}

  @doc "What the device Spell4 `spell4_id` tells a player with none of its units in reach, nil for any other spell."
  @spec hint(non_neg_integer()) :: String.t() | nil
  def hint(spell4_id), do: @hints[spell4_id]

  @doc "`%{objective_id => spell4_id}` for every linked objective."
  @spec all() :: %{non_neg_integer() => non_neg_integer()}
  def all, do: data().links

  @doc """
  How near (metres) one of its objective's units a cast of Spell4 `spell4_id` must be: the ring
  the unit wears while the objective is open (`radius` in the file, derived by the tool: 9.95 m
  for the Flingatrons), else #{@default_radius}.
  """
  @spec radius(non_neg_integer()) :: float()
  def radius(spell4_id), do: Map.get(data().radii, link_spell(spell4_id), @default_radius)

  @doc """
  The linked spell a cast of Spell4 `spell4_id` counts as: itself, or the link's spell when it is another
  button that does the same step (`@alike`: Demonstrate Loading and Aiming count as Demonstrate Cleaning).
  """
  @spec link_spell(non_neg_integer()) :: non_neg_integer()
  def link_spell(spell4_id), do: Map.get(@alike, spell4_id, spell4_id)

  defp data do
    case :persistent_term.get({__MODULE__, :data}, nil) do
      nil ->
        data = load()
        :persistent_term.put({__MODULE__, :data}, data)
        data

      data ->
        data
    end
  end

  @doc """
  The creatures a cast of Spell4 `spell4_id` is for, when its rule names them (a grenade that despawns
  its cast group's unit, "Use deletion grenades on ... 50558", System Sweep 8582). The nearest of
  those within `radius/1` is the cast's unit, whatever the objective's own units are. Otherwise nil:
  the cast's unit is one its objective counts an activation of.
  """
  @spec targets(non_neg_integer()) :: [non_neg_integer()] | nil
  def targets(spell4_id), do: Map.get(data().targets, link_spell(spell4_id))

  @doc "The ability of QuestObjective `objective_id`, or nil."
  @spec spell_for(non_neg_integer()) :: non_neg_integer() | nil
  def spell_for(objective_id), do: Map.get(all(), objective_id)

  @doc "The objectives Spell4 `spell4_id` is the ability of."
  @spec objectives_of(non_neg_integer()) :: [non_neg_integer()]
  def objectives_of(spell4_id) do
    spell = link_spell(spell4_id)
    for({o, ^spell} <- all(), do: o)
  end

  @doc """
  Does a cast of Spell4 `spell4_id` use its unit up (the zone then takes the unit out of the
  player's view once nothing else wants it)? True unless the link only aims at the unit: a ball
  kicked at a unit ("Kick Ball at Stormseeker Totem", Hearts To Grow 6594, Spell4 34698) only aims
  at it, and the Elder Brood-Mother it is kicked at last is the one the quest is handed in to.
  """
  @spec spends_unit?(non_neg_integer()) :: boolean()
  def spends_unit?(spell4_id), do: not MapSet.member?(data().aimed, link_spell(spell4_id))

  # Rowsdower Roundup turns the Rowsdower it rounds up friendly (the recording of "Rowsdower at Stake": a wild one's
  # nameplate is neutral before, friendly after), so one already friendly to the player counts as rounded up (its
  # target prerequisite 12467, "That rowsdower has already been rounded up!"): the Amorous and Lost Rowsdowers
  # (33411, 45892) and the quest's own (33385). Designed.
  @friendly_spent [36_312]

  @doc "Is a unit already friendly to the player one the ability has done (Rowsdower Roundup)?"
  @spec friendly_spent?(non_neg_integer()) :: boolean()
  def friendly_spent?(spell4_id), do: link_spell(spell4_id) in @friendly_spent

  # Spell4Effects type DespawnUnit: the cast takes its unit away, `delayTime` ms later.
  @effect_despawn_unit 0x61

  @doc """
  How long a unit used up by a cast of Spell4 `spell4_id` stays in the player's view (ms): the delay of the
  spell's own DespawnUnit, in which the client shows what the cast did to it (5 s for the ice of the Water
  Spouts 38083 and 38065, Frozen Assets 7081 and 7082). 0 for a spell without one.
  """
  @spec leaves_after_ms(non_neg_integer()) :: non_neg_integer()
  def leaves_after_ms(spell4_id) do
    for(
      %{effectType: @effect_despawn_unit} = effect <-
        BezgelorData.Store.get_spell4_effects(spell4_id),
      do: Map.get(effect, :delayTime) || 0
    )
    |> Enum.max(fn -> 0 end)
  end

  @doc false
  def parse(%{"abilities" => abilities}) do
    %{
      links: Map.new(abilities, fn a -> {a["objective_id"], a["spell4_id"]} end),
      radii: for(%{"radius" => r} = a when is_number(r) <- abilities, into: %{}, do: {a["spell4_id"], r / 1}),
      aimed: for(%{"spends_unit" => false} = a <- abilities, into: MapSet.new(), do: a["spell4_id"]),
      targets: for(%{"targets" => t} = a <- abilities, into: %{}, do: {a["spell4_id"], t}),
      advancing:
        for(%{"advances_step" => i} = a <- abilities, into: MapSet.new(), do: {a["quest_id"], i}),
      kill_first:
        for(
          a <- abilities,
          a["dead_target"] == true or is_number(a["target_health"]),
          into: MapSet.new(),
          do: a["spell4_id"]
        ),
      every_unit:
        for(%{"every_unit" => true} = a <- abilities, into: MapSet.new(), do: a["spell4_id"])
    }
  end

  def parse(_),
    do: %{
      links: %{},
      radii: %{},
      aimed: MapSet.new(),
      targets: %{},
      advancing: MapSet.new(),
      kill_first: MapSet.new(),
      every_unit: MapSet.new()
    }

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    parsed =
      with {:ok, body} <- File.read(path),
           {:ok, json} <- Jason.decode(body) do
        parse(json)
      else
        error ->
          Logger.warning("[Quest] No zone abilities (#{path}): #{inspect(error)}")
          parse(nil)
      end

    with_designed(parsed)
  end

  @doc false
  def with_designed(%{links: links, radii: radii, aimed: aimed, targets: targets} = data) do
    # `config :bezgelor_world, <key>, false` takes that designed link out (the links are read once, at load).
    # `:effigy_torch`, the Shade's Eve torch (18322, 18324), is off by default: a designed ability the client has not
    # been seen to use (docs/design/designed-values.md).
    off =
      for {key, ids, default} <- [
            {:fire_extinguisher, [6_619], true},
            {:effigy_torch, [18_322, 18_324], false}
          ],
          Application.get_env(:bezgelor_world, key, default) != true,
          id <- ids,
          do: id

    designed = Map.drop(@designed, Map.keys(links) ++ off)

    %{
      data
      | links: Map.merge(links, Map.new(designed, fn {o, {spell, _}} -> {o, spell} end)),
        radii:
          designed
          |> Map.new(fn {_, {spell, r}} -> {spell, r} end)
          |> Map.merge(@reaches)
          |> Map.merge(radii),
        aimed: MapSet.union(aimed, MapSet.new(@aimed)),
        targets: Map.merge(@designed_targets, targets)
    }
  end
end
