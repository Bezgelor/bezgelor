defmodule BezgelorWorld.Quest.ObjectiveRules do
  @moduledoc """
  Which quest objectives a player's action advances.

  NexusForever updates objectives by `(QuestObjectiveType, data)` only, with
  `data` a Creature2 id (KillCreature, TalkTo, ActivateEntity, ...) or a
  TargetGroup id (KillTargetGroup(s), TalkToTargetGroup, ActivateTargetGroup).
  The client data has more shapes than that, so the rules here also cover:

    * **`data` 0 with `targetGroupIdRewardPane`**: the objective's creatures are
      that TargetGroup's (e.g. "Rescue Exile Prisoners", QuestObjective 4745:
      ActivateEntity, data 0, TargetGroup 7261 = Imprisoned Survivor 14124).
      In the starting zones 89 ActivateEntity objectives are like this; 27 of
      the groups are activatable objects, 62 are creatures to kill, escort or
      talk to, so activation, a kill and an interaction all count. A kill does
      not count for a step whose units are some that a use advances and some that
      nothing uses (`done_by_use?/1`), nor for a unit that a TalkTo step of the
      quest names and no KillCreature step does (`talked_to?/2`). Where the text
      names a creature it is in the group (42 of 54; the others name the quest giver).
    * **`data` a TargetGroup for a creature type** (QuestObjective 4880:
      ActivateEntity, data = targetGroupIdRewardPane = 2143, the Captive Exile
      Soldiers 12537/21015/21016; 8565, data = 2815 with no targetGroupIdRewardPane).
    * **VirtualCollect (32)**, data a VirtualItem: progresses when the player
      activates a creature of the objective's TargetGroup, or picks up what the kill of one
      left, or the use of one that holds the item (`BezgelorWorld.Quest.KillDrops`, `use_leaves?/2`). Hidden objectives
      count the kill itself. Digging up a Dirt Pile (34794) does not count for 13216, what it uncovers does
      (`passed_over?/2`).
      Examples include TargetGroup 4372 (crate 12919) and TargetGroup 4985
      (Frostbite and Crystal Guardian). The virtual item itself is only a
      name and an icon (VirtualItem.tbl); nothing is put in the inventory. For the objectives
      of `looted?/1` the unit drops the virtual item instead, as a pinata the player loots, and
      the loot is the progress (`BezgelorWorld.Zone.Loot.virtual_dropped/4`).
      A unit that only covers what is collected (`covers?/2`) counts for nothing itself.
    * **Unknown10 (10)**, data a TargetGroup of activatable objects ("Overload
      the Dominion Cannons", TargetGroup 1322 = Dominion Cannon 11251, which
      has an activate spell): progresses on activation. With `data` 0 the
      objective's own TargetGroup names the units, which may be killed rather
      than used ("Caretaker Showdown" 6972: "Destroy the Power Core", data 0,
      TargetGroup 4021 = Power Core 33721): a kill or an activation counts.
    * **GatheResource (21)**, data a creature to harvest or destroy: on
      activation or kill.
    * **ClientSideInteraction (28)**, `data` a ClientSideInteraction id (217:
      interactionType 5, 5 taps in 3 s; 218: hold 8 s), TargetGroup the units
      to do it to ("Rescue Kidnapped Rustics from the cages in Deadstar
      Ravine": the Marauder Cages, whose activate spell is the generic
      instant activation 1817, not a CSI). What starts the interaction on the
      client is not in the client tables (the QuestObjective names the CSI,
      the cage's own spell doesn't), so activating a unit of the TargetGroup
      is the designed reading: it counts like ActivateEntity does.
    * **Unknown15 (15)**, "kill a cluster": the units of a group that stand
      together, all of which have to be dead (`BezgelorWorld.Quest.KillClusters`
      says which and why; `data`, a cluster of the retail server, names none).
      `matches?/3` says that a unit is one of them; whether it was the last is the
      zone's to say (`BezgelorWorld.Zone.KillClusters.standing/3`).

  `event` is `{:kill | :activate | :interact, creature_id}`; `groups` the
  TargetGroups the creature belongs to, directly or through a group of groups
  (`BezgelorWorld.Quest.Relations.target_groups/1`).

  CollectItem (4) with a TargetGroup is handled by the zone as a drop (see
  `BezgelorWorld.Zone.PlayerQuests.quest_drops/2`), not here.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.KillClusters

  # QuestObjectiveType
  @kill_creature 2
  @talk_to 3
  @activate_entity 5
  @kill_target_groups 8
  @activate_entity2 9
  @unknown10 10
  @succeed_csi 12
  @activate_target_group_checklist 14
  @unknown15 15
  @kill_target_group 16
  # EnterZone (NexusForever: "data = ZoneId"): enter a WorldZone, often by riding something
  # ("Enter Exo-Lab 79 using the Eldan Teleporter", "Use a Taxi Kiosk in Gallow to fly to
  # Thayd"). Credited on arrival in `data` (`destination_zone/1`); its map marker counts only
  # when `data` names no WorldZone.
  @enter_zone 17
  @talk_to_target_group 18
  @gather_resource 21
  @enter_area 22
  @csi_objective 28
  @complete_event 25
  @activate_target_group 23
  @virtual_collect 32
  @kill_creature2 46

  # The Combat Training Room's dummies are credited by the room's script, not by
  # pressing F on or talking to them (BezgelorWorld.Scripts.CombatTrainingRoom.dummies/0).
  @scripted_dummies [70_966, 70_967, 70_968, 70_975, 71_382, 71_386]

  # VirtualCollect objectives whose unit drops the virtual item for the player to loot, rather than
  # counting the use itself (from recordings of the retail quest; docs/design/designed-values.md,
  # Quests, "Marauder pieces dropped as loot"): the Pantaloons from the Clothesline, the Gloves from the
  # Pugilist, the Boots from the Footlocker and the Jacket from the Drunkard of "So, Ye Wanna Be a Pirate"
  # (10587: 21444, 21457, 21458, 21459; 10592: 21460, 21463, 21462, 21461).
  @looted_objectives MapSet.new([21_444, 21_457, 21_458, 21_459, 21_460, 21_461, 21_462, 21_463])

  # Steps of `event_success_objectives/0` that keep their marker as well while their event has no success in
  # production: Infestation's 19346 (10127). Event 95 has 6 production runs, all reset (2026-12-08), and the walk
  # past its marker 16586 is the only route that ever completed the quest (review 8). Take it out once a run succeeds.
  @event_success_keeps_marker [19_346]

  @doc """
  Is `objective` a VirtualCollect whose unit drops its virtual item as loot (the pick-up is the
  progress, `PlayerQuests.virtual_drops/2`) rather than counting the use?
  """
  @spec looted?(map()) :: boolean()
  def looted?(%{id: id}), do: MapSet.member?(@looted_objectives, id)
  def looted?(_objective), do: false

  # VirtualCollect objective => the unit of its TargetGroup that covers what is collected. "Recover
  # $(vitem=314) from beneath $m(creature=34714)" (Rocks Fall, Everyone Dies 7143): the remains come from
  # the Dead Lopps of the same group, whose activation reads "Recovering Lopp Body", and destroying the
  # Sandstone uncovers one (`BezgelorWorld.Scripts.LoppsBeneathSandstones`). Of the client's VirtualCollect
  # objectives whose group holds both units to fight and collectables, the only one that says "from beneath".
  @covers %{13_184 => 34_714}

  @doc """
  Does the unit `creature_id` only cover what `objective` collects? Its kill then does not count: what
  it uncovers does.
  """
  @spec covers?(map(), non_neg_integer()) :: boolean()
  def covers?(objective, creature_id),
    do: Map.get(@covers, Map.get(objective, :id)) == creature_id

  @doc """
  Is the creature used by pressing F with no activate spell (Creature2
  `spell4IdActivate00-03` all 0)? Such a unit is used with ClientActivateUnit rather than
  ClientActivateUnitCast. The client offers the press for

    * an activation prompt (`localizedTextIdActivateSpellText`, "Collecting");
    * a datacube or a journal volume (`datacubeId`, `datacubeVolumeId`): the "Datacube"
      activation, entry 38 of the client's table at 0x140c48150, which 0x140479560 sets while
      the character doesn't have that datacube (part) yet (0x1404a8180) and whose handler
      (0x14039d4a0) sends ClientActivateUnit for a unit without an activate spell. "Access the
      Eldan Datacube" (5907, QuestObjective 8884) names the datacube "Skeletal Catalyst"
      (40187, Datacube 230, whose WorldLocation2 48020 is the objective's marker 19452).

  Units with none of these (a quest giver, a training dummy) can't be activated at all.
  """
  @spec spell_less?(non_neg_integer()) :: boolean()
  def spell_less?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        no_activate_spell?(creature) and (prompt?(creature) or datacube?(creature))

      _ ->
        false
    end
  end

  defp no_activate_spell?(creature),
    do:
      Enum.all?(0..3, &((Map.get(creature, String.to_atom("spell4IdActivate0#{&1}")) || 0) == 0))

  defp prompt?(creature), do: (Map.get(creature, :localizedTextIdActivateSpellText) || 0) != 0

  defp datacube?(creature),
    do:
      (Map.get(creature, :datacubeId) || 0) != 0 or
        (Map.get(creature, :datacubeVolumeId) || 0) != 0

  # A vehicle the client offers to board (BezgelorWorld.Zone.VehicleSeats): boarding uses it.
  defp boardable?(creature),
    do:
      BezgelorWorld.Zone.VehicleSeats.vehicle(
        Map.get(creature, :ID) || Map.get(creature, :id) || 0
      ) != nil

  # -- touch collectables ---------------------------------------------------------

  @collectable_unit 8

  @doc """
  Is `creature_id` a collectable that is taken by touch too: a CollectableUnit (Creature2 CreationTypeEnum 8) with no
  activate spell, activation prompt, prompt of its own (`press_collectable?/1`) or datacube, in the reward pane of a
  VirtualCollect objective that holds only such units? No quest has one in the client tables. The reward pane of an Item or
  Collect challenge that holds only such units names a challenge one: the Data Beacon (33085) of "Record Time" (315, pane
  5336), the one such (issue #982).
  It is collected by running into it, and by the client's "Collect" (`collected_unit?/1`). Designed
  (docs/design/designed-values.md, Quests).
  """
  @spec touch_collectable?(non_neg_integer()) :: boolean()
  def touch_collectable?(creature_id), do: MapSet.member?(touch_collectables(), creature_id)

  @doc "Every creature `touch_collectable?/1` names, built once from the client tables."
  @spec touch_collectables() :: MapSet.t()
  def touch_collectables do
    case :persistent_term.get({__MODULE__, :touch_collectables}, nil) do
      nil ->
        objectives = Store.list(:quest_objectives)

        units =
          build_touch_collectables(objectives)
          |> MapSet.union(challenge_touch_collectables())

        # Static data not loaded yet (a test without the Store): don't cache.
        if objectives != [], do: :persistent_term.put({__MODULE__, :touch_collectables}, units)
        units

      units ->
        units
    end
  end

  @doc """
  Is `creature_id` a unit whose "Collect" comes as ClientLootItem: a CollectableUnit (CreationTypeEnum 8, activation 26,
  WildStar64.exe 0x140479c54) without an activate spell (0x14039d0f0)? Whether the client offers the press (quest step,
  AnimState prerequisite, uiFlags: 0x140479560) is not asked here, and whether it counts is for the credit rules to say.
  """
  @spec collected_unit?(non_neg_integer()) :: boolean()
  def collected_unit?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} -> Map.get(creature, :CreationTypeEnum) == @collectable_unit and no_activate_spell?(creature)
      _ -> false
    end
  end

  @doc """
  Is `creature_id` a quest collectable that is pressed though it has no activate spell: one as `touch_collectable?/1` asks for,
  but with a prompt of its own (`genericStringGroupsIdInteractContext`)? "Collect Singed Pages" (The Burned Journal 7192,
  QuestObjective 13192, TargetGroup 8632 = 34983) is the one such in the client tables: prompt 26, "Collect". A recording
  of the live game (https://www.youtube.com/watch?v=zj7Ykms7Klo&t=1531) shows the button beside a page, and that riding up to
  one and standing beside it collects nothing (issue #3753). The client's "Collect" sends
  ClientLootItem naming the page, not an activation packet (WildStar64.exe 0x14039d0f0, for a unit without an activate spell).
  So is a collectable without an activate spell that `@virtual_named` gives an objective: the Incongruous Plushie (53556),
  whose key the client shows as "Activate".
  """
  @spec press_collectable?(non_neg_integer()) :: boolean()
  def press_collectable?(creature_id), do: MapSet.member?(press_collectables(), creature_id)

  @doc "Every creature `press_collectable?/1` names, built once from the client tables."
  @spec press_collectables() :: MapSet.t()
  def press_collectables do
    case :persistent_term.get({__MODULE__, :press_collectables}, nil) do
      nil ->
        objectives = Store.list(:quest_objectives)

        units =
          objectives
          |> virtual_collect_units(&(spell_less_collectable?(&1) and own_prompt?(&1)))
          |> MapSet.union(named_press_collectables())

        # Static data not loaded yet (a test without the Store): don't cache.
        if objectives != [], do: :persistent_term.put({__MODULE__, :press_collectables}, units)
        units

      units ->
        units
    end
  end

  defp build_touch_collectables(objectives), do: virtual_collect_units(objectives, &bare_collectable?/1)

  # Only where the whole reward pane is such units: a pane that also holds a unit with something to
  # press ("eldan relic fragment" 32819 beside its fellows) has its way already.
  defp virtual_collect_units(objectives, such?) do
    for %{type: @virtual_collect} = row <- objectives,
        group = Map.get(row, :targetGroupIdRewardPane, 0),
        group != 0,
        units = BezgelorData.Paths.target_group_creatures(group),
        units != [],
        Enum.all?(units, such?),
        unit <- units,
        into: MapSet.new(),
        do: unit
  end

  # Item (4) and Collect (5) challenges, whose pane's units count when used (`BezgelorWorld.Challenge`).
  @collect_challenge_types [4, 5]

  defp challenge_touch_collectables do
    for %{challengeTypeEnum: type} = row <- Store.list(:challenges),
        type in @collect_challenge_types,
        group = Map.get(row, :targetGroupIdRewardPane, 0),
        group != 0,
        units = BezgelorData.Paths.target_group_creatures(group),
        units != [],
        Enum.all?(units, &bare_collectable?/1),
        unit <- units,
        into: MapSet.new(),
        do: unit
  end

  defp bare_collectable?(creature_id), do: spell_less_collectable?(creature_id) and not own_prompt?(creature_id)

  # The prompt the client shows beside a unit in reach, by the unit's own row (GenericStringGroups).
  defp own_prompt?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} -> (Map.get(creature, :genericStringGroupsIdInteractContext) || 0) != 0
      _ -> false
    end
  end

  defp spell_less_collectable?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        Map.get(creature, :CreationTypeEnum) == @collectable_unit and no_activate_spell?(creature) and
          not prompt?(creature) and not datacube?(creature)

      _ ->
        false
    end
  end

  # -- units taken by touch ---------------------------------------------------------

  @doc """
  Is `creature_id` a unit a collection step has the player touch: one in the reward pane of a VirtualCollect (32) objective
  that holds only units a client gives its player nothing else to do to? Friendly To All, with nothing to press, cast, talk
  to or collect, and with every spell aimed at it refused (Creature2 `flags` bit 0, `BezgelorData.UnitFlags`). So the step is
  done by going into them (derived). In the client tables that is

    * the Loftite Crystal 28229 and the Pure Loftite Crystal 28233 of "Denser than Diamonds" (6184 and 6545, TargetGroup
      8172; GitHub #4527), which a recording of the live game shows taken so
      (https://www.youtube.com/watch?v=0TpuU-roO4M&t=1100, 18:20 to 19:41);
    * the Primal Air Anomaly 59392 of "Heartbreaker" (7770, 18078), as another shows
      (https://www.youtube.com/watch?v=8EfoXXA_Xxg&t=584, 9:59).

  A step that a script does itself (`BezgelorWorld.Script.Registry.owned_objective?/1`) is left to it: that of
  "Heartbreaker" is `BezgelorWorld.Scripts.Heartbreaker`'s, so its anomaly is not in the list. The unit is one a
  player passes through (`pass_through_unit?/1`), where its model hangs (`BezgelorWorld.Zone.PassThrough.body_trigger/1`).
  A touch breaks it for everybody, with the step open or not (`BezgelorWorld.Zone.PassThrough.breaks?/1`), and its kill
  counts nothing. docs/design/designed-values.md, Quests.
  """
  @spec touched_unit?(non_neg_integer()) :: boolean()
  def touched_unit?(creature_id), do: MapSet.member?(touched_units(), creature_id)

  @doc "Every `touched_unit?/1`, built once from the client tables."
  @spec touched_units() :: MapSet.t()
  def touched_units do
    case :persistent_term.get({__MODULE__, :touched_units}, nil) do
      nil ->
        objectives = Store.list(:quest_objectives)

        units =
          objectives
          |> Enum.reject(&BezgelorWorld.Script.Registry.owned_objective?(&1.id))
          |> virtual_collect_units(&only_touched?/1)

        # Static data not loaded yet (a test without the Store): don't cache.
        if objectives != [], do: :persistent_term.put({__MODULE__, :touched_units}, units)
        units

      units ->
        units
    end
  end

  defp only_touched?(creature_id),
    do: gatherable?(creature_id) and not own_prompt?(creature_id) and refuses_spells?(creature_id)

  # The client refuses a spell at such a unit unless the spell names it (0x1403b2240, `BezgelorData.UnitFlags`).
  defp refuses_spells?(creature_id) do
    case BezgelorData.UnitFlags.shown(creature_id) do
      {flags, _ui_flags} -> Bitwise.band(flags, 1) != 0
      nil -> false
    end
  end

  # Two Creature2 rows that read the same name ("Wrathbone" for 67944 and 71226): the form of a
  # creature at another difficulty or tier. Without a resolvable name they are not the same.
  defp same_name?(a, b) do
    with {:ok, ca} <- Store.get_creature_full(a),
         {:ok, cb} <- Store.get_creature_full(b),
         name when is_binary(name) <- BezgelorData.Names.text(Map.get(ca, :localizedTextIdName)) do
      name == BezgelorData.Names.text(Map.get(cb, :localizedTextIdName))
    else
      _ -> false
    end
  end

  defp creature?(id), do: match?({:ok, _}, Store.get_creature_full(id))

  # Indigenous Mapping's release objectives use the subzone-gated Spell4 36553.
  # The same ID names the Savage Coast Radar Dish in Creature2, not a credit unit for this quest.
  @mapjabbit_steps [12_893, 12_863, 12_894, 12_895]

  # Kill steps done only by the last of their group's units (designed, docs/design/designed-values.md, "Exo-Lab
  # 14's Purifiers come when the Avatar Control Panel is used"): "Eliminate the Purifiers" (6883, Breaching Security
  # 4828, count 1 of TargetGroup 10963) is done by Purifier Mark II (21571), which comes when Mark I (21009) is dead
  # (`Scripts.ExoLab14Purifiers`); Mark I's kill ended the step before Mark II came (client test).
  @last_kill_only %{6883 => 21_571}

  @doc """
  Whether `event` advances `objective` (a `BezgelorWorld.Quest.Info` objective). An objective a script
  does itself (`BezgelorWorld.Script.Registry.owned_objective?/1`) is advanced by no event here, nor is one that is a
  holdout (`BezgelorData.QuestHoldouts`): using a stone of "Sanctuary Enshrined" starts its defence, which does the step.
  The same goes for the step the player sees while hidden ones are the holdouts ("Light the Rations Flare", "Supply Drop").
  """
  @spec matches?(map(), {atom(), non_neg_integer()}, [non_neg_integer()] | MapSet.t()) ::
          boolean()
  def matches?(objective, event, groups) do
    not BezgelorWorld.Script.Registry.owned_objective?(Map.get(objective, :id)) and
      not BezgelorWorld.Quest.ResidenceSteps.housing_step?(objective) and
      event_matches?(objective, event, groups) and
      not BezgelorData.QuestHoldouts.holdout?(Map.get(objective, :id)) and
      not BezgelorData.QuestHoldouts.shown?(Map.get(objective, :id))
  end

  defp event_matches?(_objective, {kind, creature_id}, _groups)
       when kind in [:activate, :interact] and creature_id in @scripted_dummies,
       do: false

  defp event_matches?(%{id: id}, _event, _groups) when id in @mapjabbit_steps, do: false

  # Watcher's Warning counts the horn's activation of a hypnotized animal, not coming up to it either
  # (`other_rule?/2`).
  @horn_step 10_304
  defp event_matches?(%{id: @horn_step}, {kind, _}, _groups) when kind in [:kill, :interact], do: false

  # Bug Sweep's listening devices (5074; GitHub #3742) are destroyed with the Covert-A-Tron alone. A player's area spell killed
  # one, which counted, and took it from everybody (`BezgelorWorld.Scripts.CovertATron`).
  @device_steps [7272, 7491, 7492]
  defp event_matches?(%{id: id}, {kind, _}, _groups) when id in @device_steps and kind in [:kill, :interact], do: false

  # A kill step whose group holds units that come one after the other, where only the last ends it
  # (`@last_kill_only`).
  defp event_matches?(%{id: id}, {:kill, creature_id}, _groups)
       when is_map_key(@last_kill_only, id) and creature_id != :erlang.map_get(id, @last_kill_only),
       do: false

  # A step with a tool is done with the tool, never by killing its unit (`tool_only?/1`).
  defp event_matches?(%{id: _} = objective, {:kill, _} = event, groups) do
    not tool_only?(objective) and general_match?(objective, event, groups)
  end

  defp event_matches?(objective, event, groups), do: general_match?(objective, event, groups)

  # An escort or a watch is done when its unit arrives, a ride when the vehicle sets its rider down
  # (BezgelorWorld.Escorts, bez-yvb): talking to Calidor, killing the siege tank or using one of the
  # tour's sights does not count it.
  defp general_match?(%{id: objective_id} = objective, event, groups) do
    not BezgelorWorld.Escorts.on_arrival?(objective_id) and is_nil(activation_order(objective)) and
      not passed_over?(objective_id, event) and
      (unit_matches?(objective, event, groups) or boards?(objective, event) or
         designed_credit?(objective_id, event))
  end

  defp general_match?(objective, event, groups), do: unit_matches?(objective, event, groups)

  # -- steps done with a tool ---------------------------------------------------------

  # Steps on units the player can fight whose tool is an item the quest supplies: "Use the Experimental
  # Loftite Railgun against Dominion Analysts, Researchers, and Scientists" (Up, Up, and Away 3769), "Use the
  # Roan Prod on Galehorn Roan" (Roan, Roan on the Range 4748), "Use the Buzzbing Capture Device on a Honeysting
  # buzzbing" (Show and Tell 4766). The accept is refused when the item does not fit, and a lost, destroyed
  # or never received one is given again (`Zone.PlayerQuests`, `resupply/1`).
  @item_tool_steps [4849, 6589, 6606]

  @doc """
  Is `objective` done with its quest's tool alone (GitHub #923)? Steps of three types count the kill of their
  units as well as the use (ActivateEntity 5, Unknown10 10 and VirtualCollect 32), so a step whose units the player
  can fight was done by killing, and its tool was never needed. True for such a step with a quest ability
  (`BezgelorWorld.Quest.ZoneAbilities.tool_only?/1`) and for the three whose tool is an item the quest supplies. A kill
  step keeps its kills whatever ability it has (System Sweep 8582). A step done by using some of its units is
  `done_by_use?/1`.
  Designed: that the tool alone counts is our choice (docs/design/designed-values.md, "Quest abilities").
  """
  @spec tool_only?(map()) :: boolean()
  def tool_only?(%{id: id, type: type})
      when type in [@activate_entity, @unknown10, @virtual_collect],
      do:
        id in @item_tool_steps or
          BezgelorWorld.Quest.ZoneAbilities.tool_only?(id)

  def tool_only?(_objective), do: false

  # 17905 "Tazed a dawngrazer to death" (Get Along Little Dawngrazer 7191, hidden and optional).
  @by_chance_steps [17_905]

  @doc """
  Does `objective` record something that may not happen, so that it is not completed with its quest as other optional
  steps are? The client itself rings Rancher Rishka's call (CommunicatorMessages 6866: the poor beast disliked the
  tool) when the hidden step of 7191 is done, so a player who killed no grazer would hear of one at the last use.
  Derived from the message's condition and words; no recording shows the quest done without a kill.
  """
  @spec by_chance?(map()) :: boolean()
  def by_chance?(%{id: id}), do: id in @by_chance_steps

  @doc """
  Does `objective`'s unit stay in the player's view once its tool was used on it? The tools that are only aimed at
  a unit (`ZoneAbilities.spends_unit?/1`: a used Blackheart Detonator goes on fighting) and the three quest items
  above, whose units the player can fight as well.
  """
  @spec keeps_unit?(map()) :: boolean()
  def keeps_unit?(%{id: id}) do
    spell = BezgelorWorld.Quest.ZoneAbilities.spell_for(id)

    id in @item_tool_steps or
      (spell != nil and not BezgelorWorld.Quest.ZoneAbilities.spends_unit?(spell))
  end

  # Kill objectives of which one unit of the TargetGroup counts alone: objective id => creature id.
  # "WANTED: Bashing the Beastlord" (8110), "Kill Beastlord Renkel and his pets" (14657, count 1): TargetGroup 5232 is
  # Renkel 40736 and his pets 40737 and 40738. In a retail recording both pets die and the quest stays open until
  # Renkel's death (docs/design/designed-values.md, Quests; GitHub #1926).
  @sole_kill_units %{14_657 => 40_736}

  # Units of a step's TargetGroup whose use counts nothing: what they uncover does. Objective id => creature id.
  # "Buried Shinies! Exploding Mines!" (7149): the Dirt Pile 34794, which hides a treasure to take or a Venomtip Lootback
  # to fight (`BezgelorWorld.Scripts.BuriedShinies`). In a retail recording the tracker stands still through the dig and
  # rises as the treasure is taken (docs/design/designed-values.md, Quests; GitHub #3465).
  # Components for Life (8994) and Perfect Blemishes (9002): the hole 52619, used for the step before. The samples come
  # from the Grimwort and its parasites (`BezgelorWorld.Scripts.TerrainTremors`): in a retail recording the tracker stands
  # at 0 after two holes (docs/design/designed-values.md, Terrain Tremors; GitHub #3428).
  # Aqua Hysteria (9374): the Ikthian Vent 59001, which throws its opener past the Aquaplasm Sample the step wants
  # (`BezgelorWorld.Scripts.AquaHysteria`): in a retail recording the tracker rises as the sample is taken, 1.5 s or more
  # after each opening (docs/design/designed-values.md, Ikthian Vents).
  @uncovering_units %{13_216 => 34_794, 16_322 => 52_619, 16_512 => 52_619, 17_881 => 59_001}

  defp passed_over?(objective_id, {:kill, creature_id}),
    do: Map.get(@sole_kill_units, objective_id, creature_id) != creature_id

  defp passed_over?(objective_id, {:activate, creature_id}),
    do: Map.get(@uncovering_units, objective_id) == creature_id

  defp passed_over?(_objective_id, _event), do: false

  @doc """
  Whether `creature_id` is a unit of the step's TargetGroup that is fought with the step though its own death does not
  count for it: Beastlord Renkel's pets (`@sole_kill_units`), Purifier Mark I (`@last_kill_only`) and the Sandstone
  that covers what is collected (`covers?/2`). `matches?/3` is false for their kill, so
  `BezgelorWorld.Faction.kill_target?/1`, which reads the steps for the units a player fights, asks this too.
  """
  @spec fought_without_credit?(map(), non_neg_integer(), [non_neg_integer()] | MapSet.t()) :: boolean()
  def fought_without_credit?(%{id: id} = objective, creature_id, groups)
      when is_map_key(@sole_kill_units, id) or is_map_key(@last_kill_only, id) do
    credited = Map.get(@sole_kill_units, id) || Map.get(@last_kill_only, id)
    creature_id != credited and Enum.any?([objective.data, objective.target_group], &(&1 in groups))
  end

  def fought_without_credit?(objective, creature_id, _groups), do: covers?(objective, creature_id)

  # -- units used in a set order ------------------------------------------------------

  # "Recalibrate the Electric Defense Perimeter Stations in Mistymurk Camp in this order: 4, 2, 5, 1, 3"
  @order_text ~r/\bin this order:\s*(\d+(?:\s*,\s*\d+)+)/i
  # "EDP Station 4"
  @numbered_name ~r/\s(\d+)\s*$/

  @doc """
  The creatures of `objective`'s TargetGroup in the order its text says to use them, or nil.

  Bug Zapper (6891, #1447), QuestObjective 12587: ActivateEntity, `data` 0, count 1, TargetGroup 3865 (the
  EDP Stations 1-5, Creature2 32572 and 32744-32747, and the station's combat vignette 33158), text
  "Recalibrate the Electric Defense Perimeter Stations in Mistymurk Camp in this order: 4, 2, 5, 1, 3". Nothing
  in the QuestObjective row holds the order or a count of five: the stations share one activate spell (36401,
  a single Activate effect) and one objective index (`questAnimObjectiveIndex` 1), so retail's server script
  kept the order. The text gives it, and each station's name gives its number ("EDP Station 4"). An
  objective with an order is credited by `BezgelorWorld.Zone.PlayerQuests` when its last unit is used in
  order, never by `matches?/3`. Of the client's quest objectives only 12587 states its order this way.

  nil unless the text has "in this order: <numbers>" and each number names exactly one unit of the group.
  """
  @spec activation_order(map()) :: [non_neg_integer()] | nil
  def activation_order(%{id: objective_id} = objective) when is_integer(objective_id) do
    case Map.get(objective, :target_group, 0) do
      group when is_integer(group) and group > 0 ->
        key = {__MODULE__, :activation_order, objective_id}

        case :persistent_term.get(key, :unknown) do
          :unknown ->
            case read_activation_order(objective_id, group) do
              :not_loaded ->
                nil

              order ->
                :persistent_term.put(key, order)
                order
            end

          order ->
            order
        end

      _ ->
        nil
    end
  end

  def activation_order(_objective), do: nil

  defp read_activation_order(objective_id, group) do
    with {:ok, row} <- Store.get_quest_objective(objective_id) do
      with {:ok, text} when is_binary(text) <-
             BezgelorData.get_text(Map.get(row, :localizedTextIdFull) || 0),
           [_, numbers] <- Regex.run(@order_text, text) do
        numbered = numbered_units(group)

        order =
          for n <- String.split(numbers, ","),
              do: Map.get(numbered, String.to_integer(String.trim(n)), [])

        if Enum.all?(order, &match?([_], &1)), do: Enum.map(order, &hd/1)
      else
        _ -> nil
      end
    else
      _ -> :not_loaded
    end
  end

  # Number in the unit's name => the creatures of `group` with that name number.
  defp numbered_units(group) do
    for id <- BezgelorData.Paths.target_group_creatures(group),
        {:ok, creature} <- [Store.get_creature_full(id)],
        name when is_binary(name) <-
          [BezgelorData.Names.text(Map.get(creature, :localizedTextIdName))],
        [_, n] <- [Regex.run(@numbered_name, name)],
        reduce: %{} do
      acc -> Map.update(acc, String.to_integer(n), [id], &(&1 ++ [id]))
    end
  end

  # -- emotes -----------------------------------------------------------------------

  # Words that play an emote: `universalCommand00/01` of the Emotes table, which are the same in
  # every language ("shout", "kneel", "makeitrain").
  @emote_slash ~r/\/(\w+)/
  # "Shout at ...", "Kneel before ...", "Bow toward ...": the objective's first word names the emote.
  @emote_lead ~r/^\s*(\w+)\s+(?:at|before|toward|towards)\b/i

  @doc """
  Does the player's emote `emote_id` (ClientEmote, an Emotes id) aimed at creature `creature_id`
  advance `objective`? True when the objective's text names that emote and the creature is one
  the objective names (as an activation or a talk would: `matches?/3`).

  What marks an emote objective: nothing in the QuestObjective row ("Shout at Tempest Refuge
  Citizens", 7562: ActivateEntity, `data` a Prerequisite, TargetGroup 7619; "Perform a /kneel
  before the Spectre of Despair", 18563: ActivateEntity, TargetGroup 10997) says which emote it
  wants; the text does. `emote_ids/1` reads it: a "/command" in the full or short text, or a text
  that starts "<command> at|before|toward ...". Of the 1,556 ActivateEntity rows this finds 17
  objectives (the Tempest Refuge citizens, the Fate's Landing shrines, the Deadwind and
  Whitevale /makeitrain, /threaten and /fear targets), every one of them an emote by its text.
  An objective with neither `data` nor a TargetGroup names its unit only in its text
  (`$(creature=65412)`): that creature counts.
  Designed reading: docs/design/designed-values.md, Quests.
  """
  @spec emote_matches?(
          map(),
          non_neg_integer(),
          non_neg_integer(),
          [non_neg_integer()] | MapSet.t()
        ) ::
          boolean()
  def emote_matches?(objective, creature_id, emote_id, groups) do
    MapSet.member?(emote_ids(objective), emote_id) and
      (unit_matches?(objective, {:activate, creature_id}, groups) or
         unit_matches?(objective, {:interact, creature_id}, groups) or
         text_names?(objective, creature_id))
  end

  # An objective with neither `data` nor a TargetGroup names its unit only in its text
  # ("Perform a /drink before the $(creature=65412) ...", 18573, a repeat of 18564 with the
  # group dropped): the creature in the text is the target.
  defp text_names?(%{id: _} = objective, creature_id) do
    Map.get(objective, :data, 0) in [0, nil] and Map.get(objective, :target_group, 0) in [0, nil] and
      text_creature?(objective, creature_id, ~r/\$[mp]?\(creature=(\d+)\)/)
  end

  defp text_names?(_objective, _creature_id), do: false

  # A VirtualCollect (32) with no TargetGroup and no unit the client ties to it names where its
  # virtual item comes from only in its text (creature 58900 for quest 7759 and creature
  # 27743 for objective 18496). `data` identifies the virtual item. Using or killing the
  # creature the text names serves the step, as a TargetGroup's creature does, except where using
  # that unit drops the item as loot (`looted?/1`: the loot is the progress).
  defp virtual_text_names?(objective, creature_id),
    do: not looted?(objective) and creature_id in virtual_collect_text_units(objective)

  @nests %{53_549 => 2, 53_550 => 3}

  # The Fence Control Panels of "Leave No Man Behind" (4799): the step counts the captives freed, and each panel opens a
  # pen with four.
  @captives_freed %{22_429 => 4}

  # The primal crystals of Tanglevine Village and the VirtualItem each is made of: Focus, Power and Life.
  @crystals %{38_425 => 443, 38_445 => 444, 38_446 => 445}
  @crystal_items Map.values(@crystals)
  @crystal_pieces 10

  @doc """
  The virtual item a primal crystal of "Power Denied" (7728) and "Cut Off the Source" (7729) is made of, nil for any
  other creature. One broken crystal does its whole step: in a recording the tracker stays at 0% while fragments fall,
  and the step is done as the crystal bursts, with a full inventory too
  (https://www.youtube.com/watch?v=4euUaA8luac&t=1864 and &t=1969).
  """
  @spec crystal_item(non_neg_integer()) :: pos_integer() | nil
  def crystal_item(creature_id), do: Map.get(@crystals, creature_id)

  @doc "Is `objective` the fragments of a primal crystal (`crystal_item/1`), done by breaking it?"
  @spec crystal?(map()) :: boolean()
  def crystal?(%{type: @virtual_collect, data: item}), do: item in @crystal_items
  def crystal?(_objective), do: false

  @doc """
  How many a used object counts for a step that counts what it holds (`counts_pieces?/1`) when no `collected` row draws the
  number (`BezgelorWorld.Quest.KillDrops.collected_pieces/2`): 1, but for the nests of "Eager Egg Hunt"
  (9304), whose Creature2 rows the client describes as "Vind Eggs (1)", "(2)" and "(3)" (53548, 53549, 53550). The
  archive has four places of the first and six of the others, which share the name "Vind Eggs"; taken as the second they
  make the sixteen eggs the step asks for (derived). A primal crystal holds all ten fragments of its step
  (`crystal_item/1`).

  The Fence Control Panel (22429) of "Leave No Man Behind" (4799) counts four for its step, which is of another type
  (`counts_pieces?/1`): "Free captive Exiles" goes to 40 % and 80 % and is done with the third panel in a recording of the
  retail quest (https://www.youtube.com/watch?v=YF28O2IInvY&t=6463), and the capture has six panels, each at a pen of four.
  """
  @spec pieces(non_neg_integer()) :: pos_integer()
  def pieces(creature_id) when is_map_key(@crystals, creature_id), do: @crystal_pieces
  def pieces(creature_id), do: Map.get(@nests, creature_id) || Map.get(@captives_freed, creature_id, 1)

  @doc "Does `objective` count what a used unit holds (`pieces/1`) and not the use as one?"
  @spec counts_pieces?(map()) :: boolean()
  def counts_pieces?(%{type: @virtual_collect}), do: true
  def counts_pieces?(%{type: @succeed_csi, data: data}), do: is_map_key(@captives_freed, data)
  def counts_pieces?(_objective), do: false

  @doc """
  The units Jabbithole recorded for the quest of a VirtualCollect (32) objective that names none (no
  TargetGroup, no creature in its text): `%{kill: [Creature2], use: [Creature2]}`, the creatures killed
  and the objects used for its virtual item (`virtual_collect_reference.json`, written by
  `tools/ground_truth/jabbithole_virtual_collect.py`; provenance reference, the ids matched by name).
  Two objectives are listed here instead (derived). "Preventative Medicine" (9298, 17780) names its vials by id and the
  "Toxiplast Chua" only by name: the Biotech and the Microchemist of the Focus of Air Control Site. "Incongruous
  Implications" (9276, 17741) names its items not at all: the four objects "Incongruous ..." of the West Glen, whose
  visibility prerequisite (23703) names the quest.
  Empty lists for an objective in neither.
  """
  @virtual_named %{
    17_780 => %{kill: [17_911, 17_913], use: []},
    17_741 => %{kill: [], use: [53_556, 53_558, 53_568, 53_569]}
  }

  @spec virtual_collect_reference(map()) :: %{kill: [non_neg_integer()], use: [non_neg_integer()]}
  def virtual_collect_reference(%{id: id, type: @virtual_collect}),
    do: Map.get(@virtual_named, id) || Map.get(virtual_references(), id, %{kill: [], use: []})

  def virtual_collect_reference(_objective), do: %{kill: [], use: []}

  # The units `@virtual_named` gives an objective that names none: the "Incongruous Plushie" (53556) of 9276 has no activate
  # spell, its three fellows have one. The client writes "Activate" beside it and sends ClientLootItem for the key (seen in
  # the client, 2026-12-27).
  defp named_press_collectables do
    for {_objective, %{use: units}} <- @virtual_named,
        unit <- units,
        spell_less_collectable?(unit),
        into: MapSet.new(),
        do: unit
  end

  @doc "The units used for virtual item `virtual_item_id` in a step that names none (`@virtual_named`), else none."
  @spec named_units(non_neg_integer()) :: [non_neg_integer()]
  def named_units(virtual_item_id) do
    for {objective_id, %{use: units}} <- @virtual_named,
        {:ok, %{data: ^virtual_item_id}} <- [Store.get(:quest_objectives, objective_id)],
        unit <- units,
        do: unit
  end

  @virtual_reference_file "virtual_collect_reference.json"

  defp virtual_references do
    case :persistent_term.get({__MODULE__, :virtual_references}, nil) do
      nil ->
        refs = load_virtual_references()
        :persistent_term.put({__MODULE__, :virtual_references}, refs)
        refs

      refs ->
        refs
    end
  end

  defp load_virtual_references do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @virtual_reference_file)

    with {:ok, body} <- File.read(path),
         {:ok, %{"objectives" => objectives}} <- Jason.decode(body) do
      for {id, %{"kill" => kill, "use" => use}} <- objectives,
          into: %{},
          do: {String.to_integer(id), %{kill: kill, use: use}}
    else
      _ -> %{}
    end
  end

  @doc """
  The creatures a VirtualCollect (32) objective with no TargetGroup names in its text, where its
  virtual item comes from (`$(creature=N)`, `$m(creature=N)`, `$creature=N`); `[]` for any other
  objective.
  """
  @spec virtual_collect_text_units(map()) :: [non_neg_integer()]
  def virtual_collect_text_units(%{id: _, type: @virtual_collect} = objective) do
    if Map.get(objective, :target_group, 0) in [0, nil],
      do: text_units(objective, ~r/\$[mp]?\(?creature=(\d+)/),
      else: []
  end

  def virtual_collect_text_units(_objective), do: []

  defp text_creature?(objective, creature_id, pattern),
    do: creature_id in text_units(objective, pattern)

  @doc "The creature ids `pattern` (with one capture) finds in an objective's full and short text."
  @spec text_units(map(), Regex.t()) :: [non_neg_integer()]
  def text_units(%{id: objective_id}, pattern) do
    case Store.get_quest_objective(objective_id) do
      {:ok, row} ->
        for key <- [:localizedTextIdFull, :localizedTextIdShort],
            {:ok, text} when is_binary(text) <- [BezgelorData.get_text(Map.get(row, key) || 0)],
            [_, id] <- Regex.scan(pattern, text),
            uniq: true,
            do: String.to_integer(id)

      _ ->
        []
    end
  end

  def text_units(_objective, _pattern), do: []

  @doc "Is `objective` one that an emote credits (its text names an emote, `emote_matches?/4`)?"
  @spec emote_objective?(map()) :: boolean()
  def emote_objective?(objective), do: MapSet.size(emote_ids(objective)) > 0

  @doc """
  The command word a player types to play the emote of `objective` (`"shout"`, from the Emotes table's
  `universalCommand00/01`, as `emote_ids/1` reads it), or `nil` when the objective is no emote objective.
  """
  @spec emote_command(map()) :: String.t() | nil
  def emote_command(%{id: objective_id}) when is_integer(objective_id) do
    commands = emote_commands()
    if map_size(commands) > 0, do: objective_id |> objective_emote_words(commands) |> List.first()
  end

  def emote_command(_objective), do: nil

  @doc """
  The Emotes ids that credit `objective` (see `emote_matches?/4`): empty for any objective whose
  text names no emote.
  """
  @spec emote_ids(map()) :: MapSet.t()
  def emote_ids(%{id: objective_id}) when is_integer(objective_id) do
    key = {__MODULE__, :emote_ids, objective_id}

    case :persistent_term.get(key, nil) do
      nil ->
        commands = emote_commands()
        ids = objective_emote_ids(objective_id, commands)
        # Static data not loaded yet (a test without the Store): don't cache.
        if map_size(commands) > 0, do: :persistent_term.put(key, ids)
        ids

      ids ->
        ids
    end
  end

  def emote_ids(_objective), do: MapSet.new()

  defp objective_emote_ids(objective_id, commands) when map_size(commands) > 0 do
    objective_id
    |> objective_emote_words(commands)
    |> Enum.flat_map(&Map.get(commands, &1, []))
    |> MapSet.new()
  end

  defp objective_emote_ids(_objective_id, _commands), do: MapSet.new()

  # The command words the objective's texts name, in text order (a word that is no command is dropped
  # by the caller's lookup).
  defp objective_emote_words(objective_id, commands) do
    case Store.get_quest_objective(objective_id) do
      {:ok, row} ->
        [:localizedTextIdFull, :localizedTextIdShort]
        |> Enum.flat_map(fn key ->
          case BezgelorData.get_text(Map.get(row, key) || 0) do
            {:ok, text} when is_binary(text) -> emote_words(text)
            _ -> []
          end
        end)
        |> Enum.filter(&Map.has_key?(commands, &1))

      _ ->
        []
    end
  end

  defp emote_words(text) do
    slashed = for [_, word] <- Regex.scan(@emote_slash, text), do: String.downcase(word)

    lead =
      case Regex.run(@emote_lead, text) do
        [_, word] -> [String.downcase(word)]
        _ -> []
      end

    slashed ++ lead
  end

  @doc """
  Build the lookup tables below now (each reads a client table whole), not in the zone that first
  needs them: the touch and press collectables, the units only touched, the animation stand-ins, the inert steps, the expedition
  success objectives, the emote commands, the units a quest talks to and the steps a fight does.
  """
  @spec warm() :: :ok
  def warm do
    touch_collectables()
    press_collectables()
    touched_units()
    anim_unit_steps()
    ride_steps()
    inert_steps()
    event_success_objectives()
    prime_event_success_objectives()
    BezgelorWorld.Quest.ContentSteps.veteran_adventure_steps()
    BezgelorWorld.Quest.ContentSteps.sim_core_steps()
    emote_ids(%{id: 0})
    talk_units()
    use_steps()
    fight_steps()
    :ok
  end

  # Command word => the Emotes ids it plays, from the Emotes table.
  defp emote_commands do
    case :persistent_term.get({__MODULE__, :emote_commands}, nil) do
      nil ->
        rows = Store.list(:emotes)

        commands =
          for row <- rows,
              key <- [:universalCommand00, :universalCommand01],
              word = Map.get(row, key),
              is_binary(word) and word != "",
              reduce: %{} do
            acc -> Map.update(acc, String.downcase(word), [row.id], &[row.id | &1])
          end

        if rows != [], do: :persistent_term.put({__MODULE__, :emote_commands}, commands)
        commands

      commands ->
        commands
    end
  end

  # Boarding a quest vehicle (an activation of it, BezgelorWorld.Zone.VehicleSeats) counts the
  # objective its route belongs to (vehicle_routes.json `objective_id`), whatever the objective's
  # TargetGroup holds: "Hop on $(creature=69791) for a tour of Illium" (18912) names Aexa's Tour Hot
  # Rod in its text, while its TargetGroup 12582 holds only the tour's sights (9898's 12558 holds its
  # Grinder too). bez-yvb. An EnterZone step is done in its zone, where the ride ends, not on
  # boarding: "Take the Hot Rod to Hycrest" (18949, WorldZone 38).
  defp boards?(%{id: objective_id} = objective, {:activate, creature_id}) do
    destination_zone(objective) == nil and
      (match?({:ok, %{objective_id: ^objective_id}}, Store.get_vehicle_route(creature_id)) or
         Map.get(ride_steps(), objective_id) == creature_id)
  end

  defp boards?(_objective, _event), do: false

  @doc """
  The ride steps with nothing but a text to say so, as objective id => the vehicle: an ActivateEntity with no
  `data` and no TargetGroup whose text names a creature that has a route (`vehicle_routes.json`). "Ride in
  $(creature=75504) to get to Deadstar Ravine" (21481 of "So, Ye Wanna Be a Pirate" 10587, 21484 of 10590; 21482 and
  21483 of the Dominion's 10592 and 10599, all four there are): Ish'amel's Leaky Blimp serves two quests, and a
  route names one step. They are done by boarding (`boards?/2`), not by coming to the marker the vehicle stands at
  (`location_objective?/1`). Built once from the client tables.
  """
  @spec ride_steps() :: %{non_neg_integer() => non_neg_integer()}
  def ride_steps do
    case :persistent_term.get({__MODULE__, :ride_steps}, nil) do
      nil ->
        rows = Store.list(:quest_objectives)

        steps =
          for %{type: @activate_entity, data: 0} = row <- rows,
              Map.get(row, :targetGroupIdRewardPane) in [0, nil],
              id = Map.get(row, :id) || Map.get(row, :ID),
              vehicle =
                Enum.find(
                  text_units(%{id: id}, ~r/\$[mp]?\(?creature=(\d+)/),
                  &match?({:ok, _}, Store.get_vehicle_route(&1))
                ),
              into: %{},
              do: {id, vehicle}

        # Static data not loaded yet (a test without the Store): don't cache.
        if rows != [], do: :persistent_term.put({__MODULE__, :ride_steps}, steps)
        steps

      steps ->
        steps
    end
  end

  # -- units the client ties to an objective --------------------------------------------

  # Creature2 questAnimObjectiveIndex for "every objective of the quest".
  @all_objectives 0xFFFFFFFF
  # Prerequisite type 43: objective `value` of quest `objectId` is active (`Spell.Prerequisite`).
  @objective_active 43

  @doc """
  Does activating `creature_id` advance `objective` as the unit the client ties to it in place of the
  objective's own units?

  A Creature2 row names the quest step it belongs to: `questAnimStateId` (a quest) and
  `questAnimObjectiveIndex` (the objective's index, or 0xFFFFFFFF for every objective, when the row's
  `prerequisiteIdAnimState` names the steps: its IsObjectiveActive (43) conditions on that quest). Such
  a unit stands in for an ActivateEntity (5) or VirtualCollect (32) objective when it has an activate
  spell and none of the objective's own units (`data` and its TargetGroup) has one: the client offers
  the cast on the stand-in and nothing on them.

    * "Stitched Together" (6623), 10298: TargetGroup 3556 is the Murdered Aurin 31009/31010 (a prompt,
      no spell); at 24 of their 25 spawns stands an Aurin Remains, 48395 or 48396 (spell 1817,
      `questAnimStateId` 6623, index 0), and the objective's text names 48395.
    * "Seeing is Believing" (6913), 12693: TargetGroup 7597 is the Disabled Augmentation Engine 32955
      (an empty prompt, no spell); 7 m from it stands the Augmentation Engine Main Control 51747
      (spell 1817, "Enabling Power", 6913 with every objective, `prerequisiteIdAnimState` 23786 =
      objective 1 or 2 active; objective 2 is a kill).

  Where an objective's own unit has a spell, the units tied to the same step are scenery that
  reacts to it ("Inspect Toric's schedule", 10306: the Schedule 30612 has its own spell; the command
  post's books 31123, 32124 ... are tied to the same step) and do not count. Of the 2,504 creatures with a
  `questAnimStateId`, the rule makes 27 stand-ins for 23 objectives (among them
  the cooking tutorials' supply cases, 2744 to 2755, and the Dirt Mounds of 8141). A reading of the client's link,
  docs/design/designed-values.md, Quests.
  """
  @spec anim_stand_in?(map(), non_neg_integer()) :: boolean()
  def anim_stand_in?(%{id: objective_id}, creature_id) when is_integer(objective_id) do
    case Map.get(anim_stand_ins(), creature_id) do
      nil -> false
      objectives -> MapSet.member?(objectives, objective_id)
    end
  end

  def anim_stand_in?(_objective, _creature_id), do: false

  @doc "Does a unit stand in for `objective` (`anim_stand_in?/2`) for some creature?"
  @spec anim_tied?(map()) :: boolean()
  def anim_tied?(%{id: objective_id}),
    do: Enum.any?(anim_stand_ins(), fn {_creature, ids} -> MapSet.member?(ids, objective_id) end)

  def anim_tied?(_objective), do: false

  @doc "Every `anim_stand_in?/2` pair, as creature id => objective ids, built once from the client tables."
  @spec anim_stand_ins() :: %{non_neg_integer() => MapSet.t()}
  def anim_stand_ins, do: anim_tables() |> elem(0)

  @doc """
  The hidden steps a tied unit does (`anim_stand_in?/2`) though they name no unit of their own: an ActivateEntity
  with no `data` and no TargetGroup, hidden (flag 0x8), whose tied unit another step of the quest names. "Place a
  turret at Location Alpha" (Burn the Vermin Out 5360, 7876; markers 16413-16416 for its four such steps): the
  Turret Location Alpha 22696 (questAnimStateId 5360, questAnimObjectiveIndex 1, shown only while that step is
  open) is one of the units of "Place Incendiary Turrets" (7848, TargetGroup 7608). Placing the turret there does
  the hidden step; walking into its marker does not (`location_objective?/1`), or the unit is hidden before it is
  used (reports 409, 737, 1845). Over the client data these are 5360's four steps.
  """
  @spec anim_unit_steps() :: MapSet.t()
  def anim_unit_steps, do: anim_tables() |> elem(1)

  defp anim_tables do
    case :persistent_term.get({__MODULE__, :anim_stand_ins}, nil) do
      nil ->
        creatures = Store.list_referencing(:creatures_full, :questAnimStateId)
        tables = build_anim_stand_ins(creatures)
        # Static data not loaded yet (a test without the Store): don't cache.
        if creatures != [], do: :persistent_term.put({__MODULE__, :anim_stand_ins}, tables)
        tables

      tables ->
        tables
    end
  end

  defp build_anim_stand_ins(creatures) do
    pairs =
      for creature <- creatures,
          id = Map.get(creature, :ID) || Map.get(creature, :id),
          quest_id = Map.get(creature, :questAnimStateId) || 0,
          is_integer(id) and quest_id > 0 and not no_activate_spell?(creature),
          {:ok, info} <- [BezgelorWorld.Quest.Info.get(quest_id)],
          index <- anim_objective_indexes(creature, quest_id),
          %{type: type} = objective <- [Enum.at(info.objectives, index)],
          type in [@activate_entity, @virtual_collect],
          own = own_units(objective),
          # A VirtualCollect with no TargetGroup names no unit at all (`data` is a virtual item): the
          # unit tied to it is the only one there is ("So, Ye Wanna Be a Pirate" 10587, 21444: the
          # Deadstar Clothesline 75495). An ActivateEntity with no units is left to the marker rules.
          own != [] or type == @virtual_collect or named_hidden_step?(objective, id, info),
          id not in own,
          Enum.all?(own, &spell_less_unit?/1),
          do: {id, objective.id, own == [] and type == @activate_entity}

    stand_ins =
      Enum.reduce(pairs, %{}, fn {creature_id, objective_id, _}, acc ->
        Map.update(acc, creature_id, MapSet.new([objective_id]), &MapSet.put(&1, objective_id))
      end)

    {stand_ins, MapSet.new(for {_creature_id, objective_id, true} <- pairs, do: objective_id)}
  end

  # A hidden ActivateEntity with no units of its own but a map marker, whose tied unit another step of the
  # quest names (`anim_unit_steps/0`). (Without a marker nothing did it before either: quest 5374's optional
  # "For vis-prereqing phelan", 14716, stays as it was.)
  defp named_hidden_step?(
         %{type: @activate_entity, id: objective_id} = objective,
         creature_id,
         info
       ) do
    Bitwise.band(Map.get(objective, :flags, 0), 0x08) != 0 and
      Map.get(objective, :locations, []) != [] and
      Enum.any?(info.objectives, &(&1.id != objective_id and creature_id in own_units(&1)))
  end

  defp named_hidden_step?(_objective, _creature_id, _info), do: false

  defp anim_objective_indexes(creature, quest_id) do
    case Map.get(creature, :questAnimObjectiveIndex) || 0 do
      @all_objectives ->
        case Store.get_prerequisite(Map.get(creature, :prerequisiteIdAnimState) || 0) do
          {:ok, row} ->
            for i <- 0..2,
                Map.get(row, :"prerequisiteTypeId#{i}") == @objective_active,
                Map.get(row, :"objectId#{i}") == quest_id,
                do: Map.get(row, :"value#{i}")

          _ ->
            []
        end

      index ->
        [index]
    end
  end

  # The units an objective names itself: its TargetGroup's, and for an ActivateEntity its `data` (a creature,
  # or a TargetGroup when no creature has that id). VirtualCollect's `data` is a virtual item.
  defp own_units(%{type: type, data: data} = objective) do
    group = BezgelorData.Paths.target_group_creatures(Map.get(objective, :target_group, 0) || 0)

    named =
      cond do
        type != @activate_entity or data in [0, nil] -> []
        creature?(data) -> [data]
        true -> BezgelorData.Paths.target_group_creatures(data)
      end

    Enum.uniq(named ++ group)
  end

  defp spell_less_unit?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} -> no_activate_spell?(creature)
      _ -> true
    end
  end

  # -- steps a unit's own activation condition names ---------------------------------------

  # Prerequisite type 68: objective `value` of quest `objectId` is complete (`Spell.Prerequisite`), and the
  # comparison "is not".
  @objective_complete 68
  @not_equal 2

  @doc """
  Is `objective` a hidden SucceedCSI (12) that names nothing: no `data` and no TargetGroup? Over the client data these are
  the five wards of "The Cries of the Forest" (5118, 7344 to 7348). Each has a map marker, but a SucceedCSI is a use, so
  the marker does nothing for it. The use of the unit tied to it does the step (`shuts_step?/2`).
  """
  @spec nameless_csi?(map()) :: boolean()
  def nameless_csi?(%{type: @succeed_csi} = objective),
    do:
      hidden?(objective) and Map.get(objective, :data, 0) in [0, nil] and
        Map.get(objective, :target_group, 0) in [0, nil]

  def nameless_csi?(_objective), do: false

  @doc """
  Does the use of `creature_id` do `objective`, a step that names nothing (`nameless_csi?/1`), because the unit can be used
  only while that step is not done?

  Soul Sprout 1 (20201, "The Cries of the Forest" 5118) has the activate condition 17564, "objective 1 of 5118 is not
  complete" and "5118 is in progress"; the other four have 17565 to 17568 for objectives 2 to 5. The text of the use
  (LocalizedText 407448) says that it casts the ward the hidden step asks for. So the use does the step, and the step
  shuts the sprout: in a retail recording the sprout's glow and prompt go as the ward is counted, and the fifth ward makes
  the quest ready to hand in (docs/design/quest-5118-flora-ward.md).
  """
  @spec shuts_step?(map(), non_neg_integer()) :: boolean()
  def shuts_step?(%{id: objective_id} = objective, creature_id),
    do: nameless_csi?(objective) and objective_id in steps_shut_by_use(creature_id)

  def shuts_step?(_objective, _creature_id), do: false

  @doc "Every step the use of `creature_id` does by its own activate condition (`shuts_step?/2`), as objective ids."
  @spec steps_shut_by_use(non_neg_integer()) :: [non_neg_integer()]
  def steps_shut_by_use(creature_id) do
    with {:ok, creature} <- Store.get_creature_full(creature_id) do
      for slot <- 0..3,
          {:ok, row} <- [Store.get_prerequisite(Map.get(creature, :"prerequisiteIdActivateSpell0#{slot}") || 0)],
          i <- 0..2,
          Map.get(row, :"prerequisiteTypeId#{i}") == @objective_complete,
          Map.get(row, :"prerequisiteComparisonId#{i}") == @not_equal,
          {:ok, info} <- [BezgelorWorld.Quest.Info.get(Map.get(row, :"objectId#{i}") || 0)],
          %{} = objective <- [Enum.at(info.objectives, Map.get(row, :"value#{i}") || 0)],
          nameless_csi?(objective),
          uniq: true,
          do: objective.id
    else
      _ -> []
    end
  end

  # -- designed credit units --------------------------------------------------------------

  @recover_meadow_point_data 10_588

  # Units that count for an objective instead of its own data: our choice, not retail evidence, unless an entry says what
  # it is derived from (docs/design/designed-values.md, Quests). Objective id => [{event kinds, creature id}].
  @designed_credit_units %{
    # Dropped and Gone (6776), "Recover the Stolen Data": the captured prop's Creature2 row
    # ties its activation spell to this quest and objective index 1. Event 304 has no client row.
    @recover_meadow_point_data => [{[:activate], 32_206}],

    # Hunter and Gatherer (5067): 7250 names only Tundra Tuber 20192 in its reward pane,
    # but asks for tubers from Frozen Plants. A successful Pull Plant on 20191 counts too.
    7_250 => [{[:activate], 20_191}],
    # "Rescue Webwood Captives from Webwood Cocoons" (Out For Lunch 6887): `data` and TargetGroup 4306 name
    # the cocoon 32512, which has nothing to press (no activate spell, prompt or datacube) and which both
    # factions can fight; a kill of it counts. The shape (an ActivateEntity whose `data` is an inert unit of
    # its own TargetGroup) holds 23 rows; for 12 the player can fight the unit, and for three of those the
    # step is something else (the scrab scans 14208 and 14209, the Repair Bot's targeting laser 7091), so the
    # kill is not a general rule.
    12_584 => [{[:kill], 32_512}],
    # "The Amenities of Lightreach" (9165): "Find the Lightreach Mailbox", "Find the Lightreach Taxi Kiosk", "Find
    # the Transmat Terminal". Each is an ActivateEntity with no TargetGroup whose `data` (7029, 7030, 7031) is no unit
    # of Lightreach Mission: as creatures a dungeon power crystal, a governor of Auroria and a stub fire elemental,
    # as TargetGroups a Genetic Archives core, two housing gliders and Algoroc soldiers. Each marker (WorldLocation2
    # 43060, 43061, 43065) stands on the real unit, captured in the world data. Using it counts: the mailbox
    # (ClientEntityInteract Mail), the kiosk (a taxi interaction) and the terminal (a bind,
    # `Handler.BindHandler`, credited as an activation). Reports 219, 423, 616.
    16_585 => [{[:interact, :activate], 47_108}],
    16_586 => [{[:interact, :activate], 33_199}],
    16_587 => [{[:interact, :activate], 34_955}],
    # "Follow the Golden Jabbit" (Clean Room 8993): type 10 with `data` 1, the test unit "Generic Creature", and
    # reward-pane TargetGroup 8312, the Golden Jabbit 52465. The same step of the Dominion's quest (Science Without
    # Bounds 9003, 16514) has 8312 as its `data`. Using a jabbit counts for both.
    16_257 => [{[:activate], 52_465}],
    # "The Sunken Temple" (6794): 11509, a hidden Unknown10 with count 9 and neither `data` nor TargetGroup, is the circuit
    # of the probe's room (`Quest.TempleCircuit`). Each controller draws itself lit by its own bit of that step (Creature2
    # `prerequisiteIdPriority00` 11375 of 31416 and 31558: QuestChecklistBit, quest 6794, objective 4), and the Circuit
    # Energizer 31518 can be used at a progress of 4 (prerequisite 19530) and is lit from 5 (19537): four repairs, the
    # energizer, four repairs. Derived (docs/design/designed-values.md, "The Water Temple's circuits").
    11_509 => [{[:activate], 31_416}, {[:activate], 31_518}, {[:activate], 31_558}]
  }

  # "Escape the Diluvian Depths" (A Narrow Escape 6641, objective 11557, the quest's only required step): an
  # ActivateEntity with no TargetGroup, no marker and no QuestDirection whose `data` 3834 is no creature and,
  # as a TargetGroup, the wildlife of an Exile quest (6957), spawned only in Alizar (world 51): a trigger
  # volume of the cave's way out, a server table the client does not have (as "Leave the Recombination
  # Chamber", `volume_data?/1`), with nowhere to place it. The quest's text sends the player to a transport
  # disc to escape; the Ikthian Transport Controls 31663 (its Creature2 row names it this quest's escape disc
  # controller: activate spell 36682, `questAnimStateId` 6641, the optional "Hijack" step 11538) is that way
  # out. Using it counts. Without this the quest could not be completed, and To the City of Illium (9877)
  # and A Repugnant Position (7597) never opened (levelling bot, 2026-12-03).
  @designed_credit_units Map.put(@designed_credit_units, 11_557, [{[:activate], 31_663}])

  # "Indigenous Intelligence" (3668), objective 4745 "Rescue Exile Prisoners inside Coldburrow Cavern": its
  # TargetGroup 7261 names only the Skeech cocoon, Imprisoned Survivor 14124. The other prisoners, the Exiles
  # sitting on the ground, Captured Exile Survivor 12487/12488 (TargetGroup 1112, which no objective names), has an activate spell of its own,
  # "Freeing Prisoner" (48903, "Q3668 - Activate + Signals + Set Busy - Adv Obj"): freeing it counts too
  # (`BezgelorWorld.Scripts.ColdburrowPrisoners` puts them at the retail spots).
  @designed_credit_units Map.put(@designed_credit_units, 4_745, [
                           {[:activate], 12_487},
                           {[:activate], 12_488}
                         ])

  # "Walking on Eggshells" (5536 objective 8282, and 5723 objective 8538), Whitevale, Squirg Cave: an ActivateEntity
  # with no `data` and no TargetGroup. Its text says "Squash $m(creature=24352) in the Squirg Cave", and the Squirg
  # Egg 24352 has no activate spell, prompt or datacube, so nothing credits the step (players stop at it). A squash is
  # a kill of the egg: our reading of the text, not a client row (docs/design/designed-values.md, Quests). The
  @squirg_egg 24_352
  @designed_credit_units Map.merge(@designed_credit_units, %{
                           8_282 => [{[:kill], @squirg_egg}],
                           8_538 => [{[:kill], @squirg_egg}]
                         })

  # "Leave Black Hoods Secret Hideout" (The Emissary 5263, 15610): the three pads at the far end of Avra's Lair do it
  # with their own spells (43997-43999). Special Agent Boyd inside the lair (21971), whose "Leave Avra's Lair?" is a
  # Yes/No with no other effect, stands on the step's first marker (WorldLocation2 15954): leaving with him counts too
  # (GitHub #2880; docs/design/designed-values.md, Quests).
  @designed_credit_units Map.put(@designed_credit_units, 15_610, [{[:activate], 21_971}])

  # Steps that stand for each other: doing one does the others. "Speak with the Black Hoods Secret Agent" of The Emissary
  # (5263; GitHub #2880), three times: near the Chronicle House (7652), Locus Dawn (7653) and Snowfade Grounds
  # (7654), one for each of the three episodes that lead to the quest. Quest2 `preq_flags` 1 opens it after any one
  # of them (5260, 5162, 5054), its text sends the player to meet one agent ("him") at "the designated location", and
  # each agent's only use is "Go to Avra's Lair?" (Spell4 40565) (docs/design/designed-values.md, Quests).
  # Each step with the quest that opens The Emissary at that agent's place: in a recording of the live game the two other
  # steps are done as the quest is accepted (https://www.youtube.com/watch?v=dW2jEQ4te-E&t=1807; `QuestLog`).
  @alternative_steps [%{7_652 => 5260, 7_653 => 5162, 7_654 => 5054}]
  @alternatives for steps <- @alternative_steps,
                    id <- Map.keys(steps),
                    into: %{},
                    do: {id, Enum.sort(Map.keys(steps)) -- [id]}
  @alternative_openers Enum.reduce(@alternative_steps, %{}, &Map.merge(&2, &1))

  @doc "The objectives that stand for QuestObjective `objective_id`: when one of them is done, so is it."
  @spec alternatives(non_neg_integer()) :: [non_neg_integer()]
  def alternatives(objective_id), do: Map.get(@alternatives, objective_id, [])

  # A hidden step done by the act that does another: %{step => the other}. "If It Ain't Broke, Break It" (4908; GitHub
  # #2409), 6913: its unit is the Primal Air Draft (Creature2 18477, "Q4908 Boost Cloud"), which nobody can use. In a
  # recording of the live game its name comes up each time the player moves into an Eldan Power Converter, the first time
  # with the end of 7140 (https://www.youtube.com/watch?v=PUws8iJ3Smk&t=323) (docs/design/designed-values.md, Quests).
  @done_with %{6_913 => 7_140}

  @doc "The step whose act does the hidden QuestObjective `objective_id` too, or nil. A saved quest log is read so as well."
  @spec done_with(non_neg_integer()) :: non_neg_integer() | nil
  def done_with(objective_id), do: Map.get(@done_with, objective_id)

  @doc "The quest that leads to QuestObjective `objective_id`, one of several steps that stand for each other, or nil."
  @spec alternative_opener(non_neg_integer()) :: non_neg_integer() | nil
  def alternative_opener(objective_id), do: Map.get(@alternative_openers, objective_id)

  @doc """
  Is QuestObjective `objective_id` a step that the kill which opened it does as well: the kill after a "Check on" step
  (`fight_steps/0`)?
  """
  @spec follow_on_kill?(non_neg_integer()) :: boolean()
  def follow_on_kill?(objective_id),
    do: Enum.any?(fight_steps(), fn {_unit, step} -> step.kill == objective_id end)

  @doc "Does a kill of `creature_id` count for a follow-on step (`follow_on_kill?/1`)?"
  @spec follow_on_unit?(non_neg_integer()) :: boolean()
  def follow_on_unit?(creature_id), do: is_map_key(fight_steps(), creature_id)

  @doc """
  Steps done by the start of a fight, by the creature fought: `%{creature id => %{quest:, open:, kill:}}`, with the
  QuestObjective ids of the step and of the kill right after it. "Check on Trilius Pates" and "Destroy Trilius Pates"
  (Light at the End 7674, 14423 and 14424, GitHub #3150; its Exile twin 8130, 14748 and 14749; "Check on Furlo Gre"
  and "Defeat Corrupted Furlo Gre", Viral Antibodies 9006, 16568 and 16569): an ActivateEntity of count 1 whose
  TargetGroup holds the very unit the next step, a sequential KillCreature of count 1, wants dead, and which offers
  nothing to use (no activate spell). In the Exile twin of 9006, Contamination (8997, "Check on Lucy Lazarin" and
  "Defeat Lucy Lazarin", 16403 and 16404), the first step is a KillCreature of the same unit too. Three recordings of
  7674 and 8130 on the retail servers show the first step done within about a second of the fight's start, and one
  death doing the second (`BezgelorWorld.Scripts.FightStep`). Its kill counted for the first step alone, so it had to
  die twice.

  A unit killed before that credit comes (one blow), or by a group whose member never fought it, does both steps:
  the kill still counts for the first (`matches?/3`) and is then offered to the second (`follow_on_kill?/1`).
  """
  @spec fight_steps() :: %{
          non_neg_integer() => %{quest: non_neg_integer(), open: non_neg_integer(), kill: non_neg_integer()}
        }
  def fight_steps do
    case :persistent_term.get({__MODULE__, :fight_steps}, nil) do
      nil ->
        quests = Store.list(:quests)
        steps = build_fight_steps(quests)
        # Static data not loaded yet (a test without the Store): don't cache.
        if quests != [], do: :persistent_term.put({__MODULE__, :fight_steps}, steps)
        steps

      steps ->
        steps
    end
  end

  defp build_fight_steps(quests) do
    for quest <- quests,
        quest_id = Map.get(quest, :id) || Map.get(quest, :ID),
        {:ok, info} <- [BezgelorWorld.Quest.Info.get(quest_id)],
        [%{count: 1} = open, %{type: @kill_creature, count: 1, data: unit} = kill] <-
          Enum.chunk_every(info.objectives, 2, 1, :discard),
        flag?(kill, 0x02),
        checks_on?(open, unit),
        {:ok, creature} <- [Store.get_creature_full(unit)],
        no_activate_spell?(creature),
        into: %{},
        do: {unit, %{quest: quest_id, open: open.id, kill: kill.id}}
  end

  defp checks_on?(%{type: @activate_entity, target_group: group}, unit),
    do: unit in BezgelorData.Paths.target_group_creatures(group)

  defp checks_on?(%{type: @kill_creature, data: data}, unit), do: data == unit
  defp checks_on?(_objective, _unit), do: false

  # "Activate the Genetic Analysis Probe" (7753 objective 14398, 8075 objective 14588, Wilderrun): CompleteEvent
  # rows whose `data` 419 is the Hycrest Insurrection adventure (world 1149), which no step of these quests
  # enters, so nothing did them (reports 670 and 1996). The objective text names the probe 39208, and the
  # probe's Creature2 anim state names the two quests: using it counts. The adventure's success still counts.
  # Switch: `config :bezgelor_world, genetic_probe_credit: false`.
  @designed_credit_units Map.merge(@designed_credit_units, %{
                           14_398 => [{[:activate], 39_208}],
                           14_588 => [{[:activate], 39_208}]
                         })

  # "Gain a jump boost by moving through an Eldan Power Converter" (If It Ain't Broke, Break It 4908, 7140): an
  # ActivateEntity with no TargetGroup whose `data` 2190 is no creature and, as a TargetGroup, the Windyburrow
  # wildlife of a Galeras scavenger hunt. Its markers (WorldLocation2 14261 to 14263) stand within 1.5 m of the
  # three Eldan Power Sources of the Skywind Ruins, the on-foot pads of the quest's jump boost (`speed_pads.json`,
  # `activates`: the crossing is a use of the unit). Moving through one counts (#1032).
  @designed_credit_units Map.put(
                           @designed_credit_units,
                           7_140,
                           Enum.map([23_739, 23_741, 23_742], &{[:activate], &1})
                         )

  # "Collect Fireflies by jumping through them" (Nature's Nightlight 6680, 10491): an ActivateEntity with neither
  # `data` nor TargetGroup, count 6. Its unit is Creature2 30974 "Q6680 - Fireflies ... (Quest Target)", 36 captured
  # spawns, half of them inside its three markers, each an on-foot pad of Spell4 35740 "Q6680 - Firefly Flourish"
  # (`speed_pads.json`, `activates`). Each swarm counts one, as in two recordings; being in the markers does not
  # (`location_objective?/1`). Report 1275, #1451.
  @designed_credit_units Map.put(@designed_credit_units, 10_491, [{[:activate], 30_974}])

  # "Invisible Script checklist for Forge destroyed state." (Firebomb the Forges 7911, 14311; GitHub #3054): type 10 with
  # neither `data` nor TargetGroup. Its units are the Kel Ulgar Forges 38061, whose destroyed look reads their bit of it
  # (prerequisite 15935); the bomb on a forge counts it (`BezgelorWorld.Scripts.FirebombTheForges`), nothing else uses one.
  @designed_credit_units Map.put(@designed_credit_units, 14_311, [{[:activate], 38_061}])

  # The hidden step of Strange Skeech (7720, 14170) and of The Prime Skeech (7721, 14169), Farside; GitHub #2930: type 10
  # with count 5 and neither `data` nor TargetGroup, before the sequential steps at the camp, which wait for it. Its units
  # are the Skeech Remains 38413, in view while their bit of it is clear (`prerequisiteIdVisibility` 14897; no other
  # creature reads these bits), the five the visible step before it asks for (14074, 14075): one use counts for both.
  # Derived from the client's tables.
  @remains_of_step %{14_170 => 14_074, 14_169 => 14_075}
  @designed_credit_units Map.merge(
                           @designed_credit_units,
                           Map.new(@remains_of_step, fn {hidden, _step} ->
                             {hidden, [{[:activate], 38_413}]}
                           end)
                         )

  @doc """
  The visible step whose units the hidden step `objective_id` counts with it, one for one, or nil. A quest saved before the
  hidden step had units has counted them for the visible one alone (`QuestLog.new/1`).
  """
  @spec counted_with(non_neg_integer()) :: non_neg_integer() | nil
  def counted_with(objective_id), do: Map.get(@remains_of_step, objective_id)

  # "Survive Apprentice Laveka's demonstration" (A Meeting in Darkness 5925, 12905, sequential after the
  # holdout 8924): an ActivateEntity whose TargetGroup 7875 is Laveka 25491, 216 m from the step's marker (the
  # totem 33624, QuestDirection 2301, where the holdout starts). The client data holds no trigger for the
  # demonstration (no spell, summon or event), so the step counts by coming up to Laveka (`approach_radius/1`);
  # players followed the marker and waited at the totem for nothing (reports 1665, 1476, 1790, 1804, 1833).
  # Standing at the totem now counts as well, while the step is open (`@stand_in_steps`). Switch:
  # `config :bezgelor_world, laveka_totem_stand_in: false`.
  #
  # It is kept out of `@designed_credit_units`: an objective listed there counts as completed by another rule
  # (`designed_credit_objective?/1`), which would switch the approach rule off for the step.
  @tower_loftite_crystal 11_205
  @crystallized_water 26_215
  # Crystals a collection step is also done with, by jumping into them, though no column of the step names them.
  @jump_crystals [@tower_loftite_crystal, @crystallized_water]
  @extra_credit_units %{
    12_905 => [{[:activate], 33_624}],
    # Empowered Tower (4485) also says to jump into the crystals. Its target group names only the guardians.
    4485 => [{[:activate], @tower_loftite_crystal}],
    # Into the Undertow (5887 Exile, 5888 Dominion; GitHub #1190), "Collect Crystallized Primal Water samples around
    # Silverscale Station" (25): the step's group 4196 names the Ikthians who carry them. The 24 captured Crystallized
    # Water 26215 of the station ("Q5887 and Q5888 - Crystalized Water - Quest Objective") are named by no column.
    # They have nothing to press, and wear the model (1265) of the Loftite Crystals 13120 that 5076 collects "by
    # jumping through it"; players remember doing the same here.
    8858 => [{[:activate], @crystallized_water}],
    8859 => [{[:activate], @crystallized_water}],
    # "Danger! High Voltage" (8096 Exile, 7682 Dominion; GitHub #3267), "Repair the Power Circuits aboard the Widowmaker":
    # the step's group 4685 names the first of the Dominion's six circuits alone. The six of each ship are TargetGroups 7751
    # and 7459, the first halves of the groups the steps' reward panes show (7753, 7461). The hidden count of the false
    # ones (14624) has the Dominion's group too; the Exiles' own are the rows described "Circuit C/D/F False - Q8096".
    14_622 => Enum.map([50_601, 50_603, 50_604, 50_605, 50_606, 50_607], &{[:activate], &1}),
    13_965 => Enum.map([39_974, 39_975, 39_976, 39_977, 39_978], &{[:activate], &1}),
    14_624 => Enum.map([50_608, 50_609, 50_610, 50_695, 50_696, 50_697], &{[:activate], &1}),
    # "Attempt to rescue injured troopers from the crash site" (Edge of Twilight 8051 Exile, 7661 Dominion; GitHub #3883):
    # the step's group names Zynell and Fraric, whom a Hungry Cinderskin Slitherer 48398 hunts. On a recording of the retail
    # quest its kill counts one for the Exiles; for the Dominion that is derived (docs/design/designed-values.md, "The wrecks
    # of Edge of Twilight").
    14_554 => [{[:kill], 48_398}],
    14_006 => [{[:kill], 48_398}],
    # "Synthesis" (8996) and its Dominion twin "Containing the Destruction" (9005), sent through the Progress
    # Panels 52832 and 54338: "Have Lucy Lazarin step on the Synthesizer" (16374, 16556) and "Retrieve the
    # Synthesized Cure" / "Weapon" (16371, 16559). Retail handed the player Lucy (52747) or Furlo Gre (54337) to
    # walk there. The client still offers the panel's "Contacting Lucy" spell (59994, 60665; prerequisites 24170,
    # 24323) for the contact step and for exactly these two, so a press then has them do it. The player can also
    # go: see `@stand_in_steps` and `@stand_in_pickups`.
    16_374 => [{[:activate], 52_832}],
    16_371 => [{[:activate], 52_832}],
    16_556 => [{[:activate], 54_338}],
    16_559 => [{[:activate], 54_338}]
  }

  @designed_credit_switches %{
    12_905 => :laveka_totem_stand_in,
    14_398 => :genetic_probe_credit,
    14_588 => :genetic_probe_credit
  }

  defp designed_credit?(objective_id, {kind, creature_id}) do
    units = Map.get(@designed_credit_units, objective_id, []) ++ Map.get(@extra_credit_units, objective_id, [])

    Enum.any?(units, fn {kinds, id} ->
      id == creature_id and kind in kinds
    end) and designed_credit_on?(Map.get(@designed_credit_switches, objective_id))
  end

  defp designed_credit?(_objective_id, _event), do: false

  @doc "Does a setting of the server switch units of `objective_id` on and off (`@designed_credit_switches`)?"
  @spec switched?(term()) :: boolean()
  def switched?(objective_id), do: is_map_key(@designed_credit_switches, objective_id)

  defp designed_credit_on?(nil), do: true
  defp designed_credit_on?(switch), do: Application.get_env(:bezgelor_world, switch, true)

  @doc "The creatures a designed credit unit (see `@designed_credit_units`) lets the player use for `objective_id`."
  @spec designed_use_units(non_neg_integer()) :: [non_neg_integer()]
  def designed_use_units(objective_id) do
    for {kinds, id} <-
          Map.get(@designed_credit_units, objective_id, []) ++
            Map.get(@extra_credit_units, objective_id, []),
        :activate in kinds,
        do: id
  end

  @doc "The creatures a designed credit unit (see `@designed_credit_units`) lets the player kill for credit."
  @spec designed_kill_units() :: MapSet.t()
  def designed_kill_units do
    for {_objective, units} <- @designed_credit_units,
        {kinds, id} <- units,
        :kill in kinds,
        into: MapSet.new(),
        do: id
  end

  # -- steps whose units a live client offers nothing on ------------------------------------------
  #
  # Our choice, not retail evidence (docs/design/designed-values.md, Quests, "Steps on units the client
  # offers nothing on"): see `inert_step?/1`, `approach_radius/1` and `marker_step?/1`.

  # How far past the unit's own hit radius the player comes (metres): a click's reach from the unit's
  # edge. With the default hit radius of 1.0 it is the 5 m the Vigilance brawl was designed with.
  @approach_reach 4.0
  # The least height of the column above and below the unit's spawn point (`Zone.PassThrough`'s).
  @approach_height 8.0
  # Quest2 questPlayerFactionEnum => the player factions (Faction2 166 Dominion, 167 Exile) it is for.
  @quest_player_factions %{0 => [167], 1 => [166]}

  @doc """
  Is `creature_id` a unit a live client offers nothing on (`faction_ids`: the player factions that
  meet it, Faction2 166 and 167): no activate spell, activation prompt or datacube, nothing to board
  (so no press and no cast), no gossip, no service (a vendor, a taxi, a bind point, a portal, a
  mailbox, a harvest or collectable unit, a tradeskill station or trainer) and no fight
  (`Faction.units_hostile?/2`, as the client's disposition reads it)? Being a quest giver or receiver
  does not count: one with nothing to offer the player is not offered a click either.

  Such units exist in the data as the units of ActivateEntity steps whose retail completion was a
  server script the client tables do not hold ("Listen to Elderoot", "Eavesdrop on Conservationist
  Caius's conversation", "Break up the fighting at The Emperor's Blessing"). Players reported both of
  the last two kinds as impossible (Vigilance 6604; reports 277 and 279, Everything You Ever Wanted
  to Know 8784).
  """
  @spec offers_nothing?(non_neg_integer(), [non_neg_integer()]) :: boolean()
  def offers_nothing?(creature_id, faction_ids \\ [166, 167]) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        nothing_to_use?(creature_id, creature) and
          not Enum.any?(faction_ids, &fightable?(creature_id, creature, &1))

      _ ->
        false
    end
  end

  defp nothing_to_use?(creature_id, creature) do
    inert?(creature) and (Map.get(creature, :gossipSetId) || 0) == 0 and
      not serves?(creature) and creature_id not in @scripted_dummies
  end

  # A thing a gather step has the player pick up: Friendly To All, with nothing to use. `fightable?/3` holds
  # for one only because the kill of an ActivateEntity's TargetGroup unit counts too (`unit_matches?/3`); that
  # kill still counts.
  defp gatherable?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        Map.get(creature, :factionId) == 219 and nothing_to_use?(creature_id, creature)

      _ ->
        false
    end
  end

  @service_fields [
    :taxiNodeId,
    :bindPointId,
    :instancePortalId,
    :tradeSkillIdStation,
    :tradeSkillIdTrainer,
    :trainerClassIdMask
  ]

  # Creature2 CreationTypeEnum of the units the client uses by their kind (the entity types the zone
  # spawns them as, `Zone.Creatures`): HarvestUnit 5, CollectableUnit 8, MailBox 12 (ClientEntityInteract
  # for the mail window), InstancePortal 14, BindPoint 19.
  @service_creation_types [5, 8, 12, 14, 19]

  # A quest giver or receiver is not a service here: a right-click on one that has nothing to offer the
  # player sends nothing (Elderoot 36247 gives 8784 and takes 6302 and 7540, and its step 15740 was
  # reported impossible twice).
  defp serves?(creature) do
    id = Map.get(creature, :ID) || Map.get(creature, :id) || 0

    Enum.any?(@service_fields, &((Map.get(creature, &1) || 0) != 0)) or
      Map.get(creature, :CreationTypeEnum) in @service_creation_types or
      match?({:ok, _}, Store.get_vendor_by_creature(id))
  end

  defp fightable?(creature_id, creature, player_faction),
    do:
      BezgelorWorld.Faction.units_hostile?(
        %{type: :player, faction: player_faction, reputation: %{}},
        %{type: :creature, creature_id: creature_id, faction: Map.get(creature, :factionId) || 0}
      )

  @doc """
  An ActivateEntity (5) step whose every unit (`data` when it names a creature, and its TargetGroup's,
  `own_units/1`) a live client offers nothing on (`offers_nothing?/2`, for the quest's player
  factions), that no other rule completes: not a step done by moving through its unit
  (`pass_through_text?/1`), an emote (`emote_objective?/1`), an escort or a ride
  (`BezgelorWorld.Escorts.on_arrival?/1`), a tutorial unit (`BezgelorWorld.Tutorial.unit_objective?/1`),
  a unit's animation (`anim_stand_in?/2`), a designed credit unit, Watcher's Warning's horn
  or a script (`BezgelorWorld.Script.Registry.owned_objective?/1`). The client sends nothing for it,
  so as it stands no player can do it.

  For the quests up to level 15 (`inert_steps/0`), it is done where it happens: by coming up to its unit (`approach_radius/1`), or, when it has no
  TargetGroup and a map marker, by being in the marker (`marker_step?/1`): such a step's `data` is a
  stand-in for a place ("Investigate the Ancient Tower", The Tower 3667: the Master Control Panel
  11194; "Release a mapjabbit in the Verdant Sanctuary", Indigenous Mapping 6963: the Savage Coast
  Radar Dish 36553, one unit far from the three markers of its three steps).

  An ActivateTargetGroupChecklist (14) step whose every unit (the TargetGroup `data`) is such a unit is one
  too, whatever the quest's level: a checklist counts that very unit, so there is no place or threshold to
  misread. Left out are the steps whose full text says to use something ("Use incendiary grenades to burn slaver
  shacks", Fiery Vengeance 4743), hidden ones (flag 0x8), which a script counts, and ones with no text. Of
  the client's quests that leaves "Escort Grandpa Oda and Granny Ness around the Nursery" (Tourist Trap
  9056, 16307): the five Tourist Traps 52632 on the couple's route (GitHub #1199).

  `objective` is a QuestObjective row (`type`, `data`, `targetGroupIdRewardPane`, `id`) or a
  `BezgelorWorld.Quest.Info` objective; `faction_ids` the quest's player factions
  (`quest_factions/1`).
  """
  @spec inert_step?(map(), [non_neg_integer()]) :: boolean()
  def inert_step?(objective, faction_ids \\ [166, 167]) do
    o = objective_fields(objective)
    units = step_units(o)
    gather? = o.type == @activate_entity and gather_step?(o.id)

    (o.type == @activate_entity or walked_checklist?(o)) and units != [] and
      Enum.all?(units, &(offers_nothing?(&1, faction_ids) or (gather? and gatherable?(&1)))) and
      not other_rule?(o, units)
  end

  # The units an inert step counts: a checklist's are the TargetGroup its `data` names (`matches?/3`).
  defp step_units(%{type: @activate_target_group_checklist, data: group}),
    do: BezgelorData.Paths.target_group_creatures(group)

  defp step_units(o), do: own_units(o)

  # A checklist a player can read that names no thing to do it with ("Use the rockets to destroy ..."). The
  # full text says so where the short one does not ("Burn the Cartel's Slaver Shacks", 6553).
  defp walked_checklist?(%{type: @activate_target_group_checklist} = o) do
    text = objective_text(o.id, :localizedTextIdFull)
    not hidden?(o) and text != "" and not Regex.match?(~r/^\s*use\b/i, text)
  end

  defp walked_checklist?(_objective), do: false

  # A step that has the player pick its unit up: "Gather $m(creature=65425)".
  defp gather_step?(objective_id),
    do: Regex.match?(~r/^\s*(?:gather|collect)\b/i, short_text(objective_id))

  defp short_text(objective_id), do: objective_text(objective_id, :localizedTextIdShort)

  defp objective_text(objective_id, key) do
    with {:ok, row} <- Store.get_quest_objective(objective_id),
         {:ok, text} when is_binary(text) <-
           BezgelorData.get_text(Map.get(row, key) || 0) do
      text
    else
      _ -> ""
    end
  end

  # QuestObjective flag of the steps that count something else than a unit ("Complete an Expedition",
  # "Complete PVP Matches"): their `data` is a placeholder (Generic Creature 1) or a group.
  @counts_elsewhere 0x400

  defp other_rule?(o, units) do
    Bitwise.band(o.flags, @counts_elsewhere) != 0 or
      BezgelorWorld.Quest.ResidenceSteps.housing_group?(Map.get(o, :data, 0)) or
      tool_named?(o.id, units) or
      pass_through_text?(o.id) or emote_objective?(o) or arrival_only?(o) or
      BezgelorWorld.Tutorial.unit_objective?(o.id) or designed_credit_objective?(o.id) or
      BezgelorWorld.Quest.Abilities.spell_advanced?(o.id) or
      o.id == @horn_step or BezgelorWorld.Script.Registry.owned_objective?(o.id) or
      Enum.any?(units, &anim_stand_in?(o, &1))
  end

  # An escort's or a watch's arrival, or the end of a ride, is the only way to do the step
  # (`Escorts.on_arrival?/1`), except a ride's step with no TargetGroup: "Escape the blast" (12933,
  # "The Reaper's Harvest" 6901), done when Lukov's Speeder sets its rider down, is still a place
  # (`marker_step?/1`) for a player who got there another way or missed the ride, as an EnterArea a
  # ride also does is (`location_objective?/1`).
  defp arrival_only?(o) do
    BezgelorWorld.Escorts.on_arrival?(o.id) and
      not (o.target_group == 0 and BezgelorWorld.Escorts.ride_vehicle(o.id) != nil)
  end

  @doc "Does QuestObjective `objective_id` have designed credit units (`@designed_credit_units`)?"
  @spec designed_credit_objective?(non_neg_integer()) :: boolean()
  def designed_credit_objective?(objective_id),
    do: Map.has_key?(@designed_credit_units, objective_id)

  # The step's short text names a creature that is none of its units: a thing to do it with ("Use the
  # $(creature=67382) to scare $m(creature=63388)", Scare 'Em Silly 9592), not a place to come to. A step that
  # gathers its units may name them by another creature of the same name: "Gather $m(creature=65425)" is the
  # text of both cities' Terror in the Sky, and Thayd's Will o' Whims (9686, 18570) are 65430 (GitHub #1194).
  # A checklist's tool is read by `walked_checklist?/1`: the couple Tourist Trap's text names is no tool.
  defp tool_named?(objective_id, units) do
    not checklist_step?(objective_id) and names_other_creature?(objective_id, units)
  end

  defp checklist_step?(objective_id),
    do:
      match?(
        {:ok, %{type: @activate_target_group_checklist}},
        Store.get_quest_objective(objective_id)
      )

  defp names_other_creature?(objective_id, units) do
    ~r/creature=(\d+)/
    |> Regex.scan(short_text(objective_id))
    |> Enum.map(fn [_, id] -> String.to_integer(id) end)
    |> Enum.any?(fn id ->
      id not in units and
        not (gather_step?(objective_id) and Enum.any?(units, &same_name?(&1, id)))
    end)
  end

  defp objective_fields(%{targetGroupIdRewardPane: tg} = row),
    do: %{
      id: Map.get(row, :id) || Map.get(row, :ID),
      type: Map.get(row, :type, 0),
      data: Map.get(row, :data, 0),
      flags: Map.get(row, :flags, 0) || 0,
      target_group: tg || 0
    }

  defp objective_fields(objective),
    do: %{
      id: Map.get(objective, :id),
      type: Map.get(objective, :type, 0),
      data: Map.get(objective, :data, 0),
      flags: Map.get(objective, :flags, 0) || 0,
      target_group: Map.get(objective, :target_group, 0) || 0
    }

  @doc "The player factions (Faction2 166, 167) Quest2 row `quest` is for."
  @spec quest_factions(map()) :: [non_neg_integer()]
  def quest_factions(quest),
    do: Map.get(@quest_player_factions, Map.get(quest, :questPlayerFactionEnum), [166, 167])

  @doc """
  An `inert_step?/1` with no TargetGroup whose QuestObjective has a map marker: done by being in the
  marker (`location_objective?/1`, `at_location?/3`), as a data-less ActivateEntity is. `objective` is a
  `BezgelorWorld.Quest.Info` objective (its `locations` are the markers).
  """
  @spec marker_step?(map()) :: boolean()
  def marker_step?(objective) do
    Map.get(objective, :type) == @activate_entity and
      (Map.get(objective, :target_group, 0) || 0) == 0 and
      Map.get(objective, :locations, []) != [] and
      MapSet.member?(inert_steps().marker, Map.get(objective, :id))
  end

  @doc """
  How near the player must come to `creature_id` for its activation to count (`Zone.Instance`
  `inert_units_moved/4`, the column of `BezgelorWorld.Zone.PassThrough`), or nil when coming near
  it does nothing: a unit of an `inert_step?/1` that is not a `marker_step?/1`. The column's radius is
  the unit's hit radius (`BezgelorWorld.Spell.Unit.hit_radius/1`) plus the approach reach
  (`#{@approach_reach}` m by default; a unit of `@watch_units` has its own). Its height is
  `approach_height/1`.

  The first such step was designed by hand: "Break up the fighting at The Emperor's Blessing"
  (Vigilance 6604, Dominion, level 6), QuestObjective 11553: ActivateEntity (5), `data` 0, TargetGroup
  7574 = Cadet Catian 31007 alone. Catian has no activate spell, no activation prompt, no datacube and
  no gossip, so the client offers no press, cast or talk on him; his faction, Dominion NPC 170, is
  Beloved to the Dominion player (Faction2Relationship 770: 166 to 170, level 10), so the client will
  not attack him. No Spell4, Creature2, TargetGroup or Prerequisite row says how retail ended the
  brawl, so stepping in between the two cadets breaks it up: 5 m from Catian's spawn point reaches
  Velio and Eborian's spot and every place the players who filed reports stood.

  The rule is that design for every step of the same shape. The column scales with the unit: Elderoot
  (36247, "Listen to Elderoot", 15740), a tree of hit radius 75 bound to the map's tree
  (`BezgelorWorld.PropBindings`), is reached anywhere in Elderoot Refuge below his face.
  """
  @spec approach_radius(non_neg_integer()) :: float() | nil
  def approach_radius(creature_id) do
    if approach_unit?(creature_id),
      do: BezgelorWorld.Spell.Unit.hit_radius(creature_id) + approach_reach(creature_id)
  end

  @doc "How far above and below its spawn point an approach unit's column reaches: its hit radius, at least #{@approach_height} m."
  @spec approach_height(non_neg_integer()) :: float()
  def approach_height(creature_id),
    do: max(@approach_height, BezgelorWorld.Spell.Unit.hit_radius(creature_id) * 1.0)

  @doc "Is `creature_id` a unit whose step is done by coming up to it (`approach_radius/1`)?"
  @spec approach_unit?(non_neg_integer()) :: boolean()
  def approach_unit?(creature_id),
    do:
      MapSet.member?(inert_steps().approach, creature_id) or designed_approach_unit?(creature_id) or
        listed_approach_unit?(creature_id)

  @doc """
  Is `creature_id` a unit that coming up to it picks up: one of an `inert_step?/1` that says to gather or
  collect it (the Will o' Whims of Terror in the Sky 9686, 9687)? It goes from that player's view when it
  has counted, as a Whimfiber the player jumps through does (`Zone.Instance`, `passed_unit_spent/5`).
  """
  @spec gathered_unit?(non_neg_integer()) :: boolean()
  def gathered_unit?(creature_id), do: MapSet.member?(inert_steps().gathered, creature_id)

  # Steps above level 15 of the inert-step shape that players reported, listed one by one (objective id => unit):
  # "Check on Research Assistant Jayna" (Taken Away 4508, 6159; reports 1059, 1457) and "Listen to Varonia
  # Cazalon" (Trial of Courage 6339, 9737 and 14639; reports 934, 1836): ActivateEntity steps on units the client
  # offers nothing on, so as it stands nobody can do them. Training the XAS (4621, 6342: demonstrate weapon
  # skills, count 5) is not listed: it is done with its demonstrations bar (`Zone.StepBars`).
  # "Meet Agent Lazilo by the docks" (The Black Hoods 5070, 7460, level 23; GitHub #2466): Agent Lazilo 19924, faction
  # 171, no activate spell or gossip; the one quest he has, Bug Sweep 5074, opens no dialog for a player who has it
  # done or can't take it yet. The step's text names another creature of his name (20305).
  # "Listen to the priests recite the Litany of Korol" (Trial of Devotion 6342, 15974, level 35): the Vigilant Priests
  # Visello 49414 and Servilia 49415, faction 170, one beside each of the quest's two statues, nothing to press.
  # "Secure the Flank Points" (Gates of Fire, Exile 8054 QuestObjective 14573, Dominion 7664 14042; issue 963,
  # reports 1539, 1728, 2078, 2079): Unknown10, count 3, on TargetGroup 7796 / 7797 = the Flank Point 40419 / 38456
  # alone, a plain unit with no activate spell, prompt or gossip; players reached the points and the step, and the
  # Monolith Mauler kill behind it, never moved. In the Flank Tank (`BezgelorWorld.Scripts.FlankTanks`) recordings show the
  # point count as the tank comes to it; on foot it is our choice.
  # Designed (docs/design/designed-values.md, Quests).
  @listed_approach_units %{
    6_159 => [16_595],
    7_460 => [19_924],
    9_737 => [28_198],
    14_042 => [38_456],
    14_573 => [40_419],
    14_639 => [28_198],
    15_974 => [49_414, 49_415]
  }
  @listed_units @listed_approach_units |> Map.values() |> List.flatten() |> Enum.uniq()

  defp listed_approach_unit?(creature_id), do: creature_id in @listed_units

  # ("Wait as the Teleporter is constructed", Horizon 6959, 13760, is done by its construction's script,
  # `BezgelorWorld.Scripts.HorizonTeleporter`, not by coming up to the invisible Building Teleporter 36601.)

  # Steps to watch a scene retail's server script played, done by being at it, on the same terms as the
  # construction wait above. "Watch Mitsy feed Wiggles the medicine" (Splorg Sniffles 5063, 7315; GitHub
  # #1960, report 2549): ActivateEntity on TargetGroup 7599, the personal-phase Mr. Wiggles "Happy
  # Vignette" 20499 (no activate spell, no gossip), sequential after "Return to Mitsy" (7314). Its
  # designed spawn stands on the step's marker beside Mitsy (WorldLocation2 14794), and nothing completed
  # the step. Reach 10 m, ours: the scene is watched from where Mitsy is talked to (her captured spawn
  # stands 2.8 m from Wiggles', the personal-phase one 5 m). Our choice, not retail evidence
  # (docs/design/designed-values.md, Quests).
  @watch_units %{7_315 => {20_499, 10.0}}

  @watch_reaches Map.new(Map.values(@watch_units))

  defp approach_reach(creature_id),
    do: @watch_reaches[creature_id] || @approach_reach

  defp designed_approach_unit?(creature_id),
    do: Map.has_key?(@watch_reaches, creature_id)

  # Steps done by standing in their unit, only while that step is the open one, by creature:
  # `{quest id, objective index}`. "Stand in the Flames of the Righteous" (Trial of Purity 6341, 9749) is
  # sequential after lighting the same flames (40448), so moving into unlit flames must count nothing
  # (reports 617, 936, 1839). Our choice (docs/design/designed-values.md, Quests). (Show and Tell's return
  # to Mesmer Radu, 4766's 7525, is done by its script, `BezgelorWorld.Scripts.ShowAndTell`, as retail's was.)
  #
  # "Find the Torine Pumera Relic" (Torine Battlecall 6558, 10179): the client offers the relic 29736 only while the
  # relic step of Pumera Tamers (6173, 6374) is open (its prerequisiteIdAnimState 10723), so a player with 6558 alone
  # has nothing to press. The quest is no longer offered; this is how a player who holds it finishes it (#3001).
  #
  # The Synthesizer plates of "Synthesis" and "Containing the Destruction" (53000, 54341) have nothing to press:
  # whoever goes there, sent by the step's arrow, steps on the plate in Lucy's or Furlo's place.
  @stand_in_steps %{
    40_448 => {6341, 2},
    33_624 => {5925, 3},
    29_736 => {6558, 0},
    53_000 => {8996, 2},
    54_341 => {9005, 2}
  }

  # The Special Delivery supplies (TargetGroup 6286) check the Exile quest 5837 in the client
  # before offering their activate spell. Dominion quest 9105 uses the same three units.
  @special_delivery_step {9105, 0}
  @stand_in_pickups %{
    26_429 => @special_delivery_step,
    26_667 => @special_delivery_step,
    26_668 => @special_delivery_step,
    # The Synthesized Cure and the Synthesized Weapon: no activate spell, so the client offers no press.
    53_203 => {8996, 5},
    54_345 => {9005, 5}
  }
  @all_stand_in_steps Map.merge(@stand_in_steps, @stand_in_pickups)

  # "Activate the Progress Panel" (16373, 16557; four times) names the amount for the next press of "Enter the
  # proper amount of reagent" (index 4 of both quests, five times), and the two steps are open together. A
  # Catalyzer offers its number pad only for the matching pair of counts: the first with one reading and no
  # reagent (prerequisite 23224), the second with two and one (23225). With readings further ahead it offers
  # only the "Empty" spells (56546, 57436), whose pad (ClientSideInteraction 990, 1000) no number solves. So a
  # reading counts only while no reading is ahead of the reagents, and the steps cannot lock each other. The
  # capture has one panel in each lab, so all four readings can be taken from the same one.
  @reading_steps %{16_373 => 4, 16_557 => 4}

  @doc "Is `objective_id` the readings of a Progress Panel, which count the same panel again (`waits_for_step/3`)?"
  @spec reading_step?(non_neg_integer() | nil) :: boolean()
  def reading_step?(objective_id), do: Map.has_key?(@reading_steps, objective_id)

  @doc """
  The index of the step that must catch up before QuestObjective `objective_id`, now at `current`, counts again
  (`progress`: the quest's counts by index), or nil: the readings of the Progress Panels wait for the reagents.
  """
  @spec waits_for_step(non_neg_integer(), non_neg_integer(), [non_neg_integer()]) ::
          non_neg_integer() | nil
  def waits_for_step(objective_id, current, progress) do
    with index when is_integer(index) <- Map.get(@reading_steps, objective_id),
         true <- current > (Enum.at(progress, index) || 0) do
      index
    else
      _ -> nil
    end
  end

  @doc "The step `{quest_id, index}` done by standing in Creature2 `creature_id`, or nil."
  @spec stand_in_step(non_neg_integer()) :: {non_neg_integer(), non_neg_integer()} | nil
  def stand_in_step(creature_id), do: Map.get(@all_stand_in_steps, creature_id)

  @doc "Whether standing in the unit picks it up, using the unit up as a click would."
  @spec stand_in_pickup?(non_neg_integer()) :: boolean()
  def stand_in_pickup?(creature_id), do: Map.has_key?(@stand_in_pickups, creature_id)

  # The rule covers the steps of quests up to this level: the band the 2026-12-03 sweep read step by step.
  # Above it the same shape (28 steps) holds turret placements, a reputation threshold and steps done
  # with a tool the text names in words, which coming up to a unit would misread.
  @inert_step_max_level 15

  @doc """
  Every `inert_step?/1` of the quests up to level #{@inert_step_max_level}, and every checklist one of any
  level, built once: `%{approach: creature ids, gathered: creature ids, marker: objective ids}`
  (`approach_radius/1`, `gathered_unit?/1`, `marker_step?/1`).
  """
  @spec inert_steps() :: %{approach: MapSet.t(), gathered: MapSet.t(), marker: MapSet.t()}
  def inert_steps do
    case :persistent_term.get({__MODULE__, :inert_steps}, nil) do
      nil ->
        quests = Store.list(:quests)
        steps = build_inert_steps(quests)
        # Static data not loaded yet (a test without the Store): don't cache.
        if quests != [], do: :persistent_term.put({__MODULE__, :inert_steps}, steps)
        steps

      steps ->
        steps
    end
  end

  @quest_objective_keys [
    :objective0,
    :objective01,
    :objective02,
    :objective03,
    :objective04,
    :objective05
  ]
  @indicator_keys [
    :worldLocationsIdIndicator00,
    :worldLocationsIdIndicator01,
    :worldLocationsIdIndicator02,
    :worldLocationsIdIndicator03
  ]

  defp build_inert_steps(quests) do
    steps =
      for quest <- quests,
          factions = quest_factions(quest),
          key <- @quest_objective_keys,
          (oid = Map.get(quest, key) || 0) != 0,
          {:ok, row} <- [Store.get_quest_objective(oid)],
          Map.get(row, :type) == @activate_target_group_checklist or
            (Map.get(row, :type) == @activate_entity and
               (Map.get(quest, :conLevel) || 0) <= @inert_step_max_level),
          row = Map.put(row, :id, oid),
          inert_step?(row, factions),
          do: row

    none = %{approach: MapSet.new(), gathered: MapSet.new(), marker: MapSet.new()}

    Enum.reduce(steps, none, fn row, acc ->
      marker? =
        Map.get(row, :type) == @activate_entity and
          (Map.get(row, :targetGroupIdRewardPane) || 0) == 0 and
          Enum.any?(@indicator_keys, &((Map.get(row, &1) || 0) != 0))

      units = MapSet.new(step_units(objective_fields(row)))

      cond do
        marker? ->
          %{acc | marker: MapSet.put(acc.marker, row.id)}

        gather_step?(row.id) ->
          %{
            acc
            | approach: MapSet.union(acc.approach, units),
              gathered: MapSet.union(acc.gathered, units)
          }

        true ->
          %{acc | approach: MapSet.union(acc.approach, units)}
      end
    end)
  end

  defp hidden?(objective), do: Bitwise.band(Map.get(objective, :flags) || 0, 0x08) != 0

  # The unit an objective names as its means ("Collect Bingberries using a Gravitic Destabilizer")
  # is not one of its targets, whatever the event (`means_unit?/2`).
  defp unit_matches?(objective, {_kind, creature_id} = event, groups) do
    not means_unit?(Map.get(objective, :target_group, 0), creature_id) and
      unit_names?(objective, event, groups) and
      not launch_step?(objective, Map.get(objective, :data))
  end

  @doc """
  Is `objective` a step done by the launch of `spell4_id`: an ActivateEntity (5) whose `data` is that spell, cast by
  a pad (`speed_pads.json`) whose unit is in the step's TargetGroup? "Jump on the Airshroom" (Gotta Bounce 6385 and
  8027, QuestObjective 9811 and 14506): `data` 32685 is the "Wilderrun Trampoline Spell" of the Airshroom 28417, the
  one unit of TargetGroup 8872. (Creature2 32685, a Glitchbyte Leecher of Celestion, has the same number by chance.)
  The launch does it (`PlayerQuests.spell_succeeded/3`); a use of the unit does not: in a retail recording a player
  with the quest presses the Airshroom, gets the quest's line to choose and nothing else, and has the step done
  0.3 s after the launch. Of the client's ActivateEntity steps these two are the only ones.
  """
  @spec launch_step?(map(), non_neg_integer() | nil) :: boolean()
  def launch_step?(%{type: @activate_entity, data: spell4_id} = objective, spell4_id),
    do: launch_pads(objective) != []

  def launch_step?(_objective, _spell4_id), do: false

  @doc """
  The pads in the TargetGroup of `objective` that cast its spell, when a launch does it (`launch_step?/2`), or [].
  A pad outside the group with the same spell does the step too (the Airshroom 28047).
  """
  @spec launch_pads(map()) :: [non_neg_integer()]
  def launch_pads(%{type: @activate_entity, data: spell4_id} = objective)
      when is_integer(spell4_id) and spell4_id > 0 do
    case Map.get(objective, :target_group) || 0 do
      0 -> []
      group -> Enum.filter(BezgelorWorld.Zone.SpeedPads.pads_of(spell4_id), &(group in BezgelorWorld.Quest.Relations.target_groups(&1)))
    end
  end

  def launch_pads(_objective), do: []

  # "Rescue the captive XAS Researchers being harassed by Thundercall Pell" ("Urgent Rescue" 4509, QuestObjective
  # 6150, GitHub #2138): ActivateEntity, `data` 1572, a group of the Thundercall Pell to kill, and the reward-pane
  # TargetGroup 8699, the four XAS Researchers the map marks. The researchers are Friendly To All (219) with no
  # activate spell: nothing uses them, they are freed when their captors die. Their own kill counted, which made
  # them kill targets (`Faction.kill_target?/1`) a player could hurt. A unit only in the reward-pane group, not in
  # `data`'s group, that is Friendly To All and has no activate spell is such a captive: its kill does not count.
  # Of the client's ActivateEntity rows with a group in `data`, 6150 and the two sprays of 14227 and 14383 (Beryl
  # Forest, whose target 44283 is sprayed, not killed) have one.
  defp captive?(data, tg, creature_id, in_group?) do
    data not in [0, nil] and data != tg and not creature?(data) and in_group?.(tg) and not in_group?.(data) and
      case Store.get_creature_full(creature_id) do
        {:ok, creature} ->
          BezgelorWorld.Faction.friendly_to_all_faction?(Map.get(creature, :factionId)) and
            Enum.all?(0..3, &((Map.get(creature, :"spell4IdActivate0#{&1}") || 0) == 0))

        _ ->
          false
      end
  end

  # "Find the Lopp Groomsmen" ("Where Have All the Groomsmen Gone?" 5539, QuestObjective 8307, GitHub #2905):
  # ActivateEntity over a group of the snoglug 25644 and the four groomsmen; each groomsman is also the unit of a TalkTo
  # step of the quest
  # (8239-8242, hidden and required). A kill counted for 8307, which made them kill targets
  # (`Faction.kill_target?/1`) a player could hurt, and did not do the talk step the quest still waited for. A unit
  # that a TalkTo step of the quest names is there to be talked to: its kill does not count for an ActivateEntity step
  # of that quest, unless a kill step of the quest names it too (Pyrius Octavian 51440, 6591). Ten steps of the
  # client's tables have such units (docs/design/designed-values.md, Quests).
  defp talked_to?(objective_id, creature_id),
    do: MapSet.member?(talk_units(), {objective_id, creature_id})

  # {ActivateEntity objective id, Creature2 id} of those units, built once from the client tables.
  defp talk_units do
    case :persistent_term.get({__MODULE__, :talk_units}, nil) do
      nil ->
        quests = Store.list(:quests)
        units = build_talk_units(quests)
        # Static data not loaded yet (a test without the Store): don't cache.
        if quests != [], do: :persistent_term.put({__MODULE__, :talk_units}, units)
        units

      units ->
        units
    end
  end

  defp build_talk_units(quests) do
    for quest <- quests,
        rows = quest_objective_rows(quest),
        talked = for(%{type: @talk_to, data: unit} when unit not in [0, nil] <- rows, do: unit),
        talked != [],
        killed =
          for(
            %{type: t, data: unit} when t in [@kill_creature, @kill_creature2] <- rows,
            do: unit
          ),
        %{type: @activate_entity} = row <- rows,
        group = Map.get(row, :targetGroupIdRewardPane) || 0,
        group != 0,
        members = BezgelorData.Paths.target_group_creatures(group),
        unit <- talked -- killed,
        unit in members,
        into: MapSet.new(),
        do: {row.id, unit}
  end

  @doc """
  Is `objective_id` an ActivateEntity step with units to use beside others nothing uses, which counts no kill? Its
  units are those with an activate spell that has a QuestAdvanceObjective row for this very step, and one at least
  without any activate spell. "Rig dead Corrupted Cankertails to explode" ("Garbage Collection" 8059 and 7669,
  QuestObjective 14584 and 14394; GitHub #3661): TargetGroup 4952 is the live Cankertail 37965 and its two dead forms,
  whose spell 41350 advances the step. In retail recordings the kill counts nothing and the charge planted on the body
  does. The rule also holds for 7829 of "Set Them Free" (5324): the chains of the captives, beside the Osun
  who have the keys. (17643, "Take the Protostar Tram", is one by the number of a deprecated creature in its `data`.)
  docs/design/designed-values.md, Quests.
  """
  @spec done_by_use?(non_neg_integer() | nil) :: boolean()
  def done_by_use?(objective_id), do: MapSet.member?(use_steps(), objective_id)

  @doc "Has Creature2 `creature_id` an activate spell, by which a player uses it?"
  @spec usable?(non_neg_integer()) :: boolean()
  def usable?(creature_id), do: not no_use?(creature_id)

  # Those steps, built once from the client tables.
  defp use_steps do
    case :persistent_term.get({__MODULE__, :use_steps}, nil) do
      nil ->
        quests = Store.list(:quests)
        steps = build_use_steps(quests)
        # Static data not loaded yet (a test without the Store): don't cache.
        if quests != [], do: :persistent_term.put({__MODULE__, :use_steps}, steps)
        steps

      steps ->
        steps
    end
  end

  # (dataBits00 the Quest2 id, dataBits01 the 0-based index of the step)
  @quest_advance_objective 0x2A

  defp build_use_steps(quests) do
    for quest <- quests,
        {key, index} <- Enum.with_index(@quest_objective_keys),
        id = Map.get(quest, key),
        id not in [0, nil],
        {:ok, %{type: @activate_entity} = row} <- [Store.get_quest_objective(id)],
        units = own_units(objective_fields(row)),
        Enum.any?(units, &advances_when_used?(&1, quest_id(quest), index)),
        Enum.any?(units, &no_use?/1),
        into: MapSet.new(),
        do: id
  end

  defp quest_id(quest), do: Map.get(quest, :ID) || Map.get(quest, :id)

  defp no_use?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} -> no_activate_spell?(creature)
      _ -> false
    end
  end

  defp advances_when_used?(creature_id, quest_id, index) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        for(n <- 0..3, spell = Map.get(creature, :"spell4IdActivate0#{n}") || 0, spell != 0, do: spell)
        |> Enum.flat_map(&Store.get_spell4_effects/1)
        |> Enum.any?(
          &(Map.get(&1, :effectType) == @quest_advance_objective and Map.get(&1, :dataBits00) == quest_id and
              (Map.get(&1, :dataBits01) || 0) == index)
        )

      _ ->
        false
    end
  end

  defp quest_objective_rows(quest) do
    for key <- @quest_objective_keys,
        id = Map.get(quest, key),
        id not in [0, nil],
        {:ok, row} <- [Store.get_quest_objective(id)],
        do: row
  end

  defp unit_names?(objective, {kind, creature_id}, groups) do
    data = objective.data
    tg = Map.get(objective, :target_group, 0)
    in_group? = fn group -> group != 0 and group in groups end

    # A creature-typed objective names its creature by data, or by its
    # targetGroupIdRewardPane when data is 0 or that same group.
    names_creature? = data == creature_id or ((data == 0 or data == tg) and in_group?.(tg))

    # ActivateEntity: the client's marker matcher ignores `data` and matches the
    # TargetGroup, so a member of the group counts even when `data` names
    # something else ("Collect a Loftite Crystal by jumping through it", 5076:
    # data 6952, a deleted creature; TargetGroup 7534 = Loftite Crystal 13120).
    # ... and so does `data` when it names a TargetGroup rather than a creature (QuestObjective 8565,
    # "Into the Wild": ActivateEntity, data 2815 = a group of the A37 Augmentors, TargetGroup 0; 30
    # such rows). A creature id wins over a group id of the same number.
    activate_names? =
      names_creature? or in_group?.(tg) or (in_group?.(data) and not creature?(data))

    case {kind, objective.type} do
      # KillCreature names one Creature2 by `data`. Its reward-pane TargetGroup may list that creature with
      # its other forms (Wrathbone 67944 and his Veteran 71226, TargetGroup 12310, objective 18742 of
      # "Academy Award"): a member of the group that carries the same name as `data` counts. A member with
      # another name (Tekli in 13952, a Cage Override Console in 15316) is a different unit and does not.
      {:kill, t} when t in [@kill_creature, @kill_creature2] ->
        data == creature_id or (data != 0 and in_group?.(tg) and same_name?(data, creature_id))

      # data can also be a FactionIdGroup (6577 "Unfortunate Force": 3513 = faction 1018).
      {:kill, t} when t in [@kill_target_group, @kill_target_groups] ->
        in_group?.(data) or
          (data != 0 and data in BezgelorWorld.Quest.Relations.faction_groups(creature_id))

      # (`data` is a cluster of the retail server, not a creature: `Quest.KillClusters`)
      {:kill, @unknown15} ->
        creature_id in KillClusters.units(objective)

      {:kill, @virtual_collect} ->
        # A unit that drops the item as loot (`looted?/1`) is left to the loot, as for the text units.
        # One that covers the thing to collect (`covers?/2`) is left to what it uncovers.
        # The TargetGroup can also be a FactionIdGroup ("Collect Ancient Embers from Flamewalker Pell", 17755 of 9284:
        # faction 1115; the souls of Arcterra, 19165, 19166 and 19322).
        # A unit that is only touched is not fought (`touched_unit?/1`).
        not touched_unit?(creature_id) and
          ((in_group?.(tg) and not covers?(objective, creature_id)) or
             virtual_text_names?(objective, creature_id) or
             (not looted?(objective) and creature_id in virtual_collect_reference(objective).kill) or
             (BezgelorWorld.Quest.Relations.faction_group?(tg) and
                tg in BezgelorWorld.Quest.Relations.faction_groups(creature_id)))

      # data 0 + TargetGroup: escort/kill/talk targets as often as objects. A step that says to
      # defeat its own unit counts that unit's kill (`defeat_step?/1`).
      {:kill, @activate_entity} ->
        ((data != creature_id and activate_names?) or
           (data == creature_id and defeat_step?(Map.get(objective, :id)))) and
          not captive?(data, tg, creature_id, in_group?) and
          not talked_to?(Map.get(objective, :id), creature_id) and
          not done_by_use?(Map.get(objective, :id))

      {:kill, @gather_resource} ->
        data == creature_id

      {:activate, @activate_entity} ->
        activate_names? or anim_stand_in?(objective, creature_id)

      {:activate, t} when t in [@activate_entity2, @succeed_csi] ->
        names_creature? or shuts_step?(objective, creature_id)

      {:activate, t} when t in [@activate_target_group, @activate_target_group_checklist] ->
        in_group?.(data)

      {:activate, @unknown10} ->
        data == creature_id or in_group?.(data) or (data == 0 and in_group?.(tg))

      {:kill, @unknown10} ->
        data == 0 and in_group?.(tg)

      # (A looted objective's unit drops the item instead: the loot counts, not the use.)
      {:activate, @virtual_collect} ->
        in_group?.(tg) or (anim_stand_in?(objective, creature_id) and not looted?(objective)) or
          virtual_text_names?(objective, creature_id) or
          creature_id in virtual_collect_reference(objective).use

      {:activate, @gather_resource} ->
        data == creature_id

      # SucceedCSI by group (28): see the moduledoc.
      {:activate, @csi_objective} ->
        in_group?.(tg)

      {:interact, @csi_objective} ->
        false

      # The hidden VirtualCollect behind a talk step ("Something Old, New, Eldan, and Blue" 5546, 8340: virtual
      # item 287, the Old Lopp Map, TargetGroup 4134 = Treasure Hunter Ram, the unit of the TalkTo 8211 before it)
      # hands over its item when the player interacts with the unit; nothing else can do it, the unit has no spell
      # or prompt (report 2264, GitHub 1599). Only a single item: a hidden count of several (4156, 6705, 7081, ...)
      # is done by uses, which an interaction must not count a second time.
      {:interact, @virtual_collect} ->
        hidden?(objective) and Map.get(objective, :count, 1) <= 1 and in_group?.(tg)

      # NexusForever ClientEntityInteractionHandler: ActivateEntity, TalkTo, TalkToTargetGroup.
      {:interact, @activate_entity} ->
        activate_names?

      {:interact, @talk_to} ->
        names_creature?

      {:interact, @talk_to_target_group} ->
        in_group?.(data)

      _ ->
        false
    end
  end

  # -- purchases -------------------------------------------------------------------

  # Quest 9448, objective 18069 (type 5): the client text names Item2 54409 and Creature2 47172.
  # Its WorldLocation2 marks the shop, not the action that earns credit.
  @scripted_purchases %{18_069 => {47_172, 54_409}}

  @doc "The {vendor creature, Item2} required by a scripted purchase objective, or nil."
  @spec scripted_purchase(map()) :: {non_neg_integer(), non_neg_integer()} | nil
  def scripted_purchase(%{type: @activate_entity, id: id}), do: Map.get(@scripted_purchases, id)
  def scripted_purchase(_objective), do: nil

  @doc """
  Whether buying Item2 `item_id` from a vendor in `groups` (its TargetGroups) advances `objective`: a
  VirtualCollect (32) whose TargetGroup holds the vendor, for the item that is the virtual item's twin
  ("Buy a bottle of Oxian Oil from the Armor Shop", QuestObjective 10245: virtual item 181, TargetGroup
  4347 = Vern Virius, who sells Item2 17861).

  The client tables do not link the two: a VirtualItem is a name and an icon, and a vendor sells Item2
  rows. They are a pair when they share the Item2Type (170, the quest item type) and the name; two
  objectives are like this (the other is "Something Old, New, Eldan, and Blue", 8319, virtual item 288
  New Lopp Energy Rod, Item2 21416). A designed reading (docs/design/designed-values.md, Quests).

  Scripted purchases instead match the exact vendor creature and item the client text names.
  """
  @spec purchase_matches?(
          map(),
          non_neg_integer(),
          [non_neg_integer()] | MapSet.t(),
          non_neg_integer() | nil
        ) ::
          boolean()
  def purchase_matches?(objective, item_id, groups, vendor_creature_id \\ nil)

  def purchase_matches?(
        %{type: @virtual_collect, data: virtual_id} = objective,
        item_id,
        groups,
        _vendor
      ) do
    tg = Map.get(objective, :target_group, 0)
    tg != 0 and tg in groups and virtual_twin?(virtual_id, item_id)
  end

  def purchase_matches?(objective, item_id, _groups, vendor_creature_id),
    do: scripted_purchase(objective) == {vendor_creature_id, item_id}

  defp virtual_twin?(virtual_id, item_id) do
    with {:ok, virtual} <- Store.get(:virtual_items, virtual_id),
         {:ok, item} <- Store.get(:items, item_id),
         true <- Map.get(item, :type_id) == Map.get(virtual, :item2TypeId),
         name when is_binary(name) <- plain_name(Map.get(virtual, :localizedTextIdName)) do
      plain_name(Map.get(item, :name_text_id)) == name
    else
      _ -> false
    end
  end

  # A text without its plural markup ("Oxian Oil{p:Oxian Oil}").
  defp plain_name(text_id) when is_integer(text_id) and text_id > 0 do
    case Store.get(:texts, text_id) do
      {:ok, text} when is_binary(text) ->
        text |> String.replace(~r/\{p:[^}]*\}/, "") |> String.trim()

      _ ->
        nil
    end
  end

  defp plain_name(_), do: nil

  # -- places ---------------------------------------------------------------------

  # Marker radii below this are points on the map, not the area itself.
  @min_radius 15.0
  # Height allowed when the location gives no maxVerticalDistance.
  @min_height 20.0

  @doc """
  An objective completed by going somewhere: EnterArea (22, data a trigger
  volume of the world's map files, which we don't have) and ActivateEntity
  with neither data nor TargetGroup ("Follow the power cables that lead north
  of the Ancient Tower", "Investigate ship wreckage"), when they have a map
  marker (worldLocationsIdIndicator, WorldLocation2). Being inside a marker
  completes them: see `at_location?/3`. So does an ActivateEntity with no
  TargetGroup whose `data` is a unit the client offers nothing on (`marker_step?/1`).

  An EnterZone (17) objective is one only when its `data` names no WorldZone
  (`destination_zone/1`): otherwise it is done by arriving in that zone, and its
  marker is often the way there, not the place itself ("Use the teleporter in
  Bloodfire Village to enter the Combat Training Room", QuestObjective 19137: marker
  WorldLocation2 50307 on the teleporter in Deradune, `data` WorldZone 4820, the
  room in world 3406).

  Nor is an ActivateEntity that a quest ability advances: the four steps of "Indigenous Mapping" (6963,
  QuestObjective 12893, 12863, 12894 and 12895, "Release a mapjabbit in ...") are done by casting Spell4
  36553 "Release Mapjabbit" in their place (QuestAdvanceObjective, objective indexes 0 to 3, each behind an
  InSubZone prerequisite), so the marker only shows where. The first three name the spell in `data`, which
  reads as a unit (Creature2 36553, the Savage Coast Radar Dish) and made them `marker_step?/1` places; the
  fourth has no `data` and was a place as any data-less ActivateEntity with a marker is
  (`BezgelorWorld.Quest.Abilities.spell_advanced?/1`).

  Neither is a step a tutorial credits from a unit (`BezgelorWorld.Tutorial.unit_objective?/1`: the
  NPE's Bigger Explosive Sim-Mine, 21340, a data-less ActivateEntity whose marker is the mine), nor a hidden
  step its tied unit does (`anim_unit_steps/0`: Burn the Vermin Out's turret locations), nor an ActivateEntity
  that says to move through its target (`pass_through_text?/1`): "Collect Fireflies by jumping through them"
  (Nature's Nightlight 6680, 10491) has no `data`, and its 80 to 160 m markers only show where some of the
  fireflies are; nor a ride whose vehicle stands at the marker (`ride_steps/0`: Ish'amel's Leaky Blimp); nor a step
  that asks to complete an adventure (`Quest.ContentSteps.step?/1`: "Complete the Hycrest Insurrection adventure in Sim
  Core H-01", 16522), whose direction only leads to the Sim Core.
  """
  def location_objective?(objective) do
    # An escort ("Follow the Spatial Anomaly", 6165: no data, no TargetGroup, a 40 m marker where
    # it goes) is done by its unit, not by the player being at the marker (BezgelorWorld.Escorts).
    # An EnterArea that a ride also does ("Travel to Sylvan Glade", 16393: the Caravan Kurg) stays a
    # place: getting there some other way is travelling there (reports 1660, 1936, 1977). So does a
    # marker step a ride also does ("Escape the blast", 12933: Lukov's Speeder).
    Map.get(objective, :locations, []) != [] and
      not BezgelorWorld.Script.Registry.owned_objective?(Map.get(objective, :id)) and
      (objective.type == @enter_area or
         not BezgelorWorld.Escorts.on_arrival?(Map.get(objective, :id)) or
         marker_step?(objective)) and
      not (Map.has_key?(event_success_objectives(), Map.get(objective, :id)) and
             Map.get(objective, :id) not in @event_success_keeps_marker) and
      not BezgelorWorld.Quest.ContentSteps.step?(Map.get(objective, :id)) and
      not BezgelorWorld.Tutorial.unit_objective?(Map.get(objective, :id)) and
      is_nil(scripted_purchase(objective)) and
      not BezgelorWorld.Scripts.OpeningDoors.scripted_objective?(Map.get(objective, :id)) and
      not MapSet.member?(anim_unit_steps(), Map.get(objective, :id)) and
      not Map.has_key?(ride_steps(), Map.get(objective, :id)) and
      not BezgelorWorld.Quest.Abilities.spell_advanced?(Map.get(objective, :id)) and
      not BezgelorWorld.Quest.PrimalLifeEnergy.objective?(Map.get(objective, :id)) and
      (objective.type == @enter_area or
         (objective.type == @enter_zone and destination_zone(objective) == nil) or
         (objective.type == @activate_entity and
            (objective.data == 0 or Map.get(objective, :volume_area, false)) and
            Map.get(objective, :target_group, 0) == 0 and not reputation_objective?(objective) and
            not pass_through_text?(Map.get(objective, :id))) or
         event_stand_in?(objective) or trail?(objective) or marker_step?(objective) or
         Map.get(objective, :stand_in, false))
  end

  @doc """
  Does the step's row name nothing the server could count: an ActivateEntity (5) with no unit, TargetGroup, place or
  reputation threshold, or an EnterArea (22) with no place? `data` names no unit when it is 0, when it is a trigger
  volume (`volume_data?/1`), and in a row that counts something else than a unit (flag 0x400: "Complete PVP Matches"
  21217 has Generic Creature 1). Whether another rule counts it all the same is `Quest.UncountedSteps`' question.
  """
  @spec names_nothing?(map()) :: boolean()
  def names_nothing?(%{type: @activate_entity, data: data} = objective) do
    Map.get(objective, :target_group, 0) in [0, nil] and Map.get(objective, :locations, []) == [] and
      not reputation_objective?(objective) and
      (data in [0, nil] or volume_data?(objective) or
         (flag?(objective, @counts_elsewhere) and not unit_group?(data)))
  end

  def names_nothing?(%{type: @enter_area} = objective),
    do: Map.get(objective, :locations, []) == [] and Map.get(objective, :zones, []) == []

  def names_nothing?(_objective), do: false

  @doc """
  An ActivateEntity (5) whose `data` names no Creature2 and no TargetGroup of units, with no
  TargetGroup of its own: nothing to use, so `data` is a trigger volume (TriggerVolume2, a server
  table the client does not have), as EnterArea's `data` is. "Leave the Recombination Chamber"
  (Blinding Light 6882, QuestObjective 12845): `data` 3989, which as a TargetGroup would be the
  faction group of the Ravenous Mordesh (type 3), no unit to use; the objective has no map marker but
  a QuestDirection (133) whose first entry is in the Bio-Mech AH47 Complex. Such an objective without
  a marker is placed at that entry (`Quest.Info`) and done there, like a data-less ActivateEntity
  (a designed reading, docs/design/designed-values.md, Quests). Of the 1,556 ActivateEntity rows, 23
  have such `data`; 12845 is the one placed this way (the others have a marker of their own, which may be
  the unit the quest's script used, or neither marker nor direction).
  """
  @spec volume_data?(map()) :: boolean()
  def volume_data?(%{type: @activate_entity, data: data} = objective)
      when is_integer(data) and data > 0 do
    Map.get(objective, :target_group, 0) in [0, nil] and not creature?(data) and
      not unit_group?(data)
  end

  def volume_data?(_objective), do: false

  # A TargetGroup of units, as `Quest.Relations` reads them: creature lists (types 1 and 9) and groups of
  # groups (10 and 11).
  defp unit_group?(id),
    do: match?({:ok, %{type: type}} when type in [1, 9, 10, 11], Store.get(:target_groups, id))

  @doc """
  The WorldZone an EnterZone (17) objective is done in: its `data` when that is a
  WorldZone, else nil.

  NexusForever reads `data` as the zone id and credits it when the player's zone
  changes; every non-zero `data` of the 199 rows is a WorldZone but one (6389's 967, a
  row no quest uses, names none). The zone is the
  destination, wherever the marker is: of the 197 with a zone, 55 have their marker
  inside it and 129 outside, at the way in (a teleporter, a taxi kiosk, a ship's
  dock: "Use a Taxi Kiosk in Gallow to fly to Thayd", 7669, marker in Gallow, `data`
  122 Thayd). Being in the zone or one inside it completes the objective: on
  ClientZoneChange (`BezgelorWorld.Zone.PlayerQuests.zone_entered/4`), or at the next
  move of a player who is there already (`PlayerQuests.moved/3`).
  """
  @spec destination_zone(map()) :: non_neg_integer() | nil
  def destination_zone(%{type: @enter_zone, data: zone_id})
      when is_integer(zone_id) and zone_id > 0 do
    if match?({:ok, _}, Store.get(:zones, zone_id)), do: zone_id
  end

  def destination_zone(_objective), do: nil

  @show_target_markers 0x80
  # Faction2 219: friendly to everyone, the faction of the scenery units quests use.
  @scenery_faction 219

  @doc """
  A trail: a SucceedCSI (12) objective with target markers (flag 0x80) and a map marker whose creature nothing
  can use or fight: no activate spell (`spell4IdActivate00-03` all 0), no activation prompt, and Faction2 219
  (friendly to everyone). "Follow the mist trail" (Tracking Mistclaw, QuestObjective 14166, creature 32369
  "Mistclaw's Trail"; its Creature2ActionSet is "Q6584 Mistpaw's Ghosty Trail", a looping particle effect),
  "Follow the voice of the Wise One" (7372 to 7374, "Invis Soul Sprount Song Trail"), "Use the Sensor Array to
  locate ..." (7913). The unit cannot be activated by any message, so the only way left to reach it is to get
  there: being inside the objective's marker completes it, like the other location objectives
  (a designed reading, docs/design/designed-values.md, Quests).
  """
  @spec trail?(map()) :: boolean()
  def trail?(%{type: @succeed_csi, flags: flags, locations: [_ | _], data: data}) do
    Bitwise.band(flags, @show_target_markers) != 0 and
      case Store.get_creature_full(data) do
        {:ok, creature} -> inert?(creature) and Map.get(creature, :factionId) == @scenery_faction
        _ -> false
      end
  end

  def trail?(_objective), do: false

  # Nothing to press: no activate spell, no activation prompt, not a datacube (`spell_less?/1`)
  # and not a vehicle to board.
  defp inert?(creature) do
    no_activate_spell?(creature) and not prompt?(creature) and not datacube?(creature) and
      not boardable?(creature)
  end

  @doc """
  Is `creature_id` inert activatable scenery: no activate spell, no
  activation prompt, and no auto attack (nothing a live client can press or
  cast at)? Some such units are used by moving through them ("Jump through
  stasis fields to free the Dominion soldiers", 8855, the soldiers
  47687/47688; their Exile Stasis Fields 47684 are the same shape of unit),
  but so are emote targets, tour guides, escorts and many combatants whose
  model has no auto attack: `pass_through_unit?/1` is the narrower test the
  zone credits by (bez-6t8, bez-ie6).
  """
  @spec inert_scenery?(non_neg_integer()) :: boolean()
  def inert_scenery?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        inert?(creature) and
          (Store.get_creature_auto_attack(Map.get(creature, :creature2ModelInfoId) || 0) || 0) ==
            0

      _ ->
        false
    end
  end

  # -- defeating the step's own unit -------------------------------------------------

  # The short text of an ActivateEntity step that is a fight: "Defeat <its unit>", or "Challenge and
  # Defeat <its unit>".
  @defeat ~r/^\s*(?:challenge and\s+)?defeat\b/i

  @doc """
  Does QuestObjective `objective_id`'s short text begin with "Defeat" ("Challenge and Defeat")? Such
  an ActivateEntity step names, as its `data` and in its TargetGroup, a fighter with nothing to use
  (no activate spell): "The Root of Treachery" (6047) step 9252, Mercenary Arkos 33767;
  Augmented Kevo 36265 (13670, 13899); Elder Gorganoth 56948 (17908). The
  kill is the only way to do it, so the kill of that unit counts (designed; player reports 358, 536,
  919: Arkos killed, no credit). Other ActivateEntity steps on their own unit (a ride, a scan, a
  conversation) keep the rule that the unit's kill does not count.
  """
  @spec defeat_step?(non_neg_integer() | nil) :: boolean()
  def defeat_step?(objective_id) when is_integer(objective_id) do
    with {:ok, row} <- Store.get_quest_objective(objective_id),
         {:ok, text} when is_binary(text) <-
           BezgelorData.get_text(Map.get(row, :localizedTextIdShort) || 0) do
      Regex.match?(@defeat, text)
    else
      _ -> false
    end
  end

  def defeat_step?(_objective_id), do: false

  @doc """
  Whether the creature is a crystal that a collection step is done with by jumping into it, though no column of the
  step names it: the Loftite Crystals outside Exo-Lab 729 (4485) and the Crystallized Water of Silverscale Station
  (8858, 8859).
  """
  @spec jump_crystal?(non_neg_integer()) :: boolean()
  def jump_crystal?(creature_id), do: creature_id in @jump_crystals

  # Units that die as they are passed through. The Eldan Energy Shard of "Tresayne's Late Arrival" (7759, 18016): the one
  # row of its own Creature2ActionSet (3914) is "SFX on Death" (event 1, VisualEffect 43699), nothing can fight it, and in a
  # recording of the live game each shard bursts into light cubes as it counts
  # (https://www.youtube.com/watch?v=Tqs8uenz6b4&t=1424, 23:44 to 24:01; GitHub #2483). The action sets of the other
  # pass-through units (13, 82, 367, 2963) have no such row.
  @bursting_units [58_900]

  @doc """
  Does the unit of `creature_id` burst for the player who passes through it: dead for that player's client, whose model
  and action set then play its death, and gone from their view once that has played (`Zone.Instance`,
  `passed_unit_spent/5`)?
  """
  @spec bursting_unit?(non_neg_integer()) :: boolean()
  def bursting_unit?(creature_id), do: creature_id in @bursting_units

  # -- passing through ------------------------------------------------------------

  # An objective text that has the player move through its target: "Jump through stasis
  # fields to free ..." (15897), "Free ... by jumping through stasis fields" (15898), "Collect
  # a Loftite Crystal from the Loftite Cliffs by jumping through it" (5076), "Jump through
  # Primal Manifestation" (21294, 21307), "Jump through Weave Knot" (16365), "Jump through
  # flying Whimfibers outside the East Gate to collect them" (7517), "Go through the
  # holorings" (19019), "falling through Primal Energy Balls" (18558). Other verbs before
  # "through" are not movement into a unit ("Read through the Datacube", "Dig through
  # Darkloam Graves", "Sneak through Ivory Hall", "Make your way through the Alpha Sanctum").
  # "though" is the client's misspelling in one row: "Disrupt ... by jumping though its energy core"
  # (Power Surge 4842, QuestObjective 6801; its twins 6802 and 6804 say "through"). No other
  # objective text has a movement verb before "though".
  @through ~r/\b(?:jump|jumping|move|moving|go|going|run|running|fly|flying|fall|falling)\s+thr?ough\b/i

  @doc """
  Does QuestObjective `objective_id` say, in its full or short text, that the player
  moves through its target ("Jump through ...", "... by jumping through it", "Move
  through ...", "Go through ...")? The client tables hold nothing else that marks a
  contact objective: the QuestObjective type is the plain ActivateEntity (5) or a
  checklist (14), its flags are those of any objective (15897: 4, 5076: 3, 16365: 0),
  and the targets' Creature2 rows are shared with units used in other ways (the Exile
  Stasis Field 47684, Simple entity, flags 17, uiFlags 175, is the same shape as the
  Strange Panel 32742 that an escort's script checks off in 6878). There is no trigger
  volume in the client tables; the map files would have them.
  """
  @spec pass_through_text?(non_neg_integer()) :: boolean()
  def pass_through_text?(objective_id) do
    case Store.get_quest_objective(objective_id) do
      {:ok, row} ->
        Enum.any?([:localizedTextIdFull, :localizedTextIdShort], fn key ->
          case BezgelorData.get_text(Map.get(row, key) || 0) do
            {:ok, text} when is_binary(text) -> Regex.match?(@through, text)
            _ -> false
          end
        end)

      _ ->
        false
    end
  end

  @doc """
  Is `creature_id` a unit used by passing through it: inert scenery
  (`inert_scenery?/1`: nothing to press, cast at or fight) whose activation advances an
  objective that says to move through it (`pass_through_text?/1`)? The Dominion Soldiers
  47687/47688 of "Stasis, Interrupted" (15897/15898, TargetGroup 6671), the Loftite
  Crystal 13120 of "By Leaps and Bounds" (5076, TargetGroup 7534), the Primal
  Manifestation 73500 (21294/21307), the Weave Knot 52989 (16365) and the Whimfibers
  20791/20870/20875 (7517, TargetGroup 7618). Only these are credited by moving through
  them (`BezgelorWorld.Zone.PassThrough`, `Zone.Instance` `inert_units_moved/4`): an emote target ("Kneel before
  the Spectre of Despair", 18563), a tour guide ("Hop on Belle Walker", 18895), an escort
  ("Escort Calidor as he explores", 12598) or a boss with no auto attack is not.

  A captive the player is sent to free counts too, auto attack or not, when it is a unit
  with nothing to use whose own faction is friendly towards both player factions
  (`captive?/1`): it never fights a player, so its model's auto attack says nothing. The
  Protostar Employees 26138 of "Abduction Junction" ("Move through abduction beams to break
  their hold on Protostar Employees", 8842, TargetGroup 6309; Faction2 255, Creature2ModelInfo
  375 with the humanoid auto attack) and the Trapped Field Researcher 49405 (15973,
  TargetGroup 6945; Friendly To All) are such units (GitHub #1070). The combatants named by
  other such steps (the Windyburrow critters of 7140, the Roseguard of 17798, the Halonzoa of
  9757) are hostile to players and are not.
  """
  @spec pass_through_unit?(non_neg_integer()) :: boolean()
  def pass_through_unit?(creature_id), do: MapSet.member?(pass_through_units(), creature_id)

  @doc "Every `pass_through_unit?/1` creature, built once from the client tables."
  @spec pass_through_units() :: MapSet.t()
  def pass_through_units do
    case :persistent_term.get({__MODULE__, :pass_through_units}, nil) do
      nil ->
        objectives = Store.list(:quest_objectives)

        units =
          objectives
          |> build_pass_through_units()
          |> MapSet.union(means_targets())
          |> MapSet.union(MapSet.new(@jump_crystals))
          |> MapSet.union(touched_units())

        # Static data not loaded yet (a test without the Store): don't cache.
        if objectives != [], do: :persistent_term.put({__MODULE__, :pass_through_units}, units)
        units

      units ->
        units
    end
  end

  defp build_pass_through_units(rows) do
    objectives =
      for row <- rows, pass_through_text?(row.id) do
        %{
          id: row.id,
          type: Map.get(row, :type, 0),
          data: Map.get(row, :data, 0),
          flags: Map.get(row, :flags, 0),
          target_group: Map.get(row, :targetGroupIdRewardPane, 0)
        }
      end

    # A VirtualCollect with no TargetGroup names its unit only in its text ("Jump through
    # $m(creature=58900)", Tresayne's Late Arrival 7759, objective 18016: `data` is the virtual item).
    named =
      MapSet.new(
        Enum.flat_map(objectives, &[&1.data, &1.target_group | virtual_collect_text_units(&1)])
      )

    for creature <- Store.list(:creatures_full),
        id = Map.get(creature, :ID) || Map.get(creature, :id),
        groups = BezgelorWorld.Quest.Relations.target_groups(id),
        MapSet.member?(named, id) or Enum.any?(groups, &MapSet.member?(named, &1)),
        inert_scenery?(id) or captive?(id),
        Enum.any?(objectives, &advanced_by_activation?(&1, id, groups)),
        into: MapSet.new(),
        do: id
  end

  # -- the means an objective names --------------------------------------------------

  # "Collect Bingberries using a $(creature=25167) in the Bingberry Orchard"
  @using ~r/\busing (?:a|an|the)\s+\$m?\(creature=(\d+)\)/i

  @doc """
  Is `creature_id` the means, not a target, of the objectives of TargetGroup `group`? It is when an
  objective of that group says to do it "using a $(creature=X)" for X in the group, and the group also
  holds inert scenery (`inert_scenery?/1`: nothing to press, cast at or fight), the targets the means
  reaches. "Bringing in the Harvest" (2581, QuestObjective 3050, and its daily 3892, 5061, both Dominion):
  "Collect Bingberries using a Gravitic Destabilizer in the Bingberry Orchard", TargetGroup 7556 = the
  Gravitic Destabilizer 25167 (activate spell 24580, two 45 s unit property modifiers on the player:
  the low gravity) and the Ripe Bingberry 25214, a Simple entity high in the orchard trees. The quest
  text: "Use the Gravitic Destabilizer to jump into the trees and harvest bingberries." The hidden
  VirtualCollect of the same quest (14706, 14705) names the same group. Using the Destabilizer counts
  for none of them; the berries are collected by moving into them (`means_targets/0`, player reports
  227, 962, 1043, 1114). Of the client's objectives only these two say "using a" unit of their own
  group beside inert scenery; "after using $m(creature=66267)" (18558, 18642), whose group holds the
  means alone, keeps counting its use. Designed reading (docs/design/designed-values.md, Quests).
  """
  @spec means_unit?(non_neg_integer() | nil, non_neg_integer()) :: boolean()
  def means_unit?(group, creature_id) when is_integer(group) and group > 0,
    do: creature_id in Map.get(means_units(), group, [])

  def means_unit?(_group, _creature_id), do: false

  @doc "TargetGroup => the units `means_unit?/2` names in it, built once from the client tables."
  @spec means_units() :: %{non_neg_integer() => [non_neg_integer()]}
  def means_units do
    case :persistent_term.get({__MODULE__, :means_units}, nil) do
      nil ->
        objectives = Store.list(:quest_objectives)
        units = build_means_units(objectives)
        # Static data not loaded yet (a test without the Store): don't cache.
        if objectives != [], do: :persistent_term.put({__MODULE__, :means_units}, units)
        units

      units ->
        units
    end
  end

  defp build_means_units(rows) do
    for row <- rows,
        group = Map.get(row, :targetGroupIdRewardPane) || 0,
        group != 0,
        means = text_means(row),
        means != [],
        units = BezgelorData.Paths.target_group_creatures(group),
        named = Enum.filter(means, &(&1 in units)),
        named != [],
        Enum.any?(units -- named, &inert_scenery?/1),
        reduce: %{} do
      acc -> Map.update(acc, group, named, &Enum.uniq(&1 ++ named))
    end
  end

  defp text_means(row) do
    for key <- [:localizedTextIdFull, :localizedTextIdShort],
        {:ok, text} when is_binary(text) <- [BezgelorData.get_text(Map.get(row, key) || 0)],
        [_, id] <- Regex.scan(@using, text),
        uniq: true,
        do: String.to_integer(id)
  end

  @doc """
  Is `creature_id` a target that an objective's means reaches (`means_unit?/2`): the Ripe Bingberry
  25214? It counts when the player touches it, not in the column about it
  (`BezgelorWorld.Zone.PassThrough`).
  """
  @spec means_target?(non_neg_integer()) :: boolean()
  def means_target?(creature_id), do: MapSet.member?(means_targets(), creature_id)

  # The inert scenery of a group whose objective names its means (`means_unit?/2`): the targets the
  # means reaches, used by moving into them (`pass_through_unit?/1`).
  defp means_targets do
    for {group, means} <- means_units(),
        unit <- BezgelorData.Paths.target_group_creatures(group) -- means,
        inert_scenery?(unit),
        into: MapSet.new(),
        do: unit
  end

  # The player factions (Exile, Dominion) and the faction level from which a unit is friendly to them
  # (`BezgelorWorld.Faction.client_level/3`: 8 Popular and up).
  @player_factions [166, 167]
  @friendly_level 8

  # A unit with nothing to use whose own faction is friendly towards both player factions: it never
  # fights a player, whatever its model's auto attack (`pass_through_unit?/1`).
  defp captive?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        faction = Map.get(creature, :factionId) || 0

        inert?(creature) and faction != 0 and
          Enum.all?(
            @player_factions,
            &(BezgelorWorld.Faction.client_level(faction, &1) >= @friendly_level)
          )

      _ ->
        false
    end
  end

  # The objective an activation of the creature advances (as `matches?/3`), or the quest item
  # a CollectItem objective of the same TargetGroup takes from it
  # (`BezgelorWorld.Zone.PlayerQuests.quest_drops/2`).
  defp advanced_by_activation?(objective, creature_id, groups) do
    matches?(objective, {:activate, creature_id}, groups) or
      (objective.type == 4 and objective.target_group != 0 and objective.target_group in groups)
  end

  @doc """
  Is `creature_id` a scenery object: a Simple entity (Creature2 CreationTypeEnum 10) of
  Faction2 219, friendly to everyone, with no activate spell and no activation prompt?
  Such a unit is a thing in the world, not a person: an Exile Stasis Field projector
  (47684), an Exile Abduction Beam (47714, the hologram column a captive floats in), a
  Whimfiber of "Out on a Whim" (5183), the Protective Weaves of 9073. (Its model's auto
  attack, which `inert_scenery?/1` also checks, does not matter here: the beam's
  Creature2ModelInfo 619 is the humanoid one.) A quest target that is not one but has one
  at its own spot is its captive: the Dominion Soldiers 47687/47688 of "Stasis,
  Interrupted" (`Zone.Instance`, freed captives).
  """
  @simple_entity 10

  @spec scenery_object?(non_neg_integer()) :: boolean()
  def scenery_object?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        Map.get(creature, :CreationTypeEnum) == @simple_entity and
          Map.get(creature, :factionId) == @scenery_faction and inert?(creature)

      _ ->
        false
    end
  end

  # The action sets of the Ikthian and the Exile Abduction Beam (Creature2Action 1260 and 5051): an invisible
  # unit that plays the beam (VisualEffect 13298, 15260).
  @abduction_beam_sets [642, 2259]

  @doc """
  Is `creature_id` a beam that holds a captive in the air: the Ikthian Abduction Beam 26137 of "Abduction
  Junction" (5833) or the Exile one 47714 of "Stasis, Interrupted"? The Ikthian one has no faction and is no
  Simple entity, so it is no `scenery_object?/1`.
  """
  @spec abduction_beam?(non_neg_integer()) :: boolean()
  def abduction_beam?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} -> Map.get(creature, :creature2ActionSetId) in @abduction_beam_sets
      _ -> false
    end
  end

  @doc """
  CompleteEvent (25) objective whose public event the server doesn't run: the
  seven Exile 1-15 quests that name one ("Ghost Intel" 314, "Coming in Hot!"
  99, and "Primal Extraction" 336, "Gallow's Departed" 92, "Ravenous Dusk" 334,
  "The Lifeblood Pool" 319 and "Rowsdower at Stake" 316, see below)
  point at events that are missing from PublicEvent.tbl (92, 316), have no
  objectives (99) or belong to housing-dungeon maps (314, 319, 334, 336), and their
  objectives' map markers are in Algoroc and Celestion (336 has none). With no event to run, being in the
  marker stands in for it (a designed stand-in, see designed-values.md); an
  event with a definition (`BezgelorWorld.PublicEvent.Definitions`) credits the
  objective when it ends in success (`Zone.PublicEvents`) instead, unless the
  definition does not serve the quest: an event in a world that is none of the
  quest's, or an open-world event whose level is above the quest's (see
  `unserved?/1` below); the marker stands in then.

  A step whose `data` is a holdout the server runs (one with a record in `BezgelorData.QuestHoldouts`, as "Defend the
  Gate" has) has no stand-in:
  `BezgelorWorld.Scripts.QuestHoldouts` does it. The other steps of this type most likely name a holdout
  (PathSoldierEvent) too, and not a public event (see that module); they keep the rules here until they have a record.
  """
  def event_stand_in?(objective) do
    objective.type == @complete_event and Map.get(objective, :locations, []) != [] and
      event_use_units(objective) == [] and
      not BezgelorData.QuestHoldouts.holdout?(Map.get(objective, :id)) and
      not BezgelorWorld.Scripts.HostileNegotiations.handles?(Map.get(objective, :id)) and
      not BezgelorWorld.Scripts.StrangeIdol.handles?(Map.get(objective, :id)) and
      not BezgelorWorld.Scripts.BuzzbingOnslaught.handles?(Map.get(objective, :id)) and
      not BezgelorWorld.Scripts.HoldTheLine.handles?(Map.get(objective, :id)) and
      (not event_defined?(objective.data) or unserved?(objective))
  end

  @doc "Units that must actually be activated for an audited CompleteEvent objective instead of its fallback."
  @spec event_use_units(map()) :: [non_neg_integer()]
  def event_use_units(%{type: @complete_event, id: @recover_meadow_point_data}),
    do: designed_use_units(@recover_meadow_point_data)

  def event_use_units(_objective), do: []

  @expedition_quest_type 11
  @expedition_event_type 19


  @doc """
  The in-instance expedition quests' steps that the expedition's public event does when it succeeds:
  `%{objective id => PublicEvent id}`. A quest of type 11 whose WorldZone is the WorldZone of exactly
  one public event of type 19 (the expeditions' events), or whose WorldZone lies inside such an event's
  (the nearest zone up the parentZoneId chain that has any: "Expedition: Outpost M-13" 10125 is in
  1184, inside 2014, inside event 108's 1582; no other type-11 quest changes by that), and its ActivateEntity objectives with no
  `data`, no TargetGroup and no marker in that event's world. "Expedition: They Came from Fragment
  Zero!" (10126, WorldZone 4618 = event 680's): its step 19344 "Find out what happened to Lola's crew"
  has only the marker 49362 in Deradune (world 22, the transport "Lost in the Ring" sends players to),
  which did the step for a player walking past it and never for one who finished the run (reports 1511,
  1513, 1543, 756). The instance's Lola (71762) gives and receives the quest, and its completed summary
  tells the whole run. The same shape: Infestation 10127 (event 95), Space Madness 10128 (event 390).
  Deep Space Exploration's steps (10130, 10131) have markers in the instance and stay places. That the
  event's success is what did the step is a reading (designed-values.md, Quests); such a step is not a
  place (`location_objective?/1`), and `PlayerQuests.objective/4` credits it with the event's
  CompleteEvent.

  Two more expedition quests are of type 7 and in WorldZone 203 (Southern Whitevale), not their event's, so no
  zone leads to their event; their title does, word for word: "Expedition: Evil from the Ether!" (10114, step 19332,
  event 781) and "Expedition: Rage Logic" (6837, step 12547). Both steps name Creature2 32326, Axiom, the normal boss of
  Rage Logic, as the Prime quests all name a unit of Stormtalon's Lair: a placeholder that no player can use. Rage
  Logic runs two events of that name; the one that ends the run is 214, the only one of the two with a
  RewardRotationContent (`titled_expedition_steps/2`).
  """
  @spec event_success_objectives() :: %{non_neg_integer() => non_neg_integer()}
  def event_success_objectives,
    do: cached_table(:event_success_objectives, &build_event_success_objectives/2)

  @prime_expedition_quest_type 7

  @doc """
  The "Expedition: Prime" quests' steps that the expedition's public event does when it succeeds on veteran
  difficulty: `%{objective id => PublicEvent id}`. A quest of type 7 whose WorldZone is the WorldZone of exactly one
  public event of type 19, and its ActivateEntity objectives with no TargetGroup and no marker. "Expedition: Prime
  They Came from Fragment Zero!" (9909, 9912; WorldZone 4618 = event 680's): its one step "Head to Fragment Zero and
  find the lost freighter" (18922, 18926) names Creature2 33406, "[STL] e314 - Stormtalon - Veteran", a unit of
  Stormtalon's Lair that no expedition holds, so no unit could do it (report 2517). All twelve such Prime quests
  (Fragment Zero, Infestation, Space Madness, Deep Space Exploration, The Gauntlet, Evil from the Ether) carry that
  `data`; the Prime dungeon quests (Stormtalon's Lair 9843, 9844) kill that very creature "on Prime difficulty". The
  Prime matching types (MatchingGameType 82, 88) run the maps at veteran difficulty (`Matching.Data.difficulty/1`),
  so the step is done by the event's success in a veteran instance (`Zone.PublicEvents`), not in a normal one. That
  the event's success is what did the step is a reading (designed-values.md, Quests).

  Outpost M-13 (9915, 9916) and Rage Logic (9919, 9920) have the same step, but their quests' WorldZones (1184, 1642)
  are not their events' (1582; 1644 and 2395). Their title leads to the event: "Expedition: Prime " and the event's
  name, as the finder's Prime lists name the two maps. Of Rage Logic's two events the title takes 214, the one that ends
  the run (`titled_expedition_steps/3`).
  """
  @spec prime_event_success_objectives() :: %{non_neg_integer() => non_neg_integer()}
  def prime_event_success_objectives do
    cached_table(:prime_event_success_objectives, &build_prime_event_success_objectives/2)
  end

  defp cached_table(key, build) do
    case :persistent_term.get({__MODULE__, key}, nil) do
      nil ->
        quests = Store.list(:quests)
        table = build.(quests, Store.list(:public_events))
        # Static data not loaded yet (a test without the Store): don't cache.
        if quests != [], do: :persistent_term.put({__MODULE__, key}, table)
        table

      table ->
        table
    end
  end

  defp build_event_success_objectives(quests, events) do
    for {oid, row, event} <- expedition_steps(quests, events, @expedition_quest_type),
        (Map.get(row, :data) || 0) == 0,
        not Enum.any?(@indicator_keys, &(marker_world(Map.get(row, &1)) == event.worldId)),
        into: titled_expedition_steps(quests, events),
        do: {oid, Map.get(event, :ID) || Map.get(event, :id)}
  end

  @titled_expedition_quest_type 7
  # Quest2 questContentFinderTypeEnum: 2 a dungeon or an adventure, 3 an expedition.
  @expedition_content 3

  # The ActivateEntity objectives with no marker of the type-7 expedition quests whose title is the name of one
  # expedition event that ends its run (it has a RewardRotationContent; Rage Logic's first half, 213, has none).
  defp titled_expedition_steps(quests, events, event_names \\ &[&1]) do
    by_name =
      events
      |> Enum.filter(
        &(Map.get(&1, :publicEventTypeEnum) == @expedition_event_type and
            (Map.get(&1, :rewardRotationContentId) || 0) > 0)
      )
      |> Enum.group_by(&BezgelorData.Names.text(Map.get(&1, :localizedTextIdName)))

    for quest <- quests,
        Map.get(quest, :type) == @titled_expedition_quest_type,
        Map.get(quest, :questContentFinderTypeEnum) == @expedition_content,
        title = BezgelorData.Names.text(Map.get(quest, :localizedTextIdTitle)),
        [event] <- [Enum.flat_map(event_names.(title), &Map.get(by_name, &1, []))],
        key <- @quest_objective_keys,
        (oid = Map.get(quest, key) || 0) != 0,
        {:ok, row} <- [Store.get_quest_objective(oid)],
        Map.get(row, :type) == @activate_entity,
        not Enum.any?(@indicator_keys, &((Map.get(row, &1) || 0) != 0)),
        into: %{},
        do: {oid, Map.get(event, :ID) || Map.get(event, :id)}
  end

  defp build_prime_event_success_objectives(quests, events) do
    for {oid, row, event} <- expedition_steps(quests, events, @prime_expedition_quest_type),
        not Enum.any?(@indicator_keys, &((Map.get(row, &1) || 0) != 0)),
        into: titled_expedition_steps(quests, events, &prime_event_names/1),
        do: {oid, Map.get(event, :ID) || Map.get(event, :id)}
  end

  # Some of the events are called "Expedition: ..." themselves.
  defp prime_event_names("Expedition: Prime " <> name), do: [name, "Expedition: " <> name]
  defp prime_event_names(_title), do: []

  # The ActivateEntity objectives with no TargetGroup of the quests of `quest_type` whose WorldZone is the WorldZone
  # of exactly one expedition event (type 11: or lies inside it, `quest_zone_events/3`): `{objective id, objective
  # row, event}`.
  defp expedition_steps(quests, events, quest_type) do
    by_zone =
      events
      |> Enum.filter(&(Map.get(&1, :publicEventTypeEnum) == @expedition_event_type and (Map.get(&1, :worldZoneId) || 0) > 0))
      |> Enum.group_by(& &1.worldZoneId)

    for quest <- quests,
        Map.get(quest, :type) == quest_type,
        [event] <- [quest_zone_events(by_zone, Map.get(quest, :worldZoneId) || 0, quest_type)],
        key <- @quest_objective_keys,
        (oid = Map.get(quest, key) || 0) != 0,
        {:ok, row} <- [Store.get_quest_objective(oid)],
        Map.get(row, :type) == @activate_entity,
        (Map.get(row, :targetGroupIdRewardPane) || 0) == 0,
        do: {oid, row, event}
  end

  # The expedition events of a quest's WorldZone. A type-11 quest also takes those of the nearest zone its WorldZone
  # is inside (parentZoneId): "Expedition: Outpost M-13" (10125) is in WorldZone 1184, inside 2014, inside 1582,
  # event 108's. The Prime rule keeps to the quest's own WorldZone, and finds the others by their title
  # (`prime_event_success_objectives/0`).
  defp quest_zone_events(by_zone, zone_id, @expedition_quest_type), do: zone_events(by_zone, zone_id, 0)
  defp quest_zone_events(by_zone, zone_id, _quest_type), do: Map.get(by_zone, zone_id, [])

  defp zone_events(_by_zone, zone_id, depth) when zone_id in [0, nil] or depth >= 16, do: []

  defp zone_events(by_zone, zone_id, depth) do
    case Map.get(by_zone, zone_id) do
      nil ->
        case Store.get(:zones, zone_id) do
          {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
            zone_events(by_zone, parent, depth + 1)

          _ ->
            []
        end

      events ->
        events
    end
  end

  defp marker_world(id) when is_integer(id) and id > 0 do
    case Store.get_world_location(id) do
      {:ok, %{worldId: world}} -> world
      _ -> nil
    end
  end

  defp marker_world(_id), do: nil

  @doc """
  CompleteEvent (25) objective that has neither an event the server runs for
  this quest nor a map marker, and that is no holdout with a record: 12 steps
  of 11 quests, as the Osun Echoes of "The Iceblood Barrow" (10435, 633)
  after the tomb is opened. An event is run for a quest when it has a definition and
  is open-world, or instanced in one of the quest's worlds (`quest_worlds`,
  set by `BezgelorWorld.Quest.Info`). The objective completes with the one
  before it (`BezgelorWorld.Quest.QuestLog`), which is where the defence
  would begin. Objectives with a marker keep `event_stand_in?/1`, which asks
  only for a definition: a quest outside a dungeon that names the dungeon's
  event (20 of the 24 defined ones) is completed by the run, not by walking
  to its entrance. A holdout the server runs (`BezgelorData.QuestHoldouts`,
  "Terminated!" and the three defences of "Primal Extraction") is not one
  either: winning it does the step.
  """
  def paired_event?(objective) do
    objective.type == @complete_event and Map.get(objective, :locations, []) == [] and
      not BezgelorData.QuestHoldouts.holdout?(Map.get(objective, :id)) and
      event_use_units(objective) == [] and not event_runs_for_quest?(objective)
  end

  @doc """
  A reputation threshold objective (see `BezgelorWorld.Quest.Info`): progress
  is the character's standing with `reputation_faction`
  (`BezgelorWorld.Zone.PlayerQuests.reputation_standing/3`), not a place.
  """
  def reputation_objective?(objective),
    do: Map.get(objective, :reputation_faction, 0) not in [nil, 0]

  # -- designed stand-ins: type 5 objectives no event completes ----------------------------
  #
  # The audit of the ActivateEntity objectives that name nothing to use (docs/design/quest-objective-coverage.md,
  # `tools/research/type5_objectives.py`) sorts them into classes. For `sole_step`, `follow_up` and `store`
  # nothing in the client data says what completed the row: retail's server script did. The rules below are our
  # design choice, not retail evidence (docs/design/designed-values.md, Quests). Each tests the class's shape;
  # where the class holds rows the stand-in would hand over for nothing, it is limited to the audited rows.

  # `sole_step`: "Look to the sky" (They're Back! 3766). The class's other 13 rows of levels 1 to 15 are a
  # puzzle (3156), a taxi ride (7543), gift components (9793, 9820-9827) and a five-player watch party
  # (10638, 10639), which accepting the quest must not complete. Re-evaluate: bez-8fzv.
  @sole_step_stand_ins [4855]

  # `follow_up`: "The cure worked!" (The New Plague 5618). The class's other rows of levels 1 to 15 wait for
  # steps nothing completes (Frontal Siege 3132, Combat Training 9879) or are holiday content left for
  # evidence (To the Lofty Outlet 9829, 9830); at every level the shape holds 129 rows, among them "Use the
  # Content Finder to complete a Prime Expedition", which the step before must not complete. Re-evaluate:
  # bez-83i0.
  #
  # Further audited rows of the class, each a scene retail played after the step before it (2026-12-06; our design,
  # not retail evidence): "Wait for Sergeant Kara's arrival in Stormwing Fortress" (Secure Landing 4676, objective 6459,
  # after "Move to a safe spot") and "Behold the Thought Forge activation in Shiverskull Tower" (Forging Ahead 10425 and
  # 10431, 21183 and 21182, after accessing the Thought Forge).
  @follow_up_stand_ins [13_062, 6459, 21_182, 21_183]

  # Nothing to use: an ActivateEntity with no `data`, no TargetGroup, no place (marker or direction) and no
  # reputation threshold.
  defp nothing_to_use?(objective) do
    Map.get(objective, :type) == @activate_entity and Map.get(objective, :data, 0) == 0 and
      Map.get(objective, :target_group, 0) in [0, nil] and
      Map.get(objective, :locations, []) == [] and
      not reputation_objective?(objective)
  end

  defp flag?(objective, flag), do: Bitwise.band(Map.get(objective, :flags, 0), flag) != 0

  @doc """
  A designed stand-in of class `sole_step`: the quest's only required objective, visible, with nothing to use
  ("Look to the sky", They're Back! 3766, objective 4855; the ship's arrival was a scripted scene). It is
  done when the quest is accepted, like a hidden objective nothing drives (`BezgelorWorld.Quest.Info.undriven?/1`).
  Limited to the audited row (see `@sole_step_stand_ins`). Our design, not retail evidence; bez-8fzv.
  """
  @spec sole_step_stand_in?(map()) :: boolean()
  def sole_step_stand_in?(%{id: id} = objective) when id in @sole_step_stand_ins,
    do: nothing_to_use?(objective) and not flag?(objective, 0x08) and not flag?(objective, 0x20)

  def sole_step_stand_in?(_objective), do: false

  @doc """
  A designed stand-in of class `follow_up`: a visible, required, sequential step with nothing to use after
  another required step ("The cure worked!", The New Plague 5618, objective 13062, after "Use I.V. units to
  cure prisoners"). It completes together with the step before it (`BezgelorWorld.Quest.QuestLog`), as a
  CompleteEvent with no event does (`paired_event?/1`). Limited to the audited row (see
  `@follow_up_stand_ins`). Our design, not retail evidence; bez-83i0.
  """
  @spec follow_up_stand_in?(map()) :: boolean()
  def follow_up_stand_in?(%{id: id} = objective) when id in @follow_up_stand_ins do
    nothing_to_use?(objective) and flag?(objective, 0x02) and not flag?(objective, 0x08) and
      not flag?(objective, 0x20)
  end

  def follow_up_stand_in?(_objective), do: false

  @doc """
  A hidden, required, sequential ActivateEntity step with `data` and no TargetGroup: the second step of
  Capture the Mercenary (5607, objective 8295, `data` 30705), after the fight with the mercenary (8294,
  TargetGroup 3254 = creature 9794). It completes together with the step before it
  (`BezgelorWorld.Quest.QuestLog`), as a `follow_up` stand-in does (`follow_up_stand_in?/1`).

  Why: 30705 is the Spell4 the mercenary's activation prompt names (its description carries the quest's
  own tag; its one effect, type 81, is read as a signal to the server's script, RavelSignal, a hypothesis
  in docs/community/semantic-registry.md), so retail's script completed the step when the mercenary was
  taken. No player holds or casts that spell. The rules here
  read the number as a Creature2 too (an unrelated effect unit of the same id), which the designed spawns
  placed at the step's marker: the client shows it as a creature to fight, and a kill of the unit an
  ActivateEntity names does not count (`matches?/3`). Production, build 1.1.1: 13 characters held the
  quest with 8294 done and 8295 not, none ever finished it (report 778). The shape is the rule, not a list:
  of every quest's objectives, only 8295 has it (a test checks). Our design, not retail evidence
  (docs/design/designed-values.md, Quests).
  """
  @spec hidden_follow_up?(map()) :: boolean()
  def hidden_follow_up?(%{type: @activate_entity, data: data} = objective)
      when is_integer(data) and data > 0 do
    flag?(objective, 0x02) and flag?(objective, 0x08) and not flag?(objective, 0x20) and
      Map.get(objective, :target_group, 0) in [0, nil]
  end

  def hidden_follow_up?(_objective), do: false

  @doc """
  Does the step complete together with the one before it (`Quest.QuestLog`): a CompleteEvent with no event
  (`paired_event?/1`) or one of the designed stand-ins and tallies here?
  """
  @spec follows_previous?(map()) :: boolean()
  def follows_previous?(objective) do
    paired_event?(objective) or delivery_tally?(objective) or scouting_tally?(objective) or
      communique_step?(objective) or lure_reunion?(objective) or shard_charge?(objective) or
      follow_up_stand_in?(objective) or hidden_follow_up?(objective)
  end

  # "Sylvan Test of Heart" (7025): 12833 and 12834, hidden and required, no text, 5 each, at the two root
  # markers of the delivery before them (12891, 10). Their `data` 3975 and 3976, read as TargetGroups, are
  # Junction Zeta units some 600 m away, so the quest never completed (reports 1952 and 1953). Read as the
  # delivery's two root tallies: done with it. Designed (docs/design/designed-values.md, Quests).
  @delivery_tallies [12_833, 12_834]

  @doc "A hidden tally that completes with the delivery step before it (see `@delivery_tallies`)."
  @spec delivery_tally?(map()) :: boolean()
  def delivery_tally?(%{id: id}),
    do: id in @delivery_tallies

  def delivery_tally?(_objective), do: false

  # "An All-Consuming Passion" (Exile 8806, Dominion 8818; GitHub #969): "Observe Varill Goldwood's / Fezar's reunion
  # with the Dazed Mutation" (15813 / 15826) is an ActivateEntity step on the Loving Mutation (TargetGroup 6456: the
  # Dazed Mutation and a Tunneling Mutation effect unit) that nothing can use or press: retail's script played the
  # reunion once the recording had lured the Dazed Mutation (the lure step before it). Read as that scene: done with
  # the lure. Designed (docs/design/designed-values.md, Quests).
  @lure_reunions [15_813, 15_826]

  @doc "The reunion step that completes with the lure before it (see `@lure_reunions`)."
  @spec lure_reunion?(map()) :: boolean()
  def lure_reunion?(%{id: id}), do: id in @lure_reunions

  def lure_reunion?(_objective), do: false

  # "Into the Wild" (5633): after "Scout Wildwood Grove" (8329) comes 8565, hidden, required, without text
  # (ActivateEntity, `data` 2815 = TargetGroup of the A37 Augmentors 26194 and 26325, 3 of them; 8566 after it
  # has nothing to use and follows). The only Augmentors in the spawn data stand some 1200 m from the grove
  # (4 of 26194, Leviathan's Rest), so scouting left a blank step (GitHub #959; production: 17 of 21 holders at
  # 1/0/0). Read as the tally of the scouting: done with it. Designed (docs/design/designed-values.md, Quests).
  @scouting_tallies [8_565]

  @doc "A hidden tally that completes with the scouting step before it (see `@scouting_tallies`)."
  @spec scouting_tally?(map()) :: boolean()
  def scouting_tally?(%{id: id}),
    do: id in @scouting_tallies

  def scouting_tally?(_objective), do: false

  # "Cracking the Code" (6269): 9570 "Hack the Communications Relay" is a SucceedCSI on the relay 27996 (activate
  # spell 32662, the quest's own), and 9998 "Listen to the Exile communique" after it is an ActivateEntity with
  # `data` 0 and TargetGroup 8873 = the same relay alone. The relay has no second activate spell and an
  # ActivateEntity step gives the client no prompt (`BezgelorWorld.Quest.ClientActivation`), so the step stayed
  # at 0/1 for every player (GitHub #972; production: the one character holding the quest after 1.2.0 had 9570
  # done and 9998 at 0). Retail's server script played the message; read as the message the hacked relay
  # plays: done with the hack. Designed (docs/design/designed-values.md, Quests).
  @communique_steps [9_998]

  @doc "A visible step that hears the message of the relay hacked before it (see `@communique_steps`)."
  @spec communique_step?(map()) :: boolean()
  def communique_step?(%{id: id}), do: id in @communique_steps

  def communique_step?(_objective), do: false

  # "Tresayne's Late Arrival" (7759): 18016 "Jump through the Eldan Energy Shards to charge the Primal Capacitor" is
  # followed by 18011, hidden and required: an ActivateTargetGroupChecklist of TargetGroup 8911 (the Primal Capacitor
  # 58867, 3 of them). The capacitor has no activate spell, and the client offers the plain press for a quest only on a
  # unit an ActivateEntity2 objective names (0x140553230), so no player could do it (GitHub #2484; production: the
  # three characters with the shards done stood at 18011 0/3, none ever finished). The visible step says the jumps
  # charge the capacitors: done with them. Designed (docs/design/designed-values.md, Quests).
  @shard_charges [18_011]

  @doc "A hidden step that completes with the shards jumped through before it (see `@shard_charges`)."
  @spec shard_charge?(map()) :: boolean()
  def shard_charge?(%{id: id}), do: id in @shard_charges

  def shard_charge?(_objective), do: false

  @doc """
  A designed stand-in of class `store`: an objective with nothing to use whose text sends the player to the
  In-Game Store for an item it names in quotes (`Purchase "Title: Smart Shopper" ... from the Beginner
  Basics section of the In-Game Store and redeem it to your character inventory`, Learning to Shop 10510,
  objective 21267). Taking that item from the account inventory into the character
  (`BezgelorWorld.Account.Items.take/2`, Item2 `item_id`) completes it. The rule reads the text, so it holds
  for every such row, not a list; the two other rows with that text (the optional 21371 and 21375 of Lots in
  Store! 10540 and 10541) have a map marker and are done there. Our design, not retail evidence; bez-5n9o.
  """
  @spec redeem_matches?(map(), non_neg_integer()) :: boolean()
  def redeem_matches?(objective, item_id) do
    nothing_to_use?(objective) and
      plain_name(item_name_id(item_id)) in store_item_names(objective)
  end

  @doc "Is `objective` one that redeeming a store item completes (`redeem_matches?/2` for the item it names)?"
  @spec store_stand_in?(map()) :: boolean()
  def store_stand_in?(objective),
    do: nothing_to_use?(objective) and store_item_names(objective) != []

  @doc "The item names a `store` objective's text quotes (see `redeem_matches?/2`); [] for any other objective."
  @spec store_item_names(map()) :: [String.t()]
  def store_item_names(%{id: objective_id}) when is_integer(objective_id) do
    case Store.get_quest_objective(objective_id) do
      {:ok, row} ->
        [:localizedTextIdFull, :localizedTextIdShort]
        |> Enum.flat_map(fn key ->
          case BezgelorData.get_text(Map.get(row, key) || 0) do
            {:ok, text} when is_binary(text) ->
              if String.contains?(text, "In-Game Store"),
                do: for([_, name] <- Regex.scan(~r/"([^"]+)"/, text), do: name),
                else: []

            _ ->
              []
          end
        end)
        |> Enum.uniq()

      _ ->
        []
    end
  end

  def store_item_names(_objective), do: []

  @doc """
  The Item2 ids a `store` objective sends the player to buy: the items of the In-Game Store offers named
  as the objective's text quotes them (`store_item_names/1`) that redeeming completes it
  (`redeem_matches?/2`). Title: Smart Shopper (offer 875) is Item2 86245 for Learning to Shop's 21267.
  """
  @spec store_items(map()) :: [non_neg_integer()]
  def store_items(objective) do
    case store_item_names(objective) do
      [] ->
        []

      names ->
        for offer <- BezgelorWorld.Storefront.Catalog.offers(),
            offer.name in names,
            %{account_item_id: account_item} <- offer.items,
            {:ok, %{item2Id: item_id}} when is_integer(item_id) and item_id > 0 <- [
              Store.get(:account_items, account_item)
            ],
            redeem_matches?(objective, item_id),
            uniq: true,
            do: item_id
    end
  end

  # -- equip: the objective's own text names the item to equip -------------------------------

  @equip_text ~r/^\s*Equip the \$\(item=(\d+)\)/

  @doc """
  The Item2 an ActivateEntity objective asks the player to equip, or nil. The row names nothing to use (`data` 0,
  no TargetGroup) and its text starts `Equip the $(item=N)`: the second step of the tradeskill missions of the
  Tradeskill Hub ("Talk to <hub NPC> to get your Novice's Laser Pickaxe", "Equip the $(item=12631)", "Collect 5
  iron chunks"; Celestion Mining Expedition 9031 and its eleven siblings, docs/research/2026-10-12-gathering-tools.md)
  and "Equip the $(item=42223) from your inventory" (Attuning the Key 10500, 10501). Equipping that item completes it
  (`BezgelorWorld.Zone.PlayerQuests.equipped/2`). The item link is the objective's own text, the only place the
  row names it; the rule reads it for the whole family, not a list (audit class `equip`,
  docs/design/quest-objective-coverage.md; docs/design/designed-values.md, Quests). Two of the rows also have a map
  marker (16311, 16379), which keeps completing them too.
  """
  @spec equip_item(map()) :: non_neg_integer() | nil
  def equip_item(%{id: objective_id, type: @activate_entity, data: 0} = objective)
      when is_integer(objective_id) do
    if Map.get(objective, :target_group, 0) in [0, nil], do: equip_text_item(objective_id)
  end

  def equip_item(_objective), do: nil

  @doc """
  Whether equipping one of the Item2 `item_ids` does the objective (`equip_item/1`): the item its text links, or
  another item of the same name. "Attuning the Key" (10500, 10501) links 42223, the Genesis Key of the first
  attunement, and follows the quests that give the later one (83765, 83766): four items have that name. The tool
  each hub mission names is the only item of its name (docs/design/designed-values.md, Quests).
  """
  @spec equips?(map(), [non_neg_integer()]) :: boolean()
  def equips?(objective, item_ids) do
    case equip_item(objective) do
      nil -> false
      item_id -> item_id in item_ids or same_item_name?(item_id, item_ids)
    end
  end

  defp same_item_name?(item_id, item_ids) do
    name = item_name(item_id)
    is_binary(name) and Enum.any?(item_ids, &(item_name(&1) == name))
  end

  defp item_name(item_id), do: BezgelorData.Names.text(item_name_id(item_id))

  defp equip_text_item(objective_id) do
    with {:ok, row} <- Store.get_quest_objective(objective_id) do
      Enum.find_value([:localizedTextIdFull, :localizedTextIdShort], fn key ->
        with {:ok, text} when is_binary(text) <- BezgelorData.get_text(Map.get(row, key) || 0),
             [_, id] <- Regex.run(@equip_text, text) do
          String.to_integer(id)
        else
          _ -> nil
        end
      end)
    else
      _ -> nil
    end
  end

  defp item_name_id(item_id) do
    case Store.get(:items, item_id) do
      {:ok, item} -> Map.get(item, :name_text_id)
      _ -> nil
    end
  end

  defp event_defined?(event_id),
    do: Map.has_key?(BezgelorWorld.PublicEvent.Definitions.all(), event_id)

  # Whether the server runs the objective's event where the quest is done: it has a definition and either is
  # an open-world event or an instanced one whose world (PublicEvent.tbl worldId) is one of the quest's worlds
  # (`quest_worlds`, see `BezgelorWorld.Quest.Info`). An instanced event of another world is started by a
  # run of that dungeon or adventure, which this quest's players never enter: PublicEvent 338 "Data
  # Distribution" is a Crimelords of Whitevale step (world 1323), but the third defence of "Primal Extraction"
  # (Celestion, world 51) names it. A quest that names no world can't be told apart: a definition counts.
  defp event_runs_for_quest?(objective) do
    if unserved?(objective), do: false, else: event_runs_for_quest_in_reach?(objective)
  end

  # A CompleteEvent whose defined event the quest's players cannot run for it is **unserved**, and the objective's marker
  # stands in for it, as for an event the server does not run:
  #
  #   * an event of an adventure, dungeon or arena (an instanced definition) in a world that is none of the quest's
  #     own, at any level (GitHub #2020; before, only when the quest's level was below the instance's entry level,
  #     #343). The run that starts it is in another world, and the objectives that name one describe an open-world
  #     task at a marker of the quest's world: Dark Moodie Magic (level 8, Deradune) names the Skullcano dungeon and
  #     Recognition of Faith (level 6) a step of the Crimelords of Whitevale adventure. 13 quests had waited for such
  #     a run (5724, 6919, 7068, 7069, 7095, 7426, 7464, 7670, 7753, 8075, 8095, 9493, 9494); one of them, In Too Deep
  #     (7670, level 46, Grimvault), is a holdout the server runs now (`BezgelorData.QuestHoldouts`), as are Come Out and Play (8095),
  #     Frozen Dinners (7068, 7069), Stop the Scouts (7464) and Rescuing the Chief Mineralogist (7426). 7670 names Leveling
  #     the Field (422), a step of the Hycrest Insurrection (world 1149), and the 2015-05-05 patch notes call it an
  #     open-world holdout ("the number of holdout waves for the quest 'In Too Deep' in Southern Grimvault has been
  #     reduced from five to three");
  #   * an open-world event of a world that is none of the quest's: the second flare of Here They Come (5655, level 25,
  #     Whitevale) names 163, the Iron Sentry of Levian Bay. The number is a holdout's (PathSoldierEvent 163 exists), not
  #     that event's, and the quest waited for good. Breaking and Entering (5078, Whitevale) names 100, Deradune's
  #     Bloodfire Arena, in the same way, and is a holdout the server runs now;
  #   * an open-world event whose minimum level (the table's) is above the quest's own ("a quest never waits for
  #     content its level cannot enter"): Sample the Brew (level 38, Wilderrun) names Aggregor the Dust Eater (45), a
  #     level 50 zone's event. A quest at or above it waits for the event.
  #
  # Designed, docs/design/designed-values.md, Quests.
  defp unserved?(objective) do
    with %{} = definition <- Map.get(BezgelorWorld.PublicEvent.Definitions.all(), objective.data),
         %{world_id: world} = template <- BezgelorData.PublicEvents.template(objective.data),
         level when is_integer(level) <- Map.get(objective, :quest_level) do
      case definition do
        %{scope: :instance} ->
          elsewhere?(objective, world)

        _open_world ->
          elsewhere?(objective, world) or below?(level, Map.get(template, :min_level))
      end
    else
      _ -> false
    end
  end

  defp elsewhere?(objective, world) do
    worlds = Map.get(objective, :quest_worlds, [])
    worlds != [] and is_integer(world) and world not in worlds
  end

  defp below?(level, min) when is_integer(min) and min > 0, do: level < min
  defp below?(_level, _min), do: false

  defp event_runs_for_quest_in_reach?(objective) do
    case Map.get(BezgelorWorld.PublicEvent.Definitions.all(), objective.data) do
      nil ->
        false

      %{scope: :instance} ->
        worlds = Map.get(objective, :quest_worlds, [])

        case BezgelorData.PublicEvents.template(objective.data) do
          %{world_id: world} when worlds != [] -> world in worlds
          _ -> true
        end

      _open_world ->
        true
    end
  end

  @doc """
  An EnterArea objective placed by zone (`Quest.DesignedAreas`, `zones`) that entering one of `zone_set`
  (a WorldZone id and its parents) completes.
  """
  @spec zone_area?(map(), Enumerable.t()) :: boolean()
  def zone_area?(%{type: @enter_area} = objective, zone_set),
    do: Enum.any?(Map.get(objective, :zones, []), &Enum.member?(zone_set, &1))

  def zone_area?(_objective, _zone_set), do: false

  @doc """
  Whether `position` in world `world_id` is inside one of the objective's map
  markers: within the WorldLocation2 radius (at least #{@min_radius}, since most
  markers are points with radius 1; for an EnterArea that says to move through its
  target, the radius plus the pass-through reach and no floor) horizontally, and within its
  maxVerticalDistance (or the radius, at least #{@min_height}) vertically; a designed area may give a radius
  and a height of its own (`Quest.DesignedAreas`).
  """
  def at_location?(objective, world_id, {x, y, z}) do
    Enum.any?(Map.get(objective, :locations, []), fn id ->
      case Store.get_world_location(id) do
        {:ok, %{worldId: ^world_id} = l} ->
          radius = Map.get(objective, :area_radius) || marker_radius(objective, l.radius || 0.0)
          vertical = Map.get(l, :maxVerticalDistance) || 0.0
          height =
            Map.get(objective, :area_height) ||
              if(vertical > 0, do: vertical, else: max(radius, @min_height))

          dx = x - l.position0
          dz = z - l.position2
          dx * dx + dz * dz <= radius * radius and abs(y - l.position1) <= height

        _ ->
          false
      end
    end)
  end

  @doc """
  Is the player where an optional step they skipped is completed for them (`Quest.DesignedAreas`, `"skipped": true`)?
  """
  @spec skipped_at?(map(), non_neg_integer(), {number(), number(), number()}) :: boolean()
  def skipped_at?(%{skipped_at: places} = objective, world_id, position),
    do: at_location?(%{objective | locations: places}, world_id, position)

  def skipped_at?(_objective, _world_id, _position), do: false

  # An EnterArea step that says to move through its target (`pass_through_text?/1`) is the target's
  # contact volume, not the area about it: the marker's radius (at least a unit's default hit radius,
  # 1.0) plus the pass-through reach (`BezgelorWorld.Zone.PassThrough.reach/0`), with no 15 m floor.
  # "Disrupt <power center> in Annihilator Silo 14 by jumping through its energy core" (Power Surge
  # 4842, 6801, 6802, 6804): markers of radius 1.0 within 0.3 m of the power centers' spawns, which
  # the floor made complete on walking up (report 2249). Designed (docs/design/designed-values.md,
  # Quests, "Area objectives").
  defp marker_radius(%{type: @enter_area, id: id}, radius) when is_integer(id) do
    if pass_through_text?(id),
      do: max(radius, 1.0) + BezgelorWorld.Zone.PassThrough.reach(),
      else: max(radius, @min_radius)
  end

  defp marker_radius(_objective, radius), do: max(radius, @min_radius)
end
