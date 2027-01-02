defmodule BezgelorWorld.Quest.Abilities do
  @moduledoc """
  Quest abilities: the spells a SpellSuccess objective asks the player to cast
  ("Release Saved critters in a safe place": Spell4 34448 "Q6674 Releasing
  Critters").

  For most of them no client table says how the player gets them: of the 28
  SpellSuccess objectives of the level 1-15 quests, 19 have no link at all; 3
  are the Proxy of a spell nothing grants (Moodoo Voodoo's 46291, cast by
  34610), 3 are in an ActionBarShortcutSet, 2 are cast by the quest's own item
  (A Freebot Puzzle: ItemSpecial `spell4IdOnActivate` 25306) and 1 by another
  item (docs/research/2026-10-20-quest-ability-links.md). But the client has a
  message for it: ServerQuestSpellShortcut (0x0176). Its handler
  (0x1403b9fb0) files the spell under (spell, reason, source), fires
  `AddSpellShortcut`, and the quest tracker draws "Use quest ability" with the
  `CastObjectiveAbility` key on the quest (reason 1, source = quest id) or on
  one objective (reason 2, source = QuestObjective id). The key sends
  ClientCastObjectiveAbility (0x009D) naming the Spell4 id. NexusForever has
  both messages but no code for either.

  So the design (docs/design/designed-values.md, "Quest abilities"): while a
  quest is Accepted, every unfinished SpellSuccess objective of it
  (QuestObjectiveType 11, 13, 35, 36; `data` the Spell4 id) is a shortcut on
  that objective (a sequential objective waits until those before it are
  done); the shortcut goes when the objective is done or the quest ends.
  ClientCastObjectiveAbility casts the spell only if it is one of those.

  The shortcut carries the spell the player casts, which is not always the
  objective's: when the objective's spell is the child of a Proxy effect
  (Spell4Effects type 0x1A, `dataBits00` the child) and no table grants the
  parent (no ItemSpecial casts it), the parent is the quest ability and the
  child is what its Proxy casts. The parent holds the caster's visual and
  animation and its area; the child is the effect on each target
  (Moodoo Voodoo: 34610 "Fear Fetish Mojo" proxies 46291 "Moodie Fear Proxy
  Effect" on up to 5 targets, `dataBits04`), and it is the child's
  SpellSuccess, cast by the player through the Proxy, that credits the
  objective, once per target. `tracked_spell/1` is that rule.

  A third kind: an ActivateEntity objective whose `data` is a Spell4 that advances its own quest
  with QuestAdvanceObjective rows (0x2A), cast by no item. That spell is the ability of every
  unfinished step it advances, and its rows do the crediting, each behind its own prerequisite
  ("Indigenous Mapping" 6963: Spell4 36553 "Release Mapjabbit", one row per place, InSubZone on
  the caster). Read from the tables; the two quests of this shape are 6963 and 6966.

  A fourth: a SpellSuccess objective that names no spell (`data` 0), advanced by the QuestAdvanceObjective
  row of exactly one spell no item casts. That spell is its ability ("Collect Fresh Water from Frostdawn Bay",
  Krazog's Gutpunch Brew 5126 and its twin 5463: Spell4 28451). Of the five SpellSuccess objectives with no
  spell, these two have such a spell; the other three have none.

  Not the spells of a quest's form, which are on the form's own bar (`@on_the_forms_bar`).

  Where the button goes: the tracker draws an objective's ability only on the rows
  `Quest:GetVisibleObjectiveData()` returns (QuestTracker.lua `DrawObjective`), so a hidden objective
  (QuestObjective flag 0x08) would carry an ability nobody sees. Its shortcut goes on the quest
  instead (reason 1, `DrawQuestSpell`: "Use quest ability" under the quest), once for all the
  quest's hidden objectives that want it. Designed, docs/design/designed-values.md, "Quest abilities".

  A fifth: an ability that does no step, the Marauder costume of "So, Ye Wanna Be a Pirate" (`@costume_lines`).

  A sixth: an ActivateEntity objective with no `data` whose units the player has already used for an earlier step, so that
  the client offers none of them any more (`units_used_up?/3`), advanced as in the fourth by exactly one spell no item casts
  ("Detonate the elect-bombs on Power Drills", Wield the Lightning 6169 and its twin 6501: Spell4 43977, GitHub #923). A
  recording of the live game has it on the step's line (https://www.youtube.com/watch?v=vepsji3-5TI&t=1416). The other
  steps of that shape have a unit to press or come up to, or a place to go to, and keep what does them today.

  Supported quest items also get a shortcut while their objectives are open.
  The shortcut uses an eligible item from the player's bags, rather than casting
  its spell directly, so it keeps inventory checks and activation credit.

  Pure: `wanted/1` is the set of `{spell4_id, objective_id}` a quest log
  calls for; `packets/2` turns a change of that set into packets.
  """

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerQuestSpellShortcut
  alias BezgelorProtocol.WorldZone
  alias BezgelorWorld.Quest.{FlankTanks, Info, QuestLog, ScanSteps, ZoneAbilities}

  @spell_success_types [11, 13, 35, 36]

  @proxy_effect 0x1A

  # Visible use-item objectives with verified bag casts. The spell comes from
  # ItemSpecial. The two Loftite Railgun variants share a shortcut.
  @item_objectives %{
    4849 => [6938, 12_639],
    5205 => [7142],
    6434 => [12_397],
    6553 => [12_444],
    6589 => [12_448],
    6603 => [12_452],
    6606 => [12_464],
    7038 => [12_573],
    7091 => [12_689]
  }

  # No Refunds (6779, Ellevar; GitHub #1725): "Use Prototype Veggie Cannon 2.0 (3.0, 4.0, 5.0) to shoot
  # veggies at the target near Glitterfur Caravan" (QuestObjective 10594-10597: ActivateEntity with no
  # `data` and no TargetGroup, a marker at the caravan). Each names its prototype, a Spell4 granted by no
  # table: 34887, 35581, 35582 and 35627 "Prototype Veggie Cannon N.0 - Q6779", each behind prerequisite
  # 13400 (InSubZone 330, the caravan's) with a RavelSignal to retail's script. With nothing to use, the
  # four steps were places and the quest was done on arriving after talking to Watti. Here each is that
  # prototype's quest ability, and its cast does the step (`BezgelorWorld.Scripts.NoRefunds`). Designed,
  # docs/design/designed-values.md, "Quest abilities".
  #
  # Overnight Delivery (6431, Farside, Fatalis Fields; GitHub #923, report 2805): "Set off a signal flare
  # to guide Captain Deena's client at the landing site" (QuestObjective 9882: type 11 with no `data` and no
  # TargetGroup, marker 22509 at the landing site). The flare is Spell4 33669 "Signal Flare - Farside -
  # T2E1.1 - Q6431" (a Fluff and a RavelSignal to retail's script), granted by no table. It is the step's
  # quest ability, and its cast at the landing site does the step (`BezgelorWorld.Scripts.OvernightDelivery`).
  #
  # All Broke Up (9958, The Defile; GitHub #3491): the step with the Grapply Hook (QuestObjective 19003, text 678981:
  # ActivateTargetGroupChecklist). A recording (_4jrOVcqjXU 1:36 to 2:38) has the hook on this step, with the T key: Spell4 79640
  # "ARA - Q9958 - Grapply Hook - T-Spell", 80 m, 5 s cooldown, granted by no table. `BezgelorWorld.Scripts.AllBrokeUp` does the step.
  #
  # Death from Above (4984, Algoroc; GitHub #4362): "Detonate the Explosive Charges" (QuestObjective 7095: ActivateEntity with
  # no `data` and no TargetGroup). Spell4 27731 "Q4984 - Detonate Explosives" is the use of the Remote Detonator (Item2 12704),
  # which no table gives the player, so the step was done on coming to its marker and nothing was set off. Its cast does the
  # step and brings the rock slide (`BezgelorWorld.Scripts.DeathFromAbove`).
  #
  # Veggie Launcher (6601, Ellevar; GitHub #1429): "Shoot the Veggie Launcher at targets to lure the Prized Kurg Bull
  # back to his pen" (QuestObjective 10499 and 10525-10528, rows as those of No Refunds, each with its own marker).
  # The launcher is Spell4 34617 "Veggie Cannon", granted by no table. It is the ability of all five steps, and the
  # script picks the step by the quest's progress (`BezgelorWorld.Scripts.VeggieLauncher`).
  #
  # Coming Down Hard (5390, Whitevale, Deadrock Prison; GitHub #1385): "Launch Rockets at $(creature=37545) and
  # $(creature=37546) from the Watchtowers" (QuestObjective 7977). The launcher is Spell4 44248 "Rocket Launcher -
  # Q5390", granted by no table, and a rocket does what its script says (`BezgelorWorld.Scripts.ComingDownHard`).
  @designed_casts %{
    7_095 => 27_731,
    19_003 => 79_640,
    10_594 => 34_887,
    10_595 => 35_581,
    10_596 => 35_582,
    10_597 => 35_627,
    9_882 => 33_669,
    7_977 => 44_248,
    10_499 => 34_617,
    10_525 => 34_617,
    10_526 => 34_617,
    10_527 => 34_617,
    10_528 => 34_617
  }

  # `%{objective id => index of the step of its quest that must be done first}`: a designed ability the player gets on
  # the way. The rocket launcher waits on the watchtower ("Access the Watchtowers", 8079, which is optional, so the
  # client's own order does not hold 7977 back: killing inmates counts without it).
  @designed_cast_after %{7_977 => 1}

  # A Rose Forgotten (Exile 9614, Dominion 9615, The Defile; GitHub #3574): the Holographic Tracking Device of the four steps
  # "Track down Doctor Rose". Its Spell4 rows are described "Q9614/Q9615 Objective 1" to "4", and no table grants them; a
  # recording (wH6_A-pAxMw, 1:32:42 on) has the device's button on the step's line, with a cooldown of 10 s. Its cast does no step
  # (`BezgelorWorld.Scripts.RoseForgotten`: a hologram runs ahead to the next place).
  @tracking_devices %{
    18_377 => 73_101,
    18_379 => 73_101,
    18_395 => 73_110,
    18_399 => 73_110,
    18_396 => 73_111,
    18_400 => 73_111,
    18_397 => 73_112,
    18_401 => 73_112
  }

  # "Reveal and kill Snowshadow Saboteurs" (Spy Hunter 5075, 7306; GitHub #3741): the Covert-A-Tron Detection Device brings a
  # hidden saboteur out and the kill does the step (`BezgelorWorld.Scripts.CovertATron`). Three recordings have its button
  # on the step's line (hVUE_kVAb2I 12:21).
  @covert_a_tron 28_343
  @revealing %{7306 => @covert_a_tron}

  # "Climb the wall using the Charge Retractor" (The Observation Platform 7927, The Observer's Terrace 8002, Farside;
  # GitHub #3950, report 4345): Spell4 40934 "q7927/8002 - charge retractor" (0.75 s, 50 m) has a ForcedMove that flies the
  # caster to its target, a Charge Target (38594), and no table grants it. A shot does no step: the step (EnterArea) is done
  # by coming to its marker on top of the wall. The button then stays on the line of the cache up there, until that is opened
  # (recorded, 4euUaA8luac 9:42 to 9:55): a player who falls can climb again.
  @charge_retractor 40_934
  @climbing %{
    14_393 => @charge_retractor,
    14_167 => @charge_retractor,
    14_491 => @charge_retractor,
    14_492 => @charge_retractor
  }

  # "Use "Big Mama" to attack creatures in the wilderness" (I Shall Call Her..., Dominion 7668, Exile 8058, Southern
  # Grimvault; GitHub #4060): the blaster the player builds in the steps before is Spell4 41085 / 41925.
  # No table grants it (QuestObjective 14232 names 41085 in `data`, 14583 names nothing). It takes half and a tenth of the maximum
  # health of the step's creatures (TargetGroup 12709) in a cone of 15 m, a tenth of others', and three tenths of its user's.
  # The kill does the step, with the blaster or without it. It fires in the quest's own zone (Quest2 worldZoneId 2067) and
  # the areas inside it, where all its map markers are (`fires_in?/2`).
  @blasters %{14_232 => 41_085, 14_583 => 41_925}

  # Quest abilities that fire only in a zone and the areas inside it, by WorldZone (`fires_in?/2`): the two blasters, and the
  # flamethrowers of And Don't Come Back (6941, Grimhaven) and Tinder (6904, Northeastern Celestion). The zone is Quest2's
  # worldZoneId; every map marker of the steps that use them is in it. The anti-grav grenades' is their own (Spell4Base
  # `worldZoneIdZoneRequired` 1472), with every marker of their steps in it too.
  @fires_in %{41_085 => 2067, 41_925 => 2067, 36_077 => 1664, 39_991 => 1675, 43_688 => 1472, 44_246 => 1472}

  # Bug Sweep (5074; GitHub #3742): the same device, but its button is on the quest's own line, over its three steps, from
  # the accept to the hand-in: the recording still has it on the completed quest (hVUE_kVAb2I 9:15 to 12:31). Quest =>
  # {spell, its steps}.
  # Journey to Woodhaven (6805; GitHub #1295): so is the call of the Greenbough Guardian, Spell4 35424 (Locb3H-F3X4 0:04 to
  # 1:32), with which a player calls another when the first is gone (`BezgelorWorld.Scripts.JourneyToWoodhaven`).
  # Life Signs Detected (Farside; Exile 6151, Dominion 6455; GitHub #923): the holographic life sign detector, Spell4 32680,
  # described "Q6151", which leads the way (`BezgelorWorld.Scripts.LifeSignsDetected`). Two recordings have its button over the
  # four steps (BLIwDKDgPAk 21:00 to 31:20, vMWZsFVgT8c 4:24 to 12:25), the second, of a later client, on the completed quest too.
  # The Anti-Gravity of the Situation (Farside; Exile 8668, Dominion 8729): the anti-grav grenades, Spell4 43688 "Q8668" and
  # 44246 "Q8729" (vepsji3-5TI 0:10 to 8:25, the Exiles').
  # No table grants these three either, and every step can be done without them.
  @quest_line_devices %{
    5074 => {@covert_a_tron, [7272, 7491, 7492]},
    6151 => {32_680, [9388, 9389, 9390, 9521]},
    6455 => {32_680, [9959, 9960, 9961, 9962]},
    6805 => {35_424, [11_577, 11_578, 11_579]},
    8668 => {43_688, [15_506, 15_517, 15_507]},
    8729 => {44_246, [15_619, 15_620, 15_621]}
  }
  @quest_line_steps for {quest_id, {_, steps}} <- @quest_line_devices, step <- steps, into: %{}, do: {step, quest_id}

  # Spells of a quest's form, on the form's own bar (`BezgelorWorld.Quest.StepForms`): the tracker shows no button for them.
  # The vind's Sense and Dig (Sylvan Test of Spirit 7023): a recording has none (L5Cy1bhWilY 1:08 to 2:36).
  @on_the_forms_bar [36_715, 38_040]

  # Quest2's objective columns.
  @quest_objective_keys [
    :objective0,
    :objective01,
    :objective02,
    :objective03,
    :objective04,
    :objective05
  ]

  # The Marauder costume of "So, Ye Wanna Be a Pirate" (10587, 10592; `BezgelorWorld.Scripts.PirateDisguise`):
  # Spell4 87513 "Pirate Disguise - Player - Mordechai Returns - Final - Cast Time", granted by no table. On the
  # recordings of 10587 (d3ipZtLiIOY 5:19, 0PnJ8oTtf8Y 1:20) the tracker offers it from the jacket on, on the line of the optional
  # blimp ride, red while the disguise is on: the client's own reading of its cast prerequisite 43913 (in the camps
  # or on Palaver Point, and without the final stage on). It does no step. Quest => the ride and the invitation, which takes
  # the button when the ride is done (no recording shows that: designed).
  @costume 87_513
  @costume_pieces 4
  @costume_lines %{10_587 => [21_481, 21_445], 10_592 => [21_482, 21_464]}

  @type shortcut :: {spell4_id :: non_neg_integer(), objective_id :: non_neg_integer()}

  @doc "QuestObjectiveTypes whose `data` is a Spell4 id the player must cast."
  def spell_success_types, do: @spell_success_types

  @doc "Is Spell4 `spell4_id` on the bar of a quest's form, and so not on the tracker?"
  @spec on_the_forms_bar?(non_neg_integer()) :: boolean()
  def on_the_forms_bar?(spell4_id), do: spell4_id in @on_the_forms_bar

  @doc "The open steps of `log` done with a spell of a quest form's bar, as `wanted/1` has those of the tracker."
  @spec on_the_forms_bar(QuestLog.t()) :: MapSet.t(shortcut())
  def on_the_forms_bar(log), do: for({cast, step} <- open_casts(log), cast in @on_the_forms_bar, into: MapSet.new(), do: {cast, step})

  @doc """
  The shortcuts `log` calls for: unfinished SpellSuccess objectives of Accepted quests, and
  unfinished objectives with a zone ability (`BezgelorWorld.Quest.ZoneAbilities`) or
  a supported quest item shortcut, and the Marauder costume (`@costume_lines`).
  """
  @spec wanted(QuestLog.t()) :: MapSet.t(shortcut())
  def wanted(log) do
    for {cast, step} <- open_casts(log),
        cast not in @on_the_forms_bar,
        into: MapSet.union(costumes(log), quest_line_devices(log)),
        do: {shortcut_spell(cast), step}
  end

  defp open_casts(log) do
    accepted = QuestLog.state(:accepted)

    for quest <- QuestLog.active(log),
        quest.state == accepted,
        {:ok, info} <- [Info.get(quest.id)],
        {cast, o, index} <- objective_casts(quest.id, info),
        Enum.at(quest.objectives, index, 0) < Info.max_progress(o),
        QuestLog.can_update?(quest, info, o, index),
        earned?(quest, o),
        do: {cast, o.id}
  end

  defp quest_line_devices(log) do
    for {quest_id, {spell, [step | _]}} <- @quest_line_devices,
        %{state: state} <- [Map.get(log.quests, quest_id)],
        state in [QuestLog.state(:accepted), QuestLog.state(:achieved)],
        into: MapSet.new(),
        do: {spell, step}
  end

  defp costumes(log) do
    accepted = QuestLog.state(:accepted)

    for {quest_id, lines} <- @costume_lines,
        %{state: ^accepted} = quest <- [Map.get(log.quests, quest_id)],
        quest.objectives |> Enum.take(@costume_pieces) |> Enum.all?(&(&1 >= 1)),
        {:ok, info} <- [Info.get(quest.id)],
        line = Enum.find(lines, &open?(quest, info, &1)),
        line != nil,
        into: MapSet.new(),
        do: {@costume, line}
  end

  defp open?(quest, info, objective_id) do
    index = Enum.find_index(info.objectives, &(&1.id == objective_id))
    index != nil and Enum.at(quest.objectives, index, 0) < 1
  end

  # Whether the step before a designed ability that asks for one is done (`@designed_cast_after`).
  defp earned?(quest, %{id: id}) do
    case @designed_cast_after do
      %{^id => first} -> Enum.at(quest.objectives, first, 0) >= 1
      _ -> true
    end
  end

  # `{cast, objective, index}` for each objective with a shortcut.
  defp objective_casts(quest_id, info) do
    indexed = Enum.with_index(info.objectives)

    own =
      for {o, index} <- indexed, spell = objective_spell(o), spell != nil, do: {spell, o, index}

    advancing =
      for {o, _} <- indexed,
          {spell, indexes} <- self_advancing(quest_id, o),
          {target, index} <- indexed,
          index in indexes,
          do: {spell, target, index}

    item_casts =
      for {o, index} <- indexed,
          {spell, _} <- objective_items(o.id),
          do: {{:item, spell}, o, index}

    unnamed =
      for {o, index} <- indexed,
          spell = unnamed_spell(quest_id, o, index),
          spell != nil,
          do: {spell, o, index}

    Enum.uniq(own ++ advancing ++ item_casts ++ unnamed)
  end

  defp shortcut_spell({:item, spell}), do: spell
  defp shortcut_spell(spell), do: tracked_spell(spell)

  # These clickies have no ItemSpecial prerequisite. Leave gated items to the
  # inventory handler, which also handles once-per-character completion gates.
  defp objective_items(objective_id) do
    for item_id <- Map.get(@item_objectives, objective_id, []),
        %{spell4IdOnActivate: spell, prerequisiteIdGeneric00: 0}
        when is_integer(spell) and spell > 0 <- [Store.get_item_special(item_id)],
        do: {spell, item_id}
  end

  # ActivateEntity (5) objective whose `data` is a Spell4 that advances the objective's own quest
  # with QuestAdvanceObjective (0x2A) effects, and that no item casts: the player's way to do
  # those steps, though no table gives it ("Release a mapjabbit in ...", Indigenous Mapping
  # 6963: Spell4 36553 "Release Mapjabbit", four QuestAdvanceObjective rows for steps 0 to 3,
  # each behind an InSubZone prerequisite on the caster). `[{spell, [index]}]`.
  @activate_entity 5
  @quest_advance_objective 0x2A

  defp self_advancing(quest_id, %{type: @activate_entity, data: spell}) when spell > 0 do
    case Map.get(index().quest_advances, spell) do
      %{^quest_id => indexes} ->
        if MapSet.member?(index().item_spells, spell), do: [], else: [{spell, indexes}]

      _ ->
        []
    end
  end

  defp self_advancing(_quest_id, _objective), do: []

  # A SpellSuccess objective that names no spell (`data` 0), and exactly one spell that no item casts
  # advances it with a QuestAdvanceObjective row (its quest, its index): that spell is its ability.
  # "Collect Fresh Water from Frostdawn Bay" (Krazog's Gutpunch Brew 5126, objective 7378, index 2; the
  # Dominion twin 5463, objective 8042): Spell4 28451 "q5126 - Collect Frostdawn Bay Water" has the rows
  # (5126, 2) and (5463, 2), and Spell4Base 14933 asks for WorldZone 213, Frostdawn Bay. GitHub #2075.
  defp unnamed_spell(quest_id, %{type: type, data: 0}, index) when type in @spell_success_types,
    do: only_unnamed(quest_id, index)

  # An ActivateEntity that names nothing either, when nothing is left to activate (`units_used_up?/3`).
  defp unnamed_spell(quest_id, %{type: @activate_entity, data: 0} = objective, index) do
    spell = only_unnamed(quest_id, index)
    if spell != nil and units_used_up?(quest_id, objective, index), do: spell
  end

  defp unnamed_spell(_quest_id, _objective, _index), do: nil

  defp only_unnamed(quest_id, index) do
    case Map.get(index().unnamed, {quest_id, index}, []) do
      [spell] -> spell
      _ -> nil
    end
  end

  # Prerequisite comparison NotEqual: of a unit's checklist bit, "not used yet".
  @not_equal 2

  @doc """
  Has the player used every unit of ActivateEntity `objective` (step `index` of `quest_id`, from 0) by the time it opens?
  True when the client closes each unit of its TargetGroup once the unit's own checklist bit in an earlier step of the quest
  is set (Creature2 `prerequisiteIdAnimState`: the bit asked to be clear). The Power Drills 44567 of "Wield the Lightning"
  (6169, 6501) are the units of both its steps: a drill with the player's bomb on it has no prompt (prerequisite 19348).
  """
  @spec units_used_up?(non_neg_integer(), map(), non_neg_integer()) :: boolean()
  def units_used_up?(quest_id, %{type: @activate_entity, data: 0, target_group: group}, index)
      when group > 0 do
    case BezgelorData.Paths.target_group_creatures(group) do
      [] -> false
      units -> Enum.all?(units, &used_before?(&1, quest_id, index))
    end
  end

  def units_used_up?(_quest_id, _objective, _index), do: false

  defp used_before?(creature_id, quest_id, index) do
    with {:ok, creature} <- Store.get_creature_full(creature_id) do
      creature
      |> Map.get(:prerequisiteIdAnimState)
      |> ScanSteps.checklist_bits()
      |> Enum.any?(&match?({@not_equal, {^quest_id, step}} when step < index, &1))
    else
      _ -> false
    end
  end

  @doc """
  The spell the player casts for an objective whose SpellSuccess spell is `spell4_id`:
  `spell4_id` itself, or the parent that Proxies it when no table grants that parent
  (an ItemSpecial's `spell4IdOnActivate`). Followed up the chain; with several parents
  the lowest id (the rows are the same quest's own tiers).
  """
  @spec tracked_spell(non_neg_integer()) :: non_neg_integer()
  def tracked_spell(spell4_id), do: tracked_spell(spell4_id, [spell4_id])

  defp tracked_spell(spell4_id, seen) do
    index = index()

    parents =
      index.parents
      |> Map.get(spell4_id, [])
      |> Enum.reject(&(&1 in seen or MapSet.member?(index.item_spells, &1)))

    case Enum.min(parents, fn -> nil end) do
      nil -> spell4_id
      parent -> tracked_spell(parent, [parent | seen])
    end
  end

  @doc "Build the spell index now (it reads the Spell4Effect table whole), not at the first quest log that needs it."
  @spec warm() :: :ok
  def warm do
    index()
    :ok
  end

  # child spell => the spells whose Proxy effect casts it, and the spells items cast. Built
  # once from the client tables (a Proxy row with dataBits08 = 1 names a Spell4Base, not a spell).
  defp index do
    case :persistent_term.get({__MODULE__, :index}, nil) do
      nil ->
        parents =
          for e <- Store.list(:spell4_effects),
              Map.get(e, :effectType) == @proxy_effect,
              Map.get(e, :dataBits08, 0) != 1,
              child = Map.get(e, :dataBits00, 0),
              child > 0 and child != e.spellId,
              reduce: %{} do
            acc -> Map.update(acc, child, [e.spellId], &[e.spellId | &1])
          end

        item_spells =
          for s <- Store.list(:item_specials),
              spell = Map.get(s, :spell4IdOnActivate, 0),
              is_integer(spell) and spell > 0,
              into: MapSet.new(),
              do: spell

        # spell => %{quest_id => [objective index]}: its QuestAdvanceObjective rows
        # (dataBits00 the Quest2 id, dataBits01 the 0-based objective index).
        quest_advances =
          for e <- Store.list(:spell4_effects),
              Map.get(e, :effectType) == @quest_advance_objective,
              quest_id = Map.get(e, :dataBits00, 0) || 0,
              quest_id > 0,
              reduce: %{} do
            acc ->
              index = Map.get(e, :dataBits01, 0) || 0

              Map.update(acc, e.spellId, %{quest_id => [index]}, fn by_quest ->
                Map.update(by_quest, quest_id, [index], &Enum.uniq([index | &1]))
              end)
          end

        # objective id => its quest, for the hidden objectives (QuestObjective flag 0x08).
        hidden =
          for quest <- Store.list(:quests),
              key <- @quest_objective_keys,
              id = Map.get(quest, key, 0),
              is_integer(id) and id > 0,
              {:ok, o} <- [Store.get_quest_objective(id)],
              Info.hidden?(%{flags: Map.get(o, :flags, 0) || 0}),
              into: %{},
              do: {id, quest.id}

        # {quest_id, objective index} => the spells no item casts whose QuestAdvanceObjective rows
        # advance it (`unnamed_spell/3`).
        unnamed =
          for {spell, by_quest} <- quest_advances,
              not MapSet.member?(item_spells, spell),
              {quest_id, indexes} <- by_quest,
              index <- indexes,
              reduce: %{} do
            acc -> Map.update(acc, {quest_id, index}, [spell], &Enum.uniq([spell | &1]))
          end

        index = %{
          parents: parents,
          item_spells: item_spells,
          quest_advances: quest_advances,
          unnamed: unnamed,
          hidden: hidden,
          spell_advanced: spell_advanced(quest_advances, item_spells),
          advanced:
            for(
              {_spell, by_quest} <- quest_advances,
              {quest_id, indexes} <- by_quest,
              i <- indexes,
              into: MapSet.new(),
              do: {quest_id, i}
            )
        }

        :persistent_term.put({__MODULE__, :index}, index)
        index

      index ->
        index
    end
  end

  # ids of the ActivateEntity objectives that a self-advancing quest spell advances
  # (`self_advancing/2`): the quest's objectives are listed in order and the spell's
  # QuestAdvanceObjective rows name them by index, so the index of a step whose own `data` is 0
  # ("Release a mapjabbit on the Horizon Plateau", 6963 step 3, QuestObjective 12895) belongs to
  # the spell its sibling steps name in `data`, as those siblings do.
  defp spell_advanced(quest_advances, item_spells) do
    for {spell, by_quest} <- quest_advances,
        not MapSet.member?(item_spells, spell),
        {quest_id, indexes} <- by_quest,
        {:ok, quest} <- [Store.get_quest(quest_id)],
        rows = for(key <- @quest_objective_keys, do: objective_row(Map.get(quest, key))),
        Enum.any?(rows, &match?(%{type: @activate_entity, data: ^spell}, &1)),
        index <- indexes,
        %{type: @activate_entity, id: id} <- [Enum.at(rows, index)],
        into: MapSet.new(),
        do: id
  end

  defp objective_row(id) when is_integer(id) and id > 0 do
    case Store.get_quest_objective(id) do
      {:ok, row} ->
        %{
          id: id,
          type: Map.get(row, :type),
          data: Map.get(row, :data, 0) || 0
        }

      _ ->
        nil
    end
  end

  defp objective_row(_id), do: nil

  @doc """
  Is QuestObjective `objective_id` an ActivateEntity that a quest ability advances
  (`self_advancing/2`)? It is done by casting that spell, not by coming to its marker
  (`BezgelorWorld.Quest.ObjectiveRules.location_objective?/1`).
  """
  @spec spell_advanced?(term()) :: boolean()
  def spell_advanced?(objective_id),
    do:
      MapSet.member?(index().spell_advanced, objective_id) or
        Map.has_key?(@designed_casts, objective_id)

  @doc "Does some spell's QuestAdvanceObjective effect (0x2A) name step `index` (from 0) of quest `quest_id`?"
  @spec advances?(non_neg_integer(), non_neg_integer()) :: boolean()
  def advances?(quest_id, index), do: MapSet.member?(index().advanced, {quest_id, index})

  @doc """
  The objective a designed quest ability's cast does (`@designed_casts`), or nil. For an ability of one step; the
  Veggie Cannon 34617 is five steps' and its script knows them.
  """
  @spec designed_cast_objective(non_neg_integer()) :: non_neg_integer() | nil
  def designed_cast_objective(spell4_id),
    do:
      Enum.find_value(@designed_casts, fn {objective, spell} ->
        if spell == spell4_id, do: objective
      end)

  @doc "The spells of the designed quest abilities (`@designed_casts`)."
  @spec designed_cast_spells() :: [non_neg_integer()]
  def designed_cast_spells, do: Map.values(@designed_casts)

  defp objective_spell(%{type: type, data: data}) when type in @spell_success_types and data > 0, do: data
  # Small Modifications (5625): the kill step still asks for the Aggression
  # Enhancer after the one-cast SpellSuccess step is finished.
  defp objective_spell(%{id: 8388}), do: 30_849
  # (Gates of Fire 7664, 8054: a recording has Call in Flank Tank beside both steps after the ride. Its cast does neither.)
  defp objective_spell(%{id: id}),
    do:
      Map.get(@designed_casts, id) || Map.get(@tracking_devices, id) || Map.get(@revealing, id) || Map.get(@climbing, id) ||
        Map.get(@blasters, id) || ZoneAbilities.spell_for(id) || FlankTanks.call_spell(id)

  @doc "Whether the player may cast quest spell `spell4_id` now."
  @spec allowed?(QuestLog.t(), non_neg_integer()) :: boolean()
  def allowed?(log, spell4_id),
    do: Enum.any?(wanted(log), fn {spell, _} -> spell == spell4_id end)

  @doc """
  Whether quest spell `spell4_id` can be cast in `area` (the player's WorldZone, nil when no zone is known of them): one of `@fires_in` only in its
  quest's zone, every other one anywhere this module knows of.
  """
  @spec fires_in?(non_neg_integer(), non_neg_integer() | nil) :: boolean()
  def fires_in?(spell4_id, area) do
    case @fires_in do
      %{^spell4_id => zone} -> is_integer(area) and (area == zone or zone in WorldZone.ancestors(area))
      _ -> true
    end
  end

  @doc "Whether an open shortcut is a spell cast or uses one of the given item IDs."
  @spec cast_source(QuestLog.t(), non_neg_integer()) ::
          :spell | {:item, nonempty_list(pos_integer())} | nil
  def cast_source(log, spell4_id) do
    Enum.reduce_while(wanted(log), nil, fn
      {^spell4_id, objective_id}, _ ->
        case for({^spell4_id, item_id} <- objective_items(objective_id), do: item_id) do
          [] -> {:cont, :spell}
          ids -> {:halt, {:item, ids}}
        end

      _, result ->
        {:cont, result}
    end)
  end

  @doc """
  ServerQuestSpellShortcut packets (`{:player, opcode, binary}`, as
  `BezgelorWorld.Zone.PlayerQuests` returns them) for the change from `old` to
  `new`: removals first, then additions.
  """
  @spec packets(MapSet.t(shortcut()), MapSet.t(shortcut())) :: [{:player, atom(), binary()}]
  def packets(old, new) do
    {removals, additions} = split_packets(old, new)
    removals ++ additions
  end

  @doc """
  `packets/2` as `{removals, additions}`, for a caller that sends the quest log's own packets
  between them (`BezgelorWorld.Zone.PlayerQuests`): the stock QuestLog redraws the selected
  quest on every objective update and draws a spell row for each objective the client holds a
  shortcut for, done or not, so a shortcut must leave before the update that finishes its
  objective (#1954).

  The button of a device on the quest's own line (`@quest_line_devices`) comes with the removals: the tracker puts its row
  over the steps, as in the recordings, only when it knows the button as it first draws the quest, and under them otherwise.
  """
  @spec split_packets(MapSet.t(shortcut()), MapSet.t(shortcut())) ::
          {[{:player, atom(), binary()}], [{:player, atom(), binary()}]}
  def split_packets(old, new) do
    {old, new} = {tracker(old), tracker(new)}
    removed = MapSet.difference(old, new) |> Enum.sort()
    added = MapSet.difference(new, old) |> Enum.sort()
    {first, added} = Enum.split_with(added, fn {_spell, _reason, source} -> is_map_key(@quest_line_devices, source) end)
    {Enum.map(removed, &packet(&1, false)) ++ Enum.map(first, &packet(&1, true)), Enum.map(added, &packet(&1, true))}
  end

  # The tracker's shortcuts for a set of `{spell4_id, objective_id}`: `{spell4_id, reason, source}`,
  # on the objective, or on its quest when the objective is hidden (the tracker draws no row for it) or the device
  # belongs to the quest (`@quest_line_devices`).
  defp tracker(shortcuts) do
    hidden = Map.merge(index().hidden, @quest_line_steps)

    for {spell4_id, objective_id} <- shortcuts, into: MapSet.new() do
      case Map.fetch(hidden, objective_id) do
        {:ok, quest_id} -> {spell4_id, ServerQuestSpellShortcut.reason_quest(), quest_id}
        :error -> {spell4_id, ServerQuestSpellShortcut.reason_objective(), objective_id}
      end
    end
  end

  @doc "All shortcuts of `log` as add packets (world entry)."
  @spec entry_packets(QuestLog.t()) :: [{atom(), binary()}]
  def entry_packets(log),
    do: for({:player, opcode, data} <- packets(MapSet.new(), wanted(log)), do: {opcode, data})

  defp packet({spell4_id, reason, source_id}, add) do
    packet = %ServerQuestSpellShortcut{
      spell4_id: spell4_id,
      reason: reason,
      source_id: source_id,
      add: add
    }

    {:ok, writer} = ServerQuestSpellShortcut.write(packet, BezgelorProtocol.PacketWriter.new())
    {:player, ServerQuestSpellShortcut.opcode(), BezgelorProtocol.PacketWriter.to_binary(writer)}
  end
end
